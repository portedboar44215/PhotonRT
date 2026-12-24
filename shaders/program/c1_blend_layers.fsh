// Combine solid/translucent layers, fog, clouds, LoD water and rainbow.

#include "/include/global.glsl"

layout(location = 0) out vec3 fragment_color;

layout(location = 1) out float bloomy_fog;
#if defined VOXEL_GI_ACTIVE && defined VOXEL_GI_TEMPORAL_ACTIVE
layout(location = 2) out vec4 gi_history_out;
layout(location = 3) out vec4 gi_position_out;
layout(location = 4) out vec4 gi_normal_out;
layout(location = 5) out vec4 gi_temporal_out;
/* RENDERTARGETS: 0,3,18,19,21,27 */
#elif defined VOXEL_GI_ACTIVE
layout(location = 2) out vec4 gi_temporal_out;
/* RENDERTARGETS: 0,3,27 */
#else
/* RENDERTARGETS: 0,3 */
#endif

in vec2 uv;

flat in vec3 ambient_color;
flat in vec3 light_color;

#ifdef WORLD_OVERWORLD
#include "/include/fog/overworld/parameters.glsl"
flat in OverworldFogParameters fog_params;
#endif

// Uniforms

uniform sampler2D noisetex;

uniform sampler2D colortex0;
uniform sampler2D colortex3;
uniform sampler2D colortex4;
uniform sampler2D colortex5;
uniform sampler2D colortex6;
uniform sampler2D colortex7;
uniform sampler2D colortex11;
uniform sampler2D colortex12;
uniform sampler2D colortex13;

#ifdef SHADOW
#ifdef AIR_FOG_COLORED_LIGHT_SHAFTS
uniform sampler2D shadowcolor0;
uniform sampler2D shadowtex0;
#endif
uniform sampler2D shadowtex1;
#endif

#ifdef DISTANT_HORIZONS
uniform sampler2D colortex1;
#endif

#ifdef VOXEL_GI_ACTIVE
uniform sampler2D colortex20;
uniform sampler2D colortex22;
#if !defined DISTANT_HORIZONS
uniform sampler2D colortex1;
#endif
#endif

#if defined VOXEL_GI_TEMPORAL_ACTIVE
uniform sampler2D colortex18;
uniform sampler2D colortex19;
uniform sampler2D colortex21;
#endif

#ifdef VOXY
uniform sampler2D colortex16;
#endif

uniform sampler2D depthtex0;
uniform sampler2D depthtex1;

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;

uniform mat4 gbufferPreviousModelView;
uniform mat4 gbufferPreviousProjection;

uniform mat4 shadowModelView;
uniform mat4 shadowProjection;

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

uniform float near;
uniform float far;

uniform float frameTimeCounter;
uniform float frameTime;
uniform float sunAngle;
uniform float rainStrength;
uniform float wetness;

uniform int worldTime;
uniform int moonPhase;
uniform int frameCounter;

uniform int isEyeInWater;
uniform float eyeAltitude;
uniform float blindness;
uniform float nightVision;
uniform float darknessFactor;

uniform vec3 light_dir;
uniform vec3 sun_dir;
uniform vec3 moon_dir;

uniform vec2 view_res;
uniform vec2 view_pixel_size;
uniform vec2 taa_offset;

uniform float eye_skylight;

uniform float biome_cave;
uniform float biome_may_rain;
uniform float biome_may_snow;

uniform float time_sunrise;
uniform float time_noon;
uniform float time_sunset;
uniform float time_midnight;

// Includes

#define SSRT_LOD
#define TEMPORAL_REPROJECTION

#include "/include/fog/simple_fog.glsl"
#include "/include/misc/lightning_flash.glsl"
#include "/include/misc/lod_mod_support.glsl"
#include "/include/misc/material_masks.glsl"
#include "/include/utility/color.glsl"
#include "/include/utility/encoding.glsl"
#include "/include/utility/fast_math.glsl"
#include "/include/utility/random.glsl"
#include "/include/utility/sampling.glsl"
#include "/include/utility/space_conversion.glsl"

