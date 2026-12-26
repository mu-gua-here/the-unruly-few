extends Node

## Pause menu (Esc or M): resume, save / load, quit to menu, plus settings for audio, graphics and the interface.
## The UI itself is the PauseMenu node in main.tscn (edit it in the editor); this script only wires it up and applies the
## settings. Settings are saved to user://settings.cfg and re-applied every time the scene starts.
##
## Clicking the dimmed area outside the panel goes back one page (settings -> main page -> resume).
## Online the world keeps running on the server, so the menu doesn't pause the tree there.

const SETTINGS_PATH := "user://settings.cfg"
const PAUSE_ACTION := &"pause_menu" # project.godot input map

enum Quality { LOW, MEDIUM, HIGH, ULTRA }

const QUALITY_NAMES := ["Low", "Medium", "High", "Ultra"]
const DEFAULT_QUALITY := Quality.HIGH
const DEFAULT_FPS := 60
const FAR_MARGIN := 1.15 # the low preset puts the camera far plane this much past the end of the fog
const PREVIEW_SOUND := "sounds/toggle.ogg" # played when you let go of a volume slider
const PREVIEW_VOLUME_DB := -20.0
## The UI is always drawn at this fraction of the window's base size; the UI scale setting multiplies on top of it, so the
## slider reads 1.00x at the default look (applied content_scale_factor = slider * UI_BASE_SCALE)
const UI_BASE_SCALE := 0.85

# Auto quality: after every change it waits AUTO_SETTLE (shaders / buffers hitch), then averages the frame rate over
# AUTO_WINDOW seconds; below AUTO_LOW_RATIO of the FPS cap it drops one preset. It never goes back up on its own (that would
# oscillate), so picking Auto again re-runs the search from the best preset.
const AUTO_SETTLE := 1.5
const AUTO_WINDOW := 3.0
const AUTO_LOW_RATIO := 0.85

## shadows: sun shadows on/off. scale: 3D render resolution. shadow_mode: PSSM splits (left alone when shadows are off).
## lod: Viewport.mesh_lod_threshold (higher = simpler meshes sooner). fog_scale: < 1 pulls the fog in and the camera far plane
## with it, so the shorter view distance is hidden by fog. fog_density: minimum fog opacity (1 = fully opaque at the fog's far
## end). msaa: anti-aliasing of 3D geometry. atlas: directional shadow atlas size (0 = the project setting). soft: shadow filter
## quality (-1 = the project setting). fancy: SSAO + volumetric fog instead of depth fog, reflective ocean (Forward+ only).
## glow: bloom/glow in the Environment. clouds: the cloud layer in the sky and mirrored in the ocean (cheap, so High has them too).
const PRESETS := {
	Quality.LOW: {
		"shadows": false, "scale": 0.5, "lod": 4.0, "fog_scale": 0.5, "fog_density": 1.0,
		"msaa": Viewport.MSAA_DISABLED, "atlas": 0, "soft": -1, "fancy": false, "glow": false, "clouds": false,
	},
	Quality.MEDIUM: {
		"shadows": true, "scale": 0.75, "shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "lod": 1.0,
		"fog_scale": 1.0, "fog_density": 0.0, "msaa": Viewport.MSAA_DISABLED, "atlas": 0, "soft": -1, "fancy": false, "glow": false, "clouds": false,
	},
	Quality.HIGH: {
		"shadows": true, "scale": 1.0, "shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "lod": 1.0,
		"fog_scale": 1.0, "fog_density": 0.0, "msaa": Viewport.MSAA_2X, "atlas": 2048, "soft": RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, "fancy": false, "glow": true, "clouds": true,
	},
	Quality.ULTRA: {
		"shadows": true, "scale": 1.0, "shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "lod": 1.0,
		"fog_scale": 1.0, "fog_density": 0.0, "msaa": Viewport.MSAA_2X, "atlas": 4096,
		"soft": RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, "fancy": true, "glow": true, "clouds": true,
	},
}

const QUALITY_INFO := {
	Quality.LOW: "No shadows, 0.5x resolution, low model detail and a short view distance hidden by fog.",
	Quality.MEDIUM: "Shadows with 2 splits, 0.75x resolution, default model detail and view distance.",
	Quality.HIGH: "Shadows with 2 splits, full resolution, anti-aliasing on scene geometry, and clouds in the sky and on the water.",
	Quality.ULTRA: "Everything in High, plus 4-split high-resolution shadows, water reflections, ambient occlusion and volumetric fog with light shafts instead of depth fog. Native builds only.",
}
const AUTO_INFO := "Starts at the best preset this device supports and steps down whenever the frame rate stays below %d%% of the FPS cap. Right now: %s."

