<h1 align="center">Luminuet</h1>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  <em>Lumi Minuet</em><br>
  为 Minecraft Java 版打造的高帧率混合光栅与体素全局反射光影包。<br>
  <strong>体素全局反射 (VGR) · 多重反弹 GTAO · 体积云与物理大气</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/backend-Vulkan_recommended-b44957?style=flat-square" alt="优先推荐 Vulkan">
  <img src="https://img.shields.io/badge/loader-Iris-7256cf?style=flat-square" alt="需要 Iris">
  <img src="https://img.shields.io/badge/materials-LabPBR_1.3-25877c?style=flat-square" alt="支持 LabPBR 1.3 材质">
  <img src="https://img.shields.io/badge/core-Lumi--FX-3b82f6?style=flat-square" alt="基于 Lumi-FX 核心">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square" alt="许可协议：GPL v3.0"></a>
</p>

<p align="center">
  <a href="#特色亮点">特色</a>
  · <a href="#安装方法">安装</a>
  · <a href="#运行要求">运行要求</a>
  · <a href="#性能参考">性能参考</a>
  · <a href="#按需调整">设置指南</a>
  · <a href="#常见问题与反馈">帮助</a>
</p>

> [!TIP]
> **优先推荐 Vulkan。** 项目实测确认 Luminuet 能在支持 Vulkan 的 Iris 构建上流畅运行，帧率与帧时间稳定性显著优于 OpenGL。

## 特色亮点

