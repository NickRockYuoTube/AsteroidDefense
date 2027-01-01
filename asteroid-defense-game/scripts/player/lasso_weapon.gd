extends Node3D
## Harpoon/slingshot: reel one rock onto a forward orbit, rotate the anchored
## ship to aim, then launch it along the reticle. All motion goes via the resolver.
const Weapons = preload("res://scripts/player/weapon_controller.gd")
const Resolver = preload("res://scripts/other/asteroid/asteroid_resolver.gd")
const Rock = preload("res://scripts/other/asteroid/asteroid.gd")
const Power = preload("res://scripts/player/ship_power.gd")

signal capture_changed(active: bool)
signal asteroid_thrown(at: Vector3, motion: Vector3)
signal lasso_released(reason: StringName)
signal charge_changed(progress: float)

@export_group("References")
@export var resolver: Resolver
@export var power: Power
@export var muzzle: Marker3D

@export_group("Capture")
@export_range(1.0, 1000.0, 1.0, "or_greater") var capture_range := 60.0
## Minimum distance from the ship to the surface of an asteroid.
@export_range(0.0, 20.0, 0.5) var ship_clearance := 4.0
@export_range(0.0, 100.0, 0.5) var capture_energy := 5.0
@export_range(0.0, 100.0, 0.5) var capture_heat := 3.0
@export_group("Sling")
## Orbit plane in front of the hull and perpendicular to the view direction.
@export_range(5.0, 60.0, 0.5) var spin_distance := 16.0
@export_range(1.0, 20.0, 0.5) var spin_radius := 5.5
@export_range(1.0, 720.0, 1.0) var spin_speed := 270.0
@export_range(1.0, 250.0, 1.0, "or_greater") var reel_speed := 95.0
@export_range(0.0, 2.0, 0.01) var reel_ramp_time := 0.12
@export_range(0.01, 3.0, 0.05) var charge_time := 0.75
@export_range(1.0, 200.0, 1.0, "or_greater") var minimum_throw_speed := 45.0
@export_range(1.0, 200.0, 1.0, "or_greater") var throw_speed := 100.0
@export_range(0.0, 10.0, 0.05) var cooldown := 0.4
@export_range(0.0, 1000.0, 0.5) var energy_per_second := 15.0
@export_range(0.0, 1000.0, 0.5) var heat_per_second := 17.0

@export_group("Temporary FX")
@export var tether_color := Color("f6dc76")
@export_range(0.005, 0.5, 0.005) var tether_radius := 0.045
@export_range(0.0, 10.0, 0.1) var tether_emission := 1.5
@export var show_throw_preview := true
@export_range(1.0, 100.0, 1.0) var preview_length := 14.0
@export var debug_log := true

var captured: Rock
var _captured_id := 0
var _weapons: Weapons
var _ship: CharacterBody3D
var _timer := 0.0
var _center := Vector3.ZERO
var _angle := 0.0
var _hold_elapsed := 0.0
var charge_progress := 0.0
var _throw_direction := Vector3.FORWARD
var _throw_blocked := false
var _tether_material: StandardMaterial3D
var _tether: MeshInstance3D
var _preview: MeshInstance3D
var _preview_mesh: ImmediateMesh

func _ready() -> void:
    _weapons = get_parent() as Weapons
    if not is_instance_valid(_weapons):
        push_error("LassoWeapon must be a child of WeaponController.")
        set_physics_process(false)
        set_process(false)
        return
    _ship = _weapons.get_parent() as CharacterBody3D
    if not is_instance_valid(_ship):
        push_error("LassoWeapon: WeaponController must be a child of Ship.")
        set_physics_process(false)
        set_process(false)
        return
    if not is_instance_valid(resolver):
        resolver = _ship.get_parent().get_node_or_null("AsteroidResolver") as Resolver
    if not is_instance_valid(power):
        power = _ship.get_node_or_null("ShipPower") as Power
    if not is_instance_valid(muzzle):
        muzzle = get_node_or_null("Muzzle") as Marker3D
    if not _configured():
        push_warning("LassoWeapon: needs ship_controller_v08.gd, AsteroidResolver, ShipPower and Muzzle.")
    # Prepare the next chord before the resolver moves the asteroids (priority 0).
    process_physics_priority = -10
    _weapons.fire_requested.connect(_on_fire)
    if is_instance_valid(resolver):
        resolver.asteroid_resolved.connect(_on_asteroid_resolved)
        resolver.asteroid_contact.connect(_on_asteroid_contact)
    _make_fx()
    _publish_status()