## Keybinds tab: [display label, StringName action] — each action can be rebound and is saved under [keybinds] in settings.cfg
const REBIND_ROWS := [
	["Move forward", &"ui_up"],
	["Move left", &"ui_left"],
	["Move back", &"ui_down"],
	["Move right", &"ui_right"],
	["Jump / swim up", &"player_jump"],
	["Swim down", &"descend"],
	["Run", &"run"],
	["Lock / free pointer", &"shift_lock"],
	["Toggle 1st / 3rd person POV", &"toggle_pov"],
	["Orbit camera left", &"camera_left"],
	["Orbit camera right", &"camera_right"],
	["Orbit camera up", &"camera_forward"],
	["Orbit camera down", &"camera_back"],
	["Zoom in (key)", &"zoom_in_hold"],
	["Zoom out (key)", &"zoom_out_hold"],
	["Drop carried item", &"drop"],
	["Drop all carried items", &"drop_all_display"],
	["Attack", &"attack"],
	["Destroy / damage (huts, bushes, entities)", &"destroy"],
	["Light torch / ignite (hold)", &"ignite"],
	["Sleep in shelter / put out fire", &"grab"],
	["Sleep", &"sleep"],
	["Build menu", &"build_toggle"],
	["Build mode on / off (Esc also leaves)", &"quick_build"],
	["Toggle zone paint", &"zone_edit"],
	["Demolish mode", &"demolish"],
	["Rotate building", &"rotate"],
	["Hotbar slot 1", &"selection_0"],
	["Hotbar slot 2", &"selection_1"],
	["Hotbar slot 3", &"selection_2"],
	["Hotbar slot 4", &"selection_3"],
	["Hotbar slot 5", &"selection_4"],
	["Hotbar slot 6", &"selection_5"],
	["Hotbar slot 7", &"selection_6"],
	["Hotbar slot 8", &"selection_7"],
	["Hotbar slot 9", &"selection_8"],
	["Hotbar slot 0", &"selection_9"],
	["Previous hotbar page", &"hotbar_page_prev"],
	["Next hotbar page", &"hotbar_page_next"],
	["Open research", &"open_research"],
	["Open policy editor", &"open_policy_editor"],
	["Show / hide clock", &"toggle_clock"],
	["Game speed slower", &"time_slower"],
	["Game speed normal", &"time_normal"],
	["Game speed faster", &"time_faster"],
	["Quick save", &"save"],
	["Quick load", &"load"],
	["Pause menu", &"pause_menu"],
]
const DEFAULT_KEYBINDS_HINT := "Click a button to rebind (Esc cancels)"
const SETTINGS_TABS_DEFAULT_HEIGHT := 340.0
const SETTINGS_TABS_KEYBINDS_HEIGHT := 580.0

const TUTORIAL_CARDS := [
	{
		"title": "Give your people a purpose",
		"text": "Left-click a citizen to select them, then click a tree, fruit bush or building site to send them there. Need a hand yourself? Hold left-click to gather fruit, chop, or help build.",
	},
	{
		"title": "Claim a patch of ground",
		"text": "Press [b]J[/b] for the Build Menu (Buildings & Zones), [b]B[/b] for quick placement, or [b]Y[/b] to paint zones. Use [b]1–0[/b] for the hotbar, [b]X[/b] (in build mode) to demolish, and [b]Esc[/b] to leave.",
	},
	{
		"title": "Take in the whole valley",
		"text": "Drag with the right or middle mouse button to orbit; left-drag empty ground works too. Scroll to zoom. Press [b]N[/b] to rotate a selected building.",
	},
	{
		"title": "Look after yourself",
		"text": "Carry fruit, then hold [b]C[/b] to eat. Hold [b]U[/b] (anytime at night, or under 80% energy) to sleep - time races ahead until you get up or something hurts you. Playing offline? Use the game-speed keys to set your own pace.",
	},
]

@export var sun: DirectionalLight3D
@export var camera: Camera3D
@export var view: Node3D
@export var save_manager: Node
## Dialogs that must not be covered by this menu (the pause key does nothing while one is showing)
@export var name_dialog: CanvasLayer
@export var save_dialog: CanvasLayer

@onready var _menu: CanvasLayer = %MenuLayer
@onready var _tutorial_layer: CanvasLayer = %TutorialLayer
@onready var _tutorial_step_label: Label = %TutorialStep
@onready var _tutorial_title: Label = %TutorialTitle
@onready var _tutorial_text: RichTextLabel = %TutorialText
@onready var _tutorial_back: Button = %TutorialBack
@onready var _tutorial_next: Button = %TutorialNext
@onready var _center: Control = %Center
@onready var _main_page: Control = %MainPage
@onready var _settings_page: Control = %SettingsPage
@onready var _slots_page: Control = %SlotsPage
@onready var _slots_title: Label = %SlotsTitle
@onready var _slot_buttons: Array[Button] = [%Slot1, %Slot2, %Slot3, %Slot4, %Slot5]
@onready var _fps_label: Label = %FpsLabel
@onready var _load_button: Button = %LoadButton
@onready var _save_button: Button = %SaveButton
@onready var _quit_button: Button = %QuitButton
@onready var _quality_info: Label = %QualityInfo
@onready var _quality_auto: Button = %QualityAuto
@onready var _keybinds_list: VBoxContainer = %KeybindsList
@onready var _keybinds_hint: Label = %KeybindsHint
@onready var _reset_keybinds_button: Button = %ResetKeybindsButton

