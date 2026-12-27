class_name AsteroidConfig
extends Resource

enum Size { SMALL, MEDIUM, LARGE }

@export var size: Size = Size.MEDIUM
@export_range(0.1, 100.0, 0.1, "or_greater") var radius := 2.4
@export_range(0.0, 100.0, 0.1, "or_greater") var speed := 12.0
@export_range(0.1, 100.0, 0.1, "or_greater") var mass := 3.0
@export_range(0, 1000, 1, "or_greater") var earth_damage := 15
@export_range(0, 1000, 1, "or_greater") var ship_damage := 50
@export var model: PackedScene
@export_range(0.01, 100.0, 0.01, "or_greater") var model_scale := 1.0
