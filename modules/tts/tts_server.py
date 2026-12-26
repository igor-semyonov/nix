"""TTS daemon. Socket-activated by systemd; speaks requests from `tts` in FIFO order.

Text is split into runs by script: Latin goes to Kokoro, Cyrillic to Silero. Both render
at 24 kHz into one stream, so a mixed paragraph plays back in order without a gap per
engine switch beyond each model's own leading/trailing silence.

Protocol: the client sends `<speed>\n<text>` and shuts down its write side. The server
replies `ok\n` or `error: ...\n` once the request has been spoken, or drops it unspoken
if the client hangs up first -- killing `tts` is how speech is cancelled.
"""

import argparse
import os
import queue
import re
import select
import socket
import subprocess
import sys
import threading
from collections.abc import Iterator
from dataclasses import dataclass, field
from xml.sax.saxutils import escape

import numpy as np
import torch
from kokoro import KModel, KPipeline
from num2words import num2words

SAMPLE_RATE = 24000
# One write is ~0.1 s of f32 mono, so a cancel takes effect within roughly the pipe buffer.
BLOCK = SAMPLE_RATE // 10
SD_LISTEN_FDS_START = 3
CYRILLIC = re.compile(r"[\u0400-\u052F]")
LATIN = re.compile(r"[A-Za-z\u00C0-\u024F]")
# ISO 8601 / RFC 3339 date, optionally with time, fraction and zone. Bounded by non-digits
# so it never bites into a longer number.
ISO = re.compile(
    r"(?<![\d-])(\d{4})-(\d{2})-(\d{2})"
    r"(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:[.,]\d+)?)?(Z|[+-]\d{2}(?::?\d{2})?)?)?(?![\d:]|-\d)"
)
# Kokoro renders the first word of each inference near-silent at high speed ("Then" at
# 2.25x: 0.00 of the utterance's RMS). Two pause tokens in front restore it (1.59); the
# padding's silence is cut back off using the model's own word timestamps.
KOKORO_PAD = "... ... "
KOKORO_LEAD_S = 0.08
MONTHS_EN = "January February March April May June July August September October November December".split()
MONTHS_RU = "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split()


@dataclass
class Job:
    conn: socket.socket
    speed: float
    text: str
    hup: threading.Event = field(default_factory=threading.Event)

    def hung_up(self) -> bool:
        if self.conn.fileno() < 0:
            self.hup.set()
        if not self.hup.is_set():
            p = select.poll()
            p.register(self.conn, select.POLLHUP | select.POLLERR)
            if p.poll(0):
                self.hup.set()
        return self.hup.is_set()

    def reply(self, msg: str) -> None:
        try:
            self.conn.sendall(msg.encode())
        except OSError:
            pass


def normalize(text: str) -> str:
    # OCR and copied prose break lines mid-sentence. KPipeline splits on newlines, so a
    # stray one becomes a chunk boundary with a sentence-final cadence.
    text = re.sub(r"(\w)-\n(\w)", r"\1\2", text)
    text = re.sub(r"[ \t]*\n(?![ \t]*\n)[ \t]*", " ", text)
    return text.strip()


def segments(text: str) -> list[tuple[str, str]]:
    """Split into (lang, text) runs. Digits, spaces and punctuation stay with the run
    before them, so a switch only happens at the first letter of the other script.
    ISO timestamps count as neutral: their `T`/`Z` must not cut a Russian sentence."""
    out: list[tuple[str, str]] = []
    lang: str | None = None
    start = 0
    neutral = set()
    for m in ISO.finditer(text):
        neutral.update(range(m.start(), m.end()))
    for i, ch in enumerate(text):
        if i in neutral:
            continue
        cur = "ru" if CYRILLIC.match(ch) else "en" if LATIN.match(ch) else None
        if cur is None or cur == lang:
            continue
        if lang is not None:
            out.append((lang, text[start:i]))
            start = i
        lang = cur
    out.append((lang or "en", text[start:]))
    return [(lg, t) for lg, t in out if re.search(r"\w", t)]


def _plural_ru(n: int, one: str, few: str, many: str) -> str:
    if n % 10 == 1 and n % 100 != 11:
        return one
    if 2 <= n % 10 <= 4 and not 12 <= n % 100 <= 14:
        return few
    return many


def _zone(z: str | None, lang: str) -> str:
    if not z:
        return ""
    if z == "Z":
        return " UTC" if lang == "en" else " по Гринвичу"
    sign, hh, mm = z[0], int(z[1:3]), int(z[-2:]) if len(z) > 3 else 0
    if hh == 0 and mm == 0:
        return " UTC" if lang == "en" else " по Гринвичу"
    if lang == "en":
        off = num2words(hh) + (f" {num2words(mm)}" if mm else "")
        return f" UTC {'plus' if sign == '+' else 'minus'} {off}"
    off = num2words(hh, lang="ru") + (f" {num2words(mm, lang='ru')}" if mm else "")
    return f" по Гринвичу {'плюс' if sign == '+' else 'минус'} {off}"


