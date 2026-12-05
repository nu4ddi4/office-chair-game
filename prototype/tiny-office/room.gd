extends SubViewport

## One game on the server: its own office in its own physics world, up to two players, and the
## run they share. The server holds any number of these side by side; players never see another
## room's workers, pings or voice. Rooms are only built on the server and draw nothing.

const Office = preload("res://office.gd")
const Runner = preload("res://runner.gd")
const Run = preload("res://run.gd")

enum Phase { LOBBY, PLAYING, RESULT }

## The code players type to join, without the display hyphen.
var code := ""
## The session node: every RPC still goes through it, addressed to this room's peers.
var session: Node
var office: Node3D
var run
var runners: Array = []
var peer_ids: Array[int] = []
## Who pressed ready: in the lobby before the first run, and on the result sheet for the next.
var replay_ready: Array[int] = []
var seats := [0, 0]
var phase := Phase.LOBBY
var elapsed := 0.0
var expedition_id := 0
var server_frame := 0
var incoming: Array = [{}, {}]
var input_age := [0.0, 0.0]
var longest_step_usec := 0
## Seconds since the last player left; an empty room is kept a while for a player rejoining.
var empty_for := 0.0

func _init() -> void:
	# A world of its own keeps this room's bodies, rays and floors apart from every other room.
	own_world_3d = true
	world_3d = World3D.new()
	disable_3d = false
	size = Vector2i(2, 2)
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	audio_listener_enable_3d = false

func _ready() -> void:
	office = Office.new()
	add_child(office)
	office.build(false)

func full() -> bool:
	return peer_ids.size() >= 2

func add_peer(id: int) -> void:
	peer_ids.append(id)
	empty_for = 0.0
	if phase == Phase.PLAYING:
		# A player arriving mid-run takes the free seat at the last checkpoint.
		var seat := seats.find(0)
		seats[seat] = id
		runners[seat].step_id = 0
		runners[seat].jumps = 0
		runners[seat].respawns = 0
		_return_to_checkpoint(seat)
		send_status_to(id)
	else:
		for peer in peer_ids:
			send_status_to(peer)

func remove_peer(id: int) -> void:
	peer_ids.erase(id)
	replay_ready.erase(id)
	var seat := seats.find(id)
	if seat >= 0:
		seats[seat] = 0
		if run != null:
			run.release_clip(seat)
	if peer_ids.is_empty():
		phase = Phase.LOBBY
		_clear_runners()
		run = null
		seats = [0, 0]
	else:
		# Whoever is left may already be ready: then the run starts for them.
		_update_replay()

func send_status_to(id: int) -> void:
	match phase:
		Phase.LOBBY:
			var ready := peer_ids.map(func(peer): return peer in replay_ready)
			session.room_status.rpc_id(id, expedition_id, peer_ids.size(), ready, peer_ids.find(id))
		Phase.PLAYING:
			var seat := seats.find(id)
			session.begin_expedition.rpc_id(id, expedition_id, seat, runners[seat].position, run.progress)
		Phase.RESULT:
			session.show_result.rpc_id(id, expedition_id, int(elapsed), run.progress.retries,
				replay_ready.size(), peer_ids.size(), id in replay_ready)

func request_expedition(sender: int, generation: int) -> void:
	if generation != expedition_id or phase == Phase.PLAYING:
		return
	# In the lobby and on the result sheet alike, the run starts once everyone is ready.
	if sender not in replay_ready:
		replay_ready.append(sender)
		_update_replay()

func cancel_ready(sender: int, generation: int) -> void:
	if generation != expedition_id or phase == Phase.PLAYING or sender not in replay_ready:
		return
	replay_ready.erase(sender)
	for peer in peer_ids:
		send_status_to(peer)

func _update_replay() -> void:
	if replay_ready.size() == peer_ids.size():
		_start_expedition()
	else:
		for peer in peer_ids:
			send_status_to(peer)

func _start_expedition() -> void:
	expedition_id += 1
	replay_ready.clear()
	elapsed = 0.0
	server_frame = 0
	longest_step_usec = 0
	phase = Phase.PLAYING
	seats = assign_seats()
	incoming = [{}, {}]
	input_age = [0.0, 0.0]
	run = Run.new()
	_spawn_runners()
	Run.apply_layout(office, run.progress)
	for peer in peer_ids:
		send_status_to(peer)

## Players who already had a seat keep it; newcomers fill the free ones in order.
func assign_seats() -> Array:
	var assigned := [0, 0]
	for i in range(assigned.size()):
		if seats[i] != 0 and seats[i] in peer_ids:
			assigned[i] = seats[i]
	for peer in peer_ids:
		if peer in assigned:
			continue
		var free := assigned.find(0)
		if free < 0:
			break
		assigned[free] = peer
	return assigned

