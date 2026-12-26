extends Node
class_name Network

## Multiplayer networking powered by GD-Sync (works on both Desktop and Web/HTML5 exports).
##
## Connects to GD-Sync, joins (or creates) a shared lobby, and uses GD-Sync's automatic host election:
## - The host simulates the world (`Globals.hosting_world = true`).
## - Other players in the lobby are clients (`Globals.online_client = true`).
## - If GD-Sync cannot be reached on the first attempt, falls back to offline standalone play.

const PROFILE_PATH := "user://profile.cfg" # on the web, user:// lives in the browser's IndexedDB, so it persists
const MAX_NAME_LENGTH := 16
const MIN_NAME_LENGTH := 2
const MENU_SCENE := "res://scenes/main_menu.tscn"
const SNAPSHOT_TIMEOUT := 45.0 # seconds to wait for the host's world snapshot before showing the game anyway (a competitive host loads last)
const MAX_LOBBY_PLAYERS := 4
const LOBBY_LIST_TIMEOUT := 8.0 # seconds to wait for the public lobby list before falling back to the single shared lobby
const MAX_LOBBY_ATTEMPTS := 4 # list -> join rounds (lobbies can fill up between listing and joining) before opening a new one
const LOBBY_CREATE_COOLDOWN_RETRY := 2.0
const MAX_LOBBY_CREATE_RETRIES := 4
const LOBBY_ID_CHARS := "abcdefghjkmnpqrstuvwxyz23456789"
## Player data key a competitive client sets once its game scene is up (the host waits for it, see waiting_room.gd)
const LOADED_KEY := "loaded"
## Public lobby tag holding the names of the players inside (new-line separated); the lobby page (lobby_browser.gd) lists them
const PLAYERS_TAG := "players"
## Public lobby tag holding the world's display name ("Ray's Tribe"); the lobby id stays as the short join code
const TITLE_TAG := "title"
const MAX_WORLD_TITLE_LENGTH := 24
const QUIT_SAVE_TIMEOUT := 6.0 # seconds the window close waits for the cloud save before quitting anyway

## Prefix of every lobby this game uses. Lobbies are named "<prefix>-<id>"; each holds MAX_LOBBY_PLAYERS players and is its own
## world. Joining picks the fullest lobby that still has room, and opens a fresh one when they are all full.
@export var lobby_name := "TheUnrulyFew"
@export var retry_seconds := 5.0
@export var connect_timeout := 60.0 # seconds before an attempt that neither succeeds nor fails is given up (covers LB retries + top-3 UDP + TCP fallback)
@export var net_player_scene: PackedScene
## Parent of all avatars. The GD-Sync Spawner NodeInstantiator targets here.
@export var net_players: Node3D
@export var status_label: Label
@export var code_label: Label
@export var players_label: Label
## Cover shown while connecting, joining the lobby and receiving the world (scenes/ui/loading_screen.tscn)
@export var loading_screen: LoadingScreen

@export_group("Username dialog")
@export var name_dialog: CanvasLayer
@export var name_edit: LineEdit
@export var name_error: Label
@export var name_confirm: Button

var player_name := ""
var player_color := Color.WHITE # random on the first visit, then remembered (see pick_player_color)
var _connected := false
var _ever_connected := false
var _standalone := false
var _connect_left := -1.0
var _retry_left := -1.0
var _status_update_left := 0.0
var _last_status := ""
var _names := {} # server only: peer id -> name
var _colors := {} # server only: peer id -> colour
var _register_times := {} # server only: peer id -> last register_player msec
var _awaiting_snapshot := false # joined as a client, the host's world snapshot has not arrived yet
var _snapshot_received := false
var _snapshot_left := -1.0
var _snapshot_retry_left := -1.0
var _register_left := 0.0 # client: seconds until the name is sent to the host again (until the roster lists us)
var _exiting := false
var _stopping_multiplayer := false
var _cloud_applied := false
var _quit_saved := false
var _current_lobby := "" # the lobby this client is joining or has joined
var _awaiting_lobby_list := false
var _lobby_list_left := -1.0
var _lobby_attempts := 0
var _lobby_create_retries := 0
var _lobby_create_retry_left := -1.0
var _pending_lobby_target := ""
var _legacy_lobby := false # the lobby list never arrived: use the single shared lobby (`lobby_name` itself) as before
var _chosen_lobby := false # the player picked an existing lobby on the main menu's lobby page
var _creating_chosen_lobby := false # the player clicked "Create New World" on the main menu's lobby page
var _published_players := "" # host only: the player list last written to the lobby's public tags
var _match_host_id := -1 # competitive: who hosts this match; it ends when they leave
var _title_raw := "" # the world title tag as last read, and its cleaned form (see _world_title)
var _title_clean := ""

@onready var spawner: NodeInstantiator = $Spawner
@onready var citizen_spawner: NodeInstantiator = $CitizenSpawner


