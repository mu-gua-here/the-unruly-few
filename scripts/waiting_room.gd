extends Control

## Competitive waiting room (scenes/waiting_room.tscn): UI over a small decorative diorama, the game world is not loaded yet.
## It connects to GD-Sync, picks the fullest open competitive lobby (or opens one), and shows who is in. Once there are
## MIN_PLAYERS the lobby's host starts the match automatically while keeping the lobby open and visible for late joiners
## until it reaches Network.MAX_LOBBY_PLAYERS; everybody then loads scenes/main.tscn. Network (in main.tscn) sees
## Globals.menu_in_lobby and carries on from the joined lobby.

const MIN_PLAYERS := 2
const STARTED_TAG := "started"
const GAME_SCENE := "res://scenes/main.tscn"
const MENU_SCENE := "res://scenes/main_menu.tscn"
const CONNECT_TIMEOUT := 60.0 # matches Network.connect_timeout (covers LB retries + UDP + TCP fallback)
const LIST_TIMEOUT := 5.0
const CREATE_TIMEOUT := 10.0
const JOIN_TIMEOUT := 10.0
const MAX_ATTEMPTS := 3
const MAX_CREATE_RETRIES := 4
const CREATE_RETRY_DELAY := 2.0
const LOAD_WAIT := 30.0 # seconds the host waits for the other players' game scenes before loading its own

enum State { CONNECTING, LISTING, CREATING, JOINING, IN_LOBBY, LEAVING }

@onready var _count: Label = %CountLabel
@onready var _hint: Label = %HintLabel
@onready var _start: Button = %StartButton
@onready var _list: VBoxContainer = %PlayerList

const ROW_HEIGHT := 100.0
const HOST_ROW_HEIGHT := 150.0
const GREY := Color(0.2, 0.22, 0.25)
const GOLD := Color(0.85, 0.65, 0.15)

var _roster_signature := ""
var _own_color := Color.WHITE
var _state := State.CONNECTING
var _timer := 0.0
var _connect_elapsed := 0.0
var _attempts := 0
var _create_retries := 0
var _failed_lobbies := {} # lobby name -> true, skipped on subsequent retries in this session
var _target := ""
var _create_retry_left := -1.0
var _room_poll_left := 0.0
var _launching := false
var _player_name := ""


func _ready() -> void:
	Globals.game_mode = "competitive"
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_player_name = Network.effective_name()
	_own_color = Network.pick_player_color()
	Globals.menu_player_color = _own_color # the game scene keeps wearing the colour shown here
	_start.pressed.connect(_on_start_pressed)
	%LeaveButton.pressed.connect(_on_leave_pressed)
	GDSync.connected.connect(_on_connected)
	GDSync.connection_failed.connect(_on_connection_failed)
	GDSync.disconnected.connect(_on_disconnected)
	GDSync.lobbies_received.connect(_on_lobbies_received)
	GDSync.lobby_created.connect(_on_lobby_created)
	GDSync.lobby_creation_failed.connect(_on_lobby_creation_failed)
	GDSync.lobby_joined.connect(_on_lobby_joined)
	GDSync.lobby_join_failed.connect(_on_lobby_join_failed)
	_count.text = "Connecting ..."
	_hint.text = ""
	_timer = CONNECT_TIMEOUT
	if GDSync.is_active() and GDSync.get_client_id() >= 0:
		_on_connected.call_deferred()
	elif not GDSync.is_active() and not CloudAccount.is_starting():
		GDSync.start_multiplayer()


func _exit_tree() -> void:
	# GD-Sync outlives this scene (Network in the game picks the lobby up), so drop every connection made here
	for pair in [[GDSync.connected, _on_connected], [GDSync.connection_failed, _on_connection_failed],
			[GDSync.disconnected, _on_disconnected], [GDSync.lobbies_received, _on_lobbies_received],
			[GDSync.lobby_created, _on_lobby_created], [GDSync.lobby_creation_failed, _on_lobby_creation_failed],
			[GDSync.lobby_joined, _on_lobby_joined], [GDSync.lobby_join_failed, _on_lobby_join_failed]]:
		if pair[0].is_connected(pair[1]):
			pair[0].disconnect(pair[1])


func _on_leave_pressed() -> void:
	_leave("")


