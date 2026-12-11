extends Node

const SONG_DATA_VALIDATOR = preload("res://Scripts/Helpers/song_data_validator.gd")
const TEST_PATH: String = "user://song_save_load_round_trip_test.res"

var _failures: Array[String] = []


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var original: SongData = _build_song()
	SongState.data = original
	SongState.current_section = original.sections[1]

	var snapshot: SongData = SongData.from_current()
	_expect(
		SONG_DATA_VALIDATOR.get_validation_error(snapshot).is_empty(),
		"Snapshot should be valid."
	)
	_assert_snapshot_fields(snapshot)

	original.sections[0].tracks[0].beats[0] = false
	var copied_sample := snapshot.sections[0].tracks[0] as SampleTrackData
	_expect(copied_sample.beats[0], "Snapshot beats should not share their source array.")

	var save_error: Error = snapshot.save_to_file(TEST_PATH)
	_expect(save_error == OK, "Binary song resource should save successfully.")
	if save_error != OK:
		_finish()
		return

	var loaded: SongData = SongData.load_from_file(TEST_PATH)
	_expect(loaded != null, "Saved song resource should load successfully.")
	if loaded == null:
		_finish()
		return
	_assert_round_trip_fields(loaded)
	_assert_runtime_rebuild(loaded)
	_assert_invalid_songs_are_rejected(loaded)
	_assert_web_file_envelope()
	_finish()


func _build_song() -> SongData:
	var song := SongData.new()
	song.bpm = 137
	song.beats_per_section = 8
	song.swing = 0.17
	song.current_section_index = 1
	song.title = "Round trip"
	song.created_at = "2026-09-02T12:34:56"
	song.version = SongData.SAVE_FORMAT_VERSION

	var song_track := SongTrackData.new()
	song_track.knob_position = Vector2(101.0, 202.0)
	song_track.master_volume = -3.5
	song_track.weights = Vector3(0.1, 0.2, 0.7)
	song_track.recorded_audio_stream = _make_wav(90)
	song_track.recording_data = RecordingData.new(
		song_track,
		song_track.recorded_audio_stream as AudioStreamWAV
	)
	song.song_track = song_track

	var sections: Array[SectionData] = []
	for section_index: int in range(2):
		sections.append(_build_section(section_index))
	song.sections = sections
	return song


func _build_section(section_index: int) -> SectionData:
	var section := SectionData.new(null, section_index)
	section.loop_count = section_index + 2
	section.progression = ChordProgression.new()
	section.progression_offset = ProgressionOffset.new()
	section.progression_offset.progression = section_index + 3
	section.progression_offset.offset = section_index + 5

	var tracks: Array[TrackData] = []
	for track_index: int in range(SectionData.SAMPLE_TRACKS_PER_SECTION):
		tracks.append(_build_sample_track(track_index, section_index))
	for track_index: int in range(
		SectionData.SAMPLE_TRACKS_PER_SECTION,
		SectionData.TRACKS_PER_SECTION
	):
		tracks.append(_build_synth_track(track_index, section_index))
	section.tracks = tracks
	return section


func _build_sample_track(track_index: int, section_index: int) -> SampleTrackData:
	var track := SampleTrackData.new(track_index, section_index)
	track.beats.resize(8)
	track.beats.fill(false)
	track.beats[(track_index + section_index) % track.beats.size()] = true
	track.knob_position = Vector2(track_index * 10.0, section_index * 20.0)
	track.master_volume = float(track_index) - 8.0
	track.weights = Vector3(0.2, 0.3, 0.5)
	track.main_audio_stream = _make_wav(10 + track_index)
	track.alt_audio_stream = _make_wav(20 + track_index)
	if track_index == 0:
		track.recorded_audio_stream = _make_wav(30 + section_index)
		track.recording_data = RecordingData.new(
			track,
			track.recorded_audio_stream as AudioStreamWAV
		)
	return track


func _build_synth_track(track_index: int, section_index: int) -> SynthTrackData:
	var track := SynthTrackData.new(track_index, section_index)
	track.knob_position = Vector2(track_index * 10.0, section_index * 20.0)
	track.master_volume = float(track_index) - 8.0
	track.weights = Vector3(0.4, 0.4, 0.2)
	track.recorded_audio_stream = _make_wav(40 + track_index + section_index)
	track.recording_data = RecordingData.new(
		track,
		track.recorded_audio_stream as AudioStreamWAV
	)
	var note := SequenceNote.new()
	note.note = 60 + track_index
	note.duration = 2
	note.beat = section_index
	note.velocity = 0.75
	note.chord = "Cm"
	track.sequence_notes = [note]
	track.rebuild_sequence()
	return track


func _make_wav(sample_value: int) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = 8000
	wav.stereo = false
	wav.data = PackedByteArray([
		sample_value,
		sample_value + 1,
		sample_value + 2,
		sample_value + 3,
	])
	return wav


