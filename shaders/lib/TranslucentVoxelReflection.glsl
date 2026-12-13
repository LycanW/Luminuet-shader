#ifndef LIB_TRANSLUCENT_VOXEL_REFLECTION_GLSL
#define LIB_TRANSLUCENT_VOXEL_REFLECTION_GLSL

vec3 waterLocalLighting(vec3 pos, vec3 normal) {
    return lpvBlockLighting(pos, normal, rasterBlockLighting(vBlockLight));
}

#if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR) && defined(LIB_VOXEL_GLOBAL_REFLECTION_GLSL) && !defined(TRANSLUCENT_ENTITY)
#define LUMI_TRANSLUCENT_VOXEL_REFLECTION
#include "/lib/ReflectionContinuation.glsl"

vec3 traceTranslucentVoxelReflection(vec3 worldStart, vec3 viewStart, vec3 direction, vec3 surfacePos,
                                    float roughness, bool isWater, bool viewFromInside, bool submergedRay, float skyLight,
                                    out vec3 unresolved) {
    unresolved = vec3(0.0);
    float vgrRoughness = viewFromInside ? 0.018 : roughness;
    int smoothSteps = (viewFromInside || isWater) ? 2 * VOXEL_RES_XZ + VOXEL_RES_Y : 128;
    float atlasLod = vgrRoughness < 0.25 ? 0.0 : 1.0;
    int maxSteps = vgrRoughness < 0.22 ? smoothSteps : 48;
    VoxelHitRecord record = traceTranslucentVoxelRecord(worldStart, direction, maxSteps, atlasLod, true, true);
    TraceHit hit = resolveVoxelHitRecord(record, worldStart, direction, atlasLod);
    vec3 screenColor = vec3(0.0);
    float screenWeight = 0.0;
    float screenDist = hit.dist;
    if (hit.hit && hit.dist > 0.0) {
        screenWeight = reprojectReflectionHit(hit, direction, screenColor);
    } else if (canContinueReflection(record)) {
        screenWeight = continueReflection(record, viewStart, direction, ivec2(-1), 0.08, screenColor, screenDist);
    }
    if (submergedRay && screenWeight > 0.0) {
        screenColor = immersedRayColor(screenColor, surfacePos, direction, screenDist, cameraWaterMedium());
    }
    if (screenWeight >= 1.0) return screenColor;

    vec3 skyThroughput;
    float hitDist;
    vec3 local = shadeVoxelReflectionHit(hit, direction, vgrRoughness, hitDist, skyThroughput);
    if (viewFromInside && (hitDist <= 0.0 || hitDist >= 999.0)) hitDist = deepWaterDistance;
    if (submergedRay) {
        local = immersedRayColor(local, surfacePos, direction, hitDist, cameraWaterMedium());
    } else if (maxOf(skyThroughput) > 0.0) {
        bool mirrorSky = viewFromInside || isWater || usesMirrorDirection(roughness);
        local += translucentReflectionSky(direction, mirrorSky, reflectionSkyVisibility(skyLight),
            skyThroughput, screenWeight, unresolved);
    }
    return mix(local, screenColor, screenWeight);
}
vec3 traceAirSideWaterReflection(vec3 origin, vec3 start, vec3 direction, vec3 surface,
                                 float roughness, ivec2 pixel, float skyLight, out vec3 unresolved) {
    return traceTranslucentVoxelReflection(origin, start, direction, surface, roughness, true, false, false, skyLight, unresolved);
}

#include "/fx/lib/AirSideWaterSurface.glsl"
#endif
#endif
