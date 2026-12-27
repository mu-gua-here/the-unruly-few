extends Carrier

# Movement settings
@export var BASE_SPEED = 4.0
@export var BOUNCE_HEIGHT := 0.0
var actual_speed: float
var wander_timer: float = 0.0
var idle_timer: float = 0.0

# Chase settings
var is_chasing_player: bool = false
var chase_repath_timer := 0.0
const CHASE_REPATH_INTERVAL := 0.25

# Distance a citizen needs to be from a gatherable/build cell to start contributing
const WORK_UPDATE_INTERVAL := 0.1
var _work_update_timer := randf() * WORK_UPDATE_INTERVAL
var _work_elapsed := 0.0

# Attack settings (only relevant while is_chasing_player is true)
@export var attack_damage: float = 5.0
@export var attack_cooldown_time: float = 1.0  # seconds between hits on the same target
@export var attack_knockback_force: float = 0.5
var attack_cooldown: float = 0.0
# Horizontal velocity the citizen wants this frame (from navigation/avoidance). Velocity steers toward it
# (see Carrier.steer_horizontal), so an impact can be steered against instead of being overwritten.
var _wanted_velocity := Vector3.ZERO
var _hut_detour_memory := {} # the hut corner this citizen is committed to walking round (see Builder.hut_detour)

@onready var nav_agent = $NavigationAgent3D
@onready var mesh_instance: MeshInstance3D = $MeshInstance3D
@onready var _visual_cue: Node3D = get_node_or_null("VisualCue")
@onready var nameplate: Nameplate = $Nameplate # name, health and energy floating over the head (same scene the other players use)

const ICON_HUNGER := preload("res://sprites/hud_hunger.svg")
const ICON_ENERGY := preload("res://sprites/hud_energy.svg")
const ICON_HEALTH := preload("res://sprites/hud_health.svg")
const ICON_HAPPINESS := preload("res://sprites/hud_happiness.svg")
const STATUS_ICON_Y := 1.98
const UNINFORMED_STACK_Y := 2.42
const FACING_TURN_SPEED := 10.0

@export var data: CitizenData

# --- Multiplayer (see network.gd) ---
# Only the HOST runs a citizen's AI. On a client the copy spawned by Network/CitizenSpawner (NodeInstantiator) is a
# PUPPET: it skips all the AI below and just follows the net_* values, which the host fills in every physics frame
# and the "Sync" PropertySynchronizer (citizen.tscn) replicates. The puppet copies them into `data` / `health`,
# so everything that reads a citizen (the selection panel, happiness colour) works unchanged.
var is_puppet := false
var net_position := Vector3.ZERO # Vector3.ZERO = nothing received yet
var net_name := ""
var net_id := ""
var net_age := 0
var net_job := ""
var net_happiness := 50.0
var net_approval := 50.0
var net_hunger := 100.0
var net_thirst := 100.0

const THIRSTY_BELOW := 50.0
const DRINK_REACH := 2.5
const HAND_DRINK_RATE := 20.0 # thirst per second, scooping at the shore
const BUCKET_SEARCH_RADIUS := 25.0
const DRINK_GIVE_UP_TIME := 90.0
var _drinking := false # only meaningful while is_eating: a drink shares all of a meal's task handling
var _drink_target := Vector3.INF
var _drink_bucket: WaterBucket
var _drink_elapsed := 0.0
var _drink_retry_timer := 0.0
var net_energy := 100.0
var net_health := 100.0
var net_hostile := false
var net_uninformed := false
const PUPPET_SMOOTHING := 15.0
const ATTACK_RANGE := 1.8 # flat distance at which a chasing citizen hits a player (capsule radii + avoidance margin)
# Working a tree is a series of strikes, like the player's swing (Player._try_destroy), not a trickle of progress every frame.
const STRIKE_INTERVAL := 1.0 # seconds between two strikes (with step = 1 / gather_time that is the same pace as the old trickle)
const STRIKE_MAX_STEP := 0.35 # most progress one strike adds; matches Player.DESTROY_MAX_PROGRESS_STEP / WorldSync.MAX_CHOP_STEP
const STRIKE_HOP := 1.8 # little upward kick on each strike, the visible swing (the player lunges the same way)
var _strike_clock := 0.0 # seconds of work since the last strike
# What the gather state (is_gathering / gather_target_id) is doing: felling a tree / picking (NONE), chopping a bush down, or taking a home apart
const DESTROY_NONE := 0
const DESTROY_BUSH := 1
const DESTROY_HOME := 2
var _destroy_mode := DESTROY_NONE
var _destroy_standing := false # true = when this one is gone, go for the next nearest of the same kind (the policy / standing task)
const PUSH_RPC_INTERVAL := 0.1 # a client's player shoving a puppet reports it to the server at most this often
const NET_PUBLISH_INTERVAL := 0.1 # matches the citizen PropertySynchronizer's replication interval (refresh_rate 10 in citizen.tscn)
var _push_rpc_cooldown := 0.0
var _net_publish_timer := 0.0

var happiness_material: StandardMaterial3D

var housing_check_timer: float = randf() * HOUSING_CHECK_INTERVAL # staggered so the whole village does not check on the same frame
const HOUSING_CHECK_INTERVAL := 2.0 # how often to re-derive housing status from builder.buildings
var _has_housing: bool = false
var _no_bed_tonight := false # turned in tonight and found no free bed (what the Feedback Board complains about)

var is_gathering: bool = false
var _warned_unreachable := false

const NO_ID := Builder.NO_ID
var gather_target_id: String = NO_ID
var gather_filter: String = "" # resource type to look for when picking the next tree ("" = anything gatherable)

# Jobs: an employed citizen keeps themselves busy (see _update_job)
const JOB_CHECK_INTERVAL := 3.0
var _job_timer := 0.0

# Building -- entered only via explicit assignment (manual click for now)
var is_building: bool = false
var build_target_id: String = NO_ID
var _building_courier := false
var _building_courier_timer := 0.0
var _build_fetch_target: ResourceProp = null
var _build_fetch_time := 0.0
const BUILD_MATERIAL_CHECK_INTERVAL := 1.0
const BUILD_MATERIAL_DELIVERY_REACH := Builder.SITE_DELIVERY_REACH

# Carrying a gathered resource prop (log, fruit) to its stockpile after a gather completes. The state keeps the old name
# (is_pushing, task name "pushing") because policies and saves refer to it, but the shoving itself is gone: it is always a carry run.
var is_pushing: bool = false
var _carry_forward := Vector3.FORWARD # the way this citizen last walked: carried fruit is held in front of them
var push_target: RigidBody3D = null
var push_repath_timer: float = 0.0
const PUSH_REPATH_INTERVAL := 0.3
const PUSH_IGNORE_TIME := 45.0 # a prop this citizen could not reach is left alone for this long
var _ignored_props: Dictionary = {} # prop instance id -> time (s) until which this citizen leaves it alone

# Small items (fruit) are too small to shove, so a citizen picks them up like the player does (E): up to
# ResourceProp.MAX_CARRY, stacked overhead, then walks the whole armful onto the stockpile and drops them there.
const FRUIT_GRAB_REACH := 1.5 # how close to a fruit before it is picked up
const FRUIT_LEG_TIMEOUT := 20.0 # seconds to reach one fruit before giving up on it (delivery gets double)
const BUSH_SEEK_RADIUS := 25.0 # how far a fruit run looks for a bush once no loose fruit is left
const BUSH_PICK_REACH := 2.4 # how close (flat, to the bush's centre) to pick its fruit
const BUSH_PICK_TIME := 1.2 # seconds to pick one fruit
const RESOURCE_SEARCH_INTERVAL := 0.5
var _bush_pick_timer := 0.0
var _fruit_bush_search_timer := 0.0
var _resource_search_timer := 0.0
var _fruit_run_bush: FruitBush = null
var _log_run := false # ...and what it carries is a log: just MAX_CARRY_LOGS at a time, and it slows the citizen down
var _manual_foraging := false # a direct fruit-bush order repeats until another order or a policy takes over
var _forage_target_id := ""
var _fruit_delivering := false # hands full / nothing left to pick up: heading for the stockpile
var _deliver_free_point: Variant = null # centre of the empty stockpile tile being delivered to (null = none has room)
var _deliver_jitter := Vector3.ZERO # per-delivery sideways offset so a queue of citizens doesn't all aim at one point and pile onto each other
var _deliver_zone_time := 0.0 # seconds spent standing in the stockpile zone on this delivery without being able to drop yet
const DELIVER_ZONE_PATIENCE := 3.0 # after this long inside the stockpile zone they just set the load down
const FREE_TILE_REACH := 0.9 # flat metres from an empty stockpile tile's centre that count as "on it"
var _fruit_leg_time := 0.0
var _carried: Array = [] # ResourceProps held overhead, oldest first

# Hauling: a standing task (assigned by clicking a log, or by a HAUL job). The citizen shuttles every loose log to the
# stockpile, one after another, and never goes off to chop. Anyone else only clears the logs of the tree they just felled.
var is_hauling: bool = false
const HAUL_CHECK_INTERVAL := 1.0 # how often an idle hauler looks for another loose log
const LOG_CHAIN_RADIUS := 8.0 # a chopper keeps pushing logs lying this close to the tree they felled
var _haul_timer := 0.0
var _chain_origin := Vector3.INF # where the tree a chopper just felled stood (INF = any log will do)

# Fetching water: carry an empty WaterBucket to the nearest shore, fill it, and set it down.
var is_fetching_water: bool = false
const FETCH_WATER_TIMEOUT := 90.0
var _fetch_water_bucket: WaterBucket = null
var _fetch_water_shore := Vector3.INF
var _fetch_water_elapsed := 0.0
var _fetch_water_repath_timer := 0.0

# Reproduction: while health AND hunger (well fed) stay above Builder.birth_min_stat, in-game days pile up here; reaching
# Builder.birth_interval_days is a chance of a child (see Builder.try_birth). Dropping to the threshold or below starts over.
var _thriving_days := 0.0
var _last_birth_clock := -1.0

# Eating -- an innate need, not a policy. A hungry citizen (hunger below Builder.hungry_below) with food in stock drops what
# they are doing, walks to the stockpile and eats until Builder.eat_until, then goes back to what they were doing.
var is_eating: bool = false
const EAT_BITE_INTERVAL := 0.8 # seconds between bites at the stockpile
const EAT_GIVE_UP_TIME := 25.0 # seconds of walking to the stockpile before giving up for a while
const EAT_RETRY_DELAY := 20.0 # how long a citizen who gave up leaves the food alone
var _eat_resume_hint := "" # set by _after_push so a bite between two logs resumes pushing afterwards

# Policies -- what a citizen does ABOUT THEIR NEEDS is innate (_update_needs: pass out, eat, sleep at night) and
# always comes first. What they do beyond that is decided by PolicyEngine.think() (traditions and the player's own rules), and
# only when no policy has anything for them to do do they amble about (start_wander). This script knows HOW to do each thing.
const POLICY_INTERVAL := 0.5 # how often the citizen asks the policies what to do
var _policy_timer := randf() * POLICY_INTERVAL # staggered so the whole village does not think on the same frame
## true while the citizen is on a task the player gave them by hand: policies leave them alone until it is
## finished (their innate needs, like eating, still run). Set by PolicyEngine.execute(), cleared in _update_policies().
var manual_task: bool = false
@warning_ignore("unused_private_class_variable")
var _policy_refuse_until := 0.0 # accessed dynamically by PolicyEngine._will_obey() via get()/set()
var _eat_retry_timer := 0.0
var _eat_bite_timer := 0.0
var _eat_elapsed := 0.0
var _eat_resume := "" # what to go back to afterwards: "build", "gather", "push", "rest" or "" (nothing, they were idle)

# Resting -- an innate need, not a policy. At night a citizen picks a shelter (the home they were
# assigned if any, otherwise a random one), walks there and sleeps until morning. Sleeping (Carrier.is_resting) recharges
# energy fastest; a citizen who is merely idle recharges it slowly (Carrier.idle_recharge), so a settlement with no shelter
# has citizens who recover only a little between jobs. One who runs completely dry passes out where they stand (_collapse).
var is_heading_to_rest := false # walking to the shelter (is_resting takes over once there)
const REST_GIVE_UP_TIME := 60.0 # seconds of walking before giving up (an exhausted citizen is slow)
const REST_RETRY_DELAY := 20.0 # how long a citizen who gave up leaves the shelters alone
var _rest_shelter_id := ""
var _rest_elapsed := 0.0
var _rest_retry_timer := 0.0

# Gather targets this citizen could not path to (the navmesh is split there): tree id -> time (s) to retry
const UNREACHABLE_GIVE_UP := 1.0 # seconds of "not reachable" before the tree is written off
const UNREACHABLE_RETRY_TIME := 60.0
var _unreachable_targets: Dictionary = {}
var _unreachable_time := 0.0
var _stand_still_timer := 0.0 # > 0: stand where we are (an assignment was refused), wandering resumes afterwards

# Walking to a spot the player clicked while this citizen was selected (Action GO_TO_POSITION). Ends on arrival, on giving up
# (GO_TO_TIMEOUT), or when anything else takes over (a survival policy such as eating, or another order).
var is_going_to_position := false
const GO_TO_REACH := 1.0 # flat metres from the clicked spot that count as arrived
const GO_TO_TIMEOUT := 60.0 # seconds before giving up on a spot that can't be reached after all
var _go_target := Vector3.ZERO
var _go_elapsed := 0.0
var is_going_to_zone := false
var _go_zone := -1
var _go_zone_elapsed := 0.0
var _go_zone_retry_timer := 0.0
var _failed_go_zone := -1
var _initial_navigation_pending := false

# Ambling about (innate): the fallback when no policy has anything for an idle citizen to do. It remains idle for policy
# eligibility, so a matching rule can take over without waiting for the stroll to finish.
var is_wandering := false
const WANDER_TIMEOUT := 40.0
var _wander_elapsed := 0.0

func _init() -> void:
	kill_height = -10.0 # citizens die this far below the world (the player's is Carrier's default)
	# Standing on a log and stepping off used to add the log's velocity to the citizen (the default), and a log that
	# lag had sent tumbling flung them away with it.
	platform_on_leave = CharacterBody3D.PLATFORM_ON_LEAVE_DO_NOTHING

var _uninformed_marker: Label3D = null
var _status_marker: Sprite3D = null
var _facing_yaw := 0.0

func _ready():
	if data == null:
		data = CitizenData.new()
	
	is_puppet = not Globals.hosting_world
	GDSync.expose_func(request_push)
	add_to_group("citizen")
	nameplate.set_shown(false) # a citizen's nameplate only shows while the mouse is on them (see CitizenSelector)
	_uninformed_marker = Label3D.new()
	_uninformed_marker.text = "!"
	_uninformed_marker.font = preload("res://fonts/lilita_one_regular.ttf")
	_uninformed_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_uninformed_marker.modulate = Color(1.0, 0.85, 0.2)
	_uninformed_marker.font_size = 64
	_uninformed_marker.outline_size = 10
	_uninformed_marker.position = Vector3(0.0, 2.05, 0.0)
	_uninformed_marker.visible = false
	add_child(_uninformed_marker)
	_status_marker = Sprite3D.new()
	_status_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_status_marker.no_depth_test = true
	_status_marker.pixel_size = 0.0085
	_status_marker.position = Vector3(0.0, STATUS_ICON_Y, 0.0)
	_status_marker.visible = false
	add_child(_status_marker)
	_carrier_ready() # sets `builder` (see carrier.gd)
	if _water_probe != null and _water_probe.shape is CapsuleShape3D:
		_feet_offset = (_water_probe.shape as CapsuleShape3D).height * 0.5 - _water_probe.position.y # the capsule is centred on the origin, not standing on it
	
	# The agent's path points lie on the navmesh floor but this body's origin is its capsule centre, ~_feet_offset higher. Without this offset
	# every waypoint is that far away in 3D, so "reached the waypoint" (path_desired_distance) is judged too late or never, and walking
	# towards it slows or stalls. Raising the path points by the same amount makes the distances flat, like the heading.
	nav_agent.path_height_offset = -_feet_offset
	
	nav_agent.velocity_computed.connect(_on_velocity_computed)
	
	# Create the override material
	happiness_material = StandardMaterial3D.new()
	mesh_instance.set_surface_override_material(0, happiness_material)
	update_happiness_color()
	
	if is_puppet:
		# No AI / navigation here: wait for the host's first position, then follow it (see _puppet_process)
		visible = net_position != Vector3.ZERO
		if visible:
			global_position = net_position
		_update_uninformed_marker()
		return
	
	# NodeInstantiator sets global_position after add_child(), so choose the first target only after that has happened.
	_initial_navigation_pending = true
	call_deferred("_request_initial_wander")

## Host migration: the old host is gone, so this client's puppet becomes the real citizen (see Network._on_host_changed)
func become_authoritative() -> void:
	if not is_puppet:
		return
	is_puppet = false
	_set_hidden_inside(false)
	if net_position != Vector3.ZERO:
		global_position = net_position
	elif global_position == Vector3.ZERO and builder != null:
		global_position = builder._citizen_spawn_position() # never heard where it was
	if net_health <= 0.0:
		_adopt_corpse() # died under the old host: stays a body, never joins builder.citizens
		return
	health = net_health
	data.job = "" # job sites and workplaces only knew their workers on the old host: free to be given work again
	if not net_uninformed:
		data.known_policy_version = PolicyEngine.board_version
	if builder != null:
		builder.citizens.append(self)
	_initial_navigation_pending = true
	_request_initial_wander()

## Host migration: take over a body. It died (and was mourned, and released) on the old host, so _on_death is not run again
func _adopt_corpse() -> void:
	is_dead = true # set first: the health setter then does not call _die
	is_corpse = true
	health = 0.0
	death_cause = "other" # the cause was not replicated
	remove_from_group("citizen")
	add_to_group("corpse")
	nameplate.set_shown(false)
	if _status_marker != null:
		_status_marker.visible = false
	if _uninformed_marker != null:
		_uninformed_marker.visible = false
	nav_agent.avoidance_enabled = false

func _request_initial_wander() -> void:
	# If the NavigationRegion3D is still registering its polygons with the server around the same
	# time citizens spawn, the map's first sync can land on a later frame.
	# map_get_iteration_id() is 0 until the map has synced at least once
	var map_rid = nav_agent.get_navigation_map()
	while NavigationServer3D.map_get_iteration_id(map_rid) == 0:
		await get_tree().physics_frame
		if not is_instance_valid(self):
			return
	# Wait one extra physics frame so NavigationObstacle3D carving settles before the first path query.
	await get_tree().physics_frame
	if not is_instance_valid(self):
		return
	var closest := NavigationServer3D.map_get_closest_point(map_rid, global_position)
	_near_navmesh = closest.distance_to(global_position) <= NAV_QUERY_TOLERANCE
	set_new_destination(_wander_target(100.0))
	_initial_navigation_pending = false

func _exit_tree():
	_drop_carried() # never leave fruit frozen in mid-air
	if is_puppet:
		return # the server owns the Builder's records of this citizen
	if builder and is_instance_valid(builder) and data:
		builder.release_citizen(data.id)

