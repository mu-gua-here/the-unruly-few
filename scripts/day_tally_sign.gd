extends Node3D
class_name DayTallySign

## Wooden tally board beside the NoticeBoard that records the number of in-game days passed
## using carved scratch marks (groups of 5: four vertical strokes crossed by a diagonal slash).

const BASE_COLS := 3 # tally groups (15 days) per row at default scale
const BASE_ROWS := 4 # up to 60 days before scaling down
const BOARD_INNER_W := 0.86
const BOARD_INNER_H := 0.78
const BOARD_Z_OFFSET := 0.054

@onready var _front_marks: Node3D = $FrontMarks
@onready var _back_marks: Node3D = $BackMarks

var _last_days := -1
var _scratch_mat: StandardMaterial3D


func _ready() -> void:
	_scratch_mat = StandardMaterial3D.new()
	_scratch_mat.albedo_color = Color(0.86, 0.78, 0.62, 1.0)
	_scratch_mat.roughness = 0.9
	_refresh(0)


func _process(_delta: float) -> void:
	var days := maxi(floori(Globals.game_days()), 0)
	if days != _last_days:
		_refresh(days)


func _refresh(days: int) -> void:
	_last_days = days
	_rebuild_face(_front_marks, days, 1.0)
	_rebuild_face(_back_marks, days, -1.0)


func _rebuild_face(root: Node3D, days: int, facing_sign: float) -> void:
	if root == null:
		return
	for child in root.get_children():
		child.queue_free()
	if days <= 0:
		return

	var groups := ceili(float(days) / 5.0)
	var cols := BASE_COLS
	var rows := BASE_ROWS
	while groups > cols * rows:
		cols += 1
		rows = ceili(float(cols) * 1.25)

	var cell_w := BOARD_INNER_W / float(cols)
	var cell_h := BOARD_INNER_H / float(rows)
	var scale_f := minf(cell_w / 0.26, cell_h / 0.18)
	var stroke_h := 0.13 * scale_f
	var stroke_w := maxf(0.014 * scale_f, 0.006)
	var stroke_d := 0.008
	var stroke_spacing := 0.042 * scale_f
	var slash_len := 0.20 * scale_f

	var v_mesh := BoxMesh.new()
	v_mesh.size = Vector3(stroke_w, stroke_h, stroke_d)
	v_mesh.material = _scratch_mat

	var s_mesh := BoxMesh.new()
	s_mesh.size = Vector3(slash_len, stroke_w, stroke_d)
	s_mesh.material = _scratch_mat

	var rng := RandomNumberGenerator.new()
	rng.seed = 4201

	for g in range(groups):
		var col := g % cols
		@warning_ignore("integer_division")
		var row := g / cols
		var count_in_group := mini(5, days - g * 5)

		var gx := (-BOARD_INNER_W * 0.5 + cell_w * (float(col) + 0.5)) * facing_sign
		var gy := BOARD_INNER_H * 0.5 - cell_h * (float(row) + 0.5)

		var verticals := mini(count_in_group, 4)
		for i in range(verticals):
			var mark := MeshInstance3D.new()
			mark.mesh = v_mesh
			var offset_x := (float(i) - 1.5) * stroke_spacing * facing_sign
			var jitter_x := rng.randf_range(-0.004, 0.004) * scale_f
			var jitter_y := rng.randf_range(-0.006, 0.006) * scale_f
			var tilt := rng.randf_range(-0.08, 0.08)
			mark.position = Vector3(gx + offset_x + jitter_x, gy + jitter_y, BOARD_Z_OFFSET * facing_sign)
			mark.rotation.z = tilt
			mark.scale.y = rng.randf_range(0.9, 1.1)
			root.add_child(mark)

		if count_in_group == 5:
			var slash := MeshInstance3D.new()
			slash.mesh = s_mesh
			slash.position = Vector3(gx, gy, (BOARD_Z_OFFSET + 0.003) * facing_sign)
			slash.rotation.z = (0.58 + rng.randf_range(-0.06, 0.06)) * facing_sign
			root.add_child(slash)
