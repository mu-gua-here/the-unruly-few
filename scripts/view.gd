extends Node3D

const CAMERA_FOLLOW := 10.0
const POINTER_LOCK_PENDING_MSEC := 1000
const ZOOM_MAX_SPEED := 40.0
const ZOOM_ACCEL := 40.0
const ZOOM_DECEL := 80.0

enum DragState { NONE, PENDING, ROTATING, BLOCKED }

@export_category("Camera")
@export var target: Node3D
@export var follow_speed: float = 10.0

@export_category("Zoom")
@export var max_zoom := 20.0
@export var min_zoom := 0.0
@export var scroll_zoom_speed := 5.0
## Hold obstacle-shortened arm length until view stays clear for this many seconds.
@export var zoom_recover_delay := 4.0
@export var zoom_recover_speed := 2.0

@export_category("Viewing")
@export var springarm_enabled := true
@export var max_springarm_dist := 10.0
@export var view_angle_restricted := true
@export_range(-89.9, 89.9) var max_tilt_limit := 89.9
@export_range(-179.9, 0.1) var min_tilt_limit := -89.9
@export var key_rotate_speed := 90.0
@export var drag_sensitivity := 0.25
@export var web_wheel_handling := true
@export var wheel_zoom_speed := 0.5
@export var wheel_rotate_sensitivity := 0.7
@export var pinch_zoom_speed := 0.5
## Two-finger trackpad pan (outside pointer lock) camera orbit speed. Godot 4.8 changed how
## macOS/Linux report pan gestures, so the old shared value felt far too fast; lower this if it still does
@export_range(0.01, 2.0) var pan_sensitivity := 0.1
## Largest pan delta (per axis) accepted from a single event, so one big trackpad/momentum event can't whip the camera round
@export var pan_max_delta := 6.0
@export var web_auto_pointer_lock := true

@export_category("First person")
@export var lag_compensation := 1.0
@export var lead_full_distance := 3.0
@export var lead_off_distance := 6.0
@export var min_camera_distance := 1.5
@export var head_height := 1.0
@export var first_person_distance := 1.5
@export var first_person_hysteresis := 0.5
@export var eye_height := 0.6
@export var eye_forward := 0.6
@export var hide_body_in_first_person := false
@export_flags_3d_physics var canopy_collision_mask := 8
@export var player_visual_path := NodePath("MeshInstance3D")
@export var first_person_transition := 0.3

@export_group("Shift lock")
@export var shift_lock_sensitivity := 0.15
@export var shift_lock_shoulder := 0.7
@export var crosshair: Control

@export_group("Intro")
@export var intro_enabled := true
@export var intro_start: Node3D
@export var intro_player: AnimationPlayer
@export var intro_animation := &"intro"
@export_range(0.0, 1.0) var intro_blend := 1.0
@export var intro_skip_delay := 0.75
@export var intro_skip_duration := 0.6
@export_group("")

var zoom: float = 6.0
var zoom_speed: float = 0.0
var current_springarm_enabled := true
var shift_locked := false
var intro_playing := false
var camera_rotation: Vector3
var current_rotation: Vector3

var _springarm_collision_mask := 0
var _ignoring_trees := false
var _held_length := INF
var _clear_time := 0.0
var _last_zoom := 6.0
var _drag_state := DragState.NONE
var _canopy_excluded: Array[RID] = []
var _first_person := false
var _fp_blend := 0.0
var _visual_hidden := false
var _tp_pos := Vector3.ZERO
var _tp_pos_valid := false
var _pointer_lock_pending_until_msec := 0
var _intro_time := 0.0
var _intro_skipping := false
var _intro_tween: Tween
var _touch_points: Dictionary = {}
var _pinch_last_dist := 0.0
var _third_person_zoom := 6.0
var _intro_origin := Transform3D.IDENTITY
var _has_intro_origin := false
var _intro_started := false # play_intro runs once per View; network.gd can call it from several load-finished paths

@onready var spring_arm: SpringArm3D = $SpringArm3D
@onready var copy_target: Marker3D = $SpringArm3D/CopyMe
@onready var camera: Camera3D = $Camera


