#!/usr/bin/env python3
"""Generate new CapCut-style In/Out reveal FX: color + alpha matte MP4s.

Unique realistic effects (procedural, no external sprites):
  In:  Cherry Blossom, Soap Bubbles, Gold Confetti
  Out: Ink Splash, Ember Ash, Silk Curtain

Usage:
  .tools_venv/bin/python tool/generate_new_reveal_fx.py
  .tools_venv/bin/python tool/generate_new_reveal_fx.py cherry soap  # subset
"""

from __future__ import annotations

import math
import random
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "assets" / "animations"
WORK_ROOT = ROOT / ".tools_tmp" / "new_reveal_fx"
PY = sys.executable

W, H = 720, 1280
FPS = 24
DURATION = 2.2
N_FRAMES = int(round(DURATION * FPS))


def log(msg: str) -> None:
    print(msg, flush=True)


def sharpen(img: Image.Image) -> Image.Image:
    return img.filter(ImageFilter.UnsharpMask(radius=1.1, percent=130, threshold=2))


def coverage_ratio(alpha_img: Image.Image) -> float:
    a = np.asarray(alpha_img.convert("L"))
    return float((a > 40).mean())


def save_pair(color: Image.Image, color_dir: Path, alpha_dir: Path, fi: int) -> None:
    color = sharpen(color)
    rgb = Image.new("RGB", (W, H), (0, 0, 0))
    a_ch = color.split()[-1]
    rgb.paste(color, mask=a_ch)
    alpha = Image.merge("RGB", (a_ch, a_ch, a_ch))
    rgb.save(color_dir / f"c_{fi + 1:04d}.png")
    alpha.save(alpha_dir / f"a_{fi + 1:04d}.png")


def encode_fx(stem: str, color_dir: Path, alpha_dir: Path, thumb_src: Path) -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    color_mp4 = OUT_DIR / f"{stem}.mp4"
    alpha_mp4 = OUT_DIR / f"{stem}_alpha.mp4"
    thumb = OUT_DIR / f"{stem}_thumb.png"

    common = [
        "-framerate",
        str(FPS),
        "-c:v",
        "libx264",
        "-preset",
        "medium",
        "-crf",
        "17",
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
            *common[2:],
            str(color_mp4),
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
            *common[2:],
            str(alpha_mp4),
        ],
        check=True,
        capture_output=True,
    )
    if thumb_src.exists():
        t = Image.open(thumb_src).resize((180, 320), Image.Resampling.LANCZOS)
        t = ImageEnhance.Sharpness(t).enhance(1.35)
        t.save(thumb)
    log(f"  encoded {stem}.mp4 + alpha + thumb")


def prepare_dirs(name: str) -> tuple[Path, Path]:
    work = WORK_ROOT / name
    color = work / "color"
    alpha = work / "alpha"
    color.mkdir(parents=True, exist_ok=True)
    alpha.mkdir(parents=True, exist_ok=True)
    for p in color.glob("*.png"):
        p.unlink()
    for p in alpha.glob("*.png"):
        p.unlink()
    return color, alpha


# ─── helpers: procedural sprites ─────────────────────────────────────────────


def make_petal(rng: random.Random, size: int, tone: tuple[int, int, int]) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = cy = size / 2
    r = size * 0.42
    # Soft oval petal with tip.
    pts = []
    for i in range(24):
        a = (i / 24) * math.pi * 2
        rr = r * (0.55 + 0.45 * abs(math.cos(a)))
        pts.append((cx + rr * math.cos(a) * 0.72, cy + rr * math.sin(a)))
    base = (
        int(tone[0] * rng.uniform(0.92, 1.05)),
        int(tone[1] * rng.uniform(0.92, 1.05)),
        int(tone[2] * rng.uniform(0.92, 1.05)),
        255,
    )
    d.polygon(pts, fill=base)
    # Highlight
    d.ellipse(
        [cx - r * 0.25, cy - r * 0.35, cx + r * 0.1, cy - r * 0.05],
        fill=(255, 255, 255, 90),
    )
    # Vein
    d.line([(cx, cy - r * 0.55), (cx, cy + r * 0.45)], fill=(180, 80, 110, 80), width=1)
    return img.filter(ImageFilter.GaussianBlur(radius=0.4))


