# 云岫谷 · Cloud Valley

一个用 **Godot 4（GDScript）** 从零程序化搭建的 3D 修仙世界探索原型：群山环抱的山谷、雪峰、松林、湖泊与蓝天，配合自由飞行摄像机，可以从任意高度和角度欣赏山河。**仓库不包含任何外部模型、贴图、音频或付费素材**，地形、植被、材质、天空与水面默认全部由代码与着色器生成；同时已为地表材质预留**可选**细节贴图接口（Albedo / Normal / Roughness / Height，见 `assets/textures/README.md`），贴图缺失时自动走程序化回退、照常运行。

> 当前阶段只做「第一版可运行的山谷原型」：没有战斗、NPC、任务、境界、多地图或角色模型。这页 README 同时写明了**哪些已经实际验证**、**哪些只是推断或尚未验证**。

| 初始机位（南侧山坡俯瞰） | 湖岸近景 |
| --- | --- |
| ![初始机位](docs/preview.jpg) | ![湖岸近景](docs/preview-shore.jpg) |

| 山峰近景（`--pose=peak`） | 天空与太阳 |
| --- | --- |
| ![山峰近景](docs/preview-peak.jpg) | ![天空与太阳](docs/preview-sun.jpg) |

*截图由 `tools/capture.gd` 在 1920×1080 的独立 SubViewport 中实际渲染（AMD RX 6600 LE / Vulkan Forward+ / Godot 4.8 stable）。当前仓库没有地表贴图，截图即纯程序化回退画面。*

---

## 1. 快速开始

### 环境要求

- **Godot 4.8 stable**（实测版本 `4.8.stable.official.6b1d9928d`）。代码按 Godot 4 GDScript 编写；其他 4.x 版本**未实测**，较旧的 4.x 可能缺少部分 API。
- 渲染器：**Forward+**（Vulkan）。项目设置里已固定为 `forward_plus`，需要支持 Vulkan 的显卡。
- 平台：目标 Windows PC（本机 Windows 10.0.26200 实测）。HUD 中文字体调用系统字体（微软雅黑等），非 Windows 环境未测试。

### 启动方式

**方式 A：用 Godot 编辑器（推荐）**

1. 打开 Godot 4.8，选择「导入」，定位到本目录的 `project.godot`。
2. 等待首次导入完成（会注册 `TerrainGenerator`、`ForestBuilder`、`FlyCamera` 等全局类，并导入图标）。
3. 按 **F5** 运行主场景 `scenes/main.tscn`。

**方式 B：命令行直接运行**

```powershell
# 把 <Godot可执行文件> 和 <项目目录> 换成你的实际路径
& "<Godot可执行文件>" --path "<项目目录>"
```

本机实际使用过的命令（Windows / Git Bash）：

```bash
"/d/Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64_console.exe" --path "C:/Users/Administrator/WorkBuddy/2026-12-27-11-06-17"
```

首次启动会程序化生成地形、森林并预热着色器，实测约 **1 秒**进入画面。默认窗口 **1280×720**（可在 `project.godot` 的 `display/window/size/window_width_override`、`window_height_override` 修改；直接拖拽放大或最大化即为 1080p 渲染）。

> 不建议用 `--headless` 看画面：无头模式只用于语法/逻辑检查，不渲染场景。

---

## 2. 操作说明

| 输入 | 作用 |
| --- | --- |
| **W / A / S / D** | 沿镜头**水平**朝向移动（抬头/低头时仍然只水平移动；方向键同样可用） |
| **Space** | 上升 |
| **Ctrl** | 下降 |
| **Shift**（按住） | 加速，约 **3.2 倍** |
| **鼠标** | 转动视角（启动后自动捕获鼠标；俯仰限制 ±88°） |
| **Esc** | 释放鼠标，画面暂停移动并显示居中提示 |
| **鼠标左键** | 鼠标释放后，点击画面重新捕获并继续探索 |

摄像机附加约束（为避免钻地/掉进水里）：

