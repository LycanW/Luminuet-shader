#define FSH
#define LUMI_READONLY_REFLECTION_GEOMETRY
#include "/lib/Config.glsl"
#if defined(SPECULAR_REFLECTIONS) && defined(VOXEL_GLOBAL_REFLECTIONS)
#ifdef SPECULAR_SSR
#define LUMI_TRANSLUCENT_VGR_RECORD
#endif
#include "/lib/VoxelGlobalReflection.glsl"
#endif
#include "/program/GBufferTranslucent.glsl"
