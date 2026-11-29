extends CanvasLayer
## Reusable settings overlay. Instance it, listen to `closed`.

signal closed

# setting key -> [slider name, value label name, slider scale, label format]
const SLIDERS := {
	"mouse_sensitivity": ["SensSlider", "SensValue", 1000.0, "%.1f"],
	"fov": ["FovSlider", "FovValue", 1.0, "%d°"],
	"master_volume": ["MasterSlider", "MasterValue", 100.0, "%d%%"],
	"music_volume": ["MusicSlider", "MusicValue", 100.0, "%d%%"],
	"sfx_volume": ["SfxSlider", "SfxValue", 100.0, "%d%%"],
}

@onready var _fullscreen: CheckButton = %FullscreenCheck
@onready var _vsync: CheckButton = %VsyncCheck

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for key in SLIDERS:
		var cfg: Array = SLIDERS[key]
		var slider := get_node("%" + cfg[0]) as HSlider
		var label := get_node("%" + cfg[1]) as Label
		slider.value_changed.connect(func(v: float) -> void:
			label.text = cfg[3] % v
			SaveManager.set_setting(key, v / cfg[2]))
	_fullscreen.toggled.connect(func(on: bool) -> void: SaveManager.set_setting("fullscreen", on))
	_vsync.toggled.connect(func(on: bool) -> void: SaveManager.set_setting("vsync", on))
	%ResetBtn.pressed.connect(_reset)
	%BackBtn.pressed.connect(close)
	_refresh()
	%BackBtn.grab_focus()

func _refresh() -> void:
	var s: Dictionary = SaveManager.data.settings
	for key in SLIDERS:
		var cfg: Array = SLIDERS[key]
		var slider := get_node("%" + cfg[0]) as HSlider
		slider.set_value_no_signal(s[key] * cfg[2])
		(get_node("%" + cfg[1]) as Label).text = cfg[3] % slider.value
	_fullscreen.set_pressed_no_signal(s.fullscreen)
	_vsync.set_pressed_no_signal(s.vsync)

func _reset() -> void:
	SaveManager.reset_settings()
	_refresh()

func close() -> void:
	SaveManager.save()
	closed.emit()
	queue_free()

func _unhandled_input(e: InputEvent) -> void:
	if e.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()
