extends Node

const Rock = preload("res://scripts/other/asteroid/asteroid.gd")
const Config = preload("res://scripts/other/asteroid/asteroid_config.gd")

signal asteroid_spawned(id: int, size: int)
signal asteroid_resolved(id: int, reason: StringName)
## Emitted after the normal collision result, including surviving rebounds.
signal asteroid_contact(id: int)
signal earth_impact(size: int, damage: int, hp: int)
signal solar_flare_started

@export_group("Scene References")
@export var asteroid_scene: PackedScene
@export var asteroid_container: Node3D
@export var mission_controller: Node
@export_group("Sizes")
@export var small_config: Config
@export var medium_config: Config
@export var large_config: Config
@export_group("Settings")
@export_range(0.0, 2.0, 0.05) var fragment_spread := 0.65
@export_range(0.0, 2.0, 0.05) var sibling_grace_time := 0.25
@export_range(1.0, 5000.0, 1.0, "or_greater") var despawn_radius := 750.0
@export var debug_log := true

var _next_group := 1
var _known := {}
var _ready_ok := false


func _ready() -> void:
    var level := get_parent()
    if asteroid_container == null:
        asteroid_container = level.get_node_or_null("AsteroidContainer") as Node3D
    if mission_controller == null:
        mission_controller = level.get_node_or_null("MissionController")
    if asteroid_container == null or mission_controller == null or asteroid_scene == null \
            or small_config == null or medium_config == null or large_config == null:
        push_error("AsteroidResolver: assign scene, container, MissionController and all three configs.")
        return
    if small_config.size != Config.Size.SMALL or medium_config.size != Config.Size.MEDIUM \
            or large_config.size != Config.Size.LARGE:
        push_error("AsteroidResolver: verify the Size fields of the three configs.")
        return
    if not mission_controller.has_method("is_running") or not mission_controller.has_method("report_solar_catastrophe"):
        push_error("AsteroidResolver: incompatible MissionController.")
        return
    _ready_ok = true


func active_asteroids() -> Array[Rock]:
    var rocks: Array[Rock] = []
    if not is_instance_valid(asteroid_container):
        return rocks
    for node in asteroid_container.get_children():
        if node is Rock and not node.resolved and node.config != null:
            rocks.append(node)
    return rocks


func active_count() -> int:
    return active_asteroids().size()


func _register(rock: Rock) -> void:
    var id := rock.get_instance_id()
    if _known.has(id):
        return
    _known[id] = true
    asteroid_spawned.emit(id, rock.config.size)


func spawn_asteroid(config: Config, pos: Vector3, motion: Vector3, affected := false,
        group := 0, grace := 0.0, wave_speed_multiplier := 1.0) -> Rock:
    if not _ready_ok or config == null:
        return null
    var rock := asteroid_scene.instantiate() as Rock
    if rock == null:
        push_error("AsteroidResolver: asteroid_scene needs asteroid.gd at its root.")
        return null
    rock.config = config
    rock.player_affected = affected
    rock.sibling_group = group
    rock.sibling_grace = grace
    rock.position = asteroid_container.to_local(pos)
    asteroid_container.add_child(rock)
    rock.reset_physics_interpolation()
    rock.velocity = motion
    # Preserve the wave setting independently of velocity changes from weapons.
    rock.set_meta("wave_speed_multiplier", maxf(0.01,wave_speed_multiplier))
    _register(rock)
    return rock


func destroy_asteroid(rock: Rock, reason: StringName = &"destroyed") -> void:
    if not is_instance_valid(rock) or rock.resolved:
        return
    _register(rock)
    rock.resolved = true
    rock.collision_layer = 0
    rock.hide()
    var id := rock.get_instance_id()
    _known.erase(id)
    asteroid_resolved.emit(id, reason)
    rock.queue_free()


