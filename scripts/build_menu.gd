extends Node
class_name BuildMenu

## Build menu (B): two tabs — Buildings (crisp 3D icon grid, rotating preview, icon-based Materials/Placement/Stats) and Zones.
## Number keys 1 and 2 switch tabs while open (unless typing in a text box). Closes with B, Esc, pause key, or clicking outside.

const PAUSE_ACTION := &"pause_menu"
const TOGGLE_ACTION := &"build_toggle"
const EDITOR_SCALE := 0.75
const REFRESH_EVERY := 0.5
const PREVIEW_SPIN_SPEED := 0.8

const BUILDINGS_SUBTITLE := "Pick a structure to enter quick placement (or press B in-world to toggle quick placement)."
const ZONES_SUBTITLE := "Zones are named areas of the settlement. Pick one and select tiles in the world, or press Y anytime in-world."

const BAR_ARABILITY := Color(0.37, 0.83, 0.37, 1.0)
const BAR_SOLIDITY := Color(0.95, 0.76, 0.25, 1.0)
const BAR_CALMNESS := Color(0.35, 0.62, 0.95, 1.0)
const CHIP_ENERGY := Color(0.95, 0.76, 0.25, 1.0)
const CHIP_DEMOLISH := Color(0.88, 0.32, 0.32, 1.0)
const CHIP_GOOD := Color(0.37, 0.83, 0.37, 1.0)

const ICON_WOOD := "res://sprites/log-icon.png"
const ICON_FOOD := "res://sprites/fruit.png"
const ICON_HAY := "res://sprites/hay-icon.svg"
const ICON_ENERGY := "res://sprites/hud_energy.svg"
const ICON_POP := "res://sprites/hud_population.svg"
const ICON_HAPPINESS := "res://sprites/hud_happiness.svg"
const ICON_RESEARCH := "res://scenes/ui/research_icon.svg"

@onready var _layer: CanvasLayer = %Layer
@onready var _dim: ColorRect = %Dim
@onready var _center: Control = $Layer/Center
@onready var _title: Label = %Title
@onready var _subtitle: Label = %Subtitle
@onready var _close_button: Button = %CloseButton
@onready var _tabs: TabContainer = %Tabs
@onready var _buildings_tab: HBoxContainer = %Buildings
@onready var _building_grid: GridContainer = %BuildingGrid
@onready var _building_name: Label = %BuildingName
@onready var _preview_texture: TextureRect = %PreviewTexture
@onready var _preview_viewport: SubViewport = %PreviewViewport
@onready var _preview_camera: Camera3D = %PreviewCamera
@onready var _preview_pivot: Node3D = %PreviewPivot
@onready var _preview_mesh: MeshInstance3D = %PreviewMesh
@onready var _locked_preview_label: Label = %LockedPreviewLabel
@onready var _materials_header: Label = %MaterialsHeader
@onready var _materials_flow: HFlowContainer = %MaterialsFlow
@onready var _placement_header: Label = %PlacementHeader
@onready var _placement_diagram: Control = %PlacementDiagram
@onready var _placement_caption: Label = %PlacementCaption
@onready var _placement_bars: VBoxContainer = %PlacementBars
@onready var _stats_header: Label = %StatsHeader
@onready var _stats_grid: GridContainer = %StatsGrid
@onready var _place_button: Button = %PlaceButton
@onready var _demolish_button: Button = %DemolishButton
@onready var _zone_tab: ZonePolicyTab = %Zones

var _prev_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _was_shift_locked := false
var _selected_index := 0
var _refresh_timer := 0.0
var _card_buttons: Array[Button] = []


func _ready() -> void:
	add_to_group("build_menu")
	add_to_group("gameplay_input_blocker")
	_layer.visible = false
	_center.scale = Vector2.ONE * EDITOR_SCALE
	_center.resized.connect(_update_center_pivot)
	_update_center_pivot.call_deferred()
	_preview_texture.texture = _preview_viewport.get_texture()

	PolicyCatalog.tint(_title, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_building_name, PolicyCatalog.COLOR_NAME)
	PolicyCatalog.tint(_materials_header, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_placement_header, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_stats_header, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_place_button, PolicyCatalog.COLOR_GOOD)
	PolicyCatalog.tint(_demolish_button, PolicyCatalog.COLOR_NO)

	_dim.gui_input.connect(_on_dim_gui_input)
	_close_button.pressed.connect(close)
	_tabs.tab_changed.connect(_on_tab_changed)
	_place_button.pressed.connect(_on_place_pressed)
	_demolish_button.pressed.connect(_on_demolish_pressed)
	_zone_tab.pick_requested.connect(_on_zone_pick_requested)
	_placement_diagram.draw.connect(_draw_placement_diagram)