func _on_connection_failed(error: int) -> void:
	var reason := "unknown"
	match error:
		ENUMS.CONNECTION_FAILED.INVALID_PUBLIC_KEY:
			reason = "INVALID_PUBLIC_KEY"
		ENUMS.CONNECTION_FAILED.TIMEOUT:
			reason = "TIMEOUT"
		ENUMS.CONNECTION_FAILED.LOCAL_PORT_ERROR:
			reason = "LOCAL_PORT_ERROR"
	push_warning("WaitingRoom: GD-Sync connection_failed (error=%d: %s)" % [error, reason])
	_leave("Could not reach the server.")


func _on_disconnected() -> void:
	_leave("Lost the connection.")


func _process(delta: float) -> void:
	if _launching or _state == State.LEAVING:
		return
	match _state:
		State.CONNECTING:
			_connect_elapsed += delta
			_timer -= delta
			if _connect_elapsed >= 5.0:
				_hint.text = "Still connecting (%ds) ..." % int(_connect_elapsed)
			if _timer < 0.0:
				push_warning("WaitingRoom: GD-Sync connection timed out after %.1fs" % CONNECT_TIMEOUT)
				_leave("Could not reach the server.")
		State.LISTING:
			_timer -= delta
			if _timer < 0.0:
				_find_lobby() # the list never came: ask again (counts as an attempt)
		State.CREATING:
			if _create_retry_left >= 0.0:
				_create_retry_left -= delta
				if _create_retry_left < 0.0:
					_create_lobby()
			else:
				_timer -= delta
				if _timer < 0.0:
					push_warning("WaitingRoom: lobby_create('%s') timed out" % _target)
					_on_lobby_creation_failed(_target, -1)
		State.JOINING:
			_timer -= delta
			if _timer < 0.0:
				push_warning("WaitingRoom: lobby_join('%s') timed out" % _target)
				_failed_lobbies[_target] = true
				_find_lobby()
		State.IN_LOBBY:
			_room_poll_left -= delta
			if _room_poll_left <= 0.0:
				_room_poll_left = 0.25
				_update_room()


# --- Matchmaking ---

func _on_connected() -> void:
	if _state != State.CONNECTING:
		return
	_hint.text = ""
	_find_lobby()


func _find_lobby() -> void:
	_attempts += 1
	if _attempts > MAX_ATTEMPTS * 2: # even the matches we open ourselves can't be joined
		_leave("Could not join a match.")
		return
	if _attempts > MAX_ATTEMPTS:
		_create_lobby() # after a few rounds simply open a new match
		return
	_state = State.LISTING
	_timer = LIST_TIMEOUT
	_count.text = "Finding a match ..."
	GDSync.get_public_lobbies()


func _on_lobbies_received(lobbies: Array) -> void:
	if _state != State.LISTING:
		return
	var prefix := Globals.lobby_prefix() + "-"
	var best_lobby := ""
	var best_count := 0
	for entry in lobbies:
		if not entry is Dictionary:
			continue
		var lobby_name := str(Network.lobby_field(entry, ["Name", "name"], ""))
		if not lobby_name.begins_with(prefix) or _failed_lobbies.has(lobby_name):
			continue
		if bool(Network.lobby_field(entry, ["HasPassword", "has_password"], false)):
			continue
		var count := int(Network.lobby_field(entry, ["PlayerCount", "player_count"], 0))
		if count <= 0 or count >= Network.MAX_LOBBY_PLAYERS:
			continue # skip empty/closing lobbies and full ones
		if count > best_count:
			best_count = count
			best_lobby = lobby_name
	if best_lobby.is_empty():
		_create_lobby()
	else:
		_join_lobby(best_lobby) # join the active match; if all are full (4 players), open a new one as host


func _create_lobby() -> void:
	_state = State.CREATING
	_create_retry_left = -1.0
	_timer = CREATE_TIMEOUT
	_target = "%s-%s" % [Globals.lobby_prefix(), Network._random_lobby_id()]
	_count.text = "Opening a match ..."
	GDSync.lobby_create(_target, "", true, Network.MAX_LOBBY_PLAYERS, {Network.PLAYERS_TAG: _player_name, Network.TITLE_TAG: "Competitive"})


func _on_lobby_created(lobby_name: String) -> void:
	if _state != State.CREATING:
		return
	_create_retries = 0
	_join_lobby(_target if not _target.is_empty() else lobby_name)


