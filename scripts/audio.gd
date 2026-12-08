extends AudioStreamPlayer

@export var camera: Camera3D
@export var water_level := 0.0
@export var max_depth := 30.0
@export var bus_name := "Underwater"

@export_category("Sea Proximity")
## Volume (dB) when at or over the sea.
@export var sea_near_db := 0.0
## Volume (dB) far inland (keeps birds/ambience softly audible while fading the ocean).
@export var sea_far_db := -24.0
## Distance (m) inland from the shoreline at which volume reaches `sea_far_db`.
@export var sea_fade_distance := 25.0

@export_category("Ocean & Wind Layers")
@export var ocean_near_db := -8.0
@export var ocean_far_db := -40.0
@export var wind_sea_db := -20.0
@export var wind_land_db := -12.0
@export var wind_high_db := -6.0
@export var wind_high_elevation := 25.0

var _ocean_player: AudioStreamPlayer
var _wind_player: AudioStreamPlayer

var bus_idx: int
var eq: AudioEffectEQ10
var reverb: AudioEffectReverb
var chorus: AudioEffectChorus

var _sub := 0.0    # 0 = above water, 1 = submerged (fast, smoothed)
var _depth := 0.0  # 0..1 how deep (slow, smoothed)
var _sea_proximity := 1.0 # 0 = far inland, 1 = at/over the sea (smoothed)
var _land_columns: Dictionary = {} # Vector2i(x, z) -> true
var _sea_columns: Dictionary = {} # Vector2i(x, z) -> true (outer ocean only, excludes interior holes/rivers)
var _sea_edge_points: PackedVector2Array = PackedVector2Array()
var _bounds_min := Vector2i.ZERO
var _bounds_max := Vector2i.ZERO
var _sea_cache_built := false

func _ready():
	bus_idx = AudioServer.get_bus_index(bus_name)
	if bus_idx == -1:
		push_error("Bus '%s' not found" % bus_name)
		set_process(false)
		return
	eq = AudioServer.get_bus_effect(bus_idx, 0) as AudioEffectEQ10
	reverb = AudioServer.get_bus_effect(bus_idx, 1) as AudioEffectReverb
	chorus = AudioServer.get_bus_effect(bus_idx, 2) as AudioEffectChorus
	if eq == null or reverb == null or chorus == null:
		push_error("Bus needs EQ10 (0), Reverb (1), Chorus (2)")
		set_process(false)
		return
	_ocean_player = _add_ambience_layer("res://sounds/ocean_ambience.wav", ocean_far_db)
	_wind_player = _add_ambience_layer("res://sounds/wind_ambience.wav", wind_sea_db)

func _add_ambience_layer(path: String, initial_db: float) -> AudioStreamPlayer:
	var _stream := load(path)
	if _stream == null:
		return null
	if _stream is AudioStreamWAV:
		var wav := _stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = int(wav.get_length() * wav.mix_rate)
	var player := AudioStreamPlayer.new()
	player.stream = _stream
	player.bus = bus_name
	player.volume_db = initial_db
	add_child(player)
	player.play()
	return player

func _ensure_sea_cache() -> void:
	if _sea_cache_built:
		return
	var b := Globals.builder
	if b == null or b.get("ground") == null:
		return
	var ground: GridMap = b.ground
	var used: Array[Vector3i] = ground.get_used_cells()
	if used.is_empty():
		return
	_land_columns.clear()
	_sea_columns.clear()
	var min_x := used[0].x
	var max_x := used[0].x
	var min_z := used[0].z
	var max_z := used[0].z
	for cell in used:
		_land_columns[Vector2i(cell.x, cell.z)] = true
		min_x = mini(min_x, cell.x)
		max_x = maxi(max_x, cell.x)
		min_z = mini(min_z, cell.z)
		max_z = maxi(max_z, cell.z)
	min_x -= 1
	max_x += 1
	min_z -= 1
	max_z += 1
	_bounds_min = Vector2i(min_x, min_z)
	_bounds_max = Vector2i(max_x, max_z)
	# Flood-fill from the outside bounding box so only the outer ocean counts as sea (not interior rivers/holes).
	var start := Vector2i(min_x, min_z)
	var queue: Array[Vector2i] = [start]
	_sea_columns[start] = true
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var head := 0
	var edges := PackedVector2Array()
	while head < queue.size():
		var cur := queue[head]
		head += 1
		for d in dirs:
			var nxt := cur + d
			if nxt.x < min_x or nxt.x > max_x or nxt.y < min_z or nxt.y > max_z:
				continue
			if _land_columns.has(nxt):
				var world_pos := ground.to_global(ground.map_to_local(Vector3i(cur.x, 0, cur.y)))
				edges.append(Vector2(world_pos.x, world_pos.z))
				continue
			if not _sea_columns.has(nxt):
				_sea_columns[nxt] = true
				queue.append(nxt)
	_sea_edge_points = edges
	_sea_cache_built = true

