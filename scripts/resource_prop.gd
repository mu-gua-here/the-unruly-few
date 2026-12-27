extends RigidBody3D
class_name ResourceProp

## A single physical unit of a gathered resource (one log, one fruit, etc).
## Builder.spawn_resource_prop() creates these one at a time as a gatherable
## structure (tree, bush) reaches fractional chop/pick progress -- see
## Builder.add_chop_progress() / _spawn_incremental_resource_props()
##
## Multiplayer: the SERVER simulates every prop. A client's copy is a puppet (is_puppet): frozen as a kinematic
## body, glided toward the transform the server sends (see WorldSync), and when somebody shoves it, the shove is
## reported to the server (net_push) instead of being applied here.

# A prop can only be collected once it's actually settled -- otherwise a log that's still falling or mid-flight
# from a push, but happens to pass over the stockpile's X/Z, gets counted while still airborne.
# (The collection area is the stockpile block, see Builder.is_in_stockpile.)
# Raised from 0.4: props had to be almost motionless before a stockpile accepted them. Anything slower than this (m/s) that
# is inside the stockpile block counts and tidies onto the pile.
const SETTLE_SPEED_THRESHOLD := 3.0
const PUPPET_SMOOTHING := 15.0
const PILE_CHECK_INTERVAL := 0.5 # how often a loose prop checks whether it should tidy onto its pile
const FRUIT_DESPAWN_TIME := 30.0 # seconds a loose fruit stays on the ground outside a stockpile before despawning
const LOG_DESPAWN_TIME := 120.0 # seconds a loose log stays outside a stockpile before despawning
const DESPAWN_WARN_TIME := 6.0 # seconds before despawn when the prop starts flashing
const CARRIER_COLLISION_LAYER := 4
const CARRIER_COLLISION_MASK := 7

# Hard speed caps. A lag spike (very common on the web build) makes the physics step resolve penetration in one go and can fire a
# prop off at absurd speed; clamping it in _integrate_forces keeps it from ever leaving the island that way.
const MAX_LINEAR_SPEED := 12.0 # m/s: a log dropped from RESOURCE_SPAWN_HEIGHT lands at ~7.7, a hard shove stays well below this
const MAX_ANGULAR_SPEED := 12.0 # rad/s

const CARRY_HEIGHT := 1.0 # the first carried item is held at arm level: this far above its carrier's origin (player.gd, citizen.gd, world_sync.gd)
const CARRY_FORWARD := 0.65 # ...and this far in front of the carrier
const CARRY_SPACING := 0.22 # each further carried item sits this much higher, forming a small stack in front of them
# First person: the eyes sit ~0.6 above the carrier's origin, so the load is held well below that and off to the right
const FP_CARRY_HEIGHT := -0.6
const FP_CARRY_FORWARD := 0.9
const FP_CARRY_SIDE := 0.6
const FP_CARRY_SPACING := 0.1
const MAX_CARRY := 9 # armful a CITIZEN gathers before delivering
const MAX_PLAYER_CARRY := 10 # inventory slots a PLAYER can carry (10 slots in InventoryBar)
const MAX_CARRY_LOGS := 1 # logs a citizen hauls per trip
const GRAB_ANIM_TIME := 0.25 # seconds a grabbed item takes to hop from where it lay into the carrier's hands
const GRAB_ANIM_ARC := 0.25 # how high (m) it arcs on the way
const GRAB_ANIM_POP := 0.3 # extra scale at the peak of the hop (0.3 = 30% bigger)

## Where the index-th carried item (0 = first grabbed) is held, relative to its carrier's position: at arm level, in front of
## them (`forward` = the way they face; flattened, so only its direction on the ground matters)
## `first_person` (0..1, View.first_person_amount()) moves the load down and to the right, below the eye line, so a big armful
## (hay) does not fill the player's own view.
static func carry_offset(index: int, forward: Vector3 = Vector3.FORWARD, first_person := 0.0) -> Vector3:
	return carry_offset_at(index * CARRY_SPACING, forward, first_person)

static func carry_offset_at(stack_height: float, forward: Vector3 = Vector3.FORWARD, first_person := 0.0) -> Vector3:
	var flat := Vector3(forward.x, 0.0, forward.z)
	flat = flat.normalized() if flat.length() > 0.001 else Vector3.FORWARD
	var offset := flat * CARRY_FORWARD + Vector3.UP * (CARRY_HEIGHT + stack_height)
	if first_person > 0.0:
		var right := flat.cross(Vector3.UP)
		var fp_stack := stack_height if stack_height > CARRY_SPACING * 1.5 else stack_height * (FP_CARRY_SPACING / CARRY_SPACING)
		var low := flat * FP_CARRY_FORWARD + right * FP_CARRY_SIDE + Vector3.UP * (FP_CARRY_HEIGHT + fp_stack)
		offset = offset.lerp(low, first_person)
	return offset

