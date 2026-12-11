
#ifndef LIB_REFLECTION_PRIMITIVE_BOUNDS_GLSL
#define LIB_REFLECTION_PRIMITIVE_BOUNDS_GLSL

#include "/fx/lib/SceneGeo.glsl"
#include "/fx/lib/VoxelTraceBounds.glsl"

layout(std430, binding = 2) REFLECTION_GEOMETRY_ACCESS buffer ReflectionVoxelBounds {
    uvec2 cells[TOTAL_VOXELS];
} reflectionVoxelBounds;

#ifndef LUMI_READONLY_REFLECTION_GEOMETRY
#include "/fx/lib/VoxelPrimitiveBounds.glsl"

void buildReflectionPrimitiveBounds(ivec3 voxel, uint descriptor) {
    if (!cellHasTerrain(descriptor)) return;
    uint slot = voxelLinearIndex(voxel);
    uint next = surfacePool.surfaces[slot].primHead & PRIM_END;
        if (next != PRIM_END) reflectionVoxelBounds.cells[slot] = buildVoxelPrimitiveBounds(next);
}
#endif

#endif
