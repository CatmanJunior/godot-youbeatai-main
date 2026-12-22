class_name SynthTrackPlayer
extends TrackPlayerBase


enum SynthLayer {
	ALT = 0,
	NOTE = 1,
	REC = 2
}

var note_player: NotePlayer:
	get:
		return players[SynthLayer.NOTE] as NotePlayer

var BUS_SUFFIXES: Array[String] = ["Alt", "NotePlayer", "Recording"]

var BUS_PREFIX: String = "Synth"
var _queued_notes: Dictionary[int, SequenceNote] = {}

func _get_bus_suffixes() -> Array[String]:
	return BUS_SUFFIXES

func _get_bus_prefix() -> String:
	return BUS_PREFIX

func _ready() -> void:
	super._ready()
	EventBus.sequence_ready.connect(_on_sequence_ready)
	EventBus.beat_upcoming.connect(_schedule_note)
	EventBus.beat_schedule_cleared.connect(_clear_notes)
	EventBus.transport_resynchronised.connect(_on_transport_resynchronised)

# --- Public API ---
func apply_note_player_settings(new_settings: NotePlayerSettings) -> void:
	# Reusing a live SoundFontPlayer across font loads can bypass max_voices
	# even while the property still reads 4. Bind the font before _ready.
	if note_player.is_node_ready():
		_clear_notes()
		if note_player.soundfont != new_settings.soundfont:
			var old := note_player
			old.stop()
			remove_child(old)
			old.queue_free()
			players[SynthLayer.NOTE] = _create_layer_player(sub_bus_names[SynthLayer.NOTE], new_settings)
			return
	note_player.apply_settings(new_settings)

func setup(index: int, parent_bus: String, settings: NotePlayerSettings = null, pan: float = 0.0) -> void:
	super.setup(index, parent_bus, settings, pan)

	if settings:
		apply_note_player_settings(settings)
	else:
		push_warning("Warning: No note player settings provided for SynthTrackPlayer %d, using defaults." % index)

func _set_recorded_stream(recording_data: RecordingData) -> void:
	if recording_data.track_data.index != track_index:
		return
	if recording_data.section_index != track_data.section_index:
		return

	for i in [SynthLayer.ALT, SynthLayer.REC]: # update all non-note player layers with the new recording
		players[i].stream = recording_data.audio_stream # all layers share the same recording
	_has_recording = true
	if GameState.use_tutorial:
		var _w = Vector3(0.0, 0.0, 1.0)
		set_weights(_w) # force alt layer on with full weight in tutorial to ensure player hears the recording clearly
	else:
		set_weights(_weights) # reapply weights now that streams are loaded

	track_data.set_recording_audio_stream(recording_data)


func _on_soundbank_loaded(bank: SoundBank) -> void:
	var effect_profile = bank.synth_effect_profiles[track_index - SectionData.SAMPLE_TRACKS_PER_SECTION]
	if effect_profile:
		apply_effect_profile(effect_profile) # apply the synth's specific effect profile from the bank
	apply_note_player_settings(bank.noteplayer_settings[track_index - SectionData.SAMPLE_TRACKS_PER_SECTION])

func _on_section_switched(_new) -> void:
	# Clear stale scheduled notes when switching sections
	_clear_notes()
	
	# Reload the new section's recorded stream into the audio players
	if track_data.recorded_audio_stream:
		for i in [SynthLayer.ALT, SynthLayer.REC]:
			players[i].stream = track_data.recorded_audio_stream
		_has_recording = true
	else:
		# No recording in this section — clear streams and flag
		for i in [SynthLayer.ALT, SynthLayer.REC]:
			players[i].stream = null
		_has_recording = false

	
	# Always restore saved weights and master volume from track data (not the runtime cache).
	set_weights(track_data.weights)
	set_volume_db(track_data.master_volume)

func _clear_notes() -> void:
	_queued_notes.clear()
	if note_player:
		note_player.cancel_scheduled_notes()

func _schedule_note(beat: int, delay: float) -> void:
	var data := track_data as SynthTrackData
	if not _has_recording or not data or not data.sequence or not note_player.has_method(&"clear_events"):
		return
	var note: SequenceNote = data.sequence.get_note_at_beat(beat)
	if note and note.note >= 0:
		_queued_notes[beat] = note
		note_player.play_note(note, delay)

