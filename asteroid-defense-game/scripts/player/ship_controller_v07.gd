extends CharacterBody3D

signal body_collided(body: Object)
signal moon_glide_started
signal boost_changed(active: bool)

@export_group("Flight")
@export var move_speed := 32.0
@export var strafe_speed := 22.0
@export var acceleration := 85.0
@export var deceleration := 120.0
@export_range(0.0, 1.5, 0.01) var coast_time := 0.5
@export var mouse_sensitivity := 0.06 # Degrees per pixel
@export var roll_speed := 55.0 # Degrees per second

@export_range(0.0, 0.2, 0.005) var mouse_smoothing_time := 0.06
@export_range(0.01, 0.5, 0.01) var roll_ramp_time := 0.18
@export_range(0.01, 0.5, 0.01) var roll_stop_time := 0.12

@export_group("Afterburner")
@export var boost_enabled := true
@export_range(1.0, 250.0, 1.0, "or_greater") var boost_speed := 96.0
@export_range(1.0, 500.0, 1.0, "or_greater") var boost_acceleration := 180.0
@export_range(1.0, 500.0, 1.0, "or_greater") var boost_deceleration := 128.0
## Zero locks the current heading during boost. One allows normal steering.
@export_range(0.0, 1.0, 0.05) var boost_turn_multiplier := 0.0
@export var debug_boost := true

@export_group("Camera")
@export var camera_offset := Vector3(0, 2.5, 7)
@export var camera_smoothing := 10.0
@export var camera_lag := 0.32

@export_group("Boundary")
@export var sun: Node3D
@export var boundary_start := 500.0
@export var slowdown_width := 100.0
@export_range(0.01, 1.0) var min_thrust := 0.01

@export_group("Moon Glide Assist")
@export var moon_shield: PhysicsBody3D
## Only the near-head-on cone triggers help. Ordinary grazing collisions slide as before.
@export_range(0.0, 45.0, 1.0) var glide_trigger_angle := 18.0
@export_range(0.0, 30.0, 0.5) var glide_speed := 9.0
@export_range(0.1, 2.0, 0.05) var glide_duration := 0.45
@export_range(0.01, 0.5, 0.01) var glide_ramp_time := 0.12
@export var debug_moon_glide := true

@onready var rig: Node3D = $CameraRig
@onready var camera: Camera3D = $CameraRig/Camera3D
var thrust_factor := 1.0
var is_boosting := false
var _boost_recovering := false
var _pending_turn := Vector2.ZERO
var _roll_rate := 0.0
var _mouse_delta := Vector2.ZERO
var _glide_remaining := 0.0
var _glide_elapsed := 0.0
var _glide_direction := Vector3.ZERO

func _ready() -> void:
    if not is_instance_valid(moon_shield) and get_parent() != null:
        moon_shield = get_parent().get_node_or_null("World/Moon/MoonShield") as PhysicsBody3D
    motion_mode = MOTION_MODE_FLOATING
    rig.position = camera_offset
    camera.make_current()
    Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
    if event.is_action_pressed("pause"):
        _mouse_delta = Vector2.ZERO
        _pending_turn = Vector2.ZERO
        _roll_rate = 0.0
        Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    elif Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
        if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
            Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
            get_viewport().set_input_as_handled()
    elif event is InputEventMouseMotion:
        if is_boosting and is_zero_approx(boost_turn_multiplier):
            return
        _mouse_delta += event.screen_relative


