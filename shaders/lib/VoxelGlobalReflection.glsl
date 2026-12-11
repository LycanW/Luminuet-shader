#ifndef LIB_VOXEL_GLOBAL_REFLECTION_GLSL
#define LIB_VOXEL_GLOBAL_REFLECTION_GLSL

#define TRACE_HIGH_PRIM_GUARD
#define TRACE_TERRAIN_GROUPS
#include "/lib/ReflectionPrimitiveBounds.glsl"
#include "/fx/lib/VoxelTraceHit.glsl"
#include "/fx/lib/SkyShadow.glsl"
#include "/fx/lib/RasterLighting.glsl"
#include "/lib/LightPropagationVolume.glsl"
#if defined(LUMI_VGR_RECORD_TRACE) || defined(LUMI_VGR_RECORD_SHADE) || defined(LUMI_TRANSLUCENT_VGR_RECORD)
#include "/fx/lib/VoxelReflectionRecord.glsl"
#endif

// Hybrid 64-Way Hierarchical DDA (16x16x16 -> 4x4x4 -> 1x1x1) with Stained-Glass Transmission
// Track 1: O(1) Full-Cube 6-Face Descriptor with exact 8-way UV rotation/mirroring
// Track 2: Exact Triangle Intersection for Non-Cube / Custom / Mod Geometry (+ Optional Entities)
#ifndef LUMI_VGR_RECORD_SHADE
#define VOXEL_TRACE_CELL_BOUNDS(cell, slot) reflectionVoxelBounds.cells[slot]
#ifdef LUMI_TRANSLUCENT_VGR_RECORD
#include "/fx/lib/TranslucentVoxelTrace.glsl"
#else
#define VOXEL_TRACE_FUNCTION traceScene
#include "/fx/lib/VoxelRayTraversal.glsl"
#undef VOXEL_TRACE_FUNCTION
#endif

#if defined(ENTITY_REFLECTIONS_ENABLED) && defined(LUMI_OPAQUE_TERRAIN_TRACE)
#define LUMI_VGR_TERRAIN_PROBE
#define VOXEL_TRACE_FUNCTION traceTerrainWithEntityCheck
#include "/fx/lib/VoxelRayTraversal.glsl"
#undef VOXEL_TRACE_FUNCTION
#undef LUMI_VGR_TERRAIN_PROBE
#endif
#undef VOXEL_TRACE_CELL_BOUNDS

// Single-bounce Voxel Global Reflection (VGR) fallback for Luminuet:
// Traces one specular ray through the 160x96x160 voxel scene (+ optional entities) and shades
// the hit in a single step using fast shadow map + raster sky/block lighting + LabPBR/block emission
// + segment aerial perspective. On miss, returns skyThroughput so the caller adds its sharp sky/cloud cache.
#ifdef LUMI_VGR_RECORD_TRACE
VoxelHitRecord
#else
TraceHit
#endif
traceVoxelReflectionGeometry(vec3 rayOrig, vec3 rayDir, float roughness, int smoothSteps) {
    float atlasLod = roughness < 0.25 ? 0.0 : 1.0;
    int stepCount = roughness < 0.22 ? smoothSteps : 48;
    #if defined(ENTITY_REFLECTIONS_ENABLED) && defined(LUMI_OPAQUE_TERRAIN_TRACE)
        bool needsEntityTrace;
        #ifdef LUMI_VGR_RECORD_TRACE
        VoxelHitRecord
        #else
        TraceHit
        #endif
        terrain = traceTerrainWithEntityCheck(rayOrig, rayDir, stepCount, atlasLod, true, false, needsEntityTrace);
        if (!needsEntityTrace) return terrain;
    #endif
    return traceScene(rayOrig, rayDir, stepCount, atlasLod, true, true);
}

#endif

vec3 shadeVoxelReflectionHit(TraceHit hit, vec3 rayDir, float roughness,
                             out float hitDist, out vec3 skyThroughput) {

    if (!hit.hit) {
        hitDist = 1000.0;
        skyThroughput = hit.throughput;
        return vec3(0.0);
    }
    if (hit.dist <= 0.0) {
        hitDist = 0.0;
        skyThroughput = vec3(0.0);
        return vec3(0.0);
    }

    hitDist = hit.dist;
    skyThroughput = vec3(0.0);

    float emission = surfaceEmission(hit.pbrEmission, hit.blockEmission * hit.coverage, hit.f0, hit.albedo);
    #ifdef ENTITY_REFLECTIONS_ENABLED
        if (usesMirrorDirection(roughness)) emission += hit.heldEmission;
    #endif
    vec3 emissive = (emission > 0.0) ? (hit.albedo * (emission * EMISSIVE_SCALE)) : vec3(0.0);

    vec3 lightDir = getShadowLightDir();
    float hitNdotL = max(dot(hit.normal, lightDir), 0.0);
    vec3 direct = vec3(0.0);
    if (hitNdotL > 0.0) {
        vec3 directCol = getDirectLightColor();
        if (maxOf(directCol) > 1e-4) {
            vec3 vis = sampleShadowFastRay(hit.worldPos, hit.normal, rayDir);
            direct = directCol * (hitNdotL * vis);
        }
    }

    vec3 indirect = rasterSkyLighting(hit.normal, hit.skyLight) + lpvBlockLighting(hit.worldPos, hit.normal, vec3(0.0));
    vec3 local = emissive + secondaryHitLighting(hit, rayDir, lightDir, direct, indirect, usesMirrorDirection(roughness));

    if (isEyeInWater == 0) {
        vec3 apTrans, apInscatter;
        evalAerialPerspective(rayDir * hit.dist, rayDir, hit.skyLight, apTrans, apInscatter);
        local = local * apTrans + apInscatter;
    }

    return hit.throughput * local;
}

#if !defined(LUMI_VGR_RECORD_TRACE) && !defined(LUMI_VGR_RECORD_SHADE)
vec3 traceVoxelGlobalReflection(vec3 rayOrig, vec3 rayDir, float roughness, int smoothSteps,
                              out float hitDist, out vec3 skyThroughput) {
    TraceHit hit = traceVoxelReflectionGeometry(rayOrig, rayDir, roughness, smoothSteps);
    return shadeVoxelReflectionHit(hit, rayDir, roughness, hitDist, skyThroughput);
}
#endif

#endif
