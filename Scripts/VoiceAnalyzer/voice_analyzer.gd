class_name VoiceAnalyzer
extends RefCounted

## Incremental, single-threaded voice-to-notes analyzer using NSDF/MPM pitch
## detection. Designed for low-spec Chromebooks (2-core, 2 GB RAM).
##
## Usage:
##   var analyzer = VoiceAnalyzer.new()
##   analyzer.start(sample_rate, beats_per_section, beat_duration)
##   # Each frame during recording:
##   analyzer.push_samples(new_samples)
##   # When recording stops:
##   var sequence: Sequence = analyzer.finalize()

enum FinalizeStage {
	IDLE,
	PENDING_HOPS,
	SEGMENT_NOTES,
	QUANTIZE_BEATS,
	BUILD_SEQUENCE,
	DONE,
}

# ── Configuration ────────────────────────────────────────────────────────────

## Internal analysis sample rate (downsample to this from mic rate).
## 11025 Hz keeps the 60-1000 Hz vocal range fully resolvable while cutting
## the NSDF inner loop work ~4x versus 22050 Hz (lower-spec web target).
const ANALYSIS_RATE: float = 11025.0

## NSDF frame size in samples at ANALYSIS_RATE (~93 ms, resolves down to ~80 Hz).
const FRAME_SIZE: int = 1024

## Hop size in samples (half frame, ~46 ms).
const HOP_SIZE: int = 512

## Minimum fundamental frequency to search (Hz). Determines max lag.
## Bumped from 60 to 80 Hz since lowest assignable note is C3 (~131 Hz).
const MIN_FREQ: float = 80.0

## Maximum fundamental frequency to search (Hz). Determines min lag.
## Trimmed from 1000 to 900 Hz since highest assignable note is B5 (~988 Hz);
## the small reduction shortens the outer NSDF loop on the hot path.
const MAX_FREQ: float = 900.0

## RMS threshold below which a frame is considered silent.
const SILENCE_THRESHOLD: float = 0.005

## NSDF peak clarity threshold (0..1). Below this, pitch is unreliable.
const CLARITY_THRESHOLD: float = 0.25

## Note-on hysteresis: RMS must exceed this to start a note.
const ONSET_RMS_THRESHOLD: float = 0.02

## Note-off hysteresis: RMS must drop below this to end a note.
const OFFSET_RMS_THRESHOLD: float = 0.012

## Minimum note duration in seconds (debounce).
const MIN_NOTE_DURATION: float = 0.06

## Minimum silence duration in seconds before allowing new note.
const MIN_SILENCE_DURATION: float = 0.04

## Maximum pitch drift (in cents) before splitting into a new note.
const MAX_PITCH_DRIFT_CENTS: float = 80.0

## Number of consecutive drifted frames before splitting.
const DRIFT_FRAME_COUNT: int = 3

## Median filter window size for pitch smoothing.
const MEDIAN_WINDOW: int = 5

## One-pole smoothing factor for pitch (0 = no smoothing, 1 = full).
const PITCH_SMOOTH_ALPHA: float = 0.3

## Onset look-back compensation in seconds.
const ONSET_LOOKBACK: float = 0.025

const NOTE_ID_MIN: int = 48
const NOTE_ID_MAX: int = 83
const MAX_VELOCITY: float = 0.6

## Retained on the facade for compatibility; pitch-to-note conversion lives in VoiceNoteBuilder.
const NOTES: Notes = preload("res://Scripts/VoiceAnalyzer/notes.tres")

# ── Public options ───────────────────────────────────────────────────────────

## When true, every detected note is quantized to a single-beat duration
## (no multi-beat sustains). Set before calling start().
var one_beat_notes: bool = false

