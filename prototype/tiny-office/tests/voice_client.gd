extends SceneTree

## One side of the voice relay check. The talker encodes a tone into real Opus packets and sends
## them through the server like a microphone would, plus packets the server must refuse; the
## listener checks what arrives. No microphone or speaker is used.

const Session = preload("res://main.tscn")
const Voice = preload("res://voice.gd")

var game: Node
var role: String

func _initialize() -> void:
	_test.call_deferred()

func _test() -> void:
	var arguments := OS.get_cmdline_user_args()
	role = arguments[2]
	game = Session.instantiate()
	root.add_child(game)
	if not game.voice.available:
		_fail("The voice library did not load")
		return
	# Never open a microphone in a test.
	game.view.settings.voice_mode = Voice.Mode.OFF
	game.connect_room(arguments[3], int(arguments[0]), arguments[1])
	if not await _until(func(): return game.view.screen == "lobby" and game.voice.joined, "lobby"):
		return
	if role == "talker":
		await _talk()
	else:
		await _listen()

func _talk() -> void:
	print("VOICE_TEST talker ready")
	# Give the listener time to join before speaking.
	await create_timer(1.5).timeout
	var encoder = ClassDB.instantiate("TwoVoipOpusEncoder")
	encoder.initialize(Voice.RATE, 1, Voice.CHUNK)
	encoder.set_bitrate(Voice.BITRATE)
	var tone := PackedVector2Array()
	tone.resize(Voice.CHUNK)
	for i in Voice.CHUNK:
		var v := sin(TAU * 440.0 * i / Voice.RATE) * 0.3
		tone[i] = Vector2(v, v)
	# A second of speech at the real pace.
	for sequence in 100:
		game.voice.send.call(_packet(encoder, tone, sequence))
		await create_timer(Voice.CHUNK_MS / 1000.0).timeout
	# Packets the relay must drop: too large, not bytes at all, too short.
	var oversized := PackedByteArray()
	oversized.resize(Voice.MAX_PACKET + 100)
	game.voice_up.rpc_id(1, oversized)
	game.voice_up.rpc_id(1, 42)
	game.voice_up.rpc_id(1, PackedByteArray([1]))
	await create_timer(0.6).timeout
	# Four times faster than any real talker for a second: the relay holds it to its rate.
	var sequence := 1000
	var flood_started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - flood_started < 1000:
		for i in 10:
			game.voice.send.call(_packet(encoder, tone, sequence))
			sequence += 1
		await process_frame
	print("VOICE_TEST flood sent %d" % (sequence - 1000))
	await create_timer(1.0).timeout
	print("VOICE_TEST passed talker")
	_finish()

func _packet(encoder, tone: PackedVector2Array, sequence: int) -> PackedByteArray:
	var prefix := PackedByteArray([0, 0])
	prefix.encode_u16(0, sequence)
	return encoder.encode_chunk(tone, prefix)

func _listen() -> void:
	var speech := {}
	var flood := [0]
	var last_heard := [0]
	game.voice.heard.connect(func(sequence: int) -> void:
		if sequence < 1000:
			speech[sequence] = true
		else:
			flood[0] += 1
		last_heard[0] = Time.get_ticks_msec()
	)
	print("VOICE_TEST listener ready")
	if not await _until(func(): return flood[0] > 0, "the talker's voice and flood"):
		return
	# The flood is over once nothing has arrived for a while.
	while Time.get_ticks_msec() - last_heard[0] < 1500:
		await process_frame
	if speech.size() < 95:
		var got := speech.keys()
		got.sort()
		_fail("Only %d of the 100 speech packets arrived: %s" % [speech.size(), str(got)])
		return
	var allowed := int(game.VOICE_BURST + game.VOICE_PACKETS_PER_SECOND * 1.3)
	if flood[0] > allowed or flood[0] < int(game.VOICE_BURST):
		_fail("The relay passed %d of the flood; it should pass at least %d and at most %d" % [flood[0], int(game.VOICE_BURST), allowed])
		return
	if game.voice.remote_talking:
		_fail("The coworker still shows as talking after the voice stopped")
		return
	print("VOICE_TEST passed listener speech=%d flood_passed=%d" % [speech.size(), flood[0]])
	_finish()

func _finish() -> void:
	game.leave_room()
	game.queue_free()
	await process_frame
	quit()

func _until(predicate: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
	if predicate.call():
		return true
	_fail("Timed out waiting for " + label)
	return false

func _fail(message: String) -> void:
	printerr("VOICE_TEST " + role + " failed: " + message)
	quit(1)