func _physics_process(delta):
	if is_puppet:
		_puppet_process(delta)
		return
	if is_in_hut:
		if is_dead or collapsed or not is_resting or builder == null:
			_leave_hut() # woken (morning, hunger, an order), died or collapsed: step out beside the hut, then carry on as normal
		else:
			_tick_in_hut(delta)
			return
	if is_dead:
		_tick_corpse(delta)
		return
	_apply_gravity(delta) # see carrier.gd -- gradual sink in water, normal gravity on land
	_swim_toward_surface(delta) # tread water like the player instead of sinking to the bottom
	var in_fluid := is_in_fluid()
	# Swimming = in the water AND off the ground. Wading through shallows (feet on the bed) is ordinary navmesh walking.
	var swimming := in_fluid and not is_on_floor()
	_guard_runaway(delta) # cap speed, and notice a citizen that got flung off the navmesh
	if _off_navmesh and not swimming:
		_tick_off_navmesh(delta, in_fluid) # no AI, no path queries: it just obeys physics until it is back on the navmesh (or falls out of the world)
		return
		
	var vitality_mult := _vitality_mult() # hurt, hungry and tired all slow a citizen down (see carrier.gd)
	
	# (gravity / sinking is applied above by _apply_gravity())
	
	# Periodically re-check whether this citizen is currently housed.
	# NOTE: job assignment is intentionally NOT auto-retried here -- per the
	# plan, manual (CitizenSelector) or policy (PolicyEngine) assignment is the only
	# path to a job right now.
	housing_check_timer -= delta
	if housing_check_timer <= 0.0:
		housing_check_timer = HOUSING_CHECK_INTERVAL
		_refresh_housing_status()
	
	_update_policies(delta)
	_update_reading_board(delta)
	_update_going_to_position(delta)
	_update_going_to_zone(delta)
	_update_wandering(delta)
	_update_eating(delta)
	_update_foraging(delta)
	_update_burying(delta)
	_update_aging(delta)
	_update_clearing_stump(delta)
	_update_resting(delta)
	_tick_work_updates(delta)
	_update_pushing(delta)
	_update_hauling(delta)
	_update_fetching_water(delta)
	_update_job(delta)
	_update_reproduction()
	
	# Update citizen stats
	if data.job == "":
		data.job_satisfaction -= 10 * delta
	else:
		data.job_satisfaction += randf_range(0.0, 0.01)
	
	data.job_satisfaction = clamp(data.job_satisfaction, 0.0, 100.0)
	
	# Housing satisfaction eases toward 100 if housed, 0 if not
	var housing_target = 100.0 if _has_housing else 50.0 # no home yet is neutral, a home is a bonus
	if not _is_overcrowded:
		data.housing_satisfaction = move_toward(data.housing_satisfaction, housing_target, delta * 20.0)
	_update_overcrowding_and_disease(delta)
	
	_update_mood(delta)
	
	actual_speed = BASE_SPEED + (100 - data.happiness) * 0.01
	if PolicyEngine.is_job_leader(self):
		actual_speed *= 1.2
	nav_agent.max_speed = actual_speed
	
	if collapsed:
		is_chasing_player = false
	elif _provoked_timer > 0.0:
		_provoked_timer -= delta
		is_chasing_player = true # struck by the player: fights back whatever their mood
	elif data.happiness <= revolt_happiness() and data.approval <= REVOLT_APPROVAL:
		is_chasing_player = true
	elif data.happiness > 30.0:
		is_chasing_player = false
	
	if is_chasing_player:
		_drop_tasks_for_fight()
		chase_repath_timer -= delta
		if chase_repath_timer <= 0.0:
			chase_repath_timer = CHASE_REPATH_INTERVAL
			var target = _chase_target()
			if target != null:
				set_new_destination(target)
		
		# Tick down attack cooldown
		if attack_cooldown > 0.0:
			attack_cooldown -= delta

	# set_new_destination() refused a target that has no route from here (see _goal_reachable): write it off before any path query is made
	if _dest_unreachable:
		_dest_unreachable = false
		if is_gathering:
			if not _warned_unreachable:
				_warned_unreachable = true
				push_warning("Citizen %s: gather target %s is not reachable on the navmesh -- picking another tree." % [name, gather_target_id])
			_unreachable_targets[gather_target_id] = Time.get_ticks_msec() / 1000.0 + UNREACHABLE_RETRY_TIME
			is_gathering = false
			_start_gathering()
		else:
			_abandon_unreachable_path()
	
	# One navigation query trigger per frame: is_navigation_finished() / is_target_reachable() / get_next_path_position()
	# all run update_navigation() (the path query) internally, so ask once, and never before the navmesh has synced.
	var nav_ready := _navigation_ready() and _near_navmesh and _has_nav_target and not collapsed and not swimming # (swimming: _swim_wanted, no path queries)
	var nav_finished: bool = true if not nav_ready else nav_agent.is_navigation_finished()
	
	# Wander timer (skipped while actively gathering, building, pushing, eating or resting)
	_stand_still_timer = maxf(_stand_still_timer - delta, 0.0)
	if not is_gathering and not is_building and not is_pushing and not is_eating and not is_foraging and not is_burying and not is_clearing_stump and not is_heading_to_rest and not is_resting and not is_going_to_position and not is_going_to_zone and not is_fetching_water:
		if not is_wandering:
			idle_timer -= delta # counts down every frame they stand idle; at 0 wander_ready() lets the innate stroll start (see _update_policies)
		wander_timer -= delta
		if is_on_floor() and wander_timer > 0:
			if hunger > 0.0:
				velocity.y = BOUNCE_HEIGHT
		else:
			wander_timer = randf_range(0, 2) * (100 - data.happiness)
	else:
		# Working: the walk to the tree / site / prop used to have NO hop at all (only wandering did), which
		# looked like the citizen had frozen. Hop while travelling, stand still once at the work spot.
		if is_on_floor() and hunger > 0.0 and not nav_finished and not _is_at_gather_target() and not _is_at_stump_target():
			velocity.y = BOUNCE_HEIGHT
	
	if swimming and not collapsed:
		# Swimming is its own case: the waves lift a swimmer off the navmesh (so every path query would say "unreachable"), and it
		# only needs to get from A to B across open water. Head straight for the goal and swing round whatever blocks the way.
		_wanted_velocity = _swim_wanted(delta)
	elif is_chasing_player and not collapsed:
		var chase_pos = _chase_target()
		if chase_pos != null and Builder.flat_distance(global_position, chase_pos) <= 5.0:
			var chase_dir := Vector3(chase_pos.x - global_position.x, 0.0, chase_pos.z - global_position.z)
			_wanted_velocity = chase_dir.normalized() * actual_speed if chase_dir.length() > 0.1 else Vector3.ZERO
		elif not nav_finished:
			var next = _round_huts(nav_agent.get_next_path_position())
			var direction := _flat_direction(next)
			_wanted_velocity = Vector3(direction.x * actual_speed, 0.0, direction.z * actual_speed)
		else:
			_wanted_velocity = Vector3.ZERO
	elif not nav_finished:
		# Guards against the same "Invalid navigation index" error for targets that aren't
		# wander points (chase, gather, push) -- those come from real object positions, so
		# _wander_target()'s snapping doesn't cover them
		if not nav_agent.is_target_reachable():
			if is_gathering:
				# Real seconds, not game seconds: at 8x speed a path the navigation server has simply not computed yet used to count
				# as "not reachable" for 8 game seconds and the warning fired
				_unreachable_time += delta / maxf(Engine.time_scale, 1.0)
				if _unreachable_time >= UNREACHABLE_GIVE_UP:
					if not _warned_unreachable:
						_warned_unreachable = true
						push_warning("Citizen %s: gather target %s is not reachable on the navmesh (target %s) -- picking another tree." % [name, gather_target_id, nav_agent.target_position])
					# Written off for a while, and the citizen goes for a tree it can actually reach
					_unreachable_targets[gather_target_id] = Time.get_ticks_msec() / 1000.0 + UNREACHABLE_RETRY_TIME
					is_gathering = false
					_start_gathering()
			else:
				_unreachable_general += delta / maxf(Engine.time_scale, 1.0)
				if _unreachable_general >= UNREACHABLE_GIVE_UP:
					_unreachable_general = 0.0
					_abandon_unreachable_path()
			_wanted_velocity = Vector3.ZERO
		else:
			_unreachable_time = 0.0
			_unreachable_general = 0.0
			var next = _round_huts(nav_agent.get_next_path_position())
			var direction := _flat_direction(next)
			var desired_velocity := Vector3(direction.x * actual_speed, 0.0, direction.z * actual_speed)
			
			if nav_agent.avoidance_enabled and not is_chasing_player and _unstick_detour_time <= 0.0 and not _is_at_gather_target() and not _is_at_stump_target():
				nav_agent.set_velocity(desired_velocity)  # triggers velocity_computed -> _wanted_velocity
			else:
				_wanted_velocity = desired_velocity
	else:
		_wanted_velocity = Vector3.ZERO
	if (is_going_to_position or is_going_to_zone) and not _near_navmesh and not _perched and not collapsed and not swimming:
		var recovery_dir := Vector3(_nav_closest.x - global_position.x, 0.0, _nav_closest.z - global_position.z) if _nav_closest_ok else Vector3.ZERO
		if recovery_dir.length() <= 0.25 and is_going_to_position:
			recovery_dir = Vector3(_go_target.x - global_position.x, 0.0, _go_target.z - global_position.z)
		if recovery_dir.length() > 0.1:
			_wanted_velocity = recovery_dir.normalized() * actual_speed
	
	# Walk off raised surfaces toward the navmesh; do not jump while perched.
	if _perched and not is_resting and not _is_at_stump_target():
		var off_dir := _perch_toward
		if off_dir.length() < 0.2:
			off_dir = Vector3(cos(_perch_random_angle), 0.0, sin(_perch_random_angle))
		_wanted_velocity = off_dir.normalized() * actual_speed

	# Slow a citizen who is hurt, hungry or worn out (vitality_mult is 1.0 when all is well)
	var wanted := _wanted_velocity
	wanted *= vitality_mult * _carry_speed_mult() # a log in the arms slows them too
	if _unstick_detour_time > 0.0:
		_unstick_detour_time = maxf(_unstick_detour_time - delta, 0.0)
		if wanted.length() > 0.01:
			wanted = wanted.rotated(Vector3.UP, _unstick_detour_sign * UNSTICK_DETOUR_ANGLE)
	if _is_at_stump_target() or is_reading_board:
		wanted = Vector3.ZERO
	
	steer_horizontal(wanted, delta)
	_try_unstick_jump(wanted, delta)
	_update_stranded(delta)
	_update_roof_drop(delta)
	_update_drop_off(delta)

	if wanted.length() > 0.0:
		# Energy is spent for the effort actually made: a citizen that wants to move but is jammed against a wall, a log or the bank
		# (or bobbing about unable to reach its goal) tires at a quarter rate, not a full one. Wading through shallows (feet on the
		# bed) costs the walking rate; only real swimming costs the swimming rate.
		var real := get_real_velocity()
		var effort := clampf(Vector2(real.x, real.z).length() / maxf(wanted.length(), 0.1), 0.25, 1.0)
		_spend_travel_energy(delta * effort, swimming) # walking tires, swimming more so
	
	# Walking, working, shoving or carrying is activity; anything else is idle and slowly recharges energy (Carrier.is_active)
	is_active = wanted.length() > 0.0 or is_gathering or is_building or is_pushing or is_fetching_water or is_going_to_position or is_going_to_zone or is_wandering or not _carried.is_empty()
	_tick_vitals(delta) # hunger burns, healing costs hunger, starving / exhaustion hurt, sleeping (fast) or idling (slowly) recharges energy (carrier.gd)
	
	_before_slide()
	var fall_speed := -velocity.y # captured before move_and_slide() zeroes it on landing
	move_and_slide()
	_apply_fall_damage(fall_speed, in_fluid) # see carrier.gd -- same rule as the player
	
	_push_colliding_bodies() # shared with player.gd, see carrier.gd -- must run AFTER move_and_slide() to read this frame's collisions
	
	# Real physical collision check — did we actually touch the player this frame?
	if is_chasing_player and attack_cooldown <= 0.0:
		var target := _nearest_player()
		if target != null and Vector2(target.net_position.x - global_position.x, target.net_position.z - global_position.z).length() <= ATTACK_RANGE \
				and absf(target.net_position.y - global_position.y) < 1.8:
			# The hit is applied by the victim's own client (their Player lives there)
			GDSync.call_func_on(target.owner_id, target.apply_damage, attack_damage, global_position, attack_knockback_force)
			attack_cooldown = attack_cooldown_time
		elif target == null and Globals.is_offline():
			# Playing offline: your own Player is the one they are angry at (there is no networked avatar to hit)
			var me := Globals.player
			if me != null and not bool(me.get("is_dead")) and me.has_method("take_damage") \
					and Builder.flat_distance(me.global_position, global_position) <= ATTACK_RANGE \
					and absf(me.global_position.y - global_position.y) < 2.2:
				me.call("take_damage", attack_damage, global_position, attack_knockback_force)
				attack_cooldown = attack_cooldown_time
	
	_publish_net_state(delta)
	_update_visual_facing(delta)
	_update_nameplate()
		
	_check_out_of_world() # falling out of the world kills, see carrier.gd

func _tick_work_updates(delta: float) -> void:
	_work_update_timer += delta
	if is_gathering or is_building:
		_work_elapsed += delta
	else:
		_work_elapsed = 0.0
	if _work_update_timer < WORK_UPDATE_INTERVAL:
		return
	_work_update_timer = fmod(_work_update_timer, WORK_UPDATE_INTERVAL)
	var work_delta := _work_elapsed
	_work_elapsed = 0.0
	if work_delta <= 0.0:
		return
	# The leader's bonus: gathering goes faster here; building labor is scaled in Builder._builder_labor_in_range
	# (scaling work_delta for building would only speed up delivery timers and energy spend, not site progress)
	var gather_delta := work_delta
	if PolicyEngine.is_job_leader(self):
		gather_delta *= PolicyEngine.LEADER_WORK_MULTIPLIER
	_update_gathering(gather_delta)
	_update_building(work_delta)

# --- Ageing ---------------------------------------------------------------------------------------------------------------
# A citizen gets a year older every Builder.seconds_per_year game seconds (the clock starts at a random point so birthdays are not
# all on the same frame). From 55 each birthday carries a chance of dying of old age that grows with age (see below).
var _age_timer := randf() * 60.0

func _update_aging(delta: float) -> void:
	if builder == null or is_puppet or is_corpse or data == null:
		return
	_age_timer += delta
	if _age_timer < builder.seconds_per_year:
		return
	_age_timer -= builder.seconds_per_year
	data.age += 1
	if randf() < _old_age_death_chance(data.age):
		death_cause = "old_age"
		_die() # of old age: the body stays like any other (see _on_death)

## Chance of dying at this birthday: 0 before 55, then (age - 50) / 50 squared times 0.4 -- about 1.6% at 60, 6% at 70, 14% at 80,
## 26% at 90, 40% at 100 -- and certain from 110.
func _old_age_death_chance(age: int) -> float:
	if age < 55:
		return 0.0
	if age >= 110:
		return 1.0
	return clampf(pow((age - 50.0) / 50.0, 2.0) * 0.4, 0.0, 1.0)

# --- Sleeping in the hut ---
# They walk to the hut's horizontal centre and lie down there, in plain sight (the huts are built so people fit inside).
const HUT_ENTER_REACH := 0.7 # flat metres from the hut's centre that count as having arrived inside
const HUT_EDGE_REACH := 3.2 # a hut has no navmesh of its own, so the closest walkable spot is at its wall: this close to the centre (once the path ends) counts as arrived
const HUT_NO_HOP_REACH := 3.5 # no unstick-hop while heading to bed this close to the hut: the wall is the destination, not an obstacle

func _arrive_in_shelter() -> void:
	_drop_carried()
	velocity.x = 0.0
	velocity.z = 0.0
	_wanted_velocity = Vector3.ZERO

# --- Hiding in the hut ---
# A citizen who reaches the hut to sleep does not walk in: they disappear into it (hidden, collision off, no navigation) and step
# out beside it on the navmesh when they wake. A hut has no navmesh of its own, so two sleepers sharing its centre used to jam
# each other and never get out. Hidden citizens are still alive: hunger burns, energy recharges, and they wake for food, in the
# morning, or if the hut is pulled down (anything that turns is_resting off, see _physics_process).
const HUT_HIDE_REACH := 3.6 # flat metres from the hut's centre within which arriving to sleep hides the citizen (farther off they just lie down where the path ended)
const HUT_EXIT_DISTANCE := 3.4 # flat metres from the hut's centre where they reappear
const OVERCROWD_HOUSING_DECAY := 4.0 # housing satisfaction lost per second in an overcrowded shelter
const DISEASE_CHECK_INTERVAL := 5.0 # seconds between disease contraction / damage ticks
const DISEASE_BASE_CHANCE := 0.01
const DISEASE_OVER_FACTOR := 0.1
const DISEASE_HEALTH_LOSS := 6.0
var is_in_hut := false
var _hut_center := Vector3.ZERO
var _hut_id: String = ""
var _hut_saved_layer := 0
var _hut_saved_mask := 0
var _hut_avoidance_was := false
var _is_overcrowded := false
var _disease_timer := 0.0

func _enter_hut(hut_center: Vector3, shelter_id: String = "") -> void:
	_hut_center = hut_center
	_hut_id = shelter_id
	_hut_avoidance_was = nav_agent.avoidance_enabled
	nav_agent.avoidance_enabled = false
	velocity = Vector3.ZERO
	_set_hidden_inside(true)

func _leave_hut() -> void:
	if not is_in_hut:
		return
	# Reappear on the side of the hut they were standing on (a little spread so a group does not stack), snapped to the navmesh
	var out := Vector3(global_position.x - _hut_center.x, 0.0, global_position.z - _hut_center.z)
	if out.length() < 0.3:
		out = Vector3.FORWARD.rotated(Vector3.UP, randf() * TAU)
	out = out.normalized().rotated(Vector3.UP, randf_range(-0.6, 0.6))
	var spot := _hut_center + out * HUT_EXIT_DISTANCE
	# Never step out into the walled-in middle of the huts: swing round to the nearest side that is open
	if builder != null:
		for swing in [0.8, -0.8, 1.6, -1.6, 2.4, -2.4, PI]:
			if not builder.is_blocked_by_huts(spot, 0.0, false):
				break
			spot = _hut_center + out.rotated(Vector3.UP, swing) * HUT_EXIT_DISTANCE
	var map: RID = nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(map) != 0:
		var on_mesh := NavigationServer3D.map_get_closest_point(map, spot)
		spot = Vector3(on_mesh.x, on_mesh.y + _feet_offset + 0.05, on_mesh.z)
	else:
		spot.y = global_position.y
	global_position = spot
	velocity = Vector3.ZERO
	_stranded_time = 0.0
	_stuck_sample_time = 0.0
	_hut_id = ""
	_is_overcrowded = false
	if not is_dead:
		nav_agent.avoidance_enabled = _hut_avoidance_was # (a body keeps it off, see _on_death)
	_set_hidden_inside(false)
	if is_dead:
		_publish_death() # now visible beside the hut

## Hidden or shown, with collision to match (so nobody can bump, select or shove a citizen who is inside). Also used by puppets,
## which hide whenever the server publishes no position (see _publish_net_state).
func _set_hidden_inside(hidden: bool) -> void:
	if hidden:
		if not is_in_hut:
			_hut_saved_layer = collision_layer
			_hut_saved_mask = collision_mask
			is_in_hut = true
		collision_layer = 0
		collision_mask = 0
		visible = false
	else:
		if is_in_hut:
			collision_layer = _hut_saved_layer
			collision_mask = _hut_saved_mask
			is_in_hut = false
		visible = true

## What still runs while they are inside: the needs (a hungry citizen wakes), waking in the morning, ageing and the body's own
## processes. No gravity, navigation or movement.
func _tick_in_hut(delta: float) -> void:
	velocity = Vector3.ZERO
	_wanted_velocity = Vector3.ZERO
	_update_policies(delta)
	_update_resting(delta)
	_update_aging(delta)
	_update_reproduction()
	_update_overcrowding_and_disease(delta)
	_update_mood(delta) # asleep in a hut still has a mood (a good night's rest is part of the energy term)
	is_active = false
	_tick_vitals(delta)
	_publish_net_state(delta)


func _update_overcrowding_and_disease(delta: float) -> void:
	var over: int = builder.shelter_overcrowding(_hut_id) if is_in_hut and builder != null and _hut_id != "" else 0
	_is_overcrowded = over > 0
	if over > 0:
		data.housing_satisfaction = clampf(data.housing_satisfaction - OVERCROWD_HOUSING_DECAY * delta, 0.0, 100.0)
	if over > 0 or data.is_diseased:
		_disease_timer += delta
		while _disease_timer >= DISEASE_CHECK_INTERVAL:
			_disease_timer -= DISEASE_CHECK_INTERVAL
			if over > 0 and not data.is_diseased:
				var chance: float = clampf(DISEASE_BASE_CHANCE + DISEASE_OVER_FACTOR * float(over), 0.0, 1.0)
				if randf() < chance:
					data.is_diseased = true
			if data.is_diseased:
				if health <= DISEASE_HEALTH_LOSS:
					death_cause = "disease"
				health -= DISEASE_HEALTH_LOSS
				if is_dead:
					break
	else:
		_disease_timer = 0.0

func _on_velocity_computed(safe_velocity: Vector3):
	_wanted_velocity = Vector3(safe_velocity.x, 0.0, safe_velocity.z)

## Unit heading towards `target` on the ground plane. Path points lie on the navmesh floor but a citizen's origin is its capsule centre
## (~1 m up), so a 3D direction pointed partly downward and the walking speed shrank the closer they got to every waypoint.
func _flat_direction(target: Vector3) -> Vector3:
	var flat := Vector3(target.x - global_position.x, 0.0, target.z - global_position.z)
	return flat.normalized() if flat.length_squared() > 0.0001 else Vector3.ZERO

## The navmesh was baked without the huts, so a path can cut straight through one. If the leg to `next` crosses a hut, head for a
## corner of it first (see Builder.hut_detour): an obstacle's avoidance only slows a citizen who walks into it, it never routes round it.
func _round_huts(next: Vector3) -> Vector3:
	if builder == null:
		return next
	return builder.hut_detour(global_position, next, nav_agent.get_final_position(), _hut_detour_memory)

# Derives housing status directly from builder.buildings (the source of
# truth for occupancy) instead of a since-removed has_housing_for() call.
# A citizen is housed if their id appears in any BuildingInstance's residents.
func _refresh_housing_status() -> void:
	if builder == null:
		return
	_has_housing = false
	if not builder.is_night():
		_no_bed_tonight = false
	for instance in builder.buildings.values():
		if data.id in instance.residents:
			_has_housing = true
			break
	
	# Citizens without housing/a job just wander until the player assigns them
	# something via CitizenSelector -> PolicyEngine (or a future policy).

func _start_gathering() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for target_id in _unreachable_targets.keys():
		if float(_unreachable_targets[target_id]) <= now or not builder.placed_structures.has(target_id):
			_unreachable_targets.erase(target_id)
	var id = builder.get_nearest_gatherable(global_position, gather_filter, _unreachable_targets, self)
	if id == NO_ID:
		return
	_start_gathering_at(id)

func _start_gathering_at(id: String) -> void:
	_destroy_mode = DESTROY_NONE
	_destroy_standing = false
	# Targeted version -- a specific tree assigned by the player or PolicyEngine.
	# Also used by _start_gathering() after it resolves the nearest id.
	var target_entry: Dictionary = builder.placed_structures.get(id, {})
	var target_bush := target_entry.get("node") as Gatherable
	if target_bush != null and target_bush.is_pick_only():
		_manual_foraging = true
		_forage_target_id = id
		is_gathering = false
		is_hauling = false
		is_going_to_position = false
		is_going_to_zone = false
		_start_fruit_run(id)
		return
	_manual_foraging = false
	_forage_target_id = ""
	_warned_unreachable = false
	_unreachable_time = 0.0
	is_hauling = false # an explicit tree assignment replaces a hauling task
	gather_target_id = id
	is_gathering = true
	is_going_to_position = false
	is_going_to_zone = false
	# Trees are hand-placed in main.tscn at y = 4 (origin height), which is nowhere near the navmesh, so the
	# agent called them unreachable (target_desired_height). Aim at the closest navmesh point instead.
	var tree_pos: Vector3 = builder.get_structure_position(id)
	set_new_destination(tree_pos)

# True while gathering and already within WORK_REACH of the tree (so no more hopping, the citizen is chopping)
func _is_at_gather_target() -> bool:
	if not is_gathering or builder == null:
		return false
	var p: Vector3 = builder.get_structure_position(gather_target_id)
	if p == Vector3.INF:
		return false
	return global_position.distance_to(p) <= builder.get_gather_reach(gather_target_id)

# --- Destroying: clearing bushes and taking homes apart, by strikes like the player's attack. Always available (no unlock). ---

