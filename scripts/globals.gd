extends Node3D

## Autoload. Scene singletons register themselves here in _ready() so other
## scripts can reach them directly instead of searching the tree or groups.
## Player stats (health, energy) live on the Player itself -- read them via
## Globals.player or connect to Player.health_changed.

var dev_mode := false
var mobile_move := Vector2.ZERO
var mobile_sprint := false
var mobile_joystick_touch := -1

func is_mobile() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios") or DisplayServer.is_touchscreen_available()

var player: CharacterBody3D = null
var builder: Node = null
var day_night: Node = null # the DayNightCycle: the game's clock (see game_days)
var innovation: Innovation = null # the society's insight pool and known discoveries

## Set by the main menu (scripts/main_menu.gd) before it loads the game scene: Network then skips its own name dialog and joins
## with `menu_player_name` (or plays alone when `menu_offline`). All false when the game scene is run directly from the editor.
var came_from_menu := false
var menu_player_name := ""
var menu_offline := false
## Set by the competitive waiting room: GD-Sync is already connected and inside the lobby when the game scene loads
var menu_in_lobby := false
## The colour chosen in the competitive waiting room (null otherwise); Network keeps it for the game
var menu_player_color = null
## "coop", "peaceful" or "competitive", chosen on the menu (offline play is always peaceful)
var game_mode := "coop"

## Each mode has its own set of lobbies, so players of different modes never meet
func lobby_prefix() -> String:
	return "TheUnrulyFew" + String({"peaceful": "P", "competitive": "C"}.get(game_mode, ""))
var menu_backdrop_angle := deg_to_rad(20.0)
var menu_backdrop_time := 0.0
## The world picked on the lobby page (scripts/lobby_browser.gd): join this lobby, or open a new one. Both unset = Network picks one itself.
var menu_lobby := ""
var menu_create_lobby := false
## Optional name typed on the lobby page for a world about to be created (empty = Network makes "<player>'s Tribe")
var menu_world_title := ""
## Guests don't choose a name: one generic name ("guest0042") is made per session and kept until the game closes
var guest_name := ""

func get_guest_name() -> String:
	if guest_name.is_empty():
		guest_name = "guest%04d" % randi_range(1, 9999)
	return guest_name

## Multiplayer (set by Network in its _ready). With GD-Sync the lobby's host (a player, not a dedicated server) runs the
## world's simulation -- the Builder and every citizen's AI. Clients get their citizens as puppets replicated from the host.
var hosting_world := false
var online_client := false
## One-off message the main menu shows (then clears), e.g. why the player was dropped from a server
var menu_notice := ""
var network: Node = null
var world_sync: Node = null

## True only when playing on your own copy of the world: the game found no server to join and fell back to standalone
## (Network._standalone). Anything that would desync other players (the game-speed control) is for this case only.
func is_offline() -> bool:
	return network != null and not online_client and bool(network.get("_standalone"))

## Game over: the player died or every citizen did. The GameOver screen listens and takes over.
signal game_over(reason: String)
var is_game_over := false

func trigger_game_over(reason: String) -> void:
	if is_game_over:
		return
	is_game_over = true
	game_over.emit(reason)

## Where the player is pointing on screen: the mouse, or the screen centre while shift lock has the mouse captured.
func aim_position() -> Vector2:
	var vp := get_viewport()
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return vp.get_visible_rect().size * 0.5
	return vp.get_mouse_position()

func register_player(p: CharacterBody3D) -> void:
	player = p

func register_builder(b: Node) -> void:
	builder = b

func register_day_night(d: Node) -> void:
	day_night = d

func register_innovation(i: Innovation) -> void:
	innovation = i

func clear_innovation(i: Innovation) -> void:
	if innovation == i:
		innovation = null

func clear_player(p: CharacterBody3D) -> void:
	if player == p:
		player = null

func clear_builder(b: Node) -> void:
	if builder == b:
		builder = null

func clear_day_night(d: Node) -> void:
	if day_night == d:
		day_night = null

func is_gameplay_input_blocked() -> bool:
	for blocker in get_tree().get_nodes_in_group("gameplay_input_blocker"):
		if blocker.has_method("is_open") and bool(blocker.call("is_open")):
			return true
	return false

func cancel_gameplay_input() -> void:
	if player != null and player.has_method("cancel_gameplay_input"):
		player.call("cancel_gameplay_input")
	var view_node := get_tree().get_first_node_in_group("view")
	if view_node != null and view_node.has_method("cancel_gameplay_input"):
		view_node.call("cancel_gameplay_input")

## In-game days elapsed since the game started (a fraction while a day is in progress; 0.0 without a day/night cycle).
## Regrowth and births count time in these, so they follow the day length and stand still while the clock is stopped.
func game_days() -> float:
	return day_night.total_days if day_night != null else 0.0

func get_player_position() -> Vector3:
	if player:
		return player.global_position
	push_warning("Globals.gd: No player detected, returning Vector3.ZERO")
	return Vector3.ZERO
