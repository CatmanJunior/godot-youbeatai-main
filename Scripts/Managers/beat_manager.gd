extends Node
class_name BeatManager

@export var track_settings_registry: TrackUISettingsRegistry

@export var swing_reduce_amount: float = 0.2

const BEATS_PER_BAR: int = 4
## Number of grid steps per BPM beat. Keep this fixed so increasing
## beats_per_section extends the section instead of speeding up each step.
const STEPS_PER_BPM_BEAT: int = 4

var bpm: int:
	get: return SongState.bpm
	set(value):
		EventBus.bpm_changed.emit(value)

var total_beats: int:
	get: return SongState.beats_per_section
	set(value): SongState.beats_per_section = value

var playing: bool:
	set(value):
		if GameState.playing != value:
			EventBus.playing_changed.emit(value)
			GameState.playing = value
	get: return GameState.playing
	
var current_beat: int:
	get: return GameState.current_beat
	set(value):
		GameState.current_beat = value

var swing: float:
	get: return SongState.swing
	set(value):
		EventBus.swing_changed.emit(value)

var beat_duration: float:
	get: return SongState.beat_duration
	set(value): SongState.beat_duration = value

var beat_elapsed: float = 0.0
var beat_progress: float = 0.0
var bar_progress: float = 0.0

var last_beat_time: float = float(Time.get_ticks_usec()) / 1000.0

func _ready():
	if track_settings_registry == null:
		push_error("BeatManager: No TrackUISettingsRegistry assigned! Please assign one in the inspector.")

	EventBus.bpm_up_requested.connect(func(value): bpm += value)
	EventBus.bpm_down_requested.connect(func(value): bpm -= value)
	EventBus.bpm_set_requested.connect(func(value): bpm = value)
	EventBus.play_pause_toggle_requested.connect(_on_play_pause_toggled)
	EventBus.playing_change_requested.connect(_on_playing_change_requested)
	EventBus.beat_seek_requested.connect(_on_beat_seek_requested)
	EventBus.swing_set_requested.connect(func(v: float): swing = v)

	EventBus.soundbank_loaded.connect(_on_soundbank_loaded)

	EventBus.beat_sprite_clicked.connect(_on_beat_sprite_clicked)
	EventBus.beat_set_requested.connect(_set_beat)
	EventBus.template_set.connect(_on_template_set)


# --- BPM functions ---
func get_beat_progress() -> float:
	var swing_adjusted_duration = beat_duration + (beat_duration * _get_swing_offset())
	var progress = beat_elapsed / swing_adjusted_duration
	return clamp(progress, 0.0, 1.0)

func get_bar_progress() -> float:
	var current_beat_with_progress = float(current_beat) + get_beat_progress()
	return current_beat_with_progress / float(total_beats)

func _on_play_pause_toggled():
	playing = not playing

	if playing:
		last_beat_time = float(Time.get_ticks_usec()) / 1000.0
		EventBus.beat_triggered.emit(current_beat)

	if not playing:
		EventBus.all_players_stop_requested.emit()

func _on_playing_change_requested(is_playing: bool):
	if playing == is_playing:
		return
	playing = is_playing

	if playing:
		last_beat_time = float(Time.get_ticks_usec()) / 1000.0
		EventBus.beat_triggered.emit(current_beat)
	
	if not playing:
		EventBus.all_players_stop_requested.emit()

func _process(_delta: float) -> void:
	if playing:
		_advance_clock(float(Time.get_ticks_usec()) / 1000.0)
	_update_progress()

func _update_progress() -> void:
	beat_progress = get_beat_progress()
	bar_progress = get_bar_progress()
	GameState.beat_progress = beat_progress
	GameState.bar_progress = bar_progress

