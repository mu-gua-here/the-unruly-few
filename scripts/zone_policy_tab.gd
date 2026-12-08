class_name ZonePolicyTab
extends HBoxContainer
## The "Zones" category of the policy editor (scenes/ui/zone_policy_tab.tscn). A zone is a named policy: a name, an outline colour and
## the set of tiles it covers. The other policies use zones by name (e.g. "standing in <zone>").
## Tiles are chosen two ways: by hand (the editor closes and the player clicks tiles in the world, see Builder.begin_zone_edit),
## or by condition groups on the fixed properties of each tile type (TileInfo), checked ONCE when "Apply to the map" is pressed.
## Unlike rules there is no draft or PASS step: everything here takes effect at once.

## Asks the policy editor to close so the player can pick this zone's tiles in the world
signal pick_requested(zone: int)

const PALETTE := [Color("e8c547"), Color("7cc6fe"), Color("ef7674"), Color("8bd17c"), Color("c792ea"), Color("ffa552"), Color("4ecdc4"), Color("f78fb3")]
const EPSILON := 0.001

@export var group_row_scene: PackedScene
@export var clause_row_scene: PackedScene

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
@onready var _condition_holder: VBoxContainer = %ConditionHolder
@onready var _apply_button: Button = %ApplyButton
@onready var _override_check: CheckBox = %OverrideExistingCheck
@onready var _apply_note: Label = %ApplyNote

var _zone_ids: Array[int] = [] # the zone behind each list entry
var _selected: int = ZoneMap.Type.NONE
var _loading := false # true while the form is filled from the zone, so that doesn't write back into it
var _active := false # the tab is showing (the selected zone's outline marches only then)
var _connected_to: ZoneMap = null
var _root_group: PolicyGroupRow = null
var _zone_conditions: Dictionary = {} # zone type -> Condition, remembered while the session is open
var _read_only := false


func _ready() -> void:
	PolicyCatalog.tint(_tiles_header, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_condition_header, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_default_note, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_name_edit, PolicyCatalog.COLOR_NAME)
	PolicyCatalog.tint(_new_button, PolicyCatalog.COLOR_GOOD)
	PolicyCatalog.tint(_delete_button, PolicyCatalog.COLOR_NO)
	PolicyCatalog.tint(_apply_button, PolicyCatalog.COLOR_ACTION)

	_list.item_selected.connect(_on_zone_selected)
	_new_button.pressed.connect(_on_new_pressed)
	_delete_button.pressed.connect(_on_delete_pressed)
	_name_edit.text_changed.connect(_on_name_changed)
	_color_button.color_changed.connect(_on_color_changed)
	_pick_button.pressed.connect(func() -> void:
		if not _read_only:
			pick_requested.emit(_selected))
	_clear_button.pressed.connect(_on_clear_pressed)
	_apply_button.pressed.connect(_on_apply_pressed)


func _builder() -> Builder:
	return Globals.builder as Builder


## The policy editor calls this when this tab becomes the visible one (or stops being it, or the editor closes)
func set_active(on: bool) -> void:
	if on == _active:
		if on:
			_refresh_list()
			_update_tile_count()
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
	_clear_conditions()
	if not valid:
		return
	_loading = true
	_name_edit.text = ZoneMap.label(_selected)
	_name_edit.editable = ZoneMap.is_custom(_selected)
	_color_button.color = ZoneMap.color(_selected)
	_default_note.visible = not ZoneMap.is_custom(_selected)

	if group_row_scene != null and clause_row_scene != null:
		_root_group = group_row_scene.instantiate()
		_condition_holder.add_child(_root_group)
		var saved_cond: Condition = _zone_conditions.get(_selected)
		_root_group.setup(
			saved_cond,
			0,
			group_row_scene,
			clause_row_scene,
			false,
			func() -> Condition: return Condition.leaf(ZoneClauseRow.TYPE_FIELD, "==", "grass"),
			"No conditions here: add a condition or group below."
		)
		_root_group.changed.connect(_on_condition_changed)

	_loading = false
	_update_tile_count()
	if _read_only:
		set_read_only(true)


func _clear_conditions() -> void:
	if _root_group != null:
		_condition_holder.remove_child(_root_group)
		_root_group.queue_free()
		_root_group = null


func _on_condition_changed() -> void:
	if _loading or _root_group == null or _selected == ZoneMap.Type.NONE:
		return
	_zone_conditions[_selected] = _root_group.to_condition()


func _update_tile_count() -> void:
	var builder := _builder()
	if builder == null or _selected == ZoneMap.Type.NONE or not ZoneMap.is_valid(_selected):
		return
	var count := builder.zones.cells_of(_selected).size()
	_tile_count.text = "%d tile%s" % [count, "" if count == 1 else "s"]
	_clear_button.disabled = _read_only or count == 0