func _update_center_pivot() -> void:
	_center.pivot_offset = _center.size * 0.5


func _view() -> Node:
	return get_tree().get_first_node_in_group("view")


func is_open() -> bool:
	return _layer.visible


func open() -> void:
	if is_open():
		return
	for blocker in get_tree().get_nodes_in_group("gameplay_input_blocker"):
		if blocker != self and blocker.has_method("is_open") and bool(blocker.call("is_open")):
			return
	_prev_mouse_mode = Input.mouse_mode
	var view := _view()
	_was_shift_locked = view != null and bool(view.get("shift_locked"))
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var builder := Globals.builder as Builder
	if builder != null:
		_selected_index = clampi(builder.index, 0, maxi(builder._hotbar_count - 1, 0))
	_zone_tab.set_read_only(Globals.online_client)
	_rebuild_buildings()
	_layer.visible = true
	_set_paused(true)
	_on_tab_changed(_tabs.current_tab)
	_refresh_timer = REFRESH_EVERY


func close() -> void:
	if not is_open():
		return
	_zone_tab.set_active(false)
	_layer.visible = false
	_set_paused(false)
	var view := _view()
	if _was_shift_locked and view != null and view.has_method("set_shift_lock"):
		view.call("set_shift_lock", true)
	else:
		Input.mouse_mode = _prev_mouse_mode


func toggle() -> void:
	if is_open():
		close()
	elif not get_tree().paused and not Globals.is_gameplay_input_blocked():
		open()


func _set_paused(_on: bool) -> void:
	pass # menus disable gameplay input without pausing player/world physics


func _on_tab_changed(_index: int) -> void:
	var current := _tabs.get_current_tab_control()
	_zone_tab.set_active(is_open() and current == _zone_tab)
	if current == _zone_tab:
		_subtitle.text = ZONES_SUBTITLE
	else:
		_subtitle.text = BUILDINGS_SUBTITLE
		_rebuild_buildings()


func _on_zone_pick_requested(zone: int) -> void:
	close()
	var builder := Globals.builder as Builder
	if builder != null:
		builder.begin_zone_edit(zone)


func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		close()


func _input(event: InputEvent) -> void:
	if not is_open() or not event is InputEventKey or not event.pressed or event.echo:
		return
	var focus_owner := get_viewport().gui_get_focus_owner()
	var typing := focus_owner is LineEdit or focus_owner is TextEdit
	if not typing:
		var tab_idx := _tab_index_for_key(event as InputEventKey)
		if tab_idx >= 0 and tab_idx < _tabs.get_tab_count():
			_tabs.current_tab = tab_idx
			get_viewport().set_input_as_handled()
			return
		if _tabs.get_current_tab_control() == _buildings_tab and event.is_action_pressed("ui_accept"):
			_on_place_pressed()
			get_viewport().set_input_as_handled()
			return
	var key := event as InputEventKey
	var is_e := key.keycode == KEY_E and not key.alt_pressed and not key.ctrl_pressed and not key.meta_pressed
	if event.is_action_pressed("ui_cancel") or (not typing and (event.is_action_pressed(PAUSE_ACTION) or event.is_action_pressed(TOGGLE_ACTION) or is_e)):
		close()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if is_open():
		get_viewport().set_input_as_handled()
		return
	if not event is InputEventKey or not event.pressed or event.echo or not event.is_action_pressed(TOGGLE_ACTION):
		return
	var builder := Globals.builder as Builder
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		return
	if get_tree().paused or Globals.is_gameplay_input_blocked():
		return
	get_viewport().set_input_as_handled()
	open()


func _process(delta: float) -> void:
	if not is_open():
		return
	if _tabs.get_current_tab_control() == _buildings_tab and _preview_mesh.visible:
		_preview_pivot.rotate_y(delta * PREVIEW_SPIN_SPEED)
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = REFRESH_EVERY
	_zone_tab.refresh_counts()
	if _tabs.get_current_tab_control() == _buildings_tab:
		_update_building_details()


func _tab_index_for_key(event: InputEventKey) -> int:
	if event.alt_pressed or event.ctrl_pressed or event.meta_pressed:
		return -1
	match event.keycode:
		KEY_1, KEY_KP_1:
			return 0
		KEY_2, KEY_KP_2:
			return 1
	return -1


