extends Node3D
## Continuous laser. Muzzle is a replaceable visual attachment point.
const Weapons = preload("res://scripts/player/weapon_controller.gd")
const Resolver = preload("res://scripts/other/asteroid/asteroid_resolver.gd")
const Rock = preload("res://scripts/other/asteroid/asteroid.gd")
const Config = preload("res://scripts/other/asteroid/asteroid_config.gd")
const Power = preload("res://scripts/player/ship_power.gd")

signal firing_changed(active: bool)
signal asteroid_cut(at: Vector3, size: int)

@export_group("References")
@export var resolver: Resolver
@export var power: Power
@export var muzzle: Marker3D

@export_group("Laser")
@export_range(1.0, 1000.0, 1.0, "or_greater") var beam_range := 220.0
@export_range(0.01, 10.0, 0.01) var small_cut_time := 0.18
@export_range(0.01, 10.0, 0.01) var medium_cut_time := 0.45
@export_range(0.01, 10.0, 0.01) var large_cut_time := 0.8
@export_range(0.0, 1000.0, 0.5) var energy_per_second := 12.0
@export_range(0.0, 1000.0, 0.5) var heat_per_second := 32.0

@export_group("Temporary Beam")
@export var beam_color := Color("ff6c48")
@export_range(0.005, 0.5, 0.005) var beam_radius := 0.055
@export_range(0.0, 10.0, 0.1) var beam_emission := 2.0
@export var debug_log := true

var firing := false
var cut_progress := 0.0 # normalized 0..1, available for future HUD
var _weapons: Weapons
var _cut_target: Rock
var _cut_elapsed := 0.0
var _beam: MeshInstance3D

func _ready() -> void:
    _weapons = get_parent() as Weapons
    if not is_instance_valid(_weapons):
        push_error("LaserWeapon must be a child of WeaponController.")
        set_physics_process(false)
        return
    if not is_instance_valid(resolver):
        resolver = _weapons.get_parent().get_parent().get_node_or_null("AsteroidResolver") as Resolver
    if not is_instance_valid(power):
        power = _weapons.get_parent().get_node_or_null("ShipPower") as Power
    if not is_instance_valid(muzzle):
        muzzle = get_node_or_null("Muzzle") as Marker3D
    if not _configured():
        push_warning("LaserWeapon: assign AsteroidResolver, ShipPower and Muzzle.")
    _make_beam()
    process_physics_priority = 21
    _weapons.weapon_changed.connect(_on_weapon_changed)
    _publish_status()

func _configured() -> bool:
    return is_instance_valid(resolver) and is_instance_valid(power) and is_instance_valid(muzzle)

func _publish_status() -> void:
    var state := Weapons.Status.UNAVAILABLE
    if _configured() and power.can_use_energy_weapon():
        state = Weapons.Status.READY
    _weapons.set_weapon_status(Weapons.Weapon.LASER,state)

## Called by WeaponController before it updates the crosshair. This ray starts
## at the physical emitter and cannot pass through planets or other asteroids.
func sample_aim(camera_point: Vector3) -> Dictionary:
    if not is_instance_valid(muzzle):
        return {"point":camera_point, "target":null, "blocked":false}
    var origin := muzzle.global_position
    var direction := (camera_point - origin).normalized()
    if direction.is_zero_approx():
        direction = -_weapons.global_basis.z.normalized()
    var end := origin + direction * beam_range
    var query := PhysicsRayQueryParameters3D.create(origin,end,_weapons.aim_mask)
    query.collide_with_areas = true
    query.collide_with_bodies = true
    query.hit_from_inside = true
    var hit := get_world_3d().direct_space_state.intersect_ray(query)
    var target: Rock = null
    var blocked := false
    if not hit.is_empty():
        end = hit.position
        var body: Object = hit.collider
        blocked = body == _weapons.earth
        if body is Rock and not body.resolved:
            target = body
    return {"point":end,"target":target,"blocked":blocked}

func _on_weapon_changed(_slot: int) -> void:
    _stop()

func _physics_process(delta: float) -> void:
    _publish_status()
    if not _configured() or _weapons.selected_weapon != Weapons.Weapon.LASER \
            or not _weapons.flight_active() or not _weapons.fire_held \
            or not _weapons.can_fire or not power.can_use_energy_weapon():
        _stop()
        return
    if not power.consume(energy_per_second * delta,heat_per_second * delta):
        _stop()
        _publish_status()
        return
    _draw_beam(muzzle.global_position,_weapons.aim_point)
    _set_firing(true)
    var rock := _weapons.target as Rock
    if not is_instance_valid(rock) or rock.resolved:
        _reset_cut()
    else:
        _cut(rock,delta)
    _publish_status()

func _cut(rock: Rock,delta: float) -> void:
    if not is_instance_valid(_cut_target) or _cut_target != rock:
        _reset_cut()
        _cut_target = rock
    var required := small_cut_time
    match rock.config.size:
        Config.Size.MEDIUM: required = medium_cut_time
        Config.Size.LARGE: required = large_cut_time
    _cut_elapsed += delta
    cut_progress = clampf(_cut_elapsed / maxf(required,0.01),0.0,1.0)
    if _cut_elapsed + 0.00001 < required:
        return
    var size := int(rock.config.size)
    var at := rock.global_position
    _reset_cut()
    if size == Config.Size.SMALL:
        resolver.destroy_asteroid(rock,&"laser")
    else:
        resolver.fragment_asteroid(rock,true)
    asteroid_cut.emit(at,size)
    if debug_log:
        print("[LASER] Cut: ",Config.Size.keys()[size]," | Energy: %.1f | Heat: %.1f" % [power.energy,power.heat])

func _reset_cut() -> void:
    _cut_target = null
    _cut_elapsed = 0.0
    cut_progress = 0.0

func _set_firing(active: bool) -> void:
    if firing != active:
        firing = active
        firing_changed.emit(firing)

func _stop() -> void:
    if is_instance_valid(_beam):
        _beam.hide()
    _reset_cut()
    _set_firing(false)

func _make_beam() -> void:
    _beam = MeshInstance3D.new()
    _beam.name = "Beam"
    var mesh := CylinderMesh.new()
    mesh.top_radius = beam_radius
    mesh.bottom_radius = beam_radius
    mesh.height = 1.0
    mesh.radial_segments = 8
    mesh.rings = 0
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_color = beam_color
    mat.emission_enabled = true
    mat.emission = beam_color
    mat.emission_energy_multiplier = beam_emission
    mesh.material = mat
    _beam.mesh = mesh
    _beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(_beam)
    _beam.top_level = true
    _beam.hide()

func _draw_beam(origin: Vector3,end: Vector3) -> void:
    var length := origin.distance_to(end)
    if length <= 0.0001:
        _beam.hide()
        return
    var y := (end-origin)/length
    var reference := Vector3.UP if absf(y.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
    var x := reference.cross(y).normalized()
    var z := x.cross(y).normalized()
    _beam.global_transform = Transform3D(Basis(x,y*length,z),(origin+end)*0.5)
    _beam.show()
