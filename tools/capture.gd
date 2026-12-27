extends SceneTree
## 离线截图工具（开发期使用，不参与游戏运行）：
##   godot --path . --script tools/capture.gd -- --out=res://docs/preview.jpg [--pose=initial]
## 使用独立 SubViewport 以固定 1920x1080 渲染主场景，不受桌面窗口尺寸影响。
## 支持 --pose=initial|high|lake|shore|sun|ridge|peak，输出格式由扩展名决定（.png / .jpg）。

var _out_path := "res://.captures/initial.png"
var _pose := "initial"


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out_path = arg.trim_prefix("--out=")
		elif arg.begins_with("--pose="):
			_pose = arg.trim_prefix("--pose=")
	call_deferred("_run")


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out_path.get_base_dir()))

	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	viewport.use_debanding = true
	root.add_child(viewport)

	var scene: Node = load("res://scenes/main.tscn").instantiate()
	viewport.add_child(scene)
	# 截图时不捕获系统鼠标（避免抢走用户光标）：只停掉 HUD 的遮罩显隐逻辑并隐藏“鼠标已释放”卡片。
	var hud := scene.get_node_or_null("HUD") as CanvasLayer
	if hud != null:
		hud.set_process(false)
		var overlay := hud.find_child("ReleaseOverlay", true, false) as Control
		if overlay != null:
			overlay.visible = false

	await process_frame
	await process_frame
	var camera: FlyCamera = scene.get_node("FlyCamera") as FlyCamera
	_apply_pose(camera)

	# 等待噪声贴图在线程中生成完毕并让着色器编译稳定。
	for i in 40:
		await process_frame
	await create_timer(0.6).timeout
	for i in 6:
		await process_frame

	var image := viewport.get_texture().get_image()
	var abs_path := ProjectSettings.globalize_path(_out_path)
	var err := OK
	if abs_path.to_lower().ends_with(".jpg") or abs_path.to_lower().ends_with(".jpeg"):
		err = image.save_jpg(abs_path, 0.92)
	else:
		err = image.save_png(abs_path)
	print("[capture] %s -> %s (%dx%d) err=%d" % [_pose, abs_path, image.get_width(), image.get_height(), err])
	quit(0 if err == OK else 1)


func _apply_pose(camera: FlyCamera) -> void:
	match _pose:
		"initial":
			pass  # 使用主场景默认机位（湖面 + 北侧群山 + 前景松林）
		"high":
			camera.set_pose(Vector3(180.0, 520.0, 880.0), Vector3(0.0, 40.0, -120.0))
		"lake":
			camera.set_pose(Vector3(120.0, 14.0, 250.0), Vector3(-40.0, 28.0, -180.0))
		"shore":
			camera.set_pose(Vector3(120.0, 8.0, 290.0), Vector3(-80.0, 16.0, -160.0))
		"sun":
			var sun_dir := Vector3(-0.64, 0.58, 0.50).normalized()
			camera.set_pose(Vector3(40.0, 160.0, 520.0), Vector3(40.0, 160.0, 520.0) + sun_dir * 100.0)
		"ridge":
			camera.set_pose(Vector3(-80.0, 250.0, 480.0), Vector3(-450.0, 180.0, -500.0))
		"peak":
			# 山峰近景：贴近 (-250, -950) 高 457.5 m 的陡峰东南侧，看岩壁、雪线与山脊。
			camera.set_pose(Vector3(-95.0, 470.0, -682.0), Vector3(-250.0, 402.0, -950.0))
		_:
			push_warning("Unknown pose: %s" % _pose)
