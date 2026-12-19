#include "/lib/Resources.glsl"

// The lighting denoiser has finished with lightGuideImg. Composite overwrites
// it after translucency. Store depth bounds here without another frame buffer.
layout(local_size_x = 4, local_size_y = 4) in;
layout(rgba32f) uniform writeonly image2D lightGuideImg;
#include "/fx/lib/CompactGuide.glsl"
#include "/fx/lib/ScreenDepthHierarchy.glsl"
shared vec2 ranges[16];
shared uint faceMasks[16];

void main() {
    ivec2 res = renderRes();
    ivec2 group = ivec2(gl_WorkGroupID.xy);
    if (any(greaterThanEqual(group * 16, res))) return;
    ivec2 tile = ivec2(gl_GlobalInvocationID.xy);
    ivec2 guideOffset = prevGuideOffset(frameCounter);
    vec2 bounds = vec2(1e30, 0.0);
    uint faces = 0u;
    float cone = screenPixelCone(vec2(res));
    for (int y = 0; y < 4; ++y) for (int x = 0; x < 4; ++x) {
        ivec2 px = tile * 4 + ivec2(x, y);
        if (any(greaterThanEqual(px, res))) continue;
        vec4 guide = readSurfaceGuide(px + guideOffset);
        if (guide.w <= 0.0) continue;
        bounds = vec2(min(bounds.x, guide.w), max(bounds.y, guide.w));
        vec3 eyeRay = screenToView(vec3((vec2(px) + 0.5) / vec2(res), 0.5));
        faces |= screenFaceMask(guide.x, eyeRay);
    }
    uint lane = gl_LocalInvocationIndex;
    ranges[lane] = bounds;
    faceMasks[lane] = faces;
    bounds = encodeScreenRange(bounds, faces, cone);
    barrier();
    vec2 parent = vec2(0.0);
    if (lane == 0u) {
        parent = ranges[0];
        for (int i = 1; i < 16; ++i) {
            parent = vec2(min(parent.x, ranges[i].x), max(parent.y, ranges[i].y));
            faces |= faceMasks[i];
        }
        parent = encodeScreenRange(parent, faces, cone);
    }
    if (all(lessThan(tile * 4, res)))
        imageStore(lightGuideImg, tile, vec4(bounds, parent));
}
