extends NotePlayer
class_name Chords


var note_offset: Callable
var wet_player: NotePlayer
var _wet_offset: Callable

var song_cursor = 0
var settings: ChordPlayerSettings
var _queued: Dictionary[int, bool] = {}
var _lead_seconds: float = 0.0

func _ready():
	super._ready()
	add_to_group("performance_track_streams")
	base_note = Note.new()
	base_note.id = -12
	gain = -2

	EventBus.beat_triggered.connect(on_beat)
	EventBus.beat_upcoming.connect(_schedule_chord)
	EventBus.beat_schedule_cleared.connect(_on_all_players_stop)
	EventBus.all_players_stop_requested.connect(_on_all_players_stop)
	print("chord player ready")

func _exit_tree():
	EventBus.beat_triggered.disconnect(on_beat)

func _on_all_players_stop() -> void:
	_queued.clear()
	cancel_scheduled_notes()
	if wet_player:
		wet_player.cancel_scheduled_notes()

func set_settings(_settings: ChordPlayerSettings, _bus: StringName) -> void:
	settings = _settings

	# load soundbank
	var soundbank = SongState.selected_soundbank
	if soundbank == null:
		push_warning("Chords: No soundbank selected, using fallback bank '%s'." % settings.fallback_bank.resource_name)
		soundbank = settings.fallback_bank
	soundfont = soundbank.chord_progressions.soundFont
	instrument = soundbank.chord_progressions.instrument
	bus = _bus

# One scheduler drives both layers so each chord emits only one gameplay event.
func add_wet_layer(wet_bus: StringName, offset: Callable) -> void:
	_wet_offset = offset
	wet_player = NotePlayer.new()
	wet_player.soundfont = soundfont
	wet_player.instrument = instrument
	wet_player.gain = -2
	wet_player.bus = wet_bus
	wet_player.add_to_group("performance_track_streams")
	add_child(wet_player)
	wet_player.set_process_input(false)

func _schedule_chord(beat: int, delay: float) -> void:
	if not has_method(&"clear_events"):
		return
	_lead_seconds = delay
	if _play_beat_chord(beat):
		_queued[beat] = true
	_lead_seconds = 0.0

func on_beat(beat: int) -> void:
	if beat == 0:
		_queued.clear()
	if _queued.erase(beat):
		EventBus.chord_played.emit()
	else:
		_play_beat_chord(beat)

func _play_beat_chord(beat: int) -> bool:
	if not SongState.chords_active or not settings or settings.chordDuration <= 0:
		return false
	if beat % settings.chordDuration != 0 or SongState.beats_per_section <= 0:
		return false

	var section: SectionData = SongState.current_section
	if not section or not section.progression or section.progression.chords.is_empty():
		return false
	var length: int = section.progression.chords.size()
	# Short progressions repeat across a 32-step section.
	var divider: int = maxi(1, int(length * settings.chordDuration / float(SongState.beats_per_section)))
	@warning_ignore("integer_division")
	song_cursor = (beat / settings.chordDuration) % maxi(1, length / divider)
	if section.progression_offset:
		song_cursor += section.progression_offset.offset

	var chord: Chord = section.progression.chords[song_cursor % length]
	if not chord:
		return false
	play_chord_object(chord, settings.chordDuration * SongState.beat_duration)
	return true

func play_chord_object(chord: Chord, duration: float):
	match chord.type:
		Chord.ChordType.MAJOR:
			on_chord_major(chord.base_note + base_note.id, duration)		
		Chord.ChordType.MINOR:
			on_chord_minor(chord.base_note + base_note.id, duration)
		Chord.ChordType.SEVEN:
			on_chord_7(chord.base_note + base_note.id, duration)
		Chord.ChordType.MAJOR7:
			on_chord_major_7(chord.base_note + base_note.id, duration)
		Chord.ChordType.MINOR7:
			on_chord_minor_7(chord.base_note + base_note.id, duration)


func play_chord(intervals, duration = 0.5) -> void:
	_play_intervals(self, intervals, duration, note_offset.call() if note_offset.is_valid() else 0)
	if wet_player:
		_play_intervals(wet_player, intervals, duration, _wet_offset.call())
	if not intervals.is_empty() and _lead_seconds == 0.0:
		EventBus.chord_played.emit()

func _play_intervals(player: NotePlayer, intervals: Array, duration: float, shift: int) -> void:
	var t: float = player.get_time() + _lead_seconds - 0.005
	for interval in intervals:
		var pitch := clampi(base_note.id + interval + shift, 0, 127)
		player.channel_note_on(t, 0, pitch, 0.5)
		player.channel_note_off(t + duration, 0, pitch)

func on_chord_major(offset = 0, duration=0.5) -> void:
	play_chord([0 + offset, 4 + offset, 7 + offset], duration)

func on_chord_minor(offset = 0, duration=0.5) -> void:
	play_chord([0 + offset, 3 + offset, 7 + offset], duration)

func on_chord_7(offset = 0, duration=0.5) -> void:
	play_chord([0 + offset, 4 + offset, 7 + offset, 10 + offset], duration)

func on_chord_major_7(offset = 0, duration=0.5) -> void:
	play_chord([0 + offset, 4 + offset, 7 + offset, 11 + offset], duration)

func on_chord_minor_7(offset = 0, duration=0.5) -> void:
	play_chord([0 + offset, 3 + offset, 7 + offset, 10 + offset], duration)

func on_chord_diminished_7(offset = 0, duration=0.5) -> void:
	play_chord([0 + offset, 3 + offset, 6 + offset, 9 + offset], duration)