func fragment_asteroid(rock: Rock, affected := true) -> void:
    if not is_instance_valid(rock) or rock.resolved:
        return
    if rock.config.size == Config.Size.SMALL:
        destroy_asteroid(rock, &"destroyed")
        return
    var child_config := medium_config if rock.config.size == Config.Size.LARGE else small_config
    var forward := rock.velocity.normalized()
    if forward.is_zero_approx():
        forward = Vector3.FORWARD
    var reference := Vector3.UP if absf(forward.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
    var u := forward.cross(reference).normalized()
    var v := forward.cross(u).normalized()
    var group := _next_group
    _next_group += 1
    var player_caused := affected or rock.player_affected
    var wave_multiplier := float(rock.get_meta("wave_speed_multiplier",1.0))
    for i in range(3):
        var angle := TAU * float(i) / 3.0
        var radial := u * cos(angle) + v * sin(angle)
        var pos := rock.global_position + radial * child_config.radius * 1.4
        var motion := (forward + radial * fragment_spread).normalized() * child_config.speed * wave_multiplier
        motion = _avoid_sun(pos, motion, child_config.radius, player_caused)
        spawn_asteroid(child_config, pos, motion, player_caused, group, sibling_grace_time, wave_multiplier)
    # Register children before resolving the parent (future wave counter).
    destroy_asteroid(rock, &"fragmented")


func _avoid_sun(pos: Vector3, motion: Vector3, radius: float, affected: bool) -> Vector3:
    if affected or motion.is_zero_approx():
        return motion
    var sun := mission_controller.get("sun") as Node3D
    if sun == null:
        return motion
    var collider := sun.get_node_or_null("CollisionShape3D") as CollisionShape3D
    if collider == null or not collider.shape is SphereShape3D:
        return motion
    var sun_radius := (collider.shape as SphereShape3D).radius + radius
    var to_sun := collider.global_position - pos
    var heading := motion.normalized()
    var along := to_sun.dot(heading)
    if along > 0.0 and (to_sun - heading * along).length_squared() < sun_radius * sun_radius:
        # Deflect naturally generated debris along a direction perpendicular to the Sun.
        var tangent := heading.slide(to_sun.normalized()).normalized()
        if tangent.is_zero_approx():
            tangent = to_sun.normalized().cross(Vector3.UP).normalized()
            if tangent.is_zero_approx():
                tangent = Vector3.RIGHT
        return tangent * motion.length()
    return motion


func _physics_process(delta: float) -> void:
    if not _ready_ok or not mission_controller.call("is_running"):
        return
    var rocks := active_asteroids()
    var motions: Array[Vector3] = []
    var events: Array[Dictionary] = []
    for i in rocks.size():
        var rock := rocks[i]
        _register(rock)
        rock.sibling_grace = maxf(0.0, rock.sibling_grace - delta)
        var motion := rock.displacement(delta)
        motions.append(motion)
        var hit := rock.find_body_hit(motion)
        if not hit.is_empty():
            events.append({"a": i, "b": -1, "t": hit.t, "body": hit.body})

    # Relative movement of two spheres, avoiding tunneling through one another.
    for i in rocks.size():
        var a := rocks[i]
        for j in range(i + 1, rocks.size()):
            var b := rocks[j]
            if a.sibling_group != 0 and a.sibling_group == b.sibling_group \
                    and (a.sibling_grace > 0.0 or b.sibling_grace > 0.0):
                continue
            var t := _contact_fraction(a.global_position - b.global_position,
                    motions[i] - motions[j], a.config.radius + b.config.radius)
            if t >= 0.0:
                events.append({"a": i, "b": j, "t": t})

    events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.t < b.t)
    var processed := {}
    for event in events:
        var i: int = event.a
        var j: int = event.b
        if processed.has(i) or (j >= 0 and processed.has(j)):
            continue
        var a := rocks[i]
        if a.resolved or (j >= 0 and rocks[j].resolved):
            continue
        a.global_position += motions[i] * float(event.t)
        processed[i] = true
        if j >= 0:
            var b := rocks[j]
            b.global_position += motions[j] * float(event.t)
            processed[j] = true
            _resolve_pair(a, b)
            asteroid_contact.emit(a.get_instance_id())
            asteroid_contact.emit(b.get_instance_id())
        else:
            _resolve_body(a, event.body)
            asteroid_contact.emit(a.get_instance_id())

    var sun := mission_controller.get("sun") as Node3D
    for i in rocks.size():
        var rock := rocks[i]
        if rock.resolved:
            continue
        if not processed.has(i):
            rock.global_position += motions[i]
        if is_instance_valid(sun) and rock.global_position.distance_to(sun.global_position) > despawn_radius:
            destroy_asteroid(rock, &"out_of_bounds")


