extends CanvasLayer

const ConnectHistory = preload("res://connect_history.gd")
const INK = Color("#213532")
const PAPER = Color("#f1e9d7")
const ACCENT = Color("#22665d")
const MUTED = Color("#4c6159")
const DARK_GLASS = Color(0.084, 0.151, 0.14, 0.93)
const LIGHT_TEXT = Color("#faf4df")
const Audio = preload("res://audio.gd")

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
var feedback: Label
var toast: Label
var toast_left := 0.0
var countdown_label: Label
var countdown_left := 0.0
var audio
var tasks_complete: Array = [false, false]
var address = "127.0.0.1"
var port = "30820"
var room = ""
var screen = ""
var history
var key_visible := false
var paste_hint: Label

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
	countdown_label = null
	countdown_left = 0.0
	overlay.show()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func show_connect(message: String) -> void:
	screen = "connect"
	_clear_form()
	hud.hide()
	key_visible = false
	_label(form, "SMALL BUSINESS", 39)
	_label(form, "작은 직원들의 세 판짜리 근무조입니다.", 17, MUTED)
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
	key_input.max_length = 128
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
	_render_recent(recent_box, host_input, port_input, key_input)
	key_input.text_submitted.connect(func(_value): join.call())
	host_input.grab_focus()

## The address, port and key the join button uses.
##
## A complete connection line pasted into the room key field wins over the two fields beside
## it: the README tells players to paste the whole line there, and the fields still hold the
## previous room, so their values must not override the pasted address and port.
func _connection_values(host_text: String, port_text: String, key_text: String) -> Dictionary:
	var pasted := ConnectHistory.parse(key_text)
	if ConnectHistory.is_complete(pasted):
		return {"address": str(pasted["address"]), "port": str(int(pasted["port"])), "key": str(pasted["key"])}
	var combined := ConnectHistory.parse("%s %s %s" % [host_text, port_text, key_text])
	if ConnectHistory.is_complete(combined):
		return {"address": str(combined["address"]), "port": str(int(combined["port"])), "key": str(combined["key"])}
	return {"address": host_text.strip_edges(), "port": port_text.strip_edges(), "key": key_text}

## Fills the connect fields from one pasted line such as "1.2.3.4:30820 room key".
func _use_pasted(text: String, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> bool:
	var parsed := ConnectHistory.parse(text)
	if parsed.is_empty():
		paste_hint.text = "클립보드에 옮길 접속 정보가 없습니다."
		return false
	if parsed.has("address"):
		host_input.text = str(parsed["address"])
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
	return "%s:%d · 방 키 %d자" % [entry["address"], int(entry["port"]), str(entry["key"]).length()]

func _use_entry(entry: Dictionary, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> void:
	address = str(entry["address"])
	port = str(int(entry["port"]))
	room = str(entry["key"])
	host_input.text = address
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

func show_lobby(participants: int, late: bool) -> void:
	screen = "waiting_round" if late else "lobby"
	_clear_form()
	hud.hide()
	_label(form, "근무 대기실", 36)
	_label(form, "참가자 %d/2" % participants, 17, MUTED)
	if late:
		_label(form, "현재 진행 중인 판이 끝나면 합류합니다.", 16, MUTED)
	else:
		_label(form, "혼자 시작하거나 동료를 기다릴 수 있습니다.", 16, MUTED)
		_button(form, "근무 시작", func(): session.request_shift.rpc_id(1, session.round_id))
	_button(form, "방 나가기", session.leave_room)

## The round result, with the seconds left before the next round when the server knows them.
## A worker who joins while a round is being shown gets the time actually left instead of a
## fresh intermission.
func show_result(number: int, final: bool, seconds: int, total: int, remaining := -1) -> void:
	screen = "shift_result" if final else "round_result"
	_clear_form()
	hud.hide()
	_label(form, "퇴근" if final else "근무 %d/%d 완료" % [number, session.SHIFT_ROUNDS], 39)
	_label(form, "완료한 업무 %d개 · 근무 시간 %s" % [total, _time(seconds)], 17, MUTED)
	if final:
		play_sound("shift")
		_button(form, "새 근무조 시작", func(): session.request_shift.rpc_id(1, session.round_id))
	else:
		play_sound("round")
		countdown_left = float(remaining) if remaining >= 0 else float(session.INTERMISSION_SECONDS)
		countdown_label = _label(form, _countdown_text(), 17, ACCENT)
	_button(form, "방 나가기", session.leave_room)

func _countdown_text() -> String:
	var left := ceili(maxf(countdown_left, 0.0))
	if left <= 0:
		return "다음 판이 곧장 시작됩니다."
	return "다음 판까지 %d초" % left

func show_play() -> void:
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
	_label(form, "근무는 계속 진행됩니다.", 16, MUTED)
	_button(form, "돌아가기", func(): session.suppress_input = false; show_play())
	_button(form, "방 나가기", session.leave_room)

## Short message over the play area, such as a finished task or a fallen worker.
func notify(text: String) -> void:
	if toast == null:
		return
	toast.text = text
	toast.show()
	toast_left = 2.6

func play_sound(cue: String) -> void:
	if audio != null:
		audio.play(cue)

## Runs every frame from the session: fades the toast and counts down to the next round.
func tick(delta: float) -> void:
	if toast_left > 0.0:
		toast_left -= delta
		if toast_left <= 0.0 and toast != null:
			toast.hide()
	if countdown_left > 0.0:
		countdown_left = maxf(countdown_left - delta, 0.0)
		if countdown_label != null and is_instance_valid(countdown_label):
			countdown_label.text = _countdown_text()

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

func update_round(number: int, complete: Array, holding: int, seconds: int, first_person: bool, coworker: Dictionary = {}) -> void:
	tasks_complete = complete
	var left := 0
	for done in complete:
		if not done:
			left += 1
	stage_label.text = "근무 %d/%d · 남은 업무 %d" % [number, session.SHIFT_ROUNDS, left]
	clock_label.text = _time(seconds)
	objective.text = "%s  USB → 컴퓨터 옆 파란 표식\n%s  서류 → 노란 트레이" % [_mark(0), _mark(1)]
	coworker_label.text = _coworker_text(coworker)
	if holding >= 0:
		current_help.text = ("USB" if holding == 0 else "서류") + " · E 놓기 / 왼쪽 클릭 던지기"
	elif Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		current_help.text = "클릭하면 시점 조작을 다시 켭니다."
	else:
		current_help.text = "E 가까운 물건 잡기 · 같은 색 표식으로 운반"
	feedback.text = "WASD 이동    Space 점프    V %s 전환    Esc 메뉴" % ("3인칭" if first_person else "1인칭")

func _mark(index: int) -> String:
	return "✔" if index < tasks_complete.size() and tasks_complete[index] else "□"

func _coworker_text(coworker: Dictionary) -> String:
	if coworker.is_empty():
		return ""
	if not bool(coworker.get("present", false)):
		if bool(coworker.get("had", false)):
			return "동료 나감 · 혼자 마무리합니다"
		return "혼자 근무 중"
	var holding := int(coworker.get("holding", -1))
	if holding == 0:
		return "동료 · USB 운반 중"
	if holding == 1:
		return "동료 · 서류 운반 중"
	return "동료 · 이동 중"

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
