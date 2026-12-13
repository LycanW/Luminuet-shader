#ifndef LIB_TRANSLUCENT_VOXEL_REFLECTION_GLSL
#define LIB_TRANSLUCENT_VOXEL_REFLECTION_GLSL

vec3 waterLocalLighting(vec3 pos, vec3 normal) {
    return lpvBlockLighting(pos, normal, rasterBlockLighting(vBlockLight));
}

#if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR) && defined(LIB_VOXEL_GLOBAL_REFLECTION_GLSL) && !defined(TRANSLUCENT_ENTITY)
#define LUMI_TRANSLUCENT_VOXEL_REFLECTION

vec3 traceTranslucentVoxelReflection(vec3 worldStart, vec3 viewStart, vec3 direction, vec3 surfacePos,
                                    float roughness, bool isWater, bool viewFromInside, bool submergedRay, float skyLight,
                                    out vec3 unresolved) {
    unresolved = vec3(0.0);
    bool originInGrid = inVoxelBounds(ivec3(floor(worldToVoxelPos(worldStart))));
    // Above-water rays and glass inside the grid validate a world hit against the screen.
    bool geometryFirst = !viewFromInside && (isWater || originInGrid);
    vec3 screenColor = vec3(0.0);
    float screenWeight = 0.0;
    if (!geometryFirst) {
        float screenDist;
        screenWeight = traceTranslucentSSR(viewStart, mat3(gbufferModelView) * direction, screenColor, screenDist);
        if (submergedRay && screenWeight > 0.0) {
            screenColor = immersedRayColor(screenColor, surfacePos, direction, screenDist, cameraWaterMedium());
        }
        if (screenWeight >= 1.0) return screenColor;
    }

    float vgrRoughness = viewFromInside ? 0.018 : roughness;
    int smoothSteps = (viewFromInside || isWater) ? 2 * VOXEL_RES_XZ + VOXEL_RES_Y : 128;
    bool traceGeometry = !viewFromInside || originInGrid;
    float atlasLod = vgrRoughness < 0.25 ? 0.0 : 1.0;
    VoxelHitRecord record = makeVoxelHitRecord(PRIM_END, 0u, 0.0, vec3(1.0));
    if (traceGeometry) {
        int maxSteps = vgrRoughness < 0.22 ? smoothSteps : 48;
        record = traceTranslucentVoxelRecord(worldStart, direction, maxSteps, atlasLod, true, true);
    }

    // A miss needs only the transmission carried by the compact record.
    bool hitSurface = record.winner < PRIM_END || record.winner > VGR_STEP_LIMIT;
    bool positiveHit = hitSurface && record.distance > 0.0;
    if (geometryFirst && !positiveHit) {
        screenWeight = traceTranslucentSSR(viewStart, mat3(gbufferModelView) * direction, screenColor);
        if (screenWeight >= 1.0) return screenColor;
    }
    TraceHit hit = resolveVoxelHitRecord(record, worldStart, direction, atlasLod);
    if (geometryFirst && positiveHit) {
        screenWeight = reprojectReflectionHit(hit, direction, screenColor);
        if (screenWeight >= 1.0) return screenColor;
    }

    vec3 local = vec3(0.0);
    vec3 skyThroughput = vec3(1.0);
    float hitDist = deepWaterDistance;
    if (traceGeometry) {
        local = shadeVoxelReflectionHit(hit, direction, vgrRoughness, hitDist, skyThroughput);
        if (viewFromInside && (hitDist <= 0.0 || hitDist >= 999.0)) hitDist = deepWaterDistance;
    }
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
