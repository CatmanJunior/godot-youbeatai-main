extends Node

## Handles the voice analysis pipeline for SYNTH track recordings.
## Listens to EventBus.recording_started / recording_stopped and emits
## EventBus.sequence_ready when pitch analysis is complete.
## Add this as a sibling of TrackRecorder under Managers/AudioManagers.

const ANALYSIS_BUDGET_USEC: int = 6000
const CAPTURE_BUDGET_USEC: int = 2000
const CAPTURE_CHUNK_FRAMES: int = 4096
const MAX_CAPTURE_CHUNKS: int = 4

## Negative lets the deadline govern work. A positive override limits hops as well.
@export var post_stop_hops_per_frame: int = -1

## Keep the final synth cap one audio frame shy of the loop boundary so the
## next section's first beat never bleeds into the exported tail.
const SYNTH_END_GUARD_FRAMES: int = 1

## Visualizer used to redraw the waveform and reset the progress bar once the
## recorded synth audio has been trimmed and capped to one section.
@export var waveform_visualizer: TrackWaveformVisualizer

@export_group("Voice Analyzer Tuning")
## Print one summary when analysis finishes. Useful while tuning note detection.
@export var analyzer_summary_diagnostics_enabled: bool = true
## Force every detected note to occupy exactly one beat.
@export var analyzer_one_beat_notes: bool = false
## RMS below this is treated as silence before pitch detection.
@export var analyzer_silence_threshold: float = VoiceAnalyzer.SILENCE_THRESHOLD
## NSDF peak clarity required for reliable pitch detection.
@export var analyzer_clarity_threshold: float = VoiceAnalyzer.CLARITY_THRESHOLD
## RMS required to start a voiced note.
@export var analyzer_onset_rms_threshold: float = VoiceAnalyzer.ONSET_RMS_THRESHOLD
## RMS below this can end a voiced note.
@export var analyzer_offset_rms_threshold: float = VoiceAnalyzer.OFFSET_RMS_THRESHOLD
## Shorter candidates are discarded before beat quantization.
@export var analyzer_min_note_duration: float = VoiceAnalyzer.MIN_NOTE_DURATION
## Silence duration required before ending the voiced state.
@export var analyzer_min_silence_duration: float = VoiceAnalyzer.MIN_SILENCE_DURATION
## Pitch movement beyond this many cents starts drift splitting.
@export var analyzer_max_pitch_drift_cents: float = VoiceAnalyzer.MAX_PITCH_DRIFT_CENTS
## Consecutive drifted frames required before splitting into a new note.
@export var analyzer_drift_frame_count: int = VoiceAnalyzer.DRIFT_FRAME_COUNT
## One-pole pitch smoothing factor.
@export var analyzer_pitch_smooth_alpha: float = VoiceAnalyzer.PITCH_SMOOTH_ALPHA
## Pull detected onsets earlier before beat quantization.
@export var analyzer_onset_lookback: float = VoiceAnalyzer.ONSET_LOOKBACK

@export_group("")

var _voice_analyzer: VoiceAnalyzer = null
var _audio_capture: AudioEffectCapture = null
var _mic_bus_index: int = -1
var _post_stop_processing_active: bool = false
var _pending_recording_data: RecordingData = null
var _capture_discarded_at_start: int = 0
var _preview_player: AudioStreamPlayer

func _ready() -> void:
	EventBus.recording_started.connect(_on_recording_started)
	EventBus.recording_stopped.connect(_on_recording_stopped)
	EventBus.recording_cancelled.connect(_cleanup_voice_analyzer)
	EventBus.load_song_requested.connect(_cleanup_voice_analyzer)
	EventBus.restart_requested.connect(_cleanup_voice_analyzer)
	_preview_player = AudioStreamPlayer.new()
	add_child(_preview_player)
	_init_audio_capture()

func _process(_delta: float) -> void:
	if _post_stop_processing_active:
		_continue_post_stop_processing()
		return
	if _voice_analyzer and _voice_analyzer.is_active() and _audio_capture:
		_feed_voice_analyzer()

# ── Event Handlers ────────────────────────────────────────────────────────────

