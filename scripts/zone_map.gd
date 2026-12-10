class_name ZoneMap
extends RefCounted

## Tile-to-zone data map (looked up by INFO["item"] string name, never enum int).

enum Type { NONE, LOG_STOCKPILE, FOOD_STOCKPILE, GATHERING, BUILD_AREA, RESTRICTED, HAY_STOCKPILE }

const DEFAULT_INFO := {
	Type.LOG_STOCKPILE: {"item": "log_stockpile", "label": "Log stockpile", "color": Color(0.92, 0.55, 0.2), "blocks_building": true, "enforced": true},
	Type.FOOD_STOCKPILE: {"item": "food_stockpile", "label": "Food stockpile", "color": Color(0.45, 0.85, 0.35), "blocks_building": true, "enforced": true},
	Type.HAY_STOCKPILE: {"item": "hay_stockpile", "label": "Hay stockpile", "color": Color(0.98, 0.9, 0.55), "blocks_building": true, "enforced": true},
	Type.GATHERING: {"item": "gathering", "label": "Gathering area", "color": Color(0.3, 0.6, 0.95), "blocks_building": false, "enforced": true},
	Type.BUILD_AREA: {"item": "build_area", "label": "Build area", "color": Color(0.95, 0.88, 0.4), "blocks_building": false, "enforced": true},
	Type.RESTRICTED: {"item": "restricted", "label": "Restricted area", "color": Color(0.85, 0.25, 0.25), "blocks_building": false, "enforced": true},
	Type.NONE: {"item": "", "label": "Clear zone", "color": Color(0.85, 0.85, 0.85), "blocks_building": false, "enforced": true},
}

const BRUSHES := [Type.LOG_STOCKPILE, Type.FOOD_STOCKPILE, Type.GATHERING, Type.BUILD_AREA, Type.RESTRICTED, Type.HAY_STOCKPILE, Type.NONE]

## Zones the player defines through policies get ids from here up (the defaults above keep their enum ids)
const FIRST_CUSTOM_TYPE := 100

## The live zone registry: the default zones plus every player-defined one. Always look zones up here, never in DEFAULT_INFO.
static var INFO: Dictionary = DEFAULT_INFO.duplicate(true)
static var _next_custom_type := FIRST_CUSTOM_TYPE

## A zone was defined, removed, renamed or recoloured (not fired for tiles being zoned: that's cell_changed)
signal defs_changed

signal cell_changed(cell: Vector3i, old_type: int, new_type: int)

var _cells: Dictionary = {}
var _columns: Dictionary = {} # Vector2i(x, z) -> Array[Vector3i], for O(1) column lookups without raycasting
var _sorted: Dictionary = {}


func get_type(cell: Vector3i) -> int:
	return _cells.get(cell, Type.NONE)


func get_column_cells(x: int, z: int) -> Array:
	return _columns.get(Vector2i(x, z), [])


func set_type(cell: Vector3i, type: int) -> bool:
	var old := get_type(cell)
	if old == type:
		return false
	var col_key := Vector2i(cell.x, cell.z)
	if type == Type.NONE:
		_cells.erase(cell)
		if _columns.has(col_key):
			var col: Array = _columns[col_key]
			col.erase(cell)
			if col.is_empty():
				_columns.erase(col_key)
	else:
		_cells[cell] = type
		if not _columns.has(col_key):
			_columns[col_key] = [cell]
		else:
			var col: Array = _columns[col_key]
			if not col.has(cell):
				col.append(cell)
	_sorted.erase(old)
	_sorted.erase(type)
	cell_changed.emit(cell, old, type)
	return true


func cells_of(type: int) -> Array[Vector3i]:
	if not _sorted.has(type):
		var list: Array[Vector3i] = []
		for cell in _cells:
			if _cells[cell] == type:
				list.append(cell)
		list.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return a.x < b.x or (a.x == b.x and a.z < b.z))
		_sorted[type] = list
	return _sorted[type]


func has_any(type: int) -> bool:
	return not cells_of(type).is_empty()


func blocks_building(cell: Vector3i) -> bool:
	return is_blocking(get_type(cell))


func clear() -> void:
	for cell in _cells.keys():
		set_type(cell, Type.NONE)


static func is_valid(type: int) -> bool:
	return INFO.has(type)


static func is_blocking(type: int) -> bool:
	return INFO.has(type) and INFO[type]["blocks_building"]


static func label(type: int) -> String:
	return INFO[type]["label"] if INFO.has(type) else "?"


static func color(type: int) -> Color:
	return INFO[type]["color"] if INFO.has(type) else Color.WHITE


static func item_name(type: int) -> String:
	return INFO[type]["item"] if INFO.has(type) else ""


static func type_from_item(item: String) -> int:
	for type in INFO:
		if INFO[type]["item"] == item and item != "":
			return type
	return Type.NONE


# --- Player-defined zones (a zone is a named policy: label + colour + the tiles it covers) ---------------------------

## Every zone type that can hold tiles (defaults and custom, not NONE), in id order
static func zone_types() -> Array:
	var out: Array = []
	for type in INFO:
		if type != Type.NONE:
			out.append(type)
	out.sort()
	return out


static func is_custom(type: int) -> bool:
	return INFO.has(type) and INFO[type].get("custom", false)


func define_zone(zone_label: String, zone_color: Color, _blocks_building: bool = false) -> int:
	var type := _next_custom_type
	_next_custom_type += 1
	INFO[type] = {"item": "zone_%d" % type, "label": zone_label, "color": zone_color, "blocks_building": _blocks_building, "enforced": true, "custom": true}
	defs_changed.emit()
	return type


func rename_zone(type: int, new_label: String) -> void:
	if INFO.has(type) and type != Type.NONE and INFO[type]["label"] != new_label:
		INFO[type]["label"] = new_label
		defs_changed.emit()


func recolor_zone(type: int, new_color: Color) -> void:
	if INFO.has(type) and type != Type.NONE and INFO[type]["color"] != new_color:
		INFO[type]["color"] = new_color
		defs_changed.emit()


## Deletes a player-defined zone and un-zones its tiles. The default zones can't be removed.
func remove_zone(type: int) -> void:
	if not is_custom(type):
		return
	for cell in cells_of(type).duplicate():
		set_type(cell, Type.NONE)
	INFO.erase(type)
	_sorted.erase(type)
	defs_changed.emit()


## The player-defined zones as plain data, for the save file: [{type, label, color, blocks_building}]
static func custom_defs() -> Array:
	var out: Array = []
	for type in zone_types():
		if is_custom(type):
			var d: Dictionary = INFO[type]
			out.append({"type": type, "label": d["label"], "color": d["color"], "blocks_building": d["blocks_building"]})
	return out


## Replaces every player-defined zone with `defs` (as made by custom_defs), keeping their ids. Pass [] to drop them all (new game).
static func load_custom_defs(defs: Array) -> void:
	for type in zone_types():
		if is_custom(type):
			INFO.erase(type)
	_next_custom_type = FIRST_CUSTOM_TYPE
	for d in defs:
		var type := int(d.get("type", 0))
		if type < FIRST_CUSTOM_TYPE:
			continue
		INFO[type] = {"item": "zone_%d" % type, "label": str(d.get("label", "Zone")), "color": d.get("color", Color.WHITE), "blocks_building": bool(d.get("blocks_building", false)), "enforced": true, "custom": true}
		_next_custom_type = maxi(_next_custom_type, type + 1)