func _rebuild_buildings() -> void:
	for child in _building_grid.get_children():
		child.queue_free()
	_card_buttons.clear()
	var builder := Globals.builder as Builder
	if builder == null or builder._hotbar_count <= 0:
		_building_name.text = "No structures available"
		_preview_mesh.mesh = null
		_preview_mesh.visible = false
		_locked_preview_label.visible = false
		_clear_container(_materials_flow)
		_clear_container(_placement_bars)
		_clear_container(_stats_grid)
		_place_button.disabled = true
		return
	for i in builder._hotbar_count:
		var structure: Structure = builder.structures[i]
		var unlocked := builder.is_unlocked(i)
		var preview_mesh := _preview_mesh_for(builder, i)
		var btn := _make_building_card(structure, unlocked, preview_mesh)
		btn.pressed.connect(_on_card_pressed.bind(i))
		_building_grid.add_child(btn)
		_card_buttons.append(btn)
	_selected_index = clampi(_selected_index, 0, builder._hotbar_count - 1)
	_sync_card_selection()
	_update_preview()
	_update_building_details()


## Builds a 118x118 card with a crisp 512x512 4x-MSAA 3D SubViewport thumbnail displayed in a TextureRect
func _preview_mesh_for(builder: Builder, structure_index: int) -> Mesh:
	if builder == null or structure_index < 0 or structure_index >= builder.structures.size():
		return null
	var structure := builder.structures[structure_index]
	if structure.scene != null:
		return builder.get_scene_preview_mesh(structure.scene)
	var lib: MeshLibrary = builder.world.mesh_library if builder.world != null else null
	var item_id := builder._item_ids[structure_index] if structure_index < builder._item_ids.size() else GridMap.INVALID_CELL_ITEM
	if lib == null or item_id == GridMap.INVALID_CELL_ITEM:
		return null
	return lib.get_item_mesh(item_id)


func _make_building_card(structure: Structure, unlocked: bool, preview_mesh: Mesh) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(118, 118)
	btn.toggle_mode = true
	btn.focus_mode = Control.FOCUS_NONE

	var vbox := VBoxContainer.new()
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	vbox.offset_left = 6
	vbox.offset_top = 6
	vbox.offset_right = -6
	vbox.offset_bottom = -6
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 2)
	btn.add_child(vbox)

	if unlocked and (structure.icon != null or preview_mesh != null):
		var tex_rect := TextureRect.new()
		tex_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
		tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex_rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if structure.icon != null:
			tex_rect.texture = structure.icon
		else:
			var vp := make_mesh_viewport(preview_mesh)
			tex_rect.add_child(vp)
			tex_rect.texture = vp.get_texture()
		vbox.add_child(tex_rect)
	else:
		var q := Label.new()
		q.text = "?"
		q.size_flags_vertical = Control.SIZE_EXPAND_FILL
		q.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		q.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		q.add_theme_font_size_override("font_size", 42)
		q.add_theme_color_override("font_color", PolicyCatalog.COLOR_MUTED)
		q.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(q)

	var name_lbl := Label.new()
	name_lbl.text = structure.get_display_name().capitalize() if unlocked else "?"
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.clip_text = true
	name_lbl.add_theme_font_size_override("font_size", 15)
	name_lbl.add_theme_color_override("font_color", PolicyCatalog.COLOR_NAME if unlocked else PolicyCatalog.COLOR_MUTED)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(name_lbl)
	if not unlocked:
		btn.modulate = Color(0.8, 0.8, 0.85, 0.85)
	return btn


## Creates an offscreen 3D SubViewport that renders `mesh` once with transparent background and 4x MSAA.
static func make_mesh_viewport(mesh: Mesh, size_px: int = 512, distance_scale: float = 1.0) -> SubViewport:
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.handle_input_locally = false
	vp.msaa_3d = Viewport.MSAA_4X
	vp.size = Vector2i(size_px, size_px)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0, 0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.88, 0.9, 0.96, 1)
	e.ambient_light_energy = 0.9
	env.environment = e
	vp.add_child(env)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-45, 35, 0)
	light.light_energy = 1.4
	vp.add_child(light)
	var mesh_node := MeshInstance3D.new()
	mesh_node.mesh = mesh
	var aabb := mesh.get_aabb()
	mesh_node.position = -(aabb.position + aabb.size * 0.5)
	vp.add_child(mesh_node)
	var cam := Camera3D.new()
	var radius := maxf(aabb.size.length() * 0.5, 0.5)
	vp.add_child(cam)
	cam.look_at_from_position(Vector3(radius * 1.6, radius * 1.1, radius * 1.9) * distance_scale, Vector3.ZERO, Vector3.UP)
	return vp


func _sync_card_selection() -> void:
	for i in _card_buttons.size():
		_card_buttons[i].set_pressed_no_signal(i == _selected_index)


