extends SceneTree

## Headless checks for the connect screen's saved rooms and one-line paste parsing.

const History = preload("res://connect_history.gd")
const SCREEN_HEIGHT = 720
const KEY_A = "0123456789abcdef0123456789abcdef"
const KEY_B = "fedcba9876543210fedcba9876543210"
const KEY_C = "abcdef0123456789-abcdef_01234567"
## A 36-character key, the length "openssl rand -hex 18" prints.
const KEY_D = "0123456789abcdef0123456789abcdef0123"

var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_test_parse()
	_test_store()
	await _test_screen()
	if failures == 0:
		print("CONNECT_HISTORY_TEST passed")
		quit(0)
		return
	printerr("CONNECT_HISTORY_TEST failed %d check(s)" % failures)
	quit(1)

func _check(condition: bool, label: String) -> void:
	if condition:
		return
	failures += 1
	printerr("CONNECT_HISTORY_TEST " + label)

func _test_parse() -> void:
	var cases := [
		["1.2.3.4:30820 %s" % KEY_A, {"address": "1.2.3.4", "port": 30820, "key": KEY_A}],
		["1.2.3.4 30820 %s" % KEY_A, {"address": "1.2.3.4", "port": 30820, "key": KEY_A}],
		["tiny-office.example.com:30820\n%s" % KEY_A, {"address": "tiny-office.example.com", "port": 30820, "key": KEY_A}],
		["  1.2.3.4:30820\t%s\t\n" % KEY_A, {"address": "1.2.3.4", "port": 30820, "key": KEY_A}],
		["1.2.3.4,30820,%s" % KEY_A, {"address": "1.2.3.4", "port": 30820, "key": KEY_A}],
		["tinyoffice://1.2.3.4:30820 %s" % KEY_A, {"address": "1.2.3.4", "port": 30820, "key": KEY_A}],
		["address=10.0.0.5 port=30821 key=abcdefghij123456", {"address": "10.0.0.5", "port": 30821, "key": "abcdefghij123456"}],
		["10.0.0.5:30821", {"address": "10.0.0.5", "port": 30821}],
		["[::1]:30820 %s" % KEY_A, {"address": "::1", "port": 30820, "key": KEY_A}],
		["1.2.3.4:70000", {"address": "1.2.3.4"}],
		["abcdefghij123456", {"key": "abcdefghij123456"}],
		["", {}],
	]
	for entry in cases:
		var parsed := History.parse(entry[0])
		_check(parsed == entry[1], "parse %s -> %s (expected %s)" % [JSON.stringify(entry[0]), JSON.stringify(parsed), JSON.stringify(entry[1])])
	_check(History.parse("1.2.3.4:30820 %s" % KEY_A)["port"] is int, "port parses as int")
	_check(History.is_complete(History.parse("1.2.3.4:30820 %s" % KEY_A)), "complete line recognised")
	_check(not History.is_complete(History.parse("1.2.3.4:30820")), "line without key is incomplete")
	_check(History.looks_like_key(KEY_A) and not History.looks_like_key("short"), "key shape check")

func _test_store() -> void:
	var store := History.new("user://connect-history-unit.cfg")
	store.clear()
	_check(store.entries().is_empty(), "cleared store is empty")
	_check(store.remember("127.0.0.1", 30820, KEY_A), "first room saved")
	_check(store.latest() == {"address": "127.0.0.1", "port": 30820, "key": KEY_A}, "latest room is the saved one")
	store.remember("10.0.0.2", 30821, KEY_B)
	store.remember("office.example.com", 30822, KEY_C)
	_check(store.entries().size() == 3, "three rooms kept")
	_check(store.entries()[0]["address"] == "office.example.com", "newest room is first")
	store.remember("127.0.0.1", 30820, KEY_A)
	_check(store.entries().size() == 3 and store.entries()[0]["key"] == KEY_A, "reused room moves to the front")
	store.remember("172.16.0.9", 30823, KEY_B)
	_check(store.entries().size() == 3, "fourth room respects the cap")
	_check(not store.entries().any(func(item): return item["address"] == "10.0.0.2"), "oldest room dropped")
	_check(not store.remember("", 30820, KEY_A), "empty address rejected")
	_check(not store.remember("127.0.0.1", 0, KEY_A), "invalid port rejected")
	_check(store.entries().size() == 3, "rejected rooms leave the list alone")
	var reloaded := History.new("user://connect-history-unit.cfg")
	_check(reloaded.entries() == store.entries(), "saved rooms survive a reload")
	# The room key is a secret two workers share, like the server's own configuration, so the
	# file is not left readable by everyone on the machine.
	if OS.get_name() != "Windows":
		var mode := FileAccess.get_unix_permissions(ProjectSettings.globalize_path(store.path))
		_check((mode & 63) == 0, "the saved rooms are readable only by their owner (mode %d)" % mode)
	var broken := FileAccess.open("user://connect-history-broken.cfg", FileAccess.WRITE)
	broken.store_string("this is not a config file\n")
	broken.close()
	_check(History.new("user://connect-history-broken.cfg").entries().is_empty(), "damaged file is ignored")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://connect-history-broken.cfg"))
	store.clear()

