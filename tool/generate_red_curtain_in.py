#!/usr/bin/env python3
"""Build fx_08_red_curtain In FX from effect_23_red_curtain.mp4.

In = closed → open (full cover → clear), color + alpha matte, 720×1280.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageEnhance, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "assets" / "animations"
WORK = ROOT / ".tools_tmp" / "red_curtain_in"
REF = Path.home() / "Downloads" / "files (2)" / "effect_23_red_curtain.mp4"

W, H = 720, 1280
FPS = 24
DURATION = 2.2
N_FRAMES = int(round(DURATION * FPS))
OPEN_END_SEC = 2.2
STEM = "fx_08_red_curtain"


def log(msg: str) -> None:
    print(msg, flush=True)


def extract_opening_frames() -> list[Path]:
    src_dir = WORK / "src_open"
    src_dir.mkdir(parents=True, exist_ok=True)
    for p in src_dir.glob("*.png"):
        p.unlink()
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
    return frames


def key_curtain(rgb: Image.Image) -> tuple[Image.Image, Image.Image]:
    arr = np.asarray(rgb.convert("RGB")).astype(np.float32)
    r = arr[..., 0]
    lum = arr.max(axis=2)
    near_black = (lum < 28) & (r < 36)
    alpha = np.where(near_black, 0.0, 255.0).astype(np.uint8)
    a_img = Image.fromarray(alpha, "L").filter(ImageFilter.GaussianBlur(radius=0.8))
    a = np.asarray(a_img).astype(np.float32)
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


def finish_clear(
    color: Image.Image, alpha: Image.Image, t: float
) -> tuple[Image.Image, Image.Image]:
    """Slide leftover side strips off-screen — no opacity pop at the end.

    Shrinks strip width outward (curtain finish) with a soft inner falloff and
    a light fade, so remnants don't ghost then suddenly vanish.
    """
    rgb = np.asarray(color.convert("RGB")).astype(np.float32)
    a = np.asarray(alpha.convert("L")).astype(np.float32)
    x = np.arange(W, dtype=np.float32)

    if t >= 0.22:
        p = (t - 0.22) / 0.73
        p = max(0.0, min(1.0, p))
        # Smoothstep: steady exit, soft landing.
        ease = p * p * (3.0 - 2.0 * p)

        # Start from near half-frame so first apply doesn't clip suddenly.
        strip = (W * 0.48) * (1.0 - ease)
        strip = max(0.0, strip)
        # Soft falloff across the strip (1 at outer edge → 0 at inner edge).
        if strip < 0.5:
            keep_l = np.zeros(W, dtype=np.float32)
            keep_r = np.zeros(W, dtype=np.float32)
        else:
            keep_l = np.clip((strip - x) / strip, 0.0, 1.0)
            keep_r = np.clip((strip - (W - 1 - x)) / strip, 0.0, 1.0)
            # Smooth the inner edge so it doesn't look like a hard cut.
            keep_l = keep_l * keep_l * (3.0 - 2.0 * keep_l)
            keep_r = keep_r * keep_r * (3.0 - 2.0 * keep_r)
        keep = np.maximum(keep_l, keep_r)

        # Apply spatial keep + light opacity ease (mostly motion, little ghosting).
        a *= keep[None, :]
        a *= 1.0 - 0.35 * ease

    # Tiny tail only after strips are already ~gone.
    if t >= 0.94:
        tail = (t - 0.94) / 0.06
        tail = max(0.0, min(1.0, tail))
        a *= 1.0 - tail * tail

    if t >= 0.999:
        a[:] = 0.0
        rgb[:] = 0.0

    a_u8 = np.clip(a, 0, 255).astype(np.uint8)
    rgb_u8 = np.clip(rgb, 0, 255).astype(np.uint8)
    rgb_u8[a_u8 == 0] = 0
    color_out = Image.fromarray(rgb_u8, "RGB")
    alpha_out = Image.merge("RGB", (Image.fromarray(a_u8, "L"),) * 3)
    return color_out, alpha_out


def build() -> None:
    if not REF.exists():
        raise SystemExit(f"Missing reference: {REF}")

    WORK.mkdir(parents=True, exist_ok=True)
    src_frames = extract_opening_frames()
    if len(src_frames) < 10:
        raise SystemExit("Too few source frames")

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
        u = fi / max(1, N_FRAMES - 1)
        # Mild ease-out so open stays smooth without dumping all clear into the last ms.
        t_src = 1.0 - (1.0 - u) ** 1.25
        t_clear = u
        src_i = int(round(t_src * (n_src - 1)))
        src_i = max(0, min(n_src - 1, src_i))
        rgb = Image.open(src_frames[src_i])
        if rgb.size != (W, H):
            rgb = rgb.resize((W, H), Image.Resampling.LANCZOS)
        color, alpha = key_curtain(rgb)
        color = ImageEnhance.Contrast(color).enhance(1.08)
        color = ImageEnhance.Color(color).enhance(1.12)
        color = color.filter(ImageFilter.UnsharpMask(radius=1.0, percent=110, threshold=2))
        color, alpha = finish_clear(color, alpha, t_clear)
        color.save(color_dir / f"c_{fi + 1:04d}.png")
        alpha.save(alpha_dir / f"a_{fi + 1:04d}.png")
        if fi % 10 == 0 or fi >= N_FRAMES - 12:
            a = np.asarray(alpha.convert("L"))
            cover = float((a > 40).mean())
            left = float((a[:, :80] > 40).mean())
            right = float((a[:, -80:] > 40).mean())
            mean_a = float(a.mean()) / 255.0
            log(
                f"frame {fi + 1}/{N_FRAMES} src={src_i} "
                f"cover={cover:.3f} L={left:.3f} R={right:.3f} a={mean_a:.3f}"
            )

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
            str(OUT_DIR / f"{STEM}.mp4"),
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
            str(OUT_DIR / f"{STEM}_alpha.mp4"),
        ],
        check=True,
        capture_output=True,
    )
    thumb_src = color_dir / "c_0008.png"
    if thumb_src.exists():
        t = Image.open(thumb_src).resize((180, 320), Image.Resampling.LANCZOS)
        t = ImageEnhance.Sharpness(t).enhance(1.3)
        t.save(OUT_DIR / f"{STEM}_thumb.png")
    log(f"wrote {STEM}.mp4 + alpha + thumb")


if __name__ == "__main__":
    try:
        build()
    except subprocess.CalledProcessError as e:
        print(e.stderr.decode() if e.stderr else e, file=sys.stderr)
        raise
