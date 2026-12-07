#ifndef LIB_VOXEL_GLOBAL_REFLECTION_GLSL
#define LIB_VOXEL_GLOBAL_REFLECTION_GLSL

#define TRACE_HIGH_PRIM_GUARD
#define TRACE_TERRAIN_GROUPS
#include "/fx/lib/SceneGeo.glsl"
#include "/fx/lib/SkyShadow.glsl"
#include "/fx/lib/Clouds.glsl"
#include "/fx/lib/RasterLighting.glsl"
#include "/lib/LightPropagationVolume.glsl"

struct TraceHit {
    bool  hit;
    bool  exitedGrid;
    bool  fromTrack2;
    float dist;
    vec3  worldPos;
    vec3  normal;
    vec3  albedo;
    vec3  throughput;
    float roughness;
    float f0;
    float pbrEmission;
    float blockEmission;
    float coverage;
    ivec3 voxel;
    float skyLight;
    #ifdef ENTITY_REFLECTIONS_ENABLED
        float heldEmission;
    #endif
};

TraceHit makeMissHit() {
    TraceHit h;
    h.hit = false;
    h.exitedGrid = false;
    h.fromTrack2 = false;
    h.dist = 1e6;
    h.worldPos = vec3(0.0);
    h.normal = vec3(0.0, 1.0, 0.0);
    h.albedo = vec3(0.0);
    h.throughput = vec3(1.0);
    h.roughness = 1.0;
    h.f0 = 0.04;
    h.pbrEmission = 0.0;
    h.blockEmission = 0.0;
    h.coverage = 1.0;
    h.voxel = ivec3(-1);
    h.skyLight = 1.0;
    #ifdef ENTITY_REFLECTIONS_ENABLED
        h.heldEmission = 0.0;
    #endif
    return h;
}

void readHitMaterial(inout TraceHit hit, vec2 uv, ivec2 specSize, vec3 albedoSrgb, float blockEmit, float coverage) {
    ivec2 px = clamp(ivec2(uv * vec2(specSize)), ivec2(0), specSize - 1);
    vec4 spec = texelFetch(colortex15, px, 0);
    hit.albedo = srgbToLinear(albedoSrgb);
    hit.roughness = 1.0 - spec.r;
    hit.f0 = spec.g;
    hit.pbrEmission = decodeLabPBREmission(spec.a);
    hit.blockEmission = blockEmit;
    hit.coverage = coverage;
}

vec3 secondaryHitLighting(TraceHit hit, vec3 rayDir, vec3 lightDir, vec3 direct, vec3 bounce, bool mirrorPath) {
    if (!isLabPBRMetal(hit.f0)) return hit.albedo * (direct * INV_PI + bounce * 0.85);
    float nv = max(-dot(hit.normal, rayDir), 1e-4);
    vec3 F0 = evalLabPBRF0(hit.f0, hit.albedo);
    vec3 reflected = evalEnvBRDF(F0, nv, hit.roughness) * bounce;
    if (maxOf(direct) > 0.0) {
        float nl = max(dot(hit.normal, lightDir), 0.0);
        vec3 response;
        if (mirrorPath) {
            #ifdef LUMITHOS_OVERWORLD
                vec3 h = normalize(lightDir - rayDir);
                vec3 F = fresnelSchlick(F0, saturate(dot(-rayDir, h)));
                response = F * directGGXLobe(nv, nl, saturate(dot(hit.normal, h)), hit.roughness);
            #else
                response = vec3(0.0);
            #endif
        } else {
            response = evalEnvBRDF(F0, nl, hit.roughness) * INV_PI;
        }
        reflected += direct * response;
    }
    return reflected;
}

// Structural helper: returns true iff voxel `voxel` is an opaque Track-1 full cube.
bool isOpaqueTrack1Voxel(ivec3 voxel) { return cellIsOpaqueCube(voxel); }