## Walk to a bush / home and strike it down. `mode` = DESTROY_BUSH or DESTROY_HOME; `standing` makes the citizen carry on with the next
## nearest of the same kind once this one is gone. Returns false (with PolicyEngine.last_failure set) if it can't be ordered.
func start_destroying(id: String, mode: int, standing := false) -> bool:
	if builder == null or id == NO_ID or not builder.placed_structures.has(id):
		PolicyEngine.last_failure = "That is gone already."
		return false
	var pos: Vector3 = builder.get_structure_position(id)
	if mode == DESTROY_HOME:
		if not builder.can_demolish(id):
			PolicyEngine.last_failure = "That can't be taken apart."
			return false
	else:
		if not PolicyEngine.is_permitted(self, Action.Activity.CHOP, pos):
			PolicyEngine.last_failure = "Chopping is forbidden there."
			return false
		if not can_reach(pos): # (a home's cell is inside the building, so only bushes are checked)
			PolicyEngine.last_failure = "That target is unreachable."
			stand_still(PolicyEngine.UNREACHABLE_PAUSE)
			return false
	if build_target_id != NO_ID and data != null:
		builder.release_builder(data.id)
	is_building = false
	build_target_id = NO_ID
	_building_courier = false
	_build_fetch_target = null
	is_pushing = false
	if is_instance_valid(push_target) and push_target.has_meta("pusher") and push_target.get_meta("pusher") == self:
		push_target.set_meta("pusher", null)
	push_target = null
	_log_run = false
	_fruit_delivering = false
	_fruit_run_bush = null
	_drop_carried()
	if is_resting or is_heading_to_rest:
		_stop_resting(0.0)
	if is_in_hut:
		_leave_hut()
	_manual_foraging = false
	_forage_target_id = ""
	_warned_unreachable = false
	_unreachable_time = 0.0
	is_hauling = false
	_clear_fetching_water()
	is_going_to_position = false
	is_going_to_zone = false
	is_wandering = false
	_destroy_mode = mode
	_destroy_standing = standing
	_strike_clock = 0.0
	gather_target_id = id
	is_gathering = true
	set_new_destination(pos)
	return true

## Standing task (Action.Kind.CLEAR_BUSHES): chop down the nearest bush, then the next one.
func start_clearing_nearest_bush() -> bool:
	var id: String = builder.get_nearest_bush(global_position, _unreachable_targets, self) if builder != null else NO_ID
	if id == NO_ID:
		PolicyEngine.last_failure = "There is no bush to clear."
		return false
	return start_destroying(id, DESTROY_BUSH, true)

## Standing task (Action.Kind.DEMOLISH_HOMES): take the nearest home apart, then the next one.
func start_demolishing_nearest_home() -> bool:
	var id: String = builder.get_nearest_home(global_position, _unreachable_targets) if builder != null else NO_ID
	if id == NO_ID:
		PolicyEngine.last_failure = "There is no home to demolish."
		return false
	return start_destroying(id, DESTROY_HOME, true)

# The destroy target is gone (or done): stop, and on a standing task move on to the next one
func _finish_destroy_task() -> void:
	var mode := _destroy_mode
	var standing := _destroy_standing
	is_gathering = false
	gather_target_id = NO_ID
	_destroy_mode = DESTROY_NONE
	_destroy_standing = false
	_strike_clock = 0.0
	if not standing:
		return
	if mode == DESTROY_BUSH:
		start_clearing_nearest_bush()
	elif mode == DESTROY_HOME:
		start_demolishing_nearest_home()

func _update_gathering(delta: float) -> void:
	if not is_gathering:
		_strike_clock = 0.0
		return
	if builder == null:
		is_gathering = false
		return
	
	# Tree already destroyed, go somewhere else (a bush / home being destroyed on purpose just ends that task instead)
	var structure_index = builder.get_structure_index(gather_target_id)
	var target_gone: bool
	if _destroy_mode == DESTROY_HOME:
		target_gone = structure_index < 0 or not builder.can_demolish(gather_target_id)
	else:
		target_gone = structure_index < 0 or structure_index >= builder.structures.size() or not builder.structures[structure_index].gatherable
	if target_gone:
		if _destroy_mode != DESTROY_NONE:
			_finish_destroy_task()
			return
		is_gathering = false
		_start_gathering()
		return
	
	# Still walking -- no progress, UNLESS already physically close enough
	# (guards against is_navigation_finished() never triggering -- see WORK_REACH).
	var target_pos = builder.get_structure_position(gather_target_id)
	var close_enough = global_position.distance_to(target_pos) <= builder.get_gather_reach(gather_target_id)
	if not close_enough and (not _navigation_ready() or not nav_agent.is_navigation_finished()):
		_strike_clock = 0.0
		return
	
	# Arrived -- strike the tree every STRIKE_INTERVAL seconds, each hit adding a whole step to the shared, persisted chop progress.
	var destroying_home := _destroy_mode == DESTROY_HOME
	var gather_time: float = builder.get_demolish_time(gather_target_id) if destroying_home else maxf(builder.structures[structure_index].gather_time, 0.1)
	var energy_required: float = 1.0 if destroying_home else builder.structures[structure_index].energy_required
	# add_chop_progress returns a Dictionary (not a bool) -- it's ALWAYS truthy since it always has keys, even mid-chop.
	# Must check the "completed" key explicitly, not the dict itself.
	# picking = true: at a bush a citizen only picks one fruit per gather cycle and leaves the bush standing (trees are
	# felled as before). Without it a bush was chopped down like a tree.
	_strike_clock += delta
	var result: Dictionary = {}
	while _strike_clock >= STRIKE_INTERVAL and not result.get("completed", false):
		_strike_clock -= STRIKE_INTERVAL
		energy = clamp(energy - energy_required * STRIKE_INTERVAL, 0.0, 100.0) # a strike costs what a second of work used to
		if is_on_floor():
			velocity.y = maxf(velocity.y, STRIKE_HOP)
		var step := minf(1.0 / gather_time, STRIKE_MAX_STEP)
		if destroying_home:
			result = {"completed": builder.add_demolish_progress(gather_target_id, step)}
		else:
			# picking only for the ordinary gather: clearing a bush chops it down like a tree
			result = builder.add_chop_progress(gather_target_id, step, _destroy_mode == DESTROY_NONE)
	if result.get("completed", false):
		_strike_clock = 0.0
		is_gathering = false
		var hunger_bonus: float = result.get("hunger_bonus", 0.0)
		if hunger_bonus > 0.0:
			hunger = clamp(hunger + hunger_bonus, 0.0, 100.0)
		if _destroy_mode != DESTROY_NONE and (destroying_home or _destroy_standing):
			_finish_destroy_task() # a home leaves nothing to haul; a standing bush-clearer goes straight on to the next bush
			return
		_destroy_mode = DESTROY_NONE # a one-off bush order: fetch its fruit like after any chop, then back to normal work
		_chain_origin = target_pos # the logs of this tree are what we push next
		_after_push()

# What to do once a log is home (or given up on): push the NEXT loose log, one after another until none are left,
# and only then go back to chopping. A hauler has no chopping to go back to -- it waits for more logs
# (see _update_hauling).
func _after_push(skip_eating := false) -> void:
	if not skip_eating:
		# Between two logs is a natural moment to stop for a bite
		_eat_resume_hint = "push"
		var ate := _wants_to_eat() and start_eating()
		_eat_resume_hint = ""
		if ate:
			return
	if _start_pushing_nearest_prop():
		return
	if _manual_foraging or data.job_task == Structure.JobTask.FORAGE:
		_start_fruit_run(_forage_target_id)
		return
	if not is_hauling:
		_start_gathering()

# Walks up to the nearest uncollected resource prop (spawned incrementally during the gather -- see
# Builder.add_chop_progress()) and leans on it, nudging it toward the stockpile via the shared push logic in
# carrier.gd. A hauler considers every loose log; a chopper only the ones lying near the tree they felled, and
# neither takes a log another citizen is already shoving. Returns false if there is nothing to push.
func _start_pushing_nearest_prop() -> bool:
	var nearest := _nearest_pushable_prop(false)
	if nearest == null:
		return false
	_begin_pushing(nearest)
	return true

# The closest loose prop this citizen could deal with (only_small: fruit only, used to keep filling the armful)
func _nearest_pushable_prop(only_small: bool, only_logs := false) -> RigidBody3D:
	var nearest: RigidBody3D = null
	var nearest_dist := INF
	var now := Time.get_ticks_msec() / 1000.0
	for prop_id in _ignored_props.keys():
		if float(_ignored_props[prop_id]) <= now:
			_ignored_props.erase(prop_id)
	var chain_origin := Vector3.INF if is_hauling else _chain_origin
	var required_type := String((_carried[0] as ResourceProp).get_meta("resource_type", "")) if not _carried.is_empty() and is_instance_valid(_carried[0]) else ""
	for prop in builder.prop_snapshot():
		if not is_instance_valid(prop) or prop.collected or prop.held or prop.in_pile:
			continue # already carried or piled at the stockpile -- nothing left to carry
		# The distance first: only the nearest candidate matters, and every check below costs far more than this one
		# (with hundreds of props and 100 citizens the old order ran all of them for every prop).
		var d = global_position.distance_squared_to(prop.global_position)
		if d >= nearest_dist:
			continue
		if prop is ResourceProp and not (prop as ResourceProp).can_be_grabbed():
			continue # still held, collected, or flying onto the pile
		if prop.held:
			continue # somebody is carrying it
		var prop_type := String(prop.get_meta("resource_type", ""))
		if required_type != "" and prop_type != required_type:
			continue # don't mix different resource types in the same armful
		if not _handles_resource(prop_type):
			continue # not what this citizen's job is about
		if only_small and builder.is_stacked_type(prop_type):
			continue
		if only_logs and not builder.is_stacked_type(prop_type):
			continue
		if _ignored_props.get(prop.get_instance_id(), 0.0) > now:
			continue # this one defeated us; leave it for the player
		if chain_origin != Vector3.INF and Builder.flat_distance(prop.global_position, chain_origin) > LOG_CHAIN_RADIUS:
			continue # not from the tree we just felled
		if builder.is_in_pile_block(prop_type, prop.global_position):
			continue # already stored in its stockpile: never select it as a work target
		if builder.is_stockpile_full(prop_type) \
				and builder.flat_distance_to_zone(builder.zone_for_resource(prop_type), prop.global_position) <= Builder.FULL_STOCKPILE_DROP_DISTANCE + 1.0:
			continue # dropped beside a full stockpile: leave it there (the player has to zone more space)
		var other = prop.get_meta("pusher") if prop.has_meta("pusher") else null # (get_meta with a null default still logs an error when the key is missing)
		if other != null and is_instance_valid(other) and other != self and other.is_pushing and other.push_target == prop:
			continue # somebody is already on it
		nearest_dist = d
		nearest = prop
	return nearest

# Starts the task for one prop: a log is shoved home; a small item (fruit) is picked up and carried
func _begin_pushing(prop: RigidBody3D) -> void:
	prop.set_meta("pusher", self)
	is_pushing = true
	push_target = prop
	push_repath_timer = 0.0
	_log_run = builder.is_stacked_type(String(prop.get_meta("resource_type", "")))
	_fruit_delivering = false
	_fruit_leg_time = 0.0
	_resource_search_timer = RESOURCE_SEARCH_INTERVAL
	_fruit_run_bush = null
	_fruit_bush_search_timer = 0.0
	set_new_destination(prop.global_position)

# Whether this citizen's job covers a resource: woodcutters and haulers deal with logs only, foragers with fruit only;
# everyone else (no workplace job, builders) as before.
func _handles_resource(resource_type: String) -> bool:
	if _manual_foraging:
		return resource_type == "food"
	match data.job_task:
		Structure.JobTask.GATHER, Structure.JobTask.HAUL:
			return resource_type == "wood" or resource_type == "hay"
		Structure.JobTask.FORAGE:
			return resource_type == "food"
	return true

# Starts or resumes a standing fruit-picking task. `target_id` keeps a manually assigned bush preferred.
func _start_fruit_run(target_id := "") -> bool:
	if target_id != "":
		_forage_target_id = target_id
	var bush := _forage_bush(_forage_target_id)
	var loose_fruit := _nearest_pushable_prop(true)
	if bush == null and loose_fruit == null:
		is_pushing = false
		_fruit_delivering = false
		push_target = null
		return false
	is_gathering = false
	is_hauling = false
	_clear_fetching_water()
	is_going_to_position = false
	is_going_to_zone = false
	is_wandering = false
	is_pushing = true
	_log_run = false
	_fruit_delivering = false
	push_target = loose_fruit
	if push_target != null:
		push_target.set_meta("pusher", self)
	_fruit_leg_time = 0.0
	_resource_search_timer = RESOURCE_SEARCH_INTERVAL
	_fruit_run_bush = bush
	_fruit_bush_search_timer = RESOURCE_SEARCH_INTERVAL if bush != null else 0.0
	push_repath_timer = 0.0
	var destination := bush.global_position if bush != null else loose_fruit.global_position
	set_new_destination(destination)
	return true

func _forage_bush(target_id: String) -> FruitBush:
	if target_id != "" and builder.placed_structures.has(target_id):
		var target := builder.placed_structures[target_id].get("node") as FruitBush
		if target != null and is_instance_valid(target) and not target.is_depleted() \
				and PolicyEngine.is_permitted(self, Action.Activity.PICK_FRUIT, target.global_position):
			return target
	return builder.nearest_pickable_bush(global_position, BUSH_SEEK_RADIUS, self)

func is_manual_foraging() -> bool:
	return _manual_foraging

# Fruit run, nothing loose left to grab: walk to the nearest bush that still has fruit and pick it one by one until the
# armful is full. Returns true while it is busy with a bush.
func _pick_from_bush(delta: float) -> bool:
	if (not _manual_foraging and not _handles_resource("food")) or _fruit_leg_time >= FRUIT_LEG_TIMEOUT:
		return false
	_fruit_bush_search_timer -= delta
	if _fruit_bush_search_timer <= 0.0:
		_fruit_bush_search_timer = RESOURCE_SEARCH_INTERVAL
		_fruit_run_bush = _forage_bush(_forage_target_id)
	elif _fruit_run_bush == null or not is_instance_valid(_fruit_run_bush) or _fruit_run_bush.is_depleted():
		_fruit_run_bush = null
	var bush := _fruit_run_bush
	if bush == null:
		_forage_target_id = ""
		_bush_pick_timer = 0.0
		return false
	if global_position.distance_to(bush.global_position) > BUSH_PICK_REACH:
		_bush_pick_timer = 0.0
		if push_repath_timer <= 0.0:
			push_repath_timer = PUSH_REPATH_INTERVAL
			set_new_destination(bush.global_position)
		return true
	_bush_pick_timer += delta
	if _bush_pick_timer >= BUSH_PICK_TIME:
		_bush_pick_timer = 0.0
		var fruit: ResourceProp = builder.pick_bush_fruit(bush)
		if fruit != null:
			fruit.grab()
			_carried.append(fruit)
			_fruit_leg_time = 0.0
	return true

# One tick of a fruit run: walk to the nearest loose fruit and grab it, repeat until the armful is 10 (or none are
# left), then walk onto the stockpile and let go -- the fruits settle there and are collected as usual.
func _update_fruit_run(delta: float) -> void:
	if is_eating:
		return # the bite comes first; the fruit stays in hand
	_fruit_leg_time += delta
	push_repath_timer -= delta
	_resource_search_timer -= delta
	if push_target != null and (not is_instance_valid(push_target) or push_target.collected or push_target.held):
		push_target = null
	if not _fruit_delivering and _carried.size() < (ResourceProp.MAX_CARRY_LOGS if _log_run else ResourceProp.MAX_CARRY):
		var searched_for_props := false
		if push_target == null:
			if _resource_search_timer <= 0.0:
				_resource_search_timer = RESOURCE_SEARCH_INTERVAL
				searched_for_props = true
				var next := _nearest_pushable_prop(not _log_run, _log_run)
				if next != null:
					next.set_meta("pusher", self)
					push_target = next
					_fruit_leg_time = 0.0
					push_repath_timer = 0.0
			var carrying_food := _carried.is_empty() or (is_instance_valid(_carried[0]) and String((_carried[0] as ResourceProp).get_meta("resource_type", "")) == "food")
			if push_target == null and not _log_run and carrying_food and _pick_from_bush(delta):
				return # busy picking from a bush
			if push_target == null and not searched_for_props and _carried.is_empty():
				return
		if push_target != null:
			if push_repath_timer <= 0.0:
				push_repath_timer = PUSH_REPATH_INTERVAL
				set_new_destination(push_target.global_position)
			if global_position.distance_to(push_target.global_position) <= FRUIT_GRAB_REACH:
				if push_target is ResourceProp and (push_target as ResourceProp).can_be_grabbed():
					(push_target as ResourceProp).grab()
					_carried.append(push_target)
					push_target = null
					_fruit_leg_time = 0.0
			elif _fruit_leg_time >= FRUIT_LEG_TIMEOUT:
				_ignored_props[push_target.get_instance_id()] = Time.get_ticks_msec() / 1000.0 + PUSH_IGNORE_TIME
				push_target = null
				_fruit_leg_time = 0.0
			return
	# Hands full, or nothing more to pick up: take what we have to the stockpile
	if _carried.is_empty():
		_finish_fruit_run()
		return
	if not _fruit_delivering:
		_fruit_delivering = true
		_fruit_leg_time = 0.0
		push_repath_timer = 0.0
		_deliver_free_point = null
		_deliver_zone_time = 0.0
		_deliver_jitter = Vector3(randf_range(-0.7, 0.7), 0.0, randf_range(-0.7, 0.7))
	var carried_type := String((_carried[0] as ResourceProp).get_meta("resource_type", "")) if is_instance_valid(_carried[0]) else ""
	if push_repath_timer <= 0.0:
		push_repath_timer = PUSH_REPATH_INTERVAL
		var store_zone: Variant = builder.zone_for_resource(carried_type) if carried_type != "" else (ZoneMap.Type.LOG_STOCKPILE if _log_run else ZoneMap.Type.FOOD_STOCKPILE)
		# Head for the nearest stockpile tile that still has room (re-checked every repath, as others fill it meanwhile).
		# None left = the stockpile is full: carry on to the nearest tile and set the load down beside it, as before.
		_deliver_free_point = builder.nearest_free_zone_point(carried_type, global_position) if carried_type != "" else null
		var target: Vector3 = _deliver_free_point if _deliver_free_point != null else builder.nearest_zone_point(store_zone, global_position)
		set_new_destination(target + _deliver_jitter)
	var zone_type: Variant = builder.zone_for_resource(carried_type) if carried_type != "" else (ZoneMap.Type.LOG_STOCKPILE if _log_run else ZoneMap.Type.FOOD_STOCKPILE)
	# Standing in the stockpile zone is enough to set the load down: on a tile that still has room straight away, anywhere else in
	# the zone after a few seconds (the pile itself can block the way to an empty tile's centre, and a dropped load claims the
	# nearest free slot by itself). Insisting on the exact free tile's centre is what left citizens standing in the pile unable to drop.
	var in_zone: bool = builder.zone_at(global_position) == zone_type
	var near_pile_edge: bool = _log_run and _is_blocked_by_pile() and builder.flat_distance_to_zone(zone_type, global_position) <= 1.2
	var at_store := false
	if in_zone or near_pile_edge:
		_deliver_zone_time += delta
		at_store = (in_zone and carried_type != "" and builder.stockpile_tile_has_room(global_position, carried_type)) or _deliver_zone_time >= DELIVER_ZONE_PATIENCE
	else:
		_deliver_zone_time = maxf(_deliver_zone_time - delta, 0.0)
	if not at_store and _deliver_free_point != null:
		at_store = Builder.flat_distance(global_position, _deliver_free_point) <= FREE_TILE_REACH # on the empty tile itself
	if not at_store:
		# Stockpile full: set the load down beside it instead of queueing at a pile that cannot take it (and tell the player)
		if carried_type != "" and builder.is_stockpile_full(carried_type) \
				and builder.flat_distance_to_zone(builder.zone_for_resource(carried_type), global_position) <= Builder.FULL_STOCKPILE_DROP_DISTANCE:
			builder.notify_stockpile_full(global_position, carried_type)
			at_store = true
	if at_store or _fruit_leg_time >= FRUIT_LEG_TIMEOUT * 2.0:
		_drop_carried(in_zone) # standing in the stockpile: set it down straight into the pile (no forward toss)
		_finish_fruit_run()

func _finish_fruit_run() -> void:
	is_pushing = false
	push_target = null
	_log_run = false
	_fruit_delivering = false
	_fruit_run_bush = null
	_after_push() # on to the next thing (more fruit / logs / back to work)

# What is in the arms weighs the citizen down (see Carrier._carried_mass)
func _carried_mass() -> float:
	return ResourceProp.carry_mass(_carried)

# Keeps the armful floating overhead; anything that ended the fruit task (new job, ...) drops it
func _hold_carried() -> void:
	if _carried.is_empty():
		return
	for i in range(_carried.size() - 1, -1, -1):
		var held_prop := _carried[i] as ResourceProp
		if not is_instance_valid(held_prop) or held_prop.collected:
			_carried.remove_at(i)
	if not is_pushing and not (is_building and _building_courier) and not is_fetching_water:
		_drop_carried()
		return
	var flat_velocity := Vector3(velocity.x, 0.0, velocity.z)
	if flat_velocity.length() > 0.1:
		_carry_forward = flat_velocity.normalized() # carried in front of them, the way they are walking
	var stack_y := 0.0
	for i in _carried.size():
		var prop := _carried[i] as ResourceProp
		prop.carry_to(global_position + ResourceProp.carry_offset_at(stack_y, _carry_forward), _carry_forward, self)
		stack_y += prop.carry_stack_height()

func _drop_carried(into_stockpile: bool = false) -> void:
	var to_drop: Array[ResourceProp] = []
	for node in _carried:
		var prop := node as ResourceProp
		if is_instance_valid(prop) and prop.is_inside_tree() and not prop.collected:
			to_drop.append(prop)
	_carried.clear()
	if into_stockpile and builder != null:
		builder.drop_props_into_stockpile(to_drop)
	else:
		for prop in to_drop:
			prop.release()

