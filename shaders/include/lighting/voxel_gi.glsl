#if !defined INCLUDE_LIGHTING_VOXEL_GI
#define INCLUDE_LIGHTING_VOXEL_GI

#if defined VOXEL_GI_ACTIVE

#include "/include/lighting/voxel_gi_common.glsl"
#include "/include/misc/lod_mod_support.glsl"
#include "/include/utility/color.glsl"
#include "/include/utility/random.glsl"
#include "/include/utility/sampling.glsl"
#include "/include/utility/space_conversion.glsl"

#if defined(WORLD_OVERWORLD) && defined(SHADOW)
#include "/include/lighting/shadows/distortion.glsl"
#endif

bool voxel_gi_box_hit(
    vec3 ray_origin,
    vec3 ray_dir,
    vec3 box_min,
    vec3 box_max,
    out float t_hit,
    out vec3 hit_normal
) {
    vec3 safe_dir = mix(
        vec3(1e-6),
        ray_dir,
        greaterThanEqual(abs(ray_dir), vec3(1e-6))
    );
    vec3 inv_dir = 1.0 / safe_dir;
    vec3 t0 = (box_min - ray_origin) * inv_dir;
    vec3 t1 = (box_max - ray_origin) * inv_dir;
    vec3 t_min = min(t0, t1);
    vec3 t_max = max(t0, t1);
    float t_enter = max(max(t_min.x, t_min.y), t_min.z);
    float t_exit = min(min(t_max.x, t_max.y), t_max.z);

    if (t_exit < max(t_enter, 0.0) || t_enter < 1e-3) {
        return false;
    }

    t_hit = t_enter;
    hit_normal = vec3(0.0);
    if (t_min.x >= t_min.y && t_min.x >= t_min.z) {
        hit_normal.x = -sign(ray_dir.x);
    } else if (t_min.y >= t_min.z) {
        hit_normal.y = -sign(ray_dir.y);
    } else {
        hit_normal.z = -sign(ray_dir.z);
    }
    return true;
}

void voxel_gi_try_box(
    vec3 ray_origin,
    vec3 ray_dir,
    vec3 box_min,
    vec3 box_max,
    inout float best_t,
    inout vec3 best_normal
) {
    float t;
    vec3 n;
    if (voxel_gi_box_hit(ray_origin, ray_dir, box_min, box_max, t, n) &&
        t < best_t) {
        best_t = t;
        best_normal = n;
    }
}

void voxel_gi_try_emitter_box(
    vec3 ray_origin,
    vec3 ray_dir,
    vec3 box_min,
    vec3 box_max,
    inout float best_t,
    inout vec3 best_normal
) {
    if (all(greaterThanEqual(ray_origin, box_min)) &&
        all(lessThanEqual(ray_origin, box_max))) {
        best_t = 1e-4;
        best_normal = -ray_dir;
        return;
    }
    voxel_gi_try_box(
        ray_origin,
        ray_dir,
        box_min,
        box_max,
        best_t,
        best_normal
    );
}

int voxel_gi_face_index(vec3 n) {
    vec3 a = abs(n);
    if (a.x >= a.y && a.x >= a.z) {
        return n.x >= 0.0 ? 1 : 0;
    } else if (a.y >= a.z) {
        return n.y >= 0.0 ? 3 : 2;
    }
    return n.z >= 0.0 ? 5 : 4;
}

