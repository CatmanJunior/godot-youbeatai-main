class_name KlappySprite
extends AnimatedSprite2D

const HEAD_ORIGIN := Vector2(-70.5, -105.5)
# Bulb centers in sprite-local pixels, measured on the trimmed Gameplay.tres frames.
const BULB_CENTERS: Dictionary = {
	&"clap_stomp": [
		Vector2(3, -77), Vector2(-5, -76), Vector2(-19, -72), Vector2(-28, -68), Vector2(-28, -69),
		Vector2(-22, -71), Vector2(-19, -72), Vector2(-19, -72), Vector2(-16, -73), Vector2(-6, -76),
		Vector2(7, -78), Vector2(9, -78), Vector2(3, -77), Vector2(3, -77), Vector2(3, -77),
		Vector2(3, -77), Vector2(3, -77), Vector2(3, -77), Vector2(3, -77), Vector2(3, -77),
		Vector2(3, -77), Vector2(3, -77), Vector2(3, -77), Vector2(3, -77),
	],
	&"interpertation_animation": [
		Vector2(2, -73), Vector2(2, -73), Vector2(2, -72), Vector2(1, -72), Vector2(0, -72),
		Vector2(-1, -71), Vector2(-2, -71), Vector2(-2, -71), Vector2(-2, -71), Vector2(-2, -71),
		Vector2(-2, -70), Vector2(-2, -70), Vector2(-2, -70), Vector2(-2, -70), Vector2(-1, -70),
		Vector2(-1, -70), Vector2(0, -70), Vector2(2, -70), Vector2(3, -70), Vector2(4, -70),
		Vector2(6, -70), Vector2(7, -70), Vector2(8, -70), Vector2(8, -70), Vector2(8, -70),
		Vector2(8, -69), Vector2(8, -69), Vector2(8, -69), Vector2(8, -69), Vector2(8, -69),
		Vector2(8, -69), Vector2(8, -69), Vector2(8, -69), Vector2(7, -69), Vector2(6, -68),
		Vector2(4, -68), Vector2(2, -68), Vector2(0, -67), Vector2(-1, -67), Vector2(-1, -66),
		Vector2(0, -66), Vector2(3, -66), Vector2(6, -66), Vector2(10, -66), Vector2(14, -73),
		Vector2(16, -89), Vector2(13, -112), Vector2(5, -133), Vector2(-8, -143), Vector2(-22, -133),
		Vector2(-33, -109), Vector2(-37, -80), Vector2(-36, -62), Vector2(-26, -53), Vector2(-15, -55),
		Vector2(1, -56), Vector2(12, -56), Vector2(16, -56), Vector2(16, -56), Vector2(16, -56),
		Vector2(16, -56), Vector2(16, -56), Vector2(16, -56), Vector2(16, -56), Vector2(16, -56),
		Vector2(16, -56), Vector2(16, -56), Vector2(16, -56), Vector2(16, -56), Vector2(16, -56),
		Vector2(16, -56), Vector2(16, -56), Vector2(16, -56), Vector2(17, -57), Vector2(19, -58),
		Vector2(17, -61), Vector2(12, -64), Vector2(9, -64), Vector2(5, -68), Vector2(3, -69),
	],
	&"stamp_animation_single": [
		Vector2(1, -76), Vector2(-7, -74), Vector2(-21, -70), Vector2(-30, -66), Vector2(-30, -67),
		Vector2(-24, -69), Vector2(-22, -70), Vector2(-22, -70), Vector2(-19, -71), Vector2(-8, -74),
		Vector2(4, -77), Vector2(6, -77), Vector2(1, -76), Vector2(1, -76), Vector2(1, -76),
		Vector2(1, -76), Vector2(1, -76), Vector2(1, -76), Vector2(1, -76), Vector2(1, -76),
		Vector2(1, -76), Vector2(1, -76), Vector2(1, -76), Vector2(1, -76),
	],
	&"suddle_looking_03": [
		Vector2(2, -74), Vector2(2, -74), Vector2(2, -74), Vector2(2, -75), Vector2(1, -76),
		Vector2(1, -77), Vector2(1, -78), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79),
		Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79),
		Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79),
		Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79),
		Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79),
		Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -79), Vector2(1, -78),
		Vector2(1, -77), Vector2(1, -76), Vector2(2, -75), Vector2(2, -74), Vector2(2, -74),
	],
}
const BULB_SHADER: Shader = preload("res://Scripts/Klappy/bulb.gdshader")
const GESTURES: Dictionary[int, StringName] = {
	KlappyAnimations.AnimationType.CLAP_STOMP: &"clap_stomp",
	KlappyAnimations.AnimationType.CLAP: &"clap_solo",
	KlappyAnimations.AnimationType.STAMP: &"stamp_animation_single",
	KlappyAnimations.AnimationType.HAPPY: &"interpertation_animation",
	KlappyAnimations.AnimationType.SAD: &"suddle_looking_03",
}
var _talking: bool = false
var _bulb := ColorRect.new()
var _bulb_material := ShaderMaterial.new()
var _reacting: bool = false
var _blinking: bool = false

