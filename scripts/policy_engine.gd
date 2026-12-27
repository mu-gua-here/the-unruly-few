extends Node

## PolicyEngine -- where players design their own policies to "automate" repetitive actions on citizens
##
##   "given a Condition and an Action, find all Subjects (citizens, buildings,
##    resource nodes) matching the Condition, and perform the Action on them."
##
## A manual player action is this engine invoked once, with the Subject
## already chosen by the click. A policy (Milestone B) is this engine invoked
## on a timer, searching all Subjects for matches. Both paths call evaluate()/
## execute() -- nothing about "what an action does" should ever be written
## twice (once for the click handler, once for the policy runner).
##
## Registered as an autoload singleton so both the manual UI and the future
## PolicyManager can reach it without a node reference.

# --- Field lookup table -----------------------------------------------
#
# Maps a string field name (as typed/selected by the player) to a Callable
# that extracts that field's value from a subject. Kept as a small table
# rather than an enum so new fields (new citizen stats, new building stats)
# can be added in one place without touching Condition itself.
#
# Each getter must be defensive: return null for a subject it doesn't apply
# to (e.g. asking a BuildingInstance for "age"), and evaluate() treats a null
# getter result as "condition fails safely" rather than crashing.

const _CITIZEN_FIELDS := {
	"age": "_get_citizen_age",
	"hunger": "_get_citizen_hunger",       # how well fed (100 = full), see Carrier
	"energy": "_get_citizen_energy",       # how rested (100 = fresh), see Carrier
	"happiness": "_get_citizen_happiness",
	"health": "_get_citizen_health",
	"job": "_get_citizen_job",
	"job_satisfaction": "_get_citizen_job_satisfaction",
	"housing_satisfaction": "_get_citizen_housing_satisfaction",
	"approval": "_get_citizen_approval",
	# Situation fields the default traditions read (see citizen.gd). Booleans/strings the engine derives for the
	# citizen so a rule can say "WHEN [Hungry] is [true]" without knowing any thresholds.
	"hungry": "_get_citizen_hungry",            # hunger below Builder.hungry_below
	"food_available": "_get_citizen_food_available", # the stockpile has food
	"eat_ready": "_get_citizen_eat_ready",       # not already eating, not mid-shove, not sulking after giving up
	"is_night": "_get_citizen_is_night",         # between Builder.night_starts and Builder.night_ends
	"shelter_available": "_get_citizen_shelter_available", # the settlement has at least one shelter (a house)
	"rest_ready": "_get_citizen_rest_ready",     # not already resting, not mid-shove, not sulking after failing to reach a shelter
	"busy": "_get_citizen_busy",                 # chopping, building, pushing a log, eating or resting
	"wander_ready": "_get_citizen_wander_ready", # the idle timer ran out
	"sky": "_get_citizen_sky", # where the sun and moon are: "dawn", "day", "dusk" or "night" (citizens read the sky, not a clock)
	"task": "_get_citizen_task",                 # "idle", "gathering", "building", "pushing", "hauling", "eating", "resting"
	"zone": "_get_citizen_zone",                 # the zone the citizen stands in: a ZoneMap item name ("restricted", "gathering"...) or "none"
	# Settlement stockpile counts (global, so any citizen rule can say "WHEN [Fruit] is below [5] THEN [Gather] [Fruit]")
	"stockpile_food": "_get_stockpile_food",
	"stockpile_wood": "_get_stockpile_wood",
	"stockpile_hay": "_get_stockpile_hay",
}

const _BUILDING_FIELDS := {
	"type": "_get_building_type",
	"capacity": "_get_building_capacity",
	"worker_count": "_get_building_worker_count",
	"resident_count": "_get_building_resident_count",
	"residential_floors": "_get_building_residential_floors",
}


# --- evaluate / find_matches -------------------------------------------

## Recursively resolves a Condition tree against a single subject.
## Returns false (never crashes) if the field/subject combination is unknown.
func evaluate(condition: Condition, subject) -> bool:
	if condition == null:
		return true # no condition == match everything, used by always_true()

	match condition.kind:
		Condition.Kind.AND:
			for child in condition.children:
				if not evaluate(child, subject):
					return false
			return true

		Condition.Kind.OR:
			if condition.children.is_empty():
				return false
			for child in condition.children:
				if evaluate(child, subject):
					return true
			return false

		Condition.Kind.NOT:
			if condition.children.is_empty():
				return false
			return not evaluate(condition.children[0], subject)

		Condition.Kind.LEAF:
			return _evaluate_leaf(condition, subject)

	return false

func _evaluate_leaf(condition: Condition, subject) -> bool:
	var actual = _get_field(subject, condition.field)
	if actual == null:
		return false # unknown field for this subject type -- fail safely

	return _compare(actual, condition.op, condition.value)

func _compare(actual, op: String, expected) -> bool:
	match op:
		"==":
			return actual == expected
		"!=":
			return actual != expected
		"<":
			return actual < expected
		">":
			return actual > expected
		"<=":
			return actual <= expected
		">=":
			return actual >= expected
	push_warning("PolicyEngine: unknown operator '%s'" % op)
	return false

## Filters a pool of subjects (citizens, BuildingInstances, etc.) down to the
## ones matching condition. `pool` can be any Array -- callers decide what
## population to search (e.g. builder.citizens, builder.buildings.values()).
func find_matches(condition: Condition, pool: Array) -> Array:
	var matches: Array = []
	for subject in pool:
		if evaluate(condition, subject):
			matches.append(subject)
	return matches


# --- field getters -------------------------------------------------------
#
# Subjects in this game are either citizen nodes (CharacterBody3D with a
# `.data: CitizenData`) or BuildingInstance resources. Dispatch on subject
# shape rather than a Subject base class, since citizen.gd and
# BuildingInstance are unrelated types we don't want to touch the
# inheritance of.

