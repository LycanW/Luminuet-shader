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
// Runs immediately after deferred18 (4x4 & 16x16 linear depth pyramid in lightGuideTex) and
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
#include "/fx/lib/ScreenReflectionTrace.glsl"
#if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR)

vec3 opaqueRadianceTexel(ivec2 px) { return texelFetch(colortex5, px, 0).rgb; }
#include "/fx/lib/OpaqueSurfaceFilter.glsl"

// Front-to-back Hi-Z ray/plane screen-space reflection tracer on current-frame opaque geometry.
float traceOpaqueSSR(ivec2 originPx, vec3 viewPos, vec3 viewR, out vec3 hitCol, out float hitDist) {
    ScreenReflectionHit hit = traceScreenPyramid(viewPos, viewR, originPx, 0.025, true);
    hitDist = hit.distance;
#ifdef VOXEL_GLOBAL_REFLECTIONS
    const bool voxelFallback = true;
#else
    const bool voxelFallback = false;
#endif
    return sampleScreenReflection(hit, viewPos, viewR, voxelFallback, false, hitCol);
}
#endif

#include "/fx/lib/ReflectionHitReprojection.glsl"

// Reuses unobstructed current-frame on-screen sky/clouds when inside the frustum,
// and falls back to the 1536x512 paged cloud cache via evalMirrorSky elsewhere.
vec3 opaqueReflectionSky(vec3 dir, bool useMirrorCache, bool includeDisc) {
    vec3 screenSky = vec3(0.0);
    float coverage = 0.0;
    #if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR)
        if (useMirrorCache) {
            vec4 clip = gbufferProjection * vec4(mat3(gbufferModelView) * dir, 0.0);
            if (clip.w > 1e-5) {
                vec2 uv = 0.5 + 0.5 * (clip.xy / clip.w + currentTaaJitterNdc());
                vec2 res = screenSize();
                vec2 pos = uv * res - 0.5;
                ivec2 p = ivec2(floor(pos));
                if (all(greaterThanEqual(p, ivec2(0))) && all(lessThan(p + 1, ivec2(res)))) {
                    vec2 edge = min(pos, res - 1.0 - pos);
                    float edgeFade = smoothstep(0.0, 4.0, min(edge.x, edge.y));
                    vec2 f = fract(pos);
                    ivec2 guideOffset = prevGuideOffset(frameCounter);
                    for (int i = 0; i < 4; ++i) {
                        ivec2 corner = ivec2(i & 1, i >> 1);
                        ivec2 q = p + corner;
                        if (texelFetch(prevGuideTex, q + guideOffset, 0).w != 0.0) continue;
                        vec2 w = mix(1.0 - f, f, vec2(corner));
                        float weight = edgeFade * w.x * w.y;
                        screenSky += weight * texelFetch(colortex5, q, 0).rgb;
                        coverage += weight;
                    }
                    if (coverage >= 0.99999) return screenSky;
                }
            }
        }
    #endif
    return screenSky + (1.0 - coverage) * evalMirrorSkyEx(dir, useMirrorCache, includeDisc);
}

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
#elif defined(LUMI_VGR_RECORD_SHADE)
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

#if defined(LUMI_VGR_RECORD_TRACE) || defined(LUMI_VGR_RECORD_SHADE)
void makeOpaqueVoxelRay(ivec2 px, out vec3 rayOrig, out vec3 direction, out float roughness, out bool isMirror) {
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
    if (isMirror) {
        direction = reflect(-viewDir, mat.shadeNormal);
    } else {
        int samplingFrame = frameCounter;
        vec3 halfVector;
        direction = sampleGGXVNDF(viewDir, mat.shadeNormal, mat.roughness, sampleBlueNoiseRG(px, samplingFrame), halfVector);
    }
    direction = clampReflectionAboveGeo(direction, mat.geoNormal, viewDir);
    rayOrig = makeCornerSafeRayOrigin(worldPos, mat.geoNormal, viewDir, camDist);
}
#endif

