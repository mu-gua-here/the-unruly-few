extends Node
class_name ResearchWindow

## The research window ("Tribal Wisdom"): a full-screen window like the policy editor, opened from the research icon on the HUD.
## Left: every discovery (what you can research now, what is still locked, what the tribe already knows). Right: the selected
## discovery's details, and below them what the tribe is researching right now with the factors behind the insight rate.
## The UI is the ResearchWindow scene instanced in main.tscn (edit it in the editor); this script fills it in.
## Pauses the world like the policy editor does (not online). Closes with the Close button, a click on the dimmed area, Esc,
## the pause key, or the research key (G).

const PAUSE_ACTION := &"pause_menu" # project.godot input map
const TOGGLE_ACTION := &"open_research" # project.godot input map (G): also closes the window while open
const REFRESH_EVERY := 0.5 # seconds between refreshes of the progress and the factors while open
## The whole window is drawn at this fraction of its authored size, the same as the policy editor
const WINDOW_SCALE := 0.75

@export var innovation: Innovation
@export var builder: Builder # only to list which structures a discovery unlocks

@onready var _layer: CanvasLayer = %Layer
@onready var _dim: ColorRect = %Dim
@onready var _center: Control = $Layer/Center
@onready var _title: Label = %Title
@onready var _close_button: Button = %CloseButton
@onready var _online_note: Label = %OnlineNote
@onready var _body: Control = %Body
@onready var _list: ItemList = %DiscoveryList
@onready var _name_label: Label = %NameLabel
@onready var _desc_label: Label = %DescLabel
@onready var _info_label: RichTextLabel = %InfoLabel
@onready var _research_button: Button = %ResearchButton
@onready var _now_label: Label = %NowLabel
@onready var _progress: ProgressBar = %Progress
@onready var _summary_label: RichTextLabel = %SummaryLabel
@onready var _factors_label: RichTextLabel = %FactorsLabel

var _entries: Array[Discovery] = [] # what each row of the list shows
var _selected: Discovery = null
var _prev_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _was_shift_locked := false # the camera's pointer lock when the window opened, put back when it closes
var _refresh_timer := 0.0

func _ready() -> void:
	add_to_group("research_window")
	# Globals.is_gameplay_input_blocked() reads this group: the always-running nodes ignore their keys while a window is open
	add_to_group("gameplay_input_blocker")
	_layer.visible = false
	_center.scale = Vector2.ONE * WINDOW_SCALE
	_center.resized.connect(_update_center_pivot)
	_update_center_pivot.call_deferred()
	PolicyCatalog.tint(_title, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_name_label, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_now_label, PolicyCatalog.COLOR_KEYWORD)
	_dim.gui_input.connect(_on_dim_gui_input)
	_close_button.pressed.connect(close)
	_list.item_selected.connect(_on_item_selected)
	_research_button.pressed.connect(_on_research_pressed)
	if innovation != null:
		innovation.research_changed.connect(func(_d: Discovery) -> void: _refresh_if_open())
		innovation.discovery_completed.connect(func(_d: Discovery) -> void: _refresh_if_open())

func _update_center_pivot() -> void:
	_center.pivot_offset = _center.size * 0.5 # scale about the middle of the screen, so the panel stays centred

func _view() -> Node:
	return get_tree().get_first_node_in_group("view")

func is_open() -> bool:
	return _layer.visible

## Called by the research icon on the HUD
func open() -> void:
	if is_open() or innovation == null:
		return
	for blocker in get_tree().get_nodes_in_group("gameplay_input_blocker"):
		if blocker != self and blocker.has_method("is_open") and bool(blocker.call("is_open")):
			return # the pause menu or another window is already showing
	_prev_mouse_mode = Input.mouse_mode
	var view := _view()
	_was_shift_locked = view != null and bool(view.get("shift_locked"))
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_online_note.visible = Globals.online_client
	_body.visible = not Globals.online_client
	_layer.visible = true
	_set_paused(true)
	_selected = innovation.researching if innovation.researching != null else null
	_rebuild_list()
	_refresh_timer = REFRESH_EVERY

