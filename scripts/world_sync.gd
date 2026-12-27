extends Node
class_name WorldSync

## Server-authoritative world replication:
## - `evt` / `evt_batch`: reliable permanent world mutations, logged for late joiners.
## - `state`: reliable snapshots of mutable state (progress, stockpile, time).
## - `props_state`: unreliable transforms for moving physics props.
## - `req_*`: validated client requests executed on the server.

const PlayerScript := preload("res://scripts/player.gd")

const STATE_INTERVAL := 0.2 # was 0.1: halves the reliable state traffic
const SNAPSHOT_CHUNK := 20
const SNAPSHOT_PROP_CHUNK := 40
const CLIENT_SEND_INTERVAL := 0.15
const MAX_CHOP_STEP := 0.35
const REACH_SLACK := 3.0
const MAX_PROP_IMPULSE := 40.0
const PROP_PUSH_RANGE := 4.0
const GRAB_RANGE := 15.0
const MAX_COORD := 10000.0
const MAX_CELL_COORD := 1000
const MAX_ZONE_REQUEST_CELLS := 256
## How far (flat metres) from a peer's avatar a zone tile may be for that peer to paint or erase it (Builder._zone_paint_step applies the same limit client-side)
const ZONE_PAINT_REACH := 50.0
## Log size that first triggers compaction (see _compact_log). The log is never cut off at this size: a joining player must get every permanent change.
const MAX_LOG_ENTRIES := 10000
## Hard ceilings against a hostile host flooding a client. Both sit far above anything a legitimate world reaches (placed structures and trees are
## capped by Builder, zones compact), so they only ever bite on abuse.
const MAX_LOG_HARD := 100000 # client history memory
const MAX_SNAPSHOT_EVENTS := 60000 # events one join may receive outside the normal event allowance
const MAX_SNAPSHOT_BYTES := 32 * 1024 * 1024 # total size of one join's snapshot batches (a real world is a few MB at most)
const MAX_BATCH_BYTES := 4 * 1024 * 1024 # largest single batch a client will process (a legit chunk is 20 small events, or one big zone list)
const MAX_CLIENT_PROPS := 5000 # physics props (logs, fruit) a client will create from replicated events
## Hostile-host detection (clients only): clear abuse earns strikes, enough of them and the client leaves the server (see _flag_host)
const MAX_HOST_STRIKES := 3
const STRIKE_DECAY_SEC := 30.0 # one strike is forgiven this often, so a rare legitimate burst never adds up to a kick
const SNAPSHOT_TIMEOUT := 120.0 # a joining client leaves if the host has not finished the snapshot by then
const SNAPSHOT_STALL_SEC := 6.0 # seconds with no snapshot traffic before a client may re-request it
const MAX_REL_POS := 10.0
const MAX_CLIENT_EVENTS_PER_SEC := 250.0
const MAX_CLIENT_EVENT_BURST := 1500.0
const BOAT_SEND_INTERVAL := 0.1
const BOAT_LERP_SPEED := 10.0

signal assign_result(ok: bool, reason: String)
signal grab_result(prop_name: String, ok: bool)
## A joining client has received everything the host's snapshot holds (Network keeps its loading screen up until then)
signal snapshot_loaded

@export var builder: Builder
@export var day_night: DayNightCycle

## True while at least one other player is in the lobby. Everything that only exists for other players' benefit (citizen/avatar
## replication, state broadcasts) checks this, so a player alone on the server uses next to no GD-Sync data.
var others_present := false

# Server state
var _log: Array = []
var _compact_at := MAX_LOG_ENTRIES # log size that triggers the next compaction (grows with the permanent history, see _compact_log)
var _timer := 0.0
var _time_timer := 0.0
var _chop_latest := {}
var _demolish_latest := {}
var _site_sent := {}
var _stock_sent := ""
var _props_sent := {}
var _carry_facing := {}
var _carry_last_pos := {}
var _held_by := {}
var _rate_buckets := {}
var _boats := {} # host: peer_id -> [pos: Vector3, rot: Vector3]
var _boat_puppets := {} # all peers: peer_id -> {"node": Boat, "pos": Vector3, "rot": Vector3}
var _boat_send_timer := 0.0
var _last_local_boat_pos := Vector3.INF
var _last_local_boat_rot := Vector3.INF

# Client state
var _chop_pending := {}
var _demolish_pending := {}
var _prop_pending := {}
var _send_timer := 0.0
var _client_evt_tokens := MAX_CLIENT_EVENT_BURST
var _client_evt_last_msec := 0
## False until the host's snapshot has fully arrived. Snapshot batches are not charged against the client event allowance (a big world would exhaust it and drop permanent changes).
var _snapshot_done := false
var _snapshot_receiving := false # the current host has started sending its snapshot
var _snapshot_last_rx_msec := 0 # last time snapshot traffic arrived from the host
var _snapshot_events := 0
var _snapshot_bytes := 0
var _host_strikes := 0
var _strike_decay := 0.0
var _snapshot_wait := -1.0 # seconds a joining client has waited for snapshot_complete (-1 = not waiting)


