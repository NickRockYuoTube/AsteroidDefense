extends AnimatableBody3D

@export_group("Orbit")
@export var earth: Node3D
@export var sun: Node3D
@export_range(0.1, 2000.0, 0.1, "or_greater") var orbit_radius := 75.0
@export_range(1.0, 1800.0, 1.0, "or_greater") var orbit_period := 720.0
@export var clockwise := false

var _angle := 0.0
var _start_direction := Vector3.LEFT

func _ready() -> void:
    if not is_instance_valid(earth) or not is_instance_valid(sun):
        push_warning("MoonOrbit: assign Earth and Sun in the Inspector.")
        set_physics_process(false)
        return

    # Start on the Sun-facing side of Earth in the horizontal XZ plane.
    var toward_sun := sun.global_position - earth.global_position
    toward_sun.y = 0.0
    if not toward_sun.is_zero_approx():
        _start_direction = toward_sun.normalized()

    # Direct transform updates are performed in the physics tick.
    sync_to_physics = false
    _update_position()
    reset_physics_interpolation()

func _physics_process(delta: float) -> void:
    if not is_instance_valid(earth) or not is_instance_valid(sun):
        set_physics_process(false)
        return

    var sign_angle := -1.0 if clockwise else 1.0
    _angle = fposmod(_angle + sign_angle * TAU * delta / maxf(orbit_period, 0.001), TAU)
    _update_position()

func _update_position() -> void:
    var offset := _start_direction.rotated(Vector3.UP, _angle) * orbit_radius
    global_position = earth.global_position + offset
