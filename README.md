# 云岫谷 · Cloud Valley

一个用 **Godot 4（GDScript）** 从零程序化搭建的 3D 修仙世界探索原型：群山环抱的山谷、雪峰、松林、湖泊与蓝天，配合自由飞行摄像机，可以从任意高度和角度欣赏山河。地形、植被、天空与水面由代码与着色器生成；**地表已接入 4 张由元宝 AI 生成的写实 Albedo 贴图**（草地 / 岩石 / 沙土 / 积雪，2048×2048 无缝 PNG，见 `assets/textures/README.md`），并保留 Normal / Roughness 可选接口（Height 通道按审查意见暂停）；贴图缺失时自动回退为纯程序化材质。

> 当前阶段只做「第一版可运行的山谷原型」：没有战斗、NPC、任务、境界、多地图或角色模型。这页 README 同时写明了**哪些已经实际验证**、**哪些只是推断或尚未验证**。

| 初始机位（南侧山坡俯瞰） | 湖岸近景 |
| --- | --- |
| ![初始机位](docs/preview.jpg) | ![湖岸近景](docs/preview-shore.jpg) |

| 山峰近景（`--pose=peak`） | 天空与太阳 |
| --- | --- |
| ![山峰近景](docs/preview-peak.jpg) | ![天空与太阳](docs/preview-sun.jpg) |

*截图由 `tools/capture.gd` 在 1920×1080 的独立 SubViewport 中实际渲染（AMD RX 6600 LE / Vulkan Forward+ / Godot 4.8 stable），均为接入 4 张真实 Albedo 贴图 + 雪面调色后的当前画面（`4/12 detail maps`：Albedo 4 张，Normal/Roughness 空，Height 暂停）。*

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

首次启动会程序化生成地形、森林并预热着色器，实测约 **1.0 秒**（接入 4 张 2048² Albedo 贴图后约 **1.45 秒**）进入画面。默认窗口 **1280×720**（可在 `project.godot` 的 `display/window/size/window_width_override`、`window_height_override` 修改；直接拖拽放大或最大化即为 1080p 渲染）。

> 不建议用 `--headless` 看画面：无头模式只用于语法/逻辑检查，不渲染场景。

---

## 2. 操作说明

| 输入 | 作用 |
| --- | --- |
| **W / S** | 沿鼠标当前视角方向前进 / 后退（**含俯仰**：抬头就向上飞，低头就向下俯冲；↑/↓ 同样可用） |
| **A / D** | 水平左右横移（不受俯仰影响；←/→ 同样可用） |
| **Shift**（按住） | 加速，约 **3.2 倍** |
| **鼠标** | 转动视角（启动后自动捕获鼠标；俯仰限制 ±88°） |
| **Esc** | 释放鼠标，画面暂停移动并显示居中提示 |
| **鼠标左键** | 鼠标释放后，点击画面重新捕获并继续探索 |

摄像机附加约束（为避免钻地/掉进水里）：

- 始终保持在**地形或湖面以上 1.8 m**；低头俯冲撞到湖面/地面会停在安全高度以上并贴地滑行，不会入水或穿地。
- 水平活动范围 `±1270 m`，最高 `880 m`。
- 摄像机穿过松树不会受阻（没有物理碰撞，这是飞行观赏相机的取舍）。

---

## 3. 场景里有什么

