"""TTS daemon. Socket-activated by systemd; speaks requests from `tts` in FIFO order.

Text is split into runs by script and each run goes to that language's voice: with
`--engine kokoro`, Latin to Kokoro and Cyrillic to Silero; with `--engine voxin`, to the
configured English and Russian Vocalizer voices. An engine's voices share one sample
format, so a mixed paragraph plays back in order as one stream.

Default speed: `--speed-file`, if it exists, holds one number and is reread per request, so
it changes without a rebuild or restart; otherwise `--speed`.

Protocol: the client sends `<speed>\n<text>` and shuts down its write side. The server
replies `ok\n` or `error: ...\n` once the request has been spoken, or drops it unspoken
if the client hangs up first -- killing `tts` cancels that request. A request whose first
line is `stop` (`tts --stop`) cancels the one speaking and everything queued; those reply
`stopped\n`.
"""

import argparse
import fcntl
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

from num2words import num2words

SD_LISTEN_FDS_START = 3
PIPE_BYTES = 16384
SENTENCE = re.compile(r"(?<=[.!?…])\s+|\n+")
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
# Bumped by `stop`; a job accepted before the current value is cancelled.
stop_epoch = 0
MONTHS_RU = "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split()


@dataclass
class Job:
    conn: socket.socket
    speed: float
    text: str
    hup: threading.Event = field(default_factory=threading.Event)
    epoch: int = field(default_factory=lambda: stop_epoch)

    def stopped(self) -> bool:
        return self.epoch < stop_epoch

    def hung_up(self) -> bool:
        if self.conn.fileno() < 0 or self.stopped():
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
    # OCR and copied prose break lines mid-sentence. Both engines split on newlines, so a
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
        if h is not None and not (
            h <= 23 and mi is not None and mi <= 59 and (sec or 0) <= 60
        ):
            return m[0]
        if lang == "en":
            out = f"{MONTHS_EN[mo - 1]} {num2words(d, to='ordinal')}, {num2words(y, to='year')}"
            if h is not None:
                assert mi is not None
                hm = num2words(h)
                hm += (
                    " hundred"
                    if mi == 0 and h
                    else (f" oh {num2words(mi)}" if mi < 10 else f" {num2words(mi)}")
                )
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


class Kokoro:
    """Kokoro for Latin runs, Silero (if given) for Cyrillic; 24 kHz f32."""

    rate, fmt, width = 24000, "f32", 4

    def __init__(self, args: argparse.Namespace) -> None:
        # Imported here so the voxin backend's environment needs no torch.
        global np, torch
        import numpy as np
        import torch
        from kokoro import KModel, KPipeline

        # CUDA where torch was built with it and a GPU is present.
        device = "cuda" if torch.cuda.is_available() else "cpu"
        print(f"tts: kokoro on {device}", file=sys.stderr)
        model = KModel(
            repo_id="hexgrad/Kokoro-82M", config=args.config, model=args.model
        )
        self.kokoro = KPipeline(
            lang_code="a", repo_id="hexgrad/Kokoro-82M", model=model.to(device).eval()
        )
        # The voice stays on the CPU: KPipeline only accepts a CPU FloatTensor and moves
        # it to the model's device per call.
        self.voice = parse_voice(args.voice)
        self.expand = args.expand_dates
        self.silero = None
        if args.silero_model:
            # A torch.package archive: loading it runs the pickled code it ships.
            self.silero = torch.package.PackageImporter(args.silero_model).load_pickle(
                "tts_models", "model"
            )
            self.silero.to(torch.device(device))
            self.speaker = args.silero_speaker

    def render(self, text: str, speed: float) -> Iterator[bytes]:
        for lang, seg in segments(text):
            if self.expand:
                seg = expand_dates(seg, lang)
            if lang == "ru" and self.silero is not None:
                yield from self._silero(seg, speed)
            else:
                yield from self._kokoro(seg, speed)

    def _kokoro(self, text: str, speed: float) -> Iterator[bytes]:
        # One inference per sentence, because the swallowed-first-word problem hits
        # every inference, and KPipeline's own chunking would leave later ones unpadded.
        for sent in SENTENCE.split(text):
            if not re.search(r"\w", sent):
                continue
            for i, r in enumerate(
                self.kokoro(KOKORO_PAD + sent.strip(), voice=self.voice, speed=speed)
            ):
                if r.audio is None:
                    continue
                audio = r.audio.cpu().numpy().astype(np.float32)
                if i == 0:
                    start = next(
                        (
                            t.start_ts
                            for t in r.tokens or []
                            if t.start_ts is not None and re.search(r"\w", t.text)
                        ),
                        None,
                    )
                    if start is not None:
                        audio = audio[
                            max(0, int((start - KOKORO_LEAD_S) * self.rate)) :
                        ]
                yield audio.tobytes()

    def _silero(self, text: str, speed: float) -> Iterator[bytes]:
        assert self.silero is not None
        # Per sentence: apply_tts has an input length limit, and it keeps the first
        # chunk of a long run short.
        for sent in SENTENCE.split(ru_numbers(text)):
            if not re.search(r"\w", sent):
                continue
            ssml = f'<speak><prosody rate="{round(speed * 100)}%">{escape(sent.strip())}</prosody></speak>'
            audio = self.silero.apply_tts(
                ssml_text=ssml,
                speaker=self.speaker,
                sample_rate=self.rate,
                put_accent=True,
                put_yo=True,
            )
            yield audio.cpu().numpy().astype(np.float32).tobytes()


