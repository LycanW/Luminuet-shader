#define REFLECTION_RESET 0
#define REFLECTION_CLASSIFY 1
#define REFLECTION_TRACE_DISPATCH 2
#define REFLECTION_VOXEL_TRACE 3
#define REFLECTION_SCREEN_TRACE 4
#define REFLECTION_SCREEN_CLASSIFY 5
#define REFLECTION_SCREEN_DISPATCH 6
#define REFLECTION_COMBINE 9

#define LUMI_READONLY_REFLECTION_GEOMETRY
#if REFLECTION_PHASE == REFLECTION_VOXEL_TRACE
#define LUMI_OPAQUE_TERRAIN_TRACE
#endif
// Pass: Opaque Hi-Z Screen-Space Reflections & Sharp Sky/Cloud Reflection Combine (Luminuet)
// Runs immediately after deferred18 (current-frame depth hierarchy in lightGuideTex) and
// deferred15 (1536x512 angular cloud cache), using current-frame colortex5 & prevGuideTex
// for zero-reprojection-lag, zero-roughness-gap mirror and glossy reflections.
#include "/fx/lib/MirrorSky.glsl"
#include "/fx/lib/DistantDepth.glsl"
#include "/fx/lib/RasterLighting.glsl"
#include "/lib/LightPropagationVolume.glsl"
#ifdef VOXEL_GLOBAL_REFLECTIONS
#include "/lib/VoxelGlobalReflection.glsl"
#endif

layout(local_size_x = 8, local_size_y = 8) in;

layout(rgba16f) uniform image2D colorimg0;
layout(rgba16f) uniform image2D colorimg4;
#if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR)

vec3 opaqueRadianceTexel(ivec2 px) { return texelFetch(colortex5, px, 0).rgb; }
#include "/fx/lib/OpaqueSurfaceFilter.glsl"

#include "/lib/ReflectionContinuation.glsl"
#endif

#include "/fx/lib/ReflectionHitReprojection.glsl"

layout(std430, binding = 3) coherent buffer ReflectionDispatch {
    uvec4 groups;
    uint count;
    uint screenCount;
    uint viewEpoch;
    int lastWorldTime;
    float lastRain;
    float lastWetness;
    ivec2 lastHeldItems;
    uint stationary;
    uvec2 resolution;
} reflectionDispatch;
layout(std430, binding = 4) coherent buffer ReflectionPixels {
    uint coordinates[];
} reflectionPixels;

#if REFLECTION_PHASE == REFLECTION_RESET || REFLECTION_PHASE == REFLECTION_TRACE_DISPATCH || REFLECTION_PHASE == REFLECTION_SCREEN_DISPATCH
const ivec3 workGroups = ivec3(1, 1, 1);
#endif
#ifdef LUMI_VGR_RECORD_TRACE
layout(std430, binding = 10) restrict writeonly buffer VoxelReflectionRecords {
    VoxelHitRecord records[];
} voxelRecords;
#elif defined(LUMI_VGR_RECORD_SHADE) || REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
layout(std430, binding = 10) restrict readonly buffer VoxelReflectionRecords {
    VoxelHitRecord records[];
} voxelRecords;
#endif

#if REFLECTION_PHASE == REFLECTION_CLASSIFY || defined(LUMI_VGR_RECORD_SHADE)
layout(rgba16f) uniform writeonly image2D scratchImg;
#endif
#if REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
layout(rgba16f) uniform image2D scratchImg;
#endif
#if REFLECTION_PHASE == REFLECTION_SCREEN_CLASSIFY || REFLECTION_PHASE == REFLECTION_COMBINE
uniform sampler2D scratchTex;
#endif

#if REFLECTION_PHASE == REFLECTION_CLASSIFY
shared uint localCount;
shared uint queueBase;

