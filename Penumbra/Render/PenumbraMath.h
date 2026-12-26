// All of Penumbra's image maths, free of Core Image types so the same code can be compiled and
// tested on the CPU (see Tools/shadercheck). Everything works on extended linear sRGB; tonal
// decisions are made on sRGB-encoded values because that is close to how brightness is perceived.
//
// Every adjustment must be an exact no-op at its neutral value.
#pragma once

namespace pn {

constant float kPi = 3.14159265358979f;

// ---------------------------------------------------------------- Transfer functions and colour

inline float encode1(float v) {
    float a = fabs(v);
    float e = a <= 0.0031308f ? a * 12.92f : 1.055f * pow(a, 1.0f / 2.4f) - 0.055f;
    return v < 0.0f ? -e : e;
}

inline float decode1(float v) {
    float a = fabs(v);
    float d = a <= 0.04045f ? a / 12.92f : pow((a + 0.055f) / 1.055f, 2.4f);
    return v < 0.0f ? -d : d;
}

inline float3 encode(float3 c) { return float3(encode1(c.x), encode1(c.y), encode1(c.z)); }
inline float3 decode(float3 c) { return float3(decode1(c.x), decode1(c.y), decode1(c.z)); }

inline float luminance(float3 linear) { return dot(linear, float3(0.2126f, 0.7152f, 0.0722f)); }

/// Perceptual brightness of a linear colour, 0-1 for normal photos.
inline float tone(float3 linear) { return encode1(max(luminance(linear), 0.0f)); }

inline float cbrt1(float v) { return v < 0.0f ? -pow(-v, 1.0f / 3.0f) : pow(v, 1.0f / 3.0f); }

inline float3 toOKLab(float3 c) {
    float l = cbrt1(0.4122214708f * c.x + 0.5363325363f * c.y + 0.0514459929f * c.z);
    float m = cbrt1(0.2119034982f * c.x + 0.6806995451f * c.y + 0.1073969566f * c.z);
    float s = cbrt1(0.0883024619f * c.x + 0.2817188376f * c.y + 0.6299787005f * c.z);
    return float3(0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s,
                  1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s,
                  0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s);
}

inline float3 fromOKLab(float3 c) {
    float l = c.x + 0.3963377774f * c.y + 0.2158037573f * c.z;
    float m = c.x - 0.1055613458f * c.y - 0.0638541728f * c.z;
    float s = c.x - 0.0894841775f * c.y - 1.2914855480f * c.z;
    l = l * l * l; m = m * m * m; s = s * s * s;
    return float3(4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s,
                  -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s,
                  -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s);
}

/// Hue in degrees, 0-360.
inline float hueOf(float2 ab) {
    float h = atan2(ab.y, ab.x) * 180.0f / kPi;
    return h < 0.0f ? h + 360.0f : h;
}

inline float hueDistance(float a, float b) {
    float d = fabs(a - b);
    return min(d, 360.0f - d);
}

// ---------------------------------------------------------------- Edge-preserving base layer
//
// A guided filter (He et al.) splits brightness into a smooth base that keeps strong edges, and
// detail. Shadows, highlights, clarity, dehaze and noise reduction all build on it, which is what
// keeps halos away. Values are centred on zero to make the most of half-float textures.

/// (guide, input, guide * input, guide * guide), to be blurred.
inline float4 guidedStats(float guide, float input) {
    float g = guide - 0.5f, p = input - 0.5f;
    return float4(g, p, g * p, g * g);
}

/// From blurred stats: slope and offset. Slope is near 0 on flat areas and near 1 across edges.
inline float2 guidedCoefficients(float4 mean, float epsilon) {
    float variance = max(mean.w - mean.x * mean.x, 0.0f);
    float covariance = mean.z - mean.x * mean.y;
    float a = covariance / (variance + epsilon);
    return float2(a, mean.y - a * mean.x);
}

inline float guidedValue(float guide, float2 coefficients) {
    return coefficients.x * (guide - 0.5f) + coefficients.y + 0.5f;
}

// ---------------------------------------------------------------- Light

/// Bends values above `knee` so they approach a ceiling and never clip hard.
inline float shoulder1(float v, float knee, float ceiling) {
    if (v <= knee) { return v; }
    float room = ceiling - knee;
    return knee + room * (1.0f - exp(-(v - knee) / room));
}

/// Contrast around middle grey with both ends pinned.
inline float contrast1(float v, float k) {
    const float pivot = 0.46f;
    if (v <= 0.0f || v >= 1.0f) { return v; }
    if (v < pivot) { return pivot * pow(v / pivot, k); }
    return 1.0f - (1.0f - pivot) * pow((1.0f - v) / (1.0f - pivot), k);
}

/// light1: exposure (stops), contrast, highlights, shadows.
/// light2: whites, blacks, brightness, black point.
/// light3: brilliance, drama. All but exposure are -1 to 1.
inline float3 light(float3 linear, float base, float3 gains, float4 light1, float4 light2, float2 light3) {
    float exposure = exp2(light1.x);
    float3 c = linear * gains * exposure;
    float b = clamp(encode1(decode1(max(base, 0.0f)) * exposure), 0.0f, 1.0f);

    // Local tone: the gain depends only on the base, so texture inside a shadow is lifted with it.
    float shadowWeight = 1.0f - smoothstep(0.0f, 0.62f, b);
    float highlightWeight = smoothstep(0.38f, 1.0f, b);
    float shadows = light1.w + 0.55f * light3.x;
    float highlights = light1.z - 0.45f * light3.x;
    float stops = shadows * 2.5f * shadowWeight * shadowWeight + highlights * 1.5f * highlightWeight;
    // Drama flattens the base; the detail stage exaggerates what sits on top of it.
    stops += light3.y * (0.48f - b) * 2.0f;
    c *= exp2(stops);

    float lift = max(max(light1.x, stops), 0.0f);
    float soften = smoothstep(0.0f, 0.6f, lift);
    if (soften > 0.0f) {
        float3 rolled = float3(shoulder1(c.x, 0.72f, 1.02f), shoulder1(c.y, 0.72f, 1.02f), shoulder1(c.z, 0.72f, 1.02f));
        c = mix(c, rolled, soften);
    }

    float3 v = encode(c);
    float whites = light2.x, blacks = light2.y, brightness = light2.z, point = light2.w * 0.16f;
    for (int i = 0; i < 3; i++) {
        float x = v[i];
        x *= 1.0f + whites * 0.28f * smoothstep(0.25f, 1.0f, x);
        x += blacks * 0.13f * (1.0f - smoothstep(0.0f, 0.5f, x));
        x = point >= 0.0f ? (x - point) / (1.0f - point) : x - point * (1.0f - x);
        if (brightness != 0.0f && x > 0.0f && x < 1.0f) { x = pow(x, exp2(-brightness * 0.85f)); }
        v[i] = x;
    }

    float amount = light1.y + 0.16f * light3.x;
    if (amount != 0.0f) {
        float k = exp2(amount * 0.95f);
        // Half per channel, half on brightness: rich like film without colours going neon.
        float3 perChannel = float3(contrast1(v.x, k), contrast1(v.y, k), contrast1(v.z, k));
        // The floor stops the ratio running away in near-black pixels.
        float l = max(dot(v, float3(0.2126f, 0.7152f, 0.0722f)), 0.02f);
        v = mix(v * (contrast1(l, k) / l), perChannel, 0.5f);
    }
    return decode(v);
}

/// Clarity and texture as changes to brightness only. `drama` boosts the same detail.
inline float3 localContrast(float3 linear, float wideBase, float fineBase, float clarity, float grit, float drama) {
    float t = tone(linear);
    float midtones = 1.0f - pow(fabs(clamp(t, 0.0f, 1.0f) * 2.0f - 1.0f), 3.0f) * 0.75f;
    float wide = t - wideBase, fine = t - fineBase;
    float change = wide * midtones * (clarity * 0.95f + drama * 1.15f) + fine * grit * 1.5f;
    // Limit how far one pixel can move, which is where halos and crunchy noise come from.
    change = 0.28f * tanh(change / 0.28f);
    return decode(encode(linear) + change);
}

/// Haze is a veil of light added on top of the scene. `veil` is the smoothed darkest channel (linear).
inline float3 dehaze(float3 linear, float veil, float amount) {
    if (amount >= 0.0f) {
        float haze = clamp(veil, 0.0f, 1.0f) * amount * 0.85f;
        float3 c = (linear - haze * 0.94f) / max(1.0f - haze, 0.12f);
        // Give back part of the brightness that removing the veil takes away.
        float gain = 1.0f + haze * 0.45f;
        // Keep a trace of the original so nothing falls to flat black.
        return max(c, min(linear, linear * 0.12f)) * gain;
    }
    return mix(linear, float3(0.80f), -amount * 0.34f * (1.0f - 0.35f * clamp(veil, 0.0f, 1.0f)));
}

// ---------------------------------------------------------------- Colour

/// params: vibrance, saturation (-1 to 1), hue (degrees).
inline float3 colorize(float3 linear, float3 params) {
    float3 lab = toOKLab(linear);
    float chroma = length(lab.yz);
    float scale = 1.0f + params.y;
    // Vibrance works on muted colours first and goes easy on skin.
    float muted = 1.0f - smoothstep(0.04f, 0.21f, chroma);
    float skin = 1.0f - 0.55f * (1.0f - smoothstep(12.0f, 38.0f, hueDistance(hueOf(lab.yz), 52.0f)));
    scale *= 1.0f + params.x * (params.x > 0.0f ? muted * skin * 0.95f : 0.35f + 0.4f * muted);
    float r = params.z * kPi / 180.0f;
    float2 ab = lab.yz * max(scale, 0.0f);
    return fromOKLab(float3(lab.x, ab.x * cos(r) - ab.y * sin(r), ab.x * sin(r) + ab.y * cos(r)));
}

/// Shares of the eight hue bands at a given hue. Neighbours cross-fade and always sum to 1.
/// Band centres match HueBand.hueAngle in Swift.
inline void bandWeights(float hue, thread float *weights) {
    const float centre[9] = {25.0f, 55.0f, 105.0f, 145.0f, 195.0f, 260.0f, 300.0f, 345.0f, 385.0f};
    for (int i = 0; i < 8; i++) { weights[i] = 0.0f; }
    float h = hue < 25.0f ? hue + 360.0f : hue;
    for (int i = 0; i < 8; i++) {
        if (h >= centre[i] && h < centre[i + 1]) {
            float t = smoothstep(0.0f, 1.0f, (h - centre[i]) / (centre[i + 1] - centre[i]));
            weights[i] = 1.0f - t;
            weights[(i + 1) % 8] = t;
            return;
        }
    }
    weights[0] = 1.0f;
}

/// Eight-band hue, saturation and luminance. In monochrome, luminance becomes the B&W mix.
inline float3 mixColors(float3 linear, float4 hueA, float4 hueB, float4 satA, float4 satB,
                        float4 lumA, float4 lumB, float mono) {
    float3 lab = toOKLab(linear);
    float chroma = length(lab.yz);
    float weights[8];
    bandWeights(hueOf(lab.yz), weights);
    float hue = 0.0f, sat = 0.0f, lum = 0.0f;
    for (int i = 0; i < 4; i++) {
        hue += weights[i] * hueA[i] + weights[i + 4] * hueB[i];
        sat += weights[i] * satA[i] + weights[i + 4] * satB[i];
        lum += weights[i] * lumA[i] + weights[i + 4] * lumB[i];
    }
    float coloured = smoothstep(0.004f, 0.055f, chroma);
    float strength = coloured * clamp(chroma / 0.13f, 0.35f, 1.0f);
    float L = lab.x * (1.0f + lum * strength * (mono > 0.5f ? 0.62f : 0.42f));
    if (mono > 0.5f) { return fromOKLab(float3(L, 0.0f, 0.0f)); }
    float r = hue * coloured * 32.0f * kPi / 180.0f;
    float2 ab = lab.yz * max(1.0f + sat * coloured, 0.0f);
    return fromOKLab(float3(L, ab.x * cos(r) - ab.y * sin(r), ab.x * sin(r) + ab.y * cos(r)));
}

/// Wheels arrive as (a, b, luminance) already scaled. blending is 0-1, balance -1 to 1.
inline float3 grade(float3 linear, float3 shadows, float3 midtones, float3 highlights, float3 overall,
                    float blending, float balance) {
    float3 lab = toOKLab(linear);
    float L = clamp(lab.x, 0.0f, 1.0f);
    float split = 0.52f - balance * 0.22f, width = 0.12f + blending * 0.42f;
    float high = smoothstep(split - width * 0.5f, split + width, L);
    float low = 1.0f - smoothstep(split - width, split + width * 0.5f, L);
    float middle = clamp(1.0f - high - low, 0.0f, 1.0f) + 0.35f * min(high, low) + 0.25f * (1.0f - fabs(L * 2.0f - 1.0f));
    // Pure black and pure white have no room for colour.
    float room = smoothstep(0.0f, 0.12f, L) * (1.0f - 0.75f * smoothstep(0.86f, 1.0f, L));
    float2 tint = shadows.xy * low + midtones.xy * middle + highlights.xy * high + overall.xy;
    float light = shadows.z * low + midtones.z * middle + highlights.z * high + overall.z;
    lab.yz += tint * room;
    lab.x *= 1.0f + light;
    return fromOKLab(lab);
}

// ---------------------------------------------------------------- Detail

/// Unsharp mask on brightness. `edge` is the guided-filter slope, 0 on smooth areas.
inline float3 sharpen(float3 linear, float blurredTone, float edge, float amount, float masking) {
    float keep = mix(1.0f, smoothstep(0.1f, 0.65f, edge), masking);
    float change = (tone(linear) - blurredTone) * amount * 1.9f * keep;
    return decode(encode(linear) + 0.16f * tanh(change / 0.16f));
}

/// Brightness moves toward an edge-preserving base; colour toward a plain blur, except where the
/// blur has crossed into something of a different brightness.
inline float3 denoise(float3 linear, float smoothTone, float3 blurred, float amount, float color) {
    float t = tone(linear);
    float3 v = encode(linear) + (smoothTone - t) * amount;
    float3 lab = toOKLab(decode(v)), soft = toOKLab(blurred);
    float same = 1.0f - smoothstep(0.05f, 0.22f, fabs(tone(blurred) - t));
    lab.yz = mix(lab.yz, soft.yz, color * same);
    return fromOKLab(lab);
}

/// Drains purple and green fringes, only next to hard edges.
inline float3 defringe(float3 linear, float edge, float amount) {
    float3 lab = toOKLab(linear);
    float hue = hueOf(lab.yz);
    float purple = 1.0f - smoothstep(28.0f, 52.0f, hueDistance(hue, 308.0f));
    float green = 1.0f - smoothstep(14.0f, 30.0f, hueDistance(hue, 150.0f));
    lab.yz *= 1.0f - amount * max(purple, green * 0.7f) * smoothstep(0.25f, 0.7f, edge);
    return fromOKLab(lab);
}

// ---------------------------------------------------------------- Effects

/// `bloom` is the blurred photo. Screened in, with a little of the softness kept.
inline float3 glow(float3 linear, float3 bloom, float amount) {
    float3 v = encode(linear), b = clamp(encode(bloom), 0.0f, 1.0f);
    float3 lit = b * b * amount * 0.55f;
    float3 screened = v + lit * max(1.0f - v, 0.0f);
    return decode(mix(screened, b, amount * 0.10f));
}

/// position is -1 to 1 from the centre of the crop; aspect is width / height.
/// params: amount (-1 to 1), midpoint, roundness (-1 to 1), feather.
inline float3 vignette(float3 linear, float2 position, float aspect, float4 params) {
    // Roundness moves between a rounded rectangle, an ellipse matching the crop, and a circle.
    float2 p = fabs(position);
    float round = max(params.z, 0.0f), square = max(-params.z, 0.0f);
    float2 stretch = aspect >= 1.0f ? float2(aspect, 1.0f) : float2(1.0f, 1.0f / aspect);
    p *= mix(float2(1.0f, 1.0f), stretch / max(length(stretch) * 0.7071f, 1e-3f), round);
    float n = 2.0f + square * 6.0f;
    float d = pow(pow(p.x, n) + pow(p.y, n), 1.0f / n) / 1.4142f;
    float start = mix(0.12f, 0.95f, params.y), width = mix(0.04f, 0.9f, params.w);
    float falloff = smoothstep(start - width * 0.5f, start + width * 0.5f, d);
    if (params.x < 0.0f) {
        float bright = smoothstep(0.75f, 1.2f, luminance(linear));
        return linear * exp2(params.x * 2.6f * falloff * (1.0f - 0.45f * bright));
    }
    return mix(linear, float3(1.0f), params.x * 0.85f * falloff);
}

inline float hash(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * 0.1031f);
    q += dot(q, float3(q.y, q.z, q.x) + 33.33f);
    return fract((q.x + q.y) * q.z);
}