def parse_voice(spec: list[str]) -> "torch.Tensor":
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


class Voxin:
    """Cerence Vocalizer voices through libvoxin's ECI API; s16 at the voices' rate."""

    fmt, width = "s16", 2
    # (ECI speed unit, rate relative to unit 20, the voices' natural default). Measured on
    # Zoe and Katya, which follow the same curve; Zoe stops getting faster past ~140.
    SPEED_CURVE = [
        (0, 0.5),
        (10, 0.75),
        (20, 1.0),
        (50, 1.75),
        (80, 2.47),
        (100, 2.97),
        (120, 3.49),
        (140, 3.82),
    ]
    ECI_INPUT_TYPE, ECI_SPEED, ECI_WAVEFORM, ECI_PROCESSED = 1, 6, 0, 1

    def __init__(self, args: argparse.Namespace) -> None:
        import ctypes as C

        self.C = C
        lib = self.lib = C.CDLL(args.libvoxin)

        class Vox(C.Structure):
            _fields_ = [
                ("id", C.c_uint32),
                ("name", C.c_char * 128),
                ("lang", C.c_char * 128),
                ("variant", C.c_char * 128),
                ("rate", C.c_uint32),
                ("size", C.c_uint32),
                ("charset", C.c_char * 128),
                ("gender", C.c_int),
                ("age", C.c_int),
                ("multilang", C.c_char * 128),
                ("quality", C.c_char * 128),
                ("tts_id", C.c_uint32),
            ]

        self.callback_t = C.CFUNCTYPE(
            C.c_int, C.c_void_p, C.c_int, C.c_long, C.c_void_p
        )
        lib.voxGetVoices.argtypes = [C.POINTER(Vox), C.POINTER(C.c_uint)]
        lib.eciNewEx.argtypes, lib.eciNewEx.restype = [C.c_int], C.c_void_p
        lib.eciSetParam.argtypes = [C.c_void_p, C.c_int, C.c_int]
        lib.eciSetVoiceParam.argtypes = [C.c_void_p, C.c_int, C.c_int, C.c_int]
        lib.eciRegisterCallback.argtypes = [C.c_void_p, self.callback_t, C.c_void_p]
        lib.eciSetOutputBuffer.argtypes = [C.c_void_p, C.c_int, C.POINTER(C.c_short)]
        for f in ("eciSynthesize", "eciSynchronize", "eciClearInput"):
            getattr(lib, f).argtypes = [C.c_void_p]
        lib.eciAddText.argtypes = [C.c_void_p, C.c_char_p]

        n = C.c_uint(0)
        lib.voxGetVoices(None, C.byref(n))
        found = (Vox * n.value)()
        lib.voxGetVoices(found, C.byref(n))
        by_name = {v.name.decode().lower(): v for v in found}

        def pick(name: str):
            if (v := by_name.get(name.lower())) is None:
                sys.exit(
                    f"tts: no voxin voice {name!r}; installed: {', '.join(v.name.decode() for v in found)}"
                )
            return v

        chosen = {"en": pick(args.voxin_en)}
        if args.voxin_ru:
            chosen["ru"] = pick(args.voxin_ru)
        if len({v.rate for v in chosen.values()}) != 1:
            sys.exit("tts: the voxin voices must share a sample rate")
        self.rate = chosen["en"].rate
        self.expand = args.expand_dates
        self.voices = {lang: self._open(v) for lang, v in chosen.items()}
        print(
            f"tts: voxin {', '.join(f'{k}={v.name.decode()}' for k, v in chosen.items())}",
            file=sys.stderr,
        )

    def _open(self, vox) -> dict:
        C, lib = self.C, self.lib
        h = lib.eciNewEx(vox.id)
        if not h:
            sys.exit(f"tts: voxin could not open {vox.name.decode()}")
        # Plain text: ECI's backquote annotations would otherwise act on pasted text.
        lib.eciSetParam(h, self.ECI_INPUT_TYPE, 0)
        buf = (C.c_short * 8192)()
        out: list[bytes] = []

        def cb(_h, msg, n, _data):
            if msg == self.ECI_WAVEFORM:
                out.append(C.string_at(buf, n * 2))
            return self.ECI_PROCESSED

        cbf = self.callback_t(cb)  # kept in the dict: ctypes must not free it
        lib.eciRegisterCallback(h, cbf, None)
        lib.eciSetOutputBuffer(h, len(buf), buf)
        return {"h": h, "buf": buf, "out": out, "cb": cbf, "speed": None}

    def units(self, speed: float) -> int:
        pts = self.SPEED_CURVE
        if speed <= pts[0][1]:
            return pts[0][0]
        for (u0, r0), (u1, r1) in zip(pts, pts[1:]):
            if speed <= r1:
                return round(u0 + (u1 - u0) * (speed - r0) / (r1 - r0))
        return pts[-1][0]

    def render(self, text: str, speed: float) -> Iterator[bytes]:
        units = self.units(speed)
        for lang, seg in segments(text):
            v = self.voices.get(lang, self.voices["en"])
            if self.expand:
                seg = expand_dates(seg, lang)
            if v["speed"] != units:
                self.lib.eciSetVoiceParam(v["h"], 0, self.ECI_SPEED, units)
                v["speed"] = units
            # Per sentence, so playback starts after one sentence's render, not the run's.
            for sent in SENTENCE.split(seg):
                if not re.search(r"\w", sent):
                    continue
                v["out"].clear()
                if not self.lib.eciAddText(v["h"], sent.strip().encode()):
                    self.lib.eciClearInput(v["h"])
                    raise RuntimeError("voxin rejected the text")
                self.lib.eciSynthesize(v["h"])
                self.lib.eciSynchronize(v["h"])
                yield b"".join(v["out"])


