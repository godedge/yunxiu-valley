# 云岫谷 · Cloud Valley

一个用 **Godot 4（GDScript）** 从零程序化搭建的 3D 修仙世界探索原型：群山环抱的山谷、雪峰、松林、湖泊与蓝天，配合自由飞行摄像机，可以从任意高度和角度欣赏山河。地形、植被、天空与水面由代码与着色器生成；**地表已接入 4 张由元宝 AI 生成的写实 Albedo 贴图**（草地 / 岩石 / 沙土 / 积雪，2048×2048 无缝 PNG，见 `assets/textures/README.md`），并预留了 Normal / Roughness / Height 可选接口（缺失时使用默认值），整套贴图开关在贴图缺失时自动回退为纯程序化材质。

> 当前阶段只做「第一版可运行的山谷原型」：没有战斗、NPC、任务、境界、多地图或角色模型。这页 README 同时写明了**哪些已经实际验证**、**哪些只是推断或尚未验证**。

| 初始机位（南侧山坡俯瞰） | 湖岸近景 |
| --- | --- |
| ![初始机位](docs/preview.jpg) | ![湖岸近景](docs/preview-shore.jpg) |

| 山峰近景（`--pose=peak`） | 天空与太阳 |
| --- | --- |
| ![山峰近景](docs/preview-peak.jpg) | ![天空与太阳](docs/preview-sun.jpg) |

*截图由 `tools/capture.gd` 在 1920×1080 的独立 SubViewport 中实际渲染（AMD RX 6600 LE / Vulkan Forward+ / Godot 4.8 stable），均为接入 4 张真实 Albedo 贴图后的当前画面（`4/16 detail maps`）。*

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
| **地形** | 2800 m × 2800 m 的单张程序化网格；默认 385×385 顶点（约 14.8 万顶点 / 29.5 万三角形，约 7.29 m 网格间距）；高程范围约 **−28.8 m ~ 575.4 m** |
| **山谷与湖盆** | 四个圆形湖湾做平滑并集（`smin`）再叠加低频域扭曲，形成有湖湾、半岛的不规则湖岸；湖心平滑下切约 31 m，湖面固定在 `y = 0` |
| **环绕群山** | 宽缓山脚 `smoothstep` × 方位调制（北高南低，留出南侧观景缺口）× 大尺度隆起噪声 × 域扭曲后的脊状多重分形（Ridged Multifractal）；山脊自然错落，有主峰、垭口与余脉 |
| **地形材质** | 自写 `terrain.gdshader`（Terrain Material 2.0）：**程序化底色永远启用** —— 按海拔 + 坡度 + 四层噪声混合 草地 / 沙滩 / 湖床 / 岩壁 / 积雪，运行时生成 512² 无缝噪声贴图；其上叠加**可选细节贴图**（`assets/textures/terrain/<layer>_<kind>.png`）—— 草/沙/雪用地表世界 XZ 双尺度平铺 Albedo，岩石用 Triplanar 三向投影 Albedo。**当前仓库已有 4 张 Albedo**（`grass/rock/sand/snow_albedo.png`，元宝 AI 生成 → 无缝化 → 2048²），Normal / Roughness / Height 接口已实现但仓库暂无对应图片（`4/16`，缺失项用默认值）；把 PNG 全部删掉也会自动回退为纯程序化材质 |
| **湖泊** | 自写 `water.gdshader`：读取深度纹理计算水深，混合浅水青绿→深水蓝、透明度、菲涅尔天空色、双层动态法线波纹、太阳高光与岸边浪花；`PlaneMesh` 位于 `y=0` |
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
| 接入/替换地表贴图 | 4 张 Albedo 已在 `assets/textures/terrain/`；替换或新增（Normal/Roughness/Height 也按 `<layer>_<kind>.png` 命名）后运行 `godot --headless --path . --import` 并在导入后确认 `mipmaps/generate=true`（或手动改 `.import`），下次启动自动绑定对应开关 |
| 贴图平铺尺度 / 混合强度 / 细节强度 | `terrain_material.tres` 中的 `grass_tile_size`(6 m)、`rock_tile_size`(14 m)、`sand_tile_size`(5 m)、`snow_tile_size`(16 m)、`detail_second_scale`(0.31)、`detail_second_mix`(0.35)、`albedo_texture_strength`(1.0)、`detail_tint_strength`(0.5)、`normal_texture_strength`(1.0)、`roughness_texture_strength`(0.85)、`height_edge_strength`(0.5)、`rock_triplanar_sharpness`(6.0)；改 `build_world.gd` 后重跑或直接改 tres |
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