func _update_pushing(delta: float) -> void:
	_hold_carried()
	if not is_pushing:
		return
	_update_fruit_run(delta) # every task here is a carry run: pick up, walk to the stockpile, set it down (see _update_fruit_run)

# Standing task: move every loose log to the stockpile. `prop_name` (the log the player clicked) goes first; with
# "" the nearest one does. Called by PolicyEngine for ASSIGN_HAUL.
func _start_hauling(prop_name: String = "") -> void:
	_manual_foraging = false
	_forage_target_id = ""
	is_hauling = true
	_clear_fetching_water()
	is_going_to_position = false
	is_going_to_zone = false
	is_gathering = false # leave the tree
	is_building = false
	is_pushing = false
	push_target = null
	_haul_timer = 0.0
	var prop = builder.get_node_or_null(NodePath(prop_name)) if prop_name != "" else null
	if prop is ResourceProp and not prop.collected and not prop.held:
		_ignored_props.erase(prop.get_instance_id()) # the player asked for this one specifically
		_begin_pushing(prop)
	else:
		_start_pushing_nearest_prop()

# An idle hauler keeps an eye out for logs that need moving (new ones from the choppers, or ones it gave up on)
func _update_hauling(delta: float) -> void:
	if not is_hauling or is_pushing or is_gathering or is_building or is_eating or is_heading_to_rest or is_resting or builder == null:
		return
	_haul_timer -= delta
	if _haul_timer > 0.0:
		return
	_haul_timer = HAUL_CHECK_INTERVAL
	_start_pushing_nearest_prop()

# --- Fetching water -------------------------------------------------------

func _clear_fetching_water() -> void:
	is_fetching_water = false
	_fetch_water_bucket = null
	_fetch_water_shore = Vector3.INF
	_fetch_water_elapsed = 0.0
	_fetch_water_repath_timer = 0.0

func _nearest_empty_bucket() -> WaterBucket:
	if builder == null:
		return null
	var best: WaterBucket = null
	var best_dist := INF
	for node in builder.prop_snapshot():
		if not (node is WaterBucket):
			continue
		var bucket := node as WaterBucket
		if not is_instance_valid(bucket) or bucket.filled or bucket.collected or bucket.held or not bucket.can_be_grabbed():
			continue
		var d := Builder.flat_distance(global_position, bucket.global_position)
		if d < best_dist:
			best_dist = d
			best = bucket
	return best

func start_fetching_water(bucket_name: String = "") -> bool:
	if builder == null or collapsed or is_puppet:
		return false
	var bucket: WaterBucket = null
	for node in _carried:
		if node is WaterBucket and is_instance_valid(node) and not (node as WaterBucket).filled:
			bucket = node as WaterBucket
			break
	if bucket == null and bucket_name != "":
		var target: Node = builder.get_node_or_null(NodePath(bucket_name))
		if target is WaterBucket and is_instance_valid(target):
			var b := target as WaterBucket
			if not b.filled and not b.collected and not b.held and b.can_be_grabbed():
				bucket = b
	if bucket == null:
		bucket = _nearest_empty_bucket()
	if bucket == null:
		PolicyEngine.last_failure = "No empty bucket available."
		return false
	var shore: Vector3 = builder.nearest_shore_point(global_position)
	if shore == Vector3.INF:
		PolicyEngine.last_failure = "No water nearby."
		return false
	if is_resting or is_heading_to_rest:
		_stop_resting(0.0)
	if is_eating:
		_stop_eating(0.0)
	_manual_foraging = false
	_forage_target_id = ""
	is_gathering = false
	is_building = false
	is_pushing = false
	push_target = null
	is_hauling = false
	is_going_to_position = false
	is_going_to_zone = false
	is_wandering = false
	is_fetching_water = true
	_fetch_water_bucket = bucket
	_fetch_water_shore = shore
	_fetch_water_elapsed = 0.0
	_fetch_water_repath_timer = PUSH_REPATH_INTERVAL
	if _carried.has(bucket):
		set_new_destination(shore)
	else:
		set_new_destination(bucket.global_position)
	return true

func _update_fetching_water(delta: float) -> void:
	if not is_fetching_water:
		return
	if builder == null or collapsed:
		_clear_fetching_water()
		return
	_hold_carried()
	_fetch_water_elapsed += delta
	if _fetch_water_elapsed > FETCH_WATER_TIMEOUT:
		_drop_carried()
		_clear_fetching_water()
		return
	if not is_instance_valid(_fetch_water_bucket) or _fetch_water_bucket.collected:
		_clear_fetching_water()
		return
	if _fetch_water_bucket.filled:
		if _carried.has(_fetch_water_bucket):
			_drop_carried()
		_clear_fetching_water()
		return
	_fetch_water_repath_timer -= delta
	if not _carried.has(_fetch_water_bucket):
		if _fetch_water_bucket.held:
			_clear_fetching_water()
			return
		if _fetch_water_repath_timer <= 0.0:
			_fetch_water_repath_timer = PUSH_REPATH_INTERVAL
			set_new_destination(_fetch_water_bucket.global_position)
		if global_position.distance_to(_fetch_water_bucket.global_position) <= FRUIT_GRAB_REACH:
			if _fetch_water_bucket.can_be_grabbed():
				_fetch_water_bucket.grab()
				_carried.append(_fetch_water_bucket)
				_fetch_water_shore = builder.nearest_shore_point(global_position)
				if _fetch_water_shore == Vector3.INF:
					_drop_carried()
					_clear_fetching_water()
					return
				_fetch_water_repath_timer = PUSH_REPATH_INTERVAL
				set_new_destination(_fetch_water_shore)
		return
	if _fetch_water_repath_timer <= 0.0:
		_fetch_water_repath_timer = PUSH_REPATH_INTERVAL
		set_new_destination(_fetch_water_shore)
	if is_in_fluid() or WaterBucket.under_water(self, _fetch_water_bucket.global_position) or Builder.flat_distance(global_position, _fetch_water_shore) <= DRINK_REACH:
		_fetch_water_bucket.set_filled(true)
		_drop_carried()
		_clear_fetching_water()

# --- Eating ---------------------------------------------------------------

func _update_eating(delta: float) -> void:
	if builder == null:
		return
	_drink_retry_timer = maxf(_drink_retry_timer - delta, 0.0)
	if is_eating and _drinking:
		_update_drinking(delta)
		return
	if not is_eating:
		_eat_retry_timer = maxf(_eat_retry_timer - delta, 0.0)
		return # whether to start eating is an innate need (_update_needs -> start_eating)
	_eat_elapsed += delta
	if not builder.has_food():
		_stop_eating(5.0) # somebody ate the last of it
		return
	if _eat_elapsed > EAT_GIVE_UP_TIME:
		_stop_eating(EAT_RETRY_DELAY) # can't reach the stockpile
		return
	if (is_in_fluid() and not is_on_floor()) or not builder.is_at_food_store(global_position):
		return # still walking (or swimming) there: nobody eats from the water
	_eat_bite_timer -= delta
	if _eat_bite_timer > 0.0:
		return
	_eat_bite_timer = EAT_BITE_INTERVAL
	hunger = clampf(hunger + builder.take_food(), 0.0, 100.0)
	if hunger >= builder.eat_until:
		_stop_eating(0.0)

## Drop what they are doing, walk to the stockpile and eat until full, then resume what can be resumed.
func start_eating() -> bool:
	if is_eating or collapsed or builder == null or hunger >= builder.hungry_below or not builder.has_food():
		return false
	_begin_meal()
	_drinking = false
	set_new_destination(builder.nearest_zone_point(ZoneMap.Type.FOOD_STOCKPILE, global_position))
	return true

## Walk to a full bucket lying nearby, else to the shore, and drink.
func start_drinking() -> bool:
	if is_eating or collapsed or builder == null or thirst >= THIRSTY_BELOW or _drink_retry_timer > 0.0:
		return false
	_drink_bucket = _nearest_full_bucket(BUCKET_SEARCH_RADIUS)
	_drink_target = _drink_bucket.global_position if _drink_bucket != null else builder.nearest_shore_point(global_position)
	if _drink_target == Vector3.INF:
		_drink_retry_timer = 10.0
		return false
	cancel_innate_tasks()
	_begin_meal()
	_drop_tasks_for_food()
	_drinking = true
	_drink_elapsed = 0.0
	set_new_destination(_drink_target)
	return true

func _update_drinking(delta: float) -> void:
	_drink_elapsed += delta
	if _drink_elapsed > DRINK_GIVE_UP_TIME:
		_drink_retry_timer = 30.0
		_stop_eating(0.0)
		return
	if _drink_bucket != null:
		if not is_instance_valid(_drink_bucket) or not _drink_bucket.filled or _drink_bucket.held:
			_drink_bucket = null # somebody else got it: head for the shore instead
			_drink_target = builder.nearest_shore_point(global_position)
			if _drink_target == Vector3.INF:
				_drink_retry_timer = 10.0
				_stop_eating(0.0)
			else:
				set_new_destination(_drink_target)
		elif Builder.flat_distance(global_position, _drink_bucket.global_position) <= DRINK_REACH:
			_drink_bucket.set_filled(false)
			thirst = 100.0
			_stop_eating(0.0)
	elif is_in_fluid() or Builder.flat_distance(global_position, _drink_target) <= DRINK_REACH:
		thirst += HAND_DRINK_RATE * delta
		if thirst >= 99.0:
			_stop_eating(0.0)

func _nearest_full_bucket(radius: float) -> WaterBucket:
	var best: WaterBucket = null
	var best_distance := radius
	for prop in builder.prop_snapshot():
		if is_instance_valid(prop) and prop is WaterBucket and prop.filled and not prop.held and not prop.collected:
			var distance := Builder.flat_distance(global_position, prop.global_position)
			if distance < best_distance:
				best = prop
				best_distance = distance
	return best

## Remember what to go back to and put it aside, for a meal or a drink
func _begin_meal() -> void:
	if _eat_resume_hint != "":
		_eat_resume = _eat_resume_hint
	elif is_resting or is_heading_to_rest:
		_eat_resume = "rest"
	elif is_building:
		_eat_resume = "build"
	elif is_gathering:
		_eat_resume = "gather"
	elif is_going_to_position:
		_eat_resume = "go_to_position"
	else:
		_eat_resume = ""
	is_resting = false # a hungry citizen gets up for a meal (and goes back to bed after, see _stop_eating)
	is_wandering = false
	is_heading_to_rest = false
	is_going_to_position = false # the bite comes first; they do not resume the walk
	is_going_to_zone = false
	is_gathering = false
	is_building = false # (the site keeps its builder slot; _stop_eating walks back to it)
	is_eating = true
	_eat_elapsed = 0.0
	_eat_bite_timer = 0.0

func _stop_eating(retry_delay: float) -> void:
	is_eating = false
	_eat_retry_timer = retry_delay
	var resume := _eat_resume
	_eat_resume = ""
	match resume:
		"build":
			if builder.construction_sites.has(build_target_id):
				_start_building(build_target_id)
		"gather":
			_start_gathering()
		"push":
			_after_push(true)
		"go_to_position":
			is_going_to_position = true
			_go_elapsed = 0.0
			set_new_destination(_go_target)
		"rest":
			if builder.is_night():
				start_resting() # still night: back to bed

# Begins walking to an already-assigned construction site
func _start_building(site_id: String) -> void:
	_manual_foraging = false
	_forage_target_id = ""
	is_hauling = false # an explicit site assignment replaces a hauling task
	_clear_fetching_water()
	is_going_to_position = false
	_building_courier = false
	_building_courier_timer = 0.0
	_build_fetch_target = null
	_build_fetch_time = 0.0
	build_target_id = site_id
	is_building = true
	set_new_destination(builder.construction_sites[site_id].position)

func _update_building(delta: float) -> void:
	if not is_building:
		return
	if builder == null:
		is_building = false
		_build_fetch_target = null
		return
	
	# Site finished, got demolished, or was unassigned -- stop walking toward it
	if not builder.construction_sites.has(build_target_id):
		is_building = false
		_building_courier = false
		_build_fetch_target = null
		build_target_id = NO_ID
		return
	
	var site = builder.construction_sites[build_target_id]
	if not data.id in site.assigned_builders:
		is_building = false
		_building_courier = false
		_build_fetch_target = null
		build_target_id = NO_ID
		return

	var missing_resource: String = builder.get_site_missing_resource(build_target_id)
	if missing_resource == "":
		_build_fetch_target = null
		_build_fetch_time = 0.0
		if _building_courier:
			_building_courier = false
			_drop_carried()
			set_new_destination(site.position)
	else:
		_building_courier = true
		var cargo: ResourceProp = null
		if not _carried.is_empty():
			cargo = _carried[0] as ResourceProp
		if cargo != null and is_instance_valid(cargo):
			var cargo_type := String(cargo.get_meta("resource_type", ""))
			if cargo_type != missing_resource:
				_drop_carried()
				cargo = null
		else:
			cargo = null

		if cargo == null:
			if _build_fetch_target != null and (not is_instance_valid(_build_fetch_target) or not _build_fetch_target.can_be_grabbed() or String(_build_fetch_target.get_meta("resource_type", "")) != missing_resource):
				_build_fetch_target = null
				_build_fetch_time = 0.0
			if _build_fetch_target == null:
				_building_courier_timer -= delta
				if _building_courier_timer <= 0.0:
					_building_courier_timer = BUILD_MATERIAL_CHECK_INTERVAL
					var prop: ResourceProp = builder.get_available_resource_prop(missing_resource, global_position, _ignored_props)
					if prop != null:
						_build_fetch_target = prop
						_build_fetch_time = 0.0
						set_new_destination(prop.global_position)
					else:
						set_new_destination(site.position)
			if _build_fetch_target != null:
				_build_fetch_time += delta
				_building_courier_timer -= delta
				if _building_courier_timer <= 0.0:
					_building_courier_timer = PUSH_REPATH_INTERVAL
					set_new_destination(_build_fetch_target.global_position)
				if global_position.distance_to(_build_fetch_target.global_position) <= FRUIT_GRAB_REACH:
					if _build_fetch_target.can_be_grabbed():
						_build_fetch_target.grab()
						_carried.append(_build_fetch_target)
						cargo = _build_fetch_target
						_build_fetch_target = null
						_build_fetch_time = 0.0
						set_new_destination(site.position)
				elif _build_fetch_time >= FRUIT_LEG_TIMEOUT:
					_ignored_props[_build_fetch_target.get_instance_id()] = Time.get_ticks_msec() / 1000.0 + PUSH_IGNORE_TIME
					_build_fetch_target = null
					_build_fetch_time = 0.0

		if cargo != null and is_instance_valid(cargo):
			cargo.carry_to(global_position + ResourceProp.carry_offset(0, _carry_forward), _carry_forward, self)
			if global_position.distance_to(site.position) <= BUILD_MATERIAL_DELIVERY_REACH:
				if builder.deliver_site_resource(build_target_id, missing_resource, cargo):
					_carried.erase(cargo)
					_building_courier = false
					_building_courier_timer = 0.0
				else:
					_drop_carried()
					_building_courier = false
	
	# Building costs energy while actively assigned to a site -- same
	# per-second model as gathering (see Structure.build_energy_required).
	var structure: Structure = builder.structures[site.structure_index]
	energy = clamp(energy - structure.build_energy_required * delta, 0.0, 100.0)

# The agent raises its path by -path_height_offset (to the capsule centre), and compares that raised path end with target_position
# for both "reachable" and "arrived". So a navmesh point handed to it has to be raised the same way.
func _agent_target(point: Vector3) -> Vector3:
	return point + Vector3.UP * _feet_offset

## Every destination is snapped onto the navmesh here, so a raw prop / site / chase position (possibly in water or on a
## hut) can never make the path query start from or aim at a polygon that does not exist.
func set_new_destination(target: Vector3):
	var map_rid: RID = nav_agent.get_navigation_map()
	var synced := NavigationServer3D.map_get_iteration_id(map_rid) != 0
	if synced:
		_swim_goal = NavigationServer3D.map_get_closest_point(map_rid, target) # (a swimmer heads straight for this, see _swim_wanted)
	if _off_navmesh:
		return # lost off the navmesh: no path queries until it is back
	if Time.get_ticks_msec() < _nav_cooldown_until_ms:
		return # a path just failed: don't ask again straight away (see _abandon_unreachable_path)
	if not synced:
		return # navmesh not synced yet: the policies ask again within half a second
	if _has_nav_target and nav_agent.target_position.distance_squared_to(_agent_target(_swim_goal)) < 0.04:
		return # destination barely moved: avoid re-dirtying the NavigationAgent3D path
	# Check the route BEFORE the NavigationAgent3D sees the target. The engine prints "Invalid navigation index or connection pointers"
	# (is_reachable == false) the moment a path query is made towards a piece of navmesh that is not connected to this citizen's own, and
	# is_navigation_finished() / is_target_reachable() run that query themselves, so guarding after the fact still logs it once per target.
	var swimming_now := is_in_fluid() and not is_on_floor() # (a swimmer heads straight for _swim_goal, no path queries)
	if not swimming_now and not _goal_reachable(_swim_goal):
		_has_nav_target = false
		nav_agent.target_position = global_position # trivial query from our own spot
		_dest_unreachable = true # handled in _physics_process (written off, or another tree is picked)
		return
	_dest_unreachable = false
	_has_nav_target = true
	nav_agent.target_position = _agent_target(_swim_goal)

# Cached reachability of the last destination (can_reach() is a full path query: repaths towards a prop that barely moved reuse it)
var _dest_unreachable := false
var _reach_goal := Vector3.INF
var _reach_ok := true
var _reach_cache_until_ms := 0
const REACH_CACHE_MS := 2000

static var _reach_debug_prints := 0
var _reach_fail_streak := 0
var _stranded_until_ms := 0

func _goal_reachable(goal: Vector3) -> bool:
	var now := Time.get_ticks_msec()
	if now < _stranded_until_ms:
		return false # this citizen keeps failing from where it stands: no more queries for a moment (each failed one logs an engine error)
	if now < _reach_cache_until_ms and _reach_goal != Vector3.INF and _reach_goal.distance_squared_to(goal) < 1.0:
		return _reach_ok
	_reach_goal = goal
	_reach_cache_until_ms = now + REACH_CACHE_MS
	# 1) Is the destination on the main navmesh at all? Asked once per 2 m cell for everybody (Builder.goal_on_main_island).
	if builder != null and not builder.goal_on_main_island(goal):
		_reach_ok = false
		return false
	# 2) The goal is fine, so a failure now means THIS citizen is standing on a cut-off patch (or has no route from it)
	_reach_ok = can_reach(goal)
	if _reach_ok:
		_reach_fail_streak = 0
	else:
		_reach_fail_streak += 1
		if OS.is_debug_build() and _reach_debug_prints < 6:
			_reach_debug_prints += 1
			print("[nav] %s cannot reach a good goal: pos=%s on-mesh=%s goal=%s" % [name, global_position, NavigationServer3D.map_get_closest_point(nav_agent.get_navigation_map(), global_position), goal])
		if _reach_fail_streak >= 3:
			_stranded_until_ms = now + 3000
			_reach_fail_streak = 0
	return _reach_ok

# --- Swimming ---
const SWIM_DETOUR_ANGLE := deg_to_rad(70.0)
var _swim_goal := Vector3.ZERO
var _swim_sample_time := 0.0
var _swim_sample_pos := Vector3.ZERO
var _swim_detour_time := 0.0
var _swim_detour_sign := 1.0

## Heading while swimming: straight at the goal, or straight back to the nearest dry navmesh point if the goal is out in water.
## If that gets nowhere for ~0.8 s (a wall, a pier, the bank) it swings 70 degrees to one side for a moment, the other side the next time.
func _swim_wanted(delta: float) -> Vector3:
	# Always prioritize getting out of the ocean back onto dry land!
	var map_rid: RID = nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(map_rid) != 0:
		var shore := NavigationServer3D.map_get_closest_point(map_rid, global_position)
		var fluid_y := _water_level_at(shore)
		if (is_nan(fluid_y) or shore.y > fluid_y + 0.35) and shore.distance_squared_to(global_position) > 0.25:
			_swim_goal = shore
	var to_goal := Vector3(_swim_goal.x - global_position.x, 0.0, _swim_goal.z - global_position.z)
	if to_goal.length() < 1.0:
		_swim_sample_time = 0.0
		return Vector3.ZERO
	var dir := to_goal.normalized()
	if _swim_detour_time > 0.0:
		_swim_detour_time -= delta
		dir = dir.rotated(Vector3.UP, _swim_detour_sign * SWIM_DETOUR_ANGLE)
	else:
		if _swim_sample_time == 0.0:
			_swim_sample_pos = global_position
		_swim_sample_time += delta
		if _swim_sample_time >= 0.8:
			var moved := Vector2(global_position.x - _swim_sample_pos.x, global_position.z - _swim_sample_pos.z).length()
			_swim_sample_time = 0.0
			if moved < actual_speed * WATER_RESISTANCE * 0.8 * 0.25:
				_swim_detour_time = 0.7
				_swim_detour_sign = -_swim_detour_sign
	return dir * actual_speed

# A path that comes back empty is re-requested by the NavigationAgent3D on EVERY frame, and each failed query searches the whole
# island and prints an engine error (which also crawls in the editor's debugger): that is what shows up as a few seconds at 7 FPS.
# Typical causes: the citizen's own spot (e.g. a hut interior) or the target is a piece of navmesh not connected to the rest.
# After UNREACHABLE_GIVE_UP real seconds of "no path" the destination becomes the citizen's own spot (a trivial query), and new
# destinations are ignored for NAV_FAIL_COOLDOWN_MS so that retrying tasks ask a few times a second at most.
const NAV_FAIL_COOLDOWN_MS := 750
var _unreachable_general := 0.0
var _nav_cooldown_until_ms := 0
var _has_nav_target := false