func _get_field(subject, field: String):
	if subject == null:
		return null

	if _is_citizen(subject):
		if _CITIZEN_FIELDS.has(field):
			return call(_CITIZEN_FIELDS[field], subject)
		return null

	if subject is BuildingInstance:
		if _BUILDING_FIELDS.has(field):
			return call(_BUILDING_FIELDS[field], subject)
		return null

	return null

func _is_citizen(subject) -> bool:
	return subject is Node and subject.is_in_group("citizen")

func _get_citizen_age(citizen): return citizen.data.age
# The stats live on the citizen's body (Carrier), not on its CitizenData
func _get_citizen_hunger(citizen): return citizen.hunger
func _get_citizen_energy(citizen): return citizen.energy
func _get_citizen_happiness(citizen): return citizen.data.happiness
func _get_citizen_health(citizen): return citizen.health
func _get_citizen_job(citizen): return citizen.data.job
func _get_citizen_job_satisfaction(citizen): return citizen.data.job_satisfaction
func _get_citizen_housing_satisfaction(citizen): return citizen.data.housing_satisfaction
func _get_citizen_approval(citizen): return citizen.data.approval
func _get_citizen_hungry(citizen):
	var b = _builder()
	return b != null and citizen.hunger < b.hungry_below
func _get_citizen_food_available(_citizen):
	var b = _builder()
	return b != null and b.has_food()
func _get_citizen_eat_ready(citizen): return citizen.eat_ready()
func _get_citizen_is_night(_citizen):
	var b = _builder()
	return b != null and b.is_night()
func _get_citizen_sky(_citizen):
	return Globals.day_night.sky_phase() if Globals.day_night != null else "day"
func _get_citizen_shelter_available(_citizen):
	var b = _builder()
	return b != null and not b.shelter_ids().is_empty()
func _get_citizen_rest_ready(citizen): return citizen.rest_ready()
func _get_citizen_busy(citizen): return citizen.is_busy()
func _get_citizen_wander_ready(citizen): return citizen.wander_ready()
func _get_citizen_task(citizen): return citizen.task_name()
func _get_citizen_zone(citizen):
	var b = _builder()
	if b == null:
		return null
	var item := ZoneMap.item_name(b.zone_at(citizen.global_position))
	return item if item != "" else "none"
func _get_stockpile_food(_citizen):
	var b = _builder()
	return int(b.map.stockpile.get("food", 0)) if b != null else 0
func _get_stockpile_wood(_citizen):
	var b = _builder()
	return int(b.map.stockpile.get("wood", 0)) if b != null else 0
func _get_stockpile_hay(_citizen):
	var b = _builder()
	return int(b.map.stockpile.get("hay", 0)) if b != null else 0

# BuildingInstance doesn't carry a back-reference to its Structure, so these
# getters need the owning Builder to resolve structure_index -> Structure.
# We resolve it through Globals.builder (registered by Builder._ready) rather
# than threading a builder reference through every BuildingInstance.
func _builder():
	return Globals.builder

func _get_building_type(instance: BuildingInstance):
	var b = _builder()
	if b == null or instance.structure_index < 0 or instance.structure_index >= b.structures.size():
		return null
	return b.structures[instance.structure_index].type

func _get_building_capacity(instance: BuildingInstance):
	var b = _builder()
	if b == null or instance.structure_index < 0 or instance.structure_index >= b.structures.size():
		return null
	return b.structures[instance.structure_index].capacity

func _get_building_worker_count(instance: BuildingInstance):
	return instance.workers.size()

func _get_building_resident_count(instance: BuildingInstance):
	return instance.residents.size()

func _get_building_residential_floors(instance: BuildingInstance):
	var b = _builder()
	if b == null or instance.structure_index < 0 or instance.structure_index >= b.structures.size():
		return null
	return b.structures[instance.structure_index].residential_floors


# --- execute --------------------------------------------------------------

## Why the most recent execute() was refused ("" if it wasn't, or no reason was given). The UI shows this to the
## player in red, like the build cursor's "can't build here" messages. Online the server sends it back with its answer.
var last_failure := ""
const UNREACHABLE_PAUSE := 4.0 # seconds a citizen stands still after being sent somewhere they can't walk to

## Dispatches an Action against a subject. This routes through the EXISTING
## builder methods (has_housing_for, request_job, etc.) per the plan -- this
## milestone does not rewrite those, it's the single place both manual clicks
## and (later) policies funnel through.
##
## `resolved_target` is optional: when the UI already knows the target
## (e.g. the player clicked a specific building), pass it here and execute()
## uses it directly instead of searching via action.target_query. Policies
## (Milestone B) leave this null and let execute() search.
func execute(action: Action, subject, resolved_target = null) -> bool:
	last_failure = ""
	if action != null and _is_citizen(subject) and not _will_obey(subject, action, true):
		return false
	# A hand-given order overrides what the citizen was doing on its own account (foraging, burying, clearing a stump)
	if resolved_target != null and _is_citizen(subject) and subject.has_method("cancel_innate_tasks") and action != null \
			and (Action.is_gather_action(action.kind) or action.kind in [Action.Kind.ASSIGN_BUILD_TASK, Action.Kind.ASSIGN_HAUL, Action.Kind.GO_TO_POSITION, Action.Kind.CLEAR_BUSHES, Action.Kind.DEMOLISH_HOMES, Action.Kind.FETCH_WATER]):
		subject.cancel_innate_tasks()
	var ok := _dispatch(action, subject, resolved_target)
	# A task the player handed a citizen by hand: ordinary policies leave that citizen alone until it is done.
	# Innate needs are handled by Citizen before the policy engine runs. See Policy.survival and think().
	var persistent_forage: bool = ok and action != null and Action.is_gather_action(action.kind) \
			and _is_citizen(subject) and subject.has_method("is_manual_foraging") and subject.is_manual_foraging()
	if persistent_forage:
		subject.manual_task = false
	elif ok and resolved_target != null and _is_citizen(subject) and action != null \
			and (Action.is_gather_action(action.kind) or action.kind in [Action.Kind.ASSIGN_BUILD_TASK, Action.Kind.ASSIGN_HAUL, Action.Kind.GO_TO_POSITION, Action.Kind.CLEAR_BUSHES, Action.Kind.DEMOLISH_HOMES, Action.Kind.FETCH_WATER]):
		subject.manual_task = true
	return ok

