@tool
extends Resource
class_name Discovery

## One thing the society can figure out (farming, storage, a meeting hall...). Pure data: make one .tres per discovery in the
## FileSystem dock and drag it into the Innovation node's `discoveries` array in main.tscn.
## What a discovery UNLOCKS is declared on the thing it unlocks, not here: add this discovery's `id` to
## Structure.required_discoveries (buildings) and, later, to policy variables.

## Unique and never changed after saves exist (saves store ids, never indices).
@export var id := ""
@export var display_name := ""
@export_multiline var description := ""

## Insight the society must pool to finish it. See Innovation for how fast insight comes in.
@export var cost := 40.0

## Ids of discoveries that must be known first.
@export var prerequisites: Array[String] = []

## What pressure drives it ("food" is the only one wired so far). When the society is short of that thing, this discovery
## is researched faster (the need multiplier in Innovation). Empty = no pressure bonus.
@export var need_tag := ""

## Policy editor tier this unlocks when discovered (PolicyCatalog.TIER_SOCIAL = "social": happiness, approval, jobs...).
## Empty = none. Structures are unlocked from the other side: Structure.required_discoveries.
@export var unlocks_policy_tier := ""

func get_display_name() -> String:
	return display_name if display_name != "" else id.capitalize()