func _ready() -> void:
	Globals.world_sync = self
	GDSync.client_joined.connect(_on_peer_connected)
	GDSync.client_left.connect(_on_peer_disconnected)
	GDSync.lobby_joined.connect(enter_lobby)
	GDSync.host_changed.connect(_on_host_changed)
	GDSync.disconnected.connect(_on_disconnected)
	PolicyEngine.policies_changed.connect(_on_policies_changed)
	GDSync.expose_func(evt, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(evt_batch, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(snapshot_begin, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(snapshot_batch, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(state, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(props_state, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(snapshot_complete, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(grant_hunger, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(answer_assign, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(answer_prop_grab, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(_req_build)
	GDSync.expose_func(_req_zones)
	GDSync.expose_func(_req_assign_builder)
	GDSync.expose_func(_req_release_builder)
	GDSync.expose_func(_req_go_to)
	GDSync.expose_func(_req_prop_grab)
	GDSync.expose_func(_req_pick_bush)
	GDSync.expose_func(_req_clear_stump)
	GDSync.expose_func(req_demolish_progress)
	GDSync.expose_func(req_chop)
	GDSync.expose_func(req_prop_impulse)
	GDSync.expose_func(_req_snapshot)
	GDSync.expose_func(_req_attack_player)
	GDSync.expose_func(_req_attack_citizen)
	GDSync.expose_func(_req_ignite)
	GDSync.expose_func(_req_torch)
	GDSync.expose_func(_req_start_torch)
	GDSync.expose_func(_req_use)
	GDSync.expose_func(_req_extinguish)
	GDSync.expose_func(boat_state, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(boat_despawn, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(_req_boat_state)
	GDSync.expose_func(_req_boat_despawn)


func _exit_tree() -> void:
	for pair in [
		[GDSync.client_joined, _on_peer_connected],
		[GDSync.client_left, _on_peer_disconnected],
		[GDSync.lobby_joined, enter_lobby],
		[GDSync.host_changed, _on_host_changed],
		[GDSync.disconnected, _on_disconnected],
		[PolicyEngine.policies_changed, _on_policies_changed],
	]:
		if pair[0].is_connected(pair[1]):
			pair[0].disconnect(pair[1])
	_clear_all_boat_puppets()
	if Globals.world_sync == self:
		Globals.world_sync = null


## Also called by Network for a competitive match, whose lobby was joined before this node existed
func enter_lobby(_n: String) -> void:
	_snapshot_done = false
	_snapshot_receiving = false
	_snapshot_last_rx_msec = 0
	_snapshot_events = 0
	_snapshot_bytes = 0
	_host_strikes = 0
	_snapshot_wait = 0.0
	_asked_for_torch = false
	_torch_given.clear()
	_torch_pending.clear()
	_refresh_peers.call_deferred()


func _on_host_changed(is_host: bool, _id: int) -> void:
	_host_strikes = 0 # a new host starts with a clean sheet
	if is_host:
		_snapshot_wait = -1.0
	else:
		_snapshot_receiving = false # the old host's snapshot will never finish: ask the new one
		_snapshot_last_rx_msec = 0
		_snapshot_events = 0
		_snapshot_bytes = 0
	_refresh_peers.call_deferred()


func _on_disconnected() -> void:
	others_present = false
	_asked_for_torch = false
	_torch_given.clear()
	_torch_pending.clear()
	_last_local_boat_pos = Vector3.INF
	_last_local_boat_rot = Vector3.INF
	_boats.clear()
	_clear_all_boat_puppets()


func _process(delta: float) -> void:
	if not _online():
		others_present = false
		_chop_pending.clear()
		_demolish_pending.clear()
		_prop_pending.clear()
		_last_local_boat_pos = Vector3.INF
		_last_local_boat_rot = Vector3.INF
		_boats.clear()
		_clear_all_boat_puppets()
		return
	_sync_local_boat(delta)
	_smooth_boat_puppets(delta)
	if GDSync.is_host():
		_carry_held_props()
		_server_tick(delta)
	else:
		_client_tick(delta)


func _online() -> bool:
	return GDSync.is_active()


func _refresh_peers() -> void:
	others_present = GDSync.is_active() and GDSync.lobby_get_all_clients().size() > 1


func _has_other_peers() -> bool:
	return others_present


func _avatar(peer_id: int) -> NetPlayer:
	if Globals.network == null:
		return null
	return Globals.network.find_avatar(peer_id)


# =====================================================================================================
# Server -> Clients
# =====================================================================================================

func broadcast(event: String, args: Array) -> void:
	_log.append([event, args])
	if _log.size() > _compact_at:
		_compact_log()
	if _has_other_peers():
		GDSync.call_func(evt, event, args)


## Shrinks the late-joiner log WITHOUT dropping any permanent world change: zone paint strokes collapse to one entry per zone and
## only the latest zone definitions are kept, everything else (place / site_start / site_complete / remove / ...) stays, in order.
## (Dropping the oldest entries instead would lose e.g. a site_start whose site_complete is still in the log, or bring a felled tree back.)
## The next compaction waits until the log has grown by half again, so a long game is not re-scanned on every broadcast.
func _compact_log() -> void:
	var latest_zone_by_cell := {}
	var latest_defs = null
	var compacted: Array = []
	for entry in _log:
		if entry[0] == "zones":
			var z_args: Array = entry[1]
			if z_args.size() >= 2 and z_args[0] is Array:
				var z_type := int(z_args[1])
				for c in z_args[0]:
					latest_zone_by_cell[c] = z_type
		elif entry[0] == "zone_defs":
			latest_defs = entry
		else:
			compacted.append(entry)
	var by_zone := {}
	for c in latest_zone_by_cell:
		var z_type: int = latest_zone_by_cell[c]
		if z_type == ZoneMap.Type.NONE or not ZoneMap.is_valid(z_type):
			continue # cleared, or a zone that has since been deleted
		if not by_zone.has(z_type):
			by_zone[z_type] = []
		by_zone[z_type].append(c)
	for z_type in by_zone:
		compacted.append(["zones", [by_zone[z_type], z_type]])
	if latest_defs != null:
		compacted.push_front(latest_defs) # definitions must reach a joining client before the tiles that use them
	_log = compacted
	@warning_ignore("integer_division")
	_compact_at = maxi(MAX_LOG_ENTRIES, _log.size() + MAX_LOG_ENTRIES / 2)


func server_chop_progress(id: String, progress: float) -> void:
	_chop_latest[id] = progress


func server_demolish_progress(id: String, progress: float) -> void:
	_demolish_latest[id] = progress


func forget_prop(prop_name: String) -> void:
	_props_sent.erase(prop_name)


func _allow_client_events(count: int) -> bool:
	var now := Time.get_ticks_msec()
	if _client_evt_last_msec == 0:
		_client_evt_last_msec = now
	var elapsed := maxf(0.0, float(now - _client_evt_last_msec) / 1000.0)
	_client_evt_last_msec = now
	_client_evt_tokens = minf(MAX_CLIENT_EVENT_BURST, _client_evt_tokens + elapsed * MAX_CLIENT_EVENTS_PER_SEC)
	if _client_evt_tokens < float(count):
		_flag_host("event flood", 1)
		return false
	_client_evt_tokens -= float(count)
	return true


func evt(event: String, args: Array) -> void:
	if not GDSync.is_host():
		# Same limits as evt_batch / _ingest_events: a hostile host must not be able to fill client memory one event at a time
		if var_to_bytes(args).size() > MAX_BATCH_BYTES:
			_flag_host("oversized event", MAX_HOST_STRIKES)
			return
		if not _allow_client_events(1):
			return
		if _log.size() < MAX_LOG_HARD:
			_log.append([event, args])
			if _log.size() > _compact_at:
				_compact_log()
	_apply(event, args)


func evt_batch(events: Array) -> void:
	if not GDSync.is_host():
		if var_to_bytes(events).size() > MAX_BATCH_BYTES:
			_flag_host("oversized event batch", MAX_HOST_STRIKES)
			return
		if not _allow_client_events(events.size()):
			return
	_ingest_events(events)


## Host -> a joining client: the history follows. A repeated snapshot replaces the last one instead of stacking on it.
func snapshot_begin() -> void:
	if not GDSync.is_host():
		_snapshot_receiving = true
		_snapshot_last_rx_msec = Time.get_ticks_msec()
		_log.clear()
		_compact_at = MAX_LOG_ENTRIES


func snapshot_started() -> bool:
	if not _snapshot_receiving or _snapshot_done:
		return false
	return (Time.get_ticks_msec() - _snapshot_last_rx_msec) < int(SNAPSHOT_STALL_SEC * 1000.0)


## Host -> a joining client: one chunk of the world history. Until snapshot_complete arrives these skip the client event allowance, so a
## big world is never partly dropped, but the whole snapshot has a fixed budget of events AND bytes that does not depend on the host ever
## sending snapshot_complete: once it is spent, further snapshot batches are dropped. After snapshot_complete they are charged like any batch.
func snapshot_batch(events: Array) -> void:
	if not GDSync.is_host():
		_snapshot_last_rx_msec = Time.get_ticks_msec()
		var bytes := var_to_bytes(events).size()
		if bytes > MAX_BATCH_BYTES:
			_flag_host("oversized snapshot batch", MAX_HOST_STRIKES)
			return
		if _snapshot_done:
			if not _allow_client_events(events.size()):
				return
		else:
			if _snapshot_events + events.size() > MAX_SNAPSHOT_EVENTS or _snapshot_bytes + bytes > MAX_SNAPSHOT_BYTES:
				_flag_host("snapshot over budget", MAX_HOST_STRIKES)
				return
			_snapshot_events += events.size()
			_snapshot_bytes += bytes
	_ingest_events(events)


func _ingest_events(events: Array) -> void:
	var is_host := GDSync.is_host()
	for e in events:
		if e is Array and e.size() >= 2:
			if not is_host and _log.size() < MAX_LOG_HARD:
				_log.append([e[0], e[1]]) # clients keep the full history too, so one that becomes host can snapshot new joiners
			_apply(e[0], e[1], true)
	if not is_host and _log.size() > _compact_at:
		_compact_log()


func state(event: String, args: Array) -> void:
	if not GDSync.is_host() and _snapshot_receiving:
		_snapshot_last_rx_msec = Time.get_ticks_msec()
	match event:
		"chop_progress":
			if args.size() >= 2:
				builder.apply_chop_progress(args[0], args[1])
		"site_state":
			if args.size() >= 3:
				builder.apply_site_state(args[0], args[1], args[2], args[3] if args.size() > 3 else {})
		"demolish_progress":
			if args.size() >= 2:
				builder.apply_demolish_progress(args[0], args[1])
		"stock":
			if args.size() >= 2:
				builder.map.stockpile = args[0]
				builder.map.lifetime_gathered = args[1]
		"time":
			if args.size() >= 1 and day_night != null:
				day_night.time_of_day = args[0]
		"policies":
			if args.size() >= 1 and args[0] is Array:
				PolicyEngine.apply_serialized_policies(args[0])
		"policy_meta":
			if args.size() >= 1 and args[0] is Dictionary:
				PolicyEngine.apply_policy_meta(args[0])


func props_state(props: Array) -> void:
	if not GDSync.is_host() and _snapshot_receiving:
		_snapshot_last_rx_msec = Time.get_ticks_msec()
	for p in props:
		if not (p is Array and p.size() >= 3 and p[1] is Vector3 and p[2] is Vector3 and p[1].is_finite() and p[2].is_finite()):
			continue
		var prop := builder.get_node_or_null(NodePath(p[0])) as ResourceProp
		if prop != null:
			prop.set_net_target(p[1], p[2])
			if p.size() >= 4 and p[3] is bool:
				if prop is PlayerTorch:
					(prop as PlayerTorch).set_lit(p[3])
				elif prop is WaterBucket:
					(prop as WaterBucket).set_filled(p[3])


# Host -> a joining client: the last message of the snapshot
func snapshot_complete() -> void:
	if not GDSync.is_host():
		_snapshot_done = true
		_snapshot_receiving = false
		_snapshot_last_rx_msec = 0
		_snapshot_wait = -1.0
		if OS.is_debug_build():
			print("WorldSync: snapshot_complete received")
		snapshot_loaded.emit()


func grant_hunger(amount: float) -> void:
	if not is_finite(amount) or amount <= 0.0:
		return
	if Globals.player != null:
		Globals.player.hunger += amount


func answer_assign(ok: bool, reason: String) -> void:
	assign_result.emit(ok, reason)


func answer_prop_grab(prop_name: String, ok: bool) -> void:
	grab_result.emit(prop_name, ok)


func _apply(event: String, a: Array, replay: bool = false) -> void:
	match event:
		"place":
			if a.size() >= 3 and a[0] >= 0 and a[0] < builder.structures.size() and not builder._cell_ids.has(a[1]) and builder.can_place_more():
				builder._place_structure(a[0], a[1], a[2])
		"plant":
			if a.size() >= 4 and a[0] >= 0 and a[0] < builder.structures.size():
				var root: Node = builder.objects_root if builder.objects_root != null else builder
				if builder.can_plant_more() and root.get_node_or_null(NodePath(a[3])) == null:
					builder._plant_object(builder.structures[a[0]], a[1], a[3], a[2])
		"site_start":
			if a.size() >= 3 and a[0] >= 0 and a[0] < builder.structures.size() and not builder._site_cells.has(a[1]) and not builder._cell_ids.has(a[1]) and builder.can_place_more():
				builder._start_construction(a[1], a[2], a[0])
		"site_cancel":
			if a.size() >= 1 and builder.construction_sites.has(a[0]):
				var burnt := bool(a[1]) if a.size() >= 2 else false
				builder._cancel_construction(a[0], burnt)
		"site_complete":
			if a.size() >= 1 and builder.construction_sites.has(a[0]):
				builder._complete_construction(a[0])
		"remove":
			if a.size() >= 1:
				builder.clear_chop_progress(a[0])
				if builder.placed_structures.has(a[0]):
					var burnt := bool(a[1]) if a.size() >= 2 else false
					builder.remove_structure_instance(a[0], burnt)
		"regrow":
			# Capped like "plant": _regrow_tree instantiates a scene whenever the name is free, so an unchecked host could spawn nodes without limit
			if a.size() >= 4 and builder.can_plant_more():
				builder._regrow_tree(a[0], a[1], a[2], a[3])
		"prop_spawn":
			# Props already consumed are left out of the group straight away (see "prop_consume"), so replayed history never counts against the cap
			if a.size() >= 5 and get_tree().get_node_count_in_group("resource_prop") < MAX_CLIENT_PROPS:
				builder._create_prop(a[0], a[1], a[2], a[3], a[4], true)
			else:
				_flag_host("too many props", 1)
		"prop_collected":
			if a.size() >= 1:
				builder.mark_prop_collected(a[0], not replay)
		"prop_consume":
			if a.size() >= 1:
				# consume() keeps the node alive for its 0.3 s shrink animation: take it out of the prop group (and the count against
				# MAX_CLIENT_PROPS) at once, and during a snapshot replay skip the animation and free it immediately
				var consumed := builder.get_node_or_null(NodePath(String(a[0]))) as ResourceProp
				builder.consume_prop(a[0])
				if consumed != null and is_instance_valid(consumed):
					consumed.remove_from_group("resource_prop")
					if replay:
						consumed.queue_free()
		"zone_defs":
			if a.size() >= 1 and a[0] is Array:
				builder.apply_zone_defs(a[0])
		"zones":
			if a.size() >= 2 and a[0] is Array:
				builder.apply_zones(a[0], int(a[1]))
		"bush_fruits":
			if a.size() >= 2:
				var bush := get_node_or_null(NodePath(String(a[0]))) as FruitBush
				if bush != null:
					bush.set_fruits_left(int(a[1]))
		"hay_stage":
			if a.size() >= 2:
				var hay := get_node_or_null(NodePath(String(a[0]))) as HayGrass
				if hay != null:
					hay.set_stage(int(a[1]))
		"stump_clear":
			if a.size() >= 2:
				builder.apply_stump_clear(String(a[0]), String(a[1]))
		"stump_timer":
			if a.size() >= 5 and a[2] is Transform3D and is_finite(float(a[4])):
				builder.apply_stump_timer(String(a[0]), String(a[1]), a[2], bool(a[3]), float(a[4]))
		"ignite":
			if a.size() >= 1:
				builder._start_fire(String(a[0]))
		"douse":
			if a.size() >= 1:
				var fire = builder.burning_targets.get(String(a[0]))
				if fire != null and is_instance_valid(fire) and fire.has_method("douse"):
					fire.douse()
		"extinguish":
			if a.size() >= 1:
				builder._stop_fire(String(a[0]))


func _on_peer_connected(peer_id: int) -> void:
	_refresh_peers()
	if GDSync.is_host():
		if builder != null and not builder.world_physics_ready:
			await builder.physics_ready
			if not is_inside_tree() or not GDSync.is_host() or not is_instance_valid(builder):
				return
		if builder != null and Globals.game_mode != "competitive": # competitive players ask once they have landed
			builder.spawn_single_prop(Builder.START_TORCH_POSITION, "torch", 1, true)
		_send_snapshot(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	_refresh_peers.call_deferred()
	boat_despawn(peer_id)
	if GDSync.is_host():
		builder.release_builder("player_%d" % peer_id)
		_drop_held(peer_id)
		_carry_facing.erase(peer_id)
		_carry_last_pos.erase(peer_id)
		_rate_buckets.erase(peer_id)
		_torch_given.erase(peer_id)
		_torch_pending.erase(peer_id)
		if _boats.erase(peer_id) and _has_other_peers():
			GDSync.call_func(boat_despawn, peer_id)


func _send_snapshot(peer_id: int) -> void:
	if builder == null or builder.map == null:
		return
	var all_props := _moved_props(true)
	if OS.is_debug_build():
		print("WorldSync: sending snapshot to peer %d (%d log entries, %d props)" % [peer_id, _log.size(), all_props.size()])
	GDSync.call_func_on(peer_id, snapshot_begin)
	for i in range(0, _log.size(), SNAPSHOT_CHUNK):
		GDSync.call_func_on(peer_id, snapshot_batch, _log.slice(i, i + SNAPSHOT_CHUNK))
	var extra_events: Array = []
	for id in builder.burning_targets:
		extra_events.append(["ignite", [id]])
	for node in get_tree().get_nodes_in_group("hay_grass"):
		var hay := node as HayGrass
		if hay != null and hay.get_stage() < 2:
			extra_events.append(["hay_stage", [String(hay.get_path()), hay.get_stage()]])
	for entry in builder._stumps:
		extra_events.append(["stump_timer", [entry["name"], entry["scene_path"], entry["xform"], entry["planted"], entry["due_day"]]])
	for i in range(0, extra_events.size(), SNAPSHOT_CHUNK):
		GDSync.call_func_on(peer_id, snapshot_batch, extra_events.slice(i, i + SNAPSHOT_CHUNK))
	GDSync.call_func_on(peer_id, state, "stock", [builder.map.stockpile.duplicate(), builder.map.lifetime_gathered.duplicate()])
	GDSync.call_func_on(peer_id, state, "policies", [PolicyEngine.serialize_policies()])
	GDSync.call_func_on(peer_id, state, "policy_meta", [PolicyEngine.serialize_policy_meta()])
	if day_night != null:
		GDSync.call_func_on(peer_id, state, "time", [day_night.time_of_day])
	for id in builder.gather_progress:
		GDSync.call_func_on(peer_id, state, "chop_progress", [id, builder.gather_progress[id]])
	for id in builder.demolish_progress:
		GDSync.call_func_on(peer_id, state, "demolish_progress", [id, builder.demolish_progress[id]])
	for id in builder.construction_sites:
		var site: ConstructionSite = builder.construction_sites[id]
		GDSync.call_func_on(peer_id, state, "site_state", [id, site.progress, builder.is_site_resourced(id), site.resources_committed.duplicate()])
	for i in range(0, all_props.size(), SNAPSHOT_PROP_CHUNK):
		GDSync.call_func_on(peer_id, props_state, all_props.slice(i, i + SNAPSHOT_PROP_CHUNK))
	for boat_peer_id in _boats:
		var entry: Array = _boats[boat_peer_id]
		GDSync.call_func_on(peer_id, boat_state, int(boat_peer_id), entry[0], entry[1])
	GDSync.call_func_on(peer_id, snapshot_complete) # last, so the joining client knows it has the whole world


func request_snapshot() -> void:
	if _online() and not GDSync.is_host() and GDSync.get_host() >= 0:
		_snapshot_receiving = false
		_snapshot_last_rx_msec = 0
		if _snapshot_events == 0:
			_snapshot_done = false
			_snapshot_bytes = 0
		GDSync.call_func_on(GDSync.get_host(), _req_snapshot)


func _req_snapshot() -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "snapshot", 3.0, 0.5):
		return
	if builder == null:
		return
	if not builder.world_physics_ready:
		await builder.physics_ready
		if not is_inside_tree() or not GDSync.is_host() or not is_instance_valid(builder):
			return
	_send_snapshot(sender)


func _server_tick(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = STATE_INTERVAL

	if not _has_other_peers():
		_chop_latest.clear()
		_demolish_latest.clear()
		_props_sent.clear()
		return

	for id in _chop_latest:
		GDSync.call_func(state, "chop_progress", [id, _chop_latest[id]])
	_chop_latest.clear()

	for id in _demolish_latest:
		GDSync.call_func(state, "demolish_progress", [id, _demolish_latest[id]])
	_demolish_latest.clear()

	for id in builder.construction_sites:
		var site: ConstructionSite = builder.construction_sites[id]
		var resourced := builder.is_site_resourced(id)
		var key := "%.3f|%s|%s" % [site.progress, resourced, str(site.resources_committed)]
		if _site_sent.get(id, "") != key:
			_site_sent[id] = key
			GDSync.call_func(state, "site_state", [id, site.progress, resourced, site.resources_committed.duplicate()])
	for id in _site_sent.keys():
		if not builder.construction_sites.has(id):
			_site_sent.erase(id)

	var stock_key := str(builder.map.stockpile) + str(builder.map.lifetime_gathered)
	if stock_key != _stock_sent:
		_stock_sent = stock_key
		GDSync.call_func(state, "stock", [builder.map.stockpile.duplicate(), builder.map.lifetime_gathered.duplicate()])

	var moved := _moved_props(false)
	if not moved.is_empty():
		GDSync.call_func(props_state, moved)

	_time_timer += STATE_INTERVAL
	if _time_timer >= 15.0 and day_night != null: # was 5 s; clients run their own clock between syncs
		_time_timer = 0.0
		GDSync.call_func(state, "time", [day_night.time_of_day])


func _moved_props(full: bool) -> Array:
	var out := []
	for node in get_tree().get_nodes_in_group("resource_prop"):
		var prop := node as ResourceProp
		if prop == null or prop.is_puppet:
			continue
		var pos := prop.global_position
		var rot := prop.rotation
		var flag: bool = (prop is PlayerTorch and (prop as PlayerTorch).lit) or (prop is WaterBucket and (prop as WaterBucket).filled)
		var last = _props_sent.get(prop.name)
		if full or last == null or last[0].distance_squared_to(pos) > 0.0001 or last[1].distance_squared_to(rot) > 0.0001 or last[2] != flag:
			if not full: # a full list goes to one joiner only: everyone else still needs whatever moved
				_props_sent[prop.name] = [pos, rot, flag]
			var entry := [String(prop.name), pos, rot]
			if prop is PlayerTorch or prop is WaterBucket:
				entry.append(flag)
			out.append(entry)
	return out


# =====================================================================================================
# Hostile host detection (clients only)
# =====================================================================================================

## Records that the host sent something no legitimate host ever would. Severe abuse (oversized or over-budget data) is worth all the
## strikes at once; milder signs add one, and one strike is forgiven every STRIKE_DECAY_SEC. At MAX_HOST_STRIKES the client leaves.
## There is no real "ban": GD-Sync ids only last for a session and names are self-chosen, so leaving is the enforceable part.
func _flag_host(reason: String, weight: int) -> void:
	if GDSync.is_host():
		return
	_host_strikes += weight
	push_warning("WorldSync: host misbehaved (%s), strikes %d/%d" % [reason, _host_strikes, MAX_HOST_STRIKES])
	if _host_strikes >= MAX_HOST_STRIKES:
		_leave_server("You left the server: the host sent invalid data (%s)." % reason)


## Strike decay, and giving up on a snapshot that never finishes (a hostile host can just not send snapshot_complete)
func _watch_host(delta: float) -> void:
	if _host_strikes > 0:
		_strike_decay += delta
		if _strike_decay >= STRIKE_DECAY_SEC:
			_strike_decay = 0.0
			_host_strikes -= 1
	if _snapshot_wait >= 0.0 and not _snapshot_done:
		_snapshot_wait += delta
		if _snapshot_wait > SNAPSHOT_TIMEOUT:
			_leave_server("You left the server: the host never finished sending the world.")


func _leave_server(notice: String) -> void:
	_snapshot_wait = -1.0
	_host_strikes = 0
	if Globals.network != null and Globals.network.has_method("leave_to_menu"):
		Globals.network.leave_to_menu(notice)


# =====================================================================================================
# Clients -> Server
# =====================================================================================================

func _client_tick(delta: float) -> void:
	_watch_host(delta)
	_send_timer -= delta
	if _send_timer > 0.0:
		return
	_send_timer = CLIENT_SEND_INTERVAL
	_ask_for_start_torch()

	for id in _chop_pending:
		GDSync.call_func_on(GDSync.get_host(), req_chop, id, _chop_pending[id])
	_chop_pending.clear()

	for id in _demolish_pending:
		GDSync.call_func_on(GDSync.get_host(), req_demolish_progress, id, _demolish_pending[id])
	_demolish_pending.clear()

	for prop_name in _prop_pending:
		var p: Array = _prop_pending[prop_name]
		GDSync.call_func_on(GDSync.get_host(), req_prop_impulse, prop_name, p[0], p[1])
	_prop_pending.clear()


func client_chop(id: String, amount: float) -> void:
	_chop_pending[id] = _chop_pending.get(id, 0.0) + amount


func client_demolish(id: String, amount: float) -> void:
	_demolish_pending[id] = _demolish_pending.get(id, 0.0) + amount


func send_prop_impulse(prop_name: String, impulse: Vector3, rel_position: Vector3) -> void:
	var existing: Array = _prop_pending.get(prop_name, [Vector3.ZERO, rel_position])
	_prop_pending[prop_name] = [existing[0] + impulse, rel_position]


func req_build(structure_index: int, cell: Vector3i, rotation_y: float, world_position: Vector3) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_build, structure_index, cell, rotation_y, world_position)


func req_zones(cells: Array, zone: int) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_zones, cells, zone)


func req_assign_builder(site_id: String) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_assign_builder, site_id)


func req_release_builder() -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_release_builder)


func req_go_to(citizen_id: String, world_position: Vector3) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_go_to, citizen_id, world_position)


func req_prop_grab(prop_name: String, want: bool) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_prop_grab, prop_name, want)


func req_pick_bush(bush_path: String) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_pick_bush, bush_path)


func req_clear_stump(tree_name: String, stump_path: String) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_clear_stump, tree_name, stump_path)


func req_attack_player(target_peer_id: int) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_attack_player, target_peer_id)


func req_attack_citizen(citizen_id: String) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_attack_citizen, citizen_id)


func req_ignite(id: String) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_ignite, id)


func req_extinguish(id: String) -> void:
	if _online():
		GDSync.call_func_on(GDSync.get_host(), _req_extinguish, id)


func req_use(prop_name: String, action: String, target_id: String) -> void:
	if _online() and GDSync.get_host() >= 0:
		GDSync.call_func_on(GDSync.get_host(), _req_use, prop_name, action, target_id)


func _on_policies_changed() -> void:
	if _online() and GDSync.is_host() and _has_other_peers():
		GDSync.call_func(state, "policies", [PolicyEngine.serialize_policies()])
		GDSync.call_func(state, "policy_meta", [PolicyEngine.serialize_policy_meta()])


# --- Server Handlers ---

func _allow_rpc(peer_id: int, category: String, capacity: float, refill_per_sec: float) -> bool:
	var now := Time.get_ticks_msec()
	var buckets: Dictionary = _rate_buckets.get_or_add(peer_id, {})
	var bucket: Dictionary = buckets.get_or_add(category, {"tokens": capacity, "last": now})
	var elapsed := maxf(0.0, float(now - int(bucket["last"])) / 1000.0)
	var tokens := minf(capacity, float(bucket["tokens"]) + elapsed * refill_per_sec)
	bucket["last"] = now
	if tokens < 1.0:
		bucket["tokens"] = tokens
		return false
	bucket["tokens"] = tokens - 1.0
	return true


static func _pos_in_bounds(p: Vector3) -> bool:
	return p.is_finite() and absf(p.x) <= MAX_COORD and absf(p.y) <= 1000.0 and absf(p.z) <= MAX_COORD


static func _cell_in_bounds(c: Vector3i) -> bool:
	return absi(c.x) <= MAX_CELL_COORD and absi(c.y) <= 200 and absi(c.z) <= MAX_CELL_COORD


func _req_build(structure_index: int, cell: Vector3i, rotation_y: float, world_position: Vector3) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	if not _pos_in_bounds(world_position) or not is_finite(rotation_y) or not _cell_in_bounds(cell):
		return
	var avatar := _avatar(sender)
	if avatar == null or avatar.net_position == Vector3.ZERO:
		return
	var max_reach := (Builder.BUILD_RANGE_CELLS * builder.world.cell_size.x if builder.world != null else 20.0) + REACH_SLACK
	if Builder.flat_distance(avatar.net_position, world_position) > max_reach:
		return
	if structure_index >= 0 and structure_index < builder.structures.size() and not builder.structures[structure_index].gatherable and builder.world != null:
		var cell_pos: Vector3 = builder.world.to_global(builder.world.map_to_local(cell))
		if Builder.flat_distance(avatar.net_position, cell_pos) > max_reach:
			return
	builder.perform_build(structure_index, cell, rotation_y, world_position)


func _req_zones(cells: Array, zone: int) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	if cells.is_empty() or cells.size() > MAX_ZONE_REQUEST_CELLS or not ZoneMap.is_valid(zone):
		return
	# Same reach rule as the other mutating handlers: the sender needs a reported avatar, and only tiles near it can be painted or erased
	var avatar := _avatar(sender)
	if avatar == null or avatar.net_position == Vector3.ZERO:
		return
	var grid: GridMap = builder.zone_overlay if builder.zone_overlay != null else builder.world
	if grid == null:
		return
	var valid_cells: Array = []
	for cell in cells:
		if not (cell is Vector3i and _cell_in_bounds(cell)):
			continue
		var tile_pos: Vector3 = grid.to_global(grid.map_to_local(cell))
		if Builder.flat_distance(avatar.net_position, tile_pos) <= ZONE_PAINT_REACH + REACH_SLACK:
			valid_cells.append(cell)
	if not valid_cells.is_empty():
		builder.perform_paint_zones(valid_cells, zone)


func req_demolish_progress(id: String, amount: float) -> void:
	if not GDSync.is_host() or not is_finite(amount) or not builder.can_demolish(id):
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "tick", 40.0, 30.0):
		return
	var avatar := _avatar(sender)
	if avatar == null or Builder.flat_distance(avatar.net_position, builder.get_target_position(id)) > Builder.PLAYER_WORK_REACH + REACH_SLACK:
		return
	builder.add_demolish_progress(id, clampf(amount, 0.0, MAX_CHOP_STEP))


func req_chop(id: String, amount: float) -> void:
	if not GDSync.is_host() or not is_finite(amount) or not builder.placed_structures.has(id):
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "tick", 40.0, 30.0):
		return
	var avatar := _avatar(sender)
	if avatar == null:
		return
	var pos: Vector3 = builder.placed_structures[id]["position"]
	if Builder.flat_distance(avatar.net_position, pos) > builder.get_gather_reach(id) + REACH_SLACK:
		return
	# (a click-harvest resource comes away whole in one go)
	var step := 1.0 if builder.is_click_harvest(id) else clampf(amount, 0.0, MAX_CHOP_STEP)
	var result: Dictionary = builder.add_chop_progress(id, step)
	var bonus: float = result.get("hunger_bonus", 0.0)
	if result.get("completed", false) and bonus > 0.0:
		GDSync.call_func_on(sender, grant_hunger, bonus)


