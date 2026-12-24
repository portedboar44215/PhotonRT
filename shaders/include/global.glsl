// Half-precision types

#ifdef HAS_F16
#define f16 float16_t
#else
#define f16 float
#define f16vec2 vec2
#define f16vec3 vec3
#define f16vec4 vec4
#define f16mat2 mat2
#define f16mat2x2 mat2x2
#define f16mat2x3 mat2x3
#define f16mat2x4 mat2x4
#define f16mat3 mat3
#define f16mat3x2 mat3x2
#define f16mat3x3 mat3x3
#define f16mat3x4 mat3x4
#define f16mat4 mat4
#define f16mat4x2 mat4x2
#define f16mat4x3 mat4x3
#define f16mat4x4 mat4x4
#endif

// LoD mod detection

#if defined DISTANT_HORIZONS || defined VOXY
#define LOD_MOD_ACTIVE
#endif

#if defined VOXY && defined DISTANT_HORIZONS
// Cancel Voxy DH emulation
#undef DISTANT_HORIZONS
#endif

// Settings

#include "/settings.glsl"

// Compatibility fixes

#if MC_VERSION < 11700
#define gtexture tex
#endif

#ifndef MC_GL_VENDOR_INTEL
#define attribute in
#endif

// Common constants

const float eps = 1e-6;
const float e = exp(1.0);
const float pi = acos(-1.0);
const float tau = 2.0 * pi;
const float half_pi = 0.5 * pi;
const float rcp_pi = 1.0 / pi;
const float degree =
    tau / 360.0;
const float golden_ratio = 0.5 + 0.5 * sqrt(5.0);
const float golden_angle = tau / golden_ratio / golden_ratio;
const float hand_depth = 0.56;

#if defined VOXEL_GI
#define VOXEL_GI_ACTIVE
#endif

#if defined VOXEL_GI && defined VOXEL_GI_TEMPORAL
#define VOXEL_GI_TEMPORAL_ACTIVE
#endif

#if FSR_VERSION == FSR1 && !defined LOD_MOD_ACTIVE
#define FSR1_ACTIVE
#endif

#if defined FSR1_ACTIVE
#define FSR_ACTIVE
#endif

#if defined FSR1_ACTIVE
#undef TAA
#endif

#if defined FSR_ACTIVE
const float taau_render_scale = FSR_RENDER_SCALE;
#elif defined TAA && defined TAAU
const float taau_render_scale = TAAU_RENDER_SCALE;
#else
const float taau_render_scale = 1.0;
#endif

// Helper functions

#define rcp(x) (1.0 / (x))
#define clamp01(x) clamp(x, 0.0, 1.0)
#define max0(x) max(x, 0.0)
#define min1(x) min(x, 1.0)

float sqr(float x) { return x * x; }

vec2 sqr(vec2 v) { return v * v; }

vec3 sqr(vec3 v) { return v * v; }

vec4 sqr(vec4 v) { return v * v; }

float cube(float x) { return x * x * x; }

float max_of(vec2 v) { return max(v.x, v.y); }

float max_of(vec3 v) { return max(v.x, max(v.y, v.z)); }

float max_of(vec4 v) { return max(v.x, max(v.y, max(v.z, v.w))); }

float min_of(vec2 v) { return min(v.x, v.y); }

float min_of(vec3 v) { return min(v.x, min(v.y, v.z)); }

float min_of(vec4 v) { return min(v.x, min(v.y, min(v.z, v.w))); }

float length_squared(vec2 v) { return dot(v, v); }

float length_squared(vec3 v) { return dot(v, v); }

vec2 normalize_safe(vec2 v) { return v == vec2(0.0) ? v : normalize(v); }

vec3 normalize_safe(vec3 v) { return v == vec3(0.0) ? v : normalize(v); }

// Remapping functions

float linear_step(float edge0, float edge1, float x) {
    return clamp01((x - edge0) / (edge1 - edge0));
}

float linear_step_unclamped(float edge0, float edge1, float x) {
    return (x - edge0) / (edge1 - edge0);
}

vec2 linear_step(vec2 edge0, vec2 edge1, vec2 x) {
    return clamp01((x - edge0) / (edge1 - edge0));
}

// Can be used similarly to sqrt() to shape a signal on [0, 1]
float dampen(float x) {
    x = clamp01(x);
    return x * (2.0 - x);
}

float lift(float x, float amount) {
    return (x + x * amount) / (1.0 + x * amount);
}

vec3 lift(vec3 x, float amount) {
    return (x + x * amount) / (1.0 + x * amount);
}

float cubic_smooth(float x) { return sqr(x) * (3.0 - 2.0 * x); }

vec2 cubic_smooth(vec2 x) { return sqr(x) * (3.0 - 2.0 * x); }

float quintic_smooth(float x) {
    return cube(x) * (x * (x * 6.0 - 15.0) + 10.0);
}

float get_uv_from_unit_range(float values, const int res) {
    return values * (1.0 - 1.0 / float(res)) + (0.5 / float(res));
}

float get_unit_range_from_uv(float uv, const int res) {
    return (uv - 0.5 / float(res)) / (1.0 - 1.0 / float(res));
}

float almost_identity(float x, float m, float n) {
    if (x > m) {
        return x;
    }

    float a = 2.0 * n - m;
    float b = 2.0 * m - 3.0 * n;
    float t = x / m;

    return (a * t + b) * t * t + n;
}

// Equivalent to almost_identity with n = 0 and m = 1
float almost_unit_identity(float x) { return x * x * (2.0 - x); }

float pulse(float x, float center, float width) {
    x = abs(x - center) / width;
    return x > 1.0 ? 0.0 : 1.0 - cubic_smooth(x);
}

float pulse(float x, float center, float width, const float period) {
    x = (x - center + 0.5 * period) / period;
    x = fract(x) * period - (0.5 * period);

    return pulse(x, 0.0, width);
}

float impulse(float x, float peak) {
    float h = peak * x;
    return h * exp(1.0 - h);
}

float cubic_length(vec2 v) {
    return pow(cube(abs(v.x)) + cube(abs(v.y)), rcp(3.0));
}

// Matrix operations

vec2 diagonal(mat2 m) { return vec2(m[0].x, m[1].y); }

vec3 diagonal(mat3 m) { return vec3(m[0].x, m[1].y, m[2].z); }

vec4 diagonal(mat4 m) { return vec4(m[0].x, m[1].y, m[2].z, m[3].w); }

vec3 transform(mat4 m, vec3 pos) { return mat3(m) * pos + m[3].xyz; }

vec4 project(mat4 m, vec3 pos) {
    return vec4(m[0].x, m[1].y, m[2].zw) * pos.xyzz + m[3];
}

vec3 project_and_divide(mat4 m, vec3 pos) {
    vec4 homogenous = project(m, pos);
    return homogenous.xyz / homogenous.w;
}

vec3 project_ortho(mat4 m, vec3 pos) {
    return diagonal(m).xyz * pos + m[3].xyz;
}

// Hand

void fix_hand_depth(inout float depth, out bool is_hand) {
    is_hand = depth < hand_depth;
    if (is_hand) {
        depth = depth * 2.0 - 1.0;
        depth *= rcp(MC_HAND_DEPTH);
        depth = depth * 0.5 + 0.5;
    }
}

void fix_hand_depth(inout float depth) {
    bool unused;
    fix_hand_depth(depth, unused);
}