- `godot --headless --path . --import`：成功，无脚本/资源错误（含 `TerrainTextureBinder` 全局类注册与 4 张 2048² Albedo 的导入）。
- 对 10 个 `.gd` 文件逐个执行 `godot --headless --path . --check-only --script res://<file>`：全部退出码 0，无 Parse Error。
- 正常入口 `godot --path . --quit-after 120`（真实窗口、Vulkan Forward+，接入 4 张真实贴图后）：退出码 0，无 ERROR/WARNING，无粉色材质/缺失资源。
- 贴图删除回退验证：`assets/textures/terrain/` 只有 `.gitkeep` 时同样退出码 0、画面与初始基线一致（见 5.3）。
- 无头冒烟 `godot --headless --path . --quit-after 5`：退出码 0，无 ERROR/WARNING。

启动日志（多次运行波动范围）：

```text
[CloudValley] terrain: 385x385 vertices | elevation -28.8 .. 575.4 m | build 825–904 ms
[CloudValley] forest: 5200 pines | build 132–135 ms
[CloudValley] terrain detail textures: 4/16 detail maps (grass_albedo.png, rock_albedo.png, sand_albedo.png, snow_albedo.png)
[CloudValley] startup: 965–1042 ms（无贴图） / ~1479 ms（4 张 2048² Lossless 贴图）| camera at (55.0, 150.0, 600.0) | looking at (0.0, 35.0, -25.0)
```

### 5.2 画面（实际渲染并人工查看）

通过 `tools/capture.gd` 在 1920×1080、MSAA 2x + FXAA 下渲染主场景多个机位并逐张查看（**当前为接入 4 张元宝 Albedo 贴图后的画面，`4/16 detail maps`**）：

- **初始机位**：草地呈现真实细碎的草叶纹理与鲜亮浓绿，湖岸是真实的细沙卵石，环绕雪峰的岩壁带岩石纹理，HUD 正常显示、无缺字/黑屏/材质丢失。见 `docs/preview.jpg`。
- **湖岸近景**：近景沙滩为真实沙粒与卵石贴图（细尺度 + 大尺度两层混合），远处才是纯色过渡；水面渐变/波纹/浪花正常。见 `docs/preview-shore.jpg`。
- **山峰近景**（`--pose=peak`）：贴近 `(-250, -950)` 高 457.5 m 的陡峰东南侧，岩壁是 Triplanar 投影的真实花岗岩质感（不拉伸），雪线过渡连续。见 `docs/preview-peak.jpg`。
- **天空机位**：太阳圆盘、光晕、蓝天渐变与程序化云正常。见 `docs/preview-sun.jpg`。
- **无贴图回退画面**（贴图全部移走时）：与本 README 上一版截图一致，程序化草地/沙滩/岩壁/积雪照常显示。
- **高空俯视/其他机位**（仅本地检查，未全部提交）：能够看到完整的山谷、松林分布、环山轮廓与地图边界；山体轮廓连续、无破面/反向剔除。
- 基线阶段通过截图实测发现并修复的问题：地形三角形绕序反了导致地表被背面剔除、鼠标灵敏度被 `canvas_items` 拉伸额外放大 1.5 倍、树冠颜色过亮、雪线过低/岩石条纹过重等。

### 5.3 贴图验证（真实贴图 + 临时合成贴图）

**A. 4 张真实 Albedo（元宝生成，已提交）**

