#ifndef LIB_SCREEN_REFLECTION_TRACE_GLSL
#define LIB_SCREEN_REFLECTION_TRACE_GLSL

#include "/fx/lib/DistantDepth.glsl"

#include "/fx/lib/CompactGuide.glsl"

struct ScreenReflectionHit {
    ivec2 pixel;
    float distance;
    float thickness;
    float error;
    vec4 guide;
};

float screenPlaneOffset(vec3 point, vec3 surface, vec3 normal) {
    return dot(point - surface, normal);
}

// The current-frame pyramid accepts samples on the tolerance boundary.
// Matches to a previous-frame guide use strict depth and normal tolerances.
bool screenDepthMatches(float depth, float error, float tolerance) {
    #ifdef LUMI_SSR_SAMPLE_DEPTH
        return depth > 0.0 && error < tolerance;
    #else
        return !(depth <= 0.0 || error > tolerance);
    #endif
}

bool screenNormalMatches(float agreement, float tolerance) {
    #ifdef LUMI_SSR_SAMPLE_DEPTH
        return agreement > tolerance;
    #else
        return !(agreement < tolerance);
    #endif
}

#ifdef LUMI_SSR_SAMPLE_DEPTH
#include "/fx/lib/Reprojection.glsl"

float screenTap(vec3 start, vec3 stepRay, float tap, vec2 res, ivec2 last) {
    ivec2 px = clamp(ivec2((start.xy + stepRay.xy * tap) * res), ivec2(0), last);
    return texelFetch(depthtex1, px, 0).r;
}

bool behindScreenDepth(vec3 p, vec2 res, ivec2 last) {
    float d = texelFetch(depthtex1, clamp(ivec2(p.xy * res), ivec2(0), last), 0).r;
    return d < 0.999999 && p.z > d;
}

