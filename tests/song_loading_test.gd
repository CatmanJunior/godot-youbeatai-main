extends Node
## Run the song_loading_test.tscn scene with Godot --headless --path .

const TEST_SAVE_PATH: String = "user://_song_loading_test.tres"
const SAMPLE_WEIGHTS: Vector3 = Vector3(0.1, 0.2, 0.7)
const SONG_WEIGHTS: Vector3 = Vector3(0.6, 0.3, 0.1)

var _failures: int = 0


func _ready() -> void:
	# Append -- --wet-notes to exercise the alternate export routing.
	if "--wet-notes" in OS.get_cmdline_user_args():
		FeatureFlags.synth_wet_notes_enabled = true
	FeatureFlags.synth_alt_mix_enabled = "--alt-mix" in OS.get_cmdline_user_args()
	FeatureFlags.synth_transpose_enabled = "--transpose" in OS.get_cmdline_user_args()
	FeatureFlags.synth_voice_pitch_enabled = "--no-voice-pitch" not in OS.get_cmdline_user_args()
	_run.call_deferred()


func _run() -> void:
	reparent(get_tree().root)
	get_tree().create_timer(45.0).timeout.connect(func() -> void:
		push_error("Song loading test timed out.")
		get_tree().quit(1)
	)
	GameState.mute_speech = true
	GameState.use_achievements = false
	var song: SongData = _make_song()
	var bytes: PackedByteArray = _song_bytes(song)
	if bytes.is_empty():
		get_tree().quit(1)
		return

	_check(get_tree().change_scene_to_file(SceneChanger.SCENE_MAIN_MENU) == OK, "Open main menu")
	await get_tree().scene_changed
	var menu_loader: SongSaveLoadManager = get_tree().current_scene.get_node("MainMenuPanel/SongSaveLoadManager")
	EventBus.song_loaded.connect(_check_loading_overlay)
	menu_loader._load_from_bytes(bytes, "regression.ritme")
	var overlay: Node = get_tree().root.get_node_or_null("SongLoadingOverlay")
	_check(overlay != null, "Overlay appears before loading work")
	await get_tree().scene_changed
	_check(get_tree().root.get_node_or_null("SongLoadingOverlay") == overlay, "Overlay survives main-menu transition")
	await EventBus.song_loaded
	for frame: int in range(3):
		await get_tree().process_frame
	_check(get_tree().root.get_node_or_null("SongLoadingOverlay") == null, "Overlay closes after main-menu load")
	_check(SongState.pending_song == null, "Pending song consumed")
	_check_loaded_song(song)
	await _check_synth_playback()
	var unvisited := SongState.sections[0].tracks[SectionData.SAMPLE_TRACKS_PER_SECTION] as SynthTrackData
	_check(unvisited.synth_waveform_visualizer == null, "Unvisited section defers waveform allocation")
	var loaded := SongState.sections[1].tracks[SectionData.SAMPLE_TRACKS_PER_SECTION] as SynthTrackData
	var previous_sequence: WeakRef = weakref(loaded.sequence)
	loaded = null
	EventBus.track_selected.emit(SongTrackData.SONG_TRACK_INDEX)
	_check(SongState.song_track.weights.is_equal_approx(SONG_WEIGHTS), "Selecting loaded song track preserves its mix")
	_check(SongState.song_track.knob_position == song.song_track.knob_position, "Selecting loaded song track preserves its knob")
	EventBus.track_selected.emit(0)
	await get_tree().process_frame

	var current_scene: Node = get_tree().current_scene
	var loader: SongSaveLoadManager = current_scene.get_node("Managers/SongSaveLoadManager")
	_check(not loader._is_allowed_external('type="Script" path="res://Scripts/VoiceAnalyzer/voice_analyzer.gd"'), "Moving notes does not allow unrelated analyzer scripts")
	_check(not loader._is_allowed_external('type="Script" path="res://Scripts/soundfont/SequenceNote.gd"'), "Removed script directory is not allowed")
	for iteration: int in range(3):
		var saved_bytes: PackedByteArray = loader._serialize_current_song()
		_check(not saved_bytes.is_empty(), "Serialize restored song")
		await loader._load_from_bytes(saved_bytes, "roundtrip_%d.ritme" % iteration)
		_check(get_tree().root.get_node_or_null("SongLoadingOverlay") == null, "Overlay closes after in-game load")
		_check_loaded_song(song)
		await _check_synth_playback()
		_check(previous_sequence.get_ref() == null, "Reload releases the previous sequence")

	EventBus.section_switch_requested.emit(0)
	_check_waveforms(false)
	EventBus.section_switch_requested.emit(1)
	_check_waveforms(true)
	_check_copied_waveforms()

	var empty_song: SongData = _make_song()
	empty_song.chosen_emoij = ""
	empty_song.beats_per_section = 8
	empty_song.current_section_index = 0
	empty_song.song_track = null
	for section: SectionData in empty_song.sections:
		for track: TrackData in section.tracks:
			track.recorded_audio_stream = null
	empty_song.soundbank.synth_effect_profiles[0].pitch_shift = 0.0
	empty_song.soundbank.synth_effect_profiles[0].reverb = 0.0
	empty_song.chosen_emoij = String.chr(0x1F680)
	await loader._load_from_bytes(_song_bytes(empty_song), "different_theme.ritme")
	var emoji_label: Label = current_scene.get_node("UserInterface/ChosenEmoij's")
	_check(emoji_label.text == empty_song.chosen_emoij, "Replace theme during in-game load")
	empty_song.chosen_emoij = ""
	await loader._load_from_bytes(_song_bytes(empty_song), "empty.ritme")
	_check_waveforms(false)
	_check(emoji_label.text.is_empty(), "Empty saved theme replaces previous theme")
	var audio: AudioPlayerManager = current_scene.get_node("Managers/AudioManagers/AudioPlayerManager")
	for layer: int in [SongTrackPlayer.SongLayer.MIX, SongTrackPlayer.SongLayer.VOICE_OVER]:
		_check(audio.song_track_player.players[layer].stream == null, "Clear previous song recording")
	var ring: BeatRingUI = current_scene.get_node("UserInterface/BeatRing")
	_check(ring._beat_buttons[0].size() == 8, "Rebuild shorter beat grid")
	var bus_index := _wet_bus()
	for i in AudioServer.get_bus_effect_count(bus_index):
		var fx := AudioServer.get_bus_effect(bus_index, i)
		if fx is AudioEffectPitchShift or fx is AudioEffectReverb:
			_check(not AudioServer.is_bus_effect_enabled(bus_index, i), "Disable old pitch and reverb")
	_check(AudioServer.get_bus_effect_count(bus_index) == _wet_count(), "Replacing profile keeps one chain")

	var failures_reported: Array[String] = []
	EventBus.song_file_failed.connect(func(message: String) -> void: failures_reported.append(message))
	var old_song: SongData = _make_song()
	old_song.format_version = SongData.FORMAT_VERSION - 1
	await loader._load_from_bytes(_song_bytes(old_song), "old_format.ritme")
	_check(failures_reported.size() == 1, "Unsupported older song format is rejected")
	var unversioned_song: SongData = _make_song()
	unversioned_song.format_version = 0
	await loader._load_from_bytes(_song_bytes(unversioned_song), "unversioned.ritme")
	_check(failures_reported.size() == 2, "Song without a format version is rejected")
	await loader._load_from_bytes("not a song".to_utf8_buffer(), "invalid.ritme")
	_check(failures_reported.size() == 3, "Rejected file reports an error")
	_check(get_tree().root.get_node_or_null("SongLoadingOverlay") == null, "Rejected file clears overlay")
	await loader._on_load_path_selected("user://_missing_loading_test.ritme")
	_check(failures_reported.size() == 4, "Unreadable file reports an error")
	_check(get_tree().root.get_node_or_null("SongLoadingOverlay") == null, "Unreadable file clears overlay")

	EventBus.all_players_stop_requested.emit()
	print("Song loading regression tests: %s" % ("PASS" if _failures == 0 else "%d failures" % _failures))
	get_tree().unload_current_scene()
	await get_tree().create_timer(0.55).timeout
	get_tree().quit(0 if _failures == 0 else 1)