func _on_recording_started(recording_data: RecordingData) -> void:
	if recording_data.track_type != TrackData.TrackType.SYNTH:
		return
	if GameState.is_processing_recording:
		push_error("SynthVoiceRecorder: cannot replace pending voice analysis.")
		return
	_start_voice_analyzer()

func _on_recording_stopped(recording_data: RecordingData) -> void:
	if recording_data.track_type != TrackData.TrackType.SYNTH:
		return
	if recording_data.audio_stream == null:
		_fail_analysis()
		return
	if _audio_capture and _audio_capture.get_discarded_frames() > _capture_discarded_at_start:
		_report_capture_overflow()
		return
	GameState.is_processing_recording = true
	EventBus.recording_processing_changed.emit(true)
	var started: int = Time.get_ticks_usec()
	recording_data = _finalize_recorded_audio(recording_data)
	EventBus.performance_sample.emit(&"recording_trim_ms", float(Time.get_ticks_usec() - started) / 1000.0)
	if recording_data.audio_stream.get_length() <= 0.0 or _voice_analyzer == null or not _voice_analyzer.is_active():
		_fail_analysis()
		return
	_pending_recording_data = recording_data
	_set_microphone_capture_enabled(false)
	if waveform_visualizer:
		waveform_visualizer.show_recording_preview(recording_data)
	var preview_stream: AudioStreamWAV = recording_data.audio_stream.duplicate()
	preview_stream.loop_begin = 0
	preview_stream.loop_end = int(round(preview_stream.get_length() * preview_stream.mix_rate))
	preview_stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	_preview_player.stream = preview_stream
	_preview_player.play()
	_finalize_voice_analysis(recording_data)

# ── Recorded Audio Finalization ──────────────────────────────────────────────

## Trims the microphone delay off the front, then caps the captured WAV to
## exactly one section so the loop always lines up. TrackRecorder captures a few
## extra beats to give the front trim enough headroom. Runs after TrackRecorder's
## recording_stopped handler, so this node owns the recorded-stream emit to ensure
## playback uses the finalized audio.
func _finalize_recorded_audio(recording_data: RecordingData) -> RecordingData:
	if recording_data.audio_stream != null:
		var section_length: float = SongState.beat_duration * SongState.beats_per_section
		var end_guard_seconds: float = 0.0
		if recording_data.audio_stream.mix_rate > 0:
			end_guard_seconds = float(SYNTH_END_GUARD_FRAMES) / float(recording_data.audio_stream.mix_rate)
		var safe_section_length: float = maxf(0.0, section_length - end_guard_seconds)
		if FeatureFlags.single_trim_enabled:
			recording_data.audio_stream = AudioHelpers.trim_and_cap(recording_data.audio_stream, GameState.recording_delay_seconds, safe_section_length)
		else:
			var trimmed: AudioStream = AudioHelpers.trim_audio_by_time_offset(recording_data.audio_stream, GameState.recording_delay_seconds)
			recording_data.audio_stream = AudioHelpers.cap_audio_duration(trimmed, safe_section_length) as AudioStreamWAV
	return recording_data

# ── Voice Analyzer ────────────────────────────────────────────────────────────

func _init_audio_capture() -> void:
	_mic_bus_index = AudioServer.get_bus_index(BusNames.MICROPHONE_BUS)
	if _mic_bus_index < 0:
		push_warning("SynthVoiceRecorder: Microphone bus not found.")
		return
	var effect := AudioServer.get_bus_effect(_mic_bus_index, 0)
	if effect is AudioEffectCapture:
		_audio_capture = effect as AudioEffectCapture
	else:
		push_warning("SynthVoiceRecorder: AudioEffectCapture not found at index 0 on Microphone bus.")

