extends SoundFontPlayer
class_name NotePlayer

var notes: Notes
var instrument: int:
	set(v):
		instrument = v
		if is_inside_tree():
			channel_set_presetindex(0, 0, v)
var base_note: Note
var allow_key_input: bool = false
var gate: float = 0.5
var min_velocity: float = 0.0
var sustain_combined: bool = false

func apply_settings(settings: NotePlayerSettings) -> void:
	if soundfont != settings.soundfont:
		soundfont = settings.soundfont
	notes = settings.notes
	base_note = settings.base_note
	allow_key_input = settings.allow_key_input
	gate = settings.gate
	min_velocity = settings.min_velocity
	sustain_combined = settings.sustain_combined
	volume_db = settings.volume_db
	instrument = settings.instrument
	gain = settings.gain
	sustain_combined = settings.sustain_combined

func _ready():
	# Allow short release tails without accumulating a full loop of voices.
	max_voices = 4
	setup()
	# select instrument
	channel_set_presetindex(0, 0, instrument)

func _input(event):
	if event is InputEventMIDI:
		_process_midi_input(event)
		return
	if event is InputEventKey:
		_process_key_input(event)
		return

func _process_key_input(event: InputEventKey):
	if not allow_key_input:
		return
	var map = {
		KEY_A: 0,
		KEY_S: 2,
		KEY_D: 4,
		KEY_F: 5,
		KEY_G: 7,
		KEY_H: 9,
		KEY_J: 11,
		KEY_K: 12,
		KEY_L: 14,
	}

	if event.keycode not in map:
		return

	if event.is_pressed() and not event.is_echo():
		channel_note_on(0, 0, base_note.id + map[event.keycode], 1.0)
	if event.is_released():
		channel_note_off(0, 0, base_note.id + map[event.keycode])

func _process_midi_input(event: InputEventMIDI):
	channel_set_presetindex(0, event.channel, event.instrument)
	if event.message == MIDI_MESSAGE_NOTE_ON and event.velocity > 0:
		channel_note_on(0, event.channel, event.pitch, event.velocity / 127.0)
	elif event.message == MIDI_MESSAGE_NOTE_OFF or (event.message == MIDI_MESSAGE_NOTE_ON and event.velocity == 0):
		channel_note_off(0, event.channel, event.pitch)

func cancel_scheduled_notes() -> void:
	# Flush future note-ons before stopping held notes, including on seek.
	if has_method(&"clear_events"):
		call(&"clear_events")
		# A section switch can also clear the preset queued by apply_settings().
		channel_set_presetindex(0, 0, instrument)
	note_off_all(0)

func play_note(sequence_note: SequenceNote, delay: float = 0.0, semitones: int = 0) -> void:
	# print("Playing note: %d with velocity %f for duration %f" % [sequence_note.note, sequence_note.velocity, sequence_note.duration])
	if sequence_note.note < 0:
		return
	if sequence_note.velocity < min_velocity:
		return

	# Swing cancels in pairs. An odd-length run has one extra swung step.
	var steps := sequence_note.duration if sustain_combined else 1
	var span := float(steps) * SongState.beat_duration
	if steps % 2 == 1 and not GameState.is_recording:
		var swing := SongState.swing if sequence_note.beat % 2 else -SongState.swing
		span += SongState.beat_duration * swing
	# Release slightly before the next attack, including at fast tempos.
	var hold := maxf(0.001, span - 0.003)
	if steps <= 1:
		hold = minf(gate, hold)

	var t: float = get_time() + delay
	var pitch := clampi(sequence_note.note + semitones, 0, 127)
	channel_note_on(t, 0, pitch, sequence_note.velocity)
	channel_note_off(t + hold, 0, pitch)

func play_note_raw(note: int, duration: float) -> void:
	var t = get_time()
	channel_note_on(t, 0, note, 1.0)
	channel_note_off(t + duration, 0, note)