- 始终保持在**地形或湖面以上 1.8 m**；按 Ctrl 降到湖面会停在湖水上方，不会入水或穿地。
- 水平活动范围 `±1270 m`，最高 `880 m`。
- 摄像机穿过松树不会受阻（没有物理碰撞，这是飞行观赏相机的取舍）。

---

## 3. 场景里有什么

| 元素 | 实现概要 |
| --- | --- |
| **地形** | 2800 m × 2800 m 的单张程序化网格；默认 385×385 顶点（约 14.8 万顶点 / 29.5 万三角形，约 7.29 m 网格间距）；高程范围约 **−28.8 m ~ 575.4 m** |
| **山谷与湖盆** | 四个圆形湖湾做平滑并集（`smin`）再叠加低频域扭曲，形成有湖湾、半岛的不规则湖岸；湖心平滑下切约 31 m，湖面固定在 `y = 0` |
| **环绕群山** | 宽缓山脚 `smoothstep` × 方位调制（北高南低，留出南侧观景缺口）× 大尺度隆起噪声 × 域扭曲后的脊状多重分形（Ridged Multifractal）；山脊自然错落，有主峰、垭口与余脉 |
| **地形材质** | 自写 `terrain.gdshader`（Terrain Material 2.0）：**程序化底色永远启用** —— 按海拔 + 坡度 + 四层噪声混合 草地 / 沙滩 / 湖床 / 岩壁 / 积雪，运行时生成 512² 无缝噪声贴图；其上叠加**可选细节贴图**（`assets/textures/terrain/<layer>_<kind>.png`）—— 草/沙/雪用地表世界 XZ 双尺度平铺 Albedo，岩石用 Triplanar 三向投影 Albedo，Normal / Roughness / Height 均有独立开关；贴图缺失（当前仓库 0/16）时全部开关为 false，逐像素只走原程序化分支 |
| **湖泊** | 自写 `water.gdshader`：读取深度纹理计算水深，混合浅水青绿→深水蓝、透明度、菲涅尔天空色、双层动态法线波纹、太阳高光与岸边浪花；`PlaneMesh` 位于 `y=0` |
| **天空与太阳** | 自写 `sky.gdshader`：三段式蓝天渐变 + 太阳圆盘/光晕 + 静态程序化云；天空辐射贴图只烘焙一次；太阳方向同时驱动 `DirectionalLight3D`，保证可见太阳与投影一致 |
| **环境光照** | ACES 色调映射、天空环境光、4 级联方向光阴影、克制的 SSAO、轻微辉光、指数雾 + 空气透视、对比度/饱和度调整 |
| **松林** | 程序化低面数松树（每棵 36 个三角形：六棱树干 + 三层八边圆锥树冠）；**5200 棵**共用一个 `ArrayMesh` 与一个 `MultiMeshInstance3D`，单次绘制；按聚簇噪声、湖岸距离、海拔与坡度分布，林带成片、草甸留空 |
| **自由摄像机** | `FlyCamera`（`Camera3D`）：指数平滑加减速、水平移动与俯仰解耦、Shift 加速、鼠标捕获/释放；通过 `floor_resolver` 回调避免与地形生成器硬耦合 |

> 地形与森林使用固定随机种子，每次启动都是同一片山谷。

---

## 4. 工程结构

