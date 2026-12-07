#define FSH
#include "/lib/Config.glsl"
#if defined(SPECULAR_REFLECTIONS) && defined(VOXEL_GLOBAL_REFLECTIONS)
#include "/lib/VoxelGlobalReflection.glsl"
#endif
#include "/program/GBufferTranslucent.glsl"