func _on_card_pressed(index: int) -> void:
	if _selected_index == index:
		_on_place_pressed()
		return
	_selected_index = index
	_sync_card_selection()
	_update_preview()
	_update_building_details()


func _update_preview() -> void:
	var builder := Globals.builder as Builder
	if builder == null or _selected_index < 0 or _selected_index >= builder._hotbar_count:
		_preview_mesh.mesh = null
		_preview_mesh.visible = false
		_locked_preview_label.visible = false
		return
	var unlocked := builder.is_unlocked(_selected_index)
	if not unlocked:
		_preview_mesh.mesh = null
		_preview_mesh.visible = false
		_locked_preview_label.visible = true
		return
	_locked_preview_label.visible = false
	var mesh := _preview_mesh_for(builder, _selected_index)
	if mesh == null:
		_preview_mesh.mesh = null
		_preview_mesh.visible = false
		return
	_preview_mesh.mesh = mesh
	_preview_mesh.visible = mesh != null
	_preview_pivot.rotation = Vector3.ZERO
	if mesh != null:
		var aabb := mesh.get_aabb()
		var center := aabb.position + aabb.size * 0.5
		_preview_mesh.position = -center
		var radius := maxf(aabb.size.length() * 0.5, 0.5)
		_preview_camera.position = Vector3(0.0, radius * 0.85, radius * 2.4)
		_preview_camera.look_at(Vector3.ZERO, Vector3.UP)


func _update_building_details() -> void:
	var builder := Globals.builder as Builder
	if builder == null or _selected_index < 0 or _selected_index >= builder._hotbar_count:
		_place_button.disabled = true
		return
	var structure: Structure = builder.structures[_selected_index]
	var unlocked := builder.is_unlocked(_selected_index)
	_building_name.text = structure.get_display_name().capitalize() if unlocked else "Locked (?)"

	# --- Materials section ---
	_clear_container(_materials_flow)
	if not unlocked:
		_materials_flow.add_child(_make_stat_chip(ICON_RESEARCH, builder._unlock_text(structure), PolicyCatalog.COLOR_WARN))
	if not structure.build_cost.is_empty():
		for key in structure.build_cost.keys():
			var needed: int = structure.build_cost[key]
			var have: int = int(builder.map.stockpile.get(key, 0)) if builder.map != null else 0
			var color := PolicyCatalog.COLOR_GOOD if have >= needed else PolicyCatalog.COLOR_NO
			var icon_path := _icon_for_resource(String(key))
			_materials_flow.add_child(_make_stat_chip(icon_path, "%d / %d" % [have, needed], color))
	else:
		_materials_flow.add_child(_make_stat_chip("", "Free" if not structure.gatherable else "Plant", PolicyCatalog.COLOR_GOOD))

	# --- Placement section: graphic + 3 round 0.0-1.0 bars ---
	_placement_diagram.queue_redraw()
	_placement_caption.text = "Land  •  <= %d tiles" % Builder.BUILD_RANGE_CELLS
	_clear_container(_placement_bars)
	_placement_bars.add_child(_make_round_bar("Arability", structure.min_arability, BAR_ARABILITY, "Minimum tile arability required (0.0 - 1.0)"))
	_placement_bars.add_child(_make_round_bar("Solidity", structure.min_solidity, BAR_SOLIDITY, "Minimum tile solidity required (0.0 - 1.0)"))
	_placement_bars.add_child(_make_round_bar("Calmness", structure.min_calmness, BAR_CALMNESS, "Minimum tile calmness required (0.0 - 1.0)"))

	# --- Stats section: 2-column icon + minimal text chips ---
	_clear_container(_stats_grid)
	if structure.gatherable:
		_stats_grid.add_child(_make_stat_chip(_icon_for_resource(structure.resource_type), structure.resource_type.capitalize(), BAR_CALMNESS))
		_stats_grid.add_child(_make_stat_chip(ICON_ENERGY, "%.1fs • %.1f/s" % [structure.gather_time, structure.energy_required], CHIP_ENERGY))
	else:
		if (structure.type == Structure.Type.HOUSE or structure.type == Structure.Type.SHOP) and structure.residential_floors > 0:
			_stats_grid.add_child(_make_stat_chip(ICON_POP, "%d floor%s (2-6)" % [structure.residential_floors, "" if structure.residential_floors == 1 else "s"], BAR_CALMNESS))
		elif structure.type == Structure.Type.WORKPLACE:
			_stats_grid.add_child(_make_stat_chip(ICON_POP, "%s (%d)" % [structure.get_job_title(), structure.capacity], BAR_CALMNESS))
		if structure.happiness_bonus > 0.0:
			_stats_grid.add_child(_make_stat_chip(ICON_HAPPINESS, "+%d" % roundi(structure.happiness_bonus), CHIP_GOOD))
		var build_energy := structure.build_time * structure.build_energy_required
		_stats_grid.add_child(_make_stat_chip(ICON_ENERGY, "Build %.0fs • %.0f" % [structure.build_time, build_energy], CHIP_ENERGY))
		_stats_grid.add_child(_make_stat_chip(ICON_ENERGY, "Demolish %.0fs • %.0f" % [structure.demolish_time, structure.demolish_time], CHIP_DEMOLISH))

	_place_button.disabled = not unlocked


