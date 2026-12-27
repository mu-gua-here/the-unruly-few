extends Node3D
class_name Builder

## Responsible for the construction and demolition of structures.
##
## Everything lives IN THE GRIDMAP: a structure is just a MeshLibrary item set into a cell
## (World.set_cell_item), so placing one costs a single cell write -- nothing is instantiated,
## and collision + navigation come from the MeshLibrary item's shapes / navigation mesh.
## Each Structure resource names the MeshLibrary item it uses (Structure.item_name).
## Tiles you paint into the GridMap by hand are picked up automatically at start: any cell whose
## item matches a Structure (e.g. the tree tiles) becomes a real placed structure that citizens
## can gather, assign jobs to, etc.

@export var structures: Array[Structure] = []

var map: DataMap

signal physics_ready
var world_physics_ready := false

var index: int = 0 # Index of structure being built

@export_category("Citizens")
@export var starting_citizens := 5
## Births: a citizen whose health AND hunger have both stayed above birth_min_stat for birth_interval_days in-game days in a row
## gets a chance of a child. The odds are birth_chance times a random factor (0.5 to 1.5) rolled each time, so some stretches are luckier.
@export var birth_min_stat := 35.0
@export var birth_interval_days := 2.0
@export_range(0.0, 1.0) var birth_chance := 0.6
## A citizen can't have children until they are this many years old (a year is seconds_per_year game seconds). Newborns start at age 0.
@export var birth_min_age := 13

@export var world_scene: WorldScene
var world: GridMap ## Structures
var ground: GridMap ## the Base GridMap under the structures; shows the construction tile while a site is being built
@export var selector: Node3D # The 'cursor'
@export var preview: MeshInstance3D ## shows the selected structure's MeshLibrary mesh on the cursor
@export var view_camera: Camera3D # Used for raycasting mouse
@export var citizen_scene: PackedScene
@export var objects_root: Node3D ## planted trees/props are added under this node (keeps the scene tree tidy)

@export_group("Assets")
## Scene for the little progress bar above construction sites / trees being chopped.
## Assigned in the Inspector -- no preload() in code, so nothing breaks at parse time if it moves.
@export var progress_indicator_scene: PackedScene
## Model of the physics prop spawned for each resource type: drag a .glb / scene in here, e.g.
## "wood" -> models/primitive/log.glb. The first MeshInstance3D found in it is used (with its
## transform), so no need to extract a mesh from the glb first.
## A type with no entry gets a plain placeholder sphere.
@export var resource_prop_meshes: Dictionary[String, PackedScene] = {}
var _prop_visuals := {} # resource_type -> {"mesh": Mesh, "xform": Transform3D}, built once from the scene above

@export_group("Grid")
## GridMap layer (cell Y) that structures are built on: the same layer as the ground tiles.
@export var build_layer := 0
## Height of the plane the mouse falls back to when its ray hits no collision.
@export var pick_plane_y := 0.0
## MeshLibrary item a cell reverts to when a structure is removed (empty = the cell is just cleared,
## right for a Structures map that sits on top of a separate ground map).
@export var ground_item_name := ""
## MeshLibrary item (in the GROUND map's library) shown under a structure while it is being built.
@export var construction_item_name := "dirt"
## Physics layers that count as GROUND for mouse picking (the GridMap's collision layer).
## Characters and resource props are excluded on top of this automatically.
@export_flags_3d_physics var ground_collision_mask := 1
## Layers the mouse ray hits when picking (ground + tree trunks), so clicking a trunk finds that tree.
@export_flags_3d_physics var pick_collision_mask := 2
## Layer of the PickBody in each free-standing object's scene (a tree's whole-shape click volume).
## Only pick_object_at() sees it, so it never affects the build cursor, movement or the camera.
@export_flags_3d_physics var object_pick_layer := 16
@export_group("Zones")
## What the tiles are designated as (stockpiles, gathering areas...) is data on the tiles (ZoneMap). Zone painting by key is gone:
## zones are meant to come from policies. This GridMap ("Zones" in main.tscn) only DRAWS it: its MeshLibrary has one flat item per zone
## (structures/zone-tiles.tres). Line it up with the Structures GridMap by hand in the editor (position, cell size,
## cell scale): the game uses its transform as it is. Tiles painted on it in the editor are the starting zones.
@export var zone_overlay: GridMap

@export_group("HUD nodes")
@export var build_info_label: Label # what's selected while in build mode
@export var build_hint_label: Label # transient warnings (e.g. "not enough wood")
@export var stockpile_sign: StockpileSign # wooden board at the disc's edge that says "STOCKPILE" and shows the count
@export var popup_scene: PackedScene # the floating "+1 Wood" (pickup_popup.tscn), shown where a log is collected
@export var cursor_sprite: Sprite3D # tile outline on the build cursor (Selector/Sprite): green = can build here, red = can't
@export var demolish_ring_scene: PackedScene # the circular timer over a building being taken apart (demolish_ring_3d.tscn)
@export_group("Stockpile stacking")
## How each resource type tidies onto a pile inside its stockpile tile, keyed by resource type ("wood", "food", "hay"). A type with a
## style piles up; one without just lies where it falls. Leave an entry out to use the built-in style (see PileStyle.BUILTIN) - make a
## PileStyle resource only to change the look. Everything else (items per row, layers, when a tile is full) is worked out from the tile size.
@export var pile_styles: Dictionary[String, PileStyle] = {}
@export_group("Food")
## Fruit piles up on tiles zoned FOOD_STOCKPILE, logs on tiles zoned LOG_STOCKPILE (see ZoneMap). Those tiles can't be built on.
@export var food_stockpile_sign: StockpileSign # green "FOOD STORE" board at the food area's edge (food_stockpile_sign.tscn); bounces when fruit is stored
@export var hay_stockpile_sign: StockpileSign # straw-coloured "HAY" board at the hay area's edge (hay_stockpile_sign.tscn); bounces when hay is stored
## Heavy resource types that are pushed or carried a few at a time (logs).
@export var stacked_resource_types: Array[String] = ["wood"]
## Ready-made prop scene per resource type (RigidBody3D with resource_prop.gd), e.g. "food" -> scenes/fruit_prop.tscn.
## Mass, damping, physics material, collision layers, mesh and collider are all set in that scene, not here.
## A type with no entry falls back to resource_prop_meshes (logs) / a placeholder sphere.
@export var resource_prop_scenes: Dictionary[String, PackedScene] = {}
## Hunger one unit of food ("food" in the stockpile) restores when eaten.
@export var food_hunger := 5.0
## How long a citizen's year lasts, in game seconds (a game day is 1200 s, so the default 60 s is 20 years a day). Citizens age one
## year at a time; from 55 they may die of old age at each birthday (Citizen._old_age_death_chance).
@export var seconds_per_year := 60.0
## Citizens and the player go and eat from the stockpile once their hunger drops below this...
@export var hungry_below := 50.0
## ...and keep eating until their hunger reaches this.
@export var eat_until := 85.0
## How far (flat metres) beyond the edge of the stockpile block someone may stand and still eat.
@export var eat_reach := 2.0
@export_group("Regrowth")
## In-game days a felled tree's stump takes to grow a new tree (0 = trees never come back). Bush fruit regrows on the bush itself,
## see Gatherable.fruit_regrow_days.
@export var tree_regrow_days := 15.0
@export_group("Rest")
## Time of day (0..1; 0 = midnight, 0.25 = 6 AM, 0.5 = noon, 0.75 = 6 PM) when citizens go to a shelter to sleep...
@export_range(0.0, 1.0) var night_starts := 0.8
## ...and when they get up again
@export_range(0.0, 1.0) var night_ends := 0.25
## How close (flat metres, from the shelter's centre) someone must be to count as resting in it
@export var shelter_reach := 3.5
@export_group("")

var citizens = []

# --- Spatial lookups for the crowd ---------------------------------------------------------------------------------------
# Citizens used to find their neighbours / corpses / stumps / loose props by looping over the whole world (O(n^2) with n citizens).
# This keeps one shared snapshot, rebuilt at most every SPATIAL_REFRESH_MS, so a lookup only touches the few cells around the asker.
# Positions are up to a fraction of a second old, which is fine for mood, foraging and stump checks (callers still read live state).
const SPATIAL_CELL := 10.0 # metres per grid cell (matches Citizen.NEIGHBOUR_RADIUS)
const SPATIAL_REFRESH_MS := 200
var _spatial_ms := -100000
var _citizen_grid: Dictionary = {} # Vector2i -> Array of citizens
var _stump_grid: Dictionary = {} # Vector2i -> Array of depleted_object nodes
var _corpse_snapshot: Array = []
var _prop_snapshot: Array = []

func _spatial_key(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / SPATIAL_CELL), floori(pos.z / SPATIAL_CELL))

func _refresh_spatial() -> void:
	var now := Time.get_ticks_msec()
	if now - _spatial_ms < SPATIAL_REFRESH_MS:
		return
	_spatial_ms = now
	_citizen_grid.clear()
	for c in citizens:
		if not is_instance_valid(c):
			continue
		var key := _spatial_key(c.global_position)
		var bucket = _citizen_grid.get(key)
		if bucket == null:
			bucket = []
			_citizen_grid[key] = bucket
		bucket.append(c)
	_stump_grid.clear()
	for s in get_tree().get_nodes_in_group("depleted_object"):
		if not is_instance_valid(s) or not (s is Node3D):
			continue
		var skey := _spatial_key((s as Node3D).global_position)
		var sbucket = _stump_grid.get(skey)
		if sbucket == null:
			sbucket = []
			_stump_grid[skey] = sbucket
		sbucket.append(s)
	_corpse_snapshot = get_tree().get_nodes_in_group("corpse")
	_prop_snapshot = get_tree().get_nodes_in_group("resource_prop")

func _grid_query(grid: Dictionary, pos: Vector3, radius: float) -> Array:
	var out: Array = []
	var r := ceili(radius / SPATIAL_CELL)
	var centre := _spatial_key(pos)
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var bucket = grid.get(Vector2i(centre.x + dx, centre.y + dz))
			if bucket != null:
				out.append_array(bucket)
	return out

## Citizens in the cells around pos (a superset of those within radius: callers still do their own exact distance test).
## May include freed or dead ones from the last snapshot: check is_instance_valid and state.
func citizens_near(pos: Vector3, radius: float) -> Array:
	_refresh_spatial()
	return _grid_query(_citizen_grid, pos, radius)

## Stumps (depleted_object) in the cells around pos
func stumps_near(pos: Vector3, radius: float) -> Array:
	_refresh_spatial()
	return _grid_query(_stump_grid, pos, radius)

## All corpses as of the last snapshot (there are few; may include freed nodes)
func corpse_snapshot() -> Array:
	_refresh_spatial()
	return _corpse_snapshot

## All loose resource props as of the last snapshot (callers loop it as before; may include freed nodes)
func prop_snapshot() -> Array:
	_refresh_spatial()
	return _prop_snapshot

# id (String) -> {"cell": Vector3i, "structure_index": int, "position": Vector3, "rotation_y": float,
#                 "previous_item": int, "previous_orientation": int}
var placed_structures: Dictionary = {}
var _cell_ids: Dictionary = {} # Vector3i -> id, for every placed structure

var buildings: Dictionary = {} # id (String) -> BuildingInstance, for placed HOUSE/SHOP/WORKPLACE structures
var _structure_obstacles: Dictionary = {} # id (String) -> NavigationObstacle3D, runtime avoidance for placed structures
const HUT_OBSTACLE_MARGIN := 0.15 # a structure's avoidance wall sits this far outside its mesh, so a citizen's body never grazes it

var construction_sites: Dictionary = {} # id (String) -> ConstructionSite, for structures still being built
var _site_cells: Dictionary = {} # Vector3i -> site id
var zones := ZoneMap.new() # what every tile is designated as (stockpile, gathering...), see zone_map.gd
var zone_outlines: ZoneOutlines # draws every zone as a coloured outline with a black edge (replaces the painted Zones tiles)
var _cell_piles: Dictionary = {} # zone tile (Vector3i) -> Array of the props holding a slot on its pile, index = slot (null = a gap)
var _zone_floor: Dictionary = {} # zone tile (Vector3i) -> ground height under it, cached once the ground collision answers
var construction_visuals: Dictionary = {} # id (String) -> {"bar": ProgressIndicator3D, "cell": Vector3i, "prev_item": int, "prev_orientation": int}

# MeshLibrary item ids, resolved once from the names (see _resolve_mesh_items)
var _item_ids: Array[int] = [] # structure index -> item id
var _hotbar_count := 0 # how many structures the hotbar lists (Gatherable objects register extra ones after these)
var _object_ids: Dictionary = {} # Node3D -> id, for free-standing registered objects (trees)
var _depleted_ids: Array[int] = [] # structure index -> item the cell turns into when it's chopped
var _ground_item: int = GridMap.INVALID_CELL_ITEM
var _construction_item: int = GridMap.INVALID_CELL_ITEM

const SFX_PLACE := "sounds/placement-a.ogg, sounds/placement-b.ogg, sounds/placement-c.ogg, sounds/placement-d.ogg"
const SFX_REMOVE := "sounds/removal-a.ogg, sounds/removal-b.ogg, sounds/removal-c.ogg, sounds/removal-d.ogg"

# Convex collision shape per resource type, built once from its mesh and shared by every prop
var _prop_shapes: Dictionary = {}

# Mass for a placeholder resource prop's RigidBody3D
const RESOURCE_PROP_MASS := 0.25
const SMALL_PROP_LAYER := 32 # physics layer 6: fruit only (the player and citizens don't collide with it)
const RESOURCE_SPAWN_HEIGHT := 3.0 # props drop from this far above a cell's floor

const GHOST_BAR_HEIGHT := 3.0 # local Y offset above a construction cell's floor
const GATHER_BAR_HEIGHT := 3.0 # local Y offset above a gathered tile's floor
const PROGRESS_BAR_VISIBLE_DISTANCE := 16.0

var gather_visuals: Dictionary = {} # id (String) -> ProgressIndicator3D, for trees actively being chopped
var gather_progress: Dictionary = {} # id (String) -> 0.0-1.0 persisted chop progress
var _gather_touched: Dictionary = {} # id -> msec of last work, before low-damage progress starts to recover
var _gather_reward_progress: Dictionary = {} # id -> highest chop progress that has already spawned resources
var _gather_decay_elapsed := 0.0
const FIRE_SCENE := preload("res://scenes/structure_fire.tscn")
const BURNT_HUT_SCENE := preload("res://scenes/burnt_hut.tscn")
const BURNT_HAY_SHELTER_SCENE := preload("res://scenes/burnt_hay_shelter.tscn")
var _scene_preview_meshes: Dictionary = {}
const BURNT_TREE_SCENE := preload("res://models/primitive/burnt_tree.tscn")
const BURNT_BUSH_SCENE := preload("res://models/primitive/burnt_bush.tscn")
const FIRE_DAMAGE_PER_SEC := 0.01
var burning_targets: Dictionary = {} # id (String) -> Node3D (StructureFire)
var demolish_progress: Dictionary = {} # id (String) -> 0.0-1.0 how far a structure/site has been taken apart
var demolish_visuals: Dictionary = {} # id (String) -> DemolishRing3D
var _count_timer := 0.0 # how long until the live stockpile counts are recomputed
var _progress_visibility_timer := 0.0
var _rolled_yields := {} # tree id -> {"primary": int, "secondary": int}: what this particular tree drops (rolled once, server/offline only)

# Regrowth (see _regrow_tick)
const REGROW_CHECK_INTERVAL := 1.0 # real seconds between regrowth checks (it only has to be roughly on time)
const REGROW_CLEARANCE := 1.5 # a stump waits while the player or a citizen stands this close (they'd end up inside the new trunk)
const GATHER_RECOVERY_DELAY_MS := 600
const GATHER_RECOVERY_RATE := 0.1 # progress per second; only damage below 50% recovers
const RECOVERY_UPDATE_INTERVAL := 0.1
var _regrow_timer := 0.0
var _last_regrow_day := -1.0
var _stumps: Array[Dictionary] = [] # server / offline: one per stump waiting to regrow {name, scene_path, xform, planted, due_day}
var _stump_nodes: Dictionary = {} # tree node name -> its stump, on every peer (so the "regrow" event can find and remove it)

var plane: Plane # Used for raycasting mouse

# Modes: normal movement mode <-> BUILD mode (B: the cursor is out). Command+B switches to DELETE mode (click-and-hold a
# building to take it apart, nothing is placed). B returns from delete mode to building, then leaves build mode.
var build_mode: bool = false  # true = interact mode (cursor out: building, or deleting when delete_mode is on)
var delete_mode: bool = false # only while build_mode: clicking a building takes it apart (see Player._try_start_work)

const DELETE_MODE_HINT := "DEMOLISH MODE - click and hold a building to take it apart\n[X] or [B] back to building"
const NO_ID := ""
const BUILD_RANGE_CELLS := 5 # how many grid cells from the player a structure may be placed
const MAX_PLANTED_OBJECTS := 5000 # hard cap on free-standing planted objects (trees) to prevent unbounded growth
const MAX_PLACED_STRUCTURES := 6000 # hard cap on grid structures + construction sites (trees not counted); clients enforce the same cap on replicated builds
const MAX_BUILD_COORD := 10000.0
const PICK_RADIUS := 5.0 # how far (flat) a mouse pick may land from a structure/site and still select it
const PICK_RAY_LENGTH := 500.0 # must reach well past the camera's furthest zoom, or clicks on anything far from the camera miss
const GROUND_RAY_TOP := 200.0 # ground-height probes fall from here...
const GROUND_RAY_BOTTOM := -200.0 # ...to here

# UI -- the nodes themselves live in main.tscn (BuilderHUD); this script only fills in their text
var hotbar_page: int = 0  # which page of 10 structure slots the player is on
var _last_info_text := ""
var build_hint_timer: float = 0.0
const BUILD_HINT_DURATION := 3.0 # seconds a build hint stays visible

var _citizen_counter := 0
var _prop_counter := 0
var _planted_counter := 0

func _find_world_scene() -> WorldScene:
	var parent := get_parent()
	if parent != null:
		for child in parent.get_children():
			if child is WorldScene:
				return child as WorldScene
	var root := get_tree().current_scene
	if root != null:
		return _find_world_scene_recursive(root)
	return null

func _find_world_scene_recursive(node: Node) -> WorldScene:
	if node is WorldScene:
		return node as WorldScene
	for child in node.get_children():
		var found := _find_world_scene_recursive(child)
		if found != null:
			return found
	return null

func _ready():
	if world_scene == null:
		world_scene = _find_world_scene()
	if world_scene == null:
		push_error("Builder: assign a WorldScene or add a WorldScene node to the scene.")
		return

	world = world_scene.get_structures()
	ground = world_scene.get_base()
	if world == null:
		push_error("Builder: WorldScene must contain GridMaps named Structures and Terrain.")
		return
	if ground == null:
		push_error("Builder: WorldScene must contain GridMaps named Structures and Terrain.")
		return
	
	if stockpile_sign == null:
		stockpile_sign = world_scene.get_stockpile_sign()
	if food_stockpile_sign == null:
		food_stockpile_sign = world_scene.get_food_stockpile_sign()
	if hay_stockpile_sign == null:
		hay_stockpile_sign = world_scene.get_hay_stockpile_sign()

	add_to_group("builder")
	Globals.register_builder(self)

	map = DataMap.new()
	plane = Plane(Vector3.UP, pick_plane_y)
	_setup_zones() # needs `world` (cell size) and `ground`, so it runs after they are assigned
	
	_resolve_mesh_items()
	_fit_cursor()
	_hotbar_count = structures.size()
	_register_authored_cells()
	update_structure()

	# Start in movement mode (no build cursor)
	selector.visible = false

	# Deferred: spawning citizens is a one-time setup cost that would otherwise land in the same
	# frame as every other node's _ready(). Awaiting a frame spreads it onto frame 2.
	await get_tree().process_frame
	await get_tree().physics_frame # the ground probes in spawn_citizens need the GridMap collision registered
	var nav_map := get_world_3d().navigation_map
	var nav_waits := 0
	# The navmesh checks need the walkable regions: the map's first sync can be empty, and a query on it answers ZERO
	while nav_waits < 180 and (NavigationServer3D.map_get_iteration_id(nav_map) == 0 \
			or (not NavigationServer3D.map_get_regions(nav_map).is_empty() \
			and NavigationServer3D.map_get_closest_point(nav_map, Vector3.ONE * 1000.0) == Vector3.ZERO)):
		await get_tree().physics_frame
		nav_waits += 1
	_place_player_at_arrival() # the player starts around the SpawnLocation marker; the citizens spawn around them
	if Globals.hosting_world and citizens.is_empty(): # online, only the server simulates citizens (clients get puppets, see citizen.gd)
		spawn_citizens(starting_citizens)

	# Free-standing choppable objects (trees) that were ready before the Builder registered themselves now
	for node in get_tree().get_nodes_in_group("gatherable"):
		if node is Gatherable and node.structure != null:
			register_gatherable(node, node.structure)

	world_physics_ready = true
	physics_ready.emit()

	# (Pile heights are ground probes: they run lazily and are cached, see _zone_floor_y)

func _exit_tree() -> void:
	Globals.clear_builder(self)

# --- GridMap cells ---------------------------------------------------------

## Distance on the ground plane (ignores height), used for every click check so a hit on a
## tree's canopy still counts as "at" its trunk.
static func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

# The build-layer cell under a world position
func world_to_cell(pos: Vector3) -> Vector3i:
	var cell := world.local_to_map(world.to_local(pos))
	cell.y = build_layer
	return cell

# Zone cells follow the terrain height instead of being flattened to the build layer.
func world_to_zone_cell(pos: Vector3) -> Vector3i:
	var grid := zone_overlay if zone_overlay != null else world
	var cell_position := pos
	var ground_y := _ground_height_or_nan(pos)
	if not is_nan(ground_y):
		cell_position.y = ground_y
	return grid.local_to_map(grid.to_local(cell_position))

# World position of a cell's origin (cell centre in X/Z, its floor in Y when cell_center_y is off)
func cell_to_world(cell: Vector3i) -> Vector3:
	return world.to_global(world.map_to_local(cell))

# GridMap orientation index for a yaw. Only the four 90-degree turns exist, so snap to those.
func _orientation_for(rotation_y: float) -> int:
	var steps := posmod(roundi(rotation_y / (PI * 0.5)), 4)
	var b := Basis(Vector3.UP, steps * PI * 0.5)
	for i in 3:
		b[i] = Vector3(roundf(b[i].x), roundf(b[i].y), roundf(b[i].z))
	return world.get_orthogonal_index_from_basis(b)

func _yaw_for(orientation: int) -> float:
	var b := world.get_basis_with_orthogonal_index(orientation)
	return atan2(-b.x.z, b.x.x)

# Looks up every structure's MeshLibrary item by name, once. Missing names are reported with the
# names that DO exist, so a typo / stale library is obvious instead of silently placing nothing.
func _resolve_mesh_items() -> void:
	_item_ids.clear()
	_footprint_cache.clear()
	_depleted_ids.clear()
	if world == null or world.mesh_library == null:
		push_error("Builder: `world` (the GridMap) is not set -- nothing can be built.")
		return
	else: if world.mesh_library == null:
		push_error("Builder: the MeshLibrary of `world` is not set -- nothing can be built.")
		return
	_ground_item = _find_item(ground_item_name)
	_construction_item = _find_item(construction_item_name, ground.mesh_library if ground != null else null)
	for structure in structures:
		_item_ids.append(GridMap.INVALID_CELL_ITEM if structure.scene != null else _find_item(structure.item_name))
		_depleted_ids.append(_find_item(structure.depleted_item_name) if structure.depleted_item_name != "" else _ground_item)

func _find_item(item_name: String, lib: MeshLibrary = null) -> int:
	if item_name == "":
		return GridMap.INVALID_CELL_ITEM
	if lib == null:
		lib = world.mesh_library
	if lib == null:
		return GridMap.INVALID_CELL_ITEM
	var item := lib.find_item_by_name(item_name)
	if item == GridMap.INVALID_CELL_ITEM:
		var names: Array[String] = []
		for id in lib.get_item_list():
			names.append("'%s'" % lib.get_item_name(id))
		push_warning("Builder: the MeshLibrary has no item named '%s'. Its items are: %s" % [item_name, ", ".join(names)])
	return item

