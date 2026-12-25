extends Node
class_name SaveManager

## Saves and loads the game to user://savegame.tres (see SaveData).
##
## Save: press the "save" input action. It opens the pause menu's slot list so the player picks a save file; choosing one
## starts the save. A dialog with a progress bar pops up while the data is gathered a few hundred
## things per frame (so the bar really moves); "Cancel" abandons it at any point. The file is written to a temp file
## first and only swapped in once complete, so a cancelled or failed save never damages the previous one (which is also
## kept as savegame.bak.tres).
## Load: press the "load" input action. The scene restarts clean, then the save is applied on top of the fresh world.
## Only offline: an online client (Globals.online_client, which is every multiplayer web player) can't save or load,
## because the server owns the world. Playing offline, on web or native, works.

const SLOT_COUNT := 5
const INDEX_PATH := "user://save_index.cfg" # remembers which slot was used last
const TEMP_PATH := "user://savegame.tmp.tres"
const CHUNK := 200 # things handled per frame, so the progress bar can update and Cancel can be pressed

## Sanity limits for reading a save. A file that breaks them is treated as damaged (the backup is tried next)
const MAX_FILE_BYTES := 64 * 1024 * 1024
const MAX_STRUCTURES := 50000
const MAX_PROPS := 50000
const MAX_GATHERABLES := 50000
const MAX_ZONE_CELLS := 500000
const MAX_COORD := 10000.0 # nothing real sits further than this from the origin
const MAX_PROP_AMOUNT := 1000
const MAX_TYPE_NAME_LENGTH := 32
const CHECKSUM_SALT := "unruly-few-save-v1-9f3a7c2e"

## Survives reload_current_scene(): tells the fresh scene to apply the save once the Builder has started up
static var _load_pending := false

## The slot (1..SLOT_COUNT) that quick save, load and the save-on-exit use. Slot 1 is the original user://savegame.tres,
## so saves from before slots existed show up there. Static so it survives the scene reload a load triggers.
static var current_slot := 1
static var _slot_restored := false

static func save_path(slot: int) -> String:
	return "user://savegame.tres" if slot == 1 else "user://savegame_%d.tres" % slot

static func backup_path(slot: int) -> String:
	return "user://savegame.bak.tres" if slot == 1 else "user://savegame_%d.bak.tres" % slot

static func slot_exists(slot: int) -> bool:
	return FileAccess.file_exists(save_path(slot)) or FileAccess.file_exists(backup_path(slot))

## Unix time the slot was last written (0 if empty)
static func slot_time(slot: int) -> int:
	for path in [save_path(slot), backup_path(slot)]:
		if FileAccess.file_exists(path):
			return int(FileAccess.get_modified_time(path))
	return 0

static func any_slot_exists() -> bool:
	for slot in range(1, SLOT_COUNT + 1):
		if slot_exists(slot):
			return true
	return false

static func _restore_last_slot() -> void:
	if _slot_restored:
		return
	_slot_restored = true
	var cfg := ConfigFile.new()
	if cfg.load(INDEX_PATH) == OK:
		current_slot = clampi(int(cfg.get_value("save", "last_slot", 1)), 1, SLOT_COUNT)

static func _remember_slot(slot: int) -> void:
	current_slot = slot
	var cfg := ConfigFile.new()
	cfg.set_value("save", "last_slot", slot)
	cfg.save(INDEX_PATH)

@export var dialog: CanvasLayer
@export var title_label: Label
@export var status_label: Label
@export var progress_bar: ProgressBar
@export var cancel_button: Button

var _busy := false
var _world_ready := false # false while a load is still being applied: leaving then must not overwrite the save with a half-built world
var _web_exit_cb: JavaScriptObject # keeps the browser callback alive
var _cancelled := false
var _saved_mouse_mode := Input.MOUSE_MODE_VISIBLE

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("save_manager")
	_restore_last_slot()
	if dialog != null:
		dialog.visible = false
	if cancel_button != null:
		cancel_button.pressed.connect(func(): _cancelled = true)
	_world_ready = not _load_pending
	if _load_pending:
		_load_pending = false
		_apply_saved_game()
	if OS.has_feature("web") and not OS.is_debug_build():
		_hook_web_exit()

# --- Save on leaving (release builds only, never debug) ---------------------------------------------------------

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_on_exit()

