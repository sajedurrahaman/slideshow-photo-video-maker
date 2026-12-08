#!/usr/bin/env python3
"""Dense CapCut-Trending-style In FX (original procedural cover → clear).

Matches the visual language of trending In overlays:
  fire portal ring, magic heart sparkles, oriental fans, rainbow star,
  petal vortex, golden fabric swirl.
"""

from __future__ import annotations

import math
import random
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "assets" / "animations"
WORK_ROOT = ROOT / ".tools_tmp" / "trending_in_v2"

W, H = 720, 1280
FPS = 24
DURATION = 2.8
N_FRAMES = int(round(DURATION * FPS))
CX, CY = W / 2.0, H / 2.0


def log(msg: str) -> None:
    print(msg, flush=True)


def ease_out(p: float, k: float = 2.4) -> float:
    p = max(0.0, min(1.0, p))
    return 1.0 - (1.0 - p) ** k


def ease_in_out(p: float) -> float:
    p = max(0.0, min(1.0, p))
    return p * p * (3.0 - 2.0 * p)


def anim_p(u: float) -> float:
    """Very slow open — mid clip still mostly covered, clear only near end.

    Power ease-in keeps open_p low until late so hole/scatter don't finish
    at the timeline midpoint.
    """
    start, end = 0.02, 0.98
    if u <= start:
        return 0.0
    if u >= end:
        return 1.0
    p = (u - start) / (end - start)
    # u=0.50 → ~0.22, u=0.75 → ~0.53, u=0.90 → ~0.78, u=1 → 1
    return p ** 2.15


def late_fade(alpha: np.ndarray | float, u: float) -> np.ndarray | float:
    """Only mop residual alpha in the last ~6% of the clip."""
    if u < 0.94:
        return alpha
    f = (u - 0.94) / 0.06
    return alpha * (1.0 - f * f)


def coverage(a: np.ndarray) -> float:
    return float((a > 40).mean())


def prepare(stem: str) -> tuple[Path, Path]:
    work = WORK_ROOT / stem
    c, a = work / "color", work / "alpha"
    c.mkdir(parents=True, exist_ok=True)
    a.mkdir(parents=True, exist_ok=True)
    for p in list(c.glob("*.png")) + list(a.glob("*.png")):
        p.unlink()
    return c, a


def save(rgba: np.ndarray, cdir: Path, adir: Path, fi: int) -> None:
    rgba = np.clip(rgba, 0, 255).astype(np.uint8)
    img = Image.fromarray(rgba, "RGBA")
    img = img.filter(ImageFilter.UnsharpMask(radius=0.9, percent=110, threshold=2))
    a = img.split()[-1]
    rgb = Image.new("RGB", (W, H), (0, 0, 0))
    rgb.paste(img.convert("RGB"), mask=a)
    Image.merge("RGB", (a, a, a)).save(adir / f"a_{fi + 1:04d}.png")
    rgb.save(cdir / f"c_{fi + 1:04d}.png")


def encode(stem: str, cdir: Path, adir: Path, thumb_i: int = 8) -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    common = ["-c:v", "libx264", "-preset", "medium", "-crf", "16", "-pix_fmt", "yuv444p", "-an"]
    for label, pattern in (("color", cdir / "c_%04d.png"), ("alpha", adir / "a_%04d.png")):
        out = OUT_DIR / (f"{stem}.mp4" if label == "color" else f"{stem}_alpha.mp4")
        subprocess.run(
            ["ffmpeg", "-y", "-framerate", str(FPS), "-i", str(pattern), *common, str(out)],
            check=True,
            capture_output=True,
        )
    thumb_src = cdir / f"c_{thumb_i:04d}.png"
    if thumb_src.exists():
        t = Image.open(thumb_src).resize((180, 320), Image.Resampling.LANCZOS)
        ImageEnhance.Sharpness(t).enhance(1.4).save(OUT_DIR / f"{stem}_thumb.png")
    log(f"  encoded {stem}")


def xy_grid() -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    yy, xx = np.mgrid[0:H, 0:W]
    return xx.astype(np.float32), yy.astype(np.float32), np.sqrt((xx - CX) ** 2 + (yy - CY) ** 2).astype(np.float32)