func _ready() -> void:
	_springarm_collision_mask = spring_arm.collision_mask
	camera_rotation = rotation_degrees
	current_rotation = rotation_degrees
	add_to_group("view")
	add_to_group("gameplay_input_blocker")
	camera.make_current()

	if intro_player != null:
		intro_player.animation_finished.connect(_on_intro_finished)
	if _can_play_intro():
		intro_blend = 0.0
		_place_backdrop_orbit(0.0)


func _exit_tree() -> void:
	if _visual_hidden:
		_set_player_visual_hidden(false)


func _physics_process(delta: float) -> void:
	if not target:
		return

	# Lead along view-forward velocity so the camera doesn't lag into the player in tight spaces.
	var goal := target.global_position
	var vel = target.get("velocity")
	if vel is Vector3:
		var lag := 1.0 / follow_speed + 1.0 / CAMERA_FOLLOW
		var closeness := 1.0 - smoothstep(lead_full_distance, lead_off_distance, spring_arm.spring_length)
		var view_forward := -camera.global_basis.z
		view_forward.y = 0.0
		if view_forward.length_squared() > 0.0001:
			view_forward = view_forward.normalized()
			var forward_speed := Vector3(vel.x, 0.0, vel.z).dot(view_forward)
			goal += view_forward * forward_speed * lag * lag_compensation * closeness

	global_position = global_position.lerp(goal, follow_speed * delta)
	_update_canopy()


func _process(delta: float) -> void:
	if intro_playing:
		_intro_time += delta
		if not _intro_skipping and not intro_player.is_playing():
			_end_intro()
	elif intro_blend < 1.0 and _can_play_intro():
		_place_backdrop_orbit(delta)

	_sync_shift_lock_state()
	if crosshair != null:
		crosshair.visible = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED # only while the pointer is locked
	var target_h_offset := shift_lock_shoulder * (1.0 - smoothstep(0.0, 1.0, _fp_blend)) if shift_locked else 0.0
	camera.h_offset = lerpf(camera.h_offset, target_h_offset, minf(delta * 10.0, 1.0))

	var lerp_weight := delta * 12.0
	current_rotation.x = rad_to_deg(lerp_angle(deg_to_rad(current_rotation.x), deg_to_rad(camera_rotation.x), lerp_weight))
	current_rotation.y = rad_to_deg(lerp_angle(deg_to_rad(current_rotation.y), deg_to_rad(camera_rotation.y), lerp_weight))
	rotation_degrees = current_rotation

	current_springarm_enabled = springarm_enabled
	# Zoomed out past max_springarm_dist: ignore trees (canopy_collision_mask layer) but keep colliding with ground.
	var ignore_trees := zoom >= max_springarm_dist
	if ignore_trees != _ignoring_trees:
		_ignoring_trees = ignore_trees
		_held_length = INF
		_clear_time = 0.0
	if not current_springarm_enabled:
		spring_arm.collision_mask = 0
	elif ignore_trees:
		spring_arm.collision_mask = _springarm_collision_mask & ~canopy_collision_mask
	else:
		spring_arm.collision_mask = _springarm_collision_mask
	if current_springarm_enabled:
		_update_spring_length(delta)
	else:
		spring_arm.spring_length = zoom

	_update_first_person()
	_fp_blend = move_toward(_fp_blend, 1.0 if _first_person else 0.0, delta / maxf(first_person_transition, 0.01))
	camera.global_rotation = copy_target.global_rotation

	if not _tp_pos_valid:
		_tp_pos = copy_target.global_position if intro_playing else camera.global_position
		_tp_pos_valid = true
	_tp_pos = _clear_of_player(_tp_pos.lerp(copy_target.global_position, delta * CAMERA_FOLLOW))

	var cam_pos := _tp_pos
	if _fp_blend > 0.0 and target != null:
		var look := Vector3.FORWARD.rotated(Vector3.UP, global_rotation.y)
		var eyes := target.global_position + Vector3.UP * eye_height + look * eye_forward
		cam_pos = _tp_pos.lerp(eyes, smoothstep(0.0, 1.0, _fp_blend))

	camera.global_position = cam_pos
	_apply_intro_blend()
	_set_player_visual_hidden(hide_body_in_first_person and _fp_blend > 0.85)
	handle_input(delta)