| 元素 | 实现概要 |
| --- | --- |
| **地形** | 2800 m × 2800 m 的单张程序化网格；默认 385×385 顶点（约 14.8 万顶点 / 29.5 万三角形，约 7.29 m 网格间距）；高程范围约 **−28.8 m ~ 683.1 m** |
| **山谷与湖盆** | 四个圆形湖湾做平滑并集（`smin`）再叠加低频域扭曲，形成有湖湾、半岛的不规则湖岸；湖心平滑下切约 31 m，湖面固定在 `y = 0` |
| **环绕群山** | 「山体 massif + 脊线场」分层算法（见 §8 设计取舍）：宽缓山脚 `smoothstep(430, 1080, r)` × 方位调制（北高南低，留出南侧观景缺口）× 大尺度隆起 × 3 八度平滑 fBm 山体（约 1 km 尺度）× 域扭曲后单八度 simplex 做 `1−|n|` 折叠得到的连续脊线网络（`pow(ridge, 0.72)` 摊宽峰顶）；再叠幅度受限的支脊/冲沟与细肋（约 300 m / 150 m 波长）。山系有主峰、支脊、鞍部与余脉，圆顶/金字塔式山峰取代了旧版的针状尖峰；实测最高约 683 m |
| **地形材质** | 自写 `terrain.gdshader`（Terrain Material 2.0）：**程序化底色永远启用** —— 按海拔 + 坡度 + 四层噪声混合 草地 / 沙滩 / 湖床 / 岩壁 / 积雪，运行时生成 512² 无缝噪声贴图；其上叠加**可选细节贴图**（`assets/textures/terrain/<layer>_<kind>.png`）—— 草/沙/雪用地表世界 XZ 双尺度平铺 Albedo，岩石用 Triplanar 三向投影 Albedo。**当前仓库已有 4 张 Albedo**（`grass/rock/sand/snow_albedo.png`，元宝 AI 生成 → 无缝化 → 2048²）。启用通道为 **4 层 × 3 类 = 12 项**（albedo / normal / roughness），启动日志为 `4/12 detail maps`；只在对应图层权重参与混合时才采样该层贴图。**Height 通道按 PR 审查意见暂停**（shader 保留 `*_height_*` uniform 声明但不读取、binder 不绑定并给 warning），Normal / Roughness 目前无真实贴图、走扁法线 + 标量粗糙度的默认值；把 PNG 全部删掉也会自动回退为纯程序化材质 |
| **湖泊** | 自写 `water.gdshader`：读取运行时烘焙的**地形高度场纹理**，按「湖面高度 − 该点地形高度」得到**真实垂直水深**，混合浅水青绿→深水蓝、透明度、菲涅尔天空色、双层动态法线波纹、太阳高光与岸边浪花；`PlaneMesh` 位于 `y=0`（不再读取屏幕深度纹理，原因见 5.5-E） |
| **天空与太阳** | 自写 `sky.gdshader`：三段式蓝天渐变 + 太阳圆盘/光晕 + 静态程序化云；天空辐射贴图只烘焙一次；太阳方向同时驱动 `DirectionalLight3D`，保证可见太阳与投影一致 |
| **环境光照** | ACES 色调映射、天空环境光、4 级联方向光阴影、克制的 SSAO、轻微辉光、指数雾 + 空气透视、对比度/饱和度调整 |
| **松林** | 程序化低面数松树（每棵 36 个三角形：六棱树干 + 三层八边圆锥树冠）；**5200 棵**共用一个 `ArrayMesh` 与一个 `MultiMeshInstance3D`，单次绘制；按聚簇噪声、湖岸距离、海拔与坡度分布，林带成片、草甸留空 |
| **自由摄像机** | `FlyCamera`（`Camera3D`）：指数平滑加减速、W/S 沿鼠标视线方向（含俯仰）飞行、A/D 水平横移、Shift 加速、鼠标捕获/释放；通过 `floor_resolver` 回调避免与地形生成器硬耦合 |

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
│  ├─ main.gd                     # 编排：生成地形与森林、注入噪声贴图、烘焙湖面用地形高度场纹理、绑定可选地表细节贴图、同步太阳/天空、摆放初始机位
│  ├─ terrain_generator.gd        # 地形数学：高度采样、湖岸 SDF、群山、法线与网格构建（无渲染依赖）
│  ├─ terrain_texture_binder.gd   # 检测 assets/textures/terrain/ 下 4 层 × 3 类（albedo/normal/roughness）贴图并注入开关，逐项校验 .import/类型/mipmap；Height 暂停；缺失回退
│  ├─ forest_builder.gd           # 松树网格 + 选点规则 + MultiMesh 构建
│  ├─ fly_camera.gd               # 自由飞行摄像机（含鼠标捕获、平滑移动、边界/地面约束）
│  └─ hud.gd                      # 左上角操作提示 + 居中“鼠标已释放”遮罩
├─ shaders/
│  ├─ terrain.gdshader            # Terrain Material 2.0：程序化底色 + 可选 Albedo/Normal/Roughness 细节（按图层权重采样；Height 暂停）
│  ├─ terrain_normal.gdshaderinc  # 法线切线基 / Triplanar 权重·UV·法线重构（与 tools/test_normals.gdshader 共用）
│  ├─ water.gdshader              # 按地形高度场水深着色 + 波纹 + 浪花
│  └─ sky.gdshader                # 渐变天空 + 太阳 + 云
├─ assets/textures/               # 地表贴图与预留目录（约定见 assets/textures/README.md）
│  ├─ README.md                   # 命名规则、规格、来源与处理说明、推荐导入设置、平铺尺度说明
│  ├─ terrain/                    # 已有 4 张 Albedo（grass/rock/sand/snow_albedo.png，2048² 无缝 PNG）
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
│  ├─ test_camera.gd              # 真实输入事件驱动摄像机测试（15 项断言；须窗口模式，会短暂捕获鼠标）
│  ├─ test_normals.gd / .gdshader # 法线切线基可复现验证（55 项断言，GPU 渲染读回；不触碰鼠标）
│  ├─ test_binder.gd              # 贴图绑定器 18 项路径测试（缺 .import / 导入损坏 / 类型错误 / Height 暂停等）
│  └─ perf_probe.gd               # 1080p 帧率 / 绘制调用 / 显存探针（不捕获鼠标）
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
| 接入/替换地表贴图 | 4 张 Albedo 已在 `assets/textures/terrain/`；替换或新增（Normal / Roughness 也按 `<layer>_<kind>.png` 命名；Height 已暂停、放入也会被 binder 忽略并 warning）后运行 `godot --headless --path . --import` 并在导入后确认 `mipmaps/generate=true`（或手动改 `.import`），下次启动自动绑定对应开关 |
| 贴图平铺尺度 / 混合强度 / 细节强度 | `terrain_material.tres` 中的 `grass_tile_size`(6 m)、`rock_tile_size`(14 m)、`sand_tile_size`(5 m)、`snow_tile_size`(12 m)、`detail_second_scale`(0.31)、`detail_second_mix`(0.35)、`albedo_texture_strength`(1.0)、`detail_tint_strength`(0.5)、`normal_texture_strength`(1.0)、`roughness_texture_strength`(0.85)、`snow_roughness`(0.80)、`rock_triplanar_sharpness`(6.0)；`height_edge_strength`(0.5) 仅保留占位、当前 shader 不读取；改 `build_world.gd` 后重跑或直接改 tres |
| 贴图颜色偏亮/偏暗/偏色 | 每层一个乘色参数 `grass_albedo_tint` / `rock_albedo_tint` / `sand_albedo_tint` / `snow_albedo_tint`（默认全为白色 `(1,1,1)`，即原汁原味保留元宝贴图的鲜艳色彩；压暗或去饱和时再调小） |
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

- `godot --headless --path . --import`：成功，无脚本/资源错误（含 `TerrainTextureBinder` 全局类注册、4 张 2048² Albedo 的导入，以及新增的 `terrain_normal.gdshaderinc` / `test_normals` / `test_binder` 资源注册）。
- 对 12 个 `.gd` 文件（`scripts/` 6 个 + `tools/` 6 个）逐个执行 `godot --headless --path . --check-only --script res://<file>`：全部退出码 0，无 Parse Error。
- 正常入口 `godot --path . --quit-after 120`（真实窗口、Vulkan Forward+，接入 4 张真实贴图后）：退出码 0，无 ERROR/WARNING，无粉色材质/缺失资源。
- 贴图删除回退验证：`assets/textures/terrain/` 只有 `.gitkeep` 时同样退出码 0、画面与初始基线一致（见 5.3）。
- 无头冒烟 `godot --headless --path . --quit-after 5`：退出码 0，无 ERROR/WARNING。

启动日志（多次运行波动范围）：

```text
[CloudValley] terrain: 385x385 vertices | elevation -28.8 .. 683.1 m | build 825–945 ms
[CloudValley] forest: 5200 pines | build 132–135 ms
[CloudValley] terrain detail textures: 4/12 detail maps (grass_albedo.png, rock_albedo.png, sand_albedo.png, snow_albedo.png)
[CloudValley] startup: 991–1042 ms（无贴图） / ~1449–1462 ms（4 张 2048² Lossless 贴图 + 385² 湖面高度图）| camera at (55.0, 150.0, 600.0) | looking at (0.0, 35.0, -25.0)
```

### 5.2 画面（实际渲染并人工查看）

通过 `tools/capture.gd` 在 1920×1080、MSAA 2x + FXAA 下渲染主场景多个机位并逐张查看（**当前为接入 4 张元宝 Albedo 贴图 + 雪面调色后的画面，`4/12 detail maps`**）：

