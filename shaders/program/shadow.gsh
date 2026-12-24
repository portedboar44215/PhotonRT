// Geometry-shader voxelization for the voxel GI grid.

#include "/include/global.glsl"
#include "/include/lighting/voxel_gi_colors.glsl"

#if defined(VOXEL_GI_ACTIVE) && defined(VOXEL_REFLECTIONS)
#define VOXEL_REFLECTIONS_ACTIVE
#endif

layout(triangles) in;
layout(triangle_strip, max_vertices = 3) out;

in vec2 v_uv[];
flat in uint v_material_mask[];
flat in vec3 v_tint[];

#ifdef WATER_CAUSTICS
in vec3 v_scene_pos[];
#endif

#ifdef VOXEL_GI_ACTIVE
in vec3 voxel_world_pos[];
in vec3 voxel_block_center[];
in vec3 voxel_normal[];
in vec2 voxel_lightmap[];
in vec2 voxel_mid_texcoord[];

layout(rgba8) writeonly uniform image3D voxel_gi_color_img;
layout(rgba8) writeonly uniform image3D voxel_gi_data_img;
layout(r32ui) coherent uniform uimage3D voxel_gi_height_img;
layout(r32ui) coherent uniform uimage3D voxel_gi_area_img;
layout(r32ui) coherent uniform uimage3D voxel_gi_bounds_img;
layout(r32ui) coherent uniform uimage3D voxel_gi_face_light_a_img;
layout(r32ui) coherent uniform uimage3D voxel_gi_face_light_b_img;
#ifdef VOXEL_REFLECTIONS_ACTIVE
layout(rgba16ui) writeonly uniform uimage3D voxel_gi_tex_side_img;
layout(rgba16ui) writeonly uniform uimage3D voxel_gi_tex_top_img;
layout(rgba8) writeonly uniform image3D voxel_gi_tint_img;
#endif

uniform sampler2D tex;
uniform vec3 cameraPosition;
uniform int renderStage;
uniform int frameCounter;

#include "/include/lighting/voxel_gi_common.glsl"
#endif

out vec2 uv;
flat out uint material_mask;
flat out vec3 tint;

#ifdef WATER_CAUSTICS
out vec3 scene_pos;
#endif

bool is_known_non_full_light_block(uint material_mask) {
    return material_mask == 33u ||
        material_mask == 34u ||
        material_mask == 36u ||
        material_mask == 37u ||
        material_mask == 40u ||
        material_mask == 41u ||
        material_mask == 43u ||
        material_mask == 48u ||
        material_mask == 54u ||
        material_mask == 55u ||
        material_mask == 59u ||
        material_mask == 60u ||
        material_mask == 62u ||
        material_mask == 63u ||
        material_mask == 90u ||
        material_mask == 95u ||
        material_mask == 96u ||
        material_mask == 98u ||
        material_mask == 99u;
}

vec3 get_voxel_gi_emitter_color(uint material_mask) {
    vec3 color;
    float strength;
    if (material_mask >= 90u) {
        int index = int(material_mask) - 90;
        color = voxel_gi_extra_light_color[index];
        strength = voxel_gi_extra_light_strength[index];
    } else {
        int index = int(material_mask) - 32;
        color = voxel_gi_light_color[index];
        strength = voxel_gi_light_strength[index];
    }
    float maximum = max(color.r, max(color.g, color.b));
    return color / max(maximum, 0.0001) * strength;
}

