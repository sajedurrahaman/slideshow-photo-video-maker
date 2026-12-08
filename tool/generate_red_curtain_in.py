#!/usr/bin/env python3
"""Build fx_05_red_curtain In FX from effect_23_red_curtain.mp4.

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
_REF_CANDIDATES = [
    Path.home() / "Downloads" / "files (2)" / "effect_23_red_curtain.mp4",
    Path.home() / "Downloads" / "files (1)" / "effect_23_red_curtain.mp4",
    Path.home() / "Downloads" / "files" / "effect_23_red_curtain.mp4",
]
REF = next((p for p in _REF_CANDIDATES if p.exists()), _REF_CANDIDATES[0])

W, H = 720, 1280
FPS = 24
DURATION = 2.6
N_FRAMES = int(round(DURATION * FPS))
OPEN_END_SEC = 2.2
STEM = "fx_05_red_curtain"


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
    """Soft-key curtain vs black so alpha opens as smoothly as color."""
    arr = np.asarray(rgb.convert("RGB")).astype(np.float32)
    r = arr[..., 0]
    g = arr[..., 1]
    b = arr[..., 2]
    lum = arr.max(axis=2)
    # Soft matte: low lum → transparent, curtain reds → opaque.
    # Avoid hard 0/255 threshold (that makes alpha look like a slam-open).
    soft = (lum - 12.0) / 48.0
    soft = np.clip(soft, 0.0, 1.0)
    # Prefer red curtain pixels over random dark noise.
    red_bias = np.clip((r - np.maximum(g, b) * 0.55) / 40.0, 0.0, 1.0)
    a = soft * (0.55 + 0.45 * np.maximum(soft, red_bias))
    a = (a * 255.0).astype(np.float32)
    a_img = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "L")
    # Wider blur = softer opening edge in the alpha matte.
    a_img = a_img.filter(ImageFilter.GaussianBlur(radius=2.4))
    a = np.asarray(a_img).astype(np.float32)
    # Crush only true blacks after blur so hole stays clean.
    a = np.where(lum < 10.0, a * 0.15, a)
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
    """Gentle late mop-up of side remnants — no mid-clip alpha slam.

    Source curtain motion does most of the open. This only softens leftover
    edge strips late, with a long ease so alpha never jumps.
    """
    rgb = np.asarray(color.convert("RGB")).astype(np.float32)
    a = np.asarray(alpha.convert("L")).astype(np.float32)
    x = np.arange(W, dtype=np.float32)
    # Distance from nearest side (0 at edge → 1 at center).
    edge_dist = np.minimum(x, (W - 1) - x) / (W * 0.5)
    edge_dist = np.clip(edge_dist, 0.0, 1.0)

    # Start very late — source ease-in handles the visible open.
    if t >= 0.55:
        p = (t - 0.55) / 0.43
        p = max(0.0, min(1.0, p))
        # Ease-in cubic: slow start, no sudden strip wipe.
        ease = p * p * p

        # Softly prefer clearing center first (already open), keep sides longer.
        center_fade = ease * (edge_dist ** 1.35)
        a *= 1.0 - 0.55 * center_fade[None, :]

        # Side strips shrink very gradually.
        strip = (W * 0.50) * (1.0 - ease * 0.92)
        strip = max(0.0, strip)
        if strip < 0.5:
            keep = np.zeros(W, dtype=np.float32)
        else:
            keep_l = np.clip((strip - x) / max(1.0, strip * 0.55), 0.0, 1.0)
            keep_r = np.clip((strip - ((W - 1) - x)) / max(1.0, strip * 0.55), 0.0, 1.0)
            keep = np.maximum(keep_l, keep_r)
            keep = keep * keep * (3.0 - 2.0 * keep)
        # Mix keep gently — never hard-multiply to zero early.
        a *= (1.0 - ease) + ease * keep[None, :]
        a *= 1.0 - 0.25 * ease

    # Soft tail only at the very end.
    if t >= 0.90:
        tail = (t - 0.90) / 0.10
        tail = max(0.0, min(1.0, tail))
        soft = tail * tail
        a *= 1.0 - soft
        # Extra soft edge dissolve
        edge_w = np.clip(1.0 - edge_dist / 0.22, 0.0, 1.0)
        a *= 1.0 - soft * edge_w[None, :]

    if t >= 0.999:
        a[:] = 0.0
        rgb[:] = 0.0

    # Final slight blur on alpha for smoother matte playback.
    a_img = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), "L")
    a_img = a_img.filter(ImageFilter.GaussianBlur(radius=1.2))
    a_u8 = np.asarray(a_img)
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
    prev_a: np.ndarray | None = None
    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        # Strong ease-in: hold closed curtain longer, stretch the source's
        # fast center-open across most of the clip (no slam at start).
        # u=0.50 → ~0.18 source, u=0.75 → ~0.48, u=1 → 1
        t_src = u ** 2.35
        # Keep a little of the late source for side remnant motion.
        t_src = min(1.0, t_src * 0.92 + u * 0.08)
        t_clear = u
        # Blend two source frames for temporal smoothness.
        src_f = t_src * (n_src - 1)
        src_i0 = int(np.floor(src_f))
        src_i1 = min(n_src - 1, src_i0 + 1)
        src_i0 = max(0, min(n_src - 1, src_i0))
        frac = float(src_f - src_i0)
        rgb0 = Image.open(src_frames[src_i0])
        rgb1 = Image.open(src_frames[src_i1])
        if rgb0.size != (W, H):
            rgb0 = rgb0.resize((W, H), Image.Resampling.LANCZOS)
        if rgb1.size != (W, H):
            rgb1 = rgb1.resize((W, H), Image.Resampling.LANCZOS)
        if frac < 0.001:
            rgb = rgb0
        else:
            rgb = Image.blend(rgb0, rgb1, frac)
        color, alpha = key_curtain(rgb)
        color = ImageEnhance.Contrast(color).enhance(1.06)
        color = ImageEnhance.Color(color).enhance(1.10)
        color = color.filter(ImageFilter.UnsharpMask(radius=0.9, percent=100, threshold=2))
        # Hold fully closed at the very start so playhead never slam-opens.
        if u < 0.10:
            hold = 1.0 - (u / 0.10)
            hold = hold * hold
            a0 = np.asarray(alpha.convert("L")).astype(np.float32)
            a0 = np.maximum(a0, 255.0 * hold)
            a0 = np.clip(a0, 0, 255).astype(np.uint8)
            alpha = Image.merge("RGB", (Image.fromarray(a0, "L"),) * 3)
            rgb0 = np.asarray(color.convert("RGB")).copy()
            # Where we forced alpha up, keep curtain red if pixel was black.
            need = (a0 > 200) & (rgb0.max(axis=2) < 20)
            rgb0[need] = (160, 25, 40)
            color = Image.fromarray(rgb0, "RGB")
        color, alpha = finish_clear(color, alpha, t_clear)
        # Temporal smooth alpha so matte never slam-opens frame-to-frame.
        a_arr = np.asarray(alpha.convert("L")).astype(np.float32)
        if prev_a is not None:
            a_arr = prev_a * 0.35 + a_arr * 0.65
            a_u8 = np.clip(a_arr, 0, 255).astype(np.uint8)
            alpha = Image.merge("RGB", (Image.fromarray(a_u8, "L"),) * 3)
            # Keep color masked to smoothed alpha.
            rgb_u = np.asarray(color.convert("RGB"), dtype=np.uint8).copy()
            fade = (a_arr / 255.0).astype(np.float32)[..., None]
            rgb_u = np.clip(rgb_u.astype(np.float32) * fade, 0, 255).astype(np.uint8)
            color = Image.fromarray(rgb_u, "RGB")
        prev_a = a_arr
        color.save(color_dir / f"c_{fi + 1:04d}.png")
        alpha.save(alpha_dir / f"a_{fi + 1:04d}.png")
        if fi % 10 == 0 or fi >= N_FRAMES - 12:
            a = np.asarray(alpha.convert("L"))
            cover = float((a > 40).mean())
            left = float((a[:, :80] > 40).mean())
            right = float((a[:, -80:] > 40).mean())
            mean_a = float(a.mean()) / 255.0
            log(
                f"frame {fi + 1}/{N_FRAMES} src={src_i0}+{frac:.2f} "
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