func _wet_bus() -> int:
	if FeatureFlags.synth_alt_mix_enabled:
		return AudioServer.get_bus_index("Synth4_NotePlayer" if FeatureFlags.synth_wet_notes_enabled else "Synth4_Recording")
	return AudioServer.get_bus_index("Synth4_Alt")

func _wet_count() -> int:
	if FeatureFlags.synth_wet_notes_enabled:
		return 5 if FeatureFlags.synth_transpose_enabled else 6
	return 6 if FeatureFlags.synth_voice_pitch_enabled else 5

func _check_song_routing(song: SongTrackPlayer) -> void:
	var wet_notes := FeatureFlags.synth_wet_notes_enabled
	var single := FeatureFlags.synth_alt_mix_enabled
	var voice := SongState.song_track.recorded_audio_stream
	_check(song.players[SongTrackPlayer.SongLayer.VOICE_OVER].stream == voice, "Restore song voice")
	var mix_stream := song.players[SongTrackPlayer.SongLayer.MIX].stream
	_check(mix_stream == (null if single or wet_notes else voice), "Only duplicate song voice in voice-layer mode")
	_check((song.chords.wet_player != null) == (wet_notes and not single), "Only duplicate chords in wet-layer mode")
	var matching_buses := {"Mix": "Alt", "Chord": "NotePlayer", "VoiceOver": "Recording"}
	for suffix in matching_buses:
		var song_bus := AudioServer.get_bus_index("Song6_" + suffix)
		var synth_bus := AudioServer.get_bus_index("Synth4_" + matching_buses[suffix])
		var count := AudioServer.get_bus_effect_count(song_bus)
		_check(count == AudioServer.get_bus_effect_count(synth_bus), "Matching FX count on " + suffix)
		for index in count:
			var fx := AudioServer.get_bus_effect(song_bus, index)
			_check(fx.get_class() == AudioServer.get_bus_effect(synth_bus, index).get_class(), "Matching FX on " + suffix)
	var shift := 4 if FeatureFlags.synth_transpose_enabled else 0
	if wet_notes and not single:
		_check(song.chords._wet_offset.call() == shift, "Transpose processed chords")
		shift = 0
	if single:
		var target := AudioServer.get_bus_index("Song6_Chord" if wet_notes else "Song6_VoiceOver")
		song.set_weights(Vector3.UP if wet_notes else Vector3.BACK)
		_check(AudioServer.is_bus_bypassing_effects(target), "Dry song corner bypasses effects")
		if wet_notes:
			_check(song.chords.note_offset.call() == 0, "Dry song corner restores pitch")
		song.set_weights(Vector3.RIGHT)
		_check(not AudioServer.is_bus_bypassing_effects(target), "Alt restores song effects")
	_check(song.chords.note_offset.call() == shift, "Song chord transposition")
	song.set_weights(SONG_WEIGHTS)

