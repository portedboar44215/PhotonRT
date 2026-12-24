#if !defined INCLUDE_LIGHTING_SHADOWS_CONTACT_SHADOWS
#define INCLUDE_LIGHTING_SHADOWS_CONTACT_SHADOWS

#include "/include/utility/random.glsl"
#include "/include/utility/space_conversion.glsl"

float get_contact_shadow(
    vec3 position_view,
    vec3 flat_normal,
    vec3 light_dir,
    vec3 view_light_dir,
    float view_length
) {
#ifndef CONTACT_SHADOWS
    return 1.0;
#else
    float geometric_nol = dot(flat_normal, light_dir);
    if (geometric_nol <= 0.0 || view_length > 56.0) {
        return 1.0;
    }

    vec3 view_normal = normalize(mat3(gbufferModelView) * flat_normal);
    vec3 light = normalize(view_light_dir);

    vec3 origin_screen =
        view_to_screen_space(gbufferProjection, position_view, true);
    vec3 target_screen = view_to_screen_space(
        gbufferProjection,
        position_view + light * CONTACT_SHADOWS_RANGE,
        true
    );
    float screen_length = length(target_screen.xy - origin_screen.xy);
    float screen_fade = smoothstep(0.006, 0.045, screen_length);
    float distance_fade = 1.0 - smoothstep(22.0, 56.0, view_length);
    float nol_fade = smoothstep(0.0, 0.06, geometric_nol);
    float weight =
        CONTACT_SHADOWS_INTENSITY * screen_fade * distance_fade * nol_fade;
    if (weight <= 0.0) {
        return 1.0;
    }

    float dither = texelFetch(noisetex, ivec2(gl_FragCoord.xy) & 511, 0).b;
    dither = r1(frameCounter, dither);

    const float normal_bias = 0.06;
    vec3 ray_origin = position_view + view_normal * normal_bias;
    const float step_length =
        CONTACT_SHADOWS_RANGE / float(CONTACT_SHADOWS_STEPS);
    float t = 0.05 + dither * step_length;
    float shadow = 1.0;

    ivec2 max_texel = ivec2(view_res * taau_render_scale) - 1;

    for (int i = 0; i < CONTACT_SHADOWS_STEPS; ++i) {
        vec3 ray_view = ray_origin + light * t;
        vec3 ray_screen =
            view_to_screen_space(gbufferProjection, ray_view, true);
        if (any(lessThan(ray_screen.xy, vec2(0.0))) ||
            any(greaterThan(ray_screen.xy, vec2(1.0)))) {
            break;
        }
        ivec2 sample_texel = clamp(
            ivec2(ray_screen.xy * view_res * taau_render_scale),
            ivec2(0),
            max_texel
        );
        float sample_depth = texelFetch(depthtex1, sample_texel, 0).x;
        if (sample_depth < 1.0) {
            float ray_distance = screen_to_view_space_depth(
                gbufferProjectionInverse,
                ray_screen.z
            );
            float scene_distance = screen_to_view_space_depth(
                gbufferProjectionInverse,
                sample_depth
            );
            float delta = ray_distance - scene_distance;
            if (delta > 0.015 && delta < CONTACT_SHADOWS_THICKNESS) {
                shadow = 0.0;
                break;
            }
        }
        t += step_length;
    }

    return mix(1.0, shadow, weight);
#endif
}

#endif
