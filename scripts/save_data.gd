class_name SaveData
extends Resource

## What a saved game keeps, written to user://savegame.tres by SaveManager.
##
## Rules that make a save survive a NEW BUILD of the game:
##  * Things are saved by NAME (a structure's item_name), never by index: re-exporting the MeshLibrary reorders indices.
##  * Anything derived is NOT saved and is rebuilt on load (stockpile counts are a live count of the settled props).
##  * Loose props (logs, fruit) are parallel packed arrays, not one dictionary each: smaller and faster.
##  * Bump CURRENT_VERSION when a field changes meaning and migrate in SaveManager._migrate(); new fields just take defaults.

const CURRENT_VERSION := 3
## Saves from this version on carry a checksum (SaveManager._verify_checksum). Version 1 saves were written before it existed.
const CHECKSUM_MIN_VERSION := 2

## A file that does not store its version (every save from before versions changed) reads back as this default, i.e. as version 1.
## Godot leaves a property out of a .tres when it equals the default, so the default must stay 1 and SaveManager sets CURRENT_VERSION explicitly when saving.
@export var save_version := 1
@export var saved_unix_time := 0
@export var build_version := "" # project setting application/config/version, for debugging only
@export var time_of_day := -1.0 # DayNightCycle.time_of_day (0..1); -1 in saves from before it was kept: the fresh start time stays

# --- Buildings on the Structures GridMap: one entry per building ---
@export var structure_names := PackedStringArray() # Structure.item_name
@export var structure_positions := PackedVector3Array()
@export var structure_yaws := PackedFloat32Array()

# --- Zones: which tiles are designated as what (stockpile, gathering...), by zone NAME ---
@export var zones_saved := false # false in saves from before zones existed: the starting zones are kept
@export var zone_cells := PackedVector3Array() # (x, y, z) of each zoned tile
@export var zone_names := PackedStringArray() # ZoneMap item name, parallel to zone_cells

# --- Innovation: discoveries the society knows, pooled insight, and what it is researching ---
@export var innovation_saved := false # false in saves from before innovation existed: the fresh start is kept
@export var known_discoveries := PackedStringArray() # Discovery.id
@export var insight := 0.0
@export var researching_id := ""

# --- Loose resource props (logs, fruit): one entry per prop ---
@export var prop_types := PackedStringArray()
@export var prop_positions := PackedVector3Array()
@export var prop_rotations := PackedVector3Array() # Euler angles
@export var prop_amounts := PackedInt32Array()

# --- Gatherables in the authored world ---
@export var felled_object_names := PackedStringArray() # static tree/bush node names
@export var cleared_stump_names := PackedStringArray() # felled hand-placed trees whose stumps were cleared
@export var fruit_bush_names := PackedStringArray() # bushes with fewer fruits than their full count
@export var fruit_bush_fruits_left := PackedInt32Array() # parallel to fruit_bush_names
@export var hay_grass_names := PackedStringArray() # hay grass patches with stage < 2
@export var hay_grass_stages := PackedInt32Array() # parallel to hay_grass_names
@export var burnt_ruin_kinds := PackedStringArray()
@export var burnt_ruin_positions := PackedVector3Array()
@export var burnt_ruin_rotations := PackedVector3Array() # Euler angles

# --- Integrity check ---
@export var checksum := ""
