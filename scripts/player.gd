extends Carrier

@export var view_node: Node3D
## Your own name floats above your head (set by Network once you have chosen one)
@export var nameplate: Nameplate
## The capsule you are drawn as; Network tints it with your player colour
@export var body_mesh: MeshInstance3D
## "[E] Grab" prompt box shown near small pick-up items (fruit); a PanelContainer in player.tscn (its Label child holds the text)
@export var grab_hint: Control
@export var grab_hint_label: Label
var _torch: PlayerTorch = null # the torch prop being carried, if any (see _update_torch)
var _torch_sent: Array = [false, false] # online client: [reaching, douse] last told to the server
var _torch_was_lit := false
var mobile_ignite_held := false
const GRAB_REACH := 6.0
var _held_props: Array = [] # ResourceProps carried overhead, oldest first (up to ResourceProp.MAX_PLAYER_CARRY)
var _held_prop_names: Array = [] # online client: names of the props the server let us pick up (some still optimistic)
var _active_held_prop: ResourceProp = null # the prop in the currently selected inventory slot

var vitality_mult := 0.0

func set_active_held_prop(prop: ResourceProp) -> void:
	_active_held_prop = prop

func set_body_color(color: Color) -> void:
	var base := body_mesh.get_active_material(0)
	if base is BaseMaterial3D:
		var tinted: BaseMaterial3D = base.duplicate()
		tinted.albedo_color = color
		body_mesh.material_override = tinted

const NO_ID := Builder.NO_ID

# Gathering / building (click-and-hold). A non-empty target id means the task is active.
var gather_target_id: String = NO_ID
var build_target_id: String = NO_ID
var _build_assigned := false # true while the crosshair / cursor is over the site being built (see _update_building_task)
var demolish_target_id: String = NO_ID # structure / site being taken apart (delete mode, click and hold it)

const DEFAULT_SPAWN_POINT := Vector3(0.0, 7.0, 0.0)
var spawn_point: Vector3 = DEFAULT_SPAWN_POINT
var _has_spawn_point := false

@export_category("Devmode")
@export var DEV_SPEED := 10.0
@export var DEV_RUN_SPEED := 16.0
@export var DEV_ACCEL := 10.0 # how quickly dev-mode flight eases to the wanted speed (higher = snappier)

# Player physical movement
@export_category("Physics")
@export var JUMP_HEIGHT := 7.0
## Hold jump to keep accelerating upward (up to JUMP_HOLD_TIME seconds). Letting go just stops adding
## acceleration -- you keep the upward speed you have and gravity takes over, you are NOT stopped.
@export var JUMP_HOLD_ACCEL := 12.0
@export var JUMP_HOLD_TIME := 0.25
var _jumping := false # true while rising from a jump the player started (so the walking hop isn't boosted)
var _jump_held_for := 0.0
@export var BOUNCE_HEIGHT := 5.0
var bounce_active := false

@export var invuln_time: float = 0.5  # seconds of immunity after being hit
var invuln_timer: float = 0.0

var direction := Vector3.ZERO

# Knockback / lunge are applied as one-time velocity impulses (decayed by Carrier friction)

func _resolve_spawn_point() -> Vector3:
	if _has_spawn_point and spawn_point.is_finite() and spawn_point != Vector3.ZERO and spawn_point.y > 0.5:
		return spawn_point
	if is_inside_tree() and global_position.is_finite() and global_position != Vector3.ZERO and global_position.y > 0.5:
		return global_position
	if builder != null and builder.has_method("ground_height_at"):
		var ground_y: float = builder.ground_height_at(Vector3.ZERO)
		if not is_nan(ground_y):
			return Vector3(0.0, ground_y + 1.0, 0.0)
	return DEFAULT_SPAWN_POINT

func _ready():
	if not global_position.is_finite() or global_position == Vector3.ZERO or global_position.y <= 0.5:
		global_position = _resolve_spawn_point()
	spawn_point = global_position
	_has_spawn_point = true
	add_to_group("player")
	if view_node == null:
		view_node = get_tree().get_first_node_in_group("view")
		if view_node == null:
			push_warning("Player: no view node found (expected a node in group \"view\").")
	Globals.register_player(self)
	_carrier_ready() # sets `builder` (see carrier.gd)
	_set_grab_hint("")
	call_deferred("_place_start_torch")


var _start_torch_retries := 0

## The one torch the game starts with is a normal pick-up prop spawned at Builder.START_TORCH_POSITION, or beside where a
## competitive player lands (offline or hosting; clients get theirs from the host, see WorldSync).
func _place_start_torch() -> void:
	if Globals.online_client:
		return
	if builder == null:
		builder = Globals.builder
	if builder == null:
		if _start_torch_retries < 120:
			_start_torch_retries += 1
			get_tree().create_timer(0.25).timeout.connect(_place_start_torch)
		return
	if not builder.world_physics_ready:
		await builder.physics_ready
		if not is_inside_tree() or Globals.online_client or not is_instance_valid(builder):
			return
	if builder.has_meta("start_torch_placed"):
		return
	builder.set_meta("start_torch_placed", true)
	var torch_pos: Vector3 = Builder.START_TORCH_POSITION
	if Globals.game_mode == "competitive":
		torch_pos = spawn_point + Vector3(1.0, 1.5, 0.0)
	builder.spawn_single_prop(torch_pos, "torch", 1, true)
	for i in 3:
		builder.spawn_single_prop(torch_pos + Vector3(-0.8 - i * 0.5, 0.0, 0.0), "bucket", 1, true)

func _exit_tree() -> void:
	Globals.clear_player(self)

