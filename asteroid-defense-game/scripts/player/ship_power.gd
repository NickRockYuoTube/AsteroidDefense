extends Node
## Shared energy and heat storage for energy weapons. Test recovery is temporary.
signal power_changed(energy: float, max_energy: float, heat: float, max_heat: float)
signal availability_changed(energy_depleted: bool, overheated: bool)

@export_group("Capacity")
@export_range(1.0, 1000.0, 1.0, "or_greater") var max_energy := 100.0
@export_range(1.0, 1000.0, 1.0, "or_greater") var max_heat := 100.0
@export_range(0.01, 1.0, 0.01) var energy_restart_fraction := 0.15
@export_range(0.0, 0.99, 0.01) var heat_restart_fraction := 0.55

@export_group("Test Recovery")
## Later replace these constant rates with solar charge and shadow cooling.
@export var test_recovery_enabled := true
@export_range(0.0, 1000.0, 0.5) var test_energy_recharge := 18.0
@export_range(0.0, 1000.0, 0.5) var test_heat_cooling := 35.0
@export_range(0.0, 5.0, 0.05) var recovery_delay := 0.25
@export var debug_log := true

var energy := 0.0
var heat := 0.0
var energy_depleted := false
var overheated := false
var _recovery_wait := 0.0
var _ship: CharacterBody3D

func _ready() -> void:
    _ship = get_parent() as CharacterBody3D
    if not is_instance_valid(_ship):
        push_error("ShipPower must be a child of Ship.")
        set_physics_process(false)
        return
    energy = max_energy
    heat = 0.0
    process_physics_priority = 17
    _publish()

func can_use_energy_weapon() -> bool:
    return is_instance_valid(_ship) and _ship.is_physics_processing() and not energy_depleted and not overheated

## Returns false if the action cannot be paid for. A successful action may
## reach the heat cap and latch the lockout immediately afterwards.
func consume(energy_cost: float, heat_gain: float) -> bool:
    if not can_use_energy_weapon():
        return false
    var e := maxf(energy_cost, 0.0)
    if energy + 0.00001 < e:
        energy_depleted = true
        _recovery_wait = recovery_delay
        _notify_availability()
        return false
    energy = clampf(energy - e, 0.0, max_energy)
    heat = clampf(heat + maxf(heat_gain,0.0), 0.0,max_heat)
    _recovery_wait = recovery_delay
    _refresh_locks()
    _publish()
    return true

## Shared API for future solar charging and cooling.
func recover(energy_gain: float, heat_removed: float) -> void:
    var old_e := energy
    var old_h := heat
    energy = clampf(energy + maxf(energy_gain,0.0),0.0,max_energy)
    heat = clampf(heat - maxf(heat_removed,0.0),0.0,max_heat)
    _refresh_locks()
    if old_e != energy or old_h != heat:
        _publish()

func _physics_process(delta: float) -> void:
    if not is_instance_valid(_ship) or not _ship.is_physics_processing():
        return
    _recovery_wait = maxf(0.0, _recovery_wait - delta)
    if test_recovery_enabled and _recovery_wait <= 0.0:
        recover(test_energy_recharge * delta, test_heat_cooling * delta)

func _refresh_locks() -> void:
    var old_empty := energy_depleted
    var old_hot := overheated
    if energy_depleted:
        if energy >= max_energy * clampf(energy_restart_fraction,0.01,1.0):
            energy_depleted = false
    elif energy <= 0.00001:
        energy_depleted = true
    if overheated:
        if heat <= max_heat * clampf(heat_restart_fraction,0.0,0.99):
            overheated = false
    elif heat >= max_heat - 0.00001:
        overheated = true
    if old_empty != energy_depleted or old_hot != overheated:
        _notify_availability()

func _notify_availability() -> void:
    availability_changed.emit(energy_depleted,overheated)
    if debug_log:
        print("[POWER] Energy: %.1f/%.1f | Heat: %.1f/%.1f | Depleted: %s | Overheated: %s" %
            [energy,max_energy,heat,max_heat,energy_depleted,overheated])

func _publish() -> void:
    power_changed.emit(energy,max_energy,heat,max_heat)