func _check_synth_playback() -> void:
	var audio: AudioPlayerManager = get_tree().current_scene.get_node("Managers/AudioManagers/AudioPlayerManager")
	var chords := audio.song_track_player.chords
	chords.play_chord([60, 64, 67], 0.2)
	var synth := audio.track_players[SectionData.SAMPLE_TRACKS_PER_SECTION] as SynthTrackPlayer
	var bus: int = AudioServer.get_bus_index(synth.note_player.bus)
	var alt := synth.players[SynthTrackPlayer.SynthLayer.ALT]
	var wet := FeatureFlags.synth_wet_notes_enabled and not FeatureFlags.synth_alt_mix_enabled
	_check((alt is NotePlayer) == wet, "Alt source matches routing")
	if FeatureFlags.synth_alt_mix_enabled:
		_check(alt.stream == null and not alt.playing, "Alt has no playback")
		var saved := synth.track_data.weights
		var dry := Vector3.UP if FeatureFlags.synth_wet_notes_enabled else Vector3.BACK
		synth.set_weights(dry)
		_check(AudioServer.is_bus_bypassing_effects(_wet_bus()), "Dry bypasses FX")
		synth.set_weights((dry + Vector3.RIGHT) * 0.5)
		_check(is_equal_approx(AudioServer.get_bus_volume_linear(_wet_bus()), 1.0), "Alt preserves source gain")
		_check(not AudioServer.is_bus_bypassing_effects(_wet_bus()), "Wet enables FX")
		var reverb := AudioServer.get_bus_effect(_wet_bus(), _wet_count() - 1) as AudioEffectReverb
		_check(is_equal_approx(reverb.wet, 0.25), "Half wet reverb")
		synth.set_weights(Vector3.RIGHT)
		_check(is_equal_approx(reverb.wet, 0.5), "Full wet reverb")
		synth.set_weights(saved)
	elif not wet:
		_check(alt.stream == synth.track_data.recorded_audio_stream, "Alt uses original recording")
	var alt_bus := AudioServer.get_bus_index(alt.bus)
	var alt_peak := -200.0
	if FeatureFlags.synth_transpose_enabled:
		var layer := SynthTrackPlayer.SynthLayer.ALT if wet else SynthTrackPlayer.SynthLayer.NOTE
		var scaled := FeatureFlags.synth_alt_mix_enabled and FeatureFlags.synth_wet_notes_enabled
		_check(synth._note_offset(layer) == (1 if scaled else 4), "Transpose synth from bank ratio")
		if wet:
			_check(synth._note_offset(SynthTrackPlayer.SynthLayer.NOTE) == 0, "Dry notes stay at original pitch")
	if not FeatureFlags.synth_voice_pitch_enabled and not FeatureFlags.synth_wet_notes_enabled:
		for i in AudioServer.get_bus_effect_count(_wet_bus()):
			_check(not (AudioServer.get_bus_effect(_wet_bus(), i) is AudioEffectPitchShift), "No pitch shift on voice")
	synth._on_beat_triggered(2)
	var chord_peak := -200.0
	var wet_peak := -200.0
	var chord_bus := AudioServer.get_bus_index(chords.bus)
	var mix_bus := AudioServer.get_bus_index("Song6_Mix")
	var peak: float = -200.0
	var timeout: SceneTreeTimer = get_tree().create_timer(0.5)
	while timeout.time_left > 0.0 and (peak <= -90.0 or chord_peak <= -90.0 or (wet and minf(alt_peak, wet_peak) <= -90.0)):
		await get_tree().process_frame
		peak = maxf(peak, AudioServer.get_bus_peak_volume_left_db(bus, 0))
		chord_peak = maxf(chord_peak, AudioServer.get_bus_peak_volume_left_db(chord_bus, 0))
		wet_peak = maxf(wet_peak, AudioServer.get_bus_peak_volume_left_db(mix_bus, 0))
		alt_peak = maxf(alt_peak, AudioServer.get_bus_peak_volume_left_db(alt_bus, 0))
	_check(chord_peak > -90.0, "Song chord produces audio")
	if wet:
		_check(wet_peak > -90.0, "Song Mix produces processed chord audio")
		_check(alt_peak > -90.0, "Alt produces processed notes")
	_check(peak > -90.0, "Loaded synth produces audio")


