extends HBoxContainer
class_name PolicyActionRow

## One action of a rule's THEN list (policy_action_row.tscn). Edits its Action in place.
## Two-level dropdown layout:
##   [Action Group v]  [Target / Specifier v]  [Count]  [Activity v]  [Zone v]  [Up]  [X]
## Examples:
##   [Gather] [Fruit]
##   [Build]  [Hut]   [3]
##   [Clear]  [Stumps]
##   [Move into a house]
##   [Go to]  [Gathering area]
##   [Forbid] [Entering] [Restricted area]

signal changed
signal remove_requested
signal move_requested(direction: int) # -1 = earlier in the list, +1 = later

@onready var _group_option = %KindOption
@onready var _target_option = %TargetOption
@onready var _count_spin: SpinBox = %CountSpin
@onready var _activity_option = %ActivityOption
@onready var _zone_option = %ZoneOption
@onready var _up_button: Button = %UpButton
@onready var _remove_button: Button = %RemoveButton

var _action: Action
var _group_ids: Array[String] = [] # lines up with _group_option items ("" = category heading)
var _target_entries: Array[Dictionary] = [] # lines up with _target_option items
var _zones: Array[int] = [] # lines up with _zone_option items (ZoneMap.Type)
var _loading := false
var _built := false


## `first` = the first action of the rule (its Up button is disabled)
func setup(action: Action, first: bool) -> void:
	_action = action
	if not _built:
		_build()
	_loading = true
	var group_id := PolicyCatalog.action_group_for(action.kind)
	_group_option.select(_group_ids.find(group_id))
	_populate_targets(group_id, action.kind, action.target)
	_count_spin.value = float(maxi(action.count, 0))
	_activity_option.select(_find_activity_index(action.activity))
	_zone_option.select(_zones.find(action.zone))
	_up_button.disabled = first
	_loading = false
	_update_visibility(group_id)


func _build() -> void:
	_built = true
	for category in PolicyCatalog.ACTION_CATEGORIES:
		_group_option.add_separator(category)
		_group_ids.append("")
		for entry in PolicyCatalog.ACTION_GROUPS:
			if entry["cat"] == category:
				_group_option.add_item(entry["label"])
				_group_ids.append(String(entry["id"]))
	for activity in PolicyCatalog.ACTIVITY_LABELS:
		var text: String = PolicyCatalog.ACTIVITY_LABELS[activity]
		_activity_option.add_item(text.substr(0, 1).to_upper() + text.substr(1), activity)
	for type in ZoneMap.zone_types():
		if type != ZoneMap.Type.NONE:
			_zone_option.add_item(ZoneMap.label(type))
			_zones.append(type)

	PolicyCatalog.tint(_group_option, PolicyCatalog.COLOR_ACTION)
	PolicyCatalog.tint(_target_option, PolicyCatalog.COLOR_VALUE)
	PolicyCatalog.tint(_count_spin, PolicyCatalog.COLOR_VALUE)
	PolicyCatalog.tint(_activity_option, PolicyCatalog.COLOR_VALUE)
	PolicyCatalog.tint(_zone_option, PolicyCatalog.COLOR_NAME)
	PolicyCatalog.tint(_remove_button, PolicyCatalog.COLOR_NO)

	_group_option.item_selected.connect(_on_group_selected)
	_target_option.item_selected.connect(_on_target_selected)
	_count_spin.value_changed.connect(_on_count_changed)
	_activity_option.item_selected.connect(_on_activity_selected)
	_zone_option.item_selected.connect(_on_zone_selected)
	_up_button.pressed.connect(func() -> void: move_requested.emit(-1))
	_remove_button.pressed.connect(func() -> void: remove_requested.emit())


func _find_activity_index(activity: int) -> int:
	for i in _activity_option.item_count:
		if _activity_option.get_item_id(i) == activity:
			return i
	return 0


func _populate_targets(group_id: String, current_kind: int, current_target: String) -> void:
	_target_option.clear()
	_target_entries = PolicyCatalog.action_targets_for(group_id)
	if _target_entries.is_empty():
		return
	var pick_idx := 0
	for i in _target_entries.size():
		var entry: Dictionary = _target_entries[i]
		_target_option.add_item(String(entry["label"]))
		if int(entry["kind"]) == current_kind and String(entry.get("target", "")) == current_target:
			pick_idx = i
	_target_option.select(pick_idx)


func _update_visibility(group_id: String) -> void:
	var permission := _action.is_permission()
	_target_option.visible = not permission and _target_entries.size() > 1
	_count_spin.visible = PolicyCatalog.group_has_count(group_id)
	_activity_option.visible = permission
	_zone_option.visible = permission or _action.kind == Action.Kind.GO_TO_ZONE


func _on_group_selected(index: int) -> void:
	if _loading or index < 0 or index >= _group_ids.size():
		return
	var group_id := _group_ids[index]
	if group_id == "":
		return
	_loading = true
	_action.kind = PolicyCatalog.default_kind_for_group(group_id) as Action.Kind
	_action.target = ""
	if not PolicyCatalog.group_has_count(group_id):
		_action.count = 0
		_count_spin.value = 0.0
	_populate_targets(group_id, _action.kind, _action.target)
	if not _target_entries.is_empty():
		var first_entry: Dictionary = _target_entries[maxi(_target_option.selected, 0)]
		_action.kind = int(first_entry["kind"]) as Action.Kind
		_action.target = String(first_entry.get("target", ""))
	# Walking *to* the restricted area is rarely the point, so Go to starts on the gathering area
	if _action.kind == Action.Kind.GO_TO_ZONE and _action.zone == ZoneMap.Type.RESTRICTED:
		_action.zone = ZoneMap.Type.GATHERING
		_zone_option.select(_zones.find(_action.zone))
	_update_visibility(group_id)
	_loading = false
	changed.emit()


func _on_target_selected(index: int) -> void:
	if _loading or index < 0 or index >= _target_entries.size():
		return
	var entry: Dictionary = _target_entries[index]
	_action.kind = int(entry["kind"]) as Action.Kind
	_action.target = String(entry.get("target", ""))
	changed.emit()


func _on_count_changed(value: float) -> void:
	if _loading:
		return
	_action.count = maxi(int(roundf(value)), 0)
	changed.emit()


func _on_activity_selected(index: int) -> void:
	if _loading:
		return
	_action.activity = _activity_option.get_item_id(index) as Action.Activity
	changed.emit()


func _on_zone_selected(index: int) -> void:
	if _loading:
		return
	_action.zone = _zones[index]
	changed.emit()