void classifyReflectionPixels() {
    uint lane = gl_LocalInvocationIndex;
    if (lane == 0u) localCount = 0u;
    barrier();
    ivec2 px = ivec2(gl_GlobalInvocationID.xy);
    ivec2 res = renderRes();
    uint listOffset = 0u;
    bool queue = false;
    if (all(lessThan(px, res)) && texelFetch(depthtex1, px, 0).r < 0.999999) {
        float roughness, f0;
        bool isHand;
        readGBufferSpecMask(px, roughness, f0, isHand);
        if (hasSpecularTrace(roughness, f0, isHand)) {
            queue = true;
            if (queue) listOffset = atomicAdd(localCount, 1u);
        }
    }
    barrier();
    if (lane == 0u && localCount > 0u) queueBase = atomicAdd(reflectionDispatch.count, localCount);
    barrier();
    if (queue) reflectionPixels.coordinates[queueBase + listOffset] = (uint(px.y) << 16u) | uint(px.x);
}
#endif

#if defined(LUMI_VGR_RECORD_TRACE) || defined(LUMI_VGR_RECORD_SHADE) || REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
void makeOpaqueReflectionRay(ivec2 px, out vec3 rayOrig, out vec3 direction, out float roughness, out bool isMirror, out float skyLight) {
    float depth = texelFetch(depthtex1, px, 0).r;
    GBufferMat mat = readGBuffer(px);
    vec2 uv = (vec2(px) + 0.5) * texelSize();
    vec3 viewPos = screenToView(vec3(uv, depth));
    vec3 worldPos = viewToWorld(viewPos);
    vec3 eyeToSurf = mat3(gbufferModelViewInverse) * viewPos;
    float camDist = length(eyeToSurf);
    vec3 viewDir = -eyeToSurf / max(camDist, 1e-4);
    mat.shadeNormal = fixGrazingShadeNormal(mat.shadeNormal, mat.geoNormal, viewDir);
    isMirror = usesMirrorDirection(mat.roughness);
    roughness = mat.roughness;
    skyLight = mat.skyLight;
    if (isMirror) {
        direction = reflect(-viewDir, mat.shadeNormal);
    } else {
        int samplingFrame = frameCounter;
        vec3 halfVector;
        direction = sampleGGXVNDF(viewDir, mat.shadeNormal, mat.roughness, sampleBlueNoiseRG(px, samplingFrame), halfVector);
    }
    direction = clampReflectionAboveGeo(direction, mat.geoNormal, viewDir);
    #if REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
        rayOrig = opaqueScreenOrigin(viewPos, mat.geoNormal);
    #else
        rayOrig = makeCornerSafeRayOrigin(worldPos, mat.geoNormal, viewDir, camDist);
    #endif
}
#endif

// Bit 31 is unused by valid pixel coordinates (height < 32768).
// Only non-unit transmission needs the original full-precision record.
const uint transmissionFlag = 0x80000000u;

#ifdef LUMI_VGR_RECORD_SHADE
vec4 shadeOpaqueVoxelRecord(ivec2 px, uint index, out bool enqueue, inout uint coord) {
    vec3 rayOrig, direction;
    float roughness, skyLight;
    bool isMirror;
    makeOpaqueReflectionRay(px, rayOrig, direction, roughness, isMirror, skyLight);
    VoxelHitRecord record = voxelRecords.records[index];
    TraceHit hit = resolveVoxelHitRecord(record, rayOrig, direction, roughness < 0.25 ? 0.0 : 1.0);
    bool resolved = hit.hit && hit.dist > 0.0;
    enqueue = !resolved && canContinueReflection(record);
    if (enqueue && any(notEqual(hit.throughput, vec3(1.0)))) coord = transmissionFlag | index;
    vec3 screenColor = vec3(0.0);
    float screenWeight = resolved ? reprojectReflectionHit(hit, direction, screenColor) : 0.0;
    float hitDist = hit.dist;
    vec3 color = screenColor;
    if (screenWeight < 0.999) {
        vec3 skyThroughput;
        vec3 voxelColor = shadeVoxelReflectionHit(hit, direction, roughness, hitDist, skyThroughput);
        if (maxOf(skyThroughput) > 0.0) {
            voxelColor += skyThroughput * reflectionSky(direction, isMirror, skyLight);
        }
        color = mix(voxelColor, screenColor, screenWeight);
    }
    return vec4(color, hitDist);
}
#endif