func _req_assign_builder(site_id: String) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	if _avatar(sender) == null or not builder.construction_sites.has(site_id):
		return
	builder.assign_builder_to_site("player_%d" % sender, site_id)


func _req_release_builder() -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	builder.release_builder("player_%d" % sender)


func _req_go_to(citizen_id: String, world_position: Vector3) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	var ok := false
	if not citizen_id.is_empty() and _avatar(sender) != null and _pos_in_bounds(world_position):
		var citizen = _find_citizen(citizen_id)
		if citizen != null:
			ok = PolicyEngine.execute(Action.new_go_to_position(), citizen, world_position)
	GDSync.call_func_on(sender, answer_assign, ok, PolicyEngine.last_failure)


func _req_prop_grab(prop_name: String, want: bool) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	if not want:
		_drop_held(sender, prop_name)
		return
	var prop := builder.get_node_or_null(NodePath(prop_name)) as ResourceProp
	var avatar := _avatar(sender)
	var carried: Array = _held_by.get(sender, [])
	var ok := prop != null and avatar != null and carried.size() < ResourceProp.MAX_PLAYER_CARRY \
			and not carried.has(prop.name) \
			and prop.can_be_grabbed() and avatar.net_position.distance_to(prop.global_position) <= GRAB_RANGE
	if ok:
		prop.grab()
		carried.append(prop.name)
		_held_by[sender] = carried
	GDSync.call_func_on(sender, answer_prop_grab, prop_name, ok)