func _physics_process(delta: float) -> void:
	_update_torch()
	_tick_ignite_hold(delta)
	if is_dead:
		if is_in_hut:
			_leave_hut()
		_tick_dead(delta)
		return
	if is_in_hut:
		if collapsed or not is_resting or builder == null or not builder.buildings.has(_hut_id):
			is_resting = false
			_leave_hut()
		else:
			if Globals.is_gameplay_input_blocked():
				cancel_gameplay_input()
			_update_hut_sleep()
			_update_sleep_hold(delta)
			var sk := _sleep_key_name()
			_set_grab_hint("Sleeping... [E] or [%s] to get up" % sk)
			velocity = Vector3.ZERO
			sleeping_in_shelter = true
			is_active = false
			_sleep_health = maxf(_sleep_health, health)
			if health < _sleep_health - SLEEP_WAKE_DAMAGE:
				is_resting = false
				_leave_hut()
			if not Globals.dev_mode:
				_tick_vitals(delta)
			if invuln_timer > 0.0:
				invuln_timer -= delta
			return
	var input_blocked := Globals.is_gameplay_input_blocked()
	if input_blocked:
		cancel_gameplay_input()

	_update_grab()
	_update_hut_sleep()
	_update_burying(delta)
	_update_drop_all(delta)
	_update_stump_clearing(delta)
	_update_sleep_hold(delta)
	if not is_resting and _sleep_msg_timer > 0.0:
		_sleep_msg_timer = maxf(_sleep_msg_timer - delta / maxf(Engine.time_scale, 0.01), 0.0) # (real seconds)
		if _sleep_msg_timer > 0.0:
			_set_grab_hint(_sleep_msg)
			if grab_hint != null:
				grab_hint.modulate.a = clampf(_sleep_msg_timer / SLEEP_MSG_FADE, 0.0, 1.0)
	if is_resting:
		var sk := _sleep_key_name()
		_set_grab_hint("You passed out from exhaustion..." if collapsed else ("Sleeping... [E] or [%s] to get up" % sk if sleeping_in_shelter else "Sleeping... [%s] to get up (or you wake when something hurts you)" % sk)) # (a sleeping player is not carrying anything the hint could be about)
	
	if not Globals.dev_mode:
		_apply_gravity(delta) # see carrier.gd -- gradual sink in water, normal gravity on land
	
	# Cached: is_in_fluid() samples the water height. Dev mode is a free-fly cam, so water doesn't touch it.
	var in_fluid := is_in_fluid() and not Globals.dev_mode
	
	# Passing out is innate (not a policy): at collapse_below energy you drop where you stand and stay out cold until energy is
	# back above collapse_wake. Out in the open recharges at half rate, beside a shelter at full rate (see below).
	if collapsed and (energy >= collapse_wake or Globals.dev_mode):
		collapsed = false
		is_resting = false
	elif not collapsed and not Globals.dev_mode and not in_fluid and energy <= collapse_below:
		collapsed = true
		is_resting = true
		_stop_work()
	
	# (gravity / sinking is applied at the top by _apply_gravity())
	
	# VITALS (hunger and energy: see carrier.gd)
	
	# Injury, hunger AND tiredness slow movement and weaken jumps. The three multipliers stack, so being hurt, starving and
	# worn out together slow the player far more than any one alone.
	vitality_mult = _vitality_mult()
	
	# Jump (solid ground only -- swimming is handled by the swim_up/swim_down axis below)
	var just_jumped := false
	if energy > 0.0 and not collapsed and not is_resting and not input_blocked:
		if Input.is_action_just_pressed("player_jump") and not in_fluid and (is_on_floor() or bounce_active):
			velocity.y = JUMP_HEIGHT * vitality_mult * 0.5 * (2 - int(_holding_log()))
			if not Globals.dev_mode:
				energy -= jump_energy
			bounce_active = false
			just_jumped = true
			_jumping = true
			_jump_held_for = 0.0
	
	# Hold jump to keep accelerating upward; release just stops the extra acceleration (no cut)
	if _jumping:
		if velocity.y <= 0.0 or in_fluid or Globals.dev_mode or input_blocked:
			_jumping = false
		elif Input.is_action_pressed("player_jump") and _jump_held_for < JUMP_HOLD_TIME:
			velocity.y += JUMP_HOLD_ACCEL * vitality_mult * delta
			_jump_held_for += delta
		else:
			_jumping = false
	
	# Movement input, rotated to follow the camera
	var input_dir := Vector2.ZERO if (collapsed or is_resting or input_blocked) else Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	if not collapsed and not is_resting and not input_blocked and input_dir.length_squared() < 0.001 and Globals.mobile_move.length_squared() > 0.001:
		input_dir = Globals.mobile_move
	var sprinting := not input_blocked and (Input.is_action_pressed("run") or Globals.mobile_sprint)
	var up_down := 0.0 if (collapsed or is_resting or input_blocked) else Input.get_axis("descend", "ascend")
	var move_vec := Vector3(input_dir.x, up_down if in_fluid or Globals.dev_mode else 0.0, input_dir.y)
	direction = move_vec.rotated(Vector3.UP, view_node.rotation.y if view_node else 0.0).normalized()
	
	# Run & walk speed for player/dev mode
	var speed: float
	if sprinting:
		speed = DEV_RUN_SPEED if Globals.dev_mode else RUN_SPEED
	else:
		speed = DEV_SPEED if Globals.dev_mode else SPEED
	
	# Horizontal movement steers toward the wanted velocity (see Carrier.steer_horizontal) instead of
	# piling onto velocity, so outside impacts can be steered against and decay normally.
	var wanted := Vector3(direction.x, 0.0, direction.z) * speed * vitality_mult * _carry_speed_mult() # hurt, hungry, tired, or carrying a log all slow you down
	var slide_off := _net_player_slide_off()
	if slide_off != Vector3.ZERO:
		wanted = slide_off
		if is_on_floor() and velocity.y < 1.5:
			velocity.y = 2.0

	if Globals.dev_mode:
		# Free-fly: ease straight toward the wanted 3D velocity
		velocity = velocity.lerp(direction * speed, 1.0 - exp(-DEV_ACCEL * delta))
	else:
		# Send to carrier.gd to incorporate horizontal physics
		steer_horizontal(wanted, delta)
		
		if wanted.length() > 0.0:
			_spend_travel_energy(delta, in_fluid, sprinting) # walking tires you out, swimming more so, running twice as much
	
	# Asleep (toggled with SLEEP_KEY, see _toggle_sleep): you can't move, and ONLY being hurt (any health loss, a hit or starving)
	# wakes you -- or a full recharge, or ending up in water / dev flight. Sleeping beside a shelter recharges energy faster than
	# out in the open (Carrier.sleeping_in_shelter). The screen goes black while asleep (SleepOverlay) and time runs faster (TimeControl).
	if is_resting and not collapsed:
		_sleep_health = maxf(_sleep_health, health) # healing in your sleep raises the bar
		if health < _sleep_health - SLEEP_WAKE_DAMAGE or in_fluid:
			is_resting = false
	if is_resting:
		sleeping_in_shelter = builder != null and builder.is_near_shelter(global_position)
	is_active = input_dir != Vector2.ZERO or in_fluid or is_working() # awake and doing nothing recharges energy slowly (Carrier.idle_recharge)
	if Globals.dev_mode:
		if health < max_health:
			health = max_health
		if hunger < max_hunger:
			hunger = max_hunger
		thirst = 100.0
		if energy < max_energy:
			energy = max_energy
	else:
		_tick_vitals(delta) # hunger burns, healing costs hunger, starving / exhaustion hurt, resting recharges energy (carrier.gd)
	
	if in_fluid:
		# Scaled by vertical/horizontal drag so top swim speed is unchanged now that vertical drag is weaker.
		# Letting go of swim up/down just stops adding acceleration: you coast and slow down gradually.
		velocity.y += direction.y * SWIM_SPEED * (2 - int(Globals.dev_mode)) * vitality_mult * (fluid_vertical_damp / fluid_damp)
	
	# Small bounce animation while walking (skipped on the frame a jump already set velocity.y)
	if is_on_floor() and not Globals.dev_mode:
		if input_dir != Vector2.ZERO and not just_jumped:
			if not in_fluid or up_down >= 0.0:
				var temp_vel = BOUNCE_HEIGHT * vitality_mult
				if temp_vel >= 2.0:
					velocity.y += temp_vel
					bounce_active = true
	
	if invuln_timer > 0.0:
		invuln_timer -= delta
	
	if not Globals.dev_mode:
		_check_out_of_world() # falling out of the world kills, see carrier.gd
	
	_update_building_task(delta)
	
	_before_slide() # records pre-slide velocity for the push logic, see carrier.gd
	
	# Fall damage needs the speed before move_and_slide() zeroes it on landing
	var fall_speed := -velocity.y
	var was_in_fluid := in_fluid
	move_and_slide()
	if not Globals.dev_mode:
		_apply_fall_damage(fall_speed, was_in_fluid) # see carrier.gd -- same rule for citizens
	
	_push_colliding_bodies() # move any moveable objects on player collision
	
	_update_eating(delta)

func _net_player_slide_off() -> Vector3:
	if Globals.dev_mode or not is_on_floor():
		return Vector3.ZERO
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var body := col.get_collider() as NetPlayer
		if body != null and _is_deck_contact(col):
			var away := Vector3(global_position.x - body.global_position.x, 0.0, global_position.z - body.global_position.z)
			if away.length_squared() < 0.001:
				away = Vector3.FORWARD
			return away.normalized() * 5.0
	return Vector3.ZERO

# --- Eating ---
# Standing at the stockpile while hungry (hunger below Builder.hungry_below) eats its food one bite at a time, until
# Builder.eat_until. Only offline / on the host for now: an online client's stockpile is a copy of the server's, so
# eating there needs a request to the server (like req_build).
const EAT_BITE_INTERVAL := 0.8
var _eat_bite_timer := 0.0
var _is_eating := false

func _update_eating(delta: float) -> void:
	if is_resting: # asleep: no eating (the stockpile meal waits until you are up)
		_is_eating = false
		return
	if builder == null or Globals.online_client or Globals.dev_mode:
		return
	_eat_bite_timer -= delta
	if _eat_bite_timer > 0.0:
		return
	var hungry:bool = hunger < (builder.eat_until if _is_eating else builder.hungry_below)
	if not hungry or not builder.has_food() or not builder.is_at_food_store(global_position):
		_is_eating = false
		return
	_is_eating = true
	_eat_bite_timer = EAT_BITE_INTERVAL
	hunger += builder.take_food()

# --- Fighting back: swings at the nearest citizen or remote player within reach, with a forward lunge. ---
const ATTACK_ACTION := &"attack"
const DESTROY_ACTION := &"destroy"
const IGNITE_ACTION := &"ignite"
const ATTACK_REACH := 2.5 # flat metres
const DESTROY_REACH := 4.0 # flat metres for aimed/nearest destruction
const ATTACK_DAMAGE := 5.0 # same as a citizen's hit on you (Citizen.attack_damage)
const ATTACK_KNOCKBACK := 5.0
const ATTACK_LUNGE := 17.0
const DESTROY_LUNGE := 6.0
const ATTACK_COOLDOWN_MS := 500
const DESTROY_DAMAGE_PERCENT := 0.1
const LUNGE_ENERGY := 0.2
const LUNGE_HUNGER := 0.1
var _last_attack_ms := -ATTACK_COOLDOWN_MS
var _ignite_hold_target_id: String = NO_ID
var _ignite_hold_t := 0.0
var _ignite_hold_hint_shown := false

func _try_attack(_direction: Vector3) -> void:
	if builder == null:
		return
	var now := Time.get_ticks_msec()
	if now - _last_attack_ms < ATTACK_COOLDOWN_MS:
		return
	_last_attack_ms = now # a swing that misses still costs the cooldown
	var delta_vel := _direction * ATTACK_LUNGE if velocity.length() > 0.0 else _direction
	velocity += delta_vel * vitality_mult
	energy -= LUNGE_ENERGY
	hunger -= LUNGE_HUNGER
	if is_on_floor():
		velocity.y = maxf(velocity.y, 1.8)
	var target_player := _nearest_attackable_player()
	var target_citizen := _nearest_attackable()
	var player_dist := _distance_to(target_player.global_position) if target_player != null else INF
	var citizen_dist := _distance_to(target_citizen.global_position) if target_citizen != null else INF
	if target_player != null and player_dist <= citizen_dist:
		if Globals.online_client:
			if Globals.world_sync != null:
				Globals.world_sync.req_attack_player(target_player.owner_id)
		else:
			GDSync.call_func_on(target_player.owner_id, target_player.apply_damage, ATTACK_DAMAGE, global_position, ATTACK_KNOCKBACK, true)
	elif target_citizen != null:
		if Globals.online_client:
			var c_data = target_citizen.get("data")
			if Globals.world_sync != null and c_data != null:
				Globals.world_sync.req_attack_citizen(c_data.id)
		else:
			target_citizen.hit_by_player(ATTACK_DAMAGE, global_position, ATTACK_KNOCKBACK)

var _ignite_needs_release := false # the key press that lit the torch must not go on to set something alight

func _carried_torch() -> PlayerTorch:
	for prop in _carried_props(Globals.online_client):
		if is_instance_valid(prop) and prop is PlayerTorch:
			return prop
	return null

func _ignite_held() -> bool:
	if Globals.is_gameplay_input_blocked() or collapsed or is_resting or is_dead:
		return false
	return mobile_ignite_held or Input.is_action_pressed(IGNITE_ACTION)

## Holding the ignite key holds the carried torch out (lighting it when a flame is in reach, see PlayerTorch); water puts it out
func _update_torch() -> void:
	var torch := _carried_torch()
	if not is_instance_valid(_torch) or torch != _torch:
		if is_instance_valid(_torch):
			_torch.reaching = false
		_torch = torch
		_torch_sent = [false, false]
		_torch_was_lit = torch != null and torch.lit
	if torch == null:
		return
	var reaching := _ignite_held()
	var douse := torch.lit and is_in_fluid()
	torch.reaching = reaching
	if Globals.online_client:
		if Globals.world_sync != null and _torch_sent != [reaching, douse]:
			_torch_sent = [reaching, douse]
			Globals.world_sync.req_torch(String(torch.name), reaching, douse)
	elif douse:
		torch.set_lit(false)
	if torch.lit != _torch_was_lit:
		_torch_was_lit = torch.lit
		Audio.play("sounds/toggle.ogg", -25)