def expand_dates(text: str, lang: str) -> str:
    def say(m: re.Match[str]) -> str:
        y, mo, d = int(m[1]), int(m[2]), int(m[3])
        if not (1 <= mo <= 12 and 1 <= d <= 31):
            return m[0]
        h, mi, sec = (int(g) if g else None for g in (m[4], m[5], m[6]))
        if h is not None and not (h <= 23 and mi is not None and mi <= 59 and (sec or 0) <= 60):
            return m[0]
        if lang == "en":
            out = f"{MONTHS_EN[mo - 1]} {num2words(d, to='ordinal')}, {num2words(y, to='year')}"
            if h is not None:
                assert mi is not None
                hm = num2words(h)
                hm += " hundred" if mi == 0 and h else (f" oh {num2words(mi)}" if mi < 10 else f" {num2words(mi)}")
                out += f", {hm}"
                if sec:
                    out += f" and {num2words(sec)} second{'s' if sec != 1 else ''}"
        else:
            out = (
                f"{num2words(d, lang='ru', to='ordinal', gender='n')} {MONTHS_RU[mo - 1]} "
                f"{num2words(y, lang='ru', to='ordinal', case='genitive')} года"
            )
            if h is not None:
                assert mi is not None
                out += f", {num2words(h, lang='ru')} {_plural_ru(h, 'час', 'часа', 'часов')}"
                out += f" {num2words(mi, lang='ru', gender='f')} {_plural_ru(mi, 'минута', 'минуты', 'минут')}"
                if sec:
                    out += f" {num2words(sec, lang='ru', gender='f')} {_plural_ru(sec, 'секунда', 'секунды', 'секунд')}"
        return out + (_zone(m[7], lang) if h is not None else "")

    return ISO.sub(say, text)


def ru_numbers(text: str) -> str:
    # Silero silently drops digits. Nominative case only: picking the grammatical case
    # ("в 1998 году" -> "...восьмом") would need parsing the surrounding words.
    def word(m: re.Match[str]) -> str:
        n = m.group().replace(",", ".")
        w = num2words(float(n) if "." in n else int(n), lang="ru")
        return re.sub(r"^одна тысяча", "тысяча", w)

    return re.sub(r"\d+(?:[.,]\d+)?", word, text)


class Engines:
    def __init__(self, args: argparse.Namespace, device: str) -> None:
        model = KModel(repo_id="hexgrad/Kokoro-82M", config=args.config, model=args.model)
        self.kokoro = KPipeline(
            lang_code="a", repo_id="hexgrad/Kokoro-82M", model=model.to(device).eval()
        )
        # The voice stays on the CPU: KPipeline only accepts a CPU FloatTensor and moves
        # it to the model's device per call.
        self.voice = parse_voice(args.voice)
        self.silero = None
        if args.silero_model:
            # A torch.package archive: loading it runs the pickled code it ships.
            self.silero = torch.package.PackageImporter(args.silero_model).load_pickle(
                "tts_models", "model"
            )
            self.silero.to(torch.device(device))
            self.speaker = args.silero_speaker

    def render(self, text: str, speed: float) -> Iterator[np.ndarray]:
        for lang, seg in segments(text):
            seg = expand_dates(seg, lang)
            if lang == "ru" and self.silero is not None:
                yield from self._silero(seg, speed)
            else:
                yield from self._kokoro(seg, speed)

    def _kokoro(self, text: str, speed: float) -> Iterator[np.ndarray]:
        # One inference per sentence, because the swallowed-first-word problem hits
        # every inference, and KPipeline's own chunking would leave later ones unpadded.
        for sent in re.split(r"(?<=[.!?…])\s+|\n+", text):
            if not re.search(r"\w", sent):
                continue
            for i, r in enumerate(self.kokoro(KOKORO_PAD + sent.strip(), voice=self.voice, speed=speed)):
                if r.audio is None:
                    continue
                audio = r.audio.cpu().numpy().astype(np.float32)
                if i == 0:
                    start = next(
                        (t.start_ts for t in r.tokens or [] if t.start_ts is not None and re.search(r"\w", t.text)),
                        None,
                    )
                    if start is not None:
                        audio = audio[max(0, int((start - KOKORO_LEAD_S) * SAMPLE_RATE)) :]
                yield audio

    def _silero(self, text: str, speed: float) -> Iterator[np.ndarray]:
        assert self.silero is not None
        # Per sentence: apply_tts has an input length limit, and it keeps the first
        # chunk of a long run short.
        for sent in re.split(r"(?<=[.!?…])\s+|\n+", ru_numbers(text)):
            if not re.search(r"\w", sent):
                continue
            ssml = f'<speak><prosody rate="{round(speed * 100)}%">{escape(sent.strip())}</prosody></speak>'
            audio = self.silero.apply_tts(
                ssml_text=ssml,
                speaker=self.speaker,
                sample_rate=SAMPLE_RATE,
                put_accent=True,
                put_yo=True,
            )
            yield audio.cpu().numpy().astype(np.float32)