- **初始机位**：草地呈现真实细碎的草叶纹理与鲜亮浓绿，湖岸是真实的细沙卵石，环绕雪峰的岩壁带岩石纹理，雪线不再是「一刀切」的光滑白帽，而是被多频噪声打散、沿沟谷/缓坡参差分布；HUD 正常显示、无缺字/黑屏/材质丢失。见 `docs/preview.jpg`。
- **湖岸近景**：近景沙滩为真实沙粒与卵石贴图（细尺度 + 大尺度两层混合），远处才是纯色过渡；水面渐变/波纹/浪花正常；**此前岸边的阶梯状条纹已消除**（根因与修复见 5.5-E，**MSAA 2x 开启下实测**）。见 `docs/preview-shore.jpg`。
- **山峰近景**（`--pose=peak`）：贴近 `(-250, -950)` 高约 394.6 m 的雪峰东南侧，峰顶为圆润的雪脊、陡处露出 Triplanar 投影的花岗岩质感（不拉伸）；积雪覆盖范围比旧版明显加宽（坡度阈值放宽 + 噪声扰动坡度与雪线高度），雪面按漂移噪声在冷蓝白与暖白间变化。见 `docs/preview-peak.jpg`。
- **天空机位**：太阳圆盘、光晕、蓝天渐变与程序化云正常。见 `docs/preview-sun.jpg`。
- **无贴图回退画面**（贴图全部移走时）：与本 README 上一版截图一致，程序化草地/沙滩/岩壁/积雪照常显示。
- **高空俯视/其他机位**（仅本地检查，未全部提交）：能够看到完整的山谷、松林分布、环山轮廓与地图边界；山体轮廓连续、无破面/反向剔除。
- 基线阶段通过截图实测发现并修复的问题：地形三角形绕序反了导致地表被背面剔除、鼠标灵敏度被 `canvas_items` 拉伸额外放大 1.5 倍、树冠颜色过亮、雪线过低/岩石条纹过重等。
- 雪面调色的局限（如实记录）：加了强噪声后，远景雪坡上能看出沿高度/噪声走向的冷蓝白条带感，比之前「光滑白帽」更接近自然积雪，但仍是风格化近似，未达到真实雪面颗粒级观感；若继续迭代应在雪贴图本身与噪声尺度上做。

### 5.3 贴图验证（真实贴图 + 临时合成贴图）

**A. 4 张真实 Albedo（元宝生成，已提交）**

| 检查 | 结果 |
| --- | --- |
| 来源与处理 | 元宝（`mcp__doubao-painter__paint`）批量生成 4 组 × 4 张 1536² 原图，每组挑 1 张（草地 b1-1、岩石 b2-3、沙 b3-1、雪 b4-1），均无水印；因 AI 原图不满足四方连续，做了 cross-fade 无缝化（裁剪 108 px 混合带后 1428²）再 Lanczos 放大到 2048²，输出 PNG；无缝化后「首尾行/列差异 ÷ 内部相邻像素差异」= 草地 0.97 / 岩石 0.99 / 沙 0.94 / 雪 0.88（处理前 2.x，≈1 表示接缝已和普通相邻像素无区别） |
| 导入 | Lossless（`compress/mode=0`）、`mipmaps/generate=true`、`detect_3d/compress_to=0`（均在 `.import` 中提交）；4 张 PNG 合计约 31.6 MB |
| 绑定 | 启动日志 `4/12 detail maps (grass_albedo.png, rock_albedo.png, sand_albedo.png, snow_albedo.png)`，真实窗口 / 四张截图全部无 shader 报错或 warning |
| 真实贴图下的观感调校 | 保持元宝原图的鲜亮色彩：`grass/rock/sand/snow_albedo_tint` = `(1,1,1)`、`detail_tint_strength=0.5`、`albedo_texture_strength=1.0`；草地 6 m、岩石 14 m、沙 5 m、**雪 12 m** 平铺 |
| 雪面观感调色（`6727d15` 之后的未提交改动，随本次提交入库） | ① 雪线不再只看海拔：`snow_alt = h + 三频噪声抖动 (±23/+9/+14 m)`，过渡带 `smoothstep(snow_line-30, snow_line+45)`；② 坡度阈值由 `smoothstep(0.48, 0.78, slope+细噪声)` 逐步放宽为 `1 - smoothstep(0.50, 0.86, snow_slope)`（`snow_slope = slope + 中/斑驳/细噪声`；山体换成更缓的圆顶后，岩面坡度阈值也同步从 `0.30–0.56` 微调到 `0.26–0.52`，避免整座山被雪糊白）；③ 加 `snow_break` 噪声掩码（最强降雪覆盖 ~64%–100%）；④ 雪贴图按漂移噪声在冷蓝白 `(0.78,0.82,0.90)` 与暖白 `(0.94,0.95,0.97)` 间变化；⑤ `snow_roughness 0.62→0.80`、`snow_tile_size 16→12 m`；⑥ `SPECULAR` 改为 `mix(0.22, 0.32, snow_mask)`（原固定 0.40），减少雪面塑料高光。统计：旧阈值下 `h>260` 的 1186 个采样点里 `slope>0.8` 占 379（雪几乎只留在山尖），平均 `snow_mask` 仅 0.0065 vs `rock_mask` 0.1767 |
| 未提供的 8 张 | Normal / Roughness 仍为 0/8：shader 走扁法线 + 标量粗糙度分支（默认值） |
| Height 4 张 | 按 PR 审查意见**暂停**：binder 不绑定、`*_height_*_on=false`；即使放入 `*_height.png` 也只会产生 warning 并被忽略，shader 保留 uniform 声明但不读取 |

**B. 临时合成贴图（本地验证分支用，未提交、已删除）**

| 轮次 | 检查 | 结果 |
| --- | --- | --- |
| 旧版 `4878899`（16/16 分支，Height 尚未暂停） | binder 检测与绑定 | 16/16 全部绑定，无 shader 编译/运行报错，无粉屏/黑块 |
| 旧版 `4878899` | Godot 4.8 默认 PNG 导入 | 默认 `mipmaps/generate=false` → binder 的 warning 如实报出；改为 `mipmaps/generate=true` 重新导入后 warning 消失 |
| 旧版 `4878899` | 仅 Albedo vs Albedo+Normal（像素对比） | 平均绝对差 0.0063 / 通道，23.96% 像素明显变化 → 当时 Normal 分支确有作用（**该版法线重建已被 `6727d15` 替换，数值仅作历史记录**） |
| 旧版 `4878899` | 仅 Albedo vs 16 张全开（像素对比） | 平均绝对差 0.0067 / 通道，25.60% 像素明显变化 |
| 修复后 `6727d15`（12/12：4 张真实 Albedo + 8 张临时 512² 合成 Normal/Roughness） | binder 绑定 + 实机渲染 + 性能探针 | 12/12 全部绑定并正常渲染（见 5.6 性能表），无 shader 编译/运行报错；**该轮之后 8 张合成图已删除** |

