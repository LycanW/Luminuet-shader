#version 430 compatibility
#define LUMITHOS_OVERWORLD
#include "/lib/Config.glsl"
#ifdef LUMI_QUEUED_REFLECTIONS
#define REFLECTION_PHASE REFLECTION_SCREEN_CLASSIFY
#define LUMI_VGR_RECORD_SHADE
#include "/program/passes/deferred_reflections.glsl"
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
