extends Node

## Manages optional GD-Sync player accounts and cloud-saved player data
## (account name, colour, stats: health/hunger/energy, and carried inventory).
##
## Hybrid flow:
## - Guests can play without signing in (progress is not saved to the cloud).
## - Signed-in players automatically restore their session on launch, sync their
##   player profile document ("player/profile") on login, and save it back when
##   returning to the menu or quitting.

signal auth_changed(logged_in: bool, username: String)

const PROFILE_DOC_PATH := "player/profile"
const SESSION_VALID_SECONDS := 86400.0 * 7.0 # 7 days
const SAVE_VERSION := 1
const CONNECT_TIMEOUT := 20.0 # seconds to wait for GD-Sync to connect

var username := ""
var email := ""
var cached_profile: Dictionary = {}
var _busy := false
var _session_checked := false
var _restore_cancelled := false
var _starting := false # start_multiplayer() was called and the connection is still being made


func is_logged_in() -> bool:
	return GDSync.account_is_logged_in()


func is_busy() -> bool:
	return _busy


func cancel_session_restore() -> void:
	_restore_cancelled = true


## Attempts to restore a previously saved GD-Sync login session on startup.
func try_restore_session() -> bool:
	if _session_checked:
		return is_logged_in()
	_session_checked = true
	_restore_cancelled = false
	if is_logged_in():
		username = _read_account_username()
		email = _read_account_email()
		await load_player_data()
		auth_changed.emit(true, username)
		return true
	if not FileAccess.file_exists("user://GD-Sync/DataController.conf") and not GDSync.is_active():
		return false
	_busy = true
	if not await _ensure_gdsync_connected():
		_busy = false
		_session_checked = false # no connection yet: the next visit to the menu may try again (the saved session is kept)
		return false
	if _restore_cancelled:
		_busy = false
		return false
	var code: int = await GDSync.account_login_from_session(SESSION_VALID_SECONDS)
	_busy = false
	if _restore_cancelled:
		if code == ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.SUCCESS:
			var data_controller = GDSync._data_controller
			if data_controller != null:
				data_controller.previous_token = data_controller.login_token
				data_controller.logged_in = false
				data_controller.safe_quit = true
				get_tree().set_auto_accept_quit(true)
			_session_checked = false
		return false
	if code == ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.SUCCESS:
		username = _read_account_username()
		email = _read_account_email()
		await load_player_data()
		auth_changed.emit(true, username)
		return true
	return false


## Signs in with email + password. Returns {"ok": bool, "error": String, "needs_verification": bool}.
func login(user_email: String, password: String) -> Dictionary:
	if _busy:
		return {"ok": false, "error": "Please wait...", "needs_verification": false}
	_busy = true
	if not await _ensure_gdsync_connected():
		_busy = false
		return {"ok": false, "error": "Could not reach GD-Sync server.", "needs_verification": false}
	var res: Dictionary = await GDSync.account_login(user_email.strip_edges(), password, SESSION_VALID_SECONDS)
	_busy = false
	var code: int = int(res.get("Code", -1))
	if code == ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.SUCCESS:
		username = _read_account_username()
		email = user_email.strip_edges()
		await load_player_data()
		auth_changed.emit(true, username)
		return {"ok": true, "error": "", "needs_verification": false}
	if code == ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.NOT_VERIFIED:
		email = user_email.strip_edges()
		return {"ok": false, "error": "Email not verified. Enter the code sent to your email.", "needs_verification": true}
	return {"ok": false, "error": _login_error_text(code, res), "needs_verification": false}


## Creates a new account and signs in automatically (or prompts for verification if enabled on the database).
func register(user_email: String, desired_username: String, password: String) -> Dictionary:
	if _busy:
		return {"ok": false, "error": "Please wait...", "needs_verification": false}
	var clean_email := user_email.strip_edges()
	var clean_user := desired_username.strip_edges()
	_busy = true
	if not await _ensure_gdsync_connected():
		_busy = false
		return {"ok": false, "error": "Could not reach GD-Sync server.", "needs_verification": false}
	var code: int = await GDSync.account_create(clean_email, clean_user, password)
	_busy = false
	if code != ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.SUCCESS:
		return {"ok": false, "error": _creation_error_text(code), "needs_verification": false}

	# Immediately log in so the player doesn't have to enter credentials twice.
	var login_res := await login(clean_email, password)
	if login_res["ok"]:
		username = clean_user if username.is_empty() else username
		await save_initial_profile(username)
	return login_res


