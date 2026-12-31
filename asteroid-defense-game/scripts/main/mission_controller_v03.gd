extends "res://scripts/main/mission_controller_v02.gd"


func _on_ship_body_collided(body: Object) -> void:
    # The Moon is now a harmless solid obstacle. ShipController handles the rebound.
    if body == moon:
        return
    super._on_ship_body_collided(body)
