extends CanvasLayer

## Mobile touch HUD: joystick bottom-right, a column of context buttons to its left that shows ONLY the actions that apply
## right now (Player.mobile_context_actions), Jump / Sprint bottom-left, mode buttons top-right.
##
## Godot's Button only reacts to the ONE touch that gets emulated as a mouse, so while a thumb holds the joystick no other
## button would respond (no jumping while moving). So every HUD button is driven from raw touch events here instead (each
## finger is tracked by its index, like the joystick), and the buttons themselves are mouse_filter = Ignore (visual only).

const CONTEXT_POLL_INTERVAL := 0.1 # seconds between asking the player what's applicable (it scans citizens / corpses)
const DROP_ALL_HOLD_MS := 900 # matches Player.DROP_ALL_HOLD: a longer press drops everything, a tap drops one
const HIT_PADDING := 3.0 # px added around each button so thumbs don't miss
const PRESSED_TINT := Color(0.7, 0.7, 0.7)
const TAP_VIBRATE_MS := 18
const MOUSE_POINTER := -100 # pointer id for a real mouse (touchscreen laptops)

@onready var _root: Control = $SafeArea
@onready var _rotate_btn: Button = $SafeArea/TopButtons/RotateButton
@onready var _sprint_btn: Button = $SafeArea/MoveButtons/SprintButton

@onready var _context_buttons := {
	"drop": $SafeArea/ContextButtons/DropButton,
	"feedback": $SafeArea/ContextButtons/FeedbackButton,
	"eat": $SafeArea/ContextButtons/EatButton,
	"sleep": $SafeArea/ContextButtons/SleepButton,
	"bury": $SafeArea/ContextButtons/BuryButton,
	"attack": $SafeArea/ContextButtons/AttackButton,
	"destroy": $SafeArea/ContextButtons/DestroyButton,
}

var _poll_timer := 0.0
var _drop_down_ms := 0
var _bindings: Dictionary = {} # Button -> {"down": Callable, "up": Callable}
var _held: Dictionary = {} # pointer id (touch index / MOUSE_POINTER) -> Button it is holding


func _ready() -> void:
	visible = Globals.is_mobile()
	if not visible:
		set_process(false)
		set_process_input(false)
		return
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)

	_sprint_btn.toggled.connect(func(on: bool): Globals.mobile_sprint = on)

	_bind($SafeArea/MoveButtons/JumpButton, _press_action.bind(&"player_jump", true), _press_action.bind(&"player_jump", false))
	_bind(_sprint_btn, func(): _sprint_btn.button_pressed = not _sprint_btn.button_pressed)

	# Drop: tap = put down the top item (Q), hold = put down everything (hold E, the "grab" action)
	_bind(_context_buttons["drop"], _on_drop_down, _on_drop_up)
	_bind(_context_buttons["attack"], _on_attack_pressed)
	_bind(_context_buttons["destroy"], _on_destroy_pressed)
	var ignite_btn := _context_buttons["destroy"].duplicate() as BaseButton
	if ignite_btn != null:
		ignite_btn.name = "IgniteButton"
		if ignite_btn is Button:
			(ignite_btn as Button).text = "Ignite"
		$SafeArea/ContextButtons.add_child(ignite_btn)
		_context_buttons["ignite"] = ignite_btn
		_bind(ignite_btn, _on_ignite_pressed)
	_bind(_context_buttons["feedback"], _on_feedback_pressed)
	_bind(_context_buttons["eat"], _set_player_flag.bind("mobile_eat_held", true), _set_player_flag.bind("mobile_eat_held", false))
	_bind(_context_buttons["bury"], _set_player_flag.bind("mobile_bury_held", true), _set_player_flag.bind("mobile_bury_held", false))
	_bind(_context_buttons["sleep"], _on_sleep_button.bind(true), _on_sleep_button.bind(false))

	# Build and Policy are not input actions on touch: the consumers listen for key events (Builder._unhandled_key_input,
	# PolicyEditor._unhandled_input), which an InputEventAction never reaches. So call them directly.
	_bind($SafeArea/TopButtons/BuildButton, _toggle_build_mode)
	_bind(_rotate_btn, _tap_action.bind(&"rotate"))
	_bind($SafeArea/TopButtons/PolicyButton, _toggle_policy_editor)
	_bind($SafeArea/TopButtons/MenuButton, _tap_action.bind(&"pause_menu"))