## The browser never sends a close request: save when the tab is hidden or the page is left instead
func _hook_web_exit() -> void:
	_web_exit_cb = JavaScriptBridge.create_callback(_on_web_leave)
	JavaScriptBridge.get_interface("document").addEventListener("visibilitychange", _web_exit_cb)
	JavaScriptBridge.get_interface("window").addEventListener("pagehide", _web_exit_cb)

func _on_web_leave(_args: Array) -> void:
	if str(JavaScriptBridge.get_interface("document").visibilityState) == "hidden":
		save_on_exit()

## One quick save with no dialog, all in one go (the game is closing, there is no time for the progress bar).
## Skipped in debug builds, while a save is already running, while a load is still being applied, and online.
func save_on_exit() -> void:
	var b := Globals.builder as Builder
	if OS.is_debug_build() or _busy or not _world_ready or Globals.online_client or Globals.is_game_over or b == null:
		return
	var data := SaveData.new()
	data.save_version = SaveData.CURRENT_VERSION
	data.build_version = str(ProjectSettings.get_setting("application/config/version", ""))
	data.saved_unix_time = int(Time.get_unix_time_from_system())
	_capture_time(data)
	_capture_buildings(b, data)
	_capture_zones(b, data)
	_capture_innovation(data)
	_capture_gatherables(b, data)
	for node in get_tree().get_nodes_in_group("resource_prop"):
		var prop := node as ResourceProp
		if prop != null and not prop.collected and not prop.is_queued_for_deletion():
			data.prop_types.append(String(prop.get_meta("resource_type", "")))
			data.prop_positions.append(prop.global_position)
			data.prop_rotations.append(prop.global_rotation)
			data.prop_amounts.append(int(prop.get_meta("amount", 1)))
	data.checksum = _compute_checksum(data)
	var err := ResourceSaver.save(data, TEMP_PATH)
	if err != OK or not _file_has_content(TEMP_PATH):
		DirAccess.remove_absolute(TEMP_PATH)
		return
	_replace_save_file(current_slot)

func _unhandled_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked():
		return
	if _busy or Globals.online_client:
		return
	if event.is_action_pressed("save"):
		get_viewport().set_input_as_handled()
		var pause_menu := get_tree().get_first_node_in_group("pause_menu")
		if pause_menu != null and pause_menu.has_method("open_save_slots"):
			pause_menu.open_save_slots() # the player chooses a save file first
		else:
			save_game()
	elif event.is_action_pressed("load"):
		get_viewport().set_input_as_handled()
		load_game()

# --- Dialog helpers ------------------------------------------------------------

func _begin(title: String, status: String, cancel_text := "Cancel") -> void:
	_busy = true
	_cancelled = false
	title_label.text = title
	cancel_button.text = cancel_text
	cancel_button.visible = true
	_set_progress(0.0, status)
	_saved_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE # the Cancel button needs a cursor
	dialog.visible = true

func _end() -> void:
	dialog.visible = false
	Input.mouse_mode = _saved_mouse_mode
	_busy = false

func _set_progress(fraction: float, status: String) -> void:
	progress_bar.value = clampf(fraction, 0.0, 1.0) * 100.0
	status_label.text = status

## Shows progress, yields one frame so the dialog redraws, and returns true if the player pressed Cancel/Skip
func _step(fraction: float, status: String) -> bool:
	_set_progress(fraction, status)
	await get_tree().process_frame
	return _cancelled

## A short message in the dialog (no cancel button), then closes it
func _notice(title: String, message: String, seconds := 1.8) -> void:
	_begin(title, message)
	cancel_button.visible = false
	progress_bar.value = 0.0
	await get_tree().create_timer(seconds).timeout
	_end()

# --- Save ----------------------------------------------------------------------