func _ready() -> void:
	_bulb_material.shader = BULB_SHADER
	_bulb.material = _bulb_material
	_bulb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bulb.size = Vector2(108, 108)
	_bulb.hide()
	add_child(_bulb)
	frame_changed.connect(_position_bulb)
	animation_changed.connect(_position_bulb)
	_position_bulb()
	EventBus.trigger_animation_requested.connect(_gesture)
	EventBus.energy_points_changed.connect(_on_energy)
	EventBus.bpm_changed.connect(_on_tempo)
	animation_finished.connect(_idle)
	_on_tempo(SongState.bpm)
	var blink := Timer.new()
	blink.wait_time = 4.2
	blink.timeout.connect(_blink)
	add_child(blink)
	blink.start()
	_idle()

func _on_tempo(bpm: float) -> void:
	speed_scale = bpm / 30.0 if bpm > 0 else 4.0

func _on_energy(value: float) -> void:
	if value > 0.0 and value < 100.0:
		_reacting = false
	elif not _reacting:
		_reacting = true
		_gesture(KlappyAnimations.AnimationType.SAD if value <= 0.0 else KlappyAnimations.AnimationType.HAPPY)

func _gesture(kind: int) -> void:
	if _talking or not GESTURES.has(kind):
		return
	stop()
	play(GESTURES[kind])
	queue_redraw()

func _idle() -> void:
	stop()
	animation = &"reset"
	queue_redraw()

func set_talking(active: bool) -> void:
	if active == _talking:
		return
	_talking = active
	if active:
		play(&"mouth_talking")
		queue_redraw()
	else:
		_idle()

func _head_is_still() -> bool:
	return animation in [&"reset", &"clap_solo", &"mouth_talking"]

func set_lamp(tint: Color, strength: float, colors: bool) -> void:
	_bulb.visible = colors or strength > 0.0
	var light: Color = tint
	light.a *= clampf(strength * 0.4, 0.0, 0.8)
	_bulb_material.set_shader_parameter("tint", light)
	_bulb_material.set_shader_parameter("multicolor", colors)

func _position_bulb() -> void:
	var center := Vector2(2, -74)
	if BULB_CENTERS.has(animation):
		var centers: Array = BULB_CENTERS[animation]
		center = centers[mini(frame, centers.size() - 1)]
	# The bulb passes behind the head during the backward tilt.
	_bulb.show_behind_parent = animation == &"interpertation_animation" and frame >= 53 and frame <= 76
	_bulb.position = center - _bulb.size * 0.5

func _blink() -> void:
	if not is_visible_in_tree() or not _head_is_still():
		return
	_blinking = true
	queue_redraw()
	await get_tree().create_timer(0.09).timeout
	_blinking = false
	queue_redraw()

func _draw() -> void:
	# The stamp and emotion clips move the entire head. Use their baked faces.
	if not _head_is_still():
		return
	if _blinking:
		for eye: Vector2 in [Vector2(33, 110), Vector2(77, 111)]:
			var center: Vector2 = HEAD_ORIGIN + eye
			draw_circle(center, 20.0, Color("#bca58b"), true, -1.0, true)
			draw_arc(center - Vector2(0, 10), 14.0, 0.3, PI - 0.3, 12, Color("#513f30"), 2.0, true)
