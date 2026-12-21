class_name RobotQuality
extends Sprite2D
## The bubble and the interactive light pad outlive the selected renderer.
## Load by path so the Chromebook pack can omit every 3D dependency.
const MODEL_SCENE: String = "res://Scenes/Klappy_components/robot_3d.tscn"
const FRAMES: String = "res://Klappy2D/Gameplay.tres"

var _model: SubViewportContainer
var _sprite: KlappySprite
var _talking: bool = false
var _lamp_tint: Color = Color("#ffe8aa")
var _lamp_energy: float = 0.0
var _lamp_visible: bool = true
var _colors_visible: bool = false
var _has_pad: bool = false

func _ready() -> void:
	EventBus.performance_quality_changed.connect(_on_quality_changed)
	EventBus.utterance_started.connect(_on_speech.bind(true))
	EventBus.utterance_ended.connect(_on_speech.bind(false))
	EventBus.utterance_canceled.connect(_on_speech.bind(false))
	visibility_changed.connect(_on_visibility_changed)
	_on_quality_changed(GameState.lightweight_graphics)

func _on_speech(_id: int, active: bool) -> void:
	_talking = active
	if _sprite:
		_sprite.set_talking(active)

func _on_quality_changed(lightweight: bool) -> void:
	var use_sprite: bool = (lightweight and FeatureFlags.performance_adjuster_enabled) or FeatureFlags.sprite_only_enabled or not ResourceLoader.exists(MODEL_SCENE)
	if use_sprite == (_sprite != null) and (_model or _sprite):
		return
	if use_sprite:
		_sprite = KlappySprite.new()
		_sprite.name = "Klappy2D"
		_sprite.sprite_frames = load(FRAMES) as SpriteFrames
		_sprite.animation = &"reset"
		_sprite.position = Vector2(1.3, 20.9)
		_sprite.scale = Vector2.ONE * 1.2
		add_child(_sprite)
		_sprite.set_talking(_talking)
		if _model:
			_model.hide()
			_model.queue_free()
			_model = null
	else:
		var scene: PackedScene = load(MODEL_SCENE) as PackedScene
		if scene == null:
			_on_quality_changed(true)
			return
		_model = scene.instantiate() as SubViewportContainer
		add_child(_model)
		var character: KlappyAnimations = _model.get_node("SubViewport/Klappy")
		character.on_bpm_changed(maxi(1, SongState.bpm))
		if _talking:
			character._on_callback_(0)
		if _sprite:
			_sprite.hide()
			_sprite.queue_free()
			_sprite = null
	_apply_lamp()
	_on_visibility_changed()

func _on_visibility_changed() -> void:
	if _model:
		var viewport: SubViewport = _model.get_node("SubViewport")
		var tree: AnimationTree = viewport.get_node("Klappy/model/AnimationTree")
		tree.active = is_visible_in_tree()
		viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if tree.active else SubViewport.UPDATE_DISABLED

func update_lamp(tint: Color, strength: float, lit: bool, show_colors: bool) -> void:
	_has_pad = true
	_lamp_tint = tint
	_lamp_energy = strength
	_lamp_visible = lit
	_colors_visible = show_colors
	_apply_lamp()

func _apply_lamp() -> void:
	if not _has_pad:
		return
	if _sprite:
		_sprite.set_lamp(_lamp_tint, _lamp_energy if _lamp_visible else 0.0, _colors_visible)
	if _model:
		var character: Node3D = _model.get_node("SubViewport/Klappy")
		var bulb: OmniLight3D = character.get_node("model/Klappylight")
		var face: SpotLight3D = character.get_node("SpotLight3D")
		var colors: Node3D = character.get_node("model/Robot/Skeleton3D/BoneAttachment3D/Colors")
		bulb.visible = _lamp_visible
		bulb.light_color = _lamp_tint
		bulb.light_energy = _lamp_energy
		face.light_color = _lamp_tint
		colors.visible = _colors_visible