func _req_pick_bush(bush_path: String) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	var avatar := _avatar(sender)
	if avatar == null:
		return
	var bush := get_node_or_null(NodePath(bush_path)) as FruitBush
	if bush == null or bush.is_depleted():
		return
	if Builder.flat_distance(avatar.net_position, bush.global_position) > Builder.PLAYER_WORK_REACH + REACH_SLACK:
		return
	var carried: Array = _held_by.get(sender, [])
	if carried.size() >= ResourceProp.MAX_PLAYER_CARRY:
		return
	var fruit: ResourceProp = builder.pick_bush_fruit(bush)
	if fruit == null:
		return
	if not carried.has(fruit.name) and fruit.can_be_grabbed():
		fruit.grab()
		carried.append(fruit.name)
		_held_by[sender] = carried
		GDSync.call_func_on(sender, answer_prop_grab, String(fruit.name), true)


func _req_clear_stump(tree_name: String, stump_path: String) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	var avatar := _avatar(sender)
	if avatar == null:
		return
	var stump: Node3D = builder._stump_nodes.get(tree_name) as Node3D if tree_name != "" else null
	if stump == null and stump_path != "":
		stump = get_node_or_null(NodePath(stump_path)) as Node3D
	if stump == null or not is_instance_valid(stump) or not stump.is_in_group("depleted_object"):
		return
	if Builder.flat_distance(avatar.net_position, stump.global_position) > Builder.PLAYER_WORK_REACH + REACH_SLACK:
		return
	builder.clear_stump(stump)


