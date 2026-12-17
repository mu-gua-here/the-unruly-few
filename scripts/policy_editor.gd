extends Node
class_name PolicyEditor

## The policy editor (prototype): the player's rule book for the settlement, reached through the NoticeBoard.
## The UI is the PolicyEditor scene instanced in main.tscn (edit it in the editor); this script wires it to PolicyEngine.
##
##  - Rules tab: the list of policies (highest priority first: the first rule that fits a citizen wins), and a
##    "Legal Mad Libs" form for the selected rule: WHEN <conditions> THEN <actions>. The conditions are a tree of
##    PolicyGroupRows (each its own ALL/AND or ANY/OR, optionally NOT) holding PolicyClauseRows (each optionally NOT),
##    so AND, OR and NOT can be mixed freely. Below it: the rule read back as a colour-coded sentence, a live
##    preview of how many citizens the rule fits right now, and the PASS POLICY button.
##  - Data Hub tab: every citizen's vital stats, refreshed while open.
##
## DRAFTS: the form never edits the rule book directly. Picking a rule makes a copy of it (the draft, _policy); a new policy
## starts as a blank draft. Edits only change the draft, and nothing reaches PolicyEngine (so no citizen follows it) until the
## player presses PASS POLICY. Leaving a draft with unpassed changes (picking another rule, New, moving a rule, Reset, closing)
## first asks "leave and discard them?".
## The editor pauses the world like the pause menu does (not online: the world runs on the server there, and online clients
## can't change the rules from here yet). Closes with the Close button, a click on the dimmed area, Esc or the pause key.
## Colours: see PolicyCatalog (WHEN/THEN gold, fields blue, values green, AND/OR orange, NOT red, actions violet, names teal).

const PAUSE_ACTION := &"pause_menu" # project.godot input map
const TOGGLE_ACTION := &"open_policy_editor" # project.godot input map (Tab): opens and closes the editor
const REFRESH_EVERY := 0.5 # seconds between live-preview / Data Hub refreshes
const MAX_NAMES_SHOWN := 6
const HUB_COLUMNS := ["Track", "Name", "Age", "Health", "Hunger", "Energy", "Happiness", "Approval", "Informed", "Task", "Job"]
const EYE_TRACK_ICON := preload("res://sprites/eye_track_icon.svg")
const STAT_WARN_BELOW := 60.0
const STAT_BAD_BELOW := 30.0
## The whole editor window is drawn at this fraction of its authored size (on top of the game's UI scale)
const EDITOR_SCALE := 0.75
## How fast the word of a passed rule spreads (PolicyEngine.Urgency, in the same order): what the picker beside PASS POLICY offers
const URGENCY_LABELS := ["Routine: at the next gathering", "Urgent: idle citizens come now", "Emergency: all drop everything"]
const URGENCY_TIPS := [
	"Free. Citizens only learn of the rule when they gather at the notice board (dawn and dusk).",
	"Idle citizens walk to the notice board now and hear it. Anyone busy carries on and hears it at a later gathering.",
	"Everyone not asleep or eating drops what they are doing and runs to the board. The rule spreads at once, but work is lost and citizens lose happiness and approval.",
]

## One condition of a rule's WHEN sentence (policy_clause_row.tscn)
@export var clause_row_scene: PackedScene
## One bracket of conditions with its own AND / OR / NOT (policy_group_row.tscn)
@export var group_row_scene: PackedScene
## One action of the THEN list (policy_action_row.tscn)
@export var action_row_scene: PackedScene

@onready var _layer: CanvasLayer = %Layer
@onready var _dim: ColorRect = %Dim
@onready var _center: Control = $Layer/Center # full-screen holder of the panel; scaled (a container would reset its child's scale)
@onready var _title: Label = %Title
@onready var _close_button: Button = %CloseButton
@onready var _online_note: Label = %OnlineNote
@onready var _tabs: TabContainer = %Tabs
@onready var _subtitle: Label = %Subtitle

@onready var _rule_list: ItemList = %RuleList
@onready var _new_button: Button = %NewButton
@onready var _delete_button: Button = %DeleteButton
@onready var _up_button: Button = %UpButton
@onready var _down_button: Button = %DownButton
@onready var _reset_button: Button = %ResetButton
@onready var _reset_dialog: ConfirmationDialog = %ResetDialog
@onready var _unsaved_dialog: ConfirmationDialog = %UnsavedDialog

@onready var _empty_note: Label = %EmptyNote
@onready var _form: VBoxContainer = %Form
@onready var _name_edit: LineEdit = %NameEdit
@onready var _enabled_check: CheckBox = %EnabledCheck
@onready var _idle_check: CheckBox = %IdleCheck
@onready var _survival_check: CheckBox = %SurvivalCheck
@onready var _default_note: Label = %DefaultNote
@onready var _when_label: Label = %WhenLabel
@onready var _then_label: Label = %ThenLabel
@onready var _condition_holder: VBoxContainer = %ConditionHolder
@onready var _action_holder: VBoxContainer = %ActionHolder
@onready var _add_action_button: Button = %AddActionButton
@onready var _sentence: RichTextLabel = %Sentence
@onready var _preview: RichTextLabel = %PreviewLabel
@onready var _pass_button: Button = %PassPolicyButton
@onready var _pass_status: Label = %PassPolicyStatus
@onready var _urgency_picker: OptionButton = %UrgencyPicker

