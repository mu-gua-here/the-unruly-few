extends Node
class_name Innovation

## The society's innovation: citizens pool "insight", which is spent on one Discovery at a time. Finished discoveries unlock
## structures (Structure.required_discoveries) and policy-editor tiers (Discovery.unlocks_policy_tier).
##
## insight per in-game day = base_insight_per_day * sqrt(population) * quality * knowledge * need
##   quality   = average over awake citizens of (leisure * wellbeing)
##   leisure   = 1 for an idle citizen, busy_leisure for one working (survival work leaves little room for ideas)
##   wellbeing = 0..1 from the worst of hunger, energy, health (starving people don't invent)
##   knowledge = 1 + knowledge_max_bonus * average citizen knowledge (0..1). A citizen's knowledge only grows while they gather
##               (chop, pick fruit) and fades once they haven't for knowledge_grace_days (skills unused are forgotten)
##   need      = up to 1 + need_bonus while the society is short of what the discovery's need_tag names (necessity)
## sqrt(population): more people share more ideas, but with diminishing returns, so tiny groups stall and huge ones don't explode.
##
## Runs where the world is simulated (offline / dedicated server). Rates are per IN-GAME day, so they follow the day length
## and stand still when the clock is stopped, like regrowth and births.

signal insight_changed(current: float, cost: float)
signal research_changed(discovery: Discovery)
signal discovery_completed(discovery: Discovery)
## Fired every tick with the numbers behind the rate, for the HUD's breakdown.
signal stats_changed

## Every discovery in the game (drag the .tres files in, in the Inspector). Order matters: with nothing chosen by the
## player, the first one whose prerequisites are met gets researched.
@export var discoveries: Array[Discovery] = []

@export_group("Tuning")
@export var base_insight_per_day := 30.0
@export_range(0.0, 1.0) var busy_leisure := 0.25
@export var knowledge_max_bonus := 1.0 # +100% insight when every citizen has full knowledge
## Knowledge (0..1) a citizen gains per in-game day of gathering
@export var knowledge_gain_per_day := 0.5
## In-game days a citizen can go without gathering before their knowledge starts fading
@export var knowledge_grace_days := 3.0
## Knowledge lost per in-game day once past the grace period
@export var knowledge_decay_per_day := 0.1
## Biggest speed-up from need (0.5 = +50% when the stockpile is empty).
@export var need_bonus := 0.5
## Food per citizen at which the food need is fully satisfied (no bonus).
@export var food_comfort_per_citizen := 3.0
## Real seconds between updates. Insight is added for the in-game days that passed since the last one.
@export var tick_interval := 1.0

## Discovery ids the society knows.
var known: Dictionary = {}
var researching: Discovery = null
var insight := 0.0
## Insight gained per in-game day right now, for the HUD.
var insight_rate := 0.0

## The factors behind insight_rate (HUD breakdown).
var population := 0
var avg_leisure := 0.0
var avg_wellbeing := 0.0
var knowledge_mult := 1.0
var avg_knowledge := 0.0
var need_mult := 1.0

var _knowledge: Dictionary = {} # CitizenData.id -> 0..1
var _last_practiced: Dictionary = {} # CitizenData.id -> game day they last gathered

var _timer := 0.0
var _last_day := -1.0
var _last_leisure := 0.5 # kept when nobody is awake, so nights don't flatten the rate
var _last_wellbeing := 0.5

func _ready() -> void:
	Globals.register_innovation(self)
	_pick_default_research()

func _exit_tree() -> void:
	Globals.clear_innovation(self)

func _process(delta: float) -> void:
	if Globals.online_client or Globals.is_game_over:
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = tick_interval
	var now := Globals.game_days()
	var days_passed := 0.0 if _last_day < 0.0 else maxf(now - _last_day, 0.0)
	_last_day = now
	_update(days_passed)

func _update(days_passed: float) -> void:
	if researching == null:
		_pick_default_research()
	_measure_society(days_passed)
	if researching == null:
		insight_rate = 0.0
		stats_changed.emit()
		return
	need_mult = _need_multiplier(researching)
	insight_rate = base_insight_per_day * sqrt(population) * avg_leisure * avg_wellbeing * knowledge_mult * need_mult
	stats_changed.emit()
	if days_passed <= 0.0:
		return
	insight += insight_rate * days_passed
	insight_changed.emit(insight, researching.cost)
	if insight >= researching.cost:
		_complete(researching)

## Reads every citizen once: population, the awake average leisure and wellbeing, and everyone's knowledge.
func _measure_society(days_passed: float) -> void:
	population = 0
	var leisure_sum := 0.0
	var wellbeing_sum := 0.0
	var knowledge_sum := 0.0
	var awake := 0
	var alive := {}
	var now := Globals.game_days()
	var builder := Globals.builder as Builder
	if builder != null:
		for c in builder.citizens:
			if not is_instance_valid(c) or c.data == null:
				continue
			population += 1
			var id = c.data.id
			alive[id] = true
			knowledge_sum += _update_knowledge(id, c.is_gathering or c.is_foraging, days_passed, now)
			if c.is_resting or c.is_heading_to_rest or c.collapsed:
				continue
			awake += 1
			leisure_sum += busy_leisure if c.is_busy() else 1.0
			wellbeing_sum += _wellbeing(c)
	for id in _knowledge.keys(): # the dead take their knowledge with them
		if not alive.has(id):
			_knowledge.erase(id)
			_last_practiced.erase(id)
	if awake > 0:
		_last_leisure = leisure_sum / awake
		_last_wellbeing = wellbeing_sum / awake
	avg_leisure = _last_leisure if population > 0 else 0.0
	avg_wellbeing = _last_wellbeing if population > 0 else 0.0
	avg_knowledge = knowledge_sum / population if population > 0 else 0.0
	knowledge_mult = 1.0 + knowledge_max_bonus * avg_knowledge