## Vertical space this prop takes in a carried stack (override for tall props like buckets).
func carry_stack_height() -> float:
	return CARRY_SPACING

## True for a log (a stacked resource type): heavy, see LOG_MASS
func _owning_builder():
	return get_meta("builder") if has_meta("builder") else null

func is_log() -> bool:
	var owning_builder = _owning_builder()
	return owning_builder != null and owning_builder.is_stacked_type(String(get_meta("resource_type", "")))

const LOG_MASS := 50.0 # kg a carried log adds to its carrier (a 50 kg carrier holding one moves at half speed, falls harder: Carrier._weight_factor)
const FRUIT_MASS := 0.3 # kg per carried fruit: next to nothing

## Total mass (kg) of what a carrier holds: this is what slows it, makes it fall faster and hurts its landings (see Carrier)
static func carry_mass(carried: Array) -> float:
	var total := 0.0
	for held_prop in carried:
		if is_instance_valid(held_prop):
			total += LOG_MASS if (held_prop as ResourceProp).is_log() else FRUIT_MASS
	return total

var collected: bool = false # set once the prop was used up (consume()): it no longer counts or moves
## True while this prop holds a slot on its stockpile's pile: first flying to it, then (once _arrived) lying on it frozen in
## place: solid, but not simulated. Taking one out leaves the ones above where they are (Builder takes the topmost first).
var in_pile := false:
	set(value):
		in_pile = value
		_sync_nav_obstacle()

## Keep the scene's optional obstacle disabled: stockpile logs remain physical, but
## per-log navigation obstacles scale poorly and steer citizens away from push targets.
func _sync_nav_obstacle() -> void:
	var obstacle := get_node_or_null("NavigationObstacle3D") as NavigationObstacle3D
	if obstacle != null:
		obstacle.avoidance_enabled = false
var _arrived := false # reached its slot and is now lying there frozen
var _tween: Tween
var _pile_layer := 1
var _pile_mask := 1
var _pile_check := 0.0
var _loose_age := 0.0
var _flash_phase := 0.0
var held: bool = false # carried in front of someone (press E, see player.gd / citizen.gd) -- frozen and non-colliding, not simulated
var _grab_from := Vector3.ZERO
var _grab_start_ms := -100000 # when grab() ran; the hop into the hands plays for GRAB_ANIM_TIME after it
var _held_layer := 1
var _held_mask := 1
var _tracks_carrier_contacts := false
var is_puppet := false # set by Builder before the prop enters the tree
var predicted_frame := -10 # client: last physics frame the local player placed this puppet itself (their own torch)
var _target_position := Vector3.ZERO
var _target_quaternion := Quaternion.IDENTITY
var _has_target := false

func _ready() -> void:
	_sync_nav_obstacle()
	if is_puppet:
		# Moved by the server's updates, not by physics. Kinematic, so players still can't walk through it.
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true
		return
	# Small props don't collide with carriers, so contact reporting would never be used for them.
	var touches_carriers := (collision_layer & CARRIER_COLLISION_MASK) != 0 \
			or (collision_mask & CARRIER_COLLISION_LAYER) != 0
	_tracks_carrier_contacts = touches_carriers
	_set_contact_monitoring(touches_carriers)

func _set_contact_monitoring(enabled: bool) -> void:
	if enabled:
		max_contacts_reported = 8
		contact_monitor = true
	else:
		contact_monitor = false
		max_contacts_reported = 0

func become_authoritative() -> void:
	if not is_puppet:
		return
	is_puppet = false
	_has_target = false
	var touches_carriers := (collision_layer & CARRIER_COLLISION_MASK) != 0 \
			or (collision_mask & CARRIER_COLLISION_LAYER) != 0
	_tracks_carrier_contacts = touches_carriers
	_set_contact_monitoring(touches_carriers)
	if not held and not in_pile and not collected:
		freeze = false
		sleeping = false

