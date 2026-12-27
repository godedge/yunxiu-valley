extends CanvasLayer
## 极简操作提示层：左上角固定显示按键说明；鼠标释放时在画面中央显示重新捕获提示。
## 所有控件均忽略鼠标事件，避免挡住摄像机点击捕获。

const FONT_NAMES := [
	"Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC",
	"Noto Sans CJK SC", "WenQuanYi Micro Hei", "SimHei", "sans-serif",
]

var _font_regular: SystemFont
var _font_bold: SystemFont
var _release_overlay: Control


func _ready() -> void:
	layer = 10
	_font_regular = _make_font(400)
	_font_bold = _make_font(700)
	_build_hud()


func _process(_delta: float) -> void:
	if _release_overlay == null:
		return
	var released := Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
	if _release_overlay.visible != released:
		_release_overlay.visible = released


func _make_font(weight: int) -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(FONT_NAMES)
	font.font_weight = weight
	font.allow_system_fallback = true
	return font


func _make_panel_style(background: Color, border: Color, margin: float) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(12)
	style.set_content_margin_all(margin)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.28)
	style.shadow_size = 12
	style.shadow_offset = Vector2(0.0, 3.0)
	return style


func _make_label(text: String, size: int, color: Color, bold := false) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", _font_bold if bold else _font_regular)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


func _build_hud() -> void:
	var root := Control.new()
	root.name = "HudRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# ---------- 左上角：标题 + 操作说明 ----------
	var panel := PanelContainer.new()
	panel.name = "HelpPanel"
	panel.position = Vector2(28.0, 28.0)
	panel.add_theme_stylebox_override("panel",
			_make_panel_style(Color(0.035, 0.055, 0.07, 0.58), Color(1.0, 1.0, 1.0, 0.14), 16.0))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(column)

	column.add_child(_make_label("云岫谷", 24, Color(0.97, 0.95, 0.89), true))
	column.add_child(_make_label("3D 山谷原型  ·  自由飞行观赏", 12, Color(0.72, 0.80, 0.84)))
	column.add_child(_make_spacer(2.0))

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 6)
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(grid)

	var key_color := Color(0.96, 0.84, 0.58)
	var text_color := Color(0.90, 0.92, 0.90)
	for row in [
		["W A S D", "水平移动"],
		["Space", "上升"],
		["Ctrl", "下降"],
		["Shift", "加速"],
		["鼠标", "转动视角"],
		["Esc", "释放鼠标"],
	]:
		grid.add_child(_make_label(row[0], 14, key_color, true))
		grid.add_child(_make_label(row[1], 14, text_color))

	column.add_child(_make_spacer(2.0))
	column.add_child(_make_label("鼠标释放后，点击画面即可重新捕获", 11, Color(0.68, 0.74, 0.77)))

	# ---------- 画面中央：鼠标释放提示 ----------
	_release_overlay = CenterContainer.new()
	_release_overlay.name = "ReleaseOverlay"
	_release_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_release_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_release_overlay.visible = false
	root.add_child(_release_overlay)

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel",
			_make_panel_style(Color(0.03, 0.05, 0.065, 0.76), Color(1.0, 1.0, 1.0, 0.18), 26.0))
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_release_overlay.add_child(card)

	var card_column := VBoxContainer.new()
	card_column.add_theme_constant_override("separation", 6)
	card_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(card_column)

	var title := _make_label("鼠标已释放", 22, Color(0.97, 0.95, 0.89), true)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card_column.add_child(title)
	var tip := _make_label("点击画面继续探索", 14, Color(0.80, 0.86, 0.89))
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card_column.add_child(tip)


func _make_spacer(height: float) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, height)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return spacer
