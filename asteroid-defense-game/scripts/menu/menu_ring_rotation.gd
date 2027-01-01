extends Node3D
## Optional. Attach to a pivot centered on the imported ship ring.

@export var local_axis: Vector3 = Vector3(0, 0, 1)
@export_range(-180.0, 180.0, 1.0) var degrees_per_second: float = 35.0

func _process(delta: float) -> void:
	if local_axis.length_squared() < 0.000001:
		return
	rotate_object_local(local_axis.normalized(), deg_to_rad(degrees_per_second) * delta)