| 检查 | 结果 |
| --- | --- |
| 来源与处理 | 元宝（`mcp__doubao-painter__paint`）批量生成 4 组 × 4 张 1536² 原图，每组挑 1 张（草地 b1-1、岩石 b2-3、沙 b3-1、雪 b4-1），均无水印；因 AI 原图不满足四方连续，做了 cross-fade 无缝化（裁剪 108 px 混合带后 1428²）再 Lanczos 放大到 2048²，输出 PNG；无缝化后「首尾行/列差异 ÷ 内部相邻像素差异」= 草地 0.97 / 岩石 0.99 / 沙 0.94 / 雪 0.88（处理前 2.x，≈1 表示接缝已和普通相邻像素无区别） |
| 导入 | Lossless（`compress/mode=0`）、`mipmaps/generate=true`、`detect_3d/compress_to=0`（均在 `.import` 中提交）；4 张 PNG 合计约 31.6 MB |
| 绑定 | 启动日志 `4/16 detail maps (grass_albedo.png, rock_albedo.png, sand_albedo.png, snow_albedo.png)`，真实窗口 / 四张截图全部无 shader 报错或 warning |
| 真实贴图下的观感调校 | 保持元宝原图的鲜亮色彩：`grass/rock/sand/snow_albedo_tint` = `(1,1,1)`、`detail_tint_strength=0.5`、`albedo_texture_strength=1.0`；草地 6 m、岩石 14 m、沙 5 m、雪 16 m 平铺 |
| 未提供的 12 张 | Normal / Roughness / Height 仍为 0/12：shader 走扁法线 + 标量粗糙度 + 无高度扰动分支（默认值） |

**B. 临时合成贴图（早期阶段验证 16/16 分支用，未提交、已删除）**

| 检查 | 结果 |
| --- | --- |
| binder 检测与绑定 | 16/16 全部绑定，无 shader 编译/运行报错，无粉屏/黑块 |
| Godot 4.8 默认 PNG 导入 | 默认 `mipmaps/generate=false` → binder 的 warning 如实报出；改为 `mipmaps/generate=true` 重新导入后 warning 消失 |
| 仅 Albedo vs Albedo+Normal（像素对比） | 平均绝对差 0.0063 / 通道，23.96% 像素明显变化 → Normal 分支确有作用 |
| 仅 Albedo vs 16 张全开 | 平均绝对差 0.0067 / 通道，25.60% 像素明显变化 → Roughness/Height 分支亦有实际效果 |

> 说明：B 的临时合成图是明亮饱和的合成纹理，仅用于验证分支；其数据不代表真实贴图观感，且在 git 历史里不存在。

### 5.4 自由摄像机交互

运行 `godot --path . --script tools/test_camera.gd`，通过真实输入事件管线（`Input.parse_input_event` + 引擎主循环）验证，**15 项全部 PASS**（Terrain Material 2.0 + 4 张真实贴图接入后的最终代码上复测通过）：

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

### 5.5 1080p 性能

运行 `godot --path . --script tools/perf_probe.gd`（1920×1080 窗口，关闭垂直同步，采样 3 秒，预热 2 秒；同一台机器：Ryzen 5 5600 / RX 6600 LE 8 GB / 32 GB / Godot 4.8 / Forward+）：

