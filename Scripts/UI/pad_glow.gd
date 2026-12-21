class_name PadGlow
extends Sprite2D
## A small additive brush. Keep the pad's color, energy and visibility controls.

@export var color: Color = Color.WHITE:
	set(value):
		color = value
		_update_tint()
@export var energy: float = 0.0:
	set(value):
		energy = value
		_update_tint()

var _light: PointLight2D

func _ready() -> void:
	if not FeatureFlags.sprite_glow_enabled:
		_light = PointLight2D.new()
		_light.texture = texture
		add_child(_light)
		self_modulate = Color.TRANSPARENT
		_update_tint()
		return
	var additive := CanvasItemMaterial.new()
	additive.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = additive
	_update_tint()

func _update_tint() -> void:
	if _light:
		_light.color = color
		_light.energy = energy
		return
	var tint: Color = color
	tint.a *= clampf(energy * 0.32, 0.0, 1.0)
	self_modulate = tint
