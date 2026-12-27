extends SceneTree
## 自由摄像机交互测试（开发期使用）：
##   godot --path . --script tools/test_camera.gd
## 通过真实输入事件管线（Input.parse_input_event）验证鼠标视角、WASD/Space/Ctrl/Shift、
## Esc 释放鼠标、左键重新捕获，以及地面/水面防穿透。退出码 0 = 全部通过。

const KEYS_TO_RELEASE := [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SPACE, KEY_CTRL, KEY_SHIFT]

var _failures := 0
var _scene: Node
var _camera: FlyCamera
var _hud: CanvasLayer


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_scene = load("res://scenes/main.tscn").instantiate()
	root.add_child(_scene)
	await process_frame
	await process_frame
	_camera = _scene.get_node("FlyCamera") as FlyCamera
	_hud = _scene.get_node("HUD") as CanvasLayer

	# 环境准备：捕获鼠标、关闭垂直同步以便稳定计时。
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await process_frame
	await process_frame
	_check("初始鼠标捕获", Input.mouse_mode == Input.MOUSE_MODE_CAPTURED,
			"mouse_mode=%d" % Input.mouse_mode)

	# ---------- 1) 鼠标视角 ----------
	await _reset_pose()
	await _send_mouse_motion(Vector2(200.0, 80.0))
	var expected_yaw := -200.0 * _camera.mouse_sensitivity
	var expected_pitch := -80.0 * _camera.mouse_sensitivity
	var yaw_error: float = absf(angle_difference(_camera.rotation.y, expected_yaw))
	var pitch_error: float = absf(_camera.rotation.x - expected_pitch)
	_check("鼠标控制视角", yaw_error < 0.002 and pitch_error < 0.002 and _camera.rotation.z == 0.0,
			"yaw=%.4f (期望 %.4f) pitch=%.4f (期望 %.4f) roll=%.4f" % [
				_camera.rotation.y, expected_yaw, _camera.rotation.x, expected_pitch, _camera.rotation.z])

	# ---------- 2) WASD 水平移动 ----------
	await _reset_pose()
	var start := _camera.position
	await _hold([KEY_W], 0.8)
	var delta_w := _camera.position - start
	_check("W 向前（-Z，水平）", delta_w.z < -20.0 and absf(delta_w.x) < 0.5 and absf(delta_w.y) < 0.5,
			"位移=(%.2f, %.2f, %.2f)" % [delta_w.x, delta_w.y, delta_w.z])

	await _reset_pose()
	start = _camera.position
	await _hold([KEY_S], 0.6)
	var delta_s := _camera.position - start
	_check("S 向后（+Z，水平）", delta_s.z > 12.0 and absf(delta_s.x) < 0.5 and absf(delta_s.y) < 0.5,
			"位移=(%.2f, %.2f, %.2f)" % [delta_s.x, delta_s.y, delta_s.z])

	await _reset_pose()
	start = _camera.position
	await _hold([KEY_D], 0.6)
	var delta_d := _camera.position - start
	_check("D 向右（+X）", delta_d.x > 12.0 and absf(delta_d.z) < 0.5 and absf(delta_d.y) < 0.5,
			"位移=(%.2f, %.2f, %.2f)" % [delta_d.x, delta_d.y, delta_d.z])

	await _reset_pose()
	start = _camera.position
	await _hold([KEY_A], 0.6)
	var delta_a := _camera.position - start
	_check("A 向左（-X）", delta_a.x < -12.0 and absf(delta_a.z) < 0.5 and absf(delta_a.y) < 0.5,
			"位移=(%.2f, %.2f, %.2f)" % [delta_a.x, delta_a.y, delta_a.z])

	# 水平移动不受俯仰影响：抬头约 60° 后按 W，仍应只沿水平方向前进。
	await _reset_pose()
	await _send_mouse_motion(Vector2(0.0, -500.0))
	start = _camera.position
	var pitch_now := _camera.rotation.x
	await _hold([KEY_W], 0.6)
	var delta_pitch := _camera.position - start
	_check("俯仰时 W 仍保持水平", absf(pitch_now) > 0.5 and absf(delta_pitch.y) < 0.1 and delta_pitch.z < -10.0,
			"pitch=%.1f° 位移=(%.2f, %.2f, %.2f)" % [rad_to_deg(pitch_now), delta_pitch.x, delta_pitch.y, delta_pitch.z])

	# ---------- 3) Space / Ctrl 升降 ----------
	await _reset_pose()
	start = _camera.position
	await _hold([KEY_SPACE], 0.6)
	var delta_space := _camera.position - start
	_check("Space 上升", delta_space.y > 10.0 and Vector2(delta_space.x, delta_space.z).length() < 0.1,
			"位移=(%.2f, %.2f, %.2f)" % [delta_space.x, delta_space.y, delta_space.z])

	await _reset_pose()
	start = _camera.position
	await _hold([KEY_CTRL], 0.6)
	var delta_ctrl := _camera.position - start
	_check("Ctrl 下降", delta_ctrl.y < -10.0 and Vector2(delta_ctrl.x, delta_ctrl.z).length() < 0.1,
			"位移=(%.2f, %.2f, %.2f)" % [delta_ctrl.x, delta_ctrl.y, delta_ctrl.z])

	# ---------- 4) Shift 加速 ----------
	await _reset_pose()
	start = _camera.position
	await _hold([KEY_W], 0.9)
	var normal_distance := (_camera.position - start).length()

	await _reset_pose()
	start = _camera.position
	await _hold([KEY_SHIFT, KEY_W], 0.9)
	var sprint_distance := (_camera.position - start).length()
	var ratio := sprint_distance / maxf(normal_distance, 0.001)
	_check("Shift 加速约 3.2 倍", ratio > 2.8 and ratio < 3.5,
			"普通 %.1f m / 加速 %.1f m = %.2f 倍" % [normal_distance, sprint_distance, ratio])

	# ---------- 5) Esc 释放鼠标 + 左键重新捕获 ----------
	await _reset_pose()
	_send_key(KEY_ESCAPE, true)
	_send_key(KEY_ESCAPE, false)
	await process_frame
	await process_frame
	await process_frame
	var released_ok := Input.mouse_mode == Input.MOUSE_MODE_VISIBLE
	var overlay: Control = _hud.get("_release_overlay") as Control
	var overlay_visible := overlay != null and overlay.visible
	_check("Esc 释放鼠标并显示提示", released_ok and overlay_visible,
			"mouse_mode=%d overlay_visible=%s" % [Input.mouse_mode, str(overlay_visible)])

	# 释放鼠标时按 W 不应移动。
	await _reset_pose()
	start = _camera.position
	await _hold([KEY_W], 0.4)
	var delta_released := _camera.position - start
	_check("释放鼠标后停止移动", delta_released.length() < 0.05,
			"位移长度=%.3f" % delta_released.length())

	await _send_left_click()
	await process_frame
	await process_frame
	await process_frame
	_check("左键点击重新捕获鼠标", Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and overlay != null and not overlay.visible,
			"mouse_mode=%d overlay_visible=%s" % [Input.mouse_mode, str(overlay.visible if overlay != null else true)])

	# ---------- 6) 地面/水面防穿透 ----------
	# 湖心正上方：地形在 -28m 以下，摄像机最低应停在湖面 + floor_clearance(1.8m)。
	_camera.set_pose(Vector3(-12.0, 80.0, 30.0), Vector3(-12.0, 0.0, 31.0))
	await process_frame
	await _hold([KEY_SHIFT, KEY_CTRL], 1.2)
	var expected_floor := 1.8
	_check("Ctrl 不会穿透湖面", absf(_camera.position.y - expected_floor) < 0.05,
			"y=%.3f（期望 %.1f）" % [_camera.position.y, expected_floor])

	# 山坡上方：最低高度应为 sample_height + 1.8。
	var land_x := 420.0
	var land_z := 420.0
	var terrain: TerrainGenerator = (_scene.get("_terrain") as TerrainGenerator)
	var land_ground := maxf(terrain.sample_height(land_x, land_z), 0.0)
	_camera.set_pose(Vector3(land_x, land_ground + 40.0, land_z), Vector3(land_x, land_ground, land_z + 1.0))
	await process_frame
	await _hold([KEY_SHIFT, KEY_CTRL], 1.0)
	var expected_land_floor := land_ground + 1.8
	_check("Ctrl 不会穿透地面", absf(_camera.position.y - expected_land_floor) < 0.08,
			"y=%.3f（地面 %.2f + 1.8 = %.2f）" % [_camera.position.y, land_ground, expected_land_floor])

	# ---------- 收尾 ----------
	_release_all_keys()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	print("[camera-test] summary: %s (%d failures)" % ["ALL PASS" if _failures == 0 else "FAILED", _failures])
	quit(0 if _failures == 0 else 1)


func _check(test_name: String, passed: bool, detail: String) -> void:
	if passed:
		print("[PASS] %s | %s" % [test_name, detail])
	else:
		_failures += 1
		print("[FAIL] %s | %s" % [test_name, detail])


func _reset_pose(height := 300.0) -> void:
	await process_frame
	_camera.set_pose(Vector3(0.0, height, 600.0), Vector3(0.0, height, 0.0))
	await process_frame
	await process_frame


func _send_key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)


func _release_all_keys() -> void:
	for code in KEYS_TO_RELEASE:
		_send_key(code, false)


func _hold(keys: Array, seconds: float) -> void:
	for code in keys:
		_send_key(code, true)
	await create_timer(seconds).timeout
	for code in keys:
		_send_key(code, false)
	await process_frame
	await process_frame


func _send_mouse_motion(relative: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.relative = relative
	event.position = Vector2(640.0, 360.0)
	Input.parse_input_event(event)
	await process_frame
	await process_frame


func _send_left_click() -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = Vector2(640.0, 360.0)
	Input.parse_input_event(event)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = Vector2(640.0, 360.0)
	Input.parse_input_event(release)
	await process_frame
