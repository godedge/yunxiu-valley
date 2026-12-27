extends RefCounted
## Issue #3 第一阶段共享度量工具（只读、无副作用，供 diagnose_current.gd / run_lab.gd 调用）。
##
## 内容：
## - heights_from_sampler()：按正式地形的 385×385 网格约定采样任意 sample_height 实现；
## - slope_stats()：坡度（tan 坡度 = |∇h|）分位数与超阈值比例；
## - d8_flow() / flow_summary()：D8 汇流累积 + 终点分类（湖 / 图边 / 洼地），用于量化
##   “山谷是否连续、是否汇向湖盆”；
## - azimuth_profile()：以湖心为中心的方位/径向剖面统计，用于量化“环形山墙 vs 骨架山系”
##   （各扇区最高点高度分布、山脊半径抖动、山脚起始半径离散度、环带覆盖率）。

const HALF := 1400.0


## 以正式地图范围 [-1400, 1400] 均匀采样 resolution×resolution 高度场。
static func heights_from_sampler(sampler: Object, resolution: int) -> PackedFloat32Array:
	var n := maxi(resolution, 2)
	var step := (HALF * 2.0) / float(n - 1)
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	for j in n:
		var z := -HALF + float(j) * step
		var row := j * n
		for i in n:
			heights[row + i] = sampler.sample_height(-HALF + float(i) * step, z)
	return heights


static func percentile(sorted: PackedFloat32Array, q: float) -> float:
	if sorted.is_empty():
		return 0.0
	var pos := clampf(q, 0.0, 1.0) * float(sorted.size() - 1)
	var lo := int(floor(pos))
	var hi := mini(lo + 1, sorted.size() - 1)
	var f := pos - float(lo)
	return lerpf(sorted[lo], sorted[hi], f)


## 坡度统计。只统计 h >= min_height 的陆地内部格点（不含最外一圈边界格）。
## 返回值中的坡度是 tan(坡度)：1.0 = 45°，1.73 ≈ 60°。
static func slope_stats(heights: PackedFloat32Array, n: int, step: float, min_height := 0.0) -> Dictionary:
	var slopes := PackedFloat32Array()
	slopes.resize(n * n)
	slopes.fill(-1.0)
	var count := 0
	for j in range(1, n - 1):
		for i in range(1, n - 1):
			var idx := j * n + i
			if heights[idx] < min_height:
				slopes[idx] = -1.0
				continue
			var dx := (heights[idx + 1] - heights[idx - 1]) / (2.0 * step)
			var dz := (heights[idx + n] - heights[idx - n]) / (2.0 * step)
			slopes[idx] = sqrt(dx * dx + dz * dz)
			count += 1
	var vals := PackedFloat32Array()
	vals.resize(count)
	var k := 0
	var sum := 0.0
	for idx in slopes.size():
		if slopes[idx] >= 0.0:
			vals[k] = slopes[idx]
			sum += slopes[idx]
			k += 1
	vals.sort()
	var out := {
		"count": count,
		"mean": (sum / float(count)) if count > 0 else 0.0,
		"p50": percentile(vals, 0.50),
		"p90": percentile(vals, 0.90),
		"p95": percentile(vals, 0.95),
		"p99": percentile(vals, 0.99),
		"p999": percentile(vals, 0.999),
		"max": vals[vals.size() - 1] if count > 0 else 0.0,
	}
	for th in [0.6, 0.8, 1.0, 1.2, 1.5, 2.0]:
		var c := 0
		for v in vals:
			if v >= th:
				c += 1
		out["gt_%.1f" % th] = float(c) / float(maxi(count, 1))
	return out


# 终点分类编码
const TERM_LAKE := 1
const TERM_BORDER := 2
const TERM_PIT := 3