> 说明：B 的临时合成图是明亮饱和的合成纹理，仅用于验证分支/量级；其数据不代表真实贴图观感，且在 git 历史里不存在。新切线基的正确性不靠合成贴图肉眼判断，而由 `tools/test_normals.gd` 的 55 项数值断言锁定（见 5.5）。

### 5.4 自由摄像机交互

运行 `godot --path . --script tools/test_camera.gd`（**须窗口模式，会短暂捕获鼠标约 12 秒**，结束时恢复为 VISIBLE），通过真实输入事件管线（`Input.parse_input_event` + 引擎主循环）验证，**15 项全部 PASS**（在 `4878899` 飞行操作改造提交上实测；此后 `6727d15` 与本次雪景提交只改地形着色器 / 绑定器 / 文档，没有触碰 `fly_camera.gd` 与 `hud.gd`，故未重跑以免再次抢鼠标）：

| 测试项 | 实测结果 |
| --- | --- |
| 启动自动捕获鼠标 | `mouse_mode = CAPTURED(2)` |
| 鼠标视角 | `relative=(200, 80)` → yaw `−0.4200`、pitch `−0.1680`（与灵敏度公式一致），roll = 0 |
| W / S / A / D（平视） | 位移分别为 (0, 0, −34.3)、(0, 0, +24.3)、(+24.5, 0, 0)、(−24.5, 0, 0)，平视时严格水平 |
| 抬头 60.2° 按 W | 位移 (0, +21.1, −12.1)，与视线方向点积 **1.0000** → 沿鼠标视角向上爬升 |
| 低头 48.1° 按 W | 位移 (0, −18.0, −16.2)，与视线方向点积 **1.0000** → 沿鼠标视角向下俯冲 |
| 俯视 48.1° 按 D | 位移 (+24.2, 0, 0)，俯仰时横移仍保持水平 |
| Shift 加速 | 同样 0.9 s，普通 40.1 m、加速 128.3 m，**3.20 倍**（配置 3.2） |
| Esc | 鼠标变为 VISIBLE，居中「鼠标已释放」提示显示 |
| 释放鼠标后按 W | 位移 0.000 m |
| 左键点击 | 鼠标重新 CAPTURED，提示隐藏 |
| 湖心上方低头按 Shift+W 俯冲 | 停在 `y = 1.800 m`（湖面 + 1.8 m 安全距），逐帧最小余量 −0.000 m，不穿透水面 |
| 山坡上方低头按 Shift+W 俯冲 | 停在 `y = 34.259 m`（地形 32.46 + 1.8），逐帧最小余量 −0.000 m，不穿透地形 |

### 5.5 评审修复专项验证（法线切线基 / 贴图绑定器）

针对 PR #2 讨论区 GPT 的两条留言（约束 + P0/P1 修复要求），`6727d15` 做了以下整改并补了可复现测试：

**A. 法线切线基重构（P0）**

旧实现把 Triplanar 法线直接按世界轴拼装、地面法线没有从基向量重建，切线手性（T×B=N）与贴图 UV 方向未对齐。重构为 `shaders/terrain_normal.gdshaderinc` 单一来源：

- 地面：`T = +X 在切平面的正交投影`（退化退到 +Z），`B = N×T`，`ground_tangent_normal(tn, N, strength)` 重建世界法线。
- Triplanar 六个面各有一张固定基（如 `+Y`: uv(x,z) T=+X B=−Z N=+Y；`+Z`: uv(x,−y) T=+X B=+Y N=+Z …），负向面通过 `s = sign(n)` 同时镜像 UV 的 V 与重建法线，保证取样 UV 与法线重建共用同一个 `s`。
- `terrain.gdshader` 与测试着色器都 `#include` 同一份实现，不再各写一份。

运行 `godot --path . --script tools/test_normals.gd`（真实 Vulkan 渲染 → `SubViewport` 读回像素 → 与 GDScript 独立按表计算的期望值比对；不捕获鼠标）：**55 passed, 0 failed → ALL PASS**。覆盖：

| 类别 | 项数 | 内容 |
| --- | --- | --- |
| 基表自检 | 6 | 6 个 Triplanar 面与地面基均满足 T·B=T·N=B·N=0、T×B=N（右手系） |
| 地面 `ground_tangent_normal` | 12 | 含 +Y 斜面、斜坡、竖直退化面，输入 `(0.6,0,0.8)` 常数切线法线 + 渐变贴图 |
| Triplanar 六面 × 4 组切线法线 | 24 | 逐面核对重建结果与解析期望 |
| 贴图路径（采样→重建） | 7 | 16×16 渐变贴图与 4×4 常数贴图经 `texture()` 采样后的实际输出 |
| 三面取样 UV | 6 | 逐面核对采样坐标（含 `s` 镜像方向） |
| `VIEW_MATRIX` 视图空间转换 | 1 | 相机平移 + 俯仰/滚转 11° 下 `normalize((VIEW_MATRIX*vec4(n,0)).xyz)` |

角度容差 `1.6°`、分量容差 `0.03`（8bit sRGB 量化导致约 0.1–0.6° 误差），实测最大角度误差 ≤ **0.6°**。

**B. 贴图绑定器加固（P1 一/三/四）**

运行 `godot --headless --path . --script tools/test_binder.gd`：**18 passed, 0 failed**。覆盖：真实目录 `4/12` 绑定与 4 个 `*_on` 开关；`validate_texture` 4 例（null / 非 Texture2D / 尺寸无效 / 正常）；`import_issue` 4 例（读取失败 / 非 texture importer / 缺 mipmap 字段 / mipmap=false）；空目录 → 全部关闭；缺 `.import` → 跳过 + warning；`.import` 指向不存在的 `.ctex` → 预检提前拦截（warning「导入资源缺失」，不再让 `ResourceLoader.load` 打出引擎 ERROR）；`.import` 损坏 → warning；目录里放 `*_height.png` → warning「Height 通道已暂停，已忽略且不绑定」且不产生 `_on=true`。

**C. 按图层权重门控采样（P1 二）**