func _flight_input_active() -> bool:
    return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
    var direction := Vector3.ZERO
    var captured := _flight_input_active()
    var wants_boost := captured and boost_enabled and InputMap.has_action("boost") \
        and Input.is_action_pressed("boost")
    _set_boosting(wants_boost)

    if captured:
        if is_boosting and is_zero_approx(boost_turn_multiplier):
            # Do not accumulate mouse movement while the heading is locked;
            # releasing Shift must not produce an unexpected camera rotation.
            _pending_turn = Vector2.ZERO
            _roll_rate = 0.0
        else:
            var turn_factor := boost_turn_multiplier if is_boosting else 1.0
            _steer(delta, _mouse_delta * turn_factor,
                Input.get_axis("roll_right", "roll_left") * turn_factor)

        if is_boosting:
            # Shift alone is sufficient. The afterburner only drives forward.
            direction = Vector3.FORWARD
        else:
            direction = Vector3(
                Input.get_axis("move_left", "move_right"),
                Input.get_axis("move_down", "move_up"),
                Input.get_axis("move_forward", "move_back")
            ).limit_length()
    _mouse_delta = Vector2.ZERO

    thrust_factor = 1.0
    if is_instance_valid(sun):
        var distance := global_position.distance_to(sun.global_position)
        var t := smoothstep(boundary_start, boundary_start + maxf(slowdown_width, 0.01), distance)
        thrust_factor = lerpf(1.0, min_thrust, t)

    velocity = global_basis * _flight_with_boost(global_basis.inverse() * velocity, direction, delta)
    _apply_glide_assist(direction, delta)
    var incoming := velocity
    move_and_slide()
    _report_collisions(incoming)

    # Small positional lag only. Aim follows the ship immediately.
    var lag := (global_basis.inverse() * velocity).limit_length(move_speed)
    var goal := camera_offset - lag * camera_lag / maxf(move_speed, 0.01)
    rig.position = rig.position.lerp(goal, 1.0 - exp(-camera_smoothing * delta))

func _steer(delta: float, pixels: Vector2, roll: float) -> void:
    # Consume the remaining angle gradually without changing total sensitivity.
    _pending_turn += pixels * deg_to_rad(mouse_sensitivity)
    var weight := 1.0 if mouse_smoothing_time <= 0.0 else 1.0 - exp(-delta / mouse_smoothing_time)
    var turn := _pending_turn * weight
    _pending_turn -= turn
    if _pending_turn.length_squared() < 1e-12:
        _pending_turn = Vector2.ZERO

    var duration := roll_stop_time if is_zero_approx(roll) else roll_ramp_time
    _roll_rate = move_toward(_roll_rate, roll * roll_speed, roll_speed * delta / duration)
    rotate_object_local(Vector3.UP, -turn.x)
    rotate_object_local(Vector3.RIGHT, -turn.y)
    rotate_object_local(Vector3.BACK, deg_to_rad(_roll_rate) * delta)
    orthonormalize()

var _last_input := Vector3.ZERO
var _remaining := Vector3.ZERO

func _set_boosting(active: bool) -> void:
    if is_boosting == active:
        return
    is_boosting = active
    _boost_recovering = not active
    _remaining = Vector3.ZERO
    boost_changed.emit(active)
    if debug_boost and OS.is_debug_build():
        print("[SHIP] Afterburner ", "ON" if active else "OFF")


func _flight_with_boost(local: Vector3, direction: Vector3, delta: float) -> Vector3:
    if is_boosting:
        _last_input = Vector3.FORWARD
        _remaining = Vector3.ZERO
        var target := Vector3.FORWARD * boost_speed * thrust_factor
        # Cancel existing strafe/reverse momentum progressively, not by teleporting.
        return local.move_toward(target, boost_acceleration * delta)

    if _boost_recovering:
        var target := direction * Vector3(strafe_speed, strafe_speed, move_speed) * thrust_factor
        var next := local.move_toward(target, boost_deceleration * delta)
        _last_input = direction
        _remaining = Vector3.ZERO
        # When back in the normal flight envelope, hand control back to the
        # existing flight/coast logic (including when a solid obstacle stops us).
        var normal_forward_limit := move_speed * thrust_factor + 0.01
        var normal_strafe_limit := strafe_speed * thrust_factor + 0.01
        if absf(next.z) <= normal_forward_limit and Vector2(next.x, next.y).length() <= normal_strafe_limit:
            _boost_recovering = false
        return next

    return _flight(local, direction, delta)


func _flight(local: Vector3, direction: Vector3, delta: float) -> Vector3:
    var target := direction * Vector3(strafe_speed, strafe_speed, move_speed) * thrust_factor
    var rate := deceleration if direction.is_zero_approx() else acceleration
    var active := target - local
    # Brake released horizontal axes independently. New input cancels coasting.
    for axis in [Vector3.AXIS_X, Vector3.AXIS_Z]:
        if not is_zero_approx(direction[axis]):
            _remaining[axis] = 0.0
            continue
        if not is_zero_approx(_last_input[axis]):
            _remaining[axis] = coast_time
        var left: float = _remaining[axis]
        if left <= 0.0:
            continue
        var next := maxf(0.0, left - delta)
        if next < 0.00001:
            next = 0.0
        # Quadratic decay reaches zero with no residual drift.
        local[axis] *= (next / left) * (next / left)
        _remaining[axis] = next
        active[axis] = 0.0
    _last_input = direction
    return local + active.limit_length(rate * delta)