func _abandon_unreachable_path() -> void:
	var now := Time.get_ticks_msec()
	_has_nav_target = false
	nav_agent.target_position = global_position
	_nav_cooldown_until_ms = now + NAV_FAIL_COOLDOWN_MS
	# Write off whatever the citizen was heading for, so the same unreachable log / stump is not picked again straight away
	# (a log that landed in the water or inside a structure, say): it otherwise re-queries it forever
	var ignore_until := now / 1000.0 + PUSH_IGNORE_TIME
	if is_clearing_stump and is_instance_valid(_stump_target):
		_ignored_props[_stump_target.get_instance_id()] = ignore_until
		_stop_clearing_stump()
	elif is_pushing and not _fruit_delivering and is_instance_valid(push_target):
		_ignored_props[push_target.get_instance_id()] = ignore_until
		push_target = null
		_fruit_leg_time = 0.0

func _navigation_ready() -> bool:
	return not _initial_navigation_pending and NavigationServer3D.map_get_iteration_id(nav_agent.get_navigation_map()) != 0

# Safety net against a citizen being launched away (stacked spawn, a shove that piled up, a tumbling log): speed is capped,
# and one that ends up away from the navmesh (off the island) stops asking for paths -- see _tick_off_navmesh().
# It is NOT put back on land: it stays wherever it landed (and dies if it falls out of the world).
const MAX_FLAT_SPEED := 20.0
const MAX_UP_SPEED := 20.0
const SPAWN_SPEED_CAP := 4.0 # m/s: right after spawning, overlap shoves (stacked citizens, a hut or log under the spawn point) are capped this hard
const SPAWN_GRACE := 2.5 # seconds the tight cap applies for
var _spawn_grace := SPAWN_GRACE
const NAV_QUERY_TOLERANCE := 1.5 # metres from the navmesh within which path queries are made: further out the engine's path corridor fails ("most reachable polygons")
var _near_navmesh := false
const NAV_BACK_MAX_DISTANCE := 6.0 # a citizen further than this from the navmesh is left alone (see _tick_off_navmesh)
var _nav_back := Vector3.ZERO
var _nav_back_ok := false
const PERCH_HEIGHT := 0.3 # metres above the navmesh that count as standing on something (a log) rather than on the ground
var _perched := false
var _perched_on_log := false # perched on a log (or a pile of them): unlike a stump, a log gap needs a hop to get out of, see _try_unstick_jump
var _perch_toward := Vector3.ZERO
var _perch_random_angle := 0.0

# --- Stranded: standing on something that is not on the navmesh (the dirt stud inside a hut, a ledge, a prop) ---------------
# Path queries do not work from there, so a citizen that landed on such a spot used to stand frozen for good (and starve). One
# that is on the ground, not moving, and clearly off the mesh now hops toward the nearest navmesh point, again and again, until
# it is back on it. A destination they were given makes the hop come sooner.
const STRANDED_MIN_GAP := 0.6 # flat metres from the nearest navmesh point that count as off it
const STRANDED_MIN_RISE := 0.45 # ...or this far above it (standing on something)
const STRANDED_WAIT := 1.5 # seconds standing still off the mesh before the hop
const STRANDED_WAIT_ORDERED := 0.4 # ...when there is somewhere they were told to go
const STRANDED_HOP_UP := 4.5
const STRANDED_HOP_OUT := 3.5
const NAV_BACK_MAX_DROP := 4.0 # metres below their feet the way back to the navmesh may lie (they walk / hop off a ledge to rejoin it)
var _nav_closest := Vector3.ZERO
var _nav_closest_ok := false
var _feet_offset := 1.0 # origin-to-feet distance: the capsule is centred on the origin (set in _ready)
var _stranded_time := 0.0

func _update_stranded(delta: float) -> void:
	if not _nav_closest_ok or not is_on_floor() or _perched or is_resting or collapsed or is_in_fluid() or is_clearing_stump \
			or (is_eating and builder != null and builder.is_at_food_store(global_position)):
		_stranded_time = 0.0
		return
	var to_nav := Vector3(_nav_closest.x - global_position.x, 0.0, _nav_closest.z - global_position.z)
	var rise := (global_position.y - _feet_offset) - _nav_closest.y
	if (to_nav.length() <= STRANDED_MIN_GAP and rise <= STRANDED_MIN_RISE) or to_nav.length() > NAV_BACK_MAX_DISTANCE:
		_stranded_time = 0.0
		return
	var real := get_real_velocity()
	if Vector2(real.x, real.z).length() > 0.4:
		_stranded_time = 0.0 # still going somewhere
		return
	var ordered := Vector2(_swim_goal.x - global_position.x, _swim_goal.z - global_position.z).length() > 1.5
	_stranded_time += delta
	if _stranded_time < (STRANDED_WAIT_ORDERED if ordered else STRANDED_WAIT):
		return
	_stranded_time = -0.6 # a hop that did not get them off gets a short breather before the next
	var out := to_nav
	if out.length() < 0.2:
		out = _perch_toward
	if out.length() < 0.2:
		out = Vector3(cos(_perch_random_angle), 0.0, sin(_perch_random_angle)) # right on top of it: any way off will do
		_perch_random_angle = randf() * TAU
	out = out.normalized()
	velocity = Vector3(out.x * STRANDED_HOP_OUT, STRANDED_HOP_UP, out.z * STRANDED_HOP_OUT)

# --- Up on a hut: nothing there is navmesh, so a citizen that spawned on (or climbed onto) a roof used to stay up there ---------
# _guard_runaway() notices it (a raised, non-navmesh floor over a hut's outline) and points _perch_toward at the nearest edge, so they
# walk off. If they are still up there after ROOF_WALK_OFF_TIME (a lip, a slope, a jam) they are set down just past that edge at the
# same height and simply fall onto the navmesh below, without fall damage.
const ROOF_WALK_OFF_TIME := 2.0
var _roof_exit := Vector3.INF
var _roof_time := 0.0

func _update_roof_drop(delta: float) -> void:
	if _roof_exit == Vector3.INF or not _perched or not is_on_floor() or collapsed or is_resting:
		_roof_time = 0.0
		return
	_roof_time += delta
	if _roof_time < ROOF_WALK_OFF_TIME:
		return
	_roof_time = 0.0
	_no_fall_damage_until_ms = Time.get_ticks_msec() + 4000
	global_position = Vector3(_roof_exit.x, global_position.y + 0.1, _roof_exit.z)
	velocity = Vector3.ZERO
	_perched = false
	_roof_exit = Vector3.INF

# --- Raised under 2 m: walk off, then drop ------------------------------------------------------------------------------------
# A citizen standing on something that is not navmesh (a bush top it spawned on, a prop) at most DROP_OFF_MAX_HEIGHT above the navmesh
# walks toward the nearest navmesh point (_perched, see _guard_runaway). If it is still up there after DROP_OFF_WALK_TIME (a lip, a
# jam) it is set down just past the edge at the same height and falls onto the navmesh, without fall damage. Higher up is left to the
# other recoveries.
const DROP_OFF_MAX_HEIGHT := 2.0
const DROP_OFF_WALK_TIME := 1.5
var _drop_exit := Vector3.INF
var _drop_time := 0.0

func _update_drop_off(delta: float) -> void:
	if _drop_exit == Vector3.INF or not _perched or not is_on_floor() or collapsed or is_resting or is_clearing_stump:
		_drop_time = 0.0
		return
	_no_fall_damage_until_ms = Time.get_ticks_msec() + 1500 # stepping off a drop this low must not hurt
	_drop_time += delta
	if _drop_time < DROP_OFF_WALK_TIME:
		return
	_drop_time = 0.0
	_no_fall_damage_until_ms = Time.get_ticks_msec() + 4000
	global_position = Vector3(_drop_exit.x, global_position.y + 0.1, _drop_exit.z)
	velocity = Vector3.ZERO
	_perched = false
	_drop_exit = Vector3.INF

var _hand_eat_timer := 0.0

## For a citizen that cannot walk to its food (stranded off the navmesh): eat what is right there, a few times a second at most
func _hand_eat_tick(delta: float) -> void:
	_hand_eat_timer -= delta
	if _hand_eat_timer > 0.0:
		return
	_hand_eat_timer = POLICY_INTERVAL
	if builder != null and hunger < builder.hungry_below:
		_eat_what_is_at_hand(FOOD_SHARE_RADIUS)

## Food in the arms, in somebody's arms (when starving) or lying within `reach` is eaten without going anywhere: for a citizen
## that cannot walk to it (out cold, stranded). Returns true if a bite was taken.
func _eat_what_is_at_hand(reach: float) -> bool:
	for held in _carried:
		if is_instance_valid(held) and String((held as ResourceProp).get_meta("resource_type", "")) == "food":
			_carried.erase(held)
			_eat_prop_now(held as ResourceProp)
			return true
	if hunger < starving_below and _take_food_from_nearby():
		return true
	var fruit := _nearest_loose_fruit(reach)
	if fruit != null:
		_eat_prop_now(fruit)
		return true
	return false

# Walking into something (a single log across the path) and not getting anywhere: hop. The hop in the wander code only
# fires while idle-wandering, which does not clear an obstacle the citizen is pressed against.
const STUCK_SAMPLE_TIME := 0.4 # seconds between progress checks while walking
const STUCK_MIN_PROGRESS := 0.35 # fraction of the distance a walk should cover that still counts as getting somewhere
const STUCK_JUMP_SPEED := 6.0
const STUCK_JUMP_FORWARD := 3.0 # forward speed of the hop, so it carries them over the log instead of straight back down
const STUCK_JUMP_COOLDOWN := 0.8
const UNSTICK_DETOUR_TIME := 2.0
const UNSTICK_DETOUR_ANGLE := deg_to_rad(85.0)
var _stuck_sample_time := 0.0
var _stuck_sample_pos := Vector3.ZERO
var _stuck_cooldown := 0.0
var _stuck_fail_count := 0
var _unstick_detour_time := 0.0
var _unstick_detour_sign := 1.0

func _is_blocked_by_pile() -> bool:
	for i in get_slide_collision_count():
		var col := get_slide_collision(i).get_collider()
		if col is ResourceProp and (col as ResourceProp).in_pile:
			return true
	return false

func _is_blocked_by_structure() -> bool:
	if builder == null or builder.world == null:
		return false
	for i in get_slide_collision_count():
		if get_slide_collision(i).get_collider() == builder.world:
			return true
	return false

func _try_unstick_jump(wanted: Vector3, delta: float) -> void:
	_stuck_cooldown = maxf(_stuck_cooldown - delta, 0.0)
	var want := Vector2(wanted.x, wanted.z).length()
	if want < 0.5 or (_perched and not _perched_on_log): # (perched on a stump or logpile: walk off, never hop. Wedged on loose logs: hop once)
		_stuck_sample_time = 0.0 # not trying to go anywhere
		_stuck_fail_count = 0
		return
	if is_heading_to_rest and builder != null and builder.get_structure_position(_rest_shelter_id) != Vector3.INF \
			and Builder.flat_distance(global_position, builder.get_structure_position(_rest_shelter_id)) <= HUT_NO_HOP_REACH:
		_stuck_sample_time = 0.0 # pressed against the hut they are heading for: hopping at its wall gets them nowhere
		_stuck_fail_count = 0
		return
	if _stuck_sample_time == 0.0:
		_stuck_sample_pos = global_position
	_stuck_sample_time += delta
	if _stuck_sample_time < STUCK_SAMPLE_TIME:
		return
	# Measured as distance actually covered (not speed): a citizen leaning on a log that creeps along still counts as stuck
	var moved := Vector2(global_position.x - _stuck_sample_pos.x, global_position.z - _stuck_sample_pos.z).length()
	var expected := want * _stuck_sample_time
	_stuck_sample_time = 0.0
	if moved >= expected * STUCK_MIN_PROGRESS:
		_stuck_fail_count = 0
		return
	if not is_on_floor() or _stuck_cooldown > 0.0:
		return
	# Repeated failed jumps or running into a stacked logpile or placed structure: steer sideways around it instead of hopping in place
	if _stuck_fail_count >= 1 or _is_blocked_by_pile() or _is_blocked_by_structure():
		_unstick_detour_time = UNSTICK_DETOUR_TIME
		if _stuck_fail_count % 2 == 0:
			_unstick_detour_sign = -_unstick_detour_sign
		_stuck_cooldown = STUCK_JUMP_COOLDOWN
		_stuck_fail_count += 1
		return
	_stuck_fail_count += 1
	var dir := Vector3(wanted.x, 0.0, wanted.z).normalized()
	velocity = Vector3(dir.x * STUCK_JUMP_FORWARD, STUCK_JUMP_SPEED, dir.z * STUCK_JUMP_FORWARD)
	_stuck_cooldown = STUCK_JUMP_COOLDOWN
const OFF_NAVMESH_DISTANCE := 4.0 # metres from the nearest navmesh point before a citizen counts as off the navmesh
const STRAY_CHECK_INTERVAL := 0.5
var _stray_timer := randf() * STRAY_CHECK_INTERVAL # staggered: 100 citizens must not all query the navmesh on the same frame
var _off_navmesh := false
func _guard_runaway(delta: float) -> void:
	var flat_cap := MAX_FLAT_SPEED if _spawn_grace <= 0.0 else SPAWN_SPEED_CAP
	var up_cap := MAX_UP_SPEED if _spawn_grace <= 0.0 else SPAWN_SPEED_CAP
	_spawn_grace -= delta
	var flat := Vector2(velocity.x, velocity.z)
	if flat.length() > flat_cap:
		flat = flat.limit_length(flat_cap)
		velocity.x = flat.x
		velocity.z = flat.y
	velocity.y = minf(velocity.y, up_cap)
	_stray_timer -= delta
	if _stray_timer > 0.0:
		return
	_stray_timer = STRAY_CHECK_INTERVAL
	var map_rid: RID = nav_agent.get_navigation_map()
	if NavigationServer3D.map_get_iteration_id(map_rid) == 0:
		return
	var closest := NavigationServer3D.map_get_closest_point(map_rid, global_position)
	var was_off := _off_navmesh
	_off_navmesh = closest.distance_to(global_position) > OFF_NAVMESH_DISTANCE
	if was_off and not _off_navmesh and _swim_goal != Vector3.ZERO:
		_has_nav_target = true
		nav_agent.target_position = _agent_target(_swim_goal) # back on the navmesh: carry on to wherever they were last sent
	_near_navmesh = closest.distance_to(global_position) <= NAV_QUERY_TOLERANCE
	_nav_closest = closest
	_nav_closest_ok = true
	var feet_above_navmesh := (global_position.y - _feet_offset) - closest.y
	# Any raised collider can strand a citizen, including a corpse or a structure surface.
	# Walk toward the nearest navmesh point and let gravity carry them down instead of hopping.
	var was_perched := _perched
	_perched = false
	_perched_on_log = false
	_roof_exit = Vector3.INF
	if is_on_floor():
		for slide_index in get_slide_collision_count():
			var floor_hit := get_slide_collision(slide_index)
			if floor_hit.get_normal().y <= 0.5:
				continue
			var collider := floor_hit.get_collider() as Node
			var floor_object := _perch_object(collider)
			if floor_object != null or feet_above_navmesh > PERCH_HEIGHT:
				_perched = true
				_perched_on_log = floor_object is ResourceProp and not (floor_object as ResourceProp).in_pile
				if floor_object is ResourceProp and (floor_object as ResourceProp).in_pile:
					_perch_toward = Vector3(global_position.x - floor_object.global_position.x, 0.0, global_position.z - floor_object.global_position.z)
				else:
					_perch_toward = Vector3(closest.x - global_position.x, 0.0, closest.z - global_position.z)
				if _perch_toward.length() < 0.2 and floor_object != null:
					_perch_toward = Vector3(global_position.x - floor_object.global_position.x, 0.0, global_position.z - floor_object.global_position.z)
				elif _perch_toward.length() < 0.2 and collider is Node3D:
					_perch_toward = Vector3(global_position.x - (collider as Node3D).global_position.x, 0.0, global_position.z - (collider as Node3D).global_position.z)
				# Up on a hut (no navmesh there): head for the nearest edge of its outline and off it, onto the ground, see _update_roof_drop
				if floor_object == null and feet_above_navmesh > PERCH_HEIGHT and builder != null:
					var exit: Vector3 = builder.hut_exit_point(global_position)
					if exit != Vector3.INF:
						_roof_exit = exit
						_perch_toward = Vector3(exit.x - global_position.x, 0.0, exit.z - global_position.z)
				break
	# Fallback when the floor collision is not reported as the stump (e.g. the citizen is wedged against its edge): judge by position
	if is_on_floor() and not _perched:
		for stump_node in builder.stumps_near(global_position, 1.0):
			if not is_instance_valid(stump_node):
				continue
			var stump := stump_node as Node3D
			if stump == null:
				continue
			var flat_off := Vector3(global_position.x - stump.global_position.x, 0.0, global_position.z - stump.global_position.z)
			if flat_off.length() < 0.9 and global_position.y > stump.global_position.y + 0.4:
				_perched = true
				_perch_toward = flat_off
				break
	# Standing on something that is not navmesh (a bush top, a prop) less than DROP_OFF_MAX_HEIGHT above it: step off. The checks
	# above only notice floors they recognise, so any raised floor that is within reach of the navmesh counts here too.
	_drop_exit = Vector3.INF
	if is_on_floor() and feet_above_navmesh > PERCH_HEIGHT and feet_above_navmesh <= DROP_OFF_MAX_HEIGHT \
			and closest.distance_to(global_position) <= NAV_BACK_MAX_DISTANCE:
		if not _perched:
			_perched = true
			_perch_toward = Vector3(closest.x - global_position.x, 0.0, closest.z - global_position.z)
		if not _perched_on_log and _roof_exit == Vector3.INF:
			_drop_exit = closest # (logs get the hop in _try_unstick_jump, huts the roof drop)
	if _perched and not was_perched:
		_perch_random_angle = randf() * TAU # (used if they are exactly on top of its centre)
	# Off the navmesh on solid ground (a beach): the way back, but only if it is not downhill (no walking off ledges)
	_nav_back = Vector3(closest.x - global_position.x, 0.0, closest.z - global_position.z)
	_nav_back_ok = closest.distance_to(global_position) <= NAV_BACK_MAX_DISTANCE and closest.y > global_position.y - _feet_offset - NAV_BACK_MAX_DROP

## The log (ResourceProp) or stump (anything in the "depleted_object" group) that a floor collider belongs to, or null
func _perch_object(collider: Object) -> Node3D:
	var node := collider as Node
	while node != null:
		if node is ResourceProp or node.is_in_group("depleted_object") or node.is_in_group("corpse"):
			return node as Node3D
		node = node.get_parent()
	return null

## The physics-only frame of a citizen that is off the navmesh: no navigation or path queries, no tasks.
func _tick_off_navmesh(delta: float, in_fluid: bool) -> void:
	# Standing on solid ground but away from the navmesh (a beach, a ledge): walk back to it. In the water, see _swim_wanted.
	var back := Vector3.ZERO
	if is_on_floor() and not in_fluid and _nav_back_ok and _nav_back.length() > 0.2:
		back = _nav_back.normalized() * actual_speed * 0.8
	# Perched off the navmesh: step off the raised surface before following the path back.
	if _perched:
		var off_dir := _perch_toward
		if off_dir.length() < 0.2:
			off_dir = Vector3(cos(_perch_random_angle), 0.0, sin(_perch_random_angle))
		back = off_dir.normalized() * actual_speed * 0.8
	_wanted_velocity = back
	steer_horizontal(back, delta)
	_update_going_to_position(delta)
	_update_stranded(delta)
	_update_roof_drop(delta)
	_update_drop_off(delta)
	_hand_eat_tick(delta)
	is_active = false
	_tick_vitals(delta)
	_before_slide()
	var fall_speed := -velocity.y
	move_and_slide()
	_apply_fall_damage(fall_speed, in_fluid)
	_push_colliding_bodies()
	_publish_net_state(delta)
	_update_visual_facing(delta)
	_update_nameplate()
	_check_out_of_world()

## Can this citizen walk to `pos` on the current navmesh? Used to refuse an assignment up front instead of letting the
## citizen wander off and give up (the Policy Engine reports the refusal to the player).
func can_reach(pos: Vector3) -> bool:
	var swimming := is_in_fluid() and not is_on_floor()
	if _off_navmesh and not _nav_back_ok and not swimming:
		return false # (one that can still get back onto the navmesh accepts the order and hops back first)
	var map_rid:RID = nav_agent.get_navigation_map()
	if not _navigation_ready():
		return true # map not synced yet: can't tell, don't refuse
	var start := global_position
	if not _near_navmesh or _off_navmesh or _perched or swimming:
		start = NavigationServer3D.map_get_closest_point(map_rid, global_position)
		if not swimming and start.distance_to(global_position) > NAV_BACK_MAX_DISTANCE:
			return false
	var goal := NavigationServer3D.map_get_closest_point(map_rid, pos)
	var path := NavigationServer3D.map_get_path(map_rid, start, goal, true)
	if path.is_empty():
		return false
	return path[path.size() - 1].distance_to(goal) < 1.0

## Drop whatever the citizen was walking to and stay put for a few seconds before the wander routine takes over again.
func stand_still(seconds: float) -> void:
	is_gathering = false
	gather_target_id = NO_ID
	_has_nav_target = false
	nav_agent.target_position = global_position
	_wanted_velocity = Vector3.ZERO
	_stand_still_timer = seconds

# --- What the policies can ask of a citizen ---------------------------------
# Situation getters read by PolicyEngine's citizen fields, and the actions its default traditions run.

func is_busy() -> bool:
	return is_gathering or is_building or is_pushing or is_fetching_water or is_eating or is_foraging or is_burying or is_clearing_stump or is_reading_board or is_heading_to_rest or is_resting \
			or is_going_to_position or is_going_to_zone or is_chasing_player

func task_name() -> String:
	if is_eating: return "drinking" if _drinking else "eating"
	if is_foraging: return "foraging"
	if is_burying: return "burying"
	if is_clearing_stump: return "clearing a stump"
	if is_reading_board: return "reading notices"
	if is_going_to_position: return "walking"
	if is_going_to_zone: return "walking to zone"
	if is_resting or is_heading_to_rest: return "resting"
	if is_pushing: return "pushing"
	if is_building: return "building"
	if is_gathering: return "gathering"
	if is_fetching_water: return "fetching water"
	if is_hauling: return "hauling"
	if is_wandering: return "wandering"
	return "idle"

