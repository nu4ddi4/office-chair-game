extends CanvasLayer

## Everything the player sees and touches on the client: menus on a clipboard, the HUD as a
## sticky note and tape, in-world markers, and the cameras. None of it runs on the server.

const ConnectHistory = preload("res://connect_history.gd")
const UiKit = preload("res://ui_kit.gd")
const Settings = preload("res://settings.gd")
const Audio = preload("res://audio.gd")
const Run = preload("res://run.gd")
const Runner = preload("res://runner.gd")
const INK = UiKit.INK
const PAPER = UiKit.PAPER
const ACCENT = UiKit.GREEN_INK
const MUTED = Color("#5d6670")
const LIGHT_TEXT = Color("#fff8e6")
const VIGNETTE_SHADER := """
shader_type canvas_item;
uniform float intensity = 0.0;
uniform vec4 tint : source_color = vec4(0.85, 0.08, 0.05, 1.0);
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float edge = smoothstep(0.45, 1.25, length(p * vec2(0.9, 1.1)));
	COLOR = vec4(tint.rgb, edge * intensity);
}
"""

var session: Node3D
var camera: Camera3D
var camera_anchor = Vector3.ZERO
var settings
var root: Control
var overlay: Control
var logo: Control
var sheet: PanelContainer
var form: VBoxContainer
var stamp_mark
var hud: Control
var stage_label: Label
var objective: Label
var coworker_label: Label
var current_help: Label
var checklist
var punch_clock
var hazard
var vignette: ColorRect
var slip
var key_prompt
var key_strip
var pointer
var guidance: PanelContainer
var replay_status: Label
var replay_button: Button
var paste_hint: Label
var release_button: Button
var audio
var address = "127.0.0.1"
var port = "30820"
var room = ""
var screen = ""
var history

var _sheet_slide := 1.0
var _menu_time := 0.0
var _shake := 0.0
var _keys_left := 0.0
var _vignette_target := 0.0
var _last_chase := -1
var _settings_back := ""
var _wait_dots: Label
var _previews: Array = []
var _preview_mode := ""
var _preview_jump := 0.0
var _nametag: Label3D
var _marker: Node3D
var _goal: Node3D
var _marker_time := 0.0
var _blend_from := Transform3D()
var _blend_t := 1.0
var _blend_len := 1.0
var _pop_word: Label
var _wipe: ColorRect
var intercom
var _voice_waves: Label3D
var _live_meter
## The action waiting for a key on the controls page, and its keycap.
var _rebinding := &""
var _rebind_button

func configure(owner_node: Node3D) -> void:
	session = owner_node
	settings = Settings.new()
	settings.load_saved()
	settings.apply_keys()
	settings.apply_system()
	camera = Camera3D.new()
	camera.near = 0.012
	camera.far = 30
	camera.fov = settings.fov
	session.add_child(camera)
	camera.position = Vector3(-1.25, 1.72, 1.65)
	camera.look_at(Vector3(0, 0.80, 0))
	root = Control.new()
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = _theme()
	_build_hud()
	_build_world_markers()
	audio = Audio.new()
	session.add_child(audio)
	overlay = Control.new()
	root.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var backdrop = ColorRect.new()
	backdrop.color = Color(0.05, 0.06, 0.07, 0.22)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	logo = UiKit.LogoTape.new()
	overlay.add_child(logo)
	logo.position = Vector2(46, 40)
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var byline := _label(logo, "책상에서 선반까지, 동료와 함께하는 작은 탐험", 26, LIGHT_TEXT)
	byline.position = Vector2(40, 206)
	byline.add_theme_constant_override("outline_size", 8)
	byline.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
	byline.rotation = -0.02
	sheet = UiKit.Clipboard.new()
	overlay.add_child(sheet)
	sheet.anchor_left = 1.0
	sheet.anchor_right = 1.0
	sheet.custom_minimum_size.x = 500
	sheet.offset_top = 36
	form = VBoxContainer.new()
	form.add_theme_constant_override("separation", 10)
	sheet.add_child(form)
	stamp_mark = UiKit.StampMark.new()
	stamp_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stamp_mark.size = Vector2(200, 200)
	stamp_mark.scale = Vector2(0.8, 0.8)
	stamp_mark.visible = false
	stamp_mark.on_land = func() -> void:
		play_sound("stamp")
		_shake = maxf(_shake, 0.35)
	overlay.add_child(stamp_mark)
	# The voice intercom sits above the menus so it also shows in the lobby.
	intercom = UiKit.Intercom.new()
	intercom.name = "Intercom"
	intercom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	intercom.visible = false
	root.add_child(intercom)
	intercom.anchor_left = 1.0
	intercom.anchor_right = 1.0
	intercom.anchor_top = 1.0
	intercom.anchor_bottom = 1.0
	intercom.offset_left = -296
	intercom.offset_right = -34
	intercom.offset_top = -122
	intercom.offset_bottom = -30
	intercom.rotation = -0.015
	_refresh_keys()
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

func _font(names: Array) -> Font:
	for path in names:
		if ResourceLoader.exists(path):
			return load(path)
	var fallback = SystemFont.new()
	fallback.font_names = PackedStringArray(["Noto Sans CJK KR", "Malgun Gothic", "Noto Sans KR", "sans-serif"])
	return fallback

func _theme() -> Theme:
	var result = Theme.new()
	result.default_font_size = 18
	result.default_font = _font(["res://assets/fonts/NotoSansKR.ttf", "res://generated/NotoSansKR.ttf"])
	var display := _font(["res://assets/fonts/BlackHanSans-Regular.ttf"])
	var hand := _font(["res://assets/fonts/Gaegu-Bold.ttf"])
	result.set_font("font", "Display", display)
	result.set_font("font", "Hand", hand)
	result.set_color("font_color", "Label", INK)
	result.set_font("font", "LineEdit", hand)
	result.set_font_size("font_size", "LineEdit", 28)
	result.set_color("font_color", "LineEdit", UiKit.PEN)
	result.set_color("caret_color", "LineEdit", UiKit.RED_INK)
	result.set_color("font_placeholder_color", "LineEdit", Color(UiKit.PEN, 0.4))
	result.set_color("selection_color", "LineEdit", Color(UiKit.NOTE, 0.8))
	result.set_stylebox("normal", "LineEdit", _blank_line(Color(INK, 0.55), 2))
	result.set_stylebox("focus", "LineEdit", _blank_line(UiKit.PEN, 3))
	result.set_stylebox("read_only", "LineEdit", _blank_line(Color(INK, 0.3), 2))
	return result

