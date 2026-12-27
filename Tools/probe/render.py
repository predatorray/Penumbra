"""CPU version of RenderPipeline.apply + finish, on the app's own shader code."""
import sys, functools
import numpy as np
sys.path.insert(0, "Tools/shadercheck")
import check
from check import Photo, load, srgb, linear, run

NEUTRAL = dict(grainSize=25, grainRoughness=50, vignetteMidpoint=50, vignetteFeather=50, sharpenRadius=25)
BANDS = "red orange yellow green aqua blue purple magenta".split()

def gains(t, m):
    g = np.array([2 ** (0.42 * t + 0.1 * m), 2 ** (-0.3 * m), 2 ** (-0.5 * t + 0.1 * m)])
    return g / (g @ [0.2126, 0.7152, 0.0722])

def curve_table(points, n=1024):
    from scipy.interpolate import PchipInterpolator
    p = np.array(points, float)
    return np.clip(PchipInterpolator(p[:, 0], p[:, 1])(np.clip(np.linspace(0, 1, n), p[0, 0], p[-1, 0])), 0, 1)

def apply(img, a, finish=True):
    v = a.get("values", {})
    g = lambda k: v.get(k, NEUTRAL.get(k, 0))
    q = lambda k: g(k) / 100
    p = Photo(img)
    if g("noiseReduction") or g("colorNoise"): p.denoise(q("noiseReduction"), q("colorNoise"))
    if g("dehaze"): p.dehaze(q("dehaze"))
    if any(g(k) for k in "exposure contrast highlights shadows whites blacks brightness blackPoint brilliance drama temperature tint".split()):
        p.light(gains(q("temperature"), q("tint")), g("exposure"), q("contrast"), q("highlights"), q("shadows"), q("whites"),
                q("blacks"), q("brightness"), q("blackPoint"), q("brilliance"), q("drama"))
    if g("clarity") or g("texture") or g("drama"): p.local(q("clarity"), q("texture"), q("drama"))
    cs = a.get("curves", {})
    for c in (cs.get("base") or []) + [cs]:
        if any(ch in c for ch in ("luma", "red", "green", "blue")):
            x = srgb(p.px[..., :3])
            ident = [[0, 0], [1, 1]]
            pts = lambda ch: (c.get(ch) or {}).get("points", ident)
            for i, ch in enumerate(("red", "green", "blue")):
                t = curve_table(pts(ch)); x[..., i] = np.interp(x[..., i], np.linspace(0, 1, 1024), t)
            t = curve_table(pts("luma")); x = np.interp(x, np.linspace(0, 1, 1024), t)
            px = p.px.copy(); px[..., :3] = linear(x); p.px = px.astype(np.float32)
    if g("vibrance") or g("saturation") or g("hue"): p.color(q("vibrance"), q("saturation"), g("hue"))
    bands = (a.get("mixer") or {}).get("bands") or [{}] * 8
    mono = a.get("isMonochrome", False)
    if mono or any(any(b.values()) for b in bands):
        f = lambda k: [b.get(k, 0) / 100 for b in bands]
        p.mixer(f("hue"), f("saturation"), f("luminance"), 1 if mono else 0)
    gr = a.get("grading") or {}
    def wheel(z):
        w = gr.get(z) or {}
        an, r = np.radians(w.get("hue", 0)), w.get("saturation", 0) / 100 * 0.13
        return (np.cos(an) * r, np.sin(an) * r, w.get("luminance", 0) / 100 * 0.25)
    zones = [wheel(z) for z in ("shadows", "midtones", "highlights", "global")]
    if any(any(z) for z in zones): p.grade(*zones, gr.get("blending", 50) / 100, gr.get("balance", 0) / 100)
    if g("sharpness"): p.sharpen(q("sharpness"), q("sharpenMasking"))
    if g("glow"): p.glow(q("glow"))
    if finish:
        if g("vignette"): p.vignette(q("vignette"), q("vignetteMidpoint"), q("vignetteRoundness"), q("vignetteFeather"))
        if g("grain"): p.grain(q("grain"), q("grainSize"), q("grainRoughness"))
    return p.px

def to8(px): return (srgb(px[..., :3]) * 255 + 0.5).astype(np.uint8)
