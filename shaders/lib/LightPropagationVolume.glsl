#ifndef LIB_LIGHT_PROPAGATION_VOLUME_GLSL
#define LIB_LIGHT_PROPAGATION_VOLUME_GLSL

#include "/lib/Resources.glsl"

#ifdef LPV_BLOCK_LIGHT
// Exact 1:1 alignment with the 160x96x160 terrain voxel grid (zero offset!).
const ivec3 lpvSize = ivec3(VOXEL_RES_XZ, VOXEL_RES_Y, VOXEL_RES_XZ);
// Scale stored FP16 energy up by 16x so distant tail values stay well above FP16 subnormals.
const float LPV_SEED_SCALE = 16.0;
const float LPV_DAMPING = 0.955;
// Robin boundary diffuse wall-bounce fraction (prevents Vantablack dipole collapse on floors & caves).
const float LPV_WALL_BOUNCE = 0.72;
// Linear steady-state match to rasterBlockLighting across 2..12 blocks, with a soft shoulder
// that tames d=0 under-torch hotspots and large lava lakes while preserving exact hue.
const float LPV_READ_SCALE = 0.24 / LPV_SEED_SCALE;

bool inLpvBounds(ivec3 cell) {
    return inVoxelBounds(cell);
}
#endif

#ifndef LPV_BUILD
#ifdef LPV_BLOCK_LIGHT
uniform sampler3D lpvLightATex;

vec3 sampleLpvAt(vec3 voxelPos) {
    // Hardware trilinear filter over L1-sqrt encoded light and validity together.
    // Solid cells store vec4(0), so dividing by light.a excludes walls without darkening air.
    vec3 uv = clamp(voxelPos, vec3(0.5), vec3(lpvSize) - 0.5) / vec3(lpvSize);
    vec4 light = textureLod(lpvLightATex, uv, 0.0);
    if (light.a <= 1e-4) return vec3(0.0);
    vec3 enc = light.rgb / max(light.a, 0.06);
    return enc * dot(enc, vec3(1.0));
}
#endif

vec3 lpvBlockLighting(vec3 worldPos, vec3 geoNormal, vec3 shadeNormal, vec3 fallback) {
    #ifdef LPV_BLOCK_LIGHT
        // Sample on the receiver's air side. At a cube face the interpolation
        // footprint lies in the layer in front of the face, away from its interior.
        vec3 samplePos = worldPos + geoNormal * 0.52;
        // Radial XZ fade stays strictly inside voxelDistance (88 blocks) even on 45-degree diagonals.
        float weightXZ = 1.0 - smoothstep(66.0, 74.0, length(samplePos.xz));
        float weightY  = 1.0 - smoothstep(36.0, 42.0, abs(samplePos.y));
        float weight = weightXZ * weightY;
        if (weight > 0.0) {
            vec3 vPos = worldToVoxelPos(samplePos);
            vec3 energy = sampleLpvAt(vPos);
            vec3 linearLight = energy * LPV_READ_SCALE;
            float peak = maxOf(linearLight);
            // Hue-preserving linear conversion with a gentle highlight shoulder for d=0 / lava seas.
            vec3 blockLight = linearLight / (1.0 + peak * 12.0);

            // Continuous tangent-plane normal relief for LabPBR normal maps only.
            // Flat surfaces (shadeNormal == geoNormal) skip this completely (zero extra taps, zero grid seams).
            vec3 normalDelta = shadeNormal - geoNormal;
            if (dot(normalDelta, normalDelta) > 1e-4 && peak > 1e-6) {
                vec3 up = abs(geoNormal.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
                vec3 T = normalize(cross(up, geoNormal));
                vec3 B = cross(geoNormal, T);
                float gT = maxOf(sampleLpvAt(vPos + T * 0.5)) - maxOf(sampleLpvAt(vPos - T * 0.5));
                float gB = maxOf(sampleLpvAt(vPos + B * 0.5)) - maxOf(sampleLpvAt(vPos - B * 0.5));
                vec3 grad = T * gT + B * gB;
                float gradLen = length(grad);
                if (gradLen > 1e-6) {
                    float dirStrength = saturate(gradLen / max(maxOf(energy) * 1.25, 1e-5));
                    float deltaProj = dot(normalDelta, grad / gradLen);
                    blockLight *= clamp(1.0 + 0.45 * deltaProj * dirStrength, 0.65, 1.30);
                }
            }
            return mix(fallback, blockLight, weight);
        }
    #endif
    return fallback;
}

vec3 lpvBlockLighting(vec3 worldPos, vec3 geoNormal, vec3 fallback) {
    return lpvBlockLighting(worldPos, geoNormal, geoNormal, fallback);
}
#endif

#endif
