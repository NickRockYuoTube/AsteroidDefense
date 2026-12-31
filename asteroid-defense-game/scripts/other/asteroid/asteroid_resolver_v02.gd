extends "res://scripts/other/asteroid/asteroid_resolver.gd"

@export_group("Large Asteroid Bounce")
## Fraction of the original speed directed away from the contact, at minimum.
@export_range(0.1, 1.0, 0.05) var large_bounce_outward_factor := 0.65
## A small separation avoids detecting the same contact again on the next tick.
@export_range(0.01, 1.0, 0.01) var large_bounce_clearance := 0.08


func _resolve_pair(a: Rock, b: Rock) -> void:
	if a.config.size != Config.Size.LARGE or b.config.size != Config.Size.LARGE:
		super._resolve_pair(a, b)
		return

	var player_caused := a.player_affected or b.player_affected
	var normal := (a.global_position - b.global_position).normalized()
	if normal.is_zero_approx():
		normal = (b.velocity - a.velocity).normalized()
	if normal.is_zero_approx():
		normal = Vector3.RIGHT

	# Both rocks remain active. Separate along the contact normal before rebounding.
	var distance := a.global_position.distance_to(b.global_position)
	var overlap := a.config.radius + b.config.radius + large_bounce_clearance - distance
	if overlap > 0.0:
		a.global_position += normal * overlap * 0.5
		b.global_position -= normal * overlap * 0.5

	a.player_affected = player_caused
	b.player_affected = player_caused
	a.velocity = _avoid_sun(a.global_position,
		_outward_velocity(a, normal), a.config.radius, player_caused)
	b.velocity = _avoid_sun(b.global_position,
		_outward_velocity(b, -normal), b.config.radius, player_caused)

	if debug_log and OS.is_debug_build():
		print("[ASTEROID] Collision: LARGE + LARGE -> BOUNCE")


func _outward_velocity(rock: Rock, normal: Vector3) -> Vector3:
	var speed := maxf(rock.velocity.length(), rock.config.speed)
	# Retain tangential motion for glancing blows, with a clear arcade push outward.
	var normal_speed := maxf(absf(rock.velocity.dot(normal)), speed * large_bounce_outward_factor)
	var rebound := rock.velocity.slide(normal) + normal * normal_speed
	return rebound.normalized() * speed
