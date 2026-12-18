extends CanvasLayer

const BASE_BUTTON_SIZE := 96.0
const BASE_MARGIN := 24.0
const TOP_BUTTON_HEIGHT := 60.0
const IDLE_ALPHA := 0.78
const PRESSED_TINT := Color(1.0, 0.92, 0.56, 0.96)
const IDLE_TINT := Color(1.0, 1.0, 1.0, IDLE_ALPHA)
const TOGGLE_ON_TINT := Color(1.0, 0.85, 0.35, 0.96)

## Visual 4-way directional pad drawn in code so the left thumb can move, aim
## up, crouch/drop/aim down, and roll smoothly across diagonals without lifting.
class DirectionalPadControl extends Control:
	var active_directions: Dictionary = {
		"left": false,
		"right": false,
		"up": false,
		"down": false,
	}
	var thumb_offset := Vector2.ZERO

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_state(directions: Dictionary, offset: Vector2) -> void:
		active_directions = directions
		thumb_offset = offset
		queue_redraw()

	func _draw() -> void:
		var center := size * 0.5
		var radius := minf(size.x, size.y) * 0.48
		draw_circle(center, radius, Color(UiTheme.NIGHT.r, UiTheme.NIGHT.g, UiTheme.NIGHT.b, 0.62))
		draw_arc(center, radius, 0.0, TAU, 48, Color(UiTheme.GOLD.r, UiTheme.GOLD.g, UiTheme.GOLD.b, 0.85), 3.5, true)
		var arm := radius * 0.54
		_draw_dir_arrow(center + Vector2(-arm, 0.0), Vector2.LEFT, radius * 0.24, bool(active_directions.get("left", false)))
		_draw_dir_arrow(center + Vector2(arm, 0.0), Vector2.RIGHT, radius * 0.24, bool(active_directions.get("right", false)))
		_draw_dir_arrow(center + Vector2(0.0, -arm), Vector2.UP, radius * 0.24, bool(active_directions.get("up", false)))
		_draw_dir_arrow(center + Vector2(0.0, arm), Vector2.DOWN, radius * 0.24, bool(active_directions.get("down", false)))
		var knob_pos := center + thumb_offset.limit_length(radius * 0.55)
		var any_active := (
			bool(active_directions.get("left", false))
			or bool(active_directions.get("right", false))
			or bool(active_directions.get("up", false))
			or bool(active_directions.get("down", false))
		)
		var knob_color := Color(UiTheme.GOLD.r, UiTheme.GOLD.g, UiTheme.GOLD.b, 0.88) if any_active else Color(UiTheme.CREAM.r, UiTheme.CREAM.g, UiTheme.CREAM.b, 0.45)
		draw_circle(knob_pos, radius * 0.22, knob_color)
		draw_arc(knob_pos, radius * 0.22, 0.0, TAU, 24, UiTheme.NIGHT, 2.5, true)

	func _draw_dir_arrow(pos: Vector2, dir: Vector2, half_size: float, active: bool) -> void:
		var perp := Vector2(-dir.y, dir.x)
		var tip := pos + dir * half_size
		var base_a := pos - dir * (half_size * 0.65) + perp * (half_size * 0.85)
		var base_b := pos - dir * (half_size * 0.65) - perp * (half_size * 0.85)
		var color := UiTheme.GOLD if active else Color(UiTheme.CREAM.r, UiTheme.CREAM.g, UiTheme.CREAM.b, 0.82)
		draw_colored_polygon(PackedVector2Array([tip, base_a, base_b]), color)


var _enabled := false
var _suppressed := false
var _interact_available := false
var _sprint_toggled := false
var _dpad: DirectionalPadControl
var _dpad_finger_index := -1
var _dpad_active_actions: Array[String] = []
var _run_button: Button
var _pause_button: Button
var _gear_button: Button
var _interact_button: Button
var _action_buttons: Array[Button] = []
var _finger_buttons: Dictionary = {}
var _action_ref_counts: Dictionary = {}