func _dispatch(action: Action, subject, resolved_target = null) -> bool:
	if action == null or subject == null:
		return false

	var b = _builder()
	if b == null:
		push_warning("PolicyEngine.execute: no Builder found in scene tree")
		return false

	match action.kind:
		Action.Kind.ASSIGN_JOB:
			return _execute_assign_job(b, subject, resolved_target)

		Action.Kind.ASSIGN_HOUSING:
			return _execute_assign_housing(b, subject, resolved_target)

		Action.Kind.ASSIGN_GATHER, Action.Kind.ASSIGN_GATHER_LOGS, Action.Kind.ASSIGN_GATHER_FRUIT, Action.Kind.ASSIGN_GATHER_HAY:
			return _execute_assign_gather(b, subject, resolved_target, Action.gather_resource_type(action.kind))

		Action.Kind.ASSIGN_BUILD_TASK:
			return _execute_assign_build_task(b, subject, resolved_target, action.target, action.count)

		Action.Kind.ASSIGN_HAUL:
			return _execute_assign_haul(b, subject, resolved_target)

		Action.Kind.EAT, Action.Kind.WANDER, Action.Kind.REST:
			return false # Legacy action IDs remain loadable, but needs and idle wandering are innate behavior.

		Action.Kind.GO_TO_ZONE:
			return _is_citizen(subject) and subject.has_method("start_go_to_zone") and subject.start_go_to_zone(action.zone)

		Action.Kind.GO_TO_POSITION:
			return _execute_go_to_position(subject, resolved_target)

		Action.Kind.CLEAR_STUMPS:
			return _is_citizen(subject) and subject.has_method("start_clearing_nearest_stump") and subject.start_clearing_nearest_stump()

		# Strike-based destruction. A clicked target (resolved_target = its id) is a one-off order; with none it is the standing
		# "nearest one" task. No unlock needed: these are always available.
		Action.Kind.CLEAR_BUSHES:
			if not _is_citizen(subject) or not subject.has_method("start_clearing_nearest_bush"):
				return false
			if resolved_target is String and resolved_target != b.NO_ID:
				return subject.start_destroying(resolved_target, subject.DESTROY_BUSH, false)
			return subject.start_clearing_nearest_bush()

		Action.Kind.DEMOLISH_HOMES:
			if not _is_citizen(subject) or not subject.has_method("start_demolishing_nearest_home"):
				return false
			if resolved_target is String and resolved_target != b.NO_ID:
				return subject.start_destroying(resolved_target, subject.DESTROY_HOME, false)
			return subject.start_demolishing_nearest_home()

		Action.Kind.FETCH_WATER:
			return _is_citizen(subject) and subject.has_method("start_fetching_water") and subject.start_fetching_water(resolved_target if resolved_target is String else "")

		Action.Kind.ALLOW, Action.Kind.FORBID:
			return false # permissions are read by is_permitted(); they are never "run"

	push_warning("PolicyEngine.execute: unhandled Action.Kind %s" % action.kind)
	return false

## resolved_target, when given, is a specific BuildingInstance the caller
## already picked (the manual click path -- A.3). With no resolved_target,
## searches for the nearest workplace (by placed position) with a free
## slot -- this is what a Milestone B policy with no specific target_query
## will use. NOTE: builder.gd has no request_job()/has_housing_for() any
## more (post-GridMap rewrite) -- this searches b.buildings directly.
func _execute_assign_job(b, citizen, resolved_target = null) -> bool:
	if not _is_citizen(citizen):
		return false

	var target: BuildingInstance = resolved_target if resolved_target is BuildingInstance else _find_nearest_building_with_free_slot(b, citizen.global_position, Structure.Type.WORKPLACE)
	if target == null:
		return false

	var structure: Structure = b.structures[target.structure_index]
	if structure.type != Structure.Type.WORKPLACE:
		return false
	if target.workers.size() >= structure.capacity:
		return false # no free slot at this specific building
	if citizen.data.id in target.workers:
		return true # already assigned here
	# One job at a time: leave any previous workplace first
	b.release_job(citizen.data.id)
	target.workers.append(citizen.data.id)
	citizen.set_job(structure.get_job_title(), structure.job_task, target.id)
	return true

## See _execute_assign_job for the resolved_target / search-fallback split.
func _execute_assign_housing(b, citizen, resolved_target = null) -> bool:
	if not _is_citizen(citizen):
		return false

	var target: BuildingInstance = resolved_target if resolved_target is BuildingInstance else _find_nearest_building_with_free_slot(b, citizen.global_position, Structure.Type.HOUSE)
	if target == null:
		return false

	var structure: Structure = b.structures[target.structure_index]
	var max_res: int = structure.capacity if structure.capacity > 0 else structure.residential_floors
	if max_res <= 0:
		return false
	if target.residents.size() >= max_res:
		return false # no free slot at this specific building
	if citizen.data.id in target.residents:
		return true # already housed here
	# One home at a time: leave any previous house first
	b.release_housing(citizen.data.id)
	target.residents.append(citizen.data.id)
	return true