func _assert_snapshot_fields(song: SongData) -> void:
	_expect(song.title == "Round trip", "Snapshot should preserve the title.")
	_expect(song.created_at == "2026-09-02T12:34:56", "Snapshot should preserve creation time.")
	_expect(song.version == SongData.SAVE_FORMAT_VERSION, "Snapshot should use the current format.")
	_expect(song.sections[1].loop_count == 3, "Snapshot should preserve loop counts.")
	_expect(song.sections[1].progression != null, "Snapshot should preserve chord progressions.")
	_expect(
		song.sections[1].progression != SongState.data.sections[1].progression,
		"Snapshot chord progressions should be independent."
	)
	var offset: ProgressionOffset = song.sections[1].progression_offset
	_expect(
		offset.progression == 4 and offset.offset == 6,
		"Snapshot should preserve chord offsets."
	)
	_expect(
		song.song_track.recording_data == null,
		"Snapshot should omit runtime recording wrappers."
	)
	var synth := song.sections[0].tracks[4] as SynthTrackData
	_expect(synth.sequence == null, "Snapshot should omit runtime sequences.")
	_expect(synth.sequence_notes.size() == 1, "Snapshot should preserve sequence notes.")
	var live_sample := SongState.data.sections[0].tracks[0] as SampleTrackData
	var copied_sample := song.sections[0].tracks[0] as SampleTrackData
	_expect(
		copied_sample.recorded_audio_stream != live_sample.recorded_audio_stream,
		"Snapshot recordings should be independent."
	)


func _assert_round_trip_fields(song: SongData) -> void:
	_expect(song.bpm == 137, "Round trip should preserve BPM.")
	_expect(song.beats_per_section == 8, "Round trip should preserve beat count.")
	_expect(is_equal_approx(song.swing, 0.17), "Round trip should preserve swing.")
	_expect(song.current_section_index == 1, "Round trip should preserve the active section.")
	_expect(song.sections.size() == 2, "Round trip should preserve all sections.")
	_expect(song.sections[1].loop_count == 3, "Round trip should preserve loop counts.")
	var sample := song.sections[0].tracks[0] as SampleTrackData
	_expect(sample.beats[0], "Round trip should preserve sample beats.")
	_expect(sample.knob_position == Vector2.ZERO, "Round trip should preserve knob positions.")
	_expect(is_equal_approx(sample.master_volume, -8.0), "Round trip should preserve track volume.")
	_expect(sample.weights == Vector3(0.2, 0.3, 0.5), "Round trip should preserve mix weights.")
	var recording := sample.recorded_audio_stream as AudioStreamWAV
	_expect(recording != null, "Round trip should preserve recorded WAV streams.")
	if recording != null:
		_expect(recording.data == PackedByteArray([30, 31, 32, 33]), "WAV bytes should round-trip.")
	var synth := song.sections[1].tracks[4] as SynthTrackData
	_expect(synth.sequence_notes[0].note == 64, "Round trip should preserve synth notes.")
	_expect(synth.sequence_notes[0].chord == "Cm", "Round trip should preserve note chords.")
	_expect(song.song_track.knob_position == Vector2(101.0, 202.0), "Song mix should round-trip.")


func _assert_runtime_rebuild(song: SongData) -> void:
	song.song_track.rebuild_runtime()
	for section: SectionData in song.sections:
		section.rebuild_runtime()
	var sample := song.sections[0].tracks[0] as SampleTrackData
	_expect(sample.recording_data != null, "Sample recording wrapper should be rebuilt.")
	var synth := song.sections[0].tracks[4] as SynthTrackData
	_expect(synth.recording_data != null, "Synth recording wrapper should be rebuilt.")
	_expect(synth.sequence != null, "Synth runtime sequence should be rebuilt.")
	_expect(song.song_track.recording_data != null, "Song recording wrapper should be rebuilt.")


func _assert_invalid_songs_are_rejected(song: SongData) -> void:
	var valid_version: String = song.version
	song.version = "999.0"
	_expect(
		not SONG_DATA_VALIDATOR.get_validation_error(song).is_empty(),
		"Unknown formats should be rejected."
	)
	song.version = valid_version
	var removed_track: TrackData = song.sections[0].tracks.pop_back()
	_expect(
		not SONG_DATA_VALIDATOR.get_validation_error(song).is_empty(),
		"Malformed track layouts should be rejected."
	)
	song.sections[0].tracks.append(removed_track)


func _assert_web_file_envelope() -> void:
	var manager := SongSaveLoadManager.new()
	var payload := PackedByteArray([1, 2, 3, 4])
	var wrapped: PackedByteArray = manager.wrap_web_file(payload)
	_expect(manager.unwrap_web_file(wrapped) == payload, "Valid .rrsong data should unwrap.")
	_expect(
		manager.unwrap_web_file(payload).is_empty(),
		"Files without the .rrsong header should be rejected."
	)
	manager.free()


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _finish() -> void:
	if FileAccess.file_exists(TEST_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_PATH))
	if _failures.is_empty():
		print("Song save/load round-trip test passed.")
		get_tree().quit(0)
		return
	for failure: String in _failures:
		push_error(failure)
	get_tree().quit(1)