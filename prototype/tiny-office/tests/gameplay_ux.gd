extends SceneTree

const Session = preload("res://main.tscn")
const Office = preload("res://office.gd")
const Run = preload("res://run.gd")

var errors := 0

func _initialize() -> void:
	_test.call_deferred()

func _test() -> void:
	var game := Session.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	var run := Run.new()
	game.begin_expedition(1, 0, Office.START, run.progress)
	var view = game.view
	_check(view.screen == "play" and view.hud.visible, "game HUD appears on start")
	_check(view.objective.text.contains("비상 정지 버튼"), "HUD names the visible goal")
	_check(view.current_help.text.contains("서랍"), "initial help points to the drawer")
	_check(view.audio.counts.get("start") == 1, "expedition has a start cue")

	var frame := [run.progress.duplicate(), [true, true], 4, false]
	game.received = [
		[[Office.CHECKPOINT, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0],
		[Office.START, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0]],
		frame,
	]
	game._apply_state(1.0 / 60.0)
	run.progress.checkpoint = true
	run.interact(0, Office.TRAY_HANDLE, false)
	frame = [run.progress.duplicate(), [true, true], 5, false]
	game.received = [
		[[Office.TRAY_HANDLE, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0],
		[Office.START, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0]],
		frame,
	]
	# The arrival and tray deployment are normally separate snapshots.
	game.latest_state[0].checkpoint = true
	game._apply_state(1.0 / 60.0)
	game._process(0.016)
	_check(view.stage_label.text.contains("청소기가 켜집니다"), "warning tells players why the cleaner starts")
	_check(view.audio.counts.get("warning") == 1, "warning plays a cue")
	_check(view.coworker_label.visible, "co-op HUD shows the teammate")
	view.show_pause(true)
	_check(view.overlay.visible and not view.hud.visible, "pause hides the HUD")
	view.show_pause(false)
	_check(not view.overlay.visible and view.hud.visible, "closing pause restores gameplay")

	game.show_result(1, 12, 1)
	_check(view.screen == "result" and not view.hud.visible, "completion opens the result screen")
	_check(view.audio.counts.get("finish") == 1, "result plays a cue")
	_check(view.form.get_children().any(func(child): return child is Label and child.text.contains("00:12")), "result shows elapsed time")
	game.queue_free()
	await process_frame
	if errors == 0:
		print("GAMEPLAY_UX_TEST passed")
	quit(1 if errors > 0 else 0)

func _check(ok: bool, label: String) -> void:
	if not ok:
		errors += 1
		printerr("GAMEPLAY_UX_TEST failed: " + label)