func _sea_proximity_at(pos: Vector3) -> float:
	_ensure_sea_cache()
	if not _sea_cache_built or _sea_edge_points.is_empty():
		return 1.0
	var ground: GridMap = Globals.builder.ground
	var cell := ground.local_to_map(ground.to_local(pos))
	var col := Vector2i(cell.x, cell.z)
	if _sea_columns.has(col) or col.x < _bounds_min.x or col.x > _bounds_max.x or col.y < _bounds_min.y or col.y > _bounds_max.y:
		return 1.0 # over open sea
	var p := Vector2(pos.x, pos.z)
	var min_dist_sq := INF
	for edge in _sea_edge_points:
		var d_sq := p.distance_squared_to(edge)
		if d_sq < min_dist_sq:
			min_dist_sq = d_sq
	var dist := sqrt(min_dist_sq)
	return clampf(1.0 - dist / maxf(sea_fade_distance, 0.01), 0.0, 1.0)

func _process(delta):
	if camera == null:
		camera = get_viewport().get_camera_3d()
		if camera == null:
			return

	var listener_pos := Globals.player.global_position if Globals.player != null else camera.global_position
	var depth_m = max(0.0, water_level - camera.global_position.y)
	var submerged = 1.0 if depth_m > 0.0 else 0.0
	var target_depth = clamp(depth_m / max_depth, 0.0, 1.0)

	_sub = lerp(_sub, submerged, 1.0 - exp(-10.0 * delta))
	_depth = lerp(_depth, target_depth, 1.0 - exp(-3.0 * delta))
	_sea_proximity = lerp(_sea_proximity, _sea_proximity_at(listener_pos), 1.0 - exp(-4.0 * delta))

	# EQ10 bands: 0=31Hz 1=62 2=125 3=250 4=500 5=1k 6=2k 7=4k 8=8k 9=16k
	var cut_strength = _sub * lerp(0.5, 1.0, _depth)
	var cuts = [0.0, 0.0, 0.0, 0.0, -2.0, -6.0, -12.0, -24.0, -40.0, -60.0]
	for i in 10:
		eq.set_band_gain_db(i, cuts[i] * cut_strength)

	# Reverb: more enclosed the deeper you go
	reverb.room_size = 0.6
	reverb.damping = lerp(0.5, 0.9, _depth)
	reverb.wet = _sub * lerp(0.15, 0.4, _depth)
	reverb.dry = lerp(1.0, 0.7, _sub)

	# Wavy: deeper and slower with depth
	for v in chorus.voice_count:
		chorus.set_voice_depth_ms(v, _sub * lerp(2.0, 8.0, _depth))
		chorus.set_voice_rate_hz(v, lerp(1.0, 0.3, _depth))

	# Softer inland and underwater
	var surface_db := lerpf(sea_far_db, sea_near_db, _sea_proximity)
	volume_db = surface_db + _sub * lerp(-4.0, -14.0, _depth)

	if _ocean_player != null:
		_ocean_player.volume_db = lerpf(ocean_far_db, ocean_near_db, _sea_proximity) + _sub * -12.0
	if _wind_player != null:
		var elev_t := clampf(maxf(listener_pos.y - water_level, 0.0) / maxf(wind_high_elevation, 0.1), 0.0, 1.0)
		var base_wind_db := lerpf(wind_sea_db, wind_land_db, 1.0 - _sea_proximity)
		_wind_player.volume_db = lerpf(base_wind_db, wind_high_db, elev_t) + _sub * -24.0

func _exit_tree() -> void:
	stop()
	if _ocean_player != null:
		_ocean_player.stop()
	if _wind_player != null:
		_wind_player.stop()
