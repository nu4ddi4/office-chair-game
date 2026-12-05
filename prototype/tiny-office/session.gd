extends Node3D

const Office = preload("res://office.gd")
const Runner = preload("res://runner.gd")
const Run = preload("res://run.gd")
const View = preload("res://view.gd")
const ConnectHistory = preload("res://connect_history.gd")
const Voice = preload("res://voice.gd")
const PUBLIC_SERVER := "wss://tinyoffice.feentn.com/play"
const PROTOCOL = "tiny-office-6"
const Updates = preload("res://updates.gd")
const LEGACY_PROTOCOLS := ["tiny-office-5", "tiny-office-4", "tiny-office-3", "tiny-office-2", "tiny-office-1"]
const CLIENT_AUTH := "tiny-office-update-client-1"
const SERVER_AUTH := "tiny-office-update-server-1"
const DEFAULT_PORT = 30820
const INPUT_CHANNEL = 1
const STATE_CHANNEL = 2
## Voice has its own channel so a burst of speech never delays inputs or state.
const VOICE_CHANNEL = 3
const CHANNELS = 4
## Relay limits per talker: one 10 ms packet is about 30 bytes, the burst covers the lead-in.
const VOICE_MAX_BYTES = 200
const VOICE_PACKETS_PER_SECOND = 150.0
const VOICE_BURST = 30.0
const MAX_BUFFER = 48
enum Phase { LOBBY, PLAYING, RESULT }

signal expedition_finished(seconds: int, retries: int)

var server_mode = false
var office: Node3D
var view: CanvasLayer
var run
var runners: Array = []
var peer_ids: Array[int] = []
var replay_ready: Array[int] = []
var seats := [0, 0]
var phase := Phase.LOBBY
var elapsed := 0.0
var room_key = ""
var auth_nonces: Dictionary = {}
var update_base := ""
var update_assets: Dictionary = {}
var update_offer: Dictionary = {}
var release_offer: Dictionary = {}
var from_release := false
var release_redirected := false
var update_required := false
var skip_update_once := false
var auth_binding := PackedByteArray()
var update_request: HTTPRequest
var partial_path := ""
var crypto = Crypto.new()
var longest_step_usec = 0
var slot = -1
var expedition_id = 0
var playing = false
var server_frame = 0
var incoming: Array = [{}, {}]
var input_age = [0.0, 0.0]
var received: Array = []
var latest_state: Array = []
var seen_respawns := 0
var history: Array = []
var seq = 0
var jump_count = 0
var camera_yaw = -PI / 2.0
var camera_pitch = -0.12
var first_person = false
var remote_position = Vector3.ZERO
var remote_direction = Vector2.ZERO
var remote_visible := false
var remote_grounded := false
var suppress_input = false
var client_history
var pending_connect: Dictionary = {}
var voice
var voice_allowance: Dictionary = {}  # peer -> [packets left, last refill usec]

func _ready() -> void:
	server_mode = OS.has_feature("dedicated_server") or "--server" in OS.get_cmdline_user_args()
	office = Office.new()
	add_child(office)
	office.build(not server_mode)
	multiplayer.peer_connected.connect(_peer_joined)
	multiplayer.peer_disconnected.connect(_peer_left)
	if server_mode:
		Engine.max_fps = 60
		_open_server()
		return
	_install_controls()
	client_history = ConnectHistory.new()
	view = View.new()
	add_child(view)
	view.configure(self)
	voice = Voice.new()
	voice.settings = view.settings
	voice.send = func(packet: PackedByteArray) -> void:
		if multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			voice_up.rpc_id(1, packet)
	add_child(voice)
	if uses_public_server():
		_check_release()
	multiplayer.connected_to_server.connect(func():
		_keep_unreliable(1)
		if not playing:
			view.show_wait("방 정보를 받는 중입니다.")
		request_room_status.rpc_id(1)
	)
	multiplayer.connection_failed.connect(_connection_lost.bind("서버에 접속하지 못했습니다. 주소와 방 키를 확인해 주세요."))
	multiplayer.server_disconnected.connect(_connection_lost.bind("서버 연결이 끝났습니다."))

func uses_public_server() -> bool:
	return not OS.has_feature("editor")

