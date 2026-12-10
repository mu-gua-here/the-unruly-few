extends CanvasLayer
class_name LoadingScreen

## Full-screen cover shown while the game loads and while joining a server. The main menu shows it during the scene load and
## Network (network.gd) keeps it up through connecting, joining the lobby and receiving the host's world snapshot. The UI is
## scenes/ui/loading_screen.tscn; this script only drives it.
##
## It blocks gameplay input while it is up (the "gameplay_input_blocker" group, see Globals.is_gameplay_input_blocked).

## The game behind the cover is ready and the cover starts to fade out
signal finished
## The player pressed Cancel
signal cancelled

const FADE_SECONDS := 0.4
const BAR_SPEED := 0.6 # bar fills this much of its length per second, so a jump in progress still looks smooth
const TIP_SECONDS := 6.0
const TIPS := [
	"Citizens look to you for direction. Neglect them and they will stop listening.",
	"Walk up to a citizen and click them to give orders.",
	"Fruit bushes regrow one fruit at a time. Trees take much longer.",
	"Every citizen needs food and a roof. Huts come first.",
	"The rules you write shape how your people live.",
	"Sleep through the night near a shelter to recover your energy.",
]

@export var transparent_background := false
@export var blur_background := false

@onready var _root := %Root as Control
@onready var _background := $Root/Background as ColorRect
@onready var _blur_overlay := get_node_or_null("Root/BlurOverlay") as ColorRect
@onready var _message := %MessageLabel as Label
@onready var _bar := %ProgressBar as ProgressBar
@onready var _tip := %TipLabel as Label
@onready var _cancel := %CancelButton as Button

const HIDDEN_HUDS: PackedStringArray = [
	"PlayerHUD",
	"BuilderHUD",
	"ShiftLockHUD",
	"NetworkHUD",
	"ResearchHUD",
	"InventoryBar",
	"MobileHUD",
	"FpsLayer",
	"CitizenSelector/UI",
	"Player/GrabHUD",
]

var _showing := false
var _target := 0.0
var _tip_left := 0.0
var _tip_index := 0
var _fade: Tween
var _hidden_huds: Array[CanvasLayer] = []


func _ready() -> void:
	add_to_group("gameplay_input_blocker")
	add_to_group("loading_screen")
	_cancel.pressed.connect(func(): cancelled.emit())
	_tip_index = randi() % TIPS.size()
	if _background != null:
		_background.visible = not transparent_background and not blur_background
	if _blur_overlay != null:
		_blur_overlay.visible = blur_background and not transparent_background
	visible = false


func _process(delta: float) -> void:
	if not _showing:
		return
	_bar.value = move_toward(_bar.value, _target, BAR_SPEED * delta)
	_tip_left -= delta
	if _tip_left <= 0.0:
		_tip_left = TIP_SECONDS
		_tip.text = TIPS[_tip_index]
		_tip_index = (_tip_index + 1) % TIPS.size()


## Globals.is_gameplay_input_blocked() asks this
func is_open() -> bool:
	return _showing


func is_showing() -> bool:
	return _showing


## Shows the cover straight away at `progress` (0..1)
func begin(message: String, progress := 0.0) -> void:
	if _fade != null:
		_fade.kill()
	_showing = true
	visible = true
	_root.modulate.a = 1.0
	_message.text = message
	_target = clampf(progress, 0.0, 1.0)
	_bar.value = _target
	_tip_left = 0.0 # the first tip is picked on the next frame
	_set_huds_hidden(true)
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func set_message(message: String) -> void:
	_message.text = message


## The bar eases towards this (0..1)
func set_progress(progress: float) -> void:
	_target = clampf(progress, 0.0, 1.0)


func show_cancel(on: bool) -> void:
	_cancel.visible = on


## Done: fills the bar, hands control back (`finished`) and fades the cover out
func finish() -> void:
	if not _showing:
		return
	_showing = false
	_target = 1.0
	_bar.value = 1.0
	_set_huds_hidden(false)
	finished.emit()
	_fade = create_tween()
	_fade.tween_property(_root, "modulate:a", 0.0, FADE_SECONDS)
	_fade.finished.connect(func(): visible = false)


func _set_huds_hidden(hidden: bool) -> void:
	if hidden:
		var root := get_parent()
		if root == null:
			return
		for node_path in HIDDEN_HUDS:
			var hud := root.get_node_or_null(node_path) as CanvasLayer
			if hud != null and hud.visible and not _hidden_huds.has(hud):
				_hidden_huds.append(hud)
				hud.visible = false
	else:
		for hud in _hidden_huds:
			if is_instance_valid(hud):
				hud.visible = true
		_hidden_huds.clear()