## Learning by doing: grows while gathering, holds for the grace period, then fades. Returns the citizen's knowledge now.
func _update_knowledge(id, practising: bool, days_passed: float, now: float) -> float:
	var k: float = _knowledge.get(id, 0.0)
	if practising:
		k += knowledge_gain_per_day * days_passed
		_last_practiced[id] = now
	elif now - float(_last_practiced.get(id, now)) > knowledge_grace_days:
		k -= knowledge_decay_per_day * days_passed
	k = clampf(k, 0.0, 1.0)
	_knowledge[id] = k
	return k


func _wellbeing(c: Node) -> float:
	var health_pct: float = c.health / maxf(c.max_health, 1.0) * 100.0
	return clampf(minf(minf(c.hunger, c.energy), health_pct) / 100.0, 0.0, 1.0)

## Pressure in the area `target.need_tag` names: 1.0 (none) up to 1 + need_bonus when the society is short of it.
## Only "food" is wired: stockpiled food per citizen against food_comfort_per_citizen.
func _need_multiplier(target: Discovery) -> float:
	var builder := Globals.builder as Builder
	if target.need_tag != "food" or builder == null or population == 0:
		return 1.0
	var food_per_citizen := float(builder.map.stockpile.get("food", 0)) / population
	var shortage := 1.0 - clampf(food_per_citizen / maxf(food_comfort_per_citizen, 0.01), 0.0, 1.0)
	return 1.0 + need_bonus * shortage

# --- Queries ---------------------------------------------------------------------------------------------------------

func has(discovery_id: String) -> bool:
	return known.has(discovery_id)

func find(discovery_id: String) -> Discovery:
	for d in discoveries:
		if d.id == discovery_id:
			return d
	return null

## Not known yet, and every prerequisite is.
func is_available(d: Discovery) -> bool:
	if has(d.id):
		return false
	for p in d.prerequisites:
		if not has(p):
			return false
	return true

func get_available() -> Array[Discovery]:
	var out: Array[Discovery] = []
	for d in discoveries:
		if is_available(d):
			out.append(d)
	return out

## 0..1 progress of the current research, for the HUD bar.
func get_progress() -> float:
	return clampf(insight / researching.cost, 0.0, 1.0) if researching != null else 0.0

## In-game days until the current research finishes at the current rate (-1 = never at this rate).
func days_remaining() -> float:
	if researching == null or insight_rate <= 0.0:
		return -1.0
	return maxf(researching.cost - insight, 0.0) / insight_rate

# --- Changing research -----------------------------------------------------------------------------------------------

## The player picks what the society works on. Pooled insight carries over to the new choice.
func set_research(d: Discovery) -> void:
	if d == null or not is_available(d):
		return
	researching = d
	research_changed.emit(d)
	insight_changed.emit(insight, d.cost)

func _pick_default_research() -> void:
	var options := get_available()
	researching = options[0] if not options.is_empty() else null
	research_changed.emit(researching)

func _complete(d: Discovery) -> void:
	insight = maxf(insight - d.cost, 0.0) # any overflow goes to the next one
	_learn(d)
	researching = null
	discovery_completed.emit(d)
	_pick_default_research()

func _learn(d: Discovery) -> void:
	known[d.id] = true
	_apply_effects(d)

## What a discovery does besides unlocking structures (those ask Innovation themselves, see Builder.is_unlocked).
func _apply_effects(d: Discovery) -> void:
	if d.unlocks_policy_tier != "":
		PolicyEngine.unlock_tier(d.unlocks_policy_tier)

## Dev/testing: learn a discovery instantly (e.g. from the debugger).
func grant(discovery_id: String) -> void:
	var d := find(discovery_id)
	if d == null or has(d.id):
		return
	_learn(d)
	if researching == d:
		researching = null
	discovery_completed.emit(d)
	_pick_default_research()

# --- Save/load: ids only ---------------------------------------------------------------------------------------------

func get_known_ids() -> PackedStringArray:
	return PackedStringArray(known.keys())

func load_state(ids: PackedStringArray, saved_insight: float, researching_id: String) -> void:
	known.clear()
	for id in ids:
		var d := find(id)
		if d != null: # a discovery removed from the game is simply forgotten
			_learn(d)
	insight = maxf(saved_insight, 0.0) if is_finite(saved_insight) else 0.0
	researching = find(researching_id)
	if researching == null or not is_available(researching):
		_pick_default_research()
	else:
		research_changed.emit(researching)