## Nearest BuildingInstance of `type` (by placed world position, see
## b.get_structure_position()) that still has a free worker/resident slot,
## or null. Shared by the no-resolved_target ( policy ) path of both
## _execute_assign_job and _execute_assign_housing.
func _find_nearest_building_with_free_slot(b, pos: Vector3, type: int) -> BuildingInstance:
	var nearest: BuildingInstance = null
	var nearest_dist := INF
	for id in b.buildings.keys():
		var instance: BuildingInstance = b.buildings[id]
		var structure: Structure = b.structures[instance.structure_index]
		if structure.type != type:
			continue
		var has_room: bool
		if type == Structure.Type.WORKPLACE:
			has_room = instance.workers.size() < structure.capacity
		else:
			var max_res: int = structure.capacity if structure.capacity > 0 else structure.residential_floors
			has_room = instance.residents.size() < max_res
		if not has_room:
			continue
		var dist = pos.distance_squared_to(b.get_structure_position(id))
		if dist < nearest_dist:
			nearest_dist = dist
			nearest = instance
	return nearest

## resolved_target, when given, is the specific placed-structure String id
## (see Builder.placed_structures) the player clicked (manual path -- A.3).
## Pass it directly to the citizen so they walk to that exact tree, not
## whatever happens to be nearest. Policy path (no resolved_target) falls
## back to the citizen finding the nearest gatherable themselves.
func _execute_assign_gather(b, citizen, resolved_target = null, resource_type: String = "") -> bool:
	if not _is_citizen(citizen):
		return false
	if resource_type != "":
		citizen.gather_filter = resource_type
	if resolved_target is String and resolved_target != b.NO_ID:
		if citizen.has_method("can_reach") and not citizen.can_reach(b.get_structure_position(resolved_target)):
			last_failure = "That target is unreachable."
			if citizen.has_method("stand_still"):
				citizen.stand_still(UNREACHABLE_PAUSE)
			return false
		if citizen.has_method("_start_gathering_at"):
			citizen._start_gathering_at(resolved_target)
			return true
		return false
	if citizen.has_method("_start_gathering"):
		citizen._start_gathering()
		return true
	return false

## Manual order: walk to the world position the player clicked (resolved_target is that Vector3). Refused, with a reason
## the HUD shows, if the spot is off limits or the citizen can't walk there.
func _execute_go_to_position(citizen, resolved_target) -> bool:
	if not _is_citizen(citizen) or not resolved_target is Vector3 or not citizen.has_method("start_go_to_position"):
		return false
	return citizen.start_go_to_position(resolved_target)

## Standing task: push loose logs to the stockpile. resolved_target, when given, is the name of the log the
## player clicked (it is hauled first); without one the citizen starts with the nearest loose log.
## Always succeeds -- a hauler with no logs to move just waits for the choppers to make some.
func _execute_assign_haul(_b, citizen, resolved_target = null) -> bool:
	if not _is_citizen(citizen) or not citizen.has_method("_start_hauling"):
		return false
	citizen._start_hauling(resolved_target if resolved_target is String else "")
	return true

# --- Policies ---------------------------------------------------------------
#
# The active rule book, highest priority first. For now it only holds the Default Traditions below; the policy
# editor will add / edit / disable entries here, and the whole list is plain Resources so it can be saved and sent
# to clients. Citizens run on the server / offline only, so this never needs to exist on a client.

var policies: Array[Policy] = []

## Emitted whenever the rule book changes (a rule added, removed, reordered, reset or edited in the policy editor).
## The save system can listen to this to know the rules need saving.
signal policies_changed

## Which tiers of fields the player may use in new conditions (see PolicyCatalog). Research / administration buildings
## call unlock_tier() as the society advances; rules that already use a locked field keep running.
var unlocked_tiers: Array[String] = [PolicyCatalog.TIER_PHYSICAL, PolicyCatalog.TIER_SITUATION]
var job_leaders: Dictionary = {} # job_id: String -> citizen_id: String

func _ready() -> void:
	_install_default_traditions()
	policies_changed.connect(_sync_board_version)

# --- Who has heard of which rule ------------------------------------------------------------------------------------
# A rule only binds the citizens who have heard of it. Passing a rule (see announce) bumps board_version and stamps the rule with it.
# A citizen learns the current version by standing near the NoticeBoard: the dawn / dusk gathering brings them there, or the
# assembly the player calls when passing the rule. Until then they follow the rule as it read before (Policy.previous), or ignore it
# if it is brand new. The starting traditions are version 0, which everyone knows from the start.

## How fast the word of a newly passed rule spreads (the player picks one when passing it)
enum Urgency {
	ROUTINE, ## citizens hear it at the next gathering at the notice board (dawn or dusk): costs nothing
	URGENT, ## every idle citizen walks to the board now; those busy carry on and hear it later
	EMERGENCY, ## everyone but the sleeping and the eating drops what they are doing and runs to the board: work is lost
}

## Emitted when somebody learns the rules, or a rule is passed (the notice board and the editor refresh from it)
signal awareness_changed

const ASSEMBLY_SECONDS := 60.0 # how long an assembly keeps calling citizens to the board (ends early once everyone has heard); ~4 m/s walking = 240 m of reach, 7 retries
const SUMMON_RETRY := 8.0 # seconds before a citizen who got distracted on the way is called again
const EMERGENCY_HAPPINESS_COST := 10.0
const EMERGENCY_APPROVAL_COST := 6.0

var board_version := 0
var assembly_urgency: int = Urgency.ROUTINE
var assembly_left := 0.0
var _summoned: Dictionary = {} # citizen instance id -> when (seconds) they were last called to the board

func _process(delta: float) -> void:
	if assembly_left > 0.0:
		assembly_left = maxf(assembly_left - delta, 0.0)
		var counts := awareness()
		if assembly_left == 0.0 or (int(counts["total"]) > 0 and int(counts["informed"]) >= int(counts["total"])):
			assembly_left = 0.0
			assembly_urgency = Urgency.ROUTINE
			_summoned.clear()
			awareness_changed.emit()