func _check_release() -> void:
	var target := Updates.platform()
	if target.is_empty():
		return
	var request := HTTPRequest.new()
	add_child(request)
	request.timeout = 8.0
	request.max_redirects = 0
	request.body_size_limit = 524288
	request.request_completed.connect(func(result, status, _headers, body):
		request.queue_free()
		if result == HTTPRequest.RESULT_SUCCESS and status == 200:
			release_offer = Updates.release_offer(JSON.parse_string(body.get_string_from_utf8()), target, _build_version())
			view.set_release_offer(str(release_offer.get("version", "")))
	, CONNECT_ONE_SHOT)
	if request.request(Updates.RELEASE_API, ["Accept: application/vnd.github+json"]) != OK:
		request.queue_free()

func show_release_update() -> void:
	if release_offer.is_empty() or view.screen != "connect":
		return
	update_offer = release_offer.duplicate(true)
	update_required = false
	from_release = true
	view.show_update(update_offer.version, update_offer.asset.file, false, false, "", "", true)

func _install_controls() -> void:
	var keys = {&"forward": KEY_W, &"back": KEY_S, &"left": KEY_A, &"right": KEY_D, &"jump": KEY_SPACE, &"interact": KEY_E, &"camera": KEY_V, &"talk": KEY_T, &"mute_mic": KEY_M}
	for key in keys:
		if InputMap.has_action(key):
			continue
		InputMap.add_action(key)
		var event = InputEventKey.new()
		event.physical_keycode = keys[key]
		InputMap.action_add_event(key, event)

func _open_server() -> void:
	var args = OS.get_cmdline_user_args()
	var path = "server.cfg"
	var flag = args.find("--config")
	if flag >= 0:
		if flag + 1 == args.size():
			_boot_error("--config needs a filesystem path")
			return
		path = args[flag + 1]
	var config = ConfigFile.new()
	if config.load(path) != OK:
		_boot_error("Cannot read " + path + ". Copy server.example.cfg and set a room key.")
		return
	room_key = str(config.get_value("server", "room_key", ""))
	var transport := str(config.get_value("server", "transport", "enet"))
	var port = int(config.get_value("server", "port", DEFAULT_PORT))
	var bind_address = str(config.get_value("server", "bind_address", "*"))
	if not valid_key(room_key) or port < 1 or port > 65535:
		_boot_error("Set a room key of 16–64 ASCII letters, digits, hyphens or underscores and a valid UDP port.")
		return
	update_base = str(config.get_value("updates", "base_url", "")).rstrip("/")
	var manifest := str(config.get_value("updates", "manifest", ""))
	if not update_base.is_empty() or not manifest.is_empty():
		update_assets = Updates.read_manifest(manifest, _build_version())
		if not Updates.valid_base_url(update_base) or update_assets.is_empty():
			_boot_error("Set updates.base_url to a versioned HTTPS directory and updates.manifest to the matching client-updates.json.")
			return
	multiplayer.auth_callback = _authorize_client
	multiplayer.auth_timeout = 5.0
	multiplayer.server_relay = false
	var endpoint: MultiplayerPeer
	var err: Error
	var port_name := "udp"
	match transport:
		"enet":
			var enet := ENetMultiplayerPeer.new()
			enet.set_bind_ip(bind_address)
			err = enet.create_server(port, 2, CHANNELS)
			endpoint = enet
		"websocket":
			if bind_address != "127.0.0.1" and bind_address != "::1":
				_boot_error("Bind the WebSocket origin to loopback and use a TLS reverse proxy.")
				return
			var websocket := WebSocketMultiplayerPeer.new()
			websocket.max_queued_packets = 128
			err = websocket.create_server(port, bind_address)
			endpoint = websocket
			port_name = "tcp"
		_:
			_boot_error("Unknown server transport.")
			return
	if err != OK:
		_boot_error("Could not open %s port %d: %s" % [port_name, port, error_string(err)])
		return
	multiplayer.multiplayer_peer = endpoint
	print("TINY_OFFICE_READY protocol=%s bind=%s %s=%d player_limit=2 physics_hz=%d" % [PROTOCOL, bind_address, port_name, port, Engine.physics_ticks_per_second])

## ENet's packet throttle drops a fixed share of unreliable packets once the round trip has
## wobbled, and the connection handshake alone is enough to trigger it: voice then lost three
## packets in four. Voice, inputs and state are all unreliable and already sized for the link, so
## from the first moment of a connection the throttle may only open, never tighten. If loading
## already tightened it, it reopens on the next acknowledged ping after a short measuring window.
func _keep_unreliable(id: int, enet: ENetMultiplayerPeer = null) -> void:
	if enet == null:
		enet = multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var link := enet.get_peer(id)
	if link != null:
		link.throttle_configure(250, 32, 0)
		link.ping_interval(100)