| 状态 | 初始机位（湖面 + 北侧群山 + 前景森林） | 高空俯视（几乎全部地形与 5200 棵树） |
| --- | --- | --- |
| **基线** `a4017c4`（改造前，进程内实测一次） | **181.2 fps**（avg 5.52 ms，p95 7.01，p99 7.96） | **199.4 fps**（avg 5.01 ms，p95 8.24，p99 9.59） |
| 改造后 · 无贴图（0/16，贴图全部移走时的回退；两次复测） | 181.7 / 183.1 fps（avg 5.50 / 5.46 ms，p95 6.69 / 7.74，p99 7.10 / 9.01） | 179.2 / 175.9 fps（avg 5.58 / 5.69 ms，p95 6.78 / 7.78，p99 7.05 / 8.91） |
| **改造后 · 4 张真实 2048² Albedo（`4/16`，本仓库当前状态）** | **150.2 fps**（avg 6.66 ms，p95 8.12，p99 8.79） | **151.7 fps**（avg 6.59 ms，p95 8.08，p99 8.56） |
| 改造后 · 仅 4 张合成 Albedo（**临时** 512² 测试图，未提交，仅量级参考） | 151.5 fps（avg 6.60 ms，p95 8.24，p99 9.24） | 151.6 fps（avg 6.59 ms，p95 8.44，p99 9.73） |
| 改造后 · 16 张全开（**临时** 512² 合成图，Normal/Roughness/Height 开启时的上限参考） | 158.8 fps（avg 6.30 ms，p95 14.35，p99 16.63） | 77.9 fps（avg 12.83 ms，p95 14.53，p99 15.44） |

- 三种状态下 draw calls 均为 **27**、primitives 均为 **2,411,136** → 森林 MultiMesh 与其他模块的渲染统计未变。
- 显存（RenderingServer 报告）：无贴图 **290.4 MB**；4 张真实 2048² Lossless Albedo **403.9 MB**（+113.5 MB，含 4×21 MB 贴图与 mipmap 及导入/驱动开销）。
- 启动耗时：无贴图约 0.97–1.04 s；4 张 2048² Lossless 贴图约 **1.48 s**（+约 0.5 s，同步加载 4 张 PNG 纹理）。
- **无贴图路径**与基线持平（181.2 → 181.7/183.1 fps；高空俯视 175.9–199.4 fps 的波动来自该机位全屏覆盖地形时 GPU 负载对时钟/温度的敏感性）。
- **真实 4 张贴图**下初始机位 150.2 fps、高空俯视 151.7 fps，均远高于 60 fps；比无贴图下降约 25–30 fps，来自草/沙/雪各 2 次 + 岩石 3 次 Triplanar 采样与双层混合。
- **16 张全开**的 77.9 fps 是 Normal/Roughness/Height 全部开启且贴图全开时的最重参考（临时 512² 合成图）；真实贴图目前只有 Albedo 4 张，对应 150 fps 档。

### 5.6 已验证 vs 仅推断/未验证

| 类别 | 内容 |
| --- | --- |
| ✅ **已实际验证** | Godot 4.8 下的导入、10 个脚本解析、真实窗口启动；4 张真实 2048² Albedo（元宝生成 + 无缝化）在游戏中的实际渲染画面（initial / shore / peak / sun 四机位逐张查看）；无贴图回退（0/16，无报错无粉屏，画面与基线一致）；15 项摄像机输入/边界行为复测；1080p 帧率对比基线（真实贴图 150.2 / 151.7 fps，显存 403.9 MB，启动 ~1.48 s）；贴图绑定、`.import` mipmap 检查与 warning（含 16/16 合成贴图与只开 4 张 Albedo 两种情况）；Normal / Roughness / Height 分支的像素级效果（合成贴图） |
| ⚠️ **未验证** | Normal / Roughness / Height 的**真实贴图**（当前仓库没有这 12 张图）：仅用合成贴图确认分支可编译、有效果，真实法线贴图的凹凸朝向（绿通道方向）与粗糙度/高度观感未核对；贴图平铺尺度（6/14/5/16 m）只在当前四机位看过，未穷举所有近景 |
| ⚠️ **推断（有据）** | 「普通中端电脑 1080p」目标：本机 RX 6600 LE 上 150–152 fps（4 张真实贴图），按此推断中端独显/较新的核显应能维持 60 fps 左右，但**没有**在真正的“普通中端电脑”上实测；也没有测试 60 Hz 垂直同步/全屏下的长期稳定性 |
| ⚠️ **仅理论兼容** | Godot 4.0–4.7：代码只用 Godot 4 语法并避开 4.8 专有接口，但未在这些版本实测（含 `bool` uniform、sampler 函数参数、16+ 采样器是否在各版本/渲染后端一致编译）；只有 4.8 Forward+ 实测过；其他 Windows 版本、非 Windows 系统未测试 |
| ❌ **未做/未验证** | 独立 `.exe` 导出、4K/超宽屏、持久化运行数小时、真实玩家键鼠手感、多显示器、远程桌面、窗口失焦后的鼠标捕获恢复；16 张全开时的真实 2048² 帧率（只用 512² 合成图量过 77.9 fps 量级） |