## The grab-hint text for the carried torch, or "" when there is nothing to say
func _torch_hint() -> String:
	if _ignite_hold_t > 0.0:
		_set_progress_arc(_ignite_hold_t / maxf(_torch_ignite_seconds(), 0.05))
		return "Igniting..."
	if not is_instance_valid(_torch) or _torch.lit or _torch.nearby_flame() == null:
		return ""
	if _torch.light_progress > 0.0:
		_set_progress_arc(_torch.light_progress)
		return "Lighting torch..."
	return "Hold [I] to light torch"

func _torch_ignite_seconds() -> float:
	if _torch != null:
		var fd := _torch.get_node_or_null("FireDamage")
		if fd != null and "ignite_seconds" in fd:
			return float(fd.ignite_seconds)
	return 1.5

func _tick_ignite_hold(delta: float) -> void:
	var pressed := _ignite_held()
	if not pressed:
		_ignite_needs_release = false
	elif is_instance_valid(_torch) and not _torch.lit:
		_ignite_needs_release = true
	if builder == null or not pressed or _ignite_needs_release or not is_instance_valid(_torch) or not _torch.lit:
		_clear_ignite_hold()
		return
	var fire_id := _aimed_fire_target(Globals.aim_position())
	if fire_id == NO_ID:
		_clear_ignite_hold()
		return
	if fire_id != _ignite_hold_target_id:
		_ignite_hold_target_id = fire_id
		_ignite_hold_t = 0.0
	var need := _torch_ignite_seconds()
	_ignite_hold_t += delta
	_set_progress_arc(_ignite_hold_t / maxf(need, 0.05))
	_set_grab_hint("Igniting...")
	_ignite_hold_hint_shown = true
	if _ignite_hold_t >= need:
		_clear_ignite_hold()
		if builder.ignite_target(fire_id):
			Audio.play(Builder.SFX_PLACE, -20)

func _clear_ignite_hold() -> void:
	_ignite_hold_target_id = NO_ID
	_ignite_hold_t = 0.0
	if _ignite_hold_hint_shown:
		_ignite_hold_hint_shown = false
		_set_progress_arc(0.0)
		_set_grab_hint("")

func _try_destroy(_direction: Vector3) -> void:
	if builder == null:
		return
	var now := Time.get_ticks_msec()
	if now - _last_attack_ms < ATTACK_COOLDOWN_MS:
		return
	_last_attack_ms = now
	var delta_vel := _direction * DESTROY_LUNGE if velocity.length() > 0.0 else _direction
	velocity += delta_vel * vitality_mult
	energy -= LUNGE_ENERGY * 0.5
	hunger -= LUNGE_HUNGER * 0.5
	if is_on_floor():
		velocity.y = maxf(velocity.y, 1.5)
	var target := _aimed_destroy_target(Globals.aim_position())
	if target.is_empty():
		return
	match target.get("kind", ""):
		"player":
			var target_player := target["node"] as NetPlayer
			if target_player != null:
				if Globals.online_client:
					if Globals.world_sync != null:
						Globals.world_sync.req_attack_player(target_player.owner_id)
				else:
					GDSync.call_func_on(target_player.owner_id, target_player.apply_damage, ATTACK_DAMAGE, global_position, ATTACK_KNOCKBACK, true)
		"citizen":
			var target_citizen := target["node"] as Node3D
			if target_citizen != null:
				if Globals.online_client:
					var c_data = target_citizen.get("data")
					if Globals.world_sync != null and c_data != null:
						Globals.world_sync.req_attack_citizen(c_data.id)
				else:
					target_citizen.hit_by_player(ATTACK_DAMAGE, global_position, ATTACK_KNOCKBACK)
		"demolish":
			builder.add_demolish_progress(target["id"], DESTROY_DAMAGE_PERCENT)
			Audio.play(Builder.SFX_REMOVE, -20)
		"gatherable":
			var result: Dictionary = builder.add_chop_progress(target["id"], DESTROY_DAMAGE_PERCENT, false)
			if result.get("completed", false):
				hunger += result.get("hunger_bonus", 0.0)
			Audio.play(Builder.SFX_REMOVE, -20)

func _aimed_destroy_target(screen_pos: Vector2) -> Dictionary:
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		var from := camera.project_ray_origin(screen_pos)
		var dir := camera.project_ray_normal(screen_pos)
		var query := PhysicsRayQueryParameters3D.create(from, from + dir * PROP_PICK_RAY_LENGTH)
		query.exclude = [get_rid()]
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var collider := hit.collider as Node
			while collider != null:
				if collider is NetPlayer:
					var avatar := collider as NetPlayer
					if not avatar._is_mine() and avatar.net_position != Vector3.ZERO \
							and absf(avatar.global_position.y - global_position.y) <= 1.8 \
							and _distance_to(avatar.global_position) <= DESTROY_REACH:
						return {"kind": "player", "node": avatar}
					break
				if collider.is_in_group("citizen") and collider.has_method("hit_by_player") \
						and collider.get("is_in_hut") != true \
						and absf((collider as Node3D).global_position.y - global_position.y) <= 1.8 \
						and _distance_to((collider as Node3D).global_position) <= DESTROY_REACH:
					return {"kind": "citizen", "node": collider}
				collider = collider.get_parent()

	var site_id: String = builder.pick_site_in_screen(screen_pos, global_position, DESTROY_REACH)
	if site_id != NO_ID and builder.can_demolish(site_id):
		return {"kind": "demolish", "id": site_id}

	var obj_id: String = builder.pick_object_at(screen_pos)
	if obj_id != NO_ID:
		var si: int = builder.get_structure_index(obj_id)
		if si >= 0 and builder.structures[si].gatherable and not builder.is_click_harvest(obj_id): # (hay is clicked, not struck)
			var reach := maxf(DESTROY_REACH, builder.get_gather_reach(obj_id))
			if _distance_to(builder.get_structure_position(obj_id)) <= reach:
				return {"kind": "gatherable", "id": obj_id}

	if camera != null:
		var from := camera.project_ray_origin(screen_pos)
		var dir := camera.project_ray_normal(screen_pos)
		var struct_query := PhysicsRayQueryParameters3D.create(
			from, from + dir * Builder.PICK_RAY_LENGTH, builder.pick_collision_mask | builder.ground_collision_mask)
		struct_query.exclude = builder._pick_excludes()
		var struct_hit := get_world_3d().direct_space_state.intersect_ray(struct_query)
		if not struct_hit.is_empty():
			var hit_point: Vector3 = (struct_hit.position as Vector3) + dir * 0.05
			var struct_id: String = builder.get_structure_at_point(hit_point, 0.0)
			if struct_id != NO_ID and _distance_to(builder.get_structure_position(struct_id)) <= DESTROY_REACH:
				if builder.can_demolish(struct_id):
					return {"kind": "demolish", "id": struct_id}
				var si: int = builder.get_structure_index(struct_id)
				if si >= 0 and builder.structures[si].gatherable and not builder.is_click_harvest(struct_id):
					return {"kind": "gatherable", "id": struct_id}
	return {}


func _aimed_world_target_id(screen_pos: Vector2, predicate: Callable) -> String:
	var site_id: String = builder.pick_site_in_screen(screen_pos, global_position, DESTROY_REACH)
	if site_id != NO_ID and bool(predicate.call(site_id)):
		return site_id

	var obj_id: String = builder.pick_object_at(screen_pos)
	if obj_id != NO_ID and bool(predicate.call(obj_id)):
		var reach := maxf(DESTROY_REACH, builder.get_gather_reach(obj_id))
		if _distance_to(builder.get_structure_position(obj_id)) <= reach:
			return obj_id

	var camera := get_viewport().get_camera_3d()
	if camera != null:
		var from := camera.project_ray_origin(screen_pos)
		var dir := camera.project_ray_normal(screen_pos)
		var struct_query := PhysicsRayQueryParameters3D.create(
			from, from + dir * Builder.PICK_RAY_LENGTH, builder.pick_collision_mask | builder.ground_collision_mask)
		struct_query.exclude = builder._pick_excludes()
		var struct_hit := get_world_3d().direct_space_state.intersect_ray(struct_query)
		if not struct_hit.is_empty():
			var hit_point: Vector3 = (struct_hit.position as Vector3) + dir * 0.05
			var struct_id: String = builder.get_structure_at_point(hit_point, 0.0)
			if struct_id != NO_ID and _distance_to(builder.get_structure_position(struct_id)) <= DESTROY_REACH and bool(predicate.call(struct_id)):
				return struct_id
	return NO_ID

func _aimed_fire_target(screen_pos: Vector2) -> String:
	return _aimed_world_target_id(screen_pos, func(id: String) -> bool: return builder.can_ignite(id))

func _aimed_burning_target(screen_pos: Vector2) -> String:
	return _aimed_world_target_id(screen_pos, func(id: String) -> bool: return builder.is_burning(id))

func _nearest_attackable_player(max_reach: float = ATTACK_REACH) -> NetPlayer:
	if Globals.network == null or Globals.network.net_players == null:
		return null
	var best: NetPlayer = null
	var best_dist := max_reach
	for child in Globals.network.net_players.get_children():
		var avatar := child as NetPlayer
		if avatar == null or avatar._is_mine() or avatar.net_position == Vector3.ZERO or absf(avatar.global_position.y - global_position.y) > 1.8:
			continue
		var d := _distance_to(avatar.global_position)
		if d < best_dist:
			best_dist = d
			best = avatar
	return best