func _icon_for_resource(resource_type: String) -> String:
	match resource_type:
		"wood":
			return ICON_WOOD
		"food":
			return ICON_FOOD
		"hay":
			return ICON_HAY
	return ICON_WOOD


func _make_stat_chip(icon_path: String, label_text: String, accent: Color) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.05, 0.07, 0.78)
	sb.border_color = accent * Color(1, 1, 1, 0.65)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 5
	sb.content_margin_bottom = 5
	panel.add_theme_stylebox_override("panel", sb)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 6)
	panel.add_child(hbox)

	if icon_path != "":
		var tex := load(icon_path) as Texture2D
		if tex != null:
			var icon := TextureRect.new()
			icon.texture = tex
			icon.custom_minimum_size = Vector2(20, 20)
			icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			if icon_path.ends_with(".svg"):
				icon.modulate = accent
			hbox.add_child(icon)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.add_theme_font_size_override("font_size", 16)
	lbl.add_theme_color_override("font_color", accent)
	hbox.add_child(lbl)
	return panel


func _make_round_bar(stat_name: String, min_req: float, color: Color, tip: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.tooltip_text = tip

	var name_lbl := Label.new()
	name_lbl.text = stat_name
	name_lbl.custom_minimum_size = Vector2(82, 0)
	name_lbl.add_theme_font_size_override("font_size", 15)
	name_lbl.add_theme_color_override("font_color", color)
	row.add_child(name_lbl)

	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(0, 14)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = min_req
	bar.show_percentage = false

	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.05, 0.05, 0.07, 0.82)
	bg.border_color = Color(1, 1, 1, 0.2)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(7)
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	fill.set_corner_radius_all(7)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
	row.add_child(bar)

	var range_lbl := Label.new()
	range_lbl.text = "%.1f+" % min_req if min_req > 0.0 else "0.0"
	range_lbl.custom_minimum_size = Vector2(48, 0)
	range_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	range_lbl.add_theme_font_size_override("font_size", 14)
	range_lbl.add_theme_color_override("font_color", color)
	row.add_child(range_lbl)
	return row


func _draw_placement_diagram() -> void:
	var size := _placement_diagram.size
	var cell := floorf(minf(size.x, size.y) / 3.0) - 2.0
	var gap := 2.0
	var origin := (size - Vector2.ONE * (cell * 3.0 + gap * 2.0)) * 0.5
	for gy in 3:
		for gx in 3:
			var rect := Rect2(origin + Vector2(gx * (cell + gap), gy * (cell + gap)), Vector2(cell, cell))
			var is_center := gx == 1 and gy == 1
			var is_water := gy == 2 and gx == 2
			var is_blocked := gy == 0 and gx == 0
			var bg := Color("4f8a5b") if is_center else (Color("2b5b84") if is_water else (Color("8a3b3b") if is_blocked else Color("3c5944")))
			_placement_diagram.draw_rect(rect, bg, true)
			_placement_diagram.draw_rect(rect, Color(0, 0, 0, 0.45), false, 1.0)
			if is_center:
				var c := rect.get_center()
				var s := cell * 0.28
				_placement_diagram.draw_rect(Rect2(c - Vector2(s, s * 0.5), Vector2(s * 2.0, s * 1.4)), Color(0.95, 0.9, 0.72), true)
				_placement_diagram.draw_colored_polygon(PackedVector2Array([c + Vector2(-s * 1.2, -s * 0.5), c + Vector2(0, -s * 1.4), c + Vector2(s * 1.2, -s * 0.5)]), Color(0.85, 0.45, 0.3))


func _clear_container(container: Control) -> void:
	for child in container.get_children():
		child.queue_free()


func _on_place_pressed() -> void:
	var builder := Globals.builder as Builder
	if builder == null or not builder.is_unlocked(_selected_index):
		return
	builder.select_structure(_selected_index)
	close()
	builder.enter_quick_build()


func _on_demolish_pressed() -> void:
	var builder := Globals.builder as Builder
	if builder == null:
		return
	close()
	builder.enter_demolish_mode()