## Not already eating, not in the middle of shoving a log (that is finished first), not sulking after giving up
func eat_ready() -> bool:
	return not is_eating and not is_pushing and _eat_retry_timer <= 0.0

## Not already in bed or on the way, not in the middle of shoving a log (that is finished first), not chasing the player,
## not sulking after failing to reach a shelter
func rest_ready() -> bool:
	return not is_resting and not is_heading_to_rest and not is_eating and not is_pushing \
			and not is_chasing_player and _rest_retry_timer <= 0.0

## At night, walk to the assigned shelter or a random shelter and sleep there until morning.
func start_resting() -> bool:
	if builder == null or is_resting or is_heading_to_rest or is_eating:
		return false
	var shelter_id: String = builder.pick_shelter(data.id)
	if shelter_id == builder.NO_ID:
		_no_bed_tonight = builder.is_night()
		return false
	_no_bed_tonight = builder.is_night() and builder.shelter_claims(shelter_id, data.id) >= builder.structure_capacity(shelter_id)
	_rest_shelter_id = shelter_id
	_rest_elapsed = 0.0
	is_gathering = false # (the job / the policies pick the work up again in the morning)
	is_building = false
	is_going_to_position = false
	is_going_to_zone = false
	is_heading_to_rest = true
	set_new_destination(builder.get_structure_position(shelter_id))
	return true

func _stop_resting(retry_delay: float) -> void:
	is_resting = false # (Carrier.is_resting: energy stops recharging)
	collapsed = false
	is_heading_to_rest = false
	_rest_shelter_id = ""
	_rest_retry_timer = retry_delay
	if not is_dead and not is_in_hut and nav_agent != null:
		nav_agent.avoidance_enabled = true

# Walks to the chosen shelter, then rests there until morning. Energy only recharges while is_resting (see Carrier._tick_vitals).
func _update_resting(delta: float) -> void:
	if builder == null:
		return
	if collapsed:
		# Passed out where they stood (see _collapse): out cold until rested enough, whatever the time of day. At night the
		# sleep need then walks them to bed. A shelter right there makes the sleep as good as a bed.
		sleeping_in_shelter = builder.is_near_shelter(global_position)
		if energy >= collapse_wake:
			_stop_resting(0.0)
		return
	if not is_heading_to_rest and not is_resting:
		_rest_retry_timer = maxf(_rest_retry_timer - delta, 0.0)
		return # whether to go to bed is an innate need (_update_needs -> start_resting)
	if not builder.is_night():
		_stop_resting(0.0) # morning: get up
		return
	if is_gathering or is_building or is_pushing or is_chasing_player:
		_stop_resting(0.0) # something else took over (a job handed out by hand, an angry chase)
		return
	if not builder.buildings.has(_rest_shelter_id):
		# The shelter was pulled down: pick another one, or give up if there is none left
		var other: String = builder.pick_shelter(data.id)
		if other == builder.NO_ID:
			_stop_resting(REST_RETRY_DELAY)
			return
		_rest_shelter_id = other
		_rest_elapsed = 0.0
		is_resting = false
		is_heading_to_rest = true
		set_new_destination(builder.get_structure_position(other))
		return
	if is_resting:
		return # in bed: stay put until morning
	_rest_elapsed += delta
	var shelter_pos: Vector3 = builder.get_structure_position(_rest_shelter_id)
	# Arrived: at the hut's centre, or as close as the navmesh lets them get (a walled-in hut)
	var shelter_dist := Builder.flat_distance(global_position, shelter_pos)
	if shelter_dist <= 4.5 and nav_agent != null:
		nav_agent.avoidance_enabled = false
	if shelter_dist <= HUT_ENTER_REACH \
			or (shelter_dist <= HUT_EDGE_REACH and _navigation_ready() and nav_agent.is_navigation_finished()) \
			or (_navigation_ready() and nav_agent.is_navigation_finished() and _rest_elapsed > 2.0):
		is_heading_to_rest = false
		is_resting = true
		sleeping_in_shelter = true
		set_new_destination(global_position) # stand still
		_arrive_in_shelter()
		if shelter_dist <= HUT_HIDE_REACH:
			_enter_hut(shelter_pos, _rest_shelter_id)
		return
	if _rest_elapsed > REST_GIVE_UP_TIME:
		_stop_resting(REST_RETRY_DELAY) # can't get there (another random shelter is tried after the delay)

## The idle timer has run out and they are not standing still because an assignment was just refused
func wander_ready() -> bool:
	return idle_timer <= 0.0 and _stand_still_timer <= 0.0

## Amble off to a random spot when no policy or need has taken over.
func start_wander() -> void:
	set_new_destination(_wander_target(100.0))
	is_going_to_zone = false
	idle_timer = clamp(randf_range(0.0, data.happiness * 0.2), 5.0, 20.0)
	is_wandering = true
	_wander_elapsed = 0.0

func _update_wandering(delta: float) -> void:
	if not is_wandering:
		return
	_wander_elapsed += delta
	if is_gathering or is_building or is_pushing or is_fetching_water or is_eating or is_foraging or is_burying or is_clearing_stump or is_heading_to_rest or is_resting or is_going_to_position or is_chasing_player:
		is_wandering = false # something else took over
		return
	if (_wander_elapsed > 0.5 and _navigation_ready() and nav_agent.is_navigation_finished()) or _wander_elapsed > WANDER_TIMEOUT:
		is_wandering = false

## Action GO_TO_ZONE: walk to the nearest tile of `zone`. False (so the next action of the rule is tried) when nothing is
## zoned that way, when the policies keep this citizen out of it, or when they are already standing in it.
func start_go_to_zone(zone: int) -> bool:
	if builder == null or not builder.zones.has_any(zone) or builder.zone_at(global_position) == zone:
		return false
	if is_going_to_zone and _go_zone == zone:
		return true
	if _go_zone_retry_timer > 0.0 and _failed_go_zone == zone:
		return false
	if not _navigation_ready():
		return false
	var spot: Vector3 = builder.nearest_zone_point(zone, global_position)
	if not PolicyEngine.is_permitted(self, Action.Activity.ENTER, spot):
		return false
	_manual_foraging = false
	_forage_target_id = ""
	is_wandering = false
	is_going_to_position = false
	is_going_to_zone = true
	_go_zone = zone
	_go_zone_elapsed = 0.0
	set_new_destination(spot)
	return true

func _update_going_to_zone(delta: float) -> void:
	_go_zone_retry_timer = maxf(_go_zone_retry_timer - delta, 0.0)
	if not is_going_to_zone:
		return
	_go_zone_elapsed += delta
	if is_gathering or is_building or is_pushing or is_fetching_water or is_eating or is_heading_to_rest or is_resting \
			or is_going_to_position or is_chasing_player:
		is_going_to_zone = false
		return
	if builder == null or not builder.zones.has_any(_go_zone) or builder.zone_at(global_position) == _go_zone:
		is_going_to_zone = false
		_has_nav_target = false
		nav_agent.target_position = global_position
		return
	if _go_zone_elapsed > GO_TO_TIMEOUT:
		is_going_to_zone = false
		_failed_go_zone = _go_zone
		_go_zone_retry_timer = UNREACHABLE_RETRY_TIME
		_has_nav_target = false
		nav_agent.target_position = global_position

## Action GO_TO_POSITION: drop whatever they were doing and walk to a spot the player clicked. Refused (with the reason in
## PolicyEngine.last_failure) if the policies keep this citizen out of that spot or the navmesh has no way there.
func start_go_to_position(pos: Vector3) -> bool:
	if builder == null:
		return false
	if collapsed:
		PolicyEngine.last_failure = "They are out cold from exhaustion."
		return false
	if not PolicyEngine.is_permitted(self, Action.Activity.ENTER, pos):
		PolicyEngine.last_failure = "That area is off limits."
		return false
	if not can_reach(pos):
		PolicyEngine.last_failure = "That spot is unreachable."
		return false
	_manual_foraging = false
	_forage_target_id = ""
	# Leave the current task (a log in the arms is dropped by _hold_carried once pushing stops; a site keeps its builder slot, like eating)
	is_gathering = false
	gather_target_id = NO_ID
	is_building = false
	is_pushing = false
	push_target = null
	is_hauling = false
	is_going_to_zone = false
	is_wandering = false
	if is_in_hut:
		_leave_hut()
	if is_resting or is_heading_to_rest:
		_stop_resting(0.0)
	_nav_cooldown_until_ms = 0
	_stranded_until_ms = 0
	_reach_fail_streak = 0
	_reach_cache_until_ms = 0
	_reach_goal = Vector3.INF
	_reach_ok = true
	_dest_unreachable = false
	_unreachable_general = 0.0
	_unstick_detour_time = 0.0
	_stuck_fail_count = 0
	_stuck_cooldown = 0.0
	_stuck_sample_time = 0.0
	_stranded_time = 0.0
	_go_target = NavigationServer3D.map_get_closest_point(nav_agent.get_navigation_map(), pos)
	_go_elapsed = 0.0
	is_going_to_position = true
	# can_reach(pos) already verified a live path from this citizen's position; assign directly so a stale
	# _cell_on_main cache in Builder.goal_on_main_island() cannot reject it and leave the citizen stuck.
	if _navigation_ready() and not _off_navmesh:
		_swim_goal = _go_target
		_has_nav_target = true
		nav_agent.target_position = _agent_target(_go_target)
	else:
		set_new_destination(_go_target)
	return true

func _update_going_to_position(delta: float) -> void:
	if not is_going_to_position:
		return
	_go_elapsed += delta
	if is_gathering or is_building or is_pushing or is_fetching_water or is_eating or is_heading_to_rest or is_resting:
		is_going_to_position = false # something else took over
		return
	if not _has_nav_target and _near_navmesh and not _off_navmesh and _navigation_ready() and Time.get_ticks_msec() >= _nav_cooldown_until_ms:
		set_new_destination(_go_target)
	var arrived: bool = Builder.flat_distance(global_position, _go_target) <= GO_TO_REACH \
			or (_go_elapsed > 0.5 and _near_navmesh and not _off_navmesh and not _perched and _has_nav_target and _navigation_ready() and nav_agent.is_navigation_finished()) # (not on the first frames: the path may not exist yet)
	if arrived or _go_elapsed > GO_TO_TIMEOUT:
		is_going_to_position = false
		_has_nav_target = false
		nav_agent.target_position = global_position # stand here; the idle timer decides when wandering resumes
		idle_timer = clamp(randf_range(0.0, data.happiness * 0.2), 5.0, 20.0)

const BOARD_READ_TIME := 2.0
var is_reading_board := false
var _board_read_timer := 0.0
var _board_look_pos := Vector3.ZERO

func start_reading_board(board_pos: Vector3) -> void:
	if is_reading_board or is_puppet or is_dead or is_corpse or collapsed or is_in_hut or is_chasing_player or is_eating or is_resting or is_heading_to_rest:
		return
	is_reading_board = true
	_board_read_timer = BOARD_READ_TIME
	_board_look_pos = board_pos
	is_going_to_position = false
	is_going_to_zone = false
	is_wandering = false

func _update_reading_board(delta: float) -> void:
	if not is_reading_board:
		return
	if is_chasing_player or collapsed or is_eating or is_resting or is_heading_to_rest:
		is_reading_board = false
		return
	var to_board := Vector3(_board_look_pos.x - global_position.x, 0.0, _board_look_pos.z - global_position.z)
	if to_board.length_squared() > 0.01:
		var target_yaw := atan2(-to_board.x, -to_board.z)
		rotation.y = lerp_angle(rotation.y, target_yaw, 1.0 - exp(-10.0 * delta))
	_board_read_timer -= delta
	if _board_read_timer <= 0.0:
		is_reading_board = false
		PolicyEngine.complete_reading_notices(self)
		_update_uninformed_marker()

func _update_policies(delta: float) -> void:
	if manual_task and not (is_gathering or is_building or is_pushing or is_hauling or is_fetching_water or is_eating or is_heading_to_rest or is_resting or is_going_to_position or is_going_to_zone):
		manual_task = false # the task the player gave them is finished
	if is_reading_board:
		return
	_policy_timer -= delta
	if _policy_timer > 0.0:
		return
	_policy_timer = POLICY_INTERVAL
	if is_chasing_player:
		if energy <= collapse_below:
			_collapse()
		return
	if _is_working_for_player() and strike_reason() != "":
		_stop_working() # worn out / miserable / lost faith: they down tools mid-task
	if _update_needs():
		return # the body comes first: no policy gets to overrule hunger, exhaustion or bedtime
	if PolicyEngine.think(self):
		return
	# No tradition or rule had anything for them to do: an idle citizen ambles about (innate, not a policy)
	if not manual_task and not is_busy() and wander_ready():
		start_wander()

# --- Innate needs -------------------------------------------------------------
# Not policies: every citizen does these whatever the player's rules say, and a task handed out by hand does not stop them.
# In order of urgency: pass out when exhausted, eat when hungry, sleep at night.

## hungry, food in stock, not already eating / shoving a log / sulking after giving up
func _wants_to_eat() -> bool:
	# A starving citizen skips the queue: no waiting out the retry delay, nor finishing a shove first
	return builder != null and hunger < builder.hungry_below and builder.has_food() and (eat_ready() or (hunger < starving_below and not is_eating))

# --- Foraging: an innate hunger drive (like resting), not a policy ---------------------------------------------------------
# A hungry citizen looks after itself: it eats what it carries, takes fruit from anyone carrying some within FOOD_SHARE_RADIUS
# (when starving), or goes and eats the nearest loose fruit / picks one from the nearest bush and eats it on the spot. The
# food stockpile is still preferred while it has food, unless the citizen is starving and other food is closer.
const FOOD_SHARE_RADIUS := 3.0 # a starving citizen takes the fruit out of the arms of anyone this close (flat distance)
const FORAGE_RADIUS := 25.0 # how far a hungry citizen looks for loose fruit or a bush
var is_foraging := false
var _forage_prop: ResourceProp = null
var _forage_bush_node: FruitBush = null
var _forage_pick_timer := 0.0
var _forage_repath_timer := 0.0

func _eat_prop_now(prop: ResourceProp) -> void:
	hunger = clampf(hunger + builder.eat_held_prop(prop), 0.0, 100.0)

## Citizens (and the player) hand fruit over by having it taken: the first food prop in the arms, or null
func take_carried_food() -> ResourceProp:
	for held in _carried:
		if is_instance_valid(held) and String((held as ResourceProp).get_meta("resource_type", "")) == "food":
			_carried.erase(held)
			return held as ResourceProp
	return null

func _take_food_from_nearby() -> bool:
	var holders: Array = builder.citizens_near(global_position, FOOD_SHARE_RADIUS) + get_tree().get_nodes_in_group("player")
	for node in holders:
		if not is_instance_valid(node):
			continue
		var holder := node as Carrier
		if holder == null or holder == self or global_position.distance_to(holder.global_position) > FOOD_SHARE_RADIUS:
			continue
		var fruit = holder.take_carried_food()
		if fruit != null:
			_eat_prop_now(fruit)
			return true
	return false

func _nearest_loose_fruit(radius: float) -> ResourceProp:
	var nearest: ResourceProp = null
	var best := radius
	for node in builder.prop_snapshot():
		if not is_instance_valid(node):
			continue
		var prop := node as ResourceProp
		if prop == null or prop.collected or prop.held or prop.in_pile or String(prop.get_meta("resource_type", "")) != "food" or not prop.can_be_grabbed():
			continue
		var d := global_position.distance_to(prop.global_position)
		if d < best:
			best = d
			nearest = prop
	return nearest

## Called every policy tick while hungry. Returns true while the citizen is dealing with its hunger itself (so the policies sit
## out); false hands over to the normal stockpile meal (start_eating).
func _food_drive() -> bool:
	var starving := hunger < starving_below
	for held in _carried:
		if is_instance_valid(held) and String((held as ResourceProp).get_meta("resource_type", "")) == "food":
			_carried.erase(held)
			_eat_prop_now(held as ResourceProp)
			return true
	if starving and _take_food_from_nearby():
		return true
	var fruit := _nearest_loose_fruit(FORAGE_RADIUS)
	var bush: FruitBush = null
	if fruit == null:
		# (a starving citizen ignores restricted zones: nothing is worth dying for)
		bush = builder.nearest_pickable_bush(global_position, FORAGE_RADIUS, null if starving else self)
	if builder.has_food():
		var other_distance := INF
		if fruit != null:
			other_distance = global_position.distance_to(fruit.global_position)
		elif bush != null:
			other_distance = global_position.distance_to(bush.global_position)
		if not starving or builder.flat_distance_to_zone(ZoneMap.Type.FOOD_STOCKPILE, global_position) <= other_distance:
			return false # the stockpile has food (and is the better bet): the normal meal
	if fruit == null and bush == null:
		return false
	_start_foraging(fruit, bush)
	return true

func _start_foraging(fruit: ResourceProp, bush: FruitBush) -> void:
	_drop_tasks_for_food()
	is_going_to_position = false
	is_going_to_zone = false
	is_building = false
	is_heading_to_rest = false
	is_resting = false
	is_foraging = true
	_forage_prop = fruit
	_forage_bush_node = bush
	_forage_pick_timer = 0.0
	_forage_repath_timer = 0.0

func _stop_foraging() -> void:
	if not is_foraging:
		return
	is_foraging = false
	_forage_prop = null
	_forage_bush_node = null
	set_new_destination(global_position)

func _forage_walk_to(pos: Vector3, delta: float) -> void:
	_forage_repath_timer -= delta
	if _forage_repath_timer <= 0.0:
		_forage_repath_timer = PUSH_REPATH_INTERVAL
		set_new_destination(pos)

func _update_foraging(delta: float) -> void:
	if not is_foraging:
		return
	if builder == null or collapsed or hunger >= builder.eat_until:
		_stop_foraging()
		return
	if is_instance_valid(_forage_prop) and not _forage_prop.collected and not _forage_prop.held:
		if global_position.distance_to(_forage_prop.global_position) <= FRUIT_GRAB_REACH:
			var fruit := _forage_prop
			_stop_foraging()
			_eat_prop_now(fruit)
		else:
			_forage_walk_to(_forage_prop.global_position, delta)
	elif is_instance_valid(_forage_bush_node) and not _forage_bush_node.is_depleted():
		if global_position.distance_to(_forage_bush_node.global_position) > BUSH_PICK_REACH:
			_forage_pick_timer = 0.0
			_forage_walk_to(_forage_bush_node.global_position, delta)
		else:
			_forage_pick_timer += delta
			if _forage_pick_timer >= BUSH_PICK_TIME:
				_forage_pick_timer = 0.0
				var picked: ResourceProp = builder.pick_bush_fruit(_forage_bush_node)
				if picked != null:
					_eat_prop_now(picked)
				else:
					_stop_foraging()
	else:
		_stop_foraging() # somebody got there first / the bush is bare

## Whatever they were doing on their own account (foraging, burying, clearing a stump) is dropped: the player gave an order
func cancel_innate_tasks() -> void:
	_nav_cooldown_until_ms = 0 # an order is never swallowed by the path-failure cooldown
	is_reading_board = false
	if is_foraging:
		is_foraging = false
		_forage_prop = null
		_forage_bush_node = null
	if is_burying:
		_stop_burying()
	if is_clearing_stump:
		_stop_clearing_stump()

## Whatever they were doing (shoving a log, a carry run, a walk) is put aside so the meal can start
func _drop_tasks_for_food() -> void:
	is_pushing = false
	push_target = null
	_log_run = false
	_fruit_delivering = false
	_clear_fetching_water()
	is_gathering = false
	is_wandering = false

## Returns true if a need just took over (or the citizen is out cold), so the policies sit this tick out.
func _update_needs() -> bool:
	if builder == null:
		return false
	if collapsed:
		if hunger < builder.hungry_below:
			_eat_what_is_at_hand(FOOD_SHARE_RADIUS) # out cold but food dropped beside them is still eaten (they used to starve asleep)
		if thirst < THIRSTY_BELOW:
			var bucket := _nearest_full_bucket(3.0)
			if bucket != null:
				bucket.set_filled(false)
				thirst = 100.0
			elif is_in_fluid():
				thirst = 100.0
		if energy < collapse_wake:
			return true
		_stop_resting(0.0)
	if energy <= collapse_below:
		_collapse()
		return true
	if is_eating:
		return true
	if is_foraging:
		return true
	# Thirst comes before food: same rule about not dropping a fresh order unless it is getting dangerous
	if thirst < THIRSTY_BELOW and (thirst < starving_below or not (manual_task or is_busy())) and start_drinking():
		return true
	# A hungry citizen forages for itself when idle, or when starving (< starving_below) whatever it was told to do; a task the
	# player just handed it is not abandoned for a snack.
	if hunger < builder.hungry_below and (hunger < starving_below or not (manual_task or is_busy())) and _food_drive():
		return true
	if _wants_to_eat():
		if hunger < starving_below:
			_drop_tasks_for_food()
		if start_eating():
			return true
	if is_resting or is_heading_to_rest:
		return true
	if builder.is_night() and not builder.shelter_ids().is_empty() and rest_ready():
		return start_resting()
	if is_burying:
		return true
	if is_clearing_stump:
		return true
	if not is_resting and not is_heading_to_rest and not manual_task and _start_burying():
		return true
	return false

# --- Clearing a stump: a manual order (click a stump with the citizen selected) ---------------------------------------------
const STUMP_REACH := 2.2
const STUMP_APPROACH_DISTANCE := STUMP_REACH + 0.75
const STUMP_CLEAR_TIME := 6.0 # seconds of work at the stump
var is_clearing_stump := false
var _stump_target: Node3D = null
var _stump_timer := 0.0
var _stump_repath_timer := 0.0
var _stump_approach_position := Vector3.ZERO
var _stump_at_work_spot := false