# Cells you painted into the GridMap by hand whose item matches a Structure (e.g. tree tiles)
# become real placed structures, so they can be gathered / assigned / demolished like built ones.
# If several structures share one item (e.g. two lodges on the hut tile) the first one wins.
func _register_authored_cells() -> void:
	# Competitive starts from nothing; co-op and peaceful keep the hand-placed settlement
	var competitive := Globals.game_mode == "competitive"
	if competitive: # no starting gathering area; the bonfire (which follows it) stays hidden until a player zones one
		for cell in zones.cells_of(ZoneMap.Type.GATHERING):
			zones.set_type(cell, ZoneMap.Type.NONE)
	var claimed: Dictionary = {}
	for i in structures.size():
		var item := _item_ids[i] if i < _item_ids.size() else GridMap.INVALID_CELL_ITEM
		if item == GridMap.INVALID_CELL_ITEM or claimed.has(item):
			continue
		claimed[item] = true
		for cell in world.get_used_cells_by_item(item):
			if competitive and structures[i].type == Structure.Type.HOUSE:
				world.set_cell_item(cell, GridMap.INVALID_CELL_ITEM) # no starting huts
			elif not _cell_ids.has(cell):
				_register_structure(i, cell, _yaw_for(world.get_cell_item_orientation(cell)))

# --- Mouse picking / ground ------------------------------------------------

# Bodies a pick/ground ray should look straight through: characters and loose resource props.
func _pick_excludes() -> Array[RID]:
	var rids: Array[RID] = []
	for group in ["player", "citizen", "resource_prop"]:
		for n in get_tree().get_nodes_in_group(group):
			if n is CollisionObject3D:
				rids.append(n.get_rid())
	return rids

## Where the mouse points in the world, or null. A physics ray against the GridMap's collision;
## falls back to the horizontal plane at pick_plane_y when nothing is hit.
func pick_world_position(screen_pos: Vector2) -> Variant:
	if view_camera == null:
		return null
	var from := view_camera.project_ray_origin(screen_pos)
	var dir := view_camera.project_ray_normal(screen_pos)
	var query := PhysicsRayQueryParameters3D.create(
		from, from + dir * PICK_RAY_LENGTH, pick_collision_mask | ground_collision_mask)
	query.exclude = _pick_excludes()
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		return hit.position
	return plane.intersects_ray(from, dir)

# The build cursor never leaves BUILD_RANGE_CELLS of the player: a pick further out (the mouse over the horizon, a far
# hill, the ocean) is pulled back along the line to the player, onto the ground at the edge of the range.
func _clamp_to_build_range(point: Vector3) -> Vector3:
	if Globals.player == null or world == null:
		return point
	var reach := BUILD_RANGE_CELLS * world.cell_size.x
	var player_pos: Vector3 = Globals.player.global_position
	var offset := Vector3(point.x - player_pos.x, 0.0, point.z - player_pos.z)
	if offset.length() <= reach:
		return point
	offset = offset.normalized() * reach
	var clamped := Vector3(player_pos.x + offset.x, point.y, player_pos.z + offset.z)
	var ground_y := _ground_height_or_nan(clamped)
	if not is_nan(ground_y):
		clamped.y = ground_y
	return clamped

## The registered free-standing object (tree) under the mouse, or NO_ID. One physics ray against the
## ground AND every object's PickBody: the nearest hit wins, so a hill or a nearer tree correctly
## hides whatever is behind it (no screen buffer needed, the physics ray is the depth test).
## Any collider under a registered object counts, so the trunk or the PickBody both resolve to it.
func pick_object_at(screen_pos: Vector2) -> String:
	if view_camera == null:
		return NO_ID
	var from := view_camera.project_ray_origin(screen_pos)
	var dir := view_camera.project_ray_normal(screen_pos)
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * PICK_RAY_LENGTH, pick_collision_mask | object_pick_layer | ground_collision_mask)
	query.exclude = _pick_excludes()
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return NO_ID
	var node := hit.collider as Node
	while node != null:
		if _object_ids.has(node):
			return _object_ids[node]
		node = node.get_parent()
	return NO_ID

## The registered free-standing object (tree / bush) under a screen position that a citizen can be sent to gather, or null.
## Same ray as pick_object_at, so what is outlined is exactly what a click would assign.
func pick_gatherable_node_at(screen_pos: Vector2) -> Node3D:
	if view_camera == null:
		return null
	var from := view_camera.project_ray_origin(screen_pos)
	var dir := view_camera.project_ray_normal(screen_pos)
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * PICK_RAY_LENGTH, pick_collision_mask | object_pick_layer | ground_collision_mask)
	query.exclude = _pick_excludes()
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var node := hit.collider as Node
	while node != null:
		if _object_ids.has(node):
			var gather_index: int = get_structure_index(_object_ids[node])
			if gather_index >= 0 and gather_index < structures.size() and structures[gather_index].gatherable:
				return node as Node3D
			return null
		node = node.get_parent()
	return null

## The stump (or other leftover, see _leave_depleted_model) under a screen position, or null: what a citizen can be sent to clear.
## Hits any collision layer, then looks up the hit body's parents for the "depleted_object" group.
func pick_stump_node_at(screen_pos: Vector2) -> Node3D:
	if view_camera == null:
		return null
	var from := view_camera.project_ray_origin(screen_pos)
	var dir := view_camera.project_ray_normal(screen_pos)
	# Any layer EXCEPT the trees' tall PickBodies (object_pick_layer): those wrap whole trees, so the trees around a stump would
	# otherwise catch the ray first. The stump is picked by touching its own collider (or the ground right beside it).
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * PICK_RAY_LENGTH, 0xFFFFFFFF & ~object_pick_layer)
	query.exclude = _pick_excludes()
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	var node := hit.collider as Node
	while node != null:
		if node.is_in_group("depleted_object"):
			return node as Node3D
		node = node.get_parent()
	# A stump with no collider of its own: the one just where the ray landed (a click right beside it)
	var found: Node3D = null
	var best := 1.2
	for candidate in get_tree().get_nodes_in_group("depleted_object"):
		var stump := candidate as Node3D
		if stump != null and not stump.is_queued_for_deletion() and stump.global_position.distance_to(hit.position) < best:
			best = stump.global_position.distance_to(hit.position)
			found = stump
	return found

## Removes a stump for good: it never grows back into a tree, and its spot is free to build on. Server / offline only.
func stump_tree_name(stump: Node3D) -> String:
	for tree_name in _stump_nodes:
		if _stump_nodes[tree_name] == stump:
			return tree_name
	return ""

func clear_stump(stump: Node3D) -> void:
	if not is_instance_valid(stump) or Globals.online_client:
		return
	var cleared_name := ""
	var stump_path := String(stump.get_path()) if stump.is_inside_tree() else ""
	clear_stump_progress(stump)
	for tree_name in _stump_nodes.keys():
		if _stump_nodes[tree_name] == stump:
			cleared_name = tree_name
			_stump_nodes.erase(tree_name)
			for i in range(_stumps.size() - 1, -1, -1):
				if _stumps[i]["name"] == tree_name:
					_stumps.remove_at(i)
			if felled_objects.has(tree_name) and not cleared_stumps.has(tree_name):
				cleared_stumps.append(tree_name)
	stump.queue_free()
	_net("stump_clear", [cleared_name, stump_path])

func apply_stump_clear(tree_name: String, stump_path: String) -> void:
	var stump: Node3D = _stump_nodes.get(tree_name) as Node3D if tree_name != "" else null
	if stump == null and stump_path != "":
		stump = get_node_or_null(NodePath(stump_path)) as Node3D
	if tree_name != "":
		_stump_nodes.erase(tree_name)
		_erase_stump_timer(tree_name)
	if stump != null and is_instance_valid(stump):
		clear_stump_progress(stump)
		stump.queue_free()

func _erase_stump_timer(tree_name: String) -> void:
	for i in range(_stumps.size() - 1, -1, -1):
		if _stumps[i]["name"] == tree_name:
			_stumps.remove_at(i)

## Replicated from the host so a client promoted to host keeps pending tree regrowth timers.
func apply_stump_timer(tree_name: String, scene_path: String, xform: Transform3D, planted: bool, due_day: float) -> void:
	if tree_name == "" or scene_path == "" or not is_finite(due_day):
		return
	_erase_stump_timer(tree_name)
	if _stumps.size() < MAX_PLANTED_OBJECTS:
		_stumps.append({
			"name": tree_name,
			"scene_path": scene_path,
			"xform": xform,
			"planted": planted,
			"due_day": due_day,
		})

## Clears a felled tree's stump by tree node name (used when restoring cleared stumps from a save).
func clear_stump_by_name(tree_name: String) -> void:
	var stump := _stump_nodes.get(tree_name) as Node3D
	if stump != null and is_instance_valid(stump):
		clear_stump(stump)

## Ground surface height at (x, z) from a downward physics ray, or NAN if there is no ground
## collision there.
func _ground_height_or_nan(pos: Vector3) -> float:
	var query := PhysicsRayQueryParameters3D.create(
		Vector3(pos.x, GROUND_RAY_TOP, pos.z), Vector3(pos.x, GROUND_RAY_BOTTOM, pos.z), ground_collision_mask)
	query.exclude = _pick_excludes()
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit.position.y if not hit.is_empty() else NAN

## Everyone arrives at the SpawnLocation marker (Marker3D in main.tscn, falling back to the boats): the player is set down at a random
## spot on land within ARRIVAL_RADIUS of it, so arrivals spread out instead of stacking up, then roams off to find a place to settle.
## The huts stay where they are. Respawns use a fresh random spot too (new_arrival_spot), so nobody can camp one fixed point.
const ARRIVAL_RADIUS := 5.0 # metres around the marker that arrivals are scattered over (widens a little if there is little land)
const ARRIVAL_TRIES := 60
const ARRIVAL_MIN_GAP := 4.0 # metres an arrival keeps from players already in the world
const ARRIVAL_WATERLINE_MARGIN := 1.0 # ground lower than (marker height - this) is seabed, not shore: put the marker at the waterline
const ARRIVAL_PROTECTION := 8.0 # seconds a player cannot be hurt after arriving or respawning (see player.gd)

const ARRIVAL_BOAT_DISTANCE := 35.0 # metres offshore the boat starts, at most
const ARRIVAL_BOAT_MIN_RUN := 12.0 # less open water than this off a landing spot and the player is simply set down on the shore
const ARRIVAL_BOAT_SPACING := 10.0 # metres between arrival boats
const ARRIVAL_BOAT_LINGER := 120.0 # seconds an empty boat stays on the beach before it is removed
const ARRIVAL_RIDE_PROTECTION := 40.0 # spawn protection covers the whole ride; it restarts at ARRIVAL_PROTECTION when the boat lands

## Boat each arriving player rides in on (models/primitive/boat.tscn; scripts/boat.gd carries the drift). Without it the player is
## set down on the shore directly.
@export var arrival_boat_scene: PackedScene
var _local_arrival_boat: Boat = null

const START_POSITION := Vector3(0.0, 7.0, -2.5) # where co-op and peaceful players start
const START_TORCH_POSITION := Vector3(0.0, 7.0, -3.0) # where the starting torch (and one per joining player) spawns

## The player arrives in a fresh boat that starts offshore and drifts in to the landing spot (a random shore spot around the
## SpawnLocation marker, see arrival_position). Falls back to being set down on the shore when there is no boat scene or no open water.
func _place_player_at_arrival() -> void:
	if Globals.game_mode != "competitive":
		# Co-op and peaceful: straight to the start (the gathering area), no boat. Only competitive arrives from the sea.
		if Globals.player != null:
			Globals.player.global_position = START_POSITION
			Globals.player.set("spawn_point", START_POSITION)
			Globals.player.velocity = Vector3.ZERO
			Globals.player.reset_physics_interpolation()
		return
	var player := Globals.player
	if player == null or DisplayServer.get_name() == "headless":
		return
	var origin := _arrival_origin()
	if not origin.is_finite():
		return # no marker and no boats in the scene: the player stays where the scene put them
	var landing := Vector3.INF
	var start := Vector3.INF
	var seaward := Vector3.ZERO
	for attempt in 8:
		var spot := arrival_position(origin)
		if not spot.is_finite():
			continue
		if landing == Vector3.INF:
			landing = spot # (the shore spot to fall back on)
		if arrival_boat_scene == null:
			break
		var run := _open_water_run(spot, origin.y)
		if run.y < ARRIVAL_BOAT_MIN_RUN:
			continue
		var run_dir: Vector3 = run.dir
		var candidate := Vector3(spot.x, origin.y + 0.6, spot.z) + run_dir * minf(run.y, ARRIVAL_BOAT_DISTANCE)
		if _near_arrival_boat(candidate):
			continue
		landing = spot
		start = candidate
		seaward = run_dir
		break
	if not landing.is_finite():
		push_warning("Builder: no land found within reach of the SpawnLocation marker; the player stays where the scene put them")
		return
	player.velocity = Vector3.ZERO
	player.set("spawn_point", landing) # respawns, and the citizens, use the shore spot
	if not start.is_finite():
		player.global_position = landing
		player.set("invuln_timer", ARRIVAL_PROTECTION)
		player.reset_physics_interpolation()
		return
	var boat := arrival_boat_scene.instantiate() as Boat
	get_parent().add_child(boat)
	boat.add_to_group("arrival_boat")
	_local_arrival_boat = boat
	var toward_shore := -seaward # the bow points along +Z
	boat.global_transform = Transform3D(Basis(Vector3.UP, atan2(toward_shore.x, toward_shore.z)), start)
	boat.drift_target = landing
	boat.arrived.connect(_on_arrival_boat_arrived.bind(boat))
	player.global_position = boat.to_global(Vector3(0.0, 1.5, 0.5)) # standing in the boat
	player.set("invuln_timer", ARRIVAL_RIDE_PROTECTION)
	player.reset_physics_interpolation()

func _on_arrival_boat_arrived(boat: Boat) -> void:
	if Globals.player != null:
		Globals.player.set("invuln_timer", ARRIVAL_PROTECTION) # the protection window starts again from landing
	if is_instance_valid(boat):
		get_tree().create_timer(ARRIVAL_BOAT_LINGER).timeout.connect(func() -> void:
			if _local_arrival_boat == boat:
				_local_arrival_boat = null
				if Globals.world_sync != null:
					Globals.world_sync.notify_local_boat_despawned()
			if is_instance_valid(boat):
				boat.queue_free())

func _near_arrival_boat(pos: Vector3) -> bool:
	for other in get_tree().get_nodes_in_group("arrival_boat"):
		if other is Node3D and flat_distance((other as Node3D).global_position, pos) < ARRIVAL_BOAT_SPACING:
			return true
	return false

## The direction from a shore spot that runs furthest over open water (no ground above the waterline), and how far that run goes,
## capped at ARRIVAL_BOAT_DISTANCE. Returns {dir: unit XZ vector, y: metres}.
func _open_water_run(shore: Vector3, water_y: float) -> Dictionary:
	var best := {"dir": Vector3.ZERO, "y": 0.0}
	var best_score := -1.0
	for i in 24:
		var angle := (float(i) + randf()) / 24.0 * TAU
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var run := ARRIVAL_BOAT_DISTANCE
		var d := 2.0
		while d <= ARRIVAL_BOAT_DISTANCE:
			var p := shore + dir * d
			var ground_y := _terrain_height_or_nan(p)
			if not is_nan(ground_y) and ground_y >= water_y - ARRIVAL_WATERLINE_MARGIN:
				run = d - 2.0 # land again: the water stops here
				break
			d += 2.0
		if run > best_score:
			best_score = run
			best = {"dir": dir, "y": run}
	return best

## A fresh random arrival spot around the SpawnLocation marker (or the boats), or INF when there is no origin or no land
func new_arrival_spot() -> Vector3:
	if Globals.game_mode != "competitive":
		return Vector3.INF # co-op and peaceful respawn at the player's own spawn point
	var origin := _arrival_origin()
	return arrival_position(origin) if origin.is_finite() else Vector3.INF

## The SpawnLocation marker's position; the average of the boats (nodes Boat1, Boat2, ...) when there is none; INF when neither exists
func _arrival_origin() -> Vector3:
	var marker := get_parent().get_node_or_null("SpawnLocation") as Node3D
	if marker != null:
		return marker.global_position
	var total := Vector3.ZERO
	var count := 0
	for child in get_parent().get_children():
		if child is Node3D and String(child.name).begins_with("Boat"):
			total += (child as Node3D).global_position
			count += 1
	return total / count if count > 0 else Vector3.INF

## A random standing spot around `origin`: land (not seabed), on the navmesh, off the huts, clear of other players. INF if none.
func arrival_position(origin: Vector3) -> Vector3:
	for i in ARRIVAL_TRIES:
		var radius := ARRIVAL_RADIUS * sqrt(randf()) * (1.0 + float(i) / 20.0)
		var angle := randf() * TAU
		var pos := origin + Vector3(cos(angle), 0.0, sin(angle)) * radius
		if is_blocked_by_huts(pos):
			continue
		var ground_y := _terrain_height_or_nan(pos)
		if is_nan(ground_y) or ground_y < origin.y - ARRIVAL_WATERLINE_MARGIN:
			continue # open sea, or seabed below the waterline
		if not _spawn_on_navmesh(Vector3(pos.x, ground_y, pos.z)):
			continue
		var spot := Vector3(pos.x, ground_y + 1.1, pos.z)
		if not _too_close_to_other_players(spot):
			return spot
	return Vector3.INF

func _too_close_to_other_players(spot: Vector3) -> bool:
	if Globals.network == null or Globals.network.net_players == null:
		return false
	for child in Globals.network.net_players.get_children():
		var avatar := child as NetPlayer
		if avatar != null and not avatar._is_mine() and avatar.net_position != Vector3.ZERO \
				and flat_distance(avatar.global_position, spot) < ARRIVAL_MIN_GAP:
			return true
	return false

## Terrain height only: like _ground_height_or_nan, but passes through anything that is not a GridMap (bush and tree colliders sit on
## the same physics layer), so nothing is ever stood on top of a bush. NAN when there is no terrain there.
func _terrain_height_or_nan(pos: Vector3) -> float:
	var from := Vector3(pos.x, GROUND_RAY_TOP, pos.z)
	var to := Vector3(pos.x, GROUND_RAY_BOTTOM, pos.z)
	var excludes := _pick_excludes()
	for i in 8:
		var query := PhysicsRayQueryParameters3D.create(from, to, ground_collision_mask)
		query.exclude = excludes
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			return NAN
		if hit.collider is GridMap:
			return hit.position.y
		excludes.append(hit.rid) # a prop: look through it
	return NAN

## True when a point on the ground is on the navmesh (within 0.6 m), so a citizen placed there can walk off. Always true while
## no navmesh exists yet (nothing to check against).
func _spawn_on_navmesh(ground_pos: Vector3) -> bool:
	var nav_map := get_world_3d().navigation_map
	if NavigationServer3D.map_get_regions(nav_map).is_empty():
		return true
	var closest := NavigationServer3D.map_get_closest_point(nav_map, ground_pos)
	return Vector2(closest.x - ground_pos.x, closest.z - ground_pos.z).length() < 0.6

## Height of the terrain under a world position, or NAN when there is none (used to stand camps and huts on the ground)
func ground_height_at(pos: Vector3) -> float:
	return _ground_height_or_nan(pos)

## Like ground_height_at, but terrain only: props and signs on the ground layer are looked through. NAN when there is none.
func terrain_height_at(pos: Vector3) -> float:
	return _terrain_height_or_nan(pos)

# The base tile type ("grass", "dirt", "stone", "sand", see TileInfo) under a world position; "" where there is no ground tile.
# Looks at the Base GridMap cell holding the position, then the one below it (a position resting on a tile's surface).
func tile_type_at(pos: Vector3) -> String:
	if ground == null or ground.mesh_library == null:
		return ""
	var cell := ground.local_to_map(ground.to_local(pos))
	for c in [cell, cell + Vector3i.DOWN]:
		var item := ground.get_cell_item(c)
		if item != GridMap.INVALID_CELL_ITEM:
			return TileInfo.type_of(ground.mesh_library.get_item_name(item))
	return ""

# One of the fixed tile properties (TileInfo.ARABILITY / SOLIDITY / CALMNESS, 0..1) of the tile under a world position
func tile_property_at(pos: Vector3, property: String) -> float:
	return TileInfo.get_property(tile_type_at(pos), property)

# --- Zones: what each tile is designated as ---------------------------------------------------------------------
# Stockpiles, gathering areas and so on are DATA on the tiles (ZoneMap). Until policies define zones, only the tiles placed on the
# Zones GridMap in main.tscn exist. That GridMap only draws it. Nothing is snapped to a block or sized by hand: a zone is its tiles.

func _setup_zones() -> void:
	# The Zones GridMap's position, cell size and cell scale are set by hand in the editor, so it looks in the game exactly
	# as it does there. Tiles placed on it in the editor are the starting zones: they are read into the zone data as they are.
	zones.cell_changed.connect(_on_zone_cell_changed)
	zones.defs_changed.connect(_on_zone_defs_changed)
	if zone_overlay != null and zone_overlay.mesh_library != null:
		var lib := zone_overlay.mesh_library
		for cell in zone_overlay.get_used_cells():
			var item_id := zone_overlay.get_cell_item(cell)
			if not lib.get_item_list().has(item_id):
				push_warning("Zones GridMap cell %s uses MeshLibrary item %d, which no longer exists: clear that cell in the editor" % [cell, item_id])
				continue
			var item_name := lib.get_item_name(item_id)
			var type := ZoneMap.type_from_item(item_name)
			if type != ZoneMap.Type.NONE:
				zones.set_type(cell, type)
		# The tiles themselves are no longer drawn: each zone is shown as an outline along its bounds instead
		zone_overlay.visible = false
	zone_outlines = ZoneOutlines.new()
	zone_outlines.name = "ZoneOutlines"
	add_child(zone_outlines)
	zone_outlines.setup(self, zones, zone_overlay if zone_overlay != null else world)

# The zone's outline turns into marching dashes while the player is editing that zone (false = solid again)
func set_zone_editing(type: int, on: bool) -> void:
	if zone_outlines != null:
		zone_outlines.set_editing(type, on)

# A tile that stops being a stockpile lets its pile go (loose physics props again)
func _on_zone_cell_changed(cell: Vector3i, old_type: int, _new_type: int) -> void:
	if old_type == ZoneMap.Type.LOG_STOCKPILE or old_type == ZoneMap.Type.FOOD_STOCKPILE or old_type == ZoneMap.Type.HAY_STOCKPILE:
		_release_cell_pile(cell)

func _release_cell_pile(cell: Vector3i) -> void:
	var pile: Array = _cell_piles.get(cell, [])
	_cell_piles.erase(cell)
	for prop in pile:
		if prop != null and is_instance_valid(prop):
			prop.unpile()

# Ground height under a zone tile (piles sit on it): a downward probe, cached once the ground collision answers
func _zone_floor_y(cell: Vector3i) -> float:
	if _zone_floor.has(cell):
		return _zone_floor[cell]
	var grid := zone_overlay if zone_overlay != null else world
	var centre := grid.to_global(grid.map_to_local(cell))
	var ground_y := _ground_height_or_nan(centre)
	if is_nan(ground_y):
		return centre.y
	_zone_floor[cell] = ground_y + 0.05
	return ground_y + 0.05

# The zone on the block under a world position.
func zone_at(pos: Vector3) -> int:
	if world == null:
		return ZoneMap.Type.NONE
	var grid := zone_overlay if zone_overlay != null else world
	var flat_cell := grid.local_to_map(grid.to_local(pos))
	var col: Array = zones.get_column_cells(flat_cell.x, flat_cell.z)
	if col.is_empty():
		return ZoneMap.Type.NONE
	if col.size() == 1:
		return zones.get_type(col[0])
	return zones.get_type(world_to_zone_cell(pos))

# The zone a resource type is stored in
func zone_for_resource(resource_type: String) -> int:
	match resource_type:
		"food":
			return ZoneMap.Type.FOOD_STOCKPILE
		"hay":
			return ZoneMap.Type.HAY_STOCKPILE
		"torch", "bucket":
			return ZoneMap.Type.NONE # tools are not stored goods
	return ZoneMap.Type.LOG_STOCKPILE

# The board that stands at the stockpile a resource type is stored in (null if the scene has none)
func sign_for_resource(resource_type: String) -> StockpileSign:
	match resource_type:
		"food":
			return food_stockpile_sign
		"hay":
			return hay_stockpile_sign
	return stockpile_sign

# Centre of the tile of `zone` nearest to `from` (flat distance); `from` itself while nothing is zoned that way yet
func nearest_zone_point(zone: int, from: Vector3) -> Vector3:
	var best := from
	var best_distance := INF
	for cell in zones.cells_of(zone):
		var grid := zone_overlay if zone_overlay != null else world
		var point := grid.to_global(grid.map_to_local(cell))
		var d := flat_distance(point, from)
		if d < best_distance:
			best_distance = d
			best = point
	return best

