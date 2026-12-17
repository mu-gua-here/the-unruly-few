extends Resource
class_name PileStyle

## How one resource type tidies itself onto a pile inside its stockpile tile (used by Builder).
## You only describe the LOOK: the gap between items, the shape and the starting height. How many fit across a tile, how
## many layers/triangles/pyramids fit and when a tile is full is all worked out from the tile size, so a new stockpile
## type needs one entry in Builder.pile_styles (or in BUILTIN below) and nothing else.

enum Shape {
	GRID, ## flat layers of a columns x rows grid, stacked up to max_layers (hay)
	TRIANGLE, ## woodpile: the bottom layer has `rows` rows, every layer above has one row fewer (logs)
	PYRAMID, ## square pyramid: base x base on the bottom, one fewer per side above, nested in the gaps (fruit)
}

@export var shape := Shape.GRID
## Metres between neighbouring items: x = along a row, y = between layers, z = between rows.
@export var spacing := Vector3(0.5, 0.5, 0.5)
## How far above the tile's ground the bottom layer sits.
@export var lift := 0.2
## How an item lies on the pile (a log points the wrong way? change this).
@export var rotation_degrees := Vector3.ZERO
## GRID only: how many layers tall the pile may get.
@export var max_layers := 3
## 0 = as many as fit across the tile. Set it only to force a number (for a PYRAMID this is the base size).
@export var columns := 0
## 0 = as many as fit across the tile. Set it only to force a number (the TRIANGLE's bottom row count).
@export var rows := 0

## Used when Builder.pile_styles has no entry for a type. Add a type here (or in the inspector) to give it a pile.
const BUILTIN := {
	"wood": {"shape": Shape.TRIANGLE, "spacing": Vector3(1.5, 0.6, 0.7), "lift": 0.25, "rotation_degrees": Vector3(0, 90, 0), "rows": 3},
	"food": {"shape": Shape.PYRAMID, "spacing": Vector3(0.34, 0.34 * 0.82, 0.34), "lift": 0.2, "columns": 4},
	"hay": {"shape": Shape.GRID, "spacing": Vector3(0.82, 0.52, 0.82), "lift": 0.25, "rotation_degrees": Vector3(0, 90, 0), "max_layers": 3},
}

static var _builtin_cache: Dictionary = {}

## The built-in style for a resource type, or null if it has none
static func builtin(resource_type: String) -> PileStyle:
	if _builtin_cache.has(resource_type):
		return _builtin_cache[resource_type]
	var style: PileStyle = null
	if BUILTIN.has(resource_type):
		style = PileStyle.new()
		var data: Dictionary = BUILTIN[resource_type]
		for key in data:
			style.set(key, data[key])
	_builtin_cache[resource_type] = style
	return style

## How far (m) a settled item may sit from its slot before it counts as knocked off the pile
func displaced_step() -> float:
	return spacing.z if shape == Shape.PYRAMID else minf(spacing.y, spacing.z)