vec3 get_voxel_indirect_lighting(
    vec3 world_pos,
    vec3 world_normal,
    bool is_hand,
    vec3 sky_ambient
) {
    if (is_hand) {
        return vec3(0.0);
    }

    vec3 origin = get_voxel_gi_origin();
    vec3 ray_origin = world_pos + world_normal * 0.03 - origin;

    if (any(lessThan(ray_origin, vec3(0.0))) ||
        any(greaterThanEqual(ray_origin, vec3(VOXEL_GI_SIZE)))) {
        return vec3(0.0);
    }

    uint epoch = get_voxel_gi_epoch(frameCounter);
    uint epoch8 = epoch & 0xFFu;
    vec2 sequence_seed = hash2(gl_FragCoord.xy + 0.5);
    vec3 result = vec3(0.0);

    for (int i = 0; i < VOXEL_GI_RAYS; ++i) {
        vec2 hash = r2(frameCounter * VOXEL_GI_RAYS + i, sequence_seed);
        vec3 ray_dir = cosine_weighted_hemisphere_sample(world_normal, hash);

        ivec3 cell = ivec3(floor(ray_origin));
        vec3 step_sign = sign(ray_dir);
        vec3 inv_dir = 1.0 / max(abs(ray_dir), vec3(1e-6));
        vec3 t_delta = inv_dir;
        vec3 t_max =
            (vec3(cell) + max(step_sign, 0.0) - ray_origin) *
            inv_dir *
            step_sign;
        t_max = mix(
            t_max,
            vec3(1e9),
            vec3(equal(step_sign, vec3(0.0)))
        );

        for (int step = 0; step < VOXEL_GI_STEPS; ++step) {
            if (any(lessThan(cell, ivec3(0))) ||
                any(greaterThanEqual(cell, VOXEL_GI_SIZE))) {
                break;
            }

            vec4 data = texelFetch(voxel_gi_data_sampler, cell, 0);
            uint sample_epoch =
                uint(round(data.g * 255.0)) |
                (uint(round(data.b * 255.0)) << 8u) |
                (uint(round(data.a * 255.0)) << 16u);

            float best_t = 1e9;
            vec3 best_normal = vec3(0.0);
            bool emitter_hit = false;
            float emitter_power = 1.0;
            vec3 hit_albedo = vec3(0.0);
            bool hit_found = false;

            if (sample_epoch == epoch) {
                vec4 color = texelFetch(voxel_gi_color_sampler, cell, 0);
                bool non_full_emitter =
                    color.a > 0.25 && color.a < 0.75;
                bool full_emitter = color.a > 0.75;
                bool emitter = non_full_emitter || full_emitter;
                float stored_emitter_power = data.r * 64.0;

                uint height_pack =
                    texelFetch(voxel_gi_height_sampler, cell, 0).x;
                uint area_pack =
                    texelFetch(voxel_gi_area_sampler, cell, 0).x;
                uint bounds_pack =
                    texelFetch(voxel_gi_bounds_sampler, cell, 0).x;

                bool height_valid = (height_pack >> 24u) == epoch8;
                bool area_valid = (area_pack >> 24u) == epoch8;
                bool bounds_valid = (bounds_pack >> 24u) == epoch8;

                float max_h_raw = height_valid
                    ? float((height_pack >> 8u) & 0xFFu) / 128.0
                    : 1.0;
                float min_y = height_valid
                    ? float(height_pack & 0xFFu) / 255.0
                    : 0.0;
                float area = area_valid
                    ? float((area_pack >> 16u) & 0xFFu) / 510.0
                    : 0.5;
                uint flags = area_valid ? (area_pack & 0xFFFFu) : 0u;

                float min_x = bounds_valid
                    ? float((bounds_pack >> 20u) & 0xFu) / 15.0
                    : 0.0;
                float max_x = bounds_valid
                    ? float((bounds_pack >> 16u) & 0xFu) / 15.0
                    : 1.0;
                float min_z = bounds_valid
                    ? float((bounds_pack >> 12u) & 0xFu) / 15.0
                    : 0.0;
                float max_z = bounds_valid
                    ? float((bounds_pack >> 8u) & 0xFu) / 15.0
                    : 1.0;
                uint face_mask = bounds_valid
                    ? ((bounds_pack >> 2u) & 0x3Fu)
                    : 0x3Fu;

                vec3 cell_min = vec3(cell);

                if (emitter) {
                    vec3 bmin;
                    vec3 bmax;
                    if (non_full_emitter) {
                        bmin = cell_min + vec3(min_x, min_y, min_z);
                        bmax = cell_min + vec3(
                            max_x,
                            min(max_h_raw, 1.0),
                            max_z
                        );
                        if (max_x - min_x > 0.75 ||
                            max_z - min_z > 0.75) {
                            bmin = cell_min + vec3(0.375);
                            bmax = cell_min + vec3(0.625);
                        }
                        bmin = max(bmin, cell_min);
                        bmax = min(bmax, cell_min + 1.0);
                        vec3 size = max(bmax - bmin, vec3(0.04));
                        vec3 center = 0.5 * (bmin + bmax);
                        bmin = center - 0.5 * size;
                        bmax = center + 0.5 * size;
                        float surface_area = 2.0 * (
                            size.x * size.y +
                            size.x * size.z +
                            size.y * size.z
                        );
                        emitter_power = stored_emitter_power > 0.01
                            ? stored_emitter_power
                            : clamp(
                                  6.0 / max(surface_area, 0.04),
                                  1.0,
                                  64.0
                              );
                    } else {
                        bmin = cell_min;
                        bmax = cell_min + 1.0;
                        emitter_power = stored_emitter_power > 0.01
                            ? stored_emitter_power
                            : 1.0;
                    }
                    voxel_gi_try_emitter_box(
                        ray_origin,
                        ray_dir,
                        bmin,
                        bmax,
                        best_t,
                        best_normal
                    );
                    if (best_t < 1e8) {
                        emitter_hit = true;
                        hit_albedo = color.rgb;
                        hit_found = true;
                    }
                } else {
                    vec3 albedo =
                        srgb_eotf_inv(color.rgb) * rec709_to_rec2020;

                    bool has_side = (flags & 0x0004u) != 0u;
                    uint quad_low = (flags >> 8u) & 0xFu;
                    uint quad_high = (flags >> 4u) & 0xFu;

                    float x_span = max_x - min_x;
                    float z_span = max_z - min_z;
                    float y_span = max_h_raw - min_y;

                    bool top_face_full =
                        !has_side && area > 0.45 && min_y > 0.95;
                    bool bottom_face_full =
                        !has_side && area > 0.45 && max_h_raw < 0.05;

                    if (top_face_full || bottom_face_full) {
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            cell_min,
                            cell_min + 1.0,
                            best_t,
                            best_normal
                        );
                    } else if (y_span > 0.75 && area < 0.35) {
// Fences, walls, chains, gates and narrow posts.
                        float post_width = clamp(
                            2.0 * area / max(max_h_raw, 0.5),
                            0.08,
                            0.5
                        );
                        float post_height = clamp(max_h_raw, 0.08, 1.0);
                        vec3 pmin = cell_min + vec3(
                            0.5 - 0.5 * post_width,
                            0.0,
                            0.5 - 0.5 * post_width
                        );
                        vec3 pmax = cell_min + vec3(
                            0.5 + 0.5 * post_width,
                            post_height,
                            0.5 + 0.5 * post_width
                        );
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            pmin,
                            pmax,
                            best_t,
                            best_normal
                        );

                        {
                            bool wall_style =
                                post_width > 0.30 || area > 0.23;
                            bool arm_mx = (flags & 0x8000u) != 0u;
                            bool arm_px = (flags & 0x4000u) != 0u;
                            bool arm_mz = (flags & 0x2000u) != 0u;
                            bool arm_pz = (flags & 0x1000u) != 0u;
                            if (wall_style) {
                                float arm_height = min(max_h_raw, 1.0);
// Wall side pieces are 6/16 thick.
                                float arm_half = 0.1875;
                                if (arm_px) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5, 0.0, 0.5 - arm_half),
                                        cell_min + vec3(1.0, arm_height, 0.5 + arm_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mx) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.0, 0.0, 0.5 - arm_half),
                                        cell_min + vec3(0.5, arm_height, 0.5 + arm_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_pz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - arm_half, 0.0, 0.5),
                                        cell_min + vec3(0.5 + arm_half, arm_height, 1.0),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - arm_half, 0.0, 0.0),
                                        cell_min + vec3(0.5 + arm_half, arm_height, 0.5),
                                        best_t, best_normal
                                    );
                                }
                            } else {
                                const float rail_half = 0.0625;
                                const float y0a = 0.375;
                                const float y0b = 0.5625;
                                const float y1a = 0.75;
                                const float y1b = 0.9375;
                                if (arm_px) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5, y0a, 0.5 - rail_half),
                                        cell_min + vec3(1.0, y0b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5, y1a, 0.5 - rail_half),
                                        cell_min + vec3(1.0, y1b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mx) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.0, y0a, 0.5 - rail_half),
                                        cell_min + vec3(0.5, y0b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.0, y1a, 0.5 - rail_half),
                                        cell_min + vec3(0.5, y1b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_pz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y0a, 0.5),
                                        cell_min + vec3(0.5 + rail_half, y0b, 1.0),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y1a, 0.5),
                                        cell_min + vec3(0.5 + rail_half, y1b, 1.0),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y0a, 0.0),
                                        cell_min + vec3(0.5 + rail_half, y0b, 0.5),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y1a, 0.0),
                                        cell_min + vec3(0.5 + rail_half, y1b, 0.5),
                                        best_t, best_normal
                                    );
                                }
                            }
                        }
                    } else if (y_span > 0.40 &&
                               (x_span > 0.02 || z_span > 0.02) &&
                               (x_span < 0.35 || z_span < 0.35)) {
                        vec3 bmin = cell_min + vec3(
                            min_x,
                            min_y,
                            min_z
                        );
                        vec3 bmax = cell_min + vec3(
                            max_x,
                            min(max_h_raw, 1.0),
                            max_z
                        );
                        vec3 size = max(bmax - bmin, vec3(0.02));
                        vec3 center = 0.5 * (bmin + bmax);
                        bmin = center - 0.5 * size;
                        bmax = center + 0.5 * size;
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            bmin,
                            bmax,
                            best_t,
                            best_normal
                        );
                    } else if (y_span > 0.02 && y_span < 0.99) {
                        float y0 = min_y;
                        float y1 = max(
                            min(max_h_raw, 1.0),
                            min_y + 0.02
                        );
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            cell_min + vec3(0.0, y0, 0.0),
                            cell_min + vec3(1.0, y1, 1.0),
                            best_t,
                            best_normal
                        );
                    } else if (y_span <= 0.02 &&
                               min_y < 0.40 &&
                               max_h_raw < 0.99) {
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            cell_min,
                            cell_min + vec3(1.0, max_h_raw, 1.0),
                            best_t,
                            best_normal
                        );
                    } else if (y_span > 0.02) {
// Stairs and other full-height partial footprints.
                        if (!has_side ||
                            (quad_low == 0xFu && quad_high == 0xFu)) {
                            voxel_gi_try_box(
                                ray_origin,
                                ray_dir,
                                cell_min,
                                cell_min + 1.0,
                                best_t,
                                best_normal
                            );
                        } else {
                            int boxes = 0;
                            for (int qz = 0; qz < 2; ++qz) {
                                for (int qx = 0; qx < 2; ++qx) {
                                    int idx = qx + 2 * qz;
                                    bool low = ((quad_low >> idx) & 1u) != 0u;
                                    bool high = ((quad_high >> idx) & 1u) != 0u;
                                    if (!low && !high) {
                                        continue;
                                    }
                                    float y0 = low ? 0.0 : 0.5;
                                    float y1 = high ? 1.0 : 0.5;
                                    vec3 bmin = cell_min + vec3(
                                        0.5 * float(qx),
                                        y0,
                                        0.5 * float(qz)
                                    );
                                    vec3 bmax = cell_min + vec3(
                                        0.5 * float(qx + 1),
                                        y1,
                                        0.5 * float(qz + 1)
                                    );
                                    voxel_gi_try_box(
                                        ray_origin,
                                        ray_dir,
                                        bmin,
                                        bmax,
                                        best_t,
                                        best_normal
                                    );
                                    ++boxes;
                                }
                            }
                            if (boxes == 0) {
                                voxel_gi_try_box(
                                    ray_origin,
                                    ray_dir,
                                    cell_min,
                                    cell_min + 1.0,
                                    best_t,
                                    best_normal
                                );
                            }
                        }
                    } else {
                    }

                    if (best_t < 1e8) {
                        hit_albedo = albedo;
                        hit_found = true;
                    }
                }

                if ((flags & 0x0003u) != 0u) {
                    hit_found = false;
                }

                if (hit_found) {
                    vec3 hit_world =
                        origin + ray_origin + ray_dir * best_t;
                    vec3 hit_normal = best_normal;
                    int face = voxel_gi_face_index(hit_normal);

                    uint light_byte;
                    if ((face_mask & (1u << uint(face))) != 0u) {
                        uint word = face < 4
                            ? texelFetch(
                                  voxel_gi_face_light_a_sampler,
                                  cell,
                                  0
                              ).x
                            : texelFetch(
                                  voxel_gi_face_light_b_sampler,
                                  cell,
                                  0
                              ).x;
                        light_byte =
                            (word >> (uint(face & 3) * 8u)) & 0xFFu;
                    } else {
                        light_byte = uint(round(data.r * 255.0));
                    }

                    float sky_light =
                        float((light_byte >> 4u) & 15u) / 15.0;
                    float block_light =
                        float(light_byte & 15u) / 15.0;

                    vec3 radiance;
                    if (emitter_hit) {
                        radiance = hit_albedo *
                            (0.1 * emission_scale) * emitter_power;
                    } else {
                        vec3 direct_sun = vec3(0.0);
#if defined(WORLD_OVERWORLD) && defined(SHADOW)
                        float NoL = max0(dot(hit_normal, light_dir));
                        if (NoL > 0.0 && sky_light > 0.0) {
                            vec3 hit_scene_pos =
                                hit_world - cameraPosition;
                            vec3 shadow_view_pos = transform(
                                shadowModelView,
                                hit_scene_pos + get_shadow_bias(
                                    hit_scene_pos,
                                    hit_normal,
                                    NoL,
                                    sky_light
                                )
                            );
                            vec3 shadow_clip_pos = project_ortho(
                                shadowProjection,
                                shadow_view_pos
                            );
                            vec3 shadow_screen_pos =
                                distort_shadow_space(shadow_clip_pos) *
                                    0.5 +
                                0.5;

                            if (all(greaterThanEqual(
                                    shadow_screen_pos,
                                    vec3(0.0)
                                )) &&
                                all(lessThanEqual(
                                    shadow_screen_pos,
                                    vec3(1.0)
                                ))) {
                                float sun_shadow = texture(
                                    shadowtex1,
                                    shadow_screen_pos
                                );
                                sun_shadow *= clamp(
                                    sky_light * 10.0,
                                    0.0,
                                    1.0
                                );
                                direct_sun = light_color *
                                    lift(
                                        NoL,
                                        0.25 * rcp(SHADING_STRENGTH)
                                    ) *
                                    sun_shadow;
                            }
                        }
#endif

                        vec3 ambient =
                            sky_ambient * get_skylight_falloff(sky_light);
                        vec3 block =
                            blocklight_scale *
                            blocklight_color *
                            get_blocklight_falloff(
                                block_light,
                                sky_light,
                                1.0
                            );

                        radiance =
                            hit_albedo *
                            (direct_sun + ambient + block) *
                            rcp_pi;
                    }

                    radiance = clamp(
                        radiance,
                        vec3(0.0),
                        vec3(16.0)
                    );
                    result += radiance;
                    break;
                }
            }

