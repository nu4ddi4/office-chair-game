extends CharacterBody3D

const SPEED = 0.88
const GRAVITY = 6.5
const JUMP_SPEED = 1.45
const HEIGHT = 0.12
const COYOTE_SECONDS = 0.09
const JUMP_BUFFER_SECONDS = 0.10
const CHARACTER := "res://assets/characters/character-medium.glb"
const CHARACTER_HEIGHT := 3.76
const ANIMATIONS := {"idle": ["anim-idle", "Idle"], "walk": ["anim-walk", "Walk"], "run": ["anim-run", "Run"], "jump": ["anim-jump", "Jump"]}
const SKINS := ["res://assets/characters/skin-1.png", "res://assets/characters/skin-2.png"]

var direction = Vector2.ZERO
var jumps = 0
var step_id = 0
var respawns := 0
var body_visual: Node3D
# Client-only presentation state; the server never builds or reads it, nor loads the model.
var pose: Node3D
var animator: AnimationPlayer
var shadow: MeshInstance3D
var shadow_material: StandardMaterial3D
var dust: CPUParticles3D
var squash := Vector3.ZERO
var squash_velocity := Vector3.ZERO
var idle_cycle := 0.0
var last_y := 0.0
var air_time := 0.0
var fall_speed := 0.0
var was_airborne := false
var grounded = false
var coyote = 0.0
var jump_buffer = 0.0

func configure(slot: int, visible_runner: bool) -> void:
	collision_layer = 0
	collision_mask = 1
	safe_margin = 0.001
	floor_snap_length = 0.012
	var collider = CollisionShape3D.new()
	var capsule = CapsuleShape3D.new()
	capsule.height = HEIGHT
	capsule.radius = 0.025
	collider.shape = capsule
	collider.position.y = HEIGHT / 2.0
	add_child(collider)
	if not visible_runner:
		return
	_build_visual(slot)

func place_at(at: Vector3) -> void:
	position = at
	velocity = Vector3.ZERO
	direction = Vector2.ZERO
	grounded = false
	coyote = 0.0
	jump_buffer = 0.0

func move_input(axis: Vector2, jump: bool, delta: float) -> void:
	velocity.x = axis.x * SPEED
	velocity.z = axis.y * SPEED
	if grounded and velocity.y <= 0.0:
		coyote = COYOTE_SECONDS
	else:
		coyote = maxf(coyote - delta, 0.0)
	jump_buffer = JUMP_BUFFER_SECONDS if jump else maxf(jump_buffer - delta, 0.0)
	if jump_buffer > 0.0 and coyote > 0.0:
		velocity.y = JUMP_SPEED
		jump_buffer = 0.0
		coyote = 0.0
	elif not grounded:
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = 0
	move_and_slide()
	grounded = is_on_floor()

func animate_runner(motion: Vector2, delta: float, visible_runner: bool) -> void:
	if body_visual == null:
		return
	body_visual.visible = visible_runner
	shadow.visible = visible_runner
	if delta <= 0.0:
		return
	# Everything below is derived from where the body is, so it works the same for the local
	# runner and for the interpolated coworker, and never feeds back into movement.
	var vertical := (global_position.y - last_y) / delta
	if absf(global_position.y - last_y) > 0.3:
		vertical = 0.0
	last_y = global_position.y
	var height := _update_shadow()
	var airborne := height > 0.012
	if airborne:
		air_time += delta
		fall_speed = minf(fall_speed, vertical)
		if not was_airborne and vertical > 0.5:
			_kick(Vector3(-0.18, 0.24, -0.18))
	else:
		if was_airborne and air_time > 0.08:
			var impact := clampf(-fall_speed / 2.0, 0.25, 1.0)
			_kick(Vector3(0.3, -0.34, 0.3) * impact)
			if visible_runner:
				_puff(impact)
		air_time = 0.0
		fall_speed = 0.0
	was_airborne = airborne

	if motion.length_squared() > 0.01:
		body_visual.rotation.y = lerp_angle(body_visual.rotation.y, atan2(-motion.x, -motion.y), minf(delta * 14, 1))
	var pace := minf(motion.length(), 1.0)
	idle_cycle += delta
	# Squash and stretch: a damped spring back to the rest scale.
	squash_velocity += (-squash * 420.0 - squash_velocity * 22.0) * delta
	squash += squash_velocity * delta
	pose.scale = Vector3(1.0 + squash.x, 1.0 + squash.y, 1.0 + squash.z)

	var wanted := "idle"
	if airborne and air_time > 0.05:
		wanted = "jump"
	elif pace > 0.6:
		wanted = "run"
	elif pace > 0.08:
		wanted = "walk"
	if animator.current_animation != wanted:
		animator.play(wanted, 0.1 if wanted == "jump" else 0.18)
	animator.speed_scale = lerpf(0.8, 1.2, pace) if wanted == "walk" or wanted == "run" else 1.0
	# Lean into the run.
	pose.rotation.x = lerpf(pose.rotation.x, 0.0 if airborne else -0.08 * pace, minf(delta * 10, 1))