func req_prop_impulse(prop_name: String, impulse: Vector3, rel_position: Vector3) -> void:
	if not GDSync.is_host() or not impulse.is_finite() or not rel_position.is_finite():
		return
	if impulse.length() > MAX_PROP_IMPULSE or rel_position.length() > MAX_REL_POS:
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "tick", 40.0, 30.0):
		return
	var prop := builder.get_node_or_null(NodePath(prop_name)) as ResourceProp
	var avatar := _avatar(sender)
	if prop == null or prop.is_puppet or avatar == null:
		return
	if avatar.net_position.distance_to(prop.global_position) <= PROP_PUSH_RANGE:
		prop.apply_impulse(impulse, rel_position)


func _req_attack_player(target_peer_id: int) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if sender == target_peer_id or not _allow_rpc(sender, "attack", 3.0, 2.0):
		return
	var attacker := _avatar(sender)
	var target := _avatar(target_peer_id)
	if attacker == null or target == null or attacker.net_position == Vector3.ZERO or target.net_position == Vector3.ZERO:
		return
	if absf(attacker.net_position.y - target.net_position.y) > 2.5:
		return
	if Builder.flat_distance(attacker.net_position, target.net_position) <= PlayerScript.ATTACK_REACH + REACH_SLACK:
		GDSync.call_func_on(target_peer_id, target.apply_damage, PlayerScript.ATTACK_DAMAGE, attacker.net_position, PlayerScript.ATTACK_KNOCKBACK, true)


