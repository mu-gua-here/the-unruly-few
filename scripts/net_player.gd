extends CharacterBody3D
class_name NetPlayer

## One avatar per connected player, created by the host (see network.gd) and replicated to everybody by the
## GD-Sync NodeInstantiator (`Network/Spawner` in main.tscn). `owner_id` identifies the owning peer.
##
## The HOST has authority over every avatar. Clients report their state (position, health, hunger, energy) to
## the host via `submit_state`, the host stores it (and its own Player state) in the properties below, and the
## PropertySynchronizer child ("Sync", see net_player.tscn) replicates them to ALL clients.
## Nobody draws their own avatar and it has no collision for its owner: they already have their real Player.
##
## Pushing works exactly like it does for citizens: an avatar is a solid CharacterBody3D that exposes `mass`,
## `velocity` and receive_push(), so Carrier._push_colliding_bodies() shoves it and you recoil. The shove is then
## sent to the player it belongs to (their own Player is what actually moves), via the server.

## Replicated by "Sync". net_position == Vector3.ZERO means "nothing received yet".
var net_position := Vector3.ZERO
var player_name := ""
var net_health := 100
var net_hunger := 100
var net_energy := 100
var player_color := Color(0.1, 0.2, 1.0) # this player's colour, chosen on their own client (see Network)

## Used by the push maths (PhysicsPush.mass_of): same as a Player's default.
@export var mass := 50.0
## How quickly remote avatars catch up with the received position (higher = snappier).
@export var smoothing := 15.0
## Seconds between state reports sent by the owning client.
@export var send_interval := 0.1
## Shoves are collected and sent this often, not every physics frame.
@export var push_send_interval := 0.1
@export var nameplate: Nameplate
@export var body_mesh: MeshInstance3D

const MAX_PUSH_SPEED := 15.0 # same cap as Carrier.MAX_IMPACT_SPEED
const SERVER_PUSH_RANGE := 4.0 # server rejects pushes between avatars further apart than this (allows for lag)
const SOLID_LAYER := 4 # collision layer 3, the one citizens are on
const MAX_POS_COORD := 10000.0

var owner_id := 0
var _snapped := false
var _send_timer := 0.0
var _last_report: Array = []
var _idle_report_left := 0.0
var _push_timer := 0.0
var _pending_push := Vector3.ZERO
var _prev_position := Vector3.ZERO
var _shown_name := "\n" # impossible name, so the first update always draws
var _shown_health := -1
var _shown_hunger := -1
var _shown_energy := -1
var _shown_color := Color(0, 0, 0, 0) # impossible colour (alpha 0), so the first update always applies
var _last_push_msec := 0 # server side: when this avatar's owner last pushed somebody





func _ready() -> void:
	# Not solid or visible until the owner's first position arrives (it would sit at the origin), and never for its owner
	visible = false
	collision_layer = 0
	collision_mask = 0
	GDSync.expose_func(submit_state)
	GDSync.expose_func(request_push)
	GDSync.expose_func(apply_push, ENUMS.EXPOSE_PERMISSION.HOST)
	GDSync.expose_func(apply_damage, ENUMS.EXPOSE_PERMISSION.HOST)


func _is_mine() -> bool:
	return owner_id == GDSync.get_client_id()


# --- Reporting state (owner -> host) ---

func submit_state(pos: Vector3, health: int, hunger: int, energy: int) -> void:
	if not GDSync.is_host():
		return
	if GDSync.get_sender_id() != owner_id:
		return # only the owner may change their avatar
	if not pos.is_finite() or absf(pos.x) > MAX_POS_COORD or absf(pos.y) > MAX_POS_COORD or absf(pos.z) > MAX_POS_COORD:
		return
	net_position = pos
	net_health = clampi(health, 0, 100)
	net_hunger = clampi(hunger, 0, 100)
	net_energy = clampi(energy, 0, 100)


# --- Being shoved ---

# Called by Carrier._push_colliding_bodies / PhysicsPush when somebody (or a citizen, or a log) shoves this avatar.
# Collected, then sent to its owner in _flush_push().
func receive_push(dv: Vector3) -> void:
	if _is_mine():
		return # your own avatar has no collision, this should not happen
	_pending_push += dv


func _flush_push(delta: float) -> void:
	_push_timer -= delta
	if _push_timer > 0.0 or _pending_push == Vector3.ZERO:
		return
	_push_timer = push_send_interval
	var dv := _pending_push.limit_length(MAX_PUSH_SPEED)
	_pending_push = Vector3.ZERO
	if GDSync.is_host():
		GDSync.call_func_on(owner_id, apply_push, dv) # a citizen or log on the host shoved them
	else:
		GDSync.call_func_on(GDSync.get_host(), request_push, dv) # another player shoved them: let the host relay it


