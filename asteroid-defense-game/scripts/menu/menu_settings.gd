extends Control
## Attach to SettingsPage. All values are applied immediately.

const CONFIG_PATH: String = "user://menu_settings.cfg"

@export var master_slider: HSlider
@export var music_slider: HSlider
@export var sfx_slider: HSlider
@export var fullscreen_check: BaseButton
@export var master_bus: StringName = &"Master"
@export var music_bus: StringName = &"Music"
@export var sfx_bus: StringName = &"SFX"

var _config := ConfigFile.new()
var _save_timer: Timer

func _ready() -> void:
	var result := _config.load(CONFIG_PATH)
	if result != OK and result != ERR_FILE_NOT_FOUND:
		push_warning("Menu settings: failed to load configuration (%s)." % result)

	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 0.4
	_save_timer.timeout.connect(save_settings)
	add_child(_save_timer)

	_setup_slider(master_slider, master_bus, "master")
	_setup_slider(music_slider, music_bus, "music")
	_setup_slider(sfx_slider, sfx_bus, "sfx")

	if fullscreen_check != null:
		var fullscreen: bool = bool(_config.get_value(
			"display", "fullscreen",
			DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		))
		fullscreen_check.set_pressed_no_signal(fullscreen)
		if OS.has_feature("web"):
			fullscreen_check.disabled = true
		elif _config.has_section_key("display", "fullscreen"):
			_apply_fullscreen(fullscreen)
		fullscreen_check.toggled.connect(_on_fullscreen_toggled)

func _setup_slider(slider: HSlider, bus_name: StringName, key: String) -> void:
	if slider == null:
		return
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 1.0
	var bus_index: int = AudioServer.get_bus_index(bus_name)
	if bus_index < 0:
		slider.editable = false
		push_warning("Menu settings: missing audio bus '%s'." % bus_name)
		return

	var initial: float = db_to_linear(AudioServer.get_bus_volume_db(bus_index)) * 100.0
	if AudioServer.is_bus_mute(bus_index):
		initial = 0.0
	var value: float = clampf(float(_config.get_value("audio", key, initial)), 0.0, 100.0)
	slider.set_value_no_signal(value)
	_apply_volume(value, bus_name)
	slider.value_changed.connect(_on_volume_changed.bind(bus_name, key))

func _apply_volume(value: float, bus_name: StringName) -> void:
	var bus_index: int = AudioServer.get_bus_index(bus_name)
	if bus_index < 0:
		return
	AudioServer.set_bus_mute(bus_index, value <= 0.0)
	AudioServer.set_bus_volume_db(bus_index, linear_to_db(maxf(value / 100.0, 0.0001)))

func _on_volume_changed(value: float, bus_name: StringName, key: String) -> void:
	_apply_volume(value, bus_name)
	_config.set_value("audio", key, value)
	_save_timer.start()

func _apply_fullscreen(enabled: bool) -> void:
	if OS.has_feature("web"):
		return
	if enabled:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN \
			or DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)

func _on_fullscreen_toggled(enabled: bool) -> void:
	_apply_fullscreen(enabled)
	_config.set_value("display", "fullscreen", enabled)
	_save_timer.start()

func save_settings() -> void:
	if _save_timer != null:
		_save_timer.stop()
	var result := _config.save(CONFIG_PATH)
	if result != OK:
		push_warning("Menu settings: failed to save configuration (%s)." % result)

func _exit_tree() -> void:
	if _save_timer != null and not _save_timer.is_stopped():
		save_settings()