func _ready() -> void:
	Globals.hosting_world = false
	Globals.online_client = true
	Globals.network = self
	lobby_name = Globals.lobby_prefix()
	GDSync.expose_func(register_player)
	GDSync.expose_func(apply_roster, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.connected.connect(_on_gdsync_connected)
	GDSync.connection_failed.connect(_on_connection_failed)
	GDSync.disconnected.connect(_on_server_disconnected)
	GDSync.lobby_joined.connect(_on_lobby_joined)
	GDSync.lobby_join_failed.connect(_on_lobby_join_failed)
	GDSync.lobbies_received.connect(_on_lobbies_received)
	GDSync.lobby_created.connect(_on_lobby_created)
	GDSync.lobby_creation_failed.connect(_on_lobby_creation_failed)
	GDSync.client_joined.connect(_on_peer_connected)
	GDSync.client_left.connect(_on_peer_disconnected)
	GDSync.host_changed.connect(_on_host_changed)
	if loading_screen != null:
		loading_screen.cancelled.connect(_on_loading_cancelled)
	var data_controller = GDSync._data_controller
	if data_controller != null:
		# Window close: GD-Sync's close handler quits right after updating the friend status, so the cloud save has to be
		# awaited here, while the tree is still running (an _exit_tree save would start too late to ever finish)
		data_controller.pre_quit_callable = _save_before_quit
	if Globals.world_sync != null:
		(Globals.world_sync as WorldSync).snapshot_loaded.connect(_on_snapshot_received)
	_ask_for_name()


func _process(delta: float) -> void:
	if _standalone:
		return
	if _connect_left >= 0.0:
		_connect_left -= delta
		if _connect_left < 0.0 and not _connected:
			push_warning("Network: GD-Sync connection timed out after %.1fs" % connect_timeout)
			_print_gdsync_log()
			_fail()
			return
	if _lobby_create_retry_left >= 0.0:
		_lobby_create_retry_left -= delta
		if _lobby_create_retry_left < 0.0:
			var target := _pending_lobby_target
			_pending_lobby_target = ""
			if not _ignoring_gdsync() and GDSync.is_active():
				_create_lobby(target)
	if _awaiting_lobby_list:
		_lobby_list_left -= delta
		if _lobby_list_left < 0.0:
			push_warning("Network: the public lobby list did not arrive, joining the shared lobby '%s'" % lobby_name)
			_awaiting_lobby_list = false
			_legacy_lobby = true
			_join_lobby(lobby_name)
	if _connected:
		# Sent until the host's roster lists us: one message can be lost to a host that is still loading or just taking over
		if Globals.online_client:
			_register_left -= delta
			if _register_left <= 0.0 and not _names.has(GDSync.get_client_id()) and GDSync.get_host() >= 0:
				_register_left = 2.0
				GDSync.call_func_on(GDSync.get_host(), register_player, player_name, player_color)
		if _awaiting_snapshot:
			_snapshot_left -= delta
			_snapshot_retry_left -= delta
			if _snapshot_retry_left <= 0.0 and Globals.world_sync != null:
				_snapshot_retry_left = 4.0
				var sync := Globals.world_sync as WorldSync
				if not sync.snapshot_started(): # asking again mid-transfer would send the whole world twice
					sync.request_snapshot()
			if _snapshot_left < 0.0:
				push_warning("Network: the host's world snapshot did not arrive, showing the game anyway")
				_finish_loading()
		else:
			_status_update_left -= delta
			if _status_update_left <= 0.0:
				_status_update_left = 0.5
				var count := net_players.get_child_count()
				var code := _lobby_label()
				var code_text := "" if code.is_empty() else "Code %s" % code.to_upper()
				var players_text := "%d player%s" % [count, "" if count == 1 else "s"]
				_set_network_boxes(_world_title(), code_text, players_text)
	elif _retry_left >= 0.0:
		_retry_left -= delta
		if _retry_left < 0.0:
			_connect()
		else:
			_set_status("Could not reach GD-Sync.\nRetrying in %d s ..." % ceili(_retry_left))
			_loading_stage("Could not reach the server.\nRetrying in %d s ..." % ceili(_retry_left), 0.5)


func _exit_tree() -> void:
	_exiting = true
	for pair in [
		[GDSync.connected, _on_gdsync_connected],
		[GDSync.connection_failed, _on_connection_failed],
		[GDSync.disconnected, _on_server_disconnected],
		[GDSync.lobby_joined, _on_lobby_joined],
		[GDSync.lobby_join_failed, _on_lobby_join_failed],
		[GDSync.lobbies_received, _on_lobbies_received],
		[GDSync.lobby_created, _on_lobby_created],
		[GDSync.lobby_creation_failed, _on_lobby_creation_failed],
		[GDSync.client_joined, _on_peer_connected],
		[GDSync.client_left, _on_peer_disconnected],
		[GDSync.host_changed, _on_host_changed],
	]:
		if pair[0].is_connected(pair[1]):
			pair[0].disconnect(pair[1])
	if loading_screen != null and loading_screen.cancelled.is_connected(_on_loading_cancelled):
		loading_screen.cancelled.disconnect(_on_loading_cancelled)
	if Globals.world_sync != null and (Globals.world_sync as WorldSync).snapshot_loaded.is_connected(_on_snapshot_received):
		(Globals.world_sync as WorldSync).snapshot_loaded.disconnect(_on_snapshot_received)
	var data_controller = GDSync._data_controller
	if data_controller != null and data_controller.pre_quit_callable.get_object() == self:
		data_controller.pre_quit_callable = Callable()
	_forget_lobby()
	_stop_multiplayer_safely()
	if Globals.network == self:
		Globals.network = null


## Awaited by GD-Sync's window-close handler before it quits: saves the cloud profile and waits for the reply (with a timeout)
func _save_before_quit() -> void:
	_exiting = true # no lobby joins or reconnect attempts while the save is in flight
	var tree := get_tree()
	if tree == null:
		return
	tree.paused = false # a paused tree would stall the HTTP request
	if _quit_saved or not CloudAccount.is_logged_in():
		return
	_quit_saved = true
	await _await_cloud_save(tree)


## For exits that change scene without going through the PauseMenu or the window-close handler (the game over screen's Quit,
## leave_to_menu): saves the cloud profile and waits for the reply (with a timeout) before the caller changes scene.
## Does nothing for guests, after a save already ran, or before the cloud profile was applied to the player (a half-loaded
## session would otherwise overwrite the real profile with default stats).
func save_cloud_profile() -> void:
	var tree := get_tree()
	if tree == null or _quit_saved or not _cloud_applied or not CloudAccount.is_logged_in():
		return
	_quit_saved = true
	tree.paused = false # a paused tree would stall the HTTP request
	await _await_cloud_save(tree)


func _await_cloud_save(tree: SceneTree) -> void:
	var state := {"done": false}
	var run_save := func() -> void:
		await CloudAccount.save_player_data()
		state["done"] = true
	run_save.call()
	var waited := 0.0
	while not state["done"] and waited < QUIT_SAVE_TIMEOUT:
		await tree.create_timer(0.05).timeout
		waited += 0.05


# Account requests (CloudAccount) start GD-Sync on their own, which fires the same signals as joining the world. This node only
# reacts to them while it is actually connecting to play: not when offline (standalone) or leaving.
func _ignoring_gdsync() -> bool:
	return _standalone or _exiting


# --- Username ---

# Shown on every start with the saved name filled in, so it is one Enter to carry on (or type another name).
# The game is paused behind it so nothing happens (or gets typed into the world) meanwhile.
func _ask_for_name() -> void:
	name_edit.max_length = MAX_NAME_LENGTH
	if CloudAccount.is_logged_in():
		name_edit.text = CloudAccount.username if not CloudAccount.username.is_empty() else load_saved_name()
	else:
		name_edit.text = Globals.get_guest_name()
	player_color = pick_player_color()
	name_error.text = ""
	name_confirm.pressed.connect(_on_name_confirmed)
	name_edit.text_submitted.connect(_on_name_confirmed)
	if Globals.came_from_menu:
		# The main menu already asked for the name: no dialog, straight on to the loading screen
		name_edit.text = Globals.menu_player_name
		_loading_stage("Preparing the world ...", 0.4)
		_confirm_from_menu()
		return
	name_dialog.visible = true
	get_tree().paused = true
	if _is_touch_web():
		# Browsers only open the on-screen keyboard from inside a real tap, so focusing the field here (no tap yet) would
		# leave it focused but keyboard-less and impossible to type into. Wait for the player to tap it instead.
		name_edit.virtual_keyboard_enabled = true
		name_edit.gui_input.connect(_on_name_edit_gui_input)
	else:
		name_edit.grab_focus()
		name_edit.select_all()
	_set_status("Choose a name")


# Waits for the Builder's start-up (it needs two frames before it spawns citizens), so an offline start spawns on solid ground
func _confirm_from_menu() -> void:
	await get_tree().process_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	_on_name_confirmed()


# Phones/tablets in the browser (itch.io mobile page)
func _is_touch_web() -> bool:
	return OS.has_feature("web") and (OS.has_feature("web_android") or OS.has_feature("web_ios") \
			or DisplayServer.is_touchscreen_available())


# Called inside the tap itself, which is what lets the browser raise the virtual keyboard
func _on_name_edit_gui_input(event: InputEvent) -> void:
	var tapped: bool = (event is InputEventScreenTouch and event.pressed) \
			or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT)
	if not tapped:
		return
	name_edit.grab_focus()
	DisplayServer.virtual_keyboard_show(name_edit.text, name_edit.get_global_rect(), DisplayServer.KEYBOARD_TYPE_DEFAULT,
			MAX_NAME_LENGTH, name_edit.caret_column, name_edit.caret_column)


