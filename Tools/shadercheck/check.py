#!/usr/bin/env python3
"""Runs the app's shader code on the CPU: checks its invariants, and optionally renders photos.

    pip install numpy scipy pillow
    python Tools/shadercheck/check.py                        # invariants only
    python Tools/shadercheck/check.py --render photo.jpg out # plus one image per adjustment
"""
import ctypes, pathlib, subprocess, sys, tempfile

import numpy as np
from scipy.ndimage import gaussian_filter

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent


def build():
    out = pathlib.Path(tempfile.mkdtemp()) / "kernels.so"
    subprocess.run(["clang++", "-std=c++17", "-O2", "-shared", "-fPIC", "-Wno-return-type-c-linkage",
                    f"-I{HERE}", f"-I{HERE}/include", f"-I{ROOT}/Penumbra/Render", "-o", out, HERE / "check.cpp"], check=True)
    return ctypes.CDLL(str(out))


LIB = build()
FLOATS = ctypes.POINTER(ctypes.c_float)


def run(name, shape, a=None, b=None, c=None, p=()):
    h, w = shape
    out = np.zeros((h, w, 4), np.float32)
    keep = [np.ascontiguousarray(x, np.float32) if x is not None else None for x in (a, b, c)]
    params = np.asarray(list(p) + [0], np.float32)
    ptr = lambda x: x.ctypes.data_as(FLOATS) if x is not None else None
    getattr(LIB, name + "_run")(*map(ptr, keep), ptr(params), ptr(out), w, h)
    return out


class Photo:
    """Same order of operations as RenderPipeline.swift."""

    def __init__(self, linear):
        self.px, self.shape = linear, linear.shape[:2]
        self.long = max(self.shape)

    def k(self, name, *images, p=()):
        images = list(images) + [None] * (2 - len(images))
        return run(name, self.shape, self.px, images[0], images[1], p)

    def blur(self, img, fraction):
        r = fraction * self.long
        return np.stack([gaussian_filter(img[..., i], r, mode="nearest") for i in range(4)], -1)

    def guided(self, stats, radius, eps, *extra):
        mean = self.blur(self.k(stats, *extra), radius)
        return self.blur(run("pnGuidedCoefficients", self.shape, mean, p=[eps]), radius)

    def light(self, gains=(1, 1, 1), exposure=0, contrast=0, highlights=0, shadows=0, whites=0, blacks=0,
              brightness=0, black_point=0, brilliance=0, drama=0):
        base = self.guided("pnToneStats", 0.02, 0.012)
        self.px = self.k("pnLight", base, p=[*gains, exposure, contrast, highlights, shadows, whites, blacks,
                                             brightness, black_point, brilliance, drama])
        return self

    def local(self, clarity=0, texture=0, drama=0):
        wide, fine = self.guided("pnToneStats", 0.02, 0.012), self.guided("pnToneStats", 0.0022, 0.004)
        self.px = self.k("pnLocalContrast", wide, fine, p=[clarity, texture, drama])
        return self

    def dehaze(self, amount):
        self.px = self.k("pnDehaze", self.guided("pnVeilStats", 0.03, 0.004), p=[amount])
        return self

    def color(self, vibrance=0, saturation=0, hue=0):
        self.px = self.k("pnColorize", p=[vibrance, saturation, hue])
        return self

    def mixer(self, hue=(0,) * 8, sat=(0,) * 8, lum=(0,) * 8, mono=0):
        self.px = self.k("pnMixer", p=[*hue, *sat, *lum, mono])
        return self

    def grade(self, low=(0, 0, 0), mid=(0, 0, 0), high=(0, 0, 0), all_=(0, 0, 0), blending=0.5, balance=0):
        self.px = self.k("pnGrade", p=[*low, *mid, *high, *all_, blending, balance])
        return self

    def sharpen(self, amount, masking=0):
        self.px = self.k("pnSharpen", self.blur(self.px, 0.0006), self.guided("pnToneStats", 0.0022, 0.004), p=[amount, masking])
        return self

    def denoise(self, amount, color=0):
        self.px = self.k("pnDenoise", self.guided("pnToneStats", 0.0018, 0.0004 + 0.006 * amount * amount),
                         self.blur(self.px, 0.004), p=[amount, color])
        return self

    def glow(self, amount):
        self.px = self.k("pnGlow", self.blur(self.px, 0.02), p=[amount])
        return self

    def vignette(self, amount, midpoint=.5, roundness=0, feather=.5):
        h, w = self.shape
        self.px = self.k("pnVignette", p=[w / 2, h / 2, w / 2, h / 2, amount, midpoint, roundness, feather])
        return self

    def grain(self, amount, size=.25, roughness=.5):
        self.px = self.k("pnGrain", p=[0, 0, self.long * (0.0006 + 0.0022 * size), amount, roughness])
        return self