func _boot_error(message: String) -> void:
	printerr("TINY_OFFICE_SERVER: " + message)
	get_tree().quit(1)

func valid_key(value: String) -> bool:
	if value.length() < 16 or value.length() > 64:
		return false
	for character in value:
		if not character in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_":
			return false
	return true

func connect_room(address: String, port: int, key: String, skip_offer := false) -> void:
	if uses_public_server():
		address = PUBLIC_SERVER
		port = 443
	var websocket := ConnectHistory.is_websocket(address)
	if address.is_empty() or (not websocket and (port < 1 or port > 65535)) or not valid_key(key):
		view.show_connect("서버 주소와 16~64자 방 키를 확인해 주세요.")
		return
	if address.contains("://") and not websocket:
		view.show_connect("웹 연결에는 wss:// 주소를 사용해 주세요.")
		return
	_close_connection()
	update_offer.clear()
	from_release = false
	update_required = false
	skip_update_once = skip_offer
	room_key = key
	multiplayer.auth_callback = _authorize_server
	multiplayer.auth_timeout = 5.0
	var endpoint: MultiplayerPeer
	var err: Error
	if websocket:
		var ws := WebSocketMultiplayerPeer.new()
		ws.max_queued_packets = 128
		err = ws.create_client(address)
		endpoint = ws
		port = 443
	else:
		var enet := ENetMultiplayerPeer.new()
		err = enet.create_client(address, port, CHANNELS)
		endpoint = enet
	if err != OK:
		view.show_connect("연결을 시작할 수 없습니다. " + error_string(err))
		return
	pending_connect = {"address": address, "port": port, "key": key}
	multiplayer.multiplayer_peer = endpoint
	view.show_wait("서버에 연결하는 중입니다.")

func _authorize_client(id: int, data: PackedByteArray) -> void:
	var nonce: PackedByteArray = auth_nonces.get(id, PackedByteArray())
	auth_nonces.erase(id)
	if nonce.is_empty():
		multiplayer.disconnect_peer(id)
		return
	if data.size() == 32:
		for protocol in [PROTOCOL] + LEGACY_PROTOCOLS:
			if crypto.constant_time_compare(_room_proof(nonce, protocol), data):
				# The old clients display their existing mismatch message on another protocol.
				multiplayer.send_auth(id, PROTOCOL.to_ascii_buffer())
				if protocol == PROTOCOL:
					multiplayer.complete_auth(id)
				return
		multiplayer.disconnect_peer(id)
		return
	var request := Updates.unpack(crypto, room_key, CLIENT_AUTH, nonce, data, 4)
	if request.is_empty() or not request[0] is String or not request[1] is String or not request[2] is String:
		multiplayer.disconnect_peer(id)
		return
	var version := _build_version()
	var asset: Dictionary = {}
	if Updates.newer(version, request[1]) and update_assets.has(request[2]) and (request[0] != PROTOCOL or request[3] != true):
		asset = update_assets[request[2]].duplicate()
		asset["base_url"] = update_base
	multiplayer.send_auth(id, Updates.pack(crypto, room_key, SERVER_AUTH, nonce + data, [PROTOCOL, version, asset]))
	if request[0] == PROTOCOL and asset.is_empty():
		multiplayer.complete_auth(id)

func _authorize_server(id: int, data: PackedByteArray) -> void:
	if id != 1:
		return
	if data.size() == 32 and auth_binding.is_empty():
		if data.slice(0, Updates.CHALLENGE_PREFIX.length()) != Updates.CHALLENGE_PREFIX.to_ascii_buffer():
			multiplayer.send_auth(id, _room_proof(data, PROTOCOL))
			return
		var request := Updates.pack(crypto, room_key, CLIENT_AUTH, data, [PROTOCOL, _build_version(), Updates.platform(), skip_update_once])
		auth_binding = data + request
		multiplayer.send_auth(id, request)
		return
	if auth_binding.is_empty() and data == PROTOCOL.to_ascii_buffer():
		multiplayer.complete_auth(id)
		return
	var response := Updates.unpack(crypto, room_key, SERVER_AUTH, auth_binding, data, 3)
	if not auth_binding.is_empty() and not response.is_empty() and response[0] is String and response[1] is String and response[2] is Dictionary:
		var asset: Dictionary = response[2]
		if Updates.newer(response[1], _build_version()) and Updates.valid_asset(asset, Updates.platform(), response[1]) and Updates.valid_base_url(str(asset.get("base_url", ""))):
			update_required = response[0] != PROTOCOL
			_show_update.call_deferred(response[1], asset)
			return
		if asset.is_empty() and response[0] == PROTOCOL:
			auth_binding.clear()
			multiplayer.complete_auth(id)
			return
	_connection_lost.call_deferred("서버와 게임 빌드가 다르거나 업데이트 응답이 올바르지 않습니다.")