func _on_name_confirmed(_text: String = "") -> void:
	var clean := sanitize_name(name_edit.text)
	if clean.length() < MIN_NAME_LENGTH:
		name_error.text = "Please enter at least %d characters." % MIN_NAME_LENGTH
		return
	var problem := "" if Globals.came_from_menu else NameFilter.rejection_reason(clean) # the menu already vetted the name
	if not problem.is_empty():
		name_error.text = problem
		return
	player_name = clean
	if CloudAccount.is_logged_in():
		_save_name(clean)
	if Globals.player != null and Globals.player.has_method("set_body_color"):
		Globals.player.set_body_color(player_color) # you wear your colour too
	var own_plate = Globals.player.get("nameplate") if Globals.player != null else null
	if own_plate != null:
		own_plate.set_player_name(clean) # your own name above your own head
	name_dialog.visible = false
	name_edit.release_focus()
	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		DisplayServer.virtual_keyboard_hide()
	get_tree().paused = false
	if loading_screen != null:
		# The fly-in waits until the loading cover lifts, otherwise it would play out behind it
		if not loading_screen.finished.is_connected(_play_intro):
			loading_screen.finished.connect(_play_intro, CONNECT_ONE_SHOT)
	else:
		_play_intro()
	if Globals.menu_offline:
		_go_standalone()
	else:
		_connect()


# Camera fly-in from above the huts into the game (view.gd, IntroCamTransition). Runs for the client once the name is
# confirmed, and straight away on the server (which has no name dialog), otherwise View would sit on the opening shot.
func _play_intro() -> void:
	if _exiting or not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null:
		return
	var view_node := tree.get_first_node_in_group("view")
	if view_node != null and view_node.has_method("play_intro"):
		view_node.call("play_intro")


static func sanitize_name(text: String) -> String:
	return _clean_text(text, MAX_NAME_LENGTH)


## The name used in game: the account name when signed in, otherwise the session's guest name (never typed in)
static func effective_name() -> String:
	if CloudAccount.is_logged_in() and not CloudAccount.username.is_empty():
		var account_name := sanitize_name(CloudAccount.username)
		if account_name.length() >= MIN_NAME_LENGTH:
			return account_name if NameFilter.is_acceptable(account_name) else "Player"
	return Globals.get_guest_name()


## A world's display name: same cleaning as a player name but a little longer, and empty when it fails the name filter
static func sanitize_title(text: String) -> String:
	var clean := _clean_text(text, MAX_WORLD_TITLE_LENGTH)
	return clean if NameFilter.is_acceptable(clean) else ""


