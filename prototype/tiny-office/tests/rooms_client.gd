extends SceneTree

## One player in the multi-room check. Two rooms run side by side on one open server: the host's
## room, which a guest joins by code, and a solo room. A stranger tries a code that does not
## exist. Nothing from one room may reach the other.

const Session = preload("res://main.tscn")
const Office = preload("res://office.gd")
const Voice = preload("res://voice.gd")

var game: Node
var role: String

func _initialize() -> void:
	_test.call_deferred()

func _test() -> void:
	var arguments := OS.get_cmdline_user_args()
	role = arguments[1]
	game = Session.instantiate()
	root.add_child(game)
	game.view.settings.voice_mode = Voice.Mode.OFF
	# An open server: no key at all.
	game.connect_room("127.0.0.1", int(arguments[0]), "", false, arguments[2] if arguments.size() > 2 else "")
	match role:
		"host":
			await _host()
		"solo":
			await _solo()
		"guest":
			await _guest()
		"stranger":
			await _stranger()

func _host() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and not game.room_code.is_empty(), "the host's room"):
		return
	print("ROOMS_TEST host ready ROOM_CODE=%s" % game.room_code)
	var counts: Dictionary = game.view.audio.counts
	if not await _until(func(): return int(counts.get("join", 0)) > 0, "the guest", 20000):
		return
	# Ready on its own does not start a run for two.
	if not await _until(func(): return game.view._lobby_state[0] == 2, "two in the lobby"):
		return
	game.request_expedition.rpc_id(1, game.expedition_id)
	# One of two ready: the lobby shows it and waits for the guest.
	var own_ready := func() -> bool:
		var state: Array = game.view._lobby_state
		return state[2] >= 0 and state[2] < state[1].size() and state[1][state[2]]
	if not await _until(own_ready, "the host's ready stamp"):
		return
	if game.playing:
		_fail("The run started with only one of two ready")
		return
	if game.view._lobby_button.text != "준비 취소":
		_fail("The ready stamp did not turn into a cancel: %s" % game.view._lobby_button.text)
		return
	if not await _until(func(): return game.playing and not game.latest_state.is_empty() and game.latest_state[1] == [true, true], "both seats filled"):
		return
	if not await _until(func(): return int(counts.get("ping", 0)) > 0, "the guest's ping"):
		return
	_pass("host shares a run with the guest and hears its ping")

func _solo() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and not game.room_code.is_empty(), "the solo room"):
		return
	game.request_expedition.rpc_id(1, game.expedition_id)
	if not await _until(func(): return game.playing and not game.latest_state.is_empty(), "the solo run"):
		return
	print("ROOMS_TEST solo ready ROOM_CODE=%s" % game.room_code)
	# The other room's workers stand on the same spot in their own world; this one is never pushed.
	await create_timer(8.0).timeout
	var counts: Dictionary = game.view.audio.counts
	if game.latest_state[1] != [true, false]:
		_fail("The solo room shows other seats: %s" % str(game.latest_state[1]))
		return
	if int(counts.get("ping", 0)) != 0 or int(counts.get("join", 0)) != 0:
		_fail("Another room's ping or join reached the solo room: %s" % str(counts))
		return
	var start: Vector3 = Office.START + Vector3(0, 0, -0.08)
	var own: Vector3 = game.runners[game.slot].position
	if Vector2(own.x - start.x, own.z - start.z).length() > 0.02:
		_fail("The solo worker was pushed from %s to %s" % [start, own])
		return
	var generation: int = game.expedition_id
	game._close_connection()
	game._server_dropped()
	if not await _until(func(): return game.playing and game.expedition_id == generation and game.slot == 0, "the solo run resumes"):
		return
	_pass("solo room stays apart and the same run resumes")

func _guest() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and game.view._lobby_state[0] == 2 and true in game.view._lobby_state[1], "the host's ready", 20000):
		return
	# The host is ready; the guest's press starts the run.
	game.request_expedition.rpc_id(1, game.expedition_id)
	if not await _until(func(): return game.playing and game.slot == 1, "the host's run", 20000):
		return
	for i in 3:
		await create_timer(0.5).timeout
		game.ping_up.rpc_id(1, game.expedition_id, Office.START + Vector3(0.1 * i, 0, 0), Vector3.UP)
	await create_timer(1.0).timeout
	_pass("guest joined by code as seat 1")

func _stranger() -> void:
	if not await _until(func(): return game.view.screen == "connect" and game.multiplayer.multiplayer_peer == null, "the refusal"):
		return
	if game.playing or not game.room_code.is_empty():
		_fail("A wrong code got into a room")
		return
	_pass("a wrong code is refused")

func _pass(text: String) -> void:
	print("ROOMS_TEST passed %s: %s" % [role, text])
	game.leave_room()
	game.queue_free()
	await process_frame
	quit()

func _until(predicate: Callable, label: String, limit := 12000) -> bool:
	var deadline := Time.get_ticks_msec() + limit
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
	if predicate.call():
		return true
	_fail("Timed out waiting for " + label)
	return false

func _fail(message: String) -> void:
	print("ROOMS_TEST failed %s: %s" % [role, message])
	quit(1)
