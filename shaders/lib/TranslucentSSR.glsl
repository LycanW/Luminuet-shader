#ifndef LIB_TRANSLUCENT_SSR_GLSL
#define LIB_TRANSLUCENT_SSR_GLSL
#include "/fx/lib/MirrorSky.glsl"

vec3 sampleReflectionDirection(vec3 viewDir, vec3 shadeNormal, float roughness, ivec2 samplePx, int sampleIndex, out vec3 H) {
    H = shadeNormal;
    if (usesMirrorDirection(roughness)) return reflect(-viewDir, shadeNormal);
    return sampleGGXVNDF(viewDir, shadeNormal, roughness, sampleBlueNoiseRG(samplePx, sampleIndex), H);
}
#include "/fx/lib/DistantDepth.glsl"

#include "/fx/lib/ScreenReflectionTrace.glsl"
#if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR)
layout(rgba16f) uniform readonly image2D colorimg0;

vec3 opaqueRadianceTexel(ivec2 px) { return imageLoad(colorimg0, px).rgb; }
#include "/fx/lib/OpaqueSurfaceFilter.glsl"
#include "/fx/lib/ReflectionHitReprojection.glsl"

float traceTranslucentSSR(vec3 viewPos, vec3 viewR, out vec3 hitCol, out float hitDist) {
    hitCol = vec3(0.0);
    ScreenReflectionHit hit = traceScreenPyramid(viewPos, viewR, ivec2(-1), 0.08, false);
    hitDist = hit.distance;
    #ifdef LIB_VOXEL_GLOBAL_REFLECTION_GLSL
        const bool voxelFallback = true;
    #else
        const bool voxelFallback = false;
    #endif
    const bool limitEmission = false;
    return sampleScreenReflection(hit, viewPos, viewR, voxelFallback, limitEmission, hitCol);
}

float traceTranslucentSSR(vec3 viewPos, vec3 viewR, out vec3 hitCol) {
    float hitDist;
    return traceTranslucentSSR(viewPos, viewR, hitCol, hitDist);
}
#endif
#endif