## 汇流方向场：每个陆地格点沿最陡下降方向流向“更低”的邻域格点。
## 默认 lookahead = 2：在 5×5 邻域（24 个方向，步长 1 格 / √2 格 / 2 格）里找最陡下降方向。
## 为什么不是纯 8 邻域：D8 只能走 45° 的倍数，沿 20°–30° 斜向延伸的窄谷底在 D8 下会出现
## “假洼地”（谷底每格都比它的 8 邻域高或相等，但沿谷轴 2 格外更低）——这是栅格方位误差，
## 不是地形真的封闭。5×5 前瞻让斜向谷底能继续向下游流动（单步最长 2 格 ≈ 14.6 m）。
## lookahead = 1 时退化为纯 D8（用于对照：plain D8 pit 数）。
## 湖面格点（h < lake_level）视为出流终点；地图最外一圈视为边界出口；5×5 内无更低格 → 真洼地。
## 用计数排序按高度升序排列格点（0.05 m 桶），比 sort_custom 快一个量级且完全确定。
static func d8_flow(heights: PackedFloat32Array, n: int, step: float, lake_level: float, lookahead := 2) -> Dictionary:
	var total := n * n
	var cell_area := step * step
	var receiver := PackedInt32Array()
	receiver.resize(total)
	receiver.fill(-1)
	var acc := PackedFloat32Array()
	acc.resize(total)
	acc.fill(cell_area)

	# 邻域偏移表（1 格环 + 可选 2 格环），按斜率 = 落差 / 水平距离比较
	var ring1_di := [1, -1, 0, 0, 1, 1, -1, -1]
	var ring1_dj := [0, 0, 1, -1, 1, -1, 1, -1]
	var ring1_inv := [1.0, 1.0, 1.0, 1.0, 0.70710678, 0.70710678, 0.70710678, 0.70710678]
	var ring2_di: Array = []
	var ring2_dj: Array = []
	var ring2_inv: Array = []
	if lookahead >= 2:
		for dj in range(-2, 3):
			for di in range(-2, 3):
				if absi(di) <= 1 and absi(dj) <= 1:
					continue
				ring2_di.append(di)
				ring2_dj.append(dj)
				ring2_inv.append(1.0 / sqrt(float(di * di + dj * dj)))
	var plain_d8_pits := 0

	var h_min := INF
	var h_max := -INF
	for h in heights:
		h_min = minf(h_min, h)
		h_max = maxf(h_max, h)

	# 编号：-5 湖面，-4 边界，-1 洼地，>=0 下游格点下标
	for j in n:
		for i in n:
			var idx := j * n + i
			var h := heights[idx]
			if h < lake_level:
				receiver[idx] = -5
				continue
			var edge := 1 if lookahead <= 1 else 2
			if i < edge or j < edge or i >= n - edge or j >= n - edge:
				receiver[idx] = -4
				continue
			var best_slope := 0.0
			var best_rec := -1
			for k in 8:
				var drop := h - heights[idx + int(ring1_di[k]) + int(ring1_dj[k]) * n]
				if drop <= 0.0:
					continue
				var sl := drop * float(ring1_inv[k])
				if sl > best_slope:
					best_slope = sl
					best_rec = idx + int(ring1_di[k]) + int(ring1_dj[k]) * n
			if best_rec == -1:
				plain_d8_pits += 1
				for k in ring2_di.size():
					var nb2 := idx + int(ring2_di[k]) + int(ring2_dj[k]) * n
					var drop2 := h - heights[nb2]
					if drop2 <= 0.0:
						continue
					var sl2 := drop2 * float(ring2_inv[k])
					if sl2 > best_slope:
						best_slope = sl2
						best_rec = nb2
			receiver[idx] = best_rec

	# 计数排序（按高度升序）
	var scale := 20.0   # 0.05 m 一个桶
	var n_buckets := int(ceil((h_max - h_min) * scale)) + 1
	var bucket_count := PackedInt32Array()
	bucket_count.resize(n_buckets)
	for idx in total:
		bucket_count[int((heights[idx] - h_min) * scale)] += 1
	var bucket_start := PackedInt32Array()
	bucket_start.resize(n_buckets + 1)
	var running := 0
	for b in n_buckets:
		bucket_start[b] = running
		running += bucket_count[b]
	bucket_start[n_buckets] = running
	var cursor := bucket_start.duplicate()
	var order := PackedInt32Array()
	order.resize(total)
	for idx in total:
		var b := int((heights[idx] - h_min) * scale)
		order[cursor[b]] = idx
		cursor[b] += 1

	# 终点分类：升序（下游优先）
	var term := PackedInt32Array()
	term.resize(total)
	term.fill(0)
	for oi in total:
		var idx := order[oi]
		var r := receiver[idx]
		if r == -5:
			term[idx] = TERM_LAKE
		elif r == -4:
			term[idx] = TERM_BORDER
		elif r == -1:
			term[idx] = TERM_PIT
		elif r >= 0:
			term[idx] = term[r]
		# 若因桶内并列导致下游尚未分类（term[r] == 0），沿流路回溯到已知终点
		if term[idx] == 0 and r >= 0:
			var cur := r
			var guard := 0
			while term[cur] == 0 and receiver[cur] >= 0 and guard < 100000:
				cur = receiver[cur]
				guard += 1
			term[idx] = term[cur] if term[cur] != 0 else TERM_PIT

	# 汇流累积：降序（上游先累加给下游）
	for oi in range(total - 1, -1, -1):
		var idx := order[oi]
		var r := receiver[idx]
		if r >= 0:
			acc[r] += acc[idx]

	return {
		"receiver": receiver,
		"acc": acc,
		"term": term,
		"order": order,
		"cell_area": cell_area,
		"heights": heights,
		"n": n,
		"lookahead": lookahead,
		"plain_d8_pits": plain_d8_pits,
	}


