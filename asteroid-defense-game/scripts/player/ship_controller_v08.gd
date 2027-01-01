extends "res://scripts/player/ship_controller_v07.gd"
## Adds a temporary translational anchor for the lasso, retaining v07 steering.
signal lasso_anchor_changed(active: bool)
var lasso_anchored := false

func set_lasso_anchor(active: bool) -> bool:
    if active and not is_physics_processing():
        return false
    if lasso_anchored == active:
        return true
    lasso_anchored = active
    _set_boosting(false)
    _boost_recovering = false
    velocity = Vector3.ZERO
    _last_input = Vector3.ZERO
    _remaining = Vector3.ZERO
    _glide_remaining = 0.0
    _glide_elapsed = 0.0
    _glide_direction = Vector3.ZERO
    lasso_anchor_changed.emit(active)
    return true

func _set_boosting(active: bool) -> void:
    super._set_boosting(active and not lasso_anchored)

func _flight_with_boost(local: Vector3, direction: Vector3, delta: float) -> Vector3:
    if lasso_anchored:
        return Vector3.ZERO
    return super._flight_with_boost(local,direction,delta)

func _apply_glide_assist(direction: Vector3, delta: float) -> void:
    if not lasso_anchored:
        super._apply_glide_assist(direction,delta)

func lock_controls() -> void:
    set_lasso_anchor(false)
    super.lock_controls()
