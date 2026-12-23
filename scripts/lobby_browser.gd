extends Control
class_name LobbyBrowser

## The lobby page (shown by main_menu.gd after "Join Server"): one rectangular bar per available world, in a single scrolling
## column, each listing the players who are in it. Pick one to join, or open a new world. The UI is built in code, so there is
## no scene for it; it inherits the main menu's theme.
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
const ROW_HEIGHT := 76.0

var _status: Label
var _scroll: ScrollContainer
var _list: VBoxContainer
var _refresh_button: Button
var _create_button: Button
var _back_button: Button
var _code_edit: LineEdit
var _code_button: Button
var _title_edit: LineEdit

var _busy := false # a refresh is in flight
var _awaiting_list := false
var _list_left := 0.0
var _auto_left := AUTO_REFRESH_SECONDS
var _shown_signature := ""
var _has_listed := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	set_process(false)
	_build_ui()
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

func _build_ui() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.35)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(600, 0)
	box.add_theme_constant_override("separation", 10)
	center.add_child(box)

	var title := Label.new()
	title.text = "Choose a World"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 44)
	box.add_child(title)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(0, 22)
	_status.add_theme_font_size_override("font_size", 14)
	box.add_child(_status)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.custom_minimum_size = Vector2(0, 340)
	box.add_child(_scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	_scroll.add_child(_list)

	# Join a world directly with the code its host can read out (shown small on each bar and in the game's status line)
	var code_row := HBoxContainer.new()
	code_row.add_theme_constant_override("separation", 10)
	box.add_child(code_row)

	_code_edit = LineEdit.new()
	_code_edit.placeholder_text = "Have a join code? Enter it here"
	_code_edit.max_length = 24 # room for a pasted full lobby name; it is cleaned up in _code_from_input
	_code_edit.clear_button_enabled = true
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.text_submitted.connect(func(_t: String): _join_with_code())
	code_row.add_child(_code_edit)

	_code_button = Button.new()
	_code_button.text = "Join with Code"
	_code_button.pressed.connect(_join_with_code)
	code_row.add_child(_code_button)

	_title_edit = LineEdit.new()
	_title_edit.placeholder_text = "Name for a new world (optional)"
	_title_edit.max_length = Network.MAX_WORLD_TITLE_LENGTH
	_title_edit.clear_button_enabled = true
	box.add_child(_title_edit)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	box.add_child(buttons)

	_refresh_button = _make_button("Refresh", buttons)
	_refresh_button.pressed.connect(func(): refresh())
	_create_button = _make_button("Create New World", buttons)
	_create_button.pressed.connect(_on_create_pressed)
	_back_button = _make_button("Back", buttons)
	_back_button.pressed.connect(func(): back_pressed.emit())


func _make_button(text: String, parent: Control) -> Button:
	var button := Button.new()
	button.text = text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(button)
	return button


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

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not full:
		panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		panel.gui_input.connect(func(event: InputEvent):
			if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
				lobby_chosen.emit(lobby, false))

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	margin.add_child(row)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.add_theme_constant_override("separation", 2)
	row.add_child(info)

	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 10)
	info.add_child(heading)

	var title := Label.new()
	var world_title: String = entry.get("title", "")
	title.text = world_title if not world_title.is_empty() else _display_name(lobby)
	title.add_theme_font_size_override("font_size", 20)
	heading.add_child(title)

	var code := _code_of(lobby)
	if not code.is_empty():
		var code_label := Label.new()
		code_label.text = "Code %s" % code.to_upper()
		code_label.size_flags_vertical = Control.SIZE_SHRINK_END
		code_label.add_theme_font_size_override("font_size", 13)
		code_label.modulate = Color(1, 1, 1, 0.45)
		code_label.tooltip_text = "Share this code so friends can join this world directly."
		heading.add_child(code_label)

	var who := Label.new()
	who.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	who.add_theme_font_size_override("font_size", 14)
	who.modulate = Color(1, 1, 1, 0.8)
	if players.is_empty():
		who.text = "%d player%s" % [count, "" if count == 1 else "s"]
	else:
		who.text = ", ".join(players)
	info.add_child(who)

	var side := VBoxContainer.new()
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	side.add_theme_constant_override("separation", 4)
	row.add_child(side)

	var count_label := Label.new()
	count_label.text = "%d / %d" % [count, limit]
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_label.add_theme_font_size_override("font_size", 20)
	side.add_child(count_label)

	var join := Button.new()
	join.text = "Full" if full else "Join"
	join.disabled = full
	join.custom_minimum_size = Vector2(90, 0)
	join.pressed.connect(func(): lobby_chosen.emit(lobby, false))
	side.add_child(join)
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
