"""Rebuild the 2.1s overlay pack. Requires Python, NumPy, Pillow and FFmpeg with libvpx."""
import json
import random
import subprocess
import argparse
import tempfile
from functools import lru_cache
from math import cos, sin, pi, tau
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'hosting_public/effects'
URL = 'https://clipcraft-image-slider-maker.web.app/effects/'
W, H = 540, 960
FRAMES = 63
BLUR = ImageFilter.GaussianBlur


def canvas():
    return Image.new('RGBA', (W, H))


def stamp(dst, src, x, y, w, h=None, rotation=0, opacity=1):
    im = src.resize((max(1, round(w)), max(1, round(h or w))), Image.Resampling.LANCZOS)
    if rotation:
        im = im.rotate(rotation, Image.Resampling.BICUBIC, expand=True)
    if opacity < 1:
        im.putalpha(im.getchannel('A').point(lambda p: p * max(opacity, 0)))
    dst.alpha_composite(im, (round(x - im.width / 2), round(y - im.height / 2)))


@lru_cache(None)
def shine(color, star=False):
    y, x = np.mgrid[-1:1:101j, -1:1:101j]
    r = x*x + y*y
    a = .55*np.exp(-6*r) + .6*np.exp(-32*r)
    if star:
        a += np.exp(-3*r - 130*abs(x*y))
    rgb = np.array(color) + (255 - np.array(color)) * np.exp(-42*r[..., None])
    return Image.fromarray(np.dstack((rgb, 255*a)).clip(0, 255).astype('uint8'))


def light_plate(im):
    # Unpremultiply the colored beams, fading very dark pixels to black also
    # for players with only a native, alpha-blind VP9 decoder.
    rgb = np.asarray(im, dtype=np.float32)
    peak = rgb.max(axis=2, keepdims=True)
    color = rgb * (255 / np.maximum(peak, 40))
    return Image.fromarray(np.concatenate((color, peak), axis=2).clip(0, 255).astype('uint8'))


def laser_glow(t):
    """A fixed emitter at the middle of the right edge, sweeping to the left."""
    phase = tau * t
    # Screen-space distances in pixels, measured from the same point for
    # every beam. Only the angle, width and light travelling outward change.
    x = np.arange(W - 1, -1, -1, dtype='f')[None, :]
    y = np.arange(H, dtype='f')[:, None] - (H - 1) / 2
    light = np.zeros((H, W, 3), dtype='f')
    pink = (1, .07, .54)
    rose = (1, .16, .22)
    violet = (.43, .20, 1)
    pearl = (.92, .62, 1)

    def ray(angle, width, color, strength, offset):
        # Measured perpendicular to the shaft, so steep rays don't thin out.
        ca, sa = cos(angle), sin(angle)
        across = y * ca - x * sa
        along = x * ca + y * sa
        sigma = 1.15 + width * np.maximum(along, 0) / W
        squared = (across / sigma) ** 2
        core = np.exp(-.5 * squared)
        glow = .40 * np.exp(-.047 * squared) + .14 * np.exp(-.007 * squared)
        # Each pulse travels from the emitter toward the edge. Integer
        # frequencies preserve both position and speed across the loop seam.
        pulse = (.5 + .5 * np.cos(2 * phase + offset - along * tau / 745)) ** 3
        gain = strength * (.59 + .55 * pulse) * np.exp(-np.maximum(along, 0) / 1300)
        for k, c in enumerate(color):
            light[:, :, k] += gain * ((.68 * c + .32) * core + c * glow)

    # Fine lines follow short, staggered arcs around the horizontal axis.
    for i, rest in enumerate((-.83, -.62, -.48, -.32, -.18, -.09, .02,
                              .13, .21, .34, .46, .58, .72, .89)):
        offset = 2.4 * i
        angle = rest + .19 * sin(phase + offset) + .047 * sin(2 * phase + i)
        ray(angle, (2.6, 1.4, 3.9, 1.9)[i % 4],
            (rose, violet, pink, pearl)[i % 4], .89, offset)

    # Softer shafts cross the thin beams as a group, building a brighter
    # horizontal band before separating above and below it.
    for i, color in enumerate((pink, rose, violet, pink, violet, rose)):
        offset = i * 1.06
        angle = (.67 + .08 * sin(offset)) * sin(phase + offset)
        ray(angle, 10 + 9 * cos(offset) ** 2, color, .65, offset)
    ray(.37 * sin(phase - 1.1), 5.2, pearl, .87, 1.5)

    # The flare stays anchored even as all the beams sweep past each other.
    radius = (x / 132) ** 2 + (y / 70) ** 2
    light += np.exp(-radius)[..., None] * np.array((.91, .72, .88), 'f')
    light += np.exp(-radius / 6)[..., None] * np.array((.31, .14, .24), 'f')
    return _encode_beam_light(np.clip(light, 0, 1))


