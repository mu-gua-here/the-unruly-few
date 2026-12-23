extends Node

## HoverOutline (autoload): the ONE place that outlines things.
##
## 1. Hover: whatever the mouse is over that the player can interact with gets a thin outline. Nothing has to opt in per
##    resource: anything that derives from Interactable is found automatically, and loose logs / fruit and citizens are found
##    through their own pickers. Anything else only has to join the "interactable" group (optionally with get_reach() /
##    can_interact()). It uses the same pickers a click uses, so what is outlined is exactly what a click would act on.
## 2. Guide: the tutorial (or any other script) can pin a pulsing outline on an entity with guide() and remove it with
##    unguide() / clear_guides(). A guided entity keeps its guide outline while it is hovered.
##

const OUTLINE_SHADER := preload("res://shaders/selectable_outline.gdshader")
const HOVER_WIDTH := 3.0
const GUIDE_WIDTH := 4.0
const GUIDE_PULSE := 1.5 # pixels the guide outline swells and shrinks by
const GUIDE_PULSE_SPEED := 5.0
const COPY_META := &"outline_copy"

var _hover: Node3D = null
var _hover_meshes: Array[MeshInstance3D] = []
var _guides: Dictionary = {} # Node3D -> Array[MeshInstance3D]
var _pulse := 0.0
var _hover_material := _make_material(HOVER_WIDTH)
var _guide_material := _make_material(GUIDE_WIDTH)

