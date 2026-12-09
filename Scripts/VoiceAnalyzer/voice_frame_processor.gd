class_name VoiceFrameProcessor
extends RefCounted

var silence_threshold: float = 0.005
var clarity_threshold: float = 0.25
var onset_rms_threshold: float = 0.02
var offset_rms_threshold: float = 0.012
var min_silence_duration: float = 0.04
var pitch_smooth_alpha: float = 0.3

var frame_results: Array[Dictionary] = []

var _pitch_detector: VoicePitchDetector
var _analysis_rate: float = 11025.0
var _frame_size: int = 1024
var _hop_size: int = 512
var _median_window: int = 5
var _pending_frame: PackedFloat32Array = PackedFloat32Array()
var _pending_rms: float = 0.0
var _pending_lag: int = 0
var _median_scratch: PackedFloat32Array = PackedFloat32Array()
var _pitch_history: PackedFloat32Array = PackedFloat32Array()
var _smoothed_pitch: float = 0.0
var _is_voiced: bool = false
var _silence_frames: int = 0
var _voiced_frames: int = 0


func configure(
	pitch_detector: VoicePitchDetector,
	analysis_rate: float,
	frame_size: int,
	hop_size: int,
	median_window: int
) -> void:
	_pitch_detector = pitch_detector
	_analysis_rate = analysis_rate
	_frame_size = frame_size
	_hop_size = hop_size
	_median_window = median_window
	frame_results.clear()
	_pending_frame = PackedFloat32Array()
	_pending_rms = 0.0
	_pending_lag = 0
	_median_scratch.resize(_median_window)
	_median_scratch.fill(0.0)
	_pitch_history.resize(_median_window)
	_pitch_history.fill(0.0)
	_smoothed_pitch = 0.0
	_is_voiced = false
	_silence_frames = 0
	_voiced_frames = 0


func process_frame(analysis_buffer: PackedFloat32Array, start_sample: int, deadline: int) -> bool:
	if _pending_frame.is_empty():
		_pending_frame = analysis_buffer.slice(start_sample, start_sample + _frame_size)
		_pending_rms = _compute_rms(_pending_frame, _frame_size)
		_pending_lag = _pitch_detector.min_lag
		if _pending_rms >= silence_threshold:
			_pitch_detector.prepare_nsdf(_pending_frame, _frame_size)

	var result: Vector2 = Vector2.ZERO
	if _pending_rms >= silence_threshold:
		while _pending_lag <= _pitch_detector.max_lag:
			_pitch_detector.write_nsdf_lag(_pending_frame, _frame_size, _pending_lag)
			_pending_lag += 1
			if deadline > 0 and Time.get_ticks_usec() >= deadline:
				return false
		result = _pitch_detector.pick_nsdf_peak(
			_pitch_detector.min_lag,
			_pitch_detector.max_lag,
			clarity_threshold
		)
	_finish_frame(start_sample, _pending_rms, result.x, result.y)
	_pending_frame = PackedFloat32Array()
	return true


func _finish_frame(start_sample: int, rms: float, pitch: float, clarity: float) -> void:
	var filtered_pitch: float = _median_filter_pitch(pitch if clarity >= clarity_threshold else 0.0)

	if filtered_pitch > 0.0 and _smoothed_pitch > 0.0:
		_smoothed_pitch += pitch_smooth_alpha * (filtered_pitch - _smoothed_pitch)
	elif filtered_pitch > 0.0:
		_smoothed_pitch = filtered_pitch

	var frame_voiced: bool = false
	if not _is_voiced:
		if rms >= onset_rms_threshold and clarity >= clarity_threshold and filtered_pitch > 0.0:
			_voiced_frames += 1
			_silence_frames = 0
			if _voiced_frames >= 2:
				_is_voiced = true
				frame_voiced = true
		else:
			_voiced_frames = 0
			_silence_frames += 1
	else:
		if rms < offset_rms_threshold or clarity < clarity_threshold * 0.7:
			_silence_frames += 1
			_voiced_frames = 0
			var silence_duration: float = float(_silence_frames) * (float(_hop_size) / _analysis_rate)
			if silence_duration >= min_silence_duration:
				_is_voiced = false
		else:
			_silence_frames = 0
			_voiced_frames += 1
			frame_voiced = true

	var time_seconds: float = float(start_sample) / _analysis_rate
	frame_results.append({
		"time": time_seconds,
		"pitch": _smoothed_pitch if frame_voiced else 0.0,
		"rms": rms,
		"clarity": clarity,
		"voiced": frame_voiced,
	})


func _compute_rms(frame: PackedFloat32Array, length: int) -> float:
	var sum: float = 0.0
	var i: int = 0
	while i < length:
		var sample: float = frame[i]
		sum += sample * sample
		i += 1
	return sqrt(sum / float(length))


func _median_filter_pitch(pitch: float) -> float:
	for i: int in range(_median_window - 1):
		_pitch_history[i] = _pitch_history[i + 1]
	_pitch_history[_median_window - 1] = pitch

	var count: int = 0
	for i: int in range(_median_window):
		var value: float = _pitch_history[i]
		if value > 0.0:
			var j: int = count - 1
			while j >= 0 and _median_scratch[j] > value:
				_median_scratch[j + 1] = _median_scratch[j]
				j -= 1
			_median_scratch[j + 1] = value
			count += 1

	if count == 0:
		return 0.0

	@warning_ignore("integer_division")
	return _median_scratch[count / 2]
