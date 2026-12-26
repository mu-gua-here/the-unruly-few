extends RigidBody3D
class_name Boat

## Boat buoyancy with one force PER FLOATER, applied at that floater's position.
##
## The addon's FloatableBody3D collapses all floaters into a single force at their weighted
## centre, which gives almost no restoring torque and no wave-driven rotation. Here every
## floater samples the visible water surface (FluidArea3D.get_surface_height -> the same
## function that shapes the rendered mesh), so a floater on a crest lifts its corner and one in
## a trough drops it: waves pitch and roll the hull, and the same springs right it again.
##
## Child Marker3D nodes whose name starts with "Floater" are the buoyancy points.

@export var floater_radius := 0.15
## Total lift when every floater is fully submerged, as a multiple of the boat's weight.
## 2.0 settles with the floaters half under (their centres at the surface).
@export var buoyancy_ratio := 2.0
## Damping of heave/pitch/roll as a fraction of critical. Higher = calmer, less bobbing.
@export_range(0.0, 2.0) var damping_ratio := 0.8
## Horizontal drag while in the water (per second, scaled by mass).
@export var water_drag := 1.5

## Arrival drift (see Builder._place_player_at_arrival): while `drift_target` is set, a gentle current carries the boat toward it.
## It is a steering force on top of the normal buoyancy, so the boat still pitches and rolls on the waves. `arrived` is emitted once,
## when the boat gets within DRIFT_ARRIVE_DISTANCE of the target, runs aground (stops moving), or after DRIFT_TIMEOUT seconds.
@export var drift_speed := 3.5 ## top speed of the current (m/s); the boat eases off as it nears the target
@export var drift_response := 3.0 ## how quickly the boat follows the current (1/s)
signal arrived
const DRIFT_ARRIVE_DISTANCE := 2.5
const DRIFT_TIMEOUT := 90.0
const DRIFT_STALL_SPEED := 0.2 # m/s; slower than this for DRIFT_STALL_TIME seconds, after getting going, means it ran aground
const DRIFT_STALL_TIME := 3.0
var drift_target := Vector3.INF
var _drift_time := 0.0
var _stall_time := 0.0
var _drift_moving := false

var _fluid: FluidArea3D = null
var _floaters: Array[Vector3] = [] # local to the body


func _ready() -> void:
	can_sleep = false # a sleeping body would ignore waves until something bumped it
	contact_monitor = true # lets us shove Carriers on contact (see PhysicsPush.solve_rigid_contacts())
	max_contacts_reported = 8
	var inv := global_transform.affine_inverse()
	for child in $Floaters.get_children():
		_floaters.append(inv * child.global_position)
	if _floaters.is_empty():
		push_warning("Boat '%s': no Marker3D children under parent Floater -- object will not float." % name)


func _physics_process(delta: float) -> void:
	PhysicsPush.solve_rigid_contacts(self)
	_drift(delta)
	if _fluid == null or _floaters.is_empty():
		return

	var gravity := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)) * gravity_scale
	var n := _floaters.size()
	var full_lift := mass * gravity * buoyancy_ratio / n # per floater, fully submerged
	var stiffness := full_lift / (2.0 * floater_radius) # N per metre of submersion
	var damping := damping_ratio * 2.0 * sqrt(stiffness * n * mass) / n

	var xf := global_transform
	for local_pos in _floaters:
		var world_pos := xf * local_pos
		var lever := world_pos - xf.origin
		var surface := _fluid.get_surface_height(world_pos)
		# 0 = floater's bottom just touching the surface, 1 = fully under
		var submersion := clampf((surface - (world_pos.y - floater_radius)) / (2.0 * floater_radius), 0.0, 1.0)
		if submersion <= 0.0:
			continue

		var point_velocity := linear_velocity + angular_velocity.cross(lever)
		var lift := maxf(full_lift * submersion - damping * point_velocity.y * submersion, 0.0)
		var drag := -Vector3(point_velocity.x, 0.0, point_velocity.z) * mass * water_drag / n * submersion
		apply_force(Vector3.UP * lift + drag, lever)


func _drift(delta: float) -> void:
	if not drift_target.is_finite() or _fluid == null:
		return # (only in the water: before the boat has settled in, or once it has been dragged out, nothing pushes it)
	_drift_time += delta
	var to_target := drift_target - global_position
	to_target.y = 0.0
	var distance := to_target.length()
	var flat_velocity := Vector3(linear_velocity.x, 0.0, linear_velocity.z)
	if flat_velocity.length() > DRIFT_STALL_SPEED * 3.0:
		_drift_moving = true
	_stall_time = _stall_time + delta if _drift_moving and flat_velocity.length() < DRIFT_STALL_SPEED else 0.0
	if distance < DRIFT_ARRIVE_DISTANCE or _drift_time > DRIFT_TIMEOUT or _stall_time > DRIFT_STALL_TIME:
		drift_target = Vector3.INF
		arrived.emit()
		return
	var wanted := to_target / distance * minf(drift_speed, 0.8 + distance * 0.2)
	apply_central_force((wanted - flat_velocity) * mass * drift_response)


# Called by FluidArea3D.body_enter/body_exit via duck typing.
func fluid_area_enter(area: FluidArea3D) -> void:
	_fluid = area


func fluid_area_exit(area: FluidArea3D) -> void:
	if _fluid == area:
		_fluid = null