func _configured() -> bool:
    return is_instance_valid(_ship) and _ship.has_method("set_lasso_anchor") \
        and is_instance_valid(resolver) and is_instance_valid(power) and is_instance_valid(muzzle)

func is_holding() -> bool:
    return _captured_id != 0 and is_instance_valid(captured) and not captured.resolved

func _publish_status() -> void:
    if not is_instance_valid(_weapons):
        return
    var state := Weapons.Status.READY
    if not _configured() or not power.can_use_energy_weapon() or power.energy < capture_energy:
        state = Weapons.Status.UNAVAILABLE
    elif _timer > 0.00001:
        state = Weapons.Status.COOLDOWN
    _weapons.set_weapon_status(Weapons.Weapon.LASSO,state)

func _in_capture_range(rock: Rock) -> bool:
    if not is_instance_valid(rock) or rock.resolved or rock.movement_suspended or rock.config == null:
        return false
    if rock.get_parent() != resolver.asteroid_container:
        return false
    var distance := rock.global_position.distance_to(_ship.global_position)
    return distance <= capture_range and distance >= ship_clearance + rock.config.radius

## Aim check from the physical emitter, preserving the common Earth block.
func sample_aim(camera_point: Vector3) -> Dictionary:
    if not _configured():
        return {"point":camera_point, "target":null, "blocked":false}
    var origin := muzzle.global_position
    var direction := (camera_point - origin).normalized()
    if direction.is_zero_approx():
        direction = -_ship.global_basis.z.normalized()
    # The emitter can be slightly offset from the centre used for the range check.
    var end := origin + direction * (capture_range + origin.distance_to(_ship.global_position))
    var ray := PhysicsRayQueryParameters3D.create(origin,end,_weapons.aim_mask,[_ship.get_rid()])
    ray.collide_with_areas = true
    ray.collide_with_bodies = true
    ray.hit_from_inside = true
    var hit := get_world_3d().direct_space_state.intersect_ray(ray)
    var target: Rock
    var blocked := false
    if not hit.is_empty():
        end = hit.position
        blocked = hit.collider == _weapons.earth
        if hit.collider is Rock and _in_capture_range(hit.collider):
            target = hit.collider
    return {"point":end,"target":target,"blocked":blocked}

func _on_fire(slot: int,target: Area3D,_point: Vector3) -> void:
    if slot != Weapons.Weapon.LASSO or _captured_id != 0 or _timer > 0.00001:
        return
    if not _configured() or not _weapons.flight_active() or _weapons.blocked or not _weapons.fire_held:
        return
    var rock := target as Rock
    if not _in_capture_range(rock) or not power.can_use_energy_weapon() or power.energy < capture_energy:
        return
    if not power.consume(capture_energy,capture_heat):
        return
    if not _ship.call("set_lasso_anchor",true):
        return
    _center = _ship.global_position
    var camera := _weapons.camera
    var offset := rock.global_position - _sling_center(rock)
    var side := offset.dot(camera.global_basis.x)
    var up := offset.dot(camera.global_basis.y)
    _angle = atan2(up,side) if Vector2(side,up).length() > 0.1 else 0.0
    _hold_elapsed = 0.0
    _set_charge(0.0)
    _throw_direction = -camera.global_basis.z.normalized()
    _throw_blocked = false
    captured = rock
    _captured_id = rock.get_instance_id()
    rock.player_affected = true
    capture_changed.emit(true)
    if debug_log and OS.is_debug_build():
        print("[LASSO] Harpooned")

func _sling_center(rock: Rock) -> Vector3:
    var camera := _weapons.camera
    var forward := -camera.global_basis.z.normalized()
    # Offset the orbit onto the actual camera axis, not the hull axis.
    # This leaves the reticle near the centre of the swing.
    return _center + (_weapons.camera.global_position - _center).slide(forward) \
        + forward * (spin_distance + rock.config.radius * 0.5)

func _sling_radius(rock: Rock) -> float:
    return maxf(spin_radius, rock.config.radius + 1.5)

func _set_charge(value: float) -> void:
    var next := clampf(value,0.0,1.0)
    if not is_equal_approx(charge_progress,next):
        charge_progress = next
        charge_changed.emit(charge_progress)

func is_fully_charged() -> bool:
    return charge_progress >= 0.9999

func current_throw_speed() -> float:
    return lerpf(minimum_throw_speed,maxf(minimum_throw_speed,throw_speed),charge_progress)