## 汇流结果摘要。thresholds 为汇水面积阈值（m²）。
static func flow_summary(flow: Dictionary, lake_level: float, thresholds: Array) -> Dictionary:
	var n: int = flow["n"]
	var heights: PackedFloat32Array = flow["heights"]
	var acc: PackedFloat32Array = flow["acc"]
	var term: PackedInt32Array = flow["term"]
	var receiver: PackedInt32Array = flow["receiver"]
	var total := n * n
	var land := 0
	var lake_terms := 0
	var border_terms := 0
	var pit_terms := 0
	var pits := 0
	var pit_land := 0
	for idx in total:
		var r := receiver[idx]
		if r == -1:
			pits += 1
		if heights[idx] < lake_level:
			continue
		land += 1
		match term[idx]:
			TERM_LAKE:
				lake_terms += 1
			TERM_BORDER:
				border_terms += 1
			TERM_PIT:
				pit_terms += 1
	var out := {
		"lookahead": flow.get("lookahead", 2),
		"plain_d8_pits": flow.get("plain_d8_pits", 0),
		"land_cells": land,
		"drain_to_lake_frac": float(lake_terms) / float(maxi(land, 1)),
		"drain_to_border_frac": float(border_terms) / float(maxi(land, 1)),
		"drain_to_pit_frac": float(pit_terms) / float(maxi(land, 1)),
		"pit_cells": pits,
		"pit_cell_frac_of_land": float(pits) / float(maxi(land, 1)),
	}
	for th in thresholds:
		var thr := float(th)
		var stream_cells := 0
		var stream_lake := 0
		var stream_border := 0
		var stream_pit := 0
		var major_pits := 0
		for idx in total:
			if heights[idx] < lake_level:
				continue
			if acc[idx] >= thr:
				stream_cells += 1
				match term[idx]:
					TERM_LAKE:
						stream_lake += 1
					TERM_BORDER:
						stream_border += 1
					TERM_PIT:
						stream_pit += 1
			if receiver[idx] == -1 and acc[idx] >= thr:
				major_pits += 1
		var key := "acc_%d" % int(thr)
		out[key] = {
			"stream_cells": stream_cells,
			"to_lake_frac": float(stream_lake) / float(maxi(stream_cells, 1)),
			"to_border_frac": float(stream_border) / float(maxi(stream_cells, 1)),
			"to_pit_frac": float(stream_pit) / float(maxi(stream_cells, 1)),
			"major_pits": major_pits,
		}
	return out


