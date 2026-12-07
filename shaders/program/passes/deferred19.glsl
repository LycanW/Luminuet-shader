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
uniform sampler2D prevGuideTex;
#if defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR)
uniform sampler2D lightGuideTex;

vec3 opaqueRadianceTexel(ivec2 px) { return texelFetch(colortex5, px, 0).rgb; }
#include "/fx/lib/OpaqueSurfaceFilter.glsl"

// Front-to-back Hi-Z ray/plane screen-space reflection tracer on current-frame opaque geometry.
float traceOpaqueSSR(ivec2 originPx, vec3 viewPos, vec3 viewR, out vec3 hitCol, out float hitDist) {
    hitCol = vec3(0.0);
    hitDist = 0.0;
    float farZ = far;
    #ifdef LOD_MOD_ACTIVE
        farZ = max(farZ, lodFarPlane());
    #endif
    float maxDist = 2.0 * farZ;
    if (viewR.z > 1e-5) maxDist = min(maxDist, (-near * 1.01 - viewPos.z) / viewR.z);
    if (viewR.z < -1e-5) maxDist = min(maxDist, (-farZ - viewPos.z) / viewR.z);
    if (maxDist <= 0.03 || -viewPos.z <= 0.0) return 0.0;

    vec2 res = screenSize();
    vec3 endView = viewPos + viewR * maxDist;
    vec2 start = viewToScreen(viewPos).xy * res;
    vec2 delta = viewToScreen(endView).xy * res - start;
    float span = max(1.0, max(abs(delta.x), abs(delta.y)));
    vec2 stepPx = delta / span;
    vec2 forward = vec2(greaterThanEqual(stepPx, vec2(0.0)));
    vec2 invStep = (2.0 * forward - 1.0) / max(abs(stepPx), vec2(1e-12));
    vec2 entry = (mix(res, vec2(0.0), forward) - start) * invStep;
    vec2 exit = (forward * res - start) * invStep;
    float t = max(0.0, max(entry.x, entry.y));
    float limit = min(span, min(exit.x, exit.y));
    float invZ0 = 1.0 / -viewPos.z;
    float invZ1 = 1.0 / -endView.z;
    float invZSlope = (invZ1 - invZ0) / span;
    float travelSlope = maxDist * invZ1 / span;
    float cone = max(2.0 / (res.x * abs(gbufferProjection[0][0])), 2.0 / (res.y * abs(gbufferProjection[1][1])));
    ivec2 lastPx = ivec2(res) - 1;
    ivec2 guideOffset = prevGuideOffset(frameCounter);
    vec2 boundaryBias = sign(stepPx) * max(vec2(0.0005), 2e-7 * res);
    int level = 4;
    float bestError = 1.0;
    ivec2 hitPx = ivec2(0);
    float hitThickness = 0.0;
    for (int visit = 0; visit < 256 && t < limit; ++visit) {
        ivec2 px = clamp(ivec2(floor(start + stepPx * t + boundaryBias)), ivec2(0), lastPx);
        ivec2 cell = (px >> level) << level;
        vec2 boundary = vec2(cell) + forward * float(1 << level);
        vec2 crossing = (boundary - start) * invStep;
        float nextT = min(limit, min(crossing.x, crossing.y));
        float lo = max(0.0, t - 1.0);
        float hi = min(limit, nextT + 1.0);
        float z0 = 1.0 / (invZ0 + invZSlope * lo);
        float z1 = 1.0 / (invZ0 + invZSlope * hi);
        vec2 bounds;
        vec4 guide;
        if (level == 0) {
            guide = texelFetch(prevGuideTex, px + guideOffset, 0);
            bounds = guide.ww;
        } else {
            vec4 tile = texelFetch(lightGuideTex, cell >> 2, 0);
            bounds = level == 4 ? tile.zw : tile.xy;
        }
        float thickness = clamp(0.035 + bounds.y * cone * 1.5, 0.035, 1.5);
        if (bounds.y > 0.0 && min(z0, z1) <= bounds.y + thickness && max(z0, z1) >= bounds.x - thickness) {
            if (level > 0) {
                level -= 2;
                continue;
            }
            if (px != originPx) {
                vec3 eyeRay = screenToView(vec3((vec2(px) + 0.5) / res, 0.5));
                vec3 surface = eyeRay * (guide.w / -eyeRay.z);
                vec3 N = mat3(gbufferModelView) * unpackNormal16(uint(guide.x) & 65535u);
                if (dot(N, eyeRay) > 0.0) N = -N;
                float facing = -dot(N, viewR);
                float first = max(0.025, travelSlope * lo * z0);
                float last = travelSlope * hi * z1;
                if (facing > 1e-4 && last >= first) {
                    float plane = dot(viewPos - surface, N);
                    float dist = clamp(plane / facing, first, last);
                    float error = abs(plane - dist * facing) / thickness;
                    if (error < bestError) {
                        vec3 point = viewPos + viewR * dist;
                        vec2 pos = viewToScreen(point).xy * res;
                        ivec2 projected = clamp(ivec2(floor(pos)), ivec2(0), lastPx);
                        float maxDepthGap = max(0.35, thickness * 3.0);
                        if (abs(guide.w + point.z) > maxDepthGap) {
                            error = 1.0;
                        } else if (projected != px) {
                            vec4 adjacent = texelFetch(prevGuideTex, projected + guideOffset, 0);
                            vec3 adjN = mat3(gbufferModelView) * unpackNormal16(uint(adjacent.x) & 65535u);
                            if (dot(adjN, point) > 0.0) adjN = -adjN;
                            float depthGap = abs(adjacent.w + point.z);
                            float planeGap = depthGap * abs(dot(adjN, point / -point.z));
                            // Extrapolate into a neighbor only when it lies on the same surface plane.
                            if (adjacent.w <= 0.0 || dot(adjN, N) < 0.85 || depthGap > maxDepthGap || planeGap > thickness)
                                error = 1.0;
                            else
                                error = max(error, 0.01);
                        }
                        if (error < bestError) {
                            bestError = error;
                            hitPx = px;
                            hitDist = dist;
                            hitThickness = thickness;
                            if (error <= 0.0001) break;
                            if (error <= 0.65) limit = min(limit, nextT + 2.0);
                        }
                    }
                }
            }
        }
        t = nextT;
        ivec2 nextPx = ivec2(floor(start + stepPx * t + boundaryBias));
        ivec2 changed = nextPx ^ px;
        int boundaryBits = changed.x | changed.y;
        if (boundaryBits >= 16) level = 4;
        else if (boundaryBits >= 4) level = max(level, 2);
    }
    if (bestError >= 1.0) return 0.0;
    vec4 hitGuide = texelFetch(prevGuideTex, hitPx + guideOffset, 0);
    vec3 hitPoint = viewPos + viewR * hitDist;
    vec2 uv = viewToScreen(hitPoint).xy;
    vec2 edge = min(uv, 1.0 - uv);
    float ssrConf = smoothstep(0.0, 0.025, min(edge.x, edge.y)) * (1.0 - smoothstep(0.65, 1.0, bestError));
    #ifdef VOXEL_GLOBAL_REFLECTIONS
    {
        // Inside the voxel volume, VGR provides full-resolution atlas textures at any angle.
        // Hand off grazing or heavily magnified SSR hits to VGR so stretched screen pixels
        // never override sharp world-space reflections; beyond the voxel volume, keep SSR.
        vec3 hitVoxelOffset = abs(worldToVoxelPos(viewToWorld(hitPoint)) - vec3(VOXEL_RES_XZ * 0.5, VOXEL_RES_Y * 0.5, VOXEL_RES_XZ * 0.5));
        float vgrCovXZ = 1.0 - smoothstep(float(VOXEL_RES_XZ) * 0.5 - 10.0, float(VOXEL_RES_XZ) * 0.5 - 2.0, max(hitVoxelOffset.x, hitVoxelOffset.z));
        float vgrCovY  = 1.0 - smoothstep(float(VOXEL_RES_Y)  * 0.5 - 8.0,  float(VOXEL_RES_Y)  * 0.5 - 2.0, hitVoxelOffset.y);
        float vgrCoverage = vgrCovXZ * vgrCovY;
        if (vgrCoverage > 0.0) {
            vec3 hitN = mat3(gbufferModelView) * unpackNormal16(uint(hitGuide.x) & 65535u);
            if (dot(hitN, hitPoint) > 0.0) hitN = -hitN;
            float ndotE = abs(dot(hitN, normalize(hitPoint)));
            float ndotR = max(-dot(hitN, viewR), 0.0);
            float stretch = (length(hitPoint) * ndotR) / max((length(viewPos) + hitDist) * max(ndotE, 1e-4), 1e-4);
            float grazingOk = smoothstep(0.22, 0.42, ndotE);
            float stretchOk = 1.0 - smoothstep(1.10, 1.75, stretch);
            ssrConf *= mix(1.0, grazingOk * stretchOk, vgrCoverage);
        }
    }
    #endif
    if (ssrConf <= 1e-4) return 0.0;
    hitCol = filteredOpaqueSurface(hitPx, uv * res, hitGuide, hitThickness, guideOffset, lastPx, false);
    if (any(isnan(hitCol)) || any(isinf(hitCol))) {
        hitCol = vec3(0.0);
        return 0.0;
    }
    return ssrConf;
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

    vec3 reflDir;
    if (usesMirrorDirection(mat.roughness)) {
        reflDir = reflect(-viewDir, mat.shadeNormal);
    } else {
        // Keep the glossy cone compact so FSR 3.1 TAAU resolves smooth highlights without sparkle.
        float coneRough = clamp(mat.roughness * 0.50, 0.04, 0.32);
        vec3 H;
        reflDir = sampleGGXVNDF(viewDir, mat.shadeNormal, coneRough, sampleBlueNoiseRG(px, frameCounter), H);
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
        bool isMirror = usesMirrorDirection(mat.roughness);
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
    float specTraceFade = isMetal ? 1.0 : smoothstep(SPECULAR_ROUGH_CUTOFF, 0.50, mat.roughness);
    float specOcc = saturate(pow(NdotV + mat.ao, exp2(-16.0 * mat.roughness - 1.0)) - 1.0 + mat.ao);

    vec3 apTrans = (isEyeInWater == 0) ? evalAerialTransmittance(worldPos, -viewDir, mat.skyLight) : vec3(1.0);

    vec3 base = imageLoad(colorimg0, px).rgb;
    vec3 outLit = base + specularGI * (specTraceFade * envBrdf * specOcc * apTrans);
    imageStore(colorimg0, px, vec4(outLit, 1.0));
    #endif
}
