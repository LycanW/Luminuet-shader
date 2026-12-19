#ifndef LIB_SCREEN_DEPTH_HIERARCHY_GLSL
#define LIB_SCREEN_DEPTH_HIERARCHY_GLSL

ivec2 screenRootOffset(ivec2 res) {
    return ivec2((res.x + 3) >> 2, 0);
}

float screenPixelCone(vec2 res) {
    return max(2.0 / (res.x * abs(gbufferProjection[0][0])),
               2.0 / (res.y * abs(gbufferProjection[1][1])));
}

float screenThickness(float z, float cone) {
    return clamp(0.035 + z * cone * 1.5, 0.035, 1.5);
}

// Bits 0..5 are the two signs of each world axis. Arbitrary normals
// always survive the direction test and go through per-pixel validation.
const uint screenOtherFace = 64u;
const uint screenFaceBits = 127u;

uint screenFaceMask(float packedNormal, vec3 eyeRay) {
    vec3 n = unpackNormal16(uint(packedNormal) & 65535u);
    vec3 axis = abs(n);
    uint bit = axis.x == 1.0 ? 1u : (axis.y == 1.0 ? 4u : (axis.z == 1.0 ? 16u : 0u));
    if (bit == 0u) return screenOtherFace;
    // Match the two-sided normal orientation used by the plane test.
    return dot(mat3(gbufferModelView) * axis, eyeRay) > 0.0 ? bit << 1u : bit;
}

uint screenRayMask(vec3 ray) {
    vec3 d = ray * mat3(gbufferModelView);
    return screenOtherFace | (d.x > 0.0 ? 2u : 1u) |
           (d.y > 0.0 ? 8u : 4u) | (d.z > 0.0 ? 32u : 16u);
}

// The ray is affine in inverse depth. Expand once per tile. Reserving
// seven mantissa bits rounds the lower bound OUTWARD when decoded.
vec2 encodeScreenRange(vec2 rangeZ, uint faces, float cone) {
    if (faces == 0u) return vec2(0.0);
    float pad = screenThickness(rangeZ.y, cone);
    float lower = 1.0 / (rangeZ.y + pad);
    float upper = 1.0 / max(1e-8, rangeZ.x - pad);
    return vec2(uintBitsToFloat((floatBitsToUint(lower) & ~screenFaceBits) | faces), upper);
}

bool screenRangeOverlaps(vec2 bounds, uint rayMask, float invA, float invB) {
    uint word = floatBitsToUint(bounds.x);
    float lower = uintBitsToFloat(word & ~screenFaceBits);
    return (word & rayMask) != 0u && max(invA, invB) >= lower && min(invA, invB) <= bounds.y;
}
#endif