#if REFLECTION_PHASE == REFLECTION_SCREEN_CLASSIFY
shared uint screenLocalCount;
shared uint screenQueueBase;

void collectScreenFallbacks() {
    uint lane = gl_LocalInvocationIndex;
    if (lane == 0u) screenLocalCount = 0u;
    barrier();

    uint index = ((gl_WorkGroupID.y * gl_NumWorkGroups.x + gl_WorkGroupID.x) << 6u) + lane;
    uint coord = 0u;
    uint offset = 0u;
    bool add = false;
    if (index < reflectionDispatch.count) {
        coord = reflectionPixels.coordinates[index];
        ivec2 px = ivec2(int(coord & 65535u), int(coord >> 16u));
        vec4 staged = shadeOpaqueVoxelRecord(px, index, add, coord);
        imageStore(scratchImg, px, staged);
        if (add) offset = atomicAdd(screenLocalCount, 1u);
    }

    barrier();
    if (lane == 0u && screenLocalCount != 0u) screenQueueBase = atomicAdd(reflectionDispatch.screenCount, screenLocalCount);
    barrier();
    if (add) {
        uvec2 res = uvec2(renderRes());
        reflectionPixels.coordinates[res.x * res.y + screenQueueBase + offset] = coord;
    }
}
#endif