## Verifies an email with the 10-minute code and logs in automatically.
func verify_email(user_email: String, code_text: String) -> Dictionary:
	if _busy:
		return {"ok": false, "error": "Please wait..."}
	_busy = true
	if not await _ensure_gdsync_connected():
		_busy = false
		return {"ok": false, "error": "Could not reach GD-Sync server."}
	var code: int = await GDSync.account_verify(user_email.strip_edges(), code_text.strip_edges(), SESSION_VALID_SECONDS)
	if code != ENUMS.ACCOUNT_VERIFICATION_RESPONSE_CODE.SUCCESS:
		_busy = false
		return {"ok": false, "error": _verify_error_text(code)}

	# account_verify() only stores the session token; it never marks the player as logged in (DataController.logged_in).
	# Promote that token to the stored session and sign in from it, so profile load/save/restore see a real login.
	var data_controller = GDSync._data_controller
	if data_controller == null or String(data_controller.login_token).is_empty():
		_busy = false
		return {"ok": false, "error": "Verified, but sign-in failed. Please sign in with your password."}
	data_controller.previous_token = data_controller.login_token
	var login_code: int = await GDSync.account_login_from_session(SESSION_VALID_SECONDS)
	_busy = false
	if login_code != ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.SUCCESS or not is_logged_in():
		return {"ok": false, "error": "Verified, but sign-in failed. Please sign in with your password."}
	username = _read_account_username()
	email = user_email.strip_edges()
	await load_player_data()
	auth_changed.emit(true, username)
	return {"ok": true, "error": ""}


## Logs out and clears cached cloud data.
func logout() -> void:
	if _busy or not is_logged_in():
		return
	_busy = true
	if await _ensure_gdsync_connected():
		await GDSync.account_logout()
	_busy = false
	username = ""
	email = ""
	cached_profile.clear()
	auth_changed.emit(false, "")


## Downloads the player's cloud profile ("player/profile").
func load_player_data() -> Dictionary:
	if not is_logged_in():
		return {}
	if not await _ensure_gdsync_connected():
		return cached_profile
	var res: Dictionary = await GDSync.account_get_document(PROFILE_DOC_PATH)
	var code: int = int(res.get("Code", -1))
	if code == ENUMS.ACCOUNT_GET_DOCUMENT_RESPONSE_CODE.SUCCESS:
		var doc = res.get("Result", {})
		if doc is Dictionary:
			cached_profile = doc.duplicate(true)
			if cached_profile.has("account_name") and String(cached_profile["account_name"]) != "":
				username = String(cached_profile["account_name"])
			return cached_profile
	elif code == ENUMS.ACCOUNT_GET_DOCUMENT_RESPONSE_CODE.DOESNT_EXIST:
		cached_profile = {}
	return cached_profile


## Creates a starter profile document right after sign-up.
func save_initial_profile(account_name: String) -> bool:
	if not is_logged_in():
		return false
	if not await _ensure_gdsync_connected():
		return false
	var doc := {
		"version": SAVE_VERSION,
		"account_name": account_name,
		"color": "",
		"stats": {
			"health": 100.0,
			"hunger": 100.0,
			"energy": 100.0,
		},
		"inventory": [],
		"updated_unix": int(Time.get_unix_time_from_system()),
	}
	var code: int = await GDSync.account_document_set(PROFILE_DOC_PATH, doc, false)
	if code == ENUMS.ACCOUNT_DOCUMENT_SET_RESPONSE_CODE.SUCCESS:
		cached_profile = doc
		return true
	return false


