extends Node
class_name FireDamage

## Gives a flame teeth. Child of anything that burns (the player's torch, the bonfire): while its `source` is visible,
## whatever stands in contact with it suffers.
## - Buildings, construction sites, trees and bushes that stay in contact for `ignite_seconds` catch fire through
##   Builder.ignite_target (the same fire the ignite key (I) starts: it burns them down and leaves a burnt ruin).
## - Citizens and the player lose `entity_dps` health per second while in contact; a citizen also hops away from the flame
##   (Citizen.flee_fire).
## Checked a few times a second, not every frame.

## The flame (its global position is the centre of the contact area). Defaults to the parent.
@export var source: Node3D
## Contact radius in metres around the source: the real reach, measured to the middle of a body or object (0 = touches nothing)
@export var radius := 0.1
## Health lost per second by a citizen or player in contact
@export var entity_dps := 5.0
## Seconds a building / tree / bush has to stay in contact before it ignites
@export var ignite_seconds := 2.0
## Never burns this one (the player holding the torch)
@export var immune: Node
## Clients may ask the server to ignite things (a carried torch). Fixed flames (the bonfire) leave it to the server.
@export var ignite_from_clients := false

const TICK := 0.5
const HEIGHT_REACH := 3.0 # an entity this far above / below the flame is not in contact
const TOUCH_FALLBACK_RADIUS := 0.8 # used only if the burning source has no colliding body hit by slide collision
const CONTACT_REACH := 3.5 # a body bumping into the burning thing still has to be this close (flat) to the flame

var _timer := randf() * TICK
var _contact: Dictionary = {} # id -> seconds in contact so far


func _ready() -> void:
	add_to_group("flame") # unlit torches look here for something to light from
	if source == null:
		source = get_parent() as Node3D


func is_burning() -> bool:
	return process_mode != Node.PROCESS_MODE_DISABLED and source != null and source.is_visible_in_tree()


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = TICK
	if radius <= 0.0 or source == null or not source.is_visible_in_tree():
		_contact.clear()
		return
	var origin := source.global_position
	if not Globals.online_client:
		_burn_entities(origin)
	if not Globals.online_client or ignite_from_clients:
		_ignite_objects(origin)


func _burn_entities(origin: Vector3) -> void:
	var candidates: Array = get_tree().get_nodes_in_group("citizen")
	if Globals.player != null:
		candidates.append(Globals.player)
	if Globals.network != null and Globals.network.net_players != null:
		for child in Globals.network.net_players.get_children():
			if child is NetPlayer and child.owner_id != GDSync.get_client_id() and child.net_position != Vector3.ZERO:
				candidates.append(child)
	for entity in candidates:
		if entity == immune or not is_instance_valid(entity):
			continue
		var body := entity as Node3D
		if body == null or absf(body.global_position.y - origin.y) > HEIGHT_REACH:
			continue
		if not _is_touching_fire(body, origin):
			continue
		if entity == Globals.player and Globals.dev_mode:
			continue
		if entity is NetPlayer:
			if entity.net_health <= 0:
				continue
			GDSync.call_func_on(entity.owner_id, entity.apply_damage, entity_dps * TICK, origin, 0.0)
			continue
		if entity.get("is_dead") == true:
			continue
		var health = entity.get("health")
		if health is float or health is int:
			var next_health := float(health) - entity_dps * TICK
			if next_health <= 0.0 and entity.has_method("burn_away"):
				entity.call("burn_away")
			else:
				entity.set("health", next_health) # (the health setter handles dying)
		if entity.has_method("flee_fire"):
			entity.call("flee_fire", origin) # a scorched citizen hops away from the flame


func _ignite_objects(origin: Vector3) -> void:
	var builder := Globals.builder as Builder
	if builder == null:
		return
	var touching: Dictionary = {}
	for id in builder.placed_structures.keys():
		_touch(builder, id, origin, radius, touching)
	for id in builder.construction_sites.keys():
		_touch(builder, id, origin, radius, touching)
	# Whatever is no longer in contact cools down again
	for id in _contact.keys():
		if not touching.has(id):
			var left: float = _contact[id] - TICK
			if left <= 0.0:
				_contact.erase(id)
			else:
				_contact[id] = left


func _touch(builder: Builder, id: String, origin: Vector3, reach: float, touching: Dictionary) -> void:
	if not builder.can_ignite(id):
		_contact.erase(id)
		return
	var pos := builder.get_target_position(id)
	if pos == Vector3.INF or _flat_distance(pos, origin) > reach:
		return
	touching[id] = true
	var time: float = _contact.get(id, 0.0) + TICK
	if time >= ignite_seconds:
		_contact.erase(id)
		builder.ignite_target(id)
	else:
		_contact[id] = time


func _is_touching_fire(body: Node3D, origin: Vector3) -> bool:
	var distance := _flat_distance(body.global_position, origin)
	if distance <= minf(radius, TOUCH_FALLBACK_RADIUS):
		return true
	var cb := body as CharacterBody3D
	if cb == null or source == null or distance > CONTACT_REACH:
		return false
	for i in cb.get_slide_collision_count():
		var col := cb.get_slide_collision(i)
		var hit := col.get_collider()
		if source is StructureFire:
			# The fire is a child of Builder, not of what it burns: only Builder knows which object that is
			var builder := Globals.builder as Builder
			if builder != null and builder.is_burning_contact(source, hit, col.get_position() - col.get_normal() * 0.05):
				return true
		elif hit is Node and (hit == source or source.is_ancestor_of(hit as Node)):
			return true
	return false


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
