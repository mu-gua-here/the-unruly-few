extends Button
class_name SearchableDropdown

## A dropdown button with a search bar at the top of its popup.
## Mirrors the subset of OptionButton's API used by the policy editor so rows can
## drop it in wherever players pick a variable, operator, value, action, or zone.

signal item_selected(index: int)

const MAX_POPUP_HEIGHT := 300.0
const MIN_POPUP_WIDTH := 220.0
const ITEM_HEIGHT := 32.0

var selected: int = -1
var item_count: int:
	get:
		return _items.size()

# Each entry: { "label": String, "id": int, "separator": bool, "tooltip": String, "category": String }
var _items: Array[Dictionary] = []
var _current_category := ""
var _popup_text_color := Color(0.937, 0.902, 0.8)
var _heading_color := Color(0.62, 0.60, 0.54)

var _popup: PopupPanel = null
var _search_edit: LineEdit = null
var _list_box: VBoxContainer = null
var _scroll: ScrollContainer = null
var _first_match_index: int = -1


func _ready() -> void:
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	clip_text = true
	pressed.connect(_open_popup)
	_build_popup()


func _build_popup() -> void:
	if _popup != null:
		return
	_popup = PopupPanel.new()
	_popup.visible = false
	add_child(_popup)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 6)
	margin.add_theme_constant_override("margin_right", 6)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	_popup.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	margin.add_child(vbox)

	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = "Search..."
	_search_edit.clear_button_enabled = true
	_search_edit.add_theme_font_size_override("font_size", 16)
	_search_edit.text_changed.connect(_on_search_changed)
	_search_edit.text_submitted.connect(_on_search_submitted)
	_search_edit.gui_input.connect(_on_search_gui_input)
	vbox.add_child(_search_edit)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 2)
	_scroll.add_child(_list_box)


func clear() -> void:
	_items.clear()
	_current_category = ""
	selected = -1
	text = ""


func add_item(label: String, id: int = -1) -> void:
	var resolved_id := id if id >= 0 else _items.size()
	_items.append({
		"label": label,
		"id": resolved_id,
		"separator": false,
		"tooltip": "",
		"category": _current_category,
	})


func add_separator(label: String) -> void:
	_current_category = label
	_items.append({
		"label": label,
		"id": -1,
		"separator": true,
		"tooltip": "",
		"category": label,
	})


func set_item_tooltip(index: int, tooltip: String) -> void:
	if index >= 0 and index < _items.size():
		_items[index]["tooltip"] = tooltip


func get_item_id(index: int) -> int:
	if index >= 0 and index < _items.size():
		return int(_items[index]["id"])
	return -1


func get_item_text(index: int) -> String:
	if index >= 0 and index < _items.size():
		return String(_items[index]["label"])
	return ""


func get_selected_id() -> int:
	return get_item_id(selected)


func set_popup_text_color(color: Color) -> void:
	_popup_text_color = color


func select(index: int) -> void:
	if index < 0 or index >= _items.size() or bool(_items[index]["separator"]):
		selected = -1
		text = ""
		return
	selected = index
	text = String(_items[index]["label"]) + "  ▾"


func _open_popup() -> void:
	if disabled or _items.is_empty():
		return
	_build_popup()
	_search_edit.text = ""
	_rebuild_list("")

	var rect := get_global_rect()
	var width := maxf(rect.size.x, MIN_POPUP_WIDTH)
	var est_height := minf(_estimate_list_height() + 56.0, MAX_POPUP_HEIGHT + 56.0)
	_scroll.custom_minimum_size = Vector2(width - 12.0, minf(_estimate_list_height(), MAX_POPUP_HEIGHT))

	var pos := Vector2(rect.position.x, rect.position.y + rect.size.y + 2.0)
	var vp_size := get_viewport_rect().size
	if pos.x + width > vp_size.x - 8.0:
		pos.x = maxf(8.0, vp_size.x - width - 8.0)
	if pos.y + est_height > vp_size.y - 8.0:
		pos.y = maxf(8.0, rect.position.y - est_height - 2.0)

	_popup.position = Vector2i(int(pos.x), int(pos.y))
	_popup.size = Vector2i(int(width), int(est_height))
	_popup.popup()
	_search_edit.grab_focus()


func _estimate_list_height() -> float:
	var visible_rows := _list_box.get_child_count()
	return maxf(float(visible_rows) * ITEM_HEIGHT, ITEM_HEIGHT)


func _on_search_changed(filter_text: String) -> void:
	_rebuild_list(filter_text)
	if _popup.visible:
		_scroll.custom_minimum_size.y = minf(_estimate_list_height(), MAX_POPUP_HEIGHT)


func _on_search_submitted(_text: String) -> void:
	if _first_match_index >= 0:
		_pick_item(_first_match_index)


func _on_search_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_popup.hide()
		accept_event()


func _rebuild_list(raw_filter: String) -> void:
	for child in _list_box.get_children():
		_list_box.remove_child(child)
		child.queue_free()

	var q := raw_filter.strip_edges().to_lower()
	_first_match_index = -1

	# Collect matching items per heading so empty headings stay hidden while searching
	var pending_heading := ""
	var shown_count := 0
	for i in _items.size():
		var item: Dictionary = _items[i]
		if bool(item["separator"]):
			pending_heading = String(item["label"])
			continue

		var label := String(item["label"])
		var cat := String(item["category"])
		if q != "" and label.to_lower().find(q) < 0 and cat.to_lower().find(q) < 0:
			continue

		if pending_heading != "":
			var heading := Label.new()
			heading.text = pending_heading
			heading.add_theme_font_size_override("font_size", 14)
			heading.add_theme_color_override("font_color", _heading_color)
			_list_box.add_child(heading)
			pending_heading = ""

		var btn := Button.new()
		btn.text = label
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.flat = true
		btn.tooltip_text = String(item["tooltip"])
		btn.add_theme_font_size_override("font_size", 17)
		var color := _popup_text_color if i != selected else Color(0.91, 0.69, 0.294)
		btn.add_theme_color_override("font_color", color)
		btn.add_theme_color_override("font_hover_color", Color.WHITE)
		btn.pressed.connect(_pick_item.bind(i))
		_list_box.add_child(btn)

		if _first_match_index < 0:
			_first_match_index = i
		shown_count += 1

	if shown_count == 0:
		var empty := Label.new()
		empty.text = "No matches"
		empty.add_theme_font_size_override("font_size", 15)
		empty.add_theme_color_override("font_color", _heading_color)
		_list_box.add_child(empty)


func _pick_item(index: int) -> void:
	select(index)
	_popup.hide()
	item_selected.emit(index)