func _start_voice_analyzer() -> void:
	_voice_analyzer = VoiceAnalyzer.new()
	_apply_voice_analyzer_settings()
	# On Web, AudioEffectCapture delivers samples at the browser input AudioContext
	# rate (not the engine's mix rate). Use input_mix_rate so the downsampler is
	# correctly calibrated; falls back to mix rate on desktop/mobile.
	var sample_rate := float(AudioServer.get_mix_rate())
	if OS.has_feature("web"):
		var input_rate: float = AudioServer.get_input_mix_rate()
		if input_rate > 0.0:
			sample_rate = input_rate
		print("SynthVoiceRecorder: Detected web platform, using input mix rate of %d Hz for voice analysis." % int(sample_rate))
	_voice_analyzer.start(sample_rate, SongState.beats_per_section, SongState.beat_duration)
	if _audio_capture:
		AudioServer.set_bus_effect_enabled(_mic_bus_index, 0, true)
		_audio_capture.clear_buffer()
		_capture_discarded_at_start = _audio_capture.get_discarded_frames()
	else:
		push_warning("SynthVoiceRecorder: No AudioEffectCapture available for streaming voice analysis.")


func _apply_voice_analyzer_settings() -> void:
	if _voice_analyzer == null:
		return
	_voice_analyzer.summary_diagnostics_enabled = analyzer_summary_diagnostics_enabled
	_voice_analyzer.one_beat_notes = analyzer_one_beat_notes
	_voice_analyzer.silence_threshold = analyzer_silence_threshold
	_voice_analyzer.clarity_threshold = analyzer_clarity_threshold
	_voice_analyzer.onset_rms_threshold = analyzer_onset_rms_threshold
	_voice_analyzer.offset_rms_threshold = analyzer_offset_rms_threshold
	_voice_analyzer.min_note_duration = analyzer_min_note_duration
	_voice_analyzer.min_silence_duration = analyzer_min_silence_duration
	_voice_analyzer.max_pitch_drift_cents = analyzer_max_pitch_drift_cents
	_voice_analyzer.drift_frame_count = analyzer_drift_frame_count
	_voice_analyzer.pitch_smooth_alpha = analyzer_pitch_smooth_alpha
	_voice_analyzer.onset_lookback = analyzer_onset_lookback
	_voice_analyzer.recording_delay_seconds = GameState.recording_delay_seconds

func _feed_voice_analyzer() -> void:
	if _audio_capture == null or _voice_analyzer == null:
		return
	if _audio_capture.get_discarded_frames() > _capture_discarded_at_start:
		_report_capture_overflow()
		return
	if _audio_capture.get_frames_available() <= 0:
		return
	var started: int = Time.get_ticks_usec()
	var deadline: int = started + CAPTURE_BUDGET_USEC
	_drain_audio_capture(deadline)
	var remaining: int = deadline - Time.get_ticks_usec()
	if FeatureFlags.live_analysis_enabled and remaining > 0 and _audio_capture.get_frames_available() == 0:
		_voice_analyzer.process_pending_hops(-1, remaining)
	EventBus.performance_sample.emit(&"capture_feed_ms", float(Time.get_ticks_usec() - started) / 1000.0)

func _report_capture_overflow() -> void:
	var discarded: int = _audio_capture.get_discarded_frames() - _capture_discarded_at_start
	EventBus.performance_sample.emit(&"capture_dropped_frames", float(discarded))
	EventBus.recording_interrupted.emit(
		"Opname onderbroken: microfoonbuffer vol (%d audioframes verloren). Probeer opnieuw." % discarded
	)

func _finalize_voice_analysis(recording_data: RecordingData) -> void:
	if _voice_analyzer and _voice_analyzer.is_active():
		_start_post_stop_processing(recording_data)
	else:
		_fail_analysis()


func _drain_audio_capture(deadline: int) -> void:
	var chunks: int = MAX_CAPTURE_CHUNKS if FeatureFlags.live_analysis_enabled else 1
	for chunk: int in range(chunks):
		var frames: int = mini(_audio_capture.get_frames_available(), CAPTURE_CHUNK_FRAMES)
		if frames <= 0:
			break
		var stereo: PackedVector2Array = _audio_capture.get_buffer(frames)
		_voice_analyzer.push_samples(_stereo_to_mono(stereo), 0)
		if Time.get_ticks_usec() >= deadline:
			break