func _contact_fraction(relative_pos: Vector3, relative_motion: Vector3, radius: float) -> float:
    var c := relative_pos.length_squared() - radius * radius
    if c <= 0.0:
        return 0.0
    var a := relative_motion.length_squared()
    if a < 0.00000001:
        return -1.0
    var b := relative_pos.dot(relative_motion)
    if b >= 0.0:
        return -1.0
    var d := b * b - a * c
    if d < 0.0:
        return -1.0
    var t := (-b - sqrt(d)) / a
    return t if t >= 0.0 and t <= 1.0 else -1.0


func _resolve_pair(a: Rock, b: Rock) -> void:
    var caused := a.player_affected or b.player_affected
    if debug_log and OS.is_debug_build():
        print("[ASTEROID] Collision: ", Config.Size.keys()[a.config.size], " + ", Config.Size.keys()[b.config.size])
    if a.config.size == b.config.size:
        destroy_asteroid(a, &"annihilation")
        destroy_asteroid(b, &"annihilation")
        return
    var big := a if a.config.size > b.config.size else b
    var small := b if big == a else a
    if big.config.size == Config.Size.LARGE and small.config.size == Config.Size.SMALL:
        var away := (big.global_position - small.global_position).normalized()
        if away.is_zero_approx():
            away = -big.velocity.normalized()
        if away.is_zero_approx():
            away = Vector3.RIGHT
        big.player_affected = caused
        big.velocity = _avoid_sun(big.global_position,
                away * maxf(big.velocity.length(), big.config.speed), big.config.radius, caused)
        destroy_asteroid(small, &"annihilation")
    else:
        fragment_asteroid(big, caused)
        destroy_asteroid(small, &"annihilation")


func _resolve_body(rock: Rock, body: Object) -> void:
    if body == mission_controller.get("earth"):
        var health: Node = mission_controller.get("earth_health")
        var damage: int = health.call("apply_damage", rock.config.earth_damage)
        earth_impact.emit(rock.config.size, damage, health.get("hp"))
        destroy_asteroid(rock, &"earth_impact")
        if debug_log and OS.is_debug_build():
            print("[ASTEROID] Earth impact: ", damage, " HP")
    elif body == mission_controller.get("ship"):
        var health: Node = mission_controller.get("ship_health")
        var damage: int = health.call("apply_damage", rock.config.ship_damage)
        destroy_asteroid(rock, &"ship_impact")
        if debug_log and OS.is_debug_build():
            print("[ASTEROID] Ship impact: ", damage, " HP")
    elif body == mission_controller.get("moon"):
        destroy_asteroid(rock, &"moon_impact")
        if debug_log and OS.is_debug_build():
            print("[ASTEROID] Moon impact")
    elif body == mission_controller.get("sun"):
        if rock.config.size == Config.Size.LARGE and rock.player_affected:
            mission_controller.call("report_solar_catastrophe")
        elif rock.config.size == Config.Size.LARGE:
            # Final safeguard against losing from a non-player-caused trajectory.
            if debug_log and OS.is_debug_build():
                print("[ASTEROID] Unaffected large rock removed at Sun (safety guard).")
        elif rock.config.size == Config.Size.MEDIUM:
            solar_flare_started.emit()
            if debug_log and OS.is_debug_build():
                print("[ASTEROID] Solar flare requested.")
        destroy_asteroid(rock, &"sun_impact")
    else:
        destroy_asteroid(rock, &"body_impact")
