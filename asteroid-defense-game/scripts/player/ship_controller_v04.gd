extends CharacterBody3D

signal body_collided(body: Object)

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

@export_group("Camera")
@export var camera_offset := Vector3(0, 2.5, 7)
@export var camera_smoothing := 10.0
@export var camera_lag := 0.32

@export_group("Boundary")
@export var sun: Node3D
@export var boundary_start := 500.0
@export var slowdown_width := 100.0
@export_range(0.01, 1.0) var min_thrust := 0.01

@onready var rig: Node3D = $CameraRig
@onready var camera: Camera3D = $CameraRig/Camera3D
var thrust_factor := 1.0
var _pending_turn := Vector2.ZERO
var _roll_rate := 0.0
var _mouse_delta := Vector2.ZERO

func _ready() -> void:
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
        _mouse_delta += event.screen_relative

func _physics_process(delta: float) -> void:
    var direction := Vector3.ZERO
    if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
        _steer(delta, _mouse_delta, Input.get_axis("roll_right", "roll_left"))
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

    velocity = global_basis * _flight(global_basis.inverse() * velocity, direction, delta)
    move_and_slide()
    _report_collisions()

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

func _report_collisions() -> void:
    for i in get_slide_collision_count():
        var body := get_slide_collision(i).get_collider()
        if is_instance_valid(body):
            body_collided.emit(body)


func lock_controls() -> void:
    velocity = Vector3.ZERO
    _mouse_delta = Vector2.ZERO
    _pending_turn = Vector2.ZERO
    _roll_rate = 0.0
    _last_input = Vector3.ZERO
    _remaining = Vector3.ZERO
    set_physics_process(false)
    set_process_unhandled_input(false)
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