# Flat distance from a position to the edge of the nearest tile of `zone` (0 = on it, INF = no such zone)
func flat_distance_to_zone(zone: int, pos: Vector3) -> float:
	if world == null:
		return INF
	var grid := zone_overlay if zone_overlay != null else world
	var half := Vector2(grid.cell_size.x, grid.cell_size.z) * 0.5
	var best := INF
	for cell in zones.cells_of(zone):
		var centre := grid.to_global(grid.map_to_local(cell))
		var off := Vector2(maxf(absf(pos.x - centre.x) - half.x, 0.0), maxf(absf(pos.z - centre.z) - half.y, 0.0))
		best = minf(best, off.length())
	return best

# Why this tile can't take this zone ("" = it can)
func _zone_block_reason(cell: Vector3i, zone: int) -> String:
	if zone == ZoneMap.Type.NONE:
		return ""
	if not _is_land_cell(cell):
		return "Zones can only go on land."
	if _object_in_cell(cell, true):
		return "A tree, stump, or bush is in the way."
	if ZoneMap.is_blocking(zone) and (_cell_ids.has(cell) or _site_cells.has(cell)):
		return "Something is built there."
	return ""

# Server / offline: designates these tiles (clients ask through WorldSync.req_zones). Checks every tile again.
func perform_paint_zones(cells: Array, zone: int) -> void:
	if not ZoneMap.is_valid(zone):
		return
	var applied: Array = []
	for cell in cells:
		if not cell is Vector3i:
			continue
		var c: Vector3i = cell
		if _zone_block_reason(c, zone) != "":
			continue
		if zones.set_type(c, zone):
			applied.append(c)
	if not applied.is_empty():
		_net("zones", [applied, zone])

# A zone was defined, renamed, recoloured or deleted: the server sends every client the full list of custom zone definitions
# (they live in a static registry that only this process has), and it lands in the late-joiner log ahead of the tiles that use them
func _on_zone_defs_changed() -> void:
	_net("zone_defs", [ZoneMap.custom_defs()])

# Client side of "zone_defs": replaces the custom zone definitions with the server's. Tiles of a zone that no longer exists are cleared.
func apply_zone_defs(defs: Array) -> void:
	var clean: Array = []
	var keep := {}
	for d in defs:
		if not d is Dictionary:
			continue
		var type := int(d.get("type", 0))
		if type < ZoneMap.FIRST_CUSTOM_TYPE or keep.has(type):
			continue
		keep[type] = true
		var zone_color = d.get("color", Color.WHITE)
		clean.append({
			"type": type,
			"label": str(d.get("label", "Zone")).left(48),
			"color": zone_color if zone_color is Color else Color.WHITE,
			"blocks_building": bool(d.get("blocks_building", false)),
		})
	for type in ZoneMap.zone_types():
		if ZoneMap.is_custom(type) and not keep.has(type):
			for cell in zones.cells_of(type).duplicate():
				zones.set_type(cell, ZoneMap.Type.NONE)
	ZoneMap.load_custom_defs(clean)
	zones.defs_changed.emit() # redraws the outlines and the zone lists

# Client side of "zones" (the server already checked them)
func apply_zones(cells: Array, zone: int) -> void:
	if not ZoneMap.is_valid(zone):
		return # a zone this client has no definition for (deleted since): its tiles would be invisible orphans
	for cell in cells:
		if cell is Vector3i:
			zones.set_type(cell, zone)

# For the save file (see SaveManager): tiles by zone NAME, never by enum number
func restore_zones(cells: PackedVector3Array, names: PackedStringArray) -> void:
	zones.clear()
	_net("zone_defs", [ZoneMap.custom_defs()]) # definitions first: clients drop tiles whose zone is unknown
	for i in mini(cells.size(), names.size()):
		var type := ZoneMap.type_from_item(names[i])
		if type != ZoneMap.Type.NONE:
			zones.set_type(Vector3i(roundi(cells[i].x), roundi(cells[i].y), roundi(cells[i].z)), type)
	for type in ZoneMap.BRUSHES:
		if type != ZoneMap.Type.NONE and zones.has_any(type):
			var plain: Array = []
			plain.append_array(zones.cells_of(type))
			_net("zones", [plain, type]) # tells connected clients what the loaded world looks like

# --- Zone tiles: chosen by condition or picked by hand (both start from the Zones tab of the policy editor) ----------------

var zone_edit_type: int = ZoneMap.Type.NONE # the zone whose tiles are being picked by hand right now; NONE = not picking
var _last_zone_edit_type: int = ZoneMap.Type.NONE
var zone_edit_erase := false # the brush takes tiles away from that zone instead of adding them
var _zone_last_cell: Variant = null # the tile the brush last touched this stroke (null = no stroke going)
var _zone_edit_prev_build_mode := false
var _zone_edit_snapshot: Dictionary = {} # Vector3i -> old zone type before this edit session (for Cancel)

# Hand picking: click or drag tiles in the world to add them to the zone. The inventory bar offers Add / Erase, and
# Confirm / Cancel buttons sit at the bottom (B, N, Z, and Enter confirm, Esc cancels).
func begin_zone_edit(type: int) -> void:
	if type == ZoneMap.Type.NONE or not ZoneMap.is_valid(type):
		return
	if zone_edit_type == ZoneMap.Type.NONE:
		_zone_edit_prev_build_mode = build_mode
	zone_edit_type = type
	_last_zone_edit_type = type
	zone_edit_erase = false
	_zone_last_cell = null
	_zone_edit_snapshot.clear()
	_set_delete_mode(false)
	build_mode = true
	if preview != null:
		preview.visible = false # no building ghost while picking tiles
	if selector != null:
		selector.visible = true
	set_zone_editing(type, true)

# Picks another zone to paint while editing (the inventory bar's zone slots). The session's tile changes stay in one snapshot,
# so Cancel still undoes everything.
func switch_zone_edit(type: int) -> void:
	if zone_edit_type == ZoneMap.Type.NONE or type == zone_edit_type or type == ZoneMap.Type.NONE or not ZoneMap.is_valid(type):
		return
	set_zone_editing(zone_edit_type, false)
	zone_edit_type = type
	_last_zone_edit_type = type
	_zone_last_cell = null
	set_zone_editing(type, true)

func end_zone_edit() -> void:
	if zone_edit_type == ZoneMap.Type.NONE:
		return
	set_zone_editing(zone_edit_type, false)
	zone_edit_type = ZoneMap.Type.NONE
	_zone_last_cell = null
	_zone_edit_snapshot.clear()
	build_mode = _zone_edit_prev_build_mode
	if selector != null:
		selector.visible = build_mode and not delete_mode
	if preview != null:
		preview.visible = true # begin_zone_edit hid the building ghost; bring it back

func cancel_zone_edit() -> void:
	if zone_edit_type == ZoneMap.Type.NONE:
		return
	var by_type: Dictionary = {}
	for cell in _zone_edit_snapshot:
		var old_type: int = _zone_edit_snapshot[cell]
		if not by_type.has(old_type):
			by_type[old_type] = []
		by_type[old_type].append(cell)
	for old_type in by_type:
		var cells: Array = by_type[old_type]
		if Globals.online_client:
			Globals.world_sync.req_zones(cells, old_type)
		else:
			perform_paint_zones(cells, old_type)
	end_zone_edit()

# The cursor follows the tile under the mouse; while the build button is held it adds (or erases) that tile and every tile the
# mouse crossed since the last frame
func _zone_paint_step(delta: float) -> void:
	var picked = pick_world_position(Globals.aim_position())
	if picked == null:
		return
	var cell := world_to_zone_cell(picked)
	var grid := zone_overlay if zone_overlay != null else world
	selector.global_position = selector.global_position.lerp(grid.to_global(grid.map_to_local(cell)), minf(delta * 40.0, 1.0))
	var brush := ZoneMap.Type.NONE if zone_edit_erase else zone_edit_type
	var reason := _zone_block_reason(cell, brush)
	_update_zone_cursor(reason == "")
	if not Input.is_action_pressed("build"):
		_zone_last_cell = null
		return
	if _zone_last_cell != null and _zone_last_cell == cell:
		return # still on the tile that was just touched
	var stroke: Array = [cell]
	if _zone_last_cell != null:
		stroke = _cells_between(_zone_last_cell, cell)
	else:
		Audio.play(SFX_PLACE, -28)
		if reason != "":
			_flash_build_hint(reason)
	_zone_last_cell = cell
	var fresh: Array = []
	for c in stroke:
		var here: int = zones.get_type(c)
		if zone_edit_erase:
			if here == zone_edit_type:
				fresh.append(c) # only this zone's own tiles can be erased
		elif here != zone_edit_type:
			fresh.append(c)
	if fresh.is_empty():
		return
	if Globals.online_client and Globals.player != null:
		# The server only accepts tiles near the player (WorldSync._req_zones): don't send what it would drop
		var player_pos: Vector3 = Globals.player.global_position
		fresh = fresh.filter(func(c: Vector3i) -> bool:
			return flat_distance(player_pos, grid.to_global(grid.map_to_local(c))) <= WorldSync.ZONE_PAINT_REACH)
		if fresh.is_empty():
			_flash_build_hint("Too far away to paint there.")
			return
	for c in fresh:
		if not _zone_edit_snapshot.has(c):
			_zone_edit_snapshot[c] = zones.get_type(c)
	if Globals.online_client:
		Globals.world_sync.req_zones(fresh, brush)
	else:
		perform_paint_zones(fresh, brush)

# The tiles on the straight line from a (exclusive) to b (inclusive), so a fast drag leaves no gaps
func _cells_between(a: Vector3i, b: Vector3i) -> Array:
	var out: Array = []
	var steps := maxi(absi(b.x - a.x), absi(b.z - a.z))
	for i in range(1, steps + 1):
		var t := float(i) / steps
		out.append(Vector3i(roundi(lerpf(a.x, b.x, t)), roundi(lerpf(a.y, b.y, t)), roundi(lerpf(a.z, b.z, t))))
	if out.is_empty():
		out.append(b)
	return out

# Tile outline tinted with the zone's colour (red where the brush can't work, and for the eraser)
func _update_zone_cursor(can_paint: bool) -> void:
	if cursor_sprite == null:
		return
	cursor_sprite.visible = true
	var tint := ZoneMap.color(zone_edit_type)
	if zone_edit_erase or not can_paint:
		cursor_sprite.modulate = Color(1.0, 0.4, 0.35, 0.9)
	else:
		cursor_sprite.modulate = Color(tint.r, tint.g, tint.b, 0.95)

# Zone tiles by condition: land tiles whose BASE tile type passes `matches` (Callable(tile_type: String) -> bool) go to
# the zone. By default only empty (unzoned) tiles are added; when `override_existing` is true, this zone's previous tiles
# are cleared first and matching tiles overwrite any existing zone. Checked once when called. Returns how many tiles the zone covers.
func apply_zone_by_tiles(zone: int, matches: Callable, override_existing: bool = false) -> int:
	if zone == ZoneMap.Type.NONE or not ZoneMap.is_valid(zone):
		return 0
	var cells := _zone_cells_matching(matches)
	if override_existing:
		perform_paint_zones(zones.cells_of(zone).duplicate(), ZoneMap.Type.NONE)
	else:
		cells = cells.filter(func(c: Vector3i) -> bool: return zones.get_type(c) == ZoneMap.Type.NONE)
	perform_paint_zones(cells, zone)
	return zones.cells_of(zone).size()

func _zone_cells_matching(matches: Callable) -> Array:
	var out: Array = []
	if ground == null or ground.mesh_library == null:
		return out
	var lib := ground.mesh_library
	var item_types := {} # MeshLibrary item id -> tile type ("grass"...), looked up once
	for item_id in lib.get_item_list():
		item_types[item_id] = TileInfo.type_of(lib.get_item_name(item_id))
	# Only the top tile of each column counts: lower ones are underground, not the surface a zone is laid on
	var top := {} # Vector2i -> highest ground cell y
	var used := ground.get_used_cells()
	for gcell in used:
		var column := Vector2i(gcell.x, gcell.z)
		if not top.has(column) or gcell.y > top[column]:
			top[column] = gcell.y
	var seen := {}
	for gcell in used:
		if gcell.y != top[Vector2i(gcell.x, gcell.z)]:
			continue
		var tile_type: String = item_types.get(ground.get_cell_item(gcell), "")
		if tile_type == "" or not bool(matches.call(tile_type)):
			continue
		var zcell := world_to_zone_cell(ground.to_global(ground.map_to_local(gcell)))
		if not seen.has(zcell):
			seen[zcell] = true
			out.append(zcell)
	return out

func _process(delta):
	if map == null:
		return

	var input_blocked := Globals.is_gameplay_input_blocked()
	if not input_blocked and build_mode and not delete_mode:
		# Controls (placing only: outside build mode R and the number keys belong to the player / inventory bar)
		action_rotate() # Rotates selection 90 degrees
		if zone_edit_type == ZoneMap.Type.NONE:
			action_structure_toggle() # Toggles between structures (the number keys pick the Add / Erase / Done slots while zone tiles are picked)

	# Only show selector and process building in building mode (interact mode, not deleting). The cursor snaps to the cell
	# the mouse is over.
	if not input_blocked and zone_edit_type != ZoneMap.Type.NONE and world != null:
		_zone_paint_step(delta)
	elif not input_blocked and build_mode and not delete_mode and world != null:
		var picked = pick_world_position(Globals.aim_position())
		if picked != null:
			var world_position: Vector3 = _clamp_to_build_range(picked)
			var cell := world_to_cell(world_position)
			_update_cursor(cell)
			# Free-standing objects (trees) aren't grid-bound: the cursor follows the mouse exactly
			var target := world_position if (not structures.is_empty() and structures[index].scene != null and structures[index].gatherable) else cell_to_world(cell)
			selector.global_position = selector.global_position.lerp(target, min(delta * 40, 1.0))
			action_build(cell, world_position)

	_process_construction(delta)
	_process_fires(delta)
	_decay_gather_progress(delta)
	_update_progress_bar_visibility(delta)
	_refresh_live_counts(delta)
	_regrow_tick(delta)
	_update_hud()

	if delete_mode and build_hint_label != null:
		_flash_build_hint(DELETE_MODE_HINT) # stays up for as long as delete mode lasts
	if build_hint_timer > 0.0:
		build_hint_timer -= delta
		if build_hint_timer <= 0.0:
			if build_hint_label != null:
				build_hint_label.visible = false

# --- Placing / removing structures (GridMap cells) ---------------------------

# Records a structure that already occupies `cell` in the GridMap and returns its new id.
func _register_structure(structure_index: int, cell: Vector3i, rotation_y: float, previous_item: int = GridMap.INVALID_CELL_ITEM, previous_orientation: int = 0) -> String:
	var structure := structures[structure_index]
	# Id from the cell: the server and every client build the same id for the same structure (multiplayer)
	var id := "s_%d_%d_%d" % [cell.x, cell.y, cell.z]

	placed_structures[id] = {
		"cell": cell,
		"structure_index": structure_index,
		"position": cell_to_world(cell),
		"rotation_y": rotation_y,
		"previous_item": previous_item,
		"previous_orientation": previous_orientation,
	}
	_cell_ids[cell] = id

	var is_housing := structure.type == Structure.Type.HOUSE or structure.type == Structure.Type.SHOP
	var is_workplace := structure.type == Structure.Type.WORKPLACE
	if is_housing or is_workplace:
		var instance := BuildingInstance.new()
		instance.id = id
		instance.structure_index = structure_index
		buildings[id] = instance

	if not structure.gatherable and not _structure_obstacles.has(id):
		var obstacle := NavigationObstacle3D.new()
		obstacle.height = 12.0 # tall, and based well below the cell (see the position below): avoidance only counts an obstacle that overlaps the agent's height band
		obstacle.use_3d_avoidance = false
		obstacle.avoidance_layers = 2
		obstacle.avoidance_enabled = true
		var footprint := structure_footprint(structure_index, rotation_y) # (read from the structure's own mesh: a new shape needs no code here)
		if not footprint.is_empty():
			# A radius obstacle is only a soft, dynamic nudge on agents' velocities, while the navmesh was baked without the structure, so
			# paths still ran straight through it. A static footprint polygon is a hard wall for avoidance: citizens slide along it.
			# Winding matters: Godot pushes agents IN for clockwise vertices (seen from above) and OUT for counter-clockwise ones. Counter-clockwise
			# (x right, z down on screen, which is the negative-area direction in x/z maths) keeps them outside.
			var wall := _offset_outline(footprint, HUT_OBSTACLE_MARGIN)
			var vertices := PackedVector3Array()
			for k in range(wall.size() - 1, -1, -1): # (reversed: footprints run the other way round)
				vertices.append(Vector3(wall[k].x, 0.0, wall[k].y))
			obstacle.vertices = vertices
		add_child(obstacle)
		obstacle.global_position = cell_to_world(cell) - Vector3.UP * world.cell_size.y # (the cell's centre is only ~1 m below a citizen's head: too thin an overlap to count)
		_structure_obstacles[id] = obstacle

	return id

# Sets the structure's MeshLibrary item into `cell` and registers it. NO_ID if its item is missing.
func _place_structure(structure_index: int, cell: Vector3i, rotation_y: float, previous_item: int = GridMap.INVALID_CELL_ITEM, previous_orientation: int = 0) -> String:
	if structure_index < 0 or structure_index >= structures.size() or structure_index >= _item_ids.size():
		return NO_ID
	var structure := structures[structure_index]
	if structure.scene != null and not structure.gatherable:
		if previous_item == GridMap.INVALID_CELL_ITEM:
			previous_item = world.get_cell_item(cell)
			previous_orientation = world.get_cell_item_orientation(cell)
		var node := structure.scene.instantiate() as Node3D
		if node == null:
			return NO_ID
		var target_parent: Node = objects_root if objects_root != null else self
		target_parent.add_child(node)
		node.global_position = cell_to_world(cell)
		node.rotation.y = rotation_y
		var id := _register_structure(structure_index, cell, rotation_y, previous_item, previous_orientation)
		placed_structures[id]["scene_instance"] = node
		return id
	var item := _item_ids[structure_index]
	if item == GridMap.INVALID_CELL_ITEM:
		return NO_ID
	if previous_item == GridMap.INVALID_CELL_ITEM:
		previous_item = world.get_cell_item(cell)
		previous_orientation = world.get_cell_item_orientation(cell)
	world.set_cell_item(cell, item, _orientation_for(rotation_y))
	return _register_structure(structure_index, cell, rotation_y, previous_item, previous_orientation)

# --- Free-standing objects (trees): registered, not grid-bound ---------------

## Called by Gatherable nodes (and the start-up scan). Gives the object an id like any placed
## structure, so gathering, chop progress and log spawning work on it unchanged. Its Structure
## is appended to `structures` (after the hotbar entries) so existing lookups by index keep working.
func register_gatherable(node: Node3D, structure: Structure) -> String:
	if _object_ids.has(node):
		return _object_ids[node]
	var structure_index := structures.find(structure)
	if structure_index < 0:
		structures.append(structure)
		_item_ids.append(GridMap.INVALID_CELL_ITEM)
		_depleted_ids.append(GridMap.INVALID_CELL_ITEM)
		structure_index = structures.size() - 1

	# Id from the node's path, the same on the server and every client (multiplayer)
	var id := "o_" + str(node.get_path())
	placed_structures[id] = {
		"node": node,
		"structure_index": structure_index,
		"position": node.global_position,
		"rotation_y": node.global_rotation.y,
	}
	_object_ids[node] = id
	node.tree_exiting.connect(_on_object_exiting.bind(id, node))
	return id

# An object left the tree (chopped, or freed by something else): forget it
func _on_object_exiting(id: String, node: Node3D) -> void:
	_stop_fire(id)
	_object_ids.erase(node)
	if placed_structures.has(id):
		clear_chop_progress(id)
		placed_structures.erase(id)

# Plants a free-standing object (tree) at a world position, under objects_root
func _plant_object(structure: Structure, pos: Vector3, node_name: String = "", yaw: float = -1.0) -> Node3D:
	var node := structure.scene.instantiate() as Node3D
	if node == null:
		return null
	node.set_meta("planted", true) # planted in-game, not hand-placed in the scene: saved by its scene + position (SaveManager)
	if node_name != "":
		node.name = node_name # online: the same name on every copy, so the object gets the same id everywhere
		if node_name.begins_with("Planted_"): # as in _create_prop: a client turned host carries on from here
			_planted_counter = maxi(_planted_counter, int(node_name.get_slice("_", 1)))
	(objects_root if objects_root != null else self).add_child(node)
	node.global_position = pos
	node.rotation.y = yaw if yaw >= 0.0 else randf() * TAU
	# The node registered itself in _ready(), before it had been moved: refresh its recorded position
	if _object_ids.has(node):
		placed_structures[_object_ids[node]]["position"] = node.global_position
	return node

const STUMP_PUSH_RADIUS := 1.1 # a citizen closer than this (flat) to a new stump's centre is moved out to this distance: the stump's collider would otherwise appear around/under them

## Moves any citizen standing inside a new solid thing's footprint out to `radius` (flat), away from its centre. Server / offline only.
func _push_citizens_off(center: Vector3, radius: float) -> void:
	if Globals.online_client:
		return
	for candidate in get_tree().get_nodes_in_group("citizen"):
		var citizen := candidate as Node3D
		if citizen == null:
			continue
		var offset := Vector3(citizen.global_position.x - center.x, 0.0, citizen.global_position.z - center.z)
		if offset.length() >= radius:
			continue
		if offset.length() < 0.05:
			offset = Vector3(1.0, 0.0, 0.0)
		var pos := center + offset.normalized() * radius
		citizen.global_position = Vector3(pos.x, citizen.global_position.y, pos.z)

# What an object leaves behind when it is used up (Gatherable.depleted_scene: a tree's stump), in the same spot.
# A felled tree's stump grows a new tree after tree_regrow_days; a trampled bush stays trampled.
func _leave_depleted_model(node: Node3D) -> void:
	var gatherable := node as Gatherable
	if gatherable == null or gatherable.depleted_scene == null or not node.is_inside_tree():
		return
	var leftover := gatherable.depleted_scene.instantiate() as Node3D
	if leftover == null:
		return
	leftover.add_to_group("depleted_object")
	var parent := node.get_parent()
	parent.add_child(leftover)
	leftover.global_transform = node.global_transform
	_push_citizens_off(leftover.global_position, STUMP_PUSH_RADIUS)
	if not gatherable.regrows_after_depletion() or tree_regrow_days <= 0.0 or node.scene_file_path == "":
		return
	var tree_name := String(node.name)
	_stump_nodes[tree_name] = leftover
	if not Globals.online_client: # the server decides when it grows back (clients mirror the timer in case of host change)
		var due_day := Globals.game_days() + tree_regrow_days
		_erase_stump_timer(tree_name)
		_stumps.append({
			"name": tree_name,
			"scene_path": node.scene_file_path,
			"xform": node.global_transform,
			"planted": node.has_meta("planted"),
			"due_day": due_day,
		})
		_net("stump_timer", [tree_name, node.scene_file_path, node.global_transform, node.has_meta("planted"), due_day])

# --- Regrowth ---------------------------------------------------------------

# Runs once a second on the server / offline. Time is counted in in-game days (Globals.game_days), not seconds.
#  * a stump whose time is up grows a new tree of the kind that was felled (the same scene, spot, size and name)
#  * every standing gatherable gets the days that passed (Gatherable.regrow: a bush grows its fruit back one by one)
func _regrow_tick(delta: float) -> void:
	if Globals.online_client or Globals.day_night == null:
		return
	_regrow_timer -= delta
	if _regrow_timer > 0.0:
		return
	_regrow_timer = REGROW_CHECK_INTERVAL
	var now := Globals.game_days()
	var days_passed := 0.0 if _last_regrow_day < 0.0 else maxf(now - _last_regrow_day, 0.0)
	_last_regrow_day = now

	for i in range(_stumps.size() - 1, -1, -1):
		var entry: Dictionary = _stumps[i]
		if now < entry["due_day"]:
			continue
		var xform: Transform3D = entry["xform"]
		if not _stump_is_clear(xform.origin):
			continue # someone is standing on it: try again next check
		_stumps.remove_at(i)
		_regrow_tree(entry["name"], entry["scene_path"], xform, entry["planted"])
		_net("regrow", [entry["name"], entry["scene_path"], xform, entry["planted"]])

	if days_passed > 0.0:
		for node in get_tree().get_nodes_in_group("gatherable"):
			var gatherable := node as Gatherable
			if gatherable != null:
				var before_fruits: int = gatherable.fruits_left() if gatherable is FruitBush else -1
				var before_hay_stage: int = gatherable.get_stage() if gatherable is HayGrass else -1
				gatherable.regrow(days_passed)
				if gatherable is FruitBush and gatherable.fruits_left() != before_fruits:
					_net("bush_fruits", [String(gatherable.get_path()), gatherable.fruits_left()])
				elif gatherable is HayGrass and gatherable.get_stage() != before_hay_stage:
					_net("hay_stage", [String(gatherable.get_path()), gatherable.get_stage()])