static func _clean_text(text: String, max_length: int) -> String:
	var out := ""
	for ch in text.strip_edges():
		var code := ch.unicode_at(0)
		# No control characters, and none of the invisible/stacking ones (zero-width, text direction overrides, combining marks)
		var invisible := (code >= 0x200B and code <= 0x200F) or (code >= 0x202A and code <= 0x202E) \
				or (code >= 0x2060 and code <= 0x206F) or code == 0xFEFF or (code >= 0x0300 and code <= 0x036F)
		if code >= 32 and code != 127 and not invisible:
			out += ch
	return out.substr(0, max_length).strip_edges()


static func load_saved_name() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(PROFILE_PATH) != OK:
		return ""
	var saved := sanitize_name(str(cfg.get_value("player", "name", "")))
	return saved if NameFilter.is_acceptable(saved) else "" # a name saved before the filter existed may no longer pass


## The colour for this session: the one the competitive waiting room already showed, else the saved or a random one.
## A random hue (that is what tells players apart) is kept bright enough to read against the ground.
static func pick_player_color() -> Color:
	if Globals.menu_player_color is Color:
		return Globals.menu_player_color
	if CloudAccount.is_logged_in():
		var cloud_color = CloudAccount.saved_color_or_null()
		if cloud_color is Color:
			return cloud_color
		var cfg := ConfigFile.new()
		if cfg.load(PROFILE_PATH) == OK and cfg.has_section_key("player", "color"):
			return Color.html(str(cfg.get_value("player", "color")))
	return Color.from_hsv(randf_range(0.5, 0.88), randf_range(0.6, 0.9), randf_range(0.8, 1.0))


func _save_name(value: String) -> void:
	var cfg := ConfigFile.new()
	cfg.load(PROFILE_PATH) # keep any other saved settings
	cfg.set_value("player", "name", value)
	cfg.set_value("player", "color", player_color.to_html(false))
	cfg.save(PROFILE_PATH)


# The client tells the host its name once connected; the host stores it on the avatar, which replicates it.
func register_player(requested_name: String, requested_color: Color) -> void:
	if not GDSync.is_host():
		return
	var id: int = GDSync.get_sender_id()
	var now := Time.get_ticks_msec()
	if now - int(_register_times.get(id, 0)) < 1000:
		return
	_register_times[id] = now
	var clean := sanitize_name(requested_name)
	if clean.is_empty() or not NameFilter.is_acceptable(clean): # the host doesn't trust the client's own check
		clean = "Player"
	_names[id] = clean
	var r := clampf(requested_color.r, 0.0, 1.0) if is_finite(requested_color.r) else 1.0
	var g := clampf(requested_color.g, 0.0, 1.0) if is_finite(requested_color.g) else 0.55
	var b := clampf(requested_color.b, 0.0, 1.0) if is_finite(requested_color.b) else 0.2
	var color := Color(r, g, b)
	_colors[id] = color
	var avatar := find_avatar(id)
	if avatar != null:
		avatar.player_name = clean
		avatar.player_color = color
	_broadcast_roster()


## Host -> everybody: every player's name and colour. The avatars' "Sync" only sends changes, so a player who joins later never
## received what was set before they arrived (other players showed up orange with no nametag). The full roster is re-sent whenever
## somebody registers, and NetPlayer reads names and colours from here.
func _broadcast_roster() -> void:
	var names := _names.duplicate()
	var colors := _colors.duplicate()
	names[GDSync.get_client_id()] = player_name
	colors[GDSync.get_client_id()] = player_color
	GDSync.call_func(apply_roster, names, colors)
	_publish_lobby_players()


## Host: writes the names of everyone in the lobby to its public tags, so the lobby page can list them. Skipped when unchanged.
func _publish_lobby_players() -> void:
	if _standalone or _exiting or not GDSync.is_active() or not GDSync.is_host():
		return
	var own_id := GDSync.get_client_id()
	var list: Array[String] = []
	if not player_name.is_empty():
		list.append(player_name)
	for client_id in GDSync.lobby_get_all_clients():
		if client_id == own_id:
			continue
		var other := String(_names.get(client_id, "")) # empty until that player has registered
		if not other.is_empty():
			list.append(other)
	var joined := "\n".join(list)
	if joined == _published_players:
		return
	_published_players = joined
	GDSync.lobby_set_tag(PLAYERS_TAG, joined)


func apply_roster(names: Dictionary, colors: Dictionary) -> void:
	if GDSync.is_host() or names.size() > MAX_LOBBY_PLAYERS * 2 or colors.size() > MAX_LOBBY_PLAYERS * 2:
		return
	var clean_names := {}
	for id in names:
		if id is int and names[id] is String:
			var clean := sanitize_name(names[id])
			clean_names[id] = clean if NameFilter.is_acceptable(clean) else "Player"
	var clean_colors := {}
	for id in colors:
		var c = colors[id]
		if id is int and c is Color and is_finite(c.r) and is_finite(c.g) and is_finite(c.b):
			clean_colors[id] = Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0))
	_names = clean_names
	_colors = clean_colors


func roster_name(peer_id: int) -> String:
	return String(_names.get(peer_id, ""))


## null when this peer's colour is not known yet
func roster_color(peer_id: int):
	return _colors.get(peer_id, null)


# --- Connecting ---