inline float valueNoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0f - 2.0f * f);
    float a = hash(i), b = hash(i + float2(1.0f, 0.0f)), c = hash(i + float2(0.0f, 1.0f)), d = hash(i + float2(1.0f, 1.0f));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

/// cell is the position in grain units, so preview and full-size export get the same pattern.
inline float3 grain(float3 linear, float2 cell, float amount, float roughness) {
    float fine = valueNoise(cell) + valueNoise(cell * 1.93f + 17.0f) - 1.0f;
    float clumps = valueNoise(cell * 0.37f + 5.0f) * 2.0f - 1.0f;
    float n = mix(fine, fine * 0.75f + clumps * 0.6f, roughness);
    float t = clamp(tone(linear), 0.0f, 1.0f);
    float presence = 0.35f + 0.65f * (1.0f - fabs(t * 2.0f - 0.9f));
    return decode(encode(linear) + n * amount * 0.17f * max(presence, 0.1f));
}

/// Corrects (or adds) the darkening lenses cause toward the corners. radius is 0 centre, 1 corner.
inline float3 lensFalloff(float3 linear, float radius, float amount) {
    float r2 = radius * radius;
    return linear * exp2(amount * 1.6f * r2 * (0.55f + 0.45f * r2));
}

// ---------------------------------------------------------------- Masks

