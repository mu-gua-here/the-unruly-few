extends RefCounted
class_name CitizenFeedback

## What the citizens would tell the player about how the tribe is doing, as prewritten lines (the Feedback Board shows them).
## Pure reading: gather() looks at the settlement and returns the lines that apply right now; it changes nothing.
## Every topic has a few lines for how bad (or good) things are, so adding a topic means adding one _topic_* function.
## Each line is {"topic": String, "tone": Tone, "text": String, "speaker_name": String, "speaker_color": Color, "speaker_job": String};
## the FeedbackWindow splits them into "Not Working" (WARN, BAD) and "Working Well" (GOOD) tabs.

enum Tone { GOOD, WARN, BAD }

# What share of the tribe has to be affected before a problem is called "many" / "most"
const SOME := 0.01
const MANY := 0.35
const MOST := 0.65
const LOW_ENERGY := 30.0
const LOW_HEALTH := 50.0
const LOW_HAPPINESS := 40.0
const LOW_APPROVAL := 40.0
const HIGH_MOOD := 70.0

## The citizens who are close enough to the board to speak (set by gather(); every pick of a speaker draws from them)
static var _speakers: Array = []

## All the lines that apply right now, worst first. Empty when there is nobody to speak.
## Only citizens standing within the board's comment_range can be speakers: a line nobody nearby could say is left out.
## With no board given, everybody can speak.
static func gather(builder: Builder, board: FeedbackBoard = null) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	if builder == null:
		return lines
	var citizens: Array = []
	for citizen in builder.citizens:
		if is_instance_valid(citizen) and citizen.get("data") != null and citizen.get("is_dead") != true:
			citizens.append(citizen)
	if citizens.is_empty():
		return lines
	_speakers = citizens
	if board != null:
		_speakers = []
		for citizen in citizens:
			var offset: Vector3 = citizen.global_position - board.global_position
			if Vector2(offset.x, offset.z).length() <= board.comment_range:
				_speakers.append(citizen)
	if _speakers.is_empty():
		return lines
	lines.append_array(_topic_food(builder, citizens))
	lines.append_array(_topic_shelter(builder, citizens))
	lines.append_array(_topic_rest(citizens))
	lines.append_array(_topic_health(citizens))
	lines.append_array(_topic_mood(citizens))
	lines.append_array(_topic_work(citizens))
	lines.append_array(_topic_rules(citizens))
	var heard: Array[Dictionary] = []
	for line in lines:
		if bool(line["has_speaker"]):
			heard.append(line)
	heard.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["tone"]) > int(b["tone"]))
	return heard

## "Working": the good lines. "Not working": everything else.
static func is_working(line: Dictionary) -> bool:
	return int(line["tone"]) == Tone.GOOD

static func _line(topic: String, tone: Tone, text: String, speaker: Node = null) -> Dictionary:
	var speaker_name := "Citizen"
	var speaker_color := Color(0.5, 0.85, 0.35)
	var speaker_job := ""
	if speaker != null and is_instance_valid(speaker):
		var d = speaker.get("data")
		if d != null:
			var raw_name := String(d.get("citizen_name"))
			if raw_name != "":
				speaker_name = raw_name
			speaker_job = String(d.get("job"))
			var t := clampf(float(d.get("happiness")) / 100.0, 0.0, 1.0)
			speaker_color = Color(1.0 - t, t, 0.0)
	return {
		"topic": topic,
		"tone": tone,
		"text": text,
		"has_speaker": speaker != null and is_instance_valid(speaker),
		"speaker_name": speaker_name,
		"speaker_color": speaker_color,
		"speaker_job": speaker_job,
	}

## Picks who says a line from the citizens near the board: the first matching the predicate (or the one with the lowest stat).
## Null when nobody near the board fits, and then the line is not spoken at all.
static func _pick_speaker(_citizens: Array, predicate: Callable = Callable(), prefer_lowest: String = "") -> Node:
	var pool: Array = []
	if predicate.is_valid():
		for c in _speakers:
			if predicate.call(c):
				pool.append(c)
	else:
		pool = _speakers
	if pool.is_empty():
		return null
	if prefer_lowest != "":
		var best: Node = pool[0]
		var best_val := INF
		for c in pool:
			var val := _stat_value(c, prefer_lowest)
			if val < best_val:
				best_val = val
				best = c
		return best
	return pool[0]

