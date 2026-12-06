<h1 align="center">Luminuet</h1>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <em>Lumi Minuet</em><br>
  A high-speed hybrid rasterization and voxel-reflection shader pack for Minecraft: Java Edition.<br>
  <strong>Voxel Global Reflections (VGR) · Multi-bounce GTAO · Volumetric skies</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/backend-Vulkan_recommended-b44957?style=flat-square" alt="Vulkan recommended">
  <img src="https://img.shields.io/badge/loader-Iris-7256cf?style=flat-square" alt="Requires Iris">
  <img src="https://img.shields.io/badge/materials-LabPBR_1.3-25877c?style=flat-square" alt="LabPBR 1.3 material support">
  <img src="https://img.shields.io/badge/core-Lumi--FX-3b82f6?style=flat-square" alt="Built on Lumi-FX">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square" alt="License: GPL v3.0"></a>
</p>

<p align="center">
  <a href="#highlights">Highlights</a>
  · <a href="#installation">Install</a>
  · <a href="#requirements">Requirements</a>
  · <a href="#performance-reference">Performance</a>
  · <a href="#make-it-yours">Settings</a>
  · <a href="#help--feedback">Help</a>
</p>

> [!TIP]
> **Vulkan is recommended.** Luminuet runs cleanly on Vulkan-enabled builds of Iris with higher frame rates and smoother pacing than OpenGL in project testing.

## Highlights

