// Seed the 160x96x160 light volume from stable block sources and shared voxel geometry.
#include "/lib/BlockLightSources.glsl"
#include "/fx/lib/SceneGeo.glsl"

#ifdef LPV_BLOCK_LIGHT
layout(local_size_x = 8, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(20, 24, 40); // exact 160 x 96 x 160

layout(rgba16f) uniform writeonly image3D lpvSeedImg;

vec3 lpvEmitterColor(int material) {
    const vec3 palette[10] = vec3[10](
        vec3(1.00, 0.55, 0.22), // Warm flame, lantern, glowstone, furnace, copper bulb, redstone lamp
        vec3(0.24, 0.75, 1.00), // Soul lights and sculk catalyst
        vec3(0.78, 0.94, 1.00), // Sea lantern, beacon, conduit
        vec3(1.00, 0.92, 0.72), // End rod and ochre froglight
        vec3(0.60, 1.00, 0.46), // Verdant froglight
        vec3(1.00, 0.56, 0.84), // Pearlescent froglight
        vec3(1.00, 0.28, 0.06), // Lava and magma
        vec3(1.00, 0.13, 0.06), // Redstone
        vec3(0.40, 1.00, 0.63), // Copper torch/lantern, sea pickle, glow lichen
        vec3(0.56, 0.26, 1.00)  // Amethyst, portal, crying obsidian, respawn anchor, ender chest
    );
    int index = material - 21001;
    if (index >= 0 && index < palette.length()) return palette[index];
    if (material == 20100) return palette[0];
    return vec3(1.00, 0.83, 0.63);
}

float lpvLevelPower(float level01) {
    float p = level01 * level01;
    return p * p * LPV_SEED_SCALE;
}

vec4 lpvTerrainSeed(ivec3 cell) {
    // Alpha distinguishes solid walls (-1), solid emitters (-0.5), coloured/cutout
    // transmission (0), and open/open-emitter (+1) cells.
    // RGB stores transmittance when alpha == 0, and scaled emitter radiance otherwise.
    const vec4 openCell = vec4(0.0, 0.0, 0.0, 1.0);
    uint source = blockLightSources.cells[lpvCellIndex(cell)];
    int material = int(source & 65535u);
    uint terrain = texelFetch(voxelGridTex, cell, 0).r;

    bool isFoliage = (material == foliageBlockId);
    bool isCutoutPass = (material == cutoutPassBlockId);
    bool solid = (((terrain & CELL_OPAQUE_CUBE) != 0u) && !isFoliage && !isCutoutPass)
              || (material == tintedGlassBlockId);

    float level = float(source >> 16u) * (1.0 / 15.0);
    vec3 emitRgb = (level > 0.0) ? (lpvEmitterColor(material) * lpvLevelPower(level)) : vec3(0.0);

    if (solid || maxOf(emitRgb) > 0.0) {
        float alpha = solid ? (maxOf(emitRgb) > 0.0 ? -0.5 : -1.0) : 1.0;
        return vec4(emitRgb, alpha);
    }

    if (isFoliage) {
        // Tree canopies gently filter light instead of occluding like solid stone walls.
        return vec4(0.76, 0.86, 0.72, 0.0);
    }
    if (isCutoutPass) {
        return vec4(0.90, 0.90, 0.90, 0.0);
    }
    if (!cellHasTerrain(terrain)) return openCell;

    SurfaceVoxel surface = readSurface(voxelLinearIndex(cell));
    for (uint face = 0u; face < 6u; ++face) {
        uint desc = surface.face[face];
        if ((desc & (1u << 26u)) == 0u) continue;
        vec2 invAtlasSize = 1.0 / vec2(max(textureSize(colortex14, 0), ivec2(1)));
        bool tinted, translucent;
        float emission;
        vec2 uv = decodeFaceAtlasUV(desc, face, vec3(0.5), invAtlasSize, tinted, translucent, emission);
        vec4 tex = textureLod(colortex14, uv, 0.0);
        vec3 filterColor = tex.rgb * (tinted ? unpackTint(surface.tintAndSky) : vec3(1.0));
        return vec4(evalGlassTransmittance(filterColor, tex.a), 0.0);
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
