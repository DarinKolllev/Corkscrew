extends CharacterBody3D

# --- Tunables ---
@export var walk_speed := 5.5
@export var sprint_speed := 9.5
@export var crouch_speed := 3.0
@export var jump_force := 6.5
@export var gravity := 22.0
@export var air_control := 4.0
@export var ground_friction := 8.0
@export var mouse_sensitivity := 0.003

@export var slide_speed := 11.0
@export var slide_duration := 0.85
@export var wall_run_speed := 8.5
@export var wall_run_max_time := 1.2
@export var wall_jump_force := 6.5
@export var vault_side_impulse := 5.0
@export var mantle_height := 1.6

@export var fov_default := 90.0
@export var fov_sprint_bonus := 10.0  
@export var tilt_max_deg := 8.0
@export var coyote_time := 0.14
@export var jump_buffer := 0.18

@export var hang_reach_height := 2.2
@export var hang_grip_offset := 0.35
@export var hang_head_below_ledge := 0.4
@export var hang_climb_duration := 0.35
@export var shimmy_speed := 1.8

@export var bob_amplitude := 0.055
@export var bob_frequency := 9.0
@export var land_dip_threshold := 6.0
@export var land_dip_max := 0.25
@export var fov_kick_slide := 12.0
@export var fov_kick_vault := 8.0

@export var kill_y := -20.0
@export var respawn_fade := 0.25

# --- State ---
var is_sliding := false
var slide_timer := 0.0
var is_wall_running := false
var wall_normal := Vector3.ZERO
var wall_run_timer := 0.0
var _wall_run_scored := false
var _wall_disconnect_t := 999.0
var _last_wall_rid: int = 0
var _coyote := 0.0
var _jump_buffer_t := 0.0
var _tilt_target := 0.0
var is_hanging := false
var _hang_normal := Vector3.ZERO
var _hang_climbing := false
var _grab_cooldown := 0.0

var _bob_time := 0.0
var _land_dip := 0.0
var _fov_kick := 0.0
var _recoil_pitch := 0.0
var _prev_velocity_y := 0.0
var _prev_on_floor := true
var _base_cam_pos := Vector3.ZERO

var _spawn_transform: Transform3D
var _is_dying := false

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var collision: CollisionShape3D = $CollisionShape3D
@onready var _capsule: CapsuleShape3D = collision.shape

func _ready() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_base_cam_pos = camera.position
	_apply_settings()
	camera.fov = fov_default
	SaveManager.settings_changed.connect(_apply_settings)
	_spawn_transform = global_transform

func _apply_settings() -> void:
	mouse_sensitivity = SaveManager.data.settings.mouse_sensitivity
	fov_default = SaveManager.data.settings.fov

func _input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-e.relative.x * mouse_sensitivity)
		head.rotate_x(-e.relative.y * mouse_sensitivity)
		head.rotation.x = clamp(head.rotation.x, -PI/2 + 0.01, PI/2 - 0.01)
	if e.is_action_pressed("ui_cancel"):
		var pm := get_tree().current_scene.get_node_or_null("PauseMenu")
		if pm and not pm.visible:
			pm.open()
			get_viewport().set_input_as_handled()
	if e.is_action_pressed("jump"):
		_jump_buffer_t = jump_buffer

