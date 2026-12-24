#if !defined INCLUDE_POST_PROCESSING_FSR1_EASU
#define INCLUDE_POST_PROCESSING_FSR1_EASU

const vec3 fsr1_luma_weights = vec3(0.299, 0.587, 0.114);

vec3 fsr1_easu_fetch(sampler2D source, ivec2 texel, ivec2 max_texel) {
    return texelFetch(source, clamp(texel, ivec2(0), max_texel), 0).rgb;
}

float fsr1_easu_luma(vec3 color) {
    return dot(color, fsr1_luma_weights);
}

void fsr1_easu_tap(
    inout vec3 accumulated_color,
    inout float accumulated_weight,
    vec2 offset,
    vec2 direction,
    vec2 length,
    float lob,
    float clp,
    vec3 color
) {
    vec2 rotated = vec2(
        offset.x * direction.x + offset.y * direction.y,
        offset.x * -direction.y + offset.y * direction.x
    );
    rotated *= length;
    float distance_squared = min(dot(rotated, rotated), clp);

    float weight_b = 0.4 * distance_squared - 1.0;
    float weight_a = lob * distance_squared - 1.0;
    weight_b *= weight_b;
    weight_a *= weight_a;
    weight_b = 1.5625 * weight_b - 0.5625;
    float weight = weight_b * weight_a;

    accumulated_color += color * weight;
    accumulated_weight += weight;
}

void fsr1_easu_set(
    inout vec2 direction,
    inout float length,
    float weight,
    float lA,
    float lB,
    float lC,
    float lD,
    float lE
) {
    float len_x = 1.0 / max(abs(lD - lC), abs(lC - lB));
    float dir_x = lD - lB;
    direction.x += dir_x * weight;
    len_x = clamp(abs(dir_x) * len_x, 0.0, 1.0);
    len_x *= len_x;
    length += len_x * weight;

    float len_y = 1.0 / max(abs(lE - lC), abs(lC - lA));
    float dir_y = lE - lA;
    direction.y += dir_y * weight;
    len_y = clamp(abs(dir_y) * len_y, 0.0, 1.0);
    len_y *= len_y;
    length += len_y * weight;
}