func _make_song() -> SongData:
	var song := SongData.new()
	song.format_version = SongData.FORMAT_VERSION
	song.bpm = 137
	song.swing = 0.12
	song.beats_per_section = 32
	song.current_section_index = 1
	song.chosen_emoij = String.chr(0x1F3B5) + String.chr(0x1F31F)
	song.soundbank = load("res://Resources/Audio/SoundBanks/6_rock/6_rock.tres").duplicate(true) as SoundBank
	song.soundbank.synth_effect_profiles[0].pitch_shift = 1.25
	song.soundbank.synth_effect_profiles[0].reverb = 0.65
	var texture: Texture2D = load("res://Resources/Icons/Icons-_28_0029_Leaf.png")
	for index: int in range(2):
		var section := SectionData.new(texture, index)
		section.create_default_tracks()
		section.loop_count = index + 2
		for track: TrackData in section.tracks:
			if track is SampleTrackData:
				track.beats.resize(song.beats_per_section)
		song.sections.append(section)
	song.sections[1].set_beat(0, 31, true)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = 22050
	wav.data = PackedByteArray([0, 20, 40, 60, 80, 60, 40, 20])
	for index: int in [0, SectionData.SAMPLE_TRACKS_PER_SECTION]:
		var track: TrackData = song.sections[1].tracks[index]
		track.recorded_audio_stream = wav
		track.weights = SAMPLE_WEIGHTS
		track.master_volume = -8.0
	var synth_track: SynthTrackData = song.sections[1].tracks[SectionData.SAMPLE_TRACKS_PER_SECTION] as SynthTrackData
	var note := SequenceNote.new()
	note.note = 57
	note.beat = 2
	synth_track.sequence_notes.append(note)
	song.song_track = SongTrackData.new()
	song.song_track.knob_position = Vector2(280.0, 300.0)
	song.song_track.recorded_audio_stream = wav
	song.song_track.weights = SONG_WEIGHTS
	song.song_track.master_volume = -6.0
	return song