bool screenSpaceTrace(vec3 viewPos, vec3 worldDir, int depthSamples, float dither, float minDist,
                      out vec2 prevHitUV, out float hitDist, out ivec3 hitVoxel, out ivec2 hitPixel) {
    prevHitUV = vec2(-1.0);
    hitDist = 0.0;
    hitVoxel = ivec3(-1);
    hitPixel = ivec2(-1);
    vec3 viewDir = normalize(mat3(gbufferModelView) * worldDir);
    vec2 res = screenSize();
    if (viewDir.z > 0.92) return false; // pointing back toward camera

    vec4 clipOrigin = gbufferProjection * vec4(viewPos, 1.0);
    if (clipOrigin.w <= 0.0) return false;
    vec4 clipDir = gbufferProjection * vec4(viewDir, 0.0);
    vec3 ndc = clipOrigin.xyz / clipOrigin.w;
    vec3 rayDelta = clipDir.xyz - ndc * clipDir.w;
    #ifdef TAA_ENABLED
        ndc.xy += currentTaaJitterNdc();
    #endif
    vec3 rayStart = ndc * 0.5 + 0.5;

    // The projected ray exits at the first screen edge or near/far depth plane.
    vec3 toEdge = mix(rayStart, 1.0 - rayStart, greaterThan(rayDelta, vec3(0.0)));
    vec3 exitT = mix(vec3(1e20), toEdge / max(abs(rayDelta), vec3(1e-20)), notEqual(rayDelta, vec3(0.0)));
    rayDelta *= max(0.0, minOf(exitT));
    if (max(abs(rayDelta.x), abs(rayDelta.y)) < 0.002) return false;

    float tapSpan = float(depthSamples) + max(dither - 0.5, 0.0) + 0.001;
    vec3 rayStep = rayDelta / tapSpan;
    ivec2 maxPx = ivec2(res) - 1;

    // Issue independent depth reads in groups of four. Keep all crossing
    // brackets in order so a rejected foreground tap never hides a later hit.
    float previous = -viewPos.z;
    for (int i = 0; i < depthSamples; i += 4) {
        vec4 taps = float(i) + dither + vec4(0.5, 1.5, 2.5, 3.5);
        vec4 rayZ = rayStart.z + rayStep.z * taps;
        vec4 scene = vec4(screenTap(rayStart, rayStep, taps.x, res, maxPx),
                          screenTap(rayStart, rayStep, taps.y, res, maxPx),
                          screenTap(rayStart, rayStep, taps.z, res, maxPx),
                          screenTap(rayStart, rayStep, taps.w, res, maxPx));
        vec4 z = vec4(linearizeDepth(rayZ.x), linearizeDepth(rayZ.y),
                      linearizeDepth(rayZ.z), linearizeDepth(rayZ.w));
        vec4 prev = vec4(previous, z.xyz);
        previous = z.w;
        if (!any(greaterThan(rayZ, scene))) continue;
        vec4 surface = vec4(linearizeDepth(scene.x), linearizeDepth(scene.y),
                            linearizeDepth(scene.z), linearizeDepth(scene.w));
        vec4 bracket = max(vec4(0.10), abs(z - prev) * 1.15);
        vec4 gap = z - surface;
        bvec4 crossZ = greaterThan(min(min(rayZ - scene, vec4(0.999999) - scene),
                                       min(gap, bracket - gap)), vec4(0.0));
        ivec4 flags = ivec4(crossZ) * ivec4(lessThanEqual(prev, surface + 0.03)) * ivec4(1, 2, 4, 8);
        int mask = flags.x | flags.y | flags.z | flags.w;
        while (mask != 0) {
            int lane = findLSB(mask);
            mask &= mask - 1;
            if (i + lane >= depthSamples) break;
            float tap = taps[lane];
            vec3 b = rayStart + rayStep * tap;
            if (any(lessThan(b, vec3(0.0))) || any(greaterThanEqual(b, vec3(1.0))) || b.z <= 0.0)
                return false;
            ivec2 px = clamp(ivec2(b.xy * res), ivec2(0), maxPx);
            if ((texelFetch(colortex1, px, 0).g & (1u << 24u)) != 0u) continue;
            vec3 a = i + lane == 0 ? rayStart : rayStart + rayStep * (tap - 1.0);
            // Two bisections per round. The first midpoint selects which
            // quarter tap to use, preserving the binary search at depth edges.
            for (int k = 0; k < 3; ++k) {
                vec3 m = 0.5 * (a + b);
                vec3 l = 0.5 * (a + m);
                vec3 r = 0.5 * (m + b);
                bool left = behindScreenDepth(l, res, maxPx);
                bool mid = behindScreenDepth(m, res, maxPx);
                bool right = behindScreenDepth(r, res, maxPx);
                a = mid ? (left ? a : l) : (right ? m : r);
                b = mid ? (left ? l : m) : (right ? r : b);
            }

            ivec2 bpx = clamp(ivec2(b.xy * res), ivec2(0), maxPx);
            float bd = texelFetch(depthtex1, bpx, 0).r;
            uint bw1 = texelFetch(colortex1, bpx, 0).g;
            if (bd < 0.999999 && (((bw1 >> 24u) & 1u) == 0u)) {
                vec3 hitGeoN, hitShadeN;
                readGBufferNormals(bpx, hitGeoN, hitShadeN);
                if (dot(hitGeoN, worldDir) < -0.02) {
                    vec3 bRayView = screenToView(b);
                    vec3 bHitView = screenToView(vec3(b.xy, bd));
                    vec3 hitViewGeoN = normalize(mat3(gbufferModelView) * hitGeoN);
                    float planeDist = abs(screenPlaneOffset(bRayView, bHitView, hitViewGeoN));
                    float planeTol  = max(0.025, 0.006 * (-bHitView.z));

                    // Require the sampled surface point to lie on the reflected ray.
                    if (planeDist <= planeTol) {
                        vec3 toHit = bHitView - viewPos;
                        float d = length(toHit);
                        if (d >= minDist && dot(toHit / max(d, 1e-5), viewDir) > 0.985) {
                            vec3 hitWorld = viewToWorld(bHitView);
                            vec2 puv = reprojectScreenUV(b.xy, hitWorld);
                            if (all(greaterThanEqual(puv, vec2(0.002))) && all(lessThan(puv, vec2(0.998)))) {
                                ivec2 prevPx = clamp(ivec2(puv * res), ivec2(0), maxPx);
                                vec4 pg = readSurfaceGuide(prevPx + prevGuideOffset(frameCounter - 1));
                                float expectedPrevZ = -(gbufferPreviousModelView * vec4(hitWorld + cameraVelocity, 1.0)).z;
                                if (screenDepthMatches(pg.w, abs(expectedPrevZ - pg.w), max(0.15, 0.08 * max(expectedPrevZ, 0.1)))) {
                                    vec3 pGeoN = unpackNormal16(uint(round(pg.x)));
                                    if (screenNormalMatches(dot(hitGeoN, pGeoN), 0.85)) {
                                        prevHitUV = puv;
                                        hitDist = d;
                                        hitVoxel = ivec3(floor(worldToVoxelPos(hitWorld - hitGeoN * 0.004)));
                                        hitPixel = bpx;
                                        return true;
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    return false;
}

bool screenSpaceTrace(vec3 viewOrigin, vec3 worldDir, int steps, float dither, float minWorldDist,
                      out vec2 prevHitUV, out float hitDist, out ivec3 hitVoxel) {
    ivec2 unusedPixel;
    return screenSpaceTrace(viewOrigin, worldDir, steps, dither, minWorldDist, prevHitUV, hitDist, hitVoxel, unusedPixel);
}
#else
uniform sampler2D lightGuideTex;

#include "/fx/lib/ScreenDepthHierarchy.glsl"

float screenDepthTolerance(float thickness) {
    return max(0.35, 3.0 * thickness);
}

ScreenReflectionHit traceScreenPyramid(vec3 viewPos, vec3 viewDir, ivec2 originPx, float minDist) {
    ScreenReflectionHit hit = ScreenReflectionHit(ivec2(-1), 0.0, 0.0, 1.0, vec4(0.0));
    vec2 res = screenSize();
    vec3 viewR = viewDir;
    float farZ = far;
    #ifdef LOD_MOD_ACTIVE
        farZ = max(farZ, lodFarPlane());
    #endif
    float maxDist = 2.0 * farZ;
    if (viewR.z > 1e-5) maxDist = min(maxDist, (-near * 1.01 - viewPos.z) / viewR.z);
    if (viewR.z < -1e-5) maxDist = min(maxDist, (-farZ - viewPos.z) / viewR.z);
    if (maxDist <= max(minDist, 0.03) || -viewPos.z <= 0.0) return hit;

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
    float cone = screenPixelCone(res);
    ivec2 lastPx = ivec2(res) - 1;
    ivec2 guideOffset = prevGuideOffset(frameCounter);
    vec2 boundaryBias = sign(stepPx) * max(vec2(0.0005), 2e-7 * res);
    ivec2 samplePixel = ivec2(floor(start + stepPx * t + boundaryBias));
    ivec2 rootOffset = screenRootOffset(ivec2(res));
    int level = 6;
    const int budget = 192;
    uint rayMask = screenRayMask(viewR);

    // A voxel miss cannot certify an empty raster interval. A single DDA
    // checks the visible prefix and continues beyond the grid without a restart.
    for (int i = 0; i < budget; ++i) {
        if (!(t < limit)) break;
        ivec2 px = clamp(samplePixel, ivec2(0), lastPx);
        ivec2 cell = (px >> level) << level;
        vec2 boundary = vec2(cell) + forward * float(1 << level);
        vec2 crossing = (boundary - start) * invStep;
        float nextT = min(limit, min(crossing.x, crossing.y));
        float lo = max(0.0, t - 1.0);
        float hi = min(limit, nextT + 1.0);
        float invLo = invZ0 + invZSlope * lo;
        float invHi = invZ0 + invZSlope * hi;
        if (level > 0) {
            ivec2 tilePx = level == 6 ? rootOffset + (cell >> 6) : cell >> 2;
            vec4 tile = texelFetch(lightGuideTex, tilePx, 0);
            vec2 bounds = level == 4 ? tile.zw : tile.xy;
            bool overlaps = screenRangeOverlaps(bounds, rayMask, invLo, invHi);
            if (overlaps) {
                level -= 2;
                continue;
            }
        } else if (px != originPx) {
            vec4 guide = readSurfaceGuide(px + guideOffset);
            float thickness = screenThickness(guide.w, cone);
            if (guide.w > 0.0 && max(invLo, invHi) * (guide.w + thickness) >= 1.0 &&
                min(invLo, invHi) * (guide.w - thickness) <= 1.0) {
                float z0 = 1.0 / invLo;
                float z1 = 1.0 / invHi;
                vec3 eyeRay = screenToView(vec3((vec2(px) + 0.5) / res, 0.5));
                vec3 surface = eyeRay * (guide.w / -eyeRay.z);
                vec3 N = mat3(gbufferModelView) * unpackNormal16(uint(guide.x) & 65535u);
                if (dot(N, eyeRay) > 0.0) N = -N;
                float facing = -dot(N, viewR);
                float first = max(minDist, travelSlope * lo * z0);
                float last = travelSlope * hi * z1;
                if (facing > 1e-4 && last >= first) {
                    float plane = screenPlaneOffset(viewPos, surface, N);
                    float dist = clamp(plane / facing, first, last);
                    float error = abs(plane - dist * facing) / thickness;
                    if (error < hit.error) {
                        vec3 point = viewPos + viewR * dist;
                        vec2 pos = viewToScreen(point).xy * res;
                        ivec2 projected = clamp(ivec2(floor(pos)), ivec2(0), lastPx);
                        float maxDepthGap = screenDepthTolerance(thickness);
                        if (abs(guide.w + point.z) > maxDepthGap) {
                            error = 1.0;
                        } else if (projected != px) {
                            vec4 adjacent = readSurfaceGuide(projected + guideOffset);
                            vec3 adjN = mat3(gbufferModelView) * unpackNormal16(uint(adjacent.x) & 65535u);
                            if (dot(adjN, point) > 0.0) adjN = -adjN;
                            float depthGap = abs(adjacent.w + point.z);
                            float planeGap = depthGap * abs(dot(adjN, point / -point.z));
                            // Extrapolate into a neighbor only when it lies on the same surface plane.
                            if (!screenDepthMatches(adjacent.w, depthGap, maxDepthGap) ||
                                !screenNormalMatches(dot(adjN, N), 0.85) || planeGap > thickness)
                                error = 1.0;
                            else
                                error = max(error, 0.01);
                        }
                        if (error < hit.error) {
                            hit.error = error;
                            hit.pixel = px;
                            hit.guide = guide;
                            hit.distance = dist;
                            hit.thickness = thickness;
                            if (error <= 0.0001) break;
                            if (error <= 0.65) limit = min(limit, nextT + 2.0);
                        }
                    }
                }
            }
        }
        t = nextT;
        samplePixel = ivec2(floor(start + stepPx * t + boundaryBias));
        ivec2 changed = samplePixel ^ px;
        int boundaryBits = changed.x | changed.y;
        // The highest changed bit identifies the largest crossed power-of-four cell.
        level = max(level, min(6, findMSB(boundaryBits) & ~1));
    }
    return hit;
}
#endif
#endif
