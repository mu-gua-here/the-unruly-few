class_name ZonePolicyTab
extends HBoxContainer
## The "Zones" category of the policy editor (scenes/ui/zone_policy_tab.tscn). A zone is a named policy: a name, an outline colour and
## the set of tiles it covers. The other policies use zones by name (e.g. "standing in <zone>").
## Tiles are chosen two ways: by hand (the editor closes and the player clicks tiles in the world, see Builder.begin_zone_edit),
## or by conditions on the fixed properties of each tile type (TileInfo), checked ONCE when "Apply to the map" is pressed.
## Unlike rules there is no draft or PASS step: everything here takes effect at once.

## Asks the policy editor to close so the player can pick this zone's tiles in the world
signal pick_requested(zone: int)

const PALETTE := [Color("e8c547"), Color("7cc6fe"), Color("ef7674"), Color("8bd17c"), Color("c792ea"), Color("ffa552"), Color("4ecdc4"), Color("f78fb3")]
const TYPE_PROPERTY := "type" # the first thing a condition can look at; the others are TileInfo.PROPERTIES
const TYPE_OPS := ["is", "is not"]
const NUMBER_OPS := ["at least", "more than", "at most", "less than"]
const EPSILON := 0.001

@onready var _list: ItemList = %ZoneList
@onready var _new_button: Button = %NewButton
@onready var _delete_button: Button = %DeleteButton
@onready var _form: VBoxContainer = %Form
@onready var _name_edit: LineEdit = %NameEdit
@onready var _color_button: ColorPickerButton = %ColorButton
@onready var _default_note: Label = %DefaultNote
@onready var _tiles_header: Label = %TilesHeader
@onready var _tile_count: Label = %TileCount
@onready var _pick_button: Button = %PickButton
@onready var _clear_button: Button = %ClearButton
@onready var _condition_header: Label = %ConditionHeader
@onready var _match_mode: OptionButton = %MatchMode
@onready var _condition_holder: VBoxContainer = %ConditionHolder
@onready var _add_condition_button: Button = %AddConditionButton
@onready var _apply_button: Button = %ApplyButton
@onready var _apply_note: Label = %ApplyNote

var _zone_ids: Array[int] = [] # the zone behind each list entry
var _selected: int = ZoneMap.Type.NONE
var _loading := false # true while the form is filled from the zone, so that doesn't write back into it
var _active := false # the tab is showing (the selected zone's outline marches only then)
var _connected_to: ZoneMap = null
var _rows: Array[Dictionary] = [] # the condition rows: {row, prop, op, type, number} (the widgets)


func _ready() -> void:
	PolicyCatalog.tint(_tiles_header, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_condition_header, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_default_note, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_name_edit, PolicyCatalog.COLOR_NAME)
	PolicyCatalog.tint(_new_button, PolicyCatalog.COLOR_GOOD)
	PolicyCatalog.tint(_delete_button, PolicyCatalog.COLOR_NO)
	PolicyCatalog.tint(_add_condition_button, PolicyCatalog.COLOR_ACTION)
	_match_mode.add_item("ALL of these")
	_match_mode.add_item("ANY of these")

	_list.item_selected.connect(_on_zone_selected)
	_new_button.pressed.connect(_on_new_pressed)
	_delete_button.pressed.connect(_on_delete_pressed)
	_name_edit.text_changed.connect(_on_name_changed)
	_color_button.color_changed.connect(_on_color_changed)
	_pick_button.pressed.connect(func() -> void: pick_requested.emit(_selected))
	_clear_button.pressed.connect(_on_clear_pressed)
	_add_condition_button.pressed.connect(_add_condition_row)
	_apply_button.pressed.connect(_on_apply_pressed)


func _builder() -> Builder:
	return Globals.builder as Builder


## The policy editor calls this when this tab becomes the visible one (or stops being it, or the editor closes)
func set_active(on: bool) -> void:
	if on == _active:
		if on:
			_refresh_list()
		return
	_active = on
	if on:
		_connect_zones()
		_refresh_list()
		if _selected == ZoneMap.Type.NONE and not _zone_ids.is_empty():
			_select_zone(_zone_ids[0])
		else:
			_load_form()
	_set_marching(on)