#ifdef VOXEL_GI_ACTIVE
#if defined VOXEL_GI_TEMPORAL_ACTIVE
#include "/include/lighting/voxel_gi_temporal.glsl"
#endif
#endif

#ifdef WORLD_OVERWORLD
#include "/include/fog/overworld/analytic.glsl"
#include "/include/sky/clouds/sampling.glsl"

#ifdef LOD_MOD_ACTIVE
uniform sampler2D colortex8;
uniform mat4 shadowModelViewInverse;

#include "/include/lighting/cloud_shadows.glsl"
#endif
#endif

#ifdef LOD_MOD_ACTIVE
#include "/include/misc/distant_water.glsl"
#endif

vec3 blend_layers_with_fog(
    vec3 background_color,
    vec4 translucent_color,
    vec3 front_position_world,
    vec3 back_position_world,
    bool is_translucent,
    bool is_sky,
    bool front_is_hand,
    bool back_is_hand
) {
    if (back_is_hand) {
        return background_color * (1.0 - translucent_color.a) + translucent_color.rgb;
    }

// Apply analytic fog behind translucents

#if defined WORLD_OVERWORLD
    if (is_translucent) {
        mat2x3 analytic_fog = air_fog_analytic(
            front_position_world,
            back_position_world,
            is_sky,
            eye_skylight,
            1.0
        );

        background_color = background_color * analytic_fog[1] + analytic_fog[0];
    }
#endif

    return background_color * (1.0 - translucent_color.a) +
        translucent_color.rgb;
}

vec4 smooth_filter(sampler2D sampler, vec2 coord) {
    vec2 res = vec2(textureSize(sampler, 0));

    coord = coord * res + 0.5;

    vec2 i, f = modf(coord, i);
    f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    coord = i + f;

    coord = (coord - 0.5) / res;
    return texture(sampler, coord);
}

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);

    bloomy_fog = 0.0;
#if defined VOXEL_GI_ACTIVE
#ifdef VOXEL_GI_TEMPORAL_ACTIVE
    gi_history_out = vec4(0.0);
    gi_position_out = vec4(0.0);
    gi_normal_out = vec4(0.0);
#endif
    gi_temporal_out = vec4(0.0);
#endif

// Sample textures

    float front_depth = texelFetch(depthtex0, texel, 0).x;
    float back_depth = texelFetch(depthtex1, texel, 0).x;

    vec4 refraction_data = texelFetch(colortex3, texel, 0);
    vec4 translucent_color = texelFetch(colortex13, texel, 0);

#if defined VL || defined LPV_VL
    vec3 fog_transmittance = smooth_filter(colortex6, uv).rgb;
    vec3 fog_scattering = smooth_filter(colortex7, uv).rgb;
#endif

// LoD mod support

#ifdef LOD_MOD_ACTIVE
    float front_depth_lod = texelFetch(lod_depth_tex, texel, 0).x;
    float back_depth_lod = texelFetch(lod_depth_tex_solid, texel, 0).x;

// Fix Voxy translucents appearing in front of entities.
#ifdef VOXY
    float z_vanilla =
        screen_to_view_space_depth(gbufferProjectionInverse, back_depth);
    float z_lod = screen_to_view_space_depth(
        lod_projection_matrix_inverse,
        front_depth_lod
    );
    if (front_depth_lod < 1.0 && z_vanilla < z_lod && front_depth == back_depth) {
        translucent_color = vec4(0.0);
    }
#endif

    bool front_is_lod_terrain = is_lod_terrain(front_depth, front_depth_lod);
    bool back_is_lod_terrain = is_lod_terrain(back_depth, back_depth_lod);

    bool is_translucent_lod = front_depth_lod != back_depth_lod;
#else
#define front_depth_lod front_depth
#define back_depth_lod back_depth
#define front_is_lod_terrain false
#define back_is_lod_terrain false
#define is_translucent_lod false
#endif

    bool is_translucent = front_depth != back_depth;
    bool is_sky = back_depth == 1.0 && back_depth_lod == 1.0;

