#if !defined INCLUDE_LIGHTING_VOXEL_GI_COMMON
#define INCLUDE_LIGHTING_VOXEL_GI_COMMON

const int VOXEL_GI_RESOLUTION = 160;
const ivec3 VOXEL_GI_SIZE = ivec3(VOXEL_GI_RESOLUTION);
const float VOXEL_GI_HALF = float(VOXEL_GI_RESOLUTION / 2);

vec3 get_voxel_gi_origin() {
    float center_y = clamp(
        floor(cameraPosition.y + 0.5),
        16.0,
        240.0
    );

    return vec3(
        floor(cameraPosition.x + 0.5) - VOXEL_GI_HALF,
        center_y - VOXEL_GI_HALF,
        floor(cameraPosition.z + 0.5) - VOXEL_GI_HALF
    );
}

uint get_voxel_gi_epoch(int frame_counter) {
    uint epoch = (uint(frame_counter) & 0xFFFFFFu) + 1u;
    return epoch > 0xFFFFFFu ? 1u : epoch;
}

#endif