## Keeps board_version at least as new as every rule in the book (matters after loading a save)
func _sync_board_version() -> void:
	for policy in policies:
		var rule: Policy = policy
		while rule != null:
			board_version = maxi(board_version, rule.revision)
			rule = rule.previous

## The player passed `policy` (a new rule, or an existing one whose wording was just replaced). `before` is a copy of the rule as it read
## until now (null for a new rule): citizens who have not heard keep following that. `urgency` is how fast the word should spread.
func announce(policy: Policy, before: Policy = null, urgency: int = Urgency.ROUTINE) -> void:
	board_version += 1
	policy.revision = board_version
	policy.previous = before
	if urgency == Urgency.EMERGENCY:
		var b = _builder()
		if b != null:
			for citizen in b.citizens:
				if is_instance_valid(citizen) and not citizen.get("is_dead") and citizen.data != null:
					citizen.data.happiness = maxf(citizen.data.happiness - EMERGENCY_HAPPINESS_COST, 0.0)
					citizen.data.approval = maxf(citizen.data.approval - EMERGENCY_APPROVAL_COST, 0.0)
					if citizen.has_method("update_happiness_color"):
						citizen.update_happiness_color()
	if urgency != Urgency.ROUTINE:
		assembly_urgency = maxi(urgency, assembly_urgency if assembly_left > 0.0 else Urgency.ROUTINE)
		assembly_left = ASSEMBLY_SECONDS
		_summoned.clear()
	awareness_changed.emit()

## The newest rule-book version this citizen has heard of (anything that is not a citizen, the player included, knows everything)
func known_version(citizen) -> int:
	var d = citizen.get("data") if citizen != null else null
	if d is CitizenData:
		return d.known_policy_version
	return board_version

## The wording of `policy` that this citizen has heard of, or null if they have not heard of the rule at all
func policy_for(policy: Policy, citizen) -> Policy:
	var known := known_version(citizen)
	var rule: Policy = policy
	while rule != null and rule.revision > known:
		rule = rule.previous
	if rule == null and policy.is_default:
		return policy # a starting tradition never vanishes for a newcomer once its older wordings have been forgotten
	return rule

## How many citizens have heard of the newest version of the rule book: {"informed": n, "total": n}
func awareness() -> Dictionary:
	var informed := 0
	var total := 0
	var b = _builder()
	if b != null:
		for citizen in b.citizens:
			if not is_instance_valid(citizen) or citizen.data == null:
				continue
			total += 1
			if citizen.data.known_policy_version >= board_version:
				informed += 1
	return {"informed": informed, "total": total}

## Is there a gathering zone painted? Word of new rules spreads inside it; with none, the area around the notice board stands in.
func _has_gathering_zone() -> bool:
	var b = _builder()
	return b != null and b.zones.has_any(ZoneMap.Type.GATHERING)

## Is this spot where citizens hear the rules? The gathering zone, or (only while no gathering zone exists, so rules can still
## reach people) within hearing range of the notice board.
func _is_hearing_spot(pos: Vector3, board: NoticeBoard) -> bool:
	if _has_gathering_zone():
		var b = _builder()
		return b.zone_at(pos) == ZoneMap.Type.GATHERING
	return board != null and board.is_within_hearing(pos)

## A citizen standing in the gathering zone learns the latest rules (they visibly turn to read the board first, if there is one)
func _hear_the_notices(citizen) -> void:
	if citizen.data == null or citizen.data.known_policy_version >= board_version:
		return
	var board := get_tree().get_first_node_in_group("policy_board") as NoticeBoard
	if _is_hearing_spot(citizen.global_position, board):
		if board != null and citizen.has_method("start_reading_board"):
			citizen.start_reading_board(board.global_position)
		else:
			_learn(citizen)

func complete_reading_notices(citizen) -> void:
	if citizen == null or citizen.data == null or citizen.data.known_policy_version >= board_version:
		return
	_learn(citizen)

func _learn(citizen) -> void:
	citizen.data.known_policy_version = board_version
	_summoned.erase(citizen.get_instance_id())
	var counts := awareness()
	if int(counts["informed"]) >= int(counts["total"]):
		for policy in policies:
			policy.previous = null # everyone has caught up: the older wordings are not needed any more
	awareness_changed.emit()

## While an assembly is on, a citizen who has not heard the latest rules is called to the board. Returns true if they are on their way
## (so no policy interrupts the walk). URGENT calls only citizens with nothing to do; EMERGENCY drops whatever they were doing.
## The sleeping, the eating, the collapsed, the furious and those on strike do not answer.
func _answer_assembly(citizen) -> bool:
	if assembly_left <= 0.0 or assembly_urgency == Urgency.ROUTINE or citizen.data == null:
		return false
	if citizen.data.known_policy_version >= board_version:
		return false
	var board := get_tree().get_first_node_in_group("policy_board") as NoticeBoard
	var use_zone := _has_gathering_zone()
	if board == null and not use_zone:
		return false
	var id: int = citizen.get_instance_id()
	var now := Time.get_ticks_msec() / 1000.0
	if _summoned.has(id):
		if citizen.is_going_to_position or citizen.is_going_to_zone:
			return true
		if now - float(_summoned[id]) < SUMMON_RETRY:
			return false
	if citizen.is_chasing_player or citizen.get("collapsed") == true or citizen.strike_reason() != "":
		return false
	if citizen.is_resting or citizen.is_heading_to_rest or citizen.is_eating:
		return false
	if assembly_urgency == Urgency.URGENT and citizen.is_busy():
		return false
	var saved_failure := last_failure # a refused walk must not leave its reason for the HUD to show
	_summoned[id] = now
	if assembly_urgency == Urgency.EMERGENCY:
		citizen.manual_task = false
		citizen.cancel_innate_tasks()
		citizen._drop_tasks_for_food()
	# Called to the gathering zone (where the rules are heard); only with no zone painted do they go to the board itself
	var on_their_way: bool = citizen.start_go_to_zone(ZoneMap.Type.GATHERING) if use_zone else citizen.start_go_to_position(board.reading_spot())
	last_failure = saved_failure
	return on_their_way

