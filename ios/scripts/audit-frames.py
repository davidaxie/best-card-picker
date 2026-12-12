#!/usr/bin/env python3
"""Cuts an audit video (ios/scripts/audit.sh) into one frame strip per
transition: frames every 1/15 s from just before each mark in marks.txt, side
by side in one PNG, so a jump, flash or missing animation shows at a glance.

Usage: audit-frames.py build/audit/light-large [seconds-after-mark]
Needs ffmpeg and Pillow."""
import pathlib
import re
import subprocess
import sys
import tempfile

from PIL import Image

FPS = 15
BEFORE = 0.2
WIDTH = 200   # each frame, in pixels


def main() -> None:
    folder = pathlib.Path(sys.argv[1])
    after = float(sys.argv[2]) if len(sys.argv) > 2 else 1.0
    start = float((folder / "video-start.txt").read_text())
    out = folder / "frames"
    out.mkdir(exist_ok=True)
    for line in (folder / "marks.txt").read_text().splitlines():
        stamp, name = line.split("\t", 1)
        offset = max(0.0, float(stamp) - start - BEFORE)
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(
                ["ffmpeg", "-loglevel", "error", "-ss", f"{offset:.2f}", "-i", str(folder / "video.mp4"),
                 "-t", f"{BEFORE + after:.2f}", "-vf", f"fps={FPS},scale={WIDTH}:-2", f"{tmp}/%03d.png"],
                check=True)
            frames = [Image.open(p) for p in sorted(pathlib.Path(tmp).glob("*.png"))]
            if not frames:
                continue
            strip = Image.new("RGB", (WIDTH * len(frames) + 4 * (len(frames) - 1), frames[0].height), "white")
            for i, frame in enumerate(frames):
                strip.paste(frame, (i * (WIDTH + 4), 0))
            slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
            strip.save(out / f"{int(float(stamp))}-{slug}.png")
    print(f"frame strips in {out}")


if __name__ == "__main__":
    main()
