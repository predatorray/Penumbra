// Runs the shipping kernels over RGBA float buffers. Built and driven by check.py.
#include "Kernels.metal"
using namespace coreimage;

static float4 px(const float *b, int i) { return float4(b[i * 4], b[i * 4 + 1], b[i * 4 + 2], b[i * 4 + 3]); }
static void put(float *b, int i, float4 v) { for (int c = 0; c < 4; c++) b[i * 4 + c] = v[c]; }
static float2 v2(const float *p) { return float2(p[0], p[1]); }
static float3 v3(const float *p) { return float3(p[0], p[1], p[2]); }
static float4 v4(const float *p) { return float4(p[0], p[1], p[2], p[3]); }
// Core Image coordinates have their origin at the bottom left; buffers here are top row first.
static destination at(int i, int w, int h) { return destination{float2(i % w + 0.5f, h - (i / w) - 0.5f)}; }

#define KERNEL(name, body) \
    extern "C" void name##_run(const float *a, const float *b, const float *c, const float *p, float *out, int w, int h) { \
        for (int i = 0; i < w * h; i++) put(out, i, body); }

KERNEL(pnToneStats, pnToneStats(px(a, i)))
KERNEL(pnVeilStats, pnVeilStats(px(a, i)))
KERNEL(pnMaskStats, pnMaskStats(px(a, i), px(b, i)))
KERNEL(pnGuidedCoefficients, pnGuidedCoefficients(px(a, i), p[0]))
KERNEL(pnGuidedMask, pnGuidedMask(px(a, i), px(b, i)))
KERNEL(pnLight, pnLight(px(a, i), px(b, i), v3(p), v4(p + 3), v4(p + 7), v2(p + 11)))
KERNEL(pnLocalContrast, pnLocalContrast(px(a, i), px(b, i), px(c, i), p[0], p[1], p[2]))
KERNEL(pnDehaze, pnDehaze(px(a, i), px(b, i), p[0]))
KERNEL(pnColorize, pnColorize(px(a, i), v3(p)))
KERNEL(pnMixer, pnMixer(px(a, i), v4(p), v4(p + 4), v4(p + 8), v4(p + 12), v4(p + 16), v4(p + 20), p[24]))
KERNEL(pnGrade, pnGrade(px(a, i), v3(p), v3(p + 3), v3(p + 6), v3(p + 9), p[12], p[13]))
KERNEL(pnSharpen, pnSharpen(px(a, i), px(b, i), px(c, i), p[0], p[1]))
KERNEL(pnDenoise, pnDenoise(px(a, i), px(b, i), px(c, i), p[0], p[1]))
KERNEL(pnDefringe, pnDefringe(px(a, i), px(b, i), p[0]))
KERNEL(pnGlow, pnGlow(px(a, i), px(b, i), p[0]))
KERNEL(pnVignette, pnVignette(px(a, i), v2(p), v2(p + 2), v4(p + 4), at(i, w, h)))
KERNEL(pnGrain, pnGrain(px(a, i), v2(p), p[2], p[3], p[4], at(i, w, h)))
KERNEL(pnLensFalloff, pnLensFalloff(px(a, i), v2(p), p[2], p[3], at(i, w, h)))
KERNEL(pnLinearMask, pnLinearMask(v2(p), v2(p + 2), at(i, w, h)))
KERNEL(pnRadialMask, pnRadialMask(v2(p), v2(p + 2), v2(p + 4), p[6], at(i, w, h)))
KERNEL(pnColorMask, pnColorMask(px(a, i), v3(p), v3(p + 3), v3(p + 6), v3(p + 9), p[12], p[13]))
KERNEL(pnToneRangeMask, pnToneRangeMask(px(a, i), p[0], p[1], p[2]))
KERNEL(pnCombineMask, pnCombineMask(px(a, i), px(b, i), p[0]))
KERNEL(pnBlend, pnBlend(px(a, i), px(b, i), px(c, i)))
KERNEL(pnMaskOverlay, pnMaskOverlay(px(a, i), px(b, i), v3(p), p[3], p[4]))
