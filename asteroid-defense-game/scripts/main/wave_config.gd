class_name WaveConfig
extends Resource

## Asteroids initially spawned in this wave (fragments are counted separately).
@export_range(0, 500, 1, "or_greater") var small_count := 3
@export_range(0, 500, 1, "or_greater") var medium_count := 0
@export_range(0, 500, 1, "or_greater") var large_count := 0
@export_range(0.1, 60.0, 0.1, "or_greater") var spawn_interval := 2.0
@export_range(0.1, 5.0, 0.05, "or_greater") var speed_multiplier := 1.0


func total_count() -> int:
    return small_count + medium_count + large_count