## The citizen a swing would hit right now (null = nobody in reach)
func _nearest_attackable(max_reach: float = ATTACK_REACH) -> Node3D:
	var best: Node3D = null
	var best_dist := max_reach
	for c in get_tree().get_nodes_in_group("citizen"):
		if not c.has_method("hit_by_player") or c.get("is_in_hut") == true or absf(c.global_position.y - global_position.y) > 1.8:
			continue
		var d := _distance_to(c.global_position)
		if d < best_dist:
			best_dist = d
			best = c
	return best

# Called by attackers (e.g. angry citizens). Ignored while invulnerable.
func take_damage(amount: float, source_position: Vector3 = global_position, knockback_force: float = 4.0) -> void:
	if Globals.dev_mode or invuln_timer > 0.0:
		return
	invuln_timer = invuln_time
	if not collapsed:
		is_resting = false # being hit wakes you up (unless you are out cold from exhaustion)
	
	# Push the player directly away from whatever hit them
	var push_dir := global_position - source_position
	push_dir = push_dir.normalized() if push_dir.length() > 0.01 else Vector3.FORWARD
	velocity += (push_dir * knockback_force).limit_length(MAX_IMPACT_SPEED)
	health -= amount # may trigger _on_death() via the setter

const DEATH_ANIM_DURATION := 0.9
var _death_anim_t := 0.0

func _tick_dead(delta: float) -> void:
	_death_anim_t = minf(_death_anim_t + delta, DEATH_ANIM_DURATION)
	var t := _death_anim_t / DEATH_ANIM_DURATION
	var eased := 1.0 - pow(1.0 - t, 2.0)
	rotation.x = lerpf(0.0, -PI / 2.0, eased)
	if not Globals.dev_mode:
		_apply_gravity(delta)
	steer_horizontal(Vector3.ZERO, delta)
	_before_slide()
	move_and_slide()
	_push_colliding_bodies()

# Both offline and online run the death animation and show the death screen; online players respawn instead of restarting.
func _on_death() -> void:
	if not is_node_ready():
		velocity = Vector3.ZERO
		health = max_health
		hunger = max_hunger
		thirst = 100.0
		energy = max_energy
		is_dead = false
		return
	_stop_work()
	is_resting = false
	collapsed = false
	_set_grab_hint("")
	if Globals.online_client:
		if Globals.world_sync != null:
			for prop_name in _held_prop_names:
				Globals.world_sync.req_prop_grab(String(prop_name), false)
		_held_prop_names.clear()
	else:
		for prop in _held_props:
			if is_instance_valid(prop):
				(prop as ResourceProp).visible = true
				(prop as ResourceProp).release(Vector3(velocity.x, 0.0, velocity.z))
		_held_props.clear()
	_death_anim_t = 0.0
	Globals.trigger_game_over("You died")

func burn_away() -> void:
	if Globals.dev_mode or is_dead:
		return
	visible = false
	invuln_timer = 0.0
	health = 0.0

func respawn() -> void:
	visible = true
	# A fresh random spot around the arrival marker each time (nobody can camp one fixed point), with a few seconds of protection
	var arrival: Vector3 = builder.new_arrival_spot() if builder != null and builder.has_method("new_arrival_spot") else Vector3.INF
	global_position = arrival if arrival.is_finite() else _resolve_spawn_point()
	rotation.x = 0.0
	velocity = Vector3.ZERO
	health = max_health
	hunger = max_hunger
	thirst = 100.0
	energy = max_energy
	invuln_timer = maxf(invuln_time, 8.0) # spawn protection: see Builder.ARRIVAL_PROTECTION
	is_dead = false
	
## Small items (fruit) can't be shoved around reliably, so E picks one up and stacks it overhead; keep pressing E to
## carry up to ResourceProp.MAX_CARRY at once, and Q drops the top one. Fruit counts once it lies in the food stockpile. Offline / on the host the props are simulated here and
## moved directly; an online client asks the server instead (WorldSync.req_prop_grab) and sees the props follow it.
func _update_grab() -> void:
	if builder == null:
		_set_grab_hint("")
		return
	if Globals.online_client:
		_update_grab_online()
		return
	for i in range(_held_props.size() - 1, -1, -1):
		var held_prop := _held_props[i] as ResourceProp
		if not is_instance_valid(held_prop) or held_prop.collected:
			_held_props.remove_at(i) # collected / gone: the stack closes up
	var carry_forward := Vector3.FORWARD.rotated(Vector3.UP, view_node.rotation.y) if view_node != null else Vector3.FORWARD # carried in front of the player (the way the camera looks)
	var fp_amount: float = view_node.first_person_amount() if view_node != null and view_node.has_method("first_person_amount") else 0.0
	var stack_y := 0.0 # the torch is held at the side, so it takes no place in the stack
	for i in _held_props.size():
		var prop := _held_props[i] as ResourceProp
		if prop is PlayerTorch:
			(prop as PlayerTorch).carry_beside(global_position, carry_forward, self)
		else:
			prop.carry_to(global_position + ResourceProp.carry_offset_at(stack_y, carry_forward, fp_amount), carry_forward, self)
			stack_y += prop.carry_stack_height()
	if Globals.is_gameplay_input_blocked():
		_set_grab_hint("")
		return
	_auto_drop_in_stockpile()
	_auto_deliver_to_site()
	if is_in_fluid():
		for held_prop in _held_props:
			if held_prop is WaterBucket:
				(held_prop as WaterBucket).set_filled(true)
	if not Globals.is_gameplay_input_blocked() and Input.is_action_just_pressed("drop") and not is_resting and not _held_props.is_empty():
		var to_drop := _active_held_prop if (_active_held_prop != null and _held_props.has(_active_held_prop)) else (_held_props.back() as ResourceProp)
		_held_props.erase(to_drop)
		to_drop.visible = true
		to_drop.release(Vector3(velocity.x, 0.0, velocity.z))
	_update_pick_hover(false) # outlines the prop / bush under the cursor; a left click grabs it (_try_click_grab)
	if not Globals.is_gameplay_input_blocked() and Input.is_action_just_pressed("grab"):
		use_active_item()
	_set_carry_hint(("   [Q] Drop  (hold [Q]: all)" + _use_hint()) if not _held_props.is_empty() else "")

## The grab hint for whatever the cursor is over (drop_hint is non-empty while something is carried)
func _set_carry_hint(drop_hint: String) -> void:
	var torch_hint := _torch_hint()
	if torch_hint != "":
		_set_grab_hint(torch_hint + drop_hint)
	elif _hover_burning_id != NO_ID:
		_set_grab_hint(("[E] Splash water%s" if _active_full_bucket() != null else "Needs a full water bucket%s") % drop_hint)
	elif _hover_prop != null:
		var item_name := String(_hover_prop.get_meta("resource_type", "")).replace("_", " ").capitalize()
		if item_name == "":
			item_name = "Log" if _hover_prop.is_log() else "Item"
		_set_grab_hint("%s: Click to grab%s" % [item_name, drop_hint])
	elif _hover_bush != null:
		_set_grab_hint("Click to pick fruit%s" % drop_hint)
	elif _hover_chop_id != NO_ID:
		_set_grab_hint("[%s] Chop%s" % [_destroy_key_name(), drop_hint])
	else:
		_set_grab_hint("[Q] Drop" if drop_hint != "" else "")

# [E] uses whatever is in the selected inventory slot: food is eaten; a full bucket is splashed on a fire in reach,
# otherwise drunk.
const SPLASH_REACH := 4.5
var _used_item_frame := -1 ## so the press that ate the last fruit does not also send us to sleep
var mobile_bury_held := false
var mobile_sleep_held := false

func _usable_item() -> ResourceProp:
	var prop := _active_held_prop
	if prop == null or not is_instance_valid(prop) or prop.collected:
		return null
	var carried := _held_prop_names.has(String(prop.name)) if Globals.online_client else _held_props.has(prop)
	return prop if carried else null

func _active_full_bucket() -> WaterBucket:
	var bucket := _usable_item() as WaterBucket
	return bucket if bucket != null and bucket.filled else null

func use_active_item() -> void:
	if is_resting or is_dead or collapsed or builder == null:
		return
	var prop := _usable_item()
	if prop == null:
		return
	if prop is WaterBucket:
		_use_bucket(prop as WaterBucket)
	elif String(prop.get_meta("resource_type", "")) == "food" and hunger < 100.0 and not Globals.dev_mode:
		_used_item_frame = Engine.get_physics_frames()
		if Globals.online_client:
			if Globals.world_sync == null:
				return
			_held_prop_names.erase(String(prop.name))
			hunger += builder.food_hunger
			Globals.world_sync.req_use(String(prop.name), "eat", "")
		else:
			_held_props.erase(prop)
			hunger += builder.eat_held_prop(prop)

func _use_bucket(bucket: WaterBucket) -> void:
	if not bucket.filled:
		return # it fills by itself once we wade in
	var fire_id := _splash_target()
	if fire_id == NO_ID and thirst >= 99.0:
		return
	_used_item_frame = Engine.get_physics_frames()
	if fire_id != NO_ID:
		bucket.play_splash(builder.get_target_position(fire_id))
	else:
		thirst = 100.0
	if Globals.online_client:
		if Globals.world_sync == null:
			return
		Globals.world_sync.req_use(String(bucket.name), "drink" if fire_id == NO_ID else "splash", fire_id)
		bucket.set_filled(false)
	else:
		bucket.set_filled(false)
		if fire_id != NO_ID:
			builder.douse_target(fire_id)

## The fire the cursor is on if it is close enough to splash, else the nearest one in reach
func _splash_target() -> String:
	if _hover_burning_id != NO_ID and builder.is_burning(_hover_burning_id) and Builder.flat_distance(global_position, builder.get_target_position(_hover_burning_id)) <= SPLASH_REACH:
		return _hover_burning_id
	var best := NO_ID
	var best_distance := SPLASH_REACH
	for id in builder.burning_targets:
		var distance := Builder.flat_distance(global_position, builder.get_target_position(id))
		if distance <= best_distance:
			best = id
			best_distance = distance
	return best