func _on_beat_triggered(beat: int) -> void:
	if not _has_recording:
		return
	if beat == 0:
		_queued_notes.clear()
	if not _queued_notes.erase(beat) and note_player:
		play_note(beat)
	if beat == 0:
		for i in [SynthLayer.ALT, SynthLayer.REC]:
			players[i].stop()
			players[i].play() # retrigger recording layer on the downbeat to keep it in sync

func _on_all_players_stop():
	stop()

func _on_transport_resynchronised(_steps: int, _loops: int) -> void:
	play(BeatManager.get_section_playback_time())


## Playback control
func play(offset: float = 0.0) -> void:
	if not _has_recording:
		return
	for i in [SynthLayer.ALT, SynthLayer.REC]:
		players[i].play(offset) # same frame → phase-locked across all effect layers

func play_note(beat: int) -> void:
	var data: SynthTrackData = track_data
	if data == null or data.sequence == null:
		return
	var note: SequenceNote = data.sequence.get_note_at_beat(beat)
	if note and note_player:
		note_player.play_note(note)

func stop() -> void:
	for i in [SynthLayer.ALT, SynthLayer.REC]: # stop all non-note player layers
		players[i].stop()
	# Also stop all currently playing notes immediately
	if GameState.restarting:
		note_player.stop()
	else:
		_clear_notes()
		
# -- Voice Processing ---
func _on_sequence_ready(sequence: Sequence, p_track_data: TrackData) -> void:
	if p_track_data.index != track_index:
		return
	if SongState.get_track(p_track_data.section_index, track_index) != p_track_data:
		return
	var data: SynthTrackData = p_track_data as SynthTrackData
	if sequence and data:
		if data == track_data:
			_clear_notes()
		data.set_sequence(_combine_consecutive_notes(sequence))
		if data.recording_data:
			data.recording_data.state = RecordingData.State.RECORDING_DONE

## Merge runs of the same pitch on consecutive beats into a single longer note.
## Rest sentinels (note == -1) are never merged.
func _combine_consecutive_notes(sequence: Sequence) -> Sequence:
	if sequence == null or sequence.notes.size() == 0:
		return sequence
	var merged: Array[SequenceNote] = []
	for note in sequence.notes:
		if merged.size() > 0:
			var prev: SequenceNote = merged[merged.size() - 1]
			if note.note != -1 and note.note == prev.note and note.beat == prev.beat + prev.duration:
				prev.duration += note.duration
				prev.velocity = maxf(prev.velocity, note.velocity)
				continue
		merged.append(note)
	sequence.notes = merged
	sequence.build_beat_map()
	return sequence

## Override to create NotePlayer for the NOTE layer
func _make_player(bus: String) -> AudioStreamPlayer:
	return _create_layer_player(bus, null)

func _create_layer_player(bus: String, settings: NotePlayerSettings) -> AudioStreamPlayer:
	var new_player: AudioStreamPlayer
	if bus.contains(BUS_SUFFIXES[SynthLayer.NOTE]):
		var synth := NotePlayer.new()
		if settings:
			synth.apply_settings(settings)
		new_player = synth
	else:
		new_player = AudioStreamPlayer.new()
	new_player.name = bus
	new_player.bus = bus
	new_player.add_to_group("performance_track_streams")
	add_child(new_player)
	
	return new_player

func _apply_stereo_pan(pan: float) -> void:
	if FeatureFlags.synth_effects_enabled:
		super._apply_stereo_pan(pan)

func apply_effect_profile(effect_profile: EffectProfile) -> void:
	if not FeatureFlags.synth_effects_enabled:
		return
	_set_bus_effect(AudioServer.get_bus_index(sub_bus_names[SynthLayer.ALT]), effect_profile)
	_set_bus_effect(AudioServer.get_bus_index(sub_bus_names[SynthLayer.NOTE]), effect_profile)

func _set_bus_effect(bus_idx: int, effect_profile: EffectProfile):
	if bus_idx == -1:
		push_error("Bus '%s' not found for applying effect profile." % sub_bus_names[1])
		return
	effect_profile.apply_effects(bus_idx)
