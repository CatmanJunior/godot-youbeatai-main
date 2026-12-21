class_name TrackWaveformVisualizer

extends Node

## Manages waveform visualization and progress bars for SYNTH tracks

@export var progress_bars: Array[TextureProgressBar]
@export var waveform_lines: Array[Line2D]
@export var track_settings: TrackUISettingsRegistry


@export var LINE_CONFIGS = [
	{"points": 196, "base_dist": 280, "volume_dist": 28, "reversed": false},  # Track 0 (4) – big line
	{"points": 80, "base_dist": 50, "volume_dist": 15, "reversed": false},    # Track 1 (5) – small line
]
var _tween : Array[Tween] = []
var _counting_down: bool = false
var _countdown_total_time: float = 0.0
var _countdown_bar_index: int = -1

var _sample_track_amount: int = SectionData.SAMPLE_TRACKS_PER_SECTION  # Number of sample tracks to offset synth track indices
var _preview_recording: RecordingData = null
var _preview_offsets: PackedVector2Array = PackedVector2Array()
var _preview_final_offsets: PackedVector2Array = PackedVector2Array()
var _preview_revealed_points: int = 0
var _preview_progress: float = 0.0
var _preview_overlay: Line2D = null

func _ready() -> void:
	for i in range(progress_bars.size()):
		_tween.append(null)
	EventBus.section_added.connect(_on_section_added)
	EventBus.section_switched.connect(_on_section_switched)
	EventBus.set_recorded_stream_requested.connect(_on_recorded_stream)
	EventBus.synth_progress_bar_visible_requested.connect(_set_progress_bar_visible)
	EventBus.track_selected.connect(_on_track_selected)
	EventBus.countdown_show_requested.connect(_on_countdown_show_requested)
	EventBus.countdown_close_requested.connect(_on_countdown_close_requested)
	for i in range(progress_bars.size()):
		var bar = progress_bars[i]
		if bar:
			bar.self_modulate = track_settings.get_synth_track(i).track_color


func _process(_delta: float) -> void:
	if not _counting_down:
		return
	var time_left: float = BeatManager.calculate_time_until_top()
	var pct: float = time_left / _countdown_total_time if _countdown_total_time > 0.0 else 0.0
	if _countdown_bar_index >= 0 and _countdown_bar_index < progress_bars.size() and progress_bars[_countdown_bar_index]:
		progress_bars[_countdown_bar_index].value = pct


func _on_countdown_show_requested() -> void:
	_countdown_bar_index = SongState.selected_track_index - _sample_track_amount
	_countdown_total_time = BeatManager.calculate_time_until_top()
	_counting_down = true
	if _countdown_bar_index >= 0 and _countdown_bar_index < progress_bars.size() and progress_bars[_countdown_bar_index]:
		progress_bars[_countdown_bar_index].value = 1


func _on_countdown_close_requested() -> void:
	_counting_down = false


func _set_progress_bar_visible(bar: int, visible: bool) -> void:
	if bar >= 0 and bar < progress_bars.size() and progress_bars[bar]:
		progress_bars[bar].visible = visible

func _on_section_switched(new_section_data: SectionData) -> void:
	if _preview_overlay:
		_preview_overlay.visible = false
	for i in range(waveform_lines.size()):
		var track: SynthTrackData = new_section_data.tracks[i + _sample_track_amount] as SynthTrackData
		if waveform_lines[i] and (track.synth_waveform_visualizer == null or not FeatureFlags.waveform_cache_enabled):
			track.synth_waveform_visualizer = _new_visualizer(i)
			# Compute a saved waveform on its first visit. A temporary preview
			# must never change the cached points of the previous take.
			if track.recorded_audio_stream is AudioStreamWAV:
				track.synth_waveform_visualizer.update_from_wav(track.recorded_audio_stream as AudioStreamWAV, false)
		var has_waveform: bool = track.recorded_audio_stream != null and track.synth_waveform_visualizer != null and not track.synth_waveform_visualizer.offsets.is_empty()
		if waveform_lines[i]:
			waveform_lines[i].points = track.synth_waveform_visualizer.offsets if has_waveform else PackedVector2Array()
			waveform_lines[i].visible = has_waveform
			waveform_lines[i].self_modulate = track_settings.get_synth_track(i).track_color
		if i < progress_bars.size() and progress_bars[i]:
			progress_bars[i].value = 0.0 if track.recorded_audio_stream != null else 1.0
		if _preview_recording and _preview_recording.track_data == track and waveform_lines[i]:
			waveform_lines[i].points = _preview_offsets
			waveform_lines[i].visible = true
			waveform_lines[i].self_modulate = Color.WHITE
			if _preview_overlay:
				_preview_overlay.visible = true
			if i < progress_bars.size() and progress_bars[i]:
				progress_bars[i].value = 0.0

func refresh_current_section() -> void:
	if not SongState.sections.is_empty():
		_on_section_switched(SongState.current_section)

func _on_track_selected(track_index: int):

	if track_index == SongState.song_track.SONG_TRACK_INDEX:
		return

	if track_index >= _sample_track_amount:  # Only update colors for SYNTH tracks
		var synth_index = track_index - _sample_track_amount
		if _tween[synth_index] != null and _tween[synth_index].is_running():
			return
		#pulse the scale of the progress bar with a _tween
		if synth_index >= 0 and synth_index < progress_bars.size() and progress_bars[synth_index]:
			var bar = progress_bars[synth_index]
			var current_size = bar.scale
			var t := create_tween()
			_tween[synth_index] = t
			t.tween_property(bar, "scale", current_size * 1.2, 0.2)
			t.tween_property(bar, "scale", current_size, 0.2)	
			