```text
.
├─ project.godot                  # 工程配置：主场景、1920×1080 逻辑分辨率、Forward+、MSAA 2x + FXAA
├─ icon.svg                       # 手写矢量图标（山峰、湖面、松树）
├─ scenes/
│  └─ main.tscn                   # 唯一的场景：WorldEnvironment / Sun / Terrain / Lake / Forest / FlyCamera / HUD
├─ scripts/
│  ├─ main.gd                     # 编排：生成地形与森林、注入噪声贴图、绑定可选地表细节贴图、同步太阳/天空、摆放初始机位
│  ├─ terrain_generator.gd        # 地形数学：高度采样、湖岸 SDF、群山、法线与网格构建（无渲染依赖）
│  ├─ terrain_texture_binder.gd   # 检测 assets/textures/terrain/ 下的可选细节贴图并注入着色器开关；缺失时静默回退
│  ├─ forest_builder.gd           # 松树网格 + 选点规则 + MultiMesh 构建
│  ├─ fly_camera.gd               # 自由飞行摄像机（含鼠标捕获、平滑移动、边界/地面约束）
│  └─ hud.gd                      # 左上角操作提示 + 居中“鼠标已释放”遮罩
├─ shaders/
│  ├─ terrain.gdshader            # Terrain Material 2.0：程序化底色 + 可选 Albedo/Normal/Roughness/Height 细节贴图
│  ├─ water.gdshader              # 深度着色 + 波纹 + 浪花
│  └─ sky.gdshader                # 渐变天空 + 太阳 + 云
├─ assets/textures/               # 可选贴图目录（当前无图片；约定见 assets/textures/README.md）
│  ├─ README.md                   # 命名规则、规格、推荐导入设置、平铺尺度说明
│  ├─ terrain/                    # 地表：grass/rock/sand/snow_albedo.png 等（用户提供后放入）
│  ├─ forest/                     # 预留（本阶段未接入）
│  └─ water/                      # 预留（本阶段未接入）
├─ world/                         # 由 tools/build_world.gd 生成的 .tres 资源
│  ├─ terrain_material.tres
│  ├─ water_material.tres
│  ├─ sky_material.tres
│  ├─ sky.tres
│  └─ environment.tres
├─ tools/                         # 开发/验证工具，不参与游戏运行
│  ├─ build_world.gd              # 重新生成 world/*.tres（改配色、雾、云量、贴图平铺参数后运行）
│  ├─ capture.gd                  # 1920×1080 多机位离线截图（PNG/JPG；pose 含 initial/high/lake/shore/sun/ridge/peak）
│  ├─ test_camera.gd              # 真实输入事件驱动摄像机测试（15 项断言）
│  └─ perf_probe.gd               # 1080p 帧率 / 绘制调用 / 显存探针
├─ docs/                          # README 预览图（由 capture.gd 实际渲染）
└─ README.md
```

- 脚本里的 `*.gd.uid` 与着色器的 `*.gdshader.uid` 是 Godot 4 自动生成的资源 ID 文件，保留提交可让资源引用保持稳定。
- 没有自动加载单例、没有第三方插件、没有包管理器依赖。
- 「场景摆放」在 `scenes/main.tscn` / `world/*.tres` 中，「程序化生成与交互逻辑」在 `scripts/` 中，「视觉公式」在 `shaders/` 中，职责分离。

### 常用可调参数

| 想改什么 | 改哪里 |
| --- | --- |
| 地形精度（性能 ↔ 细节） | `main.gd` 的 `terrain_resolution`（默认 385，需为 `32k+1` 之类的整数；降到 257 可减负，升到 449/513 更细） |
| 地图尺寸、湖形、山峰高度 | `terrain_generator.gd` 顶部常量、`_lake_signed_distance()`、`_mountain_height()` |
| 初始机位 / 朝向 / 太阳方向 | `main.gd` 的 `camera_start_xz`、`camera_altitude`、`camera_look_target`、`sun_direction` |
| 飞行速度、鼠标灵敏度、边界 | `fly_camera.gd` 的导出变量（也可在编辑器中选中 `FlyCamera` 调整） |
| 松树数量、分布、大小 | `forest_builder.gd` 顶部 `TREE_COUNT_TARGET`、`SPAWN_ELLIPSE_RADIUS` 等常量 |
| 草地/岩石/积雪颜色与雪线 | 改 `tools/build_world.gd` 后重跑，或直接改 `world/terrain_material.tres` 的着色器参数 |
| 接入真实地表贴图 | 把 `grass_albedo.png`、`rock_albedo.png`、`sand_albedo.png`、`snow_albedo.png` 放进 `assets/textures/terrain/`（规格与命名见 `assets/textures/README.md`），运行 `godot --headless --path . --import`，下次启动自动绑定并切换对应层的开关；当前不放任何图片即为纯程序化 |
| 贴图平铺尺度 / 混合强度 / 细节强度 | `terrain_material.tres` 中的 `grass_tile_size`(6 m)、`rock_tile_size`(14 m)、`sand_tile_size`(5 m)、`snow_tile_size`(16 m)、`detail_second_scale`(0.31)、`detail_second_mix`(0.35)、`albedo_texture_strength`(1.0)、`detail_tint_strength`(0.5)、`normal_texture_strength`(1.0)、`roughness_texture_strength`(0.85)、`height_edge_strength`(0.5)、`rock_triplanar_sharpness`(6.0)；改 `build_world.gd` 后重跑或直接改 tres |
| 开关某类贴图 | 删除/重命名对应 PNG 即可（binder 按「层 × 类」逐个检测）；也可直接把 `terrain_material.tres` 里对应 `<layer>_<kind>_on` 设为 `false` |
| 雾、曝光、色调映射、云量 | `world/environment.tres` / `world/sky_material.tres`，或改 `build_world.gd` 后重跑 |

