# 外部贴图资源约定（Terrain Material 2.0）

> 当前状态：**目录与命名已预留，尚无任何图片文件**。贴图缺失时游戏使用 `shaders/terrain.gdshader`
> 的纯程序化材质正常运行（`TerrainTextureBinder` 检测不到文件就不启用任何贴图开关）。
> 请不要提交占位图 / 伪造图冒充成品。

## 1. 目录

```text
assets/textures/
├─ terrain/   # 地形细节贴图（本阶段唯一起作用的目录）
├─ forest/    # 预留：松林/树皮/针叶贴图（本阶段未接入）
└─ water/     # 预留：水面法线/泡沫贴图（本阶段未接入）
```

## 2. 地形贴图命名（`assets/textures/terrain/`）

`<layer>_<kind>.png`，`layer` ∈ `grass | rock | sand | snow`，`kind` ∈ `albedo | normal | roughness | height`：

| 文件名 | 状态 | 说明 |
| --- | --- | --- |
| `grass_albedo.png` | **第一批（用户提供）** | 草地底色：可无缝平铺的俯视草地 |
| `rock_albedo.png` | **第一批（用户提供）** | 岩石底色：可无缝平铺的灰岩/山岩（用于 Triplanar，三向投影） |
| `sand_albedo.png` | **第一批（用户提供）** | 沙土底色：湖岸细沙/砾沙 |
| `snow_albedo.png` | **第一批（用户提供）** | 积雪底色：略带冷调的白雪（不要纯白，保留阴影细节） |
| `grass_normal.png` / `rock_normal.png` / `sand_normal.png` / `snow_normal.png` | 可选，后续 | 切线空间法线，Godot 约定（Y+ / 绿通道向上），RGB 编码 |
| `grass_roughness.png` / `rock_roughness.png` / `sand_roughness.png` / `snow_roughness.png` | 可选，后续 | 灰度（读 R 通道），0=光滑 1=粗糙 |
| `grass_height.png` / `rock_height.png` / `sand_height.png` / `snow_height.png` | 可选，后续 | 灰度高度（0.5 为中性），用于打散草地/沙/雪/岩石的掩码边界 |

文件名必须严格一致（小写、下划线、`.png`）。放入文件后在项目根运行一次：

```bash
<Godot 4.8 可执行文件> --headless --path . --import
```

`scripts/terrain_texture_binder.gd` 会在下次启动时自动检测并注入对应材质开关，无需改代码；
启动日志会打印一行 `[CloudValley] terrain detail textures: N/16 ...`。若文件存在但未导入，
binder 只给 warning 并继续走程序化回退，不会崩溃。

## 3. 第一批 Albedo 规格（元宝生成）

- **2048 × 2048**、PNG、sRGB、**可无缝平铺**（四方连续）、**正交俯视**（不要透视/斜视）、
  光照均匀（避免明显方向性高光/大块阴影，引擎会自己打光）、无文字无水印。
- 不要做 4K；不要带透明通道。
- 平铺尺度（每张图覆盖多少米）由 shader 参数控制，默认：草 6 m / 岩 14 m / 沙 5 m / 雪 16 m，
  可在 `world/terrain_material.tres` 或 `tools/build_world.gd` 调整。

## 4. 推荐导入设置（Godot 导入面板 → 选中 PNG）

| 参数 | Albedo | Normal | Roughness / Height |
| --- | --- | --- | --- |
| `compress/mode` | Lossless（0）或 VRAM Compressed（2） | VRAM Compressed（2） | Lossless（0） |
| `compress/high_quality` | 追求画质可开 | — | — |
| `compress/normal_map` | — | Enable（1）/ RGTC | — |
| `mipmaps/generate` | **必须开启** | **必须开启** | **必须开启** |
| `detect_3d/compress_to` | 0（已手动设置时） | 0 | 0 |

- 2048² RGBA Lossless 单张约占 21 MB 显存（含 mipmap），4 张 Albedo ≈ 84 MB；
  改用 VRAM Compressed 后每张约 5–8 MB。RX 6600 LE 8 GB 两种都放得下。
- 项目 `project.godot` 默认各向异性过滤级别为 4×（`anisotropic_filtering_level=3`），
  shader 中三个纹理过滤均声明为 `filter_linear_mipmap_anisotropic`。
- 如果 `.import` 里 `mipmaps/generate=false`，binder 会在启动日志里给 warning 提示重新导入。

## 5. 只放一部分贴图也可以

binder 按「每层 × 每类」单独开关，例如只放 `rock_albedo.png`：只有岩石层切换为贴图细节，
其余层继续程序化；法线/粗糙度/高度完全不填时用 shader 内置默认值（扁法线、标量粗糙度、无高度扰动）。