`terrain.gdshader` 原先每层无条件采样所有已启用贴图；现在先算全部混合权重（`w_snow / w_rock / w_grass / w_sand`，`moss_mix` 按海拔），仅在 `w > LAYER_EPS(0.004)` 时才进入采样分支（Albedo / Normal / Roughness 各自独立门控；`moss_mix > 0` 时额外保留岩石 Albedo）。在开局视角（雪线以上占画面小部分、大部分是草/岩/沙/水）即体现为约 +11% 帧率，详见 5.6。

**D. Height 通道暂停（P1）**

`terrain.gdshader` 删除 `edge_jitter` 及相关读取；`TerrainTextureBinder.SUSPENDED_KINDS = ["height"]`，`expected_count() = 12`；`build_world.gd` 强制 `*_height_*_on=false`；`terrain_material.tres` 保留 uniform 仅作接口占位。

**E. 湖岸阶梯条纹根因修复（湖水深度改用地形高度场）**

**现象**：`--pose=shore` 近岸浅水带出现一条条断续的冷色横条 / 沙色缺口（放大后是成排的深蓝短横线与青色条带交替），即此前记录的「近岸细碎水隙」。

**定位过程（用 `.captures/probe_water.gd` 临时调试着色器对同一机位做隔离实验）**：

| 实验 | 结果 |
| --- | --- |
| 隐藏湖面（`Lake.visible=false`） | 沙滩→湖床过渡平滑，无条纹 → 地形网格本身没问题 |
| 关闭太阳阴影 | 条纹不变 → 与阴影无关 |
| 把 `water_depth` 直接输出 | `water_depth` 在浅水带呈水平断续条带，时而远大于实际值（≥16 m）→ 问题在 `scene_depth - surface_depth` |
| 保持 MSAA 2x，改 `filter_nearest` 采样深度纹理 | 条纹不变 → 不是线性过滤 |
| **关闭 MSAA（`msaa_3d=0`）** | **条纹完全消失，岸线平滑**；真实主窗口（root viewport）与 SubViewport 同样复现、同样消失 |

**根因**：Godot 4.8 Forward+ 开启 3D MSAA 时，透明材质里 `hint_depth_texture` 得到的屏幕深度在浅水带（地形/水面在屏幕空间几乎贴合的区域）解析出成片错误值，`water_depth = scene_depth - surface_depth` 在 0 与十几米之间跳变，`depth_alpha / depth_norm` 随之抖动 → 表现为沿屏幕横向的断续条带。与本机 RX 6600 / Vulkan 驱动组合相关，与地形、贴图和阴影无关。

**修复（不牺牲 MSAA）**：湖面不再依赖屏幕深度纹理。`scripts/main.gd` 在生成地形后把 `heights` 烘焙成 385² 单通道半浮点高度图（`FORMAT_RF → FORMAT_RH`，带 mipmap，约 0.3 MB）并按 `terrain_origin / terrain_size / terrain_resolution / lake_level` 传入；`shaders/water.gdshader` 在片元里按世界 XZ 采样地形高度，`water_depth = max(lake_level − terrain_h, 0)`。这是**真实的垂直水深**，与视角、抗锯齿无关，同时去掉了一次屏幕读取（深度纹理拷贝）开销。

**连带调整**：`shaders/terrain.gdshader` 中湖床颜色/沙贴图的水下过渡带从 `smoothstep(-2.0, 0.8, h)` 放宽到 `smoothstep(-6.0, 0.6, h)`（沙贴图 `smoothstep(-5.0, 0.8, h)`，`need_sand_tex` 阈值 `h > -5.0`）——湖水按真实水深变透明后，若水线以下 1 m 内就变成暗色湖床，会在岸边看起来像多了一圈黑边；放宽后浅水保留湿沙色，深水渐暗。

**验证**：真实主窗口（遵循 project.godot 的 `msaa_3d=1` 即 2x MSAA，`root.get_texture().get_image()` 读回）在 `(120, 8, 290)` 机位对比修复前后：修复前阶梯条纹清晰可见；修复后岸线为「沙滩 → 白色浪花 → 透明浅水 → 青绿 → 深蓝」连续过渡，**无条纹**。`tools/capture.gd`（1920×1080，MSAA 2x + FXAA）重拍 `initial / shore / lake / high / peak / sun` 六个机位逐张查看，均无条纹、无黑边、无 shader 报错；`docs/preview*.jpg` 已更新。

**F. 群山轮廓重构（去除针状尖峰）**

用户反馈「山的轮廓不自然，哪有那么尖的山？」。

**根因**：旧 `_mountain_height` 用 5 个八度 `FRACTAL_RIDGED`（基频 0.00142）+ `pow(ridge, 1.35)` + 高频 `fine` 项 ±22 m。ridged 分形的每个八度都做一次 `|n|` 折叠，折叠出的 1D 脊线在每个峰顶叠加一层尖角，再乘指数放大峰顶对比：255 m 以上的落差集中在宽 100–200 m 的尖脊上（坡度远超 60°），于是成为一排互不相连的针状尖刺。

**调研**（WebSearch）主流高质量做法的共识是「分层噪声定大势 + 侵蚀」：

- Inigo Quilez 的 derivative-erosion FBM：按累积梯度 `1/(1+dot(d,d))` 抑制陡处细节，令山体自然收分；
- Sebastian Lague / 常见 heightmap 流水线：粒子水力侵蚀刻出沟谷与山脊线，**热力侵蚀**（坡度超过休止角就把物质滑到坡脚）把尖锐山脊磨缓、堆出碎石坡（参考 `ivfproc::erodeThermal`、methodox 程序化地形工具箱的「生成脊状多重分形 → 水力侵蚀」流程）；
- 地形工具通用层序：低频大山（趋势）+ 高频小细节 + 域扭曲，而不是一次叠加。

**本次实现**（`scripts/terrain_generator.gd::_mountain_height`；不引入 GPU 侵蚀模拟，保持建网约 1 s）：

1. `_massif`：3 八度平滑 fBm（freq 0.00095、gain 0.45）→ 一座座浑圆山体（约 1 km 尺度），`massif_h = 46 + 168·massif·(0.52+0.48·uplift_tall)`；
2. `_ridge_main`：**单八度**平滑 simplex（freq 0.00112）做 `1−|n|` 折叠 → 连续、分叉的脊线网络（`n≈0` 的等值线），经 74 m 域扭曲；
3. 剖面 `ridge = smoothstep(0.30, 1.0, pow(clamp(1−|n|), 0.72))`：幂次 < 1 把峰顶摊宽成圆顶/金字塔形；`ridge_h = (34 + 140·uplift_tall)·ridge`；
4. 支脊/冲沟 `_ridge_fine`（freq 0.0034、2 八度）折叠，`(18 + 46·uplift_tall)·spur·(0.30+0.70·ridge)`：约 300 m 波长、≤64 m 振幅（纵横比 ~0.2）；
5. 细肋（约 150 m 波长）≤16 m；圆润 surface swell ±10 m；
6. 山脚 `smoothstep(430, 1080, r)`（原 430–960），山脚更缓。