func handle_input(delta: float) -> void:
	if Globals.is_gameplay_input_blocked():
		cancel_gameplay_input()
		return

	if not _web_wheel():
		if Input.is_action_just_pressed("zoom_in"):
			zoom = maxf(min_zoom, zoom - scroll_zoom_speed)
		if Input.is_action_just_pressed("zoom_out"):
			zoom = minf(max_zoom, zoom + scroll_zoom_speed)

	var zoom_axis := Input.get_axis("zoom_in_hold", "zoom_out_hold")
	if zoom_axis != 0.0:
		zoom_speed = move_toward(zoom_speed, zoom_axis * ZOOM_MAX_SPEED, ZOOM_ACCEL * delta)
	else:
		zoom_speed = move_toward(zoom_speed, 0.0, ZOOM_DECEL * delta)
	zoom = clampf(zoom + delta * zoom_speed, min_zoom, max_zoom)

	var yaw_axis := Input.get_axis("camera_right", "camera_left")
	var pitch_axis := Input.get_axis("camera_back", "camera_forward")
	if yaw_axis != 0.0 or pitch_axis != 0.0:
		camera_rotation.y += yaw_axis * key_rotate_speed * delta
		camera_rotation.x += pitch_axis * key_rotate_speed * delta
		_clamp_pitch()


func _unhandled_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked():
		return
	_sync_shift_lock_state()

	if event.is_action_pressed("shift_lock") and not event.is_echo():
		set_shift_lock(not shift_locked)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("toggle_pov") and not event.is_echo():
		toggle_pov()
		get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseButton and event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
		if web_auto_pointer_lock and OS.has_feature("web") and not shift_locked \
				and event.button_index == MOUSE_BUTTON_LEFT:
			set_shift_lock(true)
		match event.button_index:
			MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
				_drag_state = DragState.ROTATING
			MOUSE_BUTTON_LEFT:
				# Defer until motion so gameplay clicks (gather/build/orders) resolve first.
				_drag_state = DragState.PENDING
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION and _drag_state != DragState.NONE and not shift_locked:
		if _drag_state == DragState.PENDING:
			_drag_state = DragState.ROTATING if _left_drag_allowed() else DragState.BLOCKED
		if _drag_state == DragState.ROTATING:
			camera_rotation.y -= event.relative.x * drag_sensitivity
			camera_rotation.x -= event.relative.y * drag_sensitivity
			_clamp_pitch()


func _input(event: InputEvent) -> void:
	if intro_playing:
		if _intro_time > intro_skip_delay \
				and ((event is InputEventKey and event.pressed and not event.echo and event.keycode != KEY_ESCAPE) \
				or (event is InputEventMouseButton and event.pressed) \
				or (event is InputEventScreenTouch and event.pressed)):
			skip_intro()
			get_viewport().set_input_as_handled()
		return

	if Globals.is_gameplay_input_blocked():
		_touch_points.clear()
		_pinch_last_dist = 0.0
		return

	if event is InputEventScreenTouch:
		if event.index != Globals.mobile_joystick_touch:
			if event.pressed:
				_touch_points[event.index] = event.position
			else:
				_touch_points.erase(event.index)
			if _touch_points.size() < 2:
				_pinch_last_dist = 0.0
	elif event is InputEventScreenDrag and event.index != Globals.mobile_joystick_touch and _touch_points.has(event.index):
		_touch_points[event.index] = event.position
		if _touch_points.size() >= 2:
			var pts := _touch_points.values()
			var dist := (pts[0] as Vector2).distance_to(pts[1] as Vector2)
			if _pinch_last_dist > 0.0:
				zoom = clampf(zoom - (dist - _pinch_last_dist) * 0.03, min_zoom, max_zoom)
			_pinch_last_dist = dist
		elif _left_drag_allowed():
			camera_rotation.y -= event.relative.x * drag_sensitivity
			camera_rotation.x -= event.relative.y * drag_sensitivity
			_clamp_pitch()

	if (shift_locked or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED) and event is InputEventMouseMotion:
		camera_rotation.y -= event.relative.x * shift_lock_sensitivity
		camera_rotation.x -= event.relative.y * shift_lock_sensitivity
		_clamp_pitch()

	if event is InputEventMouseButton and not event.pressed \
			and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		_drag_state = DragState.NONE

	if event is InputEventPanGesture:
		var pan: Vector2 = event.delta.clamp(Vector2(-pan_max_delta, -pan_max_delta), Vector2(pan_max_delta, pan_max_delta))
		camera_rotation.y -= pan.x * pan_sensitivity
		camera_rotation.x -= pan.y * pan_sensitivity
		_clamp_pitch()
	elif event is InputEventMouseButton and event.pressed and _web_wheel() \
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		var amount := clampf(event.factor, 0.0, 2.0)
		var zoom_step := amount * (pinch_zoom_speed if (event.ctrl_pressed or event.meta_pressed) else wheel_zoom_speed)
		var orbit_step := amount * wheel_rotate_sensitivity
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				zoom = clampf(zoom - zoom_step, min_zoom, max_zoom)
			MOUSE_BUTTON_WHEEL_DOWN:
				zoom = clampf(zoom + zoom_step, min_zoom, max_zoom)
			MOUSE_BUTTON_WHEEL_LEFT:
				camera_rotation.y -= orbit_step
			MOUSE_BUTTON_WHEEL_RIGHT:
				camera_rotation.y += orbit_step
		get_viewport().set_input_as_handled()
	elif event is InputEventMagnifyGesture:
		zoom = clampf(zoom / event.factor, min_zoom, max_zoom)