## Captures the local player's current name, colour, stats, and carried inventory and saves to GD-Sync.
func save_player_data() -> bool:
	if not is_logged_in():
		return false
	var player_node = Globals.player
	var net_node = Globals.network
	var display_name := username
	if net_node != null and String(net_node.get("player_name")) != "":
		display_name = String(net_node.get("player_name"))
	elif not Globals.menu_player_name.is_empty():
		display_name = Globals.menu_player_name

	var color_hex := String(cached_profile.get("color", ""))
	if net_node != null and net_node.get("player_color") is Color:
		color_hex = (net_node.get("player_color") as Color).to_html(false)

	var stats := {
		"health": 100.0,
		"hunger": 100.0,
		"energy": 100.0,
	}
	var inventory: Array[String] = []
	if player_node != null and is_instance_valid(player_node):
		stats["health"] = float(player_node.get("health"))
		stats["hunger"] = float(player_node.get("hunger"))
		stats["energy"] = float(player_node.get("energy"))
		if player_node.has_method("_carried_props"):
			for prop in player_node._carried_props(Globals.online_client):
				if is_instance_valid(prop):
					var rtype := String(prop.get_meta("resource_type", ""))
					if rtype != "":
						inventory.append(rtype)

	var doc := {
		"version": SAVE_VERSION,
		"account_name": display_name,
		"color": color_hex,
		"stats": stats,
		"inventory": inventory,
		"updated_unix": int(Time.get_unix_time_from_system()),
	}
	if not await _ensure_gdsync_connected():
		return false
	var code: int = await GDSync.account_document_set(PROFILE_DOC_PATH, doc, false)
	if code == ENUMS.ACCOUNT_DOCUMENT_SET_RESPONSE_CODE.SUCCESS:
		cached_profile = doc
		return true
	push_warning("CloudAccount: failed to save player profile (code=%d)" % code)
	return false


## Applies cached cloud stats & inventory onto the spawned Player node.
func apply_to_player(player_node: Node) -> void:
	if not is_logged_in() or player_node == null or not is_instance_valid(player_node):
		return
	if cached_profile.is_empty():
		await load_player_data()
	if cached_profile.is_empty():
		return

	var stats = cached_profile.get("stats", {})
	if stats is Dictionary:
		var max_hp := float(player_node.get("max_health"))
		var max_hu := float(player_node.get("max_hunger"))
		var max_en := float(player_node.get("max_energy"))
		if stats.has("health"):
			var hud := player_node.get_tree().get_first_node_in_group("player_hud") if player_node.is_inside_tree() else null
			if hud != null and hud.has_method("suppress_next_hit_flash"):
				hud.suppress_next_hit_flash()
			player_node.set("health", clampf(float(stats["health"]), 20.0, max_hp))
		if stats.has("hunger"):
			player_node.set("hunger", clampf(float(stats["hunger"]), 10.0, max_hu))
		if stats.has("energy"):
			player_node.set("energy", clampf(float(stats["energy"]), 10.0, max_en))

	# Restore carried inventory items in offline/host mode (clients do not own world props).
	if not Globals.online_client and Globals.builder != null:
		var inv = cached_profile.get("inventory", [])
		var b := Globals.builder as Builder
		if inv is Array and b != null:
			if not b.world_physics_ready:
				await b.physics_ready
				if not is_instance_valid(player_node) or not is_instance_valid(b) or Globals.online_client:
					return
			var held: Array = player_node.get("_held_props")
			if held is Array:
				for existing in held:
					if is_instance_valid(existing):
						(existing as ResourceProp).consume()
				held.clear()
				for rtype_var in inv:
					if held.size() >= ResourceProp.MAX_PLAYER_CARRY:
						break
					var rtype := String(rtype_var)
					if rtype.is_empty():
						continue
					var prop := b.spawn_single_prop(player_node.global_position, rtype, 1, true)
					if prop != null:
						prop.grab()
						held.append(prop)


func saved_color_or_null():
	var hex := String(cached_profile.get("color", ""))
	if hex.is_empty():
		return null
	return Color.html(hex)


func _is_https_ready() -> bool:
	return GDSync.is_active() and GDSync.get_client_id() >= 0 and GDSync._https_controller != null and not String(GDSync._https_controller.active_lb).is_empty()


func is_starting() -> bool:
	var cc = GDSync._connection_controller
	return _starting or (cc != null and cc.status != ENUMS.CONNECTION_STATUS.DISABLED)


