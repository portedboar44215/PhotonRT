#if !defined INCLUDE_MISC_END_LIGHTING_FIX
#define INCLUDE_MISC_END_LIGHTING_FIX

#if defined WORLD_END && !defined IS_IRIS
#define light_dir view_sun_dir
#define sun_dir view_sun_dir

uniform vec3 view_sun_dir;
#endif

#endif