func _connect() -> void:
	_retry_left = -1.0
	_connect_left = connect_timeout
	_awaiting_lobby_list = false
	_lobby_attempts = 0
	_lobby_create_retries = 0
	_lobby_create_retry_left = -1.0
	_pending_lobby_target = ""
	_legacy_lobby = false
	_chosen_lobby = false
	_creating_chosen_lobby = false
	_current_lobby = ""
	_awaiting_snapshot = false
	_snapshot_received = false
	if GDSync.is_active() and GDSync.get_client_id() >= 0:
		if OS.is_debug_build():
			print("Network: GD-Sync already connected (client_id=%d), joining lobby..." % GDSync.get_client_id())
		_on_gdsync_connected.call_deferred()
		return
	if GDSync.is_active() or CloudAccount.is_starting():
		if OS.is_debug_build():
			print("Network: GD-Sync connection already in progress...")
	else:
		if OS.is_debug_build():
			print("Network: starting GD-Sync multiplayer (timeout=%.1fs)..." % connect_timeout)
		GDSync.start_multiplayer()
	_set_status("Connecting to GD-Sync ...")
	_loading_stage("Connecting to the server ...", 0.5)


# Back to offline and try again shortly
func _fail() -> void:
	if _exiting or _standalone or not is_inside_tree():
		return
	_connected = false
	_connect_left = -1.0
	_awaiting_lobby_list = false
	if not _ever_connected:
		_go_standalone()
		return
	# A client's world is only a copy of the host's: rejoining on top of it would keep removed things and double the citizens.
	# A competitive match can't be swapped for another one either.
	if Globals.online_client or Globals.game_mode == "competitive":
		leave_to_menu("Lost the connection to the server.")
		return
	_stop_multiplayer_safely()
	for avatar in net_players.get_children():
		avatar.queue_free()
	_retry_left = retry_seconds


func _stop_multiplayer_safely() -> void:
	if not GDSync.is_active():
		return
	if CloudAccount.is_busy():
		return
	_stopping_multiplayer = true
	GDSync.stop_multiplayer()
	_stopping_multiplayer = false


# stop_multiplayer() only closes the socket. Without this GD-Sync carries the old players, RPC name caches and spawn records
# into the next match, and players can't see each other after rejoining. Also leaves the lobby when the socket has to stay open.
func _forget_lobby() -> void:
	if GDSync.lobby_get_name().is_empty():
		return
	if GDSync.get_client_id() >= 0:
		GDSync.lobby_leave()
	else: # the connection is already gone, so only the local state is left to drop
		GDSync._session_controller.lobby_left()
		GDSync._node_tracker.lobby_left()


# No server to talk to: become our own server. The Builder and the citizens run here, and nothing waits for requests
# that would never be answered (every click on an object, a tree or a build site is a request while online_client).
func _go_standalone() -> void:
	if _standalone or _exiting or not is_inside_tree():
		return
	if Globals.game_mode == "competitive":
		leave_to_menu.call_deferred("Could not reach a competitive match.")
		return
	_standalone = true
	_retry_left = -1.0
	_lobby_create_retry_left = -1.0
	_pending_lobby_target = ""
	_stop_multiplayer_safely()
	for avatar in net_players.get_children():
		avatar.queue_free()
	Globals.hosting_world = true
	Globals.online_client = false
	var builder := Globals.builder as Builder
	if builder != null:
		builder.spawn_citizens(builder.starting_citizens) # a client never spawns them, the server does
	if Globals.player != null and Globals.player.has_method("_place_start_torch"):
		Globals.player.call_deferred("_place_start_torch")
	if Globals.menu_offline:
		if OS.is_debug_build():
			print("Network: playing offline")
		_set_status("Offline")
		_finish_loading()
	else:
		if OS.is_debug_build():
			print("Network: GD-Sync unreachable, playing offline")
		_set_status("Offline (GD-Sync unreachable)")
		_loading_stage("Could not reach the server.\nStarting an offline game ...", 0.9)
		_finish_loading_after(1.5)


func _set_status(text: String) -> void:
	_set_network_boxes(text)


func _set_network_boxes(world_text: String, code_text := "", players_text := "") -> void:
	var key := "%s|%s|%s" % [world_text, code_text, players_text]
	if key == _last_status:
		return
	_last_status = key
	if status_label != null:
		status_label.text = world_text
		var world_panel := status_label.get_parent() as Control
		if world_panel != null:
			# Hide the bare "Offline" pill in intentional solo play so it doesn't look disconnected/unfinished
			world_panel.visible = world_text != "" and not (world_text == "Offline" and Globals.menu_offline)
	if code_label != null:
		code_label.text = code_text
		var code_panel := code_label.get_parent() as CanvasItem
		if code_panel != null:
			code_panel.visible = not code_text.is_empty()
	if players_label != null:
		players_label.text = players_text
		var players_panel := players_label.get_parent() as CanvasItem
		if players_panel != null:
			players_panel.visible = not players_text.is_empty()


# --- Avatars & replicated nodes (only the host creates/removes them; NodeInstantiator replicates to everyone) ---

func can_replicate_nodes() -> bool:
	return GDSync.is_active() and GDSync.is_host()


func instantiate_citizen() -> Node:
	return citizen_spawner.instantiate_node()


func find_avatar(peer_id: int) -> NetPlayer:
	for child in net_players.get_children():
		var avatar := child as NetPlayer
		if avatar != null and avatar.owner_id == peer_id:
			return avatar
	return null


func _add_avatar(peer_id: int) -> void:
	if find_avatar(peer_id) != null:
		return
	var avatar := (spawner.instantiate_node() if can_replicate_nodes() else net_player_scene.instantiate()) as NetPlayer
	avatar.owner_id = peer_id
	if peer_id == GDSync.get_client_id():
		avatar.player_name = player_name
		avatar.player_color = player_color
	else:
		avatar.player_name = _names.get(peer_id, "")
		avatar.player_color = _colors.get(peer_id, avatar.player_color)
	if not can_replicate_nodes():
		net_players.add_child(avatar)


