#if !defined INCLUDE_LIGHTING_SPECULAR_LIGHTING
#define INCLUDE_LIGHTING_SPECULAR_LIGHTING

#include "/include/lighting/bsdf.glsl"
#include "/include/misc/lod_mod_support.glsl"
#include "/include/misc/raytracer.glsl"
#include "/include/sky/projection.glsl"
#include "/include/surface/material.glsl"
#include "/include/utility/bicubic.glsl"
#include "/include/utility/dithering.glsl"
#include "/include/utility/random.glsl"
#include "/include/utility/sampling.glsl"
#include "/include/utility/space_conversion.glsl"

#if defined WORLD_OVERWORLD
#include "/include/fog/overworld/analytic.glsl"
#endif

// Specular Highlight

// GGX spherical area light approximation from Horizon: Zero Dawn
float get_NoH_squared(float NoL, float NoV, float LoV, float light_radius) {
    float radius_cos = cos(light_radius);
    float radius_tan = tan(light_radius);

    float RoL = 2.0 * NoL * NoV - LoV;
    if (RoL >= radius_cos) {
        return 1.0;
    }

    float r_over_length_t =
        radius_cos * radius_tan * inversesqrt(1.0 - RoL * RoL);
    float not_r = r_over_length_t * (NoV - RoL * NoL);
    float vot_r = r_over_length_t * (2.0 * NoV * NoV - 1.0 - RoL * LoV);

    float triple = sqrt(
        clamp01(1.0 - NoL * NoL - NoV * NoV - LoV * LoV + 2.0 * NoL * NoV * LoV)
    );

    float NoB_r = r_over_length_t * triple,
          VoB_r = r_over_length_t * (2.0 * triple * NoV);
    float NoL_vt_r = NoL * radius_cos + NoV + not_r,
          LoV_vt_r = LoV * radius_cos + 1.0 + vot_r;
    float p = NoB_r * LoV_vt_r, q = NoL_vt_r * LoV_vt_r, s = VoB_r * NoL_vt_r;
    float x_num = q * (-0.5 * p + 0.25 * VoB_r * NoL_vt_r);
    float x_denom = p * p + s * ((s - 2.0 * p)) +
        NoL_vt_r *
            ((NoL * radius_cos + NoV) * LoV_vt_r * LoV_vt_r +
             q * (-0.5 * (LoV_vt_r + LoV * radius_cos) - 0.5));
    float two_x_1 = 2.0 * x_num / (x_denom * x_denom + x_num * x_num);
    float sin_theta = two_x_1 * x_denom;
    float cos_theta = 1.0 - two_x_1 * x_num;
    not_r =
        cos_theta * not_r + sin_theta * NoB_r;
    vot_r =
        cos_theta * vot_r + sin_theta * VoB_r;

    float new_NoL = NoL * radius_cos + not_r;
    float new_LoV = LoV * radius_cos + vot_r;
    float NoH = NoV + new_NoL;
    float HoH = 2.0 * new_LoV + 2.0;

    return clamp01(NoH * NoH / HoH);
}

vec3 get_specular_highlight(
    Material material,
    float NoL,
    float NoV,
    float NoH,
    float LoV,
    float LoH
) {
    const float specular_max_value =
        4.0;

#if defined WORLD_OVERWORLD
    const float sun_angular_radius = SUN_ANGULAR_RADIUS * degree;
    const float moon_angular_radius = MOON_ANGULAR_RADIUS * degree;
    float light_radius =
        (sunAngle < 0.5) ? sun_angular_radius : moon_angular_radius;

    if (sunAngle > 0.5 && moonPhase == 4) {
        return vec3(0.0);
    }
#else
    const float light_radius = SUN_ANGULAR_RADIUS * degree;
#endif

    vec3 fresnel;
    if (material.is_hardcoded_metal) {
        fresnel = fresnel_lazanyi_2019(LoH, material.f0, material.f82);
    } else if (material.is_metal) {
        fresnel = fresnel_schlick(LoH, material.albedo);
    } else {
        fresnel = fresnel_dielectric(LoH, material.f0.x);
    }

    if (NoL <= eps) {
        return vec3(0.0);
    }
    if (all(lessThan(fresnel, vec3(1e-2)))) {
        return vec3(0.0);
    }

    vec3 albedo_tint =
        mix(vec3(1.0), material.albedo, float(material.is_hardcoded_metal));

    float NoH_squared = get_NoH_squared(NoL, NoV, LoV, light_radius);
    float alpha_squared = material.roughness * material.roughness;

    float d = distribution_ggx(NoH_squared, alpha_squared);
    float v = v2_smith_ggx(max(NoL, 1e-2), max(NoV, 1e-2), alpha_squared);

    return min((NoL * d * v) * fresnel * albedo_tint, vec3(specular_max_value));
}