func _on_lobby_creation_failed(lobby_name: String, error: int) -> void:
	if _state != State.CREATING:
		return
	push_warning("WaitingRoom: lobby_create('%s') failed (error=%d)" % [lobby_name, error])
	_create_retries += 1
	if _create_retries > MAX_CREATE_RETRIES:
		_leave("Could not open a match.")
		return
	if error == ENUMS.LOBBY_CREATION_ERROR.LOBBY_ALREADY_EXISTS:
		_create_lobby.call_deferred() # name collision: retry immediately with a new id
		return
	_create_retry_left = CREATE_RETRY_DELAY


func _join_lobby(lobby_name: String) -> void:
	_state = State.JOINING
	_timer = JOIN_TIMEOUT
	_target = lobby_name
	_count.text = "Joining the match ..."
	GDSync.lobby_join(lobby_name)


func _on_lobby_join_failed(lobby_name: String, error: int) -> void:
	if _state != State.JOINING:
		return
	push_warning("WaitingRoom: lobby_join('%s') failed (error=%d)" % [lobby_name, error])
	_failed_lobbies[lobby_name] = true
	_find_lobby() # full, closed or gone in the meantime: look again


func _on_lobby_joined(_lobby_name: String) -> void:
	if _state != State.JOINING:
		return
	_state = State.IN_LOBBY
	_hint.text = ""
	GDSync.player_set_data(Network.LOADED_KEY, "0") # our own data outlives a lobby: clear the last match's flag
	GDSync.player_set_data("name", _player_name)
	GDSync.player_set_data("color", _own_color.to_html(false))
	_room_poll_left = 0.0
	_update_room()


# --- The room ---

func _update_room() -> void:
	if str(GDSync.lobby_get_tag(STARTED_TAG, "")) == "1":
		_launch()
		return
	var count: int = GDSync.lobby_get_all_clients().size()
	_refresh_list()
	_count.text = "%d / %d players" % [count, Network.MAX_LOBBY_PLAYERS]
	_start.visible = false
	if count < MIN_PLAYERS:
		_hint.text = "Waiting for at least %d players ..." % MIN_PLAYERS
	else:
		_hint.text = "Starting ..."
		if GDSync.is_host():
			_start_match()


# One grey box per player, the host first and bigger, your own in gold. Rebuilt only when something in it changes.
func _refresh_list() -> void:
	var host_id := GDSync.get_host()
	var own_id := GDSync.get_client_id()
	var ids: Array = GDSync.lobby_get_all_clients().duplicate()
	ids.sort()
	if ids.has(host_id):
		ids.erase(host_id)
		ids.push_front(host_id)
	var entries: Array[Dictionary] = []
	var signature := ""
	for id in ids:
		var entry := {
			"id": id,
			"name": _clean_player_name(str(GDSync.player_get_data(id, "name", ""))),
			"color": _parse_color(str(GDSync.player_get_data(id, "color", ""))),
			"host": id == host_id,
			"own": id == own_id,
		}
		entries.append(entry)
		signature += "%s|%s|%s|%s|%s;" % [id, entry.name, entry.color.to_html(false), entry.host, entry.own]
	if signature == _roster_signature:
		return
	_roster_signature = signature
	for child in _list.get_children():
		child.queue_free()
	for entry in entries:
		_list.add_child(_make_row(entry))