# ─── 1) Fire Portal Ring ─────────────────────────────────────────────────────


def gen_fire_portal() -> None:
    stem = "fx_06_fire_portal"
    log(f"=== {stem} ===")
    cdir, adir = prepare(stem)
    xx, yy, dist = xy_grid()
    ang = np.arctan2(yy - CY, xx - CX)

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        # Hole expands slowly across full clip.
        open_p = anim_p(u)
        # Keep ring expanding slowly — full clear only near end.
        inner = 18 + open_p * math.hypot(W, H) * 0.48
        outer = inner + max(12.0, 300 * (1.0 - open_p * 0.65))
        # Spinning fire texture
        swirl = np.sin(ang * 14 + dist * 0.045 - t * 10) * 0.5 + 0.5
        swirl2 = np.sin(ang * 7 - dist * 0.03 + t * 7) * 0.5 + 0.5
        band = np.clip((outer - dist) / max(1.0, outer - inner), 0, 1) * np.clip(
            (dist - inner) / max(1.0, (outer - inner) * 0.35), 0, 1
        )
        heat = (0.35 + 0.65 * swirl) * (0.5 + 0.5 * swirl2) * band
        # Ember sparks outside ring
        spark = (np.sin(xx * 0.11 + t * 9) * np.cos(yy * 0.09 - t * 6) * 0.5 + 0.5) ** 8
        spark *= np.clip(1.0 - abs(dist - (inner + outer) * 0.5) / 120.0, 0, 1)

        rgba = np.zeros((H, W, 4), dtype=np.float32)
        rgba[..., 0] = np.clip(40 + heat * 255 + spark * 200, 0, 255)
        rgba[..., 1] = np.clip(heat * 140 + spark * 90, 0, 255)
        rgba[..., 2] = np.clip(heat * 25 + spark * 20, 0, 255)
        # Solid black fill outside hole until open
        outside = dist >= inner
        fill_a = 255 * (1.0 - open_p * 0.05)
        alpha = np.where(outside, np.maximum(heat * 255, fill_a * (1.0 - open_p * 0.7)), heat * 220)
        # Soft hole edge glow
        edge = np.exp(-((dist - inner) ** 2) / (2 * (18 + open_p * 30) ** 2))
        rgba[..., 0] = np.clip(rgba[..., 0] + edge * 255, 0, 255)
        rgba[..., 1] = np.clip(rgba[..., 1] + edge * 160, 0, 255)
        alpha = np.maximum(alpha, edge * 200)
        alpha = late_fade(alpha, u)
        rgba[..., 3] = alpha
        save(rgba, cdir, adir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage(rgba[..., 3]):.3f}")
    encode(stem, cdir, adir, 10)


# ─── 2) Magic Heart In ───────────────────────────────────────────────────────