func _ready() -> void:
	_enabled = OS.has_feature("android") or DisplayServer.is_touchscreen_available()
	visible = _enabled and not _suppressed
	if not _enabled:
		return
	_build_controls()
	_layout()
	get_viewport().size_changed.connect(_layout)
	if GameSettings.has_signal("touch_sensitivity_changed"):
		GameSettings.touch_sensitivity_changed.connect(_on_touch_sensitivity_changed)


func _exit_tree() -> void:
	release_all_actions(true)


func _build_controls() -> void:
	_dpad = DirectionalPadControl.new()
	_dpad.name = "DirectionalPad"
	add_child(_dpad)

	_run_button = _create_system_button("RunToggle", "Run", 14)
	_run_button.set_meta("touch_toggle_run", true)

	_create_action_button("jump", "Jump\nGlide", Vector2.ZERO)
	_create_action_button("melee", "Hit", Vector2.ZERO)
	_create_action_button("shoot", "Milk", Vector2.ZERO)
	_create_action_button("dash", "Dash", Vector2.ZERO)
	_interact_button = _create_action_button("interact", "Interact", Vector2.ZERO)
	_interact_button.visible = _interact_available

	_gear_button = _create_system_button("GearButton", "Gear", 16)
	_gear_button.set_meta("touch_gear", true)
	_pause_button = _create_system_button("PauseButton", "Pause", 16)
	_pause_button.set_meta("touch_pause", true)


func set_suppressed(suppressed: bool) -> void:
	if _suppressed == suppressed:
		return
	_suppressed = suppressed
	visible = _enabled and not _suppressed
	if _suppressed:
		release_all_actions(false)
	elif _enabled and _sprint_toggled:
		_press_action("run")


func set_interact_available(available: bool) -> void:
	if _interact_available == available:
		return
	_interact_available = available
	if is_instance_valid(_interact_button):
		_interact_button.visible = _interact_available
		if not _interact_available:
			_release_button_fingers(_interact_button)


func release_all_actions(reset_sprint: bool = false) -> void:
	if _dpad_finger_index >= 0:
		_dpad_finger_index = -1
	for action in _dpad_active_actions:
		_release_action(action)
	_dpad_active_actions.clear()
	if is_instance_valid(_dpad):
		_dpad.set_state({"left": false, "right": false, "up": false, "down": false}, Vector2.ZERO)

	for finger_index in _finger_buttons.keys():
		var button := _finger_buttons[finger_index] as Button
		if is_instance_valid(button):
			var action := str(button.get_meta("touch_action", ""))
			if not action.is_empty():
				_release_action(action)
			button.modulate = IDLE_TINT
	_finger_buttons.clear()

	if reset_sprint:
		_sprint_toggled = false
		if is_instance_valid(_run_button):
			_run_button.text = "Run"
			_run_button.modulate = IDLE_TINT

	for action_variant in _action_ref_counts.keys():
		var action := str(action_variant)
		if InputMap.has_action(action):
			Input.action_release(action)
	_action_ref_counts.clear()


func _on_touch_sensitivity_changed(_value: float) -> void:
	_layout()


func _safe_insets(visible_rect: Rect2) -> Dictionary:
	var insets := {
		"left": BASE_MARGIN,
		"right": BASE_MARGIN,
		"top": BASE_MARGIN,
		"bottom": BASE_MARGIN,
	}
	var window_size := Vector2(DisplayServer.window_get_size())
	var safe_rect := Rect2(DisplayServer.get_display_safe_area())
	if window_size.x <= 0.0 or window_size.y <= 0.0 or safe_rect.size.x <= 0.0 or safe_rect.size.y <= 0.0:
		return insets
	var scale_x := visible_rect.size.x / window_size.x
	var scale_y := visible_rect.size.y / window_size.y
	var safe_left := maxf(0.0, safe_rect.position.x) * scale_x
	var safe_top := maxf(0.0, safe_rect.position.y) * scale_y
	var safe_right := maxf(0.0, window_size.x - safe_rect.end.x) * scale_x
	var safe_bottom := maxf(0.0, window_size.y - safe_rect.end.y) * scale_y
	insets["left"] = maxf(BASE_MARGIN, safe_left + 12.0)
	insets["right"] = maxf(BASE_MARGIN, safe_right + 12.0)
	insets["top"] = maxf(BASE_MARGIN, safe_top + 8.0)
	insets["bottom"] = maxf(BASE_MARGIN, safe_bottom + 14.0)
	return insets