## Cheap refresh of the tile counts (the policy editor calls it a few times a second while open)
func refresh_counts() -> void:
	if not _active:
		return
	_refresh_list()
	_update_tile_count()


func _connect_zones() -> void:
	var builder := _builder()
	if builder == null or builder.zones == _connected_to:
		return
	_connected_to = builder.zones
	_connected_to.defs_changed.connect(_refresh_list)


# The selected zone's outline turns into marching dashes while this tab is showing it
func _set_marching(on: bool) -> void:
	var builder := _builder()
	if builder != null and _selected != ZoneMap.Type.NONE:
		builder.set_zone_editing(_selected, on)


# --- The zone list -----------------------------------------------------------------------------------------------

func _list_text(zone: int) -> String:
	var count := _builder().zones.cells_of(zone).size()
	return "%s  (%d)" % [ZoneMap.label(zone), count]


func _refresh_list() -> void:
	var builder := _builder()
	if builder == null:
		return
	_loading = true
	_list.clear()
	_zone_ids.clear()
	for zone in ZoneMap.zone_types():
		_zone_ids.append(zone)
		var index := _list.add_item(_list_text(zone))
		_list.set_item_custom_fg_color(index, ZoneMap.color(zone))
	var selected_index := _zone_ids.find(_selected)
	if selected_index >= 0:
		_list.select(selected_index)
	_loading = false


func _on_zone_selected(index: int) -> void:
	if _loading or index < 0 or index >= _zone_ids.size():
		return
	_select_zone(_zone_ids[index])


func _select_zone(zone: int) -> void:
	_set_marching(false)
	_selected = zone
	_set_marching(_active)
	var index := _zone_ids.find(zone)
	if index >= 0:
		_loading = true
		_list.select(index)
		_loading = false
	_apply_note.text = ""
	_load_form()


func _load_form() -> void:
	var builder := _builder()
	var valid := builder != null and ZoneMap.is_valid(_selected) and _selected != ZoneMap.Type.NONE
	_form.visible = valid
	_delete_button.disabled = not valid or not ZoneMap.is_custom(_selected)
	if not valid:
		return
	_loading = true
	_name_edit.text = ZoneMap.label(_selected)
	_name_edit.editable = ZoneMap.is_custom(_selected)
	_color_button.color = ZoneMap.color(_selected)
	_default_note.visible = not ZoneMap.is_custom(_selected)
	_loading = false
	_update_tile_count()


func _update_tile_count() -> void:
	var builder := _builder()
	if builder == null or _selected == ZoneMap.Type.NONE or not ZoneMap.is_valid(_selected):
		return
	var count := builder.zones.cells_of(_selected).size()
	_tile_count.text = "%d tile%s" % [count, "" if count == 1 else "s"]
	_clear_button.disabled = count == 0


# --- Making, changing and deleting zones -------------------------------------------------------------------------

func _on_new_pressed() -> void:
	var builder := _builder()
	if builder == null:
		return
	var color: Color = PALETTE[ZoneMap.zone_types().size() % PALETTE.size()]
	var zone := builder.zones.define_zone("New zone", color)
	_refresh_list()
	_select_zone(zone)
	_name_edit.grab_focus()
	_name_edit.select_all()


func _on_delete_pressed() -> void:
	var builder := _builder()
	if builder == null or not ZoneMap.is_custom(_selected):
		return
	var gone := _selected
	if builder.zone_edit_type == gone:
		builder.end_zone_edit()
	_set_marching(false)
	_selected = ZoneMap.Type.NONE
	builder.zones.remove_zone(gone)
	_refresh_list()
	if not _zone_ids.is_empty():
		_select_zone(_zone_ids[0])


func _on_name_changed(text: String) -> void:
	var builder := _builder()
	if _loading or builder == null or not ZoneMap.is_custom(_selected):
		return
	builder.zones.rename_zone(_selected, text if text.strip_edges() != "" else "Zone")