func _physics_process(delta: float) -> void:
	if _is_dying:
		return
	if global_position.y < kill_y:
		_die_and_respawn()
		return
	_jump_buffer_t = max(_jump_buffer_t - delta, 0.0)
	_grab_cooldown = max(_grab_cooldown - delta, 0.0)
	if is_hanging:
		_process_hang(delta)
		move_and_slide()
		return

	var on_floor := is_on_floor()
	if on_floor:
		_coyote = coyote_time
		wall_run_timer = 0.0
		_wall_run_scored = false
		_wall_disconnect_t = 999.0
		_last_wall_rid = 0
	else:
		_coyote = max(_coyote - delta, 0.0)

	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_backward")
	var wish := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	var sprinting := Input.is_action_pressed("sprint") and input_dir.y < 0.0 and not is_sliding

	# Gravity (unless wall-running clamps it)
	if not is_wall_running:
		velocity.y -= gravity * delta

	# Ground movement
	if on_floor and not is_sliding:
		var target_speed := sprint_speed if sprinting else walk_speed
		var target := wish * target_speed
		velocity.x = lerp(velocity.x, target.x, ground_friction * delta)
		velocity.z = lerp(velocity.z, target.z, ground_friction * delta)
	# Air control (preserve momentum, gentle nudge)
	elif not on_floor and not is_wall_running:
		if wish.length() > 0.01:
			var hv := Vector3(velocity.x, 0, velocity.z)
			var target := wish * maxf(hv.length(), sprint_speed)
			hv = hv.lerp(target, air_control * delta)
			velocity.x = hv.x; velocity.z = hv.z

	# Try to grab a ledge whenever airborne (and not wall-running)
	if not on_floor and not is_wall_running and not is_hanging:
		_try_ledge_grab(false)

	# Active grab: press interact to snatch nearby ledges (works on ground too)
	if Input.is_action_just_pressed("interact") and not is_hanging and _grab_cooldown <= 0.0:
		_try_ledge_grab(true)

	# Jump / vault / walljump
	if _jump_buffer_t > 0.0:
		if is_wall_running:
			velocity = wall_normal * wall_jump_force + Vector3.UP * jump_force
			is_wall_running = false
			_wall_disconnect_t = 0.0
			_jump_buffer_t = 0.0
			GameState.report_move("walljump")
		elif _coyote > 0.0:
			if not _try_vault():
				velocity.y = jump_force
				GameState.report_move("jump")
				AudioManager.sfx("jump")
			_coyote = 0.0
			_jump_buffer_t = 0.0

	# Slide start
	if Input.is_action_just_pressed("slide") and on_floor and sprinting and not is_sliding:
		_start_slide()

	# Sliding physics
	if is_sliding:
		slide_timer -= delta
		velocity.x = lerp(velocity.x, 0.0, 0.5 * delta)
		velocity.z = lerp(velocity.z, 0.0, 0.5 * delta)
		if (slide_timer <= 0.0 or not Input.is_action_pressed("slide")) and _can_stand():
			_end_slide()

	# Wall run
	if not on_floor and not is_sliding:
		_update_wall_run(delta)
	elif is_wall_running:
		is_wall_running = false
		_tilt_target = 0.0

	update_camera_juice(delta, on_floor, sprinting)

	move_and_slide()

	# Running sound loop
	var h_speed := Vector3(velocity.x, 0, velocity.z).length()
	var running := is_on_floor() and h_speed > 2.0 and not is_sliding and not is_hanging
	AudioManager.set_loop("Run", running, -6.0, clampf(h_speed / sprint_speed, 0.8, 1.15))

# ---- Helpers ----
func _start_slide() -> void:
	is_sliding = true
	slide_timer = slide_duration
	var f := -transform.basis.z
	velocity.x = f.x * slide_speed
	velocity.z = f.z * slide_speed
	_capsule.height = 1.0
	collision.position.y = -0.4
	head.position.y = 0.25
	_fov_kick = fov_kick_slide
	_recoil_pitch = deg_to_rad(-2.5)
	GameState.report_move("slide")
	AudioManager.sfx("slide")

func _can_stand() -> bool:
	var q := PhysicsRayQueryParameters3D.create(global_position, global_position + Vector3.UP * 1.0)
	q.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()

func _end_slide() -> void:
	is_sliding = false
	_capsule.height = 1.8
	collision.position.y = 0.0
	head.position.y = 0.7

