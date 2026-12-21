class_name VoicePitchDetector
extends RefCounted

var native_kernel: WeakRef
var _analysis_rate: float = 11025.0
var min_lag: int = 0
var max_lag: int = 0
var _nsdf_buffer: PackedFloat32Array = PackedFloat32Array()
var _prefix_sq: PackedFloat32Array = PackedFloat32Array()


func configure(analysis_rate: float, frame_size: int, min_lag: int, max_lag: int) -> void:
	_analysis_rate = analysis_rate
	self.min_lag = min_lag
	self.max_lag = max_lag
	_nsdf_buffer.resize(max_lag + 1)
	_prefix_sq.resize(frame_size + 1)


func detect_pitch(frame: PackedFloat32Array, length: int, clarity_threshold: float) -> Vector2:
	prepare_nsdf(frame, length)
	var frame_max_lag: int = mini(self.max_lag, length - 1)
	for lag: int in range(min_lag, frame_max_lag + 1):
		write_nsdf_lag(frame, length, lag)
	return pick_nsdf_peak(min_lag, frame_max_lag, clarity_threshold)


func prepare_nsdf(frame: PackedFloat32Array, length: int) -> void:
	_nsdf_buffer.fill(0.0)
	_prefix_sq[0] = 0.0
	var running: float = 0.0
	var i: int = 0
	while i < length:
		var sample: float = frame[i]
		running += sample * sample
		_prefix_sq[i + 1] = running
		i += 1


func write_nsdf_lag(frame: PackedFloat32Array, length: int, tau: int) -> void:
	var limit: int = length - tau
	var acf: float = 0.0
	if native_kernel:
		acf = native_kernel.get_ref().call("correlation", frame, length, tau)
	else:
		var j: int = 0
		while j < limit:
			acf += frame[j] * frame[j + tau]
			j += 1
	var magnitude: float = _prefix_sq[limit] + _prefix_sq[length] - _prefix_sq[tau]
	_nsdf_buffer[tau] = 2.0 * acf / magnitude if magnitude > 0.0 else 0.0


func pick_nsdf_peak(min_lag: int, max_lag: int, clarity_threshold: float) -> Vector2:
	var best_lag: int = 0
	var best_value: float = -1.0
	var in_positive: bool = _nsdf_buffer[min_lag] > 0.0
	var peak_lag: int = min_lag
	var peak_value: float = _nsdf_buffer[min_lag]

	var lag: int = min_lag + 1
	while lag <= max_lag:
		var value: float = _nsdf_buffer[lag]
		if not in_positive:
			if value > 0.0:
				in_positive = true
				peak_lag = lag
				peak_value = value
		else:
			if value > peak_value:
				peak_lag = lag
				peak_value = value
			elif value < 0.0:
				if peak_value > best_value:
					best_value = peak_value
					best_lag = peak_lag
				in_positive = false
				peak_value = 0.0
		lag += 1

	if in_positive and peak_value > best_value:
		best_value = peak_value
		best_lag = peak_lag

	if best_lag <= 0 or best_value < clarity_threshold:
		return Vector2(0.0, 0.0)

	var refined_lag: float = float(best_lag)
	if best_lag > min_lag and best_lag < max_lag:
		var y_minus: float = _nsdf_buffer[best_lag - 1]
		var y_zero: float = _nsdf_buffer[best_lag]
		var y_plus: float = _nsdf_buffer[best_lag + 1]
		var denominator: float = 2.0 * y_zero - y_minus - y_plus
		if absf(denominator) > 1e-10:
			refined_lag = float(best_lag) + (y_minus - y_plus) / (2.0 * denominator)

	var frequency: float = _analysis_rate / refined_lag
	return Vector2(frequency, clampf(best_value, 0.0, 1.0))
