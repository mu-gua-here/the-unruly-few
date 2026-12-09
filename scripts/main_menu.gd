extends Control

## Main menu (scenes/main_menu.tscn, the project's main scene): pick a name, then join the server or play offline.
## The choice goes to Network through Globals (came_from_menu / menu_player_name / menu_offline); Network then skips its own
## name dialog and carries on from the loading screen. The game scene is loaded in the background so the loading screen
## can show real progress.

const GAME_SCENE := "res://scenes/main.tscn"
const LOAD_SHARE := 0.35 # how much of the loading bar the scene load fills; Network fills the rest (connect, lobby, sync)

@onready var _name_edit := %NameEdit as LineEdit
@onready var _error := %ErrorLabel as Label
@onready var _join := %JoinButton as Button
@onready var _offline := %OfflineButton as Button
@onready var _quit := %QuitButton as Button
@onready var _version := %VersionLabel as Label
@onready var _loading := %LoadingScreen as LoadingScreen

var _loading_scene := false


func _ready() -> void:
	set_process(false)
	# Coming back from a game: nothing of that run should leak into the next one
	get_tree().paused = false
	Globals.is_game_over = false
	Globals.came_from_menu = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	_name_edit.max_length = Network.MAX_NAME_LENGTH
	_name_edit.text = Network.load_saved_name()
	_error.text = Globals.menu_notice # e.g. "the host sent invalid data"; shown once
	Globals.menu_notice = ""
	_version.text = "v%s" % ProjectSettings.get_setting("application/config/version", "")
	_quit.visible = not OS.has_feature("web") # a browser tab can't be quit from inside

	_join.pressed.connect(_start.bind(false))
	_offline.pressed.connect(_start.bind(true))
	_quit.pressed.connect(get_tree().quit)
	_name_edit.text_submitted.connect(func(_text: String): _start(false))
	_name_edit.text_changed.connect(func(_text: String): _error.text = "")

	# On a phone the browser only opens the keyboard from a real tap, so focusing here would just hide the caret
	if not Globals.is_mobile():
		_name_edit.grab_focus()
		_name_edit.select_all()


func _start(offline: bool) -> void:
	if _loading_scene:
		return
	var clean := Network.sanitize_name(_name_edit.text)
	if clean.length() < Network.MIN_NAME_LENGTH:
		_error.text = "Please enter at least %d characters." % Network.MIN_NAME_LENGTH
		return
	Globals.came_from_menu = true
	Globals.menu_player_name = clean
	Globals.menu_offline = offline
	PolicyEngine.reset_for_new_game()
	ZoneMap.load_custom_defs([])
	_loading_scene = true
	$Center.visible = false
	_loading.begin("Loading the world ...", 0.0)
	_loading.show_cancel(false) # the scene load can't be taken back; Network shows Cancel once it is connecting
	ResourceLoader.load_threaded_request(GAME_SCENE)
	set_process(true)


func _process(_delta: float) -> void:
	var progress: Array = []
	match ResourceLoader.load_threaded_get_status(GAME_SCENE, progress):
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_loading.set_progress(float(progress[0]) * LOAD_SHARE)
		ResourceLoader.THREAD_LOAD_LOADED:
			set_process(false)
			_loading.set_progress(LOAD_SHARE)
			_loading.set_message("Entering the world ...")
			await get_tree().process_frame # let that frame draw before the scene change freezes things for a moment
			get_tree().change_scene_to_packed(ResourceLoader.load_threaded_get(GAME_SCENE))
		_:
			set_process(false)
			_loading_scene = false
			Globals.came_from_menu = false
			$Center.visible = true
			_loading.finish()
			_error.text = "Could not load the game."