// Space conversions

    bool front_is_hand;
    bool back_is_hand;
    fix_hand_depth(front_depth, front_is_hand);
    fix_hand_depth(back_depth, back_is_hand);

    vec3 front_position_screen =
        vec3(uv, front_is_lod_terrain ? front_depth_lod : front_depth);
    vec3 front_position_view =
        screen_to_view_space(front_position_screen, true, front_is_lod_terrain);
    vec3 front_position_scene = view_to_scene_space(front_position_view);
    vec3 front_position_world = front_position_scene + cameraPosition;

    vec3 back_position_screen =
        vec3(uv, back_is_lod_terrain ? back_depth_lod : back_depth);
    vec3 back_position_view =
        screen_to_view_space(back_position_screen, true, back_is_lod_terrain);
    vec3 back_position_world =
        view_to_scene_space(back_position_view) + cameraPosition;

    vec3 direction_world;
    float view_distance;
    length_normalize(
        front_position_scene - gbufferModelViewInverse[3].xyz,
        direction_world,
        view_distance
    );

// Refraction

    vec2 refracted_uv = uv;
    float layer_dist = abs(view_distance - length(back_position_view));
    float emitter_protect = 0.0;

#if REFRACTION != REFRACTION_OFF
    if (is_translucent && refraction_data != vec4(0.0)) {
        vec2 normal_tangent = vec2(
            unsplit_2x8(refraction_data.xy) * 2.0 - 1.0,
            unsplit_2x8(refraction_data.zw) * 2.0 - 1.0
        );

        vec2 refraction_offset =
            normal_tangent.xy * rcp(max(view_distance, 1.0)) *
            min(layer_dist, 8.0) * (0.1 * REFRACTION_INTENSITY);

        float refraction_offset_length = length(refraction_offset);
        const float max_refraction_offset = 0.004;
        if (refraction_offset_length > max_refraction_offset) {
            refraction_offset *= max_refraction_offset / refraction_offset_length;
        }

        refracted_uv = uv + refraction_offset;

        if (refraction_offset_length > 1e-5) {
            vec3 background_unrefracted =
                texture(colortex0, uv * taau_render_scale).rgb;
            float background_luminance =
                dot(background_unrefracted, luminance_weights_rec2020);
            emitter_protect = smoothstep(0.15, 0.6, background_luminance);
            refracted_uv = mix(refracted_uv, uv, emitter_protect);

            float depth_refracted = texture(depthtex1, refracted_uv).x;
            refracted_uv =
                mix(refracted_uv, uv, float(depth_refracted < front_depth));
        }
    }
#endif

    fragment_color = texture(colortex0, refracted_uv * taau_render_scale).rgb;
#if REFRACTION != REFRACTION_OFF
    if (length(refracted_uv - uv) > 1e-5 && emitter_protect < 0.75) {
        vec2 refr_texel = view_pixel_size * 1.25;
        vec3 refracted_blur =
            2.0 * fragment_color +
            texture(
                colortex0,
                (refracted_uv + vec2(refr_texel.x, 0.0)) * taau_render_scale
            ).rgb +
            texture(
                colortex0,
                (refracted_uv - vec2(refr_texel.x, 0.0)) * taau_render_scale
            ).rgb +
            texture(
                colortex0,
                (refracted_uv + vec2(0.0, refr_texel.y)) * taau_render_scale
            ).rgb +
            texture(
                colortex0,
                (refracted_uv - vec2(0.0, refr_texel.y)) * taau_render_scale
            ).rgb;
        fragment_color = refracted_blur * (1.0 / 6.0);
    }
#endif

    vec3 water_view_transmittance = vec3(1.0);
    vec3 water_gi_transmittance = vec3(1.0);
    if (is_translucent && isEyeInWater != 1 && refraction_data.a > 0.5 &&
        !is_sky && !back_is_hand && !front_is_hand &&
        !back_is_lod_terrain) {
        float water_view_path = min(layer_dist, 32.0);
        water_view_transmittance = exp(
            -(water_absorption_coeff + vec3(WATER_SCATTERING)) *
                water_view_path * 0.35
        );
        fragment_color *= water_view_transmittance;
        water_gi_transmittance = vec3(0.0);
    }

