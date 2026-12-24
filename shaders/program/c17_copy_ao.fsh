// Copy colortex6 alt to main (Intel ambient data workaround).

#include "/include/global.glsl"

layout(location = 0) out vec4 ao_history;

/* RENDERTARGETS: 6 */

uniform sampler2D colortex6;

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);
    ao_history = texelFetch(colortex6, texel, 0);
}
