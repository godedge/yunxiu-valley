# 外部贴图资源约定（Terrain Material 2.0）

> 当前状态：`terrain/` 已放入 **4 张 Albedo**（`grass_albedo.png`、`rock_albedo.png`、`sand_albedo.png`、`snow_albedo.png`，2048×2048，由元宝 AI 生成并经无缝化处理），游戏启动时 `TerrainTextureBinder` 自动检测为 `4/12 detail maps`。
> Normal / Roughness（8 张，可选后续接入）目前为空，走 shader 默认值；**Height（4 张）按 PR 审查意见暂停**：binder 不绑定，放入 `*_height.png` 也只会 warning 并忽略。`forest/`、`water/` 目录仍为空；缺少的贴图由 shader 默认值或程序化回退承担，不会报错。
> 请不要提交占位图 / 伪造图冒充成品；替换贴图时按下面的命名与导入设置处理。

## 1. 目录

```text
assets/textures/
├─ terrain/   # 地形细节贴图（本阶段唯一起作用的目录）
├─ forest/    # 预留：松林/树皮/针叶贴图（本阶段未接入）
└─ water/     # 预留：水面法线/泡沫贴图（本阶段未接入）
```

## 2. 地形贴图命名（`assets/textures/terrain/`）

`<layer>_<kind>.png`，`layer` ∈ `grass | rock | sand | snow`，`kind` ∈ `albedo | normal | roughness`（`height` 已暂停，见下）：

| 文件名 | 状态 | 说明 |
| --- | --- | --- |
| `grass_albedo.png` | **已提供（2048²）** | 草地底色：可无缝平铺的俯视草地 |
| `rock_albedo.png` | **已提供（2048²）** | 岩石底色：可无缝平铺的灰岩/山岩（用于 Triplanar，三向投影） |
| `sand_albedo.png` | **已提供（2048²）** | 沙土底色：湖岸细沙/砾沙 |
| `snow_albedo.png` | **已提供（2048²）** | 积雪底色：略带冷调的白雪（不要纯白，保留阴影细节） |
| `grass_normal.png` / `rock_normal.png` / `sand_normal.png` / `snow_normal.png` | 可选，后续 | 切线空间法线，Godot 约定（Y+ / 绿通道向上），RGB 编码；切线基与各面 UV 方向见 `shaders/terrain_normal.gdshaderinc` 顶部表，由 `tools/test_normals.gd` 55 项断言锁定 |
| `grass_roughness.png` / `rock_roughness.png` / `sand_roughness.png` / `snow_roughness.png` | 可选，后续 | 灰度（读 R 通道），0=光滑 1=粗糙 |
| `grass_height.png` / `rock_height.png` / `sand_height.png` / `snow_height.png` | **已暂停** | 原用于打散掩码边界；按 PR 审查意见暂停：binder 不绑定（日志 warning「Height 通道已暂停…已忽略且不绑定」），shader 不读取，放入也不会生效 |

文件名必须严格一致（小写、下划线、`.png`）。放入文件后在项目根运行一次：

```bash
<Godot 4.8 可执行文件> --headless --path . --import
```

`scripts/terrain_texture_binder.gd` 会在下次启动时自动检测并注入对应材质开关，无需改代码；
启动日志会打印一行 `[CloudValley] terrain detail textures: N/12 ...`（`N` 为 albedo + normal + roughness 中成功绑定的张数，4 层 × 3 类 = 12）。若文件存在但未导入，或 `.import` 指向的导入资源缺失/损坏，binder 只给 warning 并继续走程序化回退，不会崩溃。

## 3. 已放入的 4 张 Albedo：来源与处理

- 生成：元宝（腾讯混元）文生图，`mcp__doubao-painter__paint` 一次批量 4 组提示词各出 4 张候选（1536×1536，PNG，无水印），每组选中 1 张：
  - `grass_albedo.png` ← 草地第 1 张（`yuanbao-b1-...-1.png`）
  - `rock_albedo.png` ← 岩石第 3 张（`yuanbao-b2-...-3.png`，花岗岩质感的破碎岩面）
  - `sand_albedo.png` ← 沙第 1 张（`yuanbao-b3-...-1.png`，细沙夹小卵石）
  - `snow_albedo.png` ← 雪第 1 张（`yuanbao-b4-...-1.png`，风纹积雪）
- 无缝化：AI 原图并非四方连续（首尾行/列差异约为内部相邻像素的 2 倍）。处理方式为标准 cross-fade 裁剪法：裁掉 108 px（7%）混合带，把右侧/下侧条带与左侧/上侧条带线性交叉淡化，使首尾像素精确衔接；处理后再用 Lanczos 放大到 2048×2048。无缝化后「首尾差异 ÷ 内部相邻像素差异」= 草 0.97 / 岩 0.99 / 沙 0.94 / 雪 0.88（≈1 即接缝与普通相邻像素无异）。
- 颜色：**未做压暗或去饱和**（保持元宝原图的鲜亮色彩）；如需调整，改 `terrain_material.tres` 的 `*_albedo_tint`（默认 `(1,1,1)`）即可。雪贴图在 shader 中另按漂移噪声在冷蓝白 `(0.78,0.82,0.90)` 与暖白 `(0.94,0.95,0.97)` 间变化，避免雪面一整块死白。
- 规格：2048 × 2048、PNG（RGB8 无透明）、sRGB、四方连续、正交俯视、无文字水印；单张 6.1–8.8 MB，4 张合计约 31.6 MB。
- 平铺尺度（每张图覆盖多少米）：草 6 m / 岩 14 m / 沙 5 m / **雪 12 m**（`terrain_material.tres`，`build_world.gd` 可改；雪由 16 m 缩到 12 m 让近景雪面颗粒更明显）。

## 4. 导入设置（已随 `.import` 提交）

| 参数 | Albedo（当前采用） | Normal（以后） | Roughness（以后） |
| --- | --- | --- | --- |
| `compress/mode` | Lossless（0） | VRAM Compressed（2） | Lossless（0） |
| `compress/normal_map` | — | Enable（1）/ RGTC | — |
| `mipmaps/generate` | **true** | **true** | **true** |
| `detect_3d/compress_to` | 0（禁止编辑器自动改成 VRAM 压缩） | 0 | 0 |

- 注意：Godot 4.8 新建 `.import` 时默认 `mipmaps/generate=false`，必须先改 `.import` 再 `--import`（或先在导入面板勾 Mipmaps），否则 binder 会 warning。
- 2048² RGBA Lossless 单张约占 21 MB 显存（含 mipmap），4 张 Albedo 实测显存 290.4 → 403.9 MB（+113.5 MB）；改用 VRAM Compressed 后每张约 5–8 MB，但会有轻微压缩块瑕疵。
- 项目 `project.godot` 默认各向异性过滤级别为 4×（`anisotropic_filtering_level=3`），shader 中三个纹理过滤均声明为 `filter_linear_mipmap_anisotropic`。
- 如果 `.import` 里 `mipmaps/generate=false`，binder 会在启动日志里给 warning 提示重新导入。

## 5. 只放一部分贴图也可以

binder 按「每层 × 每类」单独开关，例如只放 `rock_albedo.png`：只有岩石层切换为贴图细节，
其余层继续程序化；法线/粗糙度完全不填时用 shader 内置默认值（扁法线、标量粗糙度）。
另外 shader 只在对应图层权重实际参与混合（`w > 0.004`）时才采样该层贴图，所以某个机位看不到雪时不会为雪层付出采样开销（A/B 数据见根目录 README 5.6）。