def srgb(v):
    v = np.clip(v, 0, 1)
    return np.where(v <= 0.0031308, v * 12.92, 1.055 * v ** (1 / 2.4) - 0.055)


def linear(v):
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


NEUTRAL = {
    "light": lambda p: p.light(), "local contrast": lambda p: p.local(), "dehaze": lambda p: p.dehaze(0),
    "color": lambda p: p.color(), "mixer": lambda p: p.mixer(), "grade": lambda p: p.grade(),
    "sharpen": lambda p: p.sharpen(0), "denoise": lambda p: p.denoise(0), "glow": lambda p: p.glow(0),
    "vignette": lambda p: p.vignette(0), "grain": lambda p: p.grain(0),
}

EXTREMES = {
    "exposure": lambda p, s: p.light(exposure=5 * s), "contrast": lambda p, s: p.light(contrast=s),
    "highlights": lambda p, s: p.light(highlights=s), "shadows": lambda p, s: p.light(shadows=s),
    "whites": lambda p, s: p.light(whites=s), "blacks": lambda p, s: p.light(blacks=s),
    "brightness": lambda p, s: p.light(brightness=s), "black point": lambda p, s: p.light(black_point=s),
    "brilliance": lambda p, s: p.light(brilliance=s), "drama": lambda p, s: p.light(drama=max(s, 0)).local(drama=max(s, 0)),
    "clarity": lambda p, s: p.local(clarity=s), "texture": lambda p, s: p.local(texture=s), "dehaze": lambda p, s: p.dehaze(s),
    "vibrance": lambda p, s: p.color(vibrance=s), "saturation": lambda p, s: p.color(saturation=s),
    "hue": lambda p, s: p.color(hue=180 * s),
    "mixer": lambda p, s: p.mixer([s] * 8, [s] * 8, [s] * 8), "mono": lambda p, s: p.mixer(lum=[s] * 8, mono=1),
    "grade": lambda p, s: p.grade((.1, -.1, s * .2), (0, .1, 0), (-.1, 0, 0), (0, 0, s * .1), .5, s),
    "sharpen": lambda p, s: p.sharpen(1, (s + 1) / 2), "denoise": lambda p, s: p.denoise(1, 1),
    "glow": lambda p, s: p.glow(1), "vignette": lambda p, s: p.vignette(s, .5, s, .5), "grain": lambda p, s: p.grain(1),
}


