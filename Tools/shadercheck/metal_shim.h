// Just enough of the Metal standard library for clang to run PenumbraMath.h and Kernels.metal on
// the CPU. Vector types use clang's ext_vector_type, which has the same swizzles as Metal.
#pragma once
#include <cmath>
#include <algorithm>

typedef float float2 __attribute__((ext_vector_type(2)));
typedef float float3 __attribute__((ext_vector_type(3)));
typedef float float4 __attribute__((ext_vector_type(4)));

namespace shim {
inline float2 make2(float a, float b) { float2 r; r.x = a; r.y = b; return r; }
inline float2 make2(float a) { return make2(a, a); }
inline float3 make3(float a, float b, float c) { float3 r; r.x = a; r.y = b; r.z = c; return r; }
inline float3 make3(float a) { return make3(a, a, a); }
inline float4 make4(float a, float b, float c, float d) { float4 r; r.x = a; r.y = b; r.z = c; r.w = d; return r; }
inline float4 make4(float3 v, float d) { return make4(v.x, v.y, v.z, d); }
inline float4 make4(float2 v, float c, float d) { return make4(v.x, v.y, c, d); }
}
#define float2(...) shim::make2(__VA_ARGS__)
#define float3(...) shim::make3(__VA_ARGS__)
#define float4(...) shim::make4(__VA_ARGS__)
#define constant static const
#define thread

using std::fabs; using std::pow; using std::exp; using std::exp2; using std::sqrt; using std::tanh;
using std::cos; using std::sin; using std::atan2; using std::floor;
inline float min(float a, float b) { return a < b ? a : b; }
inline float max(float a, float b) { return a > b ? a : b; }
inline float clamp(float v, float a, float b) { return min(max(v, a), b); }
inline float mix(float a, float b, float t) { return a + (b - a) * t; }
inline float fract(float v) { return v - floor(v); }
inline float smoothstep(float a, float b, float v) { float t = clamp((v - a) / (b - a), 0.0f, 1.0f); return t * t * (3 - 2 * t); }
#define EACH(T, N, expr) T r; for (int i = 0; i < N; i++) r[i] = (expr); return r;
#define VECTOR(T, N) \
    inline T min(T a, T b) { EACH(T, N, min(a[i], b[i])) } \
    inline T max(T a, T b) { EACH(T, N, max(a[i], b[i])) } \
    inline T max(T a, float b) { EACH(T, N, max(a[i], b)) } \
    inline T clamp(T v, float a, float b) { EACH(T, N, clamp(v[i], a, b)) } \
    inline T mix(T a, T b, float t) { EACH(T, N, mix(a[i], b[i], t)) } \
    inline T fract(T v) { EACH(T, N, fract(v[i])) } \
    inline T floor(T v) { EACH(T, N, std::floor(v[i])) } \
    inline T fabs(T v) { EACH(T, N, std::fabs(v[i])) } \
    inline float dot(T a, T b) { float r = 0; for (int i = 0; i < N; i++) r += a[i] * b[i]; return r; } \
    inline float length(T a) { return std::sqrt(dot(a, a)); }
VECTOR(float2, 2)
VECTOR(float3, 3)
VECTOR(float4, 4)

namespace metal {}
namespace coreimage {
typedef float4 sample_t;
struct destination { float2 position; float2 coord() const { return position; } };
}