vec3 fsr1_easu(
    sampler2D source,
    vec2 frag_coord,
    vec2 input_size,
    vec2 output_size
) {
    vec2 size_ratio = input_size / output_size;
    vec2 subpixel = frag_coord * size_ratio - 0.5;
    vec2 sample_center = floor(subpixel);
    subpixel -= sample_center;

    ivec2 texel = ivec2(sample_center);
    ivec2 max_texel = ivec2(input_size) - 1;

    vec3 sampleB = fsr1_easu_fetch(source, texel + ivec2(0, -1), max_texel);
    vec3 sampleC = fsr1_easu_fetch(source, texel + ivec2(1, -1), max_texel);
    vec3 sampleE = fsr1_easu_fetch(source, texel + ivec2(-1, 0), max_texel);
    vec3 sampleF = fsr1_easu_fetch(source, texel + ivec2(0, 0), max_texel);
    vec3 sampleG = fsr1_easu_fetch(source, texel + ivec2(1, 0), max_texel);
    vec3 sampleH = fsr1_easu_fetch(source, texel + ivec2(2, 0), max_texel);
    vec3 sampleI = fsr1_easu_fetch(source, texel + ivec2(-1, 1), max_texel);
    vec3 sampleJ = fsr1_easu_fetch(source, texel + ivec2(0, 1), max_texel);
    vec3 sampleK = fsr1_easu_fetch(source, texel + ivec2(1, 1), max_texel);
    vec3 sampleL = fsr1_easu_fetch(source, texel + ivec2(2, 1), max_texel);
    vec3 sampleN = fsr1_easu_fetch(source, texel + ivec2(0, 2), max_texel);
    vec3 sampleO = fsr1_easu_fetch(source, texel + ivec2(1, 2), max_texel);

    float lumaB = fsr1_easu_luma(sampleB);
    float lumaC = fsr1_easu_luma(sampleC);
    float lumaE = fsr1_easu_luma(sampleE);
    float lumaF = fsr1_easu_luma(sampleF);
    float lumaG = fsr1_easu_luma(sampleG);
    float lumaH = fsr1_easu_luma(sampleH);
    float lumaI = fsr1_easu_luma(sampleI);
    float lumaJ = fsr1_easu_luma(sampleJ);
    float lumaK = fsr1_easu_luma(sampleK);
    float lumaL = fsr1_easu_luma(sampleL);
    float lumaN = fsr1_easu_luma(sampleN);
    float lumaO = fsr1_easu_luma(sampleO);

    vec2 direction = vec2(0.0);
    float length = 0.0;

    fsr1_easu_set(
        direction,
        length,
        (1.0 - subpixel.x) * (1.0 - subpixel.y),
        lumaB, lumaE, lumaF, lumaG, lumaJ
    );
    fsr1_easu_set(
        direction,
        length,
        subpixel.x * (1.0 - subpixel.y),
        lumaC, lumaF, lumaG, lumaH, lumaK
    );
    fsr1_easu_set(
        direction,
        length,
        (1.0 - subpixel.x) * subpixel.y,
        lumaF, lumaI, lumaJ, lumaK, lumaN
    );
    fsr1_easu_set(
        direction,
        length,
        subpixel.x * subpixel.y,
        lumaG, lumaJ, lumaK, lumaL, lumaO
    );

    vec2 direction_squared = direction * direction;
    float direction_length = direction_squared.x + direction_squared.y;
    bool direction_zero = direction_length < (1.0 / 32768.0);
    direction_length = inversesqrt(direction_length);
    direction_length = direction_zero ? 1.0 : direction_length;
    direction.x = direction_zero ? 1.0 : direction.x;
    direction *= direction_length;

    length = length * 0.5;
    length *= length;

    float stretch =
        dot(direction, direction) / max(abs(direction.x), abs(direction.y));
    vec2 stretch_length = vec2(
        1.0 + (stretch - 1.0) * length,
        1.0 - 0.5 * length
    );
    float lob = 0.5 - 0.29 * length;
    float clp = 1.0 / lob;

    vec3 min_center = min(min(sampleF, sampleG), min(sampleJ, sampleK));
    vec3 max_center = max(max(sampleF, sampleG), max(sampleJ, sampleK));

    vec3 accumulated_color = vec3(0.0);
    float accumulated_weight = 0.0;

    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(0.0, -1.0) - subpixel, direction, stretch_length, lob, clp, sampleB
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(1.0, -1.0) - subpixel, direction, stretch_length, lob, clp, sampleC
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(-1.0, 0.0) - subpixel, direction, stretch_length, lob, clp, sampleE
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(0.0, 0.0) - subpixel, direction, stretch_length, lob, clp, sampleF
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(1.0, 0.0) - subpixel, direction, stretch_length, lob, clp, sampleG
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(2.0, 0.0) - subpixel, direction, stretch_length, lob, clp, sampleH
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(-1.0, 1.0) - subpixel, direction, stretch_length, lob, clp, sampleI
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(0.0, 1.0) - subpixel, direction, stretch_length, lob, clp, sampleJ
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(1.0, 1.0) - subpixel, direction, stretch_length, lob, clp, sampleK
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(2.0, 1.0) - subpixel, direction, stretch_length, lob, clp, sampleL
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(0.0, 2.0) - subpixel, direction, stretch_length, lob, clp, sampleN
    );
    fsr1_easu_tap(
        accumulated_color, accumulated_weight,
        vec2(1.0, 2.0) - subpixel, direction, stretch_length, lob, clp, sampleO
    );

    return min(max_center, max(min_center, accumulated_color / accumulated_weight));
}

#endif
