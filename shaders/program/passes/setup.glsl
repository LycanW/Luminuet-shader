// One-time initialization of direct-addressed SurfaceVoxel pool, voxelGridImg,
// optional EntityPool, and cloud page state.
#define STAGE_VOXEL_GRID_WRITE
#define STAGE_BRICK_WRITE
#define STAGE_SUPER_WRITE
#include "/lib/Resources.glsl"

#if defined(VOLUMETRIC_CLOUDS) && CLOUD_MODE == 1
#define NUBIS_WRITE_DOMAIN
#include "/fx/lib/NubisDomain.glsl"
#define SCREEN_CLOUD_TILES_WRITE
#include "/fx/lib/ScreenCloudTiles.glsl"
#endif

layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;
const ivec3 workGroups = ivec3(20, 12, 20); // exact 160 x 96 x 160 = 2,457,600 threads

layout(std430,binding=9) restrict buffer AADFData { uvec4 headers[600]; uint boxes[38400]; uvec4 prevMask[38400]; };
void main() {
    ivec3 v = ivec3(gl_GlobalInvocationID.xyz);
    if (!inVoxelBounds(v)) return;

    imageStore(voxelGridImg, v, uvec4(0u));
    uint maskSlot=voxelLinearIndex(v);
    if(maskSlot<38400u) prevMask[maskSlot]=uvec4(0u);
    if (all(lessThan(v, ivec3(BRICK_RES_XZ, BRICK_RES_Y, BRICK_RES_XZ)))) {
        imageStore(brickOccImg, v, uvec4(0u));
    }
    if (all(lessThan(v, ivec3(SUPER_RES_XZ, SUPER_RES_Y, SUPER_RES_XZ)))) {
        imageStore(superOccImg, v, uvec4(0u));
    }
    uint slot = voxelLinearIndex(v);
    for (int f = 0; f < 6; ++f) surfacePool.surfaces[slot].face[f] = 0u;
    surfacePool.surfaces[slot].tintAndSky = 0u;
    surfacePool.surfaces[slot].primHead   = PRIM_END;

    #ifdef ENTITY_REFLECTIONS_ENABLED
        ENTITY_HEAD(slot) = PRIM_END;
        if (slot < MAX_ENTITY_PRIMITIVES) ENTITY_OCCUPIED_SLOT(slot) = TOTAL_VOXELS;
        if (slot < ENTITY_BRICK_WORDS) ENTITY_BRICK_BITS(slot) = 0u;
        if (slot < ENTITY_SUPER_WORDS) ENTITY_SUPER_BITS(slot) = 0u;
    #endif

    #if defined(VOLUMETRIC_CLOUDS) && CLOUD_MODE == 1 && DEBUG_VIEW == 0
    if (slot < 2u * cloudPageCount) cloudTiles.words[slot] = 0u;
    if (slot == 0u) {
        cloudTiles.fullCommand = uvec4(0u);
        cloudTiles.partialCommand = uvec4(0u);
    }
    #endif
    if (slot == 0u) {
        #if defined(VOLUMETRIC_CLOUDS) && CLOUD_MODE == 1
        for (int i = 0; i < cloudFrames; ++i) nubisFrames[i].viewport = ivec4(-1);
        nubisWeatherValid = 0;
        #endif
        primPool.primCount = 0u;
        #ifdef ENTITY_REFLECTIONS_ENABLED
            primPool.entityPrimCount = 0u;
            entityPool.texelCount = 0u;
            entityPool.heldLightMoments[0] = ivec4(0);
            entityPool.heldLightMoments[1] = ivec4(0);
        #endif
    }
}