# Nobody (player, online player, citizen) close enough to end up inside a trunk that appears here
func _stump_is_clear(pos: Vector3) -> bool:
	if Globals.player != null and flat_distance(Globals.player.global_position, pos) < REGROW_CLEARANCE:
		return false
	if Globals.network != null and Globals.network.net_players != null:
		for avatar in Globals.network.net_players.get_children():
			if avatar is NetPlayer and flat_distance(avatar.net_position, pos) < REGROW_CLEARANCE:
				return false
	for c in citizens:
		if is_instance_valid(c) and flat_distance(c.global_position, pos) < REGROW_CLEARANCE:
			return false
	return true

# Swaps a stump for the tree that was felled there. Same node name and parent as before, so the tree gets the same id on every peer.
func _regrow_tree(tree_name: String, scene_path: String, xform: Transform3D, planted: bool) -> void:
	var parent: Node = objects_root if objects_root != null else self
	var stump: Node = _stump_nodes.get(tree_name)
	_stump_nodes.erase(tree_name)
	_erase_stump_timer(tree_name)
	if stump != null and is_instance_valid(stump):
		parent = stump.get_parent()
		stump.queue_free()
	if parent.get_node_or_null(NodePath(tree_name)) != null:
		return # already standing (an event replayed to a client that had it)
	var scene := load(scene_path) as PackedScene
	var tree: Node3D = null
	if scene != null:
		tree = scene.instantiate() as Node3D
	if tree == null:
		return
	if planted:
		tree.set_meta("planted", true) # planted in-game: saved by its scene + position, same as before it was felled
	tree.name = tree_name
	parent.add_child(tree)
	tree.global_transform = xform
	# It registered itself in _ready(), before being moved: refresh its recorded position
	if _object_ids.has(tree):
		var id: String = _object_ids[tree]
		placed_structures[id]["position"] = tree.global_position
		placed_structures[id]["rotation_y"] = tree.global_rotation.y

	felled_objects.erase(tree_name) # a hand-placed tree stands again: a save must not fell it
	cleared_stumps.erase(tree_name)

func _spawn_burnt_ruin(xform: Transform3D, kind: String, parent: Node = null) -> void:
	var scene: PackedScene = null
	match kind:
		"hut":
			scene = BURNT_HUT_SCENE
		"hay_shelter":
			scene = BURNT_HAY_SHELTER_SCENE
		"tree":
			scene = BURNT_TREE_SCENE
		"bush":
			scene = BURNT_BUSH_SCENE
	if scene == null:
		return
	var ruin := scene.instantiate() as Node3D
	if ruin == null:
		return
	ruin.add_to_group("depleted_object")
	var target_parent: Node = parent if parent != null and is_instance_valid(parent) else (objects_root if objects_root != null else self)
	target_parent.add_child(ruin)
	ruin.global_transform = xform
	burnt_ruins.append({"kind": kind, "transform": xform})
	_push_citizens_off(ruin.global_position, 2.0 if (kind == "hut" or kind == "hay_shelter") else STUMP_PUSH_RADIUS)

func restore_burnt_ruin(kind: String, xform: Transform3D) -> void:
	_spawn_burnt_ruin(xform, kind)

# Removes a placed structure: its cell reverts to what was there before (or the ground tile,
# or Structure.depleted_item_name), and any BuildingInstance tracking it is dropped.
func remove_structure_instance(id: String, burnt := false) -> void:
	_stop_fire(id)
	clear_demolish(id)
	if not placed_structures.has(id):
		return
	var entry = placed_structures[id]
	if entry.has("node"):
		# free-standing object: just remove the node (_on_object_exiting cleans up the records)
		var node: Node3D = entry["node"]
		if is_instance_valid(node):
			if not burnt and node is Gatherable and node.regrows_in_place():
				node.harvest()
				return
			if not node.has_meta("planted") and node.get_parent() == objects_root and not felled_objects.has(String(node.name)):
				felled_objects.append(String(node.name)) # a hand-placed tree went down: remembered for the save file
			if burnt:
				var is_bush: bool = node is FruitBush or node is HayGrass or (node is Gatherable and node.is_pick_only())
				_spawn_burnt_ruin(node.global_transform, "bush" if is_bush else "tree", node.get_parent())
			else:
				_leave_depleted_model(node)
			node.queue_free()
		else:
			placed_structures.erase(id)
		return
	var structure_index: int = entry["structure_index"]
	var cell: Vector3i = entry["cell"]
	var ruin_pos: Vector3 = entry["position"]
	var ruin_yaw: float = float(entry["rotation_y"])

	if entry.has("scene_instance"):
		var scene_inst: Node = entry["scene_instance"]
		if is_instance_valid(scene_inst):
			scene_inst.queue_free()
	else:
		var revert_item := GridMap.INVALID_CELL_ITEM
		var revert_orientation := 0
		var has_depleted := not burnt and structure_index >= 0 and structure_index < structures.size() and structures[structure_index].depleted_item_name != ""
		if has_depleted:
			revert_item = _depleted_ids[structure_index]
		elif entry["previous_item"] != GridMap.INVALID_CELL_ITEM:
			revert_item = entry["previous_item"]
			revert_orientation = entry["previous_orientation"]
		else:
			revert_item = _ground_item
		world.set_cell_item(cell, revert_item, revert_orientation)

	placed_structures.erase(id)
	_cell_ids.erase(cell)
	_vacate_building(id)
	buildings.erase(id)
	if _structure_obstacles.has(id):
		var obstacle: NavigationObstacle3D = _structure_obstacles[id]
		if is_instance_valid(obstacle):
			obstacle.queue_free()
		_structure_obstacles.erase(id)
	if burnt:
		var ruin_kind := "hay_shelter" if (structure_index >= 0 and structure_index < structures.size() and structures[structure_index].item_name == "hay_shelter") else "hut"
		_spawn_burnt_ruin(Transform3D(Basis(Vector3.UP, ruin_yaw), ruin_pos), ruin_kind)

func get_structure_index(id: String) -> int:
	if not placed_structures.has(id):
		return -1
	return placed_structures[id]["structure_index"]

func get_structure_position(id: String) -> Vector3:
	if not placed_structures.has(id):
		return Vector3.INF
	return placed_structures[id]["position"]

# How close (flat) the player / a citizen must be to gather this object: the same distance its interact_hint
# marker appears at (Interactable.hint_distance), so "hint showing" and "can chop" always agree.
func get_gather_reach(id: String) -> float:
	if placed_structures.has(id):
		var node = placed_structures[id].get("node")
		if node is Gatherable and is_instance_valid(node):
			return node.get_reach()
	return PLAYER_WORK_REACH

# The placed structure at world_pos: the one occupying its cell, else the nearest within max_dist
# (measured on the ground plane), else NO_ID. Used by demolish, click-to-assign and mouse picking.
func get_structure_at_point(world_pos: Vector3, max_dist: float) -> String:
	if world != null:
		var cell := world_to_cell(world_pos)
		if _cell_ids.has(cell):
			return _cell_ids[cell]
	var nearest_id := NO_ID
	var nearest_dist := max_dist * max_dist
	for id in placed_structures.keys():
		var p: Vector3 = placed_structures[id]["position"]
		var dist := Vector2(world_pos.x - p.x, world_pos.z - p.z).length_squared()
		if dist < nearest_dist:
			nearest_dist = dist
			nearest_id = id
	return nearest_id

# Build (place) a structure on a cell

func action_build(cell: Vector3i, world_position: Vector3):
	if Input.is_action_just_pressed("build"):

		if structures.is_empty():
			return # nothing selectable -- see update_structure()'s guard

		# Not unlocked yet (Structure.unlock_requirements vs. lifetime wood/etc gathered)
		if not is_unlocked(index):
			_flash_build_hint("Locked: " + _unlock_text(structures[index]))
			return

		# Too far from the player (BUILD_RANGE_CELLS grid cells)
		if not _within_build_range(world_position):
			_flash_build_hint("Too far away. Build within %d tiles of yourself." % BUILD_RANGE_CELLS)
			return

		# Free-standing objects (trees) are planted at the mouse point, anywhere
		if structures[index].scene != null and structures[index].gatherable:
			_build_or_request(index, cell, world_position)
			Audio.play(SFX_PLACE, -20)
			return

		if _cell_ids.has(cell):
			_flash_build_hint("Something is already built there. Demolish it first.")
			return
		if zones.blocks_building(cell):
			_flash_build_hint("That tile is a %s zone." % ZoneMap.label(zones.get_type(cell)).to_lower())
			return
		if not _is_land_cell(cell):
			_flash_build_hint("You can only build on land.")
			return
		var tile_reason := _tile_meets_requirements(structures[index], world_position)
		if tile_reason != "":
			_flash_build_hint(tile_reason)
			return
		if _site_cells.has(cell):
			_flash_build_hint("A site is already under construction there.")
			return
		if _object_in_cell(cell):
			_flash_build_hint("A tree is in the way.")
			return

		if index >= _item_ids.size() or _item_ids[index] == GridMap.INVALID_CELL_ITEM:
			_flash_build_hint("'%s' isn't in the MeshLibrary." % structures[index].item_name)
			return

		# Plants (trees) go straight into the ground; everything else is a construction
		# site that builders have to finish.
		if structures[index].gatherable:
			_build_or_request(index, cell, world_position)
			Audio.play(SFX_PLACE, -20)
			return

		_warn_if_insufficient_resources(structures[index])
		_build_or_request(index, cell, world_position)

		Audio.play(SFX_PLACE, -20)

# Flashes a heads-up if the stockpile can't currently cover the full build cost
func _warn_if_insufficient_resources(structure: Structure) -> void:
	var missing: Array[String] = []
	for resource_type in structure.build_cost.keys():
		var needed: int = structure.build_cost[resource_type]
		var available: int = map.stockpile.get(resource_type, 0)
		if available < needed:
			missing.append("%s (%d/%d)" % [String(resource_type).capitalize(), available, needed])
	if not missing.is_empty():
		_flash_build_hint("Not enough resources yet -- site will wait for: " + ", ".join(missing))

# --- Demolishing takes labour: enter with Command+B, then click-and-hold the structure (see Player._update_demolishing) ---

const DEMOLISH_RING_HEIGHT := 3.5 # metres above the structure's floor

# Can this id (a placed structure or a construction site) be taken apart? Trees are chopped, not demolished.
func can_demolish(id: String) -> bool:
	return construction_sites.has(id) or (id.begins_with("s_") and placed_structures.has(id))

## World position of a construction site or placed structure (what demolishing and fire aim at); Vector3.INF if unknown
func get_target_position(id: String) -> Vector3:
	if construction_sites.has(id):
		return construction_sites[id].position
	return get_structure_position(id)

# Seconds of labour the whole job takes (Structure.demolish_time)
func get_demolish_time(id: String) -> float:
	var structure_index := -1
	if construction_sites.has(id):
		structure_index = construction_sites[id].structure_index
	else:
		structure_index = get_structure_index(id)
	if structure_index < 0:
		return 4.0
	return maxf(structures[structure_index].demolish_time, 0.1)

## Puts `amount` (0..1 of the whole job) of labour into taking `id` apart. True once it has fallen down.
func add_demolish_progress(id: String, amount: float, burnt := false) -> bool:
	if not can_demolish(id):
		return false
	if Globals.online_client:
		Globals.world_sync.client_demolish(id, amount) # the server does the work
		return false
	var progress := clampf(demolish_progress.get(id, 0.0) + amount, 0.0, 1.0)
	demolish_progress[id] = progress
	update_demolish_ring(id, progress)
	if Globals.hosting_world and Globals.world_sync != null:
		Globals.world_sync.server_demolish_progress(id, progress)
	if progress < 1.0:
		return false
	_finish_demolish(id, burnt)
	return true

# The circle has completed its turn: the structure (or site) goes
func _finish_demolish(id: String, burnt := false) -> void:
	if construction_sites.has(id):
		_cancel_construction(id, burnt)
		_net("site_cancel", [id, burnt])
	else:
		remove_structure_instance(id, burnt)
		_net("remove", [id, burnt])
	Audio.play(SFX_REMOVE, -20)

func is_burning(id: String) -> bool:
	return burning_targets.has(id)

## Whether `collider`, touched at `point`, is the very thing that `fire` (one of burning_targets) is burning.
## Grid buildings all share one GridMap collider, so for those the contact point has to be on the burning one.
func is_burning_contact(fire: Node3D, collider: Object, point: Vector3) -> bool:
	var id = burning_targets.find_key(fire)
	var hit := collider as Node
	if id == null or hit == null:
		return false
	var grid: GridMap = world
	var cell: Vector3i
	if construction_visuals.has(id):
		grid = ground # a site shows as a tile on the ground layer
		cell = construction_visuals[id]["ground_cell"]
	elif placed_structures.has(id):
		var entry: Dictionary = placed_structures[id]
		var node = entry.get("scene_instance", entry.get("node"))
		if is_instance_valid(node):
			return node == hit or node.is_ancestor_of(hit)
		if not entry.has("cell"):
			return false
		cell = entry["cell"]
		var outline := _hut_world_footprint(String(id), entry["position"])
		if not outline.is_empty():
			return hit == grid and Geometry2D.is_point_in_polygon(Vector2(point.x, point.z), _offset_outline(outline, 0.1))
	else:
		return false
	if hit != grid:
		return false
	var hit_cell := grid.local_to_map(grid.to_local(point))
	return hit_cell.x == cell.x and hit_cell.z == cell.z

func can_ignite(id: String) -> bool:
	if id == NO_ID or is_burning(id):
		return false
	if can_demolish(id):
		return true
	if placed_structures.has(id):
		var si := get_structure_index(id)
		return si >= 0 and si < structures.size() and structures[si].gatherable
	return false

func ignite_target(id: String) -> bool:
	if not can_ignite(id):
		return false
	if Globals.online_client:
		if Globals.world_sync != null:
			Globals.world_sync.req_ignite(id)
		return true
	_start_fire(id)
	_net("ignite", [id])
	return true

func extinguish_target(id: String) -> bool:
	if not is_burning(id) or Globals.online_client:
		return false
	_stop_fire(id)
	_net("extinguish", [id])
	return true

## One bucket of water on a fire (server side). Big things need several before they are out.
func douse_target(id: String) -> void:
	if not is_burning(id) or Globals.online_client:
		return
	var fire := burning_targets[id] as StructureFire
	if fire == null or fire.splashes_left <= 1:
		extinguish_target(id)
		return
	fire.douse()
	_net("douse", [id])

# Land tiles that touch water, where a thirsty citizen can drink by hand. Worked out once, on first use.
var _shore_points := PackedVector3Array()

func nearest_shore_point(from: Vector3) -> Vector3:
	if _shore_points.is_empty():
		_collect_shore_points()
	var best := Vector3.INF
	var best_distance := INF
	for point in _shore_points:
		var distance := from.distance_squared_to(point)
		if distance < best_distance and goal_on_main_island(point):
			best = point
			best_distance = distance
	return best

func _collect_shore_points() -> void:
	var water := get_tree().get_first_node_in_group("water_body") as FluidArea3D
	if water == null or ground == null or not world_physics_ready:
		return
	var columns := {} # Vector2i -> ground height there (NAN = open water)
	for cell in ground.get_used_cells():
		var key := Vector2i(cell.x, cell.z)
		if not columns.has(key):
			var at := ground.to_global(ground.map_to_local(cell))
			var height := _terrain_height_or_nan(at)
			var sea := water.get_surface_height(at)
			columns[key] = height if height >= sea - ARRIVAL_WATERLINE_MARGIN else NAN
	for key in columns:
		if is_nan(columns[key]):
			continue
		for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			if is_nan(columns.get(key + offset, NAN)):
				var at := ground.to_global(ground.map_to_local(Vector3i(key.x, 0, key.y)))
				_shore_points.append(Vector3(at.x, columns[key], at.z))
				break

func _fire_kind(id: String) -> String:
	if construction_sites.has(id):
		return "site"
	if placed_structures.has(id):
		var entry: Dictionary = placed_structures[id]
		if not entry.has("node"):
			return "structure"
		var node = entry.get("node")
		if node is FruitBush or (node is Gatherable and is_instance_valid(node) and node.is_pick_only()):
			return "bush"
	return "tree"

func _start_fire(id: String) -> void:
	if is_burning(id):
		return
	var pos := get_target_position(id)
	if pos == Vector3.INF:
		return
	var fire := FIRE_SCENE.instantiate() as Node3D
	if fire == null:
		return
	add_child(fire)
	fire.global_position = pos + Vector3(0.0, 0.2, 0.0)
	if fire.has_method("setup"):
		fire.setup(_fire_kind(id))
	burning_targets[id] = fire

func _stop_fire(id: String) -> void:
	if not burning_targets.has(id):
		return
	var fire: Node3D = burning_targets[id]
	burning_targets.erase(id)
	if is_instance_valid(fire):
		fire.queue_free()

func _process_fires(delta: float) -> void:
	if Globals.online_client or burning_targets.is_empty():
		return
	var dmg := FIRE_DAMAGE_PER_SEC * delta
	for id in burning_targets.keys():
		if can_demolish(id):
			add_demolish_progress(id, dmg, true)
		elif placed_structures.has(id):
			var si := get_structure_index(id)
			if si >= 0 and si < structures.size() and structures[si].gatherable:
				add_chop_progress(id, dmg, false, false)
			else:
				_stop_fire(id)
				_net("extinguish", [id])
		else:
			_stop_fire(id)
			_net("extinguish", [id])

func update_demolish_ring(id: String, progress: float) -> void:
	if progress <= 0.0:
		clear_demolish(id)
		return
	if not demolish_visuals.has(id):
		if demolish_ring_scene == null or not can_demolish(id):
			return
		var ring: DemolishRing3D = demolish_ring_scene.instantiate()
		add_child(ring)
		ring.global_position = get_target_position(id) + Vector3(0, DEMOLISH_RING_HEIGHT, 0)
		demolish_visuals[id] = ring
	demolish_visuals[id].set_progress(progress)

# Forgets the damage and removes the ring (also called when the structure is gone)
func clear_demolish(id: String) -> void:
	demolish_progress.erase(id)
	if demolish_visuals.has(id):
		demolish_visuals[id].queue_free()
		demolish_visuals.erase(id)

# Client side of the server's "demolish_progress"
func apply_demolish_progress(id: String, progress: float) -> void:
	if progress <= 0.0:
		clear_demolish(id)
	elif can_demolish(id):
		demolish_progress[id] = progress
		update_demolish_ring(id, progress)

# --- Build cursor (Selector/Sprite): outlines the tile the structure will go on ---

func _fit_cursor() -> void:
	if cursor_sprite == null or cursor_sprite.texture == null or world == null:
		return
	# Cover one grid cell (a touch smaller so neighbouring outlines don't touch)
	cursor_sprite.pixel_size = world.cell_size.x * 0.96 / float(cursor_sprite.texture.get_width())

func _update_cursor(cell: Vector3i) -> void:
	if cursor_sprite == null or structures.is_empty():
		return
	# Trees are planted at the mouse point, not on a tile
	cursor_sprite.visible = not (structures[index].scene != null and structures[index].gatherable)
	var has_visual := structures[index].scene != null or (index < _item_ids.size() and _item_ids[index] != GridMap.INVALID_CELL_ITEM)
	var can_build := is_unlocked(index) and not _cell_ids.has(cell) and not _site_cells.has(cell) and not zones.blocks_building(cell) and not _object_in_cell(cell) and _is_land_cell(cell) and _tile_meets_requirements(structures[index], cell_to_world(cell)) == "" and _within_build_range(cell_to_world(cell)) and has_visual
	cursor_sprite.modulate = Color(0.55, 1.0, 0.55, 0.9) if can_build else Color(1.0, 0.4, 0.35, 0.9)

# --- Stockpile feedback: a resource reaching the pile ---

# Everyone sees it when a prop is collected: a floating resource count, the board bounces, a thunk
func on_prop_collected(prop: ResourceProp, override_amount: int = -1) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var resource_type: String = prop.get_meta("resource_type", "")
	var amount: int = override_amount if override_amount > 0 else int(prop.get_meta("amount", 1))
	if popup_scene != null:
		var popup: PickupPopup = popup_scene.instantiate()
		add_child(popup)
		popup.pop(prop.global_position + Vector3(0, 1.0, 0), "+%d %s" % [amount, resource_type.capitalize()])
	var sign_node := sign_for_resource(resource_type)
	if sign_node != null:
		sign_node.bounce()
	Audio.play(SFX_PLACE, -12)

# Unloads an entity's carried props into the stockpile together so each resource type spawns one summed popup instead of one per item.
func drop_props_into_stockpile(props: Array) -> void:
	var by_type := {}
	for node in props:
		var prop := node as ResourceProp
		if not is_instance_valid(prop) or not prop.is_inside_tree() or prop.collected:
			continue
		prop.drop_into_stockpile()
		if prop.in_pile:
			var rtype := String(prop.get_meta("resource_type", ""))
			if not by_type.has(rtype):
				by_type[rtype] = []
			by_type[rtype].append(prop)
	for rtype in by_type:
		var group: Array = by_type[rtype]
		var total := 0
		for prop in group:
			total += int((prop as ResourceProp).get_meta("amount", 1))
			(prop as ResourceProp).set_meta("pile_popup_amount", 0)
		(group[group.size() - 1] as ResourceProp).set_meta("pile_popup_amount", total)

# Where the next prop that reaches a pile goes (server / offline). Wood fills one layer at a time on a triangular woodpile:
# the bottom layer has `rows` rows and each layer above has one row fewer (never fewer than 1), so with 2 rows the
# top layer's single row nests in the groove between the two below. Fruit fills a square pyramid, hay flat layers (see PileStyle).
# A slot left empty (its prop was taken, used up or knocked off) is refilled first. Returns the slot's Transform3D, or null
# when that pile is full (the prop then just lies where it is).
func claim_stack_slot(prop: ResourceProp) -> Variant:
	var resource_type := String(prop.get_meta("resource_type", ""))
	var cells: Array[Vector3i] = zones.cells_of(zone_for_resource(resource_type)).duplicate()
	if cells.is_empty():
		return null # nothing is zoned for this resource: it just lies where it is
	# The tile the prop lies on first, then the nearest ones: a pile grows from where things are dropped off
	var here := prop.global_position
	cells.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return flat_distance(cell_to_world(a), here) < flat_distance(cell_to_world(b), here))
	for cell in cells:
		var pile: Array = _cell_piles.get(cell, [])
		_prune_pile(pile, cell, resource_type)
		var slot := pile.find(null)
		var is_new_slot := slot == -1
		if is_new_slot:
			slot = pile.size()
		var slot_transform: Variant = _slot_transform(resource_type, slot, cell)
		if slot_transform == null:
			_cell_piles[cell] = pile
			continue # this tile's pile is full: try the next one
		if is_new_slot:
			pile.append(prop)
		else:
			pile[slot] = prop
		_cell_piles[cell] = pile
		return slot_transform
	return null # every tile of the zone is full

# Where slot `slot` of the pile for this resource type is (null = the pile has no such slot, it is full)
func _slot_transform(resource_type: String, slot: int, cell: Vector3i) -> Variant:
	var style := pile_style(resource_type)
	if style == null:
		return null
	# Each zone tile holds its own pile, so every layout is sized to ONE tile
	var cell_w := world.cell_size.x if world != null else 2.0
	var local: Variant
	match style.shape:
		PileStyle.Shape.TRIANGLE:
			local = _triangle_slot(style, slot, cell_w)
		PileStyle.Shape.PYRAMID:
			local = _pyramid_slot(style, slot, cell_w)
		_:
			local = _grid_slot(style, slot, cell_w)
	if local == null:
		return null # this tile's pile is full
	var centre := cell_to_world(cell)
	var origin := Vector3(centre.x, _zone_floor_y(cell), centre.z) + (local as Vector3)
	var lying := Basis.from_euler(Vector3(deg_to_rad(style.rotation_degrees.x), deg_to_rad(style.rotation_degrees.y), deg_to_rad(style.rotation_degrees.z)))
	return Transform3D(lying, origin)

# The pile style for a resource type: the one set in pile_styles, else the built-in one (null = this type does not pile up)
func pile_style(resource_type: String) -> PileStyle:
	var style: PileStyle = pile_styles.get(resource_type)
	return style if style != null else PileStyle.builtin(resource_type)

# --- The three pile shapes. Each returns the slot's position relative to the tile centre (null = the tile's pile is full).
# How many fit across the tile comes from the tile size and the style's spacing, unless the style forces a number.