def gen_magic_heart() -> None:
    stem = "fx_07_magic_heart"
    log(f"=== {stem} ===")
    cdir, adir = prepare(stem)
    rng = random.Random(17)
    # Precompute particle seeds around a heart path + dense fill
    parts = []
    for i in range(900):
        # Heart parametric + jitter fill
        if i < 500:
            th = (i / 500) * math.pi * 2
            hx = 16 * math.sin(th) ** 3
            hy = -(13 * math.cos(th) - 5 * math.cos(2 * th) - 2 * math.cos(3 * th) - math.cos(4 * th))
            scale = 18 + rng.uniform(-2, 6)
            x = CX + hx * scale + rng.uniform(-8, 8)
            y = CY + hy * scale + rng.uniform(-8, 8) - 40
        else:
            x = rng.uniform(-20, W + 20)
            y = rng.uniform(-20, H + 20)
        parts.append(
            {
                "x": x,
                "y": y,
                "r": rng.uniform(2.5, 7.5),
                "delay": rng.uniform(0.0, 0.55),
                "vx": (x - CX) * rng.uniform(0.8, 1.6),
                "vy": (y - CY) * rng.uniform(0.6, 1.4) - rng.uniform(80, 260),
                "hue": rng.choice([(255, 70, 150), (255, 120, 190), (255, 40, 110), (255, 200, 230), (255, 90, 200)]),
            }
        )

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        rgba = np.zeros((H, W, 4), dtype=np.float32)
        open_p = anim_p(u)
        # Magenta veil cover — holds longer
        veil = 210 * (1.0 - open_p * 0.95)
        if veil > 1:
            rgba[..., 0] = 45
            rgba[..., 1] = 5
            rgba[..., 2] = 35
            rgba[..., 3] = veil

        canvas = Image.fromarray(np.clip(rgba, 0, 255).astype(np.uint8), "RGBA")
        draw = ImageDraw.Draw(canvas, "RGBA")
        for p in parts:
            # Stretch leave across full clip — power ease so mid stays dense
            local = max(0.0, t - 0.1 - p["delay"] * 0.9)
            leave = min(1.0, local / max(0.1, DURATION * 0.95)) ** 2.2
            leave = max(leave, open_p)
            x = p["x"] + p["vx"] * leave * 0.55
            y = p["y"] + p["vy"] * leave * 0.55
            a = max(0.0, 1.0 - leave * 1.02) * (0.6 + 0.4 * (1.0 - open_p * 0.35))
            if a < 0.04:
                continue
            r = p["r"] * (1.0 + leave * 0.4)
            col = (*p["hue"], int(255 * a))
            glow = (*p["hue"][:2], min(255, p["hue"][2] + 40), int(90 * a))
            draw.ellipse([x - r * 2.2, y - r * 2.2, x + r * 2.2, y + r * 2.2], fill=glow)
            draw.ellipse([x - r, y - r, x + r, y + r], fill=col)
            # Tiny cross sparkle
            if r > 4:
                draw.line([(x - r * 1.8, y), (x + r * 1.8, y)], fill=(255, 255, 255, int(180 * a)), width=1)
                draw.line([(x, y - r * 1.8), (x, y + r * 1.8)], fill=(255, 255, 255, int(180 * a)), width=1)

        canvas = canvas.filter(ImageFilter.GaussianBlur(radius=0.6))
        arr = np.asarray(canvas).astype(np.float32)
        arr[..., 3] = late_fade(arr[..., 3], u)
        save(arr, cdir, adir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage(arr[..., 3]):.3f}")
    encode(stem, cdir, adir, 6)


# ─── 3) Fan Dance ────────────────────────────────────────────────────────────


def draw_fan(draw: ImageDraw.ImageDraw, cx: float, cy: float, radius: float, rot: float, open_amt: float) -> None:
    """Red/gold oriental hand fan."""
    span = math.pi * (0.55 + 0.35 * open_amt)
    start = rot - span / 2
    ribs = 11
    # Fan body wedges
    for i in range(ribs):
        a0 = start + span * (i / ribs)
        a1 = start + span * ((i + 1) / ribs)
        pts = [(cx, cy)]
        for k in range(6):
            a = a0 + (a1 - a0) * (k / 5)
            pts.append((cx + math.cos(a) * radius, cy + math.sin(a) * radius))
        shade = 0.75 + 0.25 * math.sin(i * 1.7)
        red = (int(170 * shade), int(25 * shade), int(45 * shade), 255)
        gold = (int(220 * shade), int(175 * shade), int(55 * shade), 255)
        draw.polygon(pts, fill=red if i % 2 == 0 else gold)
    # Outer arc trim
    for i in range(24):
        a0 = start + span * (i / 24)
        a1 = start + span * ((i + 1) / 24)
        x0, y0 = cx + math.cos(a0) * radius, cy + math.sin(a0) * radius
        x1, y1 = cx + math.cos(a1) * radius, cy + math.sin(a1) * radius
        draw.line([(x0, y0), (x1, y1)], fill=(255, 215, 100, 220), width=3)
    # Pivot
    draw.ellipse([cx - 10, cy - 10, cx + 10, cy + 10], fill=(255, 210, 90, 255))


