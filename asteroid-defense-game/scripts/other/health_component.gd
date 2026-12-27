extends Node

signal health_changed(hp: int, max_hp: int)
signal depleted

@export_range(1, 10000, 1, "or_greater") var max_hp: int = 100
var hp: int = 0


func _ready() -> void:
    max_hp = maxi(1, max_hp)
    hp = max_hp
    health_changed.emit(hp, max_hp)


func apply_damage(amount: int) -> int:
    if amount <= 0 or hp <= 0:
        return 0

    var previous_hp := hp
    hp = maxi(0, hp - amount)
    health_changed.emit(hp, max_hp)

    if hp == 0:
        depleted.emit()

    return previous_hp - hp


func is_alive() -> bool:
    return hp > 0
