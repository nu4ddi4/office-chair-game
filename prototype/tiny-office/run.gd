extends RefCounted

const Office = preload("res://office.gd")
const DROP_HEIGHT := -0.22
const WARNING_SECONDS := 1.30
const CLEANER_SPEED := 0.76
const REACH := 0.18
const DRAWER_REACH := 0.27
const CLIP_AVAILABLE := -1
const CLIP_USED := -2

enum Chase { DORMANT, ARMED, WARNING, PURSUING, STOPPED }
enum Action { NONE, DRAWER, CLIP, TURN_BOARD, FIX_BOARD, TRAY, WAIT_TEAM, STOP }

const PROMPTS := {
	Action.DRAWER: "E  서랍 당기기",
	Action.CLIP: "E  집게 챙기기 · 선택",
	Action.TURN_BOARD: "E  판자 돌리기",
	Action.FIX_BOARD: "E  판자를 홈에 고정하기",
	Action.TRAY: "E  금속 받침대 내리기 · 큰 소리",
	Action.WAIT_TEAM: "동료가 선반에 올라오면 버튼을 누를 수 있습니다.",
	Action.STOP: "E  비상 정지 버튼 누르기",
}

var progress := {
	"drawer": false,
	"checkpoint": false,
	"turned": false,
	"fixed": false,
	"tray": false,
	"clip": CLIP_AVAILABLE,
	"chase": Chase.DORMANT,
	"cleaner_x": Office.CHASE_START,
	"retries": 0,
}
var warning_left := 0.0

static func on_shelf(at: Vector3) -> bool:
	return at.x >= Office.SHELF_START and at.x <= 2.42 and at.y >= 0.865 and absf(at.z) <= 0.60

static func all_on_shelf(bodies: Array, active: Array, grounded: Array) -> bool:
	for i in range(active.size()):
		if active[i] and not (grounded[i] and on_shelf(bodies[i])):
			return false
	return active.has(true)

static func action_at(at: Vector3, status: Dictionary, team_ready: bool) -> Action:
	if not status.drawer and (at + Vector3.UP * 0.065).distance_to(Office.DRAWER_HANDLE) <= DRAWER_REACH:
		return Action.DRAWER
	if at.distance_to(Office.STOP_BUTTON) <= REACH and on_shelf(at):
		return Action.STOP if team_ready else Action.WAIT_TEAM
	if not status.checkpoint:
		return Action.NONE
	if status.clip == CLIP_AVAILABLE and at.distance_to(Office.CLIP) <= REACH:
		return Action.CLIP
	if not status.fixed:
		if not status.turned and at.distance_to(Office.BOARD_HANDLE) <= REACH:
			return Action.TURN_BOARD
		if status.turned and at.distance_to(Office.BOARD_NOTCH) <= REACH:
			return Action.FIX_BOARD
	if not status.tray and at.distance_to(Office.TRAY_HANDLE) <= REACH:
		return Action.TRAY
	return Action.NONE

func interact(seat: int, at: Vector3, team_ready: bool) -> Action:
	var action := action_at(at, progress, team_ready)
	match action:
		Action.DRAWER:
			progress.drawer = true
		Action.CLIP:
			progress.clip = seat
		Action.TURN_BOARD:
			progress.turned = true
			if progress.clip == seat:
				progress.fixed = true
				progress.clip = CLIP_USED
		Action.FIX_BOARD:
			progress.fixed = true
			if progress.clip == seat:
				progress.clip = CLIP_USED
		Action.TRAY:
			progress.tray = true
			progress.chase = Chase.ARMED
	return action

func tick(delta: float, bodies: Array, active: Array, grounded: Array) -> bool:
	var entered_tray := false
	var team_clear := true
	for i in range(active.size()):
		var at: Vector3 = bodies[i]
		if not active[i]:
			continue
		if grounded[i] and _on_tray(at):
			entered_tray = true
		if not grounded[i] or _in_metal_lane(at):
			team_clear = false
		if grounded[i] and at.x >= Office.DESK_START and at.x <= Office.DESK_END \
				and absf(at.z) <= Office.DESK_WIDTH / 2.0 and absf(at.y - Office.DESK_TOP) <= 0.012:
			progress.checkpoint = true

	if team_clear and progress.chase in [Chase.WARNING, Chase.PURSUING, Chase.STOPPED]:
		progress.chase = Chase.ARMED
		progress.cleaner_x = Office.CHASE_START
		warning_left = 0.0
	elif progress.chase == Chase.ARMED and entered_tray:
		progress.chase = Chase.WARNING
		warning_left = WARNING_SECONDS
	elif progress.chase == Chase.WARNING:
		warning_left -= delta
		if warning_left <= 0.0:
			progress.chase = Chase.PURSUING
	elif progress.chase == Chase.PURSUING:
		progress.cleaner_x += delta * CLEANER_SPEED
		for i in range(active.size()):
			var at: Vector3 = bodies[i]
			if active[i] and _in_metal_lane(at) and absf(at.x - progress.cleaner_x) <= 0.105:
				_reset_route()
				return true
		if progress.cleaner_x >= Office.CHASE_END:
			progress.chase = Chase.STOPPED
	return false

static func _in_metal_lane(at: Vector3) -> bool:
	return (at.x > Office.DESK_END and at.x < Office.SHELF_START
		and at.y >= 0.39 and absf(at.z - Office.LOUD_Z) <= 0.18)

static func _on_tray(at: Vector3) -> bool:
	return (at.x >= 0.37 and at.x <= Office.TRAY_END
		and absf(at.z - Office.LOUD_Z) <= Office.TRAY_WIDTH / 2.0
		and absf(at.y - Office.tray_height(at.x)) <= 0.025)

func _reset_route() -> void:
	progress.turned = false
	progress.fixed = false
	progress.tray = false
	progress.clip = CLIP_AVAILABLE
	progress.chase = Chase.DORMANT
	progress.cleaner_x = Office.CHASE_START
	progress.retries += 1

func release_clip(seat: int) -> void:
	if progress.clip == seat:
		progress.clip = CLIP_AVAILABLE

static func apply_layout(office: Node3D, status: Dictionary) -> void:
	office.apply_layout(status.drawer, status.turned, status.fixed, status.tray,
		status.clip == CLIP_AVAILABLE, status.chase in [Chase.ARMED, Chase.WARNING, Chase.PURSUING],
		status.chase in [Chase.WARNING, Chase.PURSUING], status.cleaner_x)
