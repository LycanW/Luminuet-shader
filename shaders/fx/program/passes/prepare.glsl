
// Pass: Build Level-1 4x4x4 brick occupancy (40 x 24 x 40) from voxelGridTex (<0.03ms early-exit!).
#define STAGE_BRICK_WRITE
#include "/lib/Resources.glsl"

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(10, 6, 10); // exact 40 x 24 x 40 bricks

layout(std430,binding=9) restrict buffer AADFData { uvec4 headers[600]; uint boxes[38400]; uvec4 prevMask[38400]; };
void main() {
    ivec3 brick = ivec3(gl_GlobalInvocationID.xyz);
    if (any(greaterThanEqual(brick, ivec3(BRICK_RES_XZ, BRICK_RES_Y, BRICK_RES_XZ)))) return;

    ivec3 base = brick << 2;
    uint id=uint(brick.x+40*(brick.z+40*brick.y));
    uvec2 mask=uvec2(0u);
    for(int i=0;i<32;++i) {
        ivec3 p=base+ivec3(i&3,(i>>2)&3,i>>4);
        uvec2 pair=uvec2(texelFetch(voxelGridTex,p,0).r,texelFetch(voxelGridTex,p+ivec3(0,0,2),0).r);
        mask|=(pair&CELL_TERRAIN)<<uint(i);
    }
    uint occ=uint(any(notEqual(mask,uvec2(0u))));
#ifdef ENTITY_REFLECTIONS_ENABLED
    if((ENTITY_BRICK_BITS(id>>5u)&(1u<<(id&31u)))!=0u) {
        for(int i=0;i<32;++i) {
            ivec3 p=base+ivec3(i&3,(i>>2)&3,i>>4);
            uint slot=voxelLinearIndex(p);
            uvec2 pair=uvec2(ENTITY_HEAD(slot),ENTITY_HEAD(slot+2u*uint(VOXEL_RES_XZ)));
            mask|=uvec2(notEqual(pair,uvec2(PRIM_END)))<<uint(i);
        }
    }
#endif
    bool same=all(equal(prevMask[id].xy,mask)) && frameCounter!=0;
    prevMask[id]=uvec4(mask,uint(same),0u);
    imageStore(brickOccImg, brick, uvec4(occ));
}
