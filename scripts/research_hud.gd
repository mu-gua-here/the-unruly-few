extends CanvasLayer
class_name ResearchHUD

## The research icon under the clock (opens the ResearchWindow) and the "Discovered" notice that shows for a few seconds when the
## tribe finishes a discovery. All the nodes are in main.tscn (ResearchHUD); this only wires them.

const OPEN_ACTION := &"open_research"

@export var innovation: Innovation
@export var window: ResearchWindow
@export var icon_button: Button
@export var toast_panel: Control
@export var toast_label: RichTextLabel
@export var toast_seconds := 5.0

var _toast_left := 0.0

func _ready() -> void:
	if innovation == null:
		push_warning("ResearchHUD: no Innovation node assigned")
		return
	icon_button.pressed.connect(_on_icon_pressed)
	innovation.discovery_completed.connect(_on_discovery_completed)
	toast_panel.visible = false

func _process(delta: float) -> void:
	if _toast_left > 0.0:
		_toast_left -= delta
		if _toast_left <= 0.0:
			toast_panel.visible = false
	_update_tooltip()

func _update_tooltip() -> void:
	if icon_button == null or innovation == null:
		return
	var unlocked := innovation.get_known_ids().size()
	var total := innovation.discoveries.size()
	var text := "Tribal Wisdom [G] — %d/%d discovered" % [unlocked, total]
	if innovation.researching != null:
		var pct := roundi(innovation.get_progress() * 100.0)
		text += "\nResearching: %s (%d%%)" % [innovation.researching.get_display_name(), pct]
	elif total > 0 and unlocked < total:
		text += "\nUnlocks new buildings, zones & jobs"
	if icon_button.tooltip_text != text:
		icon_button.tooltip_text = text

func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or not event.is_action_pressed(OPEN_ACTION):
		return
	if get_tree().paused or Globals.is_gameplay_input_blocked():
		return
	if window != null:
		get_viewport().set_input_as_handled()
		window.open()

func _on_icon_pressed() -> void:
	if window != null:
		window.open()

func _on_discovery_completed(d: Discovery) -> void:
	toast_label.text = "[center][font_size=30]%s[/font_size]\n%s[/center]" % [
			PolicyCatalog.paint("Discovered: " + d.get_display_name(), PolicyCatalog.COLOR_KEYWORD, true),
			PolicyCatalog.paint(d.description, PolicyCatalog.COLOR_VALUE, true)]
	toast_panel.visible = true
	_toast_left = toast_seconds
