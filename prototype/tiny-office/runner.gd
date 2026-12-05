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
var last_y := 0.0
var air_time := 0.0
var fall_speed := 0.0
var was_airborne := false
var grounded = false
## How loud this worker is talking (0..1). The head moves with it and the headset lamp lights.
var talk := 0.0
var headset: Node3D
var _talk_shown := 0.0
var _talk_nod: TalkNod
var _arms: GestureArms
var _gesture_yaw := 0.0
var _mic_lamp: StandardMaterial3D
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
	elif _arms.active():
		# Standing still for a gesture: turn to face where the player was looking.
		body_visual.rotation.y = lerp_angle(body_visual.rotation.y, _gesture_yaw, minf(delta * 12, 1))
	var pace := minf(motion.length(), 1.0)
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
	# Talking: syllables come in fast, the head settles more slowly between them.
	_talk_shown = lerpf(_talk_shown, talk, minf(delta * (30.0 if talk > _talk_shown else 7.0), 1.0))
	_talk_nod.amount = _talk_shown if headset.visible else 0.0
	var lit := clampf(_talk_shown * 4.0, 0.0, 1.0) if headset.visible else 0.0
	_mic_lamp.albedo_color = Color("#3d4a3a").lerp(Color("#8dff6e"), lit)
	_mic_lamp.emission_energy_multiplier = lit * 3.0

## A chunky office headset on the head bone: band, two cups in the player's colour, and a mic
## boom whose tip lights green while this worker talks. Hidden when voice chat is unavailable.
func _build_headset(skeleton: Skeleton3D, slot: int) -> void:
	var mount := BoneAttachment3D.new()
	mount.bone_name = "Head"
	skeleton.add_child(mount)
	headset = Node3D.new()
	headset.name = "Headset"
	headset.visible = false
	mount.add_child(headset)
	var plastic := StandardMaterial3D.new()
	plastic.albedo_color = Color("#2d3237")
	plastic.roughness = 0.55
	var accent := StandardMaterial3D.new()
	accent.albedo_color = Color("#3cbcaf") if slot == 0 else Color("#f28a45")
	accent.roughness = 0.6
	_mic_lamp = StandardMaterial3D.new()
	_mic_lamp.albedo_color = Color("#3d4a3a")
	_mic_lamp.emission_enabled = true
	_mic_lamp.emission = Color("#8dff6e")
	_mic_lamp.emission_energy_multiplier = 0.0
	# The head spans x ±0.44, y 0..1.07, z -0.55..0.50 in head space; the face looks along +Z.
	_headset_box(Vector3(0.98, 0.08, 0.16), Vector3(0, 1.0, -0.04), plastic)
	for side in [-1.0, 1.0]:
		_headset_box(Vector3(0.08, 0.5, 0.15), Vector3(side * 0.47, 0.76, -0.04), plastic)
		var cup := MeshInstance3D.new()
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = 0.2
		cylinder.bottom_radius = 0.2
		cylinder.height = 0.14
		cylinder.radial_segments = 16
		cup.mesh = cylinder
		cup.material_override = accent
		cup.rotation.z = PI / 2.0
		cup.position = Vector3(side * 0.52, 0.45, -0.02)
		headset.add_child(cup)
	# Boom from the left cup round to the mouth.
	var boom := _headset_box(Vector3(0.06, 0.06, 0.58), Vector3(-0.47, 0.3, 0.26), plastic)
	boom.rotation = Vector3(0.28, 0.42, 0)
	var tip := MeshInstance3D.new()
	var bead := SphereMesh.new()
	bead.radius = 0.075
	bead.height = 0.15
	tip.mesh = bead
	tip.material_override = _mic_lamp
	tip.position = Vector3(-0.3, 0.2, 0.55)
	headset.add_child(tip)