## Positions are recomputed on every resize and touch-size change so controls
## never overlap and stay clear of cutouts, gesture bars, and the top HUD.
func _layout() -> void:
	var button_size := BASE_BUTTON_SIZE * GameSettings.touch_sensitivity
	var gap := maxf(12.0, button_size * 0.16)
	var visible_rect := get_viewport().get_visible_rect()
	var insets := _safe_insets(visible_rect)
	var left_edge := visible_rect.position.x + float(insets["left"])
	var right_edge := visible_rect.end.x - float(insets["right"])
	var top_edge := visible_rect.position.y + float(insets["top"])
	var bottom_edge := visible_rect.end.y - float(insets["bottom"])

	# Left directional pad + Sprint toggle above it.
	var pad_diameter := button_size * 2.25
	if is_instance_valid(_dpad):
		_dpad.size = Vector2(pad_diameter, pad_diameter)
		_dpad.position = Vector2(left_edge, bottom_edge - pad_diameter)
	if is_instance_valid(_run_button):
		var run_width := maxf(96.0, button_size * 1.05)
		var run_height := 46.0
		_run_button.size = Vector2(run_width, run_height)
		_run_button.position = Vector2(
			left_edge + (pad_diameter - run_width) * 0.5,
			bottom_edge - pad_diameter - run_height - 12.0
		)

	# Top-right Pause & Gear buttons (stay above AbilityIcons at y = 96).
	var top_width := clampf(button_size, 84.0, 112.0)
	var top_y := minf(top_edge, visible_rect.position.y + 30.0)
	if is_instance_valid(_pause_button):
		_pause_button.size = Vector2(top_width, TOP_BUTTON_HEIGHT)
		_pause_button.position = Vector2(right_edge - top_width, top_y)
	if is_instance_valid(_gear_button):
		_gear_button.size = Vector2(top_width, TOP_BUTTON_HEIGHT)
		_gear_button.position = Vector2(right_edge - top_width * 2.0 - 12.0, top_y)

	# Right 2x2 ergonomic action cluster + contextual Interact button above Milk.
	var jump_size := button_size * 1.08
	var interact_size := button_size * 0.88
	var outer_x := right_edge - button_size
	var inner_x := outer_x - gap - jump_size
	var bottom_row_y := bottom_edge - button_size
	var upper_row_y := bottom_row_y - gap - button_size
	for button in _action_buttons:
		if not is_instance_valid(button):
			continue
		var action := str(button.get_meta("touch_action", ""))
		match action:
			"jump":
				button.size = Vector2(jump_size, jump_size)
				button.position = Vector2(inner_x, bottom_edge - jump_size)
			"dash":
				button.size = Vector2(button_size, button_size)
				button.position = Vector2(outer_x, bottom_row_y)
			"melee":
				button.size = Vector2(button_size, button_size)
				button.position = Vector2(inner_x + (jump_size - button_size) * 0.5, bottom_edge - jump_size - gap - button_size)
			"shoot":
				button.size = Vector2(button_size, button_size)
				button.position = Vector2(outer_x, upper_row_y)
			"interact":
				button.size = Vector2(interact_size, interact_size)
				button.position = Vector2(right_edge - interact_size, upper_row_y - gap - interact_size)