Luminuet 是路径追踪光影包 [**Lumithos**](https://github.com/LycanW/Lumithos-shader) 的轻量高帧率姊妹版本。它通过共享核心 [`Lumi-FX`](https://github.com/LycanW/Lumi-FX) 复用同一套物理大气、体积云、水体、材质与后处理管线，同时用高效的物理光栅光照搭配**体素全局反射（VGR）**，在不承担漫反射路径追踪开销的前提下提供完整的三维世界反射。

### 混合 SSR + 体素全局反射（VGR）

正面清晰可见的表面优先由高速 Hi-Z 屏幕空间反射（SSR）直接复用，而在屏幕外、玩家背后、被遮挡区域、室内以及大角度掠射面上无缝交棒给**体素全局反射（VGR）**。楼梯、台阶、栅栏以及可选的附近实体都能在反射中保留真实轮廓，避免屏幕空间拉伸发糊。

### 高效物理光栅光照与多重反弹 GTAO

结合 PCSS 彩色软阴影、天空/方块光照与 Jimenez 多重反弹 GTAO，以极低开销呈现出层次分明的接触阴影与色彩回弹，并完整支持 LabPBR 1.3 金属度、粗糙度、法线与自发光材质。

### 两种不同造型的体积云

Nubis 风格低云可以形成连片云带或分散云群，并微调云型、厚度与侵蚀细节；方块云则保留 Minecraft 的块状风格，用圆润体积边缘与柔和轮廓表现云气。

### 主世界程序化银河与末地裂隙星云

主世界夜空由着色器实时生成银盘、银心、暗尘与随世界时间旋转的密集星群；末地星云与暗尘共享同一连续三维密度结构，并在末地闪光时沿既有裂隙爆发。

### 保留像素轮廓的方块视差

搭配 LabPBR 高度贴图资源包，不透明方块表面通过逐纹素视差呈现清晰的凹槽与垂直侧壁深度。

<details>
<summary>其他支持的功能</summary>

| 类别 | 功能 |
| --- | --- |
| **反射** | 具拉伸感知交棒的 Hi-Z SSR、单次反弹体素全局反射（VGR），以及可选实体反射。 |
| **大气** | 物理大气透视、昼夜山谷雾、体积丁达尔光束，以及可调太阳轨道倾角。 |
| **水体** | 动态水波、水波视差、折射、水下吸收与水底色散焦散。 |
| **材质** | LabPBR 1.3 金属、粗糙度、法线、方块视差、自发光与雨天湿润效果。 |
| **画质** | FSR 3.1 时间抗锯齿与超分辨率、RCAS 锐化和辉光。 |
| **相机** | 多区域与点测光、自动曝光与白平衡、可选取景直方图，以及四种色调映射。 |

</details>

**PBR 资源包不是必需的。** 原版贴图即可直接使用；搭配 LabPBR 1.3 资源包可进一步解锁金属、光泽、法线和视差凹凸效果。

## 运行要求

| 项目 | 要求 |
| --- | --- |
| **游戏** | Minecraft Java 版。 |
| **推荐配置** | **支持 Vulkan 的 Iris 版本**，以及该版本要求的渲染器与依赖。请使用与你的 Minecraft 版本匹配的版本，并启用 Vulkan 后端。 |
| **OpenGL 备选** | 标准版 [Iris](https://irisshaders.dev/) + [Sodium](https://modrinth.com/mod/sodium)，版本需与 Minecraft 匹配。**不支持 OptiFine**。 |
| **显卡支持** | 已在主流 **NVIDIA、AMD、Intel** 显卡上通过可用性测试，建议更新至较新的显卡驱动。 |
| **资源包** | 无强制要求。如需资源包制作的 PBR 材质和方块凹凸效果，请使用 **LabPBR 1.3** 资源包。 |

> [!NOTE]
> Luminuet 通过 Git 子模块将共享核心挂载在 `shaders/fx/`（[`Lumi-FX`](https://github.com/LycanW/Lumi-FX)）。请使用 `git clone --recursive`（或在目录内运行 `git submodule update --init --recursive`）确保 `shaders/fx/` 已完整拉取。

## 性能参考

日常游玩的测试配置与表现：

| 项目 | 参考配置与表现 |
| --- | --- |
| **CPU** | AMD Ryzen 9 7900X |
| **显卡** | Intel Arc A770 |
| **内存** | 32 GB |
| **分辨率** | 1920 × 1080，原生分辨率 |
| **光影设置** | 默认设置（开启 VGR 与实体反射，不启用 FSR 超分辨率） |
| **运行表现** | 普通游玩场景约 **100 FPS** |

## 安装方法

1. **优先推荐 Vulkan**：安装与你的 Minecraft 版本匹配、支持 Vulkan 的 Iris 构建，按说明配置渲染器与依赖并启用 Vulkan 后端。
   - **OpenGL 备选**：安装与你的 Minecraft 版本匹配的标准版 **Iris + Sodium** 并启动对应实例。
2. 将仓库连同子模块一起克隆到游戏实例的 `shaderpacks/` 目录：
   ```bash
   git clone --recursive https://github.com/LycanW/Luminuet-shader.git Luminuet
   ```
   *（若此前未带 `--recursive` 克隆，请在光影包目录内执行 `git submodule update --init --recursive`。）*
3. 在游戏中打开 **选项 → 视频设置 → 光影包**，选择 **Luminuet** 并应用。
4. 建议先使用默认设置，再按需打开**光影包设置**微调。

**列表里找不到？** 请确认 `shaderpacks/` 下直接对应的光影包文件夹内包含 `shaders/`（且 `shaders/fx/` 子模块已完整拉取），不要多套一层目录。

## 按需调整

以下选项都可以在游戏内调整，**无需修改着色器文件**。菜单名称对应游戏内的简体中文界面。

| 我想要…… | 设置位置 | 建议从这里开始 |
| --- | --- | --- |
| **进一步提高帧率** | 色彩管理与后处理 → FSR 3.1 / 抗锯齿与超分 | 保持 **FSR 时间抗锯齿 / 超分 (TAAU)** 开启，尝试将 **FSR 渲染分辨率缩放**设为 **67%（质量）**。 |
| **控制反射品质与开销** | 光照与反射 | 可独立开关**体素全局反射 (VGR)**、**镜面屏幕空间反射 (SSR)**，或在不需要实体入镜时关闭**实体反射**。 |
| **调整阴影质量** | 光照与反射 | 调节**阴影贴图分辨率**与**阴影距离**以平衡锐度与覆盖范围。 |
| **改变天空与雾效** | 物理大气与天空 | 在**体积云类型**中切换 Nubis 低云与方块云，并按需调整**云影**或**雾气浓度**。 |
| **让贴图更有凹凸感** | 材质 | 使用带高度贴图的资源包，开启**方块视差 (LabPBR)** 并调整**最大视差深度**。 |
| **调整亮度或色彩** | 色彩管理与后处理 → 相机 | 在**曝光与测光**中调整亮度，在**白平衡**中调整色彩。 |

## 常见问题与反馈

### Luminuet 和 Lumithos 有什么区别？

两款光影共享同一套 [`Lumi-FX`](https://github.com/LycanW/Lumi-FX) 天空、体积云、水体、物理大气、LabPBR 材质、FSR 3.1 与相机管线。[**Lumithos**](https://github.com/LycanW/Lumithos-shader) 主打完整的混合路径追踪漫反射 GI、表面辐照度缓存与多跳反射；**Luminuet** 则以高效光栅光照 + 多重反弹 GTAO 替代路径追踪漫反射，同时保留单跳**体素全局反射（VGR）**，以换取显著更高的帧率。

### 必须使用 RTX 显卡吗？FSR 会生成额外帧吗？

都不是。体素全局反射完全运行在通用计算/片元着色器中，不依赖 RTX 硬件。FSR 3.1 仅用于**时间抗锯齿与超分辨率重建**，不包含帧生成。

### 为什么我的方块看起来不反光，也没有凹凸？

原版贴图不含 PBR 材质通道。请加载 **LabPBR 1.3** 资源包以启用金属、光泽、法线与高度细节，并在材质菜单中开启**方块视差 (LabPBR)**。

### 问题反馈

如遇加载失败或画面异常，请[提交问题反馈](https://github.com/LycanW/Luminuet-shader/issues)，并附上 Minecraft 版本、Iris 构建、渲染后端（**Vulkan 或 OpenGL**）、显卡与驱动版本、截图及 `logs/latest.log` 相关报错。

## 技术细节

<details>
<summary>实现概览</summary>

- **无几何着色器体素化 + 体素全局反射（VGR）**：地形在阴影顶点阶段以 Non-GS 方式捕获至双轨道数据结构（完整方块用紧凑 6 面描述符，非完整方块用三角形列表），配合 **16³ → 4³ → 1³** 占用层级跳过空白区域。单跳 VGR 命中后直接复用快速光栅光照模型与分段大气透视一步着色。
  - 体素捕获：[`TerrainShadowVertex.glsl`](shaders/fx/program/TerrainShadowVertex.glsl)、[`SceneVoxelization.glsl`](shaders/fx/lib/SceneVoxelization.glsl)、[`ShadowGeometry.glsl`](shaders/fx/program/ShadowGeometry.glsl)（可选实体）。
  - 反射追踪与混合交棒：[`VoxelGlobalReflection.glsl`](shaders/lib/VoxelGlobalReflection.glsl)、[`deferred19.glsl`](shaders/program/passes/deferred19.glsl)、[`TranslucentSSR.glsl`](shaders/lib/TranslucentSSR.glsl)。
- **清晰度感知的 SSR → VGR 智能交棒**：在体素网格覆盖范围内，Hi-Z SSR 根据主视角入射角与反射拉伸比动态让权，防止大角度发糊的屏幕像素抢占高分辨率 VGR；超出体素范围则自动保留 SSR 覆盖远景。
- **共享 `Lumi-FX` 视觉核心**：体积云、物理大气、银河、末地星云、方块视差、水体光学、多重反弹 GTAO、FSR 3.1 TAAU 与相机测光均由 `shaders/fx/`（[`Lumi-FX`](https://github.com/LycanW/Lumi-FX)）提供。

</details>

## 许可与致谢

本项目采用 [GNU 通用公共许可证 v3.0](LICENSE)。

参考资料与第三方资源包括 [AMD FidelityFX FSR](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK)（MIT）及 [Christoph Peters 的免费蓝噪声纹理](https://momentsingraphics.de/BlueNoise.html)（CC0）。