# Settings (defaults here; overwritten by user://settings.cfg)
var _quality: int = DEFAULT_QUALITY # with Auto on, the preset Auto is currently running
var _auto := true
var _fps: int = DEFAULT_FPS
var _vsync := true
var _fullscreen := false
var _fov := 75.0
var _ui_scale := 1.0 # relative to UI_BASE_SCALE (what the slider shows)
var _sensitivity := 1.0
var _show_fps := false
var _volume := {&"Master": 1.0, &"Effects": 1.0, &"Music": 1.0} # bus name -> 0..1

# What the scene / project authored, so lower presets can be undone and the sensitivity slider scales from it
var _default_far := 4000.0
var _default_atlas := 4096
var _default_soft := 2
var _base_look_sens := 0.15
var _base_drag_sens := 0.25

var _quit_armed := false
var _dirty := false
var _syncing := false # true while the widgets are being set from the settings, so they don't write back
var _tutorial_seen := false
var _tutorial_index := 0
static var _project_default_keybinds := {} # StringName action -> Array[InputEvent], captured once before settings load
var _keybind_buttons := {} # StringName action -> Button
var _listening_action: StringName = &""
var _keybinds_status := ""
@onready var _settings_tabs: TabContainer = _settings_page.get_node("Tabs") as TabContainer

# Auto quality bookkeeping (msec timestamps, so the game-speed control can't skew it)
var _auto_window_start := 0
var _auto_frames := 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("gameplay_input_blocker")
	add_to_group("pause_menu")
	_center.resized.connect(_update_pause_menu_scale_pivot)
	call_deferred("_update_pause_menu_scale_pivot")
	_menu.visible = false
	if camera != null:
		_default_far = camera.far
		_fov = camera.fov
	if view != null:
		_base_look_sens = view.get("shift_lock_sensitivity")
		_base_drag_sens = view.get("drag_sensitivity")
	_default_atlas = int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096))
	_default_soft = int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", 2))
	_snapshot_default_keybinds()
	_load_settings()
	_connect_widgets()
	_build_keybinds_ui()
	var web := OS.has_feature("web")
	_quit_button.visible = true
	%VsyncCheck.visible = not web # the browser owns vsync
	%QualityUltra.visible = _ultra_supported()
	_sync_widgets()
	_apply_all()
	if _fullscreen and not web: # a browser only allows fullscreen from a click, so there it starts windowed
		_apply_fullscreen()
	_auto_reset()

func _notification(what: int) -> void:
	if OS.has_feature("web") and what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		open()

func _process(_delta: float) -> void:
	_maybe_show_tutorial()
	if _show_fps:
		_fps_label.text = "%d FPS" % Engine.get_frames_per_second()
	if _auto:
		if _menu.visible or not get_window().has_focus():
			_auto_reset() # a paused / backgrounded game says nothing about performance
		else:
			_auto_tick()

# --- Auto quality ---------------------------------------------------------------

func _auto_reset() -> void:
	_auto_window_start = Time.get_ticks_msec() + int(AUTO_SETTLE * 1000.0)
	_auto_frames = 0

func _auto_tick() -> void:
	var now := Time.get_ticks_msec()
	if now < _auto_window_start:
		return # still settling after a change
	_auto_frames += 1
	var elapsed := (now - _auto_window_start) / 1000.0
	if elapsed < AUTO_WINDOW:
		return
	var average := _auto_frames / elapsed
	_auto_reset()
	if average < float(_fps) * AUTO_LOW_RATIO and _quality > Quality.LOW:
		_quality -= 1
		_dirty = true
		_apply_graphics()
		_refresh_quality_ui()

func _ultra_supported() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus" and not OS.has_feature("web")

func _max_quality() -> int:
	return Quality.ULTRA if _ultra_supported() else Quality.HIGH

# --- Opening and closing -------------------------------------------------------

func _input(event: InputEvent) -> void:
	if _tutorial_layer.visible:
		if event is InputEventKey:
			var tkey := event as InputEventKey
			var t_is_e := tkey.pressed and not tkey.echo and tkey.keycode == KEY_E and not tkey.alt_pressed and not tkey.ctrl_pressed and not tkey.meta_pressed
			if event.is_action_pressed(PAUSE_ACTION, false, true) or t_is_e:
				_finish_tutorial()
			get_viewport().set_input_as_handled()
		return
	if not _menu.visible:
		return
	if _listening_action != &"":
		_handle_rebind_input(event)
		return
	if not event is InputEventKey:
		return
	# Input is disabled while paused: keys never reach the game (some nodes keep running while paused, e.g. quick save)
	var key := event as InputEventKey
	var is_e := key.pressed and not key.echo and key.keycode == KEY_E and not key.alt_pressed and not key.ctrl_pressed and not key.meta_pressed
	if event.is_action_pressed(PAUSE_ACTION, false, true) or is_e:
		close()
	get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked():
		return
	if event.is_action_pressed(PAUSE_ACTION) and not _menu.visible and not _dialog_showing():
		open()
		get_viewport().set_input_as_handled()