func _headset_box(extent: Vector3, at: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = extent
	part.mesh = box
	part.material_override = material
	part.position = at
	headset.add_child(part)
	return part

## Plays a gesture (see GestureArms.Kind) facing `yaw`; pitch aims a pointing arm up or down.
func gesture(kind: int, yaw: float, pitch: float) -> void:
	if _arms == null:
		return
	_gesture_yaw = yaw
	_arms.play(kind, pitch)
	if kind == GestureArms.Kind.CHEER:
		_kick(Vector3(-0.12, 0.2, -0.12))

func show_headset(on: bool) -> void:
	if headset != null:
		headset.visible = on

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
	var skeleton: Skeleton3D = model.find_children("*", "Skeleton3D", true, false)[0]
	_talk_nod = TalkNod.new()
	skeleton.add_child(_talk_nod)
	_arms = GestureArms.new()
	skeleton.add_child(_arms)
	_build_headset(skeleton, slot)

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


## Nods and tilts the head on top of whatever the body animation is doing, by `amount`.
class TalkNod extends SkeletonModifier3D:
	var amount := 0.0
	var _t := 0.0
	var _head := -1
	var _neck := -1

	func _process_modification_with_delta(delta: float) -> void:
		var skeleton := get_skeleton()
		if skeleton == null:
			return
		if _head < 0:
			_head = skeleton.find_bone("Head")
			_neck = skeleton.find_bone("Neck")
		_t += delta
		if amount < 0.01 or _head < 0:
			return
		# Chin lifts on loud syllables, with a slow side-to-side sway while the talk goes on.
		var lift := Quaternion(Vector3.RIGHT, -amount * 0.2)
		var sway := Quaternion(Vector3.FORWARD, sin(_t * 4.7) * 0.1 * minf(amount * 2.0, 1.0))
		skeleton.set_bone_pose_rotation(_head, skeleton.get_bone_pose_rotation(_head) * lift * sway)
		if _neck >= 0:
			var bob := Quaternion(Vector3.RIGHT, sin(_t * 9.0) * 0.05 * amount)
			skeleton.set_bone_pose_rotation(_neck, skeleton.get_bone_pose_rotation(_neck) * bob)


## Arm poses for gestures, laid over the body animation and faded in and out. Each pose is a
## direction for the upper arm and the forearm in skeleton space (the model faces +Z), so it
## does not depend on how the rig's bones happen to be oriented.
class GestureArms extends SkeletonModifier3D:
	enum Kind { WAVE, POINT, THUMBS_UP, CHEER }
	const LENGTH := [1.9, 1.6, 1.4, 1.6]
	var kind := -1
	var pitch := 0.0
	var _t := 0.0
	var _bones := {}
	var _side := -1.0

	func play(next: int, aim_pitch: float) -> void:
		if next < 0 or next >= LENGTH.size():
			return
		kind = next
		pitch = clampf(aim_pitch, -0.9, 0.9)
		_t = 0.0

	func active() -> bool:
		return kind >= 0

	func _process_modification_with_delta(delta: float) -> void:
		var skeleton := get_skeleton()
		if skeleton == null or kind < 0:
			return
		if _bones.is_empty():
			for name in ["RightArm", "RightForeArm", "RightHand", "LeftArm", "LeftForeArm", "LeftHand"]:
				_bones[name] = skeleton.find_bone(name)
			if _bones["RightArm"] < 0 or _bones["LeftArm"] < 0:
				kind = -1
				return
			_side = signf(skeleton.get_bone_global_rest(_bones["RightArm"]).origin.x)
		_t += delta
		var length: float = LENGTH[kind]
		if _t >= length:
			kind = -1
			return
		var weight := minf(smoothstep(0.0, 0.18, _t), 1.0 - smoothstep(length - 0.3, length, _t))
		var up := Vector3.UP
		var forward := Vector3.BACK  # +Z: the way the model faces
		var out := Vector3(_side, 0, 0)
		match kind:
			Kind.WAVE:
				_arm(skeleton, "Right", out * 0.6 + up * 0.8, up + out * 0.5 * sin(_t * 11.0), weight)
			Kind.POINT:
				var aim := forward * cos(pitch) + up * sin(pitch)
				_arm(skeleton, "Right", aim + out * 0.12, aim, weight)
			Kind.THUMBS_UP:
				_arm(skeleton, "Right", forward * 0.6 - up * 0.5 + out * 0.3, up * 0.6 + forward * 0.8, weight)
			Kind.CHEER:
				var pump := sin(_t * 10.0) * 0.18
				_arm(skeleton, "Right", up + out * (0.35 + pump), up + out * 0.15, weight)
				_arm(skeleton, "Left", up - out * (0.35 + pump), up - out * 0.15, weight)

	func _arm(skeleton: Skeleton3D, prefix: String, upper: Vector3, lower: Vector3, weight: float) -> void:
		_aim(skeleton, _bones[prefix + "Arm"], _bones[prefix + "ForeArm"], upper, weight)
		_aim(skeleton, _bones[prefix + "ForeArm"], _bones[prefix + "Hand"], lower, weight)

	## Turns `bone` so the line to `child` points along `target`, blended by `weight`.
	func _aim(skeleton: Skeleton3D, bone: int, child: int, target: Vector3, weight: float) -> void:
		var pose := skeleton.get_bone_global_pose(bone)
		var reach := skeleton.get_bone_global_pose(child).origin - pose.origin
		if reach.length_squared() < 1e-10 or target.length_squared() < 1e-10:
			return
		var turn := Quaternion(reach.normalized(), target.normalized())
		var wanted := Basis(turn) * pose.basis.orthonormalized()
		var parent := skeleton.get_bone_parent(bone)
		var parent_basis := skeleton.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis()
		var local := Quaternion((parent_basis.inverse() * wanted).orthonormalized())
		var now := skeleton.get_bone_pose_rotation(bone)
		skeleton.set_bone_pose_rotation(bone, now.slerp(local, weight))