func _build_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version"))

func _room_proof(nonce: PackedByteArray, protocol: String) -> PackedByteArray:
	return crypto.hmac_digest(HashingContext.HASH_SHA256, room_key.to_ascii_buffer(), protocol.to_ascii_buffer() + nonce)

func _enter_tree() -> void:
	multiplayer.peer_authenticating.connect(_authenticating)
	multiplayer.peer_authentication_failed.connect(_auth_failed)

func _authenticating(id: int) -> void:
	var websocket := multiplayer.multiplayer_peer as WebSocketMultiplayerPeer
	if websocket != null:
		websocket.get_peer(id).heartbeat_interval = 20
	_keep_unreliable(id)
	if server_mode:
		if peer_ids.size() >= 2 or auth_nonces.size() >= 8:
			multiplayer.disconnect_peer.call_deferred(id)
			return
		var prefix := Updates.CHALLENGE_PREFIX.to_ascii_buffer()
		var nonce := prefix + crypto.generate_random_bytes(32 - prefix.size())
		auth_nonces[id] = nonce
		multiplayer.send_auth(id, nonce)

func _auth_failed(id: int) -> void:
	auth_nonces.erase(id)
	if not server_mode:
		_client_auth_failed.call_deferred()

func _client_auth_failed() -> void:
	if view.screen == "wait":
		_connection_lost("접속을 승인받지 못했습니다. 방 키와 게임 빌드를 확인해 주세요.")

func _peer_joined(id: int) -> void:
	if not server_mode:
		return
	if peer_ids.size() >= 2:
		multiplayer.disconnect_peer.call_deferred(id)
		return
	peer_ids.append(id)
	print("TINY_OFFICE_JOIN players=%d" % peer_ids.size())
	if phase == Phase.PLAYING:
		var seat := seats.find(0)
		seats[seat] = id
		runners[seat].step_id = 0
		runners[seat].jumps = 0
		runners[seat].respawns = 0
		_return_to_checkpoint(seat)
		_send_room_status_to(id)
	else:
		for peer in peer_ids:
			_send_room_status_to(peer)

func _peer_left(id: int) -> void:
	if not server_mode:
		return
	auth_nonces.erase(id)
	voice_allowance.erase(id)
	peer_ids.erase(id)
	replay_ready.erase(id)
	var seat := seats.find(id)
	if seat >= 0:
		seats[seat] = 0
		if run != null:
			run.release_clip(seat)
	print("TINY_OFFICE_LEAVE players=%d" % peer_ids.size())
	if peer_ids.is_empty():
		phase = Phase.LOBBY
		_clear_runners()
		run = null
		seats = [0, 0]
	elif phase == Phase.RESULT:
		_update_replay()
	elif phase == Phase.LOBBY:
		for peer in peer_ids:
			_send_room_status_to(peer)

func _send_room_status_to(id: int) -> void:
	match phase:
		Phase.LOBBY:
			room_status.rpc_id(id, expedition_id, peer_ids.size())
		Phase.PLAYING:
			var seat := seats.find(id)
			begin_expedition.rpc_id(id, expedition_id, seat, runners[seat].position, run.progress)
		Phase.RESULT:
			show_result.rpc_id(id, expedition_id, int(elapsed), run.progress.retries,
				replay_ready.size(), peer_ids.size(), id in replay_ready)

# A client can request status again after it finishes establishing its connection.
@rpc("any_peer", "call_remote", "reliable")
func request_room_status() -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender in peer_ids:
		_send_room_status_to(sender)

func leave_room() -> void:
	_connection_lost("연결을 종료했습니다.")

## A server only answers a connection it accepted, so that is when the room
## joins the recent list. Failed attempts are left out.
func _remember_connection() -> void:
	if voice != null:
		voice.join()
	if server_mode or client_history == null or pending_connect.is_empty():
		return
	client_history.remember(str(pending_connect["address"]), int(pending_connect["port"]), str(pending_connect["key"]))
	pending_connect.clear()

