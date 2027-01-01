extends CanvasLayer

const Weapons = preload("res://scripts/player/weapon_controller.gd")

@export_group("Textures")
@export var lasso: Texture2D
@export var rocket: Texture2D
@export var laser: Texture2D
@export var attractor: Texture2D
@export var forbidden: Texture2D
@export_group("Appearance")
@export var size_px := 64.0
@export var ready_color := Color(1,1,1,0.8)
@export var target_color := Color("71ff87")
@export var cooldown_color := Color("ffd66e")
@export var unavailable_color := Color("ff5757")
@export_range(0.01, 0.5, 0.01) var switch_time := 0.12

@onready var rect: TextureRect = $Crosshair
@onready var weapons: Weapons = get_parent() as Weapons
var _last_weapon := -1
var _last_status := -1
var _blend := 1.0

func _ready() -> void:
    if weapons == null:
        push_error("Crosshair must be a child of WeaponController.")
        set_process(false)

func _process(delta: float) -> void:
    rect.visible = weapons.flight_active()
    if not rect.visible:
        return
    var state := weapons.status
    var selected := weapons.selected_weapon
    if selected != _last_weapon:
        _blend = 0.0
        _last_weapon = selected
    if state != _last_status or _blend == 0.0:
        rect.texture = forbidden if state == Weapons.Status.BLOCKED else [lasso,rocket,laser,attractor][selected]
        _last_status = state
    var tint: Color = [ready_color,target_color,cooldown_color,unavailable_color,unavailable_color][state]
    rect.modulate = tint if state == Weapons.Status.BLOCKED else rect.modulate.lerp(tint,1.0-exp(-20.0*delta))
    _blend = move_toward(_blend,1.0,delta / switch_time)
    var s := size_px * lerpf(1.12,1.0,smoothstep(0.0,1.0,_blend))
    rect.offset_left = -s/2.0
    rect.offset_top = -s/2.0
    rect.offset_right = s/2.0
    rect.offset_bottom = s/2.0