@onready var _hub_summary: RichTextLabel = %HubSummary
@onready var _hub_tree: Tree = %HubTree

var _source: Policy = null # the policy in the rule book the draft was copied from; null = a brand-new policy not passed yet
var _policy: Policy = null # the DRAFT being edited (a copy: nothing here touches PolicyEngine until it is passed)
var _new_draft := false # _policy is a new policy that is not in the rule book yet
var _dirty := false # the player changed the draft since it was loaded or last passed
var _pending := Callable() # what to do once the player agrees to throw the unpassed changes away
var _root_group: PolicyGroupRow = null # the editable conditions of the draft
var _loading := false # true while the form is filled from the draft, so that doesn't write back into it
var _prev_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _was_shift_locked := false # the camera's pointer lock when the editor opened, put back when it closes
var _refresh_timer := 0.0
var _urgency: int = PolicyEngine.Urgency.ROUTINE # how fast the draft will spread when passed; chosen fresh for every pass
var _rules_subtitle := "" # the Subtitle text as authored in the scene: it belongs to the Rules category

var _hub_tab_root: Control = null
var _hub_subtab: int = 0
var _hub_overview_btn: Button = null
var _hub_jobs_btn: Button = null
var _jobs_scroll: ScrollContainer = null
var _jobs_container: VBoxContainer = null
var _last_hub_button_click_msec: int = 0
var _jobs_signature: String = ""
## Task labels on the Jobs page by citizen id, refreshed in place so a task change never rebuilds the page
var _jobs_task_labels: Dictionary = {}
## The leader pickers on the Jobs page; while one is open the page is not rebuilt under it
var _leader_pickers: Array[OptionButton] = []

## What the subtitle says for each category (tab). Rules keeps the scene's own text.
const HUB_SUBTITLE := "Every citizen's vital signs, at a glance."
const JOBS_SUBTITLE := "Assign long-term jobs and pick job leaders once Division of Labor is discovered."


func _ready() -> void:
	add_to_group("policy_editor")
	# Globals.is_gameplay_input_blocked() reads this group: the always-running nodes (time control, quick save / load, pause
	# key, build / demolish keys...) check it and ignore their keys while the editor is open
	add_to_group("gameplay_input_blocker")
	_layer.visible = false
	_center.scale = Vector2.ONE * EDITOR_SCALE
	_center.resized.connect(_update_center_pivot)
	_update_center_pivot.call_deferred()

	PolicyCatalog.tint(_title, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_when_label, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_then_label, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_name_edit, PolicyCatalog.COLOR_NAME)
	PolicyCatalog.tint(_add_action_button, PolicyCatalog.COLOR_ACTION)
	PolicyCatalog.tint(_default_note, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_online_note, PolicyCatalog.COLOR_WARN)
	PolicyCatalog.tint(_delete_button, PolicyCatalog.COLOR_NO)
	PolicyCatalog.tint(_new_button, PolicyCatalog.COLOR_GOOD)

	_hub_tree.columns = HUB_COLUMNS.size() # (the scene's Tree was authored with fewer columns)
	for i in HUB_COLUMNS.size():
		_hub_tree.set_column_title(i, HUB_COLUMNS[i])
		_hub_tree.set_column_expand(i, i == 1 or i == HUB_COLUMNS.size() - 1)
		_hub_tree.set_column_custom_minimum_width(i, 56 if i == 0 else (150 if i == 1 else 90))

	_setup_hub_subnav()
	_dim.gui_input.connect(_on_dim_gui_input)
	_close_button.pressed.connect(request_close)
	_tabs.tab_changed.connect(_on_tab_changed)
	_rules_subtitle = _subtitle.text
	_hub_tree.item_selected.connect(_on_hub_row_selected)
	_hub_tree.button_clicked.connect(_on_hub_button_clicked)

	_rule_list.item_selected.connect(_on_rule_selected)
	_new_button.pressed.connect(_on_new_pressed)
	_delete_button.pressed.connect(_on_delete_pressed)
	_up_button.pressed.connect(_on_move_pressed.bind(-1))
	_down_button.pressed.connect(_on_move_pressed.bind(1))
	_reset_button.pressed.connect(_on_reset_pressed)
	_reset_dialog.confirmed.connect(_on_reset_confirmed)
	_unsaved_dialog.confirmed.connect(_on_unsaved_confirmed)
	_unsaved_dialog.canceled.connect(_on_unsaved_canceled)

	_name_edit.text_changed.connect(_on_name_changed)
	_enabled_check.toggled.connect(func(on: bool) -> void: _set_flag("enabled", on))
	_idle_check.toggled.connect(func(on: bool) -> void: _set_flag("only_when_idle", on))
	_survival_check.toggled.connect(func(on: bool) -> void: _set_flag("survival", on))
	_add_action_button.pressed.connect(_on_add_action_pressed)
	_pass_button.pressed.connect(_on_pass_pressed)
	for i in URGENCY_LABELS.size():
		_urgency_picker.add_item(URGENCY_LABELS[i], i)
		_urgency_picker.set_item_tooltip(i, URGENCY_TIPS[i])
	_urgency_picker.tooltip_text = "How fast the word of this rule spreads once it is passed."
	_urgency_picker.item_selected.connect(_on_urgency_selected)
	PolicyEngine.policies_changed.connect(_on_policies_changed)