func _close_connection() -> void:
	auth_binding.clear()
	if voice != null:
		voice.leave()
	var connection = multiplayer.multiplayer_peer
	if connection != null:
		connection.close()
		multiplayer.multiplayer_peer = null

func _connection_lost(message: String) -> void:
	_close_connection()
	room_key = ""
	playing = false
	suppress_input = false
	pending_connect.clear()
	_clear_runners()
	view.show_connect(message)

func _show_update(version: String, asset: Dictionary) -> void:
	var reconnect := pending_connect.duplicate()
	_close_connection()
	pending_connect.clear()
	room_key = ""
	update_offer = {"version": version, "asset": asset}
	view.show_update(version, asset.file, update_required, false, "")
	# A same-protocol client can join with its installed build when it chooses to skip.
	if not update_required:
		pending_connect = reconnect

func skip_update() -> void:
	if pending_connect.is_empty() or update_required:
		return
	var room := pending_connect.duplicate()
	connect_room(room.address, room.port, room.key, true)

func download_update() -> void:
	if update_offer.is_empty() or update_request != null:
		return
	var asset: Dictionary = update_offer.asset
	var directory: String = "user://updates/" + update_offer.version
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		_update_download_failed("다운로드 폴더를 만들 수 없습니다.")
		return
	var destination: String = directory.path_join(asset.file)
	if _valid_download(destination, asset):
		view.show_update(update_offer.version, asset.file, update_required, false, directory, "", from_release)
		return
	release_redirected = false
	partial_path = destination + "." + crypto.generate_random_bytes(8).hex_encode() + ".part"
	update_request = HTTPRequest.new()
	add_child(update_request)
	update_request.timeout = 120.0
	update_request.max_redirects = 0
	update_request.body_size_limit = int(asset.size)
	update_request.download_file = partial_path
	update_request.request_completed.connect(_download_finished.bind(destination, directory))
	view.show_update(update_offer.version, asset.file, update_required, true, "", "", from_release)
	var url: String = asset.url if from_release else asset.base_url.path_join(asset.file)
	if update_request.request(url) != OK:
		_update_download_failed("업데이트 서버에 연결할 수 없습니다.")

func _valid_download(path: String, asset: Dictionary) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	return file != null and file.get_length() == int(asset.size) and FileAccess.get_sha256(path) == asset.sha256

func _download_finished(result: int, status: int, headers: PackedStringArray, _body: PackedByteArray, destination: String, directory: String) -> void:
	# Godot reports 301/302 as a redirect-limit result when redirects are disabled.
	var redirect_response := result in [HTTPRequest.RESULT_SUCCESS, HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED]
	if from_release and not release_redirected and redirect_response and status in [301, 302, 303, 307, 308]:
		var redirect := Updates.release_redirect(headers)
		if not redirect.is_empty():
			release_redirected = true
			if update_request.request(redirect) == OK:
				return
	var asset: Dictionary = update_offer.asset
	if result != HTTPRequest.RESULT_SUCCESS or status != 200 or not _valid_download(partial_path, asset):
		_update_download_failed("다운로드에 실패했거나 파일 검증을 통과하지 못했습니다.")
		return
	if DirAccess.rename_absolute(partial_path, destination) != OK:
		_update_download_failed("검증한 파일을 저장할 수 없습니다.")
		return
	_clear_download()
	view.show_update(update_offer.version, asset.file, update_required, false, directory, "", from_release)

func _update_download_failed(message: String) -> void:
	_clear_download()
	view.show_update(update_offer.version, update_offer.asset.file, update_required, false, "", message, from_release)

func _clear_download() -> void:
	if update_request != null:
		update_request.cancel_request()
		update_request.queue_free()
		update_request = null
	if not partial_path.is_empty():
		if FileAccess.file_exists(partial_path):
			DirAccess.remove_absolute(partial_path)
		partial_path = ""

func dismiss_update() -> void:
	_clear_download()
	update_offer.clear()
	pending_connect.clear()
	view.show_connect("")

func _exit_tree() -> void:
	_clear_download()

@rpc("any_peer", "call_remote", "reliable")
func request_expedition(generation: int) -> void:
	if not server_mode or generation != expedition_id or phase == Phase.PLAYING:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender not in peer_ids:
		return
	if phase == Phase.LOBBY:
		_start_expedition()
	elif sender not in replay_ready:
		replay_ready.append(sender)
		_update_replay()