func _make_row(entry: Dictionary) -> Control:
	var is_host: bool = entry.host
	var is_own: bool = entry.own
	var height := HOST_ROW_HEIGHT if is_host else ROW_HEIGHT
	var row := PanelContainer.new()
	row.custom_minimum_size = Vector2(0, height)
	var box := StyleBoxFlat.new()
	box.bg_color = GOLD if is_own else GREY
	box.set_corner_radius_all(12)
	box.set_content_margin_all(10)
	row.add_theme_stylebox_override("panel", box)
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 18)
	row.add_child(hbox)
	# The avatar: a render of the player's own capsule in their colour, on a dark square
	var side := height - 20.0
	var frame_box := StyleBoxFlat.new()
	frame_box.bg_color = Color(0.1, 0.12, 0.15)
	frame_box.set_corner_radius_all(8)
	frame_box.set_border_width_all(3)
	frame_box.border_color = Color(0, 0, 0, 0.35)
	var avatar := PanelContainer.new()
	avatar.custom_minimum_size = Vector2(side, side)
	avatar.add_theme_stylebox_override("panel", frame_box)
	avatar.add_child(_make_capsule_portrait(entry.color))
	hbox.add_child(avatar)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_child(texts)
	var name_label := Label.new()
	name_label.text = entry.name
	name_label.add_theme_font_size_override("font_size", 36 if is_host else 26)
	name_label.add_theme_color_override("font_color", Color(0.1, 0.08, 0.02) if is_own else Color.WHITE)
	name_label.clip_text = true
	texts.add_child(name_label)
	var tag := "Host" if is_host else ""
	if is_own:
		tag = "%s (you)" % tag if is_host else "You"
	if not tag.is_empty():
		var tag_label := Label.new()
		tag_label.text = tag
		tag_label.add_theme_font_size_override("font_size", 18)
		tag_label.add_theme_color_override("font_color", Color(0.25, 0.2, 0.05) if is_own else Color(0.7, 0.72, 0.76))
		texts.add_child(tag_label)
	return row


# The same capsule the player's body is (CapsuleMesh, default size) lit and photographed once in its own little 3D world
func _make_capsule_portrait(color: Color) -> SubViewportContainer:
	var holder := SubViewportContainer.new()
	holder.stretch = true
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	holder.add_child(viewport)
	var _material := StandardMaterial3D.new()
	_material.albedo_color = color
	var body := MeshInstance3D.new()
	body.mesh = CapsuleMesh.new()
	body.material_override = _material
	body.rotation_degrees = Vector3(8.0, -25.0, 0.0)
	viewport.add_child(body)
	var camera := Camera3D.new()
	camera.fov = 30.0
	camera.position = Vector3(0.0, 0.0, 4.7)
	viewport.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35.0, -30.0, 0.0)
	sun.light_energy = 1.2
	viewport.add_child(sun)
	var fill := OmniLight3D.new()
	fill.position = Vector3(1.5, -1.0, 4.0)
	fill.light_energy = 0.5
	fill.omni_range = 12.0
	viewport.add_child(fill)
	return holder


func _clean_player_name(raw: String) -> String:
	var clean := Network.sanitize_name(raw)
	return clean if clean.length() >= Network.MIN_NAME_LENGTH and NameFilter.is_acceptable(clean) else "Player"


func _parse_color(raw: String) -> Color:
	return Color.html(raw) if Color.html_is_valid(raw) else Color(0.6, 0.6, 0.6)


func _on_start_pressed() -> void:
	_start_match()


func _start_match() -> void:
	if _launching or _state != State.IN_LOBBY or not GDSync.is_host() or GDSync.lobby_get_all_clients().size() < MIN_PLAYERS:
		return
	# Keep the lobby open and visible so late joiners can join the active match until it hits MAX_LOBBY_PLAYERS.
	GDSync.lobby_set_tag(STARTED_TAG, "1")
	_launch()


# Everybody loads the game scene. The host goes LAST: the avatars and citizens it spawns are only delivered to players whose
# game scene is already up (GD-Sync re-sends them to newly joined players only, and everybody here has already joined).
func _launch() -> void:
	if _launching:
		return
	_launching = true
	_start.disabled = true
	_hint.text = "Starting ..."
	if GDSync.is_host():
		var waited := 0.0
		while waited < LOAD_WAIT and not _others_loaded():
			await get_tree().create_timer(0.25).timeout
			waited += 0.25
	Globals.came_from_menu = true
	Globals.menu_player_name = _player_name
	Globals.menu_offline = false
	Globals.menu_lobby = ""
	Globals.menu_create_lobby = false
	Globals.menu_in_lobby = true
	PolicyEngine.reset_for_new_game()
	ZoneMap.load_custom_defs([])
	get_tree().change_scene_to_file(GAME_SCENE)


func _others_loaded() -> bool:
	for id in GDSync.lobby_get_all_clients():
		if id != GDSync.get_client_id() and str(GDSync.player_get_data(id, Network.LOADED_KEY, "")) != "1":
			return false
	return true


func _leave(notice: String) -> void:
	if _state == State.LEAVING or _launching:
		return
	_state = State.LEAVING
	Globals.menu_notice = notice
	if GDSync.is_active():
		GDSync.lobby_leave()
	get_tree().change_scene_to_file(MENU_SCENE)