func _dialog_showing() -> bool:
	return (name_dialog != null and name_dialog.visible) or (save_dialog != null and save_dialog.visible)

func open() -> void:
	if _menu.visible or _dialog_showing():
		return
	for blocker in get_tree().get_nodes_in_group("gameplay_input_blocker"):
		if blocker != self and blocker.has_method("is_open") and bool(blocker.call("is_open")):
			return
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var offline := not Globals.online_client
	_save_button.visible = offline
	_load_button.visible = offline
	_load_button.disabled = not SaveManager.any_slot_exists()
	_show_page(_main_page)
	var mode_label := get_node_or_null("%GameModeLabel") as Label
	if mode_label != null:
		var mode_names := {"coop": "Co-op", "peaceful": "Peaceful", "competitive": "Competitive"}
		var mode_key := "peaceful" if Globals.is_offline() else Globals.game_mode
		var mode_text: String = mode_names.get(mode_key, mode_key.capitalize())
		mode_label.text = ("Offline · " if Globals.is_offline() else "Online · ") + mode_text
	_menu.visible = true
	_set_paused(true)

func is_open() -> bool:
	return _menu.visible or _tutorial_layer.visible

## The save key: opens the menu straight on the slot list so the player picks a save file before anything is written
func open_save_slots() -> void:
	open()
	if _menu.visible:
		_open_slots(true)

func close() -> void:
	_save_settings()
	_menu.visible = false
	_set_paused(false)
	_auto_reset()

## One step back: settings / slots -> main page -> resume
func _back() -> void:
	if _settings_page.visible or _slots_page.visible:
		_show_page(_main_page)
	else:
		close()

func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_back() # a click on the dimmed area outside the panel

func _set_paused(on: bool) -> void:
	get_tree().paused = on and Globals.is_offline()

func _show_page(page: Control) -> void:
	if _settings_page.visible and page != _settings_page:
		_save_settings()
	_main_page.visible = page == _main_page
	_settings_page.visible = page == _settings_page
	_slots_page.visible = page == _slots_page
	_cancel_rebind()
	_quit_armed = false
	_quit_button.text = "Quit to menu"
	if page == _settings_page:
		_sync_widgets(true) # e.g. fullscreen can change outside the menu
		_keybinds_status = ""
		_refresh_keybinds_ui()
		_update_settings_tab_height()

# --- Wiring --------------------------------------------------------------------

func _connect_widgets() -> void:
	%Dim.gui_input.connect(_on_dim_gui_input)
	_tutorial_back.pressed.connect(_previous_tutorial_card)
	%TutorialSkip.pressed.connect(_finish_tutorial)
	_tutorial_next.pressed.connect(_next_tutorial_card)
	%ResumeButton.pressed.connect(close)
	%SettingsButton.pressed.connect(_show_page.bind(_settings_page))
	%BackButton.pressed.connect(_show_page.bind(_main_page))
	_save_button.pressed.connect(_open_slots.bind(true))
	_load_button.pressed.connect(_open_slots.bind(false))
	%SlotsBack.pressed.connect(_show_page.bind(_main_page))
	for i in _slot_buttons.size():
		_slot_buttons[i].pressed.connect(_on_slot_pressed.bind(i + 1))
	_quit_button.pressed.connect(_on_quit_pressed)

	for bus in _volume:
		var slider := get_node("%%%sSlider" % bus) as HSlider
		slider.value_changed.connect(_on_volume_changed.bind(bus))
		slider.drag_ended.connect(_on_volume_released)

	_quality_auto.pressed.connect(_set_auto)
	%QualityLow.pressed.connect(_set_quality.bind(Quality.LOW))
	%QualityMedium.pressed.connect(_set_quality.bind(Quality.MEDIUM))
	%QualityHigh.pressed.connect(_set_quality.bind(Quality.HIGH))
	%QualityUltra.pressed.connect(_set_quality.bind(Quality.ULTRA))
	%Fps30.pressed.connect(_set_fps.bind(30))
	%Fps60.pressed.connect(_set_fps.bind(60))
	%VsyncCheck.toggled.connect(func(on: bool): _change(func(): _vsync = on, _apply_display))
	%FovSlider.value_changed.connect(func(v: float): _change(func(): _fov = v, _apply_interface))
	%UiScaleSlider.value_changed.connect(func(v: float): _change(func(): _ui_scale = v, _apply_interface))
	%SensitivitySlider.value_changed.connect(func(v: float): _change(func(): _sensitivity = v, _apply_interface))
	%FpsCheck.toggled.connect(func(on: bool): _change(func(): _show_fps = on, _apply_interface))
	%FullscreenCheck.toggled.connect(_on_fullscreen_toggled)
	_reset_keybinds_button.pressed.connect(_reset_all_keybinds)
	_settings_tabs.tab_changed.connect(func(_idx: int): _update_settings_tab_height())