func _create_action_button(action: String, label: String, position: Vector2) -> Button:
	var button := Button.new()
	button.name = "ActionButton_%s" % action
	button.text = label
	button.position = position
	button.size = Vector2(
		BASE_BUTTON_SIZE * GameSettings.touch_sensitivity,
		BASE_BUTTON_SIZE * GameSettings.touch_sensitivity
	)
	button.modulate = IDLE_TINT
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_theme_font_size_override("font_size", 15)
	UiTheme.apply_pixel_ui(button)
	button.set_meta("touch_action", action)
	# Kept connected so headless tests emitting button_down/button_up continue to work.
	button.button_down.connect(_on_action_pressed.bind(action))
	button.button_up.connect(_on_action_released.bind(action))
	add_child(button)
	_action_buttons.append(button)
	return button


func _create_system_button(node_name: String, label: String, font_size: int) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = label
	button.size = Vector2(BASE_BUTTON_SIZE, TOP_BUTTON_HEIGHT)
	button.modulate = IDLE_TINT
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_theme_font_size_override("font_size", font_size)
	UiTheme.apply_pixel_ui(button)
	add_child(button)
	return button


func _input(event: InputEvent) -> void:
	if not visible or _suppressed or not _enabled:
		return
	if event is InputEventScreenTouch:
		_handle_screen_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event as InputEventScreenDrag)


func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	var pos := event.position
	if event.pressed:
		# Top system buttons first.
		if _hit_control(_pause_button, pos, 8.0):
			_on_pause_pressed()
			get_viewport().set_input_as_handled()
			return
		if _hit_control(_gear_button, pos, 8.0):
			_on_gear_pressed()
			get_viewport().set_input_as_handled()
			return
		if _hit_control(_run_button, pos, 8.0):
			_toggle_sprint()
			get_viewport().set_input_as_handled()
			return
		# Left directional pad (captures finger for sliding & diagonals).
		if _dpad_finger_index < 0 and _hit_dpad(pos, 1.25):
			_dpad_finger_index = event.index
			_update_dpad_from_position(pos)
			get_viewport().set_input_as_handled()
			return
		# Right action buttons (multi-touch per finger index).
		var hit_button := _find_action_button_at(pos, 10.0)
		if hit_button != null:
			_finger_buttons[event.index] = hit_button
			hit_button.modulate = PRESSED_TINT
			var action := str(hit_button.get_meta("touch_action", ""))
			if not action.is_empty():
				_press_action(action)
			get_viewport().set_input_as_handled()
			return
	else:
		if event.index == _dpad_finger_index:
			_dpad_finger_index = -1
			_apply_dpad_actions([], {"left": false, "right": false, "up": false, "down": false}, Vector2.ZERO)
			get_viewport().set_input_as_handled()
			return
		if _finger_buttons.has(event.index):
			var button := _finger_buttons[event.index] as Button
			_finger_buttons.erase(event.index)
			if is_instance_valid(button):
				var action := str(button.get_meta("touch_action", ""))
				if not action.is_empty():
					_release_action(action)
				button.modulate = IDLE_TINT
			get_viewport().set_input_as_handled()


func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	if event.index == _dpad_finger_index:
		_update_dpad_from_position(event.position)
		get_viewport().set_input_as_handled()
		return
	if _finger_buttons.has(event.index):
		var button := _finger_buttons[event.index] as Button
		if not is_instance_valid(button):
			_finger_buttons.erase(event.index)
			return
		# Keep the held button active across small thumb drift so charging shots
		# or gliding doesn't drop; release only if dragged well outside its bounds.
		var allowance := maxf(button.size.x, button.size.y) * 0.55
		if not _hit_control(button, event.position, allowance):
			_finger_buttons.erase(event.index)
			var action := str(button.get_meta("touch_action", ""))
			if not action.is_empty():
				_release_action(action)
			button.modulate = IDLE_TINT
		get_viewport().set_input_as_handled()


func _hit_control(control: Control, point: Vector2, pad: float = 0.0) -> bool:
	if not is_instance_valid(control) or not control.visible:
		return false
	return control.get_rect().grow(pad).has_point(point)


