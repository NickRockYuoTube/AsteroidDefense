extends Node3D
## Shared aiming and input for all four weapons.

const Rock = preload("res://scripts/other/asteroid/asteroid.gd")
signal weapon_changed(weapon: int)
signal fire_requested(weapon: int, target: Area3D, point: Vector3)

enum Weapon { LASSO, ROCKET, LASER, ATTRACTOR }
enum Status { READY, TARGET, COOLDOWN, UNAVAILABLE, BLOCKED }

@export var starting_weapon: Weapon = Weapon.LASSO
@export_range(1.0, 1500.0, 1.0) var aim_distance := 500.0
@export var camera: Camera3D
@export var earth: StaticBody3D
@export var mission_controller: Node
## Collision layers 2 (asteroids) and 3 (celestial bodies).
@export_flags_3d_physics var aim_mask := 6
## Rocket lock radius in viewport pixels. Zero requires a direct hit.
@export_range(0.0, 160.0, 1.0) var rocket_lock_radius_px := 32.0
@export var debug_log := false

var selected_weapon: int = Weapon.LASSO
var aim_point := Vector3.ZERO
var target: Area3D
var blocked := false
var status: int = Status.READY
var can_fire := false
var fire_held := false
var _ready_states: Array[int] = [Status.READY, Status.READY, Status.READY, Status.READY]
var _ship: CharacterBody3D
var _fire_pending := false

func _ready() -> void:
    _ship = get_parent() as CharacterBody3D
    if not is_instance_valid(_ship):
        push_error("WeaponController must be a child of Ship.")
        set_physics_process(false)
        return
    if not is_instance_valid(camera):
        camera = _ship.get_node_or_null("CameraRig/Camera3D") as Camera3D
    if not is_instance_valid(earth):
        earth = _ship.get_parent().get_node_or_null("World/Earth") as StaticBody3D
    if not is_instance_valid(mission_controller):
        mission_controller = _ship.get_parent().get_node_or_null("MissionController")
    selected_weapon = starting_weapon
    # Update aim after the ship and asteroid movement.
    process_physics_priority = 20
    if not is_instance_valid(camera):
        push_error("WeaponController: Camera3D not assigned.")
        set_physics_process(false)
    if not is_instance_valid(earth):
        push_warning("WeaponController: Earth not assigned. Firing will remain blocked.")

func flight_active() -> bool:
    if not is_instance_valid(_ship) or not _ship.is_physics_processing():
        return false
    if is_instance_valid(mission_controller) and mission_controller.has_method("is_running"):
        if not mission_controller.call("is_running"):
            return false
    return _ship.has_method("_flight_input_active") and _ship.call("_flight_input_active")

func select_weapon(index: int) -> void:
    var next := posmod(index, 4)
    if next == selected_weapon:
        return
    selected_weapon = next
    _fire_pending = false
    fire_held = false
    weapon_changed.emit(selected_weapon)
    if debug_log:
        print("[WEAPON] Selected: ", Weapon.keys()[selected_weapon])

## Called by weapon implementations when cooling down or out of resources.
func set_weapon_status(index: int, readiness: int) -> void:
    if index < 0 or index >= 4:
        return
    if readiness in [Status.READY, Status.COOLDOWN, Status.UNAVAILABLE]:
        _ready_states[index] = readiness

func _unhandled_input(event: InputEvent) -> void:
    if not flight_active():
        return
    for i in 4:
        if event.is_action_pressed("weapon%d" % (i + 1)):
            select_weapon(i)
            get_viewport().set_input_as_handled()
            return
    if event.is_action_pressed("weapon_next"):
        select_weapon(selected_weapon + 1)
        get_viewport().set_input_as_handled()
    elif event.is_action_pressed("weapon_prev"):
        select_weapon(selected_weapon - 1)
        get_viewport().set_input_as_handled()
    elif event.is_action_pressed("fire"):
        _fire_pending = true
        fire_held = true
        get_viewport().set_input_as_handled()

