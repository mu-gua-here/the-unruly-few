extends MultiMeshInstance3D
class_name TreeMultiMeshBatch

## Batches visual MeshInstance3D nodes of all child trees into MultiMeshInstance3D draw calls
## while keeping each tree's Physics, Navigation, and Gatherable/Interactable node logic intact.

var ZERO_TRANSFORM := Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)
const INITIAL_CAPACITY := 128

# batch_key (String) -> Dictionary { mmi: MultiMeshInstance3D, mm: MultiMesh, count: int, free_slots: Array[int] }
var _batches: Dictionary = {}
# tree instance_id (int) -> Array[Dictionary { batch: Dictionary, slot: int }]
var _tree_slots: Dictionary = {}
var _batch_nodes: Array[MultiMeshInstance3D] = []

func _ready() -> void:
	# Parent MultiMeshInstance3D acts only as the container; actual batches are child MultiMeshInstance3Ds
	# (one per unique mesh/material_override in the tree scene).
	multimesh = null

	for child in get_children():
		_register_tree(child)

	child_entered_tree.connect(_on_child_entered_tree)

func _on_child_entered_tree(node: Node) -> void:
	if node is MultiMeshInstance3D:
		return
	# Defer so callers (e.g. Builder._regrow_tree / _plant_object) finish setting global_transform after add_child().
	call_deferred("_register_tree", node)

func _register_tree(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return
	if node is MultiMeshInstance3D:
		return
	var tree_id := node.get_instance_id()
	if _tree_slots.has(tree_id):
		return

	var meshes: Array[MeshInstance3D] = []
	_collect_mesh_instances(node, meshes)
	if meshes.is_empty():
		return

	var inv_parent := global_transform.affine_inverse()
	var slots: Array[Dictionary] = []

	for mi in meshes:
		if mi.mesh == null:
			continue
		var batch := _get_or_create_batch(mi)
		var slot := _alloc_slot(batch)
		var xform := (inv_parent * mi.global_transform) if mi.is_visible_in_tree() else ZERO_TRANSFORM
		batch.mm.set_instance_transform(slot, xform)
		mi.layers = 0
		if not mi.visibility_changed.is_connected(_on_mesh_visibility_changed):
			mi.visibility_changed.connect(_on_mesh_visibility_changed.bind(mi, batch, slot, tree_id))
		slots.append({"batch": batch, "slot": slot})

	if slots.is_empty():
		return

	_tree_slots[tree_id] = slots
	if not node.tree_exiting.is_connected(_on_tree_exiting):
		node.tree_exiting.connect(_on_tree_exiting.bind(tree_id))

func _on_mesh_visibility_changed(mi: MeshInstance3D, batch: Dictionary, slot: int, tree_id: int) -> void:
	if not _tree_slots.has(tree_id) or not is_instance_valid(mi) or not mi.is_inside_tree() or not is_instance_valid(batch.mm):
		return
	if slot < 0 or slot >= batch.mm.instance_count:
		return
	var xform := (global_transform.affine_inverse() * mi.global_transform) if mi.is_visible_in_tree() else ZERO_TRANSFORM
	batch.mm.set_instance_transform(slot, xform)

func _on_tree_exiting(tree_id: int) -> void:
	if not _tree_slots.has(tree_id):
		return
	var slots: Array = _tree_slots[tree_id]
	_tree_slots.erase(tree_id)
	for entry in slots:
		var batch: Dictionary = entry.batch
		var slot: int = entry.slot
		if is_instance_valid(batch.mm) and slot >= 0 and slot < batch.mm.instance_count:
			batch.mm.set_instance_transform(slot, ZERO_TRANSFORM)
			batch.free_slots.append(slot)

func _collect_mesh_instances(root: Node, out: Array[MeshInstance3D]) -> void:
	if root is MeshInstance3D:
		out.append(root)
	for child in root.get_children():
		_collect_mesh_instances(child, out)

func _get_or_create_batch(mi: MeshInstance3D) -> Dictionary:
	var mat_id := mi.material_override.get_instance_id() if mi.material_override != null else 0
	var key := "%d|%d" % [mi.mesh.get_instance_id(), mat_id]
	if _batches.has(key):
		return _batches[key]

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mi.mesh
	mm.instance_count = INITIAL_CAPACITY
	for i in range(INITIAL_CAPACITY):
		mm.set_instance_transform(i, ZERO_TRANSFORM)

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Batch_%d" % _batches.size()
	mmi.multimesh = mm
	mmi.material_override = mi.material_override
	mmi.cast_shadow = mi.cast_shadow
	mmi.gi_mode = mi.gi_mode
	mmi.layers = mi.layers

	_batch_nodes.append(mmi)
	add_child(mmi)

	var batch := {
		"mmi": mmi,
		"mm": mm,
		"count": 0,
		"free_slots": [] as Array[int],
	}
	_batches[key] = batch
	return batch

func _alloc_slot(batch: Dictionary) -> int:
	var free_slots: Array[int] = batch.free_slots
	if not free_slots.is_empty():
		return free_slots.pop_back()

	var mm: MultiMesh = batch.mm
	var slot: int = batch.count
	batch.count = slot + 1

	if batch.count > mm.instance_count:
		var old_cap := mm.instance_count
		var new_cap := maxi(INITIAL_CAPACITY, old_cap * 2)
		var saved: Array[Transform3D] = []
		saved.resize(old_cap)
		for i in range(old_cap):
			saved[i] = mm.get_instance_transform(i)
		mm.instance_count = new_cap
		for i in range(old_cap):
			mm.set_instance_transform(i, saved[i])
		for i in range(old_cap, new_cap):
			mm.set_instance_transform(i, ZERO_TRANSFORM)

	return slot