## 沿折线的汇流/高度采样：按弧长每 spacing 米取一点。
## 返回 [{x, z, h, acc, term}, ...]（term：1 湖 / 2 图边 / 3 洼地）。
static func sample_polyline(points: Array, spacing: float, sampler: Object, flow: Dictionary = {}) -> Array:
	var out: Array = []
	var n: int = int(flow.get("n", 0))
	var acc: PackedFloat32Array = flow.get("acc", PackedFloat32Array())
	var term: PackedInt32Array = flow.get("term", PackedInt32Array())
	var step := 0.0
	if n > 0:
		step = (HALF * 2.0) / float(n - 1)
	for i in points.size() - 1:
		var a := Vector2(float(points[i][0]), float(points[i][1]))
		var b := Vector2(float(points[i + 1][0]), float(points[i + 1][1]))
		var seg_len := a.distance_to(b)
		var count := maxi(int(ceil(seg_len / spacing)), 1)
		var include_end := (i == points.size() - 2)
		for s in (count + 1 if include_end else count):
			var t := float(s) / float(count)
			var p := a.lerp(b, t)
			var item := {"x": p.x, "z": p.y, "h": float(sampler.sample_height(p.x, p.y)), "acc": 0.0, "term": 0}
			if n > 0:
				var gi := clampi(int(round((p.x + HALF) / step)), 0, n - 1)
				var gj := clampi(int(round((p.y + HALF) / step)), 0, n - 1)
				# 取 3×3 邻域内最大汇水面积与“最优”终点（避开刚好压在洼地格点上的抖动）
				var best_acc := -1.0
				var best_term := 0
				for dj in [-1, 0, 1]:
					for di in [-1, 0, 1]:
						var ii := clampi(gi + int(di), 0, n - 1)
						var jj := clampi(gj + int(dj), 0, n - 1)
						var k := jj * n + ii
						if acc[k] > best_acc:
							best_acc = acc[k]
							best_term = term[k]
				item["acc"] = best_acc
				item["term"] = best_term
			out.append(item)
	return out