# Flat layers of a columns x rows grid, up to max_layers tall (hay)
func _grid_slot(style: PileStyle, slot: int, cell_w: float) -> Variant:
	var s := style.spacing
	var cols: int = style.columns if style.columns > 0 else maxi(floori(cell_w / s.x), 1)
	var rows: int = style.rows if style.rows > 0 else maxi(floori(cell_w / s.z), 1)
	var layer_size := cols * rows
	if slot >= layer_size * style.max_layers:
		return null
	@warning_ignore("integer_division")
	var layer := slot / layer_size
	var in_layer := slot % layer_size
	@warning_ignore("integer_division")
	var row := in_layer / cols
	var col := in_layer % cols
	return Vector3(
		(col - (cols - 1) * 0.5) * s.x,
		style.lift + layer * s.y,
		(row - (rows - 1) * 0.5) * s.z)

# A woodpile: one "triangle" = `rows` rows in the bottom layer, one fewer in each layer above, down to a single row. Finished
# triangles are followed by a NEW one beside it (along z first, then along x), each built up from its own bottom layer.
func _triangle_slot(style: PileStyle, slot: int, cell_w: float) -> Variant:
	var s := style.spacing
	var columns: int = style.columns if style.columns > 0 else maxi(floori(cell_w / s.x), 1)
	var base_rows: int = style.rows if style.rows > 0 else maxi(floori(cell_w / s.z), 1)
	var unit_size := 0
	for r in range(base_rows, 0, -1):
		unit_size += columns * r
	@warning_ignore("integer_division")
	var unit := slot / unit_size
	var in_unit := slot % unit_size
	var units_z := maxi(floori(cell_w / (base_rows * s.z)), 1)
	var units_x := maxi(floori(cell_w / (columns * s.x)), 1)
	if unit >= units_z * units_x:
		return null
	var layer := 0
	var in_layer := in_unit
	var rows := base_rows
	while in_layer >= columns * rows:
		in_layer -= columns * rows
		layer += 1
		rows = maxi(base_rows - layer, 1)
	var row := floori(float(in_layer) / columns)
	var column := in_layer % columns
	return Vector3(
		(column - (columns - 1) * 0.5) * s.x + (floori(float(unit) / units_z) - (units_x - 1) * 0.5) * columns * s.x,
		style.lift + layer * s.y,
		(row - (rows - 1) * 0.5) * s.z + (unit % units_z - (units_z - 1) * 0.5) * base_rows * s.z)

# A square pyramid (fruit): base x base on the bottom, one fewer per side on every layer above, each item resting in the gap
# between four below it. A finished pyramid is followed by another one beside it, until the tile has no room for more.
func _pyramid_slot(style: PileStyle, slot: int, cell_w: float) -> Variant:
	var s := style.spacing
	var base: int = style.columns if style.columns > 0 else maxi(floori(cell_w / s.x), 1)
	var unit_size := 0
	for side_len in range(base, 0, -1):
		unit_size += side_len * side_len
	@warning_ignore("integer_division")
	var unit := slot / unit_size
	var units_x := maxi(floori(cell_w / (base * s.x)), 1)
	var units_z := maxi(floori(cell_w / (base * s.z)), 1)
	if unit >= units_x * units_z:
		return null # every pyramid in the tile is complete
	var side := base
	var layer := 0
	var in_layer := slot % unit_size
	while side > 0 and in_layer >= side * side:
		in_layer -= side * side
		layer += 1
		side -= 1
	var row := floori(float(in_layer) / side)
	var column := in_layer % side
	return Vector3(
		(column - (side - 1) * 0.5) * s.x + (unit % units_x - (units_x - 1) * 0.5) * base * s.x,
		style.lift + layer * s.y,
		(row - (side - 1) * 0.5) * s.z + (floori(float(unit) / units_x) - (units_z - 1) * 0.5) * base * s.z)

# Forgets slots whose prop is gone, was used up, or stopped being a pile member, so they can be filled again
func _prune_pile(pile: Array, cell: Vector3i, resource_type: String) -> void:
	for i in pile.size():
		var prop = pile[i]
		if prop == null:
			continue
		if not is_instance_valid(prop) or prop.collected or not prop.in_pile or is_pile_displaced(prop, cell, i, resource_type):
			pile[i] = null
	while not pile.is_empty() and pile.back() == null:
		pile.pop_back()

# True if a prop that holds a slot has ended up well away from it. Props still flying to their slot are not displaced.
func is_pile_displaced(prop: ResourceProp, cell: Vector3i, slot: int, resource_type: String) -> bool:
	var style := pile_style(resource_type)
	if style == null or not prop.in_pile or not prop.has_arrived():
		return false
	var slot_transform: Variant = _slot_transform(resource_type, slot, cell)
	if slot_transform == null:
		return true
	var step := style.displaced_step()
	var tolerance := 0.45 * step
	return prop.global_position.distance_to((slot_transform as Transform3D).origin) > tolerance

# Frees a prop's slot on its pile (it was used up, grabbed or knocked off)
func release_stack_slot(prop: ResourceProp) -> void:
	for cell in _cell_piles:
		var pile: Array = _cell_piles[cell]
		var slot := pile.find(prop)
		if slot == -1:
			continue
		pile[slot] = null
		while not pile.is_empty() and pile.back() == null:
			pile.pop_back()
		return

func is_piled_type(resource_type: String) -> bool:
	return pile_style(resource_type) != null

# True if a world position is over the stockpile block this resource type piles up in
func is_in_pile_block(resource_type: String, pos: Vector3) -> bool:
	return zone_at(pos) == zone_for_resource(resource_type)

# --- Live stockpile contents ---------------------------------------------------
# There is no stored counter: stockpiles are the physical props settled in their zones. map.stockpile is only a short-lived
# copy of those contents, refreshed a few times a second.

func _stock_props(resource_type: String) -> Array[ResourceProp]:
	var found: Array[ResourceProp] = []
	for node in get_tree().get_nodes_in_group("resource_prop"):
		var prop := node as ResourceProp
		if prop == null or not prop.is_settled():
			continue
		if String(prop.get_meta("resource_type", "")) != resource_type:
			continue
		var pos := prop.global_position
		if zone_at(pos) == zone_for_resource(resource_type):
			found.append(prop)
	return found

func _refresh_live_counts(delta: float) -> void:
	_count_timer -= delta
	if _count_timer > 0.0:
		return
	_count_timer = 0.5
	if not Globals.online_client: # a client's copy comes from the server
		var totals := {}
		for resource_type in map.stockpile:
			totals[resource_type] = 0
		for node in get_tree().get_nodes_in_group("resource_prop"):
			var prop := node as ResourceProp
			if prop == null or not prop.is_settled():
				continue
			var resource_type := String(prop.get_meta("resource_type", ""))
			if resource_type == "":
				continue
			if not totals.has(resource_type):
				totals[resource_type] = 0
			if zone_at(prop.global_position) == zone_for_resource(resource_type):
				totals[resource_type] += int(prop.get_meta("amount", 1))
		for resource_type in totals:
			map.stockpile[resource_type] = totals[resource_type]
	_update_count_signs()

# The boards at the two stockpiles show the counts (on every client, from its copy of map.stockpile).
func _update_count_signs() -> void:
	if stockpile_sign != null:
		stockpile_sign.set_counts("%d" % int(map.stockpile.get("wood", 0)))
	if hay_stockpile_sign != null:
		hay_stockpile_sign.set_counts("%d" % int(map.stockpile.get("hay", 0)))
	if food_stockpile_sign != null:
		food_stockpile_sign.set_counts("%d" % int(map.stockpile.get("food", 0)))

# Client side of "prop_consume"
func consume_prop(prop_name: String) -> void:
	var prop := get_node_or_null(NodePath(prop_name)) as ResourceProp
	if prop != null:
		prop.consume()

# --- Food ---------------------------------------------------------------------
# Fruit is gathered like wood (props from a fruit tree, carried or shoved onto the food stockpile, where it tidies itself
# into a pyramid). Citizens and the player then eat from the fruit lying there (see citizen.gd
# _update_eating and player.gd _update_eating).

func is_stacked_type(resource_type: String) -> bool:
	return stacked_resource_types.has(resource_type)

# Eating a fruit straight out of someone's hands (player.gd): it is used up on the spot, on every client too
func eat_held_prop(prop: ResourceProp) -> float:
	_net("prop_consume", [String(prop.name)])
	prop.consume()
	return food_hunger

# True when no tile of the stockpile zone for this resource type has a free slot left (or nothing is zoned for it at all).
# Citizens then drop what they bring beside the zone instead of trying to push it in forever (see notify_stockpile_full).
var _full_cache: Dictionary = {} # resource type -> [valid until msec, full?]
const FULL_CACHE_MS := 750

## Cached for FULL_CACHE_MS: citizens ask this for every prop they weigh up, every tick, and working it out walks every zone tile
func is_stockpile_full(resource_type: String) -> bool:
	var now := Time.get_ticks_msec()
	var cached = _full_cache.get(resource_type)
	if cached != null and now < int(cached[0]):
		return bool(cached[1])
	var full := _compute_stockpile_full(resource_type)
	_full_cache[resource_type] = [now + FULL_CACHE_MS, full]
	return full

func _compute_stockpile_full(resource_type: String) -> bool:
	var cells = zones.cells_of(zone_for_resource(resource_type))
	if cells.is_empty():
		return true
	for cell in cells:
		if _cell_has_free_slot(cell, resource_type):
			return false
	return true

# True if this zone tile still has a free pile slot for the resource type
func _cell_has_free_slot(cell: Vector3i, resource_type: String) -> bool:
	var pile: Array = (_cell_piles.get(cell, []) as Array).duplicate()
	_prune_pile(pile, cell, resource_type)
	var slot := pile.find(null)
	if slot == -1:
		slot = pile.size()
	return _slot_transform(resource_type, slot, cell) != null

## True when `pos` is over a stockpile tile of the right zone for this resource type AND that tile still has a free slot
## (citizens may set a load down right there, without walking to the exact centre of the tile)
func stockpile_tile_has_room(pos: Vector3, resource_type: String) -> bool:
	if world == null:
		return false
	var grid := zone_overlay if zone_overlay != null else world
	var flat_cell := grid.local_to_map(grid.to_local(pos))
	var col: Array = zones.get_column_cells(flat_cell.x, flat_cell.z)
	if col.is_empty():
		return false
	var cell: Vector3i = col[0] if col.size() == 1 else world_to_zone_cell(pos)
	if zones.get_type(cell) != zone_for_resource(resource_type):
		return false
	return _cell_has_free_slot(cell, resource_type)

## Centre of the nearest stockpile tile (for this resource type) that still has room, or null when every tile is full
## (or none is zoned). Citizens deliver there instead of queueing at a tile that cannot take another log / fruit.
func nearest_free_zone_point(resource_type: String, from: Vector3) -> Variant:
	var grid := zone_overlay if zone_overlay != null else world
	if grid == null:
		return null
	var best = null
	var best_distance := INF
	for cell in zones.cells_of(zone_for_resource(resource_type)):
		var point := grid.to_global(grid.map_to_local(cell))
		var d := flat_distance(point, from)
		if d >= best_distance:
			continue # (cheapest check first: only tiles closer than the best so far are worth the pile lookup)
		if _cell_has_free_slot(cell, resource_type):
			best_distance = d
			best = point
	return best

const FULL_STOCKPILE_DROP_DISTANCE := 2.5 # flat metres from a full stockpile's edge within which citizens drop what they carry or push
const FULL_NOTICE_INTERVAL_MS := 15000 # at most one "stockpile full" notice this often
var _full_notice_ms := -100000

## A citizen had to drop a log / fruit beside a full stockpile: tell the player they need more stockpile tiles, and how.
func notify_stockpile_full(pos: Vector3, resource_type: String) -> void:
	var now := Time.get_ticks_msec()
	if now - _full_notice_ms < FULL_NOTICE_INTERVAL_MS or popup_scene == null or DisplayServer.get_name() == "headless":
		return
	_full_notice_ms = now
	var popup: PickupPopup = popup_scene.instantiate()
	add_child(popup)
	var stock_name := "Food" if resource_type == "food" else ("Hay" if resource_type == "hay" else "Log")
	popup.pop(pos + Vector3(0.0, 1.5, 0.0), "%s stockpile full! Press Y (or J -> Zones) to paint more tiles" % stock_name)

func has_food() -> bool:
	return int(map.stockpile.get("food", 0)) > 0

# True if a world position is within eating reach of a food stockpile tile: close enough sideways AND at about the tile's height
# (a citizen swimming beneath the tile, or on a ledge far above it, is not "at" it however close it is on the map)
const EAT_REACH_HEIGHT := 2.5
func is_at_food_store(pos: Vector3) -> bool:
	if world == null:
		return false
	var grid := zone_overlay if zone_overlay != null else world
	var half := Vector2(grid.cell_size.x, grid.cell_size.z) * 0.5
	for cell in zones.cells_of(ZoneMap.Type.FOOD_STOCKPILE):
		var centre := grid.to_global(grid.map_to_local(cell))
		var off := Vector2(maxf(absf(pos.x - centre.x) - half.x, 0.0), maxf(absf(pos.z - centre.z) - half.y, 0.0))
		if off.length() <= eat_reach and absf(pos.y - centre.y) <= EAT_REACH_HEIGHT:
			return true
	return false

# Eats one real fruit lying in the food stockpile and returns the hunger it restores (0.0 = nothing to eat). The
# server / an offline game only: a client's count is a copy of the server's.
func take_food() -> float:
	if Globals.online_client or not has_food():
		return 0.0
	var fruit := _stock_props("food")
	if fruit.is_empty():
		return 0.0
	fruit.sort_custom(func(a: ResourceProp, b: ResourceProp) -> bool: return a.global_position.y > b.global_position.y)
	var prop := fruit[0] # the topmost one, so the pyramid doesn't cave in underneath it
	map.stockpile["food"] = maxi(int(map.stockpile.get("food", 0)) - int(prop.get_meta("amount", 1)), 0)
	_net("prop_consume", [String(prop.name)])
	prop.consume()
	if popup_scene != null and DisplayServer.get_name() != "headless":
		var popup: PickupPopup = popup_scene.instantiate()
		add_child(popup)
		popup.pop(prop.global_position + Vector3(0.0, 1.5, 0.0), "-1 Food")
	return food_hunger

# Land = the ground map has a tile under the build cell (empty cells are open sea)
func _is_land_cell(cell: Vector3i) -> bool:
	if ground == null:
		return true
	return ground.get_cell_item(Vector3i(cell.x, cell.y - 1, cell.z)) != GridMap.INVALID_CELL_ITEM

func _tile_meets_requirements(structure: Structure, world_position: Vector3) -> String:
	if structure == null or structure.gatherable:
		return ""
	var arability := tile_property_at(world_position, TileInfo.ARABILITY)
	if arability < structure.min_arability:
		return "Ground needs %.1f+ arability (tile has %.1f)." % [structure.min_arability, arability]
	var solidity := tile_property_at(world_position, TileInfo.SOLIDITY)
	if solidity < structure.min_solidity:
		return "Ground needs %.1f+ solidity (tile has %.1f)." % [structure.min_solidity, solidity]
	var calmness := tile_property_at(world_position, TileInfo.CALMNESS)
	if calmness < structure.min_calmness:
		return "Ground needs %.1f+ calmness (tile has %.1f)." % [structure.min_calmness, calmness]
	return ""

# Within BUILD_RANGE_CELLS grid cells (flat) of the player
func _within_build_range(world_position: Vector3) -> bool:
	if Globals.player == null or world == null:
		return true
	return flat_distance(Globals.player.global_position, world_position) <= BUILD_RANGE_CELLS * world.cell_size.x

# Free-standing gatherables and their depleted models block building there
func _object_in_cell(cell: Vector3i, match_height := false) -> bool:
	for node in _object_ids.keys():
		if is_instance_valid(node) and node is Node3D \
				and (world_to_zone_cell(node.global_position) if match_height else world_to_cell(node.global_position)) == cell:
			return true
	for node in get_tree().get_nodes_in_group("depleted_object"):
		if is_instance_valid(node) and node is Node3D \
				and (world_to_zone_cell(node.global_position) if match_height else world_to_cell(node.global_position)) == cell:
			return true
	return false

# --- Multiplayer: the server does the building, clients ask (see world_sync.gd) -----------------------------------

# Tells every client what just happened (no-op unless we are the server). `event` names are handled in
# WorldSync._apply(); the server also keeps them in a log that late joiners are caught up with.
func _net(event: String, args: Array) -> void:
	if Globals.hosting_world and Globals.world_sync != null:
		Globals.world_sync.broadcast(event, args)

# The build cursor's click. Online it is only a request: the server decides, then tells everyone (including us).
func _build_or_request(structure_index: int, cell: Vector3i, world_position: Vector3) -> void:
	if Globals.online_client:
		Globals.world_sync.req_build(structure_index, cell, selector.rotation.y, world_position)
	else:
		perform_build(structure_index, cell, selector.rotation.y, world_position)

## The one rule for how many free-standing objects (trees) may exist: the host checks it before accepting a build and every client checks
## it before creating a replicated plant, with the same count (registered objects), so a tree the host accepts is never refused by a client.
func can_plant_more() -> bool:
	return _object_ids.size() < MAX_PLANTED_OBJECTS


## Same idea for grid structures and construction sites: checked by the host in perform_build and by clients on replicated place / site_start.
func can_place_more() -> bool:
	return placed_structures.size() - _object_ids.size() + construction_sites.size() < MAX_PLACED_STRUCTURES


# The actual placing. Runs on the server (or offline). Checks everything again, because online the request
# came from a client.
func perform_build(structure_index: int, cell: Vector3i, rotation_y: float, world_position: Vector3) -> void:
	if structure_index < 0 or structure_index >= structures.size() or not is_unlocked(structure_index):
		return
	if not world_position.is_finite() or not is_finite(rotation_y):
		return
	if absf(world_position.x) > MAX_BUILD_COORD or absf(world_position.y) > 1000.0 or absf(world_position.z) > MAX_BUILD_COORD:
		return
	var structure := structures[structure_index]
	# Free-standing objects (trees) are planted at the point on land, up to MAX_PLANTED_OBJECTS
	if structure.scene != null and structure.gatherable:
		if not can_plant_more() or not _is_land_cell(world_to_cell(world_position)):
			return
		_planted_counter += 1
		var planted_name := "Planted_%d" % _planted_counter
		var yaw := randf() * TAU
		_plant_object(structure, world_position, planted_name, yaw)
		_net("plant", [structure_index, world_position, yaw, planted_name])
		return
	if not can_place_more() or _cell_ids.has(cell) or _site_cells.has(cell) or zones.blocks_building(cell) or _object_in_cell(cell) or not _is_land_cell(cell) or _tile_meets_requirements(structure, world_position) != "":
		return
	if structure.scene == null and (structure_index >= _item_ids.size() or _item_ids[structure_index] == GridMap.INVALID_CELL_ITEM):
		return
	# Plants (trees) go straight into the ground; everything else is a construction site builders have to finish
	if structure.gatherable:
		_place_structure(structure_index, cell, rotation_y)
		_net("place", [structure_index, cell, rotation_y])
		return
	_start_construction(cell, rotation_y, structure_index)
	_net("site_start", [structure_index, cell, rotation_y])


# Client side of "site_state" (progress, and whether its resources are in, which sets the bar's colour)
func apply_site_state(id: String, progress: float, resourced: bool, committed: Dictionary = {}) -> void:
	if not construction_sites.has(id):
		return
	construction_sites[id].progress = progress
	construction_sites[id].resources_committed = committed
	if construction_visuals.has(id):
		var bar: ProgressIndicator3D = construction_visuals[id]["bar"]
		bar.set_progress(progress)
		bar.set_bar_color(Color(0.6, 0.6, 0.65) if resourced else Color(0.85, 0.35, 0.25))
		bar.set_status_text(_site_status_text(construction_sites[id]))

func is_site_resourced(id: String) -> bool:
	if not construction_sites.has(id):
		return false
	var site: ConstructionSite = construction_sites[id]
	return _resources_fully_committed(site, structures[site.structure_index])

# Client side of "chop_progress"
func apply_chop_progress(id: String, progress: float) -> void:
	if not placed_structures.has(id):
		return
	if progress <= 0.0:
		gather_progress.erase(id)
		clear_gather_progress(id)
	else:
		gather_progress[id] = progress
		update_gather_progress(id, progress)

func mark_prop_collected(prop_name: String, feedback: bool = true) -> void:
	var prop := get_node_or_null(NodePath(prop_name)) as ResourceProp
	if prop != null:
		prop.collected = true
		if feedback:
			on_prop_collected(prop)

func _unhandled_key_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked():
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if zone_edit_type != ZoneMap.Type.NONE:
		# Picking zone tiles: Y, B, N or Enter confirm; Esc cancels; Z paints, X erases (the number keys pick the zone, see InventoryBar)
		if event.physical_keycode == KEY_Z:
			zone_edit_erase = false
			if Audio:
				Audio.play("sounds/toggle.ogg", -30)
			get_viewport().set_input_as_handled()
			return
		if event.physical_keycode == KEY_X:
			zone_edit_erase = true
			if Audio:
				Audio.play("sounds/toggle.ogg", -30)
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("zone_edit", false, true) or event.is_action_pressed("build_toggle", false, true) or event.is_action_pressed("quick_build", false, true) or event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER: # (not ui_accept: that is Space too, so jumping would confirm)
			end_zone_edit()
			if Audio:
				Audio.play("sounds/toggle.ogg", -30)
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("ui_cancel"):
			cancel_zone_edit()
			if Audio:
				Audio.play("sounds/toggle.ogg", -30)
			get_viewport().set_input_as_handled()
		return
	# Esc backs out of build mode (placing or demolishing) before anything else sees it, so it does not open the pause menu too
	if event.is_action_pressed("ui_cancel") and build_mode:
		exit_build_mode()
		get_viewport().set_input_as_handled()
		return
	if build_mode and event.is_action_pressed("demolish", false, true):
		if not delete_mode:
			enter_demolish_mode()
		else:
			enter_quick_build()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("quick_build", false, true):
		toggle_build_mode()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("zone_edit", false, true):
		var zone := _last_zone_edit_type
		if zone == ZoneMap.Type.NONE or not ZoneMap.is_valid(zone):
			var types := ZoneMap.zone_types()
			zone = types[0] if not types.is_empty() else ZoneMap.Type.NONE
		if zone != ZoneMap.Type.NONE:
			begin_zone_edit(zone)
			if Audio:
				Audio.play("sounds/toggle.ogg", -30)
			get_viewport().set_input_as_handled()

func enter_quick_build() -> void:
	_set_delete_mode(false)
	build_mode = true
	if preview != null:
		preview.visible = true
	if selector != null:
		selector.visible = true
	if Audio:
		Audio.play("sounds/toggle.ogg", -30)

func enter_demolish_mode() -> void:
	build_mode = true
	_set_delete_mode(true)
	if Audio:
		Audio.play("sounds/toggle.ogg", -30)

## Same as pressing B (build mode on/off; one press always leaves it, demolishing included). Called by the key and by the mobile Build button,
## which cannot send a key event.
func toggle_build_mode() -> void:
	if Globals.is_gameplay_input_blocked():
		return
	if zone_edit_type != ZoneMap.Type.NONE:
		end_zone_edit() # (it restores the cursor itself)
		if Audio:
			Audio.play("sounds/toggle.ogg", -30)
		return
	if build_mode:
		exit_build_mode()
	else:
		enter_quick_build()

## Leaves build mode for good, whether placing or demolishing. B, X, Esc and the mobile Build button all end up here.
func exit_build_mode() -> void:
	if not build_mode:
		return
	_set_delete_mode(false)
	build_mode = false
	build_hint_timer = 0.0
	if build_hint_label != null:
		build_hint_label.visible = false
	if selector != null:
		selector.visible = false
	if Audio:
		Audio.play("sounds/toggle.ogg", -30)

func _set_delete_mode(on: bool) -> void:
	if delete_mode == on:
		return
	delete_mode = on
	if selector != null:
		selector.visible = build_mode and not delete_mode # no placement ghost while deleting
	if not on:
		build_hint_timer = 0.0
		if build_hint_label != null:
			build_hint_label.visible = false

# Rotates the 'cursor' 90 degrees

func action_rotate():
	if Input.is_action_just_pressed("rotate"):
		selector.rotate_y(deg_to_rad(90))

		Audio.play("sounds/rotate.ogg", -30)

# Toggle between structures to build

