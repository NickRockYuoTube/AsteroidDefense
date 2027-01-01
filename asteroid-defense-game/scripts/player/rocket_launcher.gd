extends Node3D

const Weapons = preload("res://scripts/player/weapon_controller.gd")
const Rocket = preload("res://scripts/player/rocket.gd")
const Rock = preload("res://scripts/other/asteroid/asteroid.gd")
const Resolver = preload("res://scripts/other/asteroid/asteroid_resolver.gd")

signal ammo_changed(remaining: int, maximum: int)
signal rocket_launched(at: Vector3)
signal rocket_impact(at: Vector3, reason: StringName)

@export var rocket_scene: PackedScene
@export var resolver: Resolver
@export_range(0, 1000, 1, "or_greater") var max_ammo := 100
@export_range(0.05, 5.0, 0.01) var cooldown := 0.35
@export var debug_log := true

var ammo := 0
var _timer := 0.0
var _next_point := 0
var _points: Array[Marker3D] = []
var _weapons: Weapons

func _ready() -> void:
	_weapons = get_parent() as Weapons
	if _weapons == null:
		push_error("RocketLauncher must be a child of WeaponController.")
		set_physics_process(false)
		return
	if not is_instance_valid(resolver):
		resolver = _weapons.get_parent().get_parent().get_node_or_null("AsteroidResolver") as Resolver
	for node in get_children():
		if node is Marker3D:
			_points.append(node)
	if _points.is_empty() or rocket_scene == null or resolver == null:
		push_warning("RocketLauncher: assign rocket scene, resolver and at least one Marker3D.")
	ammo = max_ammo
	process_physics_priority = 19
	_weapons.fire_requested.connect(_on_fire)
	_publish_status()
	ammo_changed.emit(ammo,max_ammo)

func _physics_process(delta: float) -> void:
	_timer = maxf(0.0,_timer - delta)
	_publish_status()

func _configured() -> bool:
	return is_instance_valid(resolver) and rocket_scene != null and not _points.is_empty()

func _publish_status() -> void:
	if not is_instance_valid(_weapons):
		return
	var state := Weapons.Status.READY
	if not _configured() or ammo <= 0:
		state = Weapons.Status.UNAVAILABLE
	elif _timer > 0.0:
		state = Weapons.Status.COOLDOWN
	_weapons.set_weapon_status(Weapons.Weapon.ROCKET,state)

## Extra Earth check from the next physical launch point, to prevent parallax errors.
func is_earth_in_launch_path(point: Vector3) -> bool:
	if _points.is_empty() or not is_instance_valid(_weapons.earth):
		return false
	var origin := _points[_next_point].global_position
	if origin.is_equal_approx(point):
		return false
	var ray := PhysicsRayQueryParameters3D.create(origin,point,_weapons.aim_mask)
	ray.collide_with_areas = true
	ray.collide_with_bodies = true
	ray.hit_from_inside = true
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	return not hit.is_empty() and hit.collider == _weapons.earth

func _on_fire(weapon: int, target: Area3D, point: Vector3) -> void:
	if weapon != Weapons.Weapon.ROCKET or not _configured() or ammo <= 0 or _timer > 0.0:
		return
	if not _weapons.flight_active() or _weapons.blocked or is_earth_in_launch_path(point):
		return
	var origin := _points[_next_point].global_position
	var rock := target as Rock
	if is_instance_valid(rock) and rock.resolved:
		rock = null
	var direction := (point-origin).normalized()
	if direction.is_zero_approx():
		direction = -_weapons.global_basis.z.normalized()
	var rocket := rocket_scene.instantiate() as Rocket
	if rocket == null:
		push_error("RocketLauncher: rocket_scene must use rocket.gd.")
		return
	# Put it under the level: missiles remain independent of ship movement.
	_weapons.get_parent().get_parent().add_child(rocket)
	rocket.impact.connect(_on_impact)
	rocket.launch(origin,direction,rock,resolver)
	ammo -= 1
	_timer = cooldown
	_next_point = (_next_point + 1) % _points.size()
	_publish_status()
	ammo_changed.emit(ammo,max_ammo)
	rocket_launched.emit(origin)
	if debug_log:
		print("[ROCKET] Launch | ammo: ", ammo, "/",max_ammo," | homing: ",is_instance_valid(rock))

func replenish(amount: int) -> void:
	ammo = clampi(ammo + maxi(amount,0),0,max_ammo)
	_publish_status()
	ammo_changed.emit(ammo,max_ammo)

func _on_impact(at: Vector3, reason: StringName) -> void:
	rocket_impact.emit(at,reason)
	if debug_log:
		print("[ROCKET] Impact: ", reason)
