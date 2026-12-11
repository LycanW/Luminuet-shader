#ifndef LIB_CONFIG_GLSL
#define LIB_CONFIG_GLSL

#include "/fx/lib/Dimension.glsl"

// ---- Voxel Grid Resolution (160 x 96 x 160 = +/-80m XZ, +/-48m Y around camera) ----
#define VOXEL_RES_XZ 160
#define VOXEL_RES_Y  96
#define BRICK_RES_XZ 40
#define BRICK_RES_Y  24
#define SUPER_RES_XZ 10
#define SUPER_RES_Y  6
#define TOTAL_VOXELS 2457600u

#include "/fx/lib/VoxelTraceConfig.glsl"

// ---- Feature Toggles (Luminuet Raster Pipeline) ----
#define LPV_BLOCK_LIGHT
#define SPECULAR_REFLECTIONS
#define SPECULAR_SSR
//#define VOXEL_GLOBAL_REFLECTIONS
#define ENTITY_REFLECTIONS

#if defined(LPV_BLOCK_LIGHT) || (defined(SPECULAR_REFLECTIONS) && defined(VOXEL_GLOBAL_REFLECTIONS))
    #define VOXEL_SCENE_ACTIVE
#endif
#define TAA_ENABLED
#define FSR_ENABLED
// FSR 3.1 preset: Ultra Quality, Quality, Balanced, Performance.
#define FSR_QUALITY 2 // [1 2 3 4]

#if defined(TAA_ENABLED) && defined(FSR_ENABLED)
    #define RENDER_SCALE FSR_QUALITY
#else
    #define RENDER_SCALE 0
    #ifdef FSR_ENABLED
        #define LUMI_FSR_REQUIRES_TAA
    #endif
#endif

#define RCAS_ENABLED
#define RCAS_SHARPNESS 0.35 // [0.0 0.10 0.20 0.35 0.50 0.70 0.85 1.0]

#ifdef TAA_ENABLED
    #ifdef RCAS_ENABLED
        #if DEBUG_VIEW == 0
            #define RCAS_ACTIVE
        #endif
    #endif
#endif

#define BLOCK_PARALLAX
#define BLOCK_PARALLAX_DEPTH 0.25 // [0.05 0.10 0.15 0.20 0.25 0.30]

// Camera exposure controls. EXPOSURE is saved as a multiplier and displayed in stops.
#define AUTO_EXPOSURE
#define CAMERA_METERING_MODE 3 // [0 2 1 3]
//#define CAMERA_VIEWFINDER
#define EXPOSURE 1.0 // [0.0625 0.125 0.25 0.5 0.75 1.0 1.25 1.5 2.0 3.0 4.0 8.0 16.0 22.627417 32.0 64.0]
#define CAMERA_MIN_EV -4.0 // [-8.0 -7.0 -6.0 -5.0 -4.0 -3.0 -2.0 -1.0 0.0]
#define CAMERA_MAX_EV 4.5 // [0.0 1.0 2.0 3.0 3.5 4.0 4.5 5.0 5.5 6.0 7.0 8.0]
#define CAMERA_ADAPT_BRIGHT 0.45 // [0.15 0.25 0.35 0.45 0.6 0.8 1.0 1.5 2.0 3.0]
#define CAMERA_ADAPT_DARK 1.25 // [0.25 0.5 0.75 1.0 1.25 1.5 2.0 2.5 3.0 4.0]
#define CAMERA_AUTO_WHITE_BALANCE
#define CAMERA_COLOR_TEMPERATURE 6500 // [2000 2250 2500 2750 2850 3000 3200 3500 3800 4000 4500 5000 5200 5500 5750 6000 6250 6500 6750 7000 7250 7500 8000 8500 9000 9500 10000]
#define CAMERA_COLOR_TINT 0 // [-20 -15 -10 -8 -6 -4 -2 0 2 4 6 8 10 15 20]

// Tonemapper: 0 = AgX (Default), 1 = GT7, 2 = PBR Neutral, 3 = ACES
#define TONEMAP_MODE 0 // [0 1 2 3]
#define BLOOM_ENABLED
#define BLOOM_STRENGTH 0.06 // [0.02 0.04 0.06 0.08 0.12 0.16]
#define WATER_PARALLAX
#define WATER_CAUSTICS
#define WAVE_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define AERIAL_PERSPECTIVE
#define TERRAIN_FOG
//#define TERRAIN_FOG_MEDIUM
//#define TERRAIN_FOG_HALF_RES
#define FOG_DENSITY 1.0 // [0.25 0.5 0.75 1.0 1.5 2.0]
#define STAR_INTENSITY 1.0 // [0.0 0.5 1.0 1.5 2.0]
#define VOLUMETRIC_CLOUDS
#define CLOUD_MODE 1 // [0 1]
#define CLOUD_COVERAGE 0.45 // [0.20 0.30 0.40 0.45 0.55 0.65 0.80]
#define CLOUD_ALTITUDE 192.0 // [140.0 160.0 192.0 220.0 256.0 300.0]
//#define CLOUD_SHADOWS
#define DEBUG_VIEW 0 // [0 1 2 3 4]

#if defined(LUMITHOS_OVERWORLD) && defined(SPECULAR_REFLECTIONS) && defined(SPECULAR_SSR) && defined(VOXEL_GLOBAL_REFLECTIONS)
    #define LUMI_QUEUED_REFLECTIONS
#endif

#if defined(TAA_ENABLED) && DEBUG_VIEW == 0
    // PrepareInputs writes zero to rawMasks.r; transparency is in rawMasks.g.
    #define LUMI_FSR_ZERO_RAW_REACTIVE_MASK
    #if RENDER_SCALE == 0
        #define LUMI_FSR_NATIVE_AA
    #endif
