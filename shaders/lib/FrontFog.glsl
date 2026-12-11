#ifndef LIB_FRONT_FOG_GLSL
#define LIB_FRONT_FOG_GLSL

#include "/fx/lib/CompositeDepth.glsl"
#include "/fx/lib/TerrainFog.glsl"

#ifdef TERRAIN_FOG_HALF_RES
    #if defined(TERRAIN_FOG) && DEBUG_VIEW == 0
        #define HALF_RES_FRONT_FOG
    #endif
#endif

#ifdef HALF_RES_FRONT_FOG
// These tiles precede every FSR read/write of diffuseWork; no additional Iris image slot.
ivec2 frontFogSize() { return (renderRes() + 1) >> 1; }
ivec2 frontFogGuideOffset() { return displayRes(); }

float frontFogClass(float depth, bool water, bool hand) {
    if (hand) return 3.0;
    if (water) return 2.0;
    return sceneSkyDepth(depth) ? 1.0 : 0.0;
}

uniform sampler2D diffuseWorkTex;

void applyFrontFog(inout vec3 color, vec3 dir, float dist, ivec2 px, float depth, bool water, bool hand) {
    // The half-res pass omits hand samples. Preserve the original path on a world/hand overlap.
    if (!hand) {
        vec2 grid = (vec2(px) - 1.0) * 0.5;
        ivec2 base = ivec2(floor(grid));
        vec2 f = fract(grid);
        ivec2 maxPixel = frontFogSize() - 1;
        ivec2 guideOffset = frontFogGuideOffset();
        float kind = frontFogClass(depth, water, false);
        float tolerance = max(0.5, dist * 0.035);
        vec4 fogSum = vec4(0.0);
        float weightSum = 0.0;
        for (int y = 0; y < 2; ++y) {
            for (int x = 0; x < 2; ++x) {
                ivec2 q = clamp(base + ivec2(x, y), ivec2(0), maxPixel);
                vec2 guide = texelFetch(diffuseWorkTex, q + guideOffset, 0).rg;
                if (guide.y != kind) continue;
                float depthWeight = 1.0 - smoothstep(0.25 * tolerance, tolerance, abs(guide.x - dist));
                float weight = depthWeight * (x == 0 ? 1.0 - f.x : f.x) * (y == 0 ? 1.0 - f.y : f.y);
                fogSum += texelFetch(diffuseWorkTex, q, 0) * weight;
                weightSum += weight;
            }
        }
        if (weightSum > 1e-4) {
            vec4 fog = fogSum / weightSum;
            color = color * fog.a + fog.rgb;
            return;
        }
    }
    // Thin coverage can miss every half-res sample. March the actual ray rather than leak fog across an edge.
    applyVolumetricFog(color, dir, 0.0, dist, px);
}
#endif

#endif