func _process(delta: float) -> void:
	var blocked := Globals.is_gameplay_input_blocked()
	_root.visible = not blocked
	var builder = Globals.builder
	_rotate_btn.visible = builder != null and bool(builder.get("build_mode"))
	if blocked:
		if not _held.is_empty():
			_cancel_all_holds() # a menu opened under a held finger: let go of everything
		return
	_poll_timer -= delta
	if _poll_timer <= 0.0:
		_poll_timer = CONTEXT_POLL_INTERVAL
		_refresh_context_buttons()


# --- Raw multitouch handling for the buttons ---

func _bind(btn: Button, down: Callable, up: Callable = Callable()) -> void:
	_bindings[btn] = {"down": down, "up": up}


func _input(event: InputEvent) -> void:
	if not _root.is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			var btn := _button_at(touch.position)
			if btn != null:
				_pointer_down(touch.index, btn)
				get_viewport().set_input_as_handled() # not a camera touch, not a click on the world behind
		elif _held.has(touch.index):
			_pointer_up(touch.index)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		if _held.has((event as InputEventScreenDrag).index):
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton or event is InputEventMouseMotion:
		_handle_mouse(event as InputEventMouse)


func _handle_mouse(event: InputEventMouse) -> void:
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		# The twin mouse event a touch generates: swallow it over a button so it can't click the world behind the HUD
		if _button_at(event.position) != null:
			get_viewport().set_input_as_handled()
		return
	if not event is InputEventMouseButton or (event as InputEventMouseButton).button_index != MOUSE_BUTTON_LEFT:
		return
	if (event as InputEventMouseButton).pressed:
		var btn := _button_at(event.position)
		if btn != null:
			_pointer_down(MOUSE_POINTER, btn)
			get_viewport().set_input_as_handled()
	elif _held.has(MOUSE_POINTER):
		_pointer_up(MOUSE_POINTER)
		get_viewport().set_input_as_handled()


func _button_at(pos: Vector2) -> Button:
	for key in _bindings:
		var btn := key as Button
		if btn.is_visible_in_tree() and btn.get_global_rect().grow(HIT_PADDING).has_point(pos):
			return btn
	return null


func _pointer_down(id: int, btn: Button) -> void:
	if _held.values().has(btn):
		return # a second finger on a button that's already held does nothing
	_held[id] = btn
	btn.modulate = PRESSED_TINT
	Input.vibrate_handheld(TAP_VIBRATE_MS)
	var down: Callable = _bindings[btn]["down"]
	if down.is_valid():
		down.call()


func _pointer_up(id: int) -> void:
	var btn: Button = _held.get(id)
	_held.erase(id)
	if btn == null:
		return
	btn.modulate = Color.WHITE
	var up: Callable = _bindings[btn]["up"]
	if up.is_valid():
		up.call()


## Drop a finger's grip on a button WITHOUT running its release action (the button vanished or a menu opened)
func _forget_button(btn: Button) -> void:
	for id in _held.keys():
		if _held[id] == btn:
			_held.erase(id)
	btn.modulate = Color.WHITE


func _cancel_all_holds() -> void:
	for id in _held.keys():
		(_held[id] as Button).modulate = Color.WHITE
	_held.clear()
	Input.action_release(&"player_jump")
	Input.action_release(&"drop")
	_set_player_flag("mobile_eat_held", false)
	_set_player_flag("mobile_bury_held", false)
	_on_sleep_button(false)


