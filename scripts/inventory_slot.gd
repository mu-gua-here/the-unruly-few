class_name InventorySlot
extends Button
## One rounded square of the inventory bar (scenes/ui/inventory_slot.tscn). The bar fills it in; the look lives in the scene.

@export var normal_style: StyleBox
@export var selected_style: StyleBox

@onready var _num: Label = $Num
@onready var _count: Label = $Count
@onready var _icon: TextureRect = $Icon


# An occupied slot: the icon if given (else the name as text) in the middle, count bottom-right (hidden for 1 or less),
# highlighted when selected. `dim` greys it out (a structure that is still locked). `accent` (alpha > 0) tints the slot, e.g. a zone's colour.
func show_item(number: int, item_name: String, count: int, selected: bool, dim: bool = false, inventory_icon: Texture2D = null, accent: Color = Color(0, 0, 0, 0)) -> void:
	_num.text = str(number)
	_icon.texture = inventory_icon
	_icon.visible = inventory_icon != null
	text = "" if inventory_icon != null else item_name
	_count.text = str(count) if count > 1 else ""
	modulate.a = 0.5 if dim else 1.0
	var style: StyleBox = selected_style if selected else normal_style
	if accent.a > 0.0 and style is StyleBoxFlat:
		var tinted := style.duplicate() as StyleBoxFlat
		tinted.bg_color = Color(accent.r * 0.55, accent.g * 0.55, accent.b * 0.55, 0.92)
		style = tinted
	add_theme_stylebox_override("normal", style)


# An unoccupied slot: just the number. Drawn like any other slot and still clickable/selectable.
func show_empty(number: int, selected: bool = false) -> void:
	_num.text = str(number)
	_icon.texture = null
	_icon.visible = false
	text = ""
	_count.text = ""
	modulate.a = 1.0
	add_theme_stylebox_override("normal", selected_style if selected else normal_style)