# --- Making, changing and deleting zones -------------------------------------------------------------------------

func _on_new_pressed() -> void:
	if _read_only:
		return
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
	if _read_only:
		return
	var builder := _builder()
	if builder == null or not ZoneMap.is_custom(_selected):
		return
	var gone := _selected
	if builder.zone_edit_type == gone:
		builder.end_zone_edit()
	_set_marching(false)
	_selected = ZoneMap.Type.NONE
	_zone_conditions.erase(gone)
	builder.zones.remove_zone(gone)
	_refresh_list()
	if not _zone_ids.is_empty():
		_select_zone(_zone_ids[0])


func _on_name_changed(text: String) -> void:
	if _read_only:
		return
	var builder := _builder()
	if _loading or builder == null or not ZoneMap.is_custom(_selected):
		return
	builder.zones.rename_zone(_selected, text if text.strip_edges() != "" else "Zone")


func _on_color_changed(color: Color) -> void:
	if _read_only:
		return
	var builder := _builder()
	if _loading or builder == null or _selected == ZoneMap.Type.NONE:
		return
	builder.zones.recolor_zone(_selected, color)


func _on_clear_pressed() -> void:
	if _read_only:
		return
	var builder := _builder()
	if builder == null or _selected == ZoneMap.Type.NONE:
		return
	builder.perform_paint_zones(builder.zones.cells_of(_selected).duplicate(), ZoneMap.Type.NONE)
	_apply_note.text = ""
	_update_tile_count()
	_refresh_list()


# --- Choosing tiles by condition ---------------------------------------------------------------------------------

func _on_apply_pressed() -> void:
	if _read_only:
		return
	var builder := _builder()
	if builder == null or _selected == ZoneMap.Type.NONE or _root_group == null:
		return
	var cond := _root_group.to_condition()
	if cond == null:
		_apply_note.text = "Add at least one condition first."
		return
	var count := builder.apply_zone_by_tiles(_selected, _make_matcher(cond), _override_check.button_pressed)
	_apply_note.text = "%s now covers %d tile%s." % [ZoneMap.label(_selected), count, "" if count == 1 else "s"]
	_update_tile_count()
	_refresh_list()


func _make_matcher(cond: Condition) -> Callable:
	return func(tile_type: String) -> bool:
		return _eval_condition(cond, tile_type)


static func _eval_condition(c: Condition, tile_type: String) -> bool:
	if c == null:
		return true
	match c.kind:
		Condition.Kind.LEAF:
			return _eval_leaf(c, tile_type)
		Condition.Kind.NOT:
			return not _eval_condition(c.children[0], tile_type) if not c.children.is_empty() else false
		Condition.Kind.AND:
			for child in c.children:
				if not _eval_condition(child, tile_type):
					return false
			return true
		Condition.Kind.OR:
			for child in c.children:
				if _eval_condition(child, tile_type):
					return true
			return false
	return false


static func _eval_leaf(c: Condition, tile_type: String) -> bool:
	if c.field == ZoneClauseRow.TYPE_FIELD:
		var same: bool = tile_type == str(c.value)
		return not same if c.op == "!=" else same
	var value := TileInfo.get_property(tile_type, c.field)
	var limit := float(c.value)
	match c.op:
		">=":
			return value >= limit - EPSILON
		">":
			return value > limit + EPSILON
		"<=":
			return value <= limit + EPSILON
		"<":
			return value < limit - EPSILON
		"==":
			return absf(value - limit) <= EPSILON
		"!=":
			return absf(value - limit) > EPSILON
	return false


func set_read_only(ro: bool) -> void:
	_read_only = ro
	_new_button.disabled = ro
	_delete_button.disabled = ro or _selected == ZoneMap.Type.NONE or not ZoneMap.is_custom(_selected)
	_name_edit.editable = not ro and ZoneMap.is_custom(_selected)
	_color_button.disabled = ro
	_pick_button.disabled = ro
	var builder := _builder()
	var has_tiles := builder != null and _selected != ZoneMap.Type.NONE and not builder.zones.cells_of(_selected).is_empty()
	_clear_button.disabled = ro or not has_tiles
	_apply_button.disabled = ro
	_override_check.disabled = ro
	_set_controls_disabled(_condition_holder, ro)


func _set_controls_disabled(node: Node, disabled: bool) -> void:
	for child in node.get_children():
		if child is BaseButton:
			(child as BaseButton).disabled = disabled
		elif child is LineEdit:
			(child as LineEdit).editable = not disabled
		elif child is SpinBox:
			(child as SpinBox).editable = not disabled
		_set_controls_disabled(child, disabled)