func _physics_process(delta: float) -> void:
    _timer = maxf(0.0,_timer - delta)
    if _captured_id != 0:
        if not is_holding():
            _finish(false,&"target_lost")
        elif not _configured() or not _weapons.flight_active():
            _finish(false,&"flight_inactive")
        elif _weapons.selected_weapon != Weapons.Weapon.LASSO:
            _finish(true,&"weapon_changed")
        elif not Input.is_action_pressed("fire") or not _weapons.fire_held:
            _finish(true,&"released")
        elif not _ship.get("lasso_anchored") or _ship.global_position.distance_to(_center) > 0.05:
            _finish(false,&"anchor_displaced")
        elif not power.consume(energy_per_second * delta,heat_per_second * delta):
            _finish(false,&"power")
        elif not power.can_use_energy_weapon():
            _finish(false,&"power")
        else:
            _hold_elapsed += delta
            _set_charge(_hold_elapsed / maxf(charge_time,0.01))
            # Spin immediately, even while the harpoon is reeling in.
            var ramp := 1.0 if reel_ramp_time <= 0.0 else smoothstep(0.0,1.0,_hold_elapsed / reel_ramp_time)
            _angle = fposmod(_angle + deg_to_rad(spin_speed) * delta * ramp,TAU)
            _reel_step(delta,ramp)
    _publish_status()

func _reel_step(delta: float,ramp: float) -> void:
    var camera := _weapons.camera
    var radius := _sling_radius(captured)
    var goal := _sling_center(captured) + (camera.global_basis.x * cos(_angle) \
        + camera.global_basis.y * sin(_angle)) * radius
    var max_step := reel_speed * ramp * delta
    var current := captured.global_position - _center
    var wanted := goal - _center
    var current_distance := current.length()
    var wanted_distance := wanted.length()
    if current_distance <= 0.001 or wanted_distance <= 0.001:
        return
    # Follow the forward orbit around the *outside* of the ship when the
    # pilot turns, rather than dragging the asteroid on a chord through it.
    var a := current / current_distance
    var b := wanted / wanted_distance
    var angle := acos(clampf(a.dot(b),-1.0,1.0))
    var axis := a.cross(b)
    if axis.length_squared() < 0.0000001:
        axis = a.cross(camera.global_basis.y)
        if axis.length_squared() < 0.0000001:
            axis = a.cross(camera.global_basis.x)
    var angle_step := minf(angle,max_step / maxf(maxf(current_distance,wanted_distance),0.01))
    var next_direction := a.rotated(axis.normalized(),angle_step) if angle > 0.00001 else b
    var next_distance := move_toward(current_distance,wanted_distance,max_step)
    var next_offset := next_direction * next_distance
    # Resolver retains every collider and sweeps the limited movement.
    captured.velocity = (next_offset-current).limit_length(max_step) / maxf(delta,0.00001)

## Reticle ray excludes the carried rock, so a large asteroid cannot aim at itself.
## The second ray checks the actual throw from the rock, including own hull.
func sample_throw_aim() -> Dictionary:
    var camera := _weapons.camera
    var center := camera.get_viewport().get_visible_rect().get_center()
    var origin := camera.project_ray_origin(center)
    var forward := camera.project_ray_normal(center)
    var point := origin + forward * _weapons.aim_distance
    var blocked := false
    var target: Rock
    if not is_holding():
        return {"point":point,"target":null,"blocked":false,"direction":forward}
    var space := get_world_3d().direct_space_state
    var ray := PhysicsRayQueryParameters3D.create(origin,point,_weapons.aim_mask,[_ship.get_rid(),captured.get_rid()])
    ray.collide_with_areas = true
    ray.collide_with_bodies = true
    ray.hit_from_inside = true
    var hit := space.intersect_ray(ray)
    if not hit.is_empty():
        point = hit.position
        blocked = hit.collider == _weapons.earth
        if hit.collider is Rock and not hit.collider.resolved:
            target = hit.collider
            point = target.global_position
    var at := captured.global_position
    var direction := (point - at).normalized()
    if direction.is_zero_approx():
        direction = forward
    if not blocked:
        # Never deliberately sling through the hull or at the Earth.
        # The normal resolver still handles incidental collisions in flight.
        var end := point
        if end.distance_squared_to(at) < 0.00001:
            end = at + direction * _weapons.aim_distance
        var path := PhysicsRayQueryParameters3D.create(at,end,_weapons.aim_mask | _ship.collision_layer,[captured.get_rid()])
        path.collide_with_areas = true
        path.collide_with_bodies = true
        path.hit_from_inside = true
        var obstacle := space.intersect_ray(path)
        blocked = not obstacle.is_empty() and (obstacle.collider == _weapons.earth or obstacle.collider == _ship)
    _throw_direction = direction
    _throw_blocked = blocked
    return {"point":point,"target":target,"blocked":blocked,"direction":direction}