**验证**：高程范围 **−28.8 ~ 683.1 m**（原 −28.8 ~ 575.4 m）；建网 **931–945 ms**（原 825–904 ms）；`initial / shore / peak / sun` 四机位重拍（另看 `lake / high / ridge`），逐张确认山体为宽底圆顶/金字塔式雪峰，带主脊、支脊与鞍部，不再有针状尖刺；雪面坡度阈值同步微调（`snow_flatness` 0.50–0.86、`rock_by_slope` 0.26–0.52），避免圆润山体被雪整片糊白。`docs/preview*.jpg` 全部更新。

⚠️ 局限：这是解析式山体，不是物理侵蚀模拟——近景雪面仍偏干净，缺少碎石坡/冰川槽谷/裸岩带；若继续提升，下一步是在网格高度场上加 30–60 轮热力侵蚀（GDScript 下约 +1–2 s 启动）或 GPU 粒子水力侵蚀。

### 5.6 1080p 性能

运行 `godot --path . --script tools/perf_probe.gd`（1920×1080 窗口，关闭垂直同步，采样 3 秒，预热 2 秒；**不捕获鼠标**；同一台机器：Ryzen 5 5600 / RX 6600 LE 8 GB / 32 GB / Godot 4.8 / Forward+；旧提交用 `git worktree` 检出后原样复测）：

| 状态 | 初始机位（湖面 + 北侧群山 + 前景森林） | 高空俯视（几乎全部地形与 5200 棵树） |
| --- | --- | --- |
| **基线** `a4017c4`（改造前，worktree 复测） | **179.5 fps**（avg 5.57 ms，p95 7.27，p99 8.31） | **179.4 fps** |
| 修复前 `4878899`（4 张真实 2048² Albedo，每层无条件采样，`4/16`，worktree 复测） | **147.3 fps**（avg 6.79 ms，p95 8.74，p99 10.11） | **151.4 fps**（avg 6.60 ms） |
| 修复后 `6727d15` · 4 张真实 2048² Albedo（按权重门控采样，`4/12`） | 163.0 fps（avg 6.13 ms，p95 7.85，p99 9.15） | 164.9 fps（avg 6.07 ms，p95 7.77，p99 8.78） |
| **当前 HEAD（湖水改用地形高度场后）· 4 张真实 2048² Albedo（`4/12`）** | **168.2 fps**（avg 5.94 ms，p95 7.57，p99 8.36） | **168.0 fps**（avg 5.95 ms，p95 7.51，p99 8.61） |
| 修复后 · 无贴图（4 张 PNG 临时移走，`0/12 → procedural fallback`） | **171.0 fps**（avg 5.85 ms） | **172.2 fps** |
| 修复后 · 12/12 全通道（4 张真实 Albedo + 8 张**临时** 512² 合成 Normal/Roughness，跑完已删） | 129.9 fps（avg 7.70 ms，p95 9.36，p99 10.17） | 132.0 fps（avg 7.58 ms） |

- **门控收益**：修复后相对修复前初始机位 **+15.7 fps（+10.7%）**、高空 **+13.5 fps（+8.9%）**，两项均为同机位、同贴图、同参数的 A/B。
- **湖水改高度场后**（当前 HEAD）：初始机位 168.2 fps、高空 168.0 fps，比 `6727d15` 的 163.0 / 164.9 fps 又高约 3–5 fps，显存 **403.9 → 396.1 MB**（去掉屏幕深度纹理拷贝）；启动 1462 ms（+约 13 ms 用于烘焙 385² 高度图，噪声级）。
- 显存（RenderingServer 报告）：基线 290.4 MB；4 张真实 2048² Lossless Albedo **403.9 MB**（+113.5 MB，含 4×21 MB 贴图与 mipmap 及导入/驱动开销）；12/12 全通道 414.9 MB；无贴图 290.4 MB；当前 HEAD **396.1 MB**。
- 启动耗时：基线 991 ms；4 张 2048² Lossless 贴图 **1449 ms**（+约 0.46 s，同步加载 4 张 PNG 纹理）。
- 绘制统计：基线 draw calls 27 / primitives 2,411,136；修复后 draw calls 25 / primitives 2,411,142（均为同一场景，差异来自 Godot 合并批次统计口径，未改森林 MultiMesh）。
- **无贴图路径比基线低约 8 fps**（179.5 → 171.0，约 −4.7%）：未进一步定位，推测来自重构后 shader 分支/权重预计算的固定开销或当次运行的时钟波动；即使如此仍远高于 60 fps。
- **12/12 全通道 129.9 / 132.0 fps** 是 Normal + Roughness 全部开启时的最重参考（Normal/Roughness 为临时 512² 合成图，**Height 已暂停不计入**）；真实贴图目前只有 4 张 Albedo，对应 163.0 / 164.9 fps 档。该 12/12 数据不能与旧版「16 张全开 77.9 fps」直接比较（旧版含 Height 且无门控、机位不同）。

### 5.7 已验证 vs 仅推断/未验证

