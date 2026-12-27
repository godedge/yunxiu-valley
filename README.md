# 云岫谷 · Cloud Valley

一个用 **Godot 4（GDScript）** 从零程序化搭建的 3D 修仙世界探索原型：群山环抱的山谷、雪峰、松林、湖泊与蓝天，配合自由飞行摄像机，可以从任意高度和角度欣赏山河。**不使用任何外部模型、贴图、音频或付费素材**，所有地形、植被、材质、天空与水面都由代码与着色器生成。

> 当前阶段只做「第一版可运行的山谷原型」：没有战斗、NPC、任务、境界、多地图或角色模型。这页 README 同时写明了**哪些已经实际验证**、**哪些只是推断或尚未验证**。

| 初始机位（南侧山坡俯瞰） | 湖岸近景 |
| --- | --- |
| ![初始机位](docs/preview.jpg) | ![湖岸近景](docs/preview-shore.jpg) |

![天空与太阳](docs/preview-sun.jpg)

*截图由 `tools/capture.gd` 在 1920×1080 的独立 SubViewport 中实际渲染（AMD RX 6600 LE / Vulkan Forward+ / Godot 4.8 stable）。*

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
| **地形材质** | 自写 `terrain.gdshader`：按海拔 + 坡度 + 四层噪声混合 草地 / 沙滩 / 湖床 / 岩壁 / 积雪；运行时生成 512² 无缝噪声贴图，无外部素材 |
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
│  ├─ main.gd                     # 编排：生成地形与森林、注入噪声贴图、同步太阳/天空、摆放初始机位
│  ├─ terrain_generator.gd        # 地形数学：高度采样、湖岸 SDF、群山、法线与网格构建（无渲染依赖）
│  ├─ forest_builder.gd           # 松树网格 + 选点规则 + MultiMesh 构建
│  ├─ fly_camera.gd               # 自由飞行摄像机（含鼠标捕获、平滑移动、边界/地面约束）
│  └─ hud.gd                      # 左上角操作提示 + 居中“鼠标已释放”遮罩
├─ shaders/
│  ├─ terrain.gdshader            # 程序化地表材质
│  ├─ water.gdshader              # 深度着色 + 波纹 + 浪花
│  └─ sky.gdshader                # 渐变天空 + 太阳 + 云
├─ world/                         # 由 tools/build_world.gd 生成的 .tres 资源
│  ├─ terrain_material.tres
│  ├─ water_material.tres
│  ├─ sky_material.tres
│  ├─ sky.tres
│  └─ environment.tres
├─ tools/                         # 开发/验证工具，不参与游戏运行
│  ├─ build_world.gd              # 重新生成 world/*.tres（改配色、雾、云量后运行）
│  ├─ capture.gd                  # 1920×1080 多机位离线截图（PNG/JPG）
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
| 雾、曝光、色调映射、云量 | `world/environment.tres` / `world/sky_material.tres`，或改 `build_world.gd` 后重跑 |

修改 `tools/build_world.gd` 后重新生成资源：

```bash
godot --headless --path "<项目目录>" --script tools/build_world.gd
```

---

## 5. 本次实际验证记录

**验证环境**：Windows 10.0.26200 64 位、AMD Ryzen 5 5600、32 GB RAM、AMD Radeon RX 6600 LE（8 GB，Vulkan 1.4.315）、Godot `4.8.stable.official.6b1d9928d`、Forward+。

### 5.1 语法与加载

- `godot --headless --path . --import`：成功，无脚本/资源错误。
- 对 9 个 `.gd` 文件逐个执行 `godot --headless --path . --check-only --script res://<file>`：全部退出码 0，无 Parse Error。
- 正常入口 `godot --path . --quit-after 180`（真实窗口、Vulkan Forward+）：退出码 0，无 ERROR/WARNING。
- 无头冒烟 `godot --headless --path . --quit-after 5`：退出码 0，无 ERROR/WARNING。

启动日志（多次运行波动范围）：

```text
[CloudValley] terrain: 385x385 vertices | elevation -28.8 .. 575.4 m | build 831–870 ms
[CloudValley] forest: 5200 pines | build 131–158 ms
[CloudValley] startup: 965–1006 ms | camera at (55.0, 150.0, 600.0) | looking at (0.0, 35.0, -25.0)
```