Luminuet is the lightweight, high-frame-rate companion to [**Lumithos**](https://github.com/LycanW/Lumithos-shader). Built on the shared [`Lumi-FX`](https://github.com/LycanW/Lumi-FX) visual core, it pairs fast physically based raster lighting with **Voxel Global Reflections (VGR)**—delivering full-scene reflections without the GPU cost of full diffuse path tracing.

### Hybrid SSR + Voxel Global Reflections (VGR)

Screen-space reflections handle crisp, directly visible surfaces at high speed, while **Voxel Global Reflections (VGR)** seamlessly take over for off-screen, behind-camera, occluded, indoor, and grazing-angle surfaces. Stairs, slabs, fences, and optional nearby entities retain their real geometry in reflections without stretched screen-space artifacts.

### Fast physical raster lighting & multi-bounce GTAO

PCSS colored shadows, sky/block lighting, and multi-bounce GTAO give builds crisp depth and natural contact shading at a fraction of the cost of path-traced diffuse GI, with full LabPBR 1.3 roughness, metalness, normal, and emission support.

### Two different takes on volumetric clouds

Nubis-inspired low clouds can form broad bands or scattered groups, with controls for their shape, thickness, and erosion. The blocky alternative keeps Minecraft's chunky character, with rounded volumetric edges and soft vapor-like silhouettes.

### A procedural Milky Way & erupting End nebulae

The Overworld night sky renders a procedural galactic band, central bulge, dark dust lanes, and starfield that rotate with world time. In the End, glowing nebulae and dark dust share one continuous 3D structure that flares along its central fissure during End flashes.

### Block relief that keeps the pixels

With a LabPBR height-map resource pack, opaque terrain gains pixel-accurate recesses and vertical texel walls through parallax occlusion mapping.

<details>
<summary>More supported features</summary>

| Area | Features |
| --- | --- |
| **Reflections** | Hi-Z SSR with sharpness-aware handover, single-bounce Voxel Global Reflections (VGR), and optional Entity Reflections. |
| **Atmosphere** | Physical aerial perspective, diurnal valley fog, volumetric godrays, and adjustable sun path rotation. |
| **Water** | Animated waves, wave parallax, refraction, underwater absorption, and chromatic caustics. |
| **Materials** | LabPBR 1.3 metals, roughness, normal maps, block relief, emission, and rain wetness. |
| **Image quality** | FSR 3.1 temporal anti-aliasing and upscaling, RCAS sharpening, and bloom. |
| **Camera** | Multi-zone and spot metering, auto exposure and white balance, optional viewfinder histogram, and four tone-mapping options. |

</details>

**A PBR resource pack is optional.** Default Minecraft textures work out of the box; a LabPBR 1.3 pack unlocks authored metallic, glossy, normal, and height detail.

## Requirements

| | What you need |
| --- | --- |
| **Game** | Minecraft: Java Edition. |
| **Recommended setup** | **Iris with Vulkan support**, with the renderer and dependencies required by that build. Use versions matching your Minecraft installation and enable the Vulkan backend. |
| **OpenGL alternative** | Standard [Iris](https://irisshaders.dev/) + [Sodium](https://modrinth.com/mod/sodium), with versions matching your Minecraft installation. **OptiFine is not supported.** |
| **Graphics** | Tested on mainstream **NVIDIA, AMD, and Intel** GPUs. Up-to-date graphics drivers are recommended. |
| **Resource pack** | None required. Use a **LabPBR 1.3** resource pack for authored PBR materials and block relief. |

> [!NOTE]
> Luminuet mounts its shared core as a Git submodule at `shaders/fx/` ([`Lumi-FX`](https://github.com/LycanW/Lumi-FX)). Clone with `--recursive` (or run `git submodule update --init --recursive`) so `shaders/fx/` is populated before loading the pack in Iris.

## Performance reference

Reference setup and performance during everyday gameplay:

| | Reference setup |
| --- | --- |
| **CPU** | AMD Ryzen 9 7900X |
| **GPU** | Intel Arc A770 |
| **System memory** | 32 GB |
| **Resolution** | 1920 × 1080, native resolution |
| **Shader settings** | Default settings (VGR + Entity Reflections ON, no FSR upscaling) |
| **Observed performance** | Approximately **100 FPS** in typical gameplay scenes |

## Installation

1. **Recommended: Vulkan.** Install a Vulkan-enabled Iris build for your Minecraft version, follow that build's renderer/dependency instructions, and enable the Vulkan backend.
   - **OpenGL alternative**: install standard **Iris + Sodium** for your Minecraft version and launch that game profile.
2. Clone the repository with submodules into your Minecraft instance's `shaderpacks/` folder:
   ```bash
   git clone --recursive https://github.com/LycanW/Luminuet-shader.git Luminuet
   ```
   *(If you already cloned without `--recursive`, run `git submodule update --init --recursive` inside the pack folder.)*
3. In Minecraft, open **Options → Video Settings → Shader Packs**, select **Luminuet**, and apply it.
4. Start with the default settings and open **Shader Pack Settings** to customize as needed.

**Not appearing in the list?** Make sure the folder directly inside `shaderpacks/` contains `shaders/` (and that `shaders/fx/` is populated), with no extra nested directory in between.

## Make it yours

These are in-game settings—you do not need to edit shader files. Menu names below match the English UI.

| I want to… | Where to look | Start here |
| --- | --- | --- |
| **Get even more FPS** | Color & Post-Processing → FSR 3.1 / Upscaling & AA | Keep **FSR Temporal AA / Upscaling** on and try **FSR Render Scale: 67% (Quality)**. |
| **Tune reflections** | Lighting & Reflections | Toggle **Voxel Global Reflections (VGR)** for off-screen/behind-camera reflections, **Specular SSR Pre-Pass** for screen-space hits, or disable **Entity Reflections** to skip entity voxelization. |
| **Adjust shadow quality** | Lighting & Reflections | Adjust **Shadow Map Resolution** and **Shadow Distance** to balance sharpness and reach. |
| **Change the sky** | Sky & Atmosphere | Switch **Cloud Type** between Nubis low clouds and Blocky, and adjust **Cloud Shadows** or **Fog Density**. |
| **Add texture relief** | Materials | Enable **Block Relief (LabPBR)** with a height-map resource pack and tune **Maximum Relief Depth**. |
| **Adjust brightness or color** | Color & Post-Processing → Camera | Use **Exposure & Metering** for brightness and **White Balance** for color. |

## Help & feedback

### How is Luminuet different from Lumithos?

Both packs share the exact same [`Lumi-FX`](https://github.com/LycanW/Lumi-FX) sky, clouds, water, atmosphere, LabPBR materials, FSR 3.1, and camera pipeline. [**Lumithos**](https://github.com/LycanW/Lumithos-shader) runs full hybrid path-traced diffuse GI, surface radiance caching, and multi-bounce reflections, while **Luminuet** replaces path-traced diffuse GI with fast raster lighting + multi-bounce GTAO while keeping single-bounce **Voxel Global Reflections (VGR)** for significantly higher frame rates.

### Do I need an RTX card? Does FSR generate frames?

No to both. Voxel Global Reflections run in standard compute/fragment shaders without RTX hardware. FSR 3.1 provides **temporal anti-aliasing and upscaling**, not frame generation.

### Why don't my blocks look shiny or bumpy?

Vanilla textures do not include PBR maps. Add a **LabPBR 1.3** resource pack for authored metal, smoothness, normal, and height detail, and enable **Block Relief (LabPBR)** for height parallax.

### Reporting issues

[Open an issue](https://github.com/LycanW/Luminuet-shader/issues) with your Minecraft version, Iris build, backend (**Vulkan or OpenGL**), GPU/driver details, screenshots, and relevant lines from `logs/latest.log`.

## Implementation notes

<details>
<summary>How Luminuet is built</summary>

- **Non-GS voxelization + Voxel Global Reflections (VGR)**: terrain is voxelized directly in the shadow vertex stage without a geometry shader using dual geometry tracks (compact 6-face descriptors for full cubes + triangle records for stairs/slabs/fences) and a **16³ → 4³ → 1³** occupancy hierarchy. Single-bounce VGR shades hits with the fast raster lighting model + segment aerial perspective.
  - Voxelization: [`TerrainShadowVertex.glsl`](shaders/fx/program/TerrainShadowVertex.glsl), [`SceneVoxelization.glsl`](shaders/fx/lib/SceneVoxelization.glsl), [`ShadowGeometry.glsl`](shaders/fx/program/ShadowGeometry.glsl) (optional entities).
  - Reflection tracing & hybrid handover: [`VoxelGlobalReflection.glsl`](shaders/lib/VoxelGlobalReflection.glsl), [`deferred19.glsl`](shaders/program/passes/deferred19.glsl), [`TranslucentSSR.glsl`](shaders/lib/TranslucentSSR.glsl).
- **Sharpness-aware SSR → VGR handover**: inside the voxel volume, Hi-Z SSR evaluates camera grazing incidence and reflection-to-camera pixel stretch so blurred grazing screen pixels smoothly yield to full-resolution VGR, while distant out-of-grid reflections retain SSR.
- **Shared `Lumi-FX` visual core**: clouds, atmosphere, Milky Way, End nebulae, block relief, water optics, multi-bounce GTAO, FSR 3.1 TAAU, and camera metering live in `shaders/fx/` ([`Lumi-FX`](https://github.com/LycanW/Lumi-FX)).

</details>

## License & acknowledgments

This project is licensed under the [GNU General Public License v3.0](LICENSE).

References and third-party resources include [AMD FidelityFX FSR](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK) (MIT) and [Christoph Peters' free blue-noise textures](https://momentsingraphics.de/BlueNoise.html) (CC0).