func _req_attack_citizen(citizen_id: String) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "attack", 3.0, 2.0):
		return
	var attacker := _avatar(sender)
	var citizen = _find_citizen(citizen_id)
	if attacker == null or citizen == null or attacker.net_position == Vector3.ZERO or citizen.get("is_in_hut") == true:
		return
	if absf(attacker.net_position.y - citizen.global_position.y) > 2.5:
		return
	if Builder.flat_distance(attacker.net_position, citizen.global_position) <= PlayerScript.ATTACK_REACH + REACH_SLACK and citizen.has_method("hit_by_player"):
		citizen.hit_by_player(PlayerScript.ATTACK_DAMAGE, attacker.net_position, PlayerScript.ATTACK_KNOCKBACK)


func _req_ignite(id: String) -> void:
	if not GDSync.is_host() or not builder.can_ignite(id):
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	var avatar := _avatar(sender)
	if avatar == null or avatar.net_position == Vector3.ZERO:
		return
	var target_pos := builder.get_target_position(id)
	if target_pos == Vector3.INF or Builder.flat_distance(avatar.net_position, target_pos) > Builder.PLAYER_WORK_REACH + REACH_SLACK:
		return
	builder.ignite_target(id)


func _req_extinguish(id: String) -> void:
	if not GDSync.is_host() or not builder.is_burning(id):
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	var avatar := _avatar(sender)
	if avatar == null or avatar.net_position == Vector3.ZERO:
		return
	var target_pos := builder.get_target_position(id)
	if target_pos == Vector3.INF or Builder.flat_distance(avatar.net_position, target_pos) > Builder.PLAYER_WORK_REACH + REACH_SLACK:
		return
	builder.extinguish_target(id)


