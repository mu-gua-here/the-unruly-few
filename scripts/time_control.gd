extends Node
class_name TimeControl

## Game speed control, like a civ game's fast-forward. It sets Engine.time_scale, which scales EVERY delta in the game
## (_process and _physics_process), so the day/night cycle, hunger, regrowth, births and citizen AI all speed up together
## with no changes to those scripts. Use it to watch slow processes play out or to stress-test that nothing breaks.
##
## OFFLINE ONLY (Globals.is_offline: your own standalone copy of the world). Online the world clock is shared, so speeding it
## up locally would desync everyone: the keys do nothing there, for the host as well as clients, and the speed is forced back to 1x.
##
## Keys (input actions in Project Settings > Input Map): time_slower, time_faster, time_normal.
## Tuned for desktop/web playtesting: at high speeds the player and camera move faster too, since they run on the same delta.
## Sleeping (the player asleep) also speeds time up to at least `sleep_speed`, so the night passes quicker than awake.

## The selectable speeds, slowest to fastest. Keep the top one modest: physics has to run speed x 60 ticks a second.
@export var speeds: Array[float] = [0.5, 1.0, 2.0, 4.0, 8.0]
## Index into `speeds` the game starts at (1 = 1x with the default list).
@export var start_index := 1
## Speed (at least) while the player sleeps. Never lowers a faster speed picked by hand.
@export var sleep_speed := 6.0
## Physics steps allowed per rendered frame while sped up. Godot's default is 8, which at 8x only works at 60 FPS and
## makes the sim run slower than asked on the 30 FPS preset; this raises it so the speed actually holds.
@export var max_physics_steps_when_fast := 16
## Shows the current speed (top right). Hidden at 1x so it doesn't clutter the screen.
@export var speed_label: Label

var _index := 1
var _default_max_steps := 8


func _ready() -> void:
	_default_max_steps = Engine.max_physics_steps_per_frame
	_index = clampi(start_index, 0, maxi(speeds.size() - 1, 0))
	_apply_speed()


func _exit_tree() -> void:
	# Loading a save reloads the scene; never leave the engine sped up behind us
	Engine.time_scale = 1.0
	Engine.max_physics_steps_per_frame = _default_max_steps


func _unhandled_input(event: InputEvent) -> void:
	if not Globals.is_offline():
		return # game speed is for your own offline copy of the world only: online it would desync everyone
	if Globals.is_gameplay_input_blocked():
		return
	if event.is_echo():
		return
	if event.is_action_pressed("time_faster"):
		_set_index(_index + 1)
	elif event.is_action_pressed("time_slower"):
		_set_index(_index - 1)
	elif event.is_action_pressed("time_normal"):
		_set_index(speeds.find(1.0))
	else:
		return
	get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	# Follows going online / offline and the player falling asleep or waking up
	_apply_speed()


func _set_index(i: int) -> void:
	if speeds.is_empty():
		return
	_index = clampi(i, 0, speeds.size() - 1)
	_apply_speed()


## The speed that applies right now: 1x unless offline; offline, the picked speed, raised to sleep_speed while the player sleeps
func _effective_speed() -> float:
	if speeds.is_empty() or not Globals.is_offline():
		return 1.0
	var scale: float = speeds[_index]
	var player := Globals.player
	if player != null and bool(player.get("is_resting")):
		scale = maxf(scale, sleep_speed)
	return scale


func _apply_speed() -> void:
	var scale := _effective_speed()
	if is_equal_approx(scale, Engine.time_scale) and speed_label != null and speed_label.visible == not is_equal_approx(scale, 1.0):
		return
	Engine.time_scale = scale
	Engine.max_physics_steps_per_frame = max_physics_steps_when_fast if scale > 1.0 else _default_max_steps
	if speed_label:
		speed_label.visible = not is_equal_approx(scale, 1.0)
		speed_label.text = "Speed  %sx" % str(scale).trim_suffix(".0")
