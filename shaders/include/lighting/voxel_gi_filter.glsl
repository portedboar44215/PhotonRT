#if !defined INCLUDE_LIGHTING_VOXEL_GI_FILTER
#define INCLUDE_LIGHTING_VOXEL_GI_FILTER

#if defined(VOXEL_GI_ACTIVE)

vec3 get_voxel_gi_spatial_denoise(vec2 screen_uv) {
    vec2 gi_resolution = view_res * taau_render_scale;
    ivec2 max_texel = ivec2(gi_resolution) - 1;
    ivec2 center = clamp(
        ivec2(screen_uv * gi_resolution),
        ivec2(0),
        max_texel
    );

    float center_depth = texelFetch(depthtex1, center, 0).x;
    if (center_depth >= 1.0) {
        return vec3(0.0);
    }

    vec4 center_temporal = texelFetch(colortex27, center, 0);
    vec3 center_color = center_temporal.rgb;
    float accum_frames = center_temporal.a;
    if (accum_frames < 0.5) {
        return vec3(0.0);
    }

    vec4 center_gbuffer = texelFetch(colortex1, center, 0);
    vec3 center_world_normal = normalize(decode_unit_vector(
        unpack_unorm_2x8(center_gbuffer.z)
    ));
    vec3 center_view_normal = mat3(gbufferModelView) * center_world_normal;

    vec2 center_uv = (vec2(center) + 0.5) / gi_resolution;
    vec3 center_view_pos = screen_to_view_space(
        vec3(center_uv, center_depth),
        true
    );
    float view_z = -center_view_pos.z;
    float VdotN = clamp01(
        dot(center_view_normal, -normalize(center_view_pos))
    );

    vec2 moments = vec2(0.0);
    float valid_samples = 0.0;
    int firefly_count = 0;
    float firefly_samples[5];
    for (int j = -1; j <= 1; ++j) {
        for (int i = -1; i <= 1; ++i) {
            ivec2 sample_texel = clamp(
                center + ivec2(i, j) * 2,
                ivec2(1),
                max_texel - 1
            );
            float sample_depth = texelFetch(depthtex1, sample_texel, 0).x;
            if (sample_depth >= 1.0) {
                continue;
            }
            vec4 sample_data = texelFetch(colortex27, sample_texel, 0);
            if (sample_data.a < 0.5) {
                continue;
            }
            float sample_lum = dot(
                sample_data.rgb,
                luminance_weights_rec2020
            );
            if (i == 0 || j == 0) {
                firefly_samples[firefly_count] = sample_lum;
                firefly_count += 1;
            }
            moments += vec2(sample_lum, sample_lum * sample_lum);
            valid_samples += 1.0;
        }
    }
    moments /= max(valid_samples, 1.0);

    float firefly_limit = 0.002;
    if (firefly_count >= 3) {
        for (int i = 1; i < firefly_count; ++i) {
            float key = firefly_samples[i];
            int j = i - 1;
            while (j >= 0 && firefly_samples[j] > key) {
                firefly_samples[j + 1] = firefly_samples[j];
                j -= 1;
            }
            firefly_samples[j + 1] = key;
        }
        float median_lum = firefly_samples[firefly_count / 2];
        firefly_limit = max(median_lum * 3.0, 0.002);
    }

    float center_lum = dot(center_color, luminance_weights_rec2020);
    if (center_lum > firefly_limit) {
        center_color *= firefly_limit / center_lum;
        center_lum = firefly_limit;
    }

    const float LUMINANCE_WEIGHT = 1.0;
    const float DEPTH_WEIGHT = 150.0;
    const float NORMAL_WEIGHT = 60.0;
    const float SPATIAL_DETAIL = 3.0;

    float variance =
        max(moments.y - moments.x * moments.x, 0.0) *
        (25.0 / LUMINANCE_WEIGHT);
    variance += (moments.x * moments.x + 1e-4) /
        max(exp2(min(accum_frames, 32.0)) - 1.0, 1e-5);
    variance = sqrt(variance + 2e-6);

    float accum_weight =
        pow(clamp01(accum_frames * 0.06), 2.0) *
        (3.0 - 2.0 * clamp01(accum_frames * 0.06)) *
        0.98 +
        0.02;
    bool undersampled = accum_frames < 1.6667;

    float depth_weight = -DEPTH_WEIGHT;
    float normal_weight = mix(
        NORMAL_WEIGHT,
        NORMAL_WEIGHT * 0.3,
        clamp01(-center_view_pos.z * 0.01 / (VdotN + 0.1))
    );
    if (undersampled) {
        depth_weight = 50.0 / (center_view_pos.z - 1.0);
        normal_weight = 10.0;
    }

    const vec2 axes[8] = vec2[8](
        vec2(3.0, 3.0),
        vec2(3.0, -3.0),
        vec2(36.0, 0.0),
        vec2(0.0, 36.0),
        vec2(16.0, 16.0),
        vec2(16.0, -16.0),
        vec2(9.0, 0.0),
        vec2(0.0, 9.0)
    );

    vec3 accumulated = vec3(0.0);
    float weight_sum = 0.0;

    for (int order = 0; order < 8; ++order) {
        vec2 axis = axes[order] * 0.35;
        float axis_length = length(axis);
        bool two_taps = order == 2 || order == 3;
        float noise = r1(
            frameCounter * 8 + order,
            fract((gl_FragCoord.x + float(order) * 7.0) * 0.013 +
                  gl_FragCoord.y * 0.017)
        );
        vec2 start = two_taps ? -axis : -axis * (noise + 0.5);
        vec2 step_axis = two_taps ? axis * 2.0 : axis;
        int tap_count = two_taps ? 2 : 3;
        float variance_weight = order >= 2
            ? axis_length * 0.22 / max(variance, 1e-4)
            : 0.0;

        for (int tap = 0; tap < tap_count; ++tap) {
            vec2 offset = start + step_axis * float(tap);
            ivec2 sample_texel = ivec2(
                round(vec2(center) + offset)
            );
            if (sample_texel != clamp(
                    sample_texel,
                    ivec2(2),
                    max_texel - 2
                )) {
                continue;
            }

            float sample_depth = texelFetch(depthtex1, sample_texel, 0).x;
            if (sample_depth >= 1.0) {
                continue;
            }

            vec4 sample_temporal = texelFetch(colortex27, sample_texel, 0);
            if (sample_temporal.a < 0.5) {
                continue;
            }
            vec3 sample_color = sample_temporal.rgb;
            float sample_lum = dot(
                sample_color,
                luminance_weights_rec2020
            );
            if (sample_lum > firefly_limit) {
                sample_color *= firefly_limit / sample_lum;
                sample_lum = firefly_limit;
            }
            float luminance_difference = sample_lum - center_lum;

            vec4 sample_gbuffer = texelFetch(colortex1, sample_texel, 0);
            vec3 sample_world_normal = normalize(decode_unit_vector(
                unpack_unorm_2x8(sample_gbuffer.z)
            ));
            vec3 sample_view_normal =
                mat3(gbufferModelView) * sample_world_normal;

            vec2 sample_uv = (vec2(sample_texel) + 0.5) / gi_resolution;
            vec3 sample_view_pos = screen_to_view_space(
                vec3(sample_uv, sample_depth),
                true
            );
            vec3 pos_diff = sample_view_pos - center_view_pos;
            float pos_diff_length = length(pos_diff);
            float depth_gradient = dot(pos_diff, center_view_normal);

            float sample_weight = exp2(
                -abs(luminance_difference) * variance_weight
            );

            float geometry_weight = exp2(
                normal_weight *
                    log2(max(dot(sample_world_normal, center_world_normal), 0.01)) +
                depth_weight * abs(depth_gradient)
            );

            float edge_weight =
                step(luminance_difference, 0.0) *
                step(0.0, dot(-pos_diff, sample_view_normal));
            edge_weight *= clamp01(2.0 - pos_diff_length * 2.0);
            edge_weight *= clamp01(depth_gradient * 25.0 - 1.0);

            geometry_weight =
                geometry_weight * (1.0 - edge_weight) + edge_weight;

            sample_weight *= geometry_weight;
            accumulated += sample_color * sample_weight;
            weight_sum += sample_weight;
        }
    }

    const float xf =
        pow(max(SPATIAL_DETAIL * 0.2 + 0.3, 0.0), 4.0) * 3.0 - 0.03;
    float center_weight = min(weight_sum * xf + 1e-5, accum_weight);

    accumulated += center_color * center_weight;
    weight_sum += center_weight;

    return weight_sum > eps
        ? accumulated / weight_sum
        : center_color;
}

vec3 get_voxel_gi_material(vec2 screen_uv) {
    vec2 gi_resolution = view_res * taau_render_scale;
    ivec2 center = clamp(
        ivec2(screen_uv * gi_resolution),
        ivec2(0),
        ivec2(gi_resolution) - 1
    );
    return texelFetch(colortex22, center, 0).rgb;
}

#endif

#endif