// Specular Reflections

vec3 sample_ggx_vndf(vec3 viewer_dir, vec2 alpha, vec2 hash) {

// GGX VNDF sampling (Heitz 2018).

    viewer_dir = normalize(vec3(alpha * viewer_dir.xy, viewer_dir.z));

    const float tau = 6.2831853;
    float phi = tau * hash.x;
    float cos_theta = fma(1.0 - hash.y, 1.0 + viewer_dir.z, -viewer_dir.z);
    float sin_theta = sqrt(clamp(1.0 - cos_theta * cos_theta, 0.0, 1.0));
    vec3 reflected = vec3(vec2(cos(phi), sin(phi)) * sin_theta, cos_theta);

    vec3 halfway = reflected + viewer_dir;

    return normalize(vec3(alpha * halfway.xy, halfway.z));
}

vec3 get_sky_reflection(vec3 ray_dir, float skylight, vec3 hit_pos) {
#if defined WORLD_OVERWORLD
    bool hit_sky = clamp01(hit_pos.xy) == hit_pos.xy && hit_pos.z >= 1.0;
    float skylight_falloff =
        hit_sky ? 1.0 : pow12(linear_step(0.0, 0.75, skylight));
    return bicubic_filter(colortex4, project_sky(ray_dir)).rgb *
        skylight_falloff;
#else
    return texture(colortex4, project_sky(ray_dir)).rgb;
#endif
}

#ifdef VOXEL_REFLECTIONS_ACTIVE
#endif

const float WATER_REFLECTION_GAIN = 1.35;

const float VOXEL_REFLECTION_OVERLAY_GAIN = 1.0;

vec3 trace_screen_space_reflection(
    vec3 screen_pos,
    vec3 view_pos,
    vec3 world_pos,
    vec3 ray_dir,
    float dither,
    float skylight,
    uint intersection_step_count,
    uint refinement_step_count,
    int mip_level
) {
    vec3 view_dir = mat3(gbufferModelView) * ray_dir;

#ifdef ENVIRONMENT_REFLECTIONS
    vec3 hit_pos;
    bool hit = raymarch_depth_buffer(
        screen_pos,
        view_pos,
        view_dir,
        dither,
        intersection_step_count,
        refinement_step_count,
        hit_pos
    );
#else
    const bool hit = false;
    const vec3 hit_pos = vec3(0.0);
#endif

#ifdef SKY_REFLECTIONS
    vec3 sky_reflection = get_sky_reflection(ray_dir, skylight, hit_pos);
#else
    const vec3 sky_reflection = vec3(0.0);
#endif

    if (hit) {
        float border_attenuation_factor =
            mix(0.01, eps, pow4(clamp01(1.0 - gbufferModelViewInverse[2].y)));
        float border_attenuation = (hit_pos.x * hit_pos.y - hit_pos.x) *
            (hit_pos.x * hit_pos.y - hit_pos.y);
        border_attenuation = dampen(
            linear_step(0.0, border_attenuation_factor, border_attenuation)
        );

        vec3 hit_pos_view = screen_to_view_space(
            SSRT_PROJECTION_MATRIX_INVERSE,
            hit_pos,
            false
        );
        vec3 hit_pos_scene = view_to_scene_space(hit_pos_view);

        vec2 hit_uv_prev =
            reproject_scene_space(hit_pos_scene, false, false).xy;
        if (clamp01(hit_uv_prev) != hit_uv_prev) {
            return sky_reflection;
        }

        vec3 reflection = textureLod(colortex5, hit_uv_prev, mip_level).rgb;

        vec3 fog_scattering_previous = texture(colortex7, hit_uv_prev).rgb;

#if defined WORLD_OVERWORLD
#ifdef VL
        float fog_shadow = hit ? 1.0 - sqr(max0(dot(light_dir, ray_dir))) : 1.0;
#else
        const float fog_shadow = 1.0;
#endif

        mat2x3 analytic_fog = air_fog_analytic(
            world_pos,
            hit_pos_scene + cameraPosition,
            false,
            eye_skylight,
            fog_shadow
        );

        reflection = max0(reflection - fog_scattering_previous);
        reflection = reflection * analytic_fog[1] + analytic_fog[0];
#endif

        return mix(sky_reflection, reflection, border_attenuation);
    } else {
        return sky_reflection;
    }
}

