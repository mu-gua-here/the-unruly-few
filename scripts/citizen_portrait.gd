extends PanelContainer
class_name CitizenPortrait

## A little picture of a citizen for the feedback window: the same tinted capsule the citizens are in the world,
## rendered by its own camera in a SubViewport (see citizen_portrait.tscn). The FeedbackWindow instances one per speech bubble.

@export var body: MeshInstance3D


## citizen_color is the speaker's happiness tint (the same red-to-green as citizen.gd's update_happiness_color), ring_color the bubble's tone colour
func setup(citizen_color: Color, ring_color: Color) -> void:
	var _material := body.material_override as StandardMaterial3D
	if _material != null:
		_material.albedo_color = citizen_color
	var style := get_theme_stylebox("panel") as StyleBoxFlat
	if style != null:
		style.border_color = ring_color
