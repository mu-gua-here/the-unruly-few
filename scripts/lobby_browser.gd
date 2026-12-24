extends Control
class_name LobbyBrowser

## The lobby page (scenes/ui/lobby_browser.tscn, shown by main_menu.gd after "Join Server"): one rectangular bar per available world,
## in a single scrolling column, each listing the players who are in it. Pick one to join, or open a new world. It inherits the main menu's theme.
##
## Worlds are GD-Sync lobbies named "<LOBBY_PREFIX>-<id>" (see network.gd). The host of each lobby publishes its player names in
## the public lobby tag Network.PLAYERS_TAG (names separated by new lines), which is what the bars show.

## The player picked a world. `lobby_name` is empty when `create_new` is true.
signal lobby_chosen(lobby_name: String, create_new: bool)
signal back_pressed

static var LOBBY_PREFIX := "TheUnrulyFew" # set from Globals.lobby_prefix() on open, matching Network.lobby_name
const PLAYER_SEPARATOR := "\n"
const LIST_TIMEOUT := 8.0 # seconds to wait for the lobby list
const AUTO_REFRESH_SECONDS := 6.0
const MAX_SHOWN_PLAYERS := 8

@export var row_scene: PackedScene

@onready var _status: Label = %StatusLabel
@onready var _scroll: ScrollContainer = %Scroll
@onready var _list: VBoxContainer = %List
@onready var _refresh_button: Button = %RefreshButton
@onready var _create_button: Button = %CreateButton
@onready var _back_button: Button = %BackButton
@onready var _code_edit: LineEdit = %CodeEdit
@onready var _code_button: Button = %CodeButton
@onready var _title_edit: LineEdit = %TitleEdit

var _busy := false # a refresh is in flight
var _awaiting_list := false
var _list_left := 0.0
var _auto_left := AUTO_REFRESH_SECONDS
var _shown_signature := ""
var _has_listed := false


func _ready() -> void:
	visible = false
	set_process(false)
	_title_edit.max_length = Network.MAX_WORLD_TITLE_LENGTH
	_code_edit.text_submitted.connect(func(_t: String): _join_with_code())
	_code_button.pressed.connect(_join_with_code)
	_refresh_button.pressed.connect(func(): refresh())
	_create_button.pressed.connect(_on_create_pressed)
	_back_button.pressed.connect(func(): back_pressed.emit())
	GDSync.lobbies_received.connect(_on_lobbies_received)


func _exit_tree() -> void:
	if GDSync.lobbies_received.is_connected(_on_lobbies_received):
		GDSync.lobbies_received.disconnect(_on_lobbies_received)


func open() -> void:
	LOBBY_PREFIX = Globals.lobby_prefix()
	visible = true
	set_process(true)
	_shown_signature = ""
	_has_listed = false
	_clear_rows()
	_code_edit.text = ""
	_title_edit.text = ""
	_scroll.custom_minimum_size.y = clampf(get_viewport_rect().size.y * 0.5, 220.0, 440.0)
	_auto_left = AUTO_REFRESH_SECONDS
	refresh()


func close() -> void:
	visible = false
	set_process(false)
	_awaiting_list = false
	_finish_refresh()


func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed or event.echo:
		return
	var focus_owner := get_viewport().gui_get_focus_owner()
	var typing := focus_owner is LineEdit or focus_owner is TextEdit
	var key := event as InputEventKey
	var is_e := key.keycode == KEY_E and not key.alt_pressed and not key.ctrl_pressed and not key.meta_pressed
	if event.is_action_pressed("ui_cancel") or (not typing and is_e):
		get_viewport().set_input_as_handled()
		back_pressed.emit()


func _process(delta: float) -> void:
	if _awaiting_list:
		_list_left -= delta
		if _list_left < 0.0:
			_awaiting_list = false
			_finish_refresh()
			if not _has_listed:
				_show_message("The server did not answer. Press Refresh to try again.", true)
		return
	if _busy:
		return
	_auto_left -= delta
	if _auto_left <= 0.0:
		_auto_left = AUTO_REFRESH_SECONDS
		refresh(true)


# --- UI ---

func _on_create_pressed() -> void:
	var typed := _title_edit.text.strip_edges()
	if not typed.is_empty() and Network.sanitize_title(typed).is_empty():
		_show_message("That world name isn't allowed. Pick another, or leave it empty for a default.", true)
		return
	Globals.menu_world_title = typed # empty = Network names it "<you>'s Tribe"
	lobby_chosen.emit("", true)


func _join_with_code() -> void:
	var code := _code_from_input(_code_edit.text)
	if code.is_empty():
		_show_message("That isn't a valid join code. Codes are 4 letters or numbers.", true)
		return
	lobby_chosen.emit("%s-%s" % [LOBBY_PREFIX, code], false)


# Accepts "3dfk", "3DFK", " 3dfk " or a pasted "TheUnrulyFew-3dfk"; returns "" when it can't be a real code
static func _code_from_input(text: String) -> String:
	var code := text.strip_edges().to_lower()
	var prefix := LOBBY_PREFIX.to_lower() + "-"
	if code.begins_with(prefix):
		code = code.trim_prefix(prefix)
	if code.length() != 4:
		return ""
	for ch in code:
		if not Network.LOBBY_ID_CHARS.contains(ch):
			return ""
	return code


static func _code_of(lobby: String) -> String:
	return lobby.trim_prefix(LOBBY_PREFIX + "-") if lobby.begins_with(LOBBY_PREFIX + "-") else ""


func _clear_rows() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()


