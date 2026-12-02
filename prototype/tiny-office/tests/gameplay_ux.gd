"""Headless checks for the play feedback, the round countdown and the aiming/stuck fixes."""

extends SceneTree

const SESSION = preload("res://main.tscn")
const Desk = preload("res://office.gd")
const Run = preload("res://run.gd")

class Actor extends Node3D:
	var direction := Vector2.ZERO

var game: Node
var failures := 0

func _initialize() -> void:
	_check.call_deferred()

func _check() -> void:
	game = SESSION.instantiate()
	root.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	await process_frame
	game.begin_round(1, 1, 0, 2)
	await process_frame

	# --- hud and objectives -------------------------------------------------------------
	_expect(game.view.screen == "play" and game.view.hud.visible, "round opens the play hud")
	_expect("파란 표식" in game.view.objective.text and "노란 트레이" in game.view.objective.text, "objective names both destinations")
	_expect(game.view.objective.text.count("□") == 2, "both tasks start unchecked")
	_expect("남은 업무 2" in game.view.stage_label.text, "hud counts the remaining tasks")
	game._process(0.016)
	_expect("클릭" in game.view.current_help.text, "lost mouse capture is explained in the hint")

	# --- task, carrying, coworker and recovery events ------------------------------------
	game.latest_state = _state([false, false], [-1, -1], [true, true])
	game._process(0.016)
	_expect("동료" in game.view.coworker_label.text, "hud names the coworker while two are connected")
	_expect(game.view.toast_left == 0.0, "nothing is announced before the first change")

	game.latest_state = _state([true, false], [-1, -1], [true, true])
	game._process(0.016)
	_expect("USB 완료" in game.view.toast.text and game.view.toast.visible, "finishing a task is announced")
	_expect("남은 업무 1" in game.view.stage_label.text and "✔" in game.view.objective.text, "hud marks the finished task")
	_expect(_cues("deliver") == 1, "finishing a task plays its cue")

	game.latest_state = _state([true, false], [0, 1], [true, true])
	game._process(0.016)
	_expect("USB를 들었습니다" in game.view.toast.text, "picking up is announced")
	_expect(_cues("pickup") == 1, "picking up plays its cue")
	_expect("서류" in game.view.coworker_label.text, "hud shows what the coworker carries")

	game.latest_state = _state([true, false], [-1, -1], [true, true])
	game._process(0.016)
	_expect(_cues("drop") == 1, "putting an object down plays its cue")

	game.latest_state = _state([true, false], [-1, -1], [true, false])
	game._process(0.016)
	_expect("동료 연결이 끊겼습니다" in game.view.toast.text, "a leaving coworker is announced")
	_expect("혼자" in game.view.coworker_label.text, "hud explains the solo finish")
	_expect(_cues("leave") == 1, "leaving plays its cue")
	game.had_coworker = false
	game.view.update_round(1, [true, false], -1, 12, false, game._coworker_state())
	_expect("혼자 근무 중" in game.view.coworker_label.text, "a worker who started alone is not said to have lost anyone")
	game.had_coworker = true

	game.latest_state = _state([true, false], [-1, -1], [true, false], 12, 1)
	game._process(0.016)
	_expect("시작 위치로 돌려놓았습니다" in game.view.toast.text, "a rescued object is announced")

	game.view.notify("잠깐")
	_expect(game.view.toast.visible, "a new message shows the toast")
	game.view.tick(3.0)
	_expect(not game.view.toast.visible, "the toast fades on its own")

	# --- round countdown and results -------------------------------------------------------
	game.current_round = false
	game.view.show_result(1, false, 42, 2)
	_expect(game.view.screen == "round_result", "a round result opens its screen")
	_expect("다음 판까지 5초" in _countdown(), "the wait before the next round is counted")
	game.view.tick(1.5)
	_expect("다음 판까지 4초" in _countdown(), "the countdown moves with time")
	game.view.tick(3.6)
	_expect("곧장" in _countdown(), "the countdown ends on its own")
	_expect(_cues("round") == 1, "a finished round plays its cue")
	# A worker who joins while the result is showing is told the time that is actually left.
	game.show_result(1, 1, false, 10, 2, 3)
	_expect("다음 판까지 3초" in _countdown(), "a result carries the time the server has left (%s)" % _countdown())
	_expect(game._intermission_left(5.0) == 5 and game._intermission_left(1.2) == 2 and game._intermission_left(-0.5) == 0, "the server rounds the remaining intermission up")
	game.view.show_result(3, true, 120, 6)
	_expect(game.view.countdown_label == null and game.view.screen == "shift_result", "the shift result has no countdown")
	_expect(_cues("shift") == 1, "the shift result plays its own cue")

	# --- pause menu does not sit on top of the hud ----------------------------------------
	game.view.show_play()
	await process_frame
	var card: Rect2 = game.view.hud_card.get_global_rect()
	var sheet: Rect2 = game.view.sheet.get_global_rect()
	_expect(card.size.x > 0.0 and sheet.size.x > 0.0 and card.intersects(sheet), "the pause sheet would overlap the hud card")
	game.view.show_pause(true)
	_expect(not game.view.hud.visible, "the pause menu hides the hud card")
	game.view.show_pause(false)
	_expect(game.view.hud.visible and game.view.screen == "play", "leaving the pause menu brings the hud back")

	_check_run()
	_check_fall()
	_check_state_shape()
	await process_frame
	if failures == 0:
		print("GAMEPLAY_UX_TEST passed")
		quit()
	else:
		printerr("GAMEPLAY_UX_TEST failed: %d check(s)" % failures)
		quit(1)