func _remove_avatar(peer_id: int) -> void:
	var avatar := find_avatar(peer_id)
	if avatar != null:
		avatar.queue_free()
	_names.erase(peer_id)
	_colors.erase(peer_id)
	_register_times.erase(peer_id)


# --- Connection signals ---

func _on_gdsync_connected() -> void:
	if _ignoring_gdsync():
		return
	if OS.is_debug_build():
		print("Network: GD-Sync connected (client_id=%d), looking for a lobby..." % GDSync.get_client_id())
	if Globals.menu_in_lobby:
		# Competitive: the waiting room already joined the lobby and the match was started from there
		Globals.menu_in_lobby = false
		_chosen_lobby = true
		_current_lobby = GDSync.lobby_get_name()
		# GD-Sync emitted lobby_joined back in the waiting room, so neither of us hears it here
		if Globals.world_sync != null:
			(Globals.world_sync as WorldSync).enter_lobby(_current_lobby)
		_on_lobby_joined(_current_lobby)
		GDSync.player_set_data(LOADED_KEY, "1")
		return
	if _ever_connected:
		# Reconnecting as the host: open a world for what is simulated here rather than walk into somebody else's
		_creating_chosen_lobby = true
		_create_lobby()
		return
	if Globals.came_from_menu and not Globals.menu_lobby.is_empty():
		_chosen_lobby = true
		_join_lobby(Globals.menu_lobby) # picked on the lobby page
		return
	if Globals.came_from_menu and Globals.menu_create_lobby:
		_creating_chosen_lobby = true
		_create_lobby() # "Create New World" on the lobby page
		return
	_find_lobby()


# Asks GD-Sync for the public lobbies; _on_lobbies_received picks one to join (or opens a new one)
func _find_lobby() -> void:
	if _ignoring_gdsync():
		return
	_lobby_attempts += 1
	_set_status("Looking for a world ...")
	_loading_stage("Looking for a world ...", 0.6)
	_awaiting_lobby_list = true
	_lobby_list_left = LOBBY_LIST_TIMEOUT
	GDSync.get_public_lobbies()


func _on_lobbies_received(lobbies: Array) -> void:
	if _ignoring_gdsync() or not _awaiting_lobby_list:
		return # also fires for lobby lists asked for by something else
	_awaiting_lobby_list = false
	# Fullest lobby that still has room: keeps players together instead of spreading them thin across empty worlds
	var best := ""
	var best_count := -1
	for entry in lobbies:
		if not entry is Dictionary:
			continue
		var entry_name := str(lobby_field(entry, ["Name", "name"], ""))
		if entry_name != lobby_name and not entry_name.begins_with(lobby_name + "-"):
			continue
		if bool(lobby_field(entry, ["HasPassword", "has_password"], false)):
			continue
		var count := int(lobby_field(entry, ["PlayerCount", "player_count"], 0))
		if count >= MAX_LOBBY_PLAYERS:
			continue
		if count > best_count:
			best = entry_name
			best_count = count
	if best.is_empty():
		_create_lobby()
	else:
		_join_lobby(best)


static func lobby_field(entry: Dictionary, keys: Array, fallback: Variant) -> Variant:
	for key in keys:
		if entry.has(key):
			return entry[key]
	return fallback


func _join_lobby(target: String) -> void:
	_current_lobby = target
	if OS.is_debug_build():
		print("Network: joining lobby '%s' ..." % target)
	_set_status("Joining lobby ...")
	_loading_stage("Joining the world ...", 0.65)
	GDSync.lobby_join(target)


# Opens a new world for up to MAX_LOBBY_PLAYERS players. It is joined once GD-Sync confirms it exists.
func _create_lobby(target := "") -> void:
	if target.is_empty():
		target = "%s-%s" % [lobby_name, _random_lobby_id()]
	_current_lobby = target
	if OS.is_debug_build():
		print("Network: opening new lobby '%s' (max %d players)..." % [target, MAX_LOBBY_PLAYERS])
	_set_status("Creating a new world ...")
	_loading_stage("Creating a new world ...", 0.65)
	GDSync.lobby_create(target, "", true, MAX_LOBBY_PLAYERS, {PLAYERS_TAG: player_name, TITLE_TAG: _new_world_title()})


static func _random_lobby_id() -> String:
	var id := ""
	for i in 4:
		id += LOBBY_ID_CHARS[randi() % LOBBY_ID_CHARS.length()]
	return id


# The name typed on the lobby page, else "<player>'s Tribe"
func _new_world_title() -> String:
	var typed := sanitize_title(Globals.menu_world_title)
	if not typed.is_empty():
		return typed
	var own := sanitize_title("%s's Tribe" % player_name)
	return own if not own.is_empty() else "New Tribe"


# What this world is called: the host's title tag (joiners read it too), or a plain fallback. Called every frame by the status
# line, so the cleaned title is only recomputed when the raw tag changes.
func _world_title() -> String:
	var raw := str(GDSync.lobby_get_tag(TITLE_TAG, ""))
	if raw != _title_raw:
		_title_raw = raw
		_title_clean = sanitize_title(raw)
	if not _title_clean.is_empty():
		return _title_clean
	return "Main World" if _current_lobby == lobby_name else "Tribal World"


# Join code for the status line and the lobby page ("abcd" for "TheUnrulyFew-abcd"; empty for the old single shared lobby)
func _lobby_label() -> String:
	if _current_lobby == lobby_name:
		return "" # the old single shared lobby has no code
	var label := _current_lobby
	if label.begins_with(lobby_name + "-"):
		label = label.substr(lobby_name.length() + 1)
	return label


