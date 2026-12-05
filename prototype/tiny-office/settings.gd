extends RefCounted

## Player preferences kept on this computer only. The server never reads them.

const PATH := "user://settings.cfg"

var sensitivity := 1.0
var invert_y := false
var fov := 74.0
var volume := 0.8
var fullscreen := false
## Graphics quality: 0 low, 1 medium, 2 high. Until the player picks one, it follows the GPU.
var quality := default_quality()
var best_seconds := 0
## Voice chat: 0 off, 1 push-to-talk (T), 2 automatic voice detection.
var voice_mode := 1
## Headphones need no echo cancellation; with speakers the coworker's voice is removed from the mic.
var voice_headphones := false
## Voice detection follows the room's noise when automatic, otherwise this microphone level.
var voice_auto := true
var voice_threshold := 0.05
## The coworker's voice volume, 0..2.
var voice_volume := 1.0
## Whether the first-time voice question has been answered.
var voice_asked := false

static func default_quality() -> int:
	match RenderingServer.get_video_adapter_type():
		RenderingDevice.DEVICE_TYPE_DISCRETE_GPU:
			return 2
		RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU:
			return 1
	return 0

func load_saved() -> void:
	var file := ConfigFile.new()
	if file.load(PATH) != OK:
		return
	sensitivity = clampf(float(file.get_value("controls", "sensitivity", sensitivity)), 0.3, 2.5)
	invert_y = bool(file.get_value("controls", "invert_y", invert_y))
	fov = clampf(float(file.get_value("video", "fov", fov)), 60.0, 95.0)
	fullscreen = bool(file.get_value("video", "fullscreen", fullscreen))
	quality = clampi(int(file.get_value("video", "quality", quality)), 0, 2)
	volume = clampf(float(file.get_value("audio", "volume", volume)), 0.0, 1.0)
	best_seconds = maxi(0, int(file.get_value("records", "best_seconds", 0)))
	voice_mode = clampi(int(file.get_value("voice", "mode", voice_mode)), 0, 2)
	voice_headphones = bool(file.get_value("voice", "headphones", voice_headphones))
	voice_auto = bool(file.get_value("voice", "auto_sensitivity", voice_auto))
	voice_threshold = clampf(float(file.get_value("voice", "threshold", voice_threshold)), 0.005, 0.3)
	voice_volume = clampf(float(file.get_value("voice", "volume", voice_volume)), 0.0, 2.0)
	voice_asked = bool(file.get_value("voice", "asked", voice_asked))

func save() -> void:
	var file := ConfigFile.new()
	file.set_value("controls", "sensitivity", sensitivity)
	file.set_value("controls", "invert_y", invert_y)
	file.set_value("video", "fov", fov)
	file.set_value("video", "fullscreen", fullscreen)
	file.set_value("video", "quality", quality)
	file.set_value("audio", "volume", volume)
	file.set_value("records", "best_seconds", best_seconds)
	file.set_value("voice", "mode", voice_mode)
	file.set_value("voice", "headphones", voice_headphones)
	file.set_value("voice", "auto_sensitivity", voice_auto)
	file.set_value("voice", "threshold", voice_threshold)
	file.set_value("voice", "volume", voice_volume)
	file.set_value("voice", "asked", voice_asked)
	file.save(PATH)

## Applies everything that does not need a camera: volume and window mode.
func apply_system() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.0001)))
	AudioServer.set_bus_mute(0, volume <= 0.001)
	if DisplayServer.get_name() == "headless":
		return
	var mode := DisplayServer.window_get_mode()
	var wanted := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	if (mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN) != fullscreen:
		DisplayServer.window_set_mode(wanted)

## Records a finished run; returns true when it beats the saved best time.
func record(seconds: int) -> bool:
	if seconds <= 0:
		return false
	var beaten := best_seconds == 0 or seconds < best_seconds
	if beaten:
		best_seconds = seconds
		save()
	return beaten
