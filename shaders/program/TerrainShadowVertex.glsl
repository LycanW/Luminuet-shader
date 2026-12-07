// Keep the shared triangle capture for VGR. Local lights need only the
// block centre and must not depend on a particular face or subgroup lane.
#define main captureTerrainGeometry
#include "/fx/program/TerrainShadowVertex.glsl"
#undef main

#include "/lib/BlockLightSources.glsl"

void main() {
    captureTerrainGeometry();
    #ifdef LPV_BLOCK_LIGHT
        if (renderStage != MC_RENDER_STAGE_TERRAIN_SOLID && renderStage != MC_RENDER_STAGE_TERRAIN_CUTOUT &&
            renderStage != MC_RENDER_STAGE_TERRAIN_CUTOUT_MIPPED && renderStage != MC_RENDER_STAGE_TERRAIN_TRANSLUCENT) return;

        int material = int(mc_Entity.x + 0.5);
        // The fluid mesh of a waterlogged block inherits its emission level.
        if (material == 10001) return;
        uint level = uint(round(clamp(at_midBlock.w, 0.0, 15.0)));
        bool specialTrans = (material == tintedGlassBlockId || material == foliageBlockId || material == cutoutPassBlockId);
        if (level == 0u && !specialTrans) return;

        vec3 blockCentre = gl_Vertex.xyz + at_midBlock.xyz * (1.0 / 64.0);
        vec3 relativeCentre = (shadowModelViewInverse * (gl_ModelViewMatrix * vec4(blockCentre, 1.0))).xyz;
        ivec3 cell = ivec3(floor(worldToVoxelPos(relativeCentre)));
        if (inLpvBounds(cell)) {
            uint seed = (level << 16u) | uint(clamp(material, 0, 65535));
            atomicMax(blockLightSources.cells[lpvCellIndex(cell)], seed);
        }
    #endif
}
