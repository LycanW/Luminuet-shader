#include "/lib/Resources.glsl"
#include "/fx/lib/ScreenDepthHierarchy.glsl"

// One invocation per 64x64 region. The 16x16 children are already padded,
// so their union can be reduced directly in inverse depth.
const vec2 workGroupsRender = vec2(0.015625, 0.015625);
layout(local_size_x = 8, local_size_y = 8) in;
layout(rgba32f) uniform image2D lightGuideImg;

void main() {
    ivec2 root = ivec2(gl_GlobalInvocationID.xy);
    ivec2 res = renderRes();
    if (any(greaterThanEqual(root * 64, res))) return;
    uint lower = floatBitsToUint(1e30);
    float upper = 0.0;
    uint faces = 0u;
    for (int y = 0; y < 4; ++y) for (int x = 0; x < 4; ++x) {
        ivec2 child = root * 4 + ivec2(x, y);
        if (any(greaterThanEqual(child * 16, res))) continue;
        vec2 bounds = imageLoad(lightGuideImg, child * 4).zw;
        if (bounds.y <= 0.0) continue;
        uint word = floatBitsToUint(bounds.x);
        lower = min(lower, word & ~screenFaceBits);
        upper = max(upper, bounds.y);
        faces |= word & screenFaceBits;
    }
    // The root strip is disjoint from all child reads.
    imageStore(lightGuideImg, root + screenRootOffset(res),
               vec4(uintBitsToFloat(lower | faces), upper, 0.0, 0.0));
}
