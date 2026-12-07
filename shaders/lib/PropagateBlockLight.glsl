// Temporal ping-pong block-light propagation on the full 160x96x160 voxel grid.
// Each dispatch advances two diffusion steps in shared memory (no inter-group races).
// prepare8 reprojects last frame's lpvLightATex -> lpvLightBImg (+2 steps);
// prepare9 advances lpvLightBTex -> lpvLightAImg (+2 steps, 4 steps/frame total) with LPV_FINAL masking.
#define LPV_BUILD
#include "/lib/LightPropagationVolume.glsl"

#ifdef LPV_BLOCK_LIGHT
layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;
const ivec3 workGroups = ivec3(20, 12, 40); // exact 160 x 96 x 160

uniform sampler3D lpvSeedTex;
#ifdef LPV_TO_A
layout(rgba16f) uniform writeonly image3D lpvLightAImg;
uniform sampler3D lpvLightBTex;
#else
layout(rgba16f) uniform writeonly image3D lpvLightBImg;
uniform sampler3D lpvLightATex;
#endif

const ivec3 lpvTileSize = ivec3(gl_WorkGroupSize);
const ivec3 lpvInputSize = lpvTileSize + 4;
const ivec3 lpvMiddleSize = lpvTileSize + 2;
const int lpvInputCount = lpvInputSize.x * lpvInputSize.y * lpvInputSize.z;
const int lpvMiddleCount = lpvMiddleSize.x * lpvMiddleSize.y * lpvMiddleSize.z;
const int lpvGroupCount = lpvTileSize.x * lpvTileSize.y * lpvTileSize.z;
shared vec4 lpvTile[lpvInputCount + lpvMiddleCount];

ivec3 lpvTileCell(int index, ivec3 size) {
    return ivec3(index % size.x, (index / size.x) % size.y, index / (size.x * size.y));
}

int lpvTileIndex(ivec3 cell, ivec3 size) {
    return cell.x + size.x * (cell.y + size.y * cell.z);
}

vec4 lpvInitialEnergy(ivec3 cell, ivec3 camDelta, bool resetHistory) {
    if (!inLpvBounds(cell)) return vec4(0.0);
    #ifdef LPV_FROM_HISTORY
        vec4 seed = texelFetch(lpvSeedTex, cell, 0);
        // Solid cells immediately re-inject emitter radiance or cut off newly placed walls on frame 1.
        if (seed.a < 0.0) return seed;
        ivec3 prevCell = cell + camDelta;
        if (resetHistory || !inLpvBounds(prevCell)) {
            return vec4(seed.a == 0.0 ? vec3(0.0) : seed.rgb, seed.a);
        }
        vec4 prev = texelFetch(lpvLightATex, prevCell, 0);
        // Decode perceptual L1-sqrt storage back to linear radiance (exact algebraic inverse).
        vec3 prevRgb = prev.rgb * dot(prev.rgb, vec3(1.0));
        // Carry previous open/transmitting radiance; anchor open emitters without runaway self-addition.
        vec3 initRgb = seed.a == 0.0 ? prevRgb : max(seed.rgb, prevRgb);
        return vec4(initRgb, seed.a);
    #else
        return texelFetch(lpvLightBTex, cell, 0);
    #endif
}

void lpvFaceAccum(int idx, inout vec3 sum, inout float weight) {
    vec4 s = lpvTile[idx];
    sum += s.rgb;
    // Open (+1), transmitting (0), and solid emitters (-0.5) count as contributing;
    // solid non-emitting walls (-1) are excluded so Robin boundary reflects diffuse bounce.
    weight += float(s.a > -0.75);
}

void lpvEdgeAccum(int centre, int a, int b, inout vec3 sum, inout float weight) {
    // At least one of the two axial routes must be open air. If both are
    // blocked or tinted, only the axial stencil can carry that light.
    float pa = lpvTile[centre + a].a;
    float na = lpvTile[centre - a].a;
    float pb = lpvTile[centre + b].a;
    float nb = lpvTile[centre - b].a;

    vec4 sPP = lpvTile[centre + a + b];
    float gPP = float(max(pa, pb) > 0.0);
    sum += sPP.rgb * gPP;
    weight += gPP * float(sPP.a > -0.75);

    vec4 sPN = lpvTile[centre + a - b];
    float gPN = float(max(pa, nb) > 0.0);
    sum += sPN.rgb * gPN;
    weight += gPN * float(sPN.a > -0.75);

    vec4 sNP = lpvTile[centre - a + b];
    float gNP = float(max(na, pb) > 0.0);
    sum += sNP.rgb * gNP;
    weight += gNP * float(sNP.a > -0.75);

    vec4 sNN = lpvTile[centre - a - b];
    float gNN = float(max(na, nb) > 0.0);
    sum += sNN.rgb * gNN;
    weight += gNN * float(sNN.a > -0.75);
}