#ifdef VOXEL_GI_ACTIVE
    vec2 gi_uv = refracted_uv;
    vec2 gi_resolution = view_res * taau_render_scale;
    ivec2 gi_texel = clamp(
        ivec2(gi_uv * gi_resolution),
        ivec2(0),
        ivec2(gi_resolution) - 1
    );
    float gi_depth = texelFetch(depthtex1, gi_texel, 0).x;
    vec3 gi_light = texelFetch(colortex20, gi_texel, 0).rgb;
    vec4 gbuffer_data = texelFetch(colortex1, gi_texel, 0);
    vec2 gi_light_levels = unpack_unorm_2x8(gbuffer_data.w);
    float gi_light_key = (
        floor(gi_light_levels.x * 15.0 + 0.5) * 16.0 +
        floor(gi_light_levels.y * 15.0 + 0.5)
    ) / 255.0;
    vec3 flat_normal = decode_unit_vector(
        unpack_unorm_2x8(gbuffer_data.z)
    );
    vec3 world_geometric_normal = normalize(flat_normal);
    vec3 gi_position_view = screen_to_view_space(
        vec3(gi_uv, gi_depth),
        true,
        back_is_lod_terrain
    );
    vec3 gi_scene_pos = view_to_scene_space(gi_position_view);
    vec3 gi_world_pos = gi_scene_pos + cameraPosition;

    bool gi_valid =
        !is_sky && !front_is_hand && !back_is_hand &&
        !back_is_lod_terrain && gi_depth < 1.0;
    float gi_frames = 1.0;

#if defined VOXEL_GI_TEMPORAL_ACTIVE
    if (gi_valid) {
        vec4 temporal_data = get_voxel_gi_temporal(
            gi_light,
            gi_world_pos,
            world_geometric_normal,
            gi_scene_pos,
            gi_position_view,
            gi_light_key,
            back_is_hand,
            back_is_lod_terrain
        );

        gi_light = temporal_data.rgb;
        gi_frames = temporal_data.a;
        gi_history_out = temporal_data;
        gi_position_out = vec4(
            gi_scene_pos,
            gi_light_key
        );
        uint normal_pack = uint(
            pack_unorm_2x8(encode_unit_vector(world_geometric_normal)) *
                65535.0 +
            0.5
        );
        uint time_pack = uint(
            clamp01(float(worldTime) / 24000.0) * 65535.0 + 0.5
        );
        gi_normal_out = vec4(
            uintBitsToFloat((normal_pack << 16u) | time_pack),
            0.0,
            0.0,
            0.0
        );
    }
#endif
    if (gi_valid) {
        gi_temporal_out = vec4(
            gi_light * water_gi_transmittance,
            gi_frames
        );
    }
#endif
    vec3 original_color = fragment_color;

// Draw LoD water

#if defined LOD_MOD_ACTIVE
    if (front_depth_lod != back_depth_lod) {
        vec3 lod_position_screen = front_position_screen;
        vec3 lod_position_view = front_position_view;
        vec3 lod_position_world = front_position_world;

        float z_mc =
            screen_to_view_space_depth(gbufferProjectionInverse, front_depth);
        float z_lod = screen_to_view_space_depth(
            lod_projection_matrix_inverse,
            front_depth_lod
        );

        const float error_margin = 1.0;
        bool lod_behind_translucent =
            z_lod > z_mc + error_margin && back_depth == 1.0;

        if (front_is_lod_terrain || lod_behind_translucent) {
            if (lod_behind_translucent) {
                lod_position_screen = vec3(uv, front_depth_lod);
                lod_position_view = screen_to_view_space(
                    lod_projection_matrix_inverse,
                    lod_position_screen,
                    true
                );
                lod_position_world =
                    view_to_scene_space(lod_position_view) + cameraPosition;
            }

// Unpack gbuffer data

#ifdef VOXY
            vec4 gbuffer_data = texelFetch(colortex16, texel, 0);
            bool is_water = min_of(gbuffer_data) > eps;
#else
            vec4 gbuffer_data = texelFetch(colortex1, texel, 0);
#endif

            mat4x2 data = mat4x2(
                unpack_unorm_2x8(gbuffer_data.x),
                unpack_unorm_2x8(gbuffer_data.y),
                unpack_unorm_2x8(gbuffer_data.z),
                unpack_unorm_2x8(gbuffer_data.w)
            );

            vec3 tint = vec3(data[0], data[1].x);
            vec3 flat_normal = decode_unit_vector(data[2]);
            vec2 light_levels = data[3];

#ifdef DISTANT_HORIZONS
            uint material_mask = uint(255.0 * data[1].y);
            bool is_water = material_mask == MATERIAL_WATER;
#else
            float water_alpha = data[1].y;
#endif

            if (is_water) {
                vec4 water_color = draw_distant_water(
                    lod_position_screen,
                    lod_position_view,
                    lod_position_world,
                    direction_world,
                    flat_normal,
                    tint,
                    light_levels,
                    length_knowing_direction(
                        cameraPosition - lod_position_world,
                        direction_world
                    ),
                    length_knowing_direction(
                        lod_position_world - back_position_world,
                        direction_world
                    )
                );

#ifdef VOXY
#endif

                fragment_color =
                    fragment_color * (1.0 - water_color.a) + water_color.rgb;
            }

            back_position_world = lod_behind_translucent
                ? lod_position_world
                : back_position_world;
        }
    }