func _spawn_runners() -> void:
	_clear_runners()
	for i in range(2):
		var runner = Runner.new()
		add_child(runner)
		runner.configure(i, false)
		runner.position = spawn_point(i)
		runners.append(runner)

func spawn_point(seat: int) -> Vector3:
	var origin: Vector3 = Office.CHECKPOINT if run != null and run.progress.checkpoint else Office.START
	return origin + Vector3(0, 0, -0.08 + seat * 0.16)

func _clear_runners() -> void:
	for runner in runners:
		remove_child(runner)
		runner.queue_free()
	runners.clear()

## The seat a peer may act from during the current run, or -1.
func playing_seat(sender: int, generation: int) -> int:
	if phase != Phase.PLAYING or generation != expedition_id:
		return -1
	return seats.find(sender)

func interact(sender: int, generation: int) -> void:
	var seat := playing_seat(sender, generation)
	if seat < 0:
		return
	var positions := runner_positions()
	var action: int = run.interact(seat, positions[seat], team_on_shelf(positions, active_seats()))
	if action == Run.Action.STOP:
		_finish_expedition()
	elif action != Run.Action.NONE and action != Run.Action.WAIT_TEAM:
		Run.apply_layout(office, run.progress)

func inputs(sender: int, generation: int, commands: Array, max_buffer: int) -> void:
	var who := playing_seat(sender, generation)
	if who < 0 or commands.size() > 4:
		return
	var ack: int = runners[who].step_id
	for command in commands:
		if typeof(command) != TYPE_ARRAY or command.size() != 3:
			continue
		if typeof(command[0]) != TYPE_INT or typeof(command[1]) != TYPE_VECTOR2 or typeof(command[2]) != TYPE_INT:
			continue
		if command[0] <= ack or command[0] > ack + 180 or not command[1].is_finite():
			continue
		if command[2] < 0 or command[2] > command[0] or incoming[who].size() >= max_buffer:
			continue
		incoming[who][command[0]] = [command[0], command[1].limit_length(), command[2]]

func runner_positions() -> Array:
	return runners.map(func(actor): return actor.position)

func active_seats() -> Array:
	return seats.map(func(id): return id != 0)

func team_on_shelf(positions: Array, active: Array) -> bool:
	return Run.all_on_shelf(positions, active, grounded_seats())

func grounded_seats() -> Array:
	return runners.map(func(actor): return actor.grounded)

func _return_to_checkpoint(seat: int) -> void:
	var actor = runners[seat]
	actor.place_at(spawn_point(seat))
	incoming[seat].clear()
	input_age[seat] = 0.0

## One server tick of this room's run: inputs, movement, the run's rules, then state out.
func step(delta: float) -> void:
	if phase != Phase.PLAYING:
		return
	var started_usec = Time.get_ticks_usec()
	elapsed += delta
	for i in range(seats.size()):
		if seats[i] == 0:
			continue
		var actor = runners[i]
		var jump_now := false
		var queued: Dictionary = incoming[i]
		if not queued.is_empty():
			# Each packet repeats recent commands. Use the newest input for this tick;
			# cumulative jump counts still carry a press from a superseded command.
			var sequence: int = queued.keys().max()
			var command: Array = queued[sequence]
			queued.clear()
			actor.step_id = sequence
			actor.direction = command[1]
			jump_now = command[2] > actor.jumps
			actor.jumps = maxi(actor.jumps, command[2])
			input_age[i] = 0.0
		else:
			input_age[i] += delta
			if input_age[i] > 0.15:
				actor.direction = Vector2.ZERO
		actor.move_input(actor.direction, jump_now, delta)
		if actor.position.y < Run.DROP_HEIGHT:
			run.release_clip(i)
			_return_to_checkpoint(i)
			actor.respawns += 1
	var active := active_seats()
	var previous_chase: int = run.progress.chase
	if run.tick(delta, runner_positions(), active, grounded_seats()):
		for i in range(seats.size()):
			if active[i]:
				_return_to_checkpoint(i)
				runners[i].respawns += 1
	if previous_chase != run.progress.chase:
		Run.apply_layout(office, run.progress)
	server_frame += 1
	if server_frame % 3 == 0:
		var bodies := []
		for actor in runners:
			bodies.append([actor.position, actor.velocity, actor.direction, actor.grounded, actor.step_id, actor.jumps, actor.respawns])
		var shared := [run.progress, active, int(elapsed), team_on_shelf(runner_positions(), active)]
		for id in seats:
			if id != 0:
				session.state.rpc_id(id, expedition_id, bodies, shared)
	longest_step_usec = maxi(longest_step_usec, Time.get_ticks_usec() - started_usec)

func _finish_expedition() -> void:
	phase = Phase.RESULT
	print("TINY_OFFICE_EXPEDITION room=%s seconds=%d retries=%d" % [code, int(elapsed), run.progress.retries])
	for peer in peer_ids:
		send_status_to(peer)