func _on_color_changed(color: Color) -> void:
	var builder := _builder()
	if _loading or builder == null or _selected == ZoneMap.Type.NONE:
		return
	builder.zones.recolor_zone(_selected, color)


func _on_clear_pressed() -> void:
	var builder := _builder()
	if builder == null or _selected == ZoneMap.Type.NONE:
		return
	builder.perform_paint_zones(builder.zones.cells_of(_selected).duplicate(), ZoneMap.Type.NONE)
	_apply_note.text = ""
	_update_tile_count()
	_refresh_list()


# --- Choosing tiles by condition ---------------------------------------------------------------------------------

func _add_condition_row() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var prop := OptionButton.new()
	prop.add_item("Tile type")
	for property in TileInfo.LABELS:
		prop.add_item(TileInfo.label(property))
	var op := OptionButton.new()
	var type_pick := OptionButton.new()
	for type in TileInfo.TYPES:
		type_pick.add_item(String(type).capitalize())
	var number := SpinBox.new()
	number.min_value = 0.0
	number.max_value = 1.0
	number.step = 0.05
	number.value = 0.5
	var remove := Button.new()
	remove.text = "X"
	for control in [prop, op, type_pick, remove]:
		control.add_theme_font_size_override("font_size", 20)
	number.get_line_edit().add_theme_font_size_override("font_size", 20)
	PolicyCatalog.tint(remove, PolicyCatalog.COLOR_NO)
	for control in [prop, op, type_pick, number, remove]:
		row.add_child(control)

	var data := {"row": row, "prop": prop, "op": op, "type": type_pick, "number": number}
	_rows.append(data)
	prop.item_selected.connect(func(_i: int) -> void: _sync_row(data))
	remove.pressed.connect(func() -> void:
		_rows.erase(data)
		row.queue_free())
	_condition_holder.add_child(row)
	_sync_row(data)


# What a row offers depends on what it looks at: a tile type ("is grass") or a 0..1 property ("at least 0.5")
func _sync_row(data: Dictionary) -> void:
	var is_type: bool = data["prop"].selected == 0
	var op: OptionButton = data["op"]
	op.clear()
	for text in (TYPE_OPS if is_type else NUMBER_OPS):
		op.add_item(text)
	op.select(0)
	data["type"].visible = is_type
	data["number"].visible = not is_type


func _on_apply_pressed() -> void:
	var builder := _builder()
	if builder == null or _selected == ZoneMap.Type.NONE:
		return
	if _rows.is_empty():
		_apply_note.text = "Add at least one condition first."
		return
	var count := builder.apply_zone_by_tiles(_selected, _make_matcher())
	_apply_note.text = "%s now covers %d tile%s." % [ZoneMap.label(_selected), count, "" if count == 1 else "s"]
	_update_tile_count()
	_refresh_list()


# The rows as plain values, so the check doesn't depend on widgets that may change or vanish while it runs
func _make_matcher() -> Callable:
	var clauses: Array[Dictionary] = []
	for data in _rows:
		var property: String = TYPE_PROPERTY
		if data["prop"].selected > 0:
			property = TileInfo.LABELS[data["prop"].selected - 1]
		clauses.append({
			"property": property,
			"op": data["op"].selected,
			"type": data["type"].get_item_text(data["type"].selected).to_lower(),
			"value": data["number"].value,
		})
	var any_of: bool = _match_mode.selected == 1
	return func(tile_type: String) -> bool:
		for clause in clauses:
			var ok := _clause_passes(clause, tile_type)
			if any_of and ok:
				return true
			if not any_of and not ok:
				return false
		return not any_of


static func _clause_passes(clause: Dictionary, tile_type: String) -> bool:
	if clause["property"] == TYPE_PROPERTY:
		var same: bool = tile_type == clause["type"]
		return same if clause["op"] == 0 else not same
	var value := TileInfo.get_property(tile_type, clause["property"])
	var limit: float = clause["value"]
	match int(clause["op"]):
		0:
			return value >= limit - EPSILON
		1:
			return value > limit + EPSILON
		2:
			return value <= limit + EPSILON
		_:
			return value < limit - EPSILON
