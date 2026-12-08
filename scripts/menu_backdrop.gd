extends Node3D

## Main-menu backdrop (lives in the SubViewport of scenes/main_menu.tscn): instantiates scenes/main.tscn with all UI,
## player, network, and simulation nodes stripped out before entering the tree so it shows the real island, trees, bushes,
## structures, boats, ocean, and lighting at a fixed pleasant time of day while a camera slowly circles the settlement.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const EXCLUDED_NODES: PackedStringArray = [
	"DayNightCycle",
	"Player",
	"Builder",
	"View",
	"CitizenSelector",
	"LoadingScreen",
	"Network",
	"WaterDebug",
	"PlayerHUD",
	"TimeControl",
	"GameOver",
	"SleepOverlay",
	"BuilderHUD",
	"ShiftLockHUD",
	"NetworkHUD",
	"NameDialog",
	"PauseMenu",
	"PolicyEditor",
	"BuildMenu",
	"MobileHUD",
	"InventoryBar",
	"Innovation",
	"ResearchHUD",
	"ResearchWindow",
	"SaveManager",
	"FpsLayer",
	"IntroCamTransition",
	"IntroStart",
	"AudioStreamPlayer",
]

@export_group("Orbit")
@export var pivot_point := Vector3(-4.0, 5.0, -14.0) ## what the camera circles and looks at (the starting huts)
@export var radius := 30.0
@export var height := 14.0
@export var orbit_speed_deg := 2.5 ## degrees per second
@export var start_angle_deg := 20.0
@export var bob_amount := 0.8 ## gentle vertical drift
@export var bob_speed := 0.2

@onready var _camera := %MenuCamera as Camera3D

var _angle := 0.0
var _time := 0.0


func _ready() -> void:
	var world := MAIN_SCENE.instantiate()
	for node_name in EXCLUDED_NODES:
		var child := world.get_node_or_null(node_name)
		if child != null:
			world.remove_child(child)
			child.free()

	var zones := world.get_node_or_null("Zones") as GridMap
	if zones != null:
		zones.visible = false

	var water := world.get_node_or_null("WaterSurface")
	if water != null:
		water.set("follow_target", _camera)

	add_child(world)
	_angle = Globals.menu_backdrop_angle
	_time = Globals.menu_backdrop_time
	_place_camera()


func _process(delta: float) -> void:
	_time += delta
	_angle += deg_to_rad(orbit_speed_deg) * delta
	Globals.menu_backdrop_angle = _angle
	Globals.menu_backdrop_time = _time
	_place_camera()


func _place_camera() -> void:
	var offset := Vector3(cos(_angle) * radius, height + sin(_time * bob_speed) * bob_amount, sin(_angle) * radius)
	_camera.global_position = pivot_point + offset
	_camera.look_at(pivot_point, Vector3.UP)
