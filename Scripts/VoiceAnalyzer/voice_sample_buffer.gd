class_name VoiceSampleBuffer
extends RefCounted

var analysis_buffer: PackedFloat32Array = PackedFloat32Array()
var total_samples: int = 0

var _input_buffer: PackedFloat32Array = PackedFloat32Array()
var _write_position: int = 0


## Extract the first channel of PCM WAV samples as floats in [-1, 1].
static func get_samples(audio: AudioStreamWAV, downsample_factor: int = 1) -> PackedFloat32Array:
	if downsample_factor <= 0:
		return PackedFloat32Array()
	var raw: PackedByteArray = audio.data
	var channels: int = 2 if audio.stereo else 1
	var is_16bit: bool = audio.format == AudioStreamWAV.FORMAT_16_BITS
	if FeatureFlags.native_audio_enabled and ClassDB.class_exists(&"RhythmVoiceCore") and ClassDB.class_has_method(&"RhythmVoiceCore", &"pcm"):
		return ClassDB.class_call_static(&"RhythmVoiceCore", &"pcm", raw, is_16bit, audio.stereo, downsample_factor)
	var byte_step: int = (2 if is_16bit else 1) * channels * downsample_factor
	@warning_ignore("integer_division")
	var num_samples: int = raw.size() / byte_step
	var samples := PackedFloat32Array()
	samples.resize(num_samples)
	for i: int in range(num_samples):
		var offset: int = i * byte_step
		samples[i] = raw.decode_s16(offset) / 32768.0 if is_16bit else float(raw[offset] - 128) / 128.0
	return samples


func configure(capacity: int) -> void:
	_input_buffer = PackedFloat32Array()
	analysis_buffer = PackedFloat32Array()
	analysis_buffer.resize(capacity)
	analysis_buffer.fill(0.0)
	_write_position = 0
	total_samples = 0


func append_samples(samples: PackedFloat32Array, downsample_ratio: float) -> int:
	_input_buffer.append_array(samples)
	var available: int = int(float(_input_buffer.size()) / downsample_ratio)
	if available <= 0:
		return 0

	var written: int = _downsample_into(_input_buffer, downsample_ratio, available)
	if written <= 0:
		return 0

	var consumed_input: int = int(float(written) * downsample_ratio)
	if consumed_input >= _input_buffer.size():
		_input_buffer = PackedFloat32Array()
	else:
		_input_buffer = _input_buffer.slice(consumed_input)
	return written


func _downsample_into(input: PackedFloat32Array, ratio: float, output_count: int) -> int:
	var buffer_size: int = analysis_buffer.size()
	var input_size: int = input.size()
	var written: int = 0
	for i: int in range(output_count):
		if _write_position >= buffer_size:
			break
		var source_position: float = float(i) * ratio
		var source_index: int = int(source_position)
		var fraction: float = source_position - float(source_index)
		var sample: float = 0.0
		if source_index + 1 < input_size:
			sample = input[source_index] * (1.0 - fraction) + input[source_index + 1] * fraction
		elif source_index < input_size:
			sample = input[source_index]
		analysis_buffer[_write_position] = sample
		_write_position += 1
		total_samples += 1
		written += 1
	return written
