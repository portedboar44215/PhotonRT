#if !defined INCLUDE_MISC_MATERIAL
#define INCLUDE_MISC_MATERIAL

#include "/include/post_processing/aces/matrices.glsl"
#include "/include/utility/color.glsl"

const float air_n = 1.000293;
const float water_n = 1.333;

struct Material {
    vec3 albedo;
    vec3 emission;
    vec3 f0;
    vec3 f82;
    float roughness;
    float sss_amount;
    float sheen_amount;
    float porosity;
    float ssr_multiplier;
    bool is_metal;
    bool is_hardcoded_metal;
};

const Material water_material = Material(
    vec3(0.0),
    vec3(0.0),
    vec3(0.02),
    vec3(0.0),
    0.002,
    1.0,
    0.0,
    0.0,
    1.0,
    false,
    false
);

#if TEXTURE_FORMAT == TEXTURE_FORMAT_LAB
void decode_specular_map(vec4 specular_map, inout Material material) {
    const vec3[] metal_f0 = vec3[](
        vec3(0.78, 0.77, 0.74),
        vec3(1.00, 0.90, 0.61),
        vec3(1.00, 0.98, 1.00),
        vec3(0.77, 0.80, 0.79),
        vec3(1.00, 0.89, 0.73),
        vec3(0.79, 0.87, 0.85),
        vec3(0.92, 0.90, 0.83),
        vec3(1.00, 1.00, 0.91)
    );
    const vec3[] metal_f82 = vec3[](
        vec3(0.74, 0.76, 0.76),
        vec3(1.00, 0.93, 0.73),
        vec3(0.96, 0.97, 0.98),
        vec3(0.74, 0.79, 0.78),
        vec3(1.00, 0.90, 0.80),
        vec3(0.83, 0.80, 0.83),
        vec3(0.89, 0.87, 0.81),
        vec3(1.00, 1.00, 0.95)
    );

    material.roughness = sqr(1.0 - specular_map.r);
    material.emission =
        max(material.emission,
            material.albedo * specular_map.a * float(specular_map.a != 1.0));

    if (specular_map.g < 229.5 / 255.0) {
// Dielectrics
        material.f0 = max(material.f0, specular_map.g);

        float has_sss = step(64.5 / 255.0, specular_map.b);
        material.sss_amount =
            max(material.sss_amount,
                linear_step(64.0 / 255.0, 1.0, specular_map.b * has_sss));
        material.porosity = linear_step(
            0.0,
            64.0 / 255.0,
            max0(specular_map.b - specular_map.b * has_sss)
        );
    } else if (specular_map.g < 237.5 / 255.0) {
// Hardcoded metals
        uint metal_id = clamp(uint(255.0 * specular_map.g) - 230u, 0u, 7u);

        material.f0 = metal_f0[metal_id];
        material.f82 = metal_f82[metal_id];
        material.is_metal = true;
        material.is_hardcoded_metal = true;
    } else {
// Albedo metal
        material.f0 = material.albedo;
        material.is_metal = true;
    }

    material.ssr_multiplier = step(
        0.01,
        (material.f0.x -
         material.f0.x * material.roughness * SSR_ROUGHNESS_THRESHOLD)
    );
}
#elif TEXTURE_FORMAT == TEXTURE_FORMAT_OLD
void decode_specular_map(vec4 specular_map, inout Material material) {
    material.roughness = sqr(1.0 - specular_map.r);
    material.is_metal = specular_map.g > 0.5;
    material.f0 = material.is_metal ? material.albedo : material.f0;
    material.emission =
        max(material.emission, material.albedo * specular_map.b);

    material.ssr_multiplier = step(
        0.01,
        (material.f0.x -
         material.f0.x * material.roughness * SSR_ROUGHNESS_THRESHOLD)
    );
}
#endif

void decode_specular_map(
    vec4 specular_map,
    inout Material material,
    out bool parallax_shadow
) {
#if defined POM && defined POM_SHADOW
// Specular map alpha >= 0.5 => parallax shadow
    parallax_shadow = specular_map.a >= 0.5;
    specular_map.a = fract(specular_map.a * 2.0);
#endif

    decode_specular_map(specular_map, material);
}

