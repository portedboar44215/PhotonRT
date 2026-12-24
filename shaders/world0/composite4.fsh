#version 400 compatibility
#define WORLD_OVERWORLD
#define fsh
#include "/settings.glsl"
#if FSR_VERSION == FSR1 && !defined DISTANT_HORIZONS && !defined VOXY
#include "/program/c4_fsr1_upscale.fsh"
#else
#include "/program/c4_taa_exposure.fsh"
#endif