修改 `tools/build_world.gd` 后重新生成资源：

```bash
godot --headless --path "<项目目录>" --script tools/build_world.gd
```

---

## 5. 本次实际验证记录

**验证环境**：Windows 10.0.26200 64 位、AMD Ryzen 5 5600、32 GB RAM、AMD Radeon RX 6600 LE（8 GB，Vulkan 1.4.315）、Godot `4.8.stable.official.6b1d9928d`、Forward+。

### 5.1 语法与加载

- `godot --headless --path . --import`：成功，无脚本/资源错误（含新增 `TerrainTextureBinder` 全局类注册）。
- 对 10 个 `.gd` 文件逐个执行 `godot --headless --path . --check-only --script res://<file>`：全部退出码 0，无 Parse Error。
- 正常入口 `godot --path . --quit-after 180`（真实窗口、Vulkan Forward+，`feature/terrain-material-2` 最终代码）：退出码 0，无 ERROR/WARNING，无粉色材质/缺失资源。
- 无头冒烟 `godot --headless --path . --quit-after 5`：退出码 0，无 ERROR/WARNING。

启动日志（多次运行波动范围）：

```text
[CloudValley] terrain: 385x385 vertices | elevation -28.8 .. 575.4 m | build 825–904 ms
[CloudValley] forest: 5200 pines | build 132–135 ms
[CloudValley] terrain detail textures: 0/16 detail maps → procedural fallback
[CloudValley] startup: 965–1042 ms | camera at (55.0, 150.0, 600.0) | looking at (0.0, 35.0, -25.0)
```

### 5.2 画面（实际渲染并人工查看）

通过 `tools/capture.gd` 在 1920×1080、MSAA 2x + FXAA 下渲染主场景多个机位并逐张查看（当前仓库无贴图 → 全部为纯程序化回退画面）：

- **初始机位**：近景松林与草甸、中央湖面与浅滩、环绕雪峰、蓝天与薄云、左上角中文 HUD 全部正常显示，无缺字/黑屏/材质丢失；与基线截图画面一致。见 `docs/preview.jpg`。
- **湖岸近景**：沙滩→浅水青绿→深水蓝的渐变、菲涅尔天空色、水面波纹、太阳高光与细窄岸线浪花正常。见 `docs/preview-shore.jpg`。
- **山峰近景**（本次新增 `--pose=peak`）：贴近 `(-250, -950)` 高 457.5 m 的陡峰东南侧，近看岩壁细节、层理与雪线过渡。见 `docs/preview-peak.jpg`。
- **天空机位**：太阳圆盘、光晕、蓝天渐变与程序化云正常。见 `docs/preview-sun.jpg`。
- **高空俯视/其他机位**（仅本地检查，未全部提交）：能够看到完整的山谷、松林分布、环山轮廓与地图边界；山体轮廓连续、无破面/反向剔除。
- 基线阶段通过截图实测发现并修复的问题：地形三角形绕序反了导致地表被背面剔除、鼠标灵敏度被 `canvas_items` 拉伸额外放大 1.5 倍、树冠颜色过亮、雪线过低/岩石条纹过重等。