def speak(job: Job, engine: "Kokoro | Voxin", pw_cat: str) -> None:
    chunks: queue.Queue[bytes | BaseException | None] = queue.Queue(maxsize=4)
    # One write is ~0.1 s, so a cancel takes effect within roughly the pipe buffer.
    block = engine.rate // 10 * engine.width

    # Synthesis runs ahead of playback so the next sentence is ready before the current
    # one drains; otherwise every chunk boundary is a gap the length of its render time.
    def put(item: bytes | BaseException | None) -> bool:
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
            for audio in engine.render(job.text, job.speed):
                if not put(audio):
                    return
            put(None)
        except BaseException as e:  # noqa: BLE001 -- forwarded to the client
            put(e)

    synth_thread = threading.Thread(target=synth, daemon=True)
    synth_thread.start()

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
                        pw_cat,
                        "--playback",
                        "--raw",
                        "--format",
                        engine.fmt,
                        "--rate",
                        str(engine.rate),
                        "--channels",
                        "1",
                        "--media-role",
                        "Accessibility",
                        "-P",
                        "{ media.name = tts application.name = tts }",
                        "-",
                    ],
                    stdin=subprocess.PIPE,
                    bufsize=0,
                )
                # Unbuffered, and a pipe of a few blocks rather than the 64 KiB default:
                # otherwise writes run ~1.5 s ahead of playback, and a cancel is only
                # noticed once one of them unblocks.
                fcntl.fcntl(player.stdin, fcntl.F_SETPIPE_SZ, PIPE_BYTES)
            assert player.stdin is not None
            for i in range(0, len(item), block):
                if job.hung_up():
                    return
                rest = memoryview(item)[i : i + block]
                while rest:
                    rest = rest[player.stdin.write(rest) :]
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
        # After the kill, so speech stops at once. The engine is not reentrant (one ECI
        # handle per voice, one model): the cancelled render must finish its current
        # sentence before the next job starts one.
        synth_thread.join()


