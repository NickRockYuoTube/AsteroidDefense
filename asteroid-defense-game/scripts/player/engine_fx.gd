extends Node3D
## Direct child of Ship. Each direct Marker3D owns an optional OmniLight3D.
## Marker local +Z is the exhaust direction. Keep the rig outside the imported GLB.

@export_group("Shared Neon")
## Assign the actual material already used by the ship, with emission enabled.
@export var neon_material: BaseMaterial3D
@export_range(1.0, 5.0, 0.05) var boost_emission_multiplier := 1.5
@export_group("Afterburner")
@export_range(0.01, 2.0, 0.01) var transition_time := 0.25
@export_range(0.0, 5.0, 0.01) var boost_light_energy := 0.4
@export_range(0.05, 10.0, 0.05) var boost_light_range := 2.0
@export_group("Exhaust")
@export var jets_enabled := true
@export var jet_color := Color("44dfff")
@export var boost_color := Color("b0faff")
@export_range(0.01, 1.0, 0.005) var jet_radius := 0.125
@export_range(0.0, 3.0, 0.01) var idle_length := 0.08
@export_range(0.0, 3.0, 0.01) var cruise_length := 0.38
@export_range(0.0, 5.0, 0.01) var boost_length := 1.25
@export_range(0.0, 0.15, 0.005) var ripple := 0.035

var _ship: CharacterBody3D
var _lights: Array[OmniLight3D] = []
var _base: Array[Vector2] = []
var _jets: Array[MeshInstance3D] = []
var _material: StandardMaterial3D
var _neon: BaseMaterial3D
var _base_emission := 1.0
var _boost := false
var _blend := 0.0
var _drive := 0.0
var _time := 0.0

func _ready() -> void:
    _ship = get_parent() as CharacterBody3D
    if _ship == null or not _ship.has_signal("boost_changed"):
        push_error("EngineFX needs to be a direct child of Ship (v07).")
        set_process(false)
        return
    _ship.connect("boost_changed", _on_boost)
    _boost = bool(_ship.get("is_boosting"))
    _neon = neon_material
    if _neon != null:
        _base_emission = _neon.emission_energy_multiplier
        if not _neon.emission_enabled:
            push_warning("EngineFX: enable Emission on the shared neon material.")
    _material = StandardMaterial3D.new()
    _material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    _material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
    _material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
    _material.cull_mode = BaseMaterial3D.CULL_DISABLED
    _material.vertex_color_use_as_albedo = true
    var plume := _make_plume()
    for point in get_children():
        if not point is Marker3D:
            continue
        for child in point.get_children():
            if child is OmniLight3D:
                _lights.append(child)
                _base.append(Vector2(child.light_energy, child.omni_range))
        var jet := MeshInstance3D.new()
        jet.name = "Exhaust"
        jet.mesh = plume
        jet.material_override = _material
        jet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
        point.add_child(jet)
        _jets.append(jet)
    if _jets.is_empty():
        push_warning("EngineFX: add Marker3D children for the nozzles.")
    _process(0.0)

func _on_boost(active: bool) -> void:
    _boost = active

func _process(delta: float) -> void:
    var running := _ship.is_physics_processing()
    var thrust := clampf(float(_ship.get("thrust_factor")), 0.0, 1.0)
    var forward := _ship.velocity.dot(-_ship.global_basis.z.normalized())
    var speed := maxf(float(_ship.get("move_speed")), 0.01)
    var power := clampf(forward / speed, 0.0, 1.0) if running else 0.0
    var step := delta / maxf(transition_time, 0.01)
    _drive = move_toward(_drive, power, step)
    _blend = move_toward(_blend, thrust if running and _boost else 0.0, step)
    var t := smoothstep(0.0, 1.0, _blend)
    _set_lighting(t)
    _time = fmod(_time + delta, TAU)
    var length := lerpf(lerpf(idle_length, cruise_length, _drive), boost_length, t)
    var tint := jet_color.lerp(boost_color, t)
    tint.a *= lerpf(lerpf(0.18, 0.52, _drive), 0.88, t)
    _material.albedo_color = tint
    for i in _jets.size():
        var jet := _jets[i]
        jet.visible = jets_enabled and length > 0.001 and running
        var pulse := 1.0 + ripple * sin(_time * 23.0 + 2.1 * i)
        var r := jet_radius * (1.0 + 0.15 * t)
        jet.scale = Vector3(r, r, maxf(0.001, length * pulse))

func _set_lighting(t: float) -> void:
    if _neon != null:
        _neon.emission_energy_multiplier = _base_emission * lerpf(1.0, boost_emission_multiplier, t)
    for i in _lights.size():
        if is_instance_valid(_lights[i]):
            _lights[i].light_energy = lerpf(_base[i].x, boost_light_energy, t)
            _lights[i].omni_range = lerpf(_base[i].y, boost_light_range, t)

func _exit_tree() -> void:
    # Do not keep a brightened shared resource after restarting the level.
    _set_lighting(0.0)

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