func _ensure_gdsync_connected() -> bool:
	if _is_https_ready():
		return true
	# GDSync.is_active() is only true once the connection is up, NOT while it is still being made. So "not active" right after
	# start_multiplayer() means "connecting", never "failed": the failure signal is what says it did not work.
	var state := {"failed": false}
	var on_failed := func(_error: int = 0) -> void: state["failed"] = true
	GDSync.connection_failed.connect(on_failed)
	if not GDSync.is_active() and not is_starting():
		_starting = true
		GDSync.start_multiplayer()
	var elapsed := 0.0
	while elapsed < CONNECT_TIMEOUT and is_inside_tree() and not state["failed"]:
		if _is_https_ready():
			break
		await get_tree().create_timer(0.05).timeout
		elapsed += 0.05
	if GDSync.connection_failed.is_connected(on_failed):
		GDSync.connection_failed.disconnect(on_failed)
	_starting = false
	return _is_https_ready()


## Starts GD-Sync if needed and waits until it is connected (also used by the lobby page). False if it could not connect.
func ensure_connected() -> bool:
	return await _ensure_gdsync_connected()


func _read_account_username() -> String:
	if GDSync.has_method("player_get_username"):
		var player_username := GDSync.player_get_username()
		if not player_username.is_empty():
			return player_username
	return username


func _read_account_email() -> String:
	if GDSync._data_controller != null:
		return String(GDSync._data_controller.login_email)
	return email


func _login_error_text(code: int, res: Dictionary) -> String:
	match code:
		ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.NO_RESPONSE_FROM_SERVER:
			return "Could not reach GD-Sync server."
		ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.NO_DATABASE:
			return "No database is linked to this API key."
		ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.EMAIL_OR_PASSWORD_INCORRECT:
			return "Incorrect email or password."
		ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.EXPIRED_SESSION:
			return "Session expired. Please sign in again."
		ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.RATE_LIMIT_EXCEEDED:
			return "Too many attempts. Please wait a moment."
		ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.DATA_CAP_REACHED:
			return "Server data cap reached."
		ENUMS.ACCOUNT_LOGIN_RESPONSE_CODE.BANNED:
			var ban_time := int(res.get("BanTime", -1))
			if ban_time == -1:
				return "This account is permanently banned."
			return "Account banned until %s." % Time.get_datetime_string_from_unix_time(ban_time, true)
	return "Sign in failed (code %d)." % code


func _creation_error_text(code: int) -> String:
	match code:
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.NO_RESPONSE_FROM_SERVER:
			return "Could not reach GD-Sync server."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.NO_DATABASE:
			return "No database is linked to this API key."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.STORAGE_FULL:
			return "Database storage is full."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.INVALID_EMAIL:
			return "Please enter a valid email address."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.INVALID_USERNAME:
			return "Username contains invalid characters (use letters, numbers, _ or -)."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.EMAIL_ALREADY_EXISTS:
			return "An account with this email already exists."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.USERNAME_ALREADY_EXISTS:
			return "That username is already taken."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.USERNAME_TOO_SHORT:
			return "Username must be at least 3 characters."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.USERNAME_TOO_LONG:
			return "Username must be 20 characters or fewer."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.PASSWORD_TOO_SHORT:
			return "Password must be at least 3 characters."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.PASSWORD_TOO_LONG:
			return "Password must be 20 characters or fewer."
		ENUMS.ACCOUNT_CREATION_RESPONSE_CODE.RATE_LIMIT_EXCEEDED:
			return "Too many attempts. Please wait a moment."
	return "Sign up failed (code %d)." % code


func _verify_error_text(code: int) -> String:
	match code:
		ENUMS.ACCOUNT_VERIFICATION_RESPONSE_CODE.INCORRECT_CODE:
			return "Incorrect verification code."
		ENUMS.ACCOUNT_VERIFICATION_RESPONSE_CODE.CODE_EXPIRED:
			return "Verification code expired."
		ENUMS.ACCOUNT_VERIFICATION_RESPONSE_CODE.ALREADY_VERIFIED:
			return "Account is already verified."
		ENUMS.ACCOUNT_VERIFICATION_RESPONSE_CODE.NO_RESPONSE_FROM_SERVER:
			return "Could not reach GD-Sync server."
	return "Verification failed (code %d)." % code