// Structural corner-safe ray origin:
// At high resolutions (1080p/2K/4K), depth quantization + TAA subpixel jitter near a 3-way concave
// corner can place `worldPos` 1-3 mm inside a perpendicular solid wall or ceiling voxel.
// Pulling along `toCam` guarantees the ray ALWAYS starts inside the open indoor air voxel.
vec3 makeCornerSafeRayOrigin(vec3 worldPos, vec3 geoNormal, vec3 toCam, float camDist) {
    vec3 orig = worldPos + geoNormal * (0.018 + 0.001 * camDist) + toCam * (0.014 + 0.0006 * camDist);
    ivec3 vc = ivec3(floor(worldToVoxelPos(orig)));
    if (isOpaqueTrack1Voxel(vc)) {
        orig = worldPos + geoNormal * 0.045 + toCam * 0.065;
        vc = ivec3(floor(worldToVoxelPos(orig)));
        if (isOpaqueTrack1Voxel(vc)) {
            orig = worldPos + toCam * 0.16;
        }
    }
    return orig;
}

#ifdef ENTITY_REFLECTIONS_ENABLED
bool entitySuperOccupied(ivec3 voxel) {
    uint node = entityNodeIndex(voxel >> 4, SUPER_RES_XZ);
    return (ENTITY_SUPER_BITS(node >> 5u) & (1u << (node & 31u))) != 0u;
}

bool entityBrickOccupied(ivec3 voxel) {
    uint node = entityNodeIndex(voxel >> 2, BRICK_RES_XZ);
    return (ENTITY_BRICK_BITS(node >> 5u) & (1u << (node & 31u))) != 0u;
}

vec4 sampleEntityPatch(uint texturePatch, vec2 uv) {
    ivec2 size = ivec2(uvec2(texturePatch >> 20u, texturePatch >> 26u) & 63u) + 1;
    ivec2 texel = clamp(ivec2(uv * vec2(size)), ivec2(0), size - 1);
    uint offset = texturePatch & 0xfffffu;
    return unpackUnorm4x8(ENTITY_TEXEL(offset + uint(texel.x + texel.y * size.x)));
}
#endif