func _exit_tree() -> void:
	policies.clear()

func add_policy(policy: Policy) -> void:
	policies.append(policy)
	policies.sort_custom(func(a: Policy, b: Policy) -> bool: return a.priority > b.priority)
	policies_changed.emit()

func unlock_tier(tier: String) -> void:
	if not tier in unlocked_tiers:
		unlocked_tiers.append(tier)
		policies_changed.emit()

func is_field_unlocked(field: String) -> bool:
	return PolicyCatalog.field_tier(field) in unlocked_tiers

func is_jobs_unlocked() -> bool:
	return PolicyCatalog.TIER_JOBS in unlocked_tiers

func leader_of(job_id: String) -> String:
	return String(job_leaders.get(job_id, ""))

## Work-speed multiplier a job leader gets: gathering speed (Citizen._tick_work_updates) and construction labor (Builder._builder_labor_in_range).
const LEADER_WORK_MULTIPLIER := 1.25

func is_job_leader(citizen) -> bool:
	return citizen != null and citizen.get("data") != null and citizen.data.job != "" and leader_of(citizen.data.job) == citizen.data.id

func assign_job_role(citizen, job_id: String) -> bool:
	if not is_jobs_unlocked() or not _is_citizen(citizen) or citizen.data == null:
		return false
	if job_id == "":
		clear_citizen_job(citizen)
		return true
	var task := PolicyCatalog.job_task_for(job_id)
	if task == Structure.JobTask.NONE:
		return false
	var old_job: String = citizen.data.job
	if old_job != "" and old_job != job_id and leader_of(old_job) == citizen.data.id:
		job_leaders.erase(old_job)
	var b = _builder()
	if b != null:
		b.release_job(citizen.data.id)
	citizen.set_job(job_id, task, "")
	policies_changed.emit()
	return true

func clear_citizen_job(citizen) -> void:
	if citizen == null or citizen.get("data") == null:
		return
	var old_job: String = citizen.data.job
	if old_job != "" and leader_of(old_job) == citizen.data.id:
		job_leaders.erase(old_job)
	var b = _builder()
	if b != null:
		b.release_job(citizen.data.id)
	if citizen.has_method("clear_job"):
		citizen.clear_job()
	policies_changed.emit()

func set_job_leader(job_id: String, citizen_id: String) -> bool:
	if job_id == "":
		return false
	if citizen_id == "":
		if job_leaders.erase(job_id):
			policies_changed.emit()
		return true
	var b = _builder()
	if b == null:
		return false
	for c in b.citizens:
		if is_instance_valid(c) and c.data != null and c.data.id == citizen_id and c.data.job == job_id:
			job_leaders[job_id] = citizen_id
			policies_changed.emit()
			return true
	return false

## Public read of a subject's field (the editor's Data Hub and live preview use this)
func get_field(subject, field: String):
	return _get_field(subject, field)

## Default Traditions can be switched off but never deleted
func remove_policy(policy: Policy) -> void:
	if policy == null or policy.is_default:
		return
	policies.erase(policy)
	policies_changed.emit()

## direction -1 = runs earlier (higher priority), +1 = runs later. Priorities are only an ordering, so they are renumbered.
func move_policy(policy: Policy, direction: int) -> void:
	var i := policies.find(policy)
	var j := i + direction
	if i < 0 or j < 0 or j >= policies.size():
		return
	policies.remove_at(i)
	policies.insert(j, policy)
	var n := policies.size()
	for k in n:
		policies[k].priority = (n - k) * 10
	policies_changed.emit()

## Throws away every rule (including the player's own) and restores the starting traditions
func reset_to_default_traditions() -> void:
	policies.clear()
	_install_default_traditions()
	policies_changed.emit()


## Resets the entire rule book, version, assembly state, and unlocked tiers for a fresh game.
func reset_for_new_game() -> void:
	policies.clear()
	board_version = 0
	assembly_urgency = Urgency.ROUTINE
	assembly_left = 0.0
	_summoned.clear()
	unlocked_tiers = [PolicyCatalog.TIER_PHYSICAL, PolicyCatalog.TIER_SITUATION]
	job_leaders.clear()
	last_failure = ""
	_install_default_traditions()
	policies_changed.emit()

func serialize_policies() -> Array:
	var out: Array = []
	for p in policies:
		if p != null:
			out.append(_serialize_policy(p))
	return out

func apply_serialized_policies(data: Array) -> void:
	var loaded: Array[Policy] = []
	for item in data:
		if item is Dictionary:
			loaded.append(_deserialize_policy(item))
	policies = loaded
	policies_changed.emit()

func serialize_policy_meta() -> Dictionary:
	return {
		"unlocked_tiers": unlocked_tiers.duplicate(),
		"job_leaders": job_leaders.duplicate(),
	}

func apply_policy_meta(meta: Dictionary) -> void:
	var raw_tiers: Array = meta.get("unlocked_tiers", [])
	var next_tiers: Array[String] = []
	for t in raw_tiers:
		var s := String(t)
		if s != "" and not s in next_tiers:
			next_tiers.append(s)
	if next_tiers.is_empty():
		next_tiers = [PolicyCatalog.TIER_PHYSICAL, PolicyCatalog.TIER_SITUATION]
	unlocked_tiers = next_tiers

	var next_leaders: Dictionary = {}
	var raw_leaders = meta.get("job_leaders", {})
	if raw_leaders is Dictionary:
		for k in raw_leaders:
			var job_id := String(k)
			var citizen_id := String(raw_leaders[k])
			if job_id != "" and citizen_id != "":
				next_leaders[job_id] = citizen_id
	job_leaders = next_leaders
	policies_changed.emit()