# Runs on the host: `self` is the avatar that was pushed, the sender is the one who pushed.
func request_push(dv: Vector3) -> void:
	if not GDSync.is_host():
		return
	var sender: int = GDSync.get_sender_id()
	if sender == owner_id or not dv.is_finite() or dv.length() > MAX_PUSH_SPEED + 0.5:
		return
	var pusher: NetPlayer = null
	for child in get_parent().get_children():
		if child is NetPlayer and child.owner_id == sender:
			pusher = child
			break
	if pusher == null or pusher.net_position.distance_to(net_position) > SERVER_PUSH_RANGE:
		return # not actually next to each other
	var now := Time.get_ticks_msec()
	if now - pusher._last_push_msec < 50:
		return # flood guard
	pusher._last_push_msec = now
	GDSync.call_func_on(owner_id, apply_push, dv)


# Runs on the pushed player's own client
func apply_push(dv: Vector3) -> void:
	if not dv.is_finite():
		return
	var player := Globals.player as Carrier
	if _is_mine() and player != null:
		player.receive_push(dv)


# --- Damage (host -> victim) ---

# A citizen or player hit this player. The host decides that, the victim's own client applies it
# to their real Player, which is where health lives.
func apply_damage(amount: float, source_position: Vector3, knockback_force: float, from_player := false) -> void:
	if not is_finite(amount) or not source_position.is_finite() or not is_finite(knockback_force):
		return
	if from_player and Globals.game_mode == "peaceful":
		return # players can't hurt each other in peaceful mode
	var player := Globals.player
	if _is_mine() and player != null and player.has_method("take_damage"):
		player.take_damage(amount, source_position, knockback_force)


# --- Per-frame ---

func _physics_process(delta: float) -> void:
	if _is_mine():
		if collision_layer != 0:
			collision_layer = 0
		_send_timer -= delta
		if _send_timer > 0.0:
			return
		_send_timer = send_interval
		var player := Globals.player as Carrier
		if player != null:
			var reported_pos: Vector3 = Vector3.ZERO if player.get("is_in_hut") == true else player.global_position
			if GDSync.is_host():
				if reported_pos != Vector3.ZERO:
					global_position = reported_pos
				net_position = reported_pos
				net_health = clampi(roundi(player.health), 0, 100)
				net_hunger = clampi(roundi(player.hunger), 0, 100)
				net_energy = clampi(roundi(player.energy), 0, 100)
				if Globals.network != null:
					player_name = Globals.network.player_name
					player_color = Globals.network.player_color
			else:
				# Only report when something changed, plus a slow heartbeat so the host never thinks we vanished
				var report := [reported_pos, roundi(player.health), roundi(player.hunger), roundi(player.energy)]
				_idle_report_left -= send_interval
				if report != _last_report or _idle_report_left <= 0.0:
					_last_report = report
					_idle_report_left = 2.0
					GDSync.call_func_on(GDSync.get_host(), submit_state, report[0], report[1], report[2], report[3])
		return

	# Somebody else's avatar (on the host too): follow their reported position
	if net_position == Vector3.ZERO:
		if _snapped:
			_snapped = false
			collision_layer = 0
			velocity = Vector3.ZERO
		return
	if not _snapped:
		_snapped = true
		global_position = net_position
		_prev_position = global_position
		collision_layer = SOLID_LAYER
		return
	# Smoothed on the host too: reports arrive ~10 times a second, snapping to each one looked like a very low framerate
	global_position = global_position.lerp(net_position, 1.0 - exp(-smoothing * delta))
	if delta > 0.0:
		# What Carrier reads as this body's velocity when working out how hard somebody ran into it
		velocity = velocity.lerp((global_position - _prev_position) / delta, 0.3)
	_prev_position = global_position
	_flush_push(delta)


func _process(_delta: float) -> void:
	visible = _snapped and not _is_mine()
	if visible:
		_update_nameplate()


func _update_nameplate() -> void:
	# The host's roster (Network.apply_roster) is what late joiners can rely on; the replicated values are the fallback
	var name_now := player_name
	var color_now := player_color
	if Globals.network != null:
		var roster_name: String = Globals.network.roster_name(owner_id)
		if roster_name != "":
			name_now = roster_name
		var roster_color = Globals.network.roster_color(owner_id)
		if roster_color is Color:
			color_now = roster_color
	if color_now != _shown_color:
		_shown_color = color_now
		# The scene's material is shared by every avatar, so tint a private copy
		var base := body_mesh.get_active_material(0)
		if base is BaseMaterial3D:
			var tinted: BaseMaterial3D = base.duplicate()
			tinted.albedo_color = color_now
			body_mesh.material_override = tinted
	if name_now != _shown_name:
		_shown_name = name_now
		nameplate.set_player_name(name_now if name_now != "" else "...")
	if net_health != _shown_health or net_hunger != _shown_hunger or net_energy != _shown_energy:
		_shown_health = net_health
		_shown_hunger = net_hunger
		_shown_energy = net_energy
		nameplate.set_stats(net_health, net_hunger, net_energy)
