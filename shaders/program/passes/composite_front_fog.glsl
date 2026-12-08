#include "/lib/FrontFog.glsl"

#ifdef HALF_RES_FRONT_FOG
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(0.5, 0.5);
layout(rgba16f) uniform writeonly image2D diffuseWorkImg;

void main() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    if (isEyeInWater != 0 || any(greaterThanEqual(p, frontFogSize()))) return;

    ivec2 px = min(p * 2 + 1, renderRes() - 1);
    float depth = worldFrontDepth(px);
    float opaqueDepth = texelFetch(depthtex1, px, 0).r;
    bool hand = false, entity = false;
    if (opaqueDepth < 0.999999) readGBufferFlags(px, hand, entity);
    bool water = texelFetch(colortex7, px, 0).a < 0.5;
    #ifdef LOD_MOD_ACTIVE
        water = water || texelFetch(colortex3, px, 0).a > 0.0;
    #endif
    vec4 fog = vec4(0.0, 0.0, 0.0, 1.0);
    float dist = maxVolumetricFogDistance();
    if (!hand) {
        vec2 uv = (vec2(px) + 0.5) * texelSize();
        vec3 unitViewRay = normalize(screenToView(vec3(uv, 0.5)));
        vec3 dir = normalize(mat3(gbufferModelViewInverse) * unitViewRay);
        if (!sceneSkyDepth(depth)) dist = min(dist, length(screenToSceneView(uv, depth)));
        applyVolumetricFog(fog.rgb, dir, 0.0, dist, px, fog.a);
    }
    imageStore(diffuseWorkImg, p, roundHalf(fog));
    imageStore(diffuseWorkImg, p + frontFogGuideOffset(), vec4(dist, frontFogClass(depth, water, hand), 0.0, 0.0));
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