# Paired fixtures measured on the 316 px wide reference preview. Each track
# gives the left beam's angle from vertical at 16 points in one sweep.
# The matching right beam is reflected after accumulating the light.
_STAGE_TRACKS = (
    # position, spread, tint (0 = white, 1 = pink), intensity, angles in degrees
    (145, .023, 0, 1.30, (-16, -19, -23, -27, -29, -29, -27, -24,
                          -22, -19, -14, -9, -6, -6, -8, -12)),
    (117, .046, 1, .96, (-2, 1, 4, 6, 6, 6, 4, 0,
                         -6, -11, -15, -19, -22, -21, -14, -7)),
    (122, .016, 1, .58, (-10, -6, -2, 1, 2, 1, -2, -5,
                          -10, -15, -19, -22, -26, -26, -20, -14)),
    (91, .013, 1, .74, (-32, -41, -47, -50, -48, -39, -30, -20,
                        -12, -4, 3, 7, 8, -3, -13, -24)),
    (78, .032, 0, 1.42, (-27, -20, -14, -10, -10, -14, -21, -28,
                         -36, -40, -49, -56, -59, -56, -45, -34)),
    (53, .019, 1, .97, (18, 17, 14, 4, -5, -16, -24, -32,
                        -35, -34, -24, -16, -14, -4, 7, 17)),
    (26, .029, 0, 1.38, (-19, -16, -19, -34, -53, -64, -57, -41,
                         -29, -20, -14, -25, -52, -65, -53, -30)),
)


def stage_beams(t):
    """Mirror the stage lighting rig and blend its beams in light space."""
    x = np.arange(W, dtype='f')[None, :] + .5
    height = H - .5 - np.arange(H, dtype='f')[:, None]
    light = np.zeros((H, W, 3), dtype='f')
    phase = tau * t
    # The two closest pink lamps form a softer band above the center.
    for origin, spread, pink, intensity, angles in _STAGE_TRACKS:
        # Periodic cubic interpolation avoids abrupt turns at the keyframes.
        pos = t * len(angles)
        u = pos % 1
        a, b, c, d = (angles[(int(pos) + k) % len(angles)] for k in (-1, 0, 1, 2))
        angle = b + .5*u*(c-a + u*(2*a-5*b+4*c-d + u*(3*(b-c)+d-a)))
        dx = x - W * origin / 316
        radians = angle * pi / 180
        offset = dx * cos(radians) - height * sin(radians)
        radius = W / 600 + spread * height
        distance = (offset / radius) ** 2
        core = np.exp(-.5 * distance)
        haze = .30 * np.exp(-.095 * distance) + .051 * np.exp(-.02 * distance)
        # Focused white cores with purple spill. The pink spots widen into
        # softer shafts and brighten where they overlap their mirror image.
        power = intensity * (.95 + .08 * cos(phase*2 + origin))
        white_mix = .36 + .39 * np.clip(1 - abs(angle)/12, 0, 1)
        center = (1, white_mix, 1) if pink else (1, .98, 1)
        edge = (.96, .04, .98) if pink else (1, .76, .89)
        for k in range(3):
            light[:, :, k] += power * (center[k] * core + edge[k] * haze)

    light = light + light[:, ::-1]
    # Low strip of reflected light along the stage floor.
    floor = .8*np.exp(-(height / 4)**2) + .28*np.exp(-(height / 17)**2)
    light += floor[..., None] * np.array((1, .42, 1), 'f')
    return _encode_beam_light(np.clip(light, 0, 1))