void main() {
    #if REFLECTION_PHASE == REFLECTION_RESET
        if (gl_LocalInvocationIndex == 0u) {
            reflectionDispatch.count = 0u;
            reflectionDispatch.screenCount = 0u;
        }
    #elif REFLECTION_PHASE == REFLECTION_CLASSIFY
        classifyReflectionPixels();
    #elif REFLECTION_PHASE == REFLECTION_SCREEN_CLASSIFY
        collectScreenFallbacks();
    #elif REFLECTION_PHASE == REFLECTION_TRACE_DISPATCH || REFLECTION_PHASE == REFLECTION_SCREEN_DISPATCH
        if (gl_LocalInvocationIndex == 0u) {
            #if REFLECTION_PHASE == REFLECTION_TRACE_DISPATCH
                uint count = reflectionDispatch.count;
            #else
                uint count = reflectionDispatch.screenCount;
            #endif
            uint tiles = (count + 63u) >> 6u;
            reflectionDispatch.groups = uvec4(max(1u, min(tiles, 256u)), max(1u, (tiles + 255u) >> 8u), 1u, 0u);
        }
    #else
    ivec2 res = ivec2(screenSize());
    #if REFLECTION_PHASE == REFLECTION_VOXEL_TRACE || REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
        uint index = ((gl_WorkGroupID.y * gl_NumWorkGroups.x + gl_WorkGroupID.x) << 6u) + gl_LocalInvocationIndex;
        #if REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
            if (index >= reflectionDispatch.screenCount) return;
            uint entry = reflectionPixels.coordinates[uint(res.x * res.y) + index];
            bool transmitted = (entry & transmissionFlag) != 0u;
            index = entry & ~transmissionFlag;
            uint coord = transmitted ? reflectionPixels.coordinates[index] : entry;
        #else
            if (index >= reflectionDispatch.count) return;
            uint coord = reflectionPixels.coordinates[index];
        #endif
        ivec2 px = ivec2(int(coord & 65535u), int(coord >> 16u));
    #else
        ivec2 px = ivec2(gl_GlobalInvocationID.xy);
        if (any(greaterThanEqual(px, res))) return;
    #endif

    #if defined(LUMI_VGR_RECORD_TRACE)
        vec3 rayOrig, direction;
        float roughness, skyLight;
        bool isMirror;
        makeOpaqueReflectionRay(px, rayOrig, direction, roughness, isMirror, skyLight);
        VoxelHitRecord hit = traceVoxelReflectionGeometry(rayOrig, direction, roughness, 128);
        voxelRecords.records[index] = hit;
    #elif REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
        vec3 viewOrigin, direction, screenColor;
        float roughness, skyLight, screenDist;
        bool isMirror;
        makeOpaqueReflectionRay(px, viewOrigin, direction, roughness, isMirror, skyLight);
        vec4 staged = imageLoad(scratchImg, px);
        float weight = traceReflectionScreenSegment(viewOrigin, direction, px, 0.025, screenColor, screenDist);
        if (transmitted && weight > 0.0) {
            applyReflectionTransmission(voxelRecords.records[index], screenDist, screenColor);
        }
        vec3 result = mix(staged.rgb, screenColor, weight);
        imageStore(scratchImg, px, vec4(result, weight > 0.5 ? screenDist : staged.w));
    #else
    float depth = texelFetch(depthtex1, px, 0).r;
    #if REFLECTION_PHASE == REFLECTION_COMBINE
        if (depth >= 0.999999) return;
        float roughness, f0Raw;
        bool isHand;
        readGBufferSpecMask(px, roughness, f0Raw, isHand);
        if (!hasSpecularTrace(roughness, f0Raw, isHand)) return;
    #endif

    GBufferMat mat = readGBuffer(px);
    vec2 uv = (vec2(px) + 0.5) * texelSize();
    vec3 viewPos = screenToView(vec3(uv, depth));
    vec3 worldPos = viewToWorld(viewPos);
    vec3 eyeToSurf = mat3(gbufferModelViewInverse) * viewPos;
    float camDist = length(eyeToSurf);
    vec3 viewDir = -eyeToSurf / max(camDist, 1e-4);
    mat.shadeNormal = fixGrazingShadeNormal(mat.shadeNormal, mat.geoNormal, viewDir);
    bool isMirror = usesMirrorDirection(mat.roughness);
    vec4 reflection = texelFetch(scratchTex, px, 0);
    vec3 specularGI = reflection.rgb;
    float specDist = reflection.w;
    float specClamp = (mat.roughness < 0.12) ? 32.0 : 12.0;
    specularGI = min(max(specularGI, vec3(0.0)), vec3(specClamp));
    if (any(isnan(specularGI)) || any(isinf(specularGI))) specularGI = vec3(0.0);

    vec4 c4 = imageLoad(colorimg4, px);
    imageStore(colorimg4, px, vec4(c4.rgb, specDist));

    #if DEBUG_VIEW == 3
        imageStore(colorimg0, px, vec4(specularGI, 1.0));
        return;
    #endif

    vec3 F0_rgb = evalLabPBRF0(mat.f0, mat.albedo);
    bool isMetal = isLabPBRMetal(mat.f0);
    float NdotV = max(dot(mat.shadeNormal, viewDir), 1e-4);
    vec3 envBrdf = evalEnvBRDF(F0_rgb, NdotV, mat.roughness);
    float specTraceFade = specularTraceWeight(mat.roughness, isMetal);
    float specOcc = saturate(pow(NdotV + mat.ao, exp2(-16.0 * mat.roughness - 1.0)) - 1.0 + mat.ao);

    vec3 apTrans = (isEyeInWater == 0) ? evalAerialTransmittance(worldPos, -viewDir, mat.skyLight) : vec3(1.0);

    vec3 base = imageLoad(colorimg0, px).rgb;
    vec3 outLit = base + specularGI * (specTraceFade * envBrdf * specOcc * apTrans);
    imageStore(colorimg0, px, vec4(min(outLit, vec3(65504.0)), 1.0));
    #endif // LUMI_VGR_RECORD_TRACE
    #endif
}
