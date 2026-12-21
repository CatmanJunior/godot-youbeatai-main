class_name LiveDrumGrid
extends RefCounted

## Each track keeps its own pan, volume and mute bus. The native stream mixes
## its three one-shot layers on demand. Pad auditions still use the old players.
const TRACKS: int = SectionData.SAMPLE_TRACKS_PER_SECTION
var _tracks: Array[SampleTrackPlayer] = []
var _outputs: Array[AudioStreamPlayer] = []
var _voices: Array[AudioStreamPlayback] = []
var _start_ms: float = 0.0
var _last_position: float = -1.0
var _advanced_at: int = 0

func active() -> bool:
	return not _voices.is_empty()

func _prepare(tree: SceneTree) -> bool:
	if not FeatureFlags.native_drums_enabled or not ClassDB.class_exists(&"RhythmGridStream"):
		return false
	if OS.get_cmdline_user_args().has("--script-drums"):
		return false
	if _outputs.is_empty():
		# Discover once, in track order. Avoid a dependency cycle through
		# AudioPlayerManager -> SynthTrackPlayer -> BeatManager.
		var sources: Array[Node] = tree.get_nodes_in_group(&"live_drum_sources")
		if sources.size() != TRACKS:
			return false
		var ordered: Array[SampleTrackPlayer] = []
		ordered.resize(TRACKS)
		for node: Node in sources:
			var track := node as SampleTrackPlayer
			if not track or track.track_index < 0 or track.track_index >= TRACKS or ordered[track.track_index]:
				return false
			ordered[track.track_index] = track
		for track: SampleTrackPlayer in ordered:
			var player := AudioStreamPlayer.new()
			player.name = "LiveDrums"
			player.bus = track.bus_name
			player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
			player.add_to_group("performance_track_streams")
			track.add_child(player)
			_tracks.append(track)
			_outputs.append(player)
	for i: int in range(TRACKS):
		var stream: AudioStream = ClassDB.instantiate(&"RhythmGridStream") as AudioStream
		for j: int in range(_tracks[i].players.size()):
			var source: AudioStreamPlayer = _tracks[i].players[j]
			if not source.stream:
				if j < 2:
					return false
				continue
			var wav := source.stream as AudioStreamWAV
			if not wav or wav.loop_mode != AudioStreamWAV.LOOP_DISABLED or not is_equal_approx(source.pitch_scale, 1.0):
				return false
			if wav.format not in [AudioStreamWAV.FORMAT_8_BITS, AudioStreamWAV.FORMAT_16_BITS]:
				return false
			stream.call(&"set_layer", j, wav.data, wav.format == AudioStreamWAV.FORMAT_16_BITS,
					wav.stereo, wav.mix_rate, AudioServer.get_mix_rate())
		_outputs[i].stream = stream
	return true

func start(tree: SceneTree, now_ms: float, elapsed: float) -> void:
	stop()
	var count: int = SongState.beats_per_section
	if count < 2 or count > 32 or count % 2 != 0 or SongState.sections.is_empty():
		return
	if SongState.beat_duration <= 0.0 or absf(SongState.swing) >= 1.0 or not _prepare(tree):
		return
	_start_ms = now_ms
	_advanced_at = Time.get_ticks_msec()
	_last_position = -1.0
	# Submit all four players together so their sample zero is the same mix.
	# PCM access and validation happen before acquiring the server lock.
	AudioServer.lock()
	for output: AudioStreamPlayer in _outputs:
		output.play()
		if not output.has_stream_playback():
			break
		_voices.append(output.get_stream_playback())
	if _voices.size() == TRACKS:
		for i: int in range(TRACKS):
			_tracks[i].live_voice = _voices[i]
			_tracks[i].update_live_gains()
		refresh(now_ms - elapsed * 1000.0)
	AudioServer.unlock()
	if _voices.size() != TRACKS:
		stop()

func refresh(beat_start_ms: float) -> void:
	if not active():
		return
	var section: SectionData = SongState.current_section
	var duration: float = SongState.beat_duration
	var swing: float = 0.0 if GameState.is_recording else SongState.swing
	var steps: int = SongState.beats_per_section
	var beat: int = GameState.current_beat
	var origin: float = (beat_start_ms - _start_ms) / 1000.0 - duration * (beat - (swing if beat % 2 else 0.0))
	var advance: bool = GameState.song_mode_active and SongState.sections.size() > 1 and GameState.loop_cursor + 1 >= section.loop_count
	if GameState.is_recording and SongState.current_track and SongState.current_track.track_type != TrackData.TrackType.SONG:
		advance = false
	for i: int in range(TRACKS):
		var mask: int = 0
		for j: int in range(steps):
			if section.get_beat(i, j):
				mask |= 1 << j
		_voices[i].call(&"set_grid", mask, steps, origin, duration, swing, not advance)

func time_ms() -> float:
	var wall_ms: float = Time.get_ticks_usec() / 1000.0
	if not active():
		return wall_ms
	var position: float = _voices[0].get_playback_position()
	if position > _last_position:
		_advanced_at = Time.get_ticks_msec()
		_last_position = position
	elif Time.get_ticks_msec() - _advanced_at > 750:
		# A suspended browser AudioContext must not strand the transport.
		stop()
		return wall_ms
	return _start_ms + position * 1000.0

func stop() -> void:
	for track: SampleTrackPlayer in _tracks:
		if is_instance_valid(track):
			track.live_voice = null
	for output: AudioStreamPlayer in _outputs:
		if is_instance_valid(output):
			output.stop()
			output.stream = null
	_voices.clear()
