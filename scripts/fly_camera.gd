class_name FlyCamera
extends Camera3D
## 自由飞行摄像机（无碰撞体，仅用于观赏与探索）。
##
## 操作：
##   W / A / S / D  沿镜头水平朝向移动（不会因俯仰而钻地或升天）
##   Space / Ctrl   上升 / 下降
##   Shift          加速
##   鼠标            转动视角（需先捕获鼠标）
##   Esc            释放鼠标；鼠标释放后点击画面重新捕获
##
## 地面/水面防穿透通过 `floor_resolver` 回调完成，避免摄像机脚本依赖地形生成器。

@export_group("Movement")
@export var move_speed := 52.0            ## 水平基础速度（米/秒）
@export var vertical_speed := 36.0        ## 升降基础速度（米/秒）
@export var sprint_multiplier := 3.2      ## 按住 Shift 的速度倍率
@export var acceleration := 7.5           ## 速度平滑系数，越大越“跟手”
@export var mouse_sensitivity := 0.0021   ## 弧度 / 像素
@export var floor_clearance := 1.8        ## 距地面/水面的最小高度

@export_group("Bounds")
@export var world_limit := 1270.0         ## 水平活动范围（±X / ±Z）
@export var ceiling := 880.0              ## 最大飞行高度
@export var capture_on_start := true      ## 进入场景时是否自动捕获鼠标

## 可选回调：func(x: float, z: float) -> float，返回该处不可穿透的最低世界高度。
var floor_resolver := Callable()

var _yaw := 0.0
var _pitch := 0.0
var _velocity := Vector3.ZERO


func _ready() -> void:
	# 以场景里摆放的初始朝向为准。
	_yaw = rotation.y
	_pitch = rotation.x
	_apply_look()
	if capture_on_start:
		capture_mouse()


## 供主场景摆放初始机位：设置位置后朝向目标点，并同步内部欧拉角。
func set_pose(position_world: Vector3, look_target: Vector3) -> void:
	global_position = position_world
	look_at(look_target, Vector3.UP)
	_yaw = rotation.y
	_pitch = rotation.x
	_velocity = Vector3.ZERO
	_apply_look()


## 捕获鼠标（隐藏光标并锁定在窗口内）。
func capture_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## 释放鼠标（显示光标）。
func release_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_velocity = Vector3.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			var motion := event as InputEventMouseMotion
			_yaw -= motion.relative.x * mouse_sensitivity
			_pitch = clampf(_pitch - motion.relative.y * mouse_sensitivity,
					deg_to_rad(-88.0), deg_to_rad(88.0))
			_apply_look()
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.pressed and button.button_index == MOUSE_BUTTON_LEFT \
				and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			capture_mouse()
			get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE:
			release_mouse()


func _process(delta: float) -> void:
	# ---------- 1) 读取输入，合成期望速度 ----------
	var target_velocity := Vector3.ZERO
	var mouse_captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if mouse_captured:
		# 水平前/右向量只由 yaw 决定，俯仰不影响水平移动。
		var flat_forward := Vector3(-sin(_yaw), 0.0, -cos(_yaw))
		var flat_right := Vector3(cos(_yaw), 0.0, -sin(_yaw))

		var horizontal := Vector3.ZERO
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
			horizontal += flat_forward
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
			horizontal -= flat_forward
		if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
			horizontal += flat_right
		if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
			horizontal -= flat_right
		if horizontal.length_squared() > 1.0:
			horizontal = horizontal.normalized()

		var vertical := 0.0
		if Input.is_physical_key_pressed(KEY_SPACE):
			vertical += 1.0
		if Input.is_physical_key_pressed(KEY_CTRL):
			vertical -= 1.0

		# Input.is_key_pressed 同时覆盖左右 Shift；is_physical_key_pressed 避免受输入法/键盘布局影响。
		var speed_scale := sprint_multiplier if Input.is_key_pressed(KEY_SHIFT) else 1.0
		target_velocity = Vector3(horizontal.x * move_speed, vertical * vertical_speed, horizontal.z * move_speed) \
				* speed_scale

	# ---------- 2) 平滑加减速并位移 ----------
	var blend := 1.0 - exp(-acceleration * delta)
	_velocity = _velocity.lerp(target_velocity, blend)
	if _velocity.length_squared() < 0.0004:
		_velocity = Vector3.ZERO
	position += _velocity * delta

	# ---------- 3) 边界与地面/水面限制 ----------
	position.x = clampf(position.x, -world_limit, world_limit)
	position.z = clampf(position.z, -world_limit, world_limit)
	position.y = minf(position.y, ceiling)
	if position.x <= -world_limit or position.x >= world_limit:
		_velocity.x = 0.0
	if position.z <= -world_limit or position.z >= world_limit:
		_velocity.z = 0.0
	if position.y >= ceiling:
		_velocity.y = minf(_velocity.y, 0.0)

	if floor_resolver.is_valid():
		var floor_y := float(floor_resolver.call(position.x, position.z))
		var min_y := floor_y + floor_clearance
		if position.y < min_y:
			position.y = min_y
			_velocity.y = maxf(_velocity.y, 0.0)


func _apply_look() -> void:
	rotation = Vector3(_pitch, _yaw, 0.0)