func _update_wall_run(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var hit_this_frame := false
	for dir in [transform.basis.x, -transform.basis.x]:
		var q := PhysicsRayQueryParameters3D.create(global_position, global_position + dir * 0.7)
		q.exclude = [get_rid()]
		var hit := space.intersect_ray(q)
		if hit and Vector3(velocity.x, 0, velocity.z).length() > 3.0:
			hit_this_frame = true
			wall_normal = hit.normal
			var new_wall: int = hit.collider.get_instance_id() if hit.collider else 0
			# Score the first frame of a fresh wall-run, not every frame.
			if not is_wall_running:
				var is_fresh_wall: bool = (new_wall != _last_wall_rid) or (_wall_disconnect_t >= 0.35)
				if is_fresh_wall and not _wall_run_scored:
					_fov_kick = 6.0
					GameState.report_move("wallrun")
					_wall_run_scored = true
					_last_wall_rid = new_wall
				wall_run_timer = 0.0
			is_wall_running = true
			_wall_disconnect_t = 0.0
			wall_run_timer += delta
			if wall_run_timer > wall_run_max_time:
				is_wall_running = false
				_tilt_target = 0.0
				return
			velocity.y = max(velocity.y - 4.0 * delta, -2.0)
			var along := wall_normal.cross(Vector3.UP).normalized()
			if along.dot(-transform.basis.z) < 0:
				along = -along
			velocity.x = along.x * wall_run_speed
			velocity.z = along.z * wall_run_speed
			_tilt_target = -tilt_max_deg if wall_normal.dot(transform.basis.x) > 0 else tilt_max_deg
			return
	if is_wall_running:
		is_wall_running = false
		_tilt_target = 0.0
	if not hit_this_frame:
		_wall_disconnect_t += delta
		# After a long enough disconnect, allow a different scoring attempt.
		if _wall_disconnect_t >= 0.35:
			_wall_run_scored = false

func _try_vault() -> bool:
	var space := get_world_3d().direct_space_state
	var forward := -transform.basis.z
	var q1 := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.4,
		global_position + Vector3.UP * 0.4 + forward * 0.9)
	q1.exclude = [get_rid()]
	if space.intersect_ray(q1).is_empty():
		return false
	var top_probe := global_position + Vector3.UP * mantle_height + forward * 0.9
	var q2 := PhysicsRayQueryParameters3D.create(top_probe, top_probe + Vector3.DOWN * (mantle_height + 0.1))
	q2.exclude = [get_rid()]
	var hit := space.intersect_ray(q2)
	if hit.is_empty():
		return false
	var top: Vector3 = hit.position + Vector3.UP * 0.05
	if top.y - global_position.y > 1.2:
		return false
	velocity.y = jump_force * 1.05
	var side_x := Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	if abs(side_x) > 0.5:
		velocity += transform.basis.x * sign(side_x) * vault_side_impulse
		GameState.report_move("vault_right" if side_x > 0 else "vault_left")
	else:
		GameState.report_move("vault_forward")
	return true