### 5.3 可选贴图分支验证（临时合成贴图，未提交）

仓库里没有任何贴图文件，因此用**临时**合成贴图验证了「有贴图」分支（脚本在本地 `.captures/`，生成 4 层 × 4 类共 16 张 512² 的无缝测试图，放进 `assets/textures/terrain/` 跑完后已全部删除，**没有提交任何图片**）：

| 检查 | 结果 |
| --- | --- |
| binder 检测与绑定 | 16/16 全部绑定：`terrain detail textures: 16/16 detail maps (...)`；真实窗口 + capture 均无 shader 编译/运行报错，无粉屏/黑块 |
| Godot 4.8 默认 PNG 导入 | 默认 `mipmaps/generate=false` → binder 的 warning 如实报出；把 `.import` 改为 `mipmaps/generate=true` 重新导入后 warning 消失（推荐设置已写入 `assets/textures/README.md`） |
| 仅 Albedo vs Albedo+Normal（同机位 PNG 像素对比） | 平均绝对差 0.0063 / 通道，23.96% 像素有明显变化 → Normal 分支确有作用 |
| 仅 Albedo vs 16 张全开 | 平均绝对差 0.0067 / 通道，25.60% 像素明显变化 → Roughness/Height 分支亦有实际效果 |
| 临时贴图观感（仅本地查看） | 合成图板块/格纹可见、颜色高饱和，仅用于确认平铺、Triplanar、层混合与亮度归一化逻辑成立；真实写实贴图的观感与调色需等元宝贴图接入后再评估（见阶段 6） |

> 说明：临时测试图是明亮饱和的合成纹理，其画面**不代表**未来真实贴图效果；它们在 git 历史里不存在。

### 5.4 自由摄像机交互

运行 `godot --path . --script tools/test_camera.gd`，通过真实输入事件管线（`Input.parse_input_event` + 引擎主循环）验证，**15 项全部 PASS**（Terrain Material 2.0 改动后在最终代码上复测通过）：

| 测试项 | 实测结果 |
| --- | --- |
| 启动自动捕获鼠标 | `mouse_mode = CAPTURED(2)` |
| 鼠标视角 | `relative=(200, 80)` → yaw `−0.4200`、pitch `−0.1680`（与灵敏度公式一致），roll = 0 |
| W / S / A / D | 位移分别为 (0, 0, −34.9)、(0, 0, +24.4)、(+24.2, 0, 0)、(−24.4, 0, 0)，严格水平 |
| 抬头 60.2° 时按 W | 位移 (0, 0, −24.2)，不产生垂直位移 |
| Space / Ctrl | 上升 +16.6 m / 下降 −16.8 m（0.6 s 内） |
| Shift 加速 | 同样 0.9 s，普通 39.7 m、加速 128.0 m，**3.22 倍**（配置 3.2） |
| Esc | 鼠标变为 VISIBLE，居中「鼠标已释放」提示显示 |
| 释放鼠标后按 W | 位移 0.000 m |
| 左键点击 | 鼠标重新 CAPTURED，提示隐藏 |
| 湖心正上方按 Shift+Ctrl 下降 | 停在 `y = 1.800 m`（湖面 + 1.8 m 安全距），不穿透水面 |
| 山坡上方按 Shift+Ctrl 下降 | 停在 `y = 34.119 m`（地面 32.32 + 1.8），不穿透地形 |

### 5.5 1080p 性能

运行 `godot --path . --script tools/perf_probe.gd`（1920×1080 窗口，关闭垂直同步，采样 3 秒，预热 2 秒；同一台机器：Ryzen 5 5600 / RX 6600 LE 8 GB / 32 GB / Godot 4.8 / Forward+）：

