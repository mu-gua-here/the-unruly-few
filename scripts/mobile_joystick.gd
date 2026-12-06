extends Control
class_name MobileJoystick

@export var max_radius := 64.0
@export var deadzone := 0.15
@export var base_color := Color(1, 1, 1, 0.22)
@export var knob_color := Color(1, 1, 1, 0.65)
@export var touch_padding := 20.0 # extra grab area beyond the pad (right/top/bottom only; the left side borders the context buttons)

var _knob_offset := Vector2.ZERO
var _touch_index := -1


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP


func _exit_tree() -> void:
	_reset()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not visible:
		_reset()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and _touch_index == -1:
			if _touch_rect().has_point(touch.position):
				_touch_index = touch.index
				Globals.mobile_joystick_touch = touch.index
				Input.vibrate_handheld(15)
				_update_stick(touch.position)
				get_viewport().set_input_as_handled()
		elif not touch.pressed and touch.index == _touch_index:
			_reset()
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _touch_index:
			_update_stick(drag.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION and _touch_rect().has_point(event.position):
		get_viewport().set_input_as_handled() # the twin mouse event of a pad touch: keep it from clicking the world (the padding lies outside the Control)


func _touch_rect() -> Rect2:
	return get_global_rect().grow_individual(0.0, touch_padding, touch_padding, touch_padding)


func _update_stick(screen_pos: Vector2) -> void:
	var center := global_position + size * 0.5
	var delta := screen_pos - center
	if delta.length() > max_radius:
		delta = delta.normalized() * max_radius
	_knob_offset = delta
	var norm := delta / maxf(max_radius, 1.0)
	Globals.mobile_move = Vector2.ZERO if norm.length() < deadzone else norm
	queue_redraw()


func _reset() -> void:
	_touch_index = -1
	if Globals.mobile_joystick_touch != -1:
		Globals.mobile_joystick_touch = -1
	Globals.mobile_move = Vector2.ZERO
	_knob_offset = Vector2.ZERO
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	draw_arc(center, max_radius, 0.0, TAU, 36, Color(1, 1, 1, 0.45), 3.0, true)
	draw_circle(center, max_radius, base_color)
	var knob := knob_color if _touch_index == -1 else knob_color.lightened(0.25) # brighter while held
	draw_circle(center + _knob_offset, max_radius * 0.42, knob)
