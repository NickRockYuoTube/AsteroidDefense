extends Node3D
## Tractor field: steer rocks onto the aim axis and accelerate them towards
## the emitter. The resolver remains the sole owner of movement and collisions.
const Weapons = preload("res://scripts/player/weapon_controller.gd")
const Resolver = preload("res://scripts/other/asteroid/asteroid_resolver.gd")
const Rock = preload("res://scripts/other/asteroid/asteroid.gd")
const Power = preload("res://scripts/player/ship_power.gd")

signal firing_changed(active: bool)
signal affected_count_changed(count: int)

@export_group("References")
@export var resolver: Resolver
@export var power: Power
@export var muzzle: Marker3D

@export_group("Field")
@export_range(1.0, 1000.0, 1.0, "or_greater") var field_range := 140.0
## Cone half-angle, measured from its central axis.
@export_range(1.0, 75.0, 1.0) var cone_half_angle := 22.0
@export_range(0.0, 100.0, 0.5) var alignment_speed := 30.0
@export_range(0.0, 200.0, 0.5) var alignment_acceleration := 54.0
## Desired lateral speed per metre of distance from the axis.
@export_range(0.1, 10.0, 0.1) var alignment_gain := 3.0
@export_range(0.0, 100.0, 0.5) var pull_speed := 28.0
@export_range(0.0, 200.0, 0.5) var pull_acceleration := 30.0
## With the default mass 1/3/9, effective speeds and acceleration are
## approximately 100/76/58 percent for small/medium/large rocks.
@export_range(0.0, 1.0, 0.05) var mass_influence := 0.25
@export_range(0.0, 1000.0, 0.5) var energy_per_second := 18.0
@export_range(0.0, 1000.0, 0.5) var heat_per_second := 22.0

@export_group("Temporary FX")
@export var show_field := true
@export var field_color := Color("bd86ff")
@export_range(0.0, 1.0, 0.05) var cone_opacity := 0.25
@export_range(0.0, 1.0, 0.05) var tether_opacity := 0.85
@export var debug_log := true

var firing := false
var affected_count := 0
var _weapons: Weapons
var _ship: CharacterBody3D
var _candidates: Array[Rock] = []
var _axis := Vector3.FORWARD
var _fx: MeshInstance3D
var _mesh: ImmediateMesh

func _ready() -> void:
    _weapons = get_parent() as Weapons
    if not is_instance_valid(_weapons):
        push_error("AttractorWeapon must be a child of WeaponController.")
        set_physics_process(false)
        return
    _ship = _weapons.get_parent() as CharacterBody3D
    if not is_instance_valid(_ship):
        push_error("AttractorWeapon: WeaponController must be a child of Ship.")
        set_physics_process(false)
        return
    if not is_instance_valid(resolver):
        resolver = _ship.get_parent().get_node_or_null("AsteroidResolver") as Resolver
    if not is_instance_valid(power):
        power = _ship.get_node_or_null("ShipPower") as Power
    if not is_instance_valid(muzzle):
        muzzle = get_node_or_null("Muzzle") as Marker3D
    if not _configured():
        push_warning("AttractorWeapon: assign AsteroidResolver, ShipPower and Muzzle.")
    _make_fx()
    process_physics_priority = 21
    _weapons.weapon_changed.connect(_on_weapon_changed)
    _publish_status()

func _configured() -> bool:
    return is_instance_valid(resolver) and is_instance_valid(power) and is_instance_valid(muzzle)

func _publish_status() -> void:
    var state := Weapons.Status.UNAVAILABLE
    if _configured() and power.can_use_energy_weapon():
        state = Weapons.Status.READY
    _weapons.set_weapon_status(Weapons.Weapon.ATTRACTOR,state)

## Called by WeaponController once per physics tick for the fourth slot.
## Rock candidates are all visible centres in the cone, not only the first ray hit.
func sample_aim(camera_point: Vector3) -> Dictionary:
    _candidates.clear()
    if not _configured():
        return {"point":camera_point, "target":null, "blocked":false}
    var origin := muzzle.global_position
    var forward := -_weapons.global_basis.z.normalized()
    _axis = (camera_point - origin).normalized()
    if _axis.dot(forward) < 0.25:
        _axis = forward
    var end := origin + _axis * field_range
    var space := get_world_3d().direct_space_state
    var ray := PhysicsRayQueryParameters3D.create(origin,end,_weapons.aim_mask,[_ship.get_rid()])
    ray.collide_with_areas = true
    ray.collide_with_bodies = true
    ray.hit_from_inside = true
    var hit := space.intersect_ray(ray)
    if not hit.is_empty() and hit.collider == _weapons.earth:
        return {"point":hit.position, "target":null, "blocked":true}
    var cosine := cos(deg_to_rad(cone_half_angle))
    var best: Rock
    var best_dist := INF
    for rock in resolver.active_asteroids():
        if rock.resolved or rock.movement_suspended:
            continue
        var offset := rock.global_position - origin
        var distance := offset.length()
        if distance <= 0.001 or distance > field_range or offset.dot(_axis) < distance * cosine:
            continue
        # Planets block the field; other rocks do not. This makes a chain
        # possible even when its front rock hides the rest of the chain.
        var sight := PhysicsRayQueryParameters3D.create(origin,rock.global_position,
            _weapons.aim_mask,[_ship.get_rid()])
        sight.collide_with_areas = false
        sight.collide_with_bodies = true
        sight.hit_from_inside = true
        if not space.intersect_ray(sight).is_empty():
            continue
        _candidates.append(rock)
        if distance < best_dist:
            best_dist = distance
            best = rock
    return {"point":end,"target":best,"blocked":false}