| 状态 | 初始机位（湖面 + 北侧群山 + 前景森林） | 高空俯视（几乎全部地形与 5200 棵树） |
| --- | --- | --- |
| **基线** `a4017c4`（改造前，进程内实测一次） | **181.2 fps**（avg 5.52 ms，p95 7.01，p99 7.96） | **199.4 fps**（avg 5.01 ms，p95 8.24，p99 9.59） |
| **改造后 · 无贴图**（0/16，本仓库当前默认状态；两次复测） | **181.7 / 183.1 fps**（avg 5.50 / 5.46 ms，p95 6.69 / 7.74，p99 7.10 / 9.01） | **179.2 / 175.9 fps**（avg 5.58 / 5.69 ms，p95 6.78 / 7.78，p99 7.05 / 8.91） |
| 改造后 · 仅 4 张 Albedo 开启（**临时** 512² 合成图，仅本地测） | 151.5 fps（avg 6.60 ms，p95 8.24，p99 9.24） | 151.6 fps（avg 6.59 ms，p95 8.44，p99 9.73） |
| 改造后 · 16 张全开（**临时** 512² 合成图，仅本地测） | 158.8 fps（avg 6.30 ms，p95 14.35，p99 16.63） | 77.9 fps（avg 12.83 ms，p95 14.53，p99 15.44） |

- 三种状态下 draw calls 均为 **27**、primitives 均为 **2,411,136**、video mem 均为 **290.4 MB** → 森林 MultiMesh 与其他模块的渲染统计未变。
- **无贴图路径与基线持平**：初始机位 181.2 → 181.7/183.1 fps（在噪声内）；高空俯视 175.9–199.4 fps 的波动来自该机位全屏覆盖地形时 GPU 负载对时钟/温度的敏感性（README 上一版记录的 180.5 / 179.5 fps 也在同一区间）。
- **有贴图时的成本量级**：只接第一批 4 张 Albedo（每像素 +8 次采样左右）约 151 fps；把 Albedo + Normal + Roughness + Height 全部 16 张开满（约 24 次纹理采样/像素、含岩石 3 向 Triplanar）时最重的「高空俯视」降到 **77.9 fps**，仍高于 60 fps，但余量明显变小。
- 上述有贴图数据来自 512² 合成图；真实 2048² 元宝贴图的显存（Lossless 4 张 Albedo 约 +84 MB）、缓存命中与最终帧率**尚未实测**，需在阶段 6 接入真实贴图后复测。

### 5.6 已验证 vs 仅推断/未验证

| 类别 | 内容 |
| --- | --- |
| ✅ **已实际验证** | Godot 4.8 下的导入、10 个脚本解析、真实窗口启动、无贴图回退（0/16，无报错无粉屏）；1920×1080 实际 GPU 渲染画面（initial / shore / peak / sun）；15 项摄像机输入/边界行为复测；无贴图 1080p 帧率与基线对比；贴图绑定、`.import` mipmap 检查、warning 提示（用**临时**合成贴图验证 16/16 与只开 4 张 Albedo 两种情况）；有贴图分支的 Normal / Roughness / Height 确有像素级效果 |
| ⚠️ **推断，未在实机验证** | **真实写实 Albedo 贴图（2048²，来自元宝）接入后的画面观感、平铺尺度、层混合边界与整体色调**：没有真实贴图，无法实测，只能在阶段 6 接入后逐项调校；**有贴图时的最终帧率**：目前只有 512² 合成图数据，2048² + VRAM 压缩的真实成本未测 |
| ⚠️ **推断（有据）** | 「普通中端电脑 1080p」目标：本机 RX 6600 LE 上无贴图约 180 fps，按此推断中端独显/较新的核显应能维持 60 fps 左右，但**没有**在真正的“普通中端电脑”上实测；也没有测试 60 Hz 垂直同步/全屏下的长期稳定性 |
| ⚠️ **仅理论兼容** | Godot 4.0–4.7：代码只用 Godot 4 语法并避开 4.8 专有接口，但未在这些版本实测（含 `bool` uniform、sampler 函数参数、16+ 采样器是否在各版本/渲染后端一致编译）；只有 4.8 Forward+ 实测过；其他 Windows 版本、非 Windows 系统未测试 |
| ❌ **未做/未验证** | 独立 `.exe` 导出、4K/超宽屏、持久化运行数小时、真实玩家键鼠手感、多显示器、远程桌面、窗口失焦后的鼠标捕获恢复；真实 Normal 贴图的凹凸朝向观感（仅在合成法线图上确认“有扰动效果”）；2048² 纹理在 RX 6600 LE 上的导入耗时 |