## Runs a settings change (a lambda that sets the variable), then applies everything and refreshes the labels
func _change(setter: Callable, apply: Callable) -> void:
	if _syncing:
		return
	setter.call()
	_dirty = true
	apply.call()
	_update_value_labels()

func _set_quality(quality: int) -> void:
	if _syncing:
		return
	_auto = false
	_change(func(): _quality = quality, _apply_graphics)
	_refresh_quality_ui()

func _set_auto() -> void:
	if _syncing:
		return
	_auto = true
	_auto_reset()
	_change(func(): _quality = _max_quality(), _apply_graphics)
	_refresh_quality_ui()

func _set_fps(fps: int) -> void:
	_change(func(): _fps = fps, _apply_display)
	_auto_reset()

func _refresh_quality_ui() -> void:
	_quality_auto.text = "Auto (%s)" % QUALITY_NAMES[_quality] if _auto else "Auto"
	_quality_info.text = (AUTO_INFO % [roundi(AUTO_LOW_RATIO * 100.0), QUALITY_NAMES[_quality]]) if _auto else QUALITY_INFO[_quality]

func _on_volume_changed(value: float, bus: StringName) -> void:
	_change(func(): _volume[bus] = value, _apply_audio)

func _on_volume_released(_value_changed: bool) -> void:
	Audio.play(PREVIEW_SOUND, PREVIEW_VOLUME_DB)

func _on_fullscreen_toggled(on: bool) -> void:
	if _syncing:
		return
	_change(func(): _fullscreen = on, _apply_fullscreen)

# --- Buttons -------------------------------------------------------------------

var _slots_saving := true # the slot page is either picking where to save or what to load

## Shows the five slots with when each was last saved (the slot in use is marked)
func _open_slots(saving: bool) -> void:
	_slots_saving = saving
	_slots_title.text = "Save game" if saving else "Load game"
	for i in _slot_buttons.size():
		var slot := i + 1
		var t := SaveManager.slot_time(slot)
		var label := "Slot %d  -  " % slot
		if t > 0:
			var local := t + int(Time.get_time_zone_from_system().bias) * 60
			label += Time.get_datetime_string_from_unix_time(local, true).substr(0, 16)
		else:
			label += "empty"
		if slot == SaveManager.current_slot:
			label += "  (current)"
		_slot_buttons[i].text = label
		_slot_buttons[i].disabled = not saving and t <= 0
	_show_page(_slots_page)

func _on_slot_pressed(slot: int) -> void:
	if _slots_saving:
		_on_save_pressed(slot)
	else:
		_on_load_pressed(slot)

func _on_save_pressed(slot := 0) -> void:
	if save_manager == null:
		return
	# Stay paused while it saves so the snapshot can't change under the progress bar
	_menu.visible = false
	await save_manager.save_game(slot)
	if get_tree().current_scene != null: # still here (a save never reloads the scene)
		_show_page(_main_page)
		_menu.visible = true

func _on_load_pressed(slot := 0) -> void:
	if save_manager == null:
		return
	# Loading reloads the scene, and a paused tree would stay paused through that
	close()
	save_manager.load_game(slot)

func _on_quit_pressed() -> void:
	if not _quit_armed:
		_quit_armed = true
		if CloudAccount.is_logged_in():
			_quit_button.text = "Save & quit to menu?"
		else:
			_quit_button.text = "Guest progress isn't saved to cloud. Quit to menu?"
		var network := Globals.network as Network
		if Globals.game_mode == "competitive" and Globals.hosting_world and network != null and network.net_players.get_child_count() > 1:
			_quit_button.text = "This ends the match for everyone. Quit?"
		return
	_save_settings()
	var saver := get_tree().get_first_node_in_group("save_manager")
	if saver != null:
		saver.save_on_exit() # release builds only; does nothing in debug
	if CloudAccount.is_logged_in():
		_quit_button.disabled = true
		_quit_button.text = "Saving..."
		await CloudAccount.save_player_data()
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")

# --- Applying ------------------------------------------------------------------

func _apply_all() -> void:
	_apply_audio()
	_apply_graphics()
	_apply_display()
	_apply_interface()

func _apply_audio() -> void:
	for bus in _volume:
		var index := AudioServer.get_bus_index(bus)
		if index == -1:
			continue
		var linear: float = _volume[bus]
		AudioServer.set_bus_mute(index, linear <= 0.001)
		AudioServer.set_bus_volume_db(index, linear_to_db(maxf(linear, 0.001)))