## slot 0 = the current slot (quick save); 1..SLOT_COUNT saves there and makes it the current slot
func save_game(slot := 0) -> void:
	var b := Globals.builder as Builder
	if _busy or b == null or Globals.online_client:
		return
	if slot < 1 or slot > SLOT_COUNT:
		slot = current_slot
	_begin("Saving game", "Buildings...")
	var data := SaveData.new()
	data.save_version = SaveData.CURRENT_VERSION
	data.build_version = str(ProjectSettings.get_setting("application/config/version", ""))
	data.saved_unix_time = int(Time.get_unix_time_from_system())
	_capture_time(data)

	if await _step(0.05, "Buildings..."):
		_end()
		return
	_capture_buildings(b, data)
	_capture_zones(b, data)
	_capture_innovation(data)
	_capture_gatherables(b, data)
	if not await _capture_props(data):
		_end()
		return

	if await _step(0.9, "Writing file..."):
		_end()
		return
	data.checksum = _compute_checksum(data)
	# The write itself is one blocking call: the label above is already on screen when it starts
	var err := ResourceSaver.save(data, TEMP_PATH)
	if err == OK and not _file_has_content(TEMP_PATH):
		err = ERR_FILE_CORRUPT # reported OK but wrote nothing (disk full, web storage quota...)
	if err != OK:
		DirAccess.remove_absolute(TEMP_PATH)
		_end()
		_notice("Save failed", "Could not write the save file (error %d)." % err, 3.0)
		return
	if not _replace_save_file(slot):
		_end()
		_notice("Save failed", "Could not replace the old save file.", 3.0)
		return
	_remember_slot(slot)
	_set_progress(1.0, "Saved")
	cancel_button.visible = false
	await get_tree().create_timer(0.6).timeout
	_end()

## The time of day, so a loaded game is the same hour (and the same light) as when it was saved
func _capture_time(data: SaveData) -> void:
	var cycle := Globals.day_night as DayNightCycle
	if cycle != null:
		data.time_of_day = cycle.time_of_day

## Discoveries known, pooled insight and the current research (ids only: new discoveries added later just start unknown)
func _capture_innovation(data: SaveData) -> void:
	var innovation := Globals.innovation
	if innovation == null:
		return
	data.innovation_saved = true
	data.known_discoveries = innovation.get_known_ids()
	data.insight = innovation.insight
	data.researching_id = innovation.researching.id if innovation.researching != null else ""

func _capture_zones(b: Builder, data: SaveData) -> void:
	data.zones_saved = true
	for type in ZoneMap.zone_types():
		if type == ZoneMap.Type.NONE:
			continue
		for cell in b.zones.cells_of(type):
			data.zone_cells.append(Vector3(cell))
			data.zone_names.append(ZoneMap.item_name(type))

func _capture_buildings(b: Builder, data: SaveData) -> void:
	for id in b.placed_structures:
		var entry: Dictionary = b.placed_structures[id]
		if entry.has("node"):
			continue # free-standing objects (trees) aren't saved yet
		var index: int = entry["structure_index"]
		if index < 0 or index >= b.structures.size() or b.structures[index].item_name == "":
			continue
		data.structure_names.append(b.structures[index].item_name)
		data.structure_positions.append(entry["position"])
		data.structure_yaws.append(entry["rotation_y"])

## Names identify authored world objects across a clean scene reload; only non-full bushes need fruit state.
func _capture_gatherables(b: Builder, data: SaveData) -> void:
	for object_name in b.felled_objects:
		data.felled_object_names.append(object_name)
	for object_name in b.cleared_stumps:
		data.cleared_stump_names.append(object_name)
	for node in get_tree().get_nodes_in_group("fruit_bush"):
		var bush := node as FruitBush
		if bush == null or bush.is_queued_for_deletion():
			continue
		var fruits_left := bush.fruits_left()
		if fruits_left < bush.get_fruit_count():
			data.fruit_bush_names.append(String(bush.name))
			data.fruit_bush_fruits_left.append(fruits_left)
	for node in get_tree().get_nodes_in_group("hay_grass"):
		var hay := node as HayGrass
		if hay == null or hay.is_queued_for_deletion():
			continue
		var stage := hay.get_stage()
		if stage < 2:
			data.hay_grass_names.append(String(hay.name))
			data.hay_grass_stages.append(stage)
	for ruin in b.burnt_ruins:
		var xform: Transform3D = ruin["transform"]
		data.burnt_ruin_kinds.append(String(ruin["kind"]))
		data.burnt_ruin_positions.append(xform.origin)
		data.burnt_ruin_rotations.append(xform.basis.get_euler())

## Loose logs / fruit, a chunk per frame. Returns false if the player cancelled.
func _capture_props(data: SaveData) -> bool:
	var props := get_tree().get_nodes_in_group("resource_prop")
	for i in props.size():
		var prop := props[i] as ResourceProp
		if prop != null and not prop.collected and not prop.is_queued_for_deletion():
			data.prop_types.append(String(prop.get_meta("resource_type", "")))
			data.prop_positions.append(prop.global_position)
			data.prop_rotations.append(prop.global_rotation)
			data.prop_amounts.append(int(prop.get_meta("amount", 1)))
		if i % CHUNK == CHUNK - 1:
			if await _step(0.2 + 0.65 * float(i) / props.size(), "Logs and food... (%d / %d)" % [i + 1, props.size()]):
				return false
	return true