def parse_voice(spec: list[str]) -> torch.Tensor:
    total, mix = 0.0, None
    for item in spec:
        path, weight = item.rsplit(":", 1)
        w = float(weight)
        pack = torch.load(path, map_location="cpu", weights_only=True) * w
        mix = pack if mix is None else mix + pack
        total += w
    if mix is None or total <= 0:
        sys.exit("tts: --voice needs at least one positive weight")
    return mix / total


def speak(job: Job, engines: Engines, pw_cat: str) -> None:
    chunks: queue.Queue[np.ndarray | BaseException | None] = queue.Queue(maxsize=4)

    # Synthesis runs ahead of playback so the next sentence is ready before the current
    # one drains; otherwise every chunk boundary is a gap the length of its render time.
    def put(item: np.ndarray | BaseException | None) -> bool:
        # A cancelled job's consumer is gone; a blocking put would strand this thread.
        while not job.hup.is_set():
            try:
                chunks.put(item, timeout=0.1)
                return True
            except queue.Full:
                pass
        return False

    def synth() -> None:
        try:
            for audio in engines.render(job.text, job.speed):
                if not put(audio):
                    return
            put(None)
        except BaseException as e:  # noqa: BLE001 -- forwarded to the client
            put(e)

    threading.Thread(target=synth, daemon=True).start()

    player = None
    try:
        while (item := chunks.get()) is not None:
            if isinstance(item, BaseException):
                raise item
            if player is None:
                # Started lazily: an idle stream would sit in the graph while the first
                # chunk renders.
                player = subprocess.Popen(
                    [
                        pw_cat, "--playback", "--raw", "--format", "f32",
                        "--rate", str(SAMPLE_RATE), "--channels", "1",
                        "--media-role", "Accessibility",
                        "-P", "{ media.name = tts application.name = tts }",
                        "-",
                    ],
                    stdin=subprocess.PIPE,
                )
            assert player.stdin is not None
            for i in range(0, len(item), BLOCK):
                if job.hung_up():
                    return
                player.stdin.write(item[i : i + BLOCK].tobytes())
        if player is not None:
            assert player.stdin is not None
            player.stdin.close()
            while player.poll() is None:
                if job.hung_up():
                    return
                try:
                    player.wait(timeout=0.1)
                except subprocess.TimeoutExpired:
                    pass
        job.reply("ok\n")
    finally:
        job.hup.set()  # stops synth if we bailed out early
        if player is not None:
            if player.poll() is None:
                player.kill()
                player.wait()
            assert player.stdin is not None
            try:
                player.stdin.close()
            except BrokenPipeError:
                pass


def read_job(conn: socket.socket, default_speed: float) -> Job | None:
    data = b""
    while chunk := conn.recv(65536):
        data += chunk
    head, _, body = data.decode(errors="replace").partition("\n")
    try:
        speed = float(head) if head.strip() else default_speed
        if not 0 < speed <= 10:
            raise ValueError
    except ValueError:
        Job(conn, 0, "").reply(f"error: bad speed {head!r}\n")
        conn.close()
        return None
    text = normalize(body)
    if not text:
        Job(conn, speed, "").reply("ok\n")
        conn.close()
        return None
    return Job(conn, speed, text)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", required=True)
    ap.add_argument("--model", required=True)
    ap.add_argument("--voice", action="append", required=True, metavar="PATH:WEIGHT")
    ap.add_argument("--speed", type=float, required=True)
    ap.add_argument("--pw-cat", required=True)
    ap.add_argument("--silero-model", help="omit to send Cyrillic to Kokoro as well")
    ap.add_argument("--silero-speaker", default="xenia")
    args = ap.parse_args()

    if int(os.environ.get("LISTEN_FDS", "0")) != 1:
        sys.exit("tts: expected exactly one socket from systemd")
    server = socket.socket(fileno=SD_LISTEN_FDS_START)

    # CUDA where torch was built with it and a GPU is present.
    device = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"tts: running on {device}", file=sys.stderr)
    engines = Engines(args, device)

    jobs: queue.Queue[Job] = queue.Queue()

    def worker() -> None:
        while True:
            job = jobs.get()
            if job.hung_up():
                job.conn.close()
                continue
            try:
                speak(job, engines, args.pw_cat)
            except Exception as e:  # noqa: BLE001 -- one bad request must not kill the daemon
                print(f"tts: {e!r}", file=sys.stderr)
                job.reply(f"error: {e}\n")
            finally:
                job.conn.close()

    threading.Thread(target=worker, daemon=True).start()
    while True:
        conn, _ = server.accept()
        try:
            if job := read_job(conn, args.speed):
                jobs.put(job)
        except OSError:
            conn.close()


if __name__ == "__main__":
    main()
