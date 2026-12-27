extends SceneTree
## 自由摄像机交互测试（开发期使用）：
##   godot --path . --script tools/test_camera.gd
## 通过真实输入事件管线（Input.parse_input_event）验证鼠标视角、W/S 沿视线方向（含俯仰）飞行、
## A/D 水平横移、Shift 加速、Esc 释放鼠标、左键重新捕获，以及俯冲时地面/水面防穿透。退出码 0 = 全部通过。

const KEYS_TO_RELEASE := [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SHIFT]
const FLOOR_CLEARANCE := 1.8

var _failures := 0
var _scene: Node
var _camera: FlyCamera
var _hud: CanvasLayer
var _terrain: TerrainGenerator


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_scene = load("res://scenes/main.tscn").instantiate()
	root.add_child(_scene)
	await process_frame
	await process_frame
	_camera = _scene.get_node("FlyCamera") as FlyCamera
	_hud = _scene.get_node("HUD") as CanvasLayer
	_terrain = _scene.get("_terrain") as TerrainGenerator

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

	# ---------- 2) 平视时的 W/S/A/D ----------
	await _reset_pose()
	var start := _camera.position
	await _hold([KEY_W], 0.8)
	var delta_w := _camera.position - start
	_check("W 向前（平视 -Z，水平）", delta_w.z < -20.0 and absf(delta_w.x) < 0.5 and absf(delta_w.y) < 0.5,
			"位移=(%.2f, %.2f, %.2f)" % [delta_w.x, delta_w.y, delta_w.z])

	await _reset_pose()
	start = _camera.position
	await _hold([KEY_S], 0.6)
	var delta_s := _camera.position - start
	_check("S 向后（平视 +Z，水平）", delta_s.z > 12.0 and absf(delta_s.x) < 0.5 and absf(delta_s.y) < 0.5,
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

	# ---------- 3) W 沿鼠标视角方向飞行（含俯仰） ----------
	# 抬头约 60° 后按 W：应沿当前视线向前上方爬升，位移方向与 -basis.z 一致。
	await _reset_pose()
	await _send_mouse_motion(Vector2(0.0, -500.0))
	start = _camera.position
	var pitch_up := _camera.rotation.x
	var forward_up := -_camera.global_transform.basis.z
	await _hold([KEY_W], 0.6)
	var delta_up := _camera.position - start
	var up_align := delta_up.normalized().dot(forward_up)
	_check("抬头按 W 沿视线爬升", pitch_up > 0.5 and delta_up.y > 10.0 and delta_up.z < -5.0 \
			and up_align > 0.999 and absf(delta_up.x) < 0.2,
			"pitch=%.1f° 位移=(%.2f, %.2f, %.2f) 方向点积=%.4f" % [
				rad_to_deg(pitch_up), delta_up.x, delta_up.y, delta_up.z, up_align])

	# 低头约 48° 后按 W：应沿视线向前下方俯冲（尚未触地，不被 clamp 干扰）。
	await _reset_pose()
	await _send_mouse_motion(Vector2(0.0, 400.0))
	start = _camera.position
	var pitch_down := _camera.rotation.x
	var forward_down := -_camera.global_transform.basis.z
	await _hold([KEY_W], 0.6)
	var delta_down := _camera.position - start
	var down_align := delta_down.normalized().dot(forward_down)
	_check("低头按 W 沿视线俯冲", pitch_down < -0.5 and delta_down.y < -10.0 and delta_down.z < -5.0 \
			and down_align > 0.999 and absf(delta_down.x) < 0.2,
			"pitch=%.1f° 位移=(%.2f, %.2f, %.2f) 方向点积=%.4f" % [
				rad_to_deg(pitch_down), delta_down.x, delta_down.y, delta_down.z, down_align])

	# 俯视状态下按 D：横移仍然只沿水平方向，不随俯仰下沉。
	await _reset_pose()
	await _send_mouse_motion(Vector2(0.0, 400.0))
	start = _camera.position
	await _hold([KEY_D], 0.6)
	var delta_strafe := _camera.position - start
	_check("俯视时 D 仍水平横移", delta_strafe.x > 12.0 and absf(delta_strafe.y) < 0.05 \
			and absf(delta_strafe.z) < 0.5,
			"pitch=%.1f° 位移=(%.2f, %.2f, %.2f)" % [
				rad_to_deg(_camera.rotation.x), delta_strafe.x, delta_strafe.y, delta_strafe.z])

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

	# ---------- 6) 低头 W 俯冲时地面/水面防穿透 ----------
	# 湖心正上方把镜头压低到正对下方略偏 +Z，按住 Shift+W 俯冲：
	# 应下降到湖面上方 1.8 m 停住，过程中任何一帧都不低于 max(地形, 湖面) + 1.8。
	_camera.set_pose(Vector3(-12.0, 80.0, 30.0), Vector3(-12.0, 0.0, 31.0))
	await process_frame
	await process_frame
	var lake := await _hold_sampling_floor([KEY_SHIFT, KEY_W], 1.2)
	_check("低头俯冲不会穿透湖面", lake["min"] > -0.05 and lake["end"] < 0.3 \
			and _camera.position.y > 1.75 and _camera.position.y < 2.0,
			"y=%.3f 触底余量=%.3f 最小余量=%.3f（期望停在湖面 + %.1f）" % [
				_camera.position.y, lake["end"], lake["min"], FLOOR_CLEARANCE])

	# 山坡上方：最低高度应为该处地形 + 1.8，不允许贴到地面以下。
	var land_x := 420.0
	var land_z := 420.0
	var land_ground := maxf(_terrain.sample_height(land_x, land_z), 0.0)
	_camera.set_pose(Vector3(land_x, land_ground + 40.0, land_z), Vector3(land_x, land_ground, land_z + 1.0))
	await process_frame
	await process_frame
	var land := await _hold_sampling_floor([KEY_SHIFT, KEY_W], 1.0)
	var land_floor := maxf(_terrain.sample_height(_camera.position.x, _camera.position.z), 0.0) + FLOOR_CLEARANCE
	_check("低头俯冲不会穿透地面", land["min"] > -0.05 and land["end"] < 0.5 \
			and _camera.position.y < land_ground + 10.0 and absf(_camera.position.y - land_floor) < 0.6,
			"y=%.3f 当前地面下限=%.3f 触底余量=%.3f 最小余量=%.3f" % [
				_camera.position.y, land_floor, land["end"], land["min"]])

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


## 按住 keys 持续 seconds，逐帧记录摄像机相对最低可飞高度（max(地形, 湖面) + 1.8）的余量。
func _hold_sampling_floor(keys: Array, seconds: float) -> Dictionary:
	for code in keys:
		_send_key(code, true)
	var min_clearance := INF
	var end_clearance := INF
	var elapsed := 0.0
	var last_usec := Time.get_ticks_usec()
	while elapsed < seconds:
		await process_frame
		var now_usec := Time.get_ticks_usec()
		elapsed += float(now_usec - last_usec) / 1_000_000.0
		last_usec = now_usec
		var floor_y := maxf(_terrain.sample_height(_camera.position.x, _camera.position.z), 0.0) + FLOOR_CLEARANCE
		var clearance := _camera.position.y - floor_y
		min_clearance = minf(min_clearance, clearance)
		end_clearance = clearance
	for code in keys:
		_send_key(code, false)
	await process_frame
	await process_frame
	return {"min": min_clearance, "end": end_clearance}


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
