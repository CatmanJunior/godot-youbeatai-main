class_name VoiceAnalyzerDiagnostics
extends RefCounted


static func print_summary(
	enabled: bool,
	context: String,
	source_rate: float,
	analysis_rate: float,
	downsample_ratio: float,
	beats_per_section: int,
	beat_duration: float,
	analysis_samples: int,
	processed_hops: int,
	frame_results: Array[Dictionary],
	candidate_count: int,
	sequence_notes: Array[SequenceNote],
	scale_note_count: int
) -> void:
	if not enabled:
		return

	var frame_count: int = frame_results.size()
	var voiced_frame_count: int = 0
	var rms_sum: float = 0.0
	var rms_max: float = 0.0
	var clarity_sum: float = 0.0
	var clarity_max: float = 0.0
	var voiced_rms_sum: float = 0.0
	var voiced_clarity_sum: float = 0.0

	for frame: Dictionary in frame_results:
		var rms: float = frame["rms"]
		var clarity: float = frame["clarity"]
		var voiced: bool = frame["voiced"]
		rms_sum += rms
		clarity_sum += clarity
		rms_max = maxf(rms_max, rms)
		clarity_max = maxf(clarity_max, clarity)
		if voiced:
			voiced_frame_count += 1
			voiced_rms_sum += rms
			voiced_clarity_sum += clarity

	var avg_rms: float = rms_sum / float(frame_count) if frame_count > 0 else 0.0
	var avg_clarity: float = clarity_sum / float(frame_count) if frame_count > 0 else 0.0
	var avg_voiced_rms: float = voiced_rms_sum / float(voiced_frame_count) if voiced_frame_count > 0 else 0.0
	var avg_voiced_clarity: float = voiced_clarity_sum / float(voiced_frame_count) if voiced_frame_count > 0 else 0.0
	var non_rest_count: int = 0
	for note: SequenceNote in sequence_notes:
		if note.note != -1:
			non_rest_count += 1

	print("VoiceAnalyzer summary [%s]: source_rate=%.1fHz analysis_rate=%.1fHz downsample_ratio=%.3f beats=%d beat_duration=%.3fs analysis_samples=%d processed_hops=%d frames=%d voiced_frames=%d candidates=%d sequence_notes=%d non_rest_notes=%d avg_rms=%.5f max_rms=%.5f avg_clarity=%.3f max_clarity=%.3f avg_voiced_rms=%.5f avg_voiced_clarity=%.3f scale_notes=%d" % [
		context,
		source_rate,
		analysis_rate,
		downsample_ratio,
		beats_per_section,
		beat_duration,
		analysis_samples,
		processed_hops,
		frame_count,
		voiced_frame_count,
		candidate_count,
		sequence_notes.size(),
		non_rest_count,
		avg_rms,
		rms_max,
		avg_clarity,
		clarity_max,
		avg_voiced_rms,
		avg_voiced_clarity,
		scale_note_count,
	])