func _apply_glide_assist(direction: Vector3, delta: float) -> void:
    if _glide_remaining <= 0.0 or not is_instance_valid(moon_shield):
        return

    # Follow the spherical shield without changing the ship's rotation.
    var normal := (global_position - moon_shield.global_position).normalized()
    if normal.is_zero_approx():
        _glide_remaining = 0.0
        return
    var tangent := _glide_direction.slide(normal).normalized()
    if tangent.is_zero_approx():
        _glide_remaining = 0.0
        return
    _glide_direction = tangent

    # Yield to the pilot immediately if they deliberately steer away or sideways.
    var input_velocity := global_basis * (direction * Vector3(strafe_speed, strafe_speed, move_speed)) * thrust_factor
    var side_input := input_velocity.slide(normal).length()
    if input_velocity.dot(normal) > 1.0:
        _glide_remaining = 0.0
        return
    if not is_boosting and side_input > maxf(glide_speed * 0.8, 2.0):
        _glide_remaining = 0.0
        return
    if is_boosting and velocity.dot(normal) < 0.0:
        # A powerful straight boost would otherwise overwhelm the small
        # tangential assist and repeatedly hit the wall nearly head-on.
        # Briefly limit only inward thrust while following the shield.
        velocity = velocity.slide(normal)

    _glide_elapsed += delta
    var ramp := maxf(glide_ramp_time, 0.001)
    var strength := minf(clampf(_glide_elapsed / ramp, 0.0, 1.0),
        clampf(_glide_remaining / ramp, 0.0, 1.0))
    # Set a minimum temporary tangential component, rather than adding an
    # accumulating impulse every tick. The usual move_and_slide resolves contact.
    var assist_speed := glide_speed * strength * thrust_factor
    var along := velocity.dot(tangent)
    if along < assist_speed:
        velocity += tangent * (assist_speed - along)
    _glide_remaining = maxf(0.0, _glide_remaining - delta)


func _try_start_glide(incoming: Vector3, normal: Vector3) -> void:
    if _glide_remaining > 0.0 or glide_speed <= 0.0:
        return
    var inward_speed := -incoming.dot(normal)
    if inward_speed < 0.5:
        return
    var lateral := incoming.slide(normal)
    if lateral.length() > inward_speed * tan(deg_to_rad(glide_trigger_angle)):
        return # Oblique cases already slide naturally.

    # Preserve the side of a slight glancing hit, otherwise prefer ship right.
    var tangent := lateral.normalized() if lateral.length() > 0.2 else global_basis.x.slide(normal).normalized()
    if tangent.is_zero_approx():
        tangent = global_basis.y.slide(normal).normalized()
    if tangent.is_zero_approx():
        return
    _glide_direction = tangent
    _glide_remaining = glide_duration
    _glide_elapsed = 0.0
    moon_glide_started.emit()
    if debug_moon_glide and OS.is_debug_build():
        print("[SHIP] Moon glide assist")


func _report_collisions(incoming: Vector3) -> void:
    var shield_hit := false
    for i in get_slide_collision_count():
        var collision := get_slide_collision(i)
        var body := collision.get_collider()
        if not is_instance_valid(body):
            continue
        if body == moon_shield and not shield_hit:
            shield_hit = true
            _try_start_glide(incoming, collision.get_normal().normalized())
        body_collided.emit(body)


func lock_controls() -> void:
    _set_boosting(false)
    _boost_recovering = false
    _glide_remaining = 0.0
    _glide_elapsed = 0.0
    _glide_direction = Vector3.ZERO
    velocity = Vector3.ZERO
    _mouse_delta = Vector2.ZERO
    _pending_turn = Vector2.ZERO
    _roll_rate = 0.0
    _last_input = Vector3.ZERO
    _remaining = Vector3.ZERO
    set_physics_process(false)
    set_process_unhandled_input(false)
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
