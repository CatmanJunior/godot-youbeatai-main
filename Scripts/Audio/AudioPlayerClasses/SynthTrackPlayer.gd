class_name SynthTrackPlayer
extends "res://Scripts/Audio/AudioPlayerClasses/InstrumentTrackPlayer.gd"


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
	for layer in _note_layers:
		var player := players[layer] as NotePlayer
		if player.is_node_ready() and player.soundfont != new_settings.soundfont:
			player.stop()
			remove_child(player)
			player.queue_free()
			players[layer] = _create_layer_player(sub_bus_names[layer], new_settings)
		else:
			player.apply_settings(new_settings)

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

	for i in _recording_layers:
		players[i].stream = recording_data.audio_stream
	_has_recording = true
	if GameState.use_tutorial:
		var _w = Vector3(0.0, 0.0, 1.0)
		set_weights(_w) # force recording layer on with full weight in tutorial to ensure player hears the recording clearly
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
	
	for i in _recording_layers:
		players[i].stream = track_data.recorded_audio_stream
	_has_recording = track_data.recorded_audio_stream != null

	# Always restore saved weights and master volume from track data (not the runtime cache).
	set_weights(track_data.weights)
	set_volume_db(track_data.master_volume)

func _clear_notes() -> void:
	_queued_notes.clear()
	for layer in _note_layers:
		(players[layer] as NotePlayer).cancel_scheduled_notes()

func _play_layers(note: SequenceNote, delay: float = 0.0) -> void:
	for layer in _note_layers:
		(players[layer] as NotePlayer).play_note(note, delay, _note_offset(layer))

func _schedule_note(beat: int, delay: float) -> void:
	var data := track_data as SynthTrackData
	if not _has_recording or not data or not data.sequence or not note_player.has_method(&"clear_events"):
		return
	var note: SequenceNote = data.sequence.get_note_at_beat(beat)
	if note and note.note >= 0:
		_queued_notes[beat] = note
		_play_layers(note, delay)

func _on_beat_triggered(beat: int) -> void:
	if not _has_recording:
		return
	if beat == 0:
		_queued_notes.clear()
	if not _queued_notes.erase(beat) and note_player:
		play_note(beat)
	if beat == 0:
		for i in _recording_layers:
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
	for i in _recording_layers:
		players[i].play(offset) # same frame ÃƒÂ¢Ã¢â‚¬Â Ã¢â‚¬â„¢ phase-locked across all effect layers

func play_note(beat: int) -> void:
	var data: SynthTrackData = track_data
	if data == null or data.sequence == null:
		return
	var note: SequenceNote = data.sequence.get_note_at_beat(beat)
	if note and note_player:
		_play_layers(note)

func stop() -> void:
	for i in _recording_layers: # stop all non-note player layers
		players[i].stop()
	# Also stop all currently playing notes immediately
	if GameState.restarting:
		for layer in _note_layers:
			players[layer].stop()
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

func _make_player(bus: String) -> AudioStreamPlayer:
	return _create_layer_player(bus, null)

func _create_layer_player(bus: String, settings: NotePlayerSettings) -> AudioStreamPlayer:
	var new_player: AudioStreamPlayer
	if sub_bus_names.find(bus) in _note_layers:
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