func is_open() -> bool:
	return intro_playing


func play_intro() -> void:
	if _intro_started:
		return
	_intro_started = true
	if not _can_play_intro():
		intro_blend = 1.0
		return
	_intro_origin = camera.global_transform
	_has_intro_origin = true
	intro_playing = true
	_intro_time = 0.0
	_intro_skipping = false
	_tp_pos_valid = false
	intro_blend = 0.0
	cancel_gameplay_input()
	intro_player.stop()
	intro_player.play(intro_animation)


func skip_intro() -> void:
	if not intro_playing or _intro_skipping:
		return
	_intro_skipping = true
	intro_player.pause()
	_intro_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro_tween.tween_property(self, "intro_blend", 1.0, intro_skip_duration)
	_intro_tween.finished.connect(_end_intro)


func toggle_pov() -> void:
	var min_tp := first_person_distance + first_person_hysteresis + 0.5
	if _first_person:
		zoom = clampf(_third_person_zoom, min_tp, max_zoom)
		_held_length = INF
		spring_arm.spring_length = zoom
		_first_person = false
	else:
		if zoom >= min_tp:
			_third_person_zoom = zoom
		zoom = min_zoom
		spring_arm.spring_length = zoom
		_first_person = true


func set_shift_lock(on: bool) -> void:
	shift_locked = on
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE
	_pointer_lock_pending_until_msec = Time.get_ticks_msec() + POINTER_LOCK_PENDING_MSEC if (on and OS.has_feature("web")) else 0
	if crosshair != null:
		crosshair.visible = on
	_drag_state = DragState.NONE


func cancel_gameplay_input() -> void:
	zoom_speed = 0.0
	_drag_state = DragState.NONE
	_touch_points.clear()
	_pinch_last_dist = 0.0


func _can_play_intro() -> bool:
	return intro_enabled and intro_start != null and intro_player != null and intro_player.has_animation(intro_animation)


func _on_intro_finished(anim_name: StringName) -> void:
	if anim_name == intro_animation:
		_end_intro()


func _end_intro() -> void:
	if not intro_playing:
		return
	if _intro_tween != null and _intro_tween.is_valid():
		_intro_tween.kill()
	_intro_tween = null
	_intro_skipping = false
	intro_playing = false
	intro_blend = 1.0
	cancel_gameplay_input()


func _apply_intro_blend() -> void:
	if intro_blend >= 1.0 or intro_start == null:
		return
	var from := _intro_origin if _has_intro_origin else intro_start.global_transform
	var to := camera.global_transform
	camera.global_position = from.origin.lerp(to.origin, intro_blend)
	camera.global_basis = Basis(from.basis.get_rotation_quaternion().slerp(to.basis.get_rotation_quaternion(), intro_blend))


