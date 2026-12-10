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

@onready var _account_status := %AccountStatusLabel as Label
@onready var _account_button := %AccountButton as Button
@onready var _account_modal := %AccountModal as Control
@onready var _account_modal_title := %AccountModalTitle as Label
@onready var _account_modal_subtitle := %AccountModalSubtitle as Label
@onready var _email_edit := %EmailEdit as LineEdit
@onready var _account_username_edit := %AccountUsernameEdit as LineEdit
@onready var _password_edit := %PasswordEdit as LineEdit
@onready var _verify_code_edit := %VerifyCodeEdit as LineEdit
@onready var _account_error := %AccountErrorLabel as Label
@onready var _account_submit := %AccountSubmitButton as Button
@onready var _account_switch := %AccountSwitchButton as Button
@onready var _account_logout := %AccountLogoutButton as Button
@onready var _account_close := %AccountCloseButton as Button

var _loading_scene := false
var _signup_mode := false
var _needs_verification := false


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
	_quit.pressed.connect(_on_quit_pressed)
	_name_edit.text_submitted.connect(func(_text: String): _start(false))
	_name_edit.text_changed.connect(func(_text: String): _error.text = "")

	_account_button.pressed.connect(_open_account_modal)
	_account_submit.pressed.connect(_on_account_submit)
	_account_switch.pressed.connect(_toggle_account_mode)
	_account_logout.pressed.connect(_on_account_logout)
	_account_close.pressed.connect(_close_account_modal)
	_password_edit.text_submitted.connect(func(_t: String): _on_account_submit())
	_verify_code_edit.text_submitted.connect(func(_t: String): _on_account_submit())
	CloudAccount.auth_changed.connect(_on_auth_changed)
	_refresh_account_ui()
	_restore_account_session()

	# On a phone the browser only opens the keyboard from a real tap, so focusing here would just hide the caret
	if not Globals.is_mobile():
		_name_edit.grab_focus()
		_name_edit.select_all()


func _restore_account_session() -> void:
	await CloudAccount.try_restore_session()
	if is_inside_tree():
		_refresh_account_ui()


func _on_auth_changed(_logged_in: bool, _account_name: String) -> void:
	_refresh_account_ui()


func _refresh_account_ui() -> void:
	if CloudAccount.is_logged_in():
		var acct := CloudAccount.username if not CloudAccount.username.is_empty() else "Player"
		_account_status.text = "Signed in as %s — stats, inventory & colour sync to cloud." % acct
		_account_button.text = "Account (%s)" % acct
		if _name_edit.text.strip_edges().is_empty() and not CloudAccount.username.is_empty():
			_name_edit.text = Network.sanitize_name(CloudAccount.username)
	else:
		_account_status.text = "Playing as Guest — progress won't be saved if you leave."
		_account_button.text = "Sign In / Sign Up"


func _open_account_modal() -> void:
	_account_error.text = ""
	_needs_verification = false
	_signup_mode = false
	_verify_code_edit.text = ""
	_password_edit.text = ""
	_sync_account_modal()
	_account_modal.visible = true


func _close_account_modal() -> void:
	_account_modal.visible = false


func _toggle_account_mode() -> void:
	_signup_mode = not _signup_mode
	_needs_verification = false
	_account_error.text = ""
	_sync_account_modal()


func _sync_account_modal() -> void:
	var logged_in := CloudAccount.is_logged_in()
	_email_edit.visible = not logged_in
	_password_edit.visible = not logged_in and not _needs_verification
	_account_username_edit.visible = not logged_in and _signup_mode and not _needs_verification
	_verify_code_edit.visible = not logged_in and _needs_verification
	_account_submit.visible = not logged_in
	_account_switch.visible = not logged_in and not _needs_verification
	_account_logout.visible = logged_in
	if logged_in:
		_account_modal_title.text = "Account"
		_account_modal_subtitle.text = "Signed in as %s (%s).\nYour stats, carried inventory, and colour are saved to GD-Sync." % [
			CloudAccount.username,
			CloudAccount.email if not CloudAccount.email.is_empty() else "session"
		]
	elif _needs_verification:
		_account_modal_title.text = "Verify Email"
		_account_modal_subtitle.text = "Enter the verification code sent to %s." % _email_edit.text.strip_edges()
		_account_submit.text = "Verify & Sign In"
	elif _signup_mode:
		_account_modal_title.text = "Sign Up"
		_account_modal_subtitle.text = "Create a GD-Sync account to keep your stats, inventory, and colour."
		_account_submit.text = "Create Account"
		_account_switch.text = "Already have an account? Sign In"
	else:
		_account_modal_title.text = "Sign In"
		_account_modal_subtitle.text = "Sign in to load your saved player stats, inventory, and colour."
		_account_submit.text = "Sign In"
		_account_switch.text = "Need an account? Sign Up"


func _on_account_submit() -> void:
	if CloudAccount.is_busy():
		return
	_account_error.text = ""
	_account_submit.disabled = true
	var res: Dictionary
	if _needs_verification:
		res = await CloudAccount.verify_email(_email_edit.text, _verify_code_edit.text)
		_account_submit.disabled = false
		if res["ok"]:
			_close_account_modal()
		else:
			_account_error.text = res["error"]
		return
	if _signup_mode:
		res = await CloudAccount.register(_email_edit.text, _account_username_edit.text, _password_edit.text)
		_account_submit.disabled = false
		if res["ok"]:
			_close_account_modal()
		elif res.get("needs_verification", false):
			_needs_verification = true
			_account_error.text = res["error"]
			_sync_account_modal()
		else:
			_account_error.text = res["error"]
		return
	res = await CloudAccount.login(_email_edit.text, _password_edit.text)
	_account_submit.disabled = false
	if res["ok"]:
		_close_account_modal()
	elif res.get("needs_verification", false):
		_needs_verification = true
		_account_error.text = res["error"]
		_sync_account_modal()
	else:
		_account_error.text = res["error"]


func _on_account_logout() -> void:
	if CloudAccount.is_busy():
		return
	_account_logout.disabled = true
	await CloudAccount.logout()
	_account_logout.disabled = false
	_close_account_modal()


func _on_quit_pressed() -> void:
	if CloudAccount.is_logged_in():
		GDSync.quit()
	else:
		get_tree().quit()


func _start(offline: bool) -> void:
	if _loading_scene:
		return
	var clean := Network.sanitize_name(_name_edit.text)
	if clean.length() < Network.MIN_NAME_LENGTH:
		_error.text = "Please enter at least %d characters." % Network.MIN_NAME_LENGTH
		return
	var problem := NameFilter.rejection_reason(clean)
	if not problem.is_empty():
		_error.text = problem
		return
	Globals.came_from_menu = true
	Globals.menu_player_name = clean
	Globals.menu_offline = offline
	PolicyEngine.reset_for_new_game()
	ZoneMap.load_custom_defs([])
	_loading_scene = true
	$Center.visible = false
	_account_modal.visible = false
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
