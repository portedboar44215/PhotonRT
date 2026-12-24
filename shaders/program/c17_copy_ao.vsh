// Copy colortex6 alt to main (Intel ambient data workaround).

#include "/include/global.glsl"

void main() { gl_Position = vec4(gl_Vertex.xy * 2.0 - 1.0, 0.0, 1.0); }
