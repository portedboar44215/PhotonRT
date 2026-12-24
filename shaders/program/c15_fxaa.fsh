// FXAA v3.11 (Simon Rodriguez).

#include "/include/global.glsl"

layout(location = 0) out vec3 scene_color;

/* RENDERTARGETS: 0 */

in vec2 uv;

uniform sampler2D colortex0;

uniform vec2 view_pixel_size;

const int max_iterations = 12;
const float[12] quality =
    float[12](1.0, 1.0, 1.0, 1.0, 1.0, 1.5, 2.0, 2.0, 2.0, 2.0, 4.0, 8.0);

const float edge_threshold_min = 0.0312;
const float edge_threshold_max = 0.125;
const float subpixel_quality = 0.75;

float get_luma(vec3 rgb) {
    const vec3 luminance_weights_r_709 = vec3(0.2126, 0.7152, 0.0722);
    return sqrt(dot(rgb, luminance_weights_r_709));
}

float min_of(float a, float b, float c, float d, float e) {
    return min(a, min(b, min(c, min(d, e))));
}

float max_of(float a, float b, float c, float d, float e) {
    return max(a, max(b, max(c, max(d, e))));
}

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);

// Detecting where to apply AA

    vec3 a = texelFetch(colortex0, texel + ivec2(-1, 1), 0).rgb;
    vec3 b = texelFetch(colortex0, texel + ivec2(0, 1), 0).rgb;
    vec3 c = texelFetch(colortex0, texel + ivec2(1, 1), 0).rgb;
    vec3 d = texelFetch(colortex0, texel + ivec2(-1, 0), 0).rgb;
    vec3 e = texelFetch(colortex0, texel, 0).rgb;
    vec3 f = texelFetch(colortex0, texel + ivec2(1, 0), 0).rgb;
    vec3 g = texelFetch(colortex0, texel + ivec2(-1, -1), 0).rgb;
    vec3 h = texelFetch(colortex0, texel + ivec2(0, -1), 0).rgb;
    vec3 i = texelFetch(colortex0, texel + ivec2(1, -1), 0).rgb;

    float luma = get_luma(e);

    float luma_u = get_luma(b);
    float luma_l = get_luma(d);
    float luma_r = get_luma(f);
    float luma_d = get_luma(h);

    float luma_min = min_of(luma, luma_d, luma_u, luma_l, luma_r);
    float luma_max = max_of(luma, luma_d, luma_u, luma_l, luma_r);

    float luma_range = luma_max - luma_min;

    if (luma_range < max(edge_threshold_min, luma_max * edge_threshold_max)) {
        scene_color = e;
        return;
    }