func _place_backdrop_orbit(delta: float) -> void:
	Globals.menu_backdrop_time += delta
	Globals.menu_backdrop_angle += deg_to_rad(2.5) * delta
	var pivot := Vector3(-4.0, 5.0, -14.0)
	var offset := Vector3(cos(Globals.menu_backdrop_angle) * 30.0, 14.0 + sin(Globals.menu_backdrop_time * 0.2) * 0.8, sin(Globals.menu_backdrop_angle) * 30.0)
	_intro_origin = Transform3D(Basis.IDENTITY, pivot + offset).looking_at(pivot, Vector3.UP)
	_has_intro_origin = true


func _update_canopy() -> void:
	var params := PhysicsPointQueryParameters3D.new()
	params.position = target.global_position + Vector3.UP * eye_height
	params.collision_mask = canopy_collision_mask
	params.collide_with_bodies = true

	var inside: Array[RID] = []
	for hit in get_world_3d().direct_space_state.intersect_point(params, 8):
		var body := hit.get("collider") as Node
		if body != null and body.get_parent() is Gatherable:
			inside.append(hit["rid"])

	for rid in _canopy_excluded:
		if not inside.has(rid):
			spring_arm.remove_excluded_object(rid)

	var entered := false
	for rid in inside:
		if not _canopy_excluded.has(rid):
			spring_arm.add_excluded_object(rid)
			entered = true

	_canopy_excluded = inside
	if entered:
		_held_length = INF
		_clear_time = 0.0


func _update_spring_length(delta: float) -> void:
	# Compare hit length against last frame's applied length (SpringArm updates in physics).
	var applied_last := spring_arm.spring_length
	var hit := spring_arm.get_hit_length()
	if zoom > _last_zoom + 0.001:
		_held_length = INF
		_clear_time = 0.0
	elif hit < applied_last - 0.05:
		_held_length = hit
		_clear_time = 0.0
	else:
		_clear_time += delta
		if _held_length < zoom and _clear_time > zoom_recover_delay:
			_held_length = minf(_held_length + zoom_recover_speed * delta, zoom)
			if _held_length >= zoom:
				_held_length = INF
	_last_zoom = zoom
	spring_arm.spring_length = minf(zoom, _held_length)


## 0 in third person, 1 in first person, eased through the transition (what carried items use to get out of the eyes' way)
func first_person_amount() -> float:
	return smoothstep(0.0, 1.0, _fp_blend)


func _update_first_person() -> void:
	var dist := spring_arm.spring_length
	if not _first_person and dist < first_person_distance:
		_first_person = true
	elif _first_person and dist > first_person_distance + first_person_hysteresis:
		_first_person = false


func _set_player_visual_hidden(hidden: bool) -> void:
	if target == null or hidden == _visual_hidden:
		return
	_visual_hidden = hidden
	var node := target.get_node_or_null(player_visual_path)
	if node is GeometryInstance3D:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if hidden else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	elif node is Node3D:
		node.visible = not hidden


func _clear_of_player(pos: Vector3) -> Vector3:
	if target == null or min_camera_distance <= 0.0:
		return pos
	var head := target.global_position + Vector3.UP * head_height
	var offset := pos - head
	if offset.length() >= min_camera_distance:
		return pos
	var dir := offset.normalized() if offset.length() > 0.01 else (copy_target.global_position - head).normalized()
	if dir == Vector3.ZERO:
		dir = global_basis.z
	return head + dir * min_camera_distance


func _web_wheel() -> bool:
	return web_wheel_handling and OS.has_feature("web")


func _clamp_pitch() -> void:
	if view_angle_restricted:
		camera_rotation.x = clampf(camera_rotation.x, min_tilt_limit, max_tilt_limit)


func _sync_shift_lock_state() -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_pointer_lock_pending_until_msec = 0
		if not shift_locked:
			shift_locked = true
			if crosshair != null:
				crosshair.visible = true
			_drag_state = DragState.NONE
		return
	if not shift_locked:
		return
	if Time.get_ticks_msec() >= _pointer_lock_pending_until_msec:
		set_shift_lock(false)


func _left_drag_allowed() -> bool:
	var player = Globals.player
	if player != null and player.has_method("is_working") and player.is_working():
		return false
	var builder = Globals.builder
	if builder != null and builder.build_mode:
		return false
	var selector = get_tree().get_first_node_in_group("citizen_selector")
	if selector != null and selector.selected_citizen != null:
		return false
	return true
