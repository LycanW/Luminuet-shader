#version 430 compatibility
#define LUMITHOS_OVERWORLD
#define STAGE_SUPER_WRITE
#include "/lib/Resources.glsl"
layout(local_size_x=4,local_size_y=4,local_size_z=4) in;
const ivec3 workGroups=ivec3(10,6,10);
layout(std430,binding=9) restrict buffer AADFData {
    uvec4 headers[600];
    uint boxes[38400];
};
shared uint bits[2];
shared uint hasTerrain;
shared uint reuse;
shared uint errors;

// Cartesian product of inclusive x,y,z ranges in a 4x4x4 mask.
bool clearBox(ivec3 lo,ivec3 hi,uvec2 occ) {
    ivec3 spans=((ivec3(2)<<hi)-(ivec3(1)<<lo));
    uint xy=(uint(spans.x)*0x11111111u)&(0x00010001u*
        ((uint(spans.y)&1u)*15u+ (uint(spans.y)&2u)*120u+
         (uint(spans.y)&4u)*960u+(uint(spans.y)&8u)*7680u));
    uvec2 z=(uvec2(spans.z)>>uvec2(0,2))&3u;
    uvec2 slabs=(z&1u)*65535u | ((z>>1u)*0xffff0000u);
    return all(equal(occ&xy&slabs,uvec2(0u)));
}
uint expandBox(ivec3 p,uvec2 occ) {
    ivec3 lo=p,hi=p;
    for(int axis=0;axis<3;axis++){
        for(int k=0;k<3;k++){
            if(lo[axis]==0) break;
            ivec3 a=lo; a[axis]--;
            if(!clearBox(a,hi,occ)) break;
            lo=a;
        }
        for(int k=0;k<3;k++){
            if(hi[axis]==3) break;
            ivec3 b=hi; b[axis]++;
            if(!clearBox(lo,b,occ)) break;
            hi=b;
        }
    }
    return uint(lo.x|(lo.y<<2)|(lo.z<<4)|(hi.x<<6)|(hi.y<<8)|(hi.z<<10));
}
void main(){
    uint i=gl_LocalInvocationIndex;
    if(i<2u) bits[i]=0u;
    if(i==0u) { errors=0u; hasTerrain=0u; }
    barrier();
    ivec3 b=ivec3(gl_GlobalInvocationID);
    bool filled=texelFetch(brickOccTex,b,0).r!=0u;
    if(filled) atomicOr(hasTerrain,1u);
#ifdef ENTITY_REFLECTIONS_ENABLED
    uint index=entityNodeIndex(b,BRICK_RES_XZ);
    filled=filled || (ENTITY_BRICK_BITS(index>>5u)&(1u<<(index&31u)))!=0u;
#endif
    if(filled) atomicOr(bits[i>>5u],1u<<(i&31u));
    barrier();
    uvec2 occ=uvec2(bits[0],bits[1]);
    uvec3 g=gl_WorkGroupID;
    uint row=g.x+10u*(g.y+6u*g.z);
    bool mixed=any(notEqual(occ,uvec2(0)))&&any(notEqual(occ,uvec2(~0u)));
    if(i==0u){
        imageStore(superOccImg,ivec3(g),uvec4(hasTerrain));
        uvec4 prev=headers[row];
        reuse=uint(prev.z==0x41414446u && all(equal(prev.xy,occ)) && frameCounter!=0);
        headers[row]=uvec4(occ,0x41414446u,reuse+2u*uint(mixed));
    }
    barrier();
    if(!mixed) return;
#if !defined(FULL_BUILD) && !defined(CHECK_CACHE)
    if(reuse!=0u) return;
#endif
    if(!filled){
        uint addr=uint(b.x+40*(b.z+40*b.y));
        uint box=expandBox(ivec3(gl_LocalInvocationID),occ);
#ifdef CHECK_CACHE
        if(reuse!=0u && boxes[addr]!=box) atomicAdd(errors,1u);
        if(reuse==0u)
#endif
        boxes[addr]=box;
    }
#ifdef CHECK_CACHE
    barrier();
    if(i==0u) headers[row].w+=errors*4u;
#endif
}
