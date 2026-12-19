#ifndef LIB_COMPACT_GUIDE_GLSL
#define LIB_COMPACT_GUIDE_GLSL
uniform sampler2D prevGuideTex;
// Keep the established x/w contract for all current and previous frame readers.
vec4 readSurfaceGuide(ivec2 coord) {
    vec2 data = texelFetch(prevGuideTex, coord, 0).rg;
    return vec4(data.x, 0.0, 0.0, data.y);
}
#endif
