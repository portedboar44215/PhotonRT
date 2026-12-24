#if !defined INCLUDE_LIGHTING_SHADOWS_COMMON
#define INCLUDE_LIGHTING_SHADOWS_COMMON

float get_shadow_distance_fade(vec3 scene_pos, vec3 shadow_screen_pos) {
    float effective_shadow_distance = min(shadowDistance, far);
    return linear_step(
        0.1,
        1.0,
        pow32(
            max(max_of(abs(shadow_screen_pos.xy * 2.0 - 1.0)),
                length_squared(scene_pos) * rcp(sqr(effective_shadow_distance)))
        )
    );
}

float get_lightmap_shadows(float skylight) {
    return smoothstep(13.5 / 15.0, 14.5 / 15.0, skylight);
}

float get_lightmap_light_leak_prevention(float skylight) {
    return smoothstep(0.0 / 15.0, 2.0 / 15.0, skylight);
}

#endif