def _encode_beam_light(light):
    # Encode the same light output for VP9 with alpha and the mobile
    # black-key fallback. The latter ramps from 0.14 to 0.30 RGB RMS.
    rms = np.sqrt(np.mean(light**2, axis=2, keepdims=True))
    level = np.maximum(rms, .07 + np.sqrt(.0049 + .16*rms))
    alpha = np.maximum(rms/level, light.max(axis=2, keepdims=True))
    rgb = light / np.maximum(alpha, .065)
    return Image.fromarray((np.concatenate((rgb, alpha), axis=2)*255).clip(0,255).astype('uint8'))


def club_lights(t):
    u = t*tau
    base = Image.new('RGB', (W, H))
    core = Image.new('RGB', (W, H))
    d, e = ImageDraw.Draw(base), ImageDraw.Draw(core)
    rng = random.Random(45)

    def ray(x, y, a, width, color, power, widening=0):
        dx, dy = 1650*cos(a), 1650*sin(a)
        def cone(k):
            b = k*width/2
            nx, ny = -b*sin(a), b*cos(a)
            return [(x-nx, y-ny), (x+nx, y+ny),
                    (x+dx+nx*(1+widening), y+dy+ny*(1+widening)),
                    (x+dx-nx*(1+widening), y+dy-ny*(1+widening))]
        d.polygon(cone(2.5), tuple(int(v*power*.65) for v in color))
        e.polygon(cone(1), tuple(int((v*.45+140)*power) for v in color))

    for i in range(17):
        a = pi/2 + .88*sin(u + i*2.4) + .17*sin(2*u+i)
        ray(270+33*sin(u), -75, a, rng.uniform(1.2, 5), (255, 248, 237),
            .10 + .23*(.5+.5*cos(i*2.4+u)), 6)
    im = ImageChops.add(core.filter(BLUR(1.3)), base.filter(BLUR(6)))
    im = ImageChops.add(im, base.filter(BLUR(26)), scale=1)
    y, x = np.mgrid[0:1:240j, 0:1:135j].astype('f')
    glow = 201*np.exp(-((x-.5-.065*sin(u))**2*30 + y*y*28))
    shade = (.5+.5*np.cos(u + np.array([0, 2, 4.3])))**2
    wash = glow[..., None] + 55*shade*(.4+.6*np.cos(3*x+2*y-u)**2)[..., None]
    im = ImageChops.multiply(im, ImageOps.colorize(Image.linear_gradient('L').resize((W,H)), 'white', 'black'))
    haze = Image.fromarray(wash.clip(0,255).astype('uint8')).resize((W,H))
    return light_plate(ImageChops.add(im, haze))


def mirror_ball(u, tint):
    y, x = np.mgrid[-1:1:241j, -1:1:241j]
    z = np.sqrt((1-x*x-y*y).clip(0))
    a = np.arctan2(x, z) + u
    b = np.arcsin(y)
    # Quantize surface normals into rotating mirror tiles.
    col, row = a*12/pi, b*12/pi
    az, el = (np.floor(col)+.5)*pi/12-u, (np.floor(row)+.5)*pi/12
    nx, ny, nz = np.sin(az)*np.cos(el), np.sin(el), np.cos(az)*np.cos(el)
    brightness = .33 + .42*nz - .12*ny + .13*np.sin(az*12.5+el*17+u*2)
    spec = np.zeros_like(x)
    for lx, ly, lz in [(-.35,-.4,.849), (.42,.25,.872), (-.3,.62,.724)]:
        spec += np.maximum(0, nx*lx+ny*ly+nz*lz)**20
    rgb = brightness[..., None]*np.array(tint)+spec[..., None]*245
    rgb[(col%1<.09)|(row%1<.09)] *= .28
    rgb[(col%1>.91)|(row%1>.91)] += 44
    return Image.fromarray(np.dstack((rgb, (z>0)*255)).clip(0,255).astype('uint8'))


