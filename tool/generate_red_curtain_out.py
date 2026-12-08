#!/usr/bin/env python3
"""Rebuild fx_out_07 from CapCut-style effect_23_red_curtain.mp4.

Reference is landscape 5s (closed → open → closed).
Out FX needs portrait open → close (~2.2s) with color + alpha matte.
We reverse the opening segment so curtains close over the clip.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageEnhance, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "assets" / "animations"
WORK = ROOT / ".tools_tmp" / "red_curtain_out"
REF = Path.home() / "Downloads" / "files (2)" / "effect_23_red_curtain.mp4"

W, H = 720, 1280
FPS = 24
DURATION = 2.2
N_FRAMES = int(round(DURATION * FPS))  # 53
# Opening portion of reference (closed→open); we reverse for Out.
OPEN_END_SEC = 2.2


def log(msg: str) -> None:
    print(msg, flush=True)


def extract_opening_frames() -> Path:
    src_dir = WORK / "src_open"
    src_dir.mkdir(parents=True, exist_ok=True)
    for p in src_dir.glob("*.png"):
        p.unlink()
    # Stretch landscape curtain to portrait (keeps L/R panels).
    vf = f"scale={W}:{H}:flags=lanczos,fps={FPS}"
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-i",
            str(REF),
            "-t",
            str(OPEN_END_SEC),
            "-vf",
            vf,
            "-start_number",
            "0",
            str(src_dir / "f_%04d.png"),
        ],
        check=True,
        capture_output=True,
    )
    frames = sorted(src_dir.glob("f_*.png"))
    log(f"extracted {len(frames)} opening frames")
    return src_dir


def key_curtain(rgb: Image.Image) -> tuple[Image.Image, Image.Image]:
    """Black stage → transparent; red curtain + sparkles → opaque."""
    arr = np.asarray(rgb.convert("RGB")).astype(np.float32)
    r, g, b = arr[..., 0], arr[..., 1], arr[..., 2]
    lum = arr.max(axis=2)
    # Near-black stage hole.
    near_black = (lum < 28) & (r < 36)
    # Curtain / sparkle: anything not black stage.
    alpha = np.where(near_black, 0.0, 255.0).astype(np.uint8)
    # Soften hole edge slightly.
    a_img = Image.fromarray(alpha, "L")
    a_img = a_img.filter(ImageFilter.GaussianBlur(radius=0.8))
    a = np.asarray(a_img).astype(np.float32)
    # Kill residual dark fringe inside hole.
    a[near_black] = 0.0
    a = np.clip(a, 0, 255).astype(np.uint8)

    out = np.zeros((H, W, 4), dtype=np.uint8)
    out[..., :3] = arr.astype(np.uint8)
    out[..., 3] = a
    rgba = Image.fromarray(out, "RGBA")

    color = Image.new("RGB", (W, H), (0, 0, 0))
    color.paste(rgba.convert("RGB"), mask=Image.fromarray(a, "L"))
    alpha_rgb = Image.merge("RGB", (Image.fromarray(a, "L"),) * 3)
    return color, alpha_rgb


def build() -> None:
    if not REF.exists():
        raise SystemExit(f"Missing reference: {REF}")

    WORK.mkdir(parents=True, exist_ok=True)
    src_dir = extract_opening_frames()
    src_frames = sorted(src_dir.glob("f_*.png"))
    if len(src_frames) < 10:
        raise SystemExit("Too few source frames")

    # Reverse opening → closing. Resample to exact N_FRAMES.
    color_dir = WORK / "color"
    alpha_dir = WORK / "alpha"
    color_dir.mkdir(exist_ok=True)
    alpha_dir.mkdir(exist_ok=True)
    for p in color_dir.glob("*.png"):
        p.unlink()
    for p in alpha_dir.glob("*.png"):
        p.unlink()

    n_src = len(src_frames)
    for fi in range(N_FRAMES):
        # fi=0 → last opening frame (most open); fi=end → first (closed).
        src_i = int(round((1.0 - fi / max(1, N_FRAMES - 1)) * (n_src - 1)))
        src_i = max(0, min(n_src - 1, src_i))
        rgb = Image.open(src_frames[src_i])
        if rgb.size != (W, H):
            rgb = rgb.resize((W, H), Image.Resampling.LANCZOS)
        color, alpha = key_curtain(rgb)
        color = ImageEnhance.Contrast(color).enhance(1.08)
        color = ImageEnhance.Color(color).enhance(1.12)
        color = color.filter(ImageFilter.UnsharpMask(radius=1.0, percent=110, threshold=2))
        color.save(color_dir / f"c_{fi + 1:04d}.png")
        alpha.save(alpha_dir / f"a_{fi + 1:04d}.png")
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            a = np.asarray(alpha.convert("L"))
            cover = float((a > 40).mean())
            log(f"frame {fi + 1}/{N_FRAMES} src={src_i} cover={cover:.3f}")

    stem = "fx_out_07_silk_curtain"
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    common = [
        "-c:v",
        "libx264",
        "-preset",
        "medium",
        "-crf",
        "16",
        "-pix_fmt",
        "yuv444p",
        "-an",
    ]
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-framerate",
            str(FPS),
            "-i",
            str(color_dir / "c_%04d.png"),
            *common,
            str(OUT_DIR / f"{stem}.mp4"),
        ],
        check=True,
        capture_output=True,
    )
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-framerate",
            str(FPS),
            "-i",
            str(alpha_dir / "a_%04d.png"),
            *common,
            str(OUT_DIR / f"{stem}_alpha.mp4"),
        ],
        check=True,
        capture_output=True,
    )
    # Thumb from mid-close (sparkly red).
    thumb_src = color_dir / "c_0040.png"
    if thumb_src.exists():
        t = Image.open(thumb_src).resize((180, 320), Image.Resampling.LANCZOS)
        t = ImageEnhance.Sharpness(t).enhance(1.3)
        t.save(OUT_DIR / f"{stem}_thumb.png")
    log(f"wrote {stem}.mp4 + alpha + thumb")


if __name__ == "__main__":
    try:
        build()
    except subprocess.CalledProcessError as e:
        print(e.stderr.decode() if e.stderr else e, file=sys.stderr)
        raise