func _hit_dpad(point: Vector2, radius_scale: float = 1.0) -> bool:
	if not is_instance_valid(_dpad) or not _dpad.visible:
		return false
	var center := _dpad.position + _dpad.size * 0.5
	var radius := minf(_dpad.size.x, _dpad.size.y) * 0.5 * radius_scale
	return center.distance_to(point) <= radius


func _find_action_button_at(point: Vector2, pad: float) -> Button:
	var best: Button = null
	var best_dist := INF
	for button in _action_buttons:
		if not _hit_control(button, point, pad):
			continue
		var center := button.position + button.size * 0.5
		var dist := center.distance_to(point)
		if dist < best_dist:
			best_dist = dist
			best = button
	return best


func _update_dpad_from_position(point: Vector2) -> void:
	if not is_instance_valid(_dpad):
		return
	var center := _dpad.position + _dpad.size * 0.5
	var radius := maxf(minf(_dpad.size.x, _dpad.size.y) * 0.5, 1.0)
	var delta := point - center
	var h_deadzone := radius * 0.22
	var v_deadzone := radius * 0.34
	var go_left := delta.x < -h_deadzone
	var go_right := delta.x > h_deadzone
	var go_up := delta.y < -v_deadzone
	var go_down := delta.y > v_deadzone
	var desired: Array[String] = []
	if go_left:
		desired.append("move_left")
	elif go_right:
		desired.append("move_right")
	if go_up:
		desired.append("aim_up")
	elif go_down:
		desired.append("drop_down")
		desired.append("crouch")
	_apply_dpad_actions(
		desired,
		{"left": go_left, "right": go_right, "up": go_up, "down": go_down},
		delta
	)


func _apply_dpad_actions(
	desired: Array[String],
	directions: Dictionary,
	thumb_offset: Vector2
) -> void:
	for previous in _dpad_active_actions:
		if not desired.has(previous):
			_release_action(previous)
	for action in desired:
		if not _dpad_active_actions.has(action):
			_press_action(action)
	_dpad_active_actions = desired
	if is_instance_valid(_dpad):
		_dpad.set_state(directions, thumb_offset)


func _release_button_fingers(target: Button) -> void:
	for finger_index in _finger_buttons.keys():
		if _finger_buttons[finger_index] == target:
			_finger_buttons.erase(finger_index)
			var action := str(target.get_meta("touch_action", ""))
			if not action.is_empty():
				_release_action(action)
			target.modulate = IDLE_TINT


func _toggle_sprint() -> void:
	_sprint_toggled = not _sprint_toggled
	if _sprint_toggled:
		_press_action("run")
	else:
		_release_action("run")
	if is_instance_valid(_run_button):
		_run_button.text = "Run ON" if _sprint_toggled else "Run"
		_run_button.modulate = TOGGLE_ON_TINT if _sprint_toggled else IDLE_TINT


func _press_action(action: String) -> void:
	var count := int(_action_ref_counts.get(action, 0))
	_action_ref_counts[action] = count + 1
	if count == 0 and InputMap.has_action(action):
		Input.action_press(action)


func _release_action(action: String) -> void:
	var count := int(_action_ref_counts.get(action, 0))
	if count <= 1:
		_action_ref_counts.erase(action)
		if InputMap.has_action(action):
			Input.action_release(action)
	else:
		_action_ref_counts[action] = count - 1


func _on_action_pressed(action: String) -> void:
	_press_action(action)


func _on_action_released(action: String) -> void:
	_release_action(action)


func _on_pause_pressed() -> void:
	var gameplay := get_parent()
	if gameplay and gameplay.has_method("_on_touch_pause"):
		gameplay._on_touch_pause()


func _on_gear_pressed() -> void:
	var gameplay := get_parent()
	if gameplay and gameplay.has_method("_on_touch_gear"):
		gameplay._on_touch_gear()
