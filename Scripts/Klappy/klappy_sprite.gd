class_name KlappySprite
extends AnimatedSprite2D

## All atlas pages share a 403 x 433 canvas. The clap keeps the head still,
## so we can draw the talking jaw without replacing the arm animation.
const MOUTH_RECT := Rect2(8, 136, 98, 45)
const HEAD_ORIGIN := Vector2(-70.5, -105.5)
const BULB := Vector2(73, 31)
const GESTURES: Dictionary[int, StringName] = {
	KlappyAnimations.AnimationType.CLAP: &"clap_solo",
	KlappyAnimations.AnimationType.STAMP: &"stamp_animation_single",
	KlappyAnimations.AnimationType.HAPPY: &"interpertation_animation",
	KlappyAnimations.AnimationType.SAD: &"suddle_looking_03",
}
var _talking: bool = false
var _mouth_start: int = 0
var _mouth_frame: int = 0
var _lamp: Color = Color.TRANSPARENT
var _show_colors: bool = false
var _reacting: bool = false
var _blinking: bool = false

func _ready() -> void:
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
	if kind == KlappyAnimations.AnimationType.TALKING:
		if _talking:
			set_talking(true)
		return
	if not GESTURES.has(kind):
		return
	stop()
	play(GESTURES[kind])
	_update_layers()

func _idle() -> void:
	stop()
	animation = &"reset"
	_update_layers()

func set_talking(active: bool) -> void:
	_talking = active
	_mouth_start = Time.get_ticks_msec()
	_mouth_frame = 0
	_update_layers()

func _update_layers() -> void:
	set_process(_talking and _head_is_still())
	queue_redraw()

func _head_is_still() -> bool:
	return animation == &"reset" or animation == &"clap_solo"

func _process(_delta: float) -> void:
	var rate: float = sprite_frames.get_animation_speed(&"mouth_talking") * speed_scale
	var next: int = int((Time.get_ticks_msec() - _mouth_start) * rate / 1000.0) % sprite_frames.get_frame_count(&"mouth_talking")
	if _mouth_frame != next:
		_mouth_frame = next
		queue_redraw()

func set_lamp(tint: Color, strength: float, colors: bool) -> void:
	_lamp = tint
	_lamp.a *= clampf(strength * 0.3, 0.0, 0.6)
	_show_colors = colors
	queue_redraw()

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
	if _talking:
		var jaw: AtlasTexture = sprite_frames.get_frame_texture(&"mouth_talking", _mouth_frame) as AtlasTexture
		draw_texture_rect_region(jaw.atlas, Rect2(HEAD_ORIGIN + MOUTH_RECT.position, MOUTH_RECT.size),
				Rect2(jaw.region.position + MOUTH_RECT.position, MOUTH_RECT.size))
	if _blinking:
		for eye: Vector2 in [Vector2(33, 110), Vector2(77, 111)]:
			var center: Vector2 = HEAD_ORIGIN + eye
			draw_circle(center, 20.0, Color("#bca58b"), true, -1.0, true)
			draw_arc(center - Vector2(0, 10), 14.0, 0.3, PI - 0.3, 12, Color("#513f30"), 2.0, true)
	var bulb_center: Vector2 = HEAD_ORIGIN + BULB
	if _lamp.a > 0.0:
		draw_circle(bulb_center, 27.0, _lamp, true, -1.0, true)
	if _show_colors:
		draw_circle(bulb_center + Vector2.LEFT * 15, 5.0, Color.GREEN)
		draw_circle(bulb_center + Vector2.RIGHT * 15, 5.0, Color.RED)
		draw_circle(bulb_center + Vector2.UP * 15, 5.0, Color.YELLOW)
		draw_circle(bulb_center + Vector2.DOWN * 15, 5.0, Color.BLUE)