# ---------------- LEDGE HANG ----------------
func _try_ledge_grab(force: bool = false) -> bool:
	if _grab_cooldown > 0.0:
		return false
	if not force and velocity.y > 8.0:
		return false

	var space := get_world_3d().direct_space_state
	var forward := -transform.basis.z
	var head_y: float = global_position.y + head.position.y

	# Sweep several candidate ledge heights so short obstacles (like slide boxes)
	# and tall ledges are both reachable. Values are relative to head height.
	var reach_offsets: Array[float] = [1.2, 0.8, 0.4, 0.0, -0.3]
	for off in reach_offsets:
		var ledge_y: float = head_y + off

		# 1) Chest ray: must hit a roughly vertical wall face.
		var chest_from := Vector3(global_position.x, ledge_y - 0.25, global_position.z)
		var q_chest := PhysicsRayQueryParameters3D.create(chest_from, chest_from + forward * 0.9)
		q_chest.exclude = [get_rid()]
		var chest_hit := space.intersect_ray(q_chest)
		if chest_hit.is_empty():
			continue
		if absf((chest_hit.normal as Vector3).dot(Vector3.UP)) > 0.4:
			continue # Surface too sloped to be a wall.

		# 2) High ray: just above the candidate ledge must be clear.
		var high_from := Vector3(global_position.x, ledge_y + 0.25, global_position.z)
		var q_high := PhysicsRayQueryParameters3D.create(high_from, high_from + forward * 0.9)
		q_high.exclude = [get_rid()]
		if not space.intersect_ray(q_high).is_empty():
			continue

		# 3) Down ray from above and forward: find the ledge top.
		var down_from := high_from + forward * 0.7
		var q_down := PhysicsRayQueryParameters3D.create(down_from, down_from + Vector3.DOWN * 0.9)
		q_down.exclude = [get_rid()]
		var top_hit := space.intersect_ray(q_down)
		if top_hit.is_empty():
			continue
		if (top_hit.normal as Vector3).dot(Vector3.UP) < 0.6:
			continue

		var ledge_top: Vector3 = top_hit.position
		# Sanity: ledge must be near our head, not a step or a ceiling.
		var dy: float = ledge_top.y - head_y
		if dy > 1.5 or dy < -0.5:
			continue

		var n: Vector3 = chest_hit.normal
		_hang_normal = n
		is_hanging = true
		velocity = Vector3.ZERO
		global_position = Vector3(
			ledge_top.x + n.x * hang_grip_offset,
			ledge_top.y - hang_head_below_ledge - head.position.y,
			ledge_top.z + n.z * hang_grip_offset
		)
		var look_dir := -Vector3(n.x, 0, n.z).normalized()
		if look_dir.length() > 0.01:
			rotation.y = atan2(look_dir.x, look_dir.z) + PI
		GameState.report_move("ledge_grab")
		return true
	return false

func _process_hang(delta: float) -> void:
	velocity = Vector3.ZERO
	if _hang_climbing:
		return

	var side := Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	# Jump + strafe = side eject. Plain jump or W = climb up.
	if Input.is_action_just_pressed("jump"):
		if absf(side) > 0.3:
			_eject_side(signf(side))
		else:
			_climb_up()
		return
	if Input.is_action_just_pressed("move_forward"):
		_climb_up()
		return
	if Input.is_action_just_pressed("slide") or Input.is_action_just_pressed("move_backward"):
		_drop_hang()
		return

	# Shimmy along the ledge in the player's facing frame.
	if absf(side) > 0.1:
		var along := _hang_normal.cross(Vector3.UP).normalized()
		if along.dot(transform.basis.x) < 0.0:
			along = -along
		var move_vec := along * side * shimmy_speed
		if _wall_still_there(move_vec * delta):
			global_position += move_vec * delta

func _eject_side(dir: float) -> void:
	is_hanging = false
	_hang_climbing = false
	_grab_cooldown = 0.45
	var along := _hang_normal.cross(Vector3.UP).normalized()
	if along.dot(transform.basis.x) < 0.0:
		along = -along
	velocity = along * dir * 7.5 + _hang_normal * 2.5 + Vector3.UP * (jump_force * 0.85)
	GameState.report_move("wall_eject")
	AudioManager.sfx("jump")