func _kick(amount: Vector3) -> void:
	squash_velocity += amount * 20.0

func _update_shadow() -> float:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3.UP * 0.02
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 1.6, 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		shadow.visible = false
		return 9.0
	var height: float = global_position.y - hit.position.y
	shadow.global_position = hit.position + Vector3.UP * 0.0015
	var size := clampf(1.0 - height * 1.4, 0.35, 1.0)
	shadow.scale = Vector3(size, 1.0, size)
	shadow_material.albedo_color.a = 0.42 * size
	return height

func _puff(strength: float) -> void:
	dust.global_position = global_position + Vector3.UP * 0.006
	dust.amount = int(6 + strength * 8)
	dust.initial_velocity_max = 0.12 + strength * 0.12
	dust.restart()

func _build_visual(slot: int) -> void:
	body_visual = Node3D.new()
	add_child(body_visual)
	pose = Node3D.new()
	body_visual.add_child(pose)
	# Kenney's rigged office worker (CC0), reskinned per player and scaled to the collision capsule.
	var model: Node3D = (load(CHARACTER) as PackedScene).instantiate()
	model.scale = Vector3.ONE * (HEIGHT * 1.05 / CHARACTER_HEIGHT)
	# The model faces +Z; the runner's front is -Z.
	model.rotation.y = PI
	pose.add_child(model)
	var skin := StandardMaterial3D.new()
	skin.albedo_texture = load(SKINS[slot % SKINS.size()])
	skin.roughness = 0.75
	for mesh in model.find_children("*", "MeshInstance3D", true, false):
		(mesh as MeshInstance3D).material_override = skin
	animator = AnimationPlayer.new()
	model.add_child(animator)
	animator.add_animation_library("", _animations())
	animator.play("idle")

	# Blob shadow straight below the runner, kept level and out of the body's rotation.
	shadow = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 0.03
	disc.bottom_radius = 0.03
	disc.height = 0.001
	disc.radial_segments = 20
	disc.rings = 1
	shadow.mesh = disc
	shadow_material = StandardMaterial3D.new()
	shadow_material.albedo_color = Color(0.05, 0.06, 0.07, 0.42)
	shadow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shadow.material_override = shadow_material
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow.top_level = true
	add_child(shadow)

	dust = CPUParticles3D.new()
	dust.top_level = true
	dust.emitting = false
	dust.one_shot = true
	dust.explosiveness = 0.95
	dust.lifetime = 0.45
	dust.direction = Vector3.UP
	dust.spread = 80.0
	dust.flatness = 0.7
	dust.gravity = Vector3(0, -0.15, 0)
	dust.initial_velocity_min = 0.06
	dust.damping_min = 0.4
	dust.damping_max = 0.6
	dust.scale_amount_min = 0.6
	dust.scale_amount_max = 1.0
	var fade := Curve.new()
	fade.add_point(Vector2(0, 1))
	fade.add_point(Vector2(1, 0))
	dust.scale_amount_curve = fade
	var puff := SphereMesh.new()
	puff.radius = 0.008
	puff.height = 0.016
	puff.radial_segments = 8
	puff.rings = 4
	var puff_material := StandardMaterial3D.new()
	puff_material.albedo_color = Color("#e8e2d4")
	puff_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff.material = puff_material
	dust.mesh = puff
	add_child(dust)
	last_y = position.y

# The clips come from separate files that share the model's skeleton; they are merged into one
# library once and shared by both runners.
static var _library: AnimationLibrary

static func _animations() -> AnimationLibrary:
	if _library != null:
		return _library
	_library = AnimationLibrary.new()
	for key in ANIMATIONS:
		var source: Node = (load("res://assets/characters/%s.glb" % ANIMATIONS[key][0]) as PackedScene).instantiate()
		var player: AnimationPlayer = source.find_children("*", "AnimationPlayer", true, false)[0]
		var clip: Animation = player.get_animation(ANIMATIONS[key][1]).duplicate()
		clip.loop_mode = Animation.LOOP_NONE if key == "jump" else Animation.LOOP_LINEAR
		_library.add_animation(key, clip)
		source.free()
	return _library