| 类别 | 内容 |
| --- | --- |
| ✅ **已实际验证** | Godot 4.8 下的导入、12 个脚本解析、真实窗口启动；4 张真实 2048² Albedo（元宝生成 + 无缝化）在游戏中的实际渲染画面（initial / shore / lake / high / peak / sun 机位逐张查看，含雪面调色与湖岸修复）；无贴图回退（0/12，无报错无粉屏）；15 项摄像机输入/边界行为（`4878899` 上实测，之后未改相机代码）；`test_normals.gd` 55/55（法线切线基、六面 UV、VIEW_MATRIX）；群山重构（分层 massif + 折叠脊线：最高 683.1 m、建网 931–945 ms、六机位目视无针状尖峰）；`test_binder.gd` 18/18（缺 `.import`、导入缺失/损坏、类型错误、Height 暂停等）；湖岸条纹根因定位（隐藏湖面/关阴影/输出水深/nearest/关 MSAA 五组隔离实验）与修复后真实主窗口 MSAA 2x 下无条纹；1080p 帧率 A/B（基线 179.5 / 修复前 147.3 / 门控后 163.0 / 高度场后 168.2 / 无贴图 171.0 / 12/12 合成 129.9 fps，显存 396.1 MB，启动 1462 ms）；贴图绑定、`.import` mipmap 检查与 warning（4/12 真实 Albedo、0/12 空目录、12/12 合成、Height 文件被忽略） |
| ⚠️ **未验证** | Normal / Roughness 的**真实贴图**（当前仓库没有这 8 张图）：切线基与采样方向已由 55 项数值断言覆盖，但没有用真实法线贴图看过实际受光观感（如凹凸朝向是否顺眼、`normal_texture_strength=1.0` 是否过强）；Roughness 真实贴图的观感同样未核对；贴图平铺尺度（6/14/5/12 m）只在当前四机位看过，未穷举所有近景；雪面调色后未重跑 `test_camera.gd`（相机代码未变，仅未重跑） |
| ⚠️ **推断（有据）** | 「普通中端电脑 1080p」目标：本机 RX 6600 LE 上 163–165 fps（4 张真实贴图），按此推断中端独显/较新的核显应能维持 60 fps 左右，但**没有**在真正的“普通中端电脑”上实测；也没有测试 60 Hz 垂直同步/全屏下的长期稳定性 |
| ⚠️ **仅理论兼容** | Godot 4.0–4.7：代码只用 Godot 4 语法并避开 4.8 专有接口，但未在这些版本实测（含 `bool` uniform、sampler 函数参数、`#include` 相对/绝对路径、16+ 采样器是否在各版本/渲染后端一致编译）；只有 4.8 Forward+ 实测过；其他 Windows 版本、非 Windows 系统未测试 |
| ❌ **未做/未验证** | 独立 `.exe` 导出、4K/超宽屏、持久化运行数小时、真实玩家键鼠手感、多显示器、远程桌面、窗口失焦后的鼠标捕获恢复；Normal / Roughness 真实 2048² 贴图全开时的帧率（只用 512² 合成图量过 129.9 fps 量级）；雪面观感的用户最终确认 |

---

## 6. 已知问题与限制

**原型范围（有意不做）**

- 没有战斗、NPC、任务、修仙境界、剧情、多地图、角色模型、建筑、存档、设置菜单、音频、手柄支持或按键重绑定。当前唯一玩法就是自由飞行看风景。

**场景与渲染**

- 这是**风格化**自然景观（低面数松树、程序化色块、雪山），不是照片级写实；默认网格约 7.29 m，极近处能看到沙滩边缘与树冠的多边形感。
- **群山没有做物理侵蚀模拟**：当前山体是「massif fBm + 折叠脊线场 + 受限支脊/细肋」的解析式组合（建网约 0.9 s），不是水力/热力侵蚀迭代；山峰轮廓已从针状尖刺改为圆顶/金字塔式山体，但近看雪面偏干净，缺少真实侵蚀形成的碎石坡、冰川槽谷与裸岩带，这是后续可继续提升的方向（可在网格高度场上加几十轮热力侵蚀或粒子水力侵蚀，代价是启动时间增加）。
- **地表贴图为 AI 生成 + 后处理**：4 张 Albedo 由元宝（混元）文生图得到 1536² 原图，经 cross-fade 无缝化 + Lanczos 放大到 2048²（详见 `assets/textures/README.md` 与 5.3）；细节只在近景可见，远景由 mipmap 呈现平均色；目前没有 Normal / Roughness 真实贴图（走扁法线 + 标量粗糙度默认值），Height 通道按审查意见暂停。
- **积雪仍是风格化近似**：雪线已改为「高度 + 三频噪声 + 放宽后的坡度阈值 + 斑驳掩码」，雪面按漂移噪声在冷蓝白/暖白间变化（`snow_roughness 0.80`、`snow_tile_size 12 m`），不再是「光滑白山尖」；但远景雪坡仍可见沿噪声走向的冷蓝白条带，达不到真实雪面的颗粒与风蚀质感，这是当前着色器噪声尺度 + 单张雪贴图决定的上限，后续如需更真需要重做雪面噪声/增加位移或第二层细节。
- 贴图导入注意：Godot 4.8 默认 PNG 导入是 `mipmaps/generate=false`，直接放入 PNG 会被 `TerrainTextureBinder` 警告「未启用 mipmaps/generate」并照常加载（远处可能闪烁）；请按 `assets/textures/README.md` 勾选 Mipmaps 后重新导入。文件存在但未 `--import` 时 binder 只给 warning 并跳过，不报错。
- **画面偏鲜亮**：按当前偏好保留元宝贴图的鲜亮色彩（`*_albedo_tint = (1,1,1)`、`detail_tint_strength=0.5`），草地为高饱和浓绿；若以后想要更灰暗写实的调性，调小 `*_albedo_tint` 即可，无需改代码。
- Normal / Roughness 接口：切线基、六面 UV 与 `VIEW_MATRIX` 转换已由 `tools/test_normals.gd` 的 55 项数值断言覆盖（`6727d15` 起与 `terrain.gdshader` 共用 `terrain_normal.gdshaderinc`），但**尚无真实 Normal 贴图做观感验收**；接入真实贴图后若受光方向看起来相反，在导入设置里翻转绿通道或调整 `normal_texture_strength`。Height 通道已暂停：shader 不读取、binder 不绑定（只 warning），`height_edge_strength` 仅保留占位。
- **MSAA 与屏幕深度纹理的坑（已修复，记录备查）**：Godot 4.8 Forward+ 开 3D MSAA 时，透明材质里用 `hint_depth_texture` 读到的屏幕深度在地形/水面贴近的浅水带会解析出成片错误值（`water_depth` 在 0 与十几米间跳变），曾导致湖岸出现一条条断续条纹；关闭 MSAA 即消失。现在的湖水深度改用运行时烘焙的地形高度场纹理（0.3 MB，见 5.5-E），与 MSAA 无关；以后若再加依赖屏幕深度/屏幕纹理的透明效果（如折射、水下雾），需先在 MSAA 2x/4x 下验证是否踩同一坑。MSAA 本身仍保持 2x（`project.godot` 的 `msaa_3d=1`）+ FXAA。
- **近岸水线细节**：湖水不再用屏幕深度后，岸线由高度场（385² 网格、带 mipmap 的双线性采样）决定，与地形网格的三角插值存在亚厘米～分米级差异；水线处 alpha 趋近 0，实测各机位无可见缝隙。浅水区俯视时透过水面能看到低面数湖床的细微分面感（7.29 m 网格），属于网格精度限制。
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

