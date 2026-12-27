extends Node

const HealthComponent = preload("res://scripts/other/health_component.gd")

signal health_changed(target: StringName, hp: int, max_hp: int)
signal mission_ended(result: StringName, reason: StringName)

enum State { RUNNING, INTERMISSION, FINALE, WIN, LOSE }

# Higher value wins when several defeat events occur together.
const DEFEAT_PRIORITY := {
	&"ship_destroyed": 1,
	&"deserter_eliminated": 2,
	&"moon_collision": 2,
	&"sun_collision": 2,
	&"earth_destroyed": 3,
	&"solar_catastrophe": 4,
}

@export_group("Scene References")
@export var ship: CharacterBody3D
@export var earth: StaticBody3D
@export var moon: AnimatableBody3D
@export var sun: StaticBody3D
@export var ship_health: HealthComponent
@export var earth_health: HealthComponent

@export_group("Debug")
@export var enable_debug_keys := false
@export_range(1, 1000, 1) var debug_damage := 15

var state: State = State.RUNNING
var defeat_reason: StringName = &""
var _pending_reason: StringName = &""
var _initialized := false


func _ready() -> void:
	if not is_instance_valid(ship) or not is_instance_valid(earth) \
			or not is_instance_valid(moon) or not is_instance_valid(sun) \
			or not is_instance_valid(ship_health) or not is_instance_valid(earth_health):
		push_error("MissionController: assign all six scene references.")
		return
	if not ship.has_signal("body_collided") or not ship.has_method("lock_controls"):
		push_error("MissionController: Ship needs ship_controller_v04.gd or newer.")
		return
	if ship_health == earth_health:
		push_error("MissionController: Earth and Ship need separate Health nodes.")
		return

	ship.connect("body_collided", _on_ship_body_collided)
	ship_health.health_changed.connect(_on_health_changed.bind(&"ship"))
	earth_health.health_changed.connect(_on_health_changed.bind(&"earth"))
	ship_health.depleted.connect(request_defeat.bind(&"ship_destroyed"))
	earth_health.depleted.connect(request_defeat.bind(&"earth_destroyed"))
	_initialized = true
	_publish_initial_health.call_deferred()


func _publish_initial_health() -> void:
	_on_health_changed(ship_health.hp, ship_health.max_hp, &"ship")
	_on_health_changed(earth_health.hp, earth_health.max_hp, &"earth")


func is_running() -> bool:
	return _initialized and state != State.WIN and state != State.LOSE \
		and _pending_reason.is_empty()


func _on_health_changed(hp: int, max_hp: int, target: StringName) -> void:
	health_changed.emit(target, hp, max_hp)
	if OS.is_debug_build():
		print("[HP] %s: %d / %d" % [target, hp, max_hp])


func _on_ship_body_collided(body: Object) -> void:
	if state == State.LOSE or state == State.WIN:
		return

	var reason: StringName = &""
	if body == earth:
		reason = &"deserter_eliminated"
	elif body == moon:
		reason = &"moon_collision"
	elif body == sun:
		reason = &"sun_collision"
	else:
		return

	# Queue the specific reason before the generic ship HP event.
	request_defeat(reason)
	ship_health.apply_damage(ship_health.hp)


func request_defeat(reason: StringName) -> void:
	if not _initialized or state == State.LOSE or state == State.WIN:
		return
	if not DEFEAT_PRIORITY.has(reason):
		push_warning("MissionController: unknown defeat reason: %s" % reason)
		return

	if _pending_reason.is_empty():
		_pending_reason = reason
		_finish_defeat.call_deferred()
	elif DEFEAT_PRIORITY[reason] > DEFEAT_PRIORITY[_pending_reason]:
		_pending_reason = reason


func report_solar_catastrophe() -> void:
	if not _initialized or state == State.LOSE or state == State.WIN:
		return
	request_defeat(&"solar_catastrophe")
	earth_health.apply_damage(earth_health.hp)


func _finish_defeat() -> void:
	if state == State.LOSE or state == State.WIN or _pending_reason.is_empty():
		return

	state = State.LOSE
	defeat_reason = _pending_reason
	_pending_reason = &""
	ship.call("lock_controls")
	if OS.is_debug_build():
		print("[MISSION] LOSE | reason: ", defeat_reason)
	mission_ended.emit(&"lose", defeat_reason)


func _unhandled_key_input(event: InputEvent) -> void:
	if not OS.is_debug_build() or not enable_debug_keys or not is_running():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_K:
			ship_health.apply_damage(debug_damage)
		elif event.physical_keycode == KEY_L:
			earth_health.apply_damage(debug_damage)
		else:
			return
		get_viewport().set_input_as_handled()
