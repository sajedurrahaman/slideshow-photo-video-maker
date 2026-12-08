#!/usr/bin/env python3
"""Original CapCut-trending-inspired In FX (procedural cover → clear).

Produces color + alpha matte MP4s at 720×1280 for ClipCraft In tab.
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
WORK_ROOT = ROOT / ".tools_tmp" / "trending_in_fx"

W, H = 720, 1280
FPS = 24
DURATION = 2.2
N_FRAMES = int(round(DURATION * FPS))
CX, CY = W / 2, H / 2


def log(msg: str) -> None:
    print(msg, flush=True)


def sharpen(img: Image.Image) -> Image.Image:
    return img.filter(ImageFilter.UnsharpMask(radius=1.0, percent=120, threshold=2))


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
    common = ["-c:v", "libx264", "-preset", "medium", "-crf", "17", "-pix_fmt", "yuv444p", "-an"]
    for kind, src in (("color", color_dir / "c_%04d.png"), ("alpha", alpha_dir / "a_%04d.png")):
        out = OUT_DIR / (f"{stem}.mp4" if kind == "color" else f"{stem}_alpha.mp4")
        subprocess.run(
            ["ffmpeg", "-y", "-framerate", str(FPS), "-i", str(src), *common, str(out)],
            check=True,
            capture_output=True,
        )
    if thumb_src.exists():
        t = Image.open(thumb_src).resize((180, 320), Image.Resampling.LANCZOS)
        ImageEnhance.Sharpness(t).enhance(1.35).save(OUT_DIR / f"{stem}_thumb.png")
    log(f"  encoded {stem}.mp4 + alpha + thumb")


def prepare_dirs(name: str) -> tuple[Path, Path]:
    work = WORK_ROOT / name
    color, alpha = work / "color", work / "alpha"
    color.mkdir(parents=True, exist_ok=True)
    alpha.mkdir(parents=True, exist_ok=True)
    for p in color.glob("*.png"):
        p.unlink()
    for p in alpha.glob("*.png"):
        p.unlink()
    return color, alpha


def ease_out(p: float, power: float = 2.2) -> float:
    p = max(0.0, min(1.0, p))
    return 1.0 - (1.0 - p) ** power


def ease_in_out(p: float) -> float:
    p = max(0.0, min(1.0, p))
    return p * p * (3.0 - 2.0 * p)


# ─── sprites ─────────────────────────────────────────────────────────────────


def make_spark(size: int, rgb: tuple[int, int, int]) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    c = size / 2
    r = size * 0.18
    d.ellipse([c - r, c - r, c + r, c + r], fill=(*rgb, 255))
    arm = size * 0.46
    for a in (0, 45, 90, 135):
        rad = math.radians(a)
        x0 = c + math.cos(rad) * r * 0.3
        y0 = c + math.sin(rad) * r * 0.3
        x1 = c + math.cos(rad) * arm
        y1 = c + math.sin(rad) * arm
        d.line([(x0, y0), (x1, y1)], fill=(*rgb, 220), width=max(1, size // 14))
        x2 = c - math.cos(rad) * arm
        y2 = c - math.sin(rad) * arm
        d.line([(x0, y0), (x2, y2)], fill=(*rgb, 220), width=max(1, size // 14))
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([2, 2, size - 3, size - 3], fill=(*rgb, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=size * 0.22))
    return Image.alpha_composite(glow, img.filter(ImageFilter.GaussianBlur(radius=0.4)))


def make_rose_petal(rng: random.Random, size: int) -> Image.Image:
    tones = [(190, 30, 55), (220, 40, 70), (160, 20, 45), (240, 70, 95)]
    tone = tones[rng.randrange(len(tones))]
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = cy = size / 2
    pts = []
    for i in range(28):
        a = (i / 28) * math.pi * 2
        rr = size * 0.42 * (0.5 + 0.5 * abs(math.cos(a * 0.5)))
        pts.append((cx + rr * math.cos(a) * 0.7, cy + rr * math.sin(a)))
    d.polygon(pts, fill=(*tone, 255))
    d.ellipse([cx - size * 0.12, cy - size * 0.28, cx + size * 0.08, cy - size * 0.08], fill=(255, 200, 210, 90))
    return img.filter(ImageFilter.GaussianBlur(radius=0.5))


def make_fireball(size: int) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # Outer glow → core
    layers = [
        (0.98, (255, 80, 10, 50)),
        (0.72, (255, 120, 20, 120)),
        (0.48, (255, 180, 40, 200)),
        (0.22, (255, 255, 220, 255)),
    ]
    c = size / 2
    for frac, col in layers:
        r = size * frac / 2
        d.ellipse([c - r, c - r, c + r, c + r], fill=col)
    return img.filter(ImageFilter.GaussianBlur(radius=size * 0.08))


def make_ice_spike(h: int, w: int) -> Image.Image:
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    tip = [(w // 2, 0), (w - 1, h - 1), (0, h - 1)]
    d.polygon(tip, fill=(180, 220, 255, 230))
    d.line([(w // 2, 2), (w // 2, h - 4)], fill=(255, 255, 255, 160), width=max(1, w // 5))
    return img.filter(ImageFilter.GaussianBlur(radius=0.6))


# ─── 1) Passing Light ────────────────────────────────────────────────────────


def gen_passing_light() -> None:
    stem = "fx_09_passing_light"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        # Opaque dark cover that clears as light passes.
        cover_a = int(255 * (1.0 - ease_out(max(0.0, (u - 0.15) / 0.75), 2.6)))
        if cover_a > 0:
            cover = Image.new("RGBA", (W, H), (8, 10, 18, cover_a))
            canvas = Image.alpha_composite(canvas, cover)

        # Sweeping horizontal light band.
        band_x = -W * 0.4 + ease_in_out(min(1.0, u / 0.85)) * (W * 1.8)
        band = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        bd = ImageDraw.Draw(band)
        for i, (spread, a) in enumerate([(180, 40), (90, 90), (40, 160), (14, 230)]):
            x0 = band_x - spread
            x1 = band_x + spread
            col = (200 + i * 15, 230, 255, a)
            bd.rectangle([x0, 0, x1, H], fill=col)
        # Soft vertical falloff so edges feel like a lens flare sheet.
        band = band.filter(ImageFilter.GaussianBlur(radius=18))
        # Diagonal streak accents
        streak = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        sd = ImageDraw.Draw(streak)
        for k in range(-3, 4):
            y = H * 0.5 + k * 90
            sd.line([(band_x - 220, y - 40), (band_x + 220, y + 40)], fill=(255, 255, 255, 70), width=3)
        streak = streak.filter(ImageFilter.GaussianBlur(radius=4))
        canvas = Image.alpha_composite(canvas, band)
        canvas = Image.alpha_composite(canvas, streak)

        # Late residual fade
        if u > 0.88:
            fade = (u - 0.88) / 0.12
            a = canvas.split()[-1].point(lambda v, f=fade: int(v * (1.0 - f)))
            canvas.putalpha(a)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")
    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0010.png")


# ─── 2) Magic Sparkles ───────────────────────────────────────────────────────


@dataclass
class SparkPart:
    sprite: Image.Image
    x: float
    y: float
    delay: float
    speed: float
    drift: float
    phase: float
    scale: float


def gen_magic_sparkles() -> None:
    stem = "fx_10_magic_sparkles"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(21)
    pinks = [(255, 90, 180), (255, 140, 210), (255, 60, 140), (255, 200, 230), (220, 80, 255)]
    sprites = [make_spark(s, pinks[i % len(pinks)]) for i, s in enumerate([18, 24, 30, 36, 44, 52] * 6)]
    parts: list[SparkPart] = []
    for gy in range(-1, 28):
        for gx in range(-1, 18):
            parts.append(
                SparkPart(
                    sprite=sprites[rng.randrange(len(sprites))],
                    x=gx * 46 + rng.uniform(-12, 12),
                    y=gy * 50 + rng.uniform(-14, 14),
                    delay=rng.uniform(0.0, 0.45),
                    speed=rng.uniform(260, 620),
                    drift=rng.uniform(30, 90),
                    phase=rng.uniform(0, math.pi * 2),
                    scale=rng.uniform(0.85, 1.45),
                )
            )
    for _ in range(180):
        parts.append(
            SparkPart(
                sprite=sprites[rng.randrange(len(sprites))],
                x=rng.uniform(-30, W + 30),
                y=rng.uniform(-30, H + 30),
                delay=rng.uniform(0.0, 0.35),
                speed=rng.uniform(300, 700),
                drift=rng.uniform(20, 100),
                phase=rng.uniform(0, math.pi * 2),
                scale=rng.uniform(0.9, 1.5),
            )
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        u = fi / max(1, N_FRAMES - 1)
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        # Soft magenta veil for solid start cover
        veil_a = int(200 * (1.0 - ease_out(max(0.0, (u - 0.05) / 0.7), 2.4)))
        if veil_a > 0:
            veil = Image.new("RGBA", (W, H), (40, 8, 30, veil_a))
            canvas = Image.alpha_composite(canvas, veil)

        for p in parts:
            local = max(0.0, t - 0.05 - p.delay)
            leave = ease_out(min(1.0, local / 1.55), 2.0)
            x = p.x + math.sin(local * 3.2 + p.phase) * p.drift * (0.3 + leave)
            y = p.y - leave * p.speed
            # Also expand slightly outward
            x += (x - CX) * leave * 0.35
            y += (y - CY) * leave * 0.15
            alpha = max(0.0, 1.0 - leave * 1.05)
            if alpha < 0.02:
                continue
            sp = p.sprite
            if abs(p.scale - 1) > 0.02:
                nw = max(4, int(sp.width * p.scale))
                nh = max(4, int(sp.height * p.scale))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
            if alpha < 0.999:
                a = sp.split()[-1].point(lambda v, a=alpha: int(v * a))
                sp = sp.copy()
                sp.putalpha(a)
            canvas.alpha_composite(sp, (int(x - sp.width / 2), int(y - sp.height / 2)))

        if u > 0.9:
            fade = (u - 0.9) / 0.1
            a = canvas.split()[-1].point(lambda v, f=fade: int(v * (1.0 - f)))
            canvas.putalpha(a)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")
    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0008.png")


# ─── 3) Twin Fireballs ───────────────────────────────────────────────────────


def gen_twin_fireballs() -> None:
    stem = "fx_11_twin_fireballs"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    ball = make_fireball(96)
    trail_sprites = [make_fireball(s) for s in (28, 36, 48, 64)]

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))

        # Dark warm cover clears after the crossing
        cover_a = int(255 * (1.0 - ease_out(max(0.0, (u - 0.25) / 0.65), 2.5)))
        if cover_a > 0:
            canvas = Image.alpha_composite(canvas, Image.new("RGBA", (W, H), (25, 8, 4, cover_a)))

        # Two fireballs cross diagonally
        p = ease_in_out(min(1.0, u / 0.7))
        # Ball A: top-left → bottom-right
        ax = -80 + p * (W + 160)
        ay = -60 + p * (H + 120)
        # Ball B: top-right → bottom-left
        bx = W + 80 - p * (W + 160)
        by = -60 + p * (H + 120)

        for (x, y), sign in (((ax, ay), 1), ((bx, by), -1)):
            # Trail particles behind
            for k in range(14):
                back = k * 18
                tx = x - sign * back * 0.85
                ty = y - back * 0.55
                sp = trail_sprites[k % len(trail_sprites)]
                fade = max(0.0, 1.0 - k / 14) * (1.0 - abs(u - 0.35) * 0.5)
                fade = max(0.0, min(1.0, fade))
                if fade < 0.05:
                    continue
                s = sp.copy()
                a = s.split()[-1].point(lambda v, f=fade: int(v * f * 0.85))
                s.putalpha(a)
                canvas.alpha_composite(s, (int(tx - s.width / 2), int(ty - s.height / 2)))
            b = ball.copy()
            ba = max(0.0, 1.0 - max(0.0, (u - 0.55) / 0.35))
            if ba > 0.02:
                a = b.split()[-1].point(lambda v, f=ba: int(v * f))
                b.putalpha(a)
                canvas.alpha_composite(b, (int(x - b.width / 2), int(y - b.height / 2)))

        # Impact flash near center around mid
        if 0.28 < u < 0.55:
            flash_p = 1.0 - abs(u - 0.4) / 0.15
            flash = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            fd = ImageDraw.Draw(flash)
            r = 40 + flash_p * 180
            fd.ellipse([CX - r, CY - r, CX + r, CY + r], fill=(255, 200, 80, int(120 * flash_p)))
            flash = flash.filter(ImageFilter.GaussianBlur(radius=28))
            canvas = Image.alpha_composite(canvas, flash)

        if u > 0.9:
            fade = (u - 0.9) / 0.1
            a = canvas.split()[-1].point(lambda v, f=fade: int(v * (1.0 - f)))
            canvas.putalpha(a)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")
    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0016.png")


# ─── 4) Rose Scatter ─────────────────────────────────────────────────────────


@dataclass
class RosePart:
    sprite: Image.Image
    x: float
    y: float
    rot: float
    spin: float
    delay: float
    speed: float
    scale: float
    angle: float


def gen_rose_scatter() -> None:
    stem = "fx_12_rose_scatter"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(63)
    sprites = [make_rose_petal(rng, s) for s in [40, 52, 64, 76, 88] * 10]
    parts: list[RosePart] = []
    for gy in range(-3, 28):
        for gx in range(-3, 18):
            parts.append(
                RosePart(
                    sprite=sprites[rng.randrange(len(sprites))],
                    x=gx * 44 + rng.uniform(-12, 12),
                    y=gy * 48 + rng.uniform(-14, 14),
                    rot=rng.uniform(0, 360),
                    spin=rng.uniform(-140, 140),
                    delay=rng.uniform(0.0, 0.5),
                    speed=rng.uniform(420, 820),
                    scale=rng.uniform(1.15, 1.7),
                    angle=rng.uniform(0, math.pi * 2),
                )
            )
    for _ in range(320):
        parts.append(
            RosePart(
                sprite=sprites[rng.randrange(len(sprites))],
                x=rng.uniform(-40, W + 40),
                y=rng.uniform(-40, H + 40),
                rot=rng.uniform(0, 360),
                spin=rng.uniform(-160, 160),
                delay=rng.uniform(0.0, 0.4),
                speed=rng.uniform(450, 860),
                scale=rng.uniform(1.2, 1.75),
                angle=rng.uniform(0, math.pi * 2),
            )
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        u = fi / max(1, N_FRAMES - 1)
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        for p in parts:
            local = max(0.0, t - 0.08 - p.delay)
            leave = ease_out(min(1.0, local / 1.5), 2.1)
            dist = leave * p.speed
            x = p.x + math.cos(p.angle) * dist
            y = p.y + math.sin(p.angle) * dist * 0.85 - leave * 80
            rot = p.rot + p.spin * leave
            alpha = max(0.0, 1.0 - leave * 1.08)
            if alpha < 0.02:
                continue
            sp = p.sprite.rotate(rot, resample=Image.Resampling.BILINEAR, expand=True)
            if abs(p.scale - 1) > 0.02:
                nw = max(4, int(sp.width * p.scale))
                nh = max(4, int(sp.height * p.scale))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
            if alpha < 0.999:
                a = sp.split()[-1].point(lambda v, a=alpha: int(v * a))
                sp.putalpha(a)
            canvas.alpha_composite(sp, (int(x - sp.width / 2), int(y - sp.height / 2)))

        if u > 0.9:
            fade = (u - 0.9) / 0.1
            a = canvas.split()[-1].point(lambda v, f=fade: int(v * (1.0 - f)))
            canvas.putalpha(a)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")
    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0006.png")


# ─── 5) Star Burst ───────────────────────────────────────────────────────────


def star_mask(progress: float) -> Image.Image:
    """White star hole grows; used to punch transparency into cover."""
    img = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(img)
    # Scale from tiny to oversized so edges clear fully
    scale = 0.02 + progress * 2.4
    r_outer = min(W, H) * 0.28 * scale
    r_inner = r_outer * 0.42
    pts = []
    for i in range(10):
        ang = -math.pi / 2 + i * math.pi / 5
        r = r_outer if i % 2 == 0 else r_inner
        pts.append((CX + r * math.cos(ang), CY + r * math.sin(ang)))
    d.polygon(pts, fill=255)
    # Soft edge
    return img.filter(ImageFilter.GaussianBlur(radius=max(1, int(6 + progress * 10))))


def gen_star_burst() -> None:
    stem = "fx_13_star_burst"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(9)
    sparks = [make_spark(s, c) for s, c in [
        (20, (255, 220, 120)), (28, (120, 180, 255)), (24, (255, 120, 160)),
        (32, (255, 255, 200)), (22, (180, 140, 255)),
    ] * 4]

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        # Cosmic cover
        arr = np.zeros((H, W, 4), dtype=np.uint8)
        # Deep space gradient
        yy = np.linspace(0, 1, H)[:, None]
        arr[..., 0] = (18 + yy * 40).astype(np.uint8)
        arr[..., 1] = (10 + yy * 20).astype(np.uint8)
        arr[..., 2] = (48 + yy * 70).astype(np.uint8)
        arr[..., 3] = 255

        # Punch expanding star hole (+ circular wipe so corners clear too).
        hole_p = ease_out(min(1.0, max(0.0, (u - 0.02) / 0.78)), 2.1)
        mask = np.asarray(star_mask(hole_p)).astype(np.float32) / 255.0
        yy, xx = np.mgrid[0:H, 0:W]
        dist = np.sqrt((xx - CX) ** 2 + (yy - CY) ** 2)
        circ_r = hole_p * math.hypot(W, H) * 0.72
        circ = np.clip((circ_r - dist) / max(1.0, 40.0 + hole_p * 60.0), 0.0, 1.0)
        clear = np.maximum(mask, circ * hole_p)
        arr[..., 3] = (arr[..., 3].astype(np.float32) * (1.0 - clear)).astype(np.uint8)
        # Color rings on star edge
        edge = np.clip(mask * 4.0 * (1.0 - mask) * 4.0, 0, 1)
        arr[..., 0] = np.clip(arr[..., 0] + edge * 180, 0, 255).astype(np.uint8)
        arr[..., 1] = np.clip(arr[..., 1] + edge * 90, 0, 255).astype(np.uint8)
        arr[..., 2] = np.clip(arr[..., 2] + edge * 40, 0, 255).astype(np.uint8)

        canvas = Image.fromarray(arr, "RGBA")

        # Orbiting sparkles
        for i, sp in enumerate(sparks):
            ang = t * (1.4 + (i % 5) * 0.2) + i
            rad = 40 + hole_p * (180 + (i % 7) * 25)
            x = CX + math.cos(ang) * rad
            y = CY + math.sin(ang) * rad * 1.15
            alpha = max(0.0, 1.0 - hole_p * 1.05) * (0.4 + 0.6 * ((i * 17) % 10) / 10)
            if alpha < 0.05:
                continue
            s = sp.copy()
            a = s.split()[-1].point(lambda v, a=alpha: int(v * a))
            s.putalpha(a)
            canvas.alpha_composite(s, (int(x - s.width / 2), int(y - s.height / 2)))

        if u > 0.85:
            fade = (u - 0.85) / 0.15
            a = canvas.split()[-1].point(lambda v, f=fade: int(v * (1.0 - f)))
            canvas.putalpha(a)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")
    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0012.png")


# ─── 6) Sparkle Swirl ────────────────────────────────────────────────────────


def gen_sparkle_swirl() -> None:
    stem = "fx_14_sparkle_swirl"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(41)
    golds = [(255, 215, 80), (255, 240, 160), (230, 170, 50), (255, 190, 100)]
    sprites = [make_spark(s, golds[i % len(golds)]) for i, s in enumerate([16, 22, 28, 34, 42] * 8)]

    # Spiral particle seeds
    seeds = []
    for i in range(520):
        seeds.append(
            {
                "sprite": sprites[rng.randrange(len(sprites))],
                "theta0": rng.uniform(0, math.pi * 2),
                "r0": rng.uniform(10, 60),
                "twist": rng.uniform(2.2, 4.5),
                "delay": rng.uniform(0.0, 0.55),
                "scale": rng.uniform(0.8, 1.4),
                "arm": rng.randrange(3),
            }
        )

    for fi in range(N_FRAMES):
        t = fi / FPS
        u = fi / max(1, N_FRAMES - 1)
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))

        # Warm dark veil
        veil_a = int(210 * (1.0 - ease_out(max(0.0, (u - 0.08) / 0.72), 2.4)))
        if veil_a > 0:
            canvas = Image.alpha_composite(canvas, Image.new("RGBA", (W, H), (28, 16, 6, veil_a)))

        open_p = ease_out(min(1.0, max(0.0, (u - 0.05) / 0.85)), 2.0)
        for s in seeds:
            local = max(0.0, t - 0.05 - s["delay"])
            leave = ease_out(min(1.0, local / 1.6), 2.0)
            theta = s["theta0"] + s["arm"] * (math.pi * 2 / 3) + leave * s["twist"] * math.pi
            radius = s["r0"] + leave * (220 + s["arm"] * 40) + open_p * 80
            x = CX + math.cos(theta) * radius
            y = CY + math.sin(theta) * radius * 1.25
            alpha = max(0.0, 1.0 - leave * 1.05)
            if alpha < 0.03:
                continue
            sp = s["sprite"]
            if abs(s["scale"] - 1) > 0.02:
                nw = max(4, int(sp.width * s["scale"]))
                nh = max(4, int(sp.height * s["scale"]))
                sp = sp.resize((nw, nh), Image.Resampling.BILINEAR)
            else:
                sp = sp.copy()
            a = sp.split()[-1].point(lambda v, a=alpha: int(v * a))
            sp.putalpha(a)
            canvas.alpha_composite(sp, (int(x - sp.width / 2), int(y - sp.height / 2)))

        if u > 0.9:
            fade = (u - 0.9) / 0.1
            a = canvas.split()[-1].point(lambda v, f=fade: int(v * (1.0 - f)))
            canvas.putalpha(a)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")
    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0010.png")


# ─── 7) Frost Spikes ─────────────────────────────────────────────────────────


def gen_frost_spikes() -> None:
    stem = "fx_15_frost_spikes"
    log(f"=== {stem} (In) ===")
    color_dir, alpha_dir = prepare_dirs(stem)
    rng = random.Random(55)
    spikes = []
    for _ in range(90):
        h = rng.randint(120, 340)
        w = rng.randint(18, 48)
        side = rng.choice(["top", "bottom", "left", "right"])
        spikes.append(
            {
                "img": make_ice_spike(h, w),
                "side": side,
                "pos": rng.uniform(0.0, 1.0),
                "delay": rng.uniform(0.0, 0.5),
                "rot": rng.uniform(-25, 25),
            }
        )
    # Extra frost dust
    dust = [make_spark(s, (200, 230, 255)) for s in (14, 18, 22, 28)]

    for fi in range(N_FRAMES):
        t = fi / FPS
        u = fi / max(1, N_FRAMES - 1)
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))

        frost_a = int(190 * (1.0 - ease_out(max(0.0, (u - 0.1) / 0.7), 2.3)))
        if frost_a > 0:
            canvas = Image.alpha_composite(canvas, Image.new("RGBA", (W, H), (200, 220, 240, frost_a)))

        retract = ease_out(min(1.0, max(0.0, (u - 0.08) / 0.8)), 2.2)
        for s in spikes:
            local = max(0.0, retract - s["delay"] * 0.3)
            inset = local * 420  # pull off-screen
            img = s["img"].rotate(s["rot"], expand=True, resample=Image.Resampling.BILINEAR)
            alpha = max(0.0, 1.0 - local * 1.05)
            if alpha < 0.03:
                continue
            a = img.split()[-1].point(lambda v, a=alpha: int(v * a))
            img.putalpha(a)
            if s["side"] == "top":
                x = int(s["pos"] * W - img.width / 2)
                y = int(-20 - inset)
            elif s["side"] == "bottom":
                x = int(s["pos"] * W - img.width / 2)
                y = int(H - img.height + 20 + inset)
                img = img.rotate(180, expand=True)
            elif s["side"] == "left":
                x = int(-20 - inset)
                y = int(s["pos"] * H - img.height / 2)
                img = img.rotate(90, expand=True)
            else:
                x = int(W - img.width + 20 + inset)
                y = int(s["pos"] * H - img.height / 2)
                img = img.rotate(-90, expand=True)
            canvas.alpha_composite(img, (x, y))

        for i in range(60):
            sp = dust[i % len(dust)]
            ang = i * 0.7 + t * 1.2
            rad = 80 + retract * 500
            jitter = random.Random(i * 17 + 3)
            x = CX + math.cos(ang) * rad * jitter.uniform(0.4, 1.0)
            y = CY + math.sin(ang) * rad * jitter.uniform(0.5, 1.2)
            alpha = max(0.0, 0.9 - retract)
            if alpha < 0.05:
                continue
            s = sp.copy()
            a = s.split()[-1].point(lambda v, a=alpha: int(v * a))
            s.putalpha(a)
            canvas.alpha_composite(s, (int(x - s.width / 2), int(y - s.height / 2)))

        if u > 0.9:
            fade = (u - 0.9) / 0.1
            a = canvas.split()[-1].point(lambda v, f=fade: int(v * (1.0 - f)))
            canvas.putalpha(a)

        save_pair(canvas, color_dir, alpha_dir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage_ratio(canvas.split()[-1]):.3f}")
    encode_fx(stem, color_dir, alpha_dir, color_dir / "c_0008.png")


GENERATORS = {
    "light": gen_passing_light,
    "magic": gen_magic_sparkles,
    "fireballs": gen_twin_fireballs,
    "rose": gen_rose_scatter,
    "star": gen_star_burst,
    "swirl": gen_sparkle_swirl,
    "frost": gen_frost_spikes,
}


def main() -> None:
    keys = sys.argv[1:] or list(GENERATORS.keys())
    for k in keys:
        if k not in GENERATORS:
            raise SystemExit(f"Unknown '{k}'. Choose: {', '.join(GENERATORS)}")
        GENERATORS[k]()
    log("ALL DONE")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as e:
        print(e.stderr.decode() if e.stderr else e, file=sys.stderr)
        raise