func _use_hint() -> String:
	var prop := _usable_item()
	if prop is WaterBucket:
		if not (prop as WaterBucket).filled:
			return "   Wade into water to fill"
		return "   [E] Splash" if _splash_target() != NO_ID else "   [E] Drink"
	if prop != null and String(prop.get_meta("resource_type", "")) == "food":
		return "   [E] Eat"
	return ""

func mobile_use() -> void:
	if not Globals.is_gameplay_input_blocked():
		use_active_item()

# A starving citizen next to you takes a fruit out of your arms (Citizen._take_food_from_nearby)
func take_carried_food() -> ResourceProp:
	if Globals.online_client:
		return null # the server does not know what a remote client holds
	for i in range(_held_props.size() - 1, -1, -1):
		var held_prop := _held_props[i] as ResourceProp
		if is_instance_valid(held_prop) and String(held_prop.get_meta("resource_type", "")) == "food":
			_held_props.remove_at(i)
			return held_prop
	return null

func _holding_log() -> bool:
	for held_prop in _carried_props(Globals.online_client):
		if is_instance_valid(held_prop) and (held_prop as ResourceProp).is_log():
			return true
	return false

## What is in the arms: the ResourceProps themselves offline / on the host, or (online client) the ones the server let us pick up, looked up by name
func _carried_props(is_client: bool) -> Array:
	if not is_client:
		return _held_props
	var props: Array = []
	for prop_name in _held_prop_names:
		var prop = builder.get_node_or_null(NodePath(String(prop_name))) if builder != null else null
		if prop != null:
			props.append(prop)
	return props

# What is in the arms weighs the player down (see Carrier._carried_mass: slows, pulls harder on gravity, hurts falls more)
func _carried_mass() -> float:
	return ResourceProp.carry_mass(_carried_props(Globals.online_client))

const PROP_PICK_RAY_LENGTH := 60.0
var _hover_prop: ResourceProp = null # the grabbable prop under the cursor (null: none)
var _hover_bush: FruitBush = null # the bush under the cursor whose fruit can be picked (null: none)
var _hover_burning_id: String = NO_ID
var _hover_chop_id: String = NO_ID

## Click-to-grab only works in the plain play mode: not while building / demolishing, and not while a citizen is selected
## (that click assigns the citizen a task, see CitizenSelector)
func _can_pick_by_click() -> bool:
	if builder == null or Globals.dev_mode or is_dead:
		return false
	if builder.build_mode:
		return false
	var selector = get_tree().get_first_node_in_group("citizen_selector")
	return selector == null or selector.selected_citizen == null

## The prop under the cursor (or the crosshair) that can be picked up and that the hands have room for: fruit, and logs (a log
## needs free arms, see ResourceProp.has_room_for). Must be within GRAB_REACH of the player. A nearer object under the cursor
## hides what is behind it (one exact ray measures what is in the way; props are tested against their own padded box, so it
## works at any camera angle). Logs lying on the stockpile count only once settled on it.
## On a client every prop is a puppet of the server's, which has the final say (can_be_grabbed) anyway.
func _inventory_full(is_client: bool) -> bool:
	return _carried_props(is_client).size() >= ResourceProp.MAX_PLAYER_CARRY


func _grabbable_prop_at(screen_pos: Vector2, is_client: bool) -> ResourceProp:
	if _inventory_full(is_client):
		return null
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return null
	var from := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	# How far the cursor sees before something solid (ground, trunk, hut) hides the rest. The camera looks past the player's own
	# body and past citizens (collision layer 3 = bit 4), and past the pick-only bodies wrapped round trees / hay patches
	# (object_pick_layer): those aren't solid, and a hay bale lying within a patch's cylinder was hidden behind it.
	var occlusion := PhysicsRayQueryParameters3D.create(from, from + dir * PROP_PICK_RAY_LENGTH)
	occlusion.collision_mask = _prop_occlusion_mask()
	occlusion.exclude = [get_rid()]
	var blocked := get_world_3d().direct_space_state.intersect_ray(occlusion)
	var blocked_dist: float = from.distance_to(blocked.position) if not blocked.is_empty() else INF
	# The nearest prop in reach whose box the cursor ray passes through and that nothing solid hides
	var prop: ResourceProp = null
	var nearest := INF
	for node in get_tree().get_nodes_in_group("resource_prop"):
		var candidate := node as ResourceProp
		if candidate == null or candidate.collected or candidate.held or global_position.distance_to(candidate.global_position) > GRAB_REACH:
			continue
		if is_client and _held_prop_names.has(String(candidate.name)):
			continue # already on our stack: it must not hide the prop behind it
		if not is_client and candidate.is_puppet:
			continue
		var dist := _ray_distance_to_prop(candidate, from, dir)
		if dist < nearest and dist <= blocked_dist + PROP_PICK_PADDING:
			nearest = dist
			prop = candidate
	if prop == null or prop.collected:
		return null
	if not prop.can_be_grabbed(is_client):
		return null
	if not is_client and (prop.held or prop.is_puppet):
		return null
	if is_client and _held_prop_names.has(String(prop.name)):
		return null # already on our stack
	if prop.is_log() and prop.in_pile and not prop.has_arrived():
		return null # still flying onto the pile
	if global_position.distance_to(prop.global_position) > GRAB_REACH:
		return null
	return prop

## Everything that can hide a prop from the cursor: all layers except citizens / carriers (bit 4) and the pick-only bodies
## (builder.object_pick_layer) that wrap trees and hay patches
func _prop_occlusion_mask() -> int:
	var pick_only: int = builder.object_pick_layer if builder != null else 16
	return 0xFFFFFFFF & ~4 & ~pick_only

const PROP_PICK_PADDING := 0.15 # metres of forgiveness around a prop's own box, so small fruit and thin logs are easy to aim at

## A prop's mesh bounds in its own space (so a log lying at any angle is covered along its whole length), padded. Cached.
func _prop_pick_box(prop: ResourceProp) -> AABB:
	if prop.has_meta("pick_box"):
		return prop.get_meta("pick_box")
	var to_prop := prop.global_transform.affine_inverse()
	var box := AABB()
	var found := false
	for node in prop.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null:
			continue
		var mesh_box: AABB = to_prop * mesh.global_transform * mesh.get_aabb()
		box = mesh_box if not found else box.merge(mesh_box)
		found = true
	if not found:
		return AABB(Vector3.ONE * -0.25, Vector3.ONE * 0.5).grow(PROP_PICK_PADDING) # no mesh yet: not cached
	box = box.grow(PROP_PICK_PADDING)
	prop.set_meta("pick_box", box)
	return box

## Distance along the camera ray to where it enters the prop's padded box, or INF if it misses
func _ray_distance_to_prop(prop: ResourceProp, from: Vector3, dir: Vector3) -> float:
	var _to_local := prop.global_transform.affine_inverse()
	var entry: Variant = _prop_pick_box(prop).intersects_ray(_to_local * from, _to_local.basis * dir)
	if not entry is Vector3:
		return INF
	return from.distance_to(prop.global_transform * (entry as Vector3))

## The loose prop (log / fruit) under the cursor, for ordering a citizen to fetch it: same hidden-behind-something test as
## _grabbable_prop_at, but with no reach or carrying-room limit (the citizen walks there, not you)
func prop_under_cursor(screen_pos: Vector2) -> ResourceProp:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return null
	var from := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	var occlusion := PhysicsRayQueryParameters3D.create(from, from + dir * PROP_PICK_RAY_LENGTH)
	occlusion.collision_mask = _prop_occlusion_mask()
	occlusion.exclude = [get_rid()]
	var blocked := get_world_3d().direct_space_state.intersect_ray(occlusion)
	var blocked_dist: float = from.distance_to(blocked.position) if not blocked.is_empty() else INF
	var prop: ResourceProp = null
	var nearest := INF
	for node in get_tree().get_nodes_in_group("resource_prop"):
		var candidate := node as ResourceProp
		if candidate == null or candidate.collected or candidate.held or candidate.is_puppet or candidate.in_pile:
			continue
		var dist := _ray_distance_to_prop(candidate, from, dir)
		if dist < nearest and dist <= blocked_dist + PROP_PICK_PADDING:
			nearest = dist
			prop = candidate
	return prop

## Finds what the cursor is over (a grabbable prop, else a bush with fruit within reach) and outlines it
func _update_pick_hover(is_client: bool) -> void:
	_hover_prop = null
	_hover_bush = null
	_hover_burning_id = NO_ID
	_hover_chop_id = NO_ID
	if _can_pick_by_click():
		var screen_pos := Globals.aim_position()
		if not _inventory_full(is_client):
			_hover_prop = _grabbable_prop_at(screen_pos, is_client)
			if _hover_prop == null:
				_hover_bush = builder.pick_bush_at(screen_pos, global_position, GRAB_REACH)
		if _hover_prop == null and _hover_bush == null:
			_hover_burning_id = _aimed_burning_target(screen_pos)
		if _hover_prop == null and _hover_bush == null and _hover_burning_id == NO_ID:
			var obj_id: String = builder.pick_object_at(screen_pos)
			if obj_id != NO_ID:
				var si: int = builder.get_structure_index(obj_id)
				if si >= 0 and builder.structures[si].gatherable and not builder.is_click_harvest(obj_id):
					if _distance_to(builder.get_structure_position(obj_id)) <= maxf(DESTROY_REACH, builder.get_gather_reach(obj_id)):
						_hover_chop_id = obj_id

## The prop a left click would grab right now (stockpiled ones included), for HoverOutline
func hovered_prop() -> ResourceProp:
	return _hover_prop if is_instance_valid(_hover_prop) else null