# --- Opening and closing -----------------------------------------------------------------------------------------

func _update_center_pivot() -> void:
	_center.pivot_offset = _center.size * 0.5 # scale about the middle of the screen, so the panel stays centred

func _view() -> Node:
	return get_tree().get_first_node_in_group("view")

func is_open() -> bool:
	return _layer.visible

## Called by the NoticeBoard when the player reads the notices
func open() -> void:
	if is_open():
		return
	for blocker in get_tree().get_nodes_in_group("gameplay_input_blocker"):
		if blocker != self and blocker.has_method("is_open") and bool(blocker.call("is_open")):
			return # the pause menu or another dialog is already showing
	_prev_mouse_mode = Input.mouse_mode
	var view := _view()
	_was_shift_locked = view != null and bool(view.get("shift_locked"))
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_online_note.visible = Globals.online_client
	_tabs.visible = true
	_apply_read_only(Globals.online_client)
	_layer.visible = true
	_set_paused(true)
	# Back on the rule that was open last time (if it still exists), otherwise the first
	var start: Policy = _source if PolicyEngine.policies.has(_source) else null
	if start == null and not PolicyEngine.policies.is_empty():
		start = PolicyEngine.policies[0]
	_load_policy(start)
	_on_tab_changed(_tabs.current_tab)
	_refresh_timer = REFRESH_EVERY

## Closes unless there are unpassed changes: then the player is asked first (the Close button, Esc and the dimmed area all
## come through here)
func request_close() -> void:
	_guard(close)

## Each tab is a category: the rules citizens follow and the Data Hub.
func _on_tab_changed(_index: int) -> void:
	var current := _tabs.get_current_tab_control()
	if _hub_tab_root != null and current == _hub_tab_root:
		_subtitle.text = JOBS_SUBTITLE if _hub_subtab == 1 else HUB_SUBTITLE
	else:
		_subtitle.text = _rules_subtitle
	_refresh_hub()

## Closes at once. An unpassed draft is thrown away.
func close() -> void:
	if not is_open():
		return
	_new_draft = false
	_dirty = false
	_layer.visible = false
	_set_paused(false)
	# The camera drops its pointer lock on its own as soon as the cursor is freed (view._sync_shift_lock_state), so putting
	# the mouse mode back alone leaves the game thinking it isn't locked: restore it through the camera instead
	var view := _view()
	if _was_shift_locked and view != null and view.has_method("set_shift_lock"):
		view.call("set_shift_lock", true)
	else:
		Input.mouse_mode = _prev_mouse_mode

func _set_paused(_on: bool) -> void:
	pass # menus disable gameplay input without pausing player/world physics

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if not is_open():
		var typing_elsewhere := get_viewport().gui_get_focus_owner() is LineEdit or get_viewport().gui_get_focus_owner() is TextEdit
		if not typing_elsewhere and event.is_action_pressed(TOGGLE_ACTION) and not get_tree().paused and not Globals.is_gameplay_input_blocked():
			get_viewport().set_input_as_handled()
			open()
		return
	if _reset_dialog.visible or _unsaved_dialog.visible:
		return # Esc cancels the dialog, not the editor
	# Typing a rule name must not close the editor when the name has a "p" or "e" in it (or Tab move focus in the text box)
	var focus_owner := get_viewport().gui_get_focus_owner()
	var typing := focus_owner is LineEdit or focus_owner is TextEdit
	if not typing:
		var tab_idx := _tab_index_for_key(event as InputEventKey)
		if tab_idx >= 0 and tab_idx < _tabs.get_tab_count():
			_tabs.current_tab = tab_idx
			get_viewport().set_input_as_handled()
			return
	var key := event as InputEventKey
	var is_e := key.keycode == KEY_E and not key.alt_pressed and not key.ctrl_pressed and not key.meta_pressed
	if event.is_action_pressed("ui_cancel") or (not typing and (event.is_action_pressed(PAUSE_ACTION) or event.is_action_pressed(TOGGLE_ACTION) or is_e)):
		request_close()
		get_viewport().set_input_as_handled()


func _tab_index_for_key(event: InputEventKey) -> int:
	if event.alt_pressed or event.ctrl_pressed or event.meta_pressed:
		return -1
	match event.keycode:
		KEY_1, KEY_KP_1:
			return 0
		KEY_2, KEY_KP_2:
			return 1
	return -1

## Opens or closes the editor like the toggle key (Tab) does. The mobile HUD's Policy button calls this: it cannot send a key event.
func toggle() -> void:
	if is_open():
		request_close()
	elif not get_tree().paused and not Globals.is_gameplay_input_blocked():
		open()

## While open nothing underneath should react (only matters where the tree isn't paused: hosting a world).
## While closed, the toggle key (Tab) opens the editor from anywhere -- the notice board is not required.
func _unhandled_input(event: InputEvent) -> void:
	if is_open():
		get_viewport().set_input_as_handled()
		return
	if not event is InputEventKey or not event.pressed or event.echo or not event.is_action_pressed(TOGGLE_ACTION):
		return
	if get_tree().paused or Globals.is_gameplay_input_blocked():
		return # name dialog, pause menu or another window is up
	get_viewport().set_input_as_handled()
	open()

func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		request_close()