#endif

// Blend layers

    fragment_color = blend_layers_with_fog(
        fragment_color,
        translucent_color,
        front_position_world,
        back_position_world,
        is_translucent,
        is_sky,
        front_is_hand,
        back_is_hand
    );

// Border fog

#ifdef BORDER_FOG
    fragment_color =
        mix(original_color,
            fragment_color,
            border_fog(front_position_scene, direction_world));
#endif

// Blend clouds in front of translucents

#if defined WORLD_OVERWORLD
    float clouds_apparent_distance;
    vec4 clouds_and_aurora =
        read_clouds_and_aurora(refracted_uv, clouds_apparent_distance);

    if (is_translucent || is_translucent_lod) {
        if (clouds_apparent_distance < view_distance) {
            fragment_color =
                fragment_color * clouds_and_aurora.w + clouds_and_aurora.xyz;
        }
    }
#endif

// Blend fog

#if defined VL || defined LPV_VL
// Volumetric fog

    fragment_color = fragment_color * fog_transmittance + fog_scattering;

#ifdef BLOOMY_FOG
    bloomy_fog =
        clamp01(dot(fog_transmittance, vec3(luminance_weights_rec2020)));
    bloomy_fog = isEyeInWater == 1.0 ? sqrt(bloomy_fog) : bloomy_fog;
#endif
#endif

#if !defined VL
// Analytic fog

    if (isEyeInWater == 1) {
// Underwater fog
        float LoV = dot(direction_world, light_dir);

        mat2x3 analytic_fog = water_fog_simple(
            light_color,
            ambient_color,
            water_absorption_coeff,
            vec2(0.0, eye_skylight),
            view_distance,
            LoV,
            15.0 * eye_skylight
        );

        fragment_color *= analytic_fog[1];
        fragment_color += analytic_fog[0];

#ifdef BLOOMY_FOG
        bloomy_fog = sqrt(clamp01(dot(analytic_fog[1], vec3(0.33))));
#endif
    } else {
#if defined WORLD_OVERWORLD
// Overworld fog

        mat2x3 analytic_fog = air_fog_analytic(
            cameraPosition,
            front_position_world,
            is_sky,
            eye_skylight,
            1.0
        );

        fragment_color *= analytic_fog[1];
        fragment_color += analytic_fog[0];

#ifdef BLOOMY_FOG
        bloomy_fog =
            clamp01(dot(fog_transmittance, vec3(luminance_weights_rec2020)));
        bloomy_fog = isEyeInWater == 1.0 ? sqrt(bloomy_fog) : bloomy_fog;
#endif
#else
#ifdef BLOOMY_FOG
        bloomy_fog = 1.0;
#endif
#endif
    }
#endif

#ifdef BLOOMY_FOG
#if defined WORLD_NETHER
    bloomy_fog =
        spherical_fog(
            view_distance,
            nether_fog_start,
            nether_bloomy_fog_density
        ) * 0.33 +
        0.67;
#elif defined WORLD_END
    bloomy_fog = bloomy_fog * 0.5 + 0.5;
#endif
#endif
}