func _wall_still_there(offset: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var from := global_position + offset + Vector3.UP * 0.7 + Vector3.DOWN * (hang_head_below_ledge + 0.1)
	var q := PhysicsRayQueryParameters3D.create(from, from - _hang_normal * 0.8)
	q.exclude = [get_rid()]
	return not space.intersect_ray(q).is_empty()

func _climb_up() -> void:
	_hang_climbing = true
	_recoil_pitch = deg_to_rad(-4.0)
	GameState.report_move("ledge_climb")
	var final_y := global_position.y + 0.7 + hang_head_below_ledge + 0.95
	var mid := Vector3(global_position.x, final_y, global_position.z)
	var target := mid - _hang_normal * 0.7
	var tw := create_tween().set_trans(Tween.TRANS_SINE)
	tw.tween_property(self, "global_position", mid, hang_climb_duration * 0.5)
	tw.tween_property(self, "global_position", target, hang_climb_duration * 0.5)
	tw.tween_callback(func():
		is_hanging = false
		_hang_climbing = false
		velocity = Vector3.ZERO
		_grab_cooldown = 0.4)

func _drop_hang() -> void:
	is_hanging = false
	_hang_climbing = false
	velocity = _hang_normal * 2.0 + Vector3.DOWN * 1.0

# ---------------- CAMERA JUICE ----------------
func update_camera_juice(delta: float, on_floor: bool, sprinting: bool) -> void:
	var horiz_speed := Vector3(velocity.x, 0, velocity.z).length()

	var bob_target := Vector3.ZERO
	if on_floor and horiz_speed > 0.5 and not is_sliding and not is_hanging:
		var speed_ratio := clampf(horiz_speed / sprint_speed, 0.0, 1.2)
		var amp := bob_amplitude * speed_ratio
		var freq := bob_frequency * (0.7 + 0.5 * speed_ratio)
		_bob_time += delta * freq
		bob_target = Vector3(cos(_bob_time) * amp * 0.5, sin(_bob_time * 2.0) * amp, 0.0)
	else:
		_bob_time = lerp(_bob_time, 0.0, 4.0 * delta)

	if on_floor and not _prev_on_floor and _prev_velocity_y < -land_dip_threshold:
		var dip := absf(_prev_velocity_y) * 0.025
		_land_dip = clampf(dip, 0.05, land_dip_max)
		AudioManager.sfx("land")
		if dip > 0.15:
			_fov_kick = max(_fov_kick, 6.0)
	_land_dip = lerp(_land_dip, 0.0, 8.0 * delta)

	camera.position = _base_cam_pos + bob_target + Vector3(0, -_land_dip, 0)
	camera.rotation.z = lerp(camera.rotation.z, deg_to_rad(_tilt_target), 10.0 * delta)
	camera.rotation.x = lerp(camera.rotation.x, _recoil_pitch, 10.0 * delta)
	_recoil_pitch = lerp(_recoil_pitch, 0.0, 6.0 * delta)

	var fov_target := fov_default + (fov_sprint_bonus if sprinting else 0.0)
	fov_target += _fov_kick
	camera.fov = lerp(camera.fov, fov_target, 6.0 * delta)
	_fov_kick = lerp(_fov_kick, 0.0, 5.0 * delta)

	_prev_velocity_y = velocity.y
	_prev_on_floor = on_floor

func _die_and_respawn() -> void:
	_is_dying = true
	velocity = Vector3.ZERO
	var hud := get_tree().current_scene.get_node_or_null("HUD")
	if hud:
		var flash := ColorRect.new()
		flash.color = Color(0, 0, 0, 0)
		flash.anchor_right = 1.0; flash.anchor_bottom = 1.0
		flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hud.add_child(flash)
		var tw := create_tween()
		tw.tween_property(flash, "color:a", 1.0, respawn_fade)
		tw.tween_callback(_do_respawn)
		tw.tween_property(flash, "color:a", 0.0, respawn_fade)
		tw.tween_callback(flash.queue_free)
	else:
		_do_respawn()

func _do_respawn() -> void:
	global_transform = _spawn_transform
	velocity = Vector3.ZERO
	camera.rotation = Vector3.ZERO
	head.rotation.x = 0
	_tilt_target = 0.0
	_fov_kick = 0.0
	_recoil_pitch = 0.0
	is_sliding = false
	is_wall_running = false
	is_hanging = false
	_hang_climbing = false
	_capsule.height = 1.8
	collision.position.y = 0.0
	head.position.y = 0.7
	GameState.start_run(GameState.current_level_id if GameState.current_level_id != "" else "tutorial")
	_is_dying = false