// Hybrid 64-Way Hierarchical DDA (16x16x16 -> 4x4x4 -> 1x1x1) with Stained-Glass Transmission
// Track 1: O(1) Full-Cube 6-Face Descriptor with exact 8-way UV rotation/mirroring
// Track 2: Exact Triangle Intersection for Non-Cube / Custom / Mod Geometry (+ Optional Entities)
TraceHit traceScene(vec3 worldOrigin, vec3 rayDir, int maxSteps, float atlasLod, bool passTranslucent, bool includeEntities) {
    TraceHit result = makeMissHit();
    vec3 throughput = vec3(1.0);

    vec3 vOrigin = worldToVoxelPos(worldOrigin);
    vec3 safeDir = vec3(
        abs(rayDir.x) < 1e-6 ? (rayDir.x < 0.0 ? -1e-6 : 1e-6) : rayDir.x,
        abs(rayDir.y) < 1e-6 ? (rayDir.y < 0.0 ? -1e-6 : 1e-6) : rayDir.y,
        abs(rayDir.z) < 1e-6 ? (rayDir.z < 0.0 ? -1e-6 : 1e-6) : rayDir.z
    );
    vec3 invDir = 1.0 / safeDir;
    ivec3 stepSign = ivec3(greaterThan(safeDir, vec3(0.0))) * 2 - 1;
    ivec3 stepPos  = ivec3(greaterThan(safeDir, vec3(0.0)));
    ivec2 atlasTexSize = max(textureSize(colortex14, 0), ivec2(1));
    ivec2 specTexSize  = max(textureSize(colortex15, 0), ivec2(1));
    vec2  invAtlasSize = 1.0 / vec2(atlasTexSize);

    ivec3 enterFace = ivec3(
        stepSign.x > 0 ? 1 : 0,
        stepSign.y > 0 ? 3 : 2,
        stepSign.z > 0 ? 5 : 4
    );

    float tCur = 0.0;
    ivec3 vCoord = ivec3(floor(vOrigin));
    int lastAxis = -1;

    if (!inVoxelBounds(vCoord)) {
        vec3 boxMax = vec3(VOXEL_RES_XZ, VOXEL_RES_Y, VOXEL_RES_XZ);
        vec3 t0 = (vec3(0.0) - vOrigin) * invDir;
        vec3 t1 = (boxMax - vOrigin) * invDir;
        vec3 tMinV = min(t0, t1);
        vec3 tMaxV = max(t0, t1);
        float tEnter = maxOf(tMinV);
        float tExit  = minOf(tMaxV);
        if (tExit < max(tEnter, 0.0)) {
            result.exitedGrid = true;
            return result;
        }
        tCur = max(tEnter, 0.0) + 1e-4;
        vCoord = ivec3(floor(vOrigin + safeDir * tCur));
        if (!inVoxelBounds(vCoord)) {
            result.exitedGrid = true;
            return result;
        }
        lastAxis = (tMinV.x >= tMinV.y && tMinV.x >= tMinV.z) ? 0 : (tMinV.y >= tMinV.z ? 1 : 2);
    } else if (isOpaqueTrack1Voxel(vCoord)) {
        result.hit = true;
        result.dist = 0.0;
        result.worldPos = worldOrigin;
        result.normal = -safeDir;
        result.albedo = vec3(0.0);
        result.skyLight = 0.0;
        return result;
    }

    for (int stepIdx = 0; stepIdx < maxSteps; ++stepIdx) {
        if (!inVoxelBounds(vCoord)) {
            result.exitedGrid = true;
            break;
        }

        uint cell = texelFetch(voxelGridTex, vCoord, 0).r;
        int shift = int((cell >> (includeEntities ? 5u : 2u)) & 6u);
        if (shift == 0) {
            uint slot = voxelLinearIndex(vCoord);
#ifdef ENTITY_REFLECTIONS_ENABLED
            uint entityHead = includeEntities && (cell & CELL_ENTITY) != 0u ? ENTITY_HEAD(slot) : PRIM_END;
#else
            const uint entityHead = PRIM_END;
#endif
            if (cellHasTerrain(cell) || entityHead != PRIM_END) {
                SurfaceVoxel sv = readSurface(slot);

                vec3 voxelExitPlane = (vec3(vCoord + stepPos) - vOrigin) * invDir;
                float tVoxelExit = minOf(voxelExitPlane);
                float bestT = tVoxelExit + 1e-3;
                bool foundHit = false;

                // --- Track 1: O(1) Full-Cube 6-Face Fast Path ---
                if (lastAxis >= 0) {
                    uint faceIdx = uint(enterFace[lastAxis]);
                    uint faceDesc = sv.face[faceIdx];
                    if (faceDesc == 0u && sv.primHead == PRIM_END) {
                        faceDesc = sv.face[faceIdx ^ 1u];
                        if (faceDesc == 0u) {
                            for (int k = 0; k < 6; ++k) {
                                if (sv.face[k] != 0u) { faceDesc = sv.face[k]; break; }
                            }
                        }
                    }
                    if (faceDesc != 0u) {
                        vec3 localHit = (vOrigin + safeDir * tCur) - vec3(vCoord);
                        bool isTinted, isTranslucent;
                        float blockEmit;
                        vec2 atlasUV = decodeFaceAtlasUV(faceDesc, faceIdx, localHit, invAtlasSize, isTinted, isTranslucent, blockEmit);
                        vec4 tex = textureLod(colortex14, atlasUV, atlasLod);
                        if (tex.a >= 0.1) {
                            vec3 tintSrgb = isTinted ? unpackTint(sv.tintAndSky) : vec3(1.0);
                            if (passTranslucent && isTranslucent && blockEmit <= 0.0 && tex.a < 0.98) {
                                throughput *= evalGlassTransmittance(tex.rgb * tintSrgb, tex.a);
                            } else {
                                readHitMaterial(result, atlasUV, specTexSize, tex.rgb * tintSrgb, blockEmit,
                                                isTranslucent ? tex.a : 1.0);
                                bestT = tCur;
                                foundHit = true;
                                result.hit = true;
                                result.fromTrack2 = false;
                                result.dist = tCur;
                                result.worldPos = voxelToWorldPos(vOrigin + safeDir * tCur);
                                result.normal = faceIndexToNormal(faceIdx);
                                result.skyLight = unpackSky(sv.tintAndSky);
                            }
                        }
                    }
                }

                // --- Track 2: Exact Non-Cube Primitives (Lazy Geo Unpack + 4-Prim AABB Skip) ---
                uint primIdx = sv.primHead;
                uint nextEntity = foundHit ? PRIM_END : entityHead;
                if (primIdx != PRIM_END || nextEntity != PRIM_END) {
                    vec3 localOrig = vOrigin - vec3(vCoord);
                    bool hitTrans = false;
                    float bestTransT = bestT;
                    vec3 transFilter = vec3(1.0);
                    bool foundT2 = false;
                    vec3 bestE1 = vec3(0.0);
                    vec3 bestE2 = vec3(0.0);
                    vec2 bestHitUV = vec2(0.0);
                    vec4 bestTex = vec4(0.0);
                    vec3 bestTintSrgb = vec3(1.0);
                    float bestPrimEmit = 0.0;
                    #ifdef ENTITY_REFLECTIONS_ENABLED
                        uint bestEntityIdx = PRIM_END;
                        int bestEntityPriority = -1;
                    #endif
                    #ifdef TRACE_HIGH_PRIM_GUARD
                        const int maxPrims = TERRAIN_TRACE_MAX_PRIMITIVES;
                    #else
                        const int maxPrims = 48;
                    #endif
                    for (int guard = 0; ; ++guard) {
                        if (guard >= maxPrims || primIdx == PRIM_END) {
                            if (nextEntity == PRIM_END) break;
                            primIdx = nextEntity;
                            nextEntity = PRIM_END;
                            guard = 0;
                        }
                        uint curIdx = primIdx;
                        #ifdef ENTITY_REFLECTIONS_ENABLED
                            bool entity = curIdx >= terrainPrimitiveCapacity();
                        #endif
                        vec3 p0, e1, e2;
                        uint nextIdx;
                        unpackScenePrimGeo(curIdx, p0, e1, e2, nextIdx);
                        primIdx = nextIdx;
#ifdef TRACE_TERRAIN_GROUPS
                        #ifdef ENTITY_REFLECTIONS_ENABLED
                            if (!entity)
                        #endif
                        {
                            uint link = primPool.prims[curIdx].meta.z;
                            if ((link & 0x80000000u) != 0u && guard + TERRAIN_TRACE_GROUP_SIZE <= maxPrims) {
                                uint bounds = primPool.prims[curIdx].meta.w;
                                uvec3 lo = uvec3(bounds, bounds >> 7u, bounds >> 14u) & 127u;
                                uvec3 hi = uvec3(bounds >> 21u, (bounds >> 28u) | ((link >> 21u) << 4u), link >> 24u) & 127u;
                                vec3 t0 = ((vec3(vCoord) + vec3(lo) * (1.0 / 31.0) - 2.002) - vOrigin) * invDir;
                                vec3 t1 = ((vec3(vCoord) + vec3(hi) * (1.0 / 31.0) - 1.998) - vOrigin) * invDir;
                                float enter = maxOf(min(t0, t1)), leave = minOf(max(t0, t1));
                                if (leave < 0.0 || enter > bestT + 0.002 || enter > leave) {
                                    primIdx = link & PRIM_END;
                                    guard += TERRAIN_TRACE_GROUP_SIZE - 1;
                                    continue;
                                }
                            }
                        }
#endif

                        vec3 pvec = cross(safeDir, e2);
                        float det = dot(e1, pvec);
                        if (abs(det) < 1e-7) continue;
                        float invDet = 1.0 / det;

                        vec3 tvec = localOrig - p0;
                        float u = dot(tvec, pvec) * invDet;
                        if (u < -1e-4 || u > 1.0001) continue;

                        vec3 qvec = cross(tvec, e1);
                        float v = dot(safeDir, qvec) * invDet;
                        if (v < -1e-4 || u + v > 1.0001) continue;

                        float t = dot(e2, qvec) * invDet;
                        if (t <= 1e-4) continue;
                        #ifdef ENTITY_REFLECTIONS_ENABLED
                            if (entity && t < tCur - 1e-3) continue;
                            bool coplanarEntity = entity && bestEntityIdx != PRIM_END && abs(t - bestT) <= 0.004;
                            if (!coplanarEntity && t >= bestT) continue;
                        #else
                            if (t >= bestT) continue;
                        #endif

                        vec2 uv0, uv1, uv2;
                        vec3 tintSrgb;
                        float primEmit;
                        bool primTrans, primWater;
                        unpackScenePrimShade(curIdx, uv0, uv1, uv2, tintSrgb, primEmit, primTrans, primWater);

                        vec2 hitUV = uv0 * (1.0 - u - v) + uv1 * u + uv2 * v;
                        vec4 tex;
                        float alphaCutoff = 0.1;
                        #ifdef ENTITY_REFLECTIONS_ENABLED
                            if (entity) {
                                tex = sampleEntityPatch(primPool.prims[curIdx].meta.w, hitUV);
                                alphaCutoff = 0.5 / 255.0;
                            } else
                        #endif
                        tex = primWater ? vec4(1.0) : textureLod(colortex14, hitUV, atlasLod);
                        if (!primWater && tex.a < alphaCutoff) continue;

                        if (passTranslucent && (primWater || (primTrans && primEmit <= 0.0 && tex.a < 0.98))) {
                            if (t < bestTransT) {
                                bestTransT = t;
                                hitTrans = true;
                                transFilter = primWater ? exp(-waterExtinction(tintSrgb)) : evalGlassTransmittance(tex.rgb * tintSrgb, tex.a);
                            }
                            continue;
                        }

                        #ifdef ENTITY_REFLECTIONS_ENABLED
                            if (entity) {
                                // Deterministic coplanar entity layer priority (e.g. banner base cloth vs dye vs patterns):
                                // bit 2: front-facing (det > 0) > back-facing
                                // bit 1: cutout/decal overlay (patch has transparent texels) > solid base
                                // bit 0: tinted dye layer > untinted white base
                                bool frontFace = det > 0.0;
                                bool hasCutout = ((primPool.prims[curIdx].meta.y >> 30u) & 1u) != 0u;
                                bool isTinted = minOf(tintSrgb) < 0.99;
                                int entityPriority = (int(frontFace) << 2) | (int(hasCutout) << 1) | int(isTinted);
                                if (coplanarEntity) {
                                    vec3 candN = cross(e1, e2);
                                    vec3 prevN = cross(bestE1, bestE2);
                                    float nLen2 = dot(candN, candN) * dot(prevN, prevN);
                                    bool samePlane = nLen2 > 1e-12 && abs(dot(candN, prevN)) > 0.95 * sqrt(nLen2);
                                    if (samePlane) {
                                        if (entityPriority < bestEntityPriority) continue;
                                        if (entityPriority == bestEntityPriority && curIdx <= bestEntityIdx) continue;
                                    } else if (t >= bestT) {
                                        continue;
                                    }
                                }
                                bestEntityPriority = entityPriority;
                                bestT = coplanarEntity ? min(bestT, t) : t;
                            } else {
                                bestEntityPriority = -1;
                                bestT = t;
                            }
                        #else
                            bestT = t;
                        #endif
                        foundT2 = true;
                        bestE1 = e1;
                        bestE2 = e2;
                        bestHitUV = hitUV;
                        bestTex = vec4(tex.rgb, primTrans ? tex.a : 1.0);
                        bestTintSrgb = tintSrgb;
                        bestPrimEmit = primEmit;
                        #ifdef ENTITY_REFLECTIONS_ENABLED
                            bestEntityIdx = entity ? curIdx : PRIM_END;
                            if (entity) bestTex.a = tex.a;
                        #endif
                    }
                    if (foundT2) {
                        vec3 rawCross = cross(bestE1, bestE2);
                        float triArea = 0.5 * length(rawCross);
                        vec3 triN = rawCross / max(2.0 * triArea, 1e-6);
                        if (dot(triN, safeDir) > 0.0) triN = -triN;

                        #ifdef ENTITY_REFLECTIONS_ENABLED
                            if (bestEntityIdx != PRIM_END) {
                                result.albedo = srgbToLinear(bestTex.rgb * bestTintSrgb);
                                result.skyLight = bestPrimEmit;
                                result.heldEmission = (round(bestTex.a * 255.0) - 1.0) / 254.0;
                            } else
                        #endif
                        {
                            readHitMaterial(result, bestHitUV, specTexSize, bestTex.rgb * bestTintSrgb, bestPrimEmit, bestTex.a);
                            result.skyLight = unpackSky(sv.tintAndSky);
                        }

                        foundHit = true;
                        result.hit = true;
                        result.fromTrack2 = true;
                        result.dist = bestT;
                        result.worldPos = voxelToWorldPos(vOrigin + safeDir * bestT);
                        result.normal = triN;
                    }
                    if (hitTrans && bestTransT < bestT) {
                        throughput *= transFilter;
                    }
                }

                if (foundHit) {
                    result.voxel = vCoord;
                    result.throughput = throughput;
                    return result;
                }
                if (maxOf(throughput) < 0.015) {
                    result.throughput = vec3(0.0);
                    return result;
                }
            }
        }

        int nodeSize = 1 << shift;
        ivec3 nodeMin = (vCoord >> shift) << shift;
        ivec3 nodeExit = nodeMin + stepPos * nodeSize;
        vec3 tPlane = (vec3(nodeExit) - vOrigin) * invDir;

        float tNext;
        if (tPlane.x <= tPlane.y && tPlane.x <= tPlane.z) {
            tNext = tPlane.x;
            lastAxis = 0;
        } else if (tPlane.y <= tPlane.z) {
            tNext = tPlane.y;
            lastAxis = 1;
        } else {
            tNext = tPlane.z;
            lastAxis = 2;
        }

        tCur = max(tCur, tNext);
        vec3 nextPos = vOrigin + safeDir * tCur;
        ivec3 nextCoord = clamp(ivec3(floor(nextPos)), nodeMin, nodeMin + ivec3(nodeSize - 1));
        nextCoord[lastAxis] = nodeExit[lastAxis] + (stepSign[lastAxis] < 0 ? -1 : 0);
        vCoord = nextCoord;
    }

    result.throughput = throughput;
    if (!inVoxelBounds(vCoord)) {
        result.exitedGrid = true;
    } else {
        result.worldPos = voxelToWorldPos(vOrigin + safeDir * tCur);
        result.dist = tCur;
    }
    return result;
}

// Single-bounce Voxel Global Reflection (VGR) fallback for Luminuet:
// Traces one specular ray through the 160x96x160 voxel scene (+ optional entities) and shades
// the hit in a single step using fast shadow map + raster sky/block lighting + LabPBR/block emission
// + segment aerial perspective. On miss, returns skyThroughput so the caller adds its sharp sky/cloud cache.
vec3 traceVoxelGlobalReflection(vec3 rayOrig, vec3 rayDir, float roughness, int smoothSteps,
                              out float hitDist, out vec3 skyThroughput) {
    float specLod = roughness < 0.25 ? 0.0 : 1.0;
    int maxSpecSteps = roughness < 0.22 ? smoothSteps : 48;
    TraceHit hit = traceScene(rayOrig, rayDir, maxSpecSteps, specLod, true, true);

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
            #if defined(VOLUMETRIC_CLOUDS) && defined(CLOUD_SHADOWS)
                if (maxOf(vis) > 1e-4) vis *= evalCloudShadow(hit.worldPos, lightDir);
            #endif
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

#endif
