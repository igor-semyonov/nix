"""`ocr [IMAGE...]`: print the text in screenshots, English. Paths come from the
arguments, or one per line on stdin.

Screen text defeats plain tesseract in two ways: it is small (~96 DPI against the
~300 DPI tesseract is trained on), and tesseract binarises with one global threshold,
so faint text beside a strong contrast (a white panel, a black bar) is erased. Each
image is upscaled and locally contrast-equalised (CLAHE), then read in both polarities;
the reading tesseract is more confident in wins, which also handles light-on-dark.
"""

import csv
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

SCALE = "300%"
CLAHE = "12x12%+128+4"


def read(image: str) -> tuple[float, str]:
    """Run tesseract; return (confidence-weighted character count, text)."""
    # Two run at once; OpenMP threads per instance would only contend.
    env = os.environ | {"OMP_THREAD_LIMIT": "1"}
    out = subprocess.run(
        ["tesseract", image, "stdout", "-l", "eng", "tsv"],
        capture_output=True,
        text=True,
        env=env,
        check=True,
    ).stdout
    rows = csv.DictReader(out.splitlines(), delimiter="\t", quoting=csv.QUOTE_NONE)
    score = 0.0
    paras: list[list[list[str]]] = []
    para = line = None
    for r in rows:
        if r["level"] != "5" or not r["text"].strip():
            continue
        conf = float(r["conf"])
        if conf > 0:
            score += conf * len(r["text"])
        p = (r["block_num"], r["par_num"])
        if p != para:
            paras.append([])
            para, line = p, None
        if r["line_num"] != line:
            paras[-1].append([])
            line = r["line_num"]
        paras[-1][-1].append(r["text"])
    # Blank line between paragraphs, so tts ends a sentence there rather than
    # running a heading into the text below it.
    text = "\n\n".join("\n".join(" ".join(w) for w in p) for p in paras)
    return score, text


def ocr(image: str) -> str:
    with tempfile.TemporaryDirectory(prefix="ocr.") as tmp:
        a, b = os.path.join(tmp, "a.png"), os.path.join(tmp, "b.png")
        subprocess.run(
            ["magick", image, "-colorspace", "gray", "-resize", SCALE]
            + ["-clahe", CLAHE, "-write", a, "-negate", b],
            check=True,
        )
        with ThreadPoolExecutor(2) as pool:
            readings = list(pool.map(read, (a, b)))
    return max(readings)[1]


def main() -> int:
    paths = sys.argv[1:] or [p for p in sys.stdin.read().splitlines() if p.strip()]
    if not paths:
        print("usage: ocr IMAGE... | echo IMAGE | ocr", file=sys.stderr)
        return 2
    status = 0
    for path in paths:
        # A cancelled capture leaves an empty file, or none.
        if not os.path.isfile(path) or os.path.getsize(path) == 0:
            print(f"ocr: no image at {path}", file=sys.stderr)
            status = 1
            continue
        try:
            if text := ocr(path):
                print(text)
        except subprocess.CalledProcessError as e:
            print(
                f"ocr: {e.cmd[0]} failed on {path}: {e.stderr or ''}".rstrip(),
                file=sys.stderr,
            )
            status = 1
    return status


if __name__ == "__main__":
    sys.exit(main())