func action_structure_toggle():
	# Direct hotbar select: keys 1-9, 0 map to slots 0-9 of the current page
	var page_count = ceili(float(_hotbar_count) / 10.0)
	var previous_index := index
	for i in range(10):
		if Input.is_action_just_pressed("selection_%d" % i):
			var target = hotbar_page * 10 + i
			if target < _hotbar_count:
				index = target
				Audio.play("sounds/toggle.ogg", -30)

	# Page through the hotbar when there are more than 10 structures
	if Input.is_action_just_pressed("hotbar_page_next"):
		hotbar_page = wrap(hotbar_page + 1, 0, page_count)
		Audio.play("sounds/toggle.ogg", -30)

	if Input.is_action_just_pressed("hotbar_page_prev"):
		hotbar_page = wrap(hotbar_page - 1, 0, page_count)
		Audio.play("sounds/toggle.ogg", -30)

	# Only rebuild the preview when the selection actually changed
	if index != previous_index:
		update_structure()


func select_structure(target: int) -> void:
	if target < 0 or target >= _hotbar_count or target == index:
		return
	index = target
	hotbar_page = floori(float(index) / 10.0)
	Audio.play("sounds/toggle.ogg", -30)
	update_structure()


# Update the structure visual in the 'cursor': just the selected item's MeshLibrary mesh,
# shown on the scene's Preview node (no scene is instantiated).

func get_scene_preview_mesh(scene: PackedScene) -> Mesh:
	if scene == null:
		return null
	if _scene_preview_meshes.has(scene):
		return _scene_preview_meshes[scene]
	var inst := scene.instantiate() as Node3D
	if inst == null:
		return null
	var combined := ArrayMesh.new()
	_append_scene_meshes(inst, Transform3D.IDENTITY, combined)
	inst.free()
	_scene_preview_meshes[scene] = combined
	return combined

func _append_scene_meshes(node: Node, parent_xform: Transform3D, target: ArrayMesh) -> void:
	var xform := parent_xform
	if node is Node3D:
		xform = parent_xform * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var st := SurfaceTool.new()
				st.create_from(mi.mesh, s)
				var arrays := st.commit_to_arrays()
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
				var normal_basis := xform.basis.inverse().transposed()
				for vi in verts.size():
					verts[vi] = xform * verts[vi]
				if norms.size() == verts.size():
					for ni in norms.size():
						norms[ni] = (normal_basis * norms[ni]).normalized()
				arrays[Mesh.ARRAY_VERTEX] = verts
				arrays[Mesh.ARRAY_NORMAL] = norms
				var mat: Material = mi.get_active_material(s)
				var idx := target.get_surface_count()
				target.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
				if mat != null:
					target.surface_set_material(idx, mat)
	for child in node.get_children():
		_append_scene_meshes(child, xform, target)

func update_structure():
	if structures.is_empty():
		push_warning("Builder: structures array is empty -- nothing to build/preview.")
		return
	index = clampi(index, 0, _hotbar_count - 1)

	if preview == null or world == null or world.mesh_library == null:
		return
	var structure := structures[index]
	if structure.scene != null:
		preview.mesh = get_scene_preview_mesh(structure.scene)
		preview.transform = Transform3D.IDENTITY
		return
	var item := _item_ids[index] if index < _item_ids.size() else GridMap.INVALID_CELL_ITEM
	if item == GridMap.INVALID_CELL_ITEM:
		preview.mesh = null
		return
	var lib := world.mesh_library
	preview.mesh = lib.get_item_mesh(item)
	var t := lib.get_item_mesh_transform(item)
	# GridMap draws items scaled by cell_scale; match that so the preview fits the cell
	preview.transform = Transform3D(t.basis * Basis.from_scale(Vector3.ONE * world.cell_scale), t.origin * world.cell_scale)

# --- HUD (stockpile counter, build selection, hints) ------------------------
# The labels are scene nodes (BuilderHUD in main.tscn); style and position them in the 2D editor.

# Cheap per-frame refresh: strings are only rebuilt into the labels when they actually change.
func _update_hud() -> void:
	# (No stockpile counters any more: wood and food are whatever is physically lying in the two stockpiles.)
	if build_info_label == null:
		return
	if zone_edit_type != ZoneMap.Type.NONE:
		build_info_label.visible = false # picking zone tiles shows nothing at the top of the screen
		return
	build_info_label.visible = build_mode and not structures.is_empty()
	if build_info_label.visible:
		var structure := structures[index]
		var info := "Building [%d]: %s" % [(index % 10 + 1) % 10, structure.get_display_name()]
		if not structure.build_cost.is_empty():
			var costs: Array[String] = []
			for key in structure.build_cost.keys():
				costs.append("%d %s" % [structure.build_cost[key], String(key)])
			info += "  (" + ", ".join(costs) + ")"
		elif structure.gatherable:
			info += "  (plant)"
		if not is_unlocked(index):
			info += "  -- LOCKED: " + _unlock_text(structure)
		if index < _item_ids.size() and _item_ids[index] == GridMap.INVALID_CELL_ITEM and structure.scene == null:
			info += "  -- MISSING MESH ITEM '%s'" % structure.item_name
		if info != _last_info_text:
			_last_info_text = info
			build_info_label.text = info

# --- Unlocks -------------------------------------------------------------------

func is_unlocked(structure_index: int) -> bool:
	if structure_index < 0 or structure_index >= structures.size():
		return false
	var requirements: Dictionary = structures[structure_index].unlock_requirements
	for key in requirements.keys():
		if map.lifetime_gathered.get(key, 0) < requirements[key]:
			return false
	for discovery_id in structures[structure_index].required_discoveries:
		if Globals.innovation == null or not Globals.innovation.has(discovery_id):
			return false
	return true

func _unlock_text(structure: Structure) -> String:
	var needs: Array[String] = []
	for key in structure.unlock_requirements.keys():
		var have: int = map.lifetime_gathered.get(key, 0)
		needs.append("%s %d/%d" % [String(key), have, structure.unlock_requirements[key]])
	for discovery_id in structure.required_discoveries:
		if Globals.innovation == null or not Globals.innovation.has(discovery_id):
			var d: Discovery = Globals.innovation.find(discovery_id) if Globals.innovation != null else null
			needs.append("discover " + (d.get_display_name() if d != null else discovery_id))
	return ", ".join(needs)

# --- Jobs & housing (called by PolicyEngine) -----------------------------------

func get_citizen_by_id(citizen_id: String) -> Node:
	for c in citizens:
		if is_instance_valid(c) and c.data != null and c.data.id == citizen_id:
			return c
	return null

# Takes a citizen off every workplace payroll and clears their job.
func release_job(citizen_id: String) -> void:
	for instance in buildings.values():
		instance.workers.erase(citizen_id)
	var c = get_citizen_by_id(citizen_id)
	if c != null:
		c.clear_job()

# Moves a citizen out of every house.
func release_housing(citizen_id: String) -> void:
	for instance in buildings.values():
		instance.residents.erase(citizen_id)

# A building was demolished: its workers lose their job (residents re-derive their housing
# status on their own, see Citizen._refresh_housing_status).
func _vacate_building(id: String) -> void:
	if not buildings.has(id):
		return
	var instance: BuildingInstance = buildings[id]
	for worker_id in instance.workers.duplicate():
		var c = get_citizen_by_id(worker_id)
		if c != null:
			c.clear_job()
	instance.workers.clear()
	instance.residents.clear()

func _flash_build_hint(text: String) -> void:
	if build_hint_label != null:
		build_hint_label.text = text
		build_hint_label.visible = true
		build_hint_timer = BUILD_HINT_DURATION

# --- Save / load support -------------------------------------------------------
# The saving and loading itself lives in SaveManager (scripts/save_manager.gd, a node in main.tscn); these are the
# Builder-side pieces it needs. Everything is saved by NAME (item_name, node name), never by index.

var felled_objects: Array[String] = [] # names of hand-placed trees chopped down this game, so a load can fell them again
var burnt_ruins: Array[Dictionary] = [] # {"kind": String, "transform": Transform3D} for each spawned burnt ruin
var cleared_stumps: Array[String] = [] # names of felled hand-placed trees whose stumps were cleared, so a load clears them too

func clear_placed_structures() -> void:
	for id in placed_structures.keys().duplicate():
		if placed_structures[id].has("node"):
			continue # trees stay where they are
		remove_structure_instance(id)

## The index in `structures` of the building whose MeshLibrary item has this name (-1 if this build no longer has it)
func structure_index_for_name(item_name: String) -> int:
	if item_name == "":
		return -1
	for i in structures.size():
		if not structures[i].gatherable and structures[i].item_name == item_name:
			return i
	return -1

func restore_structure(structure_index: int, pos: Vector3, rotation_y: float) -> void:
	_place_structure(structure_index, world_to_cell(pos), rotation_y)

## A log / fruit lying where the save says (dropped a hair above the ground; it tidies onto its pile by itself)
func restore_prop(resource_type: String, amount: int, pos: Vector3, rot: Vector3) -> void:
	if resource_type == "":
		return
	_prop_counter += 1
	var prop_name := "Prop_%d" % _prop_counter
	var at := pos + Vector3.UP * 0.05
	_create_prop(prop_name, resource_type, amount, at, rot, false)
	_net("prop_spawn", [prop_name, resource_type, amount, at, rot])

func spawn_citizens(count: int):
	var replicated: bool = Globals.network != null and Globals.network.can_replicate_nodes()
	for i in count:
		var c = Globals.network.instantiate_citizen() if replicated else citizen_scene.instantiate()
		_citizen_counter += 1
		if not replicated:
			c.name = "Citizen_%d" % _citizen_counter
			add_child(c)
		# Spawn on land, within CITIZEN_SPAWN_RADIUS of where the player spawned
		c.global_position = _citizen_spawn_position()
		citizens.append(c)

# A citizen who has stayed healthy and well fed long enough (see Citizen._update_reproduction) may have a child. The odds are
# birth_chance times a random factor, so how likely it is varies from one try to the next. The baby is a new citizen next to the parent.
func try_birth(parent: Node3D) -> bool:
	if Globals.online_client or citizen_scene == null or not is_instance_valid(parent):
		return false
	if randf() >= clampf(birth_chance * randf_range(0.5, 1.5), 0.0, 1.0):
		return false
	var replicated: bool = Globals.network != null and Globals.network.can_replicate_nodes()
	var baby = Globals.network.instantiate_citizen() if replicated else citizen_scene.instantiate()
	_citizen_counter += 1
	if not replicated:
		baby.data = null # before add_child: Citizen._ready only makes its own data when there is none
		baby.name = "Citizen_%d" % _citizen_counter
		add_child(baby)
	# Next to the parent, but never on a hut or in a walled-in gap between huts: widen the circle until a spot is clear
	var baby_pos := parent.global_position + Vector3(0.0, 0.3, 0.0)
	for attempt in 16:
		var offset := Vector2.from_angle(randf() * TAU) * (1.2 + 0.5 * attempt)
		var candidate := parent.global_position + Vector3(offset.x, 0.3, offset.y)
		if not is_blocked_by_huts(candidate):
			baby_pos = candidate
			break
	baby.global_position = baby_pos
	if baby.data != null:
		baby.data.age = 0 # CitizenData rolls a random adult age by default; a newborn starts at 0
	citizens.append(baby)
	return true

# --- Night and shelter ------------------------------------------------------

## True from night_starts to night_ends (the day wraps at midnight). Always false without a day/night cycle.
func is_night() -> bool:
	if Globals.day_night == null:
		return false
	var t: float = Globals.day_night.time_of_day
	return t >= night_starts or t < night_ends

## Every shelter there is: each placed HOUSE, the huts the settlement starts with included.
func shelter_ids() -> Array[String]:
	var ids: Array[String] = []
	for id in buildings.keys():
		var instance: BuildingInstance = buildings[id]
		if instance.structure_index >= 0 and instance.structure_index < structures.size() \
				and structures[instance.structure_index].type == Structure.Type.HOUSE:
			ids.append(id)
	return ids

## Max occupancy for a placed structure (residents for HOUSE/SHOP, job slots for WORKPLACE).
func structure_capacity(id: String) -> int:
	var idx := get_structure_index(id)
	if idx < 0 or idx >= structures.size():
		return 0
	var s: Structure = structures[idx]
	if s.capacity > 0:
		return s.capacity
	if s.type == Structure.Type.HOUSE or s.type == Structure.Type.SHOP:
		return maxi(s.residential_floors, 1)
	return 0

## Number of living citizens currently inside (sleeping hidden in) a shelter.
func shelter_occupants(shelter_id: String) -> int:
	if shelter_id == NO_ID:
		return 0
	var count := 0
	for c in citizens:
		if is_instance_valid(c) and c.get("is_dead") != true and c.get("is_in_hut") == true and c.get("_hut_id") == shelter_id:
			count += 1
	return count

## How many occupants are over the shelter's capacity (0 if at or under limit).
func shelter_overcrowding(shelter_id: String) -> int:
	var cap := structure_capacity(shelter_id)
	if cap <= 0:
		return 0
	return maxi(shelter_occupants(shelter_id) - cap, 0)

## Citizens who have a place in a shelter tonight: inside it, lying beside it, or still walking to it. Used to choose a
## bed, so several walkers do not all claim the last one. (Overcrowding itself only counts those inside.)
func shelter_claims(shelter_id: String, except_citizen_id: String) -> int:
	var count := 0
	for c in citizens:
		if not is_instance_valid(c) or c.get("is_dead") == true or c.data == null or c.data.id == except_citizen_id:
			continue
		var inside: bool = c.get("is_in_hut") == true and c.get("_hut_id") == shelter_id
		var claimed: bool = (c.get("is_heading_to_rest") == true or c.get("is_resting") == true) and c.get("_rest_shelter_id") == shelter_id
		if inside or claimed:
			count += 1
	return count

## The shelter a citizen sleeps in tonight: their assigned home if it has room, otherwise a random shelter with space.
## Only falls back to the least-crowded full shelter when every shelter is full. NO_ID if there are no shelters.
func pick_shelter(citizen_id: String) -> String:
	var all := shelter_ids()
	if all.is_empty():
		return NO_ID
	var home_id := NO_ID
	var open: Array[String] = []
	for id in all:
		if citizen_id in (buildings[id] as BuildingInstance).residents:
			home_id = id
		if shelter_claims(id, citizen_id) < structure_capacity(id):
			open.append(id)
	if home_id != NO_ID and home_id in open:
		return home_id
	if not open.is_empty():
		return open[randi() % open.size()]
	# Every shelter is full: pick the least overcrowded one (preferring assigned home on a tie)
	var best_id := home_id if home_id != NO_ID else all[0]
	var best_over := shelter_claims(best_id, citizen_id) - structure_capacity(best_id)
	for id in all:
		var over := shelter_claims(id, citizen_id) - structure_capacity(id)
		if over < best_over:
			best_over = over
			best_id = id
	return best_id

## Nearest shelter ID within shelter_reach of `pos` (height ignored), or NO_ID if none.
func nearby_shelter_id(pos: Vector3) -> String:
	var best_id := NO_ID
	var best_dist := shelter_reach
	for id in shelter_ids():
		var s_pos := get_structure_position(id)
		if absf(pos.y - s_pos.y) > 4.0:
			continue
		var d := flat_distance(pos, s_pos)
		if d <= best_dist:
			best_dist = d
			best_id = id
	return best_id

## True if `pos` is within shelter_reach of any shelter (height ignored)
func is_near_shelter(pos: Vector3) -> bool:
	return nearby_shelter_id(pos) != NO_ID

const CITIZEN_SPAWN_RADIUS := 20.0 # metres around the player's spawn point
const CITIZEN_SPAWN_TRIES := 40
const CITIZEN_SPAWN_GAP := 1.5 # metres a new citizen keeps from the ones already there (stacked capsules shove each other away)

const HUT_CLEARANCE := 1.0 # metres kept clear around a hut's footprint when placing someone
const HUT_ENCLOSE_REACH_CELLS := 2.5 # huts this many cells away (both axes) count as walling a spot in
const HUT_ENCLOSE_QUADRANTS := 3 # huts in this many of the 4 quadrants around a spot = boxed in (the middle of a square of huts)

## True if `pos` is on a hut (footprint + HUT_CLEARANCE), or boxed in by huts on three or four sides, like the middle of the square the
## four starting huts make: somebody placed there can't get out. Used for spawning citizens and for where they step out of a hut.
func is_blocked_by_huts(pos: Vector3, clearance := HUT_CLEARANCE, check_footprint := true) -> bool:
	if world == null:
		return false
	var margin := HUT_OBSTACLE_MARGIN + clearance
	var reach := world.cell_size.x * HUT_ENCLOSE_REACH_CELLS
	var quadrants: Array[bool] = [false, false, false, false]
	for id in shelter_ids():
		var hut := get_structure_position(id)
		if hut == Vector3.INF:
			continue
		var dx := hut.x - pos.x
		var dz := hut.z - pos.z
		if check_footprint and _distance_to_footprint(Vector2(pos.x, pos.z), _hut_world_footprint(id, hut)) <= margin:
			return true
		if absf(dx) <= reach and absf(dz) <= reach:
			quadrants[(0 if dx >= 0.0 else 1) + (0 if dz >= 0.0 else 2)] = true
	var walled := 0
	for q in quadrants:
		if q:
			walled += 1
	return walled >= HUT_ENCLOSE_QUADRANTS

## For somebody standing ON a hut (spawned on its roof, say): a point on the ground just outside the nearest edge of that hut's outline, at
## the height of `pos`, so they can be walked / dropped off it onto the navmesh. Vector3.INF if `pos` is not over any hut. The outline comes
## from the hut's own mesh (see structure_footprint), so no shape is written in code.
func hut_exit_point(pos: Vector3) -> Vector3:
	var p := Vector2(pos.x, pos.z)
	for id in shelter_ids():
		var hut := get_structure_position(id)
		if hut == Vector3.INF:
			continue
		var outline := _hut_world_footprint(id, hut)
		if outline.size() < 3 or not _point_in_convex(p, outline, -0.3):
			continue
		var edge := p
		var best := INF
		for i in outline.size():
			var q := Geometry2D.get_closest_point_to_segment(p, outline[i], outline[(i + 1) % outline.size()])
			if p.distance_to(q) < best:
				best = p.distance_to(q)
				edge = q
		var outward := edge - p
		if outward.length() < 0.01:
			outward = edge - _polygon_centre(outline) # (just outside / on the edge already)
		if outward.length() < 0.01:
			outward = Vector2.RIGHT
		var out := edge + outward.normalized() * (HUT_OBSTACLE_MARGIN + HUT_DETOUR_MARGIN + 0.3) # (the ring citizens already walk round a hut on)
		return Vector3(out.x, pos.y, out.y)
	return Vector3.INF

# --- Is a spot on the main navmesh? ---
# A path query towards a piece of navmesh that is cut off from the rest makes the engine print "Invalid navigation index or connection pointers"
# (and that query is the only way to find out), so each 2 m ground cell is asked ONCE, from one fixed reference point on the main mesh, and the
# answer is remembered: a cut-off patch costs one error in total instead of one per citizen per destination.
const REACH_CELL := 2.0
var _reach_ref := Vector3.INF
var _cell_on_main: Dictionary = {} # Vector2i -> bool

func goal_on_main_island(goal: Vector3) -> bool:
	var cell := Vector2i(floori(goal.x / REACH_CELL), floori(goal.z / REACH_CELL))
	if _cell_on_main.has(cell):
		return _cell_on_main[cell]
	var _map: RID = get_world_3d().navigation_map
	if NavigationServer3D.map_get_iteration_id(_map) == 0:
		return true # not synced yet: can't tell, and nothing is remembered
	if _reach_ref == Vector3.INF:
		var origin: Vector3 = Globals.player.get("spawn_point") if Globals.player != null else Globals.get_player_position()
		if not origin.is_finite() or origin == Vector3.ZERO:
			return true
		_reach_ref = NavigationServer3D.map_get_closest_point(_map, origin)
	var snapped_goal := NavigationServer3D.map_get_closest_point(_map, goal)
	if not _reach_ref.is_finite() or not snapped_goal.is_finite():
		return true
	var path := NavigationServer3D.map_get_path(_map, _reach_ref, snapped_goal, false)
	var ok := not path.is_empty() and path[path.size() - 1].distance_to(snapped_goal) < 1.0
	_cell_on_main[cell] = ok
	return ok

# --- Walking round huts ---
# The navmesh was baked without the huts, so a path can run straight through one, and avoidance only slows an agent that heads into a
# wall, it never plans a way round. So citizens bend their path here: if the straight leg to the next path point cuts across a hut, they
# head for the corner of the hut's own outline (taken from its mesh, see structure_footprint) that the tangent from them touches, so they trace
# round whatever shape it is instead of cutting across.
const HUT_DETOUR_MARGIN := 0.9 # metres off the hut wall that the outline citizens walk round sits (clear of the avoidance wall)
const HUT_BOX_REFRESH_MS := 500
const HUT_DETOUR_COMMIT_MS := 6000 # the side a citizen chose to pass a hut on is dropped after this long (stuck, or the trip changed)
const HUT_ARC_STEP := 1 # outline corners ahead to aim at once a citizen is standing on the outline (there the tangent point is under their feet)
var _hut_rings: Array[PackedVector2Array] = [] # the outline citizens walk round, one per hut (x/z, counter-clockwise in x/z maths)
var _hut_bodies: Array[PackedVector2Array] = [] # the hut itself plus a small margin: standing in it means "on the hut"
var _hut_centres: Array[Vector2] = [] # the middle of each ring
var _hut_boxes: Array[Rect2] = [] # the bounding box of each ring: a leg that misses it cannot enter the hut (cheap rejection, see hut_detour)
var _hut_centres_ms := -100000

func _refresh_hut_centres() -> void:
	var now := Time.get_ticks_msec()
	if now - _hut_centres_ms < HUT_BOX_REFRESH_MS:
		return
	_hut_centres_ms = now
	_hut_rings.clear()
	_hut_bodies.clear()
	_hut_centres.clear()
	_hut_boxes.clear()
	for id in shelter_ids():
		var hut := get_structure_position(id)
		if hut == Vector3.INF:
			continue
		var footprint := _hut_world_footprint(id, hut)
		if footprint.is_empty():
			continue
		var ring := _offset_outline(footprint, HUT_OBSTACLE_MARGIN + HUT_DETOUR_MARGIN)
		_hut_rings.append(ring)
		_hut_bodies.append(_offset_outline(footprint, HUT_OBSTACLE_MARGIN + 0.2))
		_hut_centres.append(_polygon_centre(ring))
		var box := Rect2(ring[0], Vector2.ZERO)
		for corner in ring:
			box = box.expand(corner)
		_hut_boxes.append(box.grow(0.3))

# --- Structure outlines (read from the MeshLibrary, so no shape is written in code) ---
var _footprint_cache: Dictionary = {} # structure_index * 32 + orientation -> PackedVector2Array

## The outline of a structure as it sits in its cell: the convex hull of its MeshLibrary mesh on the ground plane, rotated like the placed
## cell. Relative to the cell's centre, x/z, counter-clockwise in x/z maths. Empty if the structure has no mesh.
func structure_footprint(structure_index: int, rotation_y: float) -> PackedVector2Array:
	if world == null or world.mesh_library == null or structure_index < 0 or structure_index >= structures.size():
		return PackedVector2Array()
	var orientation := _orientation_for(rotation_y)
	var key := structure_index * 32 + orientation
	if _footprint_cache.has(key):
		return _footprint_cache[key]
	var structure := structures[structure_index]
	var points := PackedVector2Array()
	if structure.scene != null:
		var mesh := get_scene_preview_mesh(structure.scene)
		if mesh != null:
			var xf := Transform3D(Basis(Vector3.UP, rotation_y), Vector3.ZERO)
			for v in mesh.get_faces():
				var w := xf * v
				points.append(Vector2(w.x, w.z))
	else:
		if structure_index >= _item_ids.size():
			return PackedVector2Array()
		var item := _item_ids[structure_index]
		if item == GridMap.INVALID_CELL_ITEM:
			return PackedVector2Array()
		var lib := world.mesh_library
		var mesh := lib.get_item_mesh(item)
		if mesh != null:
			var xf := Transform3D(world.get_basis_with_orthogonal_index(orientation), Vector3.ZERO) * lib.get_item_mesh_transform(item)
			var shift := Vector2(0.0 if world.cell_center_x else -world.cell_size.x * 0.5, 0.0 if world.cell_center_z else -world.cell_size.z * 0.5)
			for v in mesh.get_faces():
				var w := xf * v
				points.append(Vector2(w.x, w.z) + shift)
	var hull := PackedVector2Array()
	if points.size() >= 3:
		hull = Geometry2D.convex_hull(points)
		if hull.size() > 1 and hull[0].is_equal_approx(hull[hull.size() - 1]):
			hull.remove_at(hull.size() - 1) # (the engine repeats the first point at the end)
		if hull.size() < 3:
			hull = PackedVector2Array()
		elif _polygon_area2(hull) < 0.0:
			hull.reverse()
	_footprint_cache[key] = hull
	return hull

