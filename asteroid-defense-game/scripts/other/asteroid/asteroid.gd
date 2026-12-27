extends Area3D

const Config = preload("res://scripts/other/asteroid/asteroid_config.gd")

@export var config: Config
@export var direction := Vector3.FORWARD
@export var player_affected := false

var velocity := Vector3.ZERO
var resolved := false
var movement_suspended := false
var sibling_group := 0
var sibling_grace := 0.0
var _cast: ShapeCast3D

@onready var collider: CollisionShape3D = $CollisionShape3D
@onready var visual: Node3D = $Visual


func _ready() -> void:
    if config == null:
        push_error("Asteroid: assign an AsteroidConfig.")
        collision_layer = 0
        return

    # Every asteroid owns its sphere, so resizing one cannot resize others.
    var sphere := SphereShape3D.new()
    sphere.radius = config.radius
    collider.shape = sphere
    collider.disabled = false
    collision_layer = 1 << 1 # Layer 2: asteroids (weapon queries).
    collision_mask = 0
    monitoring = false

    # Use a sphere sweep against physical Ship and celestial bodies.
    _cast = ShapeCast3D.new()
    _cast.name = "BodySweep"
    _cast.shape = sphere
    _cast.enabled = false
    _cast.collision_mask = (1 << 0) | (1 << 2)
    _cast.collide_with_bodies = true
    _cast.collide_with_areas = false
    _cast.max_results = 8
    add_child(_cast)

    if config.model != null:
        # Imported model should already match the intended origin and scale.
        var model := config.model.instantiate() as Node3D
        if model != null:
            model.scale *= config.model_scale
            visual.add_child(model)
    if visual.get_child_count() == 0:
        var mesh := SphereMesh.new()
        mesh.radius = config.radius
        mesh.height = config.radius * 2.0
        mesh.radial_segments = 8
        mesh.rings = 4
        var mat := StandardMaterial3D.new()
        mat.albedo_color = [Color("c9b8a5"), Color("aa947e"), Color("816a59")][config.size]
        mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
        mesh.material = mat
        var instance := MeshInstance3D.new()
        instance.mesh = mesh
        visual.add_child(instance)
    velocity = direction.normalized() * config.speed


func displacement(delta: float) -> Vector3:
    return Vector3.ZERO if movement_suspended else velocity * delta


func find_body_hit(motion: Vector3) -> Dictionary:
    if _cast == null:
        return {}
    # A zero-length sweep detects an existing overlap, including a stationary rock.
    var overlap := PhysicsShapeQueryParameters3D.new()
    overlap.shape = _cast.shape
    overlap.transform = _cast.global_transform
    overlap.collision_mask = _cast.collision_mask
    overlap.collide_with_bodies = true
    overlap.collide_with_areas = false
    var contacts := get_world_3d().direct_space_state.intersect_shape(overlap, 8)
    if not contacts.is_empty():
        return {"body": contacts[0].collider, "t": 0.0}

    if motion.is_zero_approx():
        return {}
    _cast.target_position = _cast.global_basis.inverse() * motion
    _cast.force_shapecast_update()
    if _cast.is_colliding():
        return {
            "body": _cast.get_collider(0),
            "t": clampf(_cast.get_closest_collision_unsafe_fraction(), 0.0, 1.0)
        }
    return {}