## Walks to the stump and digs it out; it never grows back (Builder.clear_stump). Returns false if it can't be ordered.
func start_clearing_stump(stump: Node3D) -> bool:
	if builder == null or is_puppet or not is_instance_valid(stump) or stump.is_queued_for_deletion():
		return false
	if is_resting or is_heading_to_rest:
		_stop_resting(0.0)
	_drop_tasks_for_food() # puts down the current job / shove
	is_going_to_position = false
	is_going_to_zone = false
	is_building = false
	is_foraging = false
	is_burying = false
	is_clearing_stump = true
	_stump_target = stump
	_stump_timer = 0.0
	_stump_repath_timer = 0.0
	_stump_at_work_spot = false
	var approach_direction := Vector3(global_position.x - stump.global_position.x, 0.0, global_position.z - stump.global_position.z)
	if approach_direction.length_squared() < 0.01:
		approach_direction = Vector3.RIGHT
	_stump_approach_position = stump.global_position + approach_direction.normalized() * STUMP_APPROACH_DISTANCE
	return true

## Policy path (Action.Kind.CLEAR_STUMPS): dig out the nearest stump this citizen can actually walk to. One that can't be reached is left
## alone for a while (shares _ignored_props with logs), so a policy never keeps sending someone at the same stump.
func start_clearing_nearest_stump() -> bool:
	if builder == null or is_puppet:
		return false
	var now := Time.get_ticks_msec() / 1000.0
	var best: Node3D = null
	var best_dist := INF
	for stump_node in get_tree().get_nodes_in_group("depleted_object"):
		var stump := stump_node as Node3D
		if stump == null or stump.is_queued_for_deletion() or _ignored_props.get(stump.get_instance_id(), 0.0) > now:
			continue
		if not PolicyEngine.is_permitted(self, Action.Activity.CHOP, stump.global_position):
			continue
		var dist := Builder.flat_distance(global_position, stump.global_position)
		if dist < best_dist and can_reach(stump.global_position):
			best_dist = dist
			best = stump
	if best == null:
		return false
	return start_clearing_stump(best)

func _is_at_stump_target() -> bool:
	return is_clearing_stump and is_instance_valid(_stump_target) \
			and global_position.distance_to(_stump_target.global_position) <= STUMP_REACH

func _stop_clearing_stump() -> void:
	if builder != null:
		builder.clear_stump_progress(_stump_target) # (no bar left over an unfinished stump)
	is_clearing_stump = false
	_stump_target = null
	_stump_at_work_spot = false
	set_new_destination(global_position)

func _update_clearing_stump(delta: float) -> void:
	if not is_clearing_stump:
		return
	if not is_instance_valid(_stump_target) or _stump_target.is_queued_for_deletion() or collapsed or is_eating or is_foraging or is_resting or is_heading_to_rest:
		_stop_clearing_stump()
		return
	if not _is_at_stump_target():
		_stump_at_work_spot = false
		_stump_timer = 0.0
		_stump_repath_timer -= delta
		if _stump_repath_timer <= 0.0:
			_stump_repath_timer = PUSH_REPATH_INTERVAL
			set_new_destination(_stump_approach_position)
		return
	if not _stump_at_work_spot:
		_stump_at_work_spot = true
		set_new_destination(global_position)
	_stump_timer += delta
	builder.update_stump_progress(_stump_target, _stump_timer / STUMP_CLEAR_TIME)
	if _stump_timer >= STUMP_CLEAR_TIME:
		var stump := _stump_target
		_stop_clearing_stump()
		builder.clear_stump(stump)
	
	energy -= 1.0 * delta

# --- Death: the body stays where it fell until somebody buries it ---------------------------------------------------------
# A dead citizen is taken out of the settlement's books (housing, jobs, the citizens list: Builder.release_citizen) but not out
# of the world: it falls to the ground and lies flat. The player buries a body by holding BURY_KEY beside it (player.gd); citizens
# do it themselves as an innate duty (like resting), preferring bodies close by -- see _start_burying.
const BURY_SEEK_RADIUS := 15.0 # any citizen buries a body this close
const BURY_IDLE_RADIUS := 40.0 # an idle citizen walks this far to bury one
const CITIZEN_BURY_REACH := 2.0
const CITIZEN_BURY_TIME := 3.0
var is_corpse := false
var is_burying := false
var _bury_target: Node3D = null
var _bury_timer := 0.0
var _bury_repath_timer := 0.0
var _corpse_asleep := false # settled and no longer simulated, until shoved (receive_push) or the once-a-second look
var _corpse_rest_time := 0.0
var _corpse_wake_timer := 0.0
var _corpse_wet_time := 0.0
const CORPSE_SLEEP_SPEED := 0.05 # m/s: slower than this on the ground counts as still
const CORPSE_SLEEP_AFTER := 1.0 # seconds still before it stops simulating
const CORPSE_WATER_DESPAWN := 8.0 # seconds in the water before the body is swept away (it sinks, then is gone)
const DEATH_ANIM_DURATION := 0.9
var _death_anim_t := 0.0

func _on_death() -> void:
	if is_puppet:
		queue_free() # online copies follow the server, which decides what becomes of a body
		return
	if death_cause == "":
		death_cause = "violence" if Time.get_ticks_msec() - _last_blow_msec < 5000 else ("starvation" if hunger < starving_below or thirst < starving_below else "other")
	is_corpse = true
	_drop_carried()
	is_gathering = false
	is_building = false
	is_pushing = false
	push_target = null
	is_eating = false
	is_foraging = false
	is_resting = false
	is_heading_to_rest = false
	is_going_to_position = false
	is_going_to_zone = false
	is_wandering = false
	is_hauling = false
	is_burying = false
	is_reading_board = false
	_log_run = false
	is_chasing_player = false
	remove_from_group("citizen")
	add_to_group("corpse")
	for other in get_tree().get_nodes_in_group("citizen"): # (this body just left the group, so it does not grieve for itself)
		if other.has_method("witness_death") and Builder.flat_distance(other.global_position, global_position) <= DEATH_WITNESS_RADIUS:
			other.witness_death(self)
	nameplate.set_shown(false)
	nav_agent.avoidance_enabled = false
	_death_anim_t = 0.0
	_corpse_asleep = false
	if _status_marker != null:
		_status_marker.visible = false
	if _uninformed_marker != null:
		_uninformed_marker.visible = false
	_publish_death()
	var selector := get_tree().get_first_node_in_group("citizen_selector")
	if selector != null and selector.has_method("on_citizen_gone"):
		selector.on_citizen_gone(self)
	if builder != null and data != null:
		PolicyEngine.clear_citizen_job(self)
		builder.release_citizen(data.id)
		if builder.citizens.is_empty():
			Globals.trigger_game_over("Everyone in your settlement has died")

## A body is a physical thing: it lies on its side (so it rests on the ground instead of hovering), keeps its collision and is
## shoved like anyone else (receive_push), so the player can push it off a ledge or into the water. It slides to a stop on friction
## and stops simulating once still; a shove (or a quick look once a second) wakes it. In the water it sinks and is swept away.
func _tick_corpse(delta: float) -> void:
	if not is_corpse:
		return
	if _death_anim_t < DEATH_ANIM_DURATION:
		_death_anim_t = minf(_death_anim_t + delta, DEATH_ANIM_DURATION)
		var t := _death_anim_t / DEATH_ANIM_DURATION
		var eased := 1.0 - pow(1.0 - t, 2.0)
		rotation.x = lerpf(0.0, -PI / 2.0, eased)
		rotation.z = 0.0
	if _corpse_asleep:
		_corpse_wake_timer -= delta
		if _corpse_wake_timer > 0.0:
			return
		_corpse_asleep = false # the once-a-second look: still held up by the ground?
	_apply_gravity(delta)
	steer_horizontal(Vector3.ZERO, delta) # no input: friction on land, drag in water
	move_and_slide()
	if global_position.y < kill_height:
		queue_free() # fell out of the world
		return
	if is_in_fluid():
		_corpse_wet_time += delta
		if _corpse_wet_time >= CORPSE_WATER_DESPAWN:
			queue_free()
			return
	else:
		_corpse_wet_time = 0.0
	if _death_anim_t >= DEATH_ANIM_DURATION and is_on_floor() and not is_in_fluid() and Vector2(velocity.x, velocity.z).length() < CORPSE_SLEEP_SPEED:
		_corpse_rest_time += delta
		if _corpse_rest_time >= CORPSE_SLEEP_AFTER:
			_corpse_rest_time = 0.0
			_corpse_asleep = true
			_corpse_wake_timer = 1.0
	else:
		_corpse_rest_time = 0.0

func _start_burying() -> bool:
	if builder == null or is_puppet or Globals.online_client:
		return false
	var target: Node3D = null
	var best := BURY_IDLE_RADIUS if not is_busy() else BURY_SEEK_RADIUS
	for node in get_tree().get_nodes_in_group("corpse"):
		var body := node as Node3D
		if body == null or body == self or body.is_queued_for_deletion():
			continue
		var claimed = body.get_meta("burier") if body.has_meta("burier") else null # another citizen already went for it (get_meta with a null default still errors when the key is missing)
		if claimed != null and is_instance_valid(claimed) and claimed != self:
			continue
		var d := Builder.flat_distance(global_position, body.global_position)
		if d < best:
			best = d
			target = body
	if target == null:
		return false
	_drop_tasks_for_food() # whatever they were doing is put aside
	is_going_to_position = false
	is_going_to_zone = false
	is_building = false
	is_burying = true
	_bury_target = target
	_bury_target.set_meta("burier", self)
	_bury_timer = 0.0
	_bury_repath_timer = 0.0
	return true

## A body was just laid to rest nearby: everyone in sight feels some closure (the player's burying calls comfort_from_burial too)
func _bury_relief(pos: Vector3) -> void:
	for other in get_tree().get_nodes_in_group("citizen"):
		if other.has_method("comfort_from_burial") and Builder.flat_distance(other.global_position, pos) <= DEATH_WITNESS_RADIUS:
			other.comfort_from_burial()

func comfort_from_burial() -> void:
	if is_puppet or data == null:
		return
	data.grief = maxf(data.grief - BURIAL_RELIEF, 0.0)
	data.mood_recovery = minf(data.mood_recovery + BURIAL_RECOVERY_BOOST, 1.0)

func _stop_burying() -> void:
	if is_instance_valid(_bury_target) and _bury_target.has_meta("burier") and _bury_target.get_meta("burier") == self:
		_bury_target.set_meta("burier", null)
	is_burying = false
	_bury_target = null
	set_new_destination(global_position)

func _update_burying(delta: float) -> void:
	if not is_burying:
		return
	if not is_instance_valid(_bury_target) or _bury_target.is_queued_for_deletion() or collapsed or is_eating or is_foraging:
		_stop_burying()
		return
	if global_position.distance_to(_bury_target.global_position) > CITIZEN_BURY_REACH:
		_bury_timer = 0.0
		_bury_repath_timer -= delta
		if _bury_repath_timer <= 0.0:
			_bury_repath_timer = PUSH_REPATH_INTERVAL
			set_new_destination(_bury_target.global_position)
		return
	_bury_timer += delta
	if _bury_timer >= CITIZEN_BURY_TIME:
		var body := _bury_target
		_stop_burying()
		_bury_relief(body.global_position)
		body.queue_free()

## Energy ran out: drop everything and pass out where they stand until energy is back above collapse_wake. Sleeping out in
## the open recharges at Carrier.outdoor_sleep_mult of the rate in bed (the player's version lives in player.gd).
func _collapse() -> void:
	is_gathering = false
	is_building = false
	is_pushing = false
	push_target = null
	_clear_fetching_water()
	is_eating = false
	_eat_resume = ""
	is_going_to_position = false
	is_going_to_zone = false
	is_heading_to_rest = false
	is_wandering = false
	collapsed = true
	is_resting = true
	is_chasing_player = false
	_wanted_velocity = Vector3.ZERO
	sleeping_in_shelter = builder.is_near_shelter(global_position)
	set_new_destination(global_position) # stand still

# --- Jobs -------------------------------------------------------------------

# Called by PolicyEngine when the citizen is employed at a workplace.
func set_job(title: String, task: int, workplace_id: String) -> void:
	if data != null and data.job != "" and data.job != title and PolicyEngine.leader_of(data.job) == data.id:
		PolicyEngine.job_leaders.erase(data.job)
	data.job = title
	data.job_task = task
	data.workplace_id = workplace_id
	_manual_foraging = false
	_forage_target_id = ""
	gather_filter = "wood" if task == Structure.JobTask.GATHER else ("food" if task == Structure.JobTask.FORAGE else "")
	is_hauling = task == Structure.JobTask.HAUL
	_haul_timer = 0.0
	_job_timer = 0.0 # get to work straight away

# Called by Builder when the citizen loses their job (workplace demolished, reassigned, ...).
func clear_job() -> void:
	if data != null and data.job != "" and PolicyEngine.leader_of(data.job) == data.id:
		PolicyEngine.job_leaders.erase(data.job)
	data.job = ""
	data.job_task = Structure.JobTask.NONE
	data.workplace_id = ""
	_manual_foraging = false
	_forage_target_id = ""
	gather_filter = ""
	is_hauling = false

# A citizen with nothing on their hands resumes a workplace job or a standing manual forage order.
func _update_job(delta: float) -> void:
	if (data.job == "" and not _manual_foraging) or builder == null:
		return
	if is_gathering or is_building or is_pushing or is_hauling or is_eating or is_heading_to_rest or is_resting or is_going_to_position:
		return # (a hauler finds its own work, see _update_hauling)
	_job_timer -= delta
	if _job_timer > 0.0:
		return
	_job_timer = JOB_CHECK_INTERVAL
	if strike_reason() != "":
		return # on strike
	match data.job_task:
		Structure.JobTask.GATHER:
			_start_gathering()
		Structure.JobTask.FORAGE:
			_start_fruit_run(_forage_target_id)
		Structure.JobTask.BUILD:
			var site_id: String = builder.get_nearest_construction_site(global_position, self)
			if site_id != NO_ID and builder.assign_builder_to_site(data.id, site_id):
				_start_building(site_id)

# --- Reproduction -----------------------------------------------------------

# Counts in-game days (the day clock, so a stopped clock stops this too) during which health AND hunger are both above
# Builder.birth_min_stat. Every Builder.birth_interval_days of that is one try at a child; whether it happens is Builder.try_birth's
# dice roll. The count starts over after each try, and whenever either stat dips to the threshold or below.
func _update_reproduction() -> void:
	if builder == null or Globals.day_night == null:
		return
	var now := Globals.game_days()
	var days_passed := 0.0 if _last_birth_clock < 0.0 else maxf(now - _last_birth_clock, 0.0)
	_last_birth_clock = now
	if data == null or data.age < builder.birth_min_age:
		_thriving_days = 0.0 # too young to have children
		return
	if health <= builder.birth_min_stat or hunger <= builder.birth_min_stat:
		_thriving_days = 0.0
		return
	_thriving_days += days_passed
	if _thriving_days < builder.birth_interval_days:
		return
	_thriving_days = 0.0
	builder.try_birth(self)

# Wander targets used to be raw random points with no regard for whether the navmesh
# actually covers that spot
# A random spot to amble to. Spots the policies keep this citizen out of (a restricted zone) are re-rolled a few times.
func _wander_target(nav_range: float) -> Vector3:
	var target: Vector3 = _pick_wander_point(nav_range)
	for i in 6:
		if PolicyEngine.is_permitted(self, Action.Activity.ENTER, target):
			break
		target = _pick_wander_point(nav_range)
	return target

const WANDER_RANGE := 40.0 # a stroll stays within this many metres: a +-100 m box reached across water (an unreachable target is a failed whole-island path search)

func _pick_wander_point(nav_range: float) -> Vector3:
	nav_range = minf(nav_range, WANDER_RANGE)
	var map_rid = nav_agent.get_navigation_map()
	for _i in 8:
		var raw = global_position + Vector3(randf_range(-nav_range, nav_range), 0, randf_range(-nav_range, nav_range))
		if NavigationServer3D.map_get_iteration_id(map_rid) == 0:
			return raw
		var pt: Vector3 = NavigationServer3D.map_get_closest_point(map_rid, raw)
		# Avoid wandering into the ocean / below water level
		var fluid_y := _water_level_at(pt)
		if is_nan(fluid_y) or pt.y > fluid_y + 0.35:
			return pt
	return global_position

func _water_level_at(pos: Vector3) -> float:
	if _water_probe != null and get_tree() != null:
		for node in get_tree().get_nodes_in_group("water"):
			if node.has_method("get_surface_height"):
				return float(node.get_surface_height(pos))
	if builder != null and "water_level" in builder:
		return float(builder.water_level)
	return NAN

var _shown_name := "\n" # impossible name, so the first update always draws
var _shown_health := -1
var _shown_hunger := -1
var _shown_energy := -1
var _shown_thirst := -1

## Keeps the floating nameplate in step with the citizen. Only touches it when a value actually changed
## (each bar is a small viewport, so redrawing them every frame for every citizen would be wasteful).
func _update_nameplate() -> void:
	# Name and marker change rarely: refresh each citizen only every NAMEPLATE_FRAME_SKIP physics frames (staggered by instance id)
	if (Engine.get_physics_frames() + get_instance_id()) % NAMEPLATE_FRAME_SKIP != 0:
		return
	_update_uninformed_marker()
	if DisplayServer.get_name() == "headless":
		return # headless host: nothing to draw
	if data.citizen_name != _shown_name:
		_shown_name = data.citizen_name
		nameplate.set_player_name(_shown_name if _shown_name != "" else "Unnamed")
	var health_pct := roundi(health / maxf(max_health, 1.0) * 100.0)
	var hunger_pct := roundi(hunger)
	var energy_pct := roundi(energy)
	var thirst_pct := roundi(thirst)
	if health_pct != _shown_health or hunger_pct != _shown_hunger or energy_pct != _shown_energy or thirst_pct != _shown_thirst:
		_shown_thirst = thirst_pct
		_shown_health = health_pct
		_shown_hunger = hunger_pct
		_shown_energy = energy_pct
		nameplate.set_stats(health_pct, hunger_pct, energy_pct, thirst_pct)

func _update_visual_facing(delta: float) -> void:
	var dir := Vector3(velocity.x, 0.0, velocity.z)
	if dir.length_squared() < 0.04:
		dir = Vector3(_carry_forward.x, 0.0, _carry_forward.z)
	_turn_visual_toward(dir, delta)

# Turns the face towards a flat direction; a (near) zero one leaves it where it is
func _turn_visual_toward(dir: Vector3, delta: float) -> void:
	if _visual_cue == null or dir.length_squared() < 0.04:
		return
	var target_yaw := atan2(-dir.x, -dir.z)
	_facing_yaw = lerp_angle(_facing_yaw, target_yaw, clampf(FACING_TURN_SPEED * delta, 0.0, 1.0))
	_visual_cue.rotation.y = _facing_yaw


func _update_uninformed_marker() -> void:
	if _uninformed_marker == null:
		return
	if is_dead or is_corpse or is_in_hut:
		_uninformed_marker.visible = false
		if _status_marker != null:
			_status_marker.visible = false
		return
	var show_uninformed := net_uninformed if is_puppet else (data != null and data.known_policy_version < PolicyEngine.board_version)
	_uninformed_marker.visible = show_uninformed
	_update_status_marker(show_uninformed)


func _update_status_marker(_uninformed_shown: bool) -> void:
	if _status_marker == null:
		return
	var tex: Texture2D = null
	var tint := Color.WHITE
	if health < maxf(max_health, 1.0) * 0.35:
		tex = ICON_HEALTH
		tint = Color(1.0, 0.38, 0.34, 0.95)
	elif builder != null and hunger < builder.hungry_below and not is_eating:
		tex = ICON_HUNGER
		tint = Color(1.0, 0.72, 0.28, 0.95)
	elif energy < exhausted_below and not is_resting:
		tex = ICON_ENERGY
		tint = Color(0.55, 0.78, 1.0, 0.95)
	elif data != null and (data.happiness < 40.0 or data.approval < 40.0):
		tex = ICON_HAPPINESS
		tint = Color(1.0, 0.48, 0.42, 0.95)
	_status_marker.visible = tex != null
	if tex != null:
		_status_marker.texture = tex
		_status_marker.modulate = tint
		_status_marker.position.y = STATUS_ICON_Y
	if _uninformed_marker != null:
		_uninformed_marker.position.y = UNINFORMED_STACK_Y if _status_marker.visible else 2.05