def valid_speed(s: str) -> float:
    v = float(s)
    if not 0 < v <= 10:
        raise ValueError(s)
    return v


def default_speed(path: str | None, fallback: float) -> float:
    if not path:
        return fallback
    # A typo must not silence hotkeys: fall back, and say why in the journal.
    try:
        with open(path) as f:
            s = f.read().strip()
    except FileNotFoundError:
        return fallback
    except (OSError, UnicodeDecodeError) as e:
        print(f"tts: ignoring {path}: {e}", file=sys.stderr)
        return fallback
    try:
        return valid_speed(s)
    except ValueError:
        print(
            f"tts: ignoring {path}: want one number in (0, 10], got {s!r}",
            file=sys.stderr,
        )
        return fallback


def read_job(
    conn: socket.socket, speed_file: str | None, fallback: float
) -> Job | None:
    global stop_epoch
    data = b""
    while chunk := conn.recv(65536):
        data += chunk
    head, _, body = data.decode(errors="replace").partition("\n")
    if head.strip() == "stop":
        stop_epoch += 1
        Job(conn, 0, "").reply("ok\n")
        conn.close()
        return None
    try:
        speed = (
            valid_speed(head) if head.strip() else default_speed(speed_file, fallback)
        )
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
    ap.add_argument("--engine", choices=["kokoro", "voxin"], required=True)
    ap.add_argument(
        "--speed", type=float, required=True, help="default when --speed-file is absent"
    )
    ap.add_argument(
        "--speed-file", help="file holding the default speed; reread per request"
    )
    ap.add_argument("--pw-cat", required=True)
    ap.add_argument(
        "--expand-dates", action=argparse.BooleanOptionalAction, default=True
    )
    k = ap.add_argument_group("kokoro")
    k.add_argument("--config")
    k.add_argument("--model")
    k.add_argument("--voice", action="append", metavar="PATH:WEIGHT")
    k.add_argument("--silero-model", help="omit to send Cyrillic to Kokoro as well")
    k.add_argument("--silero-speaker", default="xenia")
    v = ap.add_argument_group("voxin")
    v.add_argument("--libvoxin")
    v.add_argument("--voxin-en", help="voice name for Latin runs, e.g. Zoe-Ml")
    v.add_argument(
        "--voxin-ru", help="voice name for Cyrillic runs; omit to use the English voice"
    )
    args = ap.parse_args()
    need = (
        ["config", "model", "voice"]
        if args.engine == "kokoro"
        else ["libvoxin", "voxin_en"]
    )
    if missing := [f"--{n.replace('_', '-')}" for n in need if not getattr(args, n)]:
        ap.error(f"--engine {args.engine} needs {' '.join(missing)}")

    if int(os.environ.get("LISTEN_FDS", "0")) != 1:
        sys.exit("tts: expected exactly one socket from systemd")
    server = socket.socket(fileno=SD_LISTEN_FDS_START)

    engine = Kokoro(args) if args.engine == "kokoro" else Voxin(args)

    jobs: queue.Queue[Job] = queue.Queue()

    def worker() -> None:
        while True:
            job = jobs.get()
            try:
                if not job.hung_up():
                    speak(job, engine, args.pw_cat)
            except Exception as e:  # noqa: BLE001 -- one bad request must not kill the daemon
                print(f"tts: {e!r}", file=sys.stderr)
                job.reply(f"error: {e}\n")
            finally:
                if job.stopped():
                    job.reply("stopped\n")
                job.conn.close()

    threading.Thread(target=worker, daemon=True).start()
    while True:
        conn, _ = server.accept()
        try:
            if job := read_job(conn, args.speed_file, args.speed):
                jobs.put(job)
        except OSError:
            conn.close()


if __name__ == "__main__":
    main()