Material material_from(
    vec3 albedo_srgb,
    uint material_mask,
    vec3 world_pos,
    vec3 normal,
    inout vec2 light_levels
) {
    vec3 block_pos = fract(world_pos);

// Create material with default values

    Material material;
    material.albedo = srgb_eotf_inv(albedo_srgb) * rec709_to_rec2020;
    material.emission = vec3(0.0);
    material.f0 = vec3(0.02);
    material.f82 = vec3(0.0);
    material.roughness = 1.0;
    material.sss_amount = 0.0;
    material.sheen_amount = 0.0;
    material.porosity = 0.0;
    material.ssr_multiplier = 0.0;
    material.is_metal = false;
    material.is_hardcoded_metal = false;

    vec3 hsl = rgb_to_hsl(albedo_srgb);
    vec3 albedo_sqrt = sqrt(material.albedo);

    if (material_mask >= 90u && material_mask < 100u) {
        if (material_mask == 90u) {
#ifdef HARDCODED_EMISSION
// Orange-red emission tint (matches voxel GI lantern colour).
            material.emission = 0.85 * albedo_sqrt *
                linear_step(0.78, 0.85, hsl.z) *
                vec3(1.00, 0.68, 0.40);
#endif
        } else if (material_mask == 91u) {
#ifdef HARDCODED_EMISSION
            material.emission = 0.85 * albedo_sqrt * hsl.z *
                linear_step(0.4, 0.6, 0.2 * hsl.y + 0.55 * hsl.z);
#endif
        } else if (material_mask == 92u) {
#ifdef HARDCODED_EMISSION
            material.emission = 0.80 * albedo_sqrt *
                linear_step(0.78, 0.85, hsl.z);
#endif
        } else if (material_mask == 93u || material_mask == 94u) {
#ifdef HARDCODED_EMISSION
            material.emission =
                0.60 * albedo_sqrt * (0.1 + 0.9 * cube(hsl.z));
#endif
        } else if (material_mask == 95u || material_mask == 96u) {
#ifdef HARDCODED_EMISSION
            material.emission = 0.70 * albedo_sqrt *
                step(0.73, 0.1 * hsl.y + 0.7 * hsl.z);
#endif
        } else if (material_mask == 97u || material_mask == 98u) {
#ifdef HARDCODED_EMISSION
            material.emission = 0.33 * albedo_sqrt * step(0.35, hsl.y);
#endif
        } else if (material_mask == 99u) {
#ifdef HARDCODED_EMISSION
            material.emission = 0.20 * albedo_sqrt *
                (0.1 + 0.9 * cube(hsl.z));
#endif
        }
    } else if (material_mask < 32u) {
        if (material_mask < 16u) {
            if (material_mask < 8u) {
                if (material_mask < 4u) {
                    if (material_mask < 2u) {
                        if (material_mask == 0u) {
#ifdef HARDCODED_SPECULAR
// Default
                            float smoothness =
                                0.33 * smoothstep(0.2, 0.6, hsl.z);
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
#endif
                        } else {
// Water
                        }
                    } else {
                        if (material_mask == 2u) {
#ifdef HARDCODED_SSS
// Small plants
                            material.sss_amount = 0.5;
                            material.sheen_amount = 1.0;
#endif
                        } else {
#ifdef HARDCODED_SSS
// Tall plants (lower half)
                            material.sss_amount = 0.5;
                            material.sheen_amount = 1.0;
#endif
                        }
                    }
                } else {
                    if (material_mask < 6u) {
                        if (material_mask == 4u) {
#ifdef HARDCODED_SSS
// Tall plants (upper half)
                            material.sss_amount = 0.5;
                            material.sheen_amount = 1.0;
#endif
                        } else {
// Leaves
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                0.5 * smoothstep(0.16, 0.5, hsl.z);
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
                            material.sheen_amount = 0.5;
#endif

#ifdef HARDCODED_SSS
                            material.sss_amount = 1.0;
#endif
                        }
                    } else {
                        if (material_mask == 6u) {
                        } else {
// Sand
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                0.8 * linear_step(0.81, 0.96, hsl.z);
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
#endif
                        }
                    }
                }
            } else {
                if (material_mask < 12u) {
                    if (material_mask < 10u) {
                        if (material_mask == 8u) {
// Ice
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                pow4(linear_step(0.4, 0.8, hsl.z)) * 0.6;
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
                            material.ssr_multiplier = 1.0;
#endif

#ifdef HARDCODED_SSS
// Strong SSS
                            material.sss_amount = 0.75;
#endif
                        } else {
// Red sand, birch planks
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                0.4 * linear_step(0.61, 0.85, hsl.z);
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
#endif
                        }
                    } else {
                        if (material_mask == 10u) {
// Oak, jungle and acacia planks, granite and diorite
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                0.5 * linear_step(0.4, 0.8, hsl.z);
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
#endif
                        } else {
// Obsidian, nether bricks
#ifdef HARDCODED_SPECULAR
                            float smoothness = linear_step(0.02, 0.4, hsl.z);
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
                            material.ssr_multiplier = 1.0;
#endif
                        }
                    }
                } else {
                    if (material_mask < 14u) {
                        if (material_mask == 12u) {
// Metals
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                sqrt(linear_step(0.1, 0.9, hsl.z));
                            material.roughness =
                                max(sqr(1.0 - smoothness), 0.04);
                            material.f0 = material.albedo;
                            material.is_metal = true;
                            material.ssr_multiplier = 1.0;
#endif
                        } else {
// Gems
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                sqrt(linear_step(0.1, 0.9, hsl.z));
                            material.roughness =
                                max(sqr(1.0 - smoothness), 0.04);
                            material.f0 = vec3(0.25);
                            material.ssr_multiplier = 1.0;
#endif
                        }
                    } else {
                        if (material_mask == 14u) {
#ifdef HARDCODED_SSS
// Strong SSS
                            material.sss_amount = 0.6;
#endif
                        } else {
#ifdef HARDCODED_SSS
// Weak SSS
                            material.sss_amount = 0.1;
#endif
                        }
                    }
                }
            }
        } else {
            if (material_mask < 24u) {
                if (material_mask < 20u) {
                    if (material_mask < 18u) {
                        if (material_mask == 16u) {
#ifdef HARDCODED_EMISSION
// Chorus plant
                            material.emission =
                                0.25 * albedo_sqrt * pow4(hsl.z);
#endif
                        } else {
#ifdef HARDCODED_SPECULAR
// End stone
                            float smoothness =
                                0.4 * linear_step(0.61, 0.85, hsl.z);
                            material.roughness = sqr(1.0 - smoothness);
                            material.f0 = vec3(0.02);
                            material.ssr_multiplier = 1.0;
#endif
                        }
                    } else {
                        if (material_mask == 18u) {
// Metals
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                sqrt(linear_step(0.1, 0.9, hsl.z));
                            material.roughness =
                                max(sqr(1.0 - smoothness), 0.04);
                            material.f0 = material.albedo;
                            material.is_metal = true;
                            material.ssr_multiplier = 1.0;
#endif
                        } else {
// Warped stem
#ifdef HARDCODED_EMISSION
                            float emission_amount =
                                mix(1.0,
                                    float(any(lessThan(
                                        vec4(block_pos.yz, 1.0 - block_pos.yz),
                                        vec4(rcp(16.0) - 1e-3)
                                    ))),
                                    step(0.5, abs(normal.x)));
                            float blue = isolate_hue(hsl, 200.0, 60.0);
                            material.emission =
                                albedo_sqrt * hsl.y * blue * emission_amount;
#endif
                        }
                    }
                } else {
                    if (material_mask < 22u) {
                        if (material_mask == 20u) {
// Warped stem
#ifdef HARDCODED_EMISSION
                            float emission_amount =
                                mix(1.0,
                                    float(any(lessThan(
                                        vec4(block_pos.xz, 1.0 - block_pos.xz),
                                        vec4(rcp(16.0) - 1e-3)
                                    ))),
                                    step(0.5, abs(normal.y)));
                            float blue = isolate_hue(hsl, 200.0, 60.0);
                            material.emission =
                                albedo_sqrt * hsl.y * blue * emission_amount;
#endif
                        } else {
// Warped stem
#ifdef HARDCODED_EMISSION
                            float emission_amount =
                                mix(1.0,
                                    float(any(lessThan(
                                        vec4(block_pos.xy, 1.0 - block_pos.xy),
                                        vec4(rcp(16.0) - 1e-3)
                                    ))),
                                    step(0.5, abs(normal.z)));
                            float blue = isolate_hue(hsl, 200.0, 60.0);
                            material.emission =
                                albedo_sqrt * hsl.y * blue * emission_amount;
#endif
                        }
                    } else {
                        if (material_mask == 22u) {
// Warped hyphae
#ifdef HARDCODED_EMISSION
                            float blue = isolate_hue(hsl, 200.0, 60.0);
                            material.emission = albedo_sqrt * hsl.y * blue;
#endif
                        } else {
// Crimson stem
#ifdef HARDCODED_EMISSION
                            float emission_amount =
                                mix(1.0,
                                    float(any(lessThan(
                                        vec4(block_pos.yz, 1.0 - block_pos.yz),
                                        vec4(rcp(16.0) - 1e-3)
                                    ))),
                                    step(0.5, abs(normal.x)));
                            material.emission = albedo_sqrt *
                                linear_step(0.33, 0.5, hsl.z) * emission_amount;
#endif
                        }
                    }
                }
            } else {
                if (material_mask < 28u) {
                    if (material_mask < 26u) {
                        if (material_mask == 24u) {
// Crimson stem
#ifdef HARDCODED_EMISSION
                            float emission_amount =
                                mix(1.0,
                                    float(any(lessThan(
                                        vec4(block_pos.xz, 1.0 - block_pos.xz),
                                        vec4(rcp(16.0) - 1e-3)
                                    ))),
                                    step(0.5, abs(normal.y)));
                            material.emission = albedo_sqrt *
                                linear_step(0.33, 0.5, hsl.z) * emission_amount;
#endif
                        } else {
// Crimson stem
#ifdef HARDCODED_EMISSION
                            float emission_amount =
                                mix(1.0,
                                    float(any(lessThan(
                                        vec4(block_pos.xy, 1.0 - block_pos.xy),
                                        vec4(rcp(16.0) - 1e-3)
                                    ))),
                                    step(0.5, abs(normal.z)));
                            material.emission = albedo_sqrt *
                                linear_step(0.33, 0.5, hsl.z) * emission_amount;
#endif
                        }
                    } else {
                        if (material_mask == 26u) {
// Crimson hyphae
#ifdef HARDCODED_EMISSION
                            material.emission =
                                albedo_sqrt * linear_step(0.33, 0.5, hsl.z);
#endif
                        } else {
// Copper
#ifdef HARDCODED_SPECULAR
                            vec3 hsl = rgb_to_hsl(albedo_srgb);

                            material.roughness = 0.5;
                            material.f0 = vec3(0.01);
                            material.ssr_multiplier = 1.0;

// Check oxidized parts (blue-green hues)
                            float is_oxidized = step(
                                0.25,
                                max(
                                    isolate_hue(hsl, 120.0, 90.0),
                                    isolate_hue(hsl, 180.0, 60.0)
                                )
                            );
                            if (is_oxidized > 0.5) {
                                material.roughness = 0.7;
                                material.f0 = vec3(0.015);
                                material.ssr_multiplier = 1.0;
                            }
#endif
                        }
                    }
                } else {
                    if (material_mask < 30) {
                        if (material_mask == 28u) {
// Copper
#ifdef HARDCODED_SPECULAR
                            vec3 hsl = rgb_to_hsl(albedo_srgb);

                            material.roughness = 0.5;
                            material.f0 = vec3(0.01);
                            material.ssr_multiplier = 1.0;

// Check oxidized parts (blue-green hues)
                            float is_oxidized = step(
                                0.25,
                                max(
                                    isolate_hue(hsl, 120.0, 90.0),
                                    isolate_hue(hsl, 180.0, 60.0)
                                )
                            );
                            if (is_oxidized > 0.5) {
                                material.roughness = 0.7;
                                material.f0 = vec3(0.015);
                                material.ssr_multiplier = 1.0;
                            }
#endif
                        } else {
// Wood
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                0.25 * linear_step(0.4, 0.8, hsl.z);
                            material.roughness =
                                max(sqr(1.0 - smoothness), 0.4);
                            material.f0 = vec3(0.03);
#endif
                        }
                    } else {
                        if (material_mask == 30u) {
#ifdef HARDCODED_SPECULAR
                            float smoothness =
                                0.25 * linear_step(0.4, 0.8, hsl.z);
                            material.roughness =
                                max(sqr(1.0 - smoothness), 0.4);
                            material.f0 = vec3(0.03);
#endif
                        } else {
                        }
                    }
                }
            }
        }
    } else if (material_mask < 64u) {
        if (material_mask < 48u) {
            if (material_mask < 40u) {
                if (material_mask < 36u) {
                    if (material_mask < 34u) {
                        if (material_mask == 32u) {
#ifdef HARDCODED_EMISSION
// Strong white light
                            material.emission =
                                1.00 * albedo_sqrt * (0.1 + 0.9 * cube(hsl.z));
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Medium white light
                            material.emission = 0.66 * albedo_sqrt *
                                linear_step(0.75, 0.9, hsl.z);
#endif
                        }
                    } else {
                        if (material_mask == 34u) {
#ifdef HARDCODED_EMISSION
// Weak white light
                            material.emission =
                                0.2 * albedo_sqrt * (0.1 + 0.9 * pow4(hsl.z));
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Strong golden light
                            material.emission = 0.85 * albedo_sqrt * hsl.z *
                                linear_step(0.4,
                                            0.6,
                                            0.2 * hsl.y + 0.55 * hsl.z);
#endif
                        }
                    }
                } else {
                    if (material_mask < 38u) {
                        if (material_mask == 36u) {
#ifdef HARDCODED_EMISSION
// Orange-amber torch light, matching the lantern
                            material.emission = 0.85 * albedo_sqrt *
                                linear_step(0.78, 0.85, hsl.z) *
                                vec3(1.00, 0.68, 0.40);
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Weak golden light
                            float blue = isolate_hue(hsl, 200.0, 30.0);
                            material.emission = 0.8 * albedo_sqrt *
                                linear_step(0.47,
                                            0.50,
                                            0.2 * hsl.y + 0.5 * hsl.z +
                                                0.1 * blue);
#endif
                        }
                    } else {
                        if (material_mask == 38u) {
#ifdef HARDCODED_EMISSION
// Redstone components
                            vec3 ap1 = material.albedo * rec2020_to_ap1_unlit;
                            float l = 0.5 * (min_of(ap1) + max_of(ap1));
                            float redness = ap1.r * rcp(ap1.g + ap1.b);
                            material.emission = 0.33 * material.albedo *
                                step(0.45, redness * l);
#endif
                        } else {
#ifdef HARDCODED_EMISSION
                            float lava_luma = clamp(hsl.z, 0.0, 1.0);
                            float lava_pattern = 0.55 + 1.05 * lava_luma;
                            float lava_hot =
                                smoothstep(0.68, 0.95, lava_luma);
                            material.emission =
                                0.22 * lava_pattern *
                                    vec3(1.00, 0.60, 0.28) +
                                0.08 * lava_hot * vec3(1.00, 0.78, 0.46);
#endif
                        }
                    }
                }
            } else {
                if (material_mask < 44u) {
                    if (material_mask < 42u) {
                        if (material_mask == 40u) {
#ifdef HARDCODED_EMISSION
                            float fire_mask =
                                linear_step(0.58, 0.82, hsl.z);
                            material.emission =
                                0.18 * fire_mask * vec3(1.00, 0.68, 0.40);
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Brewing stand
                            material.emission = 0.85 * albedo_sqrt *
                                linear_step(0.77, 0.85, hsl.z);
#endif
                        }
                    } else {
                        if (material_mask == 42u) {
#ifdef HARDCODED_EMISSION
// Jack o' Lantern
                            material.emission =
                                0.80 * albedo_sqrt * step(0.73, 0.8 * hsl.z);
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Soul lights
                            float blue = isolate_hue(hsl, 200.0, 30.0);
                            material.emission = 0.66 * albedo_sqrt *
                                linear_step(0.8, 1.0, blue + hsl.z);
#endif
                        }
                    }
                } else {
                    if (material_mask < 46u) {
                        if (material_mask == 44u) {
#ifdef HARDCODED_EMISSION
// Beacon
                            material.emission = step(0.2, hsl.z) * albedo_sqrt *
                                step(max_of(abs(block_pos - 0.5)), 0.4);
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// End portal frame
                            material.emission = 0.33 * material.albedo *
                                isolate_hue(hsl, 120.0, 50.0);
#endif
                        }
                    } else {
                        if (material_mask == 46u) {
#ifdef HARDCODED_EMISSION
// Sculk
                            material.emission = 0.2 * material.albedo *
                                isolate_hue(hsl, 200.0, 40.0) *
                                smoothstep(0.5, 0.7, hsl.z) *
                                (1.0 -
                                 linear_step(
                                     0.0,
                                     20.0,
                                     distance(world_pos, cameraPosition)
                                 ));
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Pink glow
                            material.emission =
                                vec3(0.75) * isolate_hue(hsl, 310.0, 50.0);
#endif
                        }
                    }
                }
            }
        } else {
            if (material_mask < 56u) {
                if (material_mask < 52u) {
                    if (material_mask < 50u) {
                        if (material_mask == 48u) {
                            material.emission = 0.5 * albedo_sqrt *
                                linear_step(0.5, 0.6, hsl.z);
                        } else {
#ifdef HARDCODED_EMISSION
// Nether mushrooms
                            material.emission = 0.80 * albedo_sqrt *
                                step(0.73, 0.1 * hsl.y + 0.7 * hsl.z);
#endif
                        }
                    } else {
                        if (material_mask == 50u) {
#ifdef HARDCODED_EMISSION
// Candles
                            material.emission =
                                vec3(0.2) * pow4(clamp01(block_pos.y * 2.0));
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Ochre froglight
                            material.emission =
                                0.40 * albedo_sqrt * (0.1 + 0.9 * cube(hsl.z));
#endif
                        }
                    }
                } else {
                    if (material_mask < 54u) {
                        if (material_mask == 52u) {
#ifdef HARDCODED_EMISSION
// Verdant froglight
                            material.emission =
                                0.40 * albedo_sqrt * (0.1 + 0.9 * cube(hsl.z));
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Pearlescent froglight
                            material.emission =
                                0.40 * albedo_sqrt * (0.1 + 0.9 * cube(hsl.z));
#endif
                        }
                    } else {
                        if (material_mask == 54u) {

                        } else {
#ifdef HARDCODED_EMISSION
// Amethyst cluster
                            material.emission =
                                vec3(0.20) * (0.1 + 0.9 * hsl.z);
#endif
                        }
                    }
                }
            } else {
                if (material_mask < 60u) {
                    if (material_mask < 58u) {
                        if (material_mask == 56u) {
#ifdef HARDCODED_EMISSION
// Calibrated sculk sensor
                            material.emission = 0.2 * material.albedo *
                                isolate_hue(hsl, 200.0, 40.0) *
                                smoothstep(0.5, 0.7, hsl.z) *
                                (1.0 -
                                 linear_step(
                                     0.0,
                                     20.0,
                                     distance(world_pos, cameraPosition)
                                 ));
                            material.emission += vec3(0.20) *
                                (0.1 + 0.9 * hsl.z) *
                                step(0.5,
                                     isolate_hue(hsl, 270.0, 50.0) +
                                         0.55 * hsl.z);
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Active sculk sensor
                            material.emission =
                                vec3(0.20) * (0.1 + 0.9 * hsl.z);
#endif
                        }
                    } else {
                        if (material_mask == 58u) {
#ifdef HARDCODED_EMISSION
// Redstone block
                            material.emission = 0.33 * albedo_sqrt;
#endif
                        } else {
// Open eyeblossom

#ifdef HARDCODED_SSS
                            material.sss_amount = 0.5;
                            material.sheen_amount = 1.0;
#endif

#ifdef HARDCODED_EMISSION
// Redstone block
                            material.emission =
                                0.9 * albedo_sqrt * step(0.5, hsl.y);
#endif
                        }
                    }
                } else {
                    if (material_mask < 62u) {
                        if (material_mask == 60u) {
#ifdef HARDCODED_EMISSION
// Copper torch and lanterns
                            material.emission = 0.05 * albedo_sqrt;
#endif
                        } else {
#ifdef HARDCODED_EMISSION
// Medium golden light
                            float orange_yellow =
                                max(isolate_hue(hsl, 30.0, 15.0),
                                    max(isolate_hue(hsl, 45.0, 15.0),
                                        isolate_hue(hsl, 60.0, 15.0)));

                            if (orange_yellow > 0.5 && hsl.z > 0.65) {
                                material.emission = 0.85 * albedo_sqrt *
                                    linear_step(0.3, 0.7, hsl.z) *
                                    orange_yellow;
                            } else {
                                material.emission = vec3(0.0);
                            }
#endif
                        }
                    } else {
                        if (material_mask == 62u) {
// Nether portal
                            material.emission = vec3(1.0);
                        } else {
// End portal
                            material.emission = vec3(1.0);
                        }
                    }
                }
            }
        }
    }

    if ((64u <= material_mask && material_mask < 80u) || material_mask == 81u) {
// Stained glass, plain glass, honey and slime
#ifdef HARDCODED_SPECULAR
        material.f0 = vec3(0.04);
        material.roughness = 0.1;
        material.ssr_multiplier = 1.0;
#endif

#ifdef HARDCODED_SSS
        material.sss_amount = 0.5;
#endif
    }

    return material;
}

#endif