func _update_replay() -> void:
	if replay_ready.size() == peer_ids.size():
		_start_expedition()
	else:
		for peer in peer_ids:
			_send_room_status_to(peer)

func _start_expedition() -> void:
	expedition_id += 1
	replay_ready.clear()
	elapsed = 0.0
	server_frame = 0
	longest_step_usec = 0
	phase = Phase.PLAYING
	seats = _assign_seats()
	incoming = [{}, {}]
	input_age = [0.0, 0.0]
	run = Run.new()
	_spawn_runners(false)
	Run.apply_layout(office, run.progress)
	for peer in peer_ids:
		_send_room_status_to(peer)

func _assign_seats() -> Array:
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

func _spawn_runners(graphics: bool) -> void:
	_clear_runners()
	for i in range(2):
		var runner = Runner.new()
		add_child(runner)
		runner.configure(i, graphics)
		runner.position = _spawn_point(i)
		runners.append(runner)

func _spawn_point(seat: int) -> Vector3:
	var origin: Vector3 = Office.CHECKPOINT if server_mode and run != null and run.progress.checkpoint else Office.START
	return origin + Vector3(0, 0, -0.08 + seat * 0.16)

func _clear_runners() -> void:
	for runner in runners:
		remove_child(runner)
		runner.queue_free()
	runners.clear()
	received.clear()
	latest_state.clear()
	history.clear()

@rpc("authority", "call_remote", "reliable")
func room_status(generation: int, participants: int) -> void:
	_remember_connection()
	expedition_id = generation
	playing = false
	_clear_runners()
	view.show_lobby(participants)

@rpc("authority", "call_remote", "reliable")
func begin_expedition(id: int, assignment: int, at: Vector3, progress: Dictionary) -> void:
	_remember_connection()
	if playing and id == expedition_id:
		return
	expedition_id = id
	slot = assignment
	seq = 0
	jump_count = 0
	seen_respawns = 0
	suppress_input = false
	camera_yaw = -PI / 2.0
	camera_pitch = 0.08
	_spawn_runners(true)
	runners[slot].position = at
	remote_position = at
	remote_direction = Vector2.ZERO
	remote_visible = false
	Run.apply_layout(office, progress)
	playing = true
	view.show_play()
	view.update_expedition(progress, at, 0, "", "", first_person)
	view.reset_camera(at)
	view.play_sound("start")

@rpc("authority", "call_remote", "reliable")
func show_result(id: int, seconds: int, retries: int, ready: int, participants: int, own_ready: bool) -> void:
	_remember_connection()
	if not playing and id == expedition_id and view.screen == "result":
		view.update_replay(ready, participants, own_ready)
		return
	expedition_id = id
	playing = false
	_clear_runners()
	view.show_result(seconds, retries)
	view.update_replay(ready, participants, own_ready)
	expedition_finished.emit(seconds, retries)

@rpc("any_peer", "call_remote", "reliable")
func interact(id: int) -> void:
	if not server_mode or phase != Phase.PLAYING or id != expedition_id:
		return
	var seat := seats.find(multiplayer.get_remote_sender_id())
	if seat < 0:
		return
	var positions := _runner_positions()
	var action: int = run.interact(seat, positions[seat], _team_on_shelf(positions, _active_seats()))
	if action == Run.Action.STOP:
		_finish_expedition()
	elif action != Run.Action.NONE and action != Run.Action.WAIT_TEAM:
		Run.apply_layout(office, run.progress)

@rpc("any_peer", "call_remote", "unreliable_ordered", INPUT_CHANNEL)
func inputs(id: int, commands: Array) -> void:
	if not server_mode or phase != Phase.PLAYING or id != expedition_id or commands.size() > 4:
		return
	var who := seats.find(multiplayer.get_remote_sender_id())
	if who < 0:
		return
	var ack: int = runners[who].step_id
	for command in commands:
		if typeof(command) != TYPE_ARRAY or command.size() != 3:
			continue
		if typeof(command[0]) != TYPE_INT or typeof(command[1]) != TYPE_VECTOR2 or typeof(command[2]) != TYPE_INT:
			continue
		if command[0] <= ack or command[0] > ack + 180 or not command[1].is_finite():
			continue
		if command[2] < 0 or command[2] > command[0] or incoming[who].size() >= MAX_BUFFER:
			continue
		incoming[who][command[0]] = [command[0], command[1].limit_length(), command[2]]

@rpc("authority", "call_remote", "unreliable_ordered", STATE_CHANNEL)
func state(id: int, bodies: Array, shared: Array) -> void:
	if playing and id == expedition_id and _state_shape_ok(bodies, shared):
		received = [bodies, shared]