func _exit_tree() -> void:
	var sync := Globals.world_sync as WorldSync
	if sync != null:
		sync.forget_prop(String(name))

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if freeze:
		return # puppets, carried and piled props are not simulated
	if state.linear_velocity.length_squared() > MAX_LINEAR_SPEED * MAX_LINEAR_SPEED:
		state.linear_velocity = state.linear_velocity.limit_length(MAX_LINEAR_SPEED)
	if state.angular_velocity.length_squared() > MAX_ANGULAR_SPEED * MAX_ANGULAR_SPEED:
		state.angular_velocity = state.angular_velocity.limit_length(MAX_ANGULAR_SPEED)

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if is_puppet:
		if _has_target and Engine.get_physics_frames() - predicted_frame > 1:
			var t := 1.0 - exp(-PUPPET_SMOOTHING * delta)
			global_position = global_position.lerp(_target_position, t)
			quaternion = quaternion.slerp(_target_quaternion, t)
		return
	if held or collected:
		return
	if in_pile:
		_reset_loose_despawn()
		return # flying to its slot, or lying frozen on it: nothing to simulate
	if not sleeping and contact_monitor and max_contacts_reported > 0:
		PhysicsPush.solve_rigid_contacts(self) # loose props are shoved around like any physics body
	var owning_builder = _owning_builder()
	var resource_type := String(get_meta("resource_type", ""))
	var in_stockpile: Variant = owning_builder != null and resource_type != "" and owning_builder.is_in_pile_block(resource_type, global_position)
	if in_stockpile or resource_type == "torch" or resource_type == "bucket":
		_reset_loose_despawn()
	else:
		_tick_loose_despawn(delta)
		if collected:
			return
	_pile_check -= delta
	if _pile_check > 0.0:
		return
	_pile_check = PILE_CHECK_INTERVAL
	if owning_builder == null:
		return
	if not owning_builder.is_piled_type(resource_type):
		return
	if in_stockpile and is_settled():
		_stack_on_pile(owning_builder)

## True once this prop is lying still (not carried, not shrinking away): Builder counts a stockpile's contents from
## the settled props inside it, so a log that is flying around or knocked out of the block simply stops counting.
func is_settled() -> bool:
	return not held and not collected and not is_puppet and (_arrived or sleeping or linear_velocity.length() < SETTLE_SPEED_THRESHOLD)