func _process(delta: float) -> void:
	if not is_open():
		return
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = REFRESH_EVERY
	_refresh_preview()
	_refresh_hub()
	_update_pass_state() # keeps "N of M citizens have heard" current while the editor is open


# --- Unpassed changes --------------------------------------------------------------------------------------------

## Runs `proceed` straight away, or (when the draft has unpassed changes) only once the player agrees to discard them
func _guard(proceed: Callable) -> void:
	if not _dirty:
		proceed.call()
		return
	_pending = proceed
	_unsaved_dialog.popup_centered()

func _on_unsaved_confirmed() -> void:
	_dirty = false
	var proceed := _pending
	_pending = Callable()
	if proceed.is_valid():
		proceed.call()

func _on_unsaved_canceled() -> void:
	_pending = Callable()
	_rebuild_list() # put the highlight back on the rule that is still open


# --- The rule list -----------------------------------------------------------------------------------------------

func _list_text(policy: Policy, index: int) -> String:
	var text := "%d. %s" % [index + 1, policy.policy_name if policy.policy_name != "" else "(unnamed rule)"]
	if policy.is_default:
		text += "  [tradition]"
	if not policy.enabled:
		text += "  (off)"
	return text

## Rule names are teal; a switched-off rule is greyed out
func _style_list_item(index: int) -> void:
	var policy: Policy = PolicyEngine.policies[index]
	_rule_list.set_item_text(index, _list_text(policy, index))
	_rule_list.set_item_custom_fg_color(index, PolicyCatalog.COLOR_NAME if policy.enabled else PolicyCatalog.COLOR_MUTED)

## The extra last entry for a new policy that has not been passed yet, in amber
func _style_draft_item() -> void:
	var index := PolicyEngine.policies.size()
	if not _new_draft or _policy == null or index >= _rule_list.item_count:
		return
	var text := _policy.policy_name if _policy.policy_name != "" else "New policy"
	_rule_list.set_item_text(index, "%d. %s  (unpassed)" % [index + 1, text])
	_rule_list.set_item_custom_fg_color(index, PolicyCatalog.COLOR_KEYWORD)

## Which list entry shows the open policy
func _list_index() -> int:
	if _new_draft:
		return PolicyEngine.policies.size()
	return PolicyEngine.policies.find(_source)

## Rebuilds the list entries (and the highlight) without touching the form
func _rebuild_list() -> void:
	_loading = true
	_rule_list.clear()
	for i in PolicyEngine.policies.size():
		_rule_list.add_item("")
		_style_list_item(i)
	if _new_draft:
		_rule_list.add_item("")
		_style_draft_item()
	var index := _list_index()
	if index >= 0:
		_rule_list.select(index)
	_loading = false

## Opens `source` (a policy of the rule book, or null for none) as a fresh draft
func _load_policy(source: Policy) -> void:
	_new_draft = false
	_source = source
	_policy = source.clone() if source != null else null
	_dirty = false
	_rebuild_list()
	_load_form()

func _on_rule_selected(index: int) -> void:
	if _loading or index >= PolicyEngine.policies.size():
		return # (the last entry is the open, unpassed new policy)
	var target: Policy = PolicyEngine.policies[index]
	if target == _source and not _new_draft:
		return
	_guard(_load_policy.bind(target))

func _update_buttons() -> void:
	var ro := Globals.online_client
	var index := PolicyEngine.policies.find(_source) # -1 for a new, unpassed policy
	_delete_button.disabled = ro or _source == null or _source.is_default
	_up_button.disabled = ro or index <= 0
	_down_button.disabled = ro or index < 0 or index >= PolicyEngine.policies.size() - 1

func _on_new_pressed() -> void:
	_guard(_start_new_policy)

## A blank draft: no name, no conditions, no actions. It joins the rule book only when passed.
func _start_new_policy() -> void:
	var draft := Policy.new()
	draft.only_when_idle = true
	# Just above the lowest rule (the gathering tradition), so it outranks it; the player moves it from there
	draft.priority = PolicyEngine.policies.back().priority + 5 if not PolicyEngine.policies.is_empty() else 0
	_source = null
	_policy = draft
	_new_draft = true
	_dirty = false
	_rebuild_list()
	_load_form()
	_name_edit.grab_focus()

func _on_delete_pressed() -> void:
	if _source == null or _source.is_default:
		return
	var index := PolicyEngine.policies.find(_source)
	PolicyEngine.remove_policy(_source)
	var next: Policy = null
	if not PolicyEngine.policies.is_empty():
		next = PolicyEngine.policies[clampi(index, 0, PolicyEngine.policies.size() - 1)]
	_load_policy(next)

func _on_move_pressed(direction: int) -> void:
	if _source == null:
		return
	_guard(func() -> void:
		PolicyEngine.move_policy(_source, direction)
		_load_policy(_source))

func _on_reset_pressed() -> void:
	_guard(_reset_dialog.popup_centered)

func _on_reset_confirmed() -> void:
	PolicyEngine.reset_to_default_traditions()
	_load_policy(PolicyEngine.policies[0] if not PolicyEngine.policies.is_empty() else null)


# --- The rule form -----------------------------------------------------------------------------------------------