# 自由摄像机交互测试（15 项断言；必须窗口模式，会短暂捕获鼠标约 12 秒）
"/d/Godot_v4.8-stable_win64.exe/Godot_v4.8-stable_win64.exe" --path . --script tools/test_camera.gd

# 法线切线基 / 三向投影 / 贴图采样路径数值测试（55 项断言，GPU 渲染读回；不捕获鼠标）
godot --path . --script tools/test_normals.gd

# 贴图绑定器路径测试（18 项断言；无头即可，不捕获鼠标）
godot --headless --path . --script tools/test_binder.gd

# 1080p 性能探针（不捕获鼠标）
godot --path . --script tools/perf_probe.gd
```

截图/性能/法线工具使用真实 Vulkan 窗口渲染，不要加 `--headless`（`--headless` 下 `Input.mouse_mode` 恒为 VISIBLE，`test_camera.gd` 会全部 FAIL；`test_normals.gd` 需要 GPU 读回像素）；`tools/build_world.gd` 与 `tools/test_binder.gd` 是纯资源/逻辑行为，可用 `--headless`。`.captures/` 为本地临时截图目录，已加入 `.gitignore`。

---

## 8. 设计取舍（为什么这样做）

- **把地形计算与渲染彻底分开**：`TerrainGenerator` 不依赖任何节点，既能生成网格，也能在运行时按 `(x, z)` 采样高度；因此森林选点、相机防穿透、初始机位都能复用同一份高度函数，不会出现“树长在半空/相机卡进山体”。
- **第一版不引入噪声贴图库或插件**：地形与水面共 3 个轻量着色器，运行时只用 `FastNoiseLite` 与 `NoiseTexture2D` 生成三张无缝噪声（地形灰度、水面法线、浪花灰度），不增加外部依赖。
- **森林用 MultiMesh 而不是 5200 个节点**：整帧约 25 个 draw call，5200 棵树与地形、阴影 pass 合计约 241 万图元，1080p 仍很轻松。
- **相机不做 `CharacterBody3D` / 物理射线**：没有角色、没有碰撞体，用高度回调代替物理世界，少一层依赖，也避免 startup 时构建物理碰撞网格。若后续做御剑飞行/落地行走，再把“地形高度采样”升级成碰撞网格即可。
- **先做“能跑的闭环”，再谈内容**：当前交付严格限定在风景与相机；没有提前塞入半成品玩法系统。
- **Terrain Material 2.0 用「程序化底色 + 可选贴图叠加」而不是替换**：底色永远保留，既保证贴图缺失时画面与之前一致，也让海拔干湿渐变、雪线/湖岸过渡等大尺度逻辑继续生效；贴图只负责近景细节与主体颜色。`tint_from()` 把程序化色相按 `detail_tint_strength`（默认 0.5）温和叠到贴图上；另有每层 `*_albedo_tint`（默认白色 = 不改色）作为压暗/去饱和/偏色的调色旋钮，当前保持元宝原图的鲜艳色彩。
- **网格没有 UV，所以全部用世界坐标投影**：草/沙/雪用世界 XZ 双尺度平铺（细尺度 1× + 旋转 90° 的粗尺度 `0.31×`，按宏噪声在 0.35±0.125 间混合，打散规则重复）；岩壁用 Triplanar 三向投影（权重 `pow(|n|, 6)` 归一化），陡壁不拉伸、三个朝向各带不同 UV 偏移。
- **法线必须按切线基重建，而不是直接拼世界轴**（`6727d15` 起）：每个投影面有固定基 `T,B,N`（满足 T×B=N），负向面用同一个 `s = sign(n)` 同时镜像 UV 与法线，地面从 `+X` 正交投影到切平面得 T、`B=N×T`。实现集中在 `shaders/terrain_normal.gdshaderinc` 一份，游戏 shader 与 `tools/test_normals.gdshader` 共用，避免两处漂移；55 项断言可在任意改动后一键复跑。
- **群山用「山体 massif + 折叠脊线场」分层构造，而不是 ridged multifractal 直接乘高度**：前者是 5 个八度 ridged × `pow(ridge, 1.35)`，每个八度的峰顶折叠叠加指数放大 → 针状尖刺（见 5.5-F）；后者是「3 八度平滑 fBm 山体 + 单八度 simplex `1−|n|` 折叠成连续脊线网络（`pow 0.72` 摊宽峰顶）+ 幅度受限于波长 1/5 的支脊/细肋」，非 ridged 八度不再层层叠角。参考 Inigo Quilez 的 derivative-erosion FBM、Sebastian Lague 的「噪声生成 + 水力/热力侵蚀」流程与地形工具的「低频大势 + 高频细节」层序；我们没上真实侵蚀模拟（启动时间预算），保留为进一步提升点。
- **湖水深度用地形高度场，而不是屏幕深度纹理**：`main.gd` 把生成网格时的 `heights` 烘焙成 385² 半浮点高度图（约 0.3 MB，带 mipmap）传给 `water.gdshader`，`water_depth = 湖面高度 − 该点地形高度`。好处：真实垂直水深、与视角/抗锯齿无关、省掉一次屏幕深度读取（约 +3–5 fps、显存 −7.8 MB），并避开 MSAA 下屏幕深度解析错误的坑（5.5-E）；代价是高度场只在地形网格分辨率上精确（7.29 m 网格 + 双线性），岸线亚像素级位置与三角网格略有出入（alpha→0 处不可见）。
- **贴图开关用 `bool` uniform + 分支，并按图层权重门控（`w > 0.004`）**：缺贴图时开关为 `false`，逐像素零采样；有贴图时也只在对应图层实际参与混合时才采样（开局视角约 +11% 帧率，见 5.6）。各层采样次数确定：Albedo 草/沙/雪各 2 次、岩石 3 次；Normal 1/1/1/3 次；Roughness 1/1/1/3 次。Height 通道按 PR 审查意见暂停、不采样。
- **不提交占位图**：12 项贴图接口（4 层 × albedo/normal/roughness）先用本地临时合成贴图验证（跑完即删，git 历史里不存在），之后才接入元宝真实生成的 4 张 Albedo 并提交；Height 4 项暂停，预留命名但不会被读取。
- **贴图导入设置随仓库提交**：`.import` 固定 Lossless + mipmaps + `detect_3d/compress_to=0`，避免编辑器自动改成 VRAM 压缩导致 `.import` 漂移或 Mipmap 被关。