#ifdef LUMI_VGR_RECORD_SHADE
vec4 shadeOpaqueVoxelRecord(ivec2 px, uint index) {
    vec3 rayOrig, direction;
    float roughness;
    bool isMirror;
    makeOpaqueVoxelRay(px, rayOrig, direction, roughness, isMirror);
    VoxelHitRecord record = voxelRecords.records[index];
    TraceHit hit = resolveVoxelHitRecord(record, rayOrig, direction, roughness < 0.25 ? 0.0 : 1.0);
    ivec3 originCell = ivec3(floor(worldToVoxelPos(rayOrig)));
    bool resolved = hit.hit && hit.dist > 0.0;
    vec3 screenColor = vec3(0.0);
    float screenWeight = resolved ? reprojectReflectionHit(hit, direction, screenColor) : 0.0;
    float hitDist = hit.dist;
    vec3 color = screenColor;
    if (screenWeight < 0.999) {
        vec3 skyThroughput;
        vec3 voxelColor = shadeVoxelReflectionHit(hit, direction, roughness, hitDist, skyThroughput);
        if (maxOf(skyThroughput) > 0.0) {
            #ifdef LUMITHOS_END
                voxelColor += skyThroughput * opaqueReflectionSky(direction, isMirror, true);
            #else
                voxelColor += skyThroughput * opaqueReflectionSky(direction, isMirror, isMirror);
            #endif
        }
        color = mix(voxelColor, screenColor, screenWeight);
    }
    return vec4(color, resolved ? hitDist : -(hitDist + 1.0));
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
        vec4 staged = shadeOpaqueVoxelRecord(px, index);
        imageStore(scratchImg, px, staged);
        add = staged.w < 0.0;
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
            uint offset = uint(res.x) * uint(res.y);
        #else
            if (index >= reflectionDispatch.count) return;
            const uint offset = 0u;
        #endif
        uint coord = reflectionPixels.coordinates[offset + index];
        ivec2 px = ivec2(int(coord & 65535u), int(coord >> 16u));
    #else
        ivec2 px = ivec2(gl_GlobalInvocationID.xy);
        if (any(greaterThanEqual(px, res))) return;
    #endif

    #if REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
        vec4 staged = imageLoad(scratchImg, px);
        if (staged.w >= 0.0) return;
    #endif
    #if defined(LUMI_VGR_RECORD_TRACE)
        vec3 rayOrig, direction;
        float roughness;
        bool isMirror;
        makeOpaqueVoxelRay(px, rayOrig, direction, roughness, isMirror);
        VoxelHitRecord hit = traceVoxelReflectionGeometry(rayOrig, direction, roughness, 128);
        voxelRecords.records[index] = hit;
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
    float specDist;
    vec3 specularGI;
    #if REFLECTION_PHASE == REFLECTION_SCREEN_TRACE
        vec3 direction;
        if (isMirror) {
            direction = reflect(-viewDir, mat.shadeNormal);
        } else {
            int samplingFrame = frameCounter;
            vec3 halfVector;
            direction = sampleGGXVNDF(viewDir, mat.shadeNormal, mat.roughness, sampleBlueNoiseRG(px, samplingFrame), halfVector);
        }
        direction = clampReflectionAboveGeo(direction, mat.geoNormal, viewDir);
        vec3 viewNormal = normalize(mat3(gbufferModelView) * mat.geoNormal);
        vec3 viewR = normalize(mat3(gbufferModelView) * direction);
        vec3 origin = viewPos + viewNormal * clamp(0.012 + (-viewPos.z) * 0.001, 0.012, 0.06);
        vec3 screenColor;
        float screenDist;
        float weight = traceOpaqueSSR(px, origin, viewR, screenColor, screenDist);
        vec3 result = mix(staged.rgb, screenColor, weight);
        float distance = weight > 0.5 ? screenDist : -staged.w - 1.0;
        imageStore(scratchImg, px, vec4(result, distance));
    #else
            vec4 reflection = texelFetch(scratchTex, px, 0);
        specularGI = reflection.rgb;
        specDist = reflection.w;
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
    #endif
    #endif // LUMI_VGR_RECORD_TRACE
    #endif
}