func _load_form() -> void:
	_set_urgency(PolicyEngine.Urgency.ROUTINE)
	_update_buttons()
	_form.visible = _policy != null
	_empty_note.visible = _policy == null
	_clear_conditions()
	if _policy == null:
		_rebuild_action_rows()
		_update_pass_state()
		return
	_loading = true
	_name_edit.text = _policy.policy_name
	_enabled_check.button_pressed = _policy.enabled
	_idle_check.button_pressed = _policy.only_when_idle
	_survival_check.button_pressed = _policy.survival
	_default_note.visible = _policy.is_default

	_root_group = group_row_scene.instantiate()
	_condition_holder.add_child(_root_group)
	_root_group.setup(_policy.condition, 0, group_row_scene, clause_row_scene, false)
	_root_group.changed.connect(_apply_condition)

	_rebuild_action_rows()
	_loading = false
	_refresh_texts()
	_update_pass_state()
	_apply_read_only(Globals.online_client)

## One row per action of the rule, in order
func _rebuild_action_rows() -> void:
	for child in _action_holder.get_children():
		_action_holder.remove_child(child)
		child.queue_free()
	if _policy == null:
		return
	for i in _policy.actions.size():
		var action := _policy.actions[i]
		if action == null:
			continue
		var row: PolicyActionRow = action_row_scene.instantiate()
		_action_holder.add_child(row)
		row.setup(action, i == 0)
		row.changed.connect(_after_edit)
		row.remove_requested.connect(_on_action_remove.bind(action))
		row.move_requested.connect(_on_action_move.bind(action))

func _clear_conditions() -> void:
	if _root_group != null:
		_condition_holder.remove_child(_root_group)
		_root_group.queue_free()
		_root_group = null

## Rebuilds the draft's Condition from the group tree (an empty tree = no condition = matches everyone)
func _apply_condition() -> void:
	if _loading or _policy == null or _root_group == null:
		return
	_policy.condition = _root_group.to_condition()
	_after_edit()

func _on_name_changed(text: String) -> void:
	if _loading or _policy == null:
		return
	_policy.policy_name = text
	_after_edit()

func _set_flag(property: String, on: bool) -> void:
	if _loading or _policy == null:
		return
	_policy.set(property, on)
	_after_edit()

func _on_add_action_pressed() -> void:
	if _loading or _policy == null:
		return
	_policy.actions.append(Action.new_assign_gather())
	_rebuild_action_rows()
	_after_edit()

func _on_action_remove(action: Action) -> void:
	if _policy == null:
		return
	_policy.actions.erase(action)
	_rebuild_action_rows()
	_after_edit()

func _on_action_move(direction: int, action: Action) -> void:
	if _policy == null:
		return
	var i := _policy.actions.find(action)
	var j := i + direction
	if i < 0 or j < 0 or j >= _policy.actions.size():
		return
	_policy.actions.remove_at(i)
	_policy.actions.insert(j, action)
	_rebuild_action_rows()
	_after_edit()

## Any change by the player: it only touches the draft and marks it as having unpassed changes
func _after_edit() -> void:
	if _loading or _policy == null:
		return
	_dirty = true
	_style_draft_item()
	_refresh_texts()
	_update_pass_state()


# --- Passing the policy ------------------------------------------------------------------------------------------

## A policy needs a name and at least one action before it can be passed
func _can_pass() -> bool:
	if _policy == null or _policy.policy_name.strip_edges() == "":
		return false
	for action in _policy.actions:
		if action != null:
			return true
	return false

## The PASS POLICY button is live only for a passable draft with something to pass; the line beside it says where things stand
func _update_pass_state() -> void:
	if _policy == null:
		return
	if Globals.online_client:
		_pass_button.disabled = true
		_urgency_picker.disabled = true
		_pass_status.text = "Read-only online (host manages rules)."
		PolicyCatalog.tint(_pass_status, PolicyCatalog.COLOR_MUTED)
		return
	var valid := _can_pass()
	var pending := _dirty or _new_draft
	_pass_button.disabled = not (valid and pending)
	_urgency_picker.disabled = not (valid and pending)
	if not valid:
		_pass_status.text = "Add a name and an action to pass this."
		PolicyCatalog.tint(_pass_status, PolicyCatalog.COLOR_WARN if _dirty else PolicyCatalog.COLOR_MUTED)
	elif pending:
		_pass_status.text = "Unpassed changes."
		PolicyCatalog.tint(_pass_status, PolicyCatalog.COLOR_KEYWORD)
	else:
		var heard := PolicyEngine.awareness()
		var total := int(heard["total"])
		var informed := int(heard["informed"])
		if informed < total:
			_pass_status.text = "Passed: %d of %d citizens have read the notices." % [informed, total]
			PolicyCatalog.tint(_pass_status, PolicyCatalog.COLOR_KEYWORD)
		else:
			_pass_status.text = "Passed: citizens follow this."
			PolicyCatalog.tint(_pass_status, PolicyCatalog.COLOR_YES)

func _on_policies_changed() -> void:
	if not Globals.online_client or not is_open():
		return
	var start: Policy = _source if PolicyEngine.policies.has(_source) else (PolicyEngine.policies[0] if not PolicyEngine.policies.is_empty() else null)
	_load_policy(start)

func _apply_read_only(ro: bool) -> void:
	_new_button.disabled = ro
	_reset_button.disabled = ro
	_add_action_button.disabled = ro
	_name_edit.editable = not ro
	_enabled_check.disabled = ro
	_idle_check.disabled = ro
	_survival_check.disabled = ro
	_update_buttons()
	if ro:
		_set_controls_disabled(_condition_holder, true)
		_set_controls_disabled(_action_holder, true)