static func _stat_value(citizen: Node, stat: String) -> float:
	match stat:
		"hunger", "energy", "health":
			return float(citizen.get(stat))
		"happiness", "approval":
			var d = citizen.get("data")
			return float(d.get(stat)) if d != null else 50.0
	return 50.0

static func _share(count: int, total: int) -> float:
	return float(count) / float(maxi(total, 1))

# --- Food -----------------------------------------------------------------------------------------------------------

static func _topic_food(builder: Builder, citizens: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var hungry := 0
	for citizen in citizens:
		if float(citizen.get("hunger")) < builder.hungry_below:
			hungry += 1
	var share := _share(hungry, citizens.size())
	var stock := int(builder.map.stockpile.get("food", 0)) if builder.map != null else 0
	var hungry_speaker := _pick_speaker(citizens, func(c): return float(c.get("hunger")) < builder.hungry_below, "hunger")
	if stock <= 0 and hungry > 0:
		out.append(_line("food", Tone.BAD, "The food store is empty and bellies are rumbling. Someone needs to pick fruit, fast!", hungry_speaker))
	elif share >= MOST:
		out.append(_line("food", Tone.BAD, "Nearly all of us are starving. We cannot go on like this.", hungry_speaker))
	elif share >= MANY:
		out.append(_line("food", Tone.BAD, "Lots of us are hungry. There is not enough food reaching the store.", hungry_speaker))
	elif hungry > 0 and share >= SOME:
		out.append(_line("food", Tone.WARN, "A few of us are going hungry.", hungry_speaker))
	elif stock < maxi(floori(citizens.size() * 0.5), 1):
		out.append(_line("food", Tone.WARN, "The food store is running low. Better send some foragers out soon.", _pick_speaker(citizens, Callable(), "hunger")))
	else:
		out.append(_line("food", Tone.GOOD, "Our bellies are full and the food store is stocked.", _pick_speaker(citizens)))
	return out

# --- Shelter --------------------------------------------------------------------------------------------------------

static func _topic_shelter(builder: Builder, citizens: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var is_night := Globals.day_night != null and Globals.day_night.has_method("is_night") and bool(Globals.day_night.call("is_night"))
	if not is_night:
		return out
	var beds := 0
	for id in builder.shelter_ids():
		beds += maxi(builder.structure_capacity(id), 1)
	# Only once someone has actually turned in and found no free bed (Citizen._no_bed_tonight) - not a forecast
	var turned_away := func(c): return c.get("_no_bed_tonight") == true
	var without_bed := citizens.filter(turned_away).size()
	var bed_speaker := _pick_speaker(citizens, turned_away)
	if beds == 0 and without_bed > 0:
		out.append(_line("shelter", Tone.BAD, "We have no roof over our heads. Nobody can sleep properly out in the open.", bed_speaker))
	elif without_bed > 0:
		out.append(_line("shelter", Tone.WARN, "There are not enough beds for all of us.", bed_speaker))
	elif citizens.all(func(c): return c.get("is_in_hut") == true):
		out.append(_line("shelter", Tone.GOOD, "Everyone has a roof and a bed for the night.", _pick_speaker(citizens)))
	return out

# --- Rest -----------------------------------------------------------------------------------------------------------

static func _topic_rest(citizens: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var tired := 0
	for citizen in citizens:
		if float(citizen.get("energy")) < LOW_ENERGY:
			tired += 1
	var share := _share(tired, citizens.size())
	var tired_speaker := _pick_speaker(citizens, func(c): return float(c.get("energy")) < LOW_ENERGY, "energy")
	if share >= MANY:
		out.append(_line("rest", Tone.BAD, "We are worn out. There is too much work and too little rest.", tired_speaker))
	elif tired > 0 and share >= SOME:
		out.append(_line("rest", Tone.WARN, "Some of us are exhausted and need a good sleep.", tired_speaker))
	else:
		out.append(_line("rest", Tone.GOOD, "We are rested and ready for the day's work.", _pick_speaker(citizens)))
	return out

# --- Health ---------------------------------------------------------------------------------------------------------

static func _topic_health(citizens: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var hurt := 0
	for citizen in citizens:
		if float(citizen.get("health")) < LOW_HEALTH:
			hurt += 1
	var share := _share(hurt, citizens.size())
	var hurt_speaker := _pick_speaker(citizens, func(c): return float(c.get("health")) < LOW_HEALTH, "health")
	if share >= MANY:
		out.append(_line("health", Tone.BAD, "Many of us are hurt or ailing. Something is wearing us down.", hurt_speaker))
	elif hurt > 0 and share >= SOME:
		out.append(_line("health", Tone.WARN, "A few of us are in poor health.", hurt_speaker))
	else:
		out.append(_line("health", Tone.GOOD, "We are in good health.", _pick_speaker(citizens)))
	return out

# --- Mood -----------------------------------------------------------------------------------------------------------

static func _topic_mood(citizens: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var happiness := 0.0
	var approval := 0.0
	for citizen in citizens:
		happiness += float(citizen.data.happiness)
		approval += float(citizen.data.approval)
	happiness /= citizens.size()
	approval /= citizens.size()
	var mood_speaker := _pick_speaker(citizens, Callable(), "happiness")
	if happiness < LOW_HAPPINESS:
		out.append(_line("mood", Tone.BAD, "Spirits are low. Life in the tribe is hard right now.", mood_speaker))
	elif happiness >= HIGH_MOOD:
		out.append(_line("mood", Tone.GOOD, "Spirits are high. There is laughter around the camp.", _pick_speaker(citizens)))
	else:
		out.append(_line("mood", Tone.WARN, "We get by, but nobody would call us happy.", mood_speaker))
	var approval_speaker := _pick_speaker(citizens, Callable(), "approval")
	if approval < LOW_APPROVAL:
		out.append(_line("approval", Tone.BAD, "Many of us do not trust how the tribe is being run.", approval_speaker))
	elif approval >= HIGH_MOOD:
		out.append(_line("approval", Tone.GOOD, "We trust you. The rules feel fair.", _pick_speaker(citizens)))
	return out

# --- Work -----------------------------------------------------------------------------------------------------------

static func _topic_work(citizens: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var striking := 0
	for citizen in citizens:
		if citizen.has_method("strike_reason") and String(citizen.strike_reason()) != "":
			striking += 1
	var share := _share(striking, citizens.size())
	var strike_speaker := _pick_speaker(citizens, func(c): return c.has_method("strike_reason") and String(c.strike_reason()) != "")
	if share >= MANY:
		out.append(_line("work", Tone.BAD, "Many of us have downed tools. We will not work like this.", strike_speaker))
	elif striking > 0:
		out.append(_line("work", Tone.WARN, "A few of us have stopped working. They have had enough.", strike_speaker))
	return out

# --- Rules ----------------------------------------------------------------------------------------------------------

static func _topic_rules(citizens: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if PolicyEngine.board_version == 0:
		return out # nothing has been passed yet: nothing to have heard
	var unheard := 0
	for citizen in citizens:
		if int(citizen.data.known_policy_version) < PolicyEngine.board_version:
			unheard += 1
	var share := _share(unheard, citizens.size())
	var unheard_speaker := _pick_speaker(citizens, func(c): return int(c.data.known_policy_version) < PolicyEngine.board_version)
	if share >= MANY:
		out.append(_line("rules", Tone.WARN, "Most of us have not heard the new rules. Call a gathering at the notice board.", unheard_speaker))
	elif unheard > 0:
		out.append(_line("rules", Tone.WARN, "A few of us have not heard the latest rules yet.", unheard_speaker))
	else:
		out.append(_line("rules", Tone.GOOD, "Everyone knows the rules.", _pick_speaker(citizens)))
	return out