func _apply_graphics() -> void:
	var preset: Dictionary = PRESETS[_quality]
	var vp := get_viewport()
	vp.scaling_3d_scale = preset["scale"]
	vp.mesh_lod_threshold = preset["lod"]
	vp.msaa_3d = preset["msaa"]
	RenderingServer.directional_shadow_atlas_set_size(preset["atlas"] if preset["atlas"] > 0 else _default_atlas, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(preset["soft"] if preset["soft"] >= 0 else _default_soft)
	if sun != null and preset.has("shadow_mode"):
		sun.directional_shadow_mode = preset["shadow_mode"]
	var day_night := Globals.day_night as DayNightCycle
	if day_night != null:
		# The day/night cycle rewrites the sun's shadow flag and the fog every frame, so the preset goes through it
		day_night.shadows_enabled = preset["shadows"]
		day_night.fog_distance_scale = preset["fog_scale"]
		day_night.fog_min_density = preset["fog_density"]
		day_night.fancy_lighting = preset["fancy"] and _ultra_supported()
		day_night.glow_enabled = preset["glow"]
		day_night.clouds_enabled = preset["clouds"]
	elif sun != null:
		sun.shadow_enabled = preset["shadows"]
	if camera != null:
		var shortened: bool = preset["fog_scale"] < 1.0
		camera.far = day_night.max_fog_end() * FAR_MARGIN if shortened and day_night != null else _default_far

func _apply_display() -> void:
	Engine.max_fps = _fps
	if not OS.has_feature("web"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if _vsync else DisplayServer.VSYNC_DISABLED)

## Only called when fullscreen is toggled (and once at start-up): setting the window mode on every change would un-maximise the window
func _apply_fullscreen() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if _fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)

func _apply_interface() -> void:
	if camera != null:
		camera.fov = _fov
	if view != null:
		view.set("shift_lock_sensitivity", _base_look_sens * _sensitivity)
		view.set("drag_sensitivity", _base_drag_sens * _sensitivity)
	get_window().content_scale_factor = _ui_scale * UI_BASE_SCALE
	_fps_label.visible = _show_fps

func _update_pause_menu_scale_pivot() -> void:
	_center.pivot_offset = _center.size * 0.5

# --- Widgets <-> settings ------------------------------------------------------

func _sync_widgets(refresh_fullscreen := false) -> void:
	_syncing = true
	for bus in _volume:
		(get_node("%%%sSlider" % bus) as HSlider).value = _volume[bus]
	_quality_auto.button_pressed = _auto
	%QualityLow.button_pressed = not _auto and _quality == Quality.LOW
	%QualityMedium.button_pressed = not _auto and _quality == Quality.MEDIUM
	%QualityHigh.button_pressed = not _auto and _quality == Quality.HIGH
	%QualityUltra.button_pressed = not _auto and _quality == Quality.ULTRA
	%Fps30.button_pressed = _fps == 30
	%Fps60.button_pressed = _fps == 60
	%VsyncCheck.button_pressed = _vsync
	%FovSlider.value = _fov
	%UiScaleSlider.value = _ui_scale
	%SensitivitySlider.value = _sensitivity
	%FpsCheck.button_pressed = _show_fps
	if refresh_fullscreen:
		var mode := DisplayServer.window_get_mode()
		_fullscreen = mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	%FullscreenCheck.button_pressed = _fullscreen
	_syncing = false
	_refresh_quality_ui()
	_update_value_labels()

func _update_value_labels() -> void:
	for bus in _volume:
		(get_node("%%%sValue" % bus) as Label).text = "%d%%" % roundi(_volume[bus] * 100.0)
	%FovValue.text = "%d" % roundi(_fov)
	%UiScaleValue.text = "%.2fx" % _ui_scale
	%SensitivityValue.text = "%.2fx" % _sensitivity

func _snapshot_default_keybinds() -> void:
	if not _project_default_keybinds.is_empty():
		return
	for row in REBIND_ROWS:
		var action: StringName = row[1]
		if not InputMap.has_action(action):
			continue
		var saved: Array[InputEvent] = []
		for ev in InputMap.action_get_events(action):
			saved.append(ev.duplicate())
		_project_default_keybinds[action] = saved

func _build_keybinds_ui() -> void:
	for child in _keybinds_list.get_children():
		child.queue_free()
	_keybind_buttons.clear()
	for row in REBIND_ROWS:
		var label_text: String = row[0]
		var action: StringName = row[1]
		var is_drop_all_display := action == &"drop_all_display"
		if not is_drop_all_display and not InputMap.has_action(action):
			continue
		var hbox := HBoxContainer.new()
		hbox.add_theme_constant_override("separation", 12)
		var lbl := Label.new()
		lbl.text = label_text
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 20)
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(180, 0)
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 19)
		if is_drop_all_display:
			btn.disabled = true
		else:
			btn.pressed.connect(_start_rebind.bind(action))
		hbox.add_child(lbl)
		hbox.add_child(btn)
		_keybinds_list.add_child(hbox)
		_keybind_buttons[action] = btn
	_refresh_keybinds_ui()

func _update_settings_tab_height() -> void:
	var current := _settings_tabs.get_current_tab_control()
	var is_keybinds := current != null and current.name == "Keybinds"
	var target_h := SETTINGS_TABS_DEFAULT_HEIGHT
	if is_keybinds:
		var vp_h := get_viewport().get_visible_rect().size.y
		target_h = minf(SETTINGS_TABS_KEYBINDS_HEIGHT, maxf(SETTINGS_TABS_DEFAULT_HEIGHT, vp_h - 220.0))
	_settings_tabs.custom_minimum_size.y = target_h
	call_deferred("_update_pause_menu_scale_pivot")

