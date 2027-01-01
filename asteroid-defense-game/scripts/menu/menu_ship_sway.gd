extends Node3D
## Attach to the ship root (not to its rotating ring).

@export_range(0.0, 10.0, 0.1) var pitch_amplitude_degrees: float = 2.0
@export_range(0.0, 10.0, 0.1) var roll_amplitude_degrees: float = 3.0
@export_range(1.0, 60.0, 0.1) var pitch_period: float = 10.0
@export_range(1.0, 60.0, 0.1) var roll_period: float = 12.0

var _base_rotation: Vector3
var _elapsed: float = 0.0

func _ready() -> void:
	_base_rotation = rotation_degrees

func _process(delta: float) -> void:
	_elapsed += delta
	var pitch: float = sin(TAU * _elapsed / maxf(pitch_period, 0.1))
	var roll: float = sin(TAU * _elapsed / maxf(roll_period, 0.1))
	rotation_degrees = _base_rotation + Vector3(
		pitch * pitch_amplitude_degrees,
		0.0,
		roll * roll_amplitude_degrees
	)
