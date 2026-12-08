extends TrackSelectButton
class_name SongSelectButton

@export var song_track_line_texture: TextureRect
@export var song_section_progress_bar: ProgressBar

func _ready() -> void:
	super._ready()
	EventBus.on_song_mode_changed.connect(update_ui)
	EventBus.chord_played.connect(_on_chord_played)

func _on_beat(beat: int) -> void:
	if track_index == SongTrackData.SONG_TRACK_INDEX:
		glow_rect.visible = false
		return
	super._on_beat(beat)

func _on_chord_played() -> void:
	if not GameState.song_mode_active:
		return
	call_deferred("_show_chord_glow")

func _show_chord_glow() -> void:
	if not GameState.song_mode_active or not GameState.playing:
		return
	glow_rect.visible = true
	var target_scale: Vector2 = Vector2.ONE * scale_factor_on_select
	var tween: Tween = create_tween()
	tween.tween_property(self, "scale", target_scale, 0.1)
	tween.tween_property(self, "scale", Vector2.ONE, 0.1)

func update_ui():
	set_button_selected(GameState.song_mode_active)
	
func set_button_selected(_active: bool) -> void:
	super.set_button_selected(GameState.song_mode_active)

	song_track_line_texture.visible = GameState.song_mode_active
	if song_section_progress_bar != null:
		song_section_progress_bar.visible = GameState.song_mode_active

func _on_press():
	print("pressed")
	GameState.song_mode_active = !GameState.song_mode_active

	
	if GameState.song_mode_active:
		EventBus.beat_seek_requested.emit(0)

	set_button_selected(GameState.song_mode_active)
	super._on_press()
