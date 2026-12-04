extends Node3D

const START := Vector3(-1.52, 0.005, 0.0)
const DESK_TOP := 0.43
const DESK_CENTER_X := -0.035
const DESK_LENGTH := 0.77
const DESK_WIDTH := 1.18
const DESK_START := DESK_CENTER_X - DESK_LENGTH / 2.0
const DESK_END := DESK_CENTER_X + DESK_LENGTH / 2.0
const CHECKPOINT := Vector3(-0.22, 0.435, 0.0)
const DRAWER_OPEN := Vector3(-0.52, 0.295, 0.0)
const DRAWER_CLOSED := Vector3(-0.347, 0.295, 0.0)
const DRAWER_GRIP := Vector3(-0.135, 0.018, 0.0)
const DRAWER_HANDLE := DRAWER_CLOSED + DRAWER_GRIP
const BOARD_HANDLE := Vector3(-0.14, 0.43, -0.18)
const BOARD_NOTCH := Vector3(0.25, 0.43, -0.38)
const TRAY_HANDLE := Vector3(0.22, 0.43, 0.38)
const CLIP := Vector3(-0.20, 0.43, 0.38)
const STOP_BUTTON := Vector3(2.25, 0.87, 0.0)
const QUIET_Z := -0.38
const LOUD_Z := 0.38
const SHELF_START := 1.79
const TRAY_START := 0.32
const TRAY_END := 1.26
const TRAY_WIDTH := 0.33
const TRAY_RISE := 0.17
const CHASE_START := 0.12
const CHASE_END := SHELF_START + 0.04

const WOOD := Color("#bf895a")
const GREEN := Color("#89cabe")
const METAL := Color("#b1c2cc")
const RED := Color("#df4e46")

var drawer: StaticBody3D
var drawer_handle: MeshInstance3D
var tray_warning: MeshInstance3D
var bridge: StaticBody3D
var ramp: StaticBody3D
var board: MeshInstance3D
var tray: MeshInstance3D
var clip: MeshInstance3D
var cleaner: MeshInstance3D

func build(graphics: bool) -> void:
	_platform(-1.45, 0.0, 0.0, 1.34, 1.12, Color("#827a69"), graphics)
	_platform(-1.13, 0.105, 0.0, 0.27, 0.41, WOOD, graphics)
	_platform(-0.82, 0.22, 0.0, 0.32, 0.40, WOOD, graphics)
	_platform(DESK_CENTER_X, DESK_TOP, 0.0, DESK_LENGTH, DESK_WIDTH, WOOD, graphics)

	drawer = _solid(DRAWER_CLOSED, Vector3(0.27, 0.07, 0.36), WOOD.lightened(0.27), graphics)
	bridge = _platform(0.64, 0.43, QUIET_Z, 0.61, 0.29, GREEN, graphics)
	var angle := atan2(TRAY_RISE, TRAY_END - TRAY_START)
	var length := Vector2(TRAY_END - TRAY_START, TRAY_RISE).length()
	ramp = _solid(Vector3((TRAY_START + TRAY_END) / 2, 0.515, LOUD_Z), Vector3(length, 0.045, TRAY_WIDTH), METAL, graphics)
	ramp.rotation.z = angle
	ramp.position -= ramp.basis.y * 0.0225

	_platform(1.025, 0.43, QUIET_Z, 0.20, 0.31, GREEN, graphics)
	_platform(1.225, 0.54, QUIET_Z, 0.22, 0.31, GREEN, graphics)
	_platform(1.43, 0.65, QUIET_Z, 0.24, 0.31, GREEN, graphics)
	_platform(1.655, 0.76, QUIET_Z, 0.27, 0.31, GREEN, graphics)
	_platform(1.335, 0.60, LOUD_Z, 0.18, 0.34, METAL, graphics)
	_platform(1.46, 0.72, LOUD_Z, 0.24, 0.34, METAL, graphics)
	_platform(1.665, 0.82, LOUD_Z, 0.24, 0.34, METAL, graphics)
	_platform(2.105, 0.87, 0.0, 0.63, 1.20, WOOD, graphics)

	if graphics:
		drawer_handle = _box(drawer, DRAWER_GRIP, Vector3(0.025, 0.034, 0.18), METAL)
		_box(self, BOARD_HANDLE + Vector3.UP * 0.026, Vector3(0.06, 0.052, 0.08), GREEN)
		_box(self, BOARD_NOTCH + Vector3(0, 0.01, -0.11), Vector3(0.10, 0.02, 0.032), WOOD.darkened(0.45))
		_box(self, BOARD_NOTCH + Vector3(0, 0.01, 0.11), Vector3(0.10, 0.02, 0.032), WOOD.darkened(0.45))
		var lamp_at := TRAY_HANDLE + Vector3(0, 0.04, 0.10)
		_box(self, lamp_at - Vector3.UP * 0.014, Vector3(0.055, 0.030, 0.052), Color("#364b4c"))
		tray_warning = _box(self, lamp_at, Vector3(0.045, 0.022, 0.045), Color("#ffad45"))
		var lamp_material: StandardMaterial3D = tray_warning.material_override
		lamp_material.emission_enabled = true
		lamp_material.emission = Color("#ff7733")
		board = _box(self, Vector3(0.18, 0.458, -0.25), Vector3(0.045, 0.045, 0.61), GREEN)
		tray = _box(self, Vector3(0.25, 0.485, LOUD_Z), Vector3(0.080, 0.11, 0.33), METAL)
		clip = _box(self, CLIP + Vector3.UP * 0.017, Vector3(0.046, 0.034, 0.06), Color("#e6c15c"))
		_box(self, Vector3(-0.18, 0.432, 0), Vector3(0.25, 0.004, 0.24), GREEN)
		_box(self, Vector3(2.36, 0.995, 0), Vector3(0.084, 0.25, 0.34), Color("#364b4c"))
		_box(self, Vector3(2.30, 1.04, 0), Vector3(0.06, 0.15, 0.22), RED)
		_box(self, Vector3(2.415, 0.41, 0), Vector3(0.06, 0.82, 1.18), WOOD.darkened(0.2))
		cleaner = _box(self, Vector3.ZERO, Vector3(0.16, 0.14, 0.27), RED)
		_box(cleaner, Vector3(0.06, 0.045, 0), Vector3(0.062, 0.08, 0.14), Color("#ffc47a"))
		_build_lighting()
	apply_layout(false, false, false, false, true, false, false, CHASE_START)