---

## 6. 已知问题与限制

**原型范围（有意不做）**

- 没有战斗、NPC、任务、修仙境界、剧情、多地图、角色模型、建筑、存档、设置菜单、音频、手柄支持或按键重绑定。当前唯一玩法就是自由飞行看风景。

**场景与渲染**

- 这是**风格化**自然景观（低面数松树、程序化色块、喀斯特式陡峭山峰），不是照片级写实；默认网格约 7.29 m，极近处能看到沙滩边缘与树冠的多边形感。
- **地表贴图为 AI 生成 + 后处理**：4 张 Albedo 由元宝（混元）文生图得到 1536² 原图，经 cross-fade 无缝化 + Lanczos 放大到 2048²（详见 `assets/textures/README.md` 与 5.3）；细节只在近景可见，远景由 mipmap 呈现平均色；目前没有 Normal / Roughness / Height 贴图，对应接口使用默认值。
- 贴图导入注意：Godot 4.8 默认 PNG 导入是 `mipmaps/generate=false`，直接放入 PNG 会被 `TerrainTextureBinder` 警告「未启用 mipmaps/generate」并照常加载（远处可能闪烁）；请按 `assets/textures/README.md` 勾选 Mipmaps 后重新导入。文件存在但未 `--import` 时 binder 只给 warning 并跳过，不报错。
- **画面偏鲜亮**：按当前偏好保留元宝贴图的鲜亮色彩（`*_albedo_tint = (1,1,1)`、`detail_tint_strength=0.5`），草地为高饱和浓绿；若以后想要更灰暗写实的调性，调小 `*_albedo_tint` 即可，无需改代码。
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
- **Terrain Material 2.0 用「程序化底色 + 可选贴图叠加」而不是替换**：底色永远保留，既保证贴图缺失时画面与之前一致，也让海拔干湿渐变、雪线/湖岸过渡等大尺度逻辑继续生效；贴图只负责近景细节与主体颜色。`tint_from()` 把程序化色相按 `detail_tint_strength`（默认 0.5）温和叠到贴图上；另有每层 `*_albedo_tint`（默认白色 = 不改色）作为压暗/去饱和/偏色的调色旋钮，当前保持元宝原图的鲜艳色彩。
- **网格没有 UV，所以全部用世界坐标投影**：草/沙/雪用世界 XZ 双尺度平铺（细尺度 1× + 旋转 90° 的粗尺度 `0.31×`，按宏噪声在 0.35±0.125 间混合，打散规则重复）；岩壁用 Triplanar 三向投影（权重 `pow(|n|, 6)` 归一化），陡壁不拉伸、三个朝向各带不同 UV 偏移。
- **贴图开关用 `bool` uniform + 分支，而不是让采样器默认绑白图**：缺贴图时开关为 `false`，分支内不执行 `texture()`，逐像素不增加采样；开启后每个分支的采样次数是确定的（Albedo 草/沙/雪各 2 次、岩石 3 次；Normal 1/1/1/3 次；Roughness 1/1/1/3 次；Height 1/1/1/3 次）。Height 只作用于掩码过渡带（`edge_jitter`），不会在纯草/纯雪区域制造噪点。
- **不提交占位图**：16 组贴图接口先用本地临时合成贴图验证（跑完即删，git 历史里不存在），之后才接入元宝真实生成的 4 张 Albedo 并提交。
- **贴图导入设置随仓库提交**：`.import` 固定 Lossless + mipmaps + `detect_3d/compress_to=0`，避免编辑器自动改成 VRAM 压缩导致 `.import` 漂移或 Mipmap 被关。
