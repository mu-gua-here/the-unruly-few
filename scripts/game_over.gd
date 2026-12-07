extends CanvasLayer
class_name GameOverScreen

## Shown when the player dies or the last citizen does (offline only, see Globals.trigger_game_over). The world is paused behind it.
## Restart reloads the scene for a fresh world. The nodes are in main.tscn (GameOver/...).

@export var title_label: Label
@export var reason_label: Label
@export var restart_button: Button
@export var quit_button: Button


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	add_to_group("gameplay_input_blocker") # Globals.is_gameplay_input_blocked(): nothing underneath reacts while this is up
	Globals.game_over.connect(_on_game_over)
	restart_button.pressed.connect(_on_restart_pressed)
	quit_button.pressed.connect(_on_quit_pressed)


func _on_quit_pressed() -> void:
	Globals.is_game_over = false
	visible = false
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")


func is_open() -> bool:
	return visible


func _on_game_over(reason: String) -> void:
	reason_label.text = reason
	visible = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	restart_button.grab_focus()


func _on_restart_pressed() -> void:
	Globals.is_game_over = false
	visible = false
	get_tree().paused = false
	get_tree().reload_current_scene()
