// Thin Core Image wrappers. The maths is in PenumbraMath.h.
// Build settings: MTL_COMPILER_FLAGS = -fcikernel, MTLLINKER_FLAGS = -cikernel.
#include <metal_stdlib>
#include <CoreImage/CoreImage.h>
using namespace metal;
#include "PenumbraMath.h"

namespace coreimage {
// Photos have no transparency, but filters can leave soft edges, so alpha is carried through.
static inline float4 keepAlpha(float3 c, sample_t s) { return float4(c, s.a); }

/// Selections are grey images with alpha 1.
static inline float4 grey(float v) { return float4(v, v, v, 1.0f); }
}  // namespace coreimage

extern "C" {
namespace coreimage {

// -- Base layers

float4 pnToneStats(sample_t image) {
    float t = pn::tone(image.rgb);
    return pn::guidedStats(t, t);
}

float4 pnVeilStats(sample_t image) {
    float3 c = image.rgb;
    return pn::guidedStats(pn::tone(c), clamp(min(c.r, min(c.g, c.b)), 0.0f, 1.0f));
}

float4 pnMaskStats(sample_t image, sample_t mask) {
    return pn::guidedStats(pn::tone(image.rgb), mask.r);
}

float4 pnGuidedCoefficients(sample_t mean, float epsilon) {
    return float4(pn::guidedCoefficients(mean, epsilon), 0.0f, 1.0f);
}

float4 pnGuidedMask(sample_t image, sample_t coefficients) {
    float v = clamp(pn::guidedValue(pn::tone(image.rgb), coefficients.xy), 0.0f, 1.0f);
    // Tighten the ramp a little: the filter leaves a faint veil around the selection.
    v = smoothstep(0.08f, 0.92f, v);
    return float4(v, v, v, 1.0f);
}

// -- Light, colour, detail

float4 pnLight(sample_t image, sample_t base, float3 gains, float4 light1, float4 light2, float2 light3) {
    float b = pn::guidedValue(pn::tone(image.rgb), base.xy);
    return keepAlpha(pn::light(image.rgb, b, gains, light1, light2, light3), image);
}

float4 pnLocalContrast(sample_t image, sample_t wide, sample_t fine, float clarity, float grit, float drama) {
    float t = pn::tone(image.rgb);
    return keepAlpha(pn::localContrast(image.rgb, pn::guidedValue(t, wide.xy), pn::guidedValue(t, fine.xy),
                                       clarity, grit, drama), image);
}

float4 pnDehaze(sample_t image, sample_t veil, float amount) {
    float v = pn::guidedValue(pn::tone(image.rgb), veil.xy);
    return keepAlpha(pn::dehaze(image.rgb, v, amount), image);
}

float4 pnColorize(sample_t image, float3 params) { return keepAlpha(pn::colorize(image.rgb, params), image); }

float4 pnMixer(sample_t image, float4 hueA, float4 hueB, float4 satA, float4 satB, float4 lumA, float4 lumB, float mono) {
    return keepAlpha(pn::mixColors(image.rgb, hueA, hueB, satA, satB, lumA, lumB, mono), image);
}

float4 pnGrade(sample_t image, float3 shadows, float3 midtones, float3 highlights, float3 overall,
               float blending, float balance) {
    return keepAlpha(pn::grade(image.rgb, shadows, midtones, highlights, overall, blending, balance), image);
}

float4 pnSharpen(sample_t image, sample_t blurred, sample_t edges, float amount, float masking) {
    return keepAlpha(pn::sharpen(image.rgb, pn::tone(blurred.rgb), edges.x, amount, masking), image);
}

float4 pnDenoise(sample_t image, sample_t smoothed, sample_t blurred, float amount, float color) {
    float t = pn::guidedValue(pn::tone(image.rgb), smoothed.xy);
    return keepAlpha(pn::denoise(image.rgb, t, blurred.rgb, amount, color), image);
}

float4 pnDefringe(sample_t image, sample_t edges, float amount) {
    return keepAlpha(pn::defringe(image.rgb, edges.x, amount), image);
}

// -- Effects

float4 pnGlow(sample_t image, sample_t bloom, float amount) {
    return keepAlpha(pn::glow(image.rgb, bloom.rgb, amount), image);
}

float4 pnVignette(sample_t image, float2 centre, float2 halfSize, float4 params, destination dest) {
    float2 p = (dest.coord() - centre) / halfSize;
    return keepAlpha(pn::vignette(image.rgb, p, halfSize.x / halfSize.y, params), image);
}

float4 pnGrain(sample_t image, float2 origin, float cellSize, float amount, float roughness, destination dest) {
    return keepAlpha(pn::grain(image.rgb, (dest.coord() - origin) / cellSize, amount, roughness), image);
}

float4 pnLensFalloff(sample_t image, float2 centre, float halfDiagonal, float amount, destination dest) {
    return keepAlpha(pn::lensFalloff(image.rgb, length(dest.coord() - centre) / halfDiagonal, amount), image);
}

// -- Masks

float4 pnLinearMask(float2 start, float2 end, destination dest) {
    return grey(pn::linearMask(dest.coord(), start, end));
}

float4 pnRadialMask(float2 centre, float2 radii, float2 axis, float feather, destination dest) {
    return grey(pn::radialMask(dest.coord(), centre, radii, axis, feather));
}

float4 pnColorMask(sample_t image, float3 a, float3 b, float3 c, float3 d, float count, float tolerance) {
    float v = pn::colorMask(image.rgb, a, tolerance);
    if (count > 1.5f) { v = max(v, pn::colorMask(image.rgb, b, tolerance)); }
    if (count > 2.5f) { v = max(v, pn::colorMask(image.rgb, c, tolerance)); }
    if (count > 3.5f) { v = max(v, pn::colorMask(image.rgb, d, tolerance)); }
    return grey(v);
}

float4 pnToneRangeMask(sample_t image, float low, float high, float softness) {
    return grey(pn::rangeMask(pn::tone(image.rgb), low, high, softness));
}

float4 pnDepthRangeMask(sample_t depth, float low, float high, float softness) {
    return grey(pn::rangeMask(depth.r, low, high, softness));
}

float4 pnCombineMask(sample_t a, sample_t b, float op) { return grey(pn::combineMask(a.r, b.r, op)); }

float4 pnInvertMask(sample_t mask) { return grey(1.0f - mask.r); }

float4 pnBlend(sample_t original, sample_t edited, sample_t mask) {
    return mix(original, edited, clamp(mask.r, 0.0f, 1.0f));
}

/// style: 0 coloured overlay, 1 white on black, 2 photo on black.
float4 pnMaskOverlay(sample_t image, sample_t mask, float3 color, float opacity, float style) {
    if (style > 1.5f) { return keepAlpha(image.rgb * mask.r, image); }
    if (style > 0.5f) { return keepAlpha(float3(pn::decode1(mask.r)), image); }
    float3 dimmed = float3(pn::luminance(image.rgb)) * 0.55f + color * 0.45f;
    return keepAlpha(mix(image.rgb, dimmed, mask.r * opacity), image);
}

/// Shows clipped pixels: red where highlights are lost, blue where shadows are.
float4 pnClipping(sample_t image) {
    float3 v = pn::encode(image.rgb);
    if (max(v.r, max(v.g, v.b)) >= 0.998f) { return float4(1.0f, 0.05f, 0.03f, image.a); }
    if (max(v.r, max(v.g, v.b)) <= 0.004f) { return float4(0.05f, 0.15f, 1.0f, image.a); }
    return keepAlpha(float3(pn::luminance(image.rgb)) * 0.6f, image);
}

// -- Lens blur

float4 pnDefocus(sample_t depth, float focus, float range) { return grey(pn::defocus(depth.r, focus, range)); }

/// Lets bright points outweigh their surroundings while blurring, as they do through a lens.
float4 pnHighlightLift(sample_t image) {
    float l = pn::luminance(image.rgb);
    return keepAlpha(image.rgb * (1.0f + 3.0f * smoothstep(0.65f, 1.0f, l)), image);
}

float4 pnHighlightRestore(sample_t image) {
    float3 c = image.rgb;
    return keepAlpha(float3(pn::shoulder1(c.r, 0.8f, 1.05f), pn::shoulder1(c.g, 0.8f, 1.05f),
                            pn::shoulder1(c.b, 0.8f, 1.05f)), image);
}

}  // namespace coreimage
}  // extern "C"