func _make_material(width: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = OUTLINE_SHADER
	material.set_shader_parameter("outline_width", width)
	return material

func _process(delta: float) -> void:
	_set_hover(_find_hover_target())
	for node in _guides.keys():
		if not is_instance_valid(node):
			_guides.erase(node)
	if not _guides.is_empty():
		_pulse += delta * GUIDE_PULSE_SPEED
		_guide_material.set_shader_parameter("outline_width", GUIDE_WIDTH + sin(_pulse) * GUIDE_PULSE)

# --- Guide outlines ---------------------------------------------------------------------------------------------------

## Pins a pulsing outline on `node` until unguide() / clear_guides(). Used by the tutorial to point at things.
func guide(node: Node3D) -> void:
	if node == null or not is_instance_valid(node) or _guides.has(node):
		return
	if node == _hover:
		_set_hover(null) # the guide outline takes over
	_guides[node] = _apply(node, _guide_material)

func unguide(node: Node3D) -> void:
	if _guides.has(node):
		_clear(_guides[node], _guide_material)
		_guides.erase(node)

func clear_guides() -> void:
	for node in _guides.keys():
		unguide(node)

func is_guided(node: Node3D) -> bool:
	return _guides.has(node)

# --- Hover ------------------------------------------------------------------------------------------------------------

func _set_hover(target: Node3D) -> void:
	if target != null and _guides.has(target):
		target = null # already carries the guide outline
	if target == _hover:
		return
	_clear(_hover_meshes, _hover_material)
	_hover = target
	if target != null:
		_hover_meshes = _apply(target, _hover_material)
	else:
		_hover_meshes.clear()

## What the mouse is over that the player can interact with right now, or null. Same pickers as the clicks, in click priority:
## loose log / fruit, citizen, stump, tree / bush, then anything else in the "interactable" group.
func _find_hover_target() -> Node3D:
	var player = Globals.player
	var builder = Globals.builder
	if player == null or builder == null or Globals.is_gameplay_input_blocked() or builder.build_mode:
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return null
	var mouse: Vector2 = Globals.aim_position()
	var selector = get_tree().get_first_node_in_group("citizen_selector")
	# With a citizen selected a click sends THEM, so every target is outlined however far it is from the player
	var assigning: bool = selector != null and selector.selected_citizen != null and not Globals.online_client
	# 1. Loose or stockpiled log / fruit / hay: exactly what a click would grab, else (to send a citizen) any loose prop
	var grab: Node3D = player.hovered_prop() if player.has_method("hovered_prop") else null
	if grab != null:
		return grab
	if player.has_method("prop_under_cursor"):
		var prop: Node3D = player.prop_under_cursor(mouse)
		if prop != null and (assigning or Builder.flat_distance(prop.global_position, player.global_position) <= player.GRAB_REACH):
			return prop
	# 2. Citizen (the selected one is already marked by its ring)
	if selector != null:
		var citizen: Node3D = selector.citizen_under_mouse(false)
		if citizen != null and citizen != selector.selected_citizen \
				and Builder.flat_distance(citizen.global_position, player.global_position) <= Builder.PLAYER_WORK_REACH:
			return citizen
	# 3-5. World interactibles (stumps, huts/sites, trees, bushes, hay grass, and anything else in the "interactable"
	# group) only outline when a citizen is selected for assignment.
	if not assigning:
		return null
	# 3. Stump (picked before trees so the trees around it can't claim the ray), 4. building / tree / bush / hay
	var picked: Node3D = builder.pick_stump_node_at(mouse)
	if picked == null:
		picked = _building_under(builder, mouse, selector.selected_citizen)
	if picked == null:
		picked = builder.pick_gatherable_node_at(mouse)
		if picked is Gatherable and picked.is_depleted():
			picked = null
	if picked != null and _can_work_on(picked, player, true):
		return picked
	# 5. Anything else that joined the "interactable" group
	return _interactable_under(camera, mouse, player)

## What a citizen order can target on the grid: a construction site, or (with Alt, to take it apart) a finished home
func _building_under(builder: Node, mouse: Vector2, citizen: Node3D) -> Node3D:
	var site_id: String = builder.pick_site_in_screen(mouse, citizen.global_position, INF)
	if site_id != Builder.NO_ID:
		return builder.outline_target(site_id)
	if not Input.is_key_pressed(KEY_ALT):
		return null
	var point: Variant = builder.pick_world_position(mouse)
	if point == null:
		return null
	var home_id: String = builder.get_structure_at_point(point, 0.0)
	var index: int = builder.get_structure_index(home_id)
	if index < 0 or index >= builder.structures.size() or not builder.can_demolish(home_id) \
			or builder.structures[index].gatherable or builder.structures[index].type != Structure.Type.HOUSE:
		return null
	return builder.outline_target(home_id)

func _interactable_under(camera: Camera3D, mouse: Vector2, player: Node3D) -> Node3D:
	var from := camera.project_ray_origin(mouse)
	var query := PhysicsRayQueryParameters3D.create(from, from + camera.project_ray_normal(mouse) * Builder.PICK_RAY_LENGTH)
	query.exclude = [player.get_rid()]
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	var node: Node = hit.get("collider") as Node
	while node != null:
		if node is Node3D and node.is_in_group("interactable"):
			return node if _can_work_on(node as Node3D, player, false) else null
		node = node.get_parent()
	return null

## Within the entity's own reach (the distance its "[E]" hint shows at) and with something to do right now
func _can_work_on(node: Node3D, player: Node3D, ignore_reach: bool) -> bool:
	if ignore_reach:
		return true
	if node.has_method("can_interact") and not node.can_interact():
		return false
	return not node.has_method("get_reach") or node.global_position.distance_to(player.global_position) <= float(node.get_reach())

# --- Mesh overlay -----------------------------------------------------------------------------------------------------

func _apply(node: Node3D, material: ShaderMaterial) -> Array[MeshInstance3D]:
	var meshes: Array[MeshInstance3D] = []
	for found in node.find_children("*", "MeshInstance3D", true, false):
		var mesh := found as MeshInstance3D
		if mesh.mesh == null or mesh.has_meta(COPY_META):
			continue
		if mesh.layers == 0:
			# Not drawn itself (batched by TreeMultiMeshBatch, or a GridMap stand-in), so an overlay would be invisible too:
			# draw the ring with a temporary child copy instead
			var copy := MeshInstance3D.new()
			copy.set_meta(COPY_META, true)
			copy.mesh = mesh.mesh
			copy.material_override = material
			copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mesh.add_child(copy)
			mesh = copy
		elif mesh.material_overlay == null:
			mesh.material_overlay = material
		else:
			continue
		mesh.set_instance_shader_parameter("outline_center", mesh.get_aabb().get_center()) # ring grows away from the mesh's own middle
		meshes.append(mesh)
	return meshes

func _clear(meshes: Array[MeshInstance3D], material: ShaderMaterial) -> void:
	for mesh in meshes:
		if not is_instance_valid(mesh):
			continue
		if mesh.has_meta(COPY_META):
			if mesh.material_override == material:
				mesh.queue_free()
		elif mesh.material_overlay == material:
			mesh.material_overlay = null