## 方位/径向剖面：以原点（湖心）为中心，每 sector_deg 度一条射线，半径 300..1400 m。
## mountain_fn(x, z) -> 仅山体高度；total_fn(x, z) -> 总高度。
## 返回逐扇区数组与摘要（见 daysummary 字段注释）。
static func azimuth_profile(mountain_fn: Callable, total_fn: Callable, sector_deg := 2.0, r_min := 300.0, r_max := 1400.0, r_step := 10.0) -> Dictionary:
	var sectors := int(round(360.0 / sector_deg))
	var sector_max := PackedFloat32Array()
	sector_max.resize(sectors)
	var crest_r := PackedFloat32Array()
	crest_r.resize(sectors)
	var foot_r := PackedFloat32Array()
	foot_r.resize(sectors)
	var radii: Array = []
	var r := r_min
	while r <= r_max + 0.001:
		radii.append(r)
		r += r_step
	# 每个半径上：总高度 >= 100 m 的扇区比例
	var cover100 := PackedFloat32Array()
	cover100.resize(radii.size())
	var cover150 := PackedFloat32Array()
	cover150.resize(radii.size())
	for si in sectors:
		var theta := deg_to_rad(float(si) * sector_deg)
		var dx := cos(theta)
		var dz := sin(theta)
		var best_h := -INF
		var best_r := 0.0
		var foot := -1.0
		for ri in radii.size():
			var rr: float = radii[ri]
			var x := dx * rr
			var z := dz * rr
			var th: float = total_fn.call(x, z)
			if th > best_h:
				best_h = th
				best_r = rr
			if th >= 100.0:
				cover100[ri] += 1.0
			if th >= 150.0:
				cover150[ri] += 1.0
			var mh: float = mountain_fn.call(x, z)
			if foot < 0.0 and mh >= 5.0:
				foot = rr
		sector_max[si] = best_h
		crest_r[si] = best_r
		foot_r[si] = foot

	var cov100 := PackedFloat32Array()
	cov100.resize(radii.size())
	var cov150 := PackedFloat32Array()
	cov150.resize(radii.size())
	for ri in radii.size():
		cov100[ri] = cover100[ri] / float(sectors)
		cov150[ri] = cover150[ri] / float(sectors)

	# 摘要
	var sm_sorted := sector_max.duplicate()
	sm_sorted.sort()
	var mean_max := 0.0
	for v in sector_max:
		mean_max += v
	mean_max /= float(sectors)
	var var_max := 0.0
	for v in sector_max:
		var_max += (v - mean_max) * (v - mean_max)
	var std_max := sqrt(var_max / float(sectors))
	var c150 := 0
	var c250 := 0
	var c350 := 0
	for v in sector_max:
		if v >= 150.0:
			c150 += 1
		if v >= 250.0:
			c250 += 1
		if v >= 350.0:
			c350 += 1
	# 山脊半径连续性：相邻扇区最高点半径差（越小越连续；噪声山脊会来回跳）
	var jitter_sum := 0.0
	for si in sectors:
		var nxt := (si + 1) % sectors
		jitter_sum += absf(crest_r[nxt] - crest_r[si])
	var jitter := jitter_sum / float(sectors)
	# 山脚起始半径
	var foot_count := 0
	var foot_sum := 0.0
	for v in foot_r:
		if v > 0.0:
			foot_count += 1
			foot_sum += v
	var foot_mean := foot_sum / float(maxi(foot_count, 1))
	var foot_var := 0.0
	for v in foot_r:
		if v > 0.0:
			foot_var += (v - foot_mean) * (v - foot_mean)
	var foot_std := sqrt(foot_var / float(maxi(foot_count, 1)))
	var annulus := {}
	for ri in radii.size():
		var rr3: float = radii[ri]
		if int(rr3) % 100 == 0:
			annulus["r%d" % int(rr3)] = {"cover100": cov100[ri], "cover150": cov150[ri]}
	return {
		"sector_deg": sector_deg,
		"sector_max": sector_max,
		"crest_r": crest_r,
		"foot_r": foot_r,
		"radii": radii,
		"cover100": cov100,
		"cover150": cov150,
		"summary": {
			"sector_max_min": sm_sorted[0],
			"sector_max_median": percentile(sm_sorted, 0.5),
			"sector_max_max": sm_sorted[sm_sorted.size() - 1],
			"sector_max_mean": mean_max,
			"sector_max_std": std_max,
			"closure_ge_150": float(c150) / float(sectors),
			"closure_ge_250": float(c250) / float(sectors),
			"closure_ge_350": float(c350) / float(sectors),
			"crest_radius_mean": _mean(crest_r),
			"crest_radius_std": _std(crest_r),
			"crest_radius_jitter_per_sector": jitter,
			"foot_radius_mean": foot_mean,
			"foot_radius_std": foot_std,
			"foot_radius_none_sectors": sectors - foot_count,
			"foot_radius_none_frac": float(sectors - foot_count) / float(sectors),
		},
		"annulus": annulus,
	}