# --- Mood: happiness and approval --------------------------------------------------------------------------------------
# Happiness is how the citizen feels right now. It chases a target built from how they are doing (health, hunger, energy, home,
# job) minus grief from recent shocks, so it drifts instead of jumping. Approval is what they think of whoever runs the
# settlement: it follows happiness slowly (people credit or blame their leaders for how life is going), and drops further when
# they are hungry and the leadership has no food in store. Both are 0-100 and are readable as rule fields (see PolicyEngine).
const MOOD_INTERVAL := 0.5 # seconds between mood updates (staggered per citizen: 100 citizens must not all do it on one frame)
const MOOD_BASE := 45.0 # happiness of a citizen who is merely average: half fed, half rested, no home, no job
const HAPPINESS_EASE := 2.0 # points per second towards a higher target
const HAPPINESS_FALL_EASE := 1.5 # ...and towards a lower one: bad news lands faster than good (unmet needs do not ease: they cap happiness at once, see UNMET_*_CEILING)
const NAMEPLATE_FRAME_SKIP := 8 # nameplate / marker refresh interval, in physics frames
const NEIGHBOUR_RADIUS := 10.0 # flat metres within which other citizens affect this one
const EMPATHY_GAIN := 0.3 # share of the neighbours' happiness (distance from neutral) a fully compassionate citizen feels
const SUFFERING_PENALTY := 4.0 # happiness target drop per starving / badly hurt / collapsed neighbour at full compassion
const MAX_SUFFERING_PENALTY := 16.0
const CONFORMITY := 0.25 # share of the neighbours' approval (distance from neutral) that rubs off, compassion or not
const SUFFERING_BLAME := 2.0 # approval target drop per suffering neighbour at full compassion (people blame the leadership)
const MAX_SUFFERING_BLAME := 10.0
const SUFFERING_HEALTH := 30.0 # a neighbour below this health (or starving, or collapsed) counts as suffering
# Unmet physiological needs do not ease happiness down: it is capped at once (the cap is re-applied every mood update)
const UNMET_HUNGER_CEILING := 30.0 # hungry and no food to be had
const UNMET_STARVING_CEILING := 10.0 # starving and no food to be had
const UNMET_SLEEP_CEILING := 25.0 # exhausted at night with no shelter in the settlement
const NO_SHELTER_BLAME := 10.0 # approval target drop for the same
const APPROVAL_EASE := 0.1 # points per second: opinions lag behind moods by roughly a game day (1 day = 1200 s)
const APPROVAL_FOLLOWS_MOOD := 0.6 # share of happiness's distance from neutral (50) that carries into approval
const NO_FOOD_BLAME := 15.0 # approval target drop while hungry with nothing in the food stockpile
const GRIEF_FADE := 0.05 # points per second (scaled by mood_recovery)
const DEATH_GRIEF := 25.0 # base grief from a death, before cause / closeness / personality scale it
const MAX_GRIEF := 80.0
const DEATH_WITNESS_RADIUS := 15.0 # flat metres within which a citizen who sees someone die or finds a body grieves
const DEATH_RECOVERY_COEFF := 0.15 # witnessing a death drops happiness/approval/grief recovery to 15% (it heals back over time)
const DEATH_INSTANT_SHARE := 0.4 # share of a death's shock that dents happiness at once; the rest is grief dragging the target down
const DEATH_FAR_FACTOR := 0.4 # a death at the edge of DEATH_WITNESS_RADIUS shocks this much of what one right beside them does
## How hard a death lands by cause, and how much of it is blamed on the leadership (approval) -- old age is just sad, starving is your fault
const DEATH_CAUSE_SHOCK := {"old_age": 0.4, "starvation": 1.0, "violence": 1.3, "other": 0.8}
const DEATH_CAUSE_BLAME := {"old_age": 0.0, "starvation": 0.8, "violence": 0.6, "other": 0.25}
const RESILIENCE_MAX_SHOCK := 1.3 # shock multiplier for resilience 0
const RESILIENCE_MIN_SHOCK := 0.6 # ...and for resilience 1
const GRIEF_CUSHION_MAX := 0.5 # a fed, housed, employed citizen feels this much less of their grief
const CORPSE_UNEASE := 3.0 # happiness target drop per unburied body nearby (halved at full resilience)
const MAX_CORPSE_UNEASE := 9.0
const BURIAL_RELIEF := 8.0 # grief lifted from every citizen nearby when a body is laid to rest
const BURIAL_RECOVERY_BOOST := 0.2 # mood_recovery regained by the same
var death_cause := "" # "old_age", "starvation", "violence" or "other"; decided when they die (see _on_death), read by those who see the body
var _last_blow_msec := -100000 # when the player last struck them: a death within a few seconds of it is put down to violence
const RECOVERY_HEAL_RATE := 0.0005 # how fast mood_recovery slowly returns toward 1.0 over time
const SHOCK_NUMBING_DECAY := 0.7 # multiplier applied to shock_numbing on each shock witnessed
const MIN_SHOCK_NUMBING := 0.2 # floor so repeated shocks still have some impact
var _seen_corpses: Dictionary = {} # corpse instance id -> true, so each body triggers the discovery shock once per citizen
var _mood_timer := randf() * MOOD_INTERVAL
var _mood_elapsed := 0.0

func _update_mood(delta: float) -> void:
	_mood_elapsed += delta
	_mood_timer -= delta
	if _mood_timer > 0.0:
		return
	_mood_timer = MOOD_INTERVAL
	var dt := _mood_elapsed
	_mood_elapsed = 0.0
	data.grief = move_toward(data.grief, 0.0, GRIEF_FADE * data.mood_recovery * dt)
	data.mood_recovery = move_toward(data.mood_recovery, 1.0, RECOVERY_HEAL_RATE * dt)
	_scan_neighbours()
	var c := data.compassion
	var happiness_target := MOOD_BASE \
			+ (hunger - 50.0) * 0.4 \
			+ (energy - 50.0) * 0.2 \
			+ (health - 70.0) * 0.3 \
			+ (data.housing_satisfaction - 50.0) * 0.2 \
			+ ((data.job_satisfaction - 50.0) * 0.2 if data.job != "" else -3.0) \
			- data.grief * (1.0 - _grief_cushion())
	if _nb_count > 0: # the people around them: their mood rubs off, and watching them suffer hurts (more so the more compassionate)
		happiness_target += (_nb_happiness - 50.0) * EMPATHY_GAIN * c
		happiness_target -= minf(_nb_suffering * SUFFERING_PENALTY * c, MAX_SUFFERING_PENALTY)
	happiness_target -= minf(_nb_corpses * CORPSE_UNEASE, MAX_CORPSE_UNEASE) * lerpf(1.0, 0.5, data.resilience) # bodies left lying about weigh on everyone until buried
	happiness_target = clampf(happiness_target, 0.0, 100.0)
	var happiness_rate := HAPPINESS_FALL_EASE if happiness_target < data.happiness else HAPPINESS_EASE * data.mood_recovery
	data.happiness = move_toward(data.happiness, happiness_target, happiness_rate * dt)
	# A need they cannot meet crashes their mood on the spot (and the leadership is blamed). Foraging / eating means it is being met.
	var ceiling := 100.0
	var blame := 0.0
	if builder != null:
		if hunger < builder.hungry_below and not builder.has_food() and not is_foraging and not is_eating:
			ceiling = UNMET_STARVING_CEILING if hunger < starving_below else UNMET_HUNGER_CEILING
			blame += NO_FOOD_BLAME
		if energy < exhausted_below and builder.is_night() and builder.shelter_ids().is_empty():
			ceiling = minf(ceiling, UNMET_SLEEP_CEILING)
			blame += NO_SHELTER_BLAME
	data.happiness = minf(data.happiness, ceiling)
	var approval_target := clampf(50.0 + (data.happiness - 50.0) * APPROVAL_FOLLOWS_MOOD - blame, 0.0, 100.0)
	if _nb_count > 0:
		approval_target += (_nb_approval - 50.0) * CONFORMITY
		approval_target -= minf(_nb_suffering * SUFFERING_BLAME * c, MAX_SUFFERING_BLAME)
		approval_target = clampf(approval_target, 0.0, 100.0)
	var approval_rate := APPROVAL_EASE if approval_target < data.approval else APPROVAL_EASE * data.mood_recovery
	data.approval = move_toward(data.approval, approval_target, approval_rate * dt)
	update_happiness_color()

var _nb_count := 0
var _nb_happiness := 50.0
var _nb_approval := 50.0
var _nb_suffering := 0
var _nb_corpses := 0 # unburied bodies within DEATH_WITNESS_RADIUS (seen already or not)

## Being fed, housed and employed softens grief (up to GRIEF_CUSHION_MAX of it)
func _grief_cushion() -> float:
	var fed := clampf((hunger - 50.0) / 50.0, 0.0, 1.0)
	var housed := clampf((data.housing_satisfaction - 50.0) / 50.0, 0.0, 1.0)
	var employed := 1.0 if data.job != "" else 0.0
	return (fed + housed + employed) / 3.0 * GRIEF_CUSHION_MAX

## Averages the mood of the citizens within NEIGHBOUR_RADIUS (those asleep in huts are out of sight) and counts the suffering ones
func _scan_neighbours() -> void:
	_nb_count = 0
	_nb_suffering = 0
	_nb_corpses = 0
	if builder == null:
		return
	var happiness_sum := 0.0
	var approval_sum := 0.0
	var r2 := NEIGHBOUR_RADIUS * NEIGHBOUR_RADIUS
	for other in builder.citizens_near(global_position, NEIGHBOUR_RADIUS): # (grid lookup: only the cells around this citizen, not the whole crowd)
		if other == self or not is_instance_valid(other) or other.is_dead or other.is_in_hut or other.data == null:
			continue
		var off: Vector3 = other.global_position - global_position
		if off.x * off.x + off.z * off.z > r2 or absf(off.y) > 4.0:
			continue
		_nb_count += 1
		happiness_sum += other.data.happiness
		approval_sum += other.data.approval
		if other.hunger < other.starving_below or other.health < SUFFERING_HEALTH or other.collapsed:
			_nb_suffering += 1
	if _nb_count > 0:
		_nb_happiness = happiness_sum / _nb_count
		_nb_approval = approval_sum / _nb_count
	for node in builder.corpse_snapshot():
		if not is_instance_valid(node):
			continue
		var body := node as Node3D
		if body == null or body.is_queued_for_deletion():
			continue
		var corpse_id := body.get_instance_id()
		var off: Vector3 = body.global_position - global_position
		if off.x * off.x + off.z * off.z > DEATH_WITNESS_RADIUS * DEATH_WITNESS_RADIUS or absf(off.y) > 4.0:
			continue
		_nb_corpses += 1
		if not _seen_corpses.has(corpse_id):
			witness_death(body)

## Somebody close by just died or this citizen just found their body: immediate shock + lingering grief
func witness_death(corpse: Node3D = null) -> void:
	if is_puppet or data == null:
		return
	if corpse != null:
		var corpse_id := corpse.get_instance_id()
		if _seen_corpses.has(corpse_id):
			return
		_seen_corpses[corpse_id] = true
	var cause := "other"
	var closeness := 1.0
	if corpse != null:
		var recorded = corpse.get("death_cause")
		if recorded != null and String(recorded) != "":
			cause = String(recorded)
		closeness = lerpf(1.0, DEATH_FAR_FACTOR, clampf(Builder.flat_distance(corpse.global_position, global_position) / DEATH_WITNESS_RADIUS, 0.0, 1.0))
	var sensitivity := lerpf(0.5, 1.0, data.compassion) * lerpf(RESILIENCE_MAX_SHOCK, RESILIENCE_MIN_SHOCK, data.resilience) * data.shock_numbing
	var shock := DEATH_GRIEF * float(DEATH_CAUSE_SHOCK.get(cause, 0.8)) * closeness * sensitivity
	data.grief = minf(data.grief + shock, MAX_GRIEF)
	data.happiness = maxf(data.happiness - shock * DEATH_INSTANT_SHARE, 0.0)
	data.approval = maxf(data.approval - shock * float(DEATH_CAUSE_BLAME.get(cause, 0.25)), 0.0)
	data.mood_recovery = minf(data.mood_recovery, DEATH_RECOVERY_COEFF)
	data.shock_numbing = maxf(data.shock_numbing * SHOCK_NUMBING_DECAY, MIN_SHOCK_NUMBING)
	update_happiness_color()

## Where an angry citizen heads: the nearest connected player's avatar online, or your own player when playing offline
func _chase_target() -> Variant:
	var avatar := _nearest_player()
	if avatar != null:
		return avatar.net_position
	if Globals.is_offline() and Globals.player != null and not bool(Globals.player.get("is_dead")):
		return Globals.player.global_position
	return null

# --- On strike ----------------------------------------------------------------------------------------------------------------
# A citizen is on strike while its energy, happiness or approval is too low to take orders. PolicyEngine._will_obey (orders and
# rules) and the job loop read this, and _update_policies makes a striker down tools mid-task. (Whether a citizen obeys on a
# whim is PolicyEngine._will_obey's.) Hysteresis: once on strike the stat must climb STRIKE_HYSTERESIS above the line before
# they go back, so a citizen hovering at the line does not down tools and pick them up again every few seconds.
const STRIKE_ENERGY := 20.0
const STRIKE_HAPPINESS := 25.0
const STRIKE_APPROVAL := 25.0
const STRIKE_HYSTERESIS := 10.0
var _strike := ""

## "" when they are fit to take orders, otherwise why not (shown to the player when an order is refused)
func strike_reason() -> String:
	if data == null or is_puppet:
		return ""
	var margin := STRIKE_HYSTERESIS if _strike != "" else 0.0
	if energy < STRIKE_ENERGY + margin:
		_strike = "Too exhausted to obey."
	elif data.happiness < STRIKE_HAPPINESS + margin:
		_strike = "Too unhappy to obey."
	elif data.approval < STRIKE_APPROVAL + margin:
		_strike = "Doesn't trust your leadership."
	else:
		_strike = ""
	return _strike

## Working for the player / the rules (a job, a build, a shove, a haul, a walk somebody ordered); not their own needs
func _is_working_for_player() -> bool:
	return is_gathering or is_building or is_pushing or is_hauling or is_fetching_water or is_going_to_position or is_going_to_zone

## Downs tools: the work flags are cleared (what they carry stays in their arms) and they stand about until something else takes them
func _stop_working() -> void:
	is_gathering = false
	is_building = false
	is_pushing = false
	push_target = null
	is_hauling = false
	_clear_fetching_water()
	is_going_to_position = false
	is_going_to_zone = false
	_log_run = false
	_fruit_delivering = false
	manual_task = false
	_has_nav_target = false

## An angry citizen drops everything (work, a walk, even a meal): nothing else steers them while they go for the player. Without this,
## a citizen who turned hostile from low happiness (not from being hit, see hit_by_player) kept re-pathing to its tree and never came.
func _drop_tasks_for_fight() -> void:
	if not (_is_working_for_player() or is_wandering or is_foraging or is_burying or is_clearing_stump or is_eating):
		return
	_stop_working()
	is_wandering = false
	if is_eating:
		_stop_eating(0.0)
	cancel_innate_tasks()
	chase_repath_timer = 0.0

## Revolt is the last resort. A citizen only turns on the player when happiness is at their own breaking point (temper: 0 = only at
## flat 0, 1 = from REVOLT_HAPPINESS_MAX) AND they have lost faith in the leadership (approval); a grieving citizen who still trusts
## the leader is just sad. They stay hostile until happiness climbs back above 30 (see _physics_process).
const REVOLT_HAPPINESS_MAX := 10.0
const REVOLT_APPROVAL := 30.0

func revolt_happiness() -> float:
	return data.temper * REVOLT_HAPPINESS_MAX

const FLEE_FIRE_PUSH := 6.0 # sideways speed of the hop away from a flame (m/s)
const FLEE_FIRE_JUMP := 6.0 # upward speed of that hop

## Scorched by a flame (FireDamage): hops away from it. Only from the ground, so a citizen already in mid-hop is left to land
## (receive_push also rate-limits shoves). Called every time the flame hurts them, so one that lands inside it hops again.
func flee_fire(from: Vector3) -> void:
	if is_puppet or is_dead or is_corpse or collapsed or not is_on_floor():
		return
	var away := global_position - from
	away.y = 0.0
	if away.length() < 0.01:
		away = Vector3.RIGHT.rotated(Vector3.UP, randf() * TAU) # standing right on it: any direction will do
	away = away.normalized()
	receive_push(Vector3(away.x * FLEE_FIRE_PUSH, FLEE_FIRE_JUMP, away.z * FLEE_FIRE_PUSH))

const ASSAULT_HAPPINESS_DROP := 60.0 # happiness lost the instant the player strikes them
const ASSAULT_GRIEF := 20.0 # ...and a lingering shock on top, so the mood does not just bounce back
const ASSAULT_APPROVAL_HIT := 8.0 # immediate approval hit (it then recovers slowly, see _update_mood)
const PROVOKED_TIME := 60.0 # seconds a struck citizen fights back regardless of mood (afterwards the usual happiness rule decides)
var _provoked_timer := 0.0

## The player struck this citizen (Player._try_attack): it hurts, shoves them, crashes their mood and sours them on whoever runs the
## settlement, and they turn on the player at once instead of waiting for their happiness to run out.
func hit_by_player(damage: float, from: Vector3, knockback: float) -> void:
	if is_puppet or is_dead or data == null:
		return
	var away := global_position - from
	away.y = 0.0
	if away.length() > 0.01:
		receive_push(away.normalized() * knockback)
	data.happiness = maxf(data.happiness - ASSAULT_HAPPINESS_DROP * data.shock_numbing, 0.0)
	data.grief = minf(data.grief + ASSAULT_GRIEF * data.shock_numbing, MAX_GRIEF)
	data.approval = maxf(data.approval - ASSAULT_APPROVAL_HIT * data.shock_numbing, 0.0)
	data.shock_numbing = maxf(data.shock_numbing * SHOCK_NUMBING_DECAY, MIN_SHOCK_NUMBING)
	update_happiness_color()
	_provoked_timer = PROVOKED_TIME
	_last_blow_msec = Time.get_ticks_msec()
	if not collapsed:
		_drop_tasks_for_food()
		is_building = false
		is_hauling = false
		is_eating = false
		_eat_resume = ""
		is_going_to_position = false
		is_going_to_zone = false
		_stop_foraging()
		_stop_burying()
		_stop_clearing_stump()
		if is_resting or is_heading_to_rest:
			_stop_resting(0.0)
		is_chasing_player = true
		chase_repath_timer = 0.0 # head for the player on the very next frame
		var chase: Variant = _chase_target()
		if chase != null:
			set_new_destination(chase)
	health -= damage # may kill them (see Carrier's health setter)

var _last_color_t := -1.0

func update_happiness_color():
	# Green when happy, red when unhappy. Only touch the material when the
	# (rounded) value actually changed -- this is called every frame per citizen.
	var t := snappedf(data.happiness / 100.0, 0.01)
	if t == _last_color_t:
		return
	_last_color_t = t
	happiness_material.albedo_color = Color(1.0 - t, t, 0.0)

# --- Multiplayer -------------------------------------------------------------

# Server: the nearest connected player (the avatar the server keeps for each client) to chase / hit.
# The server's own Player just stands at the spawn point, it is nobody.
func _nearest_player() -> NetPlayer:
	if Globals.network == null:
		return null
	var best: NetPlayer = null
	var best_dist := INF
	for child in Globals.network.net_players.get_children():
		var avatar := child as NetPlayer
		if avatar == null or avatar.net_position == Vector3.ZERO:
			continue # not reported its position yet
		var d := global_position.distance_squared_to(avatar.net_position)
		if d < best_dist:
			best_dist = d
			best = avatar
	return best

# Server: copy what clients need to see into the replicated net_* values
func _publish_net_state(delta: float) -> void:
	# Alone on the server: nobody to show it to, so the synchronizer sees no change and sends nothing (saves GD-Sync data)
	if Globals.world_sync != null and not (Globals.world_sync as WorldSync).others_present:
		_net_publish_timer = 0.0 # publish at once when somebody joins
		return
	_net_publish_timer -= delta
	if _net_publish_timer > 0.0:
		return
	_net_publish_timer = NET_PUBLISH_INTERVAL
	net_position = Vector3.ZERO if is_in_hut else global_position # (ZERO = hidden: the puppets hide this citizen, see _puppet_process)
	net_name = data.citizen_name
	net_id = data.id
	net_age = data.age
	net_job = data.job
	net_happiness = snappedf(data.happiness, 0.1)
	net_approval = snappedf(data.approval, 0.1)
	net_hunger = snappedf(hunger, 0.1)
	net_thirst = snappedf(thirst, 0.1)
	net_energy = snappedf(energy, 0.1)
	net_health = snappedf(health, 0.1)
	net_hostile = is_chasing_player
	net_uninformed = data.known_policy_version < PolicyEngine.board_version

# Server: tell clients this one is dead (a body no longer runs _publish_net_state), so a new host never revives it.
# Sent reliably because it is only sent once; late joiners get it from the synchronizer's join sync.
func _publish_death() -> void:
	net_health = 0.0
	net_position = Vector3.ZERO if is_in_hut else global_position
	var sync := get_node_or_null("Sync")
	if sync != null and GDSync.is_active():
		sync.synchronize(false, true)

# Client: follow the host's copy of this citizen
func _puppet_process(delta: float) -> void:
	if net_position == Vector3.ZERO:
		_set_hidden_inside(true) # nothing received yet, or the host has this citizen asleep in a hut
		return
	if is_in_hut or not visible:
		_set_hidden_inside(false)
		global_position = net_position
	var previous_position := global_position
	global_position = global_position.lerp(net_position, 1.0 - exp(-PUPPET_SMOOTHING * delta))
	if net_health <= 0.0:
		if not is_corpse:
			_adopt_corpse()
			_death_anim_t = 0.0
		if _death_anim_t < DEATH_ANIM_DURATION:
			_death_anim_t = minf(_death_anim_t + delta, DEATH_ANIM_DURATION)
			var t := _death_anim_t / DEATH_ANIM_DURATION
			var eased := 1.0 - pow(1.0 - t, 2.0)
			rotation.x = lerpf(0.0, -PI / 2.0, eased)
			rotation.z = 0.0
		_push_rpc_cooldown -= delta
		return
	data.citizen_name = net_name
	data.id = net_id
	data.age = net_age
	data.job = net_job
	data.happiness = net_happiness
	data.approval = net_approval
	hunger = net_hunger
	thirst = net_thirst
	energy = net_energy
	health = maxf(net_health, 0.01) # not 0: that would run the death logic here, the host decides who dies
	is_chasing_player = net_hostile
	if delta > 0.0: # the host doesn't send a facing: a puppet looks the way it is moving
		var moved := (global_position - previous_position) / delta
		_turn_visual_toward(Vector3(moved.x, 0.0, moved.z), delta)
	update_happiness_color()
	_update_nameplate()
	_push_rpc_cooldown -= delta

# A shove (see Carrier._push_colliding_bodies). On a client the real citizen is on the host, so pass it on.
func receive_push(dv: Vector3) -> void:
	if is_puppet:
		if _push_rpc_cooldown <= 0.0:
			_push_rpc_cooldown = PUSH_RPC_INTERVAL
			GDSync.call_func_on(GDSync.get_host(), request_push, dv)
		return
	if is_corpse:
		_corpse_asleep = false # a shove wakes a body that had settled
		_corpse_rest_time = 0.0
	super.receive_push(dv)

func request_push(dv: Vector3) -> void:
	if not GDSync.is_host() or Globals.network == null or not dv.is_finite() or dv.length() > MAX_IMPACT_SPEED + 0.5:
		return
	var sender: int = GDSync.get_sender_id()
	if Globals.world_sync != null and not (Globals.world_sync as WorldSync)._allow_rpc(sender, "tick", 40.0, 30.0):
		return
	var avatar: NetPlayer = Globals.network.find_avatar(sender)
	if avatar == null or avatar.net_position.distance_to(global_position) > 4.0:
		return # not actually next to this citizen
	receive_push(dv)
