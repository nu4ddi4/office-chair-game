extends CanvasLayer

const ConnectHistory = preload("res://connect_history.gd")
const INK = Color("#213532")
const PAPER = Color("#f1e9d7")
const ACCENT = Color("#22665d")
const MUTED = Color("#4c6159")
const DARK_GLASS = Color(0.084, 0.151, 0.14, 0.93)
const LIGHT_TEXT = Color("#faf4df")
const Audio = preload("res://audio.gd")
const Run = preload("res://run.gd")

var session: Node3D
var camera: Camera3D
var camera_anchor = Vector3.ZERO
var root: Control
var overlay: Control
var sheet: PanelContainer
var form: VBoxContainer
var hud: Control
var hud_card: PanelContainer
var stage_label: Label
var clock_label: Label
var objective: Label
var coworker_label: Label
var current_help: Label
var replay_status: Label
var replay_button: Button
var feedback: Label
var toast: Label
var toast_left := 0.0
var audio
var address = "127.0.0.1"
var port = "30820"
var room = ""
var screen = ""
var history
var key_visible := false
var paste_hint: Label
var release_button: Button

func configure(owner_node: Node3D) -> void:
	session = owner_node
	camera = Camera3D.new()
	camera.near = 0.012
	camera.far = 30
	camera.fov = 74
	session.add_child(camera)
	camera.position = Vector3(-1.25, 1.72, 1.65)
	camera.look_at(Vector3(0, 0.80, 0))
	root = Control.new()
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = _theme()
	_build_hud()
	audio = Audio.new()
	session.add_child(audio)
	overlay = Control.new()
	root.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var backdrop = ColorRect.new()
	backdrop.color = Color(0.09, 0.15, 0.14, 0.26)
	overlay.add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheet = PanelContainer.new()
	overlay.add_child(sheet)
	sheet.offset_left = 76
	sheet.offset_top = 73
	sheet.offset_right = 520
	sheet.add_theme_stylebox_override("panel", _box(PAPER, 21))
	form = VBoxContainer.new()
	form.add_theme_constant_override("separation", 11)
	sheet.add_child(form)
	history = session.get("client_history")
	var last: Dictionary = history.latest() if history != null else {}
	if session.uses_public_server():
		address = session.PUBLIC_SERVER
		port = "443"
		if last.get("address") != address:
			last.clear()
	if not last.is_empty():
		address = str(last["address"])
		port = str(int(last["port"]))
		room = str(last["key"])
	show_connect("")

func _theme() -> Theme:
	var result = Theme.new()
	result.default_font_size = 16
	if ResourceLoader.exists("res://generated/NotoSansKR.ttf"):
		result.default_font = load("res://generated/NotoSansKR.ttf")
	var fallback = SystemFont.new()
	fallback.font_names = PackedStringArray(["Noto Sans CJK KR", "Malgun Gothic", "Noto Sans KR", "sans-serif"])
	if result.default_font == null:
		result.default_font = fallback
	result.set_color("font_color", "Label", INK)
	result.set_color("font_color", "Button", LIGHT_TEXT)
	result.set_color("font_hover_color", "Button", Color.WHITE)
	result.set_color("font_pressed_color", "Button", LIGHT_TEXT)
	result.set_stylebox("normal", "Button", _box(ACCENT, 11, 8))
	result.set_stylebox("hover", "Button", _box(ACCENT.lightened(0.12), 11, 8))
	result.set_stylebox("pressed", "Button", _box(ACCENT.darkened(0.18), 11, 8))
	result.set_color("font_color", "LineEdit", INK)
	result.set_color("caret_color", "LineEdit", ACCENT)
	result.set_color("font_placeholder_color", "LineEdit", MUTED)
	result.set_stylebox("normal", "LineEdit", _box(Color("#e4dfcc"), 9, 7))
	return result

func _box(color: Color, pad: float, radius: int = 12) -> StyleBoxFlat:
	var style = StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	style.content_margin_left = pad
	style.content_margin_right = pad
	style.content_margin_top = pad * 0.68
	style.content_margin_bottom = pad * 0.68
	return style

func _label(parent: Control, value: String, size: int, color: Color = INK) -> Label:
	var label = Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label

