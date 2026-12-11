#include "/lib/Config.glsl"
layout(local_size_x = 8, local_size_y = 4, local_size_z = 8) in;
#include "/lib/ReflectionPrimitiveBounds.glsl"

const ivec3 workGroups = ivec3(20, 24, 20); // 160 x 96 x 160 voxels

void main() {
    ivec3 cell = ivec3(gl_GlobalInvocationID);
    buildReflectionPrimitiveBounds(cell, texelFetch(voxelGridTex, cell, 0).r);
}
