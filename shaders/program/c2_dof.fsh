// GI spatial denoise (post temporal) and optional depth of field.

#include "/include/global.glsl"

layout(location = 0) out vec3 scene_color;

/* RENDERTARGETS: 0 */

in vec2 uv;

// Uniforms

uniform sampler2D noisetex;

uniform sampler2D colortex0;

uniform sampler2D depthtex0;

#ifdef VOXEL_GI_ACTIVE
uniform sampler2D colortex1;
uniform sampler2D colortex22;
uniform sampler2D colortex27;
uniform sampler2D depthtex1;
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;

uniform float near, far;

uniform float aspectRatio;
uniform float centerDepthSmooth;

uniform int frameCounter;
uniform int isEyeInWater;

uniform vec2 view_res;
uniform vec2 view_pixel_size;
uniform vec2 taa_offset;

#include "/include/misc/lod_mod_support.glsl"
#include "/include/utility/color.glsl"
#include "/include/utility/encoding.glsl"
#include "/include/utility/fast_math.glsl"
#include "/include/utility/random.glsl"
#include "/include/utility/sampling.glsl"
#include "/include/utility/space_conversion.glsl"

#ifdef VOXEL_GI_ACTIVE
#include "/include/lighting/voxel_gi_filter.glsl"
#endif

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);

    float depth = texelFetch(depthtex0, texel, 0).x;

#ifdef LOD_MOD_ACTIVE
    float depth_lod = texelFetch(lod_depth_tex, texel, 0).x;

    if (is_lod_terrain(depth, depth_lod)) {
        depth = view_to_screen_space_depth(
            gbufferProjection,
            screen_to_view_space_depth(lod_projection_matrix_inverse, depth_lod)
        );
    }
#endif

    if (depth < hand_depth) {
        scene_color = texelFetch(colortex0, texel, 0).rgb;
        return;
    };

#ifdef VOXEL_GI_ACTIVE
    vec3 gi_contribution = vec3(0.0);
    float gi_depth = texelFetch(depthtex1, texel, 0).x;
    if (gi_depth < 1.0) {
        gi_contribution =
            get_voxel_gi_spatial_denoise(uv) *
            get_voxel_gi_material(uv);
        gi_contribution *= mix(0.20, 1.0, float(isEyeInWater != 1));

    }
#endif

#ifdef DOF
// Calculate vogel disk rotation
    float theta = texelFetch(noisetex, texel & 511, 0).b;
    theta = r1(frameCounter, theta);
    theta *= tau;

// Calculate circle of confusion
    float focus = DOF_FOCUS < 0.0
        ? centerDepthSmooth
        : view_to_screen_space_depth(gbufferProjection, DOF_FOCUS);
    vec2 CoC = min(abs(depth - focus), 0.1) * (DOF_INTENSITY * 0.2 / 1.37) *
        vec2(1.0, aspectRatio) * gbufferProjection[1][1];

    scene_color = vec3(0.0);

    for (int i = 0; i < DOF_SAMPLES; ++i) {
        vec2 offset = vogel_disc_sample(i, DOF_SAMPLES, theta);
        scene_color +=
            textureLod(
                colortex0,
                clamp(
                    vec2(uv + offset * CoC),
                    vec2(0.0),
                    vec2(1.0 - 2.0 * view_pixel_size * rcp(taau_render_scale))
                ) * taau_render_scale,
                0
            )
                .rgb;
    }

    scene_color *= rcp(DOF_SAMPLES);
#else
    scene_color = texelFetch(colortex0, texel, 0).rgb;
#endif

#ifdef VOXEL_GI_ACTIVE
    scene_color += gi_contribution;
#endif
}
