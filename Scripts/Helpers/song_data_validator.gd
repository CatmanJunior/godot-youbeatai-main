class_name SongDataValidator
extends RefCounted


## Returns an empty string when the song can safely replace the live song.
static func get_validation_error(song: SongData) -> String:
	if song.version != SongData.SAVE_FORMAT_VERSION:
		return "Unsupported song format version: %s" % song.version
	if song.bpm <= 0:
		return "BPM must be greater than zero."
	if song.beats_per_section <= 0:
		return "Beats per section must be greater than zero."
	if song.swing < 0.0 or song.swing > 1.0:
		return "Swing must be between 0 and 1."
	if song.song_track == null:
		return "Song track is missing."
	if song.song_track.track_type != TrackData.TrackType.SONG:
		return "Song track has an invalid track type."
	if song.song_track.index != SongTrackData.SONG_TRACK_INDEX:
		return "Song track has an invalid index."
	if song.song_track.section_index != 0:
		return "Song track has an invalid section index."
	if not _has_valid_recording_stream(song.song_track):
		return "Song track recording is not WAV audio."
	if song.sections.is_empty():
		return "Song must contain at least one section."
	if song.current_section_index < 0 or song.current_section_index >= song.sections.size():
		return "Current section index is out of range."

	for section_index: int in range(song.sections.size()):
		var section: SectionData = song.sections[section_index]
		var section_error: String = _get_section_validation_error(
			section,
			section_index,
			song.beats_per_section
		)
		if not section_error.is_empty():
			return section_error
	return ""


static func _get_section_validation_error(
	section: SectionData,
	expected_index: int,
	beats_per_section: int
) -> String:
	if section == null:
		return "Section %d is missing." % expected_index
	if section.index != expected_index:
		return "Section %d has an invalid index." % expected_index
	if section.loop_count < 1 or section.loop_count > SectionData.LOOP_COUNT_MAX:
		return "Section %d has an invalid loop count." % expected_index
	if section.tracks.size() != SectionData.TRACKS_PER_SECTION:
		return "Section %d has an invalid track count." % expected_index

	for track_index: int in range(section.tracks.size()):
		var track: TrackData = section.tracks[track_index]
		if track == null:
			return "Section %d track %d is missing." % [expected_index, track_index]
		if track.index != track_index or track.section_index != expected_index:
			return "Section %d track %d has invalid indices." % [expected_index, track_index]
		if not _has_valid_recording_stream(track):
			return "Section %d track %d recording is not WAV audio." % [expected_index, track_index]
		if track_index < SectionData.SAMPLE_TRACKS_PER_SECTION:
			var sample_error: String = _get_sample_track_validation_error(
				track,
				expected_index,
				track_index,
				beats_per_section
			)
			if not sample_error.is_empty():
				return sample_error
		else:
			var synth_error: String = _get_synth_track_validation_error(
				track,
				expected_index,
				track_index
			)
			if not synth_error.is_empty():
				return synth_error
	return ""


static func _get_sample_track_validation_error(
	track: TrackData,
	section_index: int,
	track_index: int,
	beats_per_section: int
) -> String:
	var location: Array[int] = [section_index, track_index]
	if not track is SampleTrackData:
		return "Section %d track %d must be a sample track." % location
	var sample_track := track as SampleTrackData
	if sample_track.track_type != TrackData.TrackType.SAMPLE:
		return "Section %d track %d has an invalid type." % location
	if sample_track.beats.size() != beats_per_section:
		return "Section %d track %d has an invalid beat count." % location
	return ""


static func _get_synth_track_validation_error(
	track: TrackData,
	section_index: int,
	track_index: int
) -> String:
	var location: Array[int] = [section_index, track_index]
	if not track is SynthTrackData:
		return "Section %d track %d must be a synth track." % location
	if track.track_type != TrackData.TrackType.SYNTH:
		return "Section %d track %d has an invalid type." % location
	return ""


static func _has_valid_recording_stream(track: TrackData) -> bool:
	return track.recorded_audio_stream == null or track.recorded_audio_stream is AudioStreamWAV