/// 1 at and behind `start`, 0 at and beyond `end`.
inline float linearMask(float2 p, float2 start, float2 end) {
    float2 d = end - start;
    return 1.0f - smoothstep(0.0f, 1.0f, dot(p - start, d) / max(dot(d, d), 1e-6f));
}

/// axis is (cos, sin) of the ellipse's rotation.
inline float radialMask(float2 p, float2 centre, float2 radii, float2 axis, float feather) {
    float2 d = p - centre;
    float2 q = float2(d.x * axis.x + d.y * axis.y, -d.x * axis.y + d.y * axis.x) / max(radii, float2(1e-3f, 1e-3f));
    return 1.0f - smoothstep(1.0f - max(feather, 0.004f), 1.0f, length(q));
}

/// A band of values with soft ends. A limit sitting at 0 or 1 is treated as open.
inline float rangeMask(float v, float low, float high, float softness) {
    float s = max(softness, 0.002f);
    float rise = low <= 0.001f ? 1.0f : smoothstep(low - s, low, v);
    float fall = high >= 0.999f ? 1.0f : 1.0f - smoothstep(high, high + s, v);
    return rise * fall;
}

/// Closeness to a sampled colour. Hue and chroma count for more than brightness, so a red coat
/// stays selected in its own folds. `sample` is linear; tolerance is 0-1.
inline float colorMask(float3 linear, float3 sample, float tolerance) {
    float3 d = toOKLab(linear) - toOKLab(sample);
    float distance = sqrt(d.x * d.x * 0.12f + dot(d.yz, d.yz));
    float reach = 0.012f + tolerance * 0.17f;
    return 1.0f - smoothstep(reach * 0.55f, reach, distance);
}

/// op: 0 add, 1 subtract, 2 intersect. Fuzzy min/max keeps "A and A" equal to A, where multiplying
/// would thin out every soft edge.
inline float combineMask(float a, float b, float op) {
    if (op < 0.5f) { return max(a, b); }
    if (op < 1.5f) { return min(a, 1.0f - b); }
    return min(a, b);
}

/// How out of focus a pixel is, 0-1. depth is 0 far, 1 near.
inline float defocus(float depth, float focus, float range) {
    float away = max(fabs(depth - focus) - range * 0.5f, 0.0f);
    return smoothstep(0.0f, 1.0f, away / max(max(focus, 1.0f - focus), 0.35f));
}

}  // namespace pn