## Swaps the finished temp file in. Returns false (leaving the previous save in place) if a step fails
func _replace_save_file(slot: int) -> bool:
	var save := save_path(slot)
	var backup := backup_path(slot)
	var had_old := FileAccess.file_exists(save)
	if had_old:
		if FileAccess.file_exists(backup):
			DirAccess.remove_absolute(backup)
		if DirAccess.rename_absolute(save, backup) != OK:
			DirAccess.remove_absolute(TEMP_PATH)
			return false
	if DirAccess.rename_absolute(TEMP_PATH, save) != OK:
		if had_old:
			DirAccess.rename_absolute(backup, save) # put the previous save back
		return false
	return true

func _file_has_content(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	return f != null and f.get_length() > 0

# --- Load ----------------------------------------------------------------------

## slot 0 = the current slot (quick load)
func load_game(slot := 0) -> void:
	if _busy or Globals.online_client:
		return
	if slot < 1 or slot > SLOT_COUNT:
		slot = current_slot
	if not slot_exists(slot):
		_notice("Load game", "Slot %d is empty." % slot)
		return
	_remember_slot(slot)
	_load_pending = true
	get_tree().reload_current_scene()

func _read_save() -> SaveData:
	for path in [save_path(current_slot), backup_path(current_slot)]:
		if not FileAccess.file_exists(path):
			continue
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var size := f.get_length()
		f.close()
		if size <= 0 or size > MAX_FILE_BYTES:
			push_warning("SaveManager: %s is empty or too large (%d bytes), skipping it." % [path, size])
			continue
		if not _is_safe_tres(path):
			push_warning("SaveManager: %s failed safety check, skipping it." % path)
			continue
		var data := ResourceLoader.load(path, "Resource", ResourceLoader.CACHE_MODE_IGNORE) as SaveData
		if data != null and _is_sane(data) and _verify_checksum(data):
			return _migrate(data)
		push_warning("SaveManager: %s is damaged, trying the next save." % path)
	return null


## Rejects .tres files that contain scripts, sub-resources, or external resources other than SaveData.
func _is_safe_tres(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var saw_header := false
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty():
			continue
		if not saw_header:
			if not line.begins_with('[gd_resource type="Resource" script_class="SaveData"'):
				return false
			saw_header = true
			continue
		if line.begins_with("[sub_resource"):
			return false
		if line.begins_with("[ext_resource"):
			if not ('type="Script"' in line and 'path="res://scripts/save_data.gd"' in line):
				return false
			continue
		if "script/source" in line or "GDScript" in line or "CSharpScript" in line:
			return false
	return saw_header

## False if the file's shape is wrong: parallel arrays of different lengths, or absurd counts
func _is_sane(d: SaveData) -> bool:
	var s := d.structure_names.size()
	if s > MAX_STRUCTURES or d.structure_positions.size() != s or d.structure_yaws.size() != s:
		return false
	var p := d.prop_types.size()
	if p > MAX_PROPS or d.prop_positions.size() != p or d.prop_rotations.size() != p or d.prop_amounts.size() != p:
		return false
	var f := d.fruit_bush_names.size()
	var h := d.hay_grass_names.size()
	if d.felled_object_names.size() > MAX_GATHERABLES or d.cleared_stump_names.size() > MAX_GATHERABLES or f > MAX_GATHERABLES or d.fruit_bush_fruits_left.size() != f or h > MAX_GATHERABLES or d.hay_grass_stages.size() != h:
		return false
	var br := d.burnt_ruin_kinds.size()
	if br > MAX_GATHERABLES or d.burnt_ruin_positions.size() != br or d.burnt_ruin_rotations.size() != br:
		return false
	var z := d.zone_cells.size()
	return z <= MAX_ZONE_CELLS and d.zone_names.size() == z

static func _qs(s: String) -> String:
	return "%d:%s" % [s.length(), s]

static func _qf(v: float) -> String:
	if not is_finite(v):
		return "nan"
	return str(roundi(clampf(v, -100000.0, 100000.0) * 10000.0))

static func _qv(v: Vector3) -> String:
	return "%s,%s,%s" % [_qf(v.x), _qf(v.y), _qf(v.z)]

static func _compute_checksum(d: SaveData) -> String:
	var parts: PackedStringArray = [
		str(d.save_version),
		str(d.saved_unix_time),
		_qs(d.build_version),
		_qf(d.time_of_day),
		"1" if d.zones_saved else "0",
		"1" if d.innovation_saved else "0",
		_qf(d.insight),
		_qs(d.researching_id),
	]
	parts.append(str(d.structure_names.size()))
	for i in d.structure_names.size():
		parts.append(_qs(d.structure_names[i]))
		parts.append(_qv(d.structure_positions[i]))
		parts.append(_qf(d.structure_yaws[i]))
	parts.append(str(d.zone_cells.size()))
	for i in d.zone_cells.size():
		parts.append(_qv(d.zone_cells[i]))
		parts.append(_qs(d.zone_names[i]))
	parts.append(str(d.known_discoveries.size()))
	for id in d.known_discoveries:
		parts.append(_qs(id))
	parts.append(str(d.prop_types.size()))
	for i in d.prop_types.size():
		parts.append(_qs(d.prop_types[i]))
		parts.append(_qv(d.prop_positions[i]))
		parts.append(_qv(d.prop_rotations[i]))
		parts.append(str(d.prop_amounts[i]))
	parts.append(str(d.felled_object_names.size()))
	for _name in d.felled_object_names:
		parts.append(_qs(_name))
	parts.append(str(d.cleared_stump_names.size()))
	for _name in d.cleared_stump_names:
		parts.append(_qs(_name))
	parts.append(str(d.fruit_bush_names.size()))
	for i in d.fruit_bush_names.size():
		parts.append(_qs(d.fruit_bush_names[i]))
		parts.append(str(d.fruit_bush_fruits_left[i]))
	if d.save_version >= 3:
		parts.append(str(d.hay_grass_names.size()))
		for i in d.hay_grass_names.size():
			parts.append(_qs(d.hay_grass_names[i]))
			parts.append(str(d.hay_grass_stages[i]))
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(CHECKSUM_SALT.to_utf8_buffer())
	ctx.update("|".join(parts).to_utf8_buffer())
	return ctx.finish().hex_encode()

static func _verify_checksum(d: SaveData) -> bool:
	if d.save_version < SaveData.CHECKSUM_MIN_VERSION:
		return true # written before checksums existed: nothing to verify (shape and safety checks still apply, see _read_save)
	return not d.checksum.is_empty() and d.checksum == _compute_checksum(d)

## True for a finite vector that is not absurdly far from the origin (NaN/inf/huge values corrupt physics and the grid)
static func _vec_ok(v: Vector3) -> bool:
	return v.is_finite() and absf(v.x) <= MAX_COORD and absf(v.y) <= MAX_COORD and absf(v.z) <= MAX_COORD

## Upgrades an older save to the current layout. Version 1 -> 2 only added the checksum, so there is nothing to convert:
## the next save of a loaded v1 game is written as v2 with a checksum. When a field changes meaning, bump
## SaveData.CURRENT_VERSION and convert it here (new fields just take their defaults).
func _migrate(data: SaveData) -> SaveData:
	if data.save_version > SaveData.CURRENT_VERSION:
		push_warning("SaveManager: save was written by a newer build (v%d, this build reads v%d); loading what we can." % [data.save_version, SaveData.CURRENT_VERSION])
	return data

func _apply_saved_game() -> void:
	_begin("Loading game", "Starting the world...", "Skip")
	var data := _read_save()
	if data == null:
		_world_ready = true # nothing to apply: the fresh world is the world
		_end()
		_notice("Load failed", "The save file is missing or damaged.", 3.0)
		return
	# Let the Builder finish its start-up (GridMap physics, navmesh, starter citizens, tree scan) before changing things
	var waits := 0
	while Globals.builder == null and waits < 180:
		await get_tree().physics_frame
		waits += 1
	var b := Globals.builder as Builder
	if b == null:
		_end()
		return
	if not b.world_physics_ready:
		await b.physics_ready
		if not is_inside_tree() or not is_instance_valid(b):
			_end()
			return

	if await _step(0.1, "Buildings..."):
		_end()
		return
	_apply_time(data)
	if not await _apply_buildings(b, data):
		_end()
		return
	_apply_gatherables(b, data)
	if data.zones_saved:
		var cells := PackedVector3Array()
		var names := PackedStringArray()
		for i in data.zone_cells.size():
			if _vec_ok(data.zone_cells[i]):
				cells.append(data.zone_cells[i])
				names.append(data.zone_names[i])
		b.restore_zones(cells, names)
	if data.innovation_saved and Globals.innovation != null:
		Globals.innovation.load_state(data.known_discoveries, data.insight, data.researching_id)
	if not await _apply_props(b, data):
		_end()
		return
	_set_progress(1.0, "Loaded")
	_world_ready = true
	cancel_button.visible = false
	await get_tree().create_timer(0.6).timeout
	_end()

## Puts the clock back to the saved hour (ignored for saves from before it was kept, or a nonsense value)
func _apply_time(data: SaveData) -> void:
	var cycle := Globals.day_night as DayNightCycle
	if cycle != null and is_finite(data.time_of_day) and data.time_of_day >= 0.0 and data.time_of_day <= 1.0:
		cycle.time_of_day = data.time_of_day

func _apply_buildings(b: Builder, data: SaveData) -> bool:
	b.clear_placed_structures()
	var total := data.structure_names.size()
	var missing := 0
	for i in total:
		var index := b.structure_index_for_name(data.structure_names[i])
		if index < 0:
			missing += 1 # a structure that no longer exists in this build
			continue
		if not _vec_ok(data.structure_positions[i]) or not is_finite(data.structure_yaws[i]):
			missing += 1 # corrupt entry
			continue
		b.restore_structure(index, data.structure_positions[i], data.structure_yaws[i])
		if i % CHUNK == CHUNK - 1:
			if await _step(0.1 + 0.3 * float(i) / total, "Buildings... (%d / %d)" % [i + 1, total]):
				return false
	if missing > 0:
		push_warning("SaveManager: %d saved buildings no longer exist in this build and were skipped." % missing)
	return true

## Replays felling against the fresh authored world and restores fruit already picked from standing bushes.
func _apply_gatherables(b: Builder, data: SaveData) -> void:
	var felled := {}
	for object_name in data.felled_object_names:
		felled[object_name] = true
	var ids_by_name := {}
	for id in b.placed_structures:
		var node := b.placed_structures[id].get("node") as Node3D
		if node != null:
			ids_by_name[String(node.name)] = id
	for object_name in felled:
		if ids_by_name.has(object_name):
			b.remove_structure_instance(ids_by_name[object_name])
	for stump_name in data.cleared_stump_names:
		b.clear_stump_by_name(stump_name)

	var fruits_by_name := {}
	for i in data.fruit_bush_names.size():
		fruits_by_name[data.fruit_bush_names[i]] = data.fruit_bush_fruits_left[i]
	for node in get_tree().get_nodes_in_group("fruit_bush"):
		var bush := node as FruitBush
		if bush != null and fruits_by_name.has(String(bush.name)):
			bush.set_fruits_left(clampi(fruits_by_name[String(bush.name)], 0, bush.get_fruit_count()))

	var hay_by_name := {}
	for i in data.hay_grass_names.size():
		hay_by_name[data.hay_grass_names[i]] = data.hay_grass_stages[i]
	for node in get_tree().get_nodes_in_group("hay_grass"):
		var hay := node as HayGrass
		if hay != null and hay_by_name.has(String(hay.name)):
			hay.set_stage(clampi(hay_by_name[String(hay.name)], 0, 2))
	for i in data.burnt_ruin_kinds.size():
		var pos := data.burnt_ruin_positions[i]
		var rot := data.burnt_ruin_rotations[i]
		if not _vec_ok(pos) or not _vec_ok(rot):
			continue
		b.restore_burnt_ruin(data.burnt_ruin_kinds[i], Transform3D(Basis.from_euler(rot), pos))

func _apply_props(b: Builder, data: SaveData) -> bool:
	var total := data.prop_types.size()
	for i in total:
		var type := data.prop_types[i]
		if type == "" or type.length() > MAX_TYPE_NAME_LENGTH or not _vec_ok(data.prop_positions[i]) or not _vec_ok(data.prop_rotations[i]):
			continue # corrupt entry
		b.restore_prop(type, clampi(data.prop_amounts[i], 1, MAX_PROP_AMOUNT), data.prop_positions[i], data.prop_rotations[i])
		if i % CHUNK == CHUNK - 1:
			if await _step(0.4 + 0.55 * float(i) / total, "Logs and food... (%d / %d)" % [i + 1, total]):
				return false
	return true