---

## 6. 已知问题与限制

**原型范围（有意不做）**

- 没有战斗、NPC、任务、修仙境界、剧情、多地图、角色模型、建筑、存档、设置菜单、音频、手柄支持或按键重绑定。当前唯一玩法就是自由飞行看风景。

**场景与渲染**

- 这是**风格化**自然景观（低面数松树、程序化色块、喀斯特式陡峭山峰），不是照片级写实；默认网格约 7.29 m，极近处能看到沙滩边缘与树冠的多边形感。
- **地表写实贴图尚未接入**：仓库只有贴图接口与目录约定（`assets/textures/terrain/`），没有任何图片；因此当前画面仍是纯程序化材质。写实贴图接入后的观感、平铺尺度与调色待用户提供贴图后完成（Issue 阶段 6 / 5）。
- 贴图导入注意：Godot 4.8 默认 PNG 导入是 `mipmaps/generate=false`，直接放入 PNG 会被 `TerrainTextureBinder` 警告「未启用 mipmaps/generate」并照常加载（远处可能闪烁）；请按 `assets/textures/README.md` 勾选 Mipmaps 后重新导入。文件存在但未 `--import` 时 binder 只给 warning 并跳过，不报错。
- Normal / Roughness / Height 接口目前只用**合成测试贴图**验证过「分支生效、无编译错误」；真实 Normal 贴图的凹凸朝向（绿通道方向）与强度尚未用真实贴图核对，若接入后受光方向看起来相反，需要在导入设置里翻转绿通道或调整 `normal_texture_strength`。
- **近岸细碎水隙（预先存在，非本次引入）**：贴近南岸的低机位（如 `--pose=shore` 画面右下角、或站在沙滩上俯视浅水）可以看到地形微噪声与 `y = 0` 水平面相交形成的细碎横向水隙；在基线提交 `a4017c4` 上用同一机位可以复现，与地形材质改动无关，本次没有改动水/地形生成逻辑。
- 地面**没有物理碰撞**，摄像机只通过高度回调保持在地形/水面以上 1.8 m；可以穿过松树。
- 湖面是一整张 `y = 0` 的平面，依赖深度纹理做浅水渐变与浪花；没有平面反射、屏幕空间反射或折射，倒影只做了天空色菲涅尔近似。
- 天空的云是**静态**的（为了让天空辐射只烘焙一次、运行时几乎零开销）；没有昼夜循环、天气、体积云、动态风吹树摇。
- 地图边缘没有做无限延伸：飞到 `±1270 m` 边界或升到很高时，可能看到地形方形边缘；靠指数雾、空气透视、外圈抬高与相机范围限制减轻。
- 摄像机不能潜入水下（最低停在湖面上方 1.8 m），也没有水面以下效果。
- 没有碰撞体的树在极近景会看到圆锥底面是开放的（材质双面渲染，不影响远观）。

**界面与输入**

- 窗口采用 `stretch/mode = disabled`（保证任意窗口尺寸下鼠标灵敏度一致），因此 HUD 字体不会随窗口缩放：720p 窗口显得偏大，1080p/4K 显得偏小。没有做 DPI 感知的 UI 缩放。
- HUD 中文依赖系统字体（优先 `Microsoft YaHei UI` / `Microsoft YaHei`）；非 Windows 或缺少中文字体的环境可能显示方块。
- 摄像机不读取手柄，也不支持玩家自定义按键。
- Escape 只释放鼠标，不会退出游戏；关闭请用窗口关闭按钮或 Alt+F4。

**工程**

- 未配置导出预设、未生成独立 Windows 可执行文件；当前依赖 Godot 4.8 运行。
- 首次启动会同步构建地形约 0.8–0.9 秒（主线程），启动阶段会短暂等待；进入后无卡顿。调高 `terrain_resolution` 会增加启动时间与显存/三角形数（449/513 未实测帧率）。
- 代码在 Godot 4.8 下无警告通过检查；较旧 Godot 4.x 的兼容性未经测试。