func _new_visualizer(index: int) -> SynthWaveform:
	var cfg: Dictionary = LINE_CONFIGS[index]
	return SynthWaveform.new(waveform_lines[index], cfg.points, cfg.base_dist, cfg.volume_dist, cfg.reversed)

func _on_recorded_stream(data: RecordingData) -> void:
	if not data or not data.audio_stream:
		return
	var track := data.track_data as SynthTrackData
	if track and track.synth_waveform_visualizer:
		track.synth_waveform_visualizer.update_from_wav(data.audio_stream, false)

func _on_section_added(section_index: int, _tex: Texture2D) -> void:
	for i: int in range(waveform_lines.size()):
		if waveform_lines[i]:
			var track: SynthTrackData = SongState.sections[section_index].tracks[i + _sample_track_amount] as SynthTrackData
			if not track.synth_waveform_visualizer:
				track.synth_waveform_visualizer = _new_visualizer(i)

func update_progress_bar(rec_data: RecordingData, percentage: float) -> void:
	var track_index = rec_data.track_data.index
	track_index = track_index - _sample_track_amount  # Adjust index for progress bars (only for SYNTH tracks)
	if track_index >= 0 and track_index < progress_bars.size() and progress_bars[track_index]:
		progress_bars[track_index].value = percentage


## Show or hide the waveform line for the given recording's track. Used to hide
## the previously drawn line while a new take is being recorded.
func set_waveform_visible(rec_data: RecordingData, visible: bool) -> void:
	var track_index = rec_data.track_data.index - _sample_track_amount
	if track_index >= 0 and track_index < waveform_lines.size() and waveform_lines[track_index]:
		waveform_lines[track_index].visible = visible


func show_recording_preview(rec_data: RecordingData) -> void:
	var visualizer: SynthWaveform = rec_data.track_data.synth_waveform_visualizer
	if visualizer == null:
		push_error("TrackWaveformVisualizer: no visualizer for recorded track.")
		return
	var preview: SynthWaveform = visualizer.duplicate_visualizer()
	preview.update_from_wav(rec_data.audio_stream, false)
	_preview_recording = rec_data
	_preview_final_offsets = preview.offsets
	_preview_offsets.resize(preview.points)
	for i: int in range(preview.points):
		var angle: float = -PI / 2.0 + TAU * float(i) / float(preview.points)
		_preview_offsets[i] = Vector2(cos(angle), sin(angle)) * preview.base_dist
	_preview_revealed_points = 0
	_preview_progress = 0.0
	var track_index: int = rec_data.track_data.index - _sample_track_amount
	if track_index >= 0 and track_index < waveform_lines.size() and waveform_lines[track_index]:
		var line: Line2D = waveform_lines[track_index]
		_preview_overlay = line.duplicate() as Line2D
		_preview_overlay.transform = Transform2D.IDENTITY
		_preview_overlay.points = PackedVector2Array()
		_preview_overlay.closed = false
		_preview_overlay.gradient = null
		_preview_overlay.default_color = Color.WHITE
		_preview_overlay.self_modulate = track_settings.get_synth_track(track_index).track_color
		line.add_child(_preview_overlay)
	refresh_current_section()


func update_recording_preview(progress: float) -> void:
	if _preview_recording == null:
		return
	var new_progress: float = maxf(_preview_progress, clampf(progress, 0.0, 1.0))
	if new_progress == _preview_progress:
		return
	_preview_progress = new_progress
	var revealed_points: int = int(_preview_progress * _preview_final_offsets.size())
	if revealed_points == _preview_revealed_points:
		return
	for i: int in range(_preview_revealed_points, revealed_points):
		_preview_offsets[i] = _preview_final_offsets[i]
	_preview_revealed_points = revealed_points
	if _preview_overlay:
		_preview_overlay.points = _preview_offsets.slice(0, mini(revealed_points + 1, _preview_offsets.size()))
		_preview_overlay.closed = revealed_points == _preview_offsets.size()
	refresh_current_section()


func commit_recording_preview(rec_data: RecordingData) -> void:
	if _preview_recording == rec_data:
		var track: SynthTrackData = rec_data.track_data as SynthTrackData
		track.synth_waveform_visualizer.cache_offsets(rec_data.audio_stream, _preview_final_offsets)
	clear_recording_preview()

func clear_recording_preview() -> void:
	if _preview_recording == null:
		return
	if _preview_overlay:
		_preview_overlay.get_parent().remove_child(_preview_overlay)
		_preview_overlay.queue_free()
		_preview_overlay = null
	_preview_recording = null
	_preview_offsets = PackedVector2Array()
	_preview_final_offsets = PackedVector2Array()
	_preview_revealed_points = 0
	_preview_progress = 0.0
	refresh_current_section()


func update_waveform(rec_data: RecordingData) -> void:
	var track_index = rec_data.track_data.index
	track_index = track_index - _sample_track_amount  # Adjust index for waveform visualizers (only for SYNTH tracks)
	if track_index >= 0 and track_index < waveform_lines.size() and waveform_lines[track_index]:
		if rec_data == null or rec_data.audio_stream == null:
			return
		rec_data.track_data.synth_waveform_visualizer.update_from_wav(rec_data.audio_stream)
		waveform_lines[track_index].self_modulate = track_settings.get_synth_track(track_index).track_color
		waveform_lines[track_index].visible = true  # Reveal the freshly drawn waveform


func reset_progress_bar(rec_data: RecordingData) -> void:
	var track_index = rec_data.track_data.index
	track_index = track_index - _sample_track_amount									  # Adjust index for progress bars (only for SYNTH tracks)
	if track_index >= 0 and track_index < progress_bars.size() and progress_bars[track_index]:
		progress_bars[track_index].value = 0