func _start_post_stop_processing(recording_data: RecordingData) -> void:
	_pending_recording_data = recording_data
	_post_stop_processing_active = true
	_voice_analyzer.begin_staged_finalize()
	_set_microphone_capture_enabled(false)


func _continue_post_stop_processing() -> void:
	if _voice_analyzer == null or _pending_recording_data == null:
		_fail_analysis()
		return
	var started: int = Time.get_ticks_usec()
	if _audio_capture and _audio_capture.get_frames_available() > 0:
		_drain_audio_capture(started + ANALYSIS_BUDGET_USEC)
		EventBus.performance_sample.emit(&"analysis_feed_ms", float(Time.get_ticks_usec() - started) / 1000.0)
		if _audio_capture.get_frames_available() > 0:
			return
	var remaining: int = started + ANALYSIS_BUDGET_USEC - Time.get_ticks_usec()
	if remaining <= 0:
		return
	var limit: int = post_stop_hops_per_frame if post_stop_hops_per_frame > 0 else -1
	var done: bool = _voice_analyzer.process_finalize_step(limit, remaining)
	EventBus.performance_sample.emit(&"analysis_step_ms", float(Time.get_ticks_usec() - started) / 1000.0)
	if waveform_visualizer:
		var progress: float = _voice_analyzer.get_processed_recording_time() / _pending_recording_data.audio_stream.get_length()
		if not _voice_analyzer.has_pending_hops():
			progress = 1.0
		waveform_visualizer.update_recording_preview(progress)
	if done:
		_complete_post_stop_processing()


func _complete_post_stop_processing() -> void:
	if _voice_analyzer == null or _pending_recording_data == null:
		_cleanup_voice_analyzer()
		return
	var sequence: Sequence = _voice_analyzer.get_staged_sequence()
	_emit_sequence_ready(sequence, _pending_recording_data)


func _emit_sequence_ready(sequence: Sequence, recording_data: RecordingData) -> void:
	if recording_data == null or recording_data.track_data == null or SongState.get_track(recording_data.section_index, recording_data.track_data.index) != recording_data.track_data:
		_fail_analysis()
		return
	recording_data.track_data.recording_data = recording_data
	recording_data.track_data.set_recording_audio_stream(recording_data)
	if waveform_visualizer:
		waveform_visualizer.commit_recording_preview(recording_data)
		waveform_visualizer.reset_progress_bar(recording_data)
	EventBus.set_recorded_stream_requested.emit(recording_data)
	EventBus.sequence_ready.emit(sequence, recording_data.track_data)
	_cleanup_voice_analyzer()

func _fail_analysis() -> void:
	push_error("SynthVoiceRecorder: voice analysis could not be completed.")
	EventBus.status_message_requested.emit("Je geluid kon niet worden verwerkt. Probeer het nog een keer.")
	_cleanup_voice_analyzer()

func _cleanup_voice_analyzer() -> void:
	if _preview_player:
		_preview_player.stop()
		_preview_player.stream = null
	if waveform_visualizer:
		waveform_visualizer.clear_recording_preview()
	_voice_analyzer = null
	_pending_recording_data = null
	_post_stop_processing_active = false
	_set_microphone_capture_enabled(false)
	if _audio_capture:
		_audio_capture.clear_buffer()
	GameState.is_processing_recording = false
	EventBus.recording_processing_changed.emit(false)


func _set_microphone_capture_enabled(enabled: bool) -> void:
	if _mic_bus_index >= 0:
		AudioServer.set_bus_effect_enabled(_mic_bus_index, 0, enabled)

func _stereo_to_mono(stereo: PackedVector2Array) -> PackedFloat32Array:
	if FeatureFlags.native_audio_enabled and ClassDB.class_exists(&"RhythmVoiceCore") and ClassDB.class_has_method(&"RhythmVoiceCore", &"mono"):
		return ClassDB.class_call_static(&"RhythmVoiceCore", &"mono", stereo)
	var mono := PackedFloat32Array()
	mono.resize(stereo.size())
	for i in range(stereo.size()):
		mono[i] = (stereo[i].x + stereo[i].y) * 0.5
	return mono
