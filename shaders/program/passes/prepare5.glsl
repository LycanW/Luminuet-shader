
// Precompute 6-axis diffuse sky irradiance (for raster sky ambient, water, and hand).
#include "/fx/lib/Atmosphere.glsl"

layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(1, 1, 1);

layout(rgba16f) uniform writeonly image2D handSkyIrradianceImg;

shared vec3 skyDirections[64];
shared vec3 openSky[64];

void main() {
    uint index = gl_LocalInvocationIndex;

    float y = (float(index) + 0.5) / float(gl_WorkGroupSize.x);
    #ifndef LUMITHOS_OVERWORLD
        y = y * 2.0 - 1.0;
    #endif
    float azimuth = float(index) * 2.39996323;
    float radius = sqrt(1.0 - y * y);
    vec3 direction = vec3(radius * cos(azimuth), y, radius * sin(azimuth));
    skyDirections[index] = direction;
    openSky[index] = evalSky(direction, false);
    barrier();

    if (index < 6u) {
        vec3 axis = vec3(0.0);
        axis[index / 2u] = (index & 1u) == 0u ? 1.0 : -1.0;
        vec3 openIrradiance = vec3(0.0);
        for (uint ray = 0u; ray < gl_WorkGroupSize.x; ++ray) {
            float cosine = max(dot(axis, skyDirections[ray]), 0.0);
            openIrradiance += openSky[ray] * cosine;
        }
        float scale = 2.0 / float(gl_WorkGroupSize.x);
        #ifndef LUMITHOS_OVERWORLD
            scale *= 2.0;
        #endif
        vec4 outIrr = vec4(openIrradiance * scale, 0.0);
        imageStore(handSkyIrradianceImg, ivec2(index, 0), outIrr);
        imageStore(handSkyIrradianceImg, ivec2(index, 1), outIrr);
    }
}