func close() -> void:
	if not is_open():
		return
	_layer.visible = false
	_set_paused(false)
	# The camera drops its pointer lock on its own as soon as the cursor is freed, so putting the mouse mode back alone leaves
	# the game thinking it isn't locked: restore it through the camera instead
	var view := _view()
	if _was_shift_locked and view != null and view.has_method("set_shift_lock"):
		view.call("set_shift_lock", true)
	else:
		Input.mouse_mode = _prev_mouse_mode

func _set_paused(_on: bool) -> void:
	pass # menus disable gameplay input without pausing player/world physics

func _input(event: InputEvent) -> void:
	if not is_open() or not event is InputEventKey or not event.pressed or event.echo:
		return
	var key := event as InputEventKey
	var is_e := key.keycode == KEY_E and not key.alt_pressed and not key.ctrl_pressed and not key.meta_pressed
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed(PAUSE_ACTION) or event.is_action_pressed(TOGGLE_ACTION) or is_e:
		close()
		get_viewport().set_input_as_handled()

## While open nothing underneath should react (only matters where the tree isn't paused: hosting a world)
func _unhandled_input(_event: InputEvent) -> void:
	if is_open():
		get_viewport().set_input_as_handled()

func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		close()

func _process(delta: float) -> void:
	if not is_open():
		return
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = REFRESH_EVERY
	_refresh_now()

func _refresh_if_open() -> void:
	if is_open():
		_rebuild_list()

# --- The list ----------------------------------------------------------------------------------------------------

## Researchable first, then locked, then known
func _rebuild_list() -> void:
	_entries.clear()
	var available: Array[Discovery] = []
	var locked: Array[Discovery] = []
	var known: Array[Discovery] = []
	for d in innovation.discoveries:
		if innovation.has(d.id):
			known.append(d)
		elif innovation.is_available(d):
			available.append(d)
		else:
			locked.append(d)
	_entries.append_array(available)
	_entries.append_array(locked)
	_entries.append_array(known)
	_list.clear()
	for d in _entries:
		var color := PolicyCatalog.COLOR_VALUE
		var text := "%s  (%d)" % [d.get_display_name(), int(d.cost)]
		if d == innovation.researching:
			color = PolicyCatalog.COLOR_KEYWORD
			text = "%s  (researching)" % d.get_display_name()
		elif innovation.has(d.id):
			color = PolicyCatalog.COLOR_YES
			text = "%s  (known)" % d.get_display_name()
		elif not innovation.is_available(d):
			color = PolicyCatalog.COLOR_MUTED
			text = "%s  (locked)" % d.get_display_name()
		var index := _list.add_item(text)
		_list.set_item_custom_fg_color(index, color)
	if _selected == null or not _entries.has(_selected):
		_selected = innovation.researching if innovation.researching != null else (_entries[0] if not _entries.is_empty() else null)
	if _selected != null:
		_list.select(_entries.find(_selected))
	_refresh_details()
	_refresh_now()

func _on_item_selected(index: int) -> void:
	if index >= 0 and index < _entries.size():
		_selected = _entries[index]
		_refresh_details()

# --- The selected discovery ---------------------------------------------------------------------------------------

func _refresh_details() -> void:
	var d := _selected
	if d == null:
		_name_label.text = "Nothing to discover"
		_desc_label.text = ""
		_info_label.text = ""
		_research_button.disabled = true
		_research_button.text = "Research this"
		return
	_name_label.text = d.get_display_name()
	_desc_label.text = d.description
	var lines: PackedStringArray = []
	lines.append(_line("Cost", PolicyCatalog.paint("%d insight" % int(d.cost), PolicyCatalog.COLOR_VALUE, true)))
	if not d.prerequisites.is_empty():
		var names: PackedStringArray = []
		for p in d.prerequisites:
			var pd := innovation.find(p)
			var label := pd.get_display_name() if pd != null else p
			names.append(PolicyCatalog.paint(label, PolicyCatalog.COLOR_YES if innovation.has(p) else PolicyCatalog.COLOR_NO, true))
		lines.append(_line("Needs", ", ".join(names)))
	if d.need_tag != "":
		lines.append(_line("Speeds up when", PolicyCatalog.paint("the tribe is short of " + d.need_tag, PolicyCatalog.COLOR_NAME, true)))
	var unlocks := _unlock_texts(d)
	if not unlocks.is_empty():
		lines.append(_line("Unlocks", ", ".join(unlocks)))
	_info_label.text = "\n".join(lines)
	if innovation.has(d.id):
		_research_button.text = "Known"
		_research_button.disabled = true
	elif d == innovation.researching:
		_research_button.text = "Researching"
		_research_button.disabled = true
	elif innovation.is_available(d):
		_research_button.text = "Research this"
		_research_button.disabled = false
	else:
		_research_button.text = "Locked"
		_research_button.disabled = true

