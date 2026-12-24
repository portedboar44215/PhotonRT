// FidelityFX Super Resolution 1.0 spatial upscaling (EASU).

#include "/include/global.glsl"

layout(location = 0) out vec3 bloom_input;
layout(location = 1) out vec4 result;

/* RENDERTARGETS: 0,5 */

in vec2 uv;

flat in float exposure;

uniform sampler2D colortex0;

uniform vec2 view_res;

#include "/include/post_processing/fsr1_easu.glsl"

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);
    vec2 input_size = view_res * taau_render_scale;

    vec3 color = fsr1_easu(colortex0, gl_FragCoord.xy, input_size, view_res);

    result = vec4(color, texel == ivec2(0) ? exposure : 1.0);
    bloom_input = color;
}
