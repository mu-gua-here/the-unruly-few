extends HBoxContainer
class_name ZoneClauseRow

## One "[YES/NOT] [Tile type / Arability / ...] [is / is at least] [Grass / 0.5]" condition for choosing zone tiles.
## Mirrors PolicyClauseRow so PolicyGroupRow can nest tile conditions and AND/OR/NOT groups identically.

signal changed
signal removed

const TYPE_FIELD := "type"
const TYPE_OPS := [["==", "is"], ["!=", "is not"]]
const NUMBER_OPS := [[">=", "is at least"], [">", "is above"], ["<=", "is at most"], ["<", "is below"], ["==", "is"], ["!=", "is not"]]

@onready var _not_toggle: Button = %NotToggle
@onready var _field_option: OptionButton = %FieldOption
@onready var _op_option: OptionButton = %OpOption
@onready var _value_spin: SpinBox = %ValueSpin
@onready var _value_choice: OptionButton = %ValueChoice
@onready var _remove_button: Button = %RemoveButton

var _field_ids: Array[String] = []
var _op_ids: Array[String] = []
var _choice_values: Array[String] = []
var _loading := false


func _ready() -> void:
	PolicyCatalog.tint(_field_option, PolicyCatalog.COLOR_FIELD)
	PolicyCatalog.tint(_op_option, PolicyCatalog.COLOR_OP)
	PolicyCatalog.tint(_value_spin, PolicyCatalog.COLOR_VALUE)
	PolicyCatalog.tint(_value_choice, PolicyCatalog.COLOR_VALUE)
	PolicyCatalog.tint(_remove_button, PolicyCatalog.COLOR_NO)

	_not_toggle.toggled.connect(_on_not_toggled)
	_field_option.item_selected.connect(_on_field_selected)
	_op_option.item_selected.connect(func(_i: int) -> void: _emit_changed())
	_value_choice.item_selected.connect(func(_i: int) -> void: _emit_changed())
	_value_spin.value_changed.connect(func(_v: float) -> void: _emit_changed())
	_remove_button.pressed.connect(func() -> void: removed.emit())


func setup(condition: Condition) -> void:
	_loading = true
	var leaf := condition
	var negated := false
	if condition.kind == Condition.Kind.NOT and not condition.children.is_empty():
		leaf = condition.children[0]
		negated = true
	_not_toggle.button_pressed = negated
	PolicyCatalog.style_not_toggle(_not_toggle, negated)

	_populate_fields()
	var index := _field_ids.find(leaf.field)
	if index < 0:
		index = 0
	_field_option.select(index)
	_configure(_field_ids[index], leaf.op, leaf.value)
	_loading = false


func to_condition() -> Condition:
	var field := _field_ids[maxi(_field_option.selected, 0)]
	var op := _op_ids[maxi(_op_option.selected, 0)]
	var value = float(_choice_values[maxi(_value_choice.selected, 0)]) if field == TYPE_FIELD else _value_spin.value
	var leaf := Condition.leaf(field, op, value)
	return Condition.op_not(leaf) if _not_toggle.button_pressed else leaf


func _populate_fields() -> void:
	_field_option.clear()
	_field_ids.clear()
	_field_option.add_item("Tile type")
	_field_ids.append(TYPE_FIELD)
	for prop in TileInfo.LABELS:
		_field_option.add_item(TileInfo.label(prop))
		_field_ids.append(prop)


func _configure(field: String, op: String, value) -> void:
	var is_type := field == TYPE_FIELD
	_op_option.clear()
	_op_ids.clear()
	for pair in (TYPE_OPS if is_type else NUMBER_OPS):
		_op_option.add_item(pair[1])
		_op_ids.append(pair[0])
	_op_option.select(maxi(_op_ids.find(op), 0))

	_value_choice.visible = is_type
	_value_spin.visible = not is_type
	if is_type:
		_value_choice.clear()
		_choice_values.clear()
		for t in TileInfo.TYPES:
			_value_choice.add_item(String(t).capitalize())
			_choice_values.append(String(t))
		_value_choice.select(maxi(_choice_values.find(str(value)), 0))
	else:
		_value_spin.min_value = 0.0
		_value_spin.max_value = 1.0
		_value_spin.step = 0.05
		_value_spin.value = float(value) if (value is int or value is float) else 0.5


func _on_not_toggled(negated: bool) -> void:
	PolicyCatalog.style_not_toggle(_not_toggle, negated)
	_emit_changed()


func _on_field_selected(index: int) -> void:
	var field := _field_ids[index]
	_loading = true
	if field == TYPE_FIELD:
		_configure(field, "==", "grass")
	else:
		_configure(field, ">=", 0.5)
	_loading = false
	_emit_changed()


func _emit_changed() -> void:
	if not _loading:
		changed.emit()
