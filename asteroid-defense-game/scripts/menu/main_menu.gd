extends Node
## Attach to the root of Menu.tscn. Assign references in the Inspector.

@export_group("Pages")
@export var main_page: Control
@export var controls_page: Control
@export var settings_page: Control
@export var credits_page: Control

@export_group("Main buttons")
@export var play_button: BaseButton
@export var controls_button: BaseButton
@export var settings_button: BaseButton
@export var credits_button: BaseButton
@export var exit_button: BaseButton

@export_group("Back buttons")
@export var controls_back: BaseButton
@export var settings_back: BaseButton
@export var credits_back: BaseButton

@export_group("Scene transition")
@export_file("*.tscn") var game_scene_path: String = "res://level/test_level.tscn"
@export var fade_rect: ColorRect
@export_range(0.05, 3.0, 0.05) var scene_fade_duration: float = 0.8
@export_range(0.05, 1.0, 0.05) var page_fade_duration: float = 0.2

@export_group("Music")
@export var music_player: AudioStreamPlayer

var _active_page: Control
var _busy: bool = true
var _leaving_menu: bool = false
var _music_base_db: float = 0.0

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if not _validate_references():
		return

	for page in [main_page, controls_page, settings_page, credits_page]:
		page.hide()
		page.modulate.a = 1.0
	main_page.show()
	_active_page = main_page

	play_button.pressed.connect(_on_play_pressed)
	controls_button.pressed.connect(_show_page.bind(controls_page))
	settings_button.pressed.connect(_show_page.bind(settings_page))
	credits_button.pressed.connect(_show_page.bind(credits_page))
	exit_button.pressed.connect(_on_exit_pressed)
	controls_back.pressed.connect(_show_page.bind(main_page))
	settings_back.pressed.connect(_show_page.bind(main_page))
	credits_back.pressed.connect(_show_page.bind(main_page))

	fade_rect.color = Color.BLACK
	fade_rect.modulate.a = 1.0
	fade_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	fade_rect.show()

	if music_player != null:
		_music_base_db = music_player.volume_db
		music_player.finished.connect(_on_music_finished)
		if music_player.stream != null:
			music_player.volume_db = -60.0
			music_player.play()

	await _fade_from_black()
	_busy = false

func _validate_references() -> bool:
	var references: Dictionary = {
		"main_page": main_page,
		"controls_page": controls_page,
		"settings_page": settings_page,
		"credits_page": credits_page,
		"play_button": play_button,
		"controls_button": controls_button,
		"settings_button": settings_button,
		"credits_button": credits_button,
		"exit_button": exit_button,
		"controls_back": controls_back,
		"settings_back": settings_back,
		"credits_back": credits_back,
		"fade_rect": fade_rect
	}
	var valid := true
	for key in references:
		if references[key] == null:
			push_error("Main menu: assign '%s' in the Inspector." % key)
			valid = false
	if not valid and fade_rect != null:
		fade_rect.hide()
	return valid

func _show_page(target: Control) -> void:
	if _busy or target == _active_page:
		return
	_busy = true
	if _active_page == settings_page and settings_page.has_method("save_settings"):
		settings_page.call("save_settings")

	var previous := _active_page
	var out_tween := create_tween()
	out_tween.tween_property(previous, "modulate:a", 0.0, page_fade_duration)
	await out_tween.finished
	previous.hide()
	previous.modulate.a = 1.0

	target.modulate.a = 0.0
	target.show()
	_active_page = target
	var in_tween := create_tween()
	in_tween.tween_property(target, "modulate:a", 1.0, page_fade_duration)
	await in_tween.finished
	_busy = false

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and not _busy and _active_page != main_page:
		get_viewport().set_input_as_handled()
		_show_page(main_page)

func _fade_from_black() -> void:
	var tween := create_tween().set_parallel(true)
	tween.tween_property(fade_rect, "modulate:a", 0.0, scene_fade_duration)
	if music_player != null and music_player.playing:
		tween.tween_property(music_player, "volume_db", _music_base_db, scene_fade_duration)
	await tween.finished
	fade_rect.hide()
	fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE

func _fade_to_black() -> void:
	fade_rect.modulate.a = 0.0
	fade_rect.show()
	fade_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	var tween := create_tween().set_parallel(true)
	tween.tween_property(fade_rect, "modulate:a", 1.0, scene_fade_duration)
	if music_player != null and music_player.playing:
		tween.tween_property(music_player, "volume_db", -60.0, scene_fade_duration)
	await tween.finished

func _on_play_pressed() -> void:
	if _busy:
		return
	if game_scene_path.is_empty() or not ResourceLoader.exists(game_scene_path, "PackedScene"):
		push_error("Main menu: game scene not found: %s" % game_scene_path)
		return
	_busy = true
	_leaving_menu = true
	await _fade_to_black()
	var result := get_tree().change_scene_to_file(game_scene_path)
	if result != OK:
		push_error("Main menu: unable to change scene (%s)." % result)
		_leaving_menu = false
		if music_player != null and music_player.stream != null and not music_player.playing:
			music_player.play()
		await _fade_from_black()
		_busy = false

func _on_exit_pressed() -> void:
	if _busy:
		return
	_busy = true
	_leaving_menu = true
	await _fade_to_black()
	get_tree().quit()

func _on_music_finished() -> void:
	if not _leaving_menu and music_player != null and music_player.stream != null:
		music_player.play()
