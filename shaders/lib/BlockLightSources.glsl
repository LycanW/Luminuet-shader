#ifndef LIB_BLOCK_LIGHT_SOURCES_GLSL
#define LIB_BLOCK_LIGHT_SOURCES_GLSL

#define LPV_BUILD
#include "/lib/LightPropagationVolume.glsl"

#ifdef LPV_BLOCK_LIGHT
// Shadow vertices record block-centre light level and material ID
// (level in upper 16 bits, material in lower 16 bits).
// Cleared 1:1 with TOTAL_VOXELS in begin.glsl before shadow capture every frame.
layout(std430, binding = 10) buffer BlockLightSources {
    uint cells[];
} blockLightSources;

const int foliageBlockId = 10002;
const int tintedGlassBlockId = 10004;
const int cutoutPassBlockId = 10005;
const uint lpvCellCount = TOTAL_VOXELS;

uint lpvCellIndex(ivec3 cell) {
    return voxelLinearIndex(cell);
}
#endif

#endif