vec3 trace_specular_ray(
    vec3 screen_pos,
    vec3 view_pos,
    vec3 world_pos,
    vec3 surface_normal,
    vec3 ray_dir,
    float dither,
    float skylight,
    uint intersection_step_count,
    uint refinement_step_count,
    int mip_level,
    bool use_voxel
) {
#ifdef VOXEL_REFLECTIONS_ACTIVE
    if (!use_voxel) {
        return trace_screen_space_reflection(
            screen_pos,
            view_pos,
            world_pos,
            ray_dir,
            dither,
            skylight,
            intersection_step_count,
            refinement_step_count,
            mip_level
        );
    }

    float receiver_distance = length(view_pos);

    vec3 ssr_color = trace_screen_space_reflection(
        screen_pos,
        view_pos,
        world_pos,
        ray_dir,
        dither,
        skylight,
        intersection_step_count,
        refinement_step_count,
        mip_level
    );

    if (receiver_distance < VOXEL_REFLECTION_BLEND_END) {
        vec3 voxel_radiance = vec3(0.0);
        vec3 hit_world;
        bool emitter_hit = false;
        bool voxel_hit = trace_voxel_reflection(
            world_pos,
            surface_normal,
            ray_dir,
            voxel_radiance,
            hit_world,
            emitter_hit,
            VOXEL_REFLECTION_STEPS
        );

        float voxel_weight = 1.0 - smoothstep(
            VOXEL_REFLECTION_RADIUS,
            VOXEL_REFLECTION_BLEND_END,
            receiver_distance
        );

        if (voxel_hit) {
            if (emitter_hit) {
                return mix(ssr_color, voxel_radiance, voxel_weight);
            }
            return ssr_color +
                voxel_radiance * (voxel_weight * VOXEL_REFLECTION_OVERLAY_GAIN);
        }
    }

    return ssr_color;
#else
    return trace_screen_space_reflection(
        screen_pos,
        view_pos,
        world_pos,
        ray_dir,
        dither,
        skylight,
        intersection_step_count,
        refinement_step_count,
        mip_level
    );
#endif
}

