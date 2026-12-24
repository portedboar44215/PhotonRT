#if !defined INCLUDE_LIGHTING_VOXEL_GI_TEMPORAL
#define INCLUDE_LIGHTING_VOXEL_GI_TEMPORAL

#if defined(VOXEL_GI_TEMPORAL_ACTIVE)

vec4 get_voxel_gi_temporal(
    vec3 current_color,
    vec3 current_world_pos,
    vec3 current_world_normal,
    vec3 current_scene_pos,
    vec3 current_view_pos,
    float current_light_key,
    bool is_hand,
    bool is_lod
) {
    if (frameCounter < 1 || is_hand || is_lod) {
        return vec4(current_color, 1.0);
    }

    vec3 previous_screen_pos =
        reproject_scene_space(current_scene_pos, is_hand, is_lod);

    if (any(lessThan(previous_screen_pos.xy, vec2(0.0))) ||
        any(greaterThan(previous_screen_pos.xy, vec2(1.0)))) {
        return vec4(current_color, 1.0);
    }

    vec2 history_resolution =
        vec2(textureSize(colortex18, 0)) * taau_render_scale;
    vec2 previous_pixel = clamp(
        previous_screen_pos.xy * history_resolution,
        vec2(0.5),
        history_resolution - 0.5
    );
    ivec2 base_texel = ivec2(floor(previous_pixel - 0.5));
    ivec2 max_texel = ivec2(history_resolution) - 1;

    float current_time = float(worldTime) / 24000.0;
    float position_tolerance =
        0.05 + 0.005 * length(current_view_pos);
    float position_tolerance_sq =
        max(position_tolerance * position_tolerance, 1e-6);

    vec3 color_accum = vec3(0.0);
    float frame_accum = 0.0;
    float weight_accum = 0.0;

    for (int y = 0; y < 2; ++y) {
        for (int x = 0; x < 2; ++x) {
            ivec2 coord = clamp(
                base_texel + ivec2(x, y),
                ivec2(0),
                max_texel
            );

            float bilinear_weight =
                (1.0 - abs(previous_pixel.x - (float(coord.x) + 0.5))) *
                (1.0 - abs(previous_pixel.y - (float(coord.y) + 0.5)));

            if (bilinear_weight <= 0.0) {
                continue;
            }

            vec4 history_color = texelFetch(colortex18, coord, 0);
            if (history_color.a < 0.5) {
                continue;
            }

            vec4 history_position = texelFetch(colortex19, coord, 0);
            uint history_pack =
                floatBitsToUint(texelFetch(colortex21, coord, 0).x);
            vec3 history_normal = decode_unit_vector(
                unpack_unorm_2x8(float(history_pack >> 16u) / 65535.0)
            );
            float history_time =
                float(history_pack & 0xFFFFu) / 65535.0;

            vec3 previous_world_pos =
                history_position.xyz + previousCameraPosition;
            vec3 position_delta = previous_world_pos - current_world_pos;

            float position_weight = exp(
                -dot(position_delta, position_delta) /
                position_tolerance_sq
            );
            float normal_weight = pow(
                max(dot(history_normal, current_world_normal), 0.0),
                8.0
            );

            float time_difference =
                abs(history_time - current_time);
            time_difference = min(time_difference, 1.0 - time_difference);

            if (time_difference > 0.02 ||
                position_weight < 0.01 ||
                normal_weight < 0.01 ||
                abs(history_position.a - current_light_key) > 1.5 / 255.0) {
                continue;
            }

            float weight =
                bilinear_weight * position_weight * normal_weight;

            color_accum += history_color.rgb * weight;
            frame_accum += history_color.a * weight;
            weight_accum += weight;
        }
    }

    if (weight_accum <= 1e-5) {
        return vec4(current_color, 1.0);
    }

    vec3 previous_color = color_accum / weight_accum;
    previous_color = clamp(previous_color, vec3(0.0), vec3(1e4));

    float previous_frames = frame_accum / weight_accum;
    float max_frames = float(RT_GI_TEMPORAL_FRAMES) *
        clamp((1.0 / 60.0) / max(frameTime, 1e-4), 1.0, 3.0);
    max_frames = clamp(max_frames, 1.0, 256.0);

    float frames = min(previous_frames + 1.0, max_frames);
    vec3 blended = mix(previous_color, current_color, 1.0 / frames);

    return vec4(max(blended, vec3(0.0)), frames);
}

#endif

#endif
