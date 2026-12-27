import sys, os, urllib.request
sys.path.insert(0, "Tools/probe")
from render import *
from PIL import Image
V = lambda **k: {"values": k}
def look(mono=False, sh=None, hi=None, **k):
    a = {"values": k, "isMonochrome": mono, "grading": {}}
    if sh: a["grading"]["shadows"] = dict(hue=sh[0], saturation=sh[1])
    if hi: a["grading"]["highlights"] = dict(hue=hi[0], saturation=hi[1])
    return a
GOOD = {"clear": V(brilliance=18, contrast=8, vibrance=14, clarity=8, dehaze=6), "teal": look(sh=(200, 26), hi=(65, 20), contrast=14, highlights=-18, saturation=-6),
        "mono": look(True, contrast=10), "warm": V(temperature=22, vibrance=10), "moody": V(exposure=-.5, contrast=14, saturation=-18, vignette=-20)}
def scaled(a, k):
    b = dict(a, values={n: float(np.clip(v * k, -100, 100)) for n, v in a["values"].items()})
    if a.get("grading"): b["grading"] = {z: dict(w, saturation=min(w["saturation"] * k, 100)) for z, w in a["grading"].items()}
    return b
BAD = {"neon": V(saturation=90, vibrance=80, contrast=50), "blown": V(exposure=2.4), "black": V(exposure=-3), "green": V(tint=-90, temperature=-20), "crunch": V(clarity=100, texture=100, drama=80, contrast=40), "fog": V(contrast=-70, blackPoint=-70)}
os.makedirs("out/img", exist_ok=True)
for i in [10, 28, 57, 64, 177, 237, 274, 292, 342, 628, 684, 836]:
    f = f"out/{i}.jpg"; r = urllib.request.Request(f"https://picsum.photos/id/{i}/900/600", headers={"User-Agent": "Mozilla/5.0"})
    open(f, "wb").write(urllib.request.urlopen(r).read()); img = load(f, 480)
    out = {"base": to8(img)}
    for n, a in GOOD.items():
        for k in (1, 2.5): out[f"good-{n}-{k}"] = to8(apply(img, scaled(a, k)))
    for n, a in BAD.items(): out[f"bad-{n}"] = to8(apply(img, a))
    for n, x in out.items(): Image.fromarray(x).save(f"out/img/{i}_{n}.png")