func _serialize_policy(p: Policy) -> Dictionary:
	var acts: Array = []
	for a in p.actions:
		if a != null:
			acts.append({"kind": int(a.kind), "activity": int(a.activity), "zone": int(a.zone), "target": a.target, "count": a.count})
	return {
		"policy_name": p.policy_name,
		"priority": p.priority,
		"enabled": p.enabled,
		"is_default": p.is_default,
		"survival": p.survival,
		"only_when_idle": p.only_when_idle,
		"revision": p.revision,
		"condition": _serialize_condition(p.condition),
		"actions": acts,
	}

func _serialize_condition(c: Condition) -> Variant:
	if c == null:
		return null
	var kids: Array = []
	for child in c.children:
		kids.append(_serialize_condition(child))
	return {"kind": int(c.kind), "field": c.field, "op": c.op, "value": c.value, "children": kids}

func _deserialize_policy(d: Dictionary) -> Policy:
	var p := Policy.new()
	p.policy_name = String(d.get("policy_name", ""))
	p.priority = int(d.get("priority", 0))
	p.enabled = bool(d.get("enabled", true))
	p.is_default = bool(d.get("is_default", false))
	p.survival = bool(d.get("survival", false))
	p.only_when_idle = bool(d.get("only_when_idle", false))
	p.revision = int(d.get("revision", 0))
	p.condition = _deserialize_condition(d.get("condition", null))
	var acts: Array[Action] = []
	for a_dict in d.get("actions", []):
		if a_dict is Dictionary:
			var a := Action.new()
			a.kind = int(a_dict.get("kind", Action.Kind.ASSIGN_GATHER)) as Action.Kind
			a.activity = int(a_dict.get("activity", Action.Activity.ENTER)) as Action.Activity
			a.zone = int(a_dict.get("zone", ZoneMap.Type.RESTRICTED))
			a.target = String(a_dict.get("target", ""))
			a.count = int(a_dict.get("count", 0))
			acts.append(a)
	p.actions = acts
	return p

func _deserialize_condition(d: Variant) -> Condition:
	if not (d is Dictionary):
		return null
	var c := Condition.new()
	c.kind = int(d.get("kind", Condition.Kind.LEAF)) as Condition.Kind
	c.field = String(d.get("field", ""))
	c.op = String(d.get("op", "=="))
	c.value = d.get("value", null)
	var kids: Array[Condition] = []
	for child_dict in d.get("children", []):
		var child := _deserialize_condition(child_dict)
		if child != null:
			kids.append(child)
	c.children = kids
	return c

## The settlement's starting rules ("Default Traditions" in the design doc): customs every new civilisation begins with, so the
## editor is never a blank canvas. Hunger, exhaustion and bedtime are NOT traditions: they are innate (see Citizen._update_needs and
## Player), so what is left here is how the community arranges itself.
func _install_default_traditions() -> void:
	# Gather at the gathering area: at dawn and dusk (by the look of the sky, not a clock) idle citizens (not working, eating, sleeping
	# or out for a stroll) walk to the designated gathering area, the blue zone in front of the notice board, and stay there. Without
	# a gathering zone (or once they stand in it) this has nothing to do and they amble about on their own. A tradition like any
	# other: the player can edit or disable it.
	var twilight: Array[Condition] = [
		Condition.leaf("sky", "==", "dawn"),
		Condition.leaf("sky", "==", "dusk"),
	]
	var gather_when: Array[Condition] = [
		Condition.leaf("busy", "==", false),
		Condition.leaf("zone", "!=", ZoneMap.item_name(ZoneMap.Type.GATHERING)),
		Condition.op_or(twilight),
	]
	var gather := Policy.new()
	gather.policy_name = "Gather at the gathering area"
	gather.priority = 10
	gather.is_default = true
	gather.only_when_idle = true
	gather.condition = Condition.op_and(gather_when)
	gather.actions.append(Action.new_go_to_zone(ZoneMap.Type.GATHERING))
	add_policy(gather)



	# Restricted areas: nobody enters, chops, picks fruit or builds there. A permission policy (it never "runs"), so it
	# sits above the gathering tradition only to be ordered against the player's own rules: put an ALLOW for some citizens
	# above it and they are let in. The player can switch it off but not delete it.
	var restricted := Policy.new()
	restricted.policy_name = "Restricted areas are off limits"
	restricted.priority = 95
	restricted.is_default = true
	restricted.condition = Condition.always_true()
	for activity in [Action.Activity.ENTER, Action.Activity.CHOP, Action.Activity.PICK_FRUIT, Action.Activity.BUILD]:
		restricted.actions.append(Action.new_forbid(activity, ZoneMap.Type.RESTRICTED))
	add_policy(restricted)

## One decision for one citizen: the first enabled policy (highest priority first) whose condition matches and whose
## action applies is run. While the citizen is on a task the player gave them by hand, only survival policies
## are considered (`survival_only` does the same without a manual task: used between two logs, where only a bite to
## eat is worth interrupting for). Returns true if some policy ran. Called by Citizen about twice a second.
func think(citizen, survival_only: bool = false) -> bool:
	if not _is_citizen(citizen):
		return false
	_hear_the_notices(citizen)
	if _answer_assembly(citizen):
		return true
	var saved_failure := last_failure # a policy that does not apply must not wipe the reason the HUD is about to show
	var ran := false
	for policy in policies:
		var rule := policy_for(policy, citizen) # the wording this citizen has heard of (null: they have not heard of the rule at all)
		if rule == null or not rule.enabled or ((citizen.manual_task or survival_only) and not rule.survival):
			continue
		if rule.only_when_idle and citizen.is_busy():
			continue
		if evaluate(rule.condition, citizen) and _run_behaviour(rule, citizen):
			ran = true
			break
	last_failure = saved_failure
	return ran