func _button(parent: Control, text: String, action: Callable) -> Button:
	var button = Button.new()
	button.text = text
	button.custom_minimum_size.y = 42
	parent.add_child(button)
	button.pressed.connect(action)
	return button

func _field(parent: Control, caption: String, value: String, limit: int) -> LineEdit:
	var stack = VBoxContainer.new()
	parent.add_child(stack)
	_label(stack, caption, 14, MUTED)
	var edit = LineEdit.new()
	edit.text = value
	edit.max_length = limit
	edit.custom_minimum_size.y = 38
	stack.add_child(edit)
	return edit

func _clear_form() -> void:
	for child in form.get_children():
		form.remove_child(child)
		child.queue_free()
	overlay.show()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func show_connect(message: String) -> void:
	screen = "connect"
	_clear_form()
	hud.hide()
	key_visible = false
	_label(form, "SMALL BUSINESS", 39)
	_label(form, "책상에서 선반까지 함께 탐험하세요.", 17, MUTED)
	var recent_box = VBoxContainer.new()
	recent_box.name = "RecentBox"
	recent_box.add_theme_constant_override("separation", 4)
	form.add_child(recent_box)
	var row = HBoxContainer.new()
	form.add_child(row)
	var host_input = _field(row, "서버 주소", address, 253)
	host_input.name = "AddressField"
	host_input.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var port_input = _field(row, "UDP 포트", port, 5)
	port_input.name = "PortField"
	port_input.custom_minimum_size.x = 88
	var fixed: bool = session.uses_public_server()
	row.visible = not fixed
	var update_port = func(): port_input.get_parent().visible = not ConnectHistory.is_websocket(host_input.text.strip_edges())
	host_input.text_changed.connect(func(_value): update_port.call())
	var key_stack = VBoxContainer.new()
	form.add_child(key_stack)
	var key_caption = HBoxContainer.new()
	key_stack.add_child(key_caption)
	_label(key_caption, "방 키", 14, MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var reveal = CheckButton.new()
	reveal.name = "KeyReveal"
	reveal.text = "표시"
	reveal.focus_mode = Control.FOCUS_NONE
	reveal.add_theme_font_size_override("font_size", 13)
	reveal.add_theme_color_override("font_color", MUTED)
	reveal.add_theme_color_override("font_pressed_color", ACCENT)
	key_caption.add_child(reveal)
	var key_input = LineEdit.new()
	key_input.name = "KeyField"
	key_input.text = room
	# A whole connection line is pasted here, so this field holds more than a 64-character key:
	# "tiny-office.example.com:30820 " plus a 36-character key is already 66 characters.
	key_input.max_length = 384
	key_input.secret = true
	key_input.custom_minimum_size.y = 38
	key_stack.add_child(key_input)
	reveal.toggled.connect(func(pressed: bool) -> void:
		key_visible = pressed
		key_input.secret = not pressed
	)
	paste_hint = _label(form, "", 13, ACCENT)
	if not message.is_empty():
		_label(form, message, 14, Color("#a94d30")).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var join = func():
		if fixed:
			room = key_input.text.strip_edges()
			session.connect_room(address, 443, room)
			return
		var values := _connection_values(host_input.text, port_input.text, key_input.text)
		address = str(values["address"])
		port = str(values["port"])
		room = str(values["key"])
		session.connect_room(address, int(port) if port.is_valid_int() else 0, room)
	var actions = HBoxContainer.new()
	form.add_child(actions)
	var enter = _button(actions, "방 입장", join)
	enter.name = "JoinButton"
	enter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var paste = _button(actions, "한 줄 붙여넣기", func(): _use_pasted(DisplayServer.clipboard_get(), host_input, port_input, key_input))
	paste.name = "PasteButton"
	paste.custom_minimum_size.x = 132
	paste.visible = not fixed
	if not fixed:
		_render_recent(recent_box, host_input, port_input, key_input)
		update_port.call()
	release_button = _button(form, "", session.show_release_update)
	set_release_offer(str(session.release_offer.get("version", "")))
	key_input.text_submitted.connect(func(_value): join.call())
	if fixed:
		key_input.grab_focus()
	else:
		host_input.grab_focus()

func set_release_offer(version: String) -> void:
	if screen == "connect" and is_instance_valid(release_button):
		release_button.visible = not version.is_empty()
		release_button.text = "새 버전 %s 받기" % version

## The address, port and key the join button uses.
##
## A complete connection line pasted into the room key field wins over the two fields beside
## it: the README tells players to paste the whole line there, and the fields still hold the
## previous room, so their values must not override the pasted address and port.
func _connection_values(host_text: String, port_text: String, key_text: String) -> Dictionary:
	var pasted := ConnectHistory.parse(key_text)
	if ConnectHistory.is_complete(pasted):
		return {"address": str(pasted["address"]), "port": str(int(pasted.get("port", 443))), "key": str(pasted["key"])}
	var combined := ConnectHistory.parse("%s %s %s" % [host_text, port_text, key_text])
	if ConnectHistory.is_complete(combined):
		return {"address": str(combined["address"]), "port": str(int(combined.get("port", 443))), "key": str(combined["key"])}
	return {"address": host_text.strip_edges(), "port": port_text.strip_edges(), "key": key_text}

## Fills the connect fields from one pasted line such as "1.2.3.4:30820 room key".
func _use_pasted(text: String, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> bool:
	var parsed := ConnectHistory.parse(text)
	if parsed.is_empty():
		paste_hint.text = "클립보드에 옮길 접속 정보가 없습니다."
		return false
	if parsed.has("address"):
		host_input.text = str(parsed["address"])
		host_input.text_changed.emit(host_input.text)
	if parsed.has("port"):
		port_input.text = str(int(parsed["port"]))
	if parsed.has("key"):
		key_input.text = str(parsed["key"])
	if ConnectHistory.is_complete(parsed):
		paste_hint.text = "붙여넣은 접속 정보로 채웠습니다."
		return true
	paste_hint.text = "주소·포트·방 키를 모두 넣어 주세요."
	return false

func _render_recent(box: VBoxContainer, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> void:
	var saved: Array = history.entries() if history != null else []
	if saved.is_empty():
		return
	var head = HBoxContainer.new()
	box.add_child(head)
	_label(head, "최근 접속", 14, MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var forget = Button.new()
	forget.name = "ForgetHistory"
	forget.text = "기록 지우기"
	forget.focus_mode = Control.FOCUS_NONE
	forget.add_theme_font_size_override("font_size", 13)
	head.add_child(forget)
	forget.pressed.connect(func() -> void:
		if history != null:
			history.clear()
		show_connect("")
	)
	var index := 0
	for entry in saved:
		var pick = Button.new()
		pick.name = "Recent%d" % index
		pick.text = _recent_text(entry)
		pick.alignment = HORIZONTAL_ALIGNMENT_LEFT
		pick.focus_mode = Control.FOCUS_NONE
		pick.add_theme_font_size_override("font_size", 14)
		box.add_child(pick)
		pick.pressed.connect(_use_entry.bind(entry, host_input, port_input, key_input))
		index += 1

func _recent_text(entry: Dictionary) -> String:
	if ConnectHistory.is_websocket(str(entry["address"])):
		return str(entry["address"])
	return "%s:%d · 방 키 %d자" % [entry["address"], int(entry["port"]), str(entry["key"]).length()]

func _use_entry(entry: Dictionary, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> void:
	address = str(entry["address"])
	port = str(int(entry["port"]))
	room = str(entry["key"])
	host_input.text = address
	host_input.text_changed.emit(host_input.text)
	port_input.text = port
	key_input.text = room
	paste_hint.text = "최근 접속 정보로 채웠습니다."

func show_wait(message: String) -> void:
	screen = "wait"
	_clear_form()
	hud.hide()
	_label(form, "서버에 연결 중", 33)
	_label(form, message, 16, MUTED).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_button(form, "연결 취소", session.leave_room)

func show_update(version: String, filename: String, required: bool, downloading: bool, directory: String, message := "", github_release := false) -> void:
	screen = "update"
	_clear_form()
	hud.hide()
	_label(form, "업데이트 %s" % version, 33)
	_label(form, filename, 16, MUTED)
	if not message.is_empty():
		_label(form, message, 16, MUTED).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if downloading:
		_label(form, "서버에서 다운로드 중입니다.", 16, MUTED)
	elif directory.is_empty():
		var detail := "이 방에 참가하려면 업데이트가 필요합니다." if required else "이 방에서 새 버전을 받을 수 있습니다."
		if github_release:
			detail = "GitHub에서 새 버전을 받을 수 있습니다."
		_label(form, detail, 16, MUTED)
		_button(form, "업데이트 받기", session.download_update)
	else:
		_label(form, "검증한 설치 파일을 저장했습니다.", 16, MUTED)
		_button(form, "다운로드 폴더 열기", func(): OS.shell_open(ProjectSettings.globalize_path(directory)))
	if not required and not downloading and not github_release:
		_button(form, "현재 버전으로 참가", session.skip_update)
	_button(form, "돌아가기", session.dismiss_update)

func show_lobby(participants: int) -> void:
	screen = "lobby"
	_clear_form()
	hud.hide()
	_label(form, "탐험 대기실", 36)
	_label(form, "참가자 %d/2" % participants, 17, MUTED)
	_label(form, "혼자 시작하거나 동료를 기다릴 수 있습니다.", 16, MUTED)
	_button(form, "탐험 시작", func(): session.request_expedition.rpc_id(1, session.expedition_id))
	_button(form, "방 나가기", session.leave_room)

func show_result(seconds: int, retries: int) -> void:
	screen = "result"
	_clear_form()
	hud.hide()
	_label(form, "비상 정지 완료", 39)
	_label(form, "탐험 시간 %s · 청소기에 붙잡힌 횟수 %d" % [_time(seconds), retries], 17, MUTED)
	play_sound("finish")
	replay_status = _label(form, "", 17, MUTED)
	replay_button = _button(form, "다시 탐험하기", func(): session.request_expedition.rpc_id(1, session.expedition_id))
	_button(form, "방 나가기", session.leave_room)

func update_replay(ready: int, participants: int, own_ready: bool) -> void:
	replay_status.visible = participants > 1
	replay_status.text = "다시 탐험 %d/%d" % [ready, participants]
	replay_button.disabled = own_ready
	replay_button.text = "동료 기다리는 중" if own_ready else "다시 탐험하기"

func show_play() -> void:
	if screen != "play" and screen != "pause" and toast != null:
		toast.hide()
		toast_left = 0.0
	screen = "play"
	overlay.hide()
	hud.show()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func show_pause(pause: bool) -> void:
	if not pause:
		show_play()
		return
	screen = "pause"
	_clear_form()
	hud.hide()
	_label(form, "조작 일시 중지", 33)
	_label(form, "탐험은 계속 진행됩니다.", 16, MUTED)
	_button(form, "돌아가기", func(): session.suppress_input = false; show_play())
	_button(form, "방 나가기", session.leave_room)

## Short notification over the play area.
func notify(text: String) -> void:
	if toast == null:
		return
	toast.text = text
	toast.show()
	toast_left = 2.6

func play_sound(cue: String) -> void:
	if audio != null:
		audio.play(cue)

func tick(delta: float) -> void:
	if toast_left > 0.0:
		toast_left -= delta
		if toast_left <= 0.0 and toast != null:
			toast.hide()

func _build_hud() -> void:
	hud = Control.new()
	root.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var card = PanelContainer.new()
	card.name = "HudCard"
	hud.add_child(card)
	card.position = Vector2(28, 25)
	card.custom_minimum_size.x = 352
	card.add_theme_stylebox_override("panel", _box(DARK_GLASS, 17))
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_card = card
	var content = VBoxContainer.new()
	card.add_child(content)
	var row = HBoxContainer.new()
	content.add_child(row)
	stage_label = _label(row, "", 14, Color("#99dbca"))
	stage_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clock_label = _label(row, "", 14, LIGHT_TEXT)
	objective = _label(content, "", 23, LIGHT_TEXT)
	coworker_label = _label(content, "", 15, Color("#ffb994"))
	toast = _label(hud, "", 19, LIGHT_TEXT)
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.add_theme_constant_override("outline_size", 7)
	toast.add_theme_color_override("font_outline_color", DARK_GLASS)
	toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 26)
	toast.hide()
	var bottom = PanelContainer.new()
	hud.add_child(bottom)
	bottom.anchor_top = 1.0
	bottom.anchor_bottom = 1.0
	bottom.offset_left = 28
	bottom.offset_top = -108
	bottom.offset_bottom = -25
	bottom.custom_minimum_size.x = 490
	bottom.add_theme_stylebox_override("panel", _box(DARK_GLASS, 16))
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hints = VBoxContainer.new()
	bottom.add_child(hints)
	current_help = _label(hints, "", 18, LIGHT_TEXT)
	feedback = _label(hints, "", 13, Color("#abd9cb"))

func _time(seconds: int) -> String:
	return "%02d:%02d" % [floori(seconds / 60.0), seconds % 60]

func update_expedition(progress: Dictionary, at: Vector3, seconds: int, prompt: String, coworker: String, first_person: bool) -> void:
	clock_label.text = _time(seconds)
	objective.text = "선반 위 비상 정지 버튼에 도착"
	var below_desk := at.x < Run.Office.DESK_START or at.y < Run.Office.DESK_TOP - 0.012
	var on_shelf := Run.on_shelf(at)
	var on_quiet_path := at.x > Run.Office.DESK_END and at.z < 0.0
	stage_label.text = "책상 체크포인트"
	match progress.chase:
		Run.Chase.ARMED:
			stage_label.text = "주의 · 금속판에 오르면 추격 시작"
		Run.Chase.WARNING:
			stage_label.text = "청소기가 켜집니다! · 높은 선반으로"
		Run.Chase.PURSUING:
			stage_label.text = "추격 중 · 높은 선반으로!"
	if below_desk:
		stage_label.text = "책상 아래"
	elif on_shelf:
		stage_label.text = "비상 정지 선반"
	elif on_quiet_path:
		stage_label.text = "초록 판자 길"
	coworker_label.text = coworker
	coworker_label.visible = not coworker.is_empty()
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
		current_help.text = "클릭하면 시점 조작을 다시 켭니다."
	elif not prompt.is_empty():
		current_help.text = prompt
	elif below_desk or not progress.checkpoint:
		current_help.text = "열린 서랍을 밟고 책상 위로 올라가세요." if progress.drawer else "상자를 밟고 올라가 서랍 손잡이에 다가가세요."
	elif on_shelf:
		current_help.text = "선반 위 비상 정지 버튼에 다가가세요."
	elif on_quiet_path:
		current_help.text = "초록 발판을 따라 선반으로 올라가세요."
	elif progress.chase in [Run.Chase.WARNING, Run.Chase.PURSUING]:
		if at.x <= Run.Office.DESK_END:
			current_help.text = "책상 위는 안전합니다. 동료를 기다리거나 초록 길로 가세요."
		else:
			current_help.text = "받침대를 건너 발판을 딛고 선반으로 올라가세요."
	elif progress.turned and not progress.fixed:
		current_help.text = "초록 판자 끝의 홈에서 길을 고정하세요."
	elif not progress.fixed and not progress.tray:
		current_help.text = "책상 위에서 초록 판자와 금속 받침대를 살펴보세요."
	else:
		current_help.text = "열린 길을 따라 선반으로 올라가세요."
	feedback.text = "WASD 이동    Space 점프    V %s 전환    Esc 메뉴" % ("3인칭" if first_person else "1인칭")

func reset_camera(at: Vector3) -> void:
	camera_anchor = at + Vector3.UP * 0.108

func follow(at: Vector3, yaw: float, pitch: float, first_person: bool, delta: float) -> void:
	var head = at + Vector3(0, 0.105, 0)
	camera_anchor = head if camera_anchor.distance_to(head) > 0.34 else camera_anchor.lerp(head, 1.0 - exp(-delta * 25))
	var orientation = Basis.from_euler(Vector3(pitch, yaw, 0), EULER_ORDER_YXZ)
	var proposed = camera_anchor if first_person else camera_anchor + orientation * Vector3(0.115, 0.088, 0.425)
	if not first_person:
		var query = PhysicsRayQueryParameters3D.create(head, proposed, 1)
		var obstruction = session.get_world_3d().direct_space_state.intersect_ray(query)
		if not obstruction.is_empty():
			proposed = obstruction.position.move_toward(head, 0.03)
	camera.global_transform = Transform3D(orientation, proposed)
