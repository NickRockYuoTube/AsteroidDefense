extends Node3D

const Rock = preload("res://scripts/other/asteroid/asteroid.gd")
const Resolver = preload("res://scripts/other/asteroid/asteroid_resolver.gd")
signal impact(at: Vector3, reason: StringName)

@export_group("Flight")
@export_range(1.0, 1000.0, 1.0) var speed := 110.0
@export_range(1.0, 1000.0, 1.0) var launch_speed := 45.0
@export_range(1.0, 1000.0, 1.0) var acceleration := 180.0
@export_range(0.0, 720.0, 1.0) var turn_speed_deg := 240.0
@export_range(0.1, 30.0, 0.1) var lifetime := 8.0
@export_range(0.01, 2.0, 0.01) var hit_radius := 0.12
@export_flags_3d_physics var planet_mask := 4
@export_group("Impact FX")
@export_range(0.1, 20.0, 0.1) var flash_radius := 0.8
@export_range(0.05, 2.0, 0.01) var flash_duration := 0.23
@export var flash_color := Color("ffae57")

var _resolver: Resolver
var _target: Rock
var _heading := Vector3.FORWARD
var _speed := 0.0
var _elapsed := 0.0
var _sphere := SphereShape3D.new()
var _finished := false

func _ready() -> void:
    process_physics_priority = 30
    _sphere.radius = hit_radius
    set_physics_process(false)

func launch(origin: Vector3, direction: Vector3, target: Rock, resolver: Resolver) -> void:
    _resolver = resolver
    _target = target
    _heading = direction.normalized()
    if _heading.is_zero_approx():
        _heading = Vector3.FORWARD
    _speed = minf(launch_speed, speed)
    global_position = origin
    _orient()
    reset_physics_interpolation()
    set_physics_process(true)

func _orient() -> void:
    var up := Vector3.UP if absf(_heading.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
    look_at(global_position + _heading, up)

func _physics_process(delta: float) -> void:
    if _finished:
        return
    if not is_instance_valid(_resolver) or not is_instance_valid(_resolver.mission_controller) \
            or not _resolver.mission_controller.call("is_running"):
        queue_free()
        return
    _elapsed += delta
    if _elapsed >= lifetime:
        queue_free()
        return
    if is_instance_valid(_target) and not _target.resolved:
        var desired := (_target.global_position - global_position).normalized()
        if not desired.is_zero_approx():
            # Vector3.rotate_toward is unavailable on some Godot versions.
            var angle := _heading.angle_to(desired)
            var step := deg_to_rad(turn_speed_deg) * delta
            if angle <= step:
                _heading = desired
            elif step > 0.0:
                var axis := _heading.cross(desired).normalized()
                if axis.is_zero_approx():
                    var ref := Vector3.UP if absf(_heading.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
                    axis = _heading.cross(ref).normalized()
                _heading = _heading.rotated(axis, step).normalized()
    _speed = move_toward(_speed, speed, acceleration * delta)
    _orient()
    var motion := _heading * _speed * delta

    # Planets use a swept sphere with the existing body layers. No planet damage.
    var fraction := _planet_fraction(motion)
    var victim: Rock = null
    for rock in _resolver.active_asteroids():
        var t := _contact_fraction(global_position - rock.global_position, motion, hit_radius + rock.config.radius)
        if t >= 0.0 and t < fraction:
            fraction = t
            victim = rock
    if fraction <= 1.0:
        global_position += motion * fraction
        if is_instance_valid(victim):
            _resolver.destroy_asteroid(victim, &"rocket")
            _finish(&"asteroid")
        else:
            _finish(&"planet")
        return
    global_position += motion

func _planet_fraction(motion: Vector3) -> float:
    var query := PhysicsShapeQueryParameters3D.new()
    query.shape = _sphere
    query.transform = Transform3D(Basis.IDENTITY, global_position)
    query.collision_mask = planet_mask
    query.collide_with_bodies = true
    query.collide_with_areas = false
    var space := get_world_3d().direct_space_state
    if not space.intersect_shape(query, 1).is_empty():
        return 0.0
    query.motion = motion
    var fractions := space.cast_motion(query)
    if fractions.size() == 2 and fractions[0] < 1.0:
        return fractions[0]
    return 2.0

func _contact_fraction(p: Vector3, motion: Vector3, radius: float) -> float:
    var c := p.length_squared() - radius * radius
    if c <= 0.0:
        return 0.0
    var a := motion.length_squared()
    if a <= 0.00000001:
        return -1.0
    var b := p.dot(motion)
    if b >= 0.0:
        return -1.0
    var disc := b*b - a*c
    if disc < 0.0:
        return -1.0
    var t := (-b - sqrt(disc)) / a
    return t if t >= 0.0 and t <= 1.0 else -1.0

func _finish(reason: StringName) -> void:
    _finished = true
    set_physics_process(false)
    $Visual.hide()
    impact.emit(global_position, reason)
    # Brief stylized flash. The player can replace this later with their own VFX.
    var burst := MeshInstance3D.new()
    var mesh := SphereMesh.new()
    mesh.radius = 1.0
    mesh.height = 2.0
    mesh.radial_segments = 12
    mesh.rings = 6
    burst.mesh = mesh
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
    mat.albedo_color = flash_color
    mat.emission_enabled = true
    mat.emission = flash_color
    mat.emission_energy_multiplier = 1.5
    burst.material_override = mat
    burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(burst)
    burst.scale = Vector3.ONE * 0.1
    var tween := create_tween().set_parallel(true)
    tween.tween_property(burst,"scale",Vector3.ONE * flash_radius,flash_duration)
    tween.tween_property(mat,"albedo_color:a",0.0,flash_duration)
    tween.chain().tween_callback(queue_free)