## A placed structure's outline in world x/z (empty if it has none).
func _hut_world_footprint(id: String, pos: Vector3) -> PackedVector2Array:
	var info = placed_structures.get(id)
	if info == null:
		return PackedVector2Array()
	var local := structure_footprint(int(info["structure_index"]), float(info["rotation_y"]))
	var out := PackedVector2Array()
	for p in local:
		out.append(p + Vector2(pos.x, pos.z))
	return out

static func _polygon_area2(poly: PackedVector2Array) -> float:
	var sum := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		sum += p.x * q.y - q.x * p.y
	return sum

static func _polygon_centre(poly: PackedVector2Array) -> Vector2:
	var sum := Vector2.ZERO
	for p in poly:
		sum += p
	return sum / maxf(float(poly.size()), 1.0)

## The outline pushed outwards by `delta` metres (rounded corners), counter-clockwise in x/z maths.
static func _offset_outline(poly: PackedVector2Array, delta: float) -> PackedVector2Array:
	var result := Geometry2D.offset_polygon(poly, delta, Geometry2D.JOIN_ROUND)
	if result.is_empty():
		return poly
	var out: PackedVector2Array = result[0]
	if _polygon_area2(out) < 0.0:
		out.reverse()
	return out

## True if `p` is inside the convex counter-clockwise `poly`, at least `inset` metres from every edge (negative: up to that far outside).
static func _point_in_convex(p: Vector2, poly: PackedVector2Array, inset := 0.0) -> bool:
	for i in poly.size():
		var v := poly[i]
		var e := poly[(i + 1) % poly.size()] - v
		var edge_len := e.length()
		if edge_len < 0.00001:
			continue
		if e.cross(p - v) / edge_len <= inset:
			return false
	return true

## Metres from `p` to the outline (0 inside it); INF if there is none.
static func _distance_to_footprint(p: Vector2, poly: PackedVector2Array) -> float:
	if poly.size() < 3:
		return INF
	if _point_in_convex(p, poly):
		return 0.0
	var best := INF
	for i in poly.size():
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()])))
	return best

## Where to head instead of `to` when the leg from -> to crosses a hut. `final` is where the whole trip ends: a hut that contains it
## (somebody going to bed) or contains `from` is never detoured round. Returns `to` when nothing is in the way.
func hut_detour(from: Vector3, to: Vector3, final: Vector3, memory := {}) -> Vector3:
	if world == null:
		return to
	_refresh_hut_centres()
	if _hut_centres.is_empty():
		return to
	var a := Vector2(from.x, from.z)
	var b := Vector2(to.x, to.z)
	var goal := Vector2(final.x, final.z)
	var hit_index := -1
	var hit_t := INF
	var leg_box := Rect2(a, Vector2.ZERO).expand(b)
	for i in _hut_rings.size():
		if not _hut_boxes[i].intersects(leg_box, true):
			continue # this leg is nowhere near the hut (nearly every hut for nearly every citizen): skip the exact tests
		if _point_in_convex(a, _hut_bodies[i]) or _point_in_convex(goal, _hut_rings[i]):
			continue # on the hut, or the trip ends at it (somebody going to bed)
		var t := _segment_convex_entry(a, b, _hut_rings[i], 0.1) # (a hair inside the ring, so walking along it is not "inside")
		if t >= 0.0 and t < hit_t:
			hit_t = t
			hit_index = i
	if hit_index < 0:
		memory.clear() # the way is clear: the detour is over
		return to
	var ring := _hut_rings[hit_index]
	var centre := _hut_centres[hit_index]
	# Which way round is chosen once and kept: re-deciding every frame is what made citizens shuffle back and forth beside a hut.
	var now := Time.get_ticks_msec()
	var side := 0.0
	if memory.has("side") and (memory["centre"] as Vector2).distance_to(centre) < 0.1 and goal.distance_to(memory["goal"]) < 3.0 \
			and now - int(memory["ms"]) <= HUT_DETOUR_COMMIT_MS:
		side = memory["side"]
	if side == 0.0:
		side = 1.0 if (b - a).cross(centre - a) > 0.0 else -1.0 # pass on the side the straight line already runs
		memory["side"] = side
		memory["centre"] = centre
		memory["goal"] = goal
		memory["ms"] = now
	var p := _ring_waypoint(a, ring, centre, side)
	if _inside_other_hut(p, hit_index):
		# the next hut of a touching block is in the way on this side: try the other one, or give up and walk on
		var other := _ring_waypoint(a, ring, centre, -side)
		if _inside_other_hut(other, hit_index):
			memory.clear()
			return to
		memory["side"] = -side
		p = other
	return Vector3(p.x, to.y, p.y)

func _inside_other_hut(p: Vector2, except_index: int) -> bool:
	for j in _hut_rings.size():
		if j != except_index and _point_in_convex(p, _hut_rings[j], 0.05):
			return true
	return false

## The corner of the outline `ring` to aim at from `a`, passing on the given side (+1 / -1; +1 keeps the hut on the citizen's left). Outside
## the ring that is the corner the tangent from `a` touches, so aiming at it every frame traces the outline. On (or in) the ring there is no
## tangent, so aim the next corner along it instead.
static func _ring_waypoint(a: Vector2, ring: PackedVector2Array, centre: Vector2, side: float) -> Vector2:
	var n := ring.size()
	if _point_in_convex(a, ring, -0.05):
		var nearest := 0
		var nearest_d := INF
		for i in n:
			var d := a.distance_squared_to(ring[i])
			if d < nearest_d:
				nearest_d = d
				nearest = i
		return ring[posmod(nearest + int(side) * HUT_ARC_STEP, n)] # (the ring runs counter-clockwise: +1 is the way that keeps the hut on the left)
	var dir := centre - a
	var best := ring[0]
	var best_angle := INF * side # (side +1 wants the smallest angle, -1 the largest)
	for v in ring:
		var w := v - a
		if w.length() < 0.3:
			continue
		var angle := atan2(dir.cross(w), dir.dot(w))
		if (side > 0.0 and angle < best_angle) or (side < 0.0 and angle > best_angle):
			best_angle = angle
			best = v
	return best

## Fraction (0..1) along a -> b where the segment first enters the convex counter-clockwise `poly` (shrunk by `inset`), or -1 if it never does
static func _segment_convex_entry(a: Vector2, b: Vector2, poly: PackedVector2Array, inset: float) -> float:
	var d := b - a
	var t_in := 0.0
	var t_out := 1.0
	for i in poly.size():
		var v := poly[i]
		var e := poly[(i + 1) % poly.size()] - v
		var edge_len := e.length()
		if edge_len < 0.00001:
			continue
		var inward := Vector2(-e.y, e.x) / edge_len # (the left of the edge is the inside)
		var num := inward.dot(a - v) - inset
		var denom := inward.dot(d)
		if absf(denom) < 0.000001:
			if num < 0.0:
				return -1.0
			continue
		var t := -num / denom
		if denom < 0.0:
			t_out = minf(t_out, t)
		else:
			t_in = maxf(t_in, t)
		if t_in > t_out:
			return -1.0
	return t_in

func _too_close_to_citizen(pos: Vector3) -> bool:
	for other in citizens:
		if is_instance_valid(other) and flat_distance(other.global_position, pos) < CITIZEN_SPAWN_GAP:
			return true
	return false

## A random spot on land within CITIZEN_SPAWN_RADIUS of the player's spawn point (the spawn point itself if none is found).
func _citizen_spawn_position() -> Vector3:
	var origin: Vector3 = Globals.player.get("spawn_point") if Globals.player != null else Globals.get_player_position()
	if not origin.is_finite() or origin == Vector3.ZERO:
		var fallback_pos := Globals.get_player_position()
		origin = fallback_pos if (fallback_pos.is_finite() and fallback_pos != Vector3.ZERO) else Vector3(0.0, 7.0, 0.0)
	for i in CITIZEN_SPAWN_TRIES:
		var offset := Vector2.from_angle(randf() * TAU) * sqrt(randf()) * CITIZEN_SPAWN_RADIUS
		var pos := origin + Vector3(offset.x, 0.0, offset.y)
		if _too_close_to_citizen(pos) or is_blocked_by_huts(pos):
			continue # (not on a hut, and not in the walled-in middle of the four huts)
		var ground_y := _terrain_height_or_nan(pos)
		if is_nan(ground_y):
			continue # nothing to stand on (open sea)
		if not _spawn_on_navmesh(Vector3(pos.x, ground_y, pos.z)):
			continue # under a bush or tree, off the navmesh: they could not walk back down
		if ground != null:
			# a point just under the surface must sit inside a ground tile, otherwise it is not land
			var under := ground.local_to_map(ground.to_local(Vector3(pos.x, ground_y - 0.1, pos.z)))
			if ground.get_cell_item(under) == GridMap.INVALID_CELL_ITEM:
				continue
		return Vector3(pos.x, ground_y + 1.1, pos.z)
	# No free spot in the random tries: walk outwards in rings from the spawn point until one is clear of the huts, on land and
	# not on top of another citizen (the spawn point itself is usually the middle of the huts)
	for ring in range(4, 34, 3):
		for step in 12:
			var ring_angle := (float(step) / 12.0 + float(citizens.size()) * 0.137) * TAU
			var ring_pos := origin + Vector3(cos(ring_angle), 0.0, sin(ring_angle)) * float(ring)
			if _too_close_to_citizen(ring_pos) or is_blocked_by_huts(ring_pos):
				continue
			var ring_y := _terrain_height_or_nan(ring_pos)
			if is_nan(ring_y) or not _spawn_on_navmesh(Vector3(ring_pos.x, ring_y, ring_pos.z)):
				continue
			return Vector3(ring_pos.x, ring_y + 1.1, ring_pos.z)
	# Nothing at all: fan out around the spawn point instead of stacking everyone on one spot,
	# stacked capsules shove each other (and used to send citizens flying across the map)
	var angle := float(citizens.size()) * 2.4
	return origin + Vector3(cos(angle), 0.0, sin(angle)) * (1.5 + 0.4 * citizens.size())

# --- Resource gathering ----------------------------------

# Finds the nearest gatherable structure (e.g. a tree) to a world position. `resource_type`
# (e.g. "wood") limits the search to that resource; "logs" selects wood without hay; empty = anything gatherable.
# `exclude` maps tree id -> time (s, Time.get_ticks_msec()/1000) until which to skip it (trees a citizen couldn't path to)
# `citizen` (optional): skips whatever the policies forbid that citizen to chop / pick where it stands (zones, see PolicyEngine.is_permitted)
func get_nearest_gatherable(pos: Vector3, resource_type: String = "", exclude: Dictionary = {}, citizen: Node = null) -> String:
	var nearest_id := NO_ID
	var nearest_dist := INF
	var now := Time.get_ticks_msec() / 1000.0

	for id in placed_structures.keys():
		if exclude.get(id, 0.0) > now:
			continue
		var entry = placed_structures[id]
		var structure_index: int = entry["structure_index"]
		if structure_index < 0 or structure_index >= structures.size():
			continue
		if not structures[structure_index].gatherable:
			continue
		var candidate_type: String = structures[structure_index].resource_type
		var matches_filter := resource_type == "" or candidate_type == resource_type
		if resource_type == "logs" and candidate_type == "wood":
			matches_filter = true
		elif resource_type == "wood" and candidate_type == "hay":
			matches_filter = true
		if not matches_filter:
			continue # (gatherer jobs filter on "wood" but cut hay too)
		var candidate = entry.get("node")
		if candidate is Gatherable and is_instance_valid(candidate) and candidate.is_depleted():
			continue # a bare bush has nothing left
		if citizen != null:
			var activity := Action.Activity.PICK_FRUIT if structures[structure_index].resource_type == "food" else Action.Activity.CHOP
			if not PolicyEngine.is_permitted(citizen, activity, entry["position"]):
				continue
		var dist = pos.distance_squared_to(entry["position"])
		if dist < nearest_dist:
			nearest_dist = dist
			nearest_id = id

	return nearest_id

## The nearest standing bush (a pick-only gatherable, bare or not) to `pos` that is not in `exclude` (id -> time it is ignored until), or NO_ID.
## Used by the standing "clear bushes" task: the bush is chopped down, not picked.
func get_nearest_bush(pos: Vector3, exclude: Dictionary = {}, citizen: Node = null) -> String:
	var nearest_id := NO_ID
	var nearest_dist := INF
	var now := Time.get_ticks_msec() / 1000.0
	for id in placed_structures.keys():
		if exclude.get(id, 0.0) > now:
			continue
		var node = placed_structures[id].get("node")
		if not (node is Gatherable) or not is_instance_valid(node) or not node.is_pick_only():
			continue
		if citizen != null and not PolicyEngine.is_permitted(citizen, Action.Activity.CHOP, placed_structures[id]["position"]):
			continue
		var dist := pos.distance_squared_to(placed_structures[id]["position"])
		if dist < nearest_dist:
			nearest_dist = dist
			nearest_id = id
	return nearest_id

## The nearest placed home (a HOUSE structure that can be taken apart) to `pos` that is not in `exclude`, or NO_ID. Used by the
## standing "demolish homes" task.
func get_nearest_home(pos: Vector3, exclude: Dictionary = {}) -> String:
	var nearest_id := NO_ID
	var nearest_dist := INF
	var now := Time.get_ticks_msec() / 1000.0
	for id in placed_structures.keys():
		if exclude.get(id, 0.0) > now or not can_demolish(id):
			continue
		var structure_index: int = placed_structures[id]["structure_index"]
		if structure_index < 0 or structure_index >= structures.size():
			continue
		if structures[structure_index].gatherable or structures[structure_index].type != Structure.Type.HOUSE:
			continue
		var dist := pos.distance_squared_to(placed_structures[id]["position"])
		if dist < nearest_dist:
			nearest_dist = dist
			nearest_id = id
	return nearest_id

# Removes a fully-gathered structure (per design: chopping is permanent,
# player must replant). Its cell turns back into ground.
func gather_resource_at(id: String, burnt := false) -> void:
	if not placed_structures.has(id):
		return
	var structure_index: int = placed_structures[id]["structure_index"]
	if structure_index < 0 or structure_index >= structures.size():
		return
	if not structures[structure_index].gatherable:
		return

	clear_chop_progress(id)
	remove_structure_instance(id, burnt)
	_net("remove", [id, burnt])

# Pulls the mesh (and its transform inside the scene) out of the PackedScene assigned for a resource type
func _get_prop_visual(resource_type: String) -> Dictionary:
	if _prop_visuals.has(resource_type):
		return _prop_visuals[resource_type]
	var result := {}
	var scene: PackedScene = resource_prop_meshes.get(resource_type)
	if scene != null:
		var root := scene.instantiate()
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi == null:
			var found := root.find_children("*", "MeshInstance3D", true, false)
			if not found.is_empty():
				mi = found[0]
		if mi != null and mi.mesh != null:
			var xform := mi.transform
			var p := mi.get_parent()
			while p is Node3D and p != root:
				xform = (p as Node3D).transform * xform
				p = p.get_parent()
			result = {"mesh": mi.mesh, "xform": xform}
			# A collider authored in the scene (e.g. the cylinder in log.tscn) wins over a hull computed from the mesh
			var shapes := root.find_children("*", "CollisionShape3D", true, false)
			if not shapes.is_empty() and (shapes[0] as CollisionShape3D).shape != null:
				var cs := shapes[0] as CollisionShape3D
				var shape_xform := cs.transform
				var sp := cs.get_parent()
				while sp is Node3D and sp != root:
					shape_xform = (sp as Node3D).transform * shape_xform
					sp = sp.get_parent()
				result["shape"] = cs.shape
				result["shape_xform"] = shape_xform
		else:
			push_warning("Builder: resource_prop_meshes[%s] has no MeshInstance3D -- using the placeholder sphere." % resource_type)
		root.free()
	_prop_visuals[resource_type] = result
	return result

# Picks one fruit off a bush: it lets go from where it hung and is returned as a loose prop (null if the bush is bare),
# ready for the picker to grab -- the player with E, a citizen's fruit run.
func pick_bush_fruit(bush: FruitBush) -> ResourceProp:
	if bush == null or not is_instance_valid(bush) or bush.structure == null:
		return null
	var spot := bush.take_fruit()
	if spot == Vector3.INF:
		return null
	_net("bush_fruits", [String(bush.get_path()), bush.fruits_left()])
	spawn_resource_prop(spot, bush.structure.secondary_resource_type, 1, true)
	return get_node_or_null(NodePath("Prop_%d" % _prop_counter)) as ResourceProp

# The nearest bush with fruit on it within `max_dist` (a 3D sphere, height counts) of a position, or null.
# `citizen` (optional): bushes the policies forbid that citizen to pick from are skipped
func nearest_pickable_bush(pos: Vector3, max_dist: float, citizen: Node = null) -> FruitBush:
	var best: FruitBush = null
	var best_d := max_dist * max_dist
	for node in get_tree().get_nodes_in_group("fruit_bush"):
		var bush := node as FruitBush
		if bush == null or bush.is_depleted():
			continue
		var d := pos.distance_squared_to(bush.global_position)
		if d >= best_d:
			continue # (the distance first: the permission check below walks every policy)
		if citizen != null and not PolicyEngine.is_permitted(citizen, Action.Activity.PICK_FRUIT, bush.global_position):
			continue
		best_d = d
		best = bush
	return best

# The bush with fruit under the mouse and within `max_dist` of a position (same 3D reach test as nearest_pickable_bush), or null.
# Resolved through the same physics pick as trees (pick_object_at), so a nearer object hides a bush behind it.
func pick_bush_at(screen_pos: Vector2, pos: Vector3, max_dist: float) -> FruitBush:
	var picked_id := pick_object_at(screen_pos)
	if picked_id == NO_ID:
		return null
	for node in get_tree().get_nodes_in_group("fruit_bush"):
		var bush := node as FruitBush
		if bush == null or bush.is_depleted():
			continue
		if pos.distance_to(bush.global_position) > max_dist:
			continue
		var registered: Node = bush
		while registered != null and not _object_ids.has(registered):
			registered = registered.get_parent()
		if registered != null and _object_ids[registered] == picked_id:
			return bush
	return null

func spawn_resource_prop(world_pos: Vector3, resource_type: String, amount: int = 1, exact := false) -> void:
	spawn_single_prop(world_pos, resource_type, amount, exact)


func spawn_single_prop(world_pos: Vector3, resource_type: String, amount: int = 1, exact := false) -> ResourceProp:
	if resource_type == "" or amount <= 0:
		return null
	_prop_counter += 1
	# exact: appear precisely at world_pos (a fruit letting go of its branch) instead of scattered around it just above the ground
	var pos := world_pos if exact else world_pos + Vector3(randf_range(-0.4, 0.4), RESOURCE_SPAWN_HEIGHT, randf_range(-0.4, 0.4))
	if not exact and stacked_resource_types.has(resource_type):
		# Logs now collide with the trunk they came from: start them in a ring just outside it, not inside it
		var angle := randf() * TAU
		var ring := randf_range(0.9, 1.4)
		pos = world_pos + Vector3(cos(angle) * ring, RESOURCE_SPAWN_HEIGHT, sin(angle) * ring)
	var rot := Vector3(randf_range(0, TAU), randf_range(0, TAU), randf_range(0, TAU))
	var prop_name := "Prop_%d" % _prop_counter
	var prop := _create_prop(prop_name, resource_type, amount, pos, rot, false)
	_net("prop_spawn", [prop_name, resource_type, amount, pos, rot])
	return prop

# Builds one log / fruit. `puppet` = a client's copy of a prop the server simulates: it is moved by the server's
# updates and only reports shoves (see resource_prop.gd).
func _create_prop(prop_name: String, resource_type: String, amount: int, pos: Vector3, rot: Vector3, puppet: bool) -> ResourceProp:
	if puppet: # if this client later becomes the host, its new props must not reuse the old host's names
		_prop_counter = maxi(_prop_counter, int(prop_name.get_slice("_", 1)))
	if get_node_or_null(NodePath(prop_name)) != null:
		return get_node_or_null(NodePath(prop_name)) as ResourceProp # already there (a late joiner's catch-up can repeat an event)
	var scene: PackedScene = resource_prop_scenes.get(resource_type)
	if scene != null:
		var scene_prop := scene.instantiate() as ResourceProp
		if scene_prop != null:
			_finish_prop(scene_prop, prop_name, resource_type, amount, pos, rot, puppet)
			return scene_prop
		push_warning("Builder: resource_prop_scenes[%s] is not a RigidBody3D with resource_prop.gd -- using the fallback." % resource_type)
	var prop := ResourceProp.new() # a RigidBody3D that already carries resource_prop.gd
	prop.mass = RESOURCE_PROP_MASS
	prop.collision_layer = SMALL_PROP_LAYER
	if not stacked_resource_types.has(resource_type):
		# Small props (fruit) collide with the ground and other props, never with players or citizens.
		prop.collision_mask = 1 | SMALL_PROP_LAYER
	else:
		# Logs collide only with ground (1), never with other logs/props (32), gatherables (2), players, or citizens.
		prop.collision_mask = 1

	var mesh_instance := MeshInstance3D.new()
	var collider := CollisionShape3D.new()
	var visual := _get_prop_visual(resource_type)
	var mesh: Mesh = visual.get("mesh")
	if mesh != null:
		mesh_instance.mesh = mesh
		mesh_instance.transform = visual["xform"]
		if visual.has("shape"):
			collider.shape = visual["shape"]
			collider.transform = visual["shape_xform"]
		else:
			if not _prop_shapes.has(resource_type):
				_prop_shapes[resource_type] = mesh.create_convex_shape(true, true)
			collider.shape = _prop_shapes[resource_type]
			collider.transform = visual["xform"]
	else:
		var sphere := SphereMesh.new()
		sphere.radius = 0.15
		sphere.height = 0.3
		mesh_instance.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.85, 0.25, 0.2) if resource_type == "food" else Color(0.7, 0.7, 0.7)
		mesh_instance.set_surface_override_material(0, mat)
		var ball := SphereShape3D.new() # fits the sphere mesh above
		ball.radius = 0.15
		collider.shape = ball
	prop.add_child(mesh_instance)
	prop.add_child(collider)
	_finish_prop(prop, prop_name, resource_type, amount, pos, rot, puppet)
	return prop

# Names, tags and places a freshly built prop (from a scene or from code) and drops it into the world
func _finish_prop(prop: ResourceProp, prop_name: String, resource_type: String, amount: int, pos: Vector3, rot: Vector3, puppet: bool) -> void:
	prop.name = prop_name
	prop.is_puppet = puppet # must be set before it enters the tree
	prop.add_to_group("resource_prop")
	prop.set_meta("resource_type", resource_type)
	prop.set_meta("amount", amount)
	prop.set_meta("builder", self)

	add_child(prop)
	prop.global_position = pos
	prop.rotation = rot

# --- Construction pipeline ------------------------------------------
# A site shows the construction item in its cell until builders finish it, then the cell becomes
# the real structure's item.

func _start_construction(cell: Vector3i, rotation_y: float, structure_index: int) -> void:
	var site := ConstructionSite.new()
	site.id = "c_%d_%d_%d" % [cell.x, cell.y, cell.z] # from the cell, so clients agree with the server
	site.position = cell_to_world(cell)
	site.rotation_y = rotation_y
	site.structure_index = structure_index
	construction_sites[site.id] = site
	_site_cells[cell] = site.id

	var prev_item := GridMap.INVALID_CELL_ITEM
	var prev_orientation := 0
	var ground_cell := Vector3i(cell.x, cell.y - 1, cell.z) # the ground tile this structure will stand on
	if ground != null:
		prev_item = ground.get_cell_item(ground_cell)
		prev_orientation = ground.get_cell_item_orientation(ground_cell)
		if _construction_item != GridMap.INVALID_CELL_ITEM:
			ground.set_cell_item(ground_cell, _construction_item, _orientation_for(rotation_y))

	var bar: ProgressIndicator3D = progress_indicator_scene.instantiate()
	add_child(bar)
	bar.position = site.position + Vector3(0, GHOST_BAR_HEIGHT, 0)
	bar.bar_color = Color(0.6, 0.6, 0.65)
	bar.set_progress(0.0)

	construction_visuals[site.id] = {"bar": bar, "cell": cell, "ground_cell": ground_cell, "prev_item": prev_item, "prev_orientation": prev_orientation}