## A left click on the outlined prop / bush grabs it (what E used to do). Returns true if the click was used.
func _try_click_grab(screen_pos: Vector2) -> bool:
	if not _can_pick_by_click():
		return false
	var is_client := Globals.online_client
	if _inventory_full(is_client):
		return false
	var prop := _grabbable_prop_at(screen_pos, is_client)
	if prop != null:
		if is_client:
			var sync = Globals.world_sync
			if sync == null:
				return false
			sync.req_prop_grab(String(prop.name), true)
			_held_prop_names.append(String(prop.name)) # optimistic; _on_grab_result removes it if the server said no
		else:
			prop.grab()
			_held_props.append(prop)
		return true
	var bush: FruitBush = builder.pick_bush_at(screen_pos, global_position, GRAB_REACH)
	if bush == null:
		return false
	if is_client:
		var sync = Globals.world_sync
		if sync == null:
			return false
		sync.req_pick_bush(String(bush.get_path()))
		return true
	var fruit: ResourceProp = builder.pick_bush_fruit(bush)
	if fruit == null:
		return false
	fruit.grab()
	_held_props.append(fruit)
	return true

func _update_grab_online() -> void:
	var sync = Globals.world_sync
	if sync == null:
		_set_grab_hint("")
		return
	if not sync.grab_result.is_connected(_on_grab_result):
		sync.grab_result.connect(_on_grab_result)
	for i in range(_held_prop_names.size() - 1, -1, -1):
		var held := builder.get_node_or_null(NodePath(String(_held_prop_names[i]))) as ResourceProp
		if held == null or held.collected:
			_held_prop_names.remove_at(i) # it was collected (or is gone)
	_update_pick_hover(true)
	if not Globals.is_gameplay_input_blocked() and Input.is_action_just_pressed("grab"):
		use_active_item()
	if not Globals.is_gameplay_input_blocked() and Input.is_action_just_pressed("drop") and not _held_prop_names.is_empty():
		var drop_name := String(_active_held_prop.name) if (_active_held_prop != null and is_instance_valid(_active_held_prop) and _held_prop_names.has(String(_active_held_prop.name))) else String(_held_prop_names.back())
		if _active_held_prop != null and is_instance_valid(_active_held_prop) and String(_active_held_prop.name) == drop_name:
			_active_held_prop.visible = true
		_held_prop_names.erase(drop_name)
		sync.req_prop_grab(drop_name, false)
	_set_carry_hint("   [Q] Drop  (hold [Q]: all)" if not _held_prop_names.is_empty() else "")
	# Our own torch is placed here: waiting for the host to send it back trails a round trip behind us
	var torch := _carried_torch()
	if torch != null:
		torch.predicted_frame = Engine.get_physics_frames()
		torch.carry_beside(global_position, Vector3.FORWARD.rotated(Vector3.UP, view_node.rotation.y) if view_node != null else Vector3.FORWARD)

func _on_grab_result(prop_name: String, ok: bool) -> void:
	if ok:
		if not _held_prop_names.has(prop_name):
			_held_prop_names.append(prop_name)
	else:
		_held_prop_names.erase(prop_name)

class _ProgressArc extends Control:
	var progress := 0.0:
		set(v):
			progress = clampf(v, 0.0, 1.0)
			visible = progress > 0.005
			queue_redraw()
	func _init() -> void:
		custom_minimum_size = Vector2(36, 36)
		size = Vector2(36, 36)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		visible = false
	func _draw() -> void:
		var c := size * 0.5
		var r := maxf(minf(size.x, size.y) * 0.4, 12.0)
		draw_arc(c, r, 0.0, TAU, 32, Color(0.12, 0.1, 0.08, 0.8), 5.0, true)
		if progress > 0.005:
			draw_arc(c, r, -PI * 0.5, -PI * 0.5 + TAU * progress, 32, Color(1.0, 0.82, 0.32, 1.0), 5.0, true)

var _progress_arc: _ProgressArc = null

func _set_progress_arc(ratio: float) -> void:
	if _progress_arc == null and grab_hint != null and grab_hint.get_parent() != null:
		_progress_arc = _ProgressArc.new()
		_progress_arc.name = "TaskProgressArc"
		_progress_arc.z_index = 10
		var parent_node := grab_hint.get_parent()
		while parent_node is Container and parent_node.get_parent() != null:
			parent_node = parent_node.get_parent()
		parent_node.add_child(_progress_arc)
	if _progress_arc != null:
		if grab_hint != null and ratio > 0.005:
			var panel_top_margin := 0.0
			var panel_style := grab_hint.get_theme_stylebox("panel") as StyleBoxFlat
			if panel_style != null:
				panel_top_margin = maxf(0.0, panel_style.expand_margin_top)
			var arc_size := Vector2(36, 36)
			_progress_arc.size = arc_size
			_progress_arc.position = Vector2(
				grab_hint.global_position.x + (grab_hint.size.x - arc_size.x) * 0.5,
				grab_hint.global_position.y - panel_top_margin - arc_size.y - 8.0
			)
		_progress_arc.progress = ratio

func _set_grab_hint(text: String) -> void:
	if grab_hint == null or grab_hint_label == null:
		return
	grab_hint.modulate.a = 1.0
	grab_hint.visible = text != ""
	grab_hint_label.text = text
	var is_active_progress := text.contains("Igniting...") or text.contains("Lighting torch...") or text.contains("Burying...") or _drop_all_timer > 0.0 or (text.contains("to sleep...") and _sleep_holding)
	if text == "" or (not is_active_progress and _progress_arc != null and _progress_arc.progress > 0.0):
		_set_progress_arc(0.0)

func _unhandled_key_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked():
		return
	if event is InputEventKey and event.keycode == KEY_F8 and event.pressed and not event.echo:
		Globals.dev_mode = not Globals.dev_mode
	if event is InputEventKey and event.is_action(SLEEP_ACTION) and not event.echo:
		if not event.pressed:
			_cancel_sleep_hold()
		elif is_resting or Globals.dev_mode:
			_toggle_sleep() # getting up is a tap; dev mode sleeps instantly (to skip time)
		else:
			_begin_sleep_hold()

# --- Walking into a stockpile sets down whatever belongs there (no key needed) ---
var _last_zone: int = ZoneMap.Type.NONE

# Fires once on ENTERING a zone (not every frame inside it), so grabbing a log off the pile while standing in it doesn't just
# drop it again; step out and back in to deposit. Only items that belong to that zone go (logs in the log stockpile, fruit in the
# food stockpile). Offline / host only; an online client still drops with Q.
func _auto_drop_in_stockpile() -> void:
	var zone: int = builder.zone_at(global_position)
	var entered := zone != _last_zone and zone != ZoneMap.Type.NONE
	_last_zone = zone
	if not entered or collapsed or is_resting:
		return
	var dropped: Array[ResourceProp] = []
	for i in range(_held_props.size() - 1, -1, -1):
		var held_prop := _held_props[i] as ResourceProp
		if not is_instance_valid(held_prop):
			continue
		var resource_type := String(held_prop.get_meta("resource_type", ""))
		if resource_type == "" or builder.zone_for_resource(resource_type) != zone or builder.is_stockpile_full(resource_type):
			continue
		_held_props.remove_at(i)
		dropped.append(held_prop)
	if not dropped.is_empty():
		builder.drop_props_into_stockpile(dropped)

func _auto_deliver_to_site() -> void:
	if collapsed or is_resting or _held_props.is_empty() or builder == null:
		return
	for site_id in builder.construction_sites.keys():
		var site = builder.construction_sites[site_id]
		if _distance_to(site.position) <= BUILD_MATERIAL_DELIVERY_REACH:
			_try_deliver_build_material(site_id)
			if _held_props.is_empty():
				return

# --- Hold the "drop" action (Q) to put down everything you are carrying at once; tap Q drops the top one ---
const DROP_ALL_HOLD := 0.9 # seconds: long enough that dropping everything is never an accident
var _drop_all_timer := 0.0
func _show_drop_ring(progress01: float) -> void:
	_set_progress_arc(progress01)

func _update_drop_all(delta: float) -> void:
	var online := Globals.online_client
	var holding := not (_held_prop_names.is_empty() if online else _held_props.is_empty())
	if Globals.is_gameplay_input_blocked() or not holding or collapsed or is_resting or not Input.is_action_pressed("drop"):
		if _drop_all_timer > 0.0:
			_drop_all_timer = 0.0
			_show_drop_ring(0.0)
		return
	_drop_all_timer += delta
	_show_drop_ring(_drop_all_timer / DROP_ALL_HOLD)
	if _drop_all_timer < DROP_ALL_HOLD:
		return
	_drop_all_timer = 0.0
	_show_drop_ring(0.0)
	if online:
		while not _held_prop_names.is_empty():
			Globals.world_sync.req_prop_grab(String(_held_prop_names.pop_back()), false)
	else:
		while not _held_props.is_empty():
			var held_prop := _held_props.pop_back() as ResourceProp
			if is_instance_valid(held_prop):
				held_prop.visible = true
				held_prop.release(Vector3(velocity.x, 0.0, velocity.z))

# --- Burying the dead: hold BURY_KEY beside a body (offline / host only; citizens also bury, see Citizen._update_burying) ---
const BURY_KEY := KEY_H
const BURY_REACH := 2.5
const BURY_TIME := 2.0 # seconds of holding
const STUMP_CLEAR_TIME := 4.0 # seconds of click-and-hold to dig a stump out yourself (a citizen takes 6)
var _stump_target: Node3D = null
var _stump_progress := 0.0

## Click-and-hold on a stump in reach (like chopping a tree): a bar fills, then it is gone for good (Builder.clear_stump)
func _try_start_stump(screen_pos: Vector2) -> void:
	var stump: Node3D = builder.pick_stump_node_at(screen_pos)
	if stump != null and _distance_to(stump.global_position) <= Builder.PLAYER_WORK_REACH:
		_stump_target = stump
		_stump_progress = 0.0
		get_viewport().set_input_as_handled()

