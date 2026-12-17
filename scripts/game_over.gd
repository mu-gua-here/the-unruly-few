extends CanvasLayer
class_name GameOverScreen

## Shown when the player dies or the last citizen does (offline only, see Globals.trigger_game_over).
## Leaves the world unpaused so the death animation and surrounding citizens remain visible.
## Restart reloads the scene for a fresh world. The nodes are in main.tscn (GameOver/...).

const FADE_DURATION := 1.2

@export var title_label: Label
@export var reason_label: Label
@export var restart_button: Button
@export var quit_button: Button
@export var dim_rect: Control
@export var top_panel: Control
@export var bottom_panel: Control
@export var eyebrow_label: Label
@export var days_value_label: Label
@export var citizens_value_label: Label
@export var discoveries_value_label: Label

var _entrance_tween: Tween
var _audio_faded := false
var _saved_master_db := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	add_to_group("gameplay_input_blocker") # Globals.is_gameplay_input_blocked(): nothing underneath reacts while this is up
	Globals.game_over.connect(_on_game_over)
	restart_button.pressed.connect(_on_restart_pressed)
	quit_button.pressed.connect(_on_quit_pressed)


func _exit_tree() -> void:
	_restore_audio()


func _restore_audio() -> void:
	if _entrance_tween != null and _entrance_tween.is_valid():
		_entrance_tween.kill()
		_entrance_tween = null
	if _audio_faded:
		AudioServer.set_bus_volume_db(0, _saved_master_db)
		_audio_faded = false


func _on_quit_pressed() -> void:
	quit_button.disabled = true
	restart_button.disabled = true
	var network := Globals.network as Network
	if network != null:
		quit_button.text = "Saving..."
		await network.save_cloud_profile()
	Globals.is_game_over = false
	visible = false
	_restore_audio()
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")


func is_open() -> bool:
	return visible


func _on_game_over(reason: String) -> void:
	reason_label.text = reason
	if restart_button != null:
		restart_button.text = "Restart" if Globals.is_offline() else "Respawn"
	if eyebrow_label != null:
		eyebrow_label.text = "THE SETTLEMENT HAS FALLEN" if "settlement" in reason.to_lower() else "YOUR JOURNEY HAS ENDED"
	_update_summary_stats()
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	restart_button.grab_focus()
	_play_entrance()


func _update_summary_stats() -> void:
	if days_value_label != null:
		var days := Globals.game_days()
		days_value_label.text = ("%.1f" % days) if days < 10.0 else str(floori(days))
	if citizens_value_label != null:
		var living := 0
		for node in get_tree().get_nodes_in_group("citizen"):
			var citizen := node as Node3D
			if citizen != null and not bool(citizen.get("is_corpse")) and not citizen.is_queued_for_deletion():
				living += 1
		citizens_value_label.text = str(living)
	if discoveries_value_label != null:
		discoveries_value_label.text = str(Globals.innovation.known.size()) if Globals.innovation != null else "0"


func _set_master_bus_db(db: float) -> void:
	AudioServer.set_bus_volume_db(0, db)


func _play_entrance() -> void:
	if _entrance_tween != null and _entrance_tween.is_valid():
		_entrance_tween.kill()
	if not _audio_faded:
		_saved_master_db = AudioServer.get_bus_volume_db(0)
		_audio_faded = true
	_entrance_tween = create_tween()
	_entrance_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_entrance_tween.set_parallel(true)
	if dim_rect != null:
		dim_rect.modulate.a = 0.0
		_entrance_tween.tween_property(dim_rect, "modulate:a", 1.0, FADE_DURATION).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_entrance_tween.tween_method(_set_master_bus_db, _saved_master_db, -80.0, FADE_DURATION).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	if top_panel != null:
		top_panel.modulate.a = 0.0
		_entrance_tween.tween_property(top_panel, "modulate:a", 1.0, 0.55).set_delay(0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if bottom_panel != null:
		bottom_panel.modulate.a = 0.0
		_entrance_tween.tween_property(bottom_panel, "modulate:a", 1.0, 0.55).set_delay(0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _on_restart_pressed() -> void:
	Globals.is_game_over = false
	visible = false
	_restore_audio()
	if Globals.is_offline():
		get_tree().reload_current_scene()
	elif Globals.player != null and Globals.player.has_method("respawn"):
		Globals.player.call("respawn")