func _song_bytes(song: SongData) -> PackedByteArray:
	var error: Error = song.save_to_file(TEST_SAVE_PATH)
	_check(error == OK, "Save test fixture")
	if error != OK:
		return PackedByteArray()
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(TEST_SAVE_PATH)
	DirAccess.remove_absolute(TEST_SAVE_PATH)
	return bytes


func _check_loaded_song(expected: SongData) -> void:
	var current_scene: Node = get_tree().current_scene
	_check(SongState.bpm == expected.bpm, "Restore BPM after bank defaults")
	_check(is_equal_approx(SongState.swing, expected.swing), "Restore swing")
	_check(SongState.current_section_index == 1, "Restore selected section")
	_check(SongState.sections.size() == 2, "Replace initial sections")
	_check(SongState.sections[1].loop_count == 3, "Restore loop counts")
	_check(SongState.sections[1].get_beat(0, 31), "Restore beat pattern")
	var synth_track: SynthTrackData = SongState.sections[1].tracks[SectionData.SAMPLE_TRACKS_PER_SECTION] as SynthTrackData
	_check(synth_track.sequence_notes.size() == 1 and synth_track.sequence_notes[0].note == 57, "Restore saved synth sequence notes")
	var emoji_label: Label = current_scene.get_node("UserInterface/ChosenEmoij's")
	_check(emoji_label.text == expected.chosen_emoij, "Refresh theme emojis")
	var audio: AudioPlayerManager = current_scene.get_node("Managers/AudioManagers/AudioPlayerManager")
	for index: int in [0, SectionData.SAMPLE_TRACKS_PER_SECTION]:
		var track: TrackData = SongState.sections[1].tracks[index]
		_check(track.weights.is_equal_approx(SAMPLE_WEIGHTS), "Preserve saved mix weights")
		_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(audio.track_players[index].bus_name)), -8.0), "Restore track volume")
		_check(audio.track_players[index].players[2].stream == track.recorded_audio_stream, "Restore track recording")
	_check_song_routing(audio.song_track_player)
	_check(SongState.song_track.weights.is_equal_approx(SONG_WEIGHTS), "Restore song mix")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(audio.song_track_player.bus_name)), -6.0), "Restore song volume")
	for bus_name: String in ["Synth4_Alt", "Synth4_NotePlayer", "Synth5_Alt", "Synth5_NotePlayer"]:
		var bus_index: int = AudioServer.get_bus_index(bus_name)
		var chain_size := 6
		if bus_name.ends_with("_Alt"):
			chain_size = 0 if FeatureFlags.synth_alt_mix_enabled else _wet_count()
		elif bus_name.ends_with("_NotePlayer"):
			chain_size = 5 if FeatureFlags.synth_transpose_enabled else 6
			if FeatureFlags.synth_wet_notes_enabled and not FeatureFlags.synth_alt_mix_enabled:
				chain_size = 0
		_check(AudioServer.get_bus_effect_count(bus_index) == chain_size, "Effect routing on %s" % bus_name)
	var effect_bus := _wet_bus()
	var reverb := AudioServer.get_bus_effect(effect_bus, _wet_count() - 1) as AudioEffectReverb
	_check(is_equal_approx(reverb.room_size, 0.65), "Restore reverb value")
	if _wet_count() == 6:
		var pitch := AudioServer.get_bus_effect(effect_bus, 0) as AudioEffectPitchShift
		var amount := 1.0
		if FeatureFlags.synth_alt_mix_enabled:
			amount = 1.0 / 3.0 if FeatureFlags.synth_wet_notes_enabled else 0.125
		_check(is_equal_approx(pitch.pitch_scale, pow(1.25, amount)), "Restore pitch value")
	var profile := EffectProfile.new()
	profile.pitch_shift = 0.5
	_check(profile.semitone_offset(1.0) == -12, "Octave down")
	profile.pitch_shift = 2.0
	_check(profile.semitone_offset(1.0) == 12 and profile.semitone_offset(0.0) == 0, "Octave up and dry")
	var ring: BeatRingUI = current_scene.get_node("UserInterface/BeatRing")
	_check(ring._beat_buttons[0].size() == 32, "Rebuild longer beat grid")
	_check_waveforms(true)


