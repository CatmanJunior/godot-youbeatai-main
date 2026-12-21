class_name AudioHelpers

## Copy only the final range. PCM captures use complete, interleaved frames.
static func trim_and_cap(original: AudioStreamWAV, offset: float, length: float) -> AudioStreamWAV:
	if original == null:
		return original
	var first: int = maxi(0, int(offset * original.mix_rate))
	return _slice_pcm(original, original.data, first, length)

static func _slice_pcm(original: AudioStreamWAV, raw: PackedByteArray, first: int, length: float) -> AudioStreamWAV:
	var stride: int = (2 if original.stereo else 1) * (2 if original.format == AudioStreamWAV.FORMAT_16_BITS else 1)
	var start: int = mini(raw.size(), first * stride)
	var end: int = raw.size()
	if length > 0.0:
		end = mini(end, start + int(length * original.mix_rate) * stride)
	if start == 0 and end == raw.size():
		return original
	var result := AudioStreamWAV.new()
	result.data = raw.slice(start, end)
	result.mix_rate = original.mix_rate
	result.stereo = original.stereo
	result.format = original.format
	return result

static func cap_audio_duration(original: AudioStream, max_duration: float) -> AudioStream:
	return trim_and_cap(original as AudioStreamWAV, 0.0, max_duration) if original is AudioStreamWAV else original

static func trim_audio_by_time_offset(original: AudioStream, offset_seconds: float) -> AudioStream:
	return trim_and_cap(original as AudioStreamWAV, offset_seconds, 0.0) if original is AudioStreamWAV else original

## Combined trim for sample recordings: uses the known silent lead time to jump
## close to the sound onset, backs off by a small safety buffer, then amplitude-scans
## the remaining short window to find the exact attack without cutting into it.
## silence_threshold is a normalised PCM amplitude (0.0–1.0).
static func trim_sample_smart(
		original: AudioStream,
		silent_lead_time: float,
		silence_threshold: float = 0.01,
		safety_buffer_seconds: float = 0.05, max_duration: float = 0.0) -> AudioStream:
	var wav := original as AudioStreamWAV
	if not wav:
		return original
	var offset: float = maxf(0.0, silent_lead_time - safety_buffer_seconds)
	if FeatureFlags.native_audio_enabled and ClassDB.class_exists(&"RhythmVoiceCore") and ClassDB.class_has_method(&"RhythmVoiceCore", &"scan_from"):
		var raw: PackedByteArray = wav.data
		var wide: bool = wav.format == AudioStreamWAV.FORMAT_16_BITS
		var stride: int = (2 if wide else 1) * (2 if wav.stereo else 1)
		var first: int = int(offset * wav.mix_rate)
		var attack: int = ClassDB.class_call_static(&"RhythmVoiceCore", &"scan_from",
				raw, wide, wav.stereo, silence_threshold, first)
		# Preserve the coarse slice on an entirely silent tail.
		if attack * stride < raw.size():
			first = attack
		return _slice_pcm(wav, raw, first, max_duration)
	var working: AudioStream = trim_audio_by_time_offset(original, offset)
	return cap_audio_duration(trim_audio_stream(working, silence_threshold), max_duration)


## Trims leading silence from an AudioStreamWAV by scanning the raw sample data.
## silence_threshold: normalised amplitude (0.0–1.0) below which a frame counts as silent.
static func trim_audio_stream(original: AudioStream, silence_threshold: float = 0.01) -> AudioStream:
	var original_data: PackedByteArray = original.data
	if original_data.size() == 0:
		return original

	var is_stereo: bool = original.stereo
	var fmt: int = original.format          # 0 = 8-bit, 1 = 16-bit
	var channels: int = 2 if is_stereo else 1
	var bytes_per_sample: int = 2 if fmt == AudioStreamWAV.FORMAT_16_BITS else 1
	var frame_size: int = channels * bytes_per_sample
	@warning_ignore("integer_division")
	var total_frames: int = original_data.size() / frame_size

	var first_sound_frame: int
	if FeatureFlags.native_audio_enabled and ClassDB.class_exists(&"RhythmVoiceCore") and ClassDB.class_has_method(&"RhythmVoiceCore", &"first_sound_frame"):
		first_sound_frame = ClassDB.class_call_static(&"RhythmVoiceCore", &"first_sound_frame",
			original_data, bytes_per_sample == 2, is_stereo, silence_threshold)
	else:
		first_sound_frame = _scan_silence(original_data, fmt, channels, bytes_per_sample, silence_threshold)

	if first_sound_frame <= 0 or first_sound_frame >= total_frames:
		return original

	var trim_bytes: int = first_sound_frame * frame_size
	print("Auto-trim: skipped %d silent frames (%d bytes)" % [first_sound_frame, trim_bytes])

	var trimmed_data: PackedByteArray = original_data.slice(trim_bytes)

	var trimmed: AudioStreamWAV = AudioStreamWAV.new()
	trimmed.data = trimmed_data
	trimmed.mix_rate = original.mix_rate
	trimmed.stereo = original.stereo
	trimmed.format = original.format

	return trimmed


static func _scan_silence(original_data: PackedByteArray, fmt: int, channels: int,
		bytes_per_sample: int, silence_threshold: float) -> int:
	var frame_size := channels * bytes_per_sample
	@warning_ignore("integer_division")
	var total_frames: int = original_data.size() / frame_size
	# Scan for the first frame whose peak amplitude exceeds the threshold
	var first_sound_frame: int = total_frames
	for i in range(total_frames):
		var offset: int = i * frame_size
		var frame_peak: float = 0.0
		for ch in range(channels):
			var s_off: int = offset + ch * bytes_per_sample
			var amplitude: float
			if fmt == AudioStreamWAV.FORMAT_16_BITS: # 16-bit signed little-endian
				var raw: int = original_data[s_off] | (original_data[s_off + 1] << 8)
				if raw >= 32768:
					raw -= 65536
				amplitude = absf(float(raw) / 32768.0)
			else: # 8-bit unsigned
				amplitude = absf(float(original_data[s_off] - 128) / 128.0)
			frame_peak = maxf(frame_peak, amplitude)
		if frame_peak > silence_threshold:
			first_sound_frame = i
			break
	return first_sound_frame
