class_name VoiceNoteBuilder
extends RefCounted

const NOTE_ID_MIN: int = 48
const NOTE_ID_MAX: int = 83
const MAX_VELOCITY: float = 0.6
const ANALYSIS_RATE: float = 11025.0
const HOP_SIZE: int = 512
const NOTES: Notes = preload("res://Scripts/VoiceAnalyzer/notes.tres")

var one_beat_notes: bool = false
var min_note_duration: float = 0.06
var max_pitch_drift_cents: float = 80.0
var drift_frame_count: int = 3
var onset_lookback: float = 0.025

var _beats_per_section: int = 16
var _beat_duration: float = 0.5
var _total_duration: float = 8.0
var recording_delay_seconds: float = 0.0
var _candidates: Array[NoteCandidate] = []
var _sequence_notes: Array[SequenceNote] = []
var _scale_ids: PackedInt32Array = PackedInt32Array()
var _scale_freqs: PackedFloat32Array = PackedFloat32Array()


class NoteCandidate:
	var start_time: float = 0.0
	var end_time: float = 0.0
	var pitches: PackedFloat32Array = PackedFloat32Array()
	var rms_values: PackedFloat32Array = PackedFloat32Array()
	var _pitch_sum: float = 0.0
	var _rms_sum: float = 0.0

	func append_frame(pitch: float, rms: float) -> void:
		pitches.append(pitch)
		rms_values.append(rms)
		_pitch_sum += pitches[-1]
		_rms_sum += rms_values[-1]

	func avg_pitch() -> float:
		if pitches.is_empty():
			return 0.0
		return _pitch_sum / float(pitches.size())

	func avg_rms() -> float:
		if rms_values.is_empty():
			return 0.0
		return _rms_sum / float(rms_values.size())

	func duration() -> float:
		return end_time - start_time


func configure(beats_per_section: int, beat_duration: float, recording_delay_seconds: float) -> void:
	_beats_per_section = beats_per_section
	_beat_duration = beat_duration
	_total_duration = float(beats_per_section) * beat_duration
	self.recording_delay_seconds = recording_delay_seconds
	_build_scale_table()


func segment_notes(frame_results: Array[Dictionary]) -> void:
	_candidates.clear()
	var current_note: NoteCandidate = null
	var drift_count: int = 0

	for frame: Dictionary in frame_results:
		var time: float = frame["time"]
		var pitch: float = frame["pitch"]
		var rms: float = frame["rms"]
		var voiced: bool = frame["voiced"]

		if not voiced or pitch <= 0.0:
			if current_note != null:
				current_note.end_time = time
				if current_note.duration() >= min_note_duration:
					_candidates.append(current_note)
				current_note = null
			drift_count = 0
			continue

		if current_note == null:
			current_note = NoteCandidate.new()
			current_note.start_time = time
			current_note.end_time = time + float(HOP_SIZE) / ANALYSIS_RATE
			current_note.append_frame(pitch, rms)
			drift_count = 0
		else:
			var cents: float = _cent_diff(pitch, current_note.avg_pitch())
			if cents > max_pitch_drift_cents:
				drift_count += 1
				if drift_count >= drift_frame_count:
					current_note.end_time = time
					if current_note.duration() >= min_note_duration:
						_candidates.append(current_note)
					current_note = NoteCandidate.new()
					current_note.start_time = time
					current_note.end_time = time + float(HOP_SIZE) / ANALYSIS_RATE
					current_note.append_frame(pitch, rms)
					drift_count = 0
			else:
				drift_count = 0
				current_note.end_time = time + float(HOP_SIZE) / ANALYSIS_RATE
				current_note.append_frame(pitch, rms)

	if current_note != null and current_note.duration() >= min_note_duration:
		_candidates.append(current_note)


func quantize_to_beats() -> void:
	_sequence_notes.clear()
	if _beats_per_section <= 0 or _beat_duration <= 0.0:
		return

	var coverage_notes: PackedInt32Array = PackedInt32Array()
	coverage_notes.resize(_beats_per_section)
	coverage_notes.fill(-1)
	var coverage_velocity: PackedFloat32Array = PackedFloat32Array()
	coverage_velocity.resize(_beats_per_section)
	coverage_velocity.fill(0.0)

	for candidate: NoteCandidate in _candidates:
		var start_time: float = candidate.start_time - recording_delay_seconds
		var end_time: float = candidate.end_time - recording_delay_seconds
		if end_time <= 0.0 or start_time >= _total_duration:
			continue
		var onset_time: float = maxf(0.0, start_time - onset_lookback)
		var offset_time: float = minf(end_time, _total_duration)
		var start_beat: int = int(round(onset_time / _beat_duration))
		var end_beat: int = int(round(offset_time / _beat_duration))
		start_beat = clampi(start_beat, 0, _beats_per_section - 1)
		end_beat = clampi(end_beat, start_beat + 1, _beats_per_section)
		var note_id: int = _snap_freq_to_note_id(candidate.avg_pitch())
		var velocity: float = clampf(candidate.avg_rms() * 10.0, 0.1, MAX_VELOCITY)
		var last_beat: int = start_beat + 1 if one_beat_notes else end_beat
		for beat: int in range(start_beat, last_beat):
			if coverage_notes[beat] == -1:
				coverage_notes[beat] = note_id
				coverage_velocity[beat] = velocity

	for beat: int in range(_beats_per_section):
		var sequence_note: SequenceNote = SequenceNote.new()
		sequence_note.beat = beat
		sequence_note.duration = 1
		if coverage_notes[beat] == -1:
			sequence_note.note = -1
			sequence_note.velocity = 0.0
		else:
			sequence_note.note = coverage_notes[beat]
			sequence_note.velocity = coverage_velocity[beat]
		_sequence_notes.append(sequence_note)


func candidate_count() -> int:
	return _candidates.size()


func sequence_notes() -> Array[SequenceNote]:
	return _sequence_notes


func scale_note_count() -> int:
	return _scale_ids.size()


func build_sequence() -> Sequence:
	return Sequence.new(_sequence_notes)


func _build_scale_table() -> void:
	_scale_ids = PackedInt32Array()
	_scale_freqs = PackedFloat32Array()
	if NOTES == null:
		return
	for octave in NOTES.octaves:
		if octave == null:
			continue
		for note in octave.notes:
			if note == null:
				continue
			if note.id >= NOTE_ID_MIN and note.id <= NOTE_ID_MAX:
				_scale_ids.append(note.id)
				_scale_freqs.append(note.frequency)


func _snap_freq_to_note_id(freq: float) -> int:
	if _scale_ids.is_empty() or freq <= 0.0:
		return clampi(int(round(_freq_to_midi(freq))), NOTE_ID_MIN, NOTE_ID_MAX)
	var best_id: int = _scale_ids[0]
	var best_diff: float = absf(freq - _scale_freqs[0])
	for i: int in range(1, _scale_ids.size()):
		var diff: float = absf(freq - _scale_freqs[i])
		if diff < best_diff:
			best_diff = diff
			best_id = _scale_ids[i]
	return best_id


static func _freq_to_midi(freq: float) -> float:
	if freq <= 0.0:
		return 0.0
	return 69.0 + 12.0 * log(freq / 440.0) / log(2.0)


static func _cent_diff(frequency_a: float, frequency_b: float) -> float:
	if frequency_a <= 0.0 or frequency_b <= 0.0:
		return 99999.0
	return absf(1200.0 * log(frequency_a / frequency_b) / log(2.0))
