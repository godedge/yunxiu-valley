extends TerrainGenerator
## Issue #3 第一阶段：把 MountainSkeleton 原型接到现有 TerrainGenerator 接口上的兼容包装。
##
## 只用于 experiments/mountain_lab/ 的离线实验与预览；scripts/ 下的正式地形生成器保持原样，
## 本分支不会修改正式地形。继承 TerrainGenerator 使现有调用方（ForestBuilder.build(terrain)、
## main.gd 的 sample_height / build_mesh 约定）无需任何改动即可接入。
##
## 说明：湖岸、湖盆、谷底近岸部分仍走父类 TerrainGenerator 的 _lake_signed_distance /
## _rolling / _medium / _small / BASIN_DEPTH；只有山体与山前缓坡由骨架原型接管。

const MountainSkeleton := preload("res://experiments/mountain_lab/mountain_skeleton.gd")

var _skeleton: RefCounted = null


## 延迟创建骨架（父类 _init 由继承链正常执行，这里不重写 _init 以免和父类构造函数冲突）。
func skeleton() -> RefCounted:
	if _skeleton == null:
		_skeleton = MountainSkeleton.new(self)
	return _skeleton


## 与 TerrainGenerator.sample_height(x, z) 同签名，高度全部来自骨架原型。
func sample_height(x: float, z: float) -> float:
	return skeleton().sample_height(x, z)


## 一次采样整张网格并返回与 TerrainGenerator.build_mesh 对齐的统计字段。
func sample_grid(resolution: int) -> Dictionary:
	return skeleton().sample_grid(resolution)
