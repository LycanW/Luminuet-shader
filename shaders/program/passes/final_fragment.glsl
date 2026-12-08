#include "/lib/Config.glsl"

#ifdef LUMI_FSR_REQUIRES_TAA
    #define main renderFinalColor
#endif
#include "/fx/program/passes/final_fragment.glsl"

#ifdef LUMI_FSR_REQUIRES_TAA
#undef main

// "FSR REQUIRES TAA", packed as row-major 5x6 glyphs to avoid a texture binding.
const uint fsrNoticeGlyphs[16] = uint[16](
    0x0210bc3fu, 0x1f08383eu, 0x2292be2fu, 0x00000000u,
    0x2292be2fu, 0x3e10bc3fu, 0x2c9ac62eu, 0x1d18c631u,
    0x1c42108eu, 0x2292be2fu, 0x3e10bc3fu, 0x1f08383eu,
    0x00000000u, 0x0842109fu, 0x231fc62eu, 0x231fc62eu
);

vec3 drawFsrNotice(vec3 color, ivec2 px, ivec2 res) {
    const ivec2 textSize = ivec2(fsrNoticeGlyphs.length() * 6 - 1, 6);
    const ivec2 padding = ivec2(7, 5);
    const ivec2 panel = textSize + 2 * padding;
    int scale = max(1, min((res.y + 180) / 360, res.x / panel.x));
    ivec2 origin = ivec2((res.x - panel.x * scale) / 2, 7 * scale);
    ivec2 p = ivec2(px.x, res.y - 1 - px.y) - origin;
    if (any(lessThan(p, ivec2(0))) || any(greaterThanEqual(p, panel * scale))) return color;
    if (p.y < scale) return vec3(1.0, 0.67, 0.20);
    ivec2 glyphPx = p / scale - padding;
    if (all(greaterThanEqual(glyphPx, ivec2(0))) && all(lessThan(glyphPx, textSize))) {
        int column = glyphPx.x % 6;
        uint glyph = fsrNoticeGlyphs[glyphPx.x / 6];
        if (column < 5 && ((glyph >> uint(glyphPx.y * 5 + column)) & 1u) != 0u) return vec3(1.0, 0.93, 0.80);
    }
    return mix(color, vec3(0.04, 0.03, 0.02), 0.92);
}

void main() {
    renderFinalColor();
    fragColor.rgb = drawFsrNotice(fragColor.rgb, ivec2(gl_FragCoord.xy), displayRes());
}
#endif