## A form blank: nothing but the line you write on.
func _blank_line(color: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(1, 1, 1, 0.0)
	style.border_width_bottom = width
	style.border_color = color
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 2
	style.content_margin_bottom = 4
	return style

func _label(parent: Control, value: String, size: int, color: Color = INK, kind := "Hand") -> Label:
	var label = Label.new()
	label.text = value
	label.add_theme_font_override("font", root.theme.get_font("font", kind))
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if parent is VBoxContainer:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func _title(parent: Control, value: String) -> Label:
	return _label(parent, value, 44, INK, "Display")

func _wire_sounds(button: BaseButton) -> void:
	button.mouse_entered.connect(func() -> void:
		if not button.disabled:
			play_sound("hover")
	)
	button.pressed.connect(func() -> void: play_sound("click"))

func _button(parent: Control, text: String, action: Callable, solid := true, ink := UiKit.GREEN_INK) -> Button:
	var button = UiKit.Stamp.new()
	button.text = text
	button.solid = solid
	button.ink = ink
	parent.add_child(button)
	button.pressed.connect(action)
	_wire_sounds(button)
	return button

func _link(parent: Control, text: String, action: Callable, ink := UiKit.PEN) -> Button:
	var link = UiKit.PenLink.new()
	link.text = text
	link.ink = ink
	parent.add_child(link)
	link.pressed.connect(action)
	_wire_sounds(link)
	return link

func _field(parent: Control, caption: String, value: String, limit: int) -> LineEdit:
	var stack = VBoxContainer.new()
	stack.add_theme_constant_override("separation", 0)
	parent.add_child(stack)
	_label(stack, caption, 20, MUTED)
	var edit = LineEdit.new()
	edit.text = value
	edit.max_length = limit
	edit.custom_minimum_size.y = 42
	stack.add_child(edit)
	return edit

func _clear_form() -> void:
	_live_meter = null
	_rebinding = &""
	_rebind_button = null
	if _voice() != null:
		_voice().monitor(false)
	for child in form.get_children():
		form.remove_child(child)
		child.queue_free()
	overlay.show()
	stamp_mark.visible = false
	logo.visible = screen in ["connect", "wait", "update", "settings"] and _preview_mode == ""
	_wait_dots = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# The clipboard slides in from the right with a little swing.
	_sheet_slide = 1.0
	var tween := create_tween()
	tween.tween_property(self, "_sheet_slide", 0.0, 0.42).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	play_sound("paper")

func show_connect(message: String) -> void:
	apply_quality()
	screen = "connect"
	_show_previews("")
	_clear_form()
	hud.hide()
	_title(form, "출입 신청서")
	_label(form, "빈칸을 채우고 도장을 찍으면 입장합니다.", 22, MUTED)
	var recent_box = VBoxContainer.new()
	recent_box.name = "RecentBox"
	recent_box.add_theme_constant_override("separation", 0)
	form.add_child(recent_box)
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	form.add_child(row)
	var host_input = _field(row, "서버 주소", address, 253)
	host_input.name = "AddressField"
	host_input.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var port_input = _field(row, "UDP 포트", port, 5)
	port_input.name = "PortField"
	port_input.custom_minimum_size.x = 96
	var fixed: bool = session.uses_public_server()
	row.visible = not fixed
	var update_port = func(): port_input.get_parent().visible = not ConnectHistory.is_websocket(host_input.text.strip_edges())
	host_input.text_changed.connect(func(_value): update_port.call())
	var key_stack = VBoxContainer.new()
	key_stack.add_theme_constant_override("separation", 0)
	form.add_child(key_stack)
	var key_caption = HBoxContainer.new()
	key_stack.add_child(key_caption)
	_label(key_caption, "방 키", 20, MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var reveal = UiKit.PenCheck.new()
	reveal.name = "KeyReveal"
	reveal.text = "보기"
	reveal.focus_mode = Control.FOCUS_NONE
	key_caption.add_child(reveal)
	var key_input = LineEdit.new()
	key_input.name = "KeyField"
	key_input.text = room
	# A whole connection line is pasted here, so this field holds more than a 64-character key:
	# "tiny-office.example.com:30820 " plus a 36-character key is already 66 characters.
	key_input.max_length = 384
	key_input.secret = true
	key_input.secret_character = "*"
	key_input.custom_minimum_size.y = 42
	key_input.placeholder_text = "받은 방 키나 접속 줄을 붙여 넣으세요"
	key_stack.add_child(key_input)
	reveal.toggled.connect(func(pressed: bool) -> void:
		key_input.secret = not pressed
		play_sound("check")
	)
	paste_hint = _label(form, "", 22, ACCENT)
	if not message.is_empty():
		_label(form, message, 22, UiKit.RED_INK)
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
	actions.add_theme_constant_override("separation", 14)
	form.add_child(actions)
	var enter = _button(actions, "입장", join)
	enter.name = "JoinButton"
	enter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var paste = _button(actions, "한 줄 붙여넣기", func(): _use_pasted(DisplayServer.clipboard_get(), host_input, port_input, key_input), false, UiKit.PEN)
	paste.name = "PasteButton"
	paste.font_size = 21
	paste.custom_minimum_size.x = 190
	paste.visible = not fixed
	if not fixed:
		_render_recent(recent_box, host_input, port_input, key_input)
		update_port.call()
	release_button = _button(form, "", session.show_release_update, false, UiKit.ORANGE.darkened(0.2))
	set_release_offer(str(session.release_offer.get("version", "")))
	var footer = HBoxContainer.new()
	form.add_child(footer)
	_link(footer, "설정", func(): show_settings("connect"))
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
	_label(head, "최근 출입 기록", 20, MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var forget = _link(head, "기록 지우기", func() -> void:
		if history != null:
			history.clear()
		show_connect("")
	, UiKit.RED_INK)
	forget.name = "ForgetHistory"
	forget.font_size = 20
	forget.focus_mode = Control.FOCUS_NONE
	var index := 0
	for entry in saved:
		var pick = _link(box, "→ " + _recent_text(entry), _use_entry.bind(entry, host_input, port_input, key_input))
		pick.name = "Recent%d" % index
		pick.focus_mode = Control.FOCUS_NONE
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
	_show_previews("")
	_clear_form()
	hud.hide()
	_title(form, "서버에 연결 중")
	_wait_dots = _label(form, "", 34, UiKit.RED_INK, "Display")
	_label(form, message, 24, MUTED)
	_button(form, "연결 취소", session.leave_room, false, UiKit.RED_INK)

func show_update(version: String, filename: String, required: bool, downloading: bool, directory: String, message := "", github_release := false) -> void:
	screen = "update"
	_show_previews("")
	_clear_form()
	hud.hide()
	_title(form, "업데이트 %s" % version)
	_label(form, filename, 22, MUTED)
	if not message.is_empty():
		_label(form, message, 22, UiKit.RED_INK)
	if downloading:
		_label(form, "서버에서 다운로드 중입니다.", 24, MUTED)
		_wait_dots = _label(form, "", 34, UiKit.RED_INK, "Display")
	elif directory.is_empty():
		var detail := "이 방에 참가하려면 업데이트가 필요합니다." if required else "이 방에서 새 버전을 받을 수 있습니다."
		if github_release:
			detail = "GitHub에서 새 버전을 받을 수 있습니다."
		_label(form, detail, 24, MUTED)
		_button(form, "업데이트 받기", session.download_update)
	else:
		_label(form, "검증한 설치 파일을 저장했습니다.", 24, MUTED)
		_button(form, "다운로드 폴더 열기", func(): OS.shell_open(ProjectSettings.globalize_path(directory)))
	if not required and not downloading and not github_release:
		_button(form, "현재 버전으로 참가", session.skip_update, false)
	_link(form, "돌아가기", session.dismiss_update)

func show_lobby(participants: int) -> void:
	var joined: bool = screen == "lobby" and participants == 2 and _previews.size() < 2
	screen = "lobby"
	_show_previews("lobby", participants)
	_clear_form()
	hud.hide()
	_title(form, "탐험 대기실")
	_label(form, "참가자 %d/2" % participants, 26, MUTED)
	for seat in 2:
		var row = HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		form.add_child(row)
		var dot = _label(row, "●", 26, UiKit.TEAL if seat == 0 else UiKit.ORANGE, "Display")
		dot.custom_minimum_size.x = 26
		var filled := seat < participants
		var text := "%dP · %s" % [seat + 1, "출근 완료" if filled else "빈자리"]
		_label(row, text, 28, INK if filled else Color(INK, 0.45))
	_label(form, "혼자 시작하거나 동료를 기다릴 수 있습니다.", 22, MUTED)
	_voice_question(participants)
	var start = _button(form, "탐험 시작", func(): session.request_expedition.rpc_id(1, session.expedition_id))
	start.font_size = 30
	start.custom_minimum_size.y = 68
	_link(form, "방 나가기", session.leave_room, UiKit.RED_INK)
	if joined:
		play_sound("join")

## Asked once, in the first lobby: headphones can talk hands-free, speakers default to holding T.
func _voice_question(participants: int) -> void:
	var voice = _voice()
	if voice == null or not voice.available or settings.voice_asked:
		return
	var note = UiKit.StickyNote.new()
	note.name = "VoiceQuestion"
	note.rotation = 0.015
	form.add_child(note)
	var box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	note.add_child(box)
	_label(box, "음성 대화 · 헤드폰이나 이어폰을 쓰나요?", 23, INK, "Display")
	var answers = HBoxContainer.new()
	answers.add_theme_constant_override("separation", 10)
	box.add_child(answers)
	var answer := func(mode: int, headphones: bool) -> void:
		settings.voice_mode = mode
		settings.voice_headphones = headphones
		settings.voice_asked = true
		settings.save()
		voice.apply_settings()
		show_lobby(participants)
	var yes = _button(answers, "네, 말하면 전송", answer.bind(2, true), true, UiKit.PEN)
	yes.name = "VoiceHeadphones"
	yes.font_size = 20
	yes.custom_minimum_size.y = 44
	var no = _button(answers, "스피커, %s 누르고 말하기" % settings.key_name(&"talk"), answer.bind(1, false), false, UiKit.PEN)
	no.name = "VoiceSpeakers"
	no.font_size = 20
	no.custom_minimum_size.y = 44
	var off = _link(box, "음성 대화 끄기", answer.bind(0, false), UiKit.RED_INK)
	off.name = "VoiceOff"

func show_result(seconds: int, retries: int) -> void:
	screen = "result"
	_show_previews("result", 2)
	_clear_form()
	hud.hide()
	var best: bool = settings.record(seconds)
	_title(form, "비상 정지 완료")
	_label(form, "업무 보고서", 22, MUTED)
	_label(form, "탐험 시간 %s · 청소기에 붙잡힌 횟수 %d" % [_time(seconds), retries], 28, UiKit.PEN)
	if best:
		_label(form, "새 최고 기록!", 30, UiKit.RED_INK, "Display")
	elif settings.best_seconds > 0:
		_label(form, "최고 기록 %s" % _time(settings.best_seconds), 24, MUTED)
	play_sound("finish")
	replay_status = _label(form, "", 24, MUTED)
	replay_button = _button(form, "다시 탐험하기", func(): session.request_expedition.rpc_id(1, session.expedition_id))
	_link(form, "방 나가기", session.leave_room, UiKit.RED_INK)
	stamp_mark.visible = true
	stamp_mark.slam()

func update_replay(ready: int, participants: int, own_ready: bool) -> void:
	replay_status.visible = participants > 1
	replay_status.text = "다시 탐험 %d/%d" % [ready, participants]
	replay_button.disabled = own_ready
	replay_button.text = "동료 기다리는 중" if own_ready else "다시 탐험하기"
	replay_button.queue_redraw()

func show_play() -> void:
	if screen != "play" and screen != "pause" and screen != "settings":
		slip.visible = false
		_keys_left = 22.0
		_last_chase = -1
		apply_quality()
		_start_blend(0.9)
		_pop("출근!")
	screen = "play"
	_show_previews("")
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
	_title(form, "잠깐 멈춤")
	_label(form, "탐험은 계속 진행됩니다.", 24, MUTED)
	_button(form, "돌아가기", func(): session.suppress_input = false; show_play())
	_button(form, "설정", func(): show_settings("pause"), false, UiKit.PEN)
	var voice = _voice()
	if voice != null and voice.available:
		var checks = HBoxContainer.new()
		checks.add_theme_constant_override("separation", 24)
		form.add_child(checks)
		var mic = UiKit.PenCheck.new()
		mic.name = "MuteMic"
		mic.text = "내 마이크 끄기 (%s)" % settings.key_name(&"mute_mic")
		mic.button_pressed = voice.mic_muted
		checks.add_child(mic)
		mic.toggled.connect(func(on: bool) -> void:
			voice.set_mic_muted(on)
			play_sound("check")
		)
		var mate = UiKit.PenCheck.new()
		mate.name = "MuteCoworker"
		mate.text = "동료 음소거"
		mate.button_pressed = voice.coworker_muted
		checks.add_child(mate)
		mate.toggled.connect(func(on: bool) -> void:
			voice.coworker_muted = on
			play_sound("check")
		)
	_link(form, "방 나가기", session.leave_room, UiKit.RED_INK)

func show_settings(back: String, page := "general") -> void:
	_settings_back = back
	screen = "settings" if back == "connect" else "pause"
	_clear_form()
	hud.hide()
	_title(form, "환경 설정")
	var tabs = HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 12)
	form.add_child(tabs)
	for tab in [["general", "기본"], ["controls", "조작"], ["voice", "음성"]]:
		var stamp = _button(tabs, tab[1], func() -> void: show_settings(back, tab[0]), tab[0] == page, UiKit.PEN)
		stamp.name = "Tab" + tab[0].capitalize()
		stamp.font_size = 22
		stamp.custom_minimum_size = Vector2(110, 46)
	match page:
		"voice":
			_voice_settings()
		"controls":
			_controls_settings()
		_:
			_general_settings()
	_button(form, "저장하고 돌아가기", func() -> void:
		settings.save()
		if _settings_back == "pause":
			show_pause(true)
		else:
			show_connect("")
	)

func _general_settings() -> void:
	_slider_row("시야각", 60.0, 95.0, 1.0, settings.fov, func(value):
		settings.fov = value
		camera.fov = value
	, func(value): return "%d°" % int(value))
	_slider_row("음량", 0.0, 1.0, 0.05, settings.volume, func(value):
		settings.volume = value
		settings.apply_system()
	, func(value): return "%d%%" % int(round(value * 100.0)))
	_device_row("OutputDevice", "출력 장치", AudioServer.get_output_device_list(), settings.output_device, func(device: String) -> void:
		settings.output_device = device
		settings.apply_system()
		if _voice() != null:
			# Echo cancellation measures the new device's delay.
			_voice().apply_settings()
	)
	var full = UiKit.PenCheck.new()
	full.text = "전체 화면"
	full.custom_minimum_size.x = 150
	full.button_pressed = settings.fullscreen
	form.add_child(full)
	full.toggled.connect(func(on: bool) -> void:
		settings.fullscreen = on
		settings.apply_system()
		play_sound("check")
	)
	var grade = HBoxContainer.new()
	grade.add_theme_constant_override("separation", 12)
	form.add_child(grade)
	_label(grade, "그래픽", 24, INK).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var stamps: Array = []
	for level in 3:
		var stamp = _button(grade, ["낮음", "보통", "높음"][level], func() -> void:
			settings.quality = level
			apply_quality()
			for i in stamps.size():
				stamps[i].solid = i == level
				stamps[i].queue_redraw()
		, level == settings.quality, UiKit.PEN)
		stamp.name = "Quality%d" % level
		stamp.font_size = 22
		stamp.custom_minimum_size = Vector2(96, 48)
		stamps.append(stamp)

## The controls page: the mouse, then every key as a keycap. Click a key, press the new one.
func _controls_settings() -> void:
	_slider_row("마우스 감도", 0.3, 2.5, 0.05, settings.sensitivity, func(value): settings.sensitivity = value, func(value): return "%.2f배" % value)
	var grid = GridContainer.new()
	grid.name = "KeyGrid"
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 0)
	form.add_child(grid)
	for action in Settings.ACTIONS:
		var caption = _label(grid, action[1], 22, INK)
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var cap = UiKit.KeyButton.new()
		cap.name = "Key_" + String(action[0])
		cap.key = settings.key_name(action[0])
		grid.add_child(cap)
		_wire_sounds(cap)
		cap.pressed.connect(func() -> void:
			var again: bool = _rebinding == action[0]
			if _rebind_button != null and is_instance_valid(_rebind_button):
				_rebind_button.listening = false
			_rebinding = &"" if again else action[0]
			_rebind_button = null if again else cap
			cap.listening = not again
		)
	# The last row has a free half: the mouse inversion sits there.
	var invert = UiKit.PenCheck.new()
	invert.text = "마우스 상하 반전"
	invert.button_pressed = settings.invert_y
	invert.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grid.add_child(invert)
	grid.add_child(Control.new())
	invert.toggled.connect(func(on: bool) -> void:
		settings.invert_y = on
		play_sound("check")
	)
	var foot = HBoxContainer.new()
	form.add_child(foot)
	var hint = _label(foot, "키를 누른 뒤 새 키를 누르세요 · Esc 취소", 20, MUTED)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var reset = _link(foot, "기본값으로", func() -> void:
		settings.keys = Settings.default_keys()
		settings.apply_keys()
		_refresh_keys()
		show_settings(_settings_back, "controls")
	, UiKit.RED_INK)
	reset.name = "ResetKeys"

## Takes the next key press for the action being rebound, before the game sees it.
func _input(event: InputEvent) -> void:
	if _rebinding == &"" or not event is InputEventKey or not event.pressed or event.echo:
		return
	get_viewport().set_input_as_handled()
	var physical: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	if physical != KEY_ESCAPE and not physical in Settings.RESERVED_KEYS:
		settings.bind_key(_rebinding, physical)
		_refresh_keys()
		play_sound("check")
		show_settings(_settings_back, "controls")
		return
	if _rebind_button != null and is_instance_valid(_rebind_button):
		_rebind_button.listening = false
	_rebinding = &""
	_rebind_button = null

## Every place that shows a key reads it from the bindings.
func _refresh_keys() -> void:
	var move := " ".join([settings.key_name(&"forward"), settings.key_name(&"left"), settings.key_name(&"back"), settings.key_name(&"right")])
	if key_strip != null:
		key_strip.keys = [[move, "이동"], [settings.key_name(&"jump"), "점프"], [settings.key_name(&"interact"), "조작"], [settings.key_name(&"camera"), "시점"], ["Esc", "메뉴"]]
		key_strip.queue_redraw()
	if intercom != null:
		intercom.talk_key = settings.key_name(&"talk")
		intercom.mute_key = settings.key_name(&"mute_mic")
	if _marker != null:
		_marker.get_node("Letter").text = settings.key_name(&"interact")

func _voice():
	return session.get("voice") if session != null else null

## The voice page: how to talk, speakers or headphones, the microphone meter and the coworker's
## volume. The microphone stays open while this page is up so the meter shows the real level.
func _voice_settings() -> void:
	var voice = _voice()
	if voice == null or not voice.available:
		_label(form, "이 컴퓨터에서는 음성 대화를 쓸 수 없습니다.", 24, MUTED)
		return
	var modes = HBoxContainer.new()
	modes.add_theme_constant_override("separation", 10)
	form.add_child(modes)
	var stamps: Array = []
	for choice in [[0, "끄기"], [1, "%s 누르고 말하기" % settings.key_name(&"talk")], [2, "자동 감지"]]:
		var stamp = _button(modes, choice[1], func() -> void:
			settings.voice_mode = choice[0]
			voice.apply_settings()
			for i in stamps.size():
				stamps[i].solid = i == choice[0]
				stamps[i].queue_redraw()
		, settings.voice_mode == choice[0], UiKit.PEN)
		stamp.name = "VoiceMode%d" % choice[0]
		stamp.font_size = 20
		stamp.custom_minimum_size = Vector2(0, 44)
		stamps.append(stamp)
	var headphones = UiKit.PenCheck.new()
	headphones.name = "Headphones"
	headphones.text = "헤드폰·이어폰 사용 (끄면 스피커 소리를 지움)"
	headphones.button_pressed = settings.voice_headphones
	form.add_child(headphones)
	headphones.toggled.connect(func(on: bool) -> void:
		settings.voice_headphones = on
		voice.apply_settings()
		play_sound("check")
	)
	var meter_row = HBoxContainer.new()
	meter_row.add_theme_constant_override("separation", 18)
	form.add_child(meter_row)
	var meter = UiKit.VuMeter.new()
	meter.name = "MicMeter"
	meter_row.add_child(meter)
	var side = VBoxContainer.new()
	side.add_theme_constant_override("separation", 6)
	meter_row.add_child(side)
	var auto = UiKit.PenCheck.new()
	auto.name = "AutoSensitivity"
	auto.text = "자동 감도"
	auto.button_pressed = settings.voice_auto
	side.add_child(auto)
	var hint = _label(side, "", 20, MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 150
	var slider = UiKit.RulerSlider.new()
	slider.name = "Sensitivity"
	slider.min_value = 0.005
	slider.max_value = 0.3
	slider.step = 0.005
	slider.value = settings.voice_threshold
	slider.custom_minimum_size.x = 150
	side.add_child(slider)
	var refresh := func() -> void:
		slider.visible = not settings.voice_auto
		hint.text = "주변 소음에 맞춤" if settings.voice_auto else "표시를 넘으면 전송"
	refresh.call()
	auto.toggled.connect(func(on: bool) -> void:
		settings.voice_auto = on
		refresh.call()
		play_sound("check")
	)
	slider.value_changed.connect(func(next: float) -> void: settings.voice_threshold = next)
	slider.drag_ended.connect(func(_changed: bool) -> void: play_sound("click"))
	# view.tick feeds the meter the live microphone level until the page goes away.
	_live_meter = meter
	_slider_row("동료 목소리", 0.0, 2.0, 0.05, settings.voice_volume, func(value):
		settings.voice_volume = value
		voice.apply_settings()
	, func(value): return "%d%%" % int(round(value * 100.0)))
	_device_row("InputDevice", "마이크", AudioServer.get_input_device_list(), settings.input_device, func(device: String) -> void:
		settings.input_device = device
		voice.apply_settings()
	)
	voice.monitor(true)

## A device picker: arrows step through what the system offers; the name sits on a paper label.
func _device_row(row_name: String, caption: String, devices: PackedStringArray, current: String, apply: Callable) -> void:
	var names := Array(devices)
	if not "Default" in names:
		names.push_front("Default")
	var row = HBoxContainer.new()
	row.name = row_name
	row.add_theme_constant_override("separation", 8)
	form.add_child(row)
	var head = _label(row, caption, 24, INK)
	head.custom_minimum_size.x = 112
	var shown = _label(row, "", 20, UiKit.PEN)
	shown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shown.clip_text = true
	shown.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	shown.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var at := [maxi(0, names.find(current))]
	var describe := func() -> void:
		var name: String = names[at[0]]
		shown.text = "시스템 기본" if name == "Default" else name
		shown.tooltip_text = shown.text
	describe.call()
	if not current in names:
		# Saved but unplugged: say so instead of pretending the default was chosen.
		shown.text = current + " (연결 안 됨)"
	for step in [-1, 1]:
		var arrow = _button(row, "◀" if step < 0 else "▶", func() -> void:
			at[0] = posmod(at[0] + step, names.size())
			describe.call()
			apply.call(names[at[0]])
		, false, UiKit.PEN)
		arrow.name = "Previous" if step < 0 else "Next"
		arrow.font_size = 18
		arrow.custom_minimum_size = Vector2(52, 44)
		if step < 0:
			row.move_child(arrow, 1)

func _slider_row(caption: String, low: float, high: float, step: float, value: float, apply: Callable, describe: Callable) -> void:
	var head = HBoxContainer.new()
	form.add_child(head)
	_label(head, caption, 24, INK).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var readout = _label(head, describe.call(value), 24, UiKit.PEN)
	var slider = UiKit.RulerSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.value = value
	form.add_child(slider)
	slider.value_changed.connect(func(next: float) -> void:
		apply.call(next)
		readout.text = describe.call(next)
	)
	slider.drag_ended.connect(func(_changed: bool) -> void: play_sound("click"))

## Applies the graphics quality to the office lights and the viewport. The compatibility
## renderer has none of these effects, so it is left alone there.
func apply_quality() -> void:
	if session == null or session.office == null or not session.office.is_inside_tree():
		return
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		return
	var level: int = settings.quality
	var viewport := get_viewport()
	viewport.msaa_3d = Viewport.MSAA_4X if level == 2 else Viewport.MSAA_DISABLED
	viewport.scaling_3d_scale = 0.75 if level == 0 else 1.0
	RenderingServer.directional_shadow_atlas_set_size([1024, 2048, 4096][level], true)
	RenderingServer.directional_soft_shadow_filter_set_quality([RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM][level])
	for node in session.office.find_children("*", "WorldEnvironment", true, false):
		var environment: Environment = node.environment
		if environment == null:
			continue
		environment.sdfgi_enabled = level == 2
		environment.ssil_enabled = level == 2
		environment.ssao_enabled = level >= 1
		environment.glow_enabled = level >= 1
		# Without bounced light from SDFGI the room needs more flat ambient light.
		environment.ambient_light_energy = [0.75, 0.6, 0.35][level]

## Short notification over the play area.
func notify(text: String) -> void:
	if slip == null:
		return
	slip.pop(text)
	play_sound("tape")
	if text.contains("붙잡혔") or text.contains("떨어졌"):
		_shake = maxf(_shake, 0.5)
		_flash_wipe()
		_start_blend(0.5)

func play_sound(cue: String) -> void:
	if audio != null:
		audio.play(cue)

func tick(delta: float) -> void:
	_menu_time += delta
	_shake = maxf(0.0, _shake - delta * 1.8)
	_marker_time += delta
	if sheet != null:
		sheet.offset_left = -sheet.custom_minimum_size.x - 64 + _sheet_slide * 720.0
		sheet.offset_right = -64 + _sheet_slide * 720.0
		sheet.rotation = deg_to_rad(-1.2) + _sheet_slide * 0.12
		stamp_mark.position = sheet.position + Vector2(sheet.size.x - 190, 26)
	if _wait_dots != null and is_instance_valid(_wait_dots):
		_wait_dots.text = "●".repeat(1 + int(_menu_time * 3.0) % 3)
	if vignette != null:
		var pulse := 0.75 + 0.25 * sin(_menu_time * 7.0) if _vignette_target > 0.4 else 1.0
		var material: ShaderMaterial = vignette.material
		var now: float = material.get_shader_parameter("intensity")
		material.set_shader_parameter("intensity", lerpf(now, _vignette_target * pulse, minf(1.0, delta * 6.0)))
	_update_voice()
	if screen == "play" or screen == "pause":
		_keys_left = maxf(0.0, _keys_left - delta)
		var show_keys := _keys_left > 0.0 or Input.is_key_pressed(KEY_TAB)
		key_strip.modulate.a = move_toward(key_strip.modulate.a, 1.0 if show_keys else 0.0, delta * 4.0)
		_update_world_markers(delta)
		return
	_hide_world_markers()
	_update_previews(delta)
	_menu_camera(delta)

func _update_voice() -> void:
	var voice = _voice()
	if _live_meter != null and is_instance_valid(_live_meter) and voice != null:
		_live_meter.level = voice.level
		_live_meter.threshold = voice.threshold()
		_live_meter.show_threshold = settings.voice_mode == 2
	if intercom == null:
		return
	intercom.visible = voice != null and voice.joined and screen in ["play", "lobby", "result"]
	if not intercom.visible:
		return
	# Bottom right during a run; bottom left in the menus, clear of the clipboard.
	var left: bool = screen != "play"
	intercom.anchor_left = 0.0 if left else 1.0
	intercom.anchor_right = intercom.anchor_left
	intercom.offset_left = 34.0 if left else -296.0
	intercom.offset_right = intercom.offset_left + 262.0
	if intercom.muted != voice.mic_muted:
		play_sound("check")
	intercom.mode = voice.mode()
	intercom.muted = voice.mic_muted
	intercom.sending = voice.talking
	intercom.level = voice.level
	intercom.coworker = voice.remote_talking and not voice.coworker_muted
	var slot: int = int(session.get("slot")) if session.get("slot") != null else 0
	intercom.mate_color = UiKit.ORANGE if slot == 0 else UiKit.TEAL

func _menu_camera(delta: float) -> void:
	if camera == null or not camera.is_inside_tree():
		return
	var at: Vector3
	var look: Vector3
	match _preview_mode:
		"lobby":
			var sway := sin(_menu_time * 0.4) * 0.05
			at = Vector3(-1.30 + sway, 0.12, 0.30)
			look = Vector3(-1.75, 0.05, -0.45)
		"result":
			var sway := sin(_menu_time * 0.4) * 0.05
			at = Vector3(2.24 + sway, 1.0, 0.36)
			look = Vector3(2.02, 0.93, -0.5)
		_:
			var t := _menu_time * 0.06
			at = Vector3(0.3 + cos(t) * 2.3, 1.25 + sin(t * 0.7) * 0.12, 0.2 + sin(t) * 1.75)
			look = Vector3(0.45, 0.42, 0.0)
	camera.global_transform = _blended(Transform3D(Basis(), at).looking_at(look), delta)

## Remembers where the camera is now so the next shots glide there instead of cutting.
func _start_blend(seconds: float) -> void:
	if camera == null or not camera.is_inside_tree():
		return
	_blend_from = camera.global_transform
	_blend_t = 0.0
	_blend_len = seconds

func _blended(target: Transform3D, delta: float) -> Transform3D:
	if _blend_t >= 1.0:
		return target
	_blend_t = minf(1.0, _blend_t + delta / _blend_len)
	var k := _blend_t * _blend_t * (3.0 - 2.0 * _blend_t)
	var from := Quaternion(_blend_from.basis.orthonormalized())
	var to := Quaternion(target.basis.orthonormalized())
	return Transform3D(Basis(from.slerp(to, k)), _blend_from.origin.lerp(target.origin, k))

## A big stamped word that slams onto the middle of the screen, then fades.
func _pop(text: String) -> void:
	_pop_word.text = text
	_pop_word.visible = true
	_pop_word.modulate.a = 1.0
	_pop_word.scale = Vector2(2.4, 2.4)
	_pop_word.rotation = -0.2
	var tween := _pop_word.create_tween()
	tween.tween_property(_pop_word, "scale", Vector2.ONE, 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(_pop_word, "rotation", -0.06, 0.32)
	tween.tween_callback(func() -> void:
		play_sound("stamp")
		_shake = maxf(_shake, 0.35)
	)
	tween.tween_interval(0.7)
	tween.tween_property(_pop_word, "modulate:a", 0.0, 0.35)
	tween.tween_callback(func() -> void: _pop_word.visible = false)

## An ink blink over the screen while the runner is put back.
func _flash_wipe() -> void:
	_wipe.modulate.a = 0.9
	var tween := _wipe.create_tween()
	tween.tween_property(_wipe, "modulate:a", 0.0, 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)

func _build_hud() -> void:
	hud = Control.new()
	root.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vignette = ColorRect.new()
	var shader := Shader.new()
	shader.code = VIGNETTE_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("intensity", 0.0)
	vignette.material = material
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(vignette)
	vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The task list: a sticky note in the top-left corner.
	var card = UiKit.StickyNote.new()
	card.name = "HudCard"
	hud.add_child(card)
	card.position = Vector2(30, 24)
	card.rotation = -0.03
	card.custom_minimum_size.x = 330
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 2)
	card.add_child(content)
	stage_label = _label(content, "", 22, Color(INK, 0.6))
	objective = _label(content, "", 23, INK, "Display")
	objective.custom_minimum_size.x = 300
	checklist = UiKit.Checklist.new()
	checklist.on_check = func() -> void: play_sound("check")
	content.add_child(checklist)
	coworker_label = _label(content, "", 22, UiKit.ORANGE.darkened(0.25))
	# Punch clock in the top-right corner.
	punch_clock = UiKit.PunchClock.new()
	hud.add_child(punch_clock)
	punch_clock.anchor_left = 1.0
	punch_clock.anchor_right = 1.0
	punch_clock.offset_left = -190
	punch_clock.offset_right = -30
	punch_clock.offset_top = 26
	punch_clock.offset_bottom = 92
	punch_clock.rotation = 0.02
	hazard = UiKit.HazardTape.new()
	hazard.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(hazard)
	hazard.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	slip = UiKit.Slip.new()
	slip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slip.visible = false
	hud.add_child(slip)
	slip.anchor_right = 1.0
	slip.offset_top = 70
	slip.offset_bottom = 230
	key_prompt = UiKit.KeyPrompt.new()
	key_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(key_prompt)
	key_prompt.anchor_left = 0.5
	key_prompt.anchor_right = 0.5
	key_prompt.anchor_top = 0.62
	key_prompt.anchor_bottom = 0.62
	key_prompt.offset_left = -300
	key_prompt.offset_right = 300
	key_prompt.offset_top = -40
	key_prompt.offset_bottom = 40
	pointer = UiKit.Pointer.new()
	pointer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pointer.visible = false
	hud.add_child(pointer)
	pointer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The current hint, on a strip of paper taped to the bottom of the screen.
	guidance = UiKit.Strip.new()
	guidance.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(guidance)
	guidance.anchor_left = 0.5
	guidance.anchor_right = 0.5
	guidance.anchor_top = 1.0
	guidance.anchor_bottom = 1.0
	guidance.grow_horizontal = Control.GROW_DIRECTION_BOTH
	guidance.grow_vertical = Control.GROW_DIRECTION_BEGIN
	guidance.offset_bottom = -26
	guidance.rotation = 0.008
	current_help = _label(guidance, "", 28, INK)
	current_help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key_strip = UiKit.KeyStrip.new()
	key_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(key_strip)
	key_strip.anchor_top = 1.0
	key_strip.anchor_bottom = 1.0
	key_strip.offset_left = 34
	key_strip.offset_top = -190
	key_strip.offset_bottom = -106
	key_strip.modulate.a = 0.0
	_pop_word = _label(hud, "", 120, UiKit.HAZARD, "Display")
	_pop_word.add_theme_color_override("font_outline_color", INK)
	_pop_word.add_theme_constant_override("outline_size", 26)
	_pop_word.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	_pop_word.add_theme_constant_override("shadow_offset_x", 6)
	_pop_word.add_theme_constant_override("shadow_offset_y", 8)
	_pop_word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pop_word.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pop_word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pop_word.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_pop_word.offset_left = -360
	_pop_word.offset_right = 360
	_pop_word.offset_top = -170
	_pop_word.offset_bottom = -10
	_pop_word.pivot_offset = Vector2(360, 80)
	_pop_word.visible = false
	_wipe = ColorRect.new()
	_wipe.color = INK.darkened(0.4)
	_wipe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe.modulate.a = 0.0
	hud.add_child(_wipe)
	_wipe.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _build_world_markers() -> void:
	var display: Font = root.theme.get_font("font", "Display")
	# Name badge over the coworker.
	_nametag = Label3D.new()
	_nametag.text = "동료"
	_nametag.font = display
	_nametag.font_size = 72
	_nametag.pixel_size = 0.00045
	_nametag.outline_size = 22
	_nametag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_nametag.no_depth_test = true
	_nametag.render_priority = 10
	_nametag.visible = false
	session.add_child(_nametag)
	_voice_waves = _nametag.duplicate()
	_voice_waves.name = "VoiceWaves"
	_voice_waves.text = ")))"
	session.add_child(_voice_waves)
	# A keycap that floats over whatever can be used right now.
	_marker = Node3D.new()
	_marker.visible = false
	session.add_child(_marker)
	var cap := MeshInstance3D.new()
	var cap_mesh := BoxMesh.new()
	cap_mesh.size = Vector3(0.07, 0.07, 0.024)
	cap.mesh = cap_mesh
	cap.material_override = _marker_material(Color("#f3f1ea"))
	_marker.add_child(cap)
	var skirt := MeshInstance3D.new()
	var skirt_mesh := BoxMesh.new()
	skirt_mesh.size = Vector3(0.076, 0.076, 0.014)
	skirt.mesh = skirt_mesh
	skirt.position = Vector3(0, -0.006, -0.012)
	skirt.material_override = _marker_material(Color("#5b636b"))
	_marker.add_child(skirt)
	var letter := Label3D.new()
	letter.name = "Letter"
	letter.text = "E"
	letter.font = display
	letter.font_size = 96
	letter.pixel_size = 0.00045
	letter.modulate = INK
	letter.outline_size = 0
	letter.no_depth_test = true
	letter.render_priority = 12
	letter.position = Vector3(0, 0, 0.0125)
	_marker.add_child(letter)
	# A small arrow over the next goal while nothing is in reach.
	_goal = Node3D.new()
	_goal.visible = false
	session.add_child(_goal)
	var arrow := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.022
	cone.bottom_radius = 0.0
	cone.height = 0.04
	cone.radial_segments = 4
	arrow.mesh = cone
	arrow.material_override = _marker_material(Color("#ffb347"))
	_goal.add_child(arrow)

func _marker_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true
	material.render_priority = 11
	return material

var _prompt_at := Vector3.ZERO
var _goal_at := Vector3.ZERO

func _hide_world_markers() -> void:
	if _marker != null:
		_marker.visible = false
		_goal.visible = false
		_nametag.visible = false
		_voice_waves.visible = false
		pointer.visible = false

func _update_world_markers(delta: float) -> void:
	var bob := sin(_marker_time * 4.0) * 0.008
	_marker.visible = _prompt_at != Vector3.ZERO and screen == "play"
	if _marker.visible:
		_marker.position = _prompt_at + Vector3.UP * (0.09 + bob)
		_marker.look_at(camera.global_position, Vector3.UP, true)
		var press := clampf(sin(_marker_time * 5.0) * 3.0, 0.0, 1.0)
		_marker.scale = Vector3.ONE * (1.0 - press * 0.08)
	_goal.visible = _goal_at != Vector3.ZERO and not _marker.visible and screen == "play"
	if _goal.visible:
		_goal.position = _goal_at + Vector3.UP * (0.12 + bob * 1.5)
		_goal.rotation.y += delta * 2.0
	var remote_visible: bool = session.get("remote_visible") == true and session.get("playing") == true
	var slot: int = int(session.get("slot")) if session.get("slot") != null else 0
	var mate_color := UiKit.ORANGE if slot == 0 else UiKit.TEAL
	_nametag.visible = remote_visible
	_voice_waves.visible = false
	pointer.visible = false
	if not remote_visible:
		return
	var mate: Vector3 = session.get("remote_position")
	_nametag.position = mate + Vector3.UP * 0.17
	_nametag.modulate = mate_color
	_nametag.outline_modulate = Color(0.08, 0.08, 0.08, 0.9)
	# Sound waves beside the badge while the coworker talks.
	var voice = _voice()
	var speaking: bool = voice != null and voice.remote_talking and not voice.coworker_muted
	_voice_waves.visible = speaking
	if speaking:
		var beat := 1.0 + absf(sin(_marker_time * 9.0)) * 0.25
		_voice_waves.position = _nametag.position + camera.global_basis.x * 0.07 + Vector3.UP * 0.004
		_voice_waves.scale = Vector3(beat, beat, beat)
		_voice_waves.modulate = mate_color
		_voice_waves.outline_modulate = _nametag.outline_modulate
	var head := mate + Vector3.UP * 0.1
	var view_size := hud.size
	var on_screen := false
	var spot := Vector2.ZERO
	if not camera.is_position_behind(head):
		spot = camera.unproject_position(head)
		on_screen = Rect2(Vector2(40, 40), view_size - Vector2(80, 80)).has_point(spot)
	if on_screen:
		return
	var center := view_size / 2.0
	var direction := spot - center
	if camera.is_position_behind(head):
		var local := camera.global_transform.affine_inverse() * head
		direction = Vector2(local.x, -local.y).normalized() * 100.0
		if direction.length() < 0.01:
			direction = Vector2(0, 100)
	var bounds := center - Vector2(70, 70)
	var scale := minf(bounds.x / maxf(absf(direction.x), 0.001), bounds.y / maxf(absf(direction.y), 0.001))
	pointer.target = center + direction * scale
	pointer.angle = direction.angle()
	pointer.color = mate_color
	pointer.visible = true

func _prompt_target(prompt: String) -> Vector3:
	if prompt.is_empty():
		return Vector3.ZERO
	if prompt.contains("서랍"):
		return Run.Office.DRAWER_HANDLE
	if prompt.contains("집게 챙기기"):
		return Run.Office.CLIP
	if prompt.contains("판자를 홈에"):
		return Run.Office.BOARD_NOTCH
	if prompt.contains("판자"):
		return Run.Office.BOARD_HANDLE
	if prompt.contains("받침대"):
		return Run.Office.TRAY_HANDLE
	if prompt.contains("버튼"):
		return Run.Office.STOP_BUTTON
	return Vector3.ZERO

## Preview workers stand in the menus: on the box in the lobby, cheering on the shelf after.
func _show_previews(mode: String, count := 0) -> void:
	if mode != _preview_mode and screen != "play":
		_start_blend(1.1)
	if mode != _preview_mode or count != _previews.size():
		var keep := _previews.size()
		if mode != _preview_mode:
			for runner in _previews:
				runner.queue_free()
			_previews.clear()
			keep = 0
		while _previews.size() > count:
			_previews.pop_back().queue_free()
		while _previews.size() < count:
			var slot := _previews.size()
			var runner = Runner.new()
			runner.configure(slot, true)
			session.add_child(runner)
			if mode == "lobby":
				runner.place_at(Run.Office.START + Vector3(-0.15, 0.0, -0.10 + slot * 0.12))
				if slot >= keep and keep > 0:
					# A coworker who just joined drops in from above.
					runner.place_at(Run.Office.START + Vector3(-0.15, 0.35, 0.02))
			else:
				runner.place_at(Vector3(2.02, 0.875, -0.1 + slot * 0.2))
			runner.last_y = runner.position.y
			_previews.append(runner)
	_preview_mode = mode

func _update_previews(delta: float) -> void:
	if _previews.is_empty():
		return
	_preview_jump += delta
	for i in _previews.size():
		var runner = _previews[i]
		var hop := false
		if _preview_mode == "result":
			hop = fmod(_preview_jump + i * 0.55, 1.3) < delta
		runner.move_input(Vector2.ZERO, hop, delta)
		runner.animate_runner(Vector2.ZERO, delta, true)
		var to_camera: Vector3 = camera.global_position - runner.global_position
		runner.body_visual.rotation.y = atan2(-to_camera.x, -to_camera.z)

func _time(seconds: int) -> String:
	return "%02d:%02d" % [floori(seconds / 60.0), seconds % 60]

func update_expedition(progress: Dictionary, at: Vector3, seconds: int, prompt: String, coworker: String, first_person: bool) -> void:
	punch_clock.set_time(_time(seconds))
	objective.text = "선반 위 비상 정지 버튼에 도착"
	var below_desk := at.x < Run.Office.DESK_START or at.y < Run.Office.DESK_TOP - 0.012
	var on_shelf := Run.on_shelf(at)
	var on_quiet_path := at.x > Run.Office.DESK_END and at.z < 0.0
	stage_label.text = "책상 체크포인트"
	stage_label.add_theme_color_override("font_color", Color(INK, 0.6))
	match progress.chase:
		Run.Chase.ARMED:
			stage_label.text = "주의 · 금속판에 오르면 추격 시작"
			stage_label.add_theme_color_override("font_color", UiKit.RED_INK)
		Run.Chase.WARNING:
			stage_label.text = "청소기가 켜집니다! · 높은 선반으로"
			stage_label.add_theme_color_override("font_color", UiKit.RED_INK)
		Run.Chase.PURSUING:
			stage_label.text = "추격 중 · 높은 선반으로!"
			stage_label.add_theme_color_override("font_color", UiKit.RED_INK)
	if below_desk:
		stage_label.text = "책상 아래"
	elif on_shelf:
		stage_label.text = "비상 정지 선반"
	elif on_quiet_path:
		stage_label.text = "초록 판자 길"
	coworker_label.text = coworker
	coworker_label.visible = not coworker.is_empty()
	var path_open: bool = progress.fixed or progress.tray
	checklist.set_items([
		["서랍 열기", progress.drawer],
		["책상 위 체크포인트", progress.checkpoint],
		["길 열기 · 판자나 받침대", path_open],
		["선반에서 비상 정지", false],
	])
	# The chase: hazard tape, a red pulse at the edges and a jolt when it starts.
	var chase: int = progress.chase
	if chase != _last_chase:
		if chase == Run.Chase.WARNING:
			_shake = maxf(_shake, 0.6)
			play_sound("tape")
		_last_chase = chase
	match chase:
		Run.Chase.WARNING:
			hazard.show_text("청소기 출동!")
			_vignette_target = 0.35
		Run.Chase.PURSUING:
			hazard.show_text("추격 중! 높은 선반으로")
			_vignette_target = 0.55
		_:
			hazard.hide_tape()
			_vignette_target = 0.0
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
		current_help.text = "클릭하면 시점 조작을 다시 켭니다."
	elif not prompt.is_empty():
		current_help.text = prompt
	elif below_desk or not progress.checkpoint:
		current_help.text = "열린 서랍을 밟고 책상 위로 올라가세요." if progress.drawer else "책 더미를 밟고 올라가 서랍 손잡이에 다가가세요."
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
	# A prompt goes to the keycap under the crosshair; the strip keeps the general hint.
	var acting := not prompt.is_empty() and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	# Prompts are written with the default E; show the key this player actually uses.
	var shown := prompt
	if shown.begins_with("E  "):
		shown = settings.key_name(&"interact") + shown.substr(1)
	key_prompt.set_prompt(shown if acting else "")
	guidance.visible = not acting
	_prompt_at = _prompt_target(prompt) if acting else Vector3.ZERO
	_goal_at = Vector3.ZERO
	if not progress.drawer:
		_goal_at = Run.Office.DRAWER_HANDLE
	elif not progress.checkpoint:
		_goal_at = Run.Office.CHECKPOINT
	elif path_open and not on_shelf:
		_goal_at = Run.Office.STOP_BUTTON
	key_strip.first_person = first_person
	key_strip.queue_redraw()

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
	if _shake > 0.0:
		var amount := _shake * _shake * 0.02
		proposed += orientation * Vector3(randf_range(-amount, amount), randf_range(-amount, amount), 0.0)
	camera.fov = settings.fov
	camera.global_transform = _blended(Transform3D(orientation, proposed), delta)