func _process_construction(delta: float) -> void:
	if Globals.online_client:
		return # the server runs construction; progress arrives as "site_state" (see world_sync.gd)
	if construction_sites.is_empty():
		return

	var completed_ids: Array[String] = []

	for id in construction_sites.keys():
		var site: ConstructionSite = construction_sites[id]
		var structure := structures[site.structure_index]

		if not _resources_fully_committed(site, structure):
			_absorb_loose_site_resources(id, site, structure)
		var fully_committed := _resources_fully_committed(site, structure)
		if construction_visuals.has(id):
			var bar: ProgressIndicator3D = construction_visuals[id]["bar"]
			if fully_committed:
				bar.set_bar_color(Color(0.6, 0.6, 0.65)) # neutral grey-blue -- resourced
			else:
				bar.set_bar_color(Color(0.85, 0.35, 0.25)) # stalled -- missing resources
			bar.set_status_text(_site_status_text(site))

		if not fully_committed:
			continue # waiting for material deliveries -- builders stand by, no progress yet

		if site.assigned_builders.is_empty():
			continue # no labor assigned yet -- nothing progresses on its own

		var builders_in_range := _builder_labor_in_range(site)
		if builders_in_range <= 0.0:
			continue # assigned, but nobody has physically arrived yet

		var labor := builders_in_range * delta
		site.progress = clamp(site.progress + labor / max(structure.build_time, 0.01), 0.0, 1.0)

		if construction_visuals.has(id):
			construction_visuals[id]["bar"].set_progress(site.progress)

		if site.is_complete():
			completed_ids.append(id)

	for id in completed_ids:
		_complete_construction(id)

const BUILD_LABOR_REACH := 2.0 # how close a citizen builder must stand to contribute labor
const SITE_DELIVERY_REACH := 3.5 # how close (flat) a carrier or loose prop may be to a site's centre to deliver materials
const PLAYER_WORK_REACH := 8.0 # how far (flat) from the player a tree / construction site may be to gather or build it
const PLAYER_BUILDER_ID := "player_builder" # id the player registers under in ConstructionSite.assigned_builders (can't collide with 6-digit citizen ids)

## Total labor of the assigned builders standing at the site: 1.0 each, scaled up for a job leader (PolicyEngine.LEADER_WORK_MULTIPLIER).
func _builder_labor_in_range(site: ConstructionSite) -> float:
	var count := 0.0
	for builder_id in site.assigned_builders:
		var node: Node3D = null
		if builder_id == PLAYER_BUILDER_ID:
			node = Globals.player
		elif builder_id.begins_with("player_") and Globals.network != null:
			# online: "player_<peer id>" is that client's avatar on the server
			node = Globals.network.find_avatar(int(builder_id.trim_prefix("player_")))
		else:
			for c in citizens:
				if is_instance_valid(c) and c.data != null and c.data.id == builder_id:
					node = c
					break
		if node == null or not is_instance_valid(node):
			continue
		var reach := PLAYER_WORK_REACH if builder_id.begins_with("player_") else BUILD_LABOR_REACH
		if node.global_position.distance_squared_to(site.position) <= reach * reach:
			count += PolicyEngine.LEADER_WORK_MULTIPLIER if PolicyEngine.is_job_leader(node) else 1.0
	return count

func get_site_missing_resource(site_id: String) -> String:
	if not construction_sites.has(site_id):
		return ""
	var site: ConstructionSite = construction_sites[site_id]
	if site.structure_index < 0 or site.structure_index >= structures.size():
		return ""
	var structure: Structure = structures[site.structure_index]
	for resource_type in structure.build_cost:
		if int(site.resources_committed.get(resource_type, 0)) < int(structure.build_cost[resource_type]):
			return String(resource_type)
	return ""

## Nearest grabbable ResourceProp of `resource_type` anywhere in the world (loose on the ground or in a stockpile).
func get_available_resource_prop(resource_type: String, from: Vector3, ignored: Dictionary = {}) -> ResourceProp:
	var now_sec := Time.get_ticks_msec() / 1000.0
	var props: Array[ResourceProp] = []
	for node in get_tree().get_nodes_in_group("resource_prop"):
		var prop := node as ResourceProp
		if prop == null or not prop.can_be_grabbed():
			continue
		if String(prop.get_meta("resource_type", "")) != resource_type:
			continue
		if now_sec < float(ignored.get(prop.get_instance_id(), 0.0)):
			continue
		props.append(prop)
	props.sort_custom(func(a: ResourceProp, b: ResourceProp) -> bool:
		return a.global_position.distance_squared_to(from) < b.global_position.distance_squared_to(from)
	)
	return props[0] if not props.is_empty() else null

func _absorb_loose_site_resources(site_id: String, site: ConstructionSite, structure: Structure) -> void:
	if structure.build_cost.is_empty():
		return
	for node in get_tree().get_nodes_in_group("resource_prop"):
		var prop := node as ResourceProp
		if prop == null or prop.collected or prop.held or prop.is_puppet or prop.in_pile or not prop.is_settled():
			continue
		var resource_type := String(prop.get_meta("resource_type", ""))
		if not structure.build_cost.has(resource_type):
			continue
		if int(site.resources_committed.get(resource_type, 0)) >= int(structure.build_cost[resource_type]):
			continue
		if prop.global_position.distance_to(site.position) <= SITE_DELIVERY_REACH:
			deliver_site_resource(site_id, resource_type, prop, true)

func deliver_site_resource(site_id: String, resource_type: String, prop: ResourceProp, allow_loose: bool = false) -> bool:
	if Globals.online_client or prop == null or not is_instance_valid(prop) or prop.collected or prop.is_puppet:
		return false
	if not allow_loose and not prop.held:
		return false
	if String(prop.get_meta("resource_type", "")) != resource_type:
		return false
	if not construction_sites.has(site_id):
		return false
	var site: ConstructionSite = construction_sites[site_id]
	if site.structure_index < 0 or site.structure_index >= structures.size():
		return false
	var structure: Structure = structures[site.structure_index]
	if not structure.build_cost.has(resource_type):
		return false
	var amount := int(prop.get_meta("amount", 1))
	var needed := int(structure.build_cost[resource_type]) - int(site.resources_committed.get(resource_type, 0))
	if amount <= 0 or amount > needed:
		return false
	site.resources_committed[resource_type] = int(site.resources_committed.get(resource_type, 0)) + amount
	_net("prop_consume", [String(prop.name)])
	prop.consume()
	var resourced := _resources_fully_committed(site, structure)
	if construction_visuals.has(site_id):
		var bar: ProgressIndicator3D = construction_visuals[site_id]["bar"]
		bar.set_bar_color(Color(0.6, 0.6, 0.65) if resourced else Color(0.85, 0.35, 0.25))
		bar.set_status_text(_site_status_text(site))
	_net("site_state", [site_id, site.progress, resourced, site.resources_committed.duplicate()])
	return true

# Text over a site's bar while it still lacks materials, e.g. "2/5 logs" (committed / needed); "" once fully supplied
func _site_status_text(site: ConstructionSite) -> String:
	var structure := structures[site.structure_index]
	for resource_type in structure.build_cost.keys():
		var needed: int = structure.build_cost[resource_type]
		var committed: int = site.resources_committed.get(resource_type, 0)
		if committed < needed:
			var label := "logs" if String(resource_type) == "wood" else String(resource_type)
			return "%d/%d %s" % [committed, needed, label]
	return ""

func _resources_fully_committed(site: ConstructionSite, structure: Structure) -> bool:
	for resource_type in structure.build_cost.keys():
		var needed: int = structure.build_cost[resource_type]
		var committed: int = site.resources_committed.get(resource_type, 0)
		if committed < needed:
			return false
	return true

func _complete_construction(id: String) -> void:
	_stop_fire(id)
	_net("site_complete", [id])
	var site: ConstructionSite = construction_sites[id]
	var visual: Dictionary = construction_visuals.get(id, {})
	var cell: Vector3i = visual.get("cell", world_to_cell(site.position))

	construction_sites.erase(id)
	_site_cells.erase(cell)
	_restore_ground(visual)
	_clear_construction_visual(id)
	_place_structure(site.structure_index, cell, site.rotation_y)

	Audio.play(SFX_PLACE, -20)

# Demolishing a site gives its ground tile back
func _cancel_construction(id: String, burnt := false) -> void:
	_stop_fire(id)
	clear_demolish(id)
	if not construction_sites.has(id):
		return
	var site: ConstructionSite = construction_sites[id]
	var ruin_pos := site.position
	var ruin_yaw := site.rotation_y
	var visual: Dictionary = construction_visuals.get(id, {})
	if visual.has("cell"):
		_site_cells.erase(visual["cell"])
	_restore_ground(visual)
	construction_sites.erase(id)
	_clear_construction_visual(id)
	if burnt:
		var ruin_kind := "hay_shelter" if (site.structure_index >= 0 and site.structure_index < structures.size() and structures[site.structure_index].item_name == "hay_shelter") else "hut"
		_spawn_burnt_ruin(Transform3D(Basis(Vector3.UP, ruin_yaw), ruin_pos), ruin_kind)

# Puts the ground tile back to what it was before the construction tile replaced it
func _restore_ground(visual: Dictionary) -> void:
	if ground == null or not visual.has("ground_cell"):
		return
	ground.set_cell_item(visual["ground_cell"], visual["prev_item"], visual["prev_orientation"])

# Finds the nearest active construction site to a world position.
# `citizen` (optional): sites the policies forbid that citizen to build on are skipped
# `target_item_name` (optional): only consider construction sites matching this structure item_name
func get_nearest_construction_site(pos: Vector3, citizen: Node = null, target_item_name: String = "") -> String:
	var nearest_id := NO_ID
	var nearest_dist := INF

	for id in construction_sites.keys():
		var site: ConstructionSite = construction_sites[id]
		if target_item_name != "":
			if site.structure_index < 0 or site.structure_index >= structures.size():
				continue
			if structures[site.structure_index].item_name != target_item_name:
				continue
		if citizen != null and not PolicyEngine.is_permitted(citizen, Action.Activity.BUILD, site.position):
			continue
		var dist = pos.distance_squared_to(site.position)
		if dist < nearest_dist:
			nearest_dist = dist
			nearest_id = id

	return nearest_id

## Height (m) above a construction site's floor that counts as part of the site when working out its on-screen region,
## so aiming at the upper part of a half-built hut still counts.
@export var site_pick_height := 8.0
## Extra pixels around a site's on-screen region in which the crosshair / cursor still counts as over it.
@export var site_pick_padding_px := 24.0

## The on-screen region (viewport pixels) covered by a construction site: the bounding rectangle of its cell, from the floor
## up to site_pick_height, projected through the camera. An empty Rect2 if the site is behind the camera.
func site_screen_rect(site_id: String) -> Rect2:
	if view_camera == null or world == null or not construction_sites.has(site_id):
		return Rect2()
	var centre: Vector3 = construction_sites[site_id].position
	var half := world.cell_size.x * 0.5
	var min_p := Vector2(INF, INF)
	var max_p := Vector2(-INF, -INF)
	var any := false
	for dx in [-half, half]:
		for dz in [-half, half]:
			for h in [0.0, site_pick_height]:
				var p := centre + Vector3(dx, h, dz)
				if view_camera.is_position_behind(p):
					continue
				var s := view_camera.unproject_position(p)
				min_p = min_p.min(s)
				max_p = max_p.max(s)
				any = true
	if not any:
		return Rect2()
	return Rect2(min_p, max_p - min_p).grow(site_pick_padding_px)

var _outline_stand_in: Node3D = null

## A node HoverOutline can outline for a construction site or a placed building. Scene buildings are their own node;
## GridMap cells have none, so one invisible stand-in carrying the cell's mesh is kept for the cell last asked about.
func outline_target(id: String) -> Node3D:
	var grid: GridMap = world
	var cell: Vector3i
	if construction_visuals.has(id):
		grid = ground
		cell = construction_visuals[id]["ground_cell"]
	elif placed_structures.has(id):
		if placed_structures[id].has("scene_instance"):
			return placed_structures[id]["scene_instance"]
		cell = placed_structures[id]["cell"]
	else:
		return null
	if grid == null or grid.get_cell_item(cell) == GridMap.INVALID_CELL_ITEM:
		return null
	var item := grid.get_cell_item(cell)
	var key := "%s|%d" % [id, item]
	if is_instance_valid(_outline_stand_in):
		if _outline_stand_in.get_meta("key") == key:
			return _outline_stand_in
		_outline_stand_in.queue_free()
	var mesh := MeshInstance3D.new()
	mesh.mesh = grid.mesh_library.get_item_mesh(item)
	mesh.layers = 0 # the GridMap already draws it
	_outline_stand_in = Node3D.new()
	_outline_stand_in.set_meta("key", key)
	_outline_stand_in.add_child(mesh)
	add_child(_outline_stand_in)
	var cell_transform := Transform3D(grid.get_cell_item_basis(cell).scaled(Vector3.ONE * grid.cell_scale), grid.map_to_local(cell))
	mesh.global_transform = grid.global_transform * cell_transform * grid.mesh_library.get_item_mesh_transform(item)
	return _outline_stand_in

## True while a screen point (the crosshair, or the mouse cursor) is over a construction site's on-screen region
func screen_point_over_site(site_id: String, screen_pos: Vector2) -> bool:
	var rect := site_screen_rect(site_id)
	return rect.has_area() and rect.has_point(screen_pos)

## The construction site whose on-screen region contains screen_pos and whose cell is within `reach` (flat) of `from_pos`;
## the nearest to the camera if several overlap. NO_ID if none. Replaces a physics ray + ground-point match for sites.
func pick_site_in_screen(screen_pos: Vector2, from_pos: Vector3, reach: float) -> String:
	if view_camera == null:
		return NO_ID
	var best := NO_ID
	var best_dist := INF
	for id in construction_sites.keys():
		var site_pos: Vector3 = construction_sites[id].position
		if site_pos.distance_to(from_pos) > reach:
			continue
		if not screen_point_over_site(id, screen_pos):
			continue
		var d := view_camera.global_position.distance_to(site_pos)
		if d < best_dist:
			best_dist = d
			best = id
	return best

func assign_builder_to_site(citizen_id: String, site_id: String) -> bool:
	if Globals.online_client and citizen_id == PLAYER_BUILDER_ID:
		Globals.world_sync.req_assign_builder(site_id) # the server keeps the list of builders
		return construction_sites.has(site_id)
	if not construction_sites.has(site_id):
		return false
	release_builder(citizen_id)
	var site: ConstructionSite = construction_sites[site_id]
	if not citizen_id in site.assigned_builders:
		site.assigned_builders.append(citizen_id)
	return true

func release_builder(citizen_id: String) -> void:
	if Globals.online_client and citizen_id == PLAYER_BUILDER_ID:
		Globals.world_sync.req_release_builder()
		return
	for site in construction_sites.values():
		site.assigned_builders.erase(citizen_id)

# Called from citizen.gd's _exit_tree() when a citizen is freed: drops them from `citizens`, from
# any site's assigned_builders, from housing and from any workplace payroll.
func release_citizen(citizen_id: String) -> void:
	release_builder(citizen_id)
	release_housing(citizen_id)
	for instance in buildings.values():
		instance.workers.erase(citizen_id)
	for i in range(citizens.size() - 1, -1, -1):
		var c = citizens[i]
		if not is_instance_valid(c) or (c.data != null and c.data.id == citizen_id):
			citizens.remove_at(i)

# --- Construction & gather progress visuals --------------------------------

# Frees a site's progress bar (the cell itself is handled by the caller)
func _clear_construction_visual(id: String) -> void:
	if not construction_visuals.has(id):
		return
	construction_visuals[id]["bar"].queue_free()
	construction_visuals.erase(id)

func update_gather_progress(id: String, progress01: float) -> void:
	if not gather_visuals.has(id):
		var indicator_scene: PackedScene = demolish_ring_scene if demolish_ring_scene != null else progress_indicator_scene
		if indicator_scene == null:
			return
		var indicator := indicator_scene.instantiate() as Node3D
		add_child(indicator)
		var pos = get_structure_position(id)
		# Trees differ in height: float the indicator at the tree's own anchor (see Gatherable.progress_anchor)
		var node = placed_structures[id].get("node") if placed_structures.has(id) else null
		if node is Gatherable and is_instance_valid(node):
			indicator.global_position = node.get_progress_position()
		else:
			indicator.global_position = pos + Vector3(0, GATHER_BAR_HEIGHT, 0)
		if indicator is ProgressIndicator3D:
			indicator.bar_color = Color(1.0, 0.8, 0.3, 1.0)
		gather_visuals[id] = indicator
	gather_visuals[id].set_progress(progress01)
	# Whatever is being worked on reacts to the progress (a bush lets go of one fruit per share, see FruitBush.on_gather_progress)
	var worked = placed_structures[id].get("node") if placed_structures.has(id) else null
	if worked is Gatherable and is_instance_valid(worked):
		worked.on_gather_progress(progress01)

func clear_gather_progress(id: String) -> void:
	if not gather_visuals.has(id):
		return
	gather_visuals[id].queue_free()
	gather_visuals.erase(id)

## The progress indicator over a stump being cleared (Citizen._update_clearing_stump); keyed by the stump's instance id
func update_stump_progress(stump: Node3D, progress01: float) -> void:
	if not is_instance_valid(stump):
		return
	var key := "stump_%d" % stump.get_instance_id()
	if not gather_visuals.has(key):
		var indicator_scene: PackedScene = demolish_ring_scene if demolish_ring_scene != null else progress_indicator_scene
		if indicator_scene == null:
			return
		var indicator := indicator_scene.instantiate() as Node3D
		add_child(indicator)
		indicator.global_position = stump.global_position + Vector3(0.0, GATHER_BAR_HEIGHT * 0.5, 0.0)
		if indicator is ProgressIndicator3D:
			indicator.bar_color = Color(1.0, 0.8, 0.3, 1.0)
		gather_visuals[key] = indicator
	gather_visuals[key].set_progress(progress01)

func clear_stump_progress(stump: Node3D) -> void:
	if is_instance_valid(stump):
		clear_gather_progress("stump_%d" % stump.get_instance_id())

# --- Chop progress (persisted) ---------------------------------------------

## Whether this id is an easy resource, harvested by a single click instead of strikes (Gatherable.harvests_on_click)
func is_click_harvest(id: String) -> bool:
	if not placed_structures.has(id):
		return false
	var node = placed_structures[id].get("node")
	return is_instance_valid(node) and node is Gatherable and node.harvests_on_click()

func add_chop_progress(id: String, amount: float, picking := false, yield_resources := true) -> Dictionary:
	if Globals.online_client:
		# The server does the chopping: send it what we put in; the result (tree gone, hunger bonus) comes back
		if placed_structures.has(id):
			Globals.world_sync.client_chop(id, amount)
		return {"completed": false, "hunger_bonus": 0.0}
	if not placed_structures.has(id):
		return {"completed": false, "hunger_bonus": 0.0}
	var structure_index: int = placed_structures[id]["structure_index"]
	if structure_index < 0 or structure_index >= structures.size():
		return {"completed": false, "hunger_bonus": 0.0}
	var structure = structures[structure_index]
	if not structure.gatherable:
		return {"completed": false, "hunger_bonus": 0.0}

	# A bush isn't chopped by citizens: each full gather_time of work (picking = true) picks ONE fruit, no progress bar, and the
	# bush stays. The player (picking = false) chops it down like a tree.
	var bush = placed_structures[id].get("node")
	if bush is Gatherable and is_instance_valid(bush) and bush.regrows_in_place() and bush.is_depleted():
		return {"completed": false, "hunger_bonus": 0.0}
	if picking and bush is Gatherable and is_instance_valid(bush) and bush.is_pick_only():
		var picked: float = gather_progress.get(id, 0.0) + amount
		if picked < 1.0:
			gather_progress[id] = picked
			_gather_touched[id] = Time.get_ticks_msec()
			return {"completed": false, "hunger_bonus": 0.0}
		gather_progress.erase(id)
		_gather_touched.erase(id)
		pick_bush_fruit(bush)
		return {"completed": true, "hunger_bonus": 0.0}

	var previous_progress: float = gather_progress.get(id, 0.0)
	var progress = clamp(previous_progress + amount, 0.0, 1.0)
	gather_progress[id] = progress
	_gather_touched[id] = Time.get_ticks_msec()
	update_gather_progress(id, progress)
	if Globals.hosting_world and Globals.world_sync != null:
		Globals.world_sync.server_chop_progress(id, progress)

	var reward_progress: float = maxf(_gather_reward_progress.get(id, previous_progress), previous_progress)
	var reward_end := maxf(reward_progress, progress)
	if yield_resources:
		_spawn_incremental_resource_props(id, structure, reward_progress, reward_end)
	_gather_reward_progress[id] = reward_end

	if progress >= 1.0:
		var hunger_bonus := 0.0
		if yield_resources and randf() < structure.food_chance:
			hunger_bonus = structure.food_hunger_bonus
		gather_resource_at(id, not yield_resources)
		return {"completed": true, "hunger_bonus": hunger_bonus}
	return {"completed": false, "hunger_bonus": 0.0}

# What one tree drops, rolled the first time it is chopped and kept until it is gone (a fruit tree: 1-2 logs and a few fruit)
func _get_rolled_yields(id: String, structure: Structure) -> Dictionary:
	if not _rolled_yields.has(id):
		_rolled_yields[id] = {"primary": structure.roll_yield(), "secondary": structure.roll_secondary_yield()}
	return _rolled_yields[id]

func _spawn_incremental_resource_props(id: String, structure: Structure, prev_progress: float, new_progress: float) -> void:
	var world_pos = get_structure_position(id)
	# Fruit hanging on the tree drops from where it hung instead of new fruit appearing below it
	var worked = placed_structures[id].get("node") if placed_structures.has(id) else null
	if worked is Gatherable and is_instance_valid(worked) and worked.has_hanging_drops() and structure.secondary_resource_type != "":
		for spot in worked.take_hanging_drops(prev_progress, new_progress):
			spawn_resource_prop(spot, structure.secondary_resource_type, 1, true)
		_spawn_units_between(world_pos, structure.resource_type, _get_rolled_yields(id, structure)["primary"], prev_progress, new_progress)
		return
	var yields := _get_rolled_yields(id, structure)
	_spawn_units_between(world_pos, structure.resource_type, yields["primary"], prev_progress, new_progress)
	_spawn_units_between(world_pos, structure.secondary_resource_type, yields["secondary"], prev_progress, new_progress)

# One prop per whole unit of `total` that the chop progress passes on its way from prev to new
func _spawn_units_between(world_pos: Vector3, resource_type: String, total: int, prev_progress: float, new_progress: float) -> void:
	if resource_type == "" or total <= 0:
		return
	var prev_units := floori(prev_progress * total)
	var new_units := floori(new_progress * total)
	for i in range(new_units - prev_units):
		spawn_resource_prop(world_pos, resource_type, 1)

func clear_chop_progress(id: String) -> void:
	gather_progress.erase(id)
	_gather_touched.erase(id)
	_gather_reward_progress.erase(id)
	_rolled_yields.erase(id)
	clear_gather_progress(id)

func _decay_gather_progress(delta: float) -> void:
	if Globals.online_client or gather_progress.is_empty():
		_gather_decay_elapsed = 0.0
		return
	_gather_decay_elapsed += delta
	if _gather_decay_elapsed < RECOVERY_UPDATE_INTERVAL:
		return
	var recovery_delta := _gather_decay_elapsed
	_gather_decay_elapsed = 0.0
	var now := Time.get_ticks_msec()
	for id in gather_progress.keys():
		if is_burning(id):
			continue
		var progress: float = gather_progress[id]
		if progress >= 0.5 or now - int(_gather_touched.get(id, now)) < GATHER_RECOVERY_DELAY_MS:
			continue
		progress = maxf(progress - recovery_delta * GATHER_RECOVERY_RATE, 0.0)
		if progress <= 0.0:
			gather_progress.erase(id)
			_gather_touched.erase(id)
			clear_gather_progress(id)
		else:
			gather_progress[id] = progress
			update_gather_progress(id, progress)
		if Globals.hosting_world and Globals.world_sync != null:
			Globals.world_sync.server_chop_progress(id, progress)

# Distance-gates every active progress bar against the player each frame
func _update_progress_bar_visibility(delta: float) -> void:
	_progress_visibility_timer -= delta
	if _progress_visibility_timer > 0.0:
		return
	_progress_visibility_timer = 0.1
	if not Globals.player:
		return
	var player_pos = Globals.player.global_position
	var visible_distance_squared := PROGRESS_BAR_VISIBLE_DISTANCE * PROGRESS_BAR_VISIBLE_DISTANCE

	for visual in construction_visuals.values():
		var bar: ProgressIndicator3D = visual["bar"]
		var in_range = bar.global_position.distance_squared_to(player_pos) < visible_distance_squared
		bar.set_visible_in_range(in_range)

	for indicator in gather_visuals.values():
		var in_range = indicator.global_position.distance_squared_to(player_pos) < visible_distance_squared
		if indicator.has_method("set_visible_in_range"):
			indicator.set_visible_in_range(in_range)