vec3 get_specular_reflections(
    Material material,
    mat3 tbn_matrix,
    vec3 screen_pos,
    vec3 view_pos,
    vec3 world_pos,
    vec3 normal,
    vec3 flat_normal,
    vec3 world_dir,
    vec3 tangent_dir,
    float skylight,
    bool is_water,
    bool use_voxel
) {
    vec3 albedo_tint =
        material.is_hardcoded_metal ? material.albedo : vec3(1.0);

    float alpha_squared = material.roughness * material.roughness;
    float dither =
        r1(frameCounter,
           texelFetch(noisetex, ivec2(gl_FragCoord.xy) & 511, 0).b);

#ifdef LOD_MOD_ACTIVE
    screen_pos = view_to_screen_space(SSRT_PROJECTION_MATRIX, view_pos, true);
#endif

#if defined SSR_ROUGHNESS_SUPPORT && defined SPECULAR_MAPPING
    if (!is_water) {
        float mip_level =
            min(8.0 * (1.0 - pow8(1.0 - material.roughness)), 5.0);

        vec3 reflection = vec3(0.0);

        for (int i = 0; i < SSR_RAY_COUNT; ++i) {
            vec2 hash;
            hash.x = interleaved_gradient_noise(
                gl_FragCoord.xy,
                frameCounter * SSR_RAY_COUNT + i
            );
            hash.y = interleaved_gradient_noise(
                gl_FragCoord.xy + vec2(97.0, 23.0),
                frameCounter * SSR_RAY_COUNT + i
            );

            vec3 microfacet_normal = tbn_matrix *
                sample_ggx_vndf(-tangent_dir, vec2(material.roughness), hash);
            vec3 ray_dir = reflect(world_dir, microfacet_normal);

            float NoL = dot(normal, ray_dir);
            if (NoL < eps) {
                continue;
            }

            vec3 radiance = trace_specular_ray(
                screen_pos,
                view_pos,
                world_pos,
                normal,
                ray_dir,
                dither,
                skylight,
                SSR_INTERSECTION_STEPS_ROUGH,
                SSR_REFINEMENT_STEPS,
                int(mip_level),
                use_voxel
            );

            float NoV = max(1e-2, dot(flat_normal, -world_dir));
            float MoV = max(1e-2, dot(microfacet_normal, -world_dir));

            vec3 fresnel;
            if (material.is_hardcoded_metal) {
                fresnel = fresnel_lazanyi_2019(NoV, material.f0, material.f82);
            } else if (material.is_metal) {
                fresnel = fresnel_schlick(NoV, material.albedo);
            } else {
                fresnel = fresnel_dielectric(NoV, material.f0.x);
            }

            float v1 = v1_smith_ggx(NoV, alpha_squared);
            float v2 = v2_smith_ggx(NoL, NoV, alpha_squared);

            reflection += radiance * fresnel * (2.0 * NoL * v2 / v1);
        }

        reflection *= albedo_tint * rcp(float(SSR_RAY_COUNT));
        if (any(isnan(reflection))) {
            reflection = vec3(0.0);
        }
        return reflection * material.ssr_multiplier;
    }
#else
    if (material.roughness > 0.05) {
        material.f0 *= 1.0 - sqr(material.roughness);
        material.ssr_multiplier = sqr(1.0 - material.roughness);
    }
#endif

// Mirror-like reflections

    vec3 ray_dir = reflect(world_dir, normal);

    float NoL = dot(normal, ray_dir);
    float NoV = clamp01(dot(normal, -world_dir));

    if (NoL < eps) {
        return vec3(0.0);
    }

    vec3 fresnel;
    if (material.is_hardcoded_metal) {
        fresnel = fresnel_lazanyi_2019(NoV, material.f0, material.f82);
    } else if (material.is_metal) {
        fresnel = fresnel_schlick(NoV, material.albedo);
    } else {
        fresnel = fresnel_dielectric(NoV, material.f0.x);
    }

    float v1 = v1_smith_ggx(NoV, alpha_squared);
    float v2 = v2_smith_ggx(NoL, NoV, alpha_squared);

    vec3 reflection = trace_specular_ray(
        screen_pos,
        view_pos,
        world_pos,
        normal,
        ray_dir,
        dither,
        skylight,
        SSR_INTERSECTION_STEPS_SMOOTH,
        SSR_REFINEMENT_STEPS,
        0,
        use_voxel
    );
    reflection *= albedo_tint * fresnel;

    if (any(isnan(reflection))) {
        reflection = vec3(0.0);
    }

    return reflection * material.ssr_multiplier *
        (is_water ? WATER_REFLECTION_GAIN : 1.0);
}

#endif