def gen_fan_dance() -> None:
    stem = "fx_08_fan_dance"
    log(f"=== {stem} ===")
    cdir, adir = prepare(stem)
    rng = random.Random(29)
    fans = []
    for gy in range(-1, 8):
        for gx in range(-1, 5):
            fans.append(
                {
                    "x": gx * 180 + 90 + rng.uniform(-20, 20),
                    "y": gy * 190 + 80 + rng.uniform(-20, 20),
                    "r": rng.uniform(95, 140),
                    "rot0": rng.uniform(0, math.pi * 2),
                    "spin": rng.uniform(-1.2, 1.2),
                    "delay": rng.uniform(0.0, 0.45),
                    "side": -1 if gx < 2 else 1,
                }
            )

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        leave = anim_p(u)
        # Deep red cover behind fans early
        cover_a = int(230 * (1.0 - leave * 0.95))
        if cover_a > 0:
            canvas = Image.alpha_composite(canvas, Image.new("RGBA", (W, H), (90, 15, 30, cover_a)))
        for f in fans:
            local = max(0.0, leave - f["delay"] * 0.2)
            open_amt = max(0.15, 1.0 - local * 0.45)
            x = f["x"] + f["side"] * local * 420
            y = f["y"] - local * 60
            rot = f["rot0"] + t * f["spin"] + local * f["side"] * 1.5
            # Fade as they leave
            tmp = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            td = ImageDraw.Draw(tmp, "RGBA")
            draw_fan(td, x, y, f["r"] * (1.0 - local * 0.15), rot, open_amt)
            if local > 0.02:
                a = tmp.split()[-1].point(lambda v, L=local: int(v * max(0.0, 1.0 - L)))
                tmp.putalpha(a)
            canvas = Image.alpha_composite(canvas, tmp)

        arr = np.asarray(canvas).astype(np.float32)
        arr[..., 3] = late_fade(arr[..., 3], u)
        save(arr, cdir, adir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage(arr[..., 3]):.3f}")
    encode(stem, cdir, adir, 7)


# ─── 4) Rainbow Star Universe ────────────────────────────────────────────────


def star_points(cx: float, cy: float, ro: float, ri: float, n: int = 5, rot: float = 0.0):
    pts = []
    for i in range(n * 2):
        a = -math.pi / 2 + rot + i * math.pi / n
        r = ro if i % 2 == 0 else ri
        pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


def gen_star_universe() -> None:
    stem = "fx_09_star_universe"
    log(f"=== {stem} ===")
    cdir, adir = prepare(stem)
    colors = [
        (220, 30, 60),
        (255, 120, 40),
        (255, 210, 50),
        (60, 200, 90),
        (40, 140, 255),
        (120, 70, 220),
    ]

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        open_p = anim_p(u)
        # Dark fill with expanding transparent star hole
        cover = Image.new("RGBA", (W, H), (12, 8, 28, int(255 * (1.0 - open_p * 0.9))))
        canvas = Image.alpha_composite(canvas, cover)

        base_r = 30 + open_p * 780
        layers = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ld = ImageDraw.Draw(layers, "RGBA")
        for li, col in enumerate(colors):
            scale = 1.0 - li * 0.12
            ro = base_r * scale
            ri = ro * 0.42
            rot = t * (0.6 + li * 0.15) * (1 if li % 2 == 0 else -1)
            alpha = int(255 * max(0.0, 1.0 - open_p * 0.92) * (0.55 + 0.45 * (1 - li / len(colors))))
            if alpha < 8 or ro < 4:
                continue
            pts = star_points(CX, CY, ro, ri, 5, rot)
            # Ring stroke star (hollow center feel)
            ld.polygon(pts, outline=(*col, alpha), fill=(*col, int(alpha * 0.35)))
            # Inner stroke
            pts2 = star_points(CX, CY, ro * 0.86, ri * 0.86, 5, rot)
            ld.polygon(pts2, outline=(255, 255, 255, int(alpha * 0.5)))

        layers = layers.filter(ImageFilter.GaussianBlur(radius=1.2))
        canvas = Image.alpha_composite(canvas, layers)

        # Punch growing circular clear so corners empty
        arr = np.asarray(canvas).astype(np.float32)
        xx, yy, dist = xy_grid()
        hole = np.clip((open_p * 720 - dist) / 55.0, 0, 1)
        arr[..., 3] *= 1.0 - hole * open_p * 0.9
        arr[..., 3] = late_fade(arr[..., 3], u)
        save(arr, cdir, adir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage(arr[..., 3]):.3f}")
    encode(stem, cdir, adir, 9)