#endif

#ifndef TERRAIN_FOG_MEDIUM
    #define LUMI_FOG_NO_TERRAIN_MEDIUM
#endif

// Keep the settings shared, but never run the Overworld cloud renderer in a
// dimension without its atmosphere. The shadow pass still captures geometry.
#ifndef LUMITHOS_OVERWORLD
    #undef TERRAIN_FOG
    #undef VOLUMETRIC_CLOUDS
    #undef CLOUD_SHADOWS
#endif

// ---- Lighting Tuning ----
#define EMISSIVE_SCALE        3.5
#define SPECULAR_ROUGH_CUTOFF 0.65
#define SPECULAR_MAX_STEPS    96

// ---- Shadow Map Constants ----
const int   shadowMapResolution = 2048; // [1024 2048 3072 4096]
const float shadowDistance      = 256.0; // [128.0 192.0 256.0 320.0]
const float voxelDistance       = 88.0; // Unculled 360-deg radius for 160x96x160 voxel grid (reversed culling)
const float shadowIntervalSize  = 2.0;
const float sunPathRotation     = -35.0; // [-90.0 -89.0 -88.0 -87.0 -86.0 -85.0 -84.0 -83.0 -82.0 -81.0 -80.0 -79.0 -78.0 -77.0 -76.0 -75.0 -74.0 -73.0 -72.0 -71.0 -70.0 -69.0 -68.0 -67.0 -66.0 -65.0 -64.0 -63.0 -62.0 -61.0 -60.0 -59.0 -58.0 -57.0 -56.0 -55.0 -54.0 -53.0 -52.0 -51.0 -50.0 -49.0 -48.0 -47.0 -46.0 -45.0 -44.0 -43.0 -42.0 -41.0 -40.0 -39.0 -38.0 -37.0 -36.0 -35.0 -34.0 -33.0 -32.0 -31.0 -30.0 -29.0 -28.0 -27.0 -26.0 -25.0 -24.0 -23.0 -22.0 -21.0 -20.0 -19.0 -18.0 -17.0 -16.0 -15.0 -14.0 -13.0 -12.0 -11.0 -10.0 -9.0 -8.0 -7.0 -6.0 -5.0 -4.0 -3.0 -2.0 -1.0 0.0 1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0 9.0 10.0 11.0 12.0 13.0 14.0 15.0 16.0 17.0 18.0 19.0 20.0 21.0 22.0 23.0 24.0 25.0 26.0 27.0 28.0 29.0 30.0 31.0 32.0 33.0 34.0 35.0 36.0 37.0 38.0 39.0 40.0 41.0 42.0 43.0 44.0 45.0 46.0 47.0 48.0 49.0 50.0 51.0 52.0 53.0 54.0 55.0 56.0 57.0 58.0 59.0 60.0 61.0 62.0 63.0 64.0 65.0 66.0 67.0 68.0 69.0 70.0 71.0 72.0 73.0 74.0 75.0 76.0 77.0 78.0 79.0 80.0 81.0 82.0 83.0 84.0 85.0 86.0 87.0 88.0 89.0 90.0]
const float ambientOcclusionLevel = 1.0;
const bool  shadowtex0Nearest   = true;
const bool  shadowtex1Nearest   = true;
const bool  shadowcolor0Nearest = true;

/*
    const int colortex0Format = RGBA16F;  // lit scene / final
    const int colortex1Format = RG32UI;   // G-Buffer 0: albedoRGB8+sky8, pbr+flags+sss+ao
    const int colortex2Format = RG32UI;   // Packed normals; lightmap, vertex AO and grid face flag
    const int colortex3Format = RGBA16F;  // Diffuse GI, then LOD water radiance
    const int colortex4Format = RGBA16F;  // Specular GI, then LOD water transmission (alpha retains mirror hit distance)
    const int colortex5Format = RGBA16F;  // Previous frame lit color (for SSRT/SSR reuse)
    const int colortex6Format = RGBA16F;  // Translucent in-scattered + reflected radiance (rgb), layer opacity (a)
    const int colortex7Format = RGBA16F;  // Transmittance (RGB); zero alpha where native water survived
    const int colortex8Format = RG16F;    // Split world translucent depth
    const int colortex9Format = RGBA16F;  // First-person translucent radiance and coverage
    const int colortex10Format = RGBA16F; // 128x64 cloud reflection dome
*/
#if defined(VOLUMETRIC_CLOUDS) && CLOUD_MODE == 1
/*
    const int colortex11Format = RG16F;
*/
#else
/*
    const int colortex11Format = RGBA8;
*/
#endif
/*
    const int colortex12Format = RGBA16F; // Volumetric cloud shadow transmittance
    const int colortex13Format = RGBA8;   // First-person translucent transmittance

    const bool colortex0Clear = true;
    const bool colortex1Clear = false;
    const bool colortex2Clear = false;
    const bool colortex3Clear = false;
    const bool colortex4Clear = false;
    const bool colortex5Clear = false;
    const bool colortex6Clear = true;
    const bool colortex7Clear = true;
    const bool colortex8Clear = true;
    const bool colortex9Clear = true;
    const bool colortex10Clear = false;
    const bool colortex11Clear = false;
    const bool colortex12Clear = false;
    const bool colortex13Clear = true;
    const vec4 colortex6ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
    const vec4 colortex7ClearColor = vec4(1.0, 1.0, 1.0, 1.0);
    const vec4 colortex8ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
    const vec4 colortex9ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
    const vec4 colortex13ClearColor = vec4(1.0, 1.0, 1.0, 1.0);
*/

#endif