def check():
    failures = []

    def expect(ok, message):
        if not ok:
            failures.append(message)

    rng = np.random.default_rng(3)
    # Colours a photo pipeline really meets: black, deep shadow, out-of-gamut negatives, HDR highlights.
    img = np.ones((64, 96, 4), np.float32)
    img[..., :3] = rng.uniform(-0.02, 1.0, (64, 96, 3)) ** 1
    img[:8, :, :3] = 0
    img[8:16, :, :3] = rng.uniform(1, 6, (8, 96, 3))
    img[16:20, :, :3] = 1

    for name, f in NEUTRAL.items():
        error = np.abs(f(Photo(img)).px - img)
        # Colour-space round trips are allowed float noise, relative to how bright the pixel is.
        expect((error / np.maximum(np.abs(img), 1)).max() < 2e-3, f"{name} is not neutral at zero ({error.max():.4f})")
    for name, f in EXTREMES.items():
        for s in (-1, 1):
            out = f(Photo(img), s).px
            expect(np.isfinite(out).all(), f"{name} {s:+d} produces NaN or infinity")
            expect(np.abs(out[20:, :, :3]).max() < 60, f"{name} {s:+d} blows up ({np.abs(out[20:]).max():.0f})")
            expect(np.abs(out[..., 3] - 1).max() < 1e-6, f"{name} {s:+d} changes alpha")

    # A grey ramp must stay in order: no slider may turn a brighter tone darker than its neighbour.
    ramp = np.ones((32, 512, 4), np.float32)
    ramp[..., :3] = linear(np.linspace(0, 1, 512))[None, :, None]
    for name in ("exposure", "contrast", "highlights", "shadows", "whites", "blacks", "brightness", "black point", "brilliance"):
        for s in (-1, -0.5, 0.5, 1):
            row = srgb(EXTREMES[name](Photo(ramp), s).px[16, :, 1])
            drop = (np.maximum.accumulate(row) - row).max()
            expect(drop < 0.004, f"{name} {s:+.1f} reverses tones by {drop:.3f}")
    # And each must move the picture the way its name says.
    middle = lambda name, s: srgb(EXTREMES[name](Photo(ramp), s).px[16, :, 1]).mean()
    start = srgb(ramp[16, :, 1]).mean()
    for name in ("exposure", "highlights", "shadows", "whites", "blacks", "brightness"):
        scale = 0.2 if name == "exposure" else 1
        expect(middle(name, -scale) < start < middle(name, scale), f"{name} moves the wrong way")
    expect(middle("black point", 1) < start < middle("black point", -1), "black point moves the wrong way")

    # Masks
    shape = (100, 200)
    lin = run("pnLinearMask", shape, p=[0, 100, 0, 0])[..., 0]  # start at the top, end at the bottom
    expect(lin[0].min() > 0.99 and lin[-1].max() < 0.01 and abs(lin[50].mean() - 0.5) < 0.02, "linear gradient direction")
    rad = run("pnRadialMask", shape, p=[100, 50, 40, 20, 1, 0, 0.5])[..., 0]
    expect(rad[50, 100] > 0.99 and rad[50, 145] == 0 and rad[50, 130] > 0 and rad[75, 100] == 0, "radial gradient shape")
    a, b = rng.random((10, 10, 4)), rng.random((10, 10, 4))
    combine = lambda x, y, op: run("pnCombineMask", (10, 10), x, y, p=[op])[..., 0]
    expect(np.allclose(combine(a, a, 0), a[..., 0]) and np.allclose(combine(a, a, 2), a[..., 0]), "a mask combined with itself changes")
    expect((combine(a, b, 0) >= combine(a, b, 2)).all() and (combine(a, b, 1) <= a[..., 0] + 1e-6).all(), "mask combination order")
    red = np.ones((10, 10, 4)); red[..., :3] = [.6, .05, .04]
    green = np.ones((10, 10, 4)); green[..., :3] = [.1, .5, .08]
    pick = [.6, .05, .04] + [0] * 9 + [1, .35]
    expect(run("pnColorMask", (10, 10), red, p=pick)[0, 0, 0] > 0.99, "colour range misses its own sample")
    expect(run("pnColorMask", (10, 10), green, p=pick)[0, 0, 0] < 0.01, "colour range picks the opposite colour")

    for message in failures:
        print("FAIL", message)
    print(f"{len(failures)} shader check(s) failed" if failures else "all shader checks passed")
    return not failures


def load(path, size=900):
    from PIL import Image
    im = Image.open(path).convert("RGB")
    im.thumbnail((size, size), Image.LANCZOS)
    out = np.ones((im.height, im.width, 4), np.float32)
    out[..., :3] = linear(np.asarray(im) / 255.0)
    return out


def save(photo, path):
    from PIL import Image
    px = photo.px if isinstance(photo, Photo) else photo
    Image.fromarray((srgb(px[..., :3]) * 255 + 0.5).astype(np.uint8)).save(path)


if __name__ == "__main__":
    ok = check()
    if len(sys.argv) > 3 and sys.argv[1] == "--render":
        out = pathlib.Path(sys.argv[3])
        out.mkdir(parents=True, exist_ok=True)
        img = load(sys.argv[2])
        save(img, out / "original.png")
        for name, f in EXTREMES.items():
            for s, tag in ((-0.6, "minus"), (0.6, "plus")):
                save(f(Photo(img), s), out / f"{name.replace(' ', '-')}-{tag}.png")
    sys.exit(0 if ok else 1)