func _stop_stump_clearing() -> void:
	if builder != null and is_instance_valid(_stump_target):
		builder.clear_stump_progress(_stump_target) # (releasing the button early drops the progress)
	_stump_target = null
	_stump_progress = 0.0

func _update_stump_clearing(delta: float) -> void:
	if _stump_target == null:
		return
	if not is_instance_valid(_stump_target) or _stump_target.is_queued_for_deletion() \
			or _distance_to(_stump_target.global_position) > Builder.PLAYER_WORK_REACH + 1.0:
		_stop_stump_clearing()
		return
	_stump_progress += delta
	builder.update_stump_progress(_stump_target, _stump_progress / STUMP_CLEAR_TIME)
	if _stump_progress >= STUMP_CLEAR_TIME:
		var stump := _stump_target
		_stop_stump_clearing()
		if Globals.online_client:
			if Globals.world_sync != null:
				Globals.world_sync.req_clear_stump(builder.stump_tree_name(stump), String(stump.get_path()))
		else:
			builder.clear_stump(stump)
var _bury_progress := 0.0

func _update_burying(delta: float) -> void:
	if Globals.online_client or Globals.dev_mode or collapsed or is_resting or Globals.is_gameplay_input_blocked():
		_bury_progress = 0.0
		return
	var corpse: Node3D = null
	var best := BURY_REACH
	for node in get_tree().get_nodes_in_group("corpse"):
		var body := node as Node3D
		if body != null and not body.is_queued_for_deletion() and _distance_to(body.global_position) < best:
			best = _distance_to(body.global_position)
			corpse = body
	if corpse == null:
		_bury_progress = 0.0
		return
	if Input.is_key_pressed(BURY_KEY) or mobile_bury_held:
		_bury_progress += delta
		_set_progress_arc(_bury_progress / maxf(BURY_TIME, 0.05))
		_set_grab_hint("Burying...")
		if _bury_progress >= BURY_TIME:
			_bury_progress = 0.0
			_set_progress_arc(0.0)
			for citizen in get_tree().get_nodes_in_group("citizen"): # laying a body to rest eases everyone nearby (see Citizen.comfort_from_burial)
				if citizen.has_method("comfort_from_burial") and citizen.global_position.distance_to(corpse.global_position) <= 15.0:
					citizen.comfort_from_burial()
			corpse.queue_free()
	else:
		if _bury_progress > 0.0:
			_set_progress_arc(0.0)
		_bury_progress = 0.0
		_set_grab_hint("Hold [H] to bury")

var is_in_hut := false
var _hut_id := NO_ID
var _hut_exit_pos := Vector3.INF
var _hut_saved_layer := 0
var _hut_saved_mask := 0

func _enter_hut(shelter_id: String) -> void:
	if is_in_hut:
		return
	_hut_id = shelter_id
	_hut_exit_pos = global_position
	_hut_saved_layer = collision_layer
	_hut_saved_mask = collision_mask
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	is_in_hut = true
	visible = false

func _leave_hut() -> void:
	if not is_in_hut:
		return
	is_in_hut = false
	_hut_id = NO_ID
	collision_layer = _hut_saved_layer
	collision_mask = _hut_saved_mask
	if _hut_exit_pos.is_finite():
		global_position = _hut_exit_pos
	_hut_exit_pos = Vector3.INF
	velocity = Vector3.ZERO
	visible = true

func _update_hut_sleep() -> void:
	if collapsed or is_dead or builder == null or Globals.is_gameplay_input_blocked():
		return
	if is_resting:
		if Input.is_action_just_pressed("grab"):
			_toggle_sleep()
		return
	if _hover_burning_id != NO_ID:
		return
	var holding := not (_held_prop_names.is_empty() if Globals.online_client else _held_props.is_empty())
	var shelter_id: String = builder.nearby_shelter_id(global_position)
	if shelter_id == NO_ID or _used_item_frame == Engine.get_physics_frames():
		return
	if holding:
		if _sleep_msg_timer <= 0.0 and not _sleep_holding and _hover_prop == null and _hover_bush == null:
			var ch := grab_hint_label.text if (grab_hint != null and grab_hint.visible and grab_hint_label != null) else ""
			if ch == "":
				_set_grab_hint("Drop item [Q] to sleep")
		return
	if Input.is_action_just_pressed("grab"):
		_toggle_sleep()
		if is_resting:
			_enter_hut(shelter_id)
		return
	if _sleep_msg_timer <= 0.0 and not _sleep_holding and _hover_prop == null and _hover_bush == null:
		var current_hint := grab_hint_label.text if (grab_hint != null and grab_hint.visible and grab_hint_label != null) else ""
		if current_hint == "":
			_set_grab_hint("Press [E] to sleep")
		elif not current_hint.contains("[E] to sleep"):
			_set_grab_hint(current_hint + "   [E] to sleep")

## Lie down / get up. Sleeping recharges energy much faster than standing around (and fastest beside a shelter), but only works
## while you are standing on the ground and not already fully rested.
const SLEEP_ACTION := &"sleep"
const SLEEP_MAX_ENERGY_RATIO := 0.8

func _action_key_name(action: StringName, fallback: String) -> String:
	if InputMap.has_action(action):
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey:
				return ev.as_text_physical_keycode() if ev.physical_keycode != KEY_NONE else ev.as_text_keycode()
	return fallback

func _sleep_key_name() -> String:
	return _action_key_name(SLEEP_ACTION, "U")

func _destroy_key_name() -> String:
	return _action_key_name(DESTROY_ACTION, "F")
const SLEEP_WAKE_DAMAGE := 1.0 # health lost since falling asleep (or since the best health reached asleep) that wakes you
const SLEEP_MSG_DURATION := 2.5
const SLEEP_MSG_FADE := 1.0
var _sleep_health := 100.0
var _sleep_msg := ""
var _sleep_msg_timer := 0.0

## Why the sleep key did nothing: shown for a couple of seconds, instead of failing silently
func _refuse_sleep(reason: String) -> void:
	_sleep_msg = reason
	_sleep_msg_timer = SLEEP_MSG_DURATION

## Falling asleep takes a press AND HOLD of the sleep key, so a stray tap can't black the screen out and speed time up.
## Letting go, moving, or anything that stops you being able to lie down cancels it. Getting up is still a tap.
const SLEEP_HOLD_TIME := 1.2 # real seconds the key must be held
var _sleep_holding := false
var _sleep_hold := 0.0

func _begin_sleep_hold() -> void:
	if collapsed or is_dead:
		return
	var reason := _sleep_block_reason()
	if reason != "":
		_refuse_sleep(reason) # no point holding for something that will be refused
		return
	_sleep_holding = true
	_sleep_hold = 0.0

func _cancel_sleep_hold() -> void:
	_sleep_holding = false
	_sleep_hold = 0.0
	_set_progress_arc(0.0)

func mobile_attack() -> void:
	if not Globals.is_gameplay_input_blocked() and not collapsed and not is_resting:
		_try_attack(direction)

func mobile_destroy() -> void:
	if not Globals.is_gameplay_input_blocked() and not collapsed and not is_resting:
		_try_destroy(direction)

func mobile_ignite_pressed(pressed: bool) -> void:
	mobile_ignite_held = pressed

## Which context actions make sense right now ("drop", "eat", "sleep", "bury", "attack", "destroy"): the mobile HUD shows only these,
## instead of every button at once (see MobileHUD). Mirrors the conditions the keyboard actions check.
func mobile_context_actions() -> PackedStringArray:
	var out := PackedStringArray()
	if builder == null or is_dead or collapsed:
		return out
	if is_resting:
		out.append("sleep") # the only thing to do asleep is get up
		return out
	var online := Globals.online_client
	var holding := not (_held_prop_names.is_empty() if online else _held_props.is_empty())
	if holding:
		out.append("drop")
		if _use_hint().contains("[E]"):
			out.append("eat")
	elif builder.is_near_shelter(global_position) or (energy < max_energy * 0.5 and _sleep_block_reason() == ""):
		out.append("sleep")
	if not online and not Globals.dev_mode and _corpse_in_reach():
		out.append("bury")
	if not online and _nearest_attackable() != null:
		out.append("attack")
	var destroy_target := _aimed_destroy_target(Globals.aim_position())
	if not destroy_target.is_empty() and destroy_target.get("kind", "") in ["demolish", "gatherable"]:
		out.append("destroy")
	if is_instance_valid(_torch) and (_torch.lit or _torch.nearby_flame() != null):
		out.append("ignite")
	return out

func _corpse_in_reach() -> bool:
	for node in get_tree().get_nodes_in_group("corpse"):
		var body := node as Node3D
		if body != null and not body.is_queued_for_deletion() and _distance_to(body.global_position) < BURY_REACH:
			return true
	return false

func mobile_sleep_pressed(pressed: bool) -> void:
	mobile_sleep_held = pressed
	if not pressed:
		_cancel_sleep_hold()
	elif not Globals.is_gameplay_input_blocked():
		if is_resting or Globals.dev_mode:
			_toggle_sleep()
		else:
			_begin_sleep_hold()

func _update_sleep_hold(delta: float) -> void:
	if not _sleep_holding:
		return
	if is_resting or collapsed or is_dead or Globals.is_gameplay_input_blocked() or not (Input.is_action_pressed(SLEEP_ACTION) or mobile_sleep_held) \
			or Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down").length() > 0.1 or Globals.mobile_move.length() > 0.1:
		_cancel_sleep_hold()
		return
	_sleep_hold += delta / maxf(Engine.time_scale, 0.01) # (real seconds)
	if _sleep_hold >= SLEEP_HOLD_TIME:
		_cancel_sleep_hold()
		_toggle_sleep() # re-checks everything, and refuses with a message if it no longer works
	else:
		_set_progress_arc(_sleep_hold / maxf(SLEEP_HOLD_TIME, 0.05))
		_set_grab_hint("Hold [%s] to sleep... %d%%" % [_sleep_key_name(), int(100.0 * _sleep_hold / SLEEP_HOLD_TIME)])