# A prop pushed into its stockpile tidies itself onto the pile (Builder.claim_stack_slot): it flies to its slot without
# colliding (so it can't knock the others about) and, once there, stays frozen as a solid, static block. A full pile
# (the fruit pyramid has a fixed size) leaves it lying where it is.
func _stack_on_pile(owning_builder) -> void:
	var slot = owning_builder.claim_stack_slot(self)
	if slot == null:
		return
	_reset_loose_despawn()
	in_pile = true
	_arrived = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	_set_contact_monitoring(false)
	_pile_layer = collision_layer
	_pile_mask = collision_mask
	collision_layer = 0
	collision_mask = 0
	_tween = create_tween()
	_tween.tween_property(self, "global_transform", slot, 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_callback(_land_on_pile)

## True once this prop has reached its slot on the pile and is lying there frozen
func has_arrived() -> bool:
	return _arrived

func _land_on_pile() -> void:
	if collected or held:
		return
	collision_layer = _pile_layer
	collision_mask = _pile_mask
	# Stays frozen: a piled prop is a solid static block, with no simulation and no contact reporting (see _leave_pile)
	_set_contact_monitoring(false)
	_arrived = true
	var popup_amount := int(get_meta("pile_popup_amount", -1))
	if has_meta("pile_popup_amount"):
		remove_meta("pile_popup_amount")
	if popup_amount != 0:
		var owning_builder = _owning_builder()
		if owning_builder != null and owning_builder.has_method("on_prop_collected"):
			owning_builder.on_prop_collected(self, popup_amount)

# Gives up this prop's slot on the pile (grabbed, used up). A prop still flying to its slot gets its collision back.
func _leave_pile() -> void:
	if has_meta("pile_popup_amount"):
		remove_meta("pile_popup_amount")
	if not in_pile:
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if not _arrived:
		collision_layer = _pile_layer
		collision_mask = _pile_mask
	_set_contact_monitoring(_tracks_carrier_contacts)
	var owning_builder = _owning_builder()
	if owning_builder != null:
		owning_builder.release_stack_slot(self)
	in_pile = false
	_arrived = false

## Its pile tile stopped being a stockpile (the zone was painted over): a loose physics body again, where it lies
func unpile() -> void:
	if not in_pile:
		return
	_leave_pile()
	_reset_loose_despawn()
	freeze = false
	sleeping = false

## Anything can be picked up with E: the carrier holds it in front of them and drops it again with Q (or just leaves it
## lying in its stockpile, which counts it as usual). Carrying has no cap; weight is the cost (carry_mass). A log lying on the pile can be
## taken off it too (stealing from the pile).
## Only the simulating copy (offline / host) can be grabbed; a client asks the server (WorldSync.req_prop_grab).
func can_be_grabbed(allow_puppet: bool = false) -> bool:
	if collected or held or (is_puppet and not allow_puppet):
		return false
	if in_pile:
		return _arrived # still flying onto the pile: no; lying on it: yes, whatever it is
	return true

const CARRY_LOG_ALONG_HEADING := false # false: a carried log lies flat across its carrier's arms; true: flat, pointing the way they walk
const CARRY_TURN_RATE := 14.0 # how fast a carried log swings round to follow its carrier's heading (per second)

var _log_axis_local := Vector3.INF # the log's long axis in its own frame (horizontal), read once from its cylinder collider

## The log's long axis in its own frame: the axis of its cylinder collider (log.tscn turns it onto Z), flattened
func _long_axis() -> Vector3:
	if _log_axis_local == Vector3.INF:
		_log_axis_local = Vector3.FORWARD
		for node in find_children("*", "CollisionShape3D", true, false):
			var shape_node := node as CollisionShape3D
			if shape_node.shape is CylinderShape3D or shape_node.shape is CapsuleShape3D:
				var axis := shape_node.transform.basis * Vector3.UP # a cylinder / capsule runs along its local Y
				var flat := Vector3(axis.x, 0.0, axis.z)
				if flat.length() > 0.1:
					_log_axis_local = flat.normalized()
				break
	return _log_axis_local

## A carried log lies flat (no tilt, whatever way it was grabbed) and turns to follow the way its carrier faces / last walked,
## also while they stand still. Only the yaw is steered; the swing is smoothed so it doesn't snap.
func _face_carry_direction(forward: Vector3) -> void:
	if not is_log():
		return
	var heading := Vector3(forward.x, 0.0, forward.z)
	if heading.length() < 0.001:
		return
	heading = heading.normalized()
	var wanted := heading if CARRY_LOG_ALONG_HEADING else Vector3(-heading.z, 0.0, heading.x) # across the arms: the carrier's right
	var target := Quaternion(Vector3.UP, _long_axis().signed_angle_to(wanted, Vector3.UP))
	var delta := get_physics_process_delta_time() if Engine.is_in_physics_frame() else get_process_delta_time()
	global_basis = Basis(global_basis.get_rotation_quaternion().slerp(target, 1.0 - exp(-CARRY_TURN_RATE * delta)))

# A carried prop stays solid for everyone except the one holding it (collision exceptions with its carrier), and its spot in the
# hands is swept against the world (Base / Structures GridMaps + trees) so it can't be carried into a wall -- otherwise a log dropped
# in a tight space was released already inside the geometry and got stuck. Only happens when the carrier passes itself to carry_to().
const CARRY_WORLD_MASK := 6 # physics layers 2 (trees) and 3 (world GridMaps)
var _carrier: PhysicsBody3D = null
var _carry_shape: CollisionShape3D = null

func _attach_to_carrier(carrier: PhysicsBody3D) -> void:
	if carrier == _carrier:
		return
	_detach_from_carrier()
	_carrier = carrier
	carrier.add_collision_exception_with(self)
	add_collision_exception_with(carrier)
	collision_layer = _held_layer
	collision_mask = _held_mask

func _detach_from_carrier() -> void:
	if _carrier != null and is_instance_valid(_carrier):
		_carrier.remove_collision_exception_with(self)
		remove_collision_exception_with(_carrier)
	_carrier = null

## `target`, pulled back along its line from the carrier until the prop's own collider no longer overlaps the world
func _clamp_carry_target(target: Vector3) -> Vector3:
	if not is_inside_tree() or not is_instance_valid(_carrier):
		return target
	if _carry_shape == null:
		for node in find_children("*", "CollisionShape3D", true, false):
			if (node as CollisionShape3D).shape != null:
				_carry_shape = node as CollisionShape3D
				break
		if _carry_shape == null:
			return target
	var start := Vector3(_carrier.global_position.x, target.y, _carrier.global_position.z)
	var shape_basis := global_basis * _carry_shape.transform.basis
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape_rid = _carry_shape.shape.get_rid()
	params.transform = Transform3D(shape_basis, start + global_basis * _carry_shape.transform.origin)
	params.motion = target - start
	params.collision_mask = CARRY_WORLD_MASK
	params.exclude = [get_rid(), _carrier.get_rid()]
	var result := get_world_3d().direct_space_state.cast_motion(params)
	if result.size() < 2:
		return target
	return start + (target - start) * result[0]

## Moves a held item to its spot in its carrier's hands. Right after grab() it hops there along a small arc with a pop of scale
## (same TRANS_BACK ease-out as the flight onto a stockpile pile); afterwards it just sits at `target`.
func carry_to(target: Vector3, forward: Vector3 = Vector3.FORWARD, carrier: PhysicsBody3D = null) -> void:
	_face_carry_direction(forward)
	if carrier != null:
		_attach_to_carrier(carrier)
		target = _clamp_carry_target(target)
	var t := clampf(float(Time.get_ticks_msec() - _grab_start_ms) / 1000.0 / GRAB_ANIM_TIME, 0.0, 1.0)
	if t >= 1.0:
		global_position = target
		if not scale.is_equal_approx(Vector3.ONE):
			scale = Vector3.ONE
		return
	var e: float = Tween.interpolate_value(0.0, 1.0, t, 1.0, Tween.TRANS_BACK, Tween.EASE_OUT)
	global_position = _grab_from.lerp(target, e) + Vector3.UP * sin(t * PI) * GRAB_ANIM_ARC
	scale = Vector3.ONE * (1.0 + GRAB_ANIM_POP * sin(t * PI))

func grab() -> void:
	_reset_loose_despawn()
	_grab_from = global_position
	_grab_start_ms = Time.get_ticks_msec()
	_leave_pile()
	held = true
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	# Carried items ride in front of their carrier without touching anything: no collision while they fly up to / stay at the arms
	_held_layer = collision_layer
	_held_mask = collision_mask
	collision_layer = 0
	collision_mask = 0

func release(throw_velocity: Vector3 = Vector3.ZERO) -> void:
	_detach_from_carrier()
	_reset_loose_despawn()
	held = false
	scale = Vector3.ONE # in case it was dropped mid-hop
	collision_layer = _held_layer
	collision_mask = _held_mask
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = false
	sleeping = false
	linear_velocity = throw_velocity

## Set down on a stockpile tile the carrier is standing in: no throw, no forward drift. The prop is released with zero velocity and
## handed straight to its pile (it drops onto its slot without colliding), so nothing overshoots the tile. A full pile leaves it
## falling straight down where it was held. (The caller checked the carrier is inside the zone; the held spot is up to CARRY_FORWARD
## in front of them and may sit just over the tile's edge, so the pile claim does not re-check the prop's own position.)
func drop_into_stockpile() -> void:
	release(Vector3.ZERO)
	var owning_builder = _owning_builder()
	if owning_builder == null or collected or is_puppet:
		return
	if owning_builder.is_piled_type(String(get_meta("resource_type", ""))):
		_stack_on_pile(owning_builder)

## The wood this log stood for went into a building: shrink away and disappear (on the server and every client)
func _reset_loose_despawn() -> void:
	_loose_age = 0.0
	_flash_phase = 0.0
	if not visible:
		visible = true

func _tick_loose_despawn(delta: float) -> void:
	var limit := LOG_DESPAWN_TIME if is_log() else FRUIT_DESPAWN_TIME
	_loose_age += delta
	var remaining := limit - _loose_age
	if remaining <= 0.0:
		if Globals.get("hosting_world") == true and Globals.get("world_sync") != null:
			Globals.world_sync.broadcast("prop_consume", [String(name)])
		consume()
		return
	if remaining <= DESPAWN_WARN_TIME:
		var warn_t := clampf(1.0 - remaining / DESPAWN_WARN_TIME, 0.0, 1.0)
		_flash_phase += delta * lerpf(4.0, 12.0, warn_t)
		visible = fmod(_flash_phase, 1.0) < 0.5
	elif not visible:
		visible = true

func consume() -> void:
	_leave_pile()
	visible = true
	collected = true
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	var tween := create_tween()
	# Not all the way to zero: a zero-scale basis is singular and Jolt rejects it ("invalid transform... singular")
	tween.tween_property(self, "scale", Vector3.ONE * 0.01, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tween.tween_callback(queue_free)

## Client: where the server says this prop is now
func set_net_target(pos: Vector3, rot: Vector3) -> void:
	_target_position = pos
	_target_quaternion = Quaternion.from_euler(rot)
	if not _has_target:
		_has_target = true
		global_position = pos
		quaternion = _target_quaternion

## Called by Carrier._push_colliding_bodies instead of apply_impulse. On the server it is a normal impulse; on a
## client the real prop is on the server, so the shove is sent there.
func net_push(impulse: Vector3, rel_position: Vector3) -> void:
	if is_puppet:
		if Globals.world_sync != null:
			Globals.world_sync.send_prop_impulse(String(name), impulse, rel_position)
	else:
		apply_impulse(impulse, rel_position)
