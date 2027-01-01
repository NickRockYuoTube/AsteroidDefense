extends Node

const Resolver = preload("res://scripts/other/asteroid/asteroid_resolver.gd")
const Config = preload("res://scripts/other/asteroid/asteroid_config.gd")
const Wave = preload("res://scripts/main/wave_config.gd")

signal wave_started(index: int, total: int)
signal wave_completed(index: int, total: int)
signal intermission_started(seconds: float)
signal all_waves_completed

enum State { INITIAL_DELAY, SPAWNING, DRAINING, INTERMISSION, COMPLETE, STOPPED }

@export_group("Scene References")
@export var asteroid_resolver: Resolver
@export var mission_controller: Node

@export_group("Waves")
@export var waves: Array[Wave] = []
@export_range(0.0, 60.0, 0.1) var initial_delay := 3.0
@export_range(0.0, 60.0, 0.1) var intermission_duration := 5.0

@export_group("Spawn Area")
## Distances measured from the Earth's collider center.
@export_range(1.0, 1000.0, 1.0, "or_greater") var spawn_radius_min := 120.0
@export_range(1.0, 1000.0, 1.0, "or_greater") var spawn_radius_max := 200.0
## Keep spawned asteroids within the ship's normal operating area around the Sun.
@export_range(1.0, 1000.0, 1.0, "or_greater") var max_distance_from_sun := 480.0
@export_range(0.0, 100.0, 0.5) var ship_spawn_clearance := 15.0
@export_range(0.0, 50.0, 0.5) var spawn_clearance := 3.0
## Random target offset inside the Earth, as a fraction of its collider radius.
@export_range(0.0, 0.9, 0.05) var earth_target_spread := 0.65
@export_range(8, 512, 1) var max_spawn_attempts := 96

@export_group("Debug")
@export var debug_log := true
## Zero = different random sequence each run.
@export var random_seed: int = 0

var state: State = State.INITIAL_DELAY
## Wave index for UI (1-based; zero before the first wave).
var current_wave: int = 0
var _pending: Array[Config] = []
var _timer := 0.0
var _rng := RandomNumberGenerator.new()
var _earth_shape: CollisionShape3D
var _sun_shape: CollisionShape3D


func _ready() -> void:
    # Let the resolver handle movement and collisions before checking wave completion.
    process_physics_priority = 10
    set_physics_process(false)
    _initialize.call_deferred()


func _initialize() -> void:
    if asteroid_resolver == null:
        asteroid_resolver = get_parent().get_node_or_null("AsteroidResolver") as Resolver
    if mission_controller == null:
        mission_controller = get_parent().get_node_or_null("MissionController")
    if asteroid_resolver == null or mission_controller == null:
        _stop_with_error("assign AsteroidResolver and MissionController.")
        return
    if not mission_controller.has_method("is_running") or not mission_controller.call("is_running"):
        _stop_with_error("MissionController is not initialized.")
        return
    if asteroid_resolver.mission_controller != mission_controller:
        _stop_with_error("AsteroidResolver must use the same MissionController.")
        return
    if asteroid_resolver.asteroid_scene == null or asteroid_resolver.asteroid_container == null \
            or asteroid_resolver.small_config == null or asteroid_resolver.medium_config == null \
            or asteroid_resolver.large_config == null:
        _stop_with_error("AsteroidResolver is missing scene references or size configs.")
        return
    _earth_shape = _find_sphere(mission_controller.get("earth") as Node3D)
    _sun_shape = _find_sphere(mission_controller.get("sun") as Node3D)
    if _earth_shape == null or _sun_shape == null:
        _stop_with_error("Earth and Sun need enabled SphereShape3D colliders.")
        return
    if waves.is_empty():
        _stop_with_error("add at least one WaveConfig to Waves.")
        return
    for i in waves.size():
        var wave := waves[i]
        if wave == null or wave.total_count() <= 0 or wave.small_count < 0 \
                or wave.medium_count < 0 or wave.large_count < 0 \
                or wave.spawn_interval <= 0.0 or wave.speed_multiplier <= 0.0:
            _stop_with_error("invalid WaveConfig at index %d." % i)
            return
    if spawn_radius_min > spawn_radius_max or spawn_radius_max <= _radius(_earth_shape):
        _stop_with_error("invalid Spawn Radius Min/Max.")
        return
    if random_seed == 0:
        _rng.randomize()
    else:
        _rng.seed = random_seed
    _timer = initial_delay
    state = State.INITIAL_DELAY
    set_physics_process(true)
    _log("Ready: %d waves. First wave in %.1f s." % [waves.size(), initial_delay])


func pending_count() -> int:
    return _pending.size()


func _physics_process(delta: float) -> void:
    if not mission_controller.call("is_running"):
        state = State.STOPPED
        _pending.clear()
        set_physics_process(false)
        _log("Stopped: mission ended.")
        return

    match state:
        State.INITIAL_DELAY, State.INTERMISSION:
            _timer -= delta
            if _timer <= 0.00001:
                _start_wave()
        State.SPAWNING:
            _timer -= delta
            if _timer <= 0.00001:
                var config := _pending.back() as Config
                if _spawn_one(config):
                    _pending.pop_back()
                    _timer = waves[current_wave - 1].spawn_interval
                    if _pending.is_empty():
                        state = State.DRAINING
                        _log("Wave %d: all initial asteroids spawned; waiting for remaining rocks." % current_wave)
                else:
                    _stop_with_error("no safe spawn found (or resolver failed). Check Spawn Area and resolver settings.")
        State.DRAINING:
            # The resolver's active count includes every fragment, not just original spawns.
            if _pending.is_empty() and asteroid_resolver.active_count() == 0:
                _complete_wave()


