#ifndef LIB_REFLECTION_CONTINUATION_GLSL
#define LIB_REFLECTION_CONTINUATION_GLSL
#include "/fx/lib/VoxelReflectionRecord.glsl"

// Bias against the raster plane for depth testing, independently of the
// corner-safe voxel offset. The two representations have different coverage.
vec3 opaqueScreenOrigin(vec3 viewPos, vec3 geoNormal) {
    vec3 normal = normalize(mat3(gbufferModelView) * geoNormal);
    return viewPos + normal * clamp(0.012 + (-viewPos.z) * 0.001, 0.012, 0.06);
}

bool canContinueReflection(VoxelHitRecord record) {
    return max(record.transR, max(record.transG, record.transB)) > 0.0;
}

float traceReflectionScreenSegment(vec3 viewOrigin, vec3 direction, ivec2 px,
                         float minDist, out vec3 color, out float distance) {
    vec3 viewDir = normalize(mat3(gbufferModelView) * direction);
    ScreenReflectionHit hit = traceScreenPyramid(viewOrigin, viewDir, px, minDist);
    distance = hit.distance;
    return sampleScreenReflection(hit, viewOrigin, viewDir, true, false, color);
}

void applyReflectionTransmission(VoxelHitRecord record, float distance, inout vec3 color) {
    if (distance >= record.distance) color *= vec3(record.transR, record.transG, record.transB);
}

float continueReflection(VoxelHitRecord record, vec3 viewOrigin, vec3 direction, ivec2 px,
                         float minDist, out vec3 color, out float distance) {
    float weight = traceReflectionScreenSegment(viewOrigin, direction, px, minDist, color, distance);
    applyReflectionTransmission(record, distance, color);
    return weight;
}
#endif