func _refresh_keybinds_ui() -> void:
	for action in _keybind_buttons:
		var btn := _keybind_buttons[action] as Button
		if action == &"drop_all_display":
			var drop_txt := _key_texts(&"drop", false)
			btn.text = "Hold %s" % (drop_txt if drop_txt != "" else "(unbound)")
		elif _listening_action == action:
			btn.text = "Press key..."
		else:
			var txt := _key_texts(action, false)
			btn.text = txt if txt != "" else "(unbound)"
	if _listening_action == &"":
		_keybinds_hint.text = _keybinds_status if _keybinds_status != "" else DEFAULT_KEYBINDS_HINT

func _start_rebind(action: StringName) -> void:
	_listening_action = action
	_keybinds_status = ""
	_keybinds_hint.text = "Press a key or mouse button (Esc cancels)..."
	_refresh_keybinds_ui()

func _cancel_rebind() -> void:
	if _listening_action == &"":
		return
	_listening_action = &""
	_refresh_keybinds_ui()

func _handle_rebind_input(event: InputEvent) -> void:
	if event is InputEventKey:
		get_viewport().set_input_as_handled()
		if not event.pressed or event.echo:
			return
		if event.keycode == KEY_ESCAPE and not event.alt_pressed and not event.ctrl_pressed and not event.meta_pressed and not event.shift_pressed:
			_cancel_rebind()
			return
		if event.keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
			return # wait for the actual key alongside modifiers
		_apply_rebind(_listening_action, event.duplicate())
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			return # allow clicking another button or Reset without binding left-click
		get_viewport().set_input_as_handled()
		_apply_rebind(_listening_action, event.duplicate())

func _event_matches(a: InputEvent, b: InputEvent) -> bool:
	if a is InputEventKey and b is InputEventKey:
		var key_a := a as InputEventKey
		var key_b := b as InputEventKey
		var ka: Key = key_a.physical_keycode if key_a.physical_keycode != KEY_NONE else key_a.keycode
		var kb: Key = key_b.physical_keycode if key_b.physical_keycode != KEY_NONE else key_b.keycode
		return ka != KEY_NONE and ka == kb and key_a.shift_pressed == key_b.shift_pressed and key_a.ctrl_pressed == key_b.ctrl_pressed and key_a.alt_pressed == key_b.alt_pressed and key_a.meta_pressed == key_b.meta_pressed
	if a is InputEventMouseButton and b is InputEventMouseButton:
		return a.button_index == b.button_index
	return false

func _action_label(action: StringName) -> String:
	for row in REBIND_ROWS:
		if row[1] == action:
			return String(row[0])
	return String(action)

func _event_text(event: InputEvent) -> String:
	var key_name := ""
	if event is InputEventKey:
		key_name = event.as_text_physical_keycode() if event.physical_keycode != KEY_NONE else event.as_text_keycode()
		key_name = "`" if key_name == "QuoteLeft" else key_name
	elif event is InputEventMouseButton:
		key_name = event.as_text()
	return key_name

func _apply_rebind(action: StringName, new_event: InputEvent) -> void:
	var old_non_joypad: Array[InputEvent] = []
	var kept_joypad: Array[InputEvent] = []
	for ev in InputMap.action_get_events(action):
		if ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
			kept_joypad.append(ev)
		else:
			old_non_joypad.append(ev.duplicate())

	var swapped_labels: PackedStringArray = []
	for row in REBIND_ROWS:
		var other_action: StringName = row[1]
		if other_action == action or other_action == &"drop_all_display" or not InputMap.has_action(other_action):
			continue
		var other_events := InputMap.action_get_events(other_action)
		var has_clash := false
		var other_kept: Array[InputEvent] = []
		for ev in other_events:
			if not (ev is InputEventJoypadButton or ev is InputEventJoypadMotion) and _event_matches(ev, new_event):
				has_clash = true
			else:
				other_kept.append(ev)
		if has_clash:
			InputMap.action_erase_events(other_action)
			for ev in other_kept:
				InputMap.action_add_event(other_action, ev)
			for ev in old_non_joypad:
				InputMap.action_add_event(other_action, ev.duplicate())
			swapped_labels.append(_action_label(other_action))

	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, new_event)
	for ev in kept_joypad:
		InputMap.action_add_event(action, ev)

	if not swapped_labels.is_empty():
		var key_name := _event_text(new_event)
		_keybinds_status = "%s clashed with %s — swapped them around." % [key_name, ", ".join(swapped_labels)]
	else:
		_keybinds_status = ""

	_listening_action = &""
	_dirty = true
	_save_settings()
	_refresh_keybinds_ui()

func _reset_all_keybinds() -> void:
	_listening_action = &""
	_keybinds_status = ""
	for action in _project_default_keybinds:
		if not InputMap.has_action(action):
			continue
		InputMap.action_erase_events(action)
		for ev in _project_default_keybinds[action]:
			InputMap.action_add_event(action, ev.duplicate())
	_dirty = true
	_save_settings()
	_refresh_keybinds_ui()

