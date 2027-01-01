extends Node3D
## Visual RCS for Ship v07. Blue (+Z) axis of each marker points out of its nozzle.
@export_range(0.01, 2.0, 0.01) var jet_length := 0.32
@export_range(0.005, 0.3, 0.005) var jet_radius := 0.05
@export var jet_color := Color("b9efff")
@export_range(0.05, 0.6, 0.01) var pulse_period := 0.19
@export_range(0.1, 1.0, 0.05) var duty := 0.65
@export_range(1.0, 180.0, 1.0) var full_turn_deg := 42.0
@export_range(0.0, 10.0, 0.1) var dead_zone_deg := 1.5
@export var preview_all := false

var ship: CharacterBody3D
var previous: Basis
var jets: Array[MeshInstance3D] = []
var forces: Array[Vector3] = []
var torques: Array[Vector3] = []
var levels: Array[float] = []
var clock := 0.0
var _material: StandardMaterial3D

func _ready() -> void:
    ship = get_parent() as CharacterBody3D
    if not ship or not ship.has_signal("boost_changed"):
        push_error("Place RCSFX directly under Ship v07.")
        set_physics_process(false)
        return
    previous = ship.global_basis.orthonormalized()
    _material = StandardMaterial3D.new()
    _material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    _material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    _material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
    _material.cull_mode = BaseMaterial3D.CULL_DISABLED
    _material.vertex_color_use_as_albedo = true
    var plume := _make_plume()
    _material.albedo_color = jet_color
    plume.surface_set_material(0, _material)
    for block in get_children():
        if not block is Node3D:
            continue
        var arm: Vector3 = (transform.basis * block.position).normalized()
        for point in block.get_children():
            if not point is Marker3D:
                continue
            var jet := MeshInstance3D.new()
            jet.name = "Puff"
            jet.mesh = plume
            jet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
            jet.hide()
            point.add_child(jet)
            jets.append(jet)
            levels.append(0.0)
            var force: Vector3 = -(transform.basis * block.basis * point.basis.z).normalized()
            # Axial ports handle pitch/yaw. Side ports handle strafing and roll.
            var axial := absf(force.z) > 0.5
            forces.append(Vector3.ZERO if axial else Vector3(force.x, force.y, 0).normalized())
            var moment := arm.cross(force)
            torques.append(Vector3(moment.x, moment.y, 0).normalized() if axial else Vector3(0,0,signf(moment.z)))

func _physics_process(delta: float) -> void:
    var current := ship.global_basis.orthonormalized()
    var q := (previous.inverse() * current).get_rotation_quaternion()
    previous = current
    if q.w < 0:
        q = -q
    var rate := Vector3(q.x,q.y,q.z) * (2.0 / maxf(delta,0.00001))
    var move := Vector3.ZERO
    var turn := Vector3.ZERO
    var live: bool = ship.is_physics_processing() and ship.call("_flight_input_active")
    if live and not ship.get("is_boosting"):
        move = Vector3(Input.get_axis("move_left","move_right"), Input.get_axis("move_down","move_up"),0).limit_length()
        for i in 3:
            var degrees := rad_to_deg(rate[i])
            if absf(degrees) > dead_zone_deg:
                turn[i] = clampf(degrees / full_turn_deg,-1.0,1.0)
    var active := preview_all or not (move.is_zero_approx() and turn.is_zero_approx())
    if not active:
        clock = 0.0
    var on := clock < pulse_period * duty
    if active:
        clock = fmod(clock + delta, pulse_period)
    for i in jets.size():
        var target := clampf(forces[i].dot(move) + torques[i].dot(turn),0.0,1.0)
        if preview_all:
            target = 1.0
        elif not on:
            target = 0.0
        else:
            target *= float(ship.get("thrust_factor"))
        levels[i] = move_toward(levels[i],target,delta * (35.0 if target > levels[i] else 18.0))
        var power := levels[i]
        jets[i].visible = power > 0.005
        if jets[i].visible:
            var r := jet_radius * sqrt(power)
            jets[i].scale = Vector3(r,r,jet_length * power)

func _make_plume() -> ArrayMesh:
    # Two tapered translucent shells with a fading tip, shared by every nozzle.
    var st := SurfaceTool.new()
    st.begin(Mesh.PRIMITIVE_TRIANGLES)
    for shell in [1.0, 0.52]:
        var core: bool = shell < 0.8
        for i in 16:
            for k in 4:
                for corner in [0, 1, 2, 2, 1, 3]:
                    var index: int = k + (corner >> 1)
                    var angle: float = TAU * (i + (corner & 1)) / 16.0
                    var z: float = [0.0, 0.13, 0.43, 0.76, 1.0][index]
                    var radius: float = [0.86, 1.0, 0.77, 0.39, 0.015][index] * shell
                    var alpha: float = [0.68, 0.61, 0.36, 0.12, 0.0][index]
                    st.set_color(Color(1,1,1,alpha) if core else Color(0.24,0.78,1,alpha * 0.65))
                    st.add_vertex(Vector3(cos(angle)*radius, sin(angle)*radius, z*(0.68 if core else 1.0)))
    return st.commit()
