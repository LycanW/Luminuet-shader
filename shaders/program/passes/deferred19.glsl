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
    ScreenReflectionHit hit = traceScreenPyramid(viewPos, viewR, originPx, 0.025, false);
    hitDist = hit.distance;
#ifdef VOXEL_GLOBAL_REFLECTIONS
    const bool voxelFallback = true;
#else
    const bool voxelFallback = false;
#endif
    return sampleScreenReflection(hit, viewPos, viewR, voxelFallback, false, hitCol);
}
#endif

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
    #ifdef SPECULAR_SSR
        vec3 viewGeoN = normalize(mat3(gbufferModelView) * mat.geoNormal);
        vec3 viewR = normalize(mat3(gbufferModelView) * reflDir);
        vec3 traceOrigin = viewPos + viewGeoN * clamp(0.012 + (-viewPos.z) * 0.001, 0.012, 0.06);
        ssrWeight = traceOpaqueSSR(px, traceOrigin, viewR, ssrCol, hitDist);
    #endif

    vec3 specularGI = ssrCol;
    float specDist = hitDist;
    if (ssrWeight < 0.999) {
        vec3 fallbackCol;
        float fallbackDist = 1000.0;
        #ifdef VOXEL_GLOBAL_REFLECTIONS
            vec3 rayOrig = makeCornerSafeRayOrigin(worldPos, mat.geoNormal, viewDir, camDist);
            vec3 skyThroughput;
            vec3 vgrCol = traceVoxelGlobalReflection(rayOrig, reflDir, mat.roughness, 128, fallbackDist, skyThroughput);
            if (maxOf(skyThroughput) > 0.0) {
                #ifdef LUMITHOS_END
                    vec3 skyCol = opaqueReflectionSky(reflDir, isMirror, true);
                #else
                    vec3 skyCol = opaqueReflectionSky(reflDir, isMirror, isMirror);
                #endif
                vgrCol += skyThroughput * skyCol;
            }
            fallbackCol = vgrCol;
        #else
            // Outdoor sky fallback uses sharp on-screen sky + 1536x512 cloud cache;
            // enclosed interiors smoothly fall back to local block-light ambient.
            float skyMask = smoothstep(0.02, 0.40, mat.skyLight);
            vec3 skyFallback = vec3(0.0);
            if (skyMask > 1e-4) {
                #ifdef LUMITHOS_END
                    skyFallback = opaqueReflectionSky(reflDir, isMirror, true);
                #else
                    skyFallback = opaqueReflectionSky(reflDir, isMirror, isMirror);
                #endif
            }
            vec3 indoorFallback = lpvBlockLighting(worldPos, mat.geoNormal, mat.shadeNormal, rasterBlockLighting(mat.blockLight)) * 0.5;
            fallbackCol = mix(indoorFallback, skyFallback, skyMask);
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
}
