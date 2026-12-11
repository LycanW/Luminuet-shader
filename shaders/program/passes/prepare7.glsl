// Seed the 160x96x160 light volume directly from the shared voxel scene
// (surfacePool + primPool) and live block/LabPBR texture atlases (colortex14/15).
// Zero hardcoded block-ID palettes or extra SSBOs: automatically supports all
// vanilla blocks, modded emitters/cutouts/stained glass, and resource packs.
#define LPV_BUILD
#include "/lib/LightPropagationVolume.glsl"
#include "/fx/lib/SceneGeo.glsl"

#ifdef LPV_BLOCK_LIGHT
layout(local_size_x = 8, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(20, 24, 40); // exact 160 x 96 x 160

layout(rgba16f) uniform writeonly image3D lpvSeedImg;

float lpvLevelPower(float level01) {
    float p = level01 * level01;
    return p * p * LPV_SEED_SCALE;
}

vec3 faceLocalPoint(uint faceIdx, vec2 st) {
    if (faceIdx <= 1u) return vec3(0.5, st.y, st.x);
    if (faceIdx <= 3u) return vec3(st.x, 0.5, st.y);
    return vec3(st.x, st.y, 0.5);
}

// 4-tap LOD-2 tile average (exact 16x16 tile average when mipmaps >= 2, clean interior points if mipmaps == 0).
// Weights colour by alpha so transparent cutout pixels (often black in the atlas) never darken leaves/grates.
void sampleFaceAverage(uint desc, uint faceIdx, vec2 invAtlasSize,
                       out vec3 avgColor, out float avgAlpha, out bool isTinted, out bool isTranslucent) {
    const vec2 pts[4] = vec2[4](
        vec2(0.25, 0.25), vec2(0.75, 0.25),
        vec2(0.25, 0.75), vec2(0.75, 0.75)
    );
    vec3 colSum = vec3(0.0);
    float alphaSum = 0.0;
    float dummyEmit;
    isTinted = false;
    isTranslucent = false;
    for (int i = 0; i < 4; ++i) {
        vec2 uv = decodeFaceAtlasUV(desc, faceIdx, faceLocalPoint(faceIdx, pts[i]), invAtlasSize,
                                    isTinted, isTranslucent, dummyEmit);
        vec4 tex = textureLod(colortex14, uv, 2.0);
        colSum += tex.rgb * tex.a;
        alphaSum += tex.a;
    }
    avgAlpha = alphaSum * 0.25;
    avgColor = (alphaSum > 1e-4) ? (colSum / alphaSum) : vec3(1.0);
}

// Classify Track 1 non-translucent faces as a solid wall vs a cutout cube (leaves, grates, spawners).
// Checking all present faces avoids misclassifying blocks whose side face carries a cutout overlay
// (e.g. grass_block_side_overlay) while top/bottom faces are solid opaque.
bool classifyOpaqueCube(SurfaceVoxel sv, vec2 invAtlasSize,
                        out vec3 avgCol, out float avgAlpha, out bool anyTinted) {
    avgCol = vec3(1.0);
    avgAlpha = 0.0;
    anyTinted = false;
    vec3 colSum = vec3(0.0);
    float alphaSum = 0.0;
    float count = 0.0;
    for (uint f = 0u; f < 6u; ++f) {
        uint d = sv.face[f];
        if (d == 0u || (d & (1u << 26u)) != 0u) continue;
        vec3 fc;
        float fa;
        bool fTint, fTrans;
        sampleFaceAverage(d, f, invAtlasSize, fc, fa, fTint, fTrans);
        if (fa >= 0.94) {
            avgCol = fc;
            avgAlpha = fa;
            anyTinted = fTint;
            return true;
        }
        colSum += fc;
        alphaSum += fa;
        anyTinted = anyTinted || fTint;
        count += 1.0;
    }
    if (count > 0.0) {
        avgCol = colSum / count;
        avgAlpha = alphaSum / count;
    }
    return false;
}

void accumEmitTexel(vec2 uv, ivec2 specSize, float blockEmit, vec3 tintSrgb, bool isTrans,
                    inout vec3 sumCol, inout float sumW, inout bool hasAuthored) {
    vec4 tex = textureLod(colortex14, uv, 0.0);
    if (tex.a < 0.1) return;
    vec3 albLin = srgbToLinear(saturate(tex.rgb * tintSrgb));
    ivec2 spx = clamp(ivec2(uv * vec2(specSize)), ivec2(0), specSize - 1);
    vec4 spec = texelFetch(colortex15, spx, 0);
    float pbrEmit = decodeLabPBREmission(spec.a);
    bool authored = (pbrEmit > 0.0);
    if (hasAuthored && !authored) return;
    if (authored && !hasAuthored) {
        // LabPBR authored emissive texels supersede heuristic block-level estimates.
        hasAuthored = true;
        sumCol = vec3(0.0);
        sumW = 0.0;
    }
    float f0Raw = saturate(spec.g);
    float effBlockEmit = blockEmit * (isTrans ? tex.a : 1.0);
    float pixEmit = surfaceEmission(pbrEmit, effBlockEmit, f0Raw, albLin);
    float maxAlb = maxOf(albLin);
    float minAlb = minOf(albLin);
    float sat = (maxAlb > 1e-4) ? ((maxAlb - minAlb) / maxAlb) : 0.0;
    // Strongly favour bright, hot-core texels over dark frames (furnace stone, torch sticks, lantern cages).
    float w = max(pixEmit, 0.005 * effBlockEmit) * maxAlb * maxAlb * (0.15 + sat * sat);
    sumCol += albLin * w;
    sumW += w;
}

vec3 finalizeEmitColor(vec3 sumCol, float sumW) {
    if (sumW <= 1e-7) return vec3(1.00, 0.83, 0.63);
    vec3 col = max(sumCol / sumW, vec3(0.0));
    float peak = maxOf(col);
    if (peak <= 1e-5) return vec3(1.00, 0.83, 0.63);
    // Peak-normalize so dark-albedo emitters retain full block-light power, with gentle
    // chromaticity lift so pastel textures (froglights, sea lantern) stay vivid.
    return pow(saturate(col / peak), vec3(1.25));
}

vec4 lpvTerrainSeed(ivec3 cell) {
    // Alpha distinguishes solid walls (-1), solid emitters (-0.5), coloured/cutout
    // transmission (0), and open / open-emitter (+1) cells.
    // RGB stores transmittance when alpha == 0, and scaled emitter radiance otherwise.
    const vec4 openCell = vec4(0.0, 0.0, 0.0, 1.0);
    uint terrain = texelFetch(voxelGridTex, cell, 0).r;
    if (!cellHasTerrain(terrain)) return openCell;

    uint slot = voxelLinearIndex(cell);
    SurfaceVoxel sv = readSurface(slot);
    vec2 invAtlasSize = 1.0 / vec2(max(textureSize(colortex14, 0), ivec2(1)));
    ivec2 specSize = max(textureSize(colortex15, 0), ivec2(1));

    // Scan Track 1 full-cube faces.
    uint bestEmit4 = 0u;
    uint transFace = 6u;
    uint transDesc = 0u;
    for (uint f = 0u; f < 6u; ++f) {
        uint d = sv.face[f];
        if (d == 0u) continue;
        if ((d & (1u << 26u)) != 0u && transFace == 6u) { transFace = f; transDesc = d; }
        bestEmit4 = max(bestEmit4, (d >> 27u) & 15u);
    }

    vec3 sumEmitCol = vec3(0.0);
    float sumEmitW = 0.0;
    bool hasAuthored = false;

    // 1) Track 1 full-cube emitters: 4x4 texel scan across emitting faces extracts true flame/core colour
    //    even on dark-shelled blocks (lit furnace, copper bulb, crying obsidian, sculk catalyst).
    if (bestEmit4 > 0u) {
        const float grid4[4] = float[4](0.125, 0.375, 0.625, 0.875);
        vec3 cubeTint = unpackTint(sv.tintAndSky);
        for (uint f = 0u; f < 6u; ++f) {
            uint d = sv.face[f];
            if (d == 0u || ((d >> 27u) & 15u) == 0u) continue;
            for (int iy = 0; iy < 4; ++iy) {
                for (int ix = 0; ix < 4; ++ix) {
                    bool isTinted, isTrans;
                    float blockEmit;
                    vec2 uv = decodeFaceAtlasUV(d, f, faceLocalPoint(f, vec2(grid4[ix], grid4[iy])),
                                                invAtlasSize, isTinted, isTrans, blockEmit);
                    accumEmitTexel(uv, specSize, blockEmit, isTinted ? cubeTint : vec3(1.0), isTrans,
                                   sumEmitCol, sumEmitW, hasAuthored);
                }
            }
        }
    }

    // 2) Track 2 non-cube primitives (torches, lanterns, candles, end rods, lava, amethyst,
    //    conduit, glow lichen, nether portal, stained glass panes, and any modded geometry).
    vec3 paneCol = vec3(0.0);
    float paneAlpha = 0.0;
    float paneCount = 0.0;
    if (sv.primHead != PRIM_END) {
        const vec3 baryPts[4] = vec3[4](
            vec3(0.3333, 0.3333, 0.3334),
            vec3(0.6666, 0.1667, 0.1667),
            vec3(0.1667, 0.6666, 0.1667),
            vec3(0.1667, 0.1667, 0.6666)
        );
        uint primIdx = sv.primHead;
        for (int guard = 0; guard < 16 && primIdx != PRIM_END; ++guard) {
            ScenePrim pr = readScenePrimitive(primIdx);
            uint nextIdx = pr.traversal.y;
            uint metaY = pr.material.w;
            bool isWater = (metaY & (1u << 29u)) != 0u;
            if (!isWater) {
                uint e4 = (metaY >> 24u) & 15u;
                bool isTrans = (metaY & (1u << 28u)) != 0u;
                vec2 uv0 = unpackUnorm2x16(pr.material.x);
                vec2 uv1 = unpackUnorm2x16(pr.material.y);
                vec2 uv2 = unpackUnorm2x16(pr.material.z);
                vec3 tintSrgb = unpackUnorm4x8(metaY).rgb;
                if (e4 > 0u) {
                    bestEmit4 = max(bestEmit4, e4);
                    float primEmit = float(e4) * (1.0 / 15.0);
                    for (int s = 0; s < 4; ++s) {
                        vec3 b = baryPts[s];
                        vec2 sUV = uv0 * b.x + uv1 * b.y + uv2 * b.z;
                        accumEmitTexel(sUV, specSize, primEmit, tintSrgb, isTrans,
                                       sumEmitCol, sumEmitW, hasAuthored);
                    }
                } else if (isTrans && bestEmit4 == 0u) {
                    vec2 cUV = (uv0 + uv1 + uv2) * (1.0 / 3.0);
                    vec4 tex = textureLod(colortex14, cUV, 1.0);
                    if (tex.a > 0.05) {
                        paneCol += tex.rgb * tintSrgb;
                        paneAlpha += tex.a;
                        paneCount += 1.0;
                    }
                }
            }
            primIdx = nextIdx;
        }
    }

    // 3) Emit if any Track 1 or Track 2 source was found.
    if (bestEmit4 > 0u) {
        bool solidEmit = false;
        if ((terrain & CELL_OPAQUE_CUBE) != 0u) {
            // Cutout cube emitters (e.g. trial spawner, beacon shell) let light pass freely.
            vec3 avgCol;
            float avgAlpha;
            bool anyTinted;
            solidEmit = classifyOpaqueCube(sv, invAtlasSize, avgCol, avgAlpha, anyTinted);
        }
        vec3 emitRgb = finalizeEmitColor(sumEmitCol, sumEmitW) * lpvLevelPower(float(bestEmit4) * (1.0 / 15.0));
        return vec4(emitRgb, solidEmit ? -0.5 : 1.0);
    }

    // 4) Non-emitting Track 1 translucent cubes (stained glass, clear glass, ice, slime, tinted glass).
    if (transFace < 6u) {
        vec3 avgCol;
        float avgAlpha;
        bool isTinted, isTrans;
        sampleFaceAverage(transDesc, transFace, invAtlasSize, avgCol, avgAlpha, isTinted, isTrans);
        vec3 filterColor = avgCol * (isTinted ? unpackTint(sv.tintAndSky) : vec3(1.0));
        // Dark opaque-ish translucent blocks (tinted glass) block light completely.
        if (avgAlpha > 0.48 && maxOf(srgbToLinear(saturate(filterColor))) < 0.05) {
            return vec4(0.0, 0.0, 0.0, -1.0);
        }
        return vec4(evalGlassTransmittance(filterColor, avgAlpha), 0.0);
    }

    // 5) Non-emitting Track 1 opaque vs cutout cubes (stone/wood vs leaves, copper grates, spawners, scaffolding).
    if ((terrain & CELL_OPAQUE_CUBE) != 0u) {
        vec3 avgCol;
        float avgAlpha;
        bool anyTinted;
        if (classifyOpaqueCube(sv, invAtlasSize, avgCol, avgAlpha, anyTinted)) {
            return vec4(0.0, 0.0, 0.0, -1.0);
        }
        // Cutout / foliage full cube: automatically filter by real biome-tinted texture colour and coverage.
        vec3 tintLin = srgbToLinear(saturate(avgCol * (anyTinted ? unpackTint(sv.tintAndSky) : vec3(1.0))));
        float peakT = maxOf(tintLin);
        vec3 chroma = (peakT > 1e-3) ? (tintLin / peakT) : vec3(1.0);
        vec3 gentleTint = mix(vec3(1.0), mix(vec3(0.75), chroma, 0.65), avgAlpha * 0.55);
        return vec4(gentleTint * mix(0.96, 0.76, avgAlpha), 0.0);
    }

    // 6) Non-emitting Track 2 translucent non-cubes (stained glass panes).
    if (paneCount > 0.0) {
        vec3 avgCol = paneCol / paneCount;
        float avgAlpha = paneAlpha / paneCount;
        return vec4(evalGlassTransmittance(avgCol, avgAlpha), 0.0);
    }

    return openCell;
}

void main() {
    ivec3 cell = ivec3(gl_GlobalInvocationID.xyz);
    imageStore(lpvSeedImg, cell, lpvTerrainSeed(cell));
}
#else
layout(local_size_x = 1) in;
void main() {}
#endif