## Runtime-tunable analyzer settings. Defaults mirror the constants above;
## SynthVoiceRecorder can override these per scene for quick inspector tuning.
var silence_threshold: float = SILENCE_THRESHOLD
var clarity_threshold: float = CLARITY_THRESHOLD
var onset_rms_threshold: float = ONSET_RMS_THRESHOLD
var offset_rms_threshold: float = OFFSET_RMS_THRESHOLD
var min_note_duration: float = MIN_NOTE_DURATION
var min_silence_duration: float = MIN_SILENCE_DURATION
var max_pitch_drift_cents: float = MAX_PITCH_DRIFT_CENTS
var drift_frame_count: int = DRIFT_FRAME_COUNT
var pitch_smooth_alpha: float = PITCH_SMOOTH_ALPHA
var onset_lookback: float = ONSET_LOOKBACK
## Offset removed from the recorded audio before playback.
var recording_delay_seconds: float = 0.0

## Temporary diagnostics: prints one analyzer summary when finalization builds
## the output sequence. Disable after collecting RMS/clarity evidence.
var summary_diagnostics_enabled: bool = true

# ── Internal state ───────────────────────────────────────────────────────────

var _source_rate: float = 44100.0
var _downsample_ratio: float = 2.0
var _beats_per_section: int = 16
var _beat_duration: float = 0.5
var _total_duration: float = 8.0

var _sample_buffer: VoiceSampleBuffer = VoiceSampleBuffer.new()
var _analysis_buffer: PackedFloat32Array:
	get: return _native.audio() if _native else _sample_buffer.analysis_buffer
var _analysis_total_samples: int:
	get: return _native.sample_count() if _native else _sample_buffer.total_samples

## Max lag for NSDF (derived from MIN_FREQ).
var _max_lag: int = 0
## Min lag for NSDF (derived from MAX_FREQ).
var _min_lag: int = 0

## Per-hop analysis results.
var _frame_processor: VoiceFrameProcessor = VoiceFrameProcessor.new()
var _frame_results: Array[Dictionary]:
	get: return _frame_processor.frame_results

## Hop counter (how many hops have been fully processed).
var _hops_processed: int = 0

## Samples consumed so far for hop tracking.
var _samples_since_last_hop: int = 0

## Whether start() has been called and finalize() has not.
var _active: bool = false

## Current stage for frame-spread finalization.
var _finalize_stage: FinalizeStage = FinalizeStage.IDLE

## Last Sequence produced by staged finalization.
var _staged_sequence: Sequence = null

## Processing components for the analyzer's specialized stages.
var _pitch_detector: VoicePitchDetector = VoicePitchDetector.new()
var _note_builder: VoiceNoteBuilder = VoiceNoteBuilder.new()


# ── Public API ───────────────────────────────────────────────────────────────

## Initialize the analyzer for a new recording session.
var _native: Variant

func _init() -> void:
	if not FeatureFlags.native_voice_enabled:
		return
	if not ClassDB.class_exists(&"RhythmVoiceCore") or not ClassDB.class_has_method(&"RhythmVoiceCore", &"sample_count"):
		return
	_native = ClassDB.instantiate(&"RhythmVoiceCore")
	_pitch_detector.native_kernel = weakref(_native)
	_native.attach(self, _sample_buffer, _pitch_detector, _frame_processor, _note_builder)

func _empty_sequence() -> Sequence:
	return Sequence.new([])

func _summary(context, rate, ratio, beats, duration, hops) -> void:
	VoiceAnalyzerDiagnostics.print_summary(summary_diagnostics_enabled, context,
		rate, ANALYSIS_RATE, ratio, beats, duration, _analysis_total_samples,
		hops, _frame_results, _note_builder.candidate_count(),
		_note_builder.sequence_notes(), _note_builder.scale_note_count())

