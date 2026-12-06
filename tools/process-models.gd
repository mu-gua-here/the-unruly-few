@tool
extends EditorScenePostImport

const ROW_TOLERANCE := 0.2

# Blender top view: top row is negative Z in Godot.
const TOP_ROW_IS_NEGATIVE_Z := true


func _post_import(scene: Node) -> Object:
	print("\n--- TILE SORTING STARTED ---")

	# Find the scene root
	var target: Node = scene

	_find_scene_target(scene)
	
	if target == null:
		push_error("Root scene", scene, "not found.")
		return
	
	print("Sorting children of: ", scene.get_path_to(target))

	# Collect mesh children
	var meshes: Array[Node3D] = []

	for child in target.get_children():
		if child is Node3D:
			meshes.append(child)
			print(child.name, " | Position: ", child.position)

	print("Found ", meshes.size(), " meshes.")

	# Sort by Z position (top row to bottom row)
	meshes.sort_custom(func(a: Node3D, b: Node3D):
		if TOP_ROW_IS_NEGATIVE_Z:
			return a.position.z < b.position.z
		return a.position.z > b.position.z
	)

	# Group meshes into rows
	var rows: Array = []
	var current_row: Array[Node3D] = []
	var row_z := 0.0

	for mesh in meshes:
		var z := mesh.position.z

		if current_row.is_empty() or abs(z - row_z) <= ROW_TOLERANCE:
			current_row.append(mesh)

			if current_row.size() == 1:
				row_z = z
		else:
			rows.append(current_row)
			current_row = [mesh]
			row_z = z

	if not current_row.is_empty():
		rows.append(current_row)

	# Sort each row from left to right
	var sorted_meshes: Array[Node3D] = []

	for row in rows:
		row.sort_custom(func(a: Node3D, b: Node3D):
			return a.position.x < b.position.x
		)

		sorted_meshes.append_array(row)

	# Reorder scene children
	for i in range(sorted_meshes.size()):
		target.move_child(sorted_meshes[i], i)
		print(i, ": ", sorted_meshes[i].name)

	print("Sorting complete. Generating collisions...")

	# Generate Trimesh StaticBody3D collisions
	var collision_count := 0

	for mesh in sorted_meshes:
		if mesh is MeshInstance3D:
			var mesh_instance := mesh as MeshInstance3D

			if mesh_instance.mesh != null:
				mesh_instance.create_trimesh_collision()
				collision_count += 1
				print("Collision generated: ", mesh_instance.name)
			else:
				push_warning("Mesh has no geometry: " + mesh_instance.name)

		else:
			push_warning("Not a MeshInstance3D: " + mesh.name)

	print("Generated ", collision_count, " Trimesh collisions.")
	print("--- TILE SORTING COMPLETE ---\n")

	return scene

func _find_scene_target(scene: Node) -> Node:
	for child in scene.get_children():
		if child is MeshInstance3D:
			return scene
	
	return null