func _set_controls_disabled(node: Node, disabled: bool) -> void:
	for child in node.get_children():
		if child is BaseButton:
			(child as BaseButton).disabled = disabled
		elif child is LineEdit:
			(child as LineEdit).editable = not disabled
		elif child is SpinBox:
			(child as SpinBox).editable = not disabled
		_set_controls_disabled(child, disabled)

## The urgency picker only ever holds the choice for the pass in hand: it goes back to Routine whenever a rule is opened or passed
func _set_urgency(urgency: int) -> void:
	_urgency = urgency
	_urgency_picker.select(urgency)

func _on_urgency_selected(index: int) -> void:
	_urgency = _urgency_picker.get_item_id(index)

## Makes the draft official: a new policy joins the rule book, an existing one is overwritten with the draft
func _on_pass_pressed() -> void:
	if not _can_pass() or not (_dirty or _new_draft):
		return
	if _new_draft:
		var rule := _policy
		PolicyEngine.add_policy(rule)
		PolicyEngine.announce(rule, null, _urgency)
		_source = rule
		_new_draft = false
		_policy = rule.clone() # the draft stays a separate copy from here on
		_dirty = false
		_rebuild_list()
		_load_form()
	else:
		var before := _source.clone() # what the rule said until now: citizens who have not heard of the change keep following it
		_source.copy_rule_from(_policy)
		PolicyEngine.announce(_source, before, _urgency)
		_dirty = false
		_set_urgency(PolicyEngine.Urgency.ROUTINE)
		PolicyEngine.policies_changed.emit()
		_rebuild_list()
		_update_pass_state()


# --- Sentence, live preview and Data Hub -------------------------------------------------------------------------

func _refresh_texts() -> void:
	_sentence.text = PolicyCatalog.describe(_policy, true) if _policy != null else ""
	_refresh_preview()

func _citizens() -> Array:
	var found: Array = []
	var builder = Globals.builder
	if builder != null and not Globals.online_client:
		for citizen in builder.citizens:
			if is_instance_valid(citizen):
				found.append(citizen)
		return found
	for node in get_tree().get_nodes_in_group("citizen"):
		if is_instance_valid(node) and not bool(node.get("is_corpse")) and node.get("data") != null:
			found.append(node)
	return found

func _refresh_preview() -> void:
	if _policy == null:
		_preview.text = ""
		return
	if _new_draft and _policy.condition == null and _policy.actions.is_empty():
		_preview.text = PolicyCatalog.paint("A blank policy. Add conditions and actions, then pass it.", PolicyCatalog.COLOR_MUTED, true)
		return
	var citizens := _citizens()
	if citizens.is_empty():
		_preview.text = PolicyCatalog.paint("No citizens to test this rule on yet.", PolicyCatalog.COLOR_MUTED, true)
		return
	var matches := PolicyEngine.find_matches(_policy.condition, citizens)
	var text := "Fits %s of %d citizens right now" % [
		PolicyCatalog.paint(str(matches.size()), PolicyCatalog.COLOR_VALUE, true), citizens.size()]
	if not matches.is_empty():
		var names: Array[String] = []
		for citizen in matches.slice(0, MAX_NAMES_SHOWN):
			names.append(PolicyCatalog.paint(citizen.data.citizen_name, PolicyCatalog.COLOR_NAME, true))
		text += ": " + ", ".join(names)
		if matches.size() > MAX_NAMES_SHOWN:
			text += " and %d more" % (matches.size() - MAX_NAMES_SHOWN)
	text += "."
	if not _policy.enabled:
		text += " " + PolicyCatalog.paint("(The rule is switched off.)", PolicyCatalog.COLOR_MUTED, true)
	_preview.text = text

## Red when a stat is low, amber when middling, green when healthy
func _stat_color(value: float) -> Color:
	if value < STAT_BAD_BELOW:
		return PolicyCatalog.COLOR_BAD
	if value < STAT_WARN_BELOW:
		return PolicyCatalog.COLOR_WARN
	return PolicyCatalog.COLOR_GOOD

func _setup_hub_subnav() -> void:
	_hub_tab_root = _hub_tree.get_parent()
	if _hub_tab_root == null:
		return
	var subnav := HBoxContainer.new()
	subnav.add_theme_constant_override("separation", 8)
	_hub_overview_btn = Button.new()
	_hub_overview_btn.text = "Overview"
	_hub_overview_btn.toggle_mode = true
	_hub_overview_btn.pressed.connect(_set_hub_subtab.bind(0))
	_hub_jobs_btn = Button.new()
	_hub_jobs_btn.text = "Jobs"
	_hub_jobs_btn.toggle_mode = true
	_hub_jobs_btn.pressed.connect(_set_hub_subtab.bind(1))
	subnav.add_child(_hub_overview_btn)
	subnav.add_child(_hub_jobs_btn)
	_hub_tab_root.add_child(subnav)
	_hub_tab_root.move_child(subnav, 0)

	_jobs_scroll = ScrollContainer.new()
	_jobs_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_jobs_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_jobs_scroll.visible = false
	_jobs_container = VBoxContainer.new()
	_jobs_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_jobs_container.add_theme_constant_override("separation", 10)
	_jobs_scroll.add_child(_jobs_container)
	_hub_tab_root.add_child(_jobs_scroll)
	_set_hub_subtab(0)