func _find_citizen(citizen_id: String):
	for c in builder.citizens:
		if is_instance_valid(c) and c.data != null and c.data.id == citizen_id:
			return c
	return null


var _asked_for_torch := false
var _torch_given := {} # host: peer id -> true once a competitive player has had their torch
var _torch_pending := {} # host: peer id -> true while waiting for their avatar to report in

## Competitive client: ask (once) for a torch where we landed, after the host's world has arrived
func _ask_for_start_torch() -> void:
	if _asked_for_torch or Globals.game_mode != "competitive" or Globals.player == null or Globals.network == null:
		return
	if builder == null or not builder.world_physics_ready or Globals.network.get("_snapshot_received") != true:
		return
	_asked_for_torch = true
	var landing: Vector3 = Globals.player.get("spawn_point")
	GDSync.call_func_on(GDSync.get_host(), _req_start_torch, landing)


func _req_start_torch(landing: Vector3) -> void:
	if not GDSync.is_host() or Globals.game_mode != "competitive" or not _pos_in_bounds(landing) or builder == null:
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0) or _torch_given.has(sender) or _torch_pending.has(sender):
		return
	_torch_pending[sender] = true
	# The request can arrive before the sender's avatar has reported where it is, and the client only asks once: wait for it
	for attempt in 40: # 20 s
		var avatar := _avatar(sender)
		if avatar != null and avatar.net_position != Vector3.ZERO and Builder.flat_distance(avatar.net_position, landing) <= Builder.ARRIVAL_BOAT_DISTANCE + GRAB_RANGE: # may still be in the boat
			_torch_pending.erase(sender)
			_torch_given[sender] = true
			builder.spawn_single_prop(landing + Vector3(1.0, 1.5, 0.0), "torch", 1, true)
			return
		await get_tree().create_timer(0.5).timeout
		if not is_inside_tree() or not GDSync.is_host() or not is_instance_valid(builder):
			_torch_pending.erase(sender)
			return
	_torch_pending.erase(sender)


## Holder's client: the ignite key went down / up, or the torch went into water
func req_torch(prop_name: String, reaching: bool, douse: bool) -> void:
	if _online() and GDSync.get_host() >= 0:
		GDSync.call_func_on(GDSync.get_host(), _req_torch, prop_name, reaching, douse)


func _req_torch(prop_name: String, reaching: bool, douse: bool) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	var torch := builder.get_node_or_null(NodePath(prop_name)) as PlayerTorch
	if torch == null or not (_held_by.get(sender, []) as Array).has(torch.name):
		return # not carrying it
	torch.reaching = reaching
	if douse:
		torch.set_lit(false)


func _req_use(prop_name: String, action: String, target_id: String) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	var avatar := _avatar(sender)
	if avatar == null or avatar.net_position == Vector3.ZERO:
		return
	var carried: Array = _held_by.get(sender, [])
	var prop := builder.get_node_or_null(NodePath(prop_name)) as ResourceProp
	if prop == null or not carried.has(prop.name):
		return
	match action:
		"eat":
			if prop.resource_type != "food" or prop.collected:
				return
			carried.erase(prop.name)
			if carried.is_empty():
				_held_by.erase(sender)
			else:
				_held_by[sender] = carried
			builder.consume_prop(String(prop.name))
		"drink":
			if not (prop is WaterBucket) or not (prop as WaterBucket).filled:
				return
			(prop as WaterBucket).set_filled(false)
		"splash":
			if not (prop is WaterBucket) or not (prop as WaterBucket).filled:
				return
			if target_id == "" or not builder.is_burning(target_id):
				return
			var target_pos := builder.get_target_position(target_id)
			if target_pos == Vector3.INF or Builder.flat_distance(avatar.net_position, target_pos) > PlayerScript.SPLASH_REACH + REACH_SLACK:
				return
			var bucket := prop as WaterBucket
			bucket.set_filled(false)
			bucket.play_splash(target_pos)
			builder.douse_target(target_id)