def make_bubble(size: int) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = max(2, size // 16)
    # Soft rim + glass fill
    d.ellipse([pad, pad, size - pad, size - pad], fill=(190, 220, 255, 55))
    d.ellipse(
        [pad, pad, size - pad, size - pad],
        outline=(220, 240, 255, 200),
        width=max(2, size // 28),
    )
    # Specular highlight
    hx0, hy0 = size * 0.22, size * 0.18
    hx1, hy1 = size * 0.48, size * 0.42
    d.ellipse([hx0, hy0, hx1, hy1], fill=(255, 255, 255, 170))
    # Secondary rim glint
    d.arc(
        [pad + 2, pad + 2, size - pad - 2, size - pad - 2],
        start=200,
        end=300,
        fill=(255, 255, 255, 120),
        width=max(1, size // 40),
    )
    return img.filter(ImageFilter.GaussianBlur(radius=0.6))


def make_confetti(rng: random.Random, w: int, h: int) -> Image.Image:
    colors = [
        (212, 175, 55),
        (255, 215, 80),
        (180, 140, 40),
        (255, 240, 160),
        (140, 110, 35),
        (230, 190, 70),
    ]
    c = colors[rng.randrange(len(colors))]
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([0, 0, w - 1, h - 1], radius=max(1, min(w, h) // 5), fill=(*c, 255))
    # Metallic stripe
    d.line([(2, h // 3), (w - 3, h // 3)], fill=(255, 255, 230, 140), width=1)
    d.line([(2, 2 * h // 3), (w - 3, 2 * h // 3)], fill=(120, 90, 30, 90), width=1)
    return img


def make_ember(size: int, hot: bool) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if hot:
        core = (255, 200, 80, 255)
        glow = (255, 90, 20, 160)
    else:
        core = (90, 70, 55, 255)
        glow = (50, 40, 35, 180)
    d.ellipse([0, 0, size - 1, size - 1], fill=glow)
    inset = size // 4
    d.ellipse([inset, inset, size - inset, size - inset], fill=core)
    return img.filter(ImageFilter.GaussianBlur(radius=size * 0.12))


# ─── IN: Cherry Blossom ──────────────────────────────────────────────────────


@dataclass
class PetalParticle:
    sprite: Image.Image
    x: float
    y: float
    rot: float
    spin: float
    sway: float
    delay: float
    speed: float
    scale: float


def gen_cherry_blossom() -> None:
    stem = "fx_05_cherry_blossom"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(77)
    tones = [(255, 182, 193), (255, 160, 180), (255, 200, 210), (240, 140, 165)]
    sprites = [make_petal(rng, s, tones[i % len(tones)]) for i, s in enumerate([48, 64, 80, 96, 112] * 8)]
    petals: list[PetalParticle] = []
    # Dense packed cover grid + jitter (must start near-opaque).
    for gy in range(-2, 26):
        for gx in range(-2, 16):
            sprites_i = rng.randrange(len(sprites))
            petals.append(
                PetalParticle(
                    sprite=sprites[sprites_i],
                    x=gx * 52 + rng.uniform(-14, 14),
                    y=gy * 56 + rng.uniform(-16, 16),
                    rot=rng.uniform(0, 360),
                    spin=rng.uniform(-90, 90),
                    sway=rng.uniform(18, 55),
                    delay=rng.uniform(0.0, 0.55),
                    speed=rng.uniform(380, 720),
                    scale=rng.uniform(1.05, 1.55),
                )
            )
    # Extra fillers for solid cover
    for _ in range(220):
        petals.append(
            PetalParticle(
                sprite=sprites[rng.randrange(len(sprites))],
                x=rng.uniform(-40, W + 40),
                y=rng.uniform(-40, H + 40),
                rot=rng.uniform(0, 360),
                spin=rng.uniform(-100, 100),
                sway=rng.uniform(20, 60),
                delay=rng.uniform(0.0, 0.4),
                speed=rng.uniform(400, 760),
                scale=rng.uniform(1.1, 1.6),
            )
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        for p in petals:
            # Hold cover briefly, then drift up-right and fade.
            if t < 0.85:
                x, y = p.x, p.y
                alpha = 1.0
                rot = p.rot + t * p.spin * 0.15
            else:
                local = max(0.0, t - 0.85 - p.delay * 0.25)
                x = p.x + p.sway * math.sin(local * 3.2) + local * 90
                y = p.y - local * p.speed
                alpha = max(0.0, 1.0 - local / 1.15)
                rot = p.rot + local * p.spin
            if alpha <= 0.02 or y < -180:
                continue
            sp = p.sprite
            if abs(p.scale - 1) > 0.02:
                nw = max(8, int(sp.width * p.scale))
                nh = max(8, int(sp.height * p.scale))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
            sp = sp.rotate(rot, resample=Image.Resampling.BICUBIC, expand=True)
            if alpha < 0.999:
                a = sp.split()[-1].point(lambda v, a=alpha: int(v * a))
                sp.putalpha(a)
            canvas.alpha_composite(sp, (int(x - sp.width / 2), int(y - sp.height / 2)))

        # Ensure full cover early
        if t <= 0.9 and coverage_ratio(canvas.split()[-1]) < 0.995:
            fill_rng = random.Random(fi * 13 + 3)
            for _ in range(90):
                sp = sprites[fill_rng.randrange(len(sprites))]
                sc = fill_rng.uniform(1.2, 1.7)
                nw = max(8, int(sp.width * sc))
                nh = max(8, int(sp.height * sc))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
                sp = sp.rotate(fill_rng.uniform(0, 360), expand=True)
                canvas.alpha_composite(
                    sp,
                    (
                        int(fill_rng.uniform(-40, W - 20)),
                        int(fill_rng.uniform(-40, H - 20)),
                    ),
                )

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")

    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0012.png")


# ─── IN: Soap Bubbles ────────────────────────────────────────────────────────


@dataclass
class BubbleParticle:
    sprite: Image.Image
    x: float
    y: float
    delay: float
    speed: float
    sway: float
    phase: float
    scale: float


def gen_soap_bubbles() -> None:
    stem = "fx_06_soap_bubbles"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(91)
    sizes = [56, 72, 88, 104, 128, 150, 170]
    sprites = {s: make_bubble(s) for s in sizes}
    bubbles: list[BubbleParticle] = []
    for gy in range(-2, 22):
        for gx in range(-2, 14):
            s = sizes[rng.randrange(len(sizes))]
            bubbles.append(
                BubbleParticle(
                    sprite=sprites[s],
                    x=gx * 62 + rng.uniform(-18, 18),
                    y=gy * 68 + rng.uniform(-18, 18),
                    delay=rng.uniform(0.0, 0.5),
                    speed=rng.uniform(280, 560),
                    sway=rng.uniform(25, 70),
                    phase=rng.uniform(0, math.pi * 2),
                    scale=rng.uniform(1.05, 1.35),
                )
            )
    for _ in range(140):
        s = sizes[rng.randrange(len(sizes))]
        bubbles.append(
            BubbleParticle(
                sprite=sprites[s],
                x=rng.uniform(-30, W + 30),
                y=rng.uniform(-30, H + 30),
                delay=rng.uniform(0.0, 0.45),
                speed=rng.uniform(300, 580),
                sway=rng.uniform(30, 80),
                phase=rng.uniform(0, math.pi * 2),
                scale=rng.uniform(1.0, 1.4),
            )
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        for b in bubbles:
            if t < 0.9:
                x = b.x + 4 * math.sin(t * 2 + b.phase)
                y = b.y
                alpha = 1.0
                pop = 1.0
            else:
                local = max(0.0, t - 0.9 - b.delay * 0.2)
                x = b.x + b.sway * math.sin(local * 2.8 + b.phase)
                y = b.y - local * b.speed
                # Pop near end of travel
                life = local / 1.1
                alpha = max(0.0, 1.0 - life)
                pop = 1.0 + 0.35 * max(0.0, life - 0.65)
            if alpha <= 0.02 or y < -200:
                continue
            sp = b.sprite
            sc = b.scale * pop
            if abs(sc - 1) > 0.02:
                nw = max(8, int(sp.width * sc))
                nh = max(8, int(sp.height * sc))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
            if alpha < 0.999:
                a = sp.split()[-1].point(lambda v, a=alpha: int(v * a))
                sp.putalpha(a)
            canvas.alpha_composite(sp, (int(x - sp.width / 2), int(y - sp.height / 2)))

        if t <= 0.95 and coverage_ratio(canvas.split()[-1]) < 0.99:
            fill_rng = random.Random(fi * 17 + 5)
            for _ in range(55):
                s = sizes[fill_rng.randrange(len(sizes))]
                sp = sprites[s]
                canvas.alpha_composite(
                    sp,
                    (
                        int(fill_rng.uniform(-50, W - 20)),
                        int(fill_rng.uniform(-50, H - 20)),
                    ),
                )

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")

    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0010.png")


# ─── IN: Gold Confetti ───────────────────────────────────────────────────────


@dataclass
class ConfettiParticle:
    sprite: Image.Image
    x: float
    y: float
    rot: float
    spin: float
    delay: float
    vx: float
    vy: float
    scale: float


def gen_gold_confetti() -> None:
    stem = "fx_07_gold_confetti"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(55)
    sprites = [
        make_confetti(rng, w, h)
        for w, h in [(28, 14), (36, 16), (42, 18), (50, 22), (24, 24), (32, 32)] * 6
    ]
    bits: list[ConfettiParticle] = []
    for gy in range(-2, 34):
        for gx in range(-2, 24):
            bits.append(
                ConfettiParticle(
                    sprite=sprites[rng.randrange(len(sprites))],
                    x=gx * 36 + rng.uniform(-8, 8),
                    y=gy * 42 + rng.uniform(-10, 10),
                    rot=rng.uniform(0, 360),
                    spin=rng.uniform(-220, 220),
                    delay=rng.uniform(0.0, 0.5),
                    vx=rng.uniform(-180, 180),
                    vy=rng.uniform(-520, -260),
                    scale=rng.uniform(1.15, 1.7),
                )
            )
    for _ in range(280):
        bits.append(
            ConfettiParticle(
                sprite=sprites[rng.randrange(len(sprites))],
                x=rng.uniform(-20, W + 20),
                y=rng.uniform(-20, H + 20),
                rot=rng.uniform(0, 360),
                spin=rng.uniform(-240, 240),
                delay=rng.uniform(0.0, 0.4),
                vx=rng.uniform(-200, 200),
                vy=rng.uniform(-560, -280),
                scale=rng.uniform(1.1, 1.75),
            )
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        for c in bits:
            if t < 0.9:
                x, y = c.x, c.y
                rot = c.rot + t * c.spin * 0.1
                alpha = 1.0
            else:
                local = max(0.0, t - 0.9 - c.delay * 0.2)
                x = c.x + c.vx * local
                y = c.y + c.vy * local + 180 * local * local
                rot = c.rot + local * c.spin
                alpha = max(0.0, 1.0 - local / 1.1)
            if alpha <= 0.02 or y < -120 or y > H + 160:
                continue
            sp = c.sprite
            if abs(c.scale - 1) > 0.02:
                nw = max(4, int(sp.width * c.scale))
                nh = max(4, int(sp.height * c.scale))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
            sp = sp.rotate(rot, resample=Image.Resampling.BICUBIC, expand=True)
            if alpha < 0.999:
                a = sp.split()[-1].point(lambda v, a=alpha: int(v * a))
                sp.putalpha(a)
            canvas.alpha_composite(sp, (int(x - sp.width / 2), int(y - sp.height / 2)))

        if t <= 0.95 and coverage_ratio(canvas.split()[-1]) < 0.995:
            fill_rng = random.Random(fi * 19 + 9)
            for _ in range(120):
                sp = sprites[fill_rng.randrange(len(sprites))]
                sc = fill_rng.uniform(1.3, 1.9)
                nw = max(4, int(sp.width * sc))
                nh = max(4, int(sp.height * sc))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
                sp = sp.rotate(fill_rng.uniform(0, 360), expand=True)
                canvas.alpha_composite(
                    sp,
                    (
                        int(fill_rng.uniform(-20, W - 10)),
                        int(fill_rng.uniform(-20, H - 10)),
                    ),
                )

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")

    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0012.png")


# ─── OUT: Ink Splash (clear → cover) ─────────────────────────────────────────


@dataclass
class InkBlob:
    x: float
    y: float
    r: float
    delay: float
    grow: float
    color: tuple[int, int, int]


def gen_ink_splash() -> None:
    stem = "fx_out_05_ink_splash"
    log(f"=== {stem} (Out) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(33)
    blobs: list[InkBlob] = []
    palette = [
        (12, 12, 18),
        (20, 18, 28),
        (8, 10, 22),
        (30, 20, 40),
        (15, 25, 35),
    ]
    # Central splash + satellites
    for _ in range(28):
        blobs.append(
            InkBlob(
                x=rng.uniform(W * 0.15, W * 0.85),
                y=rng.uniform(H * 0.1, H * 0.9),
                r=rng.uniform(40, 160),
                delay=rng.uniform(0.0, 0.7),
                grow=rng.uniform(1.6, 3.2),
                color=palette[rng.randrange(len(palette))],
            )
        )
    for _ in range(40):
        blobs.append(
            InkBlob(
                x=rng.uniform(-40, W + 40),
                y=rng.uniform(-40, H + 40),
                r=rng.uniform(20, 90),
                delay=rng.uniform(0.2, 1.0),
                grow=rng.uniform(1.4, 2.8),
                color=palette[rng.randrange(len(palette))],
            )
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        d = ImageDraw.Draw(canvas)
        for b in blobs:
            local = max(0.0, t - 0.15 - b.delay)
            if local <= 0:
                continue
            # Ease grow then settle opaque
            p = min(1.0, local / 0.85)
            ease = 1 - (1 - p) ** 3
            rad = b.r * (0.2 + b.grow * ease)
            alpha = int(255 * min(1.0, 0.35 + ease * 0.75))
            # Irregular blot: main + drips
            col = (*b.color, alpha)
            d.ellipse([b.x - rad, b.y - rad * 0.85, b.x + rad, b.y + rad * 0.95], fill=col)
            for k in range(3):
                ang = (k / 3) * math.pi * 2 + b.delay
                dx = math.cos(ang) * rad * 0.55
                dy = math.sin(ang) * rad * 0.55
                rr = rad * 0.35
                d.ellipse(
                    [b.x + dx - rr, b.y + dy - rr, b.x + dx + rr, b.y + dy + rr],
                    fill=col,
                )
        # Soften edges for ink feel
        if t > 0.2:
            canvas = canvas.filter(ImageFilter.GaussianBlur(radius=1.2))
        # Late frames: force near-full cover
        if t >= 1.7:
            overlay = Image.new("RGBA", (W, H), (10, 10, 16, int(220 * min(1.0, (t - 1.7) / 0.45))))
            canvas = Image.alpha_composite(canvas, overlay)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")

    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0040.png")


# ─── OUT: Ember Ash ──────────────────────────────────────────────────────────


@dataclass
class EmberParticle:
    sprite: Image.Image
    x: float
    start_y: float
    delay: float
    speed: float
    sway: float
    phase: float
    scale: float


def gen_ember_ash() -> None:
    stem = "fx_out_06_ember_ash"
    log(f"=== {stem} (Out) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(44)
    hot = [make_ember(s, True) for s in (10, 14, 18, 24, 30)]
    cool = [make_ember(s, False) for s in (12, 16, 22, 28, 36)]
    embers: list[EmberParticle] = []
    for _ in range(420):
        use_hot = rng.random() < 0.55
        sprite = (hot if use_hot else cool)[rng.randrange(5)]
        embers.append(
            EmberParticle(
                sprite=sprite,
                x=rng.uniform(-20, W + 20),
                start_y=rng.uniform(-H * 0.4, -20),
                delay=rng.uniform(0.0, 1.1),
                speed=rng.uniform(380, 780),
                sway=rng.uniform(20, 80),
                phase=rng.uniform(0, math.pi * 2),
                scale=rng.uniform(0.8, 1.4),
            )
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        # Warm haze builds as cover approaches
        haze_a = int(max(0, min(160, (t - 0.6) * 140)))
        if haze_a > 0:
            haze = Image.new("RGBA", (W, H), (40, 18, 8, haze_a))
            canvas = Image.alpha_composite(canvas, haze)

        for e in embers:
            local = max(0.0, t - 0.1 - e.delay)
            if local <= 0:
                continue
            x = e.x + e.sway * math.sin(local * 3.0 + e.phase)
            y = e.start_y + local * e.speed
            # Settle near bottom as ash layer
            settle = min(1.0, max(0.0, (y - H * 0.55) / (H * 0.5)))
            alpha = min(1.0, 0.35 + local * 0.9) * (0.55 + 0.45 * settle)
            if y > H + 40:
                # Pile as residual ash near bottom
                y = H - rng.uniform(8, 90)
                alpha = min(1.0, alpha + 0.25)
            sp = e.sprite
            if abs(e.scale - 1) > 0.02:
                nw = max(4, int(sp.width * e.scale))
                nh = max(4, int(sp.height * e.scale))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
            if alpha < 0.999:
                a = sp.split()[-1].point(lambda v, a=alpha: int(v * a))
                sp.putalpha(a)
            canvas.alpha_composite(sp, (int(x - sp.width / 2), int(y - sp.height / 2)))

        if t >= 1.65:
            cover = Image.new(
                "RGBA",
                (W, H),
                (28, 16, 10, int(210 * min(1.0, (t - 1.65) / 0.5))),
            )
            canvas = Image.alpha_composite(canvas, cover)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")

    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0042.png")


# ─── OUT: Silk Curtain ───────────────────────────────────────────────────────


def gen_silk_curtain() -> None:
    stem = "fx_out_07_silk_curtain"
    log(f"=== {stem} (Out) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(19)
    # Precompute vertical silk folds (left & right panels)
    folds_l = [rng.uniform(0.7, 1.3) for _ in range(18)]
    folds_r = [rng.uniform(0.7, 1.3) for _ in range(18)]
    base_l = (160, 40, 70)
    base_r = (120, 30, 90)

    for fi in range(N_FRAMES):
        t = fi / FPS
        # 0 → panels offscreen; 1 → meet at center
        p = min(1.0, max(0.0, (t - 0.1) / 1.7))
        ease = 1 - (1 - p) ** 2.4
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        arr = np.zeros((H, W, 4), dtype=np.uint8)

        left_edge = int(-W * 0.55 + ease * W * 0.55)
        right_edge = int(W + W * 0.55 - ease * W * 0.55)
        meet = W // 2

        # Draw left panel
        x1 = max(0, left_edge)
        x2 = min(meet + 8, left_edge + int(W * 0.58))
        if x2 > x1:
            xs = np.arange(x1, x2)
            # fold shading across width
            u = (xs - left_edge) / max(1, (x2 - left_edge))
            fold = np.zeros_like(u)
            for i, amp in enumerate(folds_l):
                fold += amp * np.sin((u * math.pi * 2 * (i + 1) * 0.55) + i)
            fold = (fold - fold.min()) / max(1e-6, fold.max() - fold.min())
            shade = 0.55 + 0.45 * fold
            for c_i, c in enumerate(base_l):
                arr[:, x1:x2, c_i] = np.clip(c * shade[None, :], 0, 255).astype(np.uint8)
            arr[:, x1:x2, 3] = 255
            # Soft leading edge
            edge_w = min(24, x2 - x1)
            if edge_w > 0:
                ramp = np.linspace(0.35, 1.0, edge_w)
                arr[:, x2 - edge_w : x2, 3] = (255 * ramp).astype(np.uint8)

        # Draw right panel
        x1 = max(meet - 8, right_edge - int(W * 0.58))
        x2 = min(W, right_edge)
        if x2 > x1:
            xs = np.arange(x1, x2)
            u = (right_edge - xs) / max(1, (x2 - x1))
            fold = np.zeros_like(u, dtype=np.float64)
            for i, amp in enumerate(folds_r):
                fold += amp * np.sin((u * math.pi * 2 * (i + 1) * 0.55) + i + 1.7)
            fold = (fold - fold.min()) / max(1e-6, fold.max() - fold.min())
            shade = 0.55 + 0.45 * fold
            for c_i, c in enumerate(base_r):
                arr[:, x1:x2, c_i] = np.clip(c * shade[None, :], 0, 255).astype(np.uint8)
            arr[:, x1:x2, 3] = 255
            edge_w = min(24, x2 - x1)
            if edge_w > 0:
                ramp = np.linspace(1.0, 0.35, edge_w)
                arr[:, x1 : x1 + edge_w, 3] = (255 * ramp).astype(np.uint8)

        canvas = Image.fromarray(arr, "RGBA")
        # Fabric grain
        if p > 0.05:
            noise = (np.random.RandomState(fi + 3).rand(H, W) * 18).astype(np.float32)
            a = np.asarray(canvas).astype(np.float32)
            mask = a[..., 3] > 0
            for c in range(3):
                a[..., c][mask] = np.clip(a[..., c][mask] + noise[mask] - 9, 0, 255)
            canvas = Image.fromarray(a.astype(np.uint8), "RGBA")
            canvas = canvas.filter(ImageFilter.GaussianBlur(radius=0.5))

        if t >= 1.85:
            full = Image.new(
                "RGBA",
                (W, H),
                (90, 25, 55, int(230 * min(1.0, (t - 1.85) / 0.3))),
            )
            canvas = Image.alpha_composite(canvas, full)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")

    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0036.png")


GENERATORS = {
    "cherry": gen_cherry_blossom,
    "soap": gen_soap_bubbles,
    "confetti": gen_gold_confetti,
    "ink": gen_ink_splash,
    "ember": gen_ember_ash,
    "silk": gen_silk_curtain,
}


def main() -> None:
    keys = sys.argv[1:] or list(GENERATORS.keys())
    for k in keys:
        if k not in GENERATORS:
            raise SystemExit(f"Unknown effect '{k}'. Choose from: {', '.join(GENERATORS)}")
        GENERATORS[k]()
    log("ALL DONE")


if __name__ == "__main__":
    main()
