#version 430 compatibility
#define LUMITHOS_OVERWORLD
#include "/lib/Config.glsl"
#ifdef LUMI_QUEUED_REFLECTIONS
#define REFLECTION_PHASE REFLECTION_RESET
#include "/program/passes/deferred_reflections.glsl"
#else
#include "/program/passes/deferred19.glsl"
#endif
