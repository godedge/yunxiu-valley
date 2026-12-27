extends SceneTree
## 性能探针（开发期使用）：
##   godot --path . --script tools/perf_probe.gd
## 在 1920x1080 窗口、关闭垂直同步的条件下测量主场景的实际帧率与渲染统计。

const MEASURE_SECONDS := 3.0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	Engine.max_fps = 0
	await process_frame

	var scene: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(scene)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# 等噪声贴图生成、阴影级联与着色器预热完成。
	await create_timer(2.0).timeout
	await process_frame

	print("[perf] adapter=%s | api=%s | window=%s | viewport=%s" % [
		RenderingServer.get_video_adapter_name(),
		RenderingServer.get_current_rendering_method(),
		str(DisplayServer.window_get_size()),
		str(root.size)])

	var camera := scene.get_node("FlyCamera") as FlyCamera
	await _measure("初始机位（湖面 + 北侧群山）")
	camera.set_pose(Vector3(180.0, 520.0, 880.0), Vector3(0.0, 40.0, -120.0))
	await create_timer(0.5).timeout
	await _measure("高空俯视（全图 + 全部森林）")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	quit(0)


func _measure(label: String) -> void:
	var frame_ms: Array[float] = []
	var start_usec := Time.get_ticks_usec()
	var prev_usec := start_usec
	var duration_usec := int(MEASURE_SECONDS * 1_000_000.0)
	while Time.get_ticks_usec() - start_usec < duration_usec:
		await process_frame
		var now_usec := Time.get_ticks_usec()
		frame_ms.append(float(now_usec - prev_usec) / 1000.0)
		prev_usec = now_usec
	var total_seconds := float(Time.get_ticks_usec() - start_usec) / 1_000_000.0
	frame_ms.sort()
	var count := frame_ms.size()
	var sum_ms := 0.0
	for value in frame_ms:
		sum_ms += value
	var avg_ms := sum_ms / maxf(float(count), 1.0)
	var p95 := frame_ms[clampi(int(float(count) * 0.95), 0, count - 1)]
	var p99 := frame_ms[clampi(int(float(count) * 0.99), 0, count - 1)]
	var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var primitives := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	var video_mem := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / 1048576.0
	print("[perf] %s | frames=%d in %.2fs | avg=%.2f ms (%.1f fps) | p95=%.2f ms | p99=%.2f ms | draw calls=%d | primitives=%d | video mem=%.1f MB" % [
		label, count, total_seconds, avg_ms, float(count) / total_seconds, p95, p99, draws, primitives, video_mem])