def disco(t):
    out = canvas()
    u = tau*t
    cyan, rose = (95,225,255), (255,111,217)
    for x,y,w,c,s in [(136,136,126,cyan,1), (403,162,98,rose,-1)]:
        ImageDraw.Draw(out).line((x,0,x,y), (222,220,233,180), 2)
        stamp(out,mirror_ball(s*u,c),x,y,w)
        stamp(out,shine(c,True), x-.18*w,y-.22*w, .86*w,opacity=.6+.34*cos(4*u))
    for i in range(128):
        a = (i//32)*pi/2+(i%32)*2.4+u/4*(-1 if i%2 else 1)
        r = 88+(((i%32)*73)%750)
        x = (136 if i%2 else 403)+r*sin(a)
        y = 143+r*(.36+.82*cos(a))
        if -55<x<W+55 and -55<y<H+55:
            w = 41+r*.11
            color = rose if i%2 else cyan
            stamp(out,spot(color),x,y,w*.72,w*(.2+.38*abs(sin(a))),a*180/pi,.84)
    return out


@lru_cache(None)
def spot(color):
    im = Image.new('RGBA',(80,80))
    ImageDraw.Draw(im).ellipse((10,10,70,70),tuple(min(c+48,255) for c in color))
    return im.filter(BLUR(3))


@lru_cache(None)
def heart(color, outline=False):
    im = Image.new('RGBA', (128,128))
    points = [(64+3.6*16*sin(a)**3, 58-3.66*(13*cos(a)-5*cos(2*a)-2*cos(3*a)-cos(4*a)))
              for a in np.linspace(0,tau,160)]
    d = ImageDraw.Draw(im)
    if outline:
        d.line(points, color, 8, joint='curve')
    else:
        d.polygon(points, color)
    return im


def hearts(t):
    out = canvas()
    rng = random.Random(350)
    for i in range(31):
        v, seed = (rng.random()+t)%1, rng.random()
        y = H*(1.12-1.24*v)
        x = rng.uniform(30,510) + 30*sin(v*tau+seed*7)
        w = rng.uniform(17,52)
        pulse = .5+.5*sin(tau*(t*2+seed))
        opacity = .32+.58*pulse
        if i%6 == 0:
            stamp(out,shine((255,147,40)),x,y,3.9*w,opacity=.55+.33*pulse)
            stamp(out,heart('#fff6a7'),x,y,w*(1+.32*pulse))
        else:
            color = rng.choice(['#ffd7ad','#fff3ed','#ff739a','#ffb9cc'])
            stamp(out,heart(color,i%2==1),x,y,w,rotation=8*sin(v*9),opacity=opacity)
    return out


@lru_cache(None)
def reaction(kind):
    # Draw at high resolution so the small moving badges keep clean curves.
    size = 384
    im = Image.new('RGBA', (size, size))
    scale = size / 128
    y, x = np.mgrid[:size, :size] / scale

    def path(start, *curves):
        points = [start]
        for a, b, end in curves:
            p = points[-1]
            for t in np.linspace(0, 1, 25)[1:]:
                s = 1 - t
                points.append(tuple(s**3*p[j] + 3*s*s*t*a[j] + 3*s*t*t*b[j] + t**3*end[j]
                                    for j in (0, 1)))
        return [(round(u*scale), round(v*scale)) for u, v in points]

    def box(*coords):
        return tuple(round(c*scale) for c in coords)

    def shade(mask, stops, factor):
        rgb = [np.interp(factor, np.linspace(0, 1, len(channel)), channel)
               for channel in zip(*stops)]
        im.paste(Image.fromarray(np.dstack(rgb).astype('uint8')), mask=mask)

    def layer(points, stops, factor):
        mask = Image.new('L', im.size)
        ImageDraw.Draw(mask).polygon(points, 255)
        shade(mask, stops, factor)

    def stroke(points, color, width):
        d = ImageDraw.Draw(im)
        d.line(points, color, round(width*scale), joint='curve')
        r = width*scale/2
        for u, v in (points[0], points[-1]):
            d.ellipse((u-r, v-r, u+r, v+r), color)

    face = Image.new('L', im.size)
    ImageDraw.Draw(face).ellipse(box(6, 6, 122, 122), 255)
    colors = {
        'like': [(79, 191, 255), (24, 139, 255), (10, 88, 235)],
        'love': [(255, 111, 136), (255, 49, 86), (224, 14, 67)],
        'care': [(255, 243, 149), (255, 213, 64), (255, 164, 20), (244, 117, 13)],
    }
    shade(face, colors[kind], np.hypot(x-58, y-28)/92)
    d = ImageDraw.Draw(im)
    if kind == 'like':
        d.rounded_rectangle(box(29, 58, 43, 96), radius=3*scale, fill='white')
        hand = path((47, 61),
                    ((54, 53), (64, 46), (64, 32)),
                    ((64, 21), (79, 24), (78, 40)),
                    ((78, 45), (76, 49), (75, 53)),
                    ((82, 53), (87, 52), (93, 53)),
                    ((103, 54), (103, 64), (97, 66)),
                    ((102, 69), (101, 75), (96, 77)),
                    ((100, 80), (98, 86), (93, 87)),
                    ((96, 91), (91, 96), (86, 96)),
                    ((67, 97), (62, 96), (47, 91)))
        d.polygon(hand, 'white')
    elif kind == 'love':
        d.polygon(path((64, 98),
                       ((57, 93), (27, 72), (27, 55)),
                       ((27, 34), (51, 27), (64, 44)),
                       ((77, 27), (101, 34), (101, 55)),
                       ((101, 72), (71, 93), (64, 98))), 'white')
    else:
        for side in (-1, 1):
            u = 64 + side*20
            d.ellipse(box(u-6, 36, u+6, 53), '#4f281e')
            d.ellipse(box(u-3.5, 38, u+.5, 43), '#fff9dd')
            d.ellipse(box(u+1, 47, u+3, 49), '#a95723')
            stroke(path((u-9*side, 23), ((u-5*side, 29), (u+3*side, 27),
                                         (u+7*side, 28))), '#93441b', 3.5)
            u += 12*side
            d.ellipse(box(u-7, 53, u+7, 60), '#ff9a48')
        stroke(path((55, 55), ((59, 62), (69, 62), (73, 55))), '#70351c', 3.6)
        # Heart sits behind both arms, with the point visible below the hug.
        layer(path((64, 124),
                   ((52, 116), (25, 99), (25, 82)),
                   ((25, 63), (49, 56), (64, 73)),
                   ((79, 56), (103, 63), (103, 82)),
                   ((103, 99), (76, 116), (64, 124))),
              [(255, 114, 134), (249, 33, 81), (196, 6, 51)], (y-63)/60)
        stroke(path((35, 78), ((37, 73), (41, 72), (45, 72))), '#ffd0d0', 3)
        for side in (-1, 1):
            arm = path((10, 71),
                       ((15, 66), (21, 75), (28, 83)),
                       ((35, 90), (42, 88), (52, 87)),
                       ((64, 86), (66, 101), (55, 106)),
                       ((37, 117), (7, 99), (10, 71)))
            if side == 1:
                arm = [(size-u, v) for u, v in arm]
            d.polygon([(u, v+2*scale) for u, v in arm], '#e87b12')
            layer(arm, [(255, 233, 107), (255, 191, 37), (255, 142, 14)], (y-85)/26)
    return im


def reactions_thumb():
    # The picker crops portrait thumbnails to a landscape tile.
    thumb = Image.new('RGB', (W, H), '#100e1b')
    icons = canvas()
    for kind, x, y, size, tilt in [
        ('like', 106, 521, 176, 8),
        ('love', 438, 455, 162, -7),
        ('care', 271, 478, 212, 0),
    ]:
        stamp(icons, reaction(kind), x, y, size, rotation=tilt)
    thumb.paste(icons, mask=icons.getchannel('A'))
    return thumb


def reactions(t):
    # Each pair trades places over one loop. A badge takes 4.2s to travel
    # its full path, even though the editor's repeating clip is only 2.1s.
    out = Image.new('RGBA', (2*W, 2*H))
    rng = random.Random(16)
    for i in range(17):
        v = (rng.random()+t) % 1
        x = rng.uniform(20, W-20) + 14*sin(tau*v+i)
        w = rng.uniform(10, 36)
        stamp(out, shine((255, 193, 83), i % 4 == 0), 2*x, 2*(H+80-(H+160)*v),
              w*2, opacity=.16+.18*sin(pi*v)**2)

    # Icon, horizontal center, initial height phase, size, lateral drift.
    paths = [
        ('like', 259, .335, 64, 36),
        ('love', 164, .145, 76, 21),
        ('like', 369, .055, 84, 24),
        ('care', 75, .49, 96, 19),
        ('care', 462, .23, 92, 18),
    ]
    for i, (kind, center, phase, diameter, drift) in enumerate(paths):
        for offset in (0, .5):
            v = (phase + offset + t*.5) % 1
            angle = tau*v + 2.2*i
            x = center + drift*sin(angle)
            # Smooth speed changes, with no reversal or pause at mid-frame.
            y = H + 64 - (H+128)*(v + .016*sin(tau*v+i))
            size = diameter*(.91 + .085*cos(angle+.8))
            stamp(out, reaction(kind), 2*x, 2*y, 2*size, rotation=5*sin(angle+.4))
    return out.resize((W, H), Image.Resampling.LANCZOS)


@lru_cache(None)
def bloom(side):
    # Nested petals with a curled rim, a darker base and a specular highlight.
    y, x = np.mgrid[-1:1:240j, -1:1:240j]
    out = np.zeros((240,240,4))
    for j in range(21):
        a = j*2.4
        r = .96*(1-j/22)**.84
        u = (x*cos(a)+y*sin(a))/r
        v = (y*cos(a)-x*sin(a))/r
        edge = 1-.08*np.cos(7*u+a) - .65*u*u
        depth = edge-v
        mask = (u*u+(v-.43)**2<.51) & (depth>0)
        light = .27+.57*np.exp(-3*depth)+.12*np.cos(a)+.07*np.cos(u*8+a)
        if side:
            light += .22*np.exp(-18*(x+.3)**2)
        highlight = 115*np.exp(-((depth-.067)*31)**2-8*(u+.23)**2)
        out[mask,:3] = (light[...,None]*[245,5,40]+highlight[...,None])[mask]
        out[mask,3] = 255
    flower = Image.fromarray(out.clip(0,255).astype('uint8'))
    if not side:
        return flower
    im = Image.new('RGBA',(240,240))
    d = ImageDraw.Draw(im)
    d.polygon([(53,91),(185,99),(160,183),(118,208),(72,185)],'#a90523')
    for i in range(6):
        d.ellipse((45+12*i,67+8*i,160+9*i,196-5*i), ('#73091b','#df1544','#ff5572','#e30634','#a60326','#73051b')[i])
    stamp(im,flower,120,81,177,101)
    d.polygon([(70,157),(106,187),(121,168),(132,190),(171,161),(139,203),(111,213)],'#64842b')
    return im


def roses(t):
    out = canvas()
    rng = random.Random(3005)
    leaf = Image.new('RGBA',(160,100))
    d = ImageDraw.Draw(leaf)
    for k in range(27):
        d.ellipse((k,16+k,159-k,84-k), (54+3*k,91+3*k,20+2*k))
    d.line((0,50,159,50),'#d0db7f',3)
    for i in range(36):
        v = (rng.random()+t)%1
        x = rng.uniform(0,W)+57*sin(v*tau+i)
        y = H*(v*1.36-.18)
        size = 35+(i/36)**3*145
        tilt = sin(2*v*tau+i)
        angle = i*43+v*360*(-1 if i%2 else 1)
        if i%4==0:
            stamp(out,leaf,x,y,size,size*(.08+.38*abs(tilt)),angle)
        else:
            sprite = Image.blend(bloom(False),bloom(True),min(1,abs(tilt)**3*1.6))
            stamp(out,sprite,x,y,size,size*(1-.2*abs(tilt)),angle)
    return out


@lru_cache(None)
def branch(seed):
    rng = random.Random(seed)
    im = Image.new('RGBA',(360,260))
    d = ImageDraw.Draw(im)
    d.line((0,130,273,130),'#47381d',9)
    for layer in range(4):
        for i in range(103):
            x = rng.uniform(0,271)
            a = rng.uniform(-1.24,1.24)*(1-.6*x/271)
            length = rng.uniform(58,127)*(1-.18*layer)
            power = rng.uniform(.45,1.25)*(.67+.13*layer)
            color = tuple(int(c*power) for c in (20,93,56))
            end = (x+length*cos(a),130+length*sin(a))
            d.polygon([(x,126),end,(x,135)], color)
            d.line((x,128,*end), tuple(c+14 for c in color),1)
    return im


@lru_cache(None)
def flake():
    im = Image.new('RGBA',(200,200))
    d = ImageDraw.Draw(im)
    for i in range(6):
        a = i*pi/3
        def point(r, offset=0):
            return (100+r*cos(a)-offset*sin(a),100+r*sin(a)+offset*cos(a))
        d.line((point(0),point(91)), '#ffdf8b', 6)
        for s in (-1,1):
            for r in [29,53,69]:
                d.line((point(r),point(r+17,17*s)),'#ffe4a7',6)
        d.polygon([point(76),point(84,8),point(98),point(84,-8)],'#fff0c2')
    return im


def pine(t):
    out = canvas()
    u = tau*t
    for i,(x,y,w) in enumerate([(214,72,94),(458,312,111),(88,412,72),(103,811,119),(414,883,70)]):
        x += 13*sin(i+u)
        stamp(out,shine((244,195,90)),x,y,w*1.74,opacity=.35)
        stamp(out,flake(),x,y,w,rotation=14*sin(i+u),opacity=.72+.26*sin(u*2+i))
    for k in range(2):
        for i in range(15):
            x = W*k+(2*k-1)*(28+22*cos(i*2))
            y = i*70
            stamp(out,branch(i%5),x,y,282,200,180*k+42*sin(i*2.3+k)+2*cos(u+i))
        for i in range(9):
            stamp(out,branch(i%5),i*69,k*H+(2*k-1)*46,247,165,180*k-90+35*sin(i+u)*.25+32*cos(i))
    for i in range(23):
        v = (t+i*.618)%1
        stamp(out,shine((171,245,248),True), (i*175)%W, v*1040-40, 23+17*sin(u+i),opacity=.55)
    return out


@lru_cache(None)
def star():
    im = Image.new('RGBA',(100,100))
    points = [(50+(48 if k%2==0 else 23)*sin(k*pi/5),
               50-(48 if k%2==0 else 23)*cos(k*pi/5)) for k in range(10)]
    d = ImageDraw.Draw(im)
    for k in range(10):
        d.polygon([(50,50),points[k],points[(k+1)%10]],('#fff5af','#edab4e')[k%2])
    return im


def holiday(t):
    out = canvas()
    rng = random.Random(733)
    u = t*tau
    for k in range(2):
        for i in range(11):
            stamp(out,branch(i%5),i*60,k*H,300,216,180*k-90+37*sin(i)+3*sin(u))
        for i in range(28):
            x = rng.uniform(-55,595)
            y = (1-2*k)*(80*cos(x/108+u)+32)+k*H
            stamp(out,shine((23,147,0)),x,y,425,opacity=.22)
        for i in range(162):
            a = rng.uniform(0,pi)
            x = 262+274*cos(a)+rng.gauss(0,18)
            y = 337-293*sin(a)+rng.gauss(0,32)
            if k:
                x,y = W-x,H-y
            spark = (.5+.5*cos(3*u+i*1.3))**3
            col = rng.choice([(255,255,198),(213,255,163),(255,201,94)])
            if i%13==0:
                col = rng.choice([(255,52,17),(205,238,255),(85,255,93)])
                stamp(out,shine(col),x,y,46+spark*24,opacity=.44+spark*.4)
            else:
                stamp(out,shine(col,True),x+14*sin(u+i),y+9*sin(u),rng.uniform(6,23)*(1+spark),opacity=.07+.9*spark)
        x,y = (456,151) if k==0 else (68,816)
        stamp(out,shine((255,209,71)),x,y,143,opacity=.79)
        stamp(out,star(),x,y,53,rotation=23*sin(u+k))
    return out


def gold(t):
    out = canvas()
    rng = random.Random(204)
    for i in range(253):
        phase = rng.random()
        a = tau*(t+phase)
        x = rng.choice([0,1])
        x = x*W+(1-2*x)*(rng.random()**2*196-13)
        y = rng.random()*H
        if i%4==0:
            x = rng.uniform(0,W)
            y = rng.choice([0,H])+rng.gauss(0,98)
        x += 16*sin(a)
        y += 42*cos(a)
        spark = (.5+.5*sin(a*(2+i%3)))**3
        w = rng.uniform(13,54)*(1+.55*spark)
        if i%7==0:
            stamp(out,shine((248,152,28)),x,y,170,opacity=.08+.13*spark)
        stamp(out,shine((255,188,57),i%3==0),x,y,w*.71,w,rotation=15,opacity=.25+.75*spark)
        if spark>.55:
            stamp(out,shine((255,244,192),True),x,y,w*.41,w*.85,rotation=15,opacity=spark)
    return out


def feather(im, beam):
    # Native VP9 on some mobile builds ignores alpha and keys black.
    # Taper the RGB under soft edges so the fallback retains the glow
    # instead of showing an opaque rectangle around every light source.
    pixels = np.array(im)
    a = pixels[:, :, 3:4].astype('f') / 255
    gain = np.minimum(1, (a / (.84 if beam else .46))**.87)
    pixels[:, :, :3] = pixels[:, :, :3] * gain
    pixels[:, :, 3:4] = pixels[:, :, 3:4] * np.sqrt(gain)
    return Image.fromarray(pixels)


EFFECTS = {
    28: ('Club Lights', club_lights),
    29: ('Laser Line Glow', laser_glow),
    30: ('Twin Disco Glow', disco),
    31: ('Stage Beams', stage_beams),
    32: ('Cute Hearts', hearts),
    33: ('Reactions', reactions),
    34: ('Rose Shower', roses),
    35: ('Holiday Sparkle', holiday),
    36: ('Mistletoe Frame', pine),
    37: ('Gold Glimmer', gold),
}


def render(number):
    key = f'effect_{number}'
    name, draw_frame = EFFECTS[number]
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        video = Path(tmp) / f'{key}.webm'
        thumbnail = Path(tmp) / f'{key}_thumb.jpg'
        command = [
            'ffmpeg', '-v', 'error', '-f', 'rawvideo', '-pix_fmt', 'rgba',
            '-s', f'{W}x{H}', '-framerate', '30', '-i', '-', '-an',
            '-c:v', 'libvpx-vp9', '-pix_fmt', 'yuva420p', '-auto-alt-ref', '0',
            '-row-mt', '1', '-threads', '3', '-deadline', 'good', '-cpu-used', '4',
            '-crf', '29' if number in (35, 36) else '25', '-b:v', '0',
            '-g', str(FRAMES), str(video),
        ]
        with subprocess.Popen(command, stdin=subprocess.PIPE) as proc:
            for i in range(FRAMES):
                im = draw_frame(i / FRAMES)
                if number not in (29, 31):  # These already encode the mobile key ramp.
                    im = feather(im, number == 28)
                proc.stdin.write(im.tobytes())
                if i == 12:
                    if number == 33:
                        thumb = reactions_thumb()
                    else:
                        thumb = Image.new('RGB', (W, H), '#100e1b')
                        thumb.paste(im, mask=im.getchannel('A'))
                    thumb.resize((360, 640), Image.Resampling.LANCZOS).save(
                        thumbnail, quality=92
                    )
        if proc.returncode:
            raise subprocess.CalledProcessError(proc.returncode, command)
        video.replace(OUT / video.name)
        thumbnail.replace(OUT / thumbnail.name)
    print(key, name, flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('numbers', type=int, nargs='*', help='Effect numbers, 28 to 37')
    parser.add_argument('--catalog', action='store_true', help='Only regenerate JSON')
    args = parser.parse_args()
    if set(args.numbers) - EFFECTS.keys():
        parser.error('Expected effect numbers 28 to 37')
    catalog = {}
    for n, (name, _) in EFFECTS.items():
        key = f'effect_{n}'
        version = {29: 5, 31: 2, 33: 2}.get(n, 1)
        catalog[key] = dict(
            name=name, order=n, enabled=True, blend='screen',
            videoUrl=f'{URL}{key}.webm?v={version}',
            thumbUrl=f'{URL}{key}_thumb.jpg?v={version}',
        )
        if not args.catalog and (not args.numbers or n in args.numbers):
            render(n)
    manifest = ROOT / 'tool/remote_catalogs/effects_28_37.json'
    manifest.write_text(json.dumps(catalog, indent=2) + '\n')