func _maybe_show_tutorial() -> void:
	if _tutorial_seen or _tutorial_layer.visible or _dialog_showing() or Globals.is_gameplay_input_blocked():
		return
	if view != null and view.has_method("is_open") and bool(view.call("is_open")):
		return
	_tutorial_index = 0
	_update_tutorial_card()
	_tutorial_layer.visible = true
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_set_paused(true)

func _update_tutorial_card() -> void:
	var card: Dictionary = TUTORIAL_CARDS[_tutorial_index]
	_tutorial_step_label.text = "FIELD GUIDE  /  %d OF %d" % [_tutorial_index + 1, TUTORIAL_CARDS.size()]
	_tutorial_title.text = card["title"]
	_tutorial_text.text = card["text"]
	_tutorial_back.disabled = _tutorial_index == 0
	_tutorial_next.text = "Start playing" if _tutorial_index == TUTORIAL_CARDS.size() - 1 else "Next"

func _previous_tutorial_card() -> void:
	_tutorial_index = maxi(0, _tutorial_index - 1)
	_update_tutorial_card()

func _next_tutorial_card() -> void:
	if _tutorial_index == TUTORIAL_CARDS.size() - 1:
		_finish_tutorial()
		return
	_tutorial_index += 1
	_update_tutorial_card()

func _finish_tutorial() -> void:
	_tutorial_layer.visible = false
	_tutorial_seen = true
	_dirty = true
	_save_settings()
	_set_paused(false)

## Key names of an action as text (the keyboard and mouse bindings only); `first_only` stops at the first one
func _key_texts(action: StringName, first_only: bool) -> String:
	if not InputMap.has_action(action):
		return ""
	var names: PackedStringArray = []
	for event in InputMap.action_get_events(action):
		var key_name := ""
		if event is InputEventKey:
			key_name = event.as_text_physical_keycode() if event.physical_keycode != KEY_NONE else event.as_text_keycode()
			key_name = "`" if key_name == "QuoteLeft" else key_name
		elif event is InputEventMouseButton:
			key_name = event.as_text()
		if key_name != "":
			names.append(key_name)
			if first_only:
				break
	return " / ".join(names)

# --- Persistence ---------------------------------------------------------------

func _load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) != OK:
		if _auto:
			_quality = _max_quality()
		return
	for bus in _volume:
		_volume[bus] = clampf(config.get_value("audio", String(bus).to_lower(), _volume[bus]), 0.0, 1.0)
	_auto = config.get_value("graphics", "auto", _auto)
	_quality = clampi(config.get_value("graphics", "quality", _quality), Quality.LOW, _max_quality())
	if _auto:
		_quality = _max_quality() # Auto searches again from the top each launch
	_fps = 30 if int(config.get_value("graphics", "fps", _fps)) == 30 else 60
	_vsync = config.get_value("graphics", "vsync", _vsync)
	_fov = clampf(config.get_value("graphics", "fov", _fov), 50.0, 110.0)
	_fullscreen = config.get_value("interface", "fullscreen", _fullscreen)
	_ui_scale = clampf(config.get_value("interface", "ui_scale_rel", _ui_scale), 0.5, 2.0)
	_sensitivity = clampf(config.get_value("interface", "sensitivity", _sensitivity), 0.1, 3.0)
	_show_fps = config.get_value("interface", "show_fps", _show_fps)
	_tutorial_seen = config.get_value("tutorial", "seen", _tutorial_seen)
	for row in REBIND_ROWS:
		var action: StringName = row[1]
		if not InputMap.has_action(action):
			continue
		var key := String(action)
		if config.has_section_key("keybinds", key):
			var events = config.get_value("keybinds", key, [])
			if events is Array and not events.is_empty():
				InputMap.action_erase_events(action)
				for ev in events:
					if ev is InputEvent:
						InputMap.action_add_event(action, ev)

func _save_settings() -> void:
	if not _dirty:
		return
	var config := ConfigFile.new()
	for bus in _volume:
		config.set_value("audio", String(bus).to_lower(), _volume[bus])
	config.set_value("graphics", "auto", _auto)
	config.set_value("graphics", "quality", _quality)
	config.set_value("graphics", "fps", _fps)
	config.set_value("graphics", "vsync", _vsync)
	config.set_value("graphics", "fov", _fov)
	config.set_value("interface", "fullscreen", _fullscreen)
	config.set_value("interface", "ui_scale_rel", _ui_scale)
	config.set_value("interface", "sensitivity", _sensitivity)
	config.set_value("interface", "show_fps", _show_fps)
	config.set_value("tutorial", "seen", _tutorial_seen)
	for row in REBIND_ROWS:
		var action: StringName = row[1]
		if InputMap.has_action(action):
			config.set_value("keybinds", String(action), InputMap.action_get_events(action))
	var err := config.save(SETTINGS_PATH)
	if err != OK:
		push_error("PauseMenu: failed to save settings (error %d)." % err)
		return
	_dirty = false