func apply_layout(drawer_open: bool, board_turned: bool, board_fixed: bool, tray_down: bool, clip_available: bool, tray_armed: bool, chasing: bool, chase_x: float) -> void:
	drawer.position = DRAWER_OPEN if drawer_open else DRAWER_CLOSED
	drawer.collision_layer = int(drawer_open)
	bridge.collision_layer = int(board_fixed)
	ramp.collision_layer = int(tray_down)
	if board == null:
		return
	bridge.visible = board_fixed
	ramp.visible = tray_down
	board.visible = not board_fixed
	board.rotation.y = PI / 2.0 if board_turned else 0.0
	board.position = Vector3(0.28, 0.475, QUIET_Z) if board_turned else Vector3(0.18, 0.458, -0.25)
	tray.visible = not tray_down
	tray_warning.visible = tray_armed
	clip.visible = clip_available
	cleaner.visible = chasing
	var height := tray_height(chase_x)
	if chase_x >= 1.36:
		height = 0.72 if chase_x < 1.56 else 0.82
	cleaner.position = Vector3(chase_x, height + 0.07, LOUD_Z)

static func tray_height(x: float) -> float:
	return 0.43 + TRAY_RISE * clampf((x - TRAY_START) / (TRAY_END - TRAY_START), 0.0, 1.0)

func _platform(x: float, top: float, z: float, length: float, width: float, color: Color, graphics: bool) -> StaticBody3D:
	return _solid(Vector3(x, top - 0.035, z), Vector3(length, 0.07, width), color, graphics)

func _solid(at: Vector3, size: Vector3, color: Color, graphics: bool) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = at
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collider.shape = shape
	body.add_child(collider)
	add_child(body)
	if graphics:
		_box(body, Vector3.ZERO, size, color)
	return body

func _box(parent: Node3D, at: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	var visual := MeshInstance3D.new()
	visual.mesh = box
	visual.material_override = material
	visual.position = at
	parent.add_child(visual)
	return visual

func _build_lighting() -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-57, -30, 0)
	light.light_energy = 1.15
	light.shadow_enabled = true
	add_child(light)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color("#435b59")
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.ambient_light_color = Color("#e3e9dc")
	world.environment.ambient_light_energy = 0.7
	add_child(world)