func _on_asteroid_resolved(id: int,reason: StringName) -> void:
    if id == _captured_id:
        _finish(false,reason)

func _on_asteroid_contact(id: int) -> void:
    if id == _captured_id:
        # A surviving rock already has the resolver's rebound velocity.
        # Do not overwrite that result or continue forcing its orbit.
        _finish(false,&"collision")

func _finish(throw_it: bool,reason: StringName) -> void:
    if _captured_id == 0:
        return
    var thrown := throw_it and is_holding()
    var at := Vector3.ZERO
    var motion := Vector3.ZERO
    if thrown:
        var sample := sample_throw_aim()
        if sample.blocked:
            thrown = false
            reason = &"blocked"
        else:
            at = captured.global_position
            motion = sample.direction * current_throw_speed()
            captured.velocity = motion
            captured.player_affected = true
    # On a blocked or emergency release, retain the rock's current velocity.
    # On physical contact, retain the normal resolver's rebound.
    captured = null
    _captured_id = 0
    _set_charge(0.0)
    _timer = cooldown
    if is_instance_valid(_ship) and _ship.has_method("set_lasso_anchor"):
        _ship.call("set_lasso_anchor",false)
    if is_instance_valid(_tether):
        _tether.hide()
    if is_instance_valid(_preview):
        _preview.hide()
    _publish_status()
    capture_changed.emit(false)
    if thrown:
        asteroid_thrown.emit(at,motion)
    lasso_released.emit(reason)
    if debug_log and OS.is_debug_build():
        print("[LASSO] Released: ",reason," | thrown: ",thrown)

func _exit_tree() -> void:
    if _captured_id != 0:
        # This also handles removing the prefab during a running mission.
        if is_instance_valid(_ship) and _ship.has_method("set_lasso_anchor"):
            _ship.call("set_lasso_anchor",false)
        captured = null
        _captured_id = 0

func _make_fx() -> void:
    _tether = MeshInstance3D.new()
    _tether.name = "TetherPreview"
    var mesh := CylinderMesh.new()
    mesh.top_radius = tether_radius
    mesh.bottom_radius = tether_radius
    mesh.height = 1.0
    mesh.radial_segments = 8
    mesh.rings = 0
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_color = tether_color
    mat.emission_enabled = true
    mat.emission = tether_color
    mat.emission_energy_multiplier = tether_emission
    mesh.material = mat
    _tether_material = mat
    _tether.mesh = mesh
    _tether.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(_tether)
    _tether.top_level = true
    _tether.hide()
    _preview = MeshInstance3D.new()
    _preview.name = "ThrowPreview"
    _preview_mesh = ImmediateMesh.new()
    _preview.mesh = _preview_mesh
    var line_mat := StandardMaterial3D.new()
    line_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    line_mat.albedo_color = tether_color
    _preview.material_override = line_mat
    _preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(_preview)
    _preview.top_level = true
    _preview.hide()

func _process(_delta: float) -> void:
    if not is_holding() or not is_instance_valid(muzzle) or not is_instance_valid(_tether):
        return
    var end := captured.global_position
    var origin := muzzle.global_position
    var y := (end-origin).normalized()
    var length := origin.distance_to(end)
    if length <= 0.0001:
        _tether.hide()
    else:
        var ref := Vector3.UP if absf(y.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
        var x := ref.cross(y).normalized()
        var z := x.cross(y).normalized()
        _tether.global_transform = Transform3D(Basis(x,y*length,z),(end+origin)*0.5)
        _tether.show()
    _tether_material.emission_energy_multiplier = tether_emission * lerpf(0.7,1.7,charge_progress)
    if not show_throw_preview or _throw_blocked:
        _preview.hide()
        return
    var dir := _throw_direction
    var base := dir * captured.config.radius
    var tip := base + dir * preview_length * lerpf(0.4,1.0,charge_progress)
    var wing := minf(1.2,preview_length * 0.2)
    var reference := _weapons.camera.global_basis.y if absf(dir.dot(_weapons.camera.global_basis.y)) < 0.98 else _weapons.camera.global_basis.x
    var side := reference.cross(dir).normalized()
    _preview.global_transform = Transform3D(Basis.IDENTITY,end)
    _preview_mesh.clear_surfaces()
    _preview_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
    _preview_mesh.surface_add_vertex(base)
    _preview_mesh.surface_add_vertex(tip)
    for sign_value in [-1.0,1.0]:
        _preview_mesh.surface_add_vertex(tip)
        _preview_mesh.surface_add_vertex(tip - dir * wing + side * wing * 0.6 * sign_value)
    _preview_mesh.surface_end()
    _preview.show()
