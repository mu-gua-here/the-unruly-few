extends CanvasLayer
class_name SleepOverlay

## Black screen while the player sleeps (Player.is_resting, which is also true when passed out). Sits below the HUD layer, so
## the health / hunger / energy bars stay visible on the black. The nodes are in main.tscn (SleepOverlay/Black, /Label).

@export var black: ColorRect
@export var label: Label
## Fade in/out speed, in full fades per real second
@export var fade_speed := 1.5

var _alpha := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_apply()


func _process(delta: float) -> void:
	var player := Globals.player
	var asleep: bool = player != null and bool(player.get("is_resting"))
	# `delta` is scaled by the game speed (sleeping speeds time up): fade in real time
	var real_delta := delta / maxf(Engine.time_scale, 0.01)
	_alpha = move_toward(_alpha, 1.0 if asleep else 0.0, fade_speed * real_delta)
	_apply()


func _apply() -> void:
	visible = _alpha > 0.0
	if black != null:
		black.modulate.a = _alpha
	if label != null:
		label.modulate.a = _alpha
