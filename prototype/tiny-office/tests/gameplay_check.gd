extends SceneTree

## Headless checks for the drawn destination markers, coyote time / jump buffer
## and seat assignment. Runs without a display or a network:
##   godot --headless --path prototype/tiny-office --script res://tests/gameplay_check.gd

const Office = preload("res://office.gd")
const Run = preload("res://run.gd")
const Runner = preload("res://runner.gd")
const Session = preload("res://session.gd")

var checks := 0
var failures := 0

class Actor extends Node3D:
	var direction := Vector2.ZERO

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String, detail := "") -> void:
	checks += 1
	if not ok:
		failures += 1
	print("%s %s%s" % ["ok  " if ok else "FAIL", label, "" if detail.is_empty() else " — " + detail])

func _tick(runner, axis: Vector2, jump: bool, delta := 1.0 / 60.0) -> void:
	runner.move_input(axis, jump, delta, false)
	await physics_frame

func _run() -> void:
	await _goal_boxes()
	await _coyote_and_buffer()
	_seats()
	print("GAMEPLAY_CHECK checks=%d failures=%d" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _goal_boxes() -> void:
	var office = Office.new()
	root.add_child(office)
	office.build(false)
	var actors := []
	for i in 2:
		var actor := Actor.new()
		actor.position = Vector3(0, 0.805, 0.30)
		root.add_child(actor)
		actors.append(actor)
	var run = Run.new()
	run.office = office
	run.players = actors
	# Positions inside the picture must be accepted, positions outside must not.
	# Blue marker is 0.15 x 0.13, yellow is 0.25 x 0.19 (half extents below).
	var cases := [
		["blue centre", 0, Vector3(0.000, 0, 0.000), true],
		["blue x edge", 0, Vector3(0.074, 0, 0.000), true],
		["blue corner", 0, Vector3(0.070, 0, 0.060), true],
		["blue past x edge", 0, Vector3(0.080, 0, 0.000), false],
		["blue past z edge", 0, Vector3(0.000, 0, 0.070), false],
		["yellow centre", 1, Vector3(0.000, 0, 0.000), true],
		["yellow long end", 1, Vector3(0.115, 0, 0.000), true],
		["yellow near edge", 1, Vector3(0.000, 0, 0.090), true],
		["yellow edge and end", 1, Vector3(0.100, 0, 0.080), true],
		["yellow past x edge", 1, Vector3(0.130, 0, 0.000), false],
	]
	for entry in cases:
		run.reset(1)
		var i: int = entry[1]
		var offset: Vector3 = entry[2]
		var target: Vector3 = Office.DESTINATIONS[i]
		var rest_y: float = 0.809 if i == 0 else 0.811
		var prop: RigidBody3D = office.props[i]
		prop.freeze = true
		prop.position = Vector3(target.x + offset.x, rest_y + offset.y, target.z + offset.z)
		prop.linear_velocity = Vector3.ZERO
		for tick in 30:
			run.tick(1.0 / 60.0)
		_check(run.complete[i] == entry[3], "goal " + entry[0],
			"accepted=%s expected=%s" % [run.complete[i], entry[3]])
	# The picture has to be drawn from the same rectangle the check uses.
	var visual = Office.new()
	root.add_child(visual)
	visual.build(true)
	var drawn := [false, false]
	for child in visual.get_children():
		if child is MeshInstance3D and child.mesh is BoxMesh:
			for i in 2:
				var marker: Vector3 = Office.GOAL_MARKERS[i]
				if (child.mesh as BoxMesh).size.is_equal_approx(marker) \
						and child.position.is_equal_approx(Office.DESTINATIONS[i] - Vector3.UP * 0.014):
					drawn[i] = true
	_check(drawn[0] and drawn[1], "marker meshes are drawn from GOAL_MARKERS", str(drawn))
	office.queue_free()
	visual.queue_free()
	await process_frame

func _platform(world: Node3D) -> void:
	var body = StaticBody3D.new()
	var collider = CollisionShape3D.new()
	var box = BoxShape3D.new()
	box.size = Vector3(0.6, 0.06, 0.4)
	collider.shape = box
	body.add_child(collider)
	body.position = Vector3(0, -0.03, 0)
	world.add_child(body)

func _settled_runner(world: Node3D) -> Object:
	var runner = Runner.new()
	world.add_child(runner)
	runner.configure(0, false)
	runner.position = Vector3(0, 0.02, 0)
	for tick in 60:
		await _tick(runner, Vector2.ZERO, false)
		if runner.grounded:
			break
	return runner

func _coyote_and_buffer() -> void:
	var world = Node3D.new()
	root.add_child(world)
	_platform(world)
	var runner = await _settled_runner(world)
	_check(runner.grounded, "runner settles on the platform")

	# Walk off the edge (platform half width 0.30) and jump two ticks later.
	var left_floor := false
	for tick in 60:
		await _tick(runner, Vector2(1, 0), false)
		if not runner.grounded:
			left_floor = true
			break
	_check(left_floor, "runner walks off the platform edge")
	_check(runner.position.x > 0.25, "runner is past the edge when airborne", "x=%.3f" % runner.position.x)
	await _tick(runner, Vector2(1, 0), false)
	await _tick(runner, Vector2(1, 0), true)
	_check(runner.velocity.y > 1.0, "coyote jump fires two ticks after leaving the edge",
		"velocity.y=%.2f" % runner.velocity.y)

	# The same late press must be refused well after the edge (no free air jump).
	var late = await _settled_runner(world)
	var off := false
	for tick in 60:
		await _tick(late, Vector2(1, 0), false)
		if not late.grounded:
			off = true
			break
	_check(off, "second runner walks off the platform edge")
	for tick in 10:
		await _tick(late, Vector2(1, 0), false)
	await _tick(late, Vector2(1, 0), true)
	_check(late.velocity.y < 0.0, "a press well after the edge is not a coyote jump",
		"velocity.y=%.2f" % late.velocity.y)

	# Jump buffer: press while still falling, several ticks before touchdown.
	var falling = Runner.new()
	world.add_child(falling)
	falling.configure(0, false)
	falling.position = Vector3(0, 0.16, 0)
	var pressed := false
	var landed := false
	var peak := 0.0
	var fired := false
	for tick in 60:
		var early: bool = falling.position.y < 0.05 and not falling.grounded and not pressed
		await _tick(falling, Vector2.ZERO, early)
		pressed = pressed or early
		landed = landed or falling.grounded
		if landed:
			peak = maxf(peak, falling.position.y)
		if falling.velocity.y > 0.5:
			fired = true
	_check(pressed, "jump pressed while the runner was still falling")
	_check(fired, "buffered jump fires after landing")
	_check(peak > 0.12, "buffered jump reaches a full height", "peak=%.3f" % peak)

	# A press on the ground still jumps on the same tick.
	var standing = await _settled_runner(world)
	await _tick(standing, Vector2.ZERO, true)
	_check(standing.velocity.y > 1.0, "grounded jump fires immediately", "velocity.y=%.2f" % standing.velocity.y)
	world.queue_free()
	await process_frame

func _seats() -> void:
	var session = Session.new()
	var cases := [
		[[0, 0], [11], [11, 0], "a lone player takes seat zero"],
		[[11, 0], [11, 22], [11, 22], "a newcomer takes the free seat"],
		[[0, 22], [22], [0, 22], "seat one keeps its seat after seat zero left"],
		[[11, 0], [11], [11, 0], "seat zero keeps its seat after seat one left"],
		[[11, 22], [11], [11, 0], "a stale seat entry for a left player is ignored"],
		[[11, 22], [11, 22], [11, 22], "both players keep their seats"],
	]
	for entry in cases:
		session.seats = entry[0]
		session.peer_ids.assign(entry[1])
		var got: Array = session._assign_seats()
		_check(got == entry[2], "seats: " + entry[3], "got=%s expected=%s" % [got, entry[2]])
	session.free()