func _set_hub_subtab(index: int) -> void:
	_hub_subtab = index
	if _hub_overview_btn != null:
		_hub_overview_btn.set_pressed_no_signal(index == 0)
	if _hub_jobs_btn != null:
		_hub_jobs_btn.set_pressed_no_signal(index == 1)
	_hub_tree.visible = index == 0
	if _jobs_scroll != null:
		_jobs_scroll.visible = index == 1
	if _hub_tab_root != null and _tabs.get_current_tab_control() == _hub_tab_root:
		_subtitle.text = JOBS_SUBTITLE if index == 1 else HUB_SUBTITLE
	_jobs_signature = ""
	_refresh_hub()

func _on_hub_button_clicked(item: TreeItem, column: int, _id: int, _mouse_button_index: int) -> void:
	if item == null or column != 0:
		return
	_last_hub_button_click_msec = Time.get_ticks_msec()
	var citizen = item.get_metadata(1)
	var selector := get_tree().get_first_node_in_group("citizen_selector")
	if is_instance_valid(citizen) and selector != null and selector.has_method("track_citizen"):
		selector.track_citizen(citizen)
		_refresh_hub()

## Clicking a row in the Data Hub selects that citizen and tracks them: they are outlined through walls once the editor is closed
func _on_hub_row_selected() -> void:
	if Time.get_ticks_msec() - _last_hub_button_click_msec < 50:
		return
	var item := _hub_tree.get_selected()
	if item == null:
		return
	var citizen = item.get_metadata(1)
	var selector := get_tree().get_first_node_in_group("citizen_selector")
	if is_instance_valid(citizen) and selector != null and selector.has_method("track_citizen"):
		selector.track_citizen(citizen)
		_refresh_hub()

func _refresh_hub() -> void:
	if not is_open() or _hub_tab_root == null or _tabs.get_current_tab_control() != _hub_tab_root:
		return
	var citizens := _citizens()
	var selector := get_tree().get_first_node_in_group("citizen_selector")
	var tracked = selector.get("tracked_citizen") if selector != null else null
	if _hub_subtab == 1:
		_refresh_jobs()
		_update_hub_summary(citizens)
		return
	var root := _hub_tree.get_root()
	# Rows are reused between refreshes so the scroll position doesn't jump; only a change in population rebuilds them
	if root == null or root.get_child_count() != citizens.size():
		_hub_tree.clear()
		root = _hub_tree.create_item()
		for i in citizens.size():
			_hub_tree.create_item(root)
	var item := root.get_first_child()
	for citizen in citizens:
		if item.get_button_count(0) == 0:
			item.add_button(0, EYE_TRACK_ICON, 0, false, "Track citizen")
		item.set_button_color(0, 0, PolicyCatalog.COLOR_GOOD if tracked == citizen else PolicyCatalog.COLOR_MUTED)
		item.set_metadata(0, citizen)
		item.set_text(1, citizen.data.citizen_name)
		item.set_metadata(1, citizen) # clicking the row or eye tracks this citizen
		item.set_custom_color(1, PolicyCatalog.COLOR_NAME)
		item.set_text(2, str(PolicyEngine.get_field(citizen, "age")))
		item.set_custom_color(2, PolicyCatalog.COLOR_VALUE)
		for i in range(3, 8):
			var field: String = HUB_COLUMNS[i].to_lower()
			var value := float(PolicyEngine.get_field(citizen, field))
			item.set_text(i, str(roundi(value)))
			item.set_custom_color(i, _stat_color(value))
		var informed: bool = not bool(citizen.get("net_uninformed")) if bool(citizen.get("is_puppet")) else citizen.data.known_policy_version >= PolicyEngine.board_version
		item.set_text(8, "Yes" if informed else "No")
		item.set_custom_color(8, PolicyCatalog.COLOR_GOOD if informed else PolicyCatalog.COLOR_WARN)
		item.set_text(9, str(PolicyEngine.get_field(citizen, "task")))
		item.set_custom_color(9, PolicyCatalog.COLOR_ACTION)
		var job := str(PolicyEngine.get_field(citizen, "job"))
		item.set_text(10, job if job != "" else "-")
		item.set_custom_color(10, PolicyCatalog.COLOR_VALUE if job != "" else PolicyCatalog.COLOR_MUTED)
		item = item.get_next()
	_update_hub_summary(citizens)

func _update_hub_summary(citizens: Array) -> void:
	if citizens.is_empty():
		_hub_summary.text = PolicyCatalog.paint("Nobody lives here yet.", PolicyCatalog.COLOR_MUTED, true)
		return
	var totals := {"health": 0.0, "hunger": 0.0, "energy": 0.0, "happiness": 0.0, "approval": 0.0}
	for citizen in citizens:
		for field in totals.keys():
			totals[field] += float(PolicyEngine.get_field(citizen, field))
	var n := float(citizens.size())
	var parts: Array[String] = []
	for stat in ["health", "hunger", "energy", "happiness", "approval"]:
		var average: float = totals[stat] / n
		parts.append("%s %s" % [stat, PolicyCatalog.paint(str(roundi(average)), _stat_color(average), true)])
	_hub_summary.text = "Population %s  |  average %s" % [
		PolicyCatalog.paint(str(citizens.size()), PolicyCatalog.COLOR_VALUE, true), ", ".join(parts)]