// Advance to the next voxel after an empty or missed cell.
            if (t_max.x < t_max.y && t_max.x < t_max.z) {
                cell.x += int(step_sign.x);
                t_max.x += t_delta.x;
            } else if (t_max.y < t_max.z) {
                cell.y += int(step_sign.y);
                t_max.y += t_delta.y;
            } else {
                cell.z += int(step_sign.z);
                t_max.z += t_delta.z;
            }
        }
    }

    return result * rcp(float(VOXEL_GI_RAYS)) * RT_GI_INTENSITY;
}

#if defined(VOXEL_REFLECTIONS_ACTIVE)
const float VOXEL_REFLECTION_RADIUS = 32.0;
const float VOXEL_REFLECTION_BLEND_END = 36.0;
const int VOXEL_REFLECTION_STEPS = 32;

vec3 voxel_gi_sample_reflection_albedo(
    ivec3 cell,
    vec3 hit_world,
    vec3 hit_normal,
    uint epoch8,
    vec3 fallback,
    out float out_alpha
) {
    out_alpha = 1.0;
#if defined VOXEL_BLOCK_ATLAS
    bool vertical = abs(hit_normal.y) > 0.5;
    uvec4 tile;
    if (vertical) {
        tile = texelFetch(voxel_gi_tex_top_sampler, cell, 0);
    } else {
        tile = texelFetch(voxel_gi_tex_side_sampler, cell, 0);
    }
    vec2 tile_size = vec2(tile.b, tile.a) / 65535.0;
    if (max(tile_size.x, tile_size.y) < 1.0 / 8192.0) {
        return fallback;
    }
    vec2 uv0 = vec2(float(tile.r), float(tile.g)) / 65535.0;

    vec3 tint = texelFetch(voxel_gi_tint_sampler, cell, 0).rgb;
    if (tint.r + tint.g + tint.b < 0.01) {
        tint = vec3(1.0);
    }

    uint height_pack = texelFetch(voxel_gi_height_sampler, cell, 0).x;
    uint bounds_pack = texelFetch(voxel_gi_bounds_sampler, cell, 0).x;
    bool height_valid = (height_pack >> 24u) == epoch8;
    bool bounds_valid = (bounds_pack >> 24u) == epoch8;
    float max_h = height_valid
        ? float((height_pack >> 8u) & 0xFFu) / 128.0
        : 1.0;
    float min_y = height_valid
        ? float(height_pack & 0xFFu) / 255.0
        : 0.0;
    float min_x = bounds_valid
        ? float((bounds_pack >> 20u) & 0xFu) / 15.0
        : 0.0;
    float max_x = bounds_valid
        ? float((bounds_pack >> 16u) & 0xFu) / 15.0
        : 1.0;
    float min_z = bounds_valid
        ? float((bounds_pack >> 12u) & 0xFu) / 15.0
        : 0.0;
    float max_z = bounds_valid
        ? float((bounds_pack >> 8u) & 0xFu) / 15.0
        : 1.0;

    vec3 local = fract(hit_world);
    vec2 st;
    if (vertical) {
        st = vec2(
            (local.x - min_x) / max(max_x - min_x, 0.01),
            (local.z - min_z) / max(max_z - min_z, 0.01)
        );
        if (hit_normal.y < 0.0) {
            st.y = 1.0 - st.y;
        }
    } else if (abs(hit_normal.x) > 0.5) {
        float u = (local.z - min_z) / max(max_z - min_z, 0.01);
        float v = (local.y - min_y) / max(max_h - min_y, 0.01);
        st = vec2(hit_normal.x > 0.0 ? 1.0 - u : u, 1.0 - v);
    } else {
        float u = (local.x - min_x) / max(max_x - min_x, 0.01);
        float v = (local.y - min_y) / max(max_h - min_y, 0.01);
        st = vec2(hit_normal.z > 0.0 ? 1.0 - u : u, 1.0 - v);
    }
    st = clamp(st, 0.03, 0.97);
    vec4 texel = textureLod(
        VOXEL_BLOCK_ATLAS,
        uv0 + st * tile_size,
        0.0
    );
    out_alpha = texel.a;
    vec3 tinted = clamp(texel.rgb * tint, 0.0, 1.0);
    return srgb_eotf_inv(tinted) * rec709_to_rec2020;
#else
    return fallback;
#endif
}