## Show only the buttons for what the player can do right now
func _refresh_context_buttons() -> void:
	var player = Globals.player
	var available := PackedStringArray()
	if player != null and player.has_method("mobile_context_actions"):
		available = player.call("mobile_context_actions")
	if _feedback_board_in_reach() != null:
		available.append("feedback") # phones have no E key to read the feedback board
	for id in _context_buttons:
		var btn: Button = _context_buttons[id]
		var applicable := available.has(id)
		if btn.visible and not applicable:
			_release_context(id) # the button vanished mid-press (e.g. the corpse got buried): don't leave its hold stuck on
			_forget_button(btn)
		btn.visible = applicable
	if player != null and _context_buttons["sleep"].visible:
		_context_buttons["sleep"].text = "Wake" if player.get("is_resting") == true else "Sleep"


func _release_context(id: String) -> void:
	match id:
		"drop":
			Input.action_release(&"drop")
		"eat":
			_set_player_flag("mobile_eat_held", false)
		"bury":
			_set_player_flag("mobile_bury_held", false)
		"sleep":
			_on_sleep_button(false)


func _apply_safe_area() -> void:
	var safe := DisplayServer.get_display_safe_area()
	var win_size := Vector2(DisplayServer.window_get_size())
	if win_size.x <= 0.0 or win_size.y <= 0.0:
		return
	var left_pad := maxf(safe.position.x, 12.0)
	var top_pad := maxf(safe.position.y, 12.0)
	var right_pad := maxf(win_size.x - safe.end.x, 12.0)
	var bottom_pad := maxf(win_size.y - safe.end.y, 12.0)
	_root.offset_left = left_pad
	_root.offset_top = top_pad
	_root.offset_right = -right_pad
	_root.offset_bottom = -bottom_pad


func _press_action(action: StringName, pressed: bool) -> void:
	if pressed:
		Input.action_press(action)
	else:
		Input.action_release(action)


func _tap_action(action: StringName) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	Input.parse_input_event(ev)
	var rel := InputEventAction.new()
	rel.action = action
	rel.pressed = false
	Input.parse_input_event(rel)


func _toggle_build_mode() -> void:
	var builder = Globals.builder
	if builder != null and builder.has_method("toggle_build_mode"):
		builder.call("toggle_build_mode")


func _toggle_policy_editor() -> void:
	var editor := get_tree().get_first_node_in_group("policy_editor")
	if editor != null and editor.has_method("toggle"):
		editor.call("toggle")


func _on_drop_down() -> void:
	_drop_down_ms = Time.get_ticks_msec()
	Input.action_press(&"drop") # tap drops one on down; holding >= DROP_ALL_HOLD drops all


func _on_drop_up() -> void:
	Input.action_release(&"drop")


func _set_player_flag(prop: String, value: bool) -> void:
	if Globals.player != null:
		Globals.player.set(prop, value)


func _on_feedback_pressed() -> void:
	var board := _feedback_board_in_reach()
	if board != null:
		board.open_feedback()


func _feedback_board_in_reach() -> FeedbackBoard:
	for node in get_tree().get_nodes_in_group("feedback_board"):
		var board := node as FeedbackBoard
		if board != null and board.can_open_now():
			return board
	return null


func _on_attack_pressed() -> void:
	if Globals.player != null and Globals.player.has_method("mobile_attack"):
		Globals.player.call("mobile_attack")


func _on_destroy_pressed() -> void:
	if Globals.player != null and Globals.player.has_method("mobile_destroy"):
		Globals.player.call("mobile_destroy")


func _on_ignite_pressed() -> void:
	if Globals.player != null and Globals.player.has_method("mobile_ignite"):
		Globals.player.call("mobile_ignite")


func _on_sleep_button(pressed: bool) -> void:
	if Globals.player != null and Globals.player.has_method("mobile_sleep_pressed"):
		Globals.player.call("mobile_sleep_pressed", pressed)