---

## 7. 开发工具（不参与游戏运行）

```bash
# 重新生成 world/*.tres（材质配色、贴图平铺参数、雾、云量、环境后）
godot --headless --path . --script tools/build_world.gd

# 放入/修改 assets/textures/terrain/ 下的贴图后重新导入（生成 .import 与压缩纹理）
godot --headless --path . --import

# 重新截取 1920×1080 画面（--pose=initial|high|lake|shore|sun|ridge|peak）
godot --path . --script tools/capture.gd -- --out=res://docs/preview.jpg --pose=initial
godot --path . --script tools/capture.gd -- --out=res://docs/preview-peak.jpg --pose=peak

# 自由摄像机交互测试（15 项断言）
godot --path . --script tools/test_camera.gd

# 1080p 性能探针
godot --path . --script tools/perf_probe.gd
```

截图/性能工具使用真实 Vulkan 窗口渲染，不要加 `--headless`；`tools/build_world.gd` 是纯资源生成，可用 `--headless`。`.captures/` 为本地临时截图目录，已加入 `.gitignore`。

---

## 8. 设计取舍（为什么这样做）

- **把地形计算与渲染彻底分开**：`TerrainGenerator` 不依赖任何节点，既能生成网格，也能在运行时按 `(x, z)` 采样高度；因此森林选点、相机防穿透、初始机位都能复用同一份高度函数，不会出现“树长在半空/相机卡进山体”。
- **第一版不引入噪声贴图库或插件**：地形与水面共 3 个轻量着色器，运行时只用 `FastNoiseLite` 与 `NoiseTexture2D` 生成三张无缝噪声（地形灰度、水面法线、浪花灰度），不增加外部依赖。
- **森林用 MultiMesh 而不是 5200 个节点**：整帧 27 个 draw call，5200 棵树与地形、阴影 pass 合计约 241 万图元，1080p 仍很轻松。
- **相机不做 `CharacterBody3D` / 物理射线**：没有角色、没有碰撞体，用高度回调代替物理世界，少一层依赖，也避免 startup 时构建物理碰撞网格。若后续做御剑飞行/落地行走，再把“地形高度采样”升级成碰撞网格即可。
- **先做“能跑的闭环”，再谈内容**：当前交付严格限定在风景与相机；没有提前塞入半成品玩法系统。
- **Terrain Material 2.0 用「程序化底色 + 可选贴图叠加」而不是替换**：底色永远保留，既保证贴图缺失时画面与之前一致，也让海拔干湿渐变、雪线/湖岸过渡等大尺度逻辑继续生效；贴图只负责近景细节与主体颜色。`tint_from()` 默认只把 50% 的程序化色相叠到贴图上（`detail_tint_strength = 0.5`），避免把本身已饱和的写实贴图推成荧光色。
- **网格没有 UV，所以全部用世界坐标投影**：草/沙/雪用世界 XZ 双尺度平铺（细尺度 1× + 旋转 90° 的粗尺度 `0.31×`，按宏噪声在 0.35±0.125 间混合，打散规则重复）；岩壁用 Triplanar 三向投影（权重 `pow(|n|, 6)` 归一化），陡壁不拉伸、三个朝向各带不同 UV 偏移。
- **贴图开关用 `bool` uniform + 分支，而不是让采样器默认绑白图**：缺贴图时开关为 `false`，分支内不执行 `texture()`，逐像素不增加采样；开启后每个分支的采样次数是确定的（Albedo 草/沙/雪各 2 次、岩石 3 次；Normal 1/1/1/3 次；Roughness 1/1/1/3 次；Height 1/1/1/3 次）。Height 只作用于掩码过渡带（`edge_jitter`），不会在纯草/纯雪区域制造噪点。
- **不引入任何图片也能跑全部验证**：有贴图分支只靠本地临时合成贴图验证后即删除，仓库始终只有接口与文档，避免「占位图冒充成品」。