## Dropping follows the aim, not the direction last walked, and an unreachable object comes back.
func _check_run() -> void:
	var office = Desk.new()
	root.add_child(office)
	office.build(false)
	var run = Run.new()
	run.office = office
	var near := Actor.new()
	var other := Actor.new()
	run.players = [near, other]
	run.reset(1)
	near.position = Vector3(-0.70, Desk.DESK_TOP + 0.005, 0.26)
	run.interact(0, false, Vector3.ZERO)
	_expect(run.holders[0] == 0, "the nearby object can be grabbed")
	near.position = Vector3(0, Desk.DESK_TOP + 0.005, 0.30)
	near.direction = Vector2(-1, 0)
	run.tick(0.05)
	_expect(run.facing[0].is_equal_approx(Vector3(-1, 0, 0)), "walking sets the carrying side")
	run.interact(0, false, Vector3(0, 0, 1))
	var dropped: Vector3 = office.props[0].position
	_expect(run.holders[0] == -1, "a second press puts the object down")
	_expect(absf(dropped.x) < 0.02 and absf(dropped.z - 0.405) < 0.02, "the object lands where the player looks (%s)" % dropped)

	run.reset(1)
	office.props[0].position = Vector3(0.61, 1.049, -0.48)
	for i in range(10):
		run.tick(0.1)
	_expect(run.rescued == 0 and office.props[0].position.y > 1.0, "an object resting on the monitor is left alone at first")
	for i in range(20):
		run.tick(0.1)
	_expect(run.rescued == 1, "an unreachable object is counted for the rescue notice")
	_expect(office.props[0].position.distance_to(Desk.SPAWNS[0][0]) < 0.01, "an unreachable object returns to its start")

## A fall is announced as soon as the worker is back on the desk surface, with a margin that does
## not depend on the millimetre the physics left the runner standing at.
func _check_fall() -> void:
	var faller = Actor.new()
	root.add_child(faller)
	var before := _cues("fall")
	game.view.toast.text = ""
	game.seen_fall = false
	faller.position.y = Desk.DESK_TOP + 0.00005
	game._check_fall(faller)
	_expect(not game.seen_fall and game.view.toast.text.is_empty(), "standing on the desk is not a fall")
	faller.position.y = 0.70
	game._check_fall(faller)
	_expect(game.seen_fall, "dropping below the line starts a fall")
	faller.position.y = Desk.DESK_TOP + 0.00005
	game._check_fall(faller)
	_expect(_cues("fall") == before + 1, "coming back to the desk announces the fall")
	_expect("책상 아래로 떨어졌습니다" in game.view.toast.text, "the fall message is shown")
	faller.position.y = 0.70
	game._check_fall(faller)
	faller.position.y = Desk.DESK_TOP
	game._check_fall(faller)
	_expect(_cues("fall") == before + 2, "returning to exactly the desk height still announces the fall (%s)" % faller.position.y)

## A state packet from a build with another layout is dropped instead of stopping the frame.
func _check_state_shape() -> void:
	game.current_round = true
	game.round_id = 3
	game.state(3, [], [])
	_expect(game.received.is_empty(), "an empty state packet is dropped")
	game.state(3, [[0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0]], [])
	_expect(game.received.is_empty(), "a state packet without the shared fields is dropped")
	game.state(3, [[0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0]], [[false, false], [], [-1, -1], [true, true], 0])
	_expect(game.received.is_empty(), "a state packet without the objects is dropped")
	game.received = [[], []]
	game._apply_state(0.016)
	_expect(game.received.is_empty(), "a malformed packet is cleared instead of used")
	game.current_round = false

func _state(complete: Array, holders: Array, present: Array, seconds := 0, rescued := 0) -> Array:
	var props := []
	for prop in game.office.props:
		props.append(prop.transform)
	return [complete, props, holders, present, seconds, rescued]

func _countdown() -> String:
	return game.view.countdown_label.text if game.view.countdown_label != null else ""

func _cues(cue: String) -> int:
	return int(game.view.audio.counts.get(cue, 0))

func _expect(condition: bool, label: String) -> void:
	if condition:
		print("GAMEPLAY_UX ok: " + label)
	else:
		failures += 1
		printerr("GAMEPLAY_UX fail: " + label)