func start(source_sample_rate: float, beats_per_section: int, beat_duration: float) -> void:
	if _native:
		_native.start(source_sample_rate, beats_per_section, beat_duration)
		return
	_source_rate = source_sample_rate
	_downsample_ratio = _source_rate / ANALYSIS_RATE
	_beats_per_section = beats_per_section
	_beat_duration = beat_duration
	_total_duration = float(beats_per_section) * beat_duration

	_max_lag = int(ceil(ANALYSIS_RATE / MIN_FREQ))
	_min_lag = int(floor(ANALYSIS_RATE / MAX_FREQ))

	# Allocate analysis ring buffer (enough for full recording + margin).
	var capture_duration: float = _total_duration + recording_delay_seconds + 2.0 * beat_duration
	var max_analysis_samples: int = int(ceil(capture_duration * ANALYSIS_RATE))
	_sample_buffer.configure(max_analysis_samples)

	_pitch_detector.configure(ANALYSIS_RATE, FRAME_SIZE, _min_lag, _max_lag)
	_frame_processor.configure(_pitch_detector, ANALYSIS_RATE, FRAME_SIZE, HOP_SIZE, MEDIAN_WINDOW)

	# Reset state.
	_hops_processed = 0
	_samples_since_last_hop = 0
	_active = true
	_finalize_stage = FinalizeStage.IDLE
	_staged_sequence = null
	_note_builder.configure(_beats_per_section, _beat_duration, recording_delay_seconds)


## Feed new audio samples (at source sample rate, mono float32).
## Call this every _process frame with samples from AudioEffectCapture.
## `max_hops` bounds how many NSDF hops are processed in this call (negative
## = unbounded). Capping per-frame work keeps long sessions jank-free; any
## leftover hops sit in the analysis buffer and are drained on later calls,
## with finalize() processing whatever remains in one go.
## Returns the number of new hops processed this call.
func push_samples(samples: PackedFloat32Array, max_hops: int = -1, budget_usec: int = 0) -> int:
	if _native:
		return _native.push_samples(samples, max_hops, budget_usec)
	if not _active:
		return 0

	var written: int = _sample_buffer.append_samples(samples, _downsample_ratio)
	if written <= 0:
		return 0
	_samples_since_last_hop += written
	return process_pending_hops(max_hops, budget_usec)


## Process already-downsampled analysis hops without requiring new input.
## Use this after recording stops to spread queued NSDF work over frames.
## Returns the number of hops processed this call.
func process_pending_hops(max_hops: int = -1, budget_usec: int = 0) -> int:
	if _native:
		return _native.process_pending_hops(max_hops, budget_usec)
	if not _active:
		return 0

	_frame_processor.silence_threshold = silence_threshold
	_frame_processor.clarity_threshold = clarity_threshold
	_frame_processor.onset_rms_threshold = onset_rms_threshold
	_frame_processor.offset_rms_threshold = offset_rms_threshold
	_frame_processor.min_silence_duration = min_silence_duration
	_frame_processor.pitch_smooth_alpha = pitch_smooth_alpha

	var processed_hops: int = 0
	var deadline: int = Time.get_ticks_usec() + budget_usec if budget_usec > 0 else 0
	while has_pending_hops():
		if max_hops >= 0 and processed_hops >= max_hops:
			break
		var hop_start: int = _hops_processed * HOP_SIZE
		if not _frame_processor.process_frame(_sample_buffer.analysis_buffer, hop_start, deadline):
			break
		_hops_processed += 1
		processed_hops += 1
		if _samples_since_last_hop >= HOP_SIZE:
			_samples_since_last_hop -= HOP_SIZE
		if deadline > 0 and Time.get_ticks_usec() >= deadline:
			break

	return processed_hops


## Returns true while at least one full analysis frame can still be processed.
func has_pending_hops() -> bool:
	if _native:
		return _native.has_pending_hops()
	var hop_start: int = _hops_processed * HOP_SIZE
	return hop_start + FRAME_SIZE <= _sample_buffer.total_samples


## Time covered by completed hops, relative to the trimmed recording.
func get_processed_recording_time() -> float:
	if _native:
		return _native.get_processed_recording_time()
	return maxf(0.0, float(_hops_processed * HOP_SIZE) / ANALYSIS_RATE - recording_delay_seconds)


## Finalize analysis and return the Sequence. Call after recording stops.
## Performs final smoothing, segmentation, and beat quantization.
func finalize() -> Sequence:
	if _native:
		return _native.finalize()
	if not _active:
		return Sequence.new([])
	_active = false

	# Process any remaining unprocessed hops.
	_active = true
	process_pending_hops()
	_active = false

	return _build_sequence_from_results()