func _check_waveforms(recorded: bool) -> void:
	var visualizer: TrackWaveformVisualizer = get_tree().current_scene.get_node("UserInterface/BeatRing/Waveform_visualisers")
	_check(visualizer.waveform_lines[0].visible == recorded, "Recorded waveform visibility")
	_check(visualizer.waveform_lines[0].points.is_empty() != recorded, "Clear or restore waveform points")
	_check(is_equal_approx(visualizer.progress_bars[0].value, 0.0 if recorded else 1.0), "Placeholder and waveform never overlap")
	_check(not visualizer.waveform_lines[1].visible, "Unrecorded second synth has no stale waveform")
	_check(is_equal_approx(visualizer.progress_bars[1].value, 1.0), "Unrecorded second synth keeps placeholder")


func _check_copied_waveforms() -> void:
	var visualizer: TrackWaveformVisualizer = get_tree().current_scene.get_node("UserInterface/BeatRing/Waveform_visualisers")
	var synth_index: int = SectionData.SAMPLE_TRACKS_PER_SECTION
	var wav: AudioStreamWAV = SongState.sections[1].tracks[synth_index].recorded_audio_stream as AudioStreamWAV

	EventBus.section_switch_requested.emit(0)
	EventBus.section_copy_requested.emit()
	EventBus.section_switch_requested.emit(1)
	EventBus.section_paste_requested.emit()
	var copied_track: SynthTrackData = SongState.current_section.tracks[synth_index] as SynthTrackData
	var recording := RecordingData.new(copied_track, wav)
	copied_track.recorded_audio_stream = wav
	visualizer.update_waveform(recording)
	visualizer.reset_progress_bar(recording)
	EventBus.section_switch_requested.emit(0)
	var source_track: SynthTrackData = SongState.current_section.tracks[synth_index] as SynthTrackData
	_check(source_track.synth_waveform_visualizer.offsets.is_empty(), "Recording in pasted section does not change empty source")
	_check_waveforms(false)
	source_track.synth_waveform_visualizer.offsets = copied_track.synth_waveform_visualizer.offsets.duplicate()
	EventBus.section_switch_requested.emit(0)
	_check_waveforms(false)
	source_track.synth_waveform_visualizer.offsets.clear()
	EventBus.section_switch_requested.emit(1)
	_check_waveforms(true)

	var original_offsets: PackedVector2Array = copied_track.synth_waveform_visualizer.offsets.duplicate()
	EventBus.section_copy_requested.emit()
	EventBus.section_switch_requested.emit(0)
	EventBus.section_paste_requested.emit()
	_check_waveforms(true)
	var new_track: SynthTrackData = SongState.current_section.tracks[synth_index] as SynthTrackData
	var new_wav := AudioStreamWAV.new()
	new_wav.format = AudioStreamWAV.FORMAT_8_BITS
	new_wav.data = PackedByteArray([255, 255, 255, 255])
	new_track.recorded_audio_stream = new_wav
	visualizer.update_waveform(RecordingData.new(new_track, new_wav))
	_check(new_track.synth_waveform_visualizer.offsets != original_offsets, "New recording changes copied waveform")
	EventBus.section_switch_requested.emit(1)
	_check(visualizer.waveform_lines[0].points == original_offsets, "Recording in pasted section preserves source waveform")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % message)


func _check_loading_overlay() -> void:
	var overlay: CanvasLayer = get_tree().root.get_node_or_null("SongLoadingOverlay") as CanvasLayer
	_check(overlay != null and overlay.visible, "Overlay stays visible during song/UI restoration")
	if overlay != null:
		var background: ColorRect = overlay.get_node("Background")
		_check(background.size.is_equal_approx(get_viewport().get_visible_rect().size), "Overlay covers the full viewport")
		_check(background.mouse_filter == Control.MOUSE_FILTER_STOP, "Overlay blocks pointer input")