# ─── 5) Petal Vortex ─────────────────────────────────────────────────────────


def gen_petal_vortex() -> None:
    stem = "fx_13_petal_vortex"
    log(f"=== {stem} ===")
    cdir, adir = prepare(stem)
    rng = random.Random(71)
    petals = []
    for i in range(780):
        petals.append(
            {
                "theta": rng.uniform(0, math.pi * 2),
                "r0": rng.uniform(8, 90),
                "twist": rng.uniform(2.5, 5.5),
                "delay": rng.uniform(0.0, 0.5),
                "w": rng.randint(18, 42),
                "h": rng.randint(28, 58),
                "col": rng.choice([(200, 25, 50), (230, 40, 70), (170, 15, 40), (255, 70, 100), (140, 10, 30)]),
                "spin": rng.uniform(-200, 200),
            }
        )

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        open_p = anim_p(u)
        # Deep red tunnel veil
        veil_a = int(200 * (1.0 - open_p * 0.95))
        if veil_a > 0:
            canvas = Image.alpha_composite(canvas, Image.new("RGBA", (W, H), (50, 5, 15, veil_a)))

        for p in petals:
            local = max(0.0, t - 0.1 - p["delay"] * 0.85)
            leave = min(1.0, local / max(0.1, DURATION * 0.95)) ** 2.2
            leave = max(leave, open_p)
            theta = p["theta"] + leave * p["twist"] * math.pi
            radius = p["r0"] + leave * (280 + open_p * 220)
            # Perspective: farther petals smaller / dimmer feel via alpha
            x = CX + math.cos(theta) * radius
            y = CY + math.sin(theta) * radius * 1.3
            alpha = max(0.0, 1.0 - leave * 1.02)
            if alpha < 0.04:
                continue
            petal = Image.new("RGBA", (p["w"] * 2, p["h"] * 2), (0, 0, 0, 0))
            pd = ImageDraw.Draw(petal)
            # Oval petal
            pd.ellipse([2, 2, p["w"] * 2 - 3, p["h"] * 2 - 3], fill=(*p["col"], int(255 * alpha)))
            pd.ellipse([p["w"] * 0.6, p["h"] * 0.3, p["w"] * 1.1, p["h"] * 0.9], fill=(255, 180, 190, int(70 * alpha)))
            petal = petal.rotate(p["spin"] * leave + theta * 57, expand=True, resample=Image.Resampling.BILINEAR)
            canvas.alpha_composite(petal, (int(x - petal.width / 2), int(y - petal.height / 2)))

        # Bright center tunnel glow early
        if open_p < 0.9:
            glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            gd = ImageDraw.Draw(glow)
            r = 30 + open_p * 120
            gd.ellipse([CX - r, CY - r, CX + r, CY + r], fill=(255, 220, 230, int(90 * (1 - open_p))))
            glow = glow.filter(ImageFilter.GaussianBlur(radius=24))
            canvas = Image.alpha_composite(canvas, glow)

        arr = np.asarray(canvas).astype(np.float32)
        arr[..., 3] = late_fade(arr[..., 3], u)
        save(arr, cdir, adir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage(arr[..., 3]):.3f}")
    encode(stem, cdir, adir, 8)


# ─── 6) Golden Fabric Swirl ──────────────────────────────────────────────────


def gen_fabric_swirl() -> None:
    stem = "fx_10_fabric_swirl"
    log(f"=== {stem} ===")
    cdir, adir = prepare(stem)
    xx, yy, dist = xy_grid()
    ang = np.arctan2(yy - CY, xx - CX)

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        open_p = anim_p(u)
        # Swirl field
        twist = (1.0 - open_p) * 5.5
        field = np.sin(ang * 6 + dist * 0.02 - t * 3.5 + twist * dist * 0.01)
        folds = 0.5 + 0.5 * field
        folds2 = 0.5 + 0.5 * np.sin(ang * 3 - dist * 0.015 + t * 2)
        silk = folds * (0.55 + 0.45 * folds2)

        hole = open_p * math.hypot(W, H) * 0.50
        mask = np.clip((dist - hole) / (40 + open_p * 55), 0, 1)  # 1 outside hole

        rgba = np.zeros((H, W, 4), dtype=np.float32)
        rgba[..., 0] = 40 + silk * 215
        rgba[..., 1] = 25 + silk * 160
        rgba[..., 2] = 8 + silk * 45
        # Metallic highlights
        highlight = (folds ** 4) * 120
        rgba[..., 0] = np.clip(rgba[..., 0] + highlight, 0, 255)
        rgba[..., 1] = np.clip(rgba[..., 1] + highlight * 0.85, 0, 255)
        rgba[..., 2] = np.clip(rgba[..., 2] + highlight * 0.35, 0, 255)
        rgba[..., 3] = mask * (240 * (1.0 - open_p * 0.05) + silk * 20)
        rgba[..., 3] = late_fade(rgba[..., 3], u)
        save(rgba, cdir, adir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage(rgba[..., 3]):.3f}")
    encode(stem, cdir, adir, 10)