func _drop_held(peer_id: int, prop_name: String = "") -> void:
	var carried: Array = _held_by.get(peer_id, [])
	# Convert String RPC argument to StringName so Array.has/erase matches prop.name.
	var to_drop: Array = carried.duplicate() if prop_name == "" else ([StringName(prop_name)] if carried.has(StringName(prop_name)) else [])
	for dropped in to_drop:
		carried.erase(dropped)
		var prop := builder.get_node_or_null(NodePath(String(dropped))) as ResourceProp
		if prop != null and prop.held and not prop.collected:
			prop.release()
	if carried.is_empty():
		_held_by.erase(peer_id)
	else:
		_held_by[peer_id] = carried


func _carry_held_props() -> void:
	for peer_id in _held_by.keys():
		var avatar := _avatar(peer_id)
		if avatar == null:
			_drop_held(peer_id)
			continue

		var carried: Array = _held_by.get(peer_id, [])
		var last_pos: Vector3 = _carry_last_pos.get_or_add(peer_id, avatar.net_position)
		var moved := Vector3(avatar.net_position.x - last_pos.x, 0.0, avatar.net_position.z - last_pos.z)
		if moved.length() > 0.03:
			_carry_facing[peer_id] = moved.normalized()
			_carry_last_pos[peer_id] = avatar.net_position

		var forward: Vector3 = _carry_facing.get(peer_id, Vector3.FORWARD)
		var stack_y := 0.0
		for prop_name in carried.duplicate():
			var prop := builder.get_node_or_null(NodePath(String(prop_name))) as ResourceProp
			if prop == null or prop.collected:
				carried.erase(prop_name)
				continue
			if prop is PlayerTorch:
				(prop as PlayerTorch).carry_beside(avatar.net_position, forward)
			else:
				prop.carry_to(avatar.net_position + ResourceProp.carry_offset_at(stack_y, forward), forward)
				stack_y += prop.carry_stack_height()

		if carried.is_empty():
			_held_by.erase(peer_id)
			_carry_facing.erase(peer_id)
			_carry_last_pos.erase(peer_id)
		else:
			_held_by[peer_id] = carried


# =====================================================================================================
# Competitive arrival boats
# =====================================================================================================

func _sync_local_boat(delta: float) -> void:
	if builder == null or not is_instance_valid(builder._local_arrival_boat):
		return
	_boat_send_timer -= delta
	if _boat_send_timer > 0.0:
		return
	_boat_send_timer = BOAT_SEND_INTERVAL
	var boat := builder._local_arrival_boat
	var pos := boat.global_position
	var rot := boat.rotation
	if not _pos_in_bounds(pos) or not rot.is_finite():
		return
	if _last_local_boat_pos != Vector3.INF and _last_local_boat_pos.distance_squared_to(pos) < 0.0004 and _last_local_boat_rot.distance_squared_to(rot) < 0.0004:
		return
	_last_local_boat_pos = pos
	_last_local_boat_rot = rot
	if GDSync.is_host():
		var own_id := GDSync.get_client_id()
		_boats[own_id] = [pos, rot]
		if _has_other_peers():
			GDSync.call_func(boat_state, own_id, pos, rot)
	elif GDSync.get_host() >= 0:
		GDSync.call_func_on(GDSync.get_host(), _req_boat_state, pos, rot)


func notify_local_boat_despawned() -> void:
	_last_local_boat_pos = Vector3.INF
	_last_local_boat_rot = Vector3.INF
	if not _online():
		return
	if GDSync.is_host():
		var own_id := GDSync.get_client_id()
		_boats.erase(own_id)
		if _has_other_peers():
			GDSync.call_func(boat_despawn, own_id)
	elif GDSync.get_host() >= 0:
		GDSync.call_func_on(GDSync.get_host(), _req_boat_despawn)


func _req_boat_state(pos: Vector3, rot: Vector3) -> void:
	if not GDSync.is_host() or not _pos_in_bounds(pos) or not rot.is_finite():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "boat", 30.0, 20.0):
		return
	_boats[sender] = [pos, rot]
	boat_state(sender, pos, rot)
	if _has_other_peers():
		GDSync.call_func(boat_state, sender, pos, rot)


func _req_boat_despawn() -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if not _allow_rpc(sender, "mutate", 20.0, 10.0):
		return
	if _boats.erase(sender):
		boat_despawn(sender)
		if _has_other_peers():
			GDSync.call_func(boat_despawn, sender)


func boat_state(peer_id: int, pos: Vector3, rot: Vector3) -> void:
	if peer_id == GDSync.get_client_id():
		return
	if not _pos_in_bounds(pos) or not rot.is_finite() or builder == null or builder.arrival_boat_scene == null:
		return
	var entry = _boat_puppets.get(peer_id)
	if entry == null or not is_instance_valid(entry["node"]):
		if not peer_id in GDSync.lobby_get_all_clients():
			return
		if not _boat_puppets.has(peer_id) and _boat_puppets.size() >= Network.MAX_LOBBY_PLAYERS:
			_flag_host("too many boats", 1)
			return
		var boat := builder.arrival_boat_scene.instantiate() as Boat
		if boat == null:
			return
		boat.freeze = true
		boat.collision_layer = 0
		boat.collision_mask = 0
		boat.drift_target = Vector3.INF
		boat.set_physics_process(false)
		boat.add_to_group("arrival_boat")
		builder.get_parent().add_child(boat)
		boat.global_position = pos
		boat.rotation = rot
		_boat_puppets[peer_id] = {"node": boat, "pos": pos, "rot": rot}
	else:
		entry["pos"] = pos
		entry["rot"] = rot


func boat_despawn(peer_id: int) -> void:
	var entry = _boat_puppets.get(peer_id)
	if entry == null:
		return
	_boat_puppets.erase(peer_id)
	if is_instance_valid(entry["node"]):
		entry["node"].queue_free()


func _smooth_boat_puppets(delta: float) -> void:
	if _boat_puppets.is_empty():
		return
	var weight := minf(delta * BOAT_LERP_SPEED, 1.0)
	for peer_id in _boat_puppets.keys():
		var entry: Dictionary = _boat_puppets[peer_id]
		var boat: Boat = entry["node"]
		if not is_instance_valid(boat):
			_boat_puppets.erase(peer_id)
			continue
		var target_pos: Vector3 = entry["pos"]
		var target_rot: Vector3 = entry["rot"]
		boat.global_position = boat.global_position.lerp(target_pos, weight)
		boat.rotation = Vector3(
			lerp_angle(boat.rotation.x, target_rot.x, weight),
			lerp_angle(boat.rotation.y, target_rot.y, weight),
			lerp_angle(boat.rotation.z, target_rot.z, weight)
		)


func _clear_all_boat_puppets() -> void:
	for peer_id in _boat_puppets.keys():
		var entry: Dictionary = _boat_puppets[peer_id]
		if is_instance_valid(entry["node"]):
			entry["node"].queue_free()
	_boat_puppets.clear()