func _test_screen() -> void:
	var seed := History.new()
	seed.clear()
	seed.remember("127.0.0.1", 30820, KEY_A)
	seed.remember("10.0.0.2", 30821, KEY_B)
	seed.remember("office.example.com", 30822, KEY_C)
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	await process_frame
	var host: LineEdit = game.view.find_child("AddressField", true, false)
	var port: LineEdit = game.view.find_child("PortField", true, false)
	var key: LineEdit = game.view.find_child("KeyField", true, false)
	_check(host != null and port != null and key != null, "connect fields exist")
	if host == null or port == null or key == null:
		game.queue_free()
		seed.clear()
		return
	_check(host.text == "office.example.com", "last room prefills the address (%s)" % host.text)
	_check(port.text == "30822", "last room prefills the port (%s)" % port.text)
	_check(key.text == KEY_C, "last room prefills the key")
	_check(key.secret, "key stays hidden by default")
	var box: VBoxContainer = game.view.find_child("RecentBox", true, false)
	_check(box != null and box.get_child_count() == 4, "three recent rooms plus the heading")
	var reveal: CheckButton = game.view.find_child("KeyReveal", true, false)
	_check(reveal != null, "reveal toggle exists")
	if reveal != null:
		reveal.button_pressed = true
		_check(not key.secret, "reveal toggle shows the key")
		reveal.button_pressed = false
		_check(key.secret, "reveal toggle hides the key again")
	var second: Button = game.view.find_child("Recent1", true, false)
	_check(second != null, "second recent room button exists")
	if second != null:
		second.pressed.emit()
		_check(host.text == "10.0.0.2" and port.text == "30821" and key.text == KEY_B, "recent room button fills every field")
	var pasted: bool = game.view._use_pasted("10.9.8.7:30999 %s" % KEY_A, host, port, key)
	_check(pasted and host.text == "10.9.8.7" and port.text == "30999" and key.text == KEY_A, "one-line paste fills every field")
	_check(game.view.paste_hint.text == "붙여넣은 접속 정보로 채웠습니다.", "paste reports success")
	_check(not game.view._use_pasted("", host, port, key), "empty paste changes nothing")
	# A whole line pasted into the room key field wins over the values still sitting in the
	# address and port fields, which is the flow the README describes.
	host.text = "127.0.0.1"
	port.text = "30820"
	key.text = "10.9.8.7:30999 %s" % KEY_A
	var values: Dictionary = game.view._connection_values(host.text, port.text, key.text)
	_check(values == {"address": "10.9.8.7", "port": "30999", "key": KEY_A}, "a pasted line in the key field wins (%s)" % JSON.stringify(values))
	# "tiny-office.example.com:30820 " plus a room key is longer than the old 64-character
	# limit, so the key field has to hold more than a bare key.
	var long_line := "tiny-office.example.com:30820 %s" % KEY_D
	_check(long_line.length() > 64, "the documented line is longer than the old limit (%d)" % long_line.length())
	_check(key.max_length >= long_line.length(), "the key field holds a whole connection line (%d)" % key.max_length)
	key.text = long_line
	_check(key.text == long_line, "the key field keeps every character of a pasted line")
	values = game.view._connection_values(host.text, port.text, key.text)
	_check(values == {"address": "tiny-office.example.com", "port": "30820", "key": KEY_D}, "a long pasted line keeps its whole key (%s)" % JSON.stringify(values))
	# A key on its own leaves the address and port fields in charge.
	host.text = "10.1.1.1"
	port.text = "30821"
	key.text = KEY_B
	values = game.view._connection_values(host.text, port.text, key.text)
	_check(values == {"address": "10.1.1.1", "port": "30821", "key": KEY_B}, "a key alone uses the address and port fields (%s)" % JSON.stringify(values))
	var sheet: PanelContainer = game.view.sheet
	var needed: float = sheet.get_combined_minimum_size().y + sheet.offset_top
	_check(needed <= SCREEN_HEIGHT, "connect sheet fits the window (%.0f/%.0f)" % [needed, SCREEN_HEIGHT])
	print("CONNECT_HISTORY_TEST sheet_height=%.0f" % needed)
	var attempts: int = game.client_history.entries().size()
	game.connect_room("127.0.0.1", 1, KEY_A)
	game.leave_room()
	_check(game.client_history.entries().size() == attempts, "an unanswered attempt is not saved")
	game.queue_free()
	seed.clear()