vec4 lpvSpread(ivec3 cell, int centre, ivec3 size) {
    if (!inLpvBounds(cell)) return vec4(0.0);
    vec4 seed = texelFetch(lpvSeedTex, cell, 0);
    if (seed.a < 0.0) return seed;

    int y = size.x;
    int z = size.x * size.y;
    vec3 faces = vec3(0.0);
    float faceW = 0.0;
    lpvFaceAccum(centre - 1, faces, faceW);
    lpvFaceAccum(centre + 1, faces, faceW);
    lpvFaceAccum(centre - y, faces, faceW);
    lpvFaceAccum(centre + y, faces, faceW);
    lpvFaceAccum(centre - z, faces, faceW);
    lpvFaceAccum(centre + z, faces, faceW);

    vec3 edges = vec3(0.0);
    float edgeW = 0.0;
    lpvEdgeAccum(centre, 1, y, edges, edgeW);
    lpvEdgeAccum(centre, 1, z, edges, edgeW);
    lpvEdgeAccum(centre, y, z, edges, edgeW);

    // Weight face neighbours twice as much as edge neighbours for isotropic spread.
    // Robin boundary condition: opaque walls reflect a diffuse fraction (LPV_WALL_BOUNCE)
    // instead of absorbing 100% like Vantablack, preventing 1/r^3 floor/cave collapse
    // while strictly preserving non-amplification (activeWeight <= openWeight <= denom).
    float openWeight = 2.0 * faceW + edgeW;
    float denom = mix(24.0, max(openWeight, 1.0), LPV_WALL_BOUNCE);
    vec3 incoming = (2.0 * faces + edges) * (LPV_DAMPING / denom);
    // Open emitters use max(seed, incoming) so lava lakes never runaway-amplify while
    // adjacent multi-colour emitters still mix cleanly across channels.
    vec3 energy = seed.a == 0.0 ? incoming * seed.rgb : max(seed.rgb, incoming);
    return vec4(energy, seed.a);
}

void main() {
    ivec3 camDelta = cameraPositionInt - previousCameraPositionInt;
    bool resetHistory = (frameCounter <= 1) || (maxOf(abs(camDelta)) >= 16);

    ivec3 base = ivec3(gl_WorkGroupID) * lpvTileSize;
    int lane = int(gl_LocalInvocationIndex);
    for (int i = lane; i < lpvInputCount; i += lpvGroupCount) {
        ivec3 cell = base + lpvTileCell(i, lpvInputSize) - 2;
        lpvTile[i] = lpvInitialEnergy(cell, camDelta, resetHistory);
    }
    barrier();
    for (int i = lane; i < lpvMiddleCount; i += lpvGroupCount) {
        ivec3 local = lpvTileCell(i, lpvMiddleSize);
        int centre = lpvTileIndex(local + 1, lpvInputSize);
        lpvTile[lpvInputCount + i] = lpvSpread(base + local - 1, centre, lpvInputSize);
    }
    barrier();
    ivec3 cell = ivec3(gl_GlobalInvocationID.xyz);
    int centre = lpvInputCount + lpvTileIndex(ivec3(gl_LocalInvocationID) + 1, lpvMiddleSize);
    vec4 light = lpvSpread(cell, centre, lpvMiddleSize);
    #ifdef LPV_FINAL
        // Opaque emitters are sources for propagation, but not valid probes
        // when shading a surface on the opposite side of a wall.
        float valid = float(light.a >= 0.0);
        // Store in perceptual L1-sqrt space (rgb / sqrt(r+g+b)): cuts exponential Mach bands
        // in half during hardware trilinear filtering while conserving 100% energy on color mixes.
        float sumE = dot(max(light.rgb, vec3(0.0)), vec3(1.0));
        vec3 encoded = (sumE > 1e-8) ? (max(light.rgb, vec3(0.0)) * inversesqrt(sumE)) : vec3(0.0);
        light = vec4(encoded * valid, valid);
    #endif
    #ifdef LPV_TO_A
        imageStore(lpvLightAImg, cell, light);
    #else
        imageStore(lpvLightBImg, cell, light);
    #endif
}
#else
layout(local_size_x = 1) in;
void main() {}
#endif