func _physics_process(delta: float) -> void:
    _publish_status()
    if not _configured() or _weapons.selected_weapon != Weapons.Weapon.ATTRACTOR \
            or not _weapons.flight_active() or not _weapons.fire_held \
            or not _weapons.can_fire or not power.can_use_energy_weapon():
        _stop()
        return
    if not power.consume(energy_per_second * delta,heat_per_second * delta):
        _stop()
        _publish_status()
        return
    var count := 0
    var origin := muzzle.global_position
    for rock in _candidates:
        if not is_instance_valid(rock) or rock.resolved or rock.movement_suspended:
            continue
        _pull(rock,origin,delta)
        count += 1
    _set_count(count)
    _set_firing(true)
    if show_field:
        _draw_fx(origin)
    else:
        _fx.hide()
    _publish_status()

func _pull(rock: Rock,origin: Vector3,delta: float) -> void:
    var offset := rock.global_position - origin
    var lateral_offset := offset.slide(_axis)
    var factor := 1.0 / pow(maxf(rock.config.mass,1.0),mass_influence)
    var previous := rock.velocity
    # Damp across the axis as we approach it, so rocks line up rather
    # than orbit the centre or oscillate around it.
    var lateral := previous.slide(_axis)
    var target_lateral := (-lateral_offset * alignment_gain).limit_length(alignment_speed * factor)
    lateral = lateral.move_toward(target_lateral,alignment_acceleration * factor * delta)
    # No safe stopping distance: the pilot must let go or dodge in time.
    var axial := move_toward(previous.dot(_axis),-pull_speed * factor,pull_acceleration * factor * delta)
    var next := lateral + _axis * axial
    rock.velocity = next
    if previous.distance_squared_to(next) > 0.00000001:
        rock.player_affected = true

func _on_weapon_changed(_slot: int) -> void:
    _stop()

func _set_count(count: int) -> void:
    if affected_count != count:
        affected_count = count
        affected_count_changed.emit(count)

func _set_firing(active: bool) -> void:
    if firing != active:
        firing = active
        firing_changed.emit(firing)
        if debug_log and OS.is_debug_build():
            print("[ATTRACTOR] ", "ON | rocks: %d" % affected_count if firing else "OFF")

func _stop() -> void:
    if is_instance_valid(_fx):
        _fx.hide()
    _candidates.clear()
    _set_count(0)
    _set_firing(false)
    # Deliberately do not reset velocity, teleport or suspend any rock.

func _make_fx() -> void:
    _fx = MeshInstance3D.new()
    _fx.name = "FieldPreview"
    _mesh = ImmediateMesh.new()
    _fx.mesh = _mesh
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.vertex_color_use_as_albedo = true
    mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    _fx.material_override = mat
    _fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(_fx)
    _fx.top_level = true
    _fx.hide()

func _draw_fx(origin: Vector3) -> void:
    _fx.global_transform = Transform3D(Basis.IDENTITY,origin)
    _mesh.clear_surfaces()
    _mesh.surface_begin(Mesh.PRIMITIVE_LINES)
    var up := Vector3.UP if absf(_axis.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
    var u := _axis.cross(up).normalized()
    var v := _axis.cross(u).normalized()
    var cone_color := field_color
    cone_color.a *= cone_opacity
    var tether_color := field_color
    tether_color.a *= tether_opacity
    # Sparse cone rings and 4 rails. The preview does not have any collider.
    for fraction in [0.35,0.75]:
        var distance: float = field_range * fraction * cos(deg_to_rad(cone_half_angle))
        var radius: float = distance * tan(deg_to_rad(cone_half_angle))
        for i in range(32):
            var a := TAU * float(i) / 32.0
            var b := TAU * float(i+1) / 32.0
            var p := _axis * distance + (u * cos(a) + v * sin(a)) * radius
            var q := _axis * distance + (u * cos(b) + v * sin(b)) * radius
            _line(p,q,cone_color)
    var cap_distance := field_range * cos(deg_to_rad(cone_half_angle))
    var cap_radius := field_range * sin(deg_to_rad(cone_half_angle))
    for radial in [u,-u,v,-v]:
        _line(Vector3.ZERO,_axis * cap_distance + radial * cap_radius,cone_color)
    for rock in _candidates:
        if is_instance_valid(rock) and not rock.resolved and not rock.movement_suspended:
            _line(Vector3.ZERO,rock.global_position-origin,tether_color)
    _mesh.surface_end()
    _fx.show()

func _line(a: Vector3,b: Vector3,color: Color) -> void:
    _mesh.surface_set_color(color)
    _mesh.surface_add_vertex(a)
    _mesh.surface_set_color(color)
    _mesh.surface_add_vertex(b)
