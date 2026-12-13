#version 430 compatibility
#define LUMITHOS_OVERWORLD
#include "/lib/Config.glsl"
#ifdef LUMI_QUEUED_REFLECTIONS
#define REFLECTION_PHASE REFLECTION_CLASSIFY
#include "/program/passes/deferred_reflections.glsl"
#elif defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR) && !defined(VOXEL_GLOBAL_REFLECTIONS)
#define LUMI_SCREEN_RESOLVE
#include "/program/passes/deferred19.glsl"
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