func _advance_clock(current_time: float) -> void:
	var duration_ms: float = beat_duration * 1000.0
	if duration_ms <= 0.0 or total_beats <= 0:
		return
	var elapsed_ms: float = maxf(0.0, current_time - last_beat_time)
	var first_step_ms: float = duration_ms * (1.0 + _get_swing_offset())
	if first_step_ms <= 0.0:
		push_error("BeatManager: invalid swing duration.")
		return
	# Swing cancels across each pair; recovery cost is independent of stall length.
	var pairs: int = int(elapsed_ms / (2.0 * duration_ms))
	var steps: int = pairs * 2
	var advanced_ms: float = float(pairs) * 2.0 * duration_ms
	if elapsed_ms - advanced_ms >= first_step_ms:
		steps += 1
		advanced_ms += first_step_ms
	if steps == 0:
		beat_elapsed = elapsed_ms / 1000.0
		return
	var loops: int = (current_beat + steps) / total_beats
	last_beat_time += advanced_ms
	current_beat = (current_beat + steps) % total_beats
	beat_elapsed = maxf(0.0, (current_time - last_beat_time) / 1000.0)
	_update_progress()
	EventBus.performance_sample.emit(&"beat_lateness_ms", elapsed_ms - first_step_ms)
	if steps > 1:
		if GameState.is_exporting:
			EventBus.export_failed.emit("Het bewaren is onderbroken. Probeer het nog een keer.")
		if GameState.is_recording:
			var phase: float = GameState.beat_progress
			EventBus.recording_interrupted.emit(
				"Opname onderbroken: timingvertraging (%.0f ms sinds laatste stap, %d stappen verstreken). Probeer opnieuw." % [elapsed_ms, steps]
			)
			beat_elapsed = phase * beat_duration * (1.0 + _get_swing_offset())
			last_beat_time = current_time - beat_elapsed * 1000.0
			_update_progress()
		EventBus.all_players_stop_requested.emit()
		EventBus.transport_loops_skipped.emit(loops)
		EventBus.transport_resynchronised.emit(steps, loops)
		EventBus.performance_sample.emit(&"skipped_steps", float(steps))
		return
	EventBus.pre_beat_triggered.emit(current_beat)
	EventBus.beat_triggered.emit(current_beat)
	_trigger_animations_on_beat(current_beat)

func _trigger_animations_on_beat(beat: int) -> void:
	if SongState.current_section.get_beat(0, beat):
		EventBus.trigger_animation_requested.emit(KlappyAnimations.AnimationType.STAMP)
	if SongState.current_section.get_beat(1, beat):
		EventBus.trigger_animation_requested.emit(KlappyAnimations.AnimationType.CLAP)

func _get_swing_offset() -> float:
	if GameState.is_recording:
		return 0.0
	if current_beat % 2 == 1:
		return swing
	else:
		return -swing
 
# --- Beat manager functions ---
func _on_beat_sprite_clicked(p_track: int, beat: int):
	var is_active = SongState.current_section.get_beat(p_track, beat)
	if not is_active and not (GameState.use_tutorial or GameState.energy_points >= 1.0):
		EventBus.beat_state_changed.emit(p_track, beat, is_active)
		EventBus.not_enough_energy.emit()
		return
	
	_set_beat(p_track, beat, not is_active)

	if not is_active:
		EventBus.play_track_requested.emit(p_track)
		EventBus.particles_requested.emit(Vector2.ZERO, track_settings_registry.get_track(p_track).track_color)

	EventBus.track_selected.emit(p_track)

func _set_beat(track: int, beat: int, active: bool):
	"""Set a beat to active or inactive"""
	SongState.current_section.set_beat(track, beat, active)
	EventBus.beat_state_changed.emit(track, beat, active)


#--------------------Static Functions----------------------
static func calculate_time_until_top() -> float:
	var cur_beat: int = GameState.current_beat
	var duration_until_top: float = 0.0
	for beat: int in range(cur_beat, SongState.beats_per_section):
		var swing_offset: float = 0.0
		if not GameState.is_recording:
			swing_offset = SongState.swing if beat % 2 == 1 else -SongState.swing
		var duration: float = SongState.beat_duration * (1.0 + swing_offset)
		duration_until_top += duration * (1.0 - GameState.beat_progress if beat == cur_beat else 1.0)
	return duration_until_top

static func get_section_playback_time() -> float:
	var swing_value: float = 0.0 if GameState.is_recording else SongState.swing
	var odd: bool = GameState.current_beat % 2 == 1
	var elapsed_steps: float = float(GameState.current_beat) - (swing_value if odd else 0.0)
	elapsed_steps += GameState.beat_progress * (1.0 + (swing_value if odd else -swing_value))
	return elapsed_steps * SongState.beat_duration

static func calculate_beat_duration(p_bpm: int, _p_total_beats: int, _beats_per_bar: int) -> float:
	if p_bpm <= 0:
		return 0.0
	var _beat_duration: float = snapped((60.0 / float(p_bpm)) / float(STEPS_PER_BPM_BEAT), 0.001)
	return _beat_duration

#-------------------Event Handlers----------------------

func _on_beat_seek_requested(beat: int):
		#reset beat progress to ensure accurate seeking
		beat_elapsed = 0.0
		beat_progress = 0.0
		bar_progress = 0.0
		GameState.beat_progress = 0.0
		GameState.bar_progress = float(beat) / float(total_beats)
		last_beat_time = float(Time.get_ticks_usec()) / 1000.0
		current_beat = beat
		if playing:
			EventBus.beat_triggered.emit(beat)

func _on_template_set(actives: Array) -> void:
	SongState.current_section.set_beat_actives(actives)

func _on_soundbank_loaded(bank: SoundBank) -> void:
	print("Soundbank loaded: %s" % bank)
	bpm = bank.bpm
	swing = bank.swing * swing_reduce_amount