func _physics_process(_delta: float) -> void:
    target = null
    blocked = false
    can_fire = false
    if not Input.is_action_pressed("fire"):
        fire_held = false
    if not flight_active() or not is_instance_valid(earth) or not is_instance_valid(camera):
        status = Status.UNAVAILABLE
        fire_held = false
        _fire_pending = false
        return
    var center := camera.get_viewport().get_visible_rect().get_center()
    var origin := camera.project_ray_origin(center)
    aim_point = origin + camera.project_ray_normal(center) * aim_distance
    var ray := PhysicsRayQueryParameters3D.create(origin, aim_point, aim_mask, [_ship.get_rid()])
    ray.collide_with_areas = true
    ray.collide_with_bodies = true
    ray.hit_from_inside = true
    var hit := get_world_3d().direct_space_state.intersect_ray(ray)
    if not hit.is_empty():
        aim_point = hit.position
        var body: Object = hit.collider
        if body == earth:
            blocked = true
        elif body is Rock and not body.resolved:
            target = body
    if selected_weapon == Weapon.ROCKET and target == null and rocket_lock_radius_px > 0.0:
        var nearby := _rocket_lock(center, origin)
        if nearby != null:
            target = nearby
            aim_point = nearby.global_position
            blocked = false
    if not blocked and selected_weapon == Weapon.ROCKET:
        var launcher := get_node_or_null("RocketLauncher")
        if is_instance_valid(launcher) and launcher.has_method("is_earth_in_launch_path"):
            blocked = launcher.call("is_earth_in_launch_path", aim_point)
    if not blocked and selected_weapon == Weapon.LASER:
        var laser := get_node_or_null("LaserWeapon")
        if is_instance_valid(laser) and laser.has_method("sample_aim"):
            var sample: Dictionary = laser.call("sample_aim",aim_point)
            aim_point = sample.point
            target = sample.target
            blocked = sample.blocked
    if not blocked and selected_weapon == Weapon.ATTRACTOR:
        var attractor := get_node_or_null("AttractorWeapon")
        if is_instance_valid(attractor) and attractor.has_method("sample_aim"):
            var sample: Dictionary = attractor.call("sample_aim",aim_point)
            aim_point = sample.point
            target = sample.target
            blocked = sample.blocked
    var lasso_holding := false
    var lasso_charged := false
    var lasso_installed := false
    if selected_weapon == Weapon.LASSO:
        var lasso := get_node_or_null("LassoWeapon")
        if is_instance_valid(lasso) and lasso.has_method("sample_aim") and lasso.has_method("is_holding"):
            lasso_installed = true
            lasso_holding = lasso.call("is_holding")
            if lasso_holding:
                # Aim the throw independently of the captured asteroid.
                if lasso.has_method("sample_throw_aim"):
                    var sample: Dictionary = lasso.call("sample_throw_aim")
                    target = sample.target
                    aim_point = sample.point
                    blocked = sample.blocked
                    lasso_charged = lasso.call("is_fully_charged")
                else:
                    # Compatibility with the original fixed-orbit lasso.
                    target = lasso.get("captured") as Area3D
                    aim_point = target.global_position
                    blocked = false
                    lasso_charged = true
            elif not blocked:
                var sample: Dictionary = lasso.call("sample_aim",aim_point)
                aim_point = sample.point
                target = sample.target
                blocked = sample.blocked
    var readiness := _ready_states[selected_weapon]
    status = Status.BLOCKED if blocked else readiness
    if not blocked and readiness == Status.READY and is_instance_valid(target):
        status = Status.TARGET
    can_fire = not blocked and readiness == Status.READY
    if lasso_holding:
        status = Status.BLOCKED if blocked else (Status.TARGET if lasso_charged else Status.COOLDOWN)
        can_fire = false
    elif lasso_installed:
        can_fire = can_fire and is_instance_valid(target)
    if _fire_pending:
        if can_fire:
            fire_requested.emit(selected_weapon, target, aim_point)
            if debug_log:
                print("[WEAPON] Fire request: ", Weapon.keys()[selected_weapon], " target=", target)
        elif debug_log:
            print("[WEAPON] Fire rejected: ", Status.keys()[status])
    _fire_pending = false

# Only the rocket slot gets aim assistance. Direct reticle hits always win.
func _rocket_lock(center: Vector2, origin: Vector3) -> Rock:
    var launcher := get_node_or_null("RocketLauncher")
    if launcher == null or not launcher.has_method("is_earth_in_launch_path"):
        return null
    var resolver := launcher.get("resolver") as Node
    if not is_instance_valid(resolver) or not resolver.has_method("active_asteroids"):
        return null
    var best: Rock
    var score := rocket_lock_radius_px * rocket_lock_radius_px
    var space := get_world_3d().direct_space_state
    for candidate in resolver.call("active_asteroids"):
        var rock := candidate as Rock
        if not is_instance_valid(rock) or rock.resolved:
            continue
        var pos := rock.global_position
        if camera.is_position_behind(pos) or origin.distance_squared_to(pos) > aim_distance * aim_distance:
            continue
        var offset_sq := camera.unproject_position(pos).distance_squared_to(center)
        if offset_sq > score:
            continue
        # The rock must be visible from the camera, even against Earth's disk.
        var ray := PhysicsRayQueryParameters3D.create(origin, pos, aim_mask, [_ship.get_rid()])
        ray.collide_with_areas = true
        ray.hit_from_inside = true
        var hit := space.intersect_ray(ray)
        if hit.is_empty() or hit.collider != rock:
            continue
        if launcher.call("is_earth_in_launch_path", pos):
            continue
        score = offset_sq
        best = rock
    return best
