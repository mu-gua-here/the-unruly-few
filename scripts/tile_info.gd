class_name TileInfo
extends RefCounted
## Fixed properties of each base tile type (the items of the Base GridMap's MeshLibrary). Looked up by item NAME, never by id.
## All values are 0..1. They don't change at runtime yet; later they will, and they are also meant to decide how easy or hard
## a tile is to modify (e.g. solidity -> how long digging takes). Zone conditions read them through Builder.tile_property_at().
##
## arability: how well crops grow  |  solidity: how firm and hard to alter  |  calmness: how suited to gathering a citizen standing there is

const ARABILITY := "arability"
const SOLIDITY := "solidity"
const CALMNESS := "calmness"

const LABELS := {ARABILITY: "Arability", SOLIDITY: "Solidity", CALMNESS: "Calmness"}

const TYPES := {
	"grass": {ARABILITY: 0.9, SOLIDITY: 0.6, CALMNESS: 0.9},
	"dirt": {ARABILITY: 0.1, SOLIDITY: 0.8, CALMNESS: 0.2},
	"stone": {ARABILITY: 0.0, SOLIDITY: 1.0, CALMNESS: 0.5},
	"sand": {ARABILITY: 0.0, SOLIDITY: 0.0, CALMNESS: 0.7},
}

## Old or alternative item names -> the type they mean ("dirt" was called "construction-tile")
const ALIASES := {"construction-tile": "dirt", "construction_tile": "dirt", "construction": "dirt"}

## What a tile whose name is not recognised gets
const UNKNOWN := {ARABILITY: 0.0, SOLIDITY: 1.0, CALMNESS: 0.5}

static var _warned: Dictionary = {}


## The type ("grass", "dirt", "stone", "sand") a MeshLibrary item name stands for, or "" if it isn't one. Tolerates names like
## "Grass-tile" or "grass_01": exact name (or alias) first, then the first type whose name the item name contains.
static func type_of(item_name: String) -> String:
	var n := item_name.to_lower().strip_edges()
	if TYPES.has(n):
		return n
	if ALIASES.has(n):
		return ALIASES[n]
	for alias in ALIASES:
		if n.contains(alias):
			return ALIASES[alias]
	for type in TYPES:
		if n.contains(type):
			return type
	if n != "" and not _warned.has(n):
		_warned[n] = true
		push_warning("TileInfo: tile '%s' has no properties yet (add it to TileInfo.TYPES); using defaults." % item_name)
	return ""


static func properties_of_type(type: String) -> Dictionary:
	return TYPES.get(type, UNKNOWN)


static func get_property(type: String, property: String) -> float:
	return float(properties_of_type(type).get(property, 0.0))


static func label(property: String) -> String:
	return LABELS.get(property, property.capitalize())