## Begin frame-spread finalization. Call process_finalize_step() each frame
## until it returns true, then read get_staged_sequence().
func begin_staged_finalize() -> void:
	if _native:
		_native.begin_staged_finalize()
		return
	if not _active:
		_staged_sequence = Sequence.new([])
		_finalize_stage = FinalizeStage.DONE
		return
	_staged_sequence = null
	_finalize_stage = FinalizeStage.PENDING_HOPS


## Run pending pitch work once per frame. When caught up, use the rest of
## the same budget for segmentation, quantization and sequence construction.
func finalize_until(deadline_usec: int, max_hops: int = -1) -> bool:
	for stage in range(4):
		var remaining := deadline_usec - Time.get_ticks_usec()
		if remaining <= 0:
			break
		if process_finalize_step(max_hops, remaining):
			return true
		if has_pending_hops():
			break
	return false


## Advance finalization by one bounded step. Returns true when complete.
func process_finalize_step(max_hops: int = -1, budget_usec: int = 2000) -> bool:
	if _native:
		return _native.process_finalize_step(max_hops, budget_usec)
	match _finalize_stage:
		FinalizeStage.IDLE:
			begin_staged_finalize()
		FinalizeStage.PENDING_HOPS:
			process_pending_hops(max_hops, budget_usec)
			if not has_pending_hops():
				_active = false
				_finalize_stage = FinalizeStage.SEGMENT_NOTES
		FinalizeStage.SEGMENT_NOTES:
			_sync_note_builder_settings()
			_note_builder.segment_notes(_frame_results)
			_finalize_stage = FinalizeStage.QUANTIZE_BEATS
		FinalizeStage.QUANTIZE_BEATS:
			_sync_note_builder_settings()
			_note_builder.quantize_to_beats()
			_finalize_stage = FinalizeStage.BUILD_SEQUENCE
		FinalizeStage.BUILD_SEQUENCE:
			_print_summary_diagnostics("staged")
			_staged_sequence = _note_builder.build_sequence()
			_finalize_stage = FinalizeStage.DONE
		FinalizeStage.DONE:
			return true

	return _finalize_stage == FinalizeStage.DONE


## Return the Sequence produced by staged finalization, or an empty one if not ready.
func get_staged_sequence() -> Sequence:
	if _native:
		return _native.get_staged_sequence()
	if _staged_sequence == null:
		return Sequence.new([])
	return _staged_sequence


## Returns true while staged finalization is in progress.
func is_staged_finalizing() -> bool:
	if _native:
		return _native.is_staged_finalizing()
	return _finalize_stage != FinalizeStage.IDLE and _finalize_stage != FinalizeStage.DONE


func _build_sequence_from_results() -> Sequence:
	_sync_note_builder_settings()
	_note_builder.segment_notes(_frame_results)
	_sync_note_builder_settings()
	_note_builder.quantize_to_beats()
	_print_summary_diagnostics("sync")
	return _note_builder.build_sequence()


func _sync_note_builder_settings() -> void:
	_note_builder.one_beat_notes = one_beat_notes
	_note_builder.min_note_duration = min_note_duration
	_note_builder.max_pitch_drift_cents = max_pitch_drift_cents
	_note_builder.drift_frame_count = drift_frame_count
	_note_builder.onset_lookback = onset_lookback
	_note_builder.recording_delay_seconds = recording_delay_seconds


func _print_summary_diagnostics(context: String) -> void:
	VoiceAnalyzerDiagnostics.print_summary(
		summary_diagnostics_enabled,
		context,
		_source_rate,
		ANALYSIS_RATE,
		_downsample_ratio,
		_beats_per_section,
		_beat_duration,
		_analysis_total_samples,
		_hops_processed,
		_frame_results,
		_note_builder.candidate_count(),
		_note_builder.sequence_notes(),
		_note_builder.scale_note_count()
	)


## Returns true if the analyzer is currently active (between start/finalize).
func is_active() -> bool:
	if _native:
		return _native.is_active()
	return _active
