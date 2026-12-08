extends Node

## Handles the voice analysis pipeline for SYNTH track recordings.
## Listens to EventBus.recording_started / recording_stopped and emits
## EventBus.sequence_ready when pitch analysis is complete.
## Add this as a sibling of TrackRecorder under Managers/AudioManagers.

## Hop ceiling in addition to the elapsed-time budget. Slow devices may yield
## within one hop; deferred analysis drains after the preview without blocking.
const MAX_HOPS_PER_FRAME: int = 2
const ANALYSIS_BUDGET_USEC: int = 6000
const CAPTURE_CHUNK_FRAMES: int = 4096

const NOTES: Notes = preload("res://Experimental/VoiceToSynth/notes.tres")

## When true, use the offline FFT-based VoiceProcessor after the preview.
## When false, capture samples for the staged NSDF-based VoiceAnalyzer.
@export var use_voice_processor: bool = false

## Maximum VoiceAnalyzer hops processed per frame after recording stops.
@export var post_stop_hops_per_frame: int = MAX_HOPS_PER_FRAME

## Keep the final synth cap one audio frame shy of the loop boundary so the
## next section's first beat never bleeds into the exported tail.
const SYNTH_END_GUARD_FRAMES: int = 1

## Visualizer used to redraw the waveform and reset the progress bar once the
## recorded synth audio has been trimmed and capped to one section.
@export var waveform_visualizer: TrackWaveformVisualizer
@export var processing_label: Label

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
var _preview_active: bool = false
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
	_preview_player.finished.connect(_on_preview_finished)
	_init_audio_capture()

func _process(_delta: float) -> void:
	if _preview_active:
		if not use_voice_processor:
			_drain_audio_capture(0)
		return
	if _post_stop_processing_active:
		if use_voice_processor:
			_post_stop_processing_active = false
			_run_voice_processor(_pending_recording_data)
			return
		_continue_post_stop_processing()
		return
	if use_voice_processor:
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
	if use_voice_processor:
		return
	_start_voice_analyzer()

func _on_recording_stopped(recording_data: RecordingData) -> void:
	if recording_data.track_type != TrackData.TrackType.SYNTH:
		return
	if recording_data.audio_stream == null:
		_fail_analysis()
		return
	if not use_voice_processor and _audio_capture and _audio_capture.get_discarded_frames() > _capture_discarded_at_start:
		_report_capture_overflow()
		return
	GameState.is_processing_recording = true
	EventBus.recording_processing_changed.emit(true)
	var started: int = Time.get_ticks_usec()
	recording_data = _finalize_recorded_audio(recording_data)
	EventBus.performance_sample.emit(&"recording_trim_ms", float(Time.get_ticks_usec() - started) / 1000.0)
	if recording_data.audio_stream.get_length() <= 0.0 or (not use_voice_processor and (_voice_analyzer == null or not _voice_analyzer.is_active())):
		_fail_analysis()
		return
	_pending_recording_data = recording_data
	_set_microphone_capture_enabled(false)
	if waveform_visualizer:
		waveform_visualizer.show_recording_preview(recording_data)
	if processing_label:
		processing_label.text = "Luister naar je opname..."
		processing_label.visible = true
	_preview_active = true
	_preview_player.stream = recording_data.audio_stream
	_preview_player.play()

func _on_preview_finished() -> void:
	if not _preview_active:
		return
	_preview_active = false
	if processing_label:
		processing_label.text = "Je geluid wordt omgezet in noten..."
	if use_voice_processor:
		_post_stop_processing_active = true
	else:
		_finalize_voice_analysis(_pending_recording_data)

# ── Recorded Audio Finalization ──────────────────────────────────────────────

## Trims the microphone delay off the front, then caps the captured WAV to
## exactly one section so the loop always lines up. TrackRecorder captures a few
## extra beats to give the front trim enough headroom. Runs after TrackRecorder's
## recording_stopped handler, so this node owns the recorded-stream emit to ensure
## playback uses the finalized audio.
func _finalize_recorded_audio(recording_data: RecordingData) -> RecordingData:
	if recording_data.audio_stream != null:
		recording_data.audio_stream = AudioHelpers.trim_audio_by_time_offset(recording_data.audio_stream, GameState.recording_delay_seconds)
		var section_length: float = SongState.beat_duration * SongState.beats_per_section
		var end_guard_seconds: float = 0.0
		if recording_data.audio_stream.mix_rate > 0:
			end_guard_seconds = float(SYNTH_END_GUARD_FRAMES) / float(recording_data.audio_stream.mix_rate)
		var safe_section_length: float = maxf(0.0, section_length - end_guard_seconds)
		recording_data.audio_stream = AudioHelpers.cap_audio_duration(recording_data.audio_stream, safe_section_length)
	return recording_data

# ── Voice Processor (offline) ────────────────────────────────────────────────

func _run_voice_processor(recording_data: RecordingData) -> void:
	var sequence: Sequence = VoiceProcessor.process_audio(recording_data.audio_stream, NOTES)
	if sequence == null:
		_fail_analysis()
		return
	_emit_sequence_ready(sequence, recording_data)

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
		sample_rate = float(AudioServer.get_input_mix_rate())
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
	var frames_available := _audio_capture.get_frames_available()
	if frames_available <= 0:
		return
	var started: int = Time.get_ticks_usec()
	var stereo_buf := _audio_capture.get_buffer(mini(frames_available, CAPTURE_CHUNK_FRAMES))
	var mono := _stereo_to_mono(stereo_buf)
	_voice_analyzer.push_samples(mono, 0, ANALYSIS_BUDGET_USEC)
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


func _drain_audio_capture(max_hops: int) -> void:
	if _audio_capture == null or _voice_analyzer == null:
		return
	var remaining := _audio_capture.get_frames_available()
	if remaining > 0:
		var buf := _audio_capture.get_buffer(mini(remaining, CAPTURE_CHUNK_FRAMES))
		var mono := _stereo_to_mono(buf)
		_voice_analyzer.push_samples(mono, max_hops)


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
		_drain_audio_capture(0)
		EventBus.performance_sample.emit(&"analysis_feed_ms", float(Time.get_ticks_usec() - started) / 1000.0)
		return
	var done := _voice_analyzer.process_finalize_step(post_stop_hops_per_frame, ANALYSIS_BUDGET_USEC)
	EventBus.performance_sample.emit(&"analysis_step_ms", float(Time.get_ticks_usec() - started) / 1000.0)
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
		if sequence != null:
			sequence.free()
		_fail_analysis()
		return
	recording_data.track_data.recording_data = recording_data
	recording_data.track_data.set_recording_audio_stream(recording_data)
	if waveform_visualizer:
		waveform_visualizer.clear_recording_preview()
		waveform_visualizer.update_waveform(recording_data)
		waveform_visualizer.reset_progress_bar(recording_data)
		waveform_visualizer.refresh_current_section()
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
	if processing_label:
		processing_label.visible = false
	if waveform_visualizer:
		waveform_visualizer.clear_recording_preview()
	_voice_analyzer = null
	_pending_recording_data = null
	_preview_active = false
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
	var mono := PackedFloat32Array()
	mono.resize(stereo.size())
	for i in range(stereo.size()):
		mono[i] = (stereo[i].x + stereo[i].y) * 0.5
	return mono
