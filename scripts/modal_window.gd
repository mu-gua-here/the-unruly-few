extends Node
class_name ModalWindow

## Shared base for full-screen centered modal windows (BuildMenu, FeedbackWindow, PolicyEditor, ResearchWindow).

@onready var _layer: CanvasLayer = %Layer
@onready var _center: Control = $Layer/Center

func is_open() -> bool:
	return _layer.visible

func close() -> void:
	pass

func _update_center_pivot() -> void:
	_center.pivot_offset = _center.size * 0.5

func _view() -> Node:
	return get_tree().get_first_node_in_group("view")

func _close_from_dim() -> void:
	close()

func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_close_from_dim()