func _line(label: String, value_bbcode: String) -> String:
	return "%s  %s" % [PolicyCatalog.paint(label, PolicyCatalog.COLOR_FIELD, true), value_bbcode]

## What finishing this discovery opens up: structures that require it and a policy editor tier
func _unlock_texts(d: Discovery) -> PackedStringArray:
	var out: PackedStringArray = []
	if builder != null:
		for s in builder.structures:
			if s.required_discoveries.has(d.id):
				out.append(PolicyCatalog.paint(s.get_display_name(), PolicyCatalog.COLOR_ACTION, true))
	if d.unlocks_policy_tier != "":
		out.append(PolicyCatalog.paint("more rules in the notice board (%s)" % d.unlocks_policy_tier, PolicyCatalog.COLOR_ACTION, true))
	return out

func _on_research_pressed() -> void:
	if _selected != null:
		innovation.set_research(_selected)
		_rebuild_list()

# --- What the tribe is researching now ----------------------------------------------------------------------------

func _refresh_now() -> void:
	var current := innovation.researching
	if current == null:
		_now_label.text = "NOTHING LEFT TO DISCOVER"
		_progress.value = 0.0
		_summary_label.text = ""
		_factors_label.text = ""
		return
	_now_label.text = "RESEARCHING"
	_progress.value = innovation.get_progress() * 100.0
	var days := innovation.days_remaining()
	var eta := "stalled" if days < 0.0 else "about %.1f days left" % days
	_summary_label.text = "%s  %s  %s  %s" % [
			PolicyCatalog.paint(current.get_display_name(), PolicyCatalog.COLOR_VALUE, true),
			PolicyCatalog.paint("%d%%" % roundi(innovation.get_progress() * 100.0), PolicyCatalog.COLOR_KEYWORD, true),
			PolicyCatalog.paint("+%.1f insight/day" % innovation.insight_rate, PolicyCatalog.COLOR_NAME, true),
			PolicyCatalog.paint(eta, PolicyCatalog.COLOR_MUTED, true)]
	var rows := ""
	rows += _factor_row("Leisure", "%d%%" % roundi(innovation.avg_leisure * 100.0), _tone(innovation.avg_leisure))
	rows += _factor_row("Wellbeing", "%d%%" % roundi(innovation.avg_wellbeing * 100.0), _tone(innovation.avg_wellbeing))
	rows += _factor_row("Knowledge", "x%.1f" % innovation.knowledge_mult, PolicyCatalog.COLOR_VALUE)
	rows += _factor_row("Need", "x%.1f" % innovation.need_mult, PolicyCatalog.COLOR_VALUE)
	rows += _factor_row("Citizens", str(innovation.population), PolicyCatalog.COLOR_VALUE)
	_factors_label.text = "[table=2]%s[/table]" % rows

func _factor_row(label: String, value: String, color: Color) -> String:
	return "[cell padding=0,2,24,2]%s[/cell][cell]%s[/cell]" % [
			PolicyCatalog.paint(label, PolicyCatalog.COLOR_FIELD, true), PolicyCatalog.paint(value, color, true)]

## Green when high, orange in the middle, red when low (the same as the Data Hub)
func _tone(fraction: float) -> Color:
	if fraction >= 0.6:
		return PolicyCatalog.COLOR_GOOD
	if fraction >= 0.3:
		return PolicyCatalog.COLOR_WARN
	return PolicyCatalog.COLOR_BAD