// Estimating gradient and choosing edge direction

    float luma_ul = get_luma(a);
    float luma_ur = get_luma(c);
    float luma_dl = get_luma(g);
    float luma_dr = get_luma(i);

    float luma_horizontal = luma_d + luma_u;
    float luma_vertical = luma_l + luma_r;

    float luma_left_corners = luma_dl + luma_ul;
    float luma_down_corners = luma_dl + luma_dr;
    float luma_right_corners = luma_dr + luma_ur;
    float luma_up_corners = luma_ul + luma_ur;

    float edge_horizontal = abs(-2.0 * luma_l + luma_left_corners) +
        abs(-2.0 * luma + luma_vertical) * 2.0 +
        abs(-2.0 * luma_r + luma_right_corners);
    float edge_vertical = abs(-2.0 * luma_u + luma_up_corners) +
        abs(-2.0 * luma + luma_horizontal) * 2.0 +
        abs(-2.0 * luma_d + luma_down_corners);

    bool is_horizontal = edge_horizontal >= edge_vertical;

    float luma1 = is_horizontal ? luma_d : luma_l;
    float luma2 = is_horizontal ? luma_u : luma_r;

    float gradient1 = luma1 - luma;
    float gradient2 = luma2 - luma;

    bool is_1_steepest = abs(gradient1) >= abs(gradient2);

    float gradient_scaled = 0.25 * max(abs(gradient1), abs(gradient2));

    float step_length = is_horizontal ? view_pixel_size.y : view_pixel_size.x;

    float luma_local_average;
    if (is_1_steepest) {
        step_length = -step_length;
        luma_local_average = 0.5 * (luma1 + luma);
    } else {
        luma_local_average = 0.5 * (luma2 + luma);
    }

    vec2 current_uv = uv;
    if (is_horizontal) {
        current_uv.y += step_length * 0.5;
    } else {
        current_uv.x += step_length * 0.5;
    }

    vec2 offset = is_horizontal ? vec2(view_pixel_size.x, 0.0)
                                : vec2(0.0, view_pixel_size.y);

    vec2 uv1 = current_uv - offset;
    vec2 uv2 = current_uv + offset;

    float luma_end_1 = get_luma(textureLod(colortex0, uv1, 0).rgb);
    float luma_end_2 = get_luma(textureLod(colortex0, uv2, 0).rgb);
    luma_end_1 -= luma_local_average;
    luma_end_2 -= luma_local_average;

    bool reached1 = abs(luma_end_1) >= gradient_scaled;
    bool reached2 = abs(luma_end_2) >= gradient_scaled;
    bool reached_both = reached1 && reached2;

    if (!reached1) {
        uv1 -= offset;
    }
    if (!reached2) {
        uv2 += offset;
    }

    if (!reached_both) {
        for (int i = 2; i < max_iterations; ++i) {
            if (!reached1) {
                luma_end_1 = get_luma(textureLod(colortex0, uv1, 0).rgb);
                luma_end_1 -= luma_local_average;
            }
            if (!reached2) {
                luma_end_2 = get_luma(textureLod(colortex0, uv2, 0).rgb);
                luma_end_2 -= luma_local_average;
            }

            reached1 = abs(luma_end_1) >= gradient_scaled;
            reached2 = abs(luma_end_2) >= gradient_scaled;
            reached_both = reached1 && reached2;

            if (!reached1) {
                uv1 -= offset * quality[i];
            }
            if (!reached2) {
                uv2 += offset * quality[i];
            }

            if (reached_both) {
                break;
            }
        }
    }

// Estimating offset

    float distance1 = is_horizontal ? (uv.x - uv1.x) : (uv.y - uv1.y);
    float distance2 = is_horizontal ? (uv2.x - uv.x) : (uv2.y - uv.y);

    bool is_direction_1 = distance1 < distance2;
    float distance_final = min(distance1, distance2);

    float edge_thickness = distance1 + distance2;

    float pixel_offset = -distance_final / edge_thickness + 0.5;

    bool is_luma_center_smaller = luma < luma_local_average;

    bool correct_variation =
        ((is_direction_1 ? luma_end_1 : luma_end_2) < 0.0) !=
        is_luma_center_smaller;

    float final_offset = correct_variation ? pixel_offset : 0.0;

// Subpixel antialiasing

    float luma_average = rcp(12.0) *
        (2.0 * (luma_horizontal + luma_vertical) + luma_left_corners +
         luma_right_corners);

    float sub_pixel_offset_1 = clamp01(abs(luma_average - luma) / luma_range);
    float sub_pixel_offset_2 = (-2.0 * sub_pixel_offset_1 + 3.0) *
        sub_pixel_offset_1 * sub_pixel_offset_1;

    float sub_pixel_offset_final =
        sub_pixel_offset_2 * sub_pixel_offset_2 * subpixel_quality;

    final_offset = max(final_offset, sub_pixel_offset_final);

    vec2 final_uv = uv;
    if (is_horizontal) {
        final_uv.y += final_offset * step_length;
    } else {
        final_uv.x += final_offset * step_length;
    }

    scene_color = textureLod(colortex0, final_uv, 0).rgb;
}

#ifndef FXAA
#error "This program should be disabled if FXAA is disabled"
#endif