func _leader_picker_open() -> bool:
	for picker in _leader_pickers:
		if is_instance_valid(picker) and picker.get_popup().visible:
			return true
	return false

## Refreshes the "Name (task)" labels without rebuilding the Jobs page
func _update_jobs_task_labels(citizens: Array) -> void:
	for c in citizens:
		var lbl = _jobs_task_labels.get(c.data.id)
		if is_instance_valid(lbl):
			lbl.text = "%s (%s)" % [c.data.citizen_name, c.task_name()]

func _refresh_jobs(force := false) -> void:
	if _jobs_container == null:
		return
	var citizens := _citizens()
	var unlocked := PolicyEngine.is_jobs_unlocked()
	var ro := Globals.online_client
	var sig_parts: Array[String] = [str(unlocked), str(ro), str(PolicyEngine.job_leaders)]
	for c in citizens:
		sig_parts.append("%s:%s" % [c.data.id, c.data.job]) # structure only: task names are updated in place below
	var sig := "|".join(sig_parts)
	if not force and sig == _jobs_signature:
		_update_jobs_task_labels(citizens)
		return
	if not force and _leader_picker_open():
		# Keep an open picker alive (the signature stays stale, so the page rebuilds on the first refresh after it closes)
		_update_jobs_task_labels(citizens)
		return
	_jobs_signature = sig
	_jobs_task_labels.clear()
	_leader_pickers.clear()

	for child in _jobs_container.get_children():
		_jobs_container.remove_child(child)
		child.queue_free()

	if not unlocked:
		var lock_lbl := Label.new()
		lock_lbl.text = "Jobs are locked. Research 'Division of Labor' in Innovation to unlock long-term job roles and job leaders."
		lock_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		PolicyCatalog.tint(lock_lbl, PolicyCatalog.COLOR_WARN)
		_jobs_container.add_child(lock_lbl)
		return

	if ro:
		var ro_lbl := Label.new()
		ro_lbl.text = "Read-only online (the host manages job assignments and leaders)."
		PolicyCatalog.tint(ro_lbl, PolicyCatalog.COLOR_MUTED)
		_jobs_container.add_child(ro_lbl)

	var leaders_header := Label.new()
	leaders_header.text = "Job Leaders (+20% speed, +25% work speed)"
	PolicyCatalog.tint(leaders_header, PolicyCatalog.COLOR_KEYWORD)
	_jobs_container.add_child(leaders_header)

	for role in PolicyCatalog.JOB_ROLES:
		var role_id: String = role["id"]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := Label.new()
		lbl.text = role["leader"]
		lbl.custom_minimum_size = Vector2(180, 0)
		PolicyCatalog.tint(lbl, PolicyCatalog.COLOR_NAME)
		row.add_child(lbl)

		var picker := OptionButton.new()
		picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		picker.disabled = ro
		picker.add_item("None", 0)
		picker.set_item_metadata(0, "")
		var current_leader: String = PolicyEngine.leader_of(role_id)
		var selected_idx := 0
		var idx := 1
		for c in citizens:
			if c.data.job == role_id:
				picker.add_item(c.data.citizen_name, idx)
				picker.set_item_metadata(idx, c.data.id)
				if c.data.id == current_leader:
					selected_idx = idx
				idx += 1
		picker.select(selected_idx)
		if picker.item_count == 1:
			picker.set_item_text(0, "None (assign a %s first)" % role_id)
		picker.item_selected.connect(func(sel: int) -> void:
			var cid := str(picker.get_item_metadata(sel))
			PolicyEngine.set_job_leader(role_id, cid)
			_refresh_jobs(true)
		)
		row.add_child(picker)
		_leader_pickers.append(picker)
		_jobs_container.add_child(row)

	var assign_header := Label.new()
	assign_header.text = "Assign Jobs"
	PolicyCatalog.tint(assign_header, PolicyCatalog.COLOR_KEYWORD)
	_jobs_container.add_child(assign_header)

	for c in citizens:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var name_lbl := Label.new()
		name_lbl.text = "%s (%s)" % [c.data.citizen_name, c.task_name()]
		name_lbl.custom_minimum_size = Vector2(210, 0)
		_jobs_task_labels[c.data.id] = name_lbl
		PolicyCatalog.tint(name_lbl, PolicyCatalog.COLOR_NAME)
		row.add_child(name_lbl)

		var none_btn := Button.new()
		none_btn.text = "None"
		none_btn.toggle_mode = true
		none_btn.button_pressed = c.data.job == ""
		none_btn.disabled = ro
		none_btn.pressed.connect(func() -> void:
			PolicyEngine.clear_citizen_job(c)
			_refresh_jobs(true)
		)
		row.add_child(none_btn)

		for role in PolicyCatalog.JOB_ROLES:
			var role_id: String = role["id"]
			var btn := Button.new()
			btn.text = role_id
			btn.toggle_mode = true
			btn.button_pressed = c.data.job == role_id
			btn.disabled = ro
			btn.pressed.connect(func() -> void:
				PolicyEngine.assign_job_role(c, role_id)
				_refresh_jobs(true)
			)
			row.add_child(btn)
		_jobs_container.add_child(row)