## Voice from one player, passed on untouched to the other. The server never decodes it; it only
## checks that the sender is in the room and keeps each talker to a sane size and rate.
@rpc("any_peer", "call_remote", "unreliable", VOICE_CHANNEL)
func voice_up(packet) -> void:
	if not server_mode or not packet is PackedByteArray:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender not in peer_ids or packet.size() < 3 or packet.size() > VOICE_MAX_BYTES or not _voice_allowed(sender):
		return
	for peer in peer_ids:
		if peer != sender:
			voice_down.rpc_id(peer, packet)

func _voice_allowed(sender: int) -> bool:
	var now := Time.get_ticks_usec()
	var bucket: Array = voice_allowance.get(sender, [VOICE_BURST, now])
	var left: float = minf(VOICE_BURST, bucket[0] + (now - bucket[1]) / 1000000.0 * VOICE_PACKETS_PER_SECOND)
	var allowed := left >= 1.0
	voice_allowance[sender] = [left - 1.0 if allowed else left, now]
	return allowed

@rpc("authority", "call_remote", "unreliable", VOICE_CHANNEL)
func voice_down(packet) -> void:
	if voice != null and packet is PackedByteArray:
		voice.receive(packet)

func _state_shape_ok(bodies: Array, shared: Array) -> bool:
	if bodies.size() != 2 or shared.size() != 4:
		return false
	if not shared[0] is Dictionary or not shared[1] is Array or shared[1].size() != 2:
		return false
	for body in bodies:
		if not body is Array or body.size() != 7:
			return false
	return true

func _physics_process(delta: float) -> void:
	if server_mode and phase == Phase.PLAYING:
		_server_step(delta)
	elif playing:
		_client_step(delta)

func _runner_positions() -> Array:
	return runners.map(func(actor): return actor.position)

func _active_seats() -> Array:
	return seats.map(func(id): return id != 0)

func _team_on_shelf(positions: Array, active: Array) -> bool:
	return Run.all_on_shelf(positions, active, _grounded_seats())

func _grounded_seats() -> Array:
	return runners.map(func(actor): return actor.grounded)

func _return_to_checkpoint(seat: int) -> void:
	var actor = runners[seat]
	actor.place_at(_spawn_point(seat))
	incoming[seat].clear()
	input_age[seat] = 0.0

func _server_step(delta: float) -> void:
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
	var active := _active_seats()
	var previous_chase: int = run.progress.chase
	if run.tick(delta, _runner_positions(), active, _grounded_seats()):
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
		var shared := [run.progress, active, int(elapsed), _team_on_shelf(_runner_positions(), active)]
		for id in seats:
			if id != 0:
				state.rpc_id(id, expedition_id, bodies, shared)
	longest_step_usec = maxi(longest_step_usec, Time.get_ticks_usec() - started_usec)
	if server_frame % 600 == 0:
		print("TINY_OFFICE_TICK max_ms=%.2f budget_ms=16.67" % (longest_step_usec / 1000.0))
		longest_step_usec = 0

func _finish_expedition() -> void:
	phase = Phase.RESULT
	print("TINY_OFFICE_EXPEDITION seconds=%d retries=%d" % [int(elapsed), run.progress.retries])
	for peer in peer_ids:
		_send_room_status_to(peer)

func _client_step(delta: float) -> void:
	if not received.is_empty():
		_apply_state(delta)
	seq += 1
	var axis := Vector2.ZERO
	if not suppress_input and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var raw := Input.get_vector("left", "right", "forward", "back")
		var move := Basis(Vector3.UP, camera_yaw) * Vector3(raw.x, 0, raw.y)
		axis = Vector2(move.x, move.z)
		if Input.is_action_just_pressed("camera"):
			first_person = not first_person
		if Input.is_action_just_pressed("jump"):
			jump_count += 1
	var actor = runners[slot]
	actor.move_input(axis, jump_count > actor.jumps, delta)
	actor.jumps = jump_count
	actor.direction = axis
	history.append([seq, axis, jump_count])
	if history.size() > MAX_BUFFER:
		history.pop_front()
	inputs.rpc_id(1, expedition_id, history.slice(maxi(0, history.size() - 4)))