func _on_lobby_join_failed(_name: String, _error: int) -> void:
	if _ignoring_gdsync():
		return
	var full: bool = _error == ENUMS.LOBBY_JOIN_ERROR.LOBBY_IS_FULL
	var missing: bool = _error == ENUMS.LOBBY_JOIN_ERROR.LOBBY_DOES_NOT_EXIST
	var duplicate_name: bool = _error == ENUMS.LOBBY_JOIN_ERROR.DUPLICATE_USERNAME
	var closed: bool = _error == ENUMS.LOBBY_JOIN_ERROR.LOBBY_IS_CLOSED
	var bad_password: bool = _error == ENUMS.LOBBY_JOIN_ERROR.INCORRECT_PASSWORD
	if _chosen_lobby and (full or missing or duplicate_name or closed or bad_password):
		# The world picked on the lobby page filled up or closed in the meantime: back to the menu to pick again
		var msg := "That world is no longer open."
		if full:
			msg = "That world is full."
		elif bad_password:
			msg = "Incorrect password."
		elif duplicate_name:
			msg = "Username already taken in that world."
		leave_to_menu(msg)
		return
	if _creating_chosen_lobby and (full or missing or duplicate_name or closed):
		if _lobby_create_retries < MAX_LOBBY_CREATE_RETRIES:
			_lobby_create_retries += 1
			if OS.is_debug_build():
				print("Network: newly created lobby '%s' join failed (error=%d), retrying create..." % [_name, _error])
			_create_lobby.call_deferred()
			return
		push_warning("Network: newly created lobby '%s' join failed after retries (error=%d)" % [_name, _error])
		_fail.call_deferred()
		return
	if _legacy_lobby:
		# The single shared lobby, as before the lobby list was used
		if full:
			push_warning("Network: lobby '%s' is full (max %d players)" % [_name, MAX_LOBBY_PLAYERS])
			leave_to_menu("Lobby is full (max %d players)." % MAX_LOBBY_PLAYERS)
			return
		if closed:
			leave_to_menu("That world is no longer open.")
			return
		if missing:
			_create_lobby(lobby_name)
			return
	elif full or missing or duplicate_name or closed:
		# Somebody else took the last place (or the lobby just emptied) between listing and joining: look again, and
		# after a few rounds simply open a new world
		if OS.is_debug_build():
			print("Network: lobby '%s' join failed (error=%d), looking again..." % [_name, _error])
		if _lobby_attempts < MAX_LOBBY_ATTEMPTS:
			_find_lobby.call_deferred()
		else:
			_create_lobby.call_deferred()
		return
	push_warning("Network: lobby_join('%s') failed (error=%d)" % [_name, _error])
	_fail.call_deferred()


func _on_lobby_created(_name: String) -> void:
	if _ignoring_gdsync():
		return
	if OS.is_debug_build():
		print("Network: lobby '%s' created, joining..." % _name)
	_join_lobby(_current_lobby if not _current_lobby.is_empty() else _name)


func _on_lobby_creation_failed(_name: String, _error: int) -> void:
	if _ignoring_gdsync():
		return
	if _error == ENUMS.LOBBY_CREATION_ERROR.ON_COOLDOWN and _lobby_create_retries < MAX_LOBBY_CREATE_RETRIES:
		_lobby_create_retries += 1
		_pending_lobby_target = _name
		_lobby_create_retry_left = LOBBY_CREATE_COOLDOWN_RETRY
		_set_status("Waiting to create world ...")
		_loading_stage("Waiting to create world ...", 0.65)
		return
	if _error == ENUMS.LOBBY_CREATION_ERROR.LOBBY_ALREADY_EXISTS and (_creating_chosen_lobby or not _chosen_lobby) and _lobby_create_retries < MAX_LOBBY_CREATE_RETRIES:
		_lobby_create_retries += 1
		_create_lobby.call_deferred()
		return
	push_warning("Network: GD-Sync lobby_creation_failed('%s', error=%d)" % [_name, _error])
	_fail.call_deferred()


func _on_lobby_joined(_name: String) -> void:
	if _ignoring_gdsync():
		return
	_lobby_create_retries = 0
	_lobby_create_retry_left = -1.0
	_pending_lobby_target = ""
	_connected = true
	_ever_connected = true
	_connect_left = -1.0
	_published_players = ""
	var is_host: bool = GDSync.is_host()
	Globals.hosting_world = is_host
	Globals.online_client = not is_host
	if Globals.game_mode == "competitive":
		_match_host_id = GDSync.get_host()
	if is_host:
		for client_id in GDSync.lobby_get_all_clients():
			_add_avatar(client_id)
		var builder := Globals.builder as Builder
		if builder != null and builder.citizens.is_empty():
			builder.spawn_citizens(builder.starting_citizens)
		_publish_lobby_players()
		_finish_loading()
	else:
		_register_left = 0.0
		# The host streams the world to a joining client; wait for it so the player doesn't drop into an empty map
		_awaiting_snapshot = not _snapshot_received
		if _awaiting_snapshot:
			_snapshot_left = SNAPSHOT_TIMEOUT
			_snapshot_retry_left = 4.0
			_loading_stage("Receiving the world ...", 0.85)
		else:
			_finish_loading()