func _start_wave() -> void:
    current_wave += 1
    var wave := waves[current_wave - 1]
    _pending.clear()
    for i in wave.small_count:
        _pending.append(asteroid_resolver.small_config)
    for i in wave.medium_count:
        _pending.append(asteroid_resolver.medium_config)
    for i in wave.large_count:
        _pending.append(asteroid_resolver.large_config)
    # Seeded Fisher-Yates shuffle: preserve exact counts, randomize order.
    for i in range(_pending.size() - 1, 0, -1):
        var j := _rng.randi_range(0, i)
        var temp := _pending[i]
        _pending[i] = _pending[j]
        _pending[j] = temp
    state = State.SPAWNING
    _timer = 0.0
    _log("Wave %d/%d started. Pending: %d" % [current_wave, waves.size(), _pending.size()])
    wave_started.emit(current_wave, waves.size())


func _complete_wave() -> void:
    var finished := current_wave
    if finished == waves.size():
        state = State.COMPLETE
        set_physics_process(false)
        _log("All waves completed. Finale ready.")
        wave_completed.emit(finished, waves.size())
        # Later connect this signal to the finale/cutscene controller.
        all_waves_completed.emit()
    else:
        state = State.INTERMISSION
        _timer = intermission_duration
        _log("Wave %d complete. Intermission: %.1f s." % [finished, intermission_duration])
        wave_completed.emit(finished, waves.size())
        intermission_started.emit(intermission_duration)


func _spawn_one(config: Config) -> bool:
    if config.speed <= 0.0 or config.radius <= 0.0:
        return false
    var earth_center := _earth_shape.global_position
    var sun_center := _sun_shape.global_position
    var earth_radius := _radius(_earth_shape)
    var sun_radius := _radius(_sun_shape)
    var minimum := maxf(spawn_radius_min, earth_radius + config.radius + spawn_clearance)
    var maximum_from_sun := minf(max_distance_from_sun, asteroid_resolver.despawn_radius - config.radius - spawn_clearance)
    if minimum > spawn_radius_max or maximum_from_sun <= 0.0:
        return false

    var ship := mission_controller.get("ship") as Node3D
    var moon := mission_controller.get("moon") as Node3D
    var moon_shape := _find_sphere(moon)
    var active := asteroid_resolver.active_asteroids()

    for attempt in max_spawn_attempts:
        var pos := earth_center + _random_unit_vector() * _rng.randf_range(minimum, spawn_radius_max)
        if pos.distance_to(sun_center) > maximum_from_sun:
            continue
        if is_instance_valid(ship) and pos.distance_to(ship.global_position) < ship_spawn_clearance + config.radius:
            continue
        if moon_shape != null and pos.distance_to(moon_shape.global_position) < _radius(moon_shape) + config.radius + spawn_clearance:
            continue

        var offset := _random_unit_vector() * earth_radius * earth_target_spread * pow(_rng.randf(), 1.0 / 3.0)
        var target := earth_center + offset

        # No natural spawn may travel through the Sun before it reaches the Earth.
        if _segment_distance_squared(sun_center, pos, target) <= pow(sun_radius + config.radius + spawn_clearance, 2):
            continue

        var crowded := false
        for rock in active:
            if pos.distance_squared_to(rock.global_position) < pow(config.radius + rock.config.radius + spawn_clearance, 2):
                crowded = true
                break
        if crowded:
            continue

        var motion := (target - pos).normalized() * config.speed * waves[current_wave - 1].speed_multiplier
        var rock := asteroid_resolver.spawn_asteroid(config, pos, motion, false, 0, 0.0,
                waves[current_wave - 1].speed_multiplier)
        if rock == null:
            return false
        _log("Spawned %s. Pending after spawn: %d" % [Config.Size.keys()[config.size], _pending.size() - 1])
        return true
    return false


func _random_unit_vector() -> Vector3:
    var y := _rng.randf_range(-1.0, 1.0)
    var angle := _rng.randf_range(0.0, TAU)
    var horizontal := sqrt(maxf(0.0, 1.0 - y * y))
    return Vector3(cos(angle) * horizontal, y, sin(angle) * horizontal)


func _find_sphere(body: Node3D) -> CollisionShape3D:
    if not is_instance_valid(body):
        return null
    for child in body.get_children():
        if child is CollisionShape3D and not child.disabled and child.shape is SphereShape3D:
            return child
    return null


func _radius(collider: CollisionShape3D) -> float:
    var s := collider.global_basis.get_scale().abs()
    return (collider.shape as SphereShape3D).radius * maxf(s.x, maxf(s.y, s.z))


func _segment_distance_squared(point: Vector3, start: Vector3, finish: Vector3) -> float:
    var segment := finish - start
    var length_squared := segment.length_squared()
    if length_squared <= 0.000001:
        return point.distance_squared_to(start)
    var t := clampf((point - start).dot(segment) / length_squared, 0.0, 1.0)
    return point.distance_squared_to(start + segment * t)


func _stop_with_error(message: String) -> void:
    state = State.STOPPED
    set_physics_process(false)
    push_error("WaveSpawner: " + message)


func _log(message: String) -> void:
    if debug_log and OS.is_debug_build():
        print("[WAVE] " + message)