## Why you can't lie down right now ("" = you can)
func _sleep_block_reason() -> String:
	if is_in_fluid():
		return "You can't sleep in the water"
	# (standing on a slope or a log can flicker is_on_floor(), so a nearly still body counts as standing)
	if not is_on_floor() and absf(velocity.y) > 0.5:
		return "You can't sleep in mid-air"
	var at_night: bool = builder != null and builder.is_night()
	if not at_night and energy >= max_energy * SLEEP_MAX_ENERGY_RATIO:
		return "You're not tired enough to sleep (energy must be under 80%)"
	if hunger <= 0.0:
		return "You're starving: eat something first" # starving hurts, which would wake you at once
	return ""

func _toggle_sleep() -> void:
	if collapsed:
		return # out cold: you wake when you are rested enough
	if is_resting:
		is_resting = false # pressing the key again gets you up
		return
	if is_dead:
		return
	if Globals.dev_mode:
		_stop_work()
		_sleep_health = health
		_sleep_msg_timer = 0.0
		_sleep_msg = ""
		is_resting = true # dev mode can sleep anywhere (to skip time), so none of the checks below apply
		return
	var block_reason := _sleep_block_reason()
	if block_reason != "":
		_refuse_sleep(block_reason)
		return
	_stop_work() # put down the axe
	_sleep_health = health
	_sleep_msg_timer = 0.0
	_sleep_msg = ""
	is_resting = true

func _unhandled_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked() or collapsed or is_resting:
		return
	if event.is_action_pressed(ATTACK_ACTION) and not event.is_echo():
		_try_attack(direction)
		return
	if event.is_action_pressed(DESTROY_ACTION) and not event.is_echo():
		_try_destroy(direction)
		return
	# Click-AND-HOLD to gather a resource OR help build a construction site --
	# same gesture, branches on what's under the cursor (see _try_start_work).
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _try_click_grab(Globals.aim_position()):
				get_viewport().set_input_as_handled()
				return
			if _can_pick_by_click():
				var burning_id := _aimed_burning_target(Globals.aim_position())
				if burning_id != NO_ID and _active_full_bucket() != null:
					use_active_item()
					get_viewport().set_input_as_handled()
					return
			_try_start_work(Globals.aim_position())
		else:
			_stop_work()

func _try_start_work(screen_pos: Vector2) -> void:
	if builder == null or (builder.build_mode and not builder.delete_mode):
		return # building mode: left click places things
	# A citizen is selected -- this click is for assigning them (see CitizenSelector)
	var selector = get_tree().get_first_node_in_group("citizen_selector")
	if selector and selector.selected_citizen != null:
		return
	
	# A construction site is picked by its on-screen region (the crosshair / cursor over the site, see
	# Builder.pick_site_in_screen) rather than by where a physics ray lands on the ground.
	if not builder.delete_mode:
		var site_id: String = builder.pick_site_in_screen(screen_pos, global_position, Builder.PLAYER_WORK_REACH)
		if site_id != NO_ID:
			build_target_id = site_id
			_build_assigned = true
			builder.assign_builder_to_site(Builder.PLAYER_BUILDER_ID, site_id)
			get_viewport().set_input_as_handled()
			return
	
	# A stump is tried before trees: a plain ray against its own collider, so the trees around it can't claim the click
	if not builder.delete_mode:
		_try_start_stump(screen_pos)
		if _stump_target != null:
			return
	
	var hit := _raycast_target_in_reach(screen_pos)
	if hit.id == NO_ID:
		return
	
	# Taking things apart (demolishing, felling trees, clearing bushes) is done with the attack/destroy strikes (_try_destroy),
	# never by click-and-hold. Delete mode has no hold-click action either.
	if builder.delete_mode:
		return
	
	# Construction site takes priority over gathering at the same spot.
	if hit.is_site:
		build_target_id = hit.id
		builder.assign_builder_to_site(Builder.PLAYER_BUILDER_ID, hit.id)
		get_viewport().set_input_as_handled()
		return
	
	if builder.is_click_harvest(hit.id):
		_harvest_by_click(hit.id)
		get_viewport().set_input_as_handled()

## Easy resources (hay) come away whole with one click, for the effort of a single strike. Sturdy ones go through _try_destroy.
func _harvest_by_click(id: String) -> void:
	if (builder.placed_structures[id]["node"] as Gatherable).is_depleted():
		return # still stubble
	energy -= LUNGE_ENERGY * 0.5
	hunger -= LUNGE_HUNGER * 0.5
	var result: Dictionary = builder.add_chop_progress(id, 1.0)
	hunger += result.get("hunger_bonus", 0.0)
	Audio.play(Builder.SFX_REMOVE, -20)

func _stop_work() -> void:
	_stop_gathering()
	_stop_building_task()
	_stop_stump_clearing()
	demolish_target_id = NO_ID

func cancel_gameplay_input() -> void:
	_stop_work()

# True while a click-and-hold gather/build/demolish is active (the camera drag in view.gd checks this)
func is_working() -> bool:
	return gather_target_id != NO_ID or build_target_id != NO_ID or demolish_target_id != NO_ID or _stump_target != null

func _stop_gathering() -> void:
	gather_target_id = NO_ID

func _stop_building_task() -> void:
	if build_target_id != NO_ID and builder != null:
		builder.release_builder(Builder.PLAYER_BUILDER_ID)
	build_target_id = NO_ID
	_build_assigned = false

# Progress itself accrues in Builder._process_construction() purely because
# PLAYER_BUILDER_ID is in assigned_builders -- this only validates the hold is
# still legitimate and pays the energy cost.
func _update_building_task(delta: float) -> void:
	if build_target_id == NO_ID:
		return
	if builder == null or not builder.construction_sites.has(build_target_id):
		_stop_building_task() # site finished or demolished mid-hold
		return
	
	var site = builder.construction_sites[build_target_id]
	if _distance_to(site.position) > Builder.PLAYER_WORK_REACH:
		_stop_building_task()
		return
	
	# Progress only counts while the crosshair (or the cursor, when unlocked) is over the site's on-screen region. Looking away
	# pauses the work without ending the click-and-hold: look back at the site and it carries on.
	var over_site: bool = builder.screen_point_over_site(build_target_id, Globals.aim_position())
	if over_site != _build_assigned:
		_build_assigned = over_site
		if over_site:
			builder.assign_builder_to_site(Builder.PLAYER_BUILDER_ID, build_target_id)
		else:
			builder.release_builder(Builder.PLAYER_BUILDER_ID)
	if not over_site:
		return # no labour, so no energy cost either
	if _distance_to(site.position) <= BUILD_MATERIAL_DELIVERY_REACH:
		_try_deliver_build_material(build_target_id)
	if not Globals.dev_mode:
		energy -= builder.structures[site.structure_index].build_energy_required * delta

const BUILD_MATERIAL_DELIVERY_REACH := Builder.SITE_DELIVERY_REACH

func _try_deliver_build_material(site_id: String) -> void:
	if Globals.online_client or _held_props.is_empty():
		return
	var missing_resource: String = builder.get_site_missing_resource(site_id)
	if missing_resource == "":
		return
	for i in range(_held_props.size() - 1, -1, -1):
		var prop := _held_props[i] as ResourceProp
		if not is_instance_valid(prop) or String(prop.get_meta("resource_type", "")) != missing_resource:
			continue
		if builder.deliver_site_resource(site_id, missing_resource, prop):
			_held_props.remove_at(i)
			_held_prop_names.erase(String(prop.name))
			return

# True 3D distance (height counts): a gatherable's reach is a sphere around it, same as its interact_hint.
func _distance_to(pos: Vector3) -> float:
	return global_position.distance_to(pos)

# Picks the construction site / placed structure under the cursor (a real physics pick, see
# Builder.pick_world_position) and checks it is within the player's reach.
# {id: String, is_site: bool}; id == NO_ID if nothing qualifies.
func _raycast_target_in_reach(screen_pos: Vector2) -> Dictionary:
	var none := {"id": NO_ID, "is_site": false}
	if builder == null:
		return none
	
	# A tree is picked by its whole shape (Builder.pick_object_at), not by where the ray lands on the ground.
	# Whatever the nearest hit is wins: a tree in front hides a site behind it, and an out-of-reach tree
	# is a miss rather than letting the click fall through to something behind it.
	var object_id: String = builder.pick_object_at(screen_pos)
	if object_id != NO_ID:
		if _distance_to(builder.get_structure_position(object_id)) <= builder.get_gather_reach(object_id):
			return {"id": object_id, "is_site": false}
		return none
	
	var picked = builder.pick_world_position(screen_pos)
	if picked == null:
		return none
	var world_position: Vector3 = picked
	
	# The ray can end on something far away, prevent out of range outputs
	if _distance_to(world_position) > Builder.PLAYER_WORK_REACH + Builder.PICK_RADIUS:
		return none
	
	var site_id: String = builder.get_nearest_construction_site(world_position)
	if site_id != NO_ID and builder.construction_sites[site_id].position.distance_to(world_position) <= Builder.PICK_RADIUS:
		if _distance_to(builder.construction_sites[site_id].position) <= Builder.PLAYER_WORK_REACH:
			return {"id": site_id, "is_site": true}
	
	var structure_id: String = builder.get_structure_at_point(world_position, Builder.PICK_RADIUS)
	if structure_id != NO_ID and _distance_to(builder.get_structure_position(structure_id)) <= Builder.PLAYER_WORK_REACH:
		return {"id": structure_id, "is_site": false}
	
	return none