func _on_host_changed(is_host: bool, new_host_id: int) -> void:
	if _ignoring_gdsync():
		return
	# A competitive match is the host's: nobody takes it over
	if Globals.game_mode == "competitive" and _match_host_id >= 0:
		if new_host_id >= 0 and new_host_id != _match_host_id:
			leave_to_menu("The host ended the match.")
		return
	Globals.hosting_world = is_host
	Globals.online_client = not is_host
	if is_host:
		var live_clients := GDSync.lobby_get_all_clients()
		for child in net_players.get_children():
			var avatar := child as NetPlayer
			if avatar != null and not live_clients.has(avatar.owner_id):
				_remove_avatar(avatar.owner_id)
		for client_id in live_clients:
			_add_avatar(client_id)
		for node in get_tree().get_nodes_in_group("resource_prop"):
			var prop := node as ResourceProp
			if prop != null:
				prop.become_authoritative()
		# Before the empty check below: the old host's citizens are puppets here until adopted
		get_tree().call_group("citizen", "become_authoritative")
		get_tree().call_group("corpse", "become_authoritative") # bodies the old host had: take them over too
		var builder := Globals.builder as Builder
		if builder != null and not _snapshot_received and builder.citizens.is_empty():
			builder.spawn_citizens(builder.starting_citizens)
		_finish_loading() # nobody is going to send us a snapshot
		_published_players = ""
		_publish_lobby_players() # the lobby's player list is ours to keep up to date now
	elif _awaiting_snapshot and new_host_id >= 0:
		_register_left = 0.0
		if Globals.world_sync != null:
			(Globals.world_sync as WorldSync).request_snapshot()


func _on_peer_connected(peer_id: int) -> void:
	if _ignoring_gdsync():
		return
	if GDSync.is_host():
		if GDSync.lobby_get_all_clients().size() > MAX_LOBBY_PLAYERS:
			GDSync.kick_player(peer_id, "Lobby is full (max %d players)." % MAX_LOBBY_PLAYERS)
			return
		_add_avatar(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	if _ignoring_gdsync():
		return
	if Globals.game_mode == "competitive" and peer_id == _match_host_id:
		leave_to_menu("The host ended the match.")
		return
	if GDSync.is_host():
		_remove_avatar(peer_id)
		_publish_lobby_players()


func _on_connection_failed(_error: int = 0) -> void:
	if _ignoring_gdsync():
		return
	var reason := "unknown"
	match _error:
		ENUMS.CONNECTION_FAILED.INVALID_PUBLIC_KEY:
			reason = "INVALID_PUBLIC_KEY"
		ENUMS.CONNECTION_FAILED.TIMEOUT:
			reason = "TIMEOUT"
		ENUMS.CONNECTION_FAILED.LOCAL_PORT_ERROR:
			reason = "LOCAL_PORT_ERROR"
	push_warning("Network: GD-Sync connection_failed (error=%d: %s)" % [_error, reason])
	_print_gdsync_log()
	_fail.call_deferred()


func _on_server_disconnected() -> void:
	if _ignoring_gdsync() or _stopping_multiplayer:
		return
	push_warning("Network: GD-Sync disconnected from server")
	_print_gdsync_log()
	_fail.call_deferred()


# GD-Sync never prints its own errors: it only writes them to user://GD-Sync/Logs (debug builds only, flushed about once a second).
# After a failed connection, echo the tail of the newest log so the Output panel says why.
func _print_gdsync_log() -> void:
	await get_tree().create_timer(2.5).timeout
	var dir := "user://GD-Sync/Logs"
	var newest := ""
	var newest_time := 0
	for file_name in DirAccess.get_files_at(dir):
		var modified := FileAccess.get_modified_time(dir + "/" + file_name)
		if modified >= newest_time:
			newest_time = modified
			newest = file_name
	if newest.is_empty():
		if OS.is_debug_build():
			print("Network: no GD-Sync log found in ", ProjectSettings.globalize_path(dir))
		return
	var path := dir + "/" + newest
	var lines := FileAccess.get_file_as_string(path).split("\n")
	var tail := lines.slice(maxi(0, lines.size() - 25))
	if OS.is_debug_build():
		print("Network: tail of GD-Sync log ", ProjectSettings.globalize_path(path))
		for line in tail:
			print("    ", line)
	var err_lines: Array[String] = []
	for line in tail:
		if "[ERROR]" in line:
			err_lines.append(line)
	if not err_lines.is_empty():
		push_warning("Network: GD-Sync log errors:\n" + "\n".join(err_lines.slice(maxi(0, err_lines.size() - 5))))


# --- Loading screen ---

# Shows the cover (if it is not up yet) with this message, and moves its bar to `progress` (0..1)
func _loading_stage(text: String, progress: float) -> void:
	if loading_screen == null:
		return
	if loading_screen.is_showing():
		loading_screen.set_message(text)
		loading_screen.set_progress(progress)
	else:
		loading_screen.begin(text, progress)
	loading_screen.show_cancel(true)


func _finish_loading() -> void:
	if _exiting or not is_inside_tree():
		return
	_awaiting_snapshot = false
	if not _cloud_applied and CloudAccount.is_logged_in() and Globals.player != null:
		_cloud_applied = true
		CloudAccount.apply_to_player(Globals.player)
	if loading_screen != null and loading_screen.is_showing():
		loading_screen.finish()
	else:
		if loading_screen != null and loading_screen.finished.is_connected(_play_intro):
			loading_screen.finished.disconnect(_play_intro)
		_play_intro()


func _finish_loading_after(seconds: float) -> void:
	if _exiting or not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null:
		return
	await tree.create_timer(seconds).timeout
	if _exiting or not is_inside_tree():
		return
	_finish_loading()


# WorldSync: the host has sent everything a joining client needs
func _on_snapshot_received() -> void:
	_snapshot_received = true
	if _awaiting_snapshot:
		_finish_loading()


# Cancel on the loading screen: leave the server and go back to the main menu (_exit_tree stops GD-Sync)
func _on_loading_cancelled() -> void:
	_exiting = true
	get_tree().paused = false
	get_tree().change_scene_to_file(MENU_SCENE)


## Leaves the server and returns to the main menu, which shows `notice` (WorldSync uses this when the host misbehaves)
func leave_to_menu(notice: String) -> void:
	if _exiting or not is_inside_tree():
		return
	_exiting = true
	Globals.menu_notice = notice
	await save_cloud_profile()
	get_tree().paused = false
	get_tree().change_scene_to_file(MENU_SCENE)