bool voxel_gi_sample_scene_color(vec3 hit_world, out vec3 scene_color) {
    scene_color = vec3(0.0);
#if defined TEMPORAL_REPROJECTION
    vec3 scene_pos = hit_world - cameraPosition;
    vec3 view_pos = transform(gbufferModelView, scene_pos);
    vec3 screen_pos = view_to_screen_space(gbufferProjection, view_pos, true);
    if (screen_pos.z <= 0.0 || clamp01(screen_pos.xy) != screen_pos.xy) {
        return false;
    }
    ivec2 texel = ivec2(screen_pos.xy * view_res * taau_render_scale);
    float depth = texelFetch(combined_depth_tex, texel, 0).x;
    float tolerance =
        max(0.02 / sqr(max(abs(view_pos.z), 0.1)), 0.0005);
    if (abs(depth - screen_pos.z) > tolerance) {
        return false;
    }
    vec2 hit_uv_prev = reproject_scene_space(scene_pos, false, false).xy;
    if (clamp01(hit_uv_prev) != hit_uv_prev) {
        return false;
    }
    scene_color = textureLod(colortex5, hit_uv_prev, 0.0).rgb;
    return true;
#else
    return false;
#endif
}

bool trace_voxel_reflection(
    vec3 world_pos,
    vec3 surface_normal,
    vec3 ray_dir,
    out vec3 out_radiance,
    out vec3 out_hit_world,
    out bool out_emitter_hit,
    int max_steps
) {
    out_radiance = vec3(0.0);
    out_hit_world = vec3(0.0);
    out_emitter_hit = false;

    if (dot(ray_dir, surface_normal) <= 0.0) {
        return false;
    }

    vec3 origin = get_voxel_gi_origin();
    vec3 ray_origin = world_pos + surface_normal * 0.05 - origin;
    if (any(lessThan(ray_origin, vec3(0.0))) ||
        any(greaterThanEqual(ray_origin, vec3(VOXEL_GI_SIZE)))) {
        return false;
    }

    uint epoch = get_voxel_gi_epoch(frameCounter);
    uint epoch8 = epoch & 0xFFu;
    ivec3 cell = ivec3(floor(ray_origin));
    vec3 step_sign = sign(ray_dir);
    vec3 inv_dir = 1.0 / max(abs(ray_dir), vec3(1e-6));
    vec3 t_delta = inv_dir;
    vec3 t_max =
        (vec3(cell) + max(step_sign, 0.0) - ray_origin) *
        inv_dir *
        step_sign;
    t_max = mix(t_max, vec3(1e9), vec3(equal(step_sign, vec3(0.0))));

    if (t_max.x < t_max.y && t_max.x < t_max.z) {
        cell.x += int(step_sign.x);
        t_max.x += t_delta.x;
    } else if (t_max.y < t_max.z) {
        cell.y += int(step_sign.y);
        t_max.y += t_delta.y;
    } else {
        cell.z += int(step_sign.z);
        t_max.z += t_delta.z;
    }

    for (int step = 0; step < max_steps; ++step) {
        if (any(lessThan(cell, ivec3(0))) ||
            any(greaterThanEqual(cell, VOXEL_GI_SIZE))) {
            break;
        }

        float entry_t = min(t_max.x, min(t_max.y, t_max.z));
        if (entry_t > VOXEL_REFLECTION_RADIUS) {
            break;
        }

        vec4 data = texelFetch(voxel_gi_data_sampler, cell, 0);
        uint sample_epoch =
            uint(round(data.g * 255.0)) |
            (uint(round(data.b * 255.0)) << 8u) |
            (uint(round(data.a * 255.0)) << 16u);

        if (sample_epoch == epoch) {
            vec4 color = texelFetch(voxel_gi_color_sampler, cell, 0);
            bool non_full_emitter = color.a > 0.25 && color.a < 0.75;
            bool full_emitter = color.a > 0.75;
            bool emitter = non_full_emitter || full_emitter;

            float best_t = 1e9;
            vec3 best_normal = vec3(0.0);
            bool emitter_hit = false;
            vec3 hit_albedo = vec3(0.0);
            bool hit_found = false;
            vec3 cell_min = vec3(cell);

            if (emitter) {
                uint height_pack =
                    texelFetch(voxel_gi_height_sampler, cell, 0).x;
                uint area_pack =
                    texelFetch(voxel_gi_area_sampler, cell, 0).x;
                uint bounds_pack =
                    texelFetch(voxel_gi_bounds_sampler, cell, 0).x;

                bool height_valid = (height_pack >> 24u) == epoch8;
                bool area_valid = (area_pack >> 24u) == epoch8;
                bool bounds_valid = (bounds_pack >> 24u) == epoch8;

                float max_h_raw = height_valid
                    ? float((height_pack >> 8u) & 0xFFu) / 128.0
                    : 1.0;
                float min_y = height_valid
                    ? float(height_pack & 0xFFu) / 255.0
                    : 0.0;
                float area = area_valid
                    ? float((area_pack >> 16u) & 0xFFu) / 510.0
                    : 0.5;
                float min_x = bounds_valid
                    ? float((bounds_pack >> 20u) & 0xFu) / 15.0
                    : 0.0;
                float max_x = bounds_valid
                    ? float((bounds_pack >> 16u) & 0xFu) / 15.0
                    : 1.0;
                float min_z = bounds_valid
                    ? float((bounds_pack >> 12u) & 0xFu) / 15.0
                    : 0.0;
                float max_z = bounds_valid
                    ? float((bounds_pack >> 8u) & 0xFu) / 15.0
                    : 1.0;

                vec3 bmin;
                vec3 bmax;
                if (non_full_emitter) {
                    bmin = cell_min + vec3(min_x, min_y, min_z);
                    bmax = cell_min + vec3(
                        max_x,
                        min(max_h_raw, 1.0),
                        max_z
                    );
                    bmin = max(bmin, cell_min);
                    bmax = min(bmax, cell_min + 1.0);
                    vec3 size = max(bmax - bmin, vec3(0.04));
                    vec3 center = 0.5 * (bmin + bmax);
                    bmin = center - 0.5 * size;
                    bmax = center + 0.5 * size;
                } else {
                    bmin = cell_min;
                    bmax = cell_min + 1.0;
                }

                voxel_gi_try_emitter_box(
                    ray_origin,
                    ray_dir,
                    bmin,
                    bmax,
                    best_t,
                    best_normal
                );
                if (best_t < 1e8) {
                    emitter_hit = true;
                    hit_albedo = color.rgb;
                    hit_found = true;
                    out_emitter_hit = true;
                }
            } else {
                uint height_pack =
                    texelFetch(voxel_gi_height_sampler, cell, 0).x;
                uint area_pack =
                    texelFetch(voxel_gi_area_sampler, cell, 0).x;
                uint bounds_pack =
                    texelFetch(voxel_gi_bounds_sampler, cell, 0).x;

                bool height_valid = (height_pack >> 24u) == epoch8;
                bool area_valid = (area_pack >> 24u) == epoch8;
                bool bounds_valid = (bounds_pack >> 24u) == epoch8;

                float max_h_raw = height_valid
                    ? float((height_pack >> 8u) & 0xFFu) / 128.0
                    : 1.0;
                float min_y = height_valid
                    ? float(height_pack & 0xFFu) / 255.0
                    : 0.0;
                float area = area_valid
                    ? float((area_pack >> 16u) & 0xFFu) / 510.0
                    : 0.5;
                uint flags = area_valid ? (area_pack & 0xFFFFu) : 0u;

                float min_x = bounds_valid
                    ? float((bounds_pack >> 20u) & 0xFu) / 15.0
                    : 0.0;
                float max_x = bounds_valid
                    ? float((bounds_pack >> 16u) & 0xFu) / 15.0
                    : 1.0;
                float min_z = bounds_valid
                    ? float((bounds_pack >> 12u) & 0xFu) / 15.0
                    : 0.0;
                float max_z = bounds_valid
                    ? float((bounds_pack >> 8u) & 0xFu) / 15.0
                    : 1.0;
                uint face_mask = bounds_valid
                    ? ((bounds_pack >> 2u) & 0x3Fu)
                    : 0x3Fu;

                vec3 cell_min = vec3(cell);
                    vec3 albedo =
                        srgb_eotf_inv(color.rgb) * rec709_to_rec2020;

                    bool has_side = (flags & 0x0004u) != 0u;
                    uint quad_low = (flags >> 8u) & 0xFu;
                    uint quad_high = (flags >> 4u) & 0xFu;

                    float x_span = max_x - min_x;
                    float z_span = max_z - min_z;
                    float y_span = max_h_raw - min_y;

                    bool top_face_full =
                        !has_side && area > 0.45 && min_y > 0.95;
                    bool bottom_face_full =
                        !has_side && area > 0.45 && max_h_raw < 0.05;

                    if (top_face_full || bottom_face_full) {
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            cell_min,
                            cell_min + 1.0,
                            best_t,
                            best_normal
                        );
                    } else if (y_span > 0.75 && area < 0.35) {
// Fences, walls, chains, gates and narrow posts.
                        float post_width = clamp(
                            2.0 * area / max(max_h_raw, 0.5),
                            0.08,
                            0.5
                        );
                        float post_height = clamp(max_h_raw, 0.08, 1.0);
                        vec3 pmin = cell_min + vec3(
                            0.5 - 0.5 * post_width,
                            0.0,
                            0.5 - 0.5 * post_width
                        );
                        vec3 pmax = cell_min + vec3(
                            0.5 + 0.5 * post_width,
                            post_height,
                            0.5 + 0.5 * post_width
                        );
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            pmin,
                            pmax,
                            best_t,
                            best_normal
                        );

                        {
                            bool wall_style =
                                post_width > 0.30 || area > 0.23;
                            bool arm_mx = (flags & 0x8000u) != 0u;
                            bool arm_px = (flags & 0x4000u) != 0u;
                            bool arm_mz = (flags & 0x2000u) != 0u;
                            bool arm_pz = (flags & 0x1000u) != 0u;
                            if (wall_style) {
                                float arm_height = min(max_h_raw, 1.0);
// Wall side pieces are 6/16 thick.
                                float arm_half = 0.1875;
                                if (arm_px) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5, 0.0, 0.5 - arm_half),
                                        cell_min + vec3(1.0, arm_height, 0.5 + arm_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mx) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.0, 0.0, 0.5 - arm_half),
                                        cell_min + vec3(0.5, arm_height, 0.5 + arm_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_pz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - arm_half, 0.0, 0.5),
                                        cell_min + vec3(0.5 + arm_half, arm_height, 1.0),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - arm_half, 0.0, 0.0),
                                        cell_min + vec3(0.5 + arm_half, arm_height, 0.5),
                                        best_t, best_normal
                                    );
                                }
                            } else {
                                const float rail_half = 0.0625;
                                const float y0a = 0.375;
                                const float y0b = 0.5625;
                                const float y1a = 0.75;
                                const float y1b = 0.9375;
                                if (arm_px) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5, y0a, 0.5 - rail_half),
                                        cell_min + vec3(1.0, y0b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5, y1a, 0.5 - rail_half),
                                        cell_min + vec3(1.0, y1b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mx) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.0, y0a, 0.5 - rail_half),
                                        cell_min + vec3(0.5, y0b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.0, y1a, 0.5 - rail_half),
                                        cell_min + vec3(0.5, y1b, 0.5 + rail_half),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_pz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y0a, 0.5),
                                        cell_min + vec3(0.5 + rail_half, y0b, 1.0),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y1a, 0.5),
                                        cell_min + vec3(0.5 + rail_half, y1b, 1.0),
                                        best_t, best_normal
                                    );
                                }
                                if (arm_mz) {
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y0a, 0.0),
                                        cell_min + vec3(0.5 + rail_half, y0b, 0.5),
                                        best_t, best_normal
                                    );
                                    voxel_gi_try_box(
                                        ray_origin, ray_dir,
                                        cell_min + vec3(0.5 - rail_half, y1a, 0.0),
                                        cell_min + vec3(0.5 + rail_half, y1b, 0.5),
                                        best_t, best_normal
                                    );
                                }
                            }
                        }
                    } else if (y_span > 0.40 &&
                               (x_span > 0.02 || z_span > 0.02) &&
                               (x_span < 0.35 || z_span < 0.35)) {
                        vec3 bmin = cell_min + vec3(
                            min_x,
                            min_y,
                            min_z
                        );
                        vec3 bmax = cell_min + vec3(
                            max_x,
                            min(max_h_raw, 1.0),
                            max_z
                        );
                        vec3 size = max(bmax - bmin, vec3(0.02));
                        vec3 center = 0.5 * (bmin + bmax);
                        bmin = center - 0.5 * size;
                        bmax = center + 0.5 * size;
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            bmin,
                            bmax,
                            best_t,
                            best_normal
                        );
                    } else if (y_span > 0.02 && y_span < 0.99) {
                        float y0 = min_y;
                        float y1 = max(
                            min(max_h_raw, 1.0),
                            min_y + 0.02
                        );
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            cell_min + vec3(0.0, y0, 0.0),
                            cell_min + vec3(1.0, y1, 1.0),
                            best_t,
                            best_normal
                        );
                    } else if (y_span <= 0.02 &&
                               min_y < 0.40 &&
                               max_h_raw < 0.99) {
                        voxel_gi_try_box(
                            ray_origin,
                            ray_dir,
                            cell_min,
                            cell_min + vec3(1.0, max_h_raw, 1.0),
                            best_t,
                            best_normal
                        );
                    } else if (y_span > 0.02) {
// Stairs and other full-height partial footprints.
                        if (!has_side ||
                            (quad_low == 0xFu && quad_high == 0xFu)) {
                            voxel_gi_try_box(
                                ray_origin,
                                ray_dir,
                                cell_min,
                                cell_min + 1.0,
                                best_t,
                                best_normal
                            );
                        } else {
                            int boxes = 0;
                            for (int qz = 0; qz < 2; ++qz) {
                                for (int qx = 0; qx < 2; ++qx) {
                                    int idx = qx + 2 * qz;
                                    bool low = ((quad_low >> idx) & 1u) != 0u;
                                    bool high = ((quad_high >> idx) & 1u) != 0u;
                                    if (!low && !high) {
                                        continue;
                                    }
                                    float y0 = low ? 0.0 : 0.5;
                                    float y1 = high ? 1.0 : 0.5;
                                    vec3 bmin = cell_min + vec3(
                                        0.5 * float(qx),
                                        y0,
                                        0.5 * float(qz)
                                    );
                                    vec3 bmax = cell_min + vec3(
                                        0.5 * float(qx + 1),
                                        y1,
                                        0.5 * float(qz + 1)
                                    );
                                    voxel_gi_try_box(
                                        ray_origin,
                                        ray_dir,
                                        bmin,
                                        bmax,
                                        best_t,
                                        best_normal
                                    );
                                    ++boxes;
                                }
                            }
                            if (boxes == 0) {
                                voxel_gi_try_box(
                                    ray_origin,
                                    ray_dir,
                                    cell_min,
                                    cell_min + 1.0,
                                    best_t,
                                    best_normal
                                );
                            }
                        }
                    } else {
                    }

                    if (best_t < 1e8) {
                        hit_albedo = albedo;
                        hit_found = true;
                    }
            }

            if (hit_found) {
                if (best_t > VOXEL_REFLECTION_RADIUS) {
                    return false;
                }

                vec3 hit_world =
                    origin + ray_origin + ray_dir * best_t;
                vec3 hit_normal = best_normal;
                int face = voxel_gi_face_index(hit_normal);

                uint hit_area_pack =
                    texelFetch(voxel_gi_area_sampler, cell, 0).x;
                uint hit_flags =
                    ((hit_area_pack >> 24u) == epoch8)
                    ? (hit_area_pack & 0xFFFFu)
                    : 0u;

                float hit_alpha = 1.0;
                hit_albedo = voxel_gi_sample_reflection_albedo(
                    cell,
                    hit_world,
                    hit_normal,
                    epoch8,
                    hit_albedo,
                    hit_alpha
                );

                if ((hit_flags & 0x0001u) != 0u && hit_alpha < 0.5) {
                    best_t = 1e9;
                    best_normal = vec3(0.0);
                } else {
                    uint hit_bounds_pack = texelFetch(
                        voxel_gi_bounds_sampler,
                        cell,
                        0
                    ).x;
                    uint hit_face_mask =
                        ((hit_bounds_pack >> 24u) == epoch8)
                        ? ((hit_bounds_pack >> 2u) & 0x3Fu)
                        : 0x3Fu;
                    uint light_byte = uint(round(data.r * 255.0));
                    if ((hit_face_mask & (1u << uint(face))) != 0u) {
                        uint word = face < 4
                            ? texelFetch(
                                  voxel_gi_face_light_a_sampler,
                                  cell,
                                  0
                              ).x
                            : texelFetch(
                                  voxel_gi_face_light_b_sampler,
                                  cell,
                                  0
                              ).x;
                        light_byte =
                            (word >> (uint(face & 3) * 8u)) & 0xFFu;
                    }

                    float sky_light =
                        float((light_byte >> 4u) & 15u) / 15.0;
                    float block_light =
                        float(light_byte & 15u) / 15.0;

                    vec3 radiance;
                    float sun_shadow_vis = 1.0;
                    if (emitter_hit) {
                        float emitter_strength =
                            max(color.r, max(color.g, color.b));
                        radiance = hit_albedo *
                            (emission_scale * 0.55 * emitter_strength);
                    } else {
                        vec3 sky_ambient = ambient_color;
#if defined(WORLD_OVERWORLD) && defined(PROGRAM_DEFERRED4) && defined(SH_SKYLIGHT)
                        sky_ambient = sh_evaluate_irradiance(
                            sky_sh,
                            hit_normal,
                            1.0
                        );
#endif
                        vec3 direct_sun = vec3(0.0);
#if defined(WORLD_OVERWORLD) && defined(SHADOW)
                        float NoL = max0(dot(hit_normal, light_dir));
                        if (dot(hit_normal, light_dir) > 1e-3 &&
                            sky_light > 0.0) {
                            vec3 hit_scene_pos =
                                hit_world - cameraPosition;
                            float shadow_fade = 0.0;
                            float sss_depth_dummy = 0.0;
                            vec3 shadow_tint = get_filtered_shadows(
                                hit_scene_pos,
                                hit_normal,
                                sky_light,
                                1.0,
                                0.0,
                                shadow_fade,
                                sss_depth_dummy
                            );
                            sun_shadow_vis = dot(
                                shadow_tint,
                                luminance_weights_rec2020
                            );
                            direct_sun = light_color * shadow_tint *
                                lift(
                                    NoL,
                                    0.25 * rcp(SHADING_STRENGTH)
                                ) *
                                clamp(sky_light * 10.0, 0.0, 1.0);
                        }
#endif
                        vec3 ambient =
                            sky_ambient * get_skylight_falloff(sky_light);
                        ambient *= mix(0.35, 1.0, sun_shadow_vis);
                        vec3 block =
                            blocklight_scale *
                            blocklight_color *
                            get_blocklight_falloff(
                                block_light,
                                sky_light,
                                1.0
                            );
                        radiance =
                            hit_albedo *
                            (direct_sun + ambient + block) *
                            rcp_pi;
                    }

                    if (!emitter_hit) {
                        radiance +=
                            hit_albedo * 0.25 *
                            mix(0.40, 1.0, sun_shadow_vis);
                    }

#if defined PROGRAM_GBUFFERS_WATER
                    vec3 scene_color;
                    if (!emitter_hit &&
                        voxel_gi_sample_scene_color(hit_world, scene_color)) {
                        float voxel_lum =
                            dot(radiance, luminance_weights_rec2020);
                        float scene_lum =
                            dot(scene_color, luminance_weights_rec2020);
                        radiance *= clamp(
                            scene_lum / max(voxel_lum, 1e-4),
                            0.10,
                            3.0
                        );
                    }
#endif

                    out_radiance = clamp(
                        radiance,
                        vec3(0.0),
                        vec3(16.0)
                    );
                    out_hit_world = hit_world;
                    return true;
                }
            }
        }

        if (t_max.x < t_max.y && t_max.x < t_max.z) {
            cell.x += int(step_sign.x);
            t_max.x += t_delta.x;
        } else if (t_max.y < t_max.z) {
            cell.y += int(step_sign.y);
            t_max.y += t_delta.y;
        } else {
            cell.z += int(step_sign.z);
            t_max.z += t_delta.z;
        }
    }

    return false;
}

#endif

#endif

#endif