func _apply_state(delta: float) -> void:
	var bodies: Array = received[0]
	var shared: Array = received[1]
	received.clear()
	var actor = runners[slot]
	var own: Array = bodies[slot]
	var remote: Array = bodies[1 - slot]
	var progress: Dictionary = shared[0]
	var changed_position: bool = own[6] != seen_respawns
	var previous: Dictionary = latest_state[0] if not latest_state.is_empty() else {}
	if changed_position:
		_show_respawn(actor, own[0], own[6], progress, previous)
		history.clear()
	else:
		while not history.is_empty() and history[0][0] <= own[4]:
			history.pop_front()
	_update_feedback(progress, previous, shared[1][1 - slot])
	latest_state = shared
	Run.apply_layout(office, progress)
	remote_position = remote[0]
	remote_direction = remote[2]
	remote_visible = shared[1][1 - slot]
	remote_grounded = remote[3]
	actor.position = own[0]
	actor.velocity = own[1]
	actor.grounded = own[3]
	actor.jumps = own[5]
	for command in history:
		actor.move_input(command[1], command[2] > actor.jumps, delta)
		actor.jumps = command[2]

func _show_respawn(actor, at: Vector3, count: int, progress: Dictionary, previous: Dictionary) -> void:
	seen_respawns = count
	actor.place_at(at)
	view.reset_camera(at)
	if progress.retries > previous.get("retries", 0):
		view.notify("청소기에 붙잡혔습니다. 책상에서 다시 출발합니다.")
	else:
		view.notify("떨어졌습니다. 마지막 발판에서 다시 출발합니다.")
	view.play_sound("fall")

func _update_feedback(progress: Dictionary, previous: Dictionary, coworker: bool) -> void:
	if previous.is_empty():
		return
	if progress.tray and not previous.tray:
		view.play_sound("metal")
	if progress.chase == Run.Chase.WARNING and previous.chase != Run.Chase.WARNING:
		view.play_sound("warning")
	if remote_visible != coworker:
		view.notify("동료가 합류했습니다." if coworker else "동료가 방을 나갔습니다.")
		view.play_sound("join" if coworker else "leave")
	elif progress.checkpoint and not previous.checkpoint:
		view.notify("책상 체크포인트에 도착했습니다.")
		view.play_sound("deliver")
	elif progress.fixed and not previous.fixed:
		view.play_sound("deliver")
	elif progress.drawer != previous.drawer or progress.turned != previous.turned or progress.clip != previous.clip:
		view.play_sound("pickup")

func _process(delta: float) -> void:
	if server_mode:
		return
	view.tick(delta)
	if not playing:
		if voice != null:
			voice.place(view.camera.global_position)
		return
	var actor = runners[slot]
	var remote = runners[1 - slot]
	if remote.position.distance_to(remote_position) > 0.48:
		remote.position = remote_position
	else:
		remote.position = remote.position.lerp(remote_position, 1.0 - exp(-delta * 19.0))
	actor.animate_runner(actor.direction, delta, not first_person)
	if voice != null:
		voice.place(remote.position + Vector3.UP * 0.1 if remote_visible else view.camera.global_position)
	remote.animate_runner(remote_direction, delta, remote_visible)
	view.follow(actor.position, camera_yaw, camera_pitch, first_person, delta)
	if latest_state.is_empty():
		return
	var progress: Dictionary = latest_state[0]
	var action := Run.action_at(actor.position, progress, latest_state[3])
	var prompt: String = Run.PROMPTS.get(action, "")
	if action == Run.Action.TURN_BOARD and progress.clip == slot:
		prompt = "E  판자를 돌리고 집게로 고정하기"
	var coworker := ""
	if remote_visible:
		coworker = "동료 · 선반 도착" if remote_grounded and Run.on_shelf(remote_position) else "동료 · 이동 중"
	view.update_expedition(progress, actor.position, latest_state[2], prompt, coworker, first_person)

func _unhandled_input(event: InputEvent) -> void:
	if server_mode or not playing:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		suppress_input = not suppress_input
		view.show_pause(suppress_input)
		return
	if suppress_input:
		return
	# A window that lost focus drops the captured mouse; without this the view could not be
	# turned again and no click would register.
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			view.show_play()
		return
	if event is InputEventMouseMotion:
		var turn: float = 0.003 * view.settings.sensitivity
		var tilt: float = -turn if view.settings.invert_y else turn
		camera_yaw -= event.relative.x * turn
		camera_pitch = clampf(camera_pitch - event.relative.y * tilt, -1.23, 0.95)
	elif event.is_action_pressed("interact"):
		interact.rpc_id(1, expedition_id)