func _show_message(text: String, is_error := false) -> void:
	_status.text = text
	_status.modulate = Color(1, 0.55, 0.5, 1) if is_error else Color(1, 1, 1, 0.7)


# One rectangular bar: world name and its players on the left, count and Join button on the right
func _make_row(entry: Dictionary) -> Control:
	var lobby: String = entry["name"]
	var count: int = entry["count"]
	var limit: int = entry["limit"]
	var players: Array = entry["players"]
	var full := count >= limit

	var panel := row_scene.instantiate() as PanelContainer
	if not full:
		panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		panel.gui_input.connect(func(event: InputEvent):
			if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
				lobby_chosen.emit(lobby, false))

	var title := panel.get_node("Margin/Row/Info/Heading/Title") as Label
	var world_title: String = entry.get("title", "")
	title.text = world_title if not world_title.is_empty() else _display_name(lobby)

	var code := _code_of(lobby)
	var code_label := panel.get_node("Margin/Row/Info/Heading/Code") as Label
	code_label.visible = not code.is_empty()
	if not code.is_empty():
		code_label.text = "Code %s" % code.to_upper()

	var who := panel.get_node("Margin/Row/Info/Who") as Label
	if players.is_empty():
		who.text = "%d player%s" % [count, "" if count == 1 else "s"]
	else:
		who.text = ", ".join(players)

	var count_label := panel.get_node("Margin/Row/Side/Count") as Label
	count_label.text = "%d / %d" % [count, limit]

	var join := panel.get_node("Margin/Row/Side/JoinButton") as Button
	join.text = "Full" if full else "Join"
	join.disabled = full
	join.pressed.connect(func(): lobby_chosen.emit(lobby, false))
	return panel


func _display_name(lobby: String) -> String:
	if lobby == LOBBY_PREFIX:
		return "Main World"
	return "World %s" % lobby.trim_prefix(LOBBY_PREFIX + "-").to_upper()


# --- Fetching the lobby list ---

func refresh(silent := false) -> void:
	if _busy:
		return
	_busy = true
	_refresh_button.disabled = true
	if not silent:
		_show_message("Looking for worlds ...")
	if not await _ensure_connected():
		_finish_refresh()
		if is_inside_tree() and not _has_listed:
			_show_message("Could not reach the server. You can still create a new world, or press Refresh to try again.", true)
		return
	if not visible:
		_finish_refresh()
		return
	_awaiting_list = true
	_list_left = LIST_TIMEOUT
	GDSync.get_public_lobbies()


func _finish_refresh() -> void:
	_busy = false
	if _refresh_button != null:
		_refresh_button.disabled = false


# Starts GD-Sync if it is not running. Network (network.gd) carries on with the same connection once the game scene loads.
# (GDSync.is_active() is false while still connecting, so CloudAccount waits for the connected / failed result instead.)
func _ensure_connected() -> bool:
	if GDSync.is_active() and GDSync.get_client_id() >= 0:
		return true
	return await CloudAccount.ensure_connected()


func _on_lobbies_received(lobbies: Array) -> void:
	if not _awaiting_list:
		return # a list asked for by something else
	_awaiting_list = false
	_finish_refresh()
	_has_listed = true
	var entries := _parse_lobbies(lobbies)
	if entries.is_empty():
		_show_message("No worlds are open right now. Create one and others can join you.")
	else:
		_show_message("%d world%s open. Pick one to join." % [entries.size(), "" if entries.size() == 1 else "s"])
	_render(entries)


func _parse_lobbies(lobbies: Array) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for item in lobbies:
		if not item is Dictionary:
			continue
		var lobby: String = str(Network.lobby_field(item, ["Name", "name"], ""))
		if lobby != LOBBY_PREFIX and not lobby.begins_with(LOBBY_PREFIX + "-"):
			continue
		if bool(Network.lobby_field(item, ["HasPassword", "has_password"], false)):
			continue
		var count := int(Network.lobby_field(item, ["PlayerCount", "player_count"], 0))
		if count <= 0:
			continue # empty lobbies are about to disappear
		var limit := int(Network.lobby_field(item, ["PlayerLimit", "player_limit"], Network.MAX_LOBBY_PLAYERS))
		limit = Network.MAX_LOBBY_PLAYERS if limit <= 0 else mini(limit, Network.MAX_LOBBY_PLAYERS)
		var players: Array[String] = []
		var title := ""
		var tags = Network.lobby_field(item, ["Tags", "tags"], {})
		if tags is Dictionary and tags.has(Network.TITLE_TAG):
			title = Network.sanitize_title(str(tags[Network.TITLE_TAG]))
		if tags is Dictionary and tags.has(Network.PLAYERS_TAG):
			for raw in str(tags[Network.PLAYERS_TAG]).split(PLAYER_SEPARATOR):
				var clean := Network.sanitize_name(raw)
				if not clean.is_empty() and players.size() < MAX_SHOWN_PLAYERS:
					players.append(clean)
		entries.append({"name": lobby, "title": title, "count": count, "limit": limit, "players": players})
	# Worlds with room first, then the busiest, so the best choice is at the top
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_full: bool = a["count"] >= a["limit"]
		var b_full: bool = b["count"] >= b["limit"]
		if a_full != b_full:
			return not a_full
		if a["count"] != b["count"]:
			return a["count"] > b["count"]
		return str(a["name"]) < str(b["name"]))
	return entries


func _render(entries: Array[Dictionary]) -> void:
	var signature := JSON.stringify(entries)
	if signature == _shown_signature:
		return # nothing changed: leave the rows (and the scroll position) alone
	_shown_signature = signature
	_clear_rows()
	for entry in entries:
		_list.add_child(_make_row(entry))