## Checks whether a citizen is willing and able to obey an order or policy. Sets `last_failure` when refusing.
func _will_obey(citizen, action: Action, is_manual: bool) -> bool:
	if citizen == null or citizen.data == null or action == null:
		return true
	if action.is_permission():
		return true
	if citizen.get("is_chasing_player") == true:
		last_failure = "Too angry to listen!"
		return false
	var strike: String = citizen.strike_reason() if citizen.has_method("strike_reason") else "" # too tired / unhappy / disillusioned (with hysteresis, see Citizen)
	if strike != "":
		last_failure = strike
		return false
	if is_manual:
		return true
	var now := Time.get_ticks_msec() / 1000.0
	if not is_manual and float(citizen.get("_policy_refuse_until")) > now:
		return false
	var mood_factor := clampf((citizen.data.approval + citizen.data.happiness) / 120.0, 0.25, 1.0)
	var stubborn := float(citizen.data.get("stubbornness"))
	var compliance := clampf(mood_factor * (1.0 - stubborn * 0.65), 0.15, 0.98)
	if randf() > compliance:
		last_failure = "Refused: doesn't feel like complying."
		if not is_manual:
			citizen.set("_policy_refuse_until", now + 10.0)
		return false
	return true

## Tries a policy's behaviour actions in order and stops at the first one that applies (permission actions are skipped:
## see is_permitted). Returns true if one ran.
func _run_behaviour(policy: Policy, citizen) -> bool:
	for a in policy.actions:
		if a == null or a.is_permission():
			continue
		if not policy.survival and not _will_obey(citizen, a, false):
			return false
		if _dispatch(a, citizen):
			return true
	return false

## May this citizen do `activity` (an Action.Activity) at world position `pos`? Only the zone on that tile matters, so a tile
## with no zone is always fine. Policies are read from the highest priority down; the first enabled one whose condition
## matches the citizen AND that mentions this activity in this zone decides it (a FORBID beats an ALLOW inside one policy).
## No policy saying anything = allowed. Used by Builder / Citizen before choosing what to chop, pick, build or walk to.
func is_permitted(citizen, activity: int, pos: Vector3) -> bool:
	var b = _builder()
	if b == null or citizen == null:
		return true
	var zone: int = b.zone_at(pos)
	if zone == ZoneMap.Type.NONE:
		return true
	for policy in policies:
		var rule := policy_for(policy, citizen)
		if rule == null or not rule.enabled:
			continue
		var allowed := false
		var forbidden := false
		for a in rule.actions:
			if a == null or not a.is_permission() or a.activity != activity or a.zone != zone:
				continue
			if a.kind == Action.Kind.FORBID:
				forbidden = true
			else:
				allowed = true
		if not forbidden and not allowed:
			continue # this policy says nothing about it: don't even evaluate its condition
		if not evaluate(rule.condition, citizen):
			continue
		return not forbidden
	return true

## resolved_target, when given, is a specific construction site's String id
## (see Builder.construction_sites) the caller already picked (manual click
## -- A.3). With no resolved_target, searches via
## b.get_nearest_construction_site() from the citizen's current position,
## which is what a Milestone B policy with no specific target_query will use.
func _execute_assign_build_task(b, citizen, resolved_target = null, target_item_name: String = "", max_count: int = 0) -> bool:
	if not _is_citizen(citizen):
		return false

	var site_id: String
	if resolved_target is String and resolved_target != b.NO_ID:
		site_id = resolved_target
		# A site picked by hand skips the permission filter get_nearest_construction_site applies, so check it here
		if not b.construction_sites.has(site_id):
			return false
		if not is_permitted(citizen, Action.Activity.BUILD, b.construction_sites[site_id].position):
			return false
	else:
		if max_count > 0:
			var existing := 0
			for instance in b.buildings.values():
				if instance == null:
					continue
				if target_item_name == "":
					existing += 1
				elif instance.structure_index >= 0 and instance.structure_index < b.structures.size():
					if b.structures[instance.structure_index].item_name == target_item_name:
						existing += 1
			if existing >= max_count:
				return false
			var reserved_sites: Dictionary = {}
			for id in b.construction_sites.keys():
				var site: ConstructionSite = b.construction_sites[id]
				if site == null or site.assigned_builders.is_empty():
					continue
				if target_item_name != "":
					if site.structure_index < 0 or site.structure_index >= b.structures.size():
						continue
					if b.structures[site.structure_index].item_name != target_item_name:
						continue
				reserved_sites[id] = true
			if existing + reserved_sites.size() >= max_count:
				site_id = b.NO_ID
				var nearest_dist := INF
				for id in reserved_sites.keys():
					var site: ConstructionSite = b.construction_sites[id]
					if not is_permitted(citizen, Action.Activity.BUILD, site.position):
						continue
					var dist: float = citizen.global_position.distance_squared_to(site.position)
					if dist < nearest_dist:
						nearest_dist = dist
						site_id = id
				if site_id == b.NO_ID:
					return false
			else:
				site_id = b.get_nearest_construction_site(citizen.global_position, citizen, target_item_name)
				if site_id == b.NO_ID:
					return false # nothing under construction right now
		else:
			site_id = b.get_nearest_construction_site(citizen.global_position, citizen, target_item_name)
			if site_id == b.NO_ID:
				return false # nothing under construction right now

	if not b.assign_builder_to_site(citizen.data.id, site_id):
		return false

	if citizen.has_method("_start_building"):
		citizen._start_building(site_id)
	return true