### 5.2 画面（实际渲染并人工查看）

通过 `tools/capture.gd` 在 1920×1080、MSAA 2x + FXAA 下渲染主场景多个机位并逐张查看：

- **初始机位**：近景松林与草甸、中央湖面与浅滩、环绕雪峰、蓝天与薄云、左上角中文 HUD 全部正常显示，无缺字/黑屏/材质丢失。见 `docs/preview.jpg`。
- **湖岸近景**：沙滩→浅水青绿→深水蓝的渐变、菲涅尔天空色、水面波纹、太阳高光与细窄岸线浪花正常。见 `docs/preview-shore.jpg`。
- **天空机位**：太阳圆盘、光晕、蓝天渐变与程序化云正常。见 `docs/preview-sun.jpg`。
- **高空俯视/其他机位**（仅本地检查，未全部提交）：能够看到完整的山谷、松林分布、环山轮廓与地图边界；山体轮廓连续、无破面/反向剔除。
- 过程中通过截图实测发现并修复的问题：地形三角形绕序反了导致地表被背面剔除、鼠标灵敏度被 `canvas_items` 拉伸额外放大 1.5 倍、树冠颜色过亮、雪线过低/岩石条纹过重等。

### 5.3 自由摄像机交互

运行 `godot --path . --script tools/test_camera.gd`，通过真实输入事件管线（`Input.parse_input_event` + 引擎主循环）验证，**15 项全部 PASS**：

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

### 5.4 1080p 性能

运行 `godot --path . --script tools/perf_probe.gd`（1920×1080 窗口，关闭垂直同步，采样 3 秒，结果取本次最终代码的复测）：

| 场景 | 平均帧率 | 平均帧时间 | P95 | P99 | Draw calls（整帧） | 图元数（含阴影 pass） |
| --- | --- | --- | --- | --- | --- | --- |
| 初始机位（湖面 + 北侧群山 + 前景森林） | **180.5 fps** | 5.54 ms | 7.24 ms | 8.98 ms | 27 | 2,411,136 |
| 高空俯视（几乎全部地形与 5200 棵树） | **179.5 fps** | 5.57 ms | 7.29 ms | 8.26 ms | 27 | 2,411,136 |

RenderingServer 报告显存占用约 290.4 MB（含引擎/驱动分配）。

### 5.5 已验证 vs 仅推断/未验证

| 类别 | 内容 |
| --- | --- |
| ✅ **已实际验证** | 上述 Godot 4.8 下的导入、脚本解析、真实窗口启动、无头启动；1920×1080 实际 GPU 渲染画面；15 项摄像机输入/边界行为；1080p 帧率与渲染统计；启动耗时 |
| ⚠️ **推断，未在实机验证** | **「普通中端电脑 1080p」目标**：本机 RX 6600 LE 上约 180 fps，按此推断中端独显/较新的核显应能维持 60 fps 左右，但**没有**在真正的“普通中端电脑”上实测；也没有测试 60 Hz 垂直同步/全屏下的长期稳定性 |
| ⚠️ **仅理论兼容** | Godot 4.0–4.7：代码只用 Godot 4 语法并避开 4.8 专有接口，但未在这些版本实测；其他 Windows 版本、非 Windows 系统未测试 |
| ❌ **未做/未验证** | 独立 `.exe` 导出、4K/超宽屏、持久化运行数小时、真实玩家键鼠手感、多显示器、远程桌面、窗口失焦后的鼠标捕获恢复 |

---

## 6. 已知问题与限制

**原型范围（有意不做）**

- 没有战斗、NPC、任务、修仙境界、剧情、多地图、角色模型、建筑、存档、设置菜单、音频、手柄支持或按键重绑定。当前唯一玩法就是自由飞行看风景。

**场景与渲染**

- 这是**风格化**自然景观（低面数松树、程序化色块、喀斯特式陡峭山峰），不是照片级写实；默认网格约 7.29 m，极近处能看到沙滩边缘与树冠的多边形感。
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
# 重新生成 world/*.tres（材质配色、雾、云量、环境后）
godot --headless --path . --script tools/build_world.gd

# 重新截取 1920×1080 画面（--pose=initial|high|lake|shore|sun|ridge）
godot --path . --script tools/capture.gd -- --out=res://docs/preview.jpg --pose=initial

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