void main() {
#ifdef VOXEL_GI_ACTIVE
    bool is_terrain =
        renderStage == MC_RENDER_STAGE_TERRAIN_SOLID ||
        renderStage == MC_RENDER_STAGE_TERRAIN_CUTOUT ||
        renderStage == MC_RENDER_STAGE_TERRAIN_CUTOUT_MIPPED;
    bool is_lava =
        renderStage == MC_RENDER_STAGE_TERRAIN_TRANSLUCENT &&
        v_material_mask[0] == 39u;
    bool is_portal =
        renderStage == MC_RENDER_STAGE_TERRAIN_TRANSLUCENT &&
        v_material_mask[0] == 62u;

    if (is_terrain || is_lava || is_portal) {
        vec3 world_pos =
            (voxel_world_pos[0] + voxel_world_pos[1] +
             voxel_world_pos[2]) *
            rcp(3.0);
        vec3 normal =
            (voxel_normal[0] + voxel_normal[1] + voxel_normal[2]) *
            rcp(3.0);
        vec2 lightmap =
            (voxel_lightmap[0] + voxel_lightmap[1] +
             voxel_lightmap[2]) *
            rcp(3.0);
        vec2 mid_texcoord =
            (voxel_mid_texcoord[0] + voxel_mid_texcoord[1] +
             voxel_mid_texcoord[2]) *
            rcp(3.0);

        if (length(normal) > 1e-4) {
            normal = normalize(normal);
        } else {
            normal = normalize(
                cross(
                    voxel_world_pos[1] - voxel_world_pos[0],
                    voxel_world_pos[2] - voxel_world_pos[0]
                )
            );
        }

        uint material = v_material_mask[0];
        bool emissive =
            (material >= 32u && material < 64u) ||
            (material >= 90u && material < 100u);

        vec3 edge0 = voxel_world_pos[1] - voxel_world_pos[0];
        vec3 edge1 = voxel_world_pos[2] - voxel_world_pos[0];
        float triangle_area = 0.5 * length(cross(edge0, edge1));
        float boundary_distance;
        vec3 abs_normal = abs(normal);

        if (abs_normal.x >= abs_normal.y && abs_normal.x >= abs_normal.z) {
            boundary_distance = abs(fract(world_pos.x + 0.5) - 0.5);
        } else if (abs_normal.y >= abs_normal.z) {
            boundary_distance = abs(fract(world_pos.y + 0.5) - 0.5);
        } else {
            boundary_distance = abs(fract(world_pos.z + 0.5) - 0.5);
        }

        bool full_cube_emitter =
            emissive &&
            !is_known_non_full_light_block(material) &&
            triangle_area > 0.45 &&
            boundary_distance < 0.02;
        vec3 origin = get_voxel_gi_origin();
        vec3 block_center =
            (voxel_block_center[0] + voxel_block_center[1] +
             voxel_block_center[2]) *
            rcp(3.0);
        ivec3 voxel = ivec3(floor(block_center - origin));
        float max_height =
            max(voxel_world_pos[0].y,
                max(voxel_world_pos[1].y, voxel_world_pos[2].y)) -
            (origin.y + float(voxel.y));
        max_height = clamp(max_height, 0.0, 1.0);

        vec4 texture_color = textureLod(tex, mid_texcoord, 0.0);

        bool reflection_cutout = material == 5u;
        bool reflection_translucent =
            (material == 80u || material == 81u) &&
            max_height > 0.75 &&
            texture_color.a < 0.9;
        bool reflection_only = reflection_cutout || reflection_translucent;

        bool skip_material =
            material == 2u ||
            material == 3u ||
            material == 4u ||
            ((material == 80u || material == 81u) &&
             max_height > 0.75 &&
             texture_color.a < 0.9);

        bool non_full_emitter = emissive && !full_cube_emitter;
        bool include_voxel =
            (emissive || reflection_only) ||
            (!skip_material && texture_color.a >= 0.5);

        if (include_voxel) {
            vec4 surface_color = reflection_only
                ? textureLod(tex, mid_texcoord, 2.0)
                : texture_color;
            vec3 albedo = emissive
                ? get_voxel_gi_emitter_color(material)
                : surface_color.rgb * v_tint[0];

            if (all(greaterThanEqual(voxel, ivec3(0))) &&
                all(lessThan(voxel, VOXEL_GI_SIZE))) {
                float emissive_flag = full_cube_emitter
                    ? 1.0
                    : (non_full_emitter ? 0.5 : 0.0);

                uint epoch = get_voxel_gi_epoch(frameCounter);
                float epoch_lo = float(epoch & 0xFFu) / 255.0;
                float epoch_mid = float((epoch >> 8u) & 0xFFu) / 255.0;
                float epoch_hi = float((epoch >> 16u) & 0xFFu) / 255.0;
                uint epoch8 = epoch & 0xFFu;

                uint sky_level = uint(round(lightmap.y * 15.0));
                uint block_level = uint(round(lightmap.x * 15.0));
                uint light_byte = (sky_level << 4u) | block_level;
                float packed_light = float(light_byte) / 255.0;

                vec3 local_origin = origin + vec3(voxel);
                vec3 p0 = voxel_world_pos[0] - local_origin;
                vec3 p1 = voxel_world_pos[1] - local_origin;
                vec3 p2 = voxel_world_pos[2] - local_origin;
                vec3 local_min = min(p0, min(p1, p2));
                vec3 local_max = max(p0, max(p1, p2));
                vec3 local_centroid = (p0 + p1 + p2) * rcp(3.0);

                float min_x = clamp(local_min.x, 0.0, 1.0);
                float max_x = clamp(local_max.x, 0.0, 1.0);
                float min_z = clamp(local_min.z, 0.0, 1.0);
                float max_z = clamp(local_max.z, 0.0, 1.0);
                float min_y = clamp(local_min.y, 0.0, 1.0);
                float max_y_raw = max(local_max.y, 0.0);
                bool tall = max_y_raw > 1.05;

                int face;
                if (abs_normal.x >= abs_normal.y &&
                    abs_normal.x >= abs_normal.z) {
                    face = normal.x >= 0.0 ? 1 : 0;
                } else if (abs_normal.y >= abs_normal.z) {
                    face = normal.y >= 0.0 ? 3 : 2;
                } else {
                    face = normal.z >= 0.0 ? 5 : 4;
                }

                bool full_height =
                    min_y < 0.05 && max_y_raw > 0.95;
                bool has_side = abs_normal.y < 0.5;

                uint arm_flags = 0u;
                if (triangle_area > 0.02 &&
                    local_centroid.y > 0.10 &&
                    local_centroid.y < 0.90) {
                    if (local_max.x > 0.92) arm_flags |= 0x4000u;
                    if (local_min.x < 0.08) arm_flags |= 0x8000u;
                    if (local_max.z > 0.92) arm_flags |= 0x1000u;
                    if (local_min.z < 0.08) arm_flags |= 0x2000u;
                }

                bool low = local_centroid.y < 0.5;
                bool high = local_centroid.y > 0.5;
                if (full_height) {
                    low = true;
                    high = true;
                }

                bool x0 = min_x < 0.49;
                bool x1 = max_x > 0.51;
                bool z0 = min_z < 0.49;
                bool z1 = max_z > 0.51;

                if (full_height && has_side) {
                    if (abs_normal.x > abs_normal.z) {
                        x0 = true;
                        x1 = true;
                    } else {
                        z0 = true;
                        z1 = true;
                    }
                }

                uint quad_low = 0u;
                uint quad_high = 0u;
                if (x0 && z0) { quad_low |= 0x0100u; quad_high |= 0x0010u; }
                if (x1 && z0) { quad_low |= 0x0200u; quad_high |= 0x0020u; }
                if (x0 && z1) { quad_low |= 0x0400u; quad_high |= 0x0040u; }
                if (x1 && z1) { quad_low |= 0x0800u; quad_high |= 0x0080u; }

                uint flags =
                    arm_flags | quad_low | quad_high |
                    (tall ? 0x0008u : 0u) |
                    (has_side ? 0x0004u : 0u) |
                    (reflection_cutout ? 0x0001u : 0u) |
                    (reflection_translucent ? 0x0002u : 0u);

                uint minx4 = uint(clamp(floor(min_x * 15.0 + 0.5), 0.0, 15.0));
                uint maxx4 = uint(clamp(floor(max_x * 15.0 + 0.5), 0.0, 15.0));
                uint minz4 = uint(clamp(floor(min_z * 15.0 + 0.5), 0.0, 15.0));
                uint maxz4 = uint(clamp(floor(max_z * 15.0 + 0.5), 0.0, 15.0));
                uint face_bit = 1u << uint(face);

                uint max_h_code = uint(
                    clamp(floor(clamp(max_y_raw, 0.0, 1.99) * 128.0 + 0.5),
                          0.0,
                          255.0)
                );
                uint min_y_code = uint(
                    clamp(floor(min_y * 255.0 + 0.5), 0.0, 255.0)
                );
                uint area_code = uint(
                    clamp(floor(triangle_area * 510.0 + 0.5), 0.0, 255.0)
                );

                imageStore(
                    voxel_gi_color_img,
                    voxel,
                    vec4(albedo, emissive_flag)
                );

#ifdef VOXEL_REFLECTIONS_ACTIVE
                imageStore(
                    voxel_gi_tint_img,
                    voxel,
                    vec4(v_tint[0], 1.0)
                );

                {
                    vec2 tile_min =
                        min(min(v_uv[0], v_uv[1]), v_uv[2]);
                    vec2 tile_max =
                        max(max(v_uv[0], v_uv[1]), v_uv[2]);
                    vec2 tile_span = tile_max - tile_min;
                    float tile_size =
                        max(tile_span.x, tile_span.y);
                    if (tile_size > 1.0 / 8192.0) {
                        uint tile_u = uint(clamp(
                            floor(tile_min.x * 65535.0 + 0.5),
                            0.0,
                            65535.0
                        ));
                        uint tile_v = uint(clamp(
                            floor(tile_min.y * 65535.0 + 0.5),
                            0.0,
                            65535.0
                        ));
                        uint tile_du = uint(clamp(
                            floor(tile_span.x * 65535.0 + 0.5),
                            0.0,
                            65535.0
                        ));
                        uint tile_dv = uint(clamp(
                            floor(tile_span.y * 65535.0 + 0.5),
                            0.0,
                            65535.0
                        ));
                        uvec4 tile_texel = uvec4(
                            tile_u,
                            tile_v,
                            tile_du,
                            tile_dv
                        );
                        if (abs(normal.y) > 0.5) {
                            imageStore(
                                voxel_gi_tex_top_img,
                                voxel,
                                tile_texel
                            );
                        } else {
                            imageStore(
                                voxel_gi_tex_side_img,
                                voxel,
                                tile_texel
                            );
                        }
                    }
                }
#endif

                float emitter_power_store = 0.0;
                if (full_cube_emitter) {
                    emitter_power_store = 1.0;
                } else if (non_full_emitter && material == 36u) {
                    emitter_power_store = 18.0;
                } else if (non_full_emitter && material == 39u) {
                    emitter_power_store = 1.0;
                } else if (non_full_emitter && material == 40u) {
                    emitter_power_store = 11.0;
                }
                float data_r = emissive
                    ? emitter_power_store / 64.0
                    : packed_light;
                imageStore(
                    voxel_gi_data_img,
                    voxel,
                    vec4(data_r, epoch_lo, epoch_mid, epoch_hi)
                );

// Height interval: epoch8 | max_y (1/128 m) | min_y (1/255).
                {
                    uint cur = imageLoad(voxel_gi_height_img, voxel).x;
                    for (int i = 0; i < 4; ++i) {
                        uint cur_epoch = cur >> 24u;
                        uint cur_max = (cur >> 8u) & 0xFFu;
                        uint cur_min = cur & 0xFFu;
                        uint next_max = max_h_code;
                        uint next_min = min_y_code;
                        if (cur_epoch == epoch8) {
                            next_max = max(cur_max, max_h_code);
                            next_min = min(cur_min, min_y_code);
                        }
                        uint next =
                            (epoch8 << 24u) |
                            (next_max << 8u) |
                            next_min;
                        uint prev = imageAtomicCompSwap(
                            voxel_gi_height_img,
                            voxel,
                            cur,
                            next
                        );
                        if (prev == cur) {
                            break;
                        }
                        cur = prev;
                    }
                }

// Area + shape flags: epoch8 | area | arms/quads/tall/side.
                {
                    uint cur = imageLoad(voxel_gi_area_img, voxel).x;
                    for (int i = 0; i < 4; ++i) {
                        uint cur_epoch = cur >> 24u;
                        uint cur_area = (cur >> 16u) & 0xFFu;
                        uint cur_flags = cur & 0xFFFFu;
                        uint next_area = area_code;
                        uint next_flags = flags;
                        if (cur_epoch == epoch8) {
                            next_area = max(cur_area, area_code);
                            next_flags = cur_flags | flags;
                        }
                        uint next =
                            (epoch8 << 24u) |
                            (next_area << 16u) |
                            next_flags;
                        uint prev = imageAtomicCompSwap(
                            voxel_gi_area_img,
                            voxel,
                            cur,
                            next
                        );
                        if (prev == cur) {
                            break;
                        }
                        cur = prev;
                    }
                }

                {
                    uint cur = imageLoad(voxel_gi_bounds_img, voxel).x;
                    for (int i = 0; i < 4; ++i) {
                        uint cur_epoch = cur >> 24u;
                        uint nmx0 = (cur >> 20u) & 0xFu;
                        uint nmx1 = (cur >> 16u) & 0xFu;
                        uint nmz0 = (cur >> 12u) & 0xFu;
                        uint nmz1 = (cur >> 8u) & 0xFu;
                        uint nmask = (cur >> 2u) & 0x3Fu;
                        if (cur_epoch == epoch8) {
                            nmx0 = min(nmx0, minx4);
                            nmx1 = max(nmx1, maxx4);
                            nmz0 = min(nmz0, minz4);
                            nmz1 = max(nmz1, maxz4);
                            nmask |= face_bit;
                        } else {
                            nmx0 = minx4;
                            nmx1 = maxx4;
                            nmz0 = minz4;
                            nmz1 = maxz4;
                            nmask = face_bit;
                        }
                        uint next =
                            (epoch8 << 24u) |
                            (nmx0 << 20u) |
                            (nmx1 << 16u) |
                            (nmz0 << 12u) |
                            (nmz1 << 8u) |
                            (nmask << 2u);
                        uint prev = imageAtomicCompSwap(
                            voxel_gi_bounds_img,
                            voxel,
                            cur,
                            next
                        );
                        if (prev == cur) {
                            break;
                        }
                        cur = prev;
                    }
                }

                uint shift = uint(face & 3) * 8u;
                uint byte_mask = 0xFFu << shift;
                uint new_byte = light_byte << shift;
                if (face < 4) {
                    uint cur = imageLoad(voxel_gi_face_light_a_img, voxel).x;
                    for (int i = 0; i < 4; ++i) {
                        uint next = (cur & ~byte_mask) | new_byte;
                        uint prev = imageAtomicCompSwap(
                            voxel_gi_face_light_a_img,
                            voxel,
                            cur,
                            next
                        );
                        if (prev == cur) {
                            break;
                        }
                        cur = prev;
                    }
                } else {
                    uint cur = imageLoad(voxel_gi_face_light_b_img, voxel).x;
                    for (int i = 0; i < 4; ++i) {
                        uint next = (cur & ~byte_mask) | new_byte;
                        uint prev = imageAtomicCompSwap(
                            voxel_gi_face_light_b_img,
                            voxel,
                            cur,
                            next
                        );
                        if (prev == cur) {
                            break;
                        }
                        cur = prev;
                    }
                }
            }
        }
    }
#endif

// Preserve the normal shadow map pass.
    for (int i = 0; i < 3; ++i) {
        gl_Position = gl_in[i].gl_Position;
        uv = v_uv[i];
        material_mask = v_material_mask[i];
        tint = v_tint[i];

#ifdef WATER_CAUSTICS
        scene_pos = v_scene_pos[i];
#endif

        EmitVertex();
    }
    EndPrimitive();
}