# ─── 7) Hexagon Reveal ───────────────────────────────────────────────────────


def hex_points(cx: float, cy: float, r: float, rot: float = 0.0):
    return [
        (cx + r * math.cos(rot + i * math.pi / 3), cy + r * math.sin(rot + i * math.pi / 3))
        for i in range(6)
    ]


def gen_hexagon_reveal() -> None:
    stem = "fx_11_hexagon_reveal"
    log(f"=== {stem} ===")
    cdir, adir = prepare(stem)

    for fi in range(N_FRAMES):
        u = fi / max(1, N_FRAMES - 1)
        t = fi / FPS
        open_p = anim_p(u)
        canvas = Image.new("RGBA", (W, H), (18, 22, 32, int(255 * (1.0 - open_p * 0.15))))
        # Draw many hex cells that shrink/pull away
        tmp = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        td = ImageDraw.Draw(tmp, "RGBA")
        R = 54
        rows = int(H / (R * 1.5)) + 3
        cols = int(W / (R * math.sqrt(3))) + 3
        for row in range(-1, rows):
            for col in range(-1, cols):
                x = col * R * math.sqrt(3) + (R * math.sqrt(3) / 2 if row % 2 else 0)
                y = row * R * 1.5
                # Distance from center drives leave order — slower radial stagger
                d = math.hypot(x - CX, y - CY)
                local = ease_in_out(max(0.0, open_p - d / 2200.0))
                r = R * (1.05 - local * 0.95)
                if r < 3:
                    continue
                # Pull outward
                ox = x + (x - CX) * local * 0.9
                oy = y + (y - CY) * local * 0.9
                a = int(255 * max(0.0, 1.0 - local * 1.02))
                if a < 8:
                    continue
                # Cool steel / neon edge
                fill = (40, 55, 75, a)
                edge = (120, 200, 255, a)
                pts = hex_points(ox, oy, r, t * 0.15)
                td.polygon(pts, fill=fill, outline=edge)
        canvas = Image.alpha_composite(canvas, tmp)
        arr = np.asarray(canvas).astype(np.float32)
        # Ensure center clears gradually (slow — mid clip still covered)
        xx, yy, dist = xy_grid()
        hole = np.clip((open_p * 680 - dist) / 60.0, 0, 1)
        arr[..., 3] *= 1.0 - hole * open_p * 0.85
        arr[..., 3] = late_fade(arr[..., 3], u)
        save(arr, cdir, adir, fi)
        if fi % 10 == 0 or fi == N_FRAMES - 1:
            log(f"  frame {fi + 1}/{N_FRAMES} cover={coverage(arr[..., 3]):.3f}")
    encode(stem, cdir, adir, 8)


GENERATORS = {
    "portal": gen_fire_portal,
    "heart": gen_magic_heart,
    "fans": gen_fan_dance,
    "star": gen_star_universe,
    "fabric": gen_fabric_swirl,
    "hex": gen_hexagon_reveal,
}


def main() -> None:
    keys = sys.argv[1:] or list(GENERATORS.keys())
    for k in keys:
        if k not in GENERATORS:
            raise SystemExit(f"Unknown {k}. Choose: {', '.join(GENERATORS)}")
        GENERATORS[k]()
    log("ALL DONE")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as e:
        print(e.stderr.decode() if e.stderr else e, file=sys.stderr)
        raise