## 沿汇流方向场追踪谷线（thalweg）：从 (x0, z0) 所在格点出发，逐格沿 receiver 流向
## 下游，直到进入湖面（-5）、到达图边（-4）或无更低邻格的洼地（-1）。
## 与 d8_flow() 使用同一方向场，因此谷线终点与“汇流终点分类”完全一致。
## 返回 { pts: PackedVector2Array（格点中心世界坐标，含起点与终点）, stop: "lake"|"border"|"pit",
##        h_start, h_end, cells }。
static func trace_flow_path(flow: Dictionary, x0: float, z0: float) -> Dictionary:
	var n: int = flow["n"]
	var heights: PackedFloat32Array = flow["heights"]
	var receiver: PackedInt32Array = flow["receiver"]
	var step := (HALF * 2.0) / float(n - 1)
	var gi := clampi(int(round((x0 + HALF) / step)), 0, n - 1)
	var gj := clampi(int(round((z0 + HALF) / step)), 0, n - 1)
	var idx := gj * n + gi
	var pts := PackedVector2Array()
	var h_start := heights[idx]
	var stop := "max_steps"
	var guard := 0
	var max_guard := n * n
	while guard < max_guard:
		guard += 1
		var ci := idx % n
		var cj := idx / n
		pts.append(Vector2(-HALF + float(ci) * step, -HALF + float(cj) * step))
		var r := receiver[idx]
		if r == -5:
			stop = "lake"
			break
		if r == -4:
			stop = "border"
			break
		if r == -1:
			stop = "pit"
			break
		if r < 0 or r == idx:
			stop = "pit"
			break
		idx = r
	var last := pts[pts.size() - 1]
	var last_i := clampi(int(round((last.x + HALF) / step)), 0, n - 1)
	var last_j := clampi(int(round((last.y + HALF) / step)), 0, n - 1)
	return {
		"pts": pts, "stop": stop, "cells": pts.size(),
		"h_start": h_start, "h_end": heights[last_j * n + last_i],
		"end_x": last.x, "end_z": last.y,
	}


## 折线平滑（用于标注/展示）：对中间点做 5 点滑动平均，保留首尾。
static func smooth_polyline(pts: PackedVector2Array, window := 2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var count := pts.size()
	if count <= 2 or window <= 0:
		return pts
	out.append(pts[0])
	for k in range(1, count - 1):
		var lo := maxi(k - window, 0)
		var hi := mini(k + window, count - 1)
		var sum := Vector2.ZERO
		for q in range(lo, hi + 1):
			sum += pts[q]
		out.append(sum / float(hi - lo + 1))
	out.append(pts[count - 1])
	return out


static func _mean(values: PackedFloat32Array) -> float:
	var s := 0.0
	for v in values:
		s += v
	return s / float(maxi(values.size(), 1))


static func _std(values: PackedFloat32Array) -> float:
	var m := _mean(values)
	var s := 0.0
	for v in values:
		s += (v - m) * (v - m)
	return sqrt(s / float(maxi(values.size(), 1)))


## 摘要里的关键数字格式化为可打印的表格行（诊断与实验报告共用）。
static func format_azimuth_table(label: String, prof: Dictionary) -> String:
	var s: Dictionary = prof["summary"]
	var lines: Array = []
	lines.append("%s: sector_max(min/median/max/mean/std) = %.1f / %.1f / %.1f / %.1f / %.1f m" % [
		label, s["sector_max_min"], s["sector_max_median"], s["sector_max_max"], s["sector_max_mean"], s["sector_max_std"]])
	lines.append("  closure(>=150/250/350m) = %.0f%% / %.0f%% / %.0f%%   crest_r mean=%.0f std=%.0f jitter=%.1f m" % [
		s["closure_ge_150"] * 100.0, s["closure_ge_250"] * 100.0, s["closure_ge_350"] * 100.0,
		s["crest_radius_mean"], s["crest_radius_std"], s["crest_radius_jitter_per_sector"]])
	lines.append("  foot_r mean=%.0f std=%.0f none=%.0f%%" % [
		s["foot_radius_mean"], s["foot_radius_std"], s["foot_radius_none_frac"] * 100.0])
	var ann: Dictionary = prof["annulus"]
	for key in ["r500", "r700", "r900", "r1100", "r1300"]:
		if ann.has(key):
			lines.append("  annulus %s: cover>=100m %.0f%% | cover>=150m %.0f%%" % [
				key, ann[key]["cover100"] * 100.0, ann[key]["cover150"] * 100.0])
	return "\n".join(lines)
