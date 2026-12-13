// Pass: Opaque Hi-Z Screen-Space Reflections & Sharp Sky/Cloud Reflection Combine (Luminuet)
// Runs immediately after deferred18 (current-frame depth hierarchy in lightGuideTex) and
// deferred15 (1536x512 angular cloud cache), using current-frame colortex5 & prevGuideTex
// for zero-reprojection-lag, zero-roughness-gap mirror and glossy reflections.
#include "/fx/lib/MirrorSky.glsl"
#include "/fx/lib/DistantDepth.glsl"
#include "/fx/lib/RasterLighting.glsl"
#include "/lib/LightPropagationVolume.glsl"
#ifdef VOXEL_GLOBAL_REFLECTIONS
#ifdef SPECULAR_SSR
#define LUMI_VGR_INLINE
#define LUMI_VGR_RECORD_TRACE
#endif
#include "/lib/VoxelGlobalReflection.glsl"
#endif

layout(local_size_x = 8, local_size_y = 8) in;

#ifdef LUMI_SCREEN_TRACE
layout(rgba16f) uniform writeonly image2D scratchImg;
#elif defined(LUMI_SCREEN_RESOLVE)
uniform sampler2D scratchTex;
#endif
layout(rgba16f) uniform image2D colorimg0;
layout(rgba16f) uniform image2D colorimg4;
#if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR)

vec3 opaqueRadianceTexel(ivec2 px) { return texelFetch(colortex5, px, 0).rgb; }
#include "/fx/lib/OpaqueSurfaceFilter.glsl"

#ifdef VOXEL_GLOBAL_REFLECTIONS
#include "/fx/lib/ReflectionHitReprojection.glsl"
#include "/lib/ReflectionContinuation.glsl"
#endif
#endif

void main() {
    #if !defined(SPECULAR_REFLECTIONS) || (DEBUG_VIEW != 0 && DEBUG_VIEW != 3)
        return;
    #else
    ivec2 px = ivec2(gl_GlobalInvocationID.xy);
    ivec2 res = ivec2(screenSize());
    if (any(greaterThanEqual(px, res))) return;

    float depth = texelFetch(depthtex1, px, 0).r;
    if (depth >= 0.999999) return;

    float roughness, f0Raw;
    bool isHand;
    readGBufferSpecMask(px, roughness, f0Raw, isHand);
    if (!hasSpecularTrace(roughness, f0Raw, isHand)) return;

    GBufferMat mat = readGBuffer(px);
    vec2 uv = (vec2(px) + 0.5) * texelSize();
    vec3 viewPos = screenToView(vec3(uv, depth));
    vec3 worldPos = viewToWorld(viewPos);
    vec3 eyeToSurf = mat3(gbufferModelViewInverse) * viewPos;
    float camDist = length(eyeToSurf);
    vec3 viewDir = -eyeToSurf / max(camDist, 1e-4);

    mat.shadeNormal = fixGrazingShadeNormal(mat.shadeNormal, mat.geoNormal, viewDir);

    bool isMirror = usesMirrorDirection(mat.roughness);
    vec3 reflDir;
    if (isMirror) {
        reflDir = reflect(-viewDir, mat.shadeNormal);
    } else {
        vec3 H;
        reflDir = sampleGGXVNDF(viewDir, mat.shadeNormal, mat.roughness, sampleBlueNoiseRG(px, frameCounter), H);
    }
    reflDir = clampReflectionAboveGeo(reflDir, mat.geoNormal, viewDir);

    vec3 ssrCol = vec3(0.0);
    float hitDist = 1000.0;
    float ssrWeight = 0.0;
    #ifdef LUMI_SCREEN_RESOLVE
        vec4 staged = texelFetch(scratchTex, px, 0);
        ssrCol = staged.rgb;
        ssrWeight = staged.w;
        hitDist = imageLoad(colorimg4, px).w;
    #elif defined(VOXEL_GLOBAL_REFLECTIONS)
        vec3 rayOrig = makeCornerSafeRayOrigin(worldPos, mat.geoNormal, viewDir, camDist);
        #ifdef SPECULAR_SSR
            VoxelHitRecord record = traceVoxelReflectionGeometry(rayOrig, reflDir, mat.roughness, 128);
            TraceHit hit = resolveVoxelHitRecord(record, rayOrig, reflDir, mat.roughness < 0.25 ? 0.0 : 1.0);
            if (hit.hit && hit.dist > 0.0) {
                hitDist = hit.dist;
                ssrWeight = reprojectReflectionHit(hit, reflDir, ssrCol);
            } else if (canContinueReflection(record)) {
                ssrWeight = continueReflection(record, opaqueScreenOrigin(viewPos, mat.geoNormal), reflDir, px, 0.025, ssrCol, hitDist);
            }
        #else
            TraceHit hit = traceVoxelReflectionGeometry(rayOrig, reflDir, mat.roughness, 128);
        #endif
    #elif defined(SPECULAR_SSR)
        vec3 viewGeoN = normalize(mat3(gbufferModelView) * mat.geoNormal);
        vec3 viewR = normalize(mat3(gbufferModelView) * reflDir);
        vec3 traceOrigin = viewPos + viewGeoN * clamp(0.012 + (-viewPos.z) * 0.001, 0.012, 0.06);
        ScreenReflectionHit hit = traceScreenPyramid(traceOrigin, viewR, px, 0.025);
        hitDist = hit.distance;
        ssrWeight = sampleScreenReflection(hit, traceOrigin, viewR, false, false, ssrCol);
    #endif

    #ifdef LUMI_SCREEN_TRACE
        imageStore(scratchImg, px, vec4(ssrCol, ssrWeight));
        imageStore(colorimg4, px, vec4(imageLoad(colorimg4, px).rgb, hitDist));
    #else
    vec3 specularGI = ssrCol;
    float specDist = hitDist;
    if (ssrWeight < 0.999) {
        vec3 fallbackCol;
        float fallbackDist = 1000.0;
        #ifdef VOXEL_GLOBAL_REFLECTIONS
            vec3 skyThroughput;
            vec3 vgrCol = shadeVoxelReflectionHit(hit, reflDir, mat.roughness, fallbackDist, skyThroughput);
            if (maxOf(skyThroughput) > 0.0) {
                vgrCol += skyThroughput * reflectionSky(reflDir, isMirror, mat.skyLight);
            }
            fallbackCol = vgrCol;
        #else
            // Outdoor sky fallback uses sharp on-screen sky + 1536x512 cloud cache;
            // enclosed interiors smoothly fall back to local block-light ambient.
            float skyMask = reflectionSkyVisibility(mat.skyLight);
            vec3 skyFallback = sampleReflectionSky(reflDir, isMirror, true, skyMask);
            vec3 indoorFallback = lpvBlockLighting(worldPos, mat.geoNormal, mat.shadeNormal, rasterBlockLighting(mat.blockLight)) * 0.5;
            fallbackCol = indoorFallback * (1.0 - skyMask) + skyFallback;
        #endif
        specularGI = mix(fallbackCol, ssrCol, ssrWeight);
        specDist = (ssrWeight > 0.5) ? hitDist : fallbackDist;
    }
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
    #endif
}
