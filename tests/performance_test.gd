extends Node

const RecorderScript = preload("res://Scripts/Audio/track_recorder.gd")
const SynthRecorderScript = preload("res://Scripts/Audio/synth_voice_recorder.gd")
const SavingLabelScript = preload("res://Scripts/UI/saving_label.gd")

class RecoverySongPlayer extends SongTrackPlayer:
	var last_offset: float = -1.0

	func play(offset: float = 0.0) -> void:
		last_offset = offset

var _failures: int = 0

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	reparent(get_tree().root)
	get_tree().create_timer(45.0).timeout.connect(func() -> void:
		push_error("Performance tests timed out.")
		get_tree().quit(1)
	)
	GameState.mute_speech = true
	GameState.use_achievements = false
	SongState.selected_soundbank = load("res://Resources/Audio/SoundBanks/6_rock/6_rock.tres") as SoundBank
	get_tree().change_scene_to_file(SceneChanger.SCENE_MAIN)
	await get_tree().scene_changed
	for frame: int in range(4):
		await get_tree().process_frame
	var scene: Node = get_tree().current_scene
	var clock: BeatManager = scene.get_node("Managers/BeatManager")
	clock.set_process(false)
	PerformanceSettings.set_process(false)
	if OS.get_cmdline_user_args().has("--song-recording-test"):
		await _test_song_recording(scene)
		print("Song recording regression tests: %s" % ("PASS" if _failures == 0 else "%d failures" % _failures))
		get_tree().quit(0 if _failures == 0 else 1)
		return
	_test_settings(scene.get_node("UserInterface/SettingsPanel"))
	_test_ring(scene.get_node("UserInterface/BeatRing"))
	_test_clock(clock)
	_test_song_recovery()
	_test_live_playback(clock)
	_test_analysis()
	_test_waveform()
	_test_silent_layers(scene.get_node("Managers/AudioManagers/AudioPlayerManager"))
	_test_recording(scene)
	await _test_preview_playback(scene)
	await _test_song_recording(scene)
	await _test_export_interruption(scene)
	_test_quality()
	EventBus.all_players_stop_requested.emit()
	print("Performance regression tests: %s" % ("PASS" if _failures == 0 else "%d failures" % _failures))
	if OS.get_cmdline_user_args().has("--performance-ui-check"):
		EventBus.toggle_settings_menu_requested.emit()
		await get_tree().create_timer(1.0).timeout
		print("PERFORMANCE_UI_READY")
		await get_tree().create_timer(5.0).timeout
	# Give the audio thread time to release the microphone and the metronome.
	get_tree().unload_current_scene()
	await get_tree().create_timer(0.55).timeout
	get_tree().quit(0 if _failures == 0 else 1)

func _test_settings(settings: SettingsUI) -> void:
	var was_visible: bool = settings.is_visible
	var mode: int = GameState.performance_mode
	_check(not settings.has_node("QualityOption"), "Performance selector is temporarily absent")
	EventBus.toggle_settings_menu_requested.emit()
	_check(settings.is_visible != was_visible, "Settings still toggles without the performance selector")
	EventBus.toggle_settings_menu_requested.emit()
	_check(settings.is_visible == was_visible, "Settings can be closed again")
	_check(GameState.performance_mode == mode, "Opening settings preserves the performance preference")

func _test_ring(ring: BeatRingUI) -> void:
	for track: int in range(4):
		for beat: int in range(2):
			SongState.current_section.set_beat(track, beat, true)
	for steps: int in [8, 16, 32]:
		SongState.beats_per_section = steps
		ring._on_song_loaded()
		ring._reset_scales()
		_check(ring._beat_buttons[0].size() == steps, "Grid rebuild uses the requested step count")
		ring._update_beat_sprites(0)
		_check(ring._scale_tweens.size() == 4, "Only the first active column creates tweens")
		ring._update_beat_sprites(1)
		_check(ring._scale_tweens.size() <= 8, "At most two columns animate per step")
		_check(not ring._scale_tweens.has(ring._beat_buttons[0][5]), "Unchanged buttons do not create tweens")
		ring._reset_scales()
		_check(ring._scale_tweens.is_empty(), "Reset kills all scale tweens")
	SongState.beats_per_section = 16
	ring._on_song_loaded()

func _test_clock(clock: BeatManager) -> void:
	EventBus.bpm_set_requested.emit(120)
	EventBus.swing_set_requested.emit(0.2)
	var events: Array[int] = [0, 0]
	var beat_callback: Callable = func(_beat: int) -> void: events[0] += 1
	var recovery_callback: Callable = func(_steps: int, _loops: int) -> void: events[1] += 1
	EventBus.beat_triggered.connect(beat_callback)
	EventBus.transport_resynchronised.connect(recovery_callback)
	clock.current_beat = 0
	clock.last_beat_time = 1000.0
	clock._advance_clock(1100.0)
	_check(events[0] == 1 and GameState.current_beat == 1, "Normal swung beat fires once")
	clock.current_beat = 0
	clock.last_beat_time = 1000.0
	events[0] = 0
	clock._advance_clock(1375.0)
	_check(events[0] == 0 and events[1] == 1, "Stall resynchronises without stale beats")
	_check(GameState.current_beat == 3, "Recovery preserves musical step")
	_check(is_equal_approx(BeatManager.get_section_playback_time(), 0.375), "Recovery preserves swung playback offset")
	clock.current_beat = 0
	clock.last_beat_time = 1000.0
	clock._advance_clock(3601000.0)
	_check(events[0] == 0 and GameState.current_beat == 0, "Long suspension does not replay missed steps")
	GameState.song_mode_active = true
	for section: SectionData in SongState.sections:
		section.loop_count = 2
	GameState.loop_cursor = 0
	EventBus.transport_loops_skipped.emit(5)
	_check(SongState.current_section_index == 2 and GameState.loop_cursor == 1, "Skipped loops update section and loop cursor")
	EventBus.section_switch_requested.emit(0)
	GameState.song_mode_active = false
	EventBus.beat_triggered.disconnect(beat_callback)
	EventBus.transport_resynchronised.disconnect(recovery_callback)
	EventBus.swing_set_requested.emit(0.0)

func _test_live_playback(clock: BeatManager) -> void:
	var native: bool = ClassDB.class_exists(&"RhythmGridStream") and not OS.get_cmdline_user_args().has("--script-drums")
	EventBus.beat_seek_requested.emit(0)
	EventBus.playing_change_requested.emit(true)
	_check(clock._drums.active() == native, "PCM drum grid starts when supported")
	if native:
		var elapsed := [0]
		var count_steps: Callable = func(steps: int) -> void: elapsed[0] += steps
		EventBus.scheduled_steps_elapsed.connect(count_steps)
		clock._advance_clock(clock.last_beat_time + 251.0)
		_check(elapsed[0] == 1 and GameState.current_beat == 2, "Covered visual stall counts the skipped recording step")
		EventBus.scheduled_steps_elapsed.disconnect(count_steps)
	EventBus.section_switch_requested.emit(1)
	_check(GameState.current_beat == 0 and SongState.current_section_index == 1, "Seek uses the new section")
	EventBus.playing_change_requested.emit(false)
	_check(not clock._drums.active(), "Pause stops live audio")
	EventBus.section_switch_requested.emit(0)

func _test_analysis() -> void:
	var imported_notes := Notes.new()
	imported_notes.import_csv()
	_check(not imported_notes.octaves.is_empty() and imported_notes.octaves[0].notes.size() > 1 and imported_notes.octaves[0].notes[1].id == 1 and is_equal_approx(imported_notes.octaves[0].notes[1].frequency, 8.661957218), "Moved note CSV imports into note resources")
	var samples := PackedFloat32Array()
	samples.resize(22050)
	for i: int in range(samples.size()):
		samples[i] = 0.25 * sin(TAU * 220.0 * float(i) / 11025.0)
	var reference := VoiceAnalyzer.new()
	reference.summary_diagnostics_enabled = false
	reference.start(11025.0, 16, 0.125)
	var started: int = Time.get_ticks_usec()
	reference.push_samples(samples)
	var synchronous_ms: float = float(Time.get_ticks_usec() - started) / 1000.0
	var expected: Sequence = reference.finalize()
	_check(expected.notes[4].note == 57, "220 Hz is still detected as A3")
	var caught_up := VoiceAnalyzer.new()
	caught_up.summary_diagnostics_enabled = false
	caught_up.start(11025.0, 16, 0.125)
	caught_up.push_samples(samples, 0)
	caught_up.begin_staged_finalize()
	_check(not caught_up.finalize_until(Time.get_ticks_usec() - 1), "Expired budget yields")
	_check(not caught_up.finalize_until(Time.get_ticks_usec() + 1000000, 1) and caught_up.has_pending_hops(), "Respect the hop cap")
	caught_up.process_pending_hops()
	_check(caught_up.finalize_until(Time.get_ticks_usec() + 1000000), "Caught-up analysis completes in one update")
	if not caught_up.is_staged_finalizing():
		_check(caught_up.get_staged_sequence().notes[4].note == 57, "Batched finalization preserves A3")
	var legacy := VoiceAnalyzer.new()
	legacy.summary_diagnostics_enabled = false
	legacy.start(11025.0, 16, 0.125)
	legacy.push_samples(samples, 0)
	legacy.begin_staged_finalize()
	var legacy_longest_ms: float = 0.0
	while legacy.is_staged_finalizing():
		started = Time.get_ticks_usec()
		legacy.process_finalize_step(2, 0)
		legacy_longest_ms = maxf(legacy_longest_ms, float(Time.get_ticks_usec() - started) / 1000.0)
	var incremental := VoiceAnalyzer.new()
	incremental.summary_diagnostics_enabled = false
	incremental.start(11025.0, 16, 0.125)
	incremental.push_samples(samples, 0)
	incremental.begin_staged_finalize()
	var calls: int = 0
	var longest_ms: float = 0.0
	while incremental.is_staged_finalizing() and calls < 10000:
		started = Time.get_ticks_usec()
		incremental.process_finalize_step(2, 2000)
		longest_ms = maxf(longest_ms, float(Time.get_ticks_usec() - started) / 1000.0)
		calls += 1
	_check(not incremental.is_staged_finalizing(), "Budgeted analysis finishes")
	_check(incremental._frame_results == reference._frame_results, "Budgeting preserves every pitch/RMS result")
	var actual: Sequence = incremental.get_staged_sequence()
	_check(actual.notes.size() == expected.notes.size(), "Budgeting preserves sequence length")
	for i: int in range(mini(actual.notes.size(), expected.notes.size())):
		_check(actual.notes[i].note == expected.notes[i].note and is_equal_approx(actual.notes[i].velocity, expected.notes[i].velocity), "Budgeting preserves quantised note")
	_check(calls > 4, "Analysis yields across multiple steps")
	_check(longest_ms < 20.0, "No full-analysis blocking step on the test host")
	print("Analysis benchmark: synchronous=%.3f ms, two-hop max=%.3f ms, budgeted max=%.3f ms, steps=%d" % [synchronous_ms, legacy_longest_ms, longest_ms, calls])
	var delayed := VoiceAnalyzer.new()
	delayed.recording_delay_seconds = 0.8
	delayed.start(11025.0, 8, 0.075)
	_check(delayed._analysis_buffer.size() >= int(1.5 * 11025.0), "Short loops retain delay-compensation capture headroom")

func _test_song_recovery() -> void:
	var player := RecoverySongPlayer.new()
	GameState.song_mode_active = true
	EventBus.swing_set_requested.emit(0.2)
	for section: int in [0, 2]:
		EventBus.section_switch_requested.emit(section)
		GameState.current_beat = 3
		GameState.beat_progress = 0.5
		GameState.loop_cursor = 1
		player._on_transport_resynchronised(3, 0)
		_check(is_equal_approx(player.last_offset, section * 4.0 + 2.425), "Song recovery includes section, loop, swung beat and fractional progress")
	player.free()
	EventBus.section_switch_requested.emit(0)
	EventBus.beat_seek_requested.emit(0)
	GameState.loop_cursor = 0
	GameState.song_mode_active = false
	EventBus.swing_set_requested.emit(0.0)

func _make_wav() -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	var bytes := PackedByteArray()
	bytes.resize(44100 * 2)
	for i: int in range(44100):
		bytes.encode_s16(i * 2, int(8000.0 * sin(TAU * 220.0 * float(i) / wav.mix_rate)))
	wav.data = bytes
	return wav

func _test_waveform() -> void:
	var wav: AudioStreamWAV = _make_wav()
	var stereo := AudioStreamWAV.new()
	stereo.format = AudioStreamWAV.FORMAT_8_BITS
	stereo.stereo = true
	stereo.data = PackedByteArray([0, 255, 128, 0, 255, 128, 64, 255])
	_check(VoiceSampleBuffer.get_samples(stereo, 2) == PackedFloat32Array([-1.0, 127.0 / 128.0]), "WAV extraction preserves first-channel 8-bit downsampling")
	var pcm16 := AudioStreamWAV.new()
	pcm16.format = AudioStreamWAV.FORMAT_16_BITS
	var pcm16_data := PackedByteArray()
	pcm16_data.resize(4)
	pcm16_data.encode_s16(0, -32768)
	pcm16_data.encode_s16(2, 16384)
	pcm16.data = pcm16_data
	_check(VoiceSampleBuffer.get_samples(pcm16) == PackedFloat32Array([-1.0, 0.5]), "WAV extraction preserves signed 16-bit samples")
	var old_line := Line2D.new()
	var new_line := Line2D.new()
	var reference := SynthWaveform.new(old_line, 196)
	var compact := SynthWaveform.new(new_line, 196)
	reference.update_line(VoiceSampleBuffer.get_samples(wav), wav.mix_rate, wav.get_length())
	compact.update_from_wav(wav)
	_check(compact.offsets.size() == reference.offsets.size(), "Compact waveform preserves point count")
	for i: int in range(compact.offsets.size()):
		_check(compact.offsets[i].is_equal_approx(reference.offsets[i]), "Compact waveform preserves displayed shape")
	old_line.free()
	new_line.free()

func _test_silent_layers(audio: AudioPlayerManager) -> void:
	var player: SampleTrackPlayer = audio.track_players[0] as SampleTrackPlayer
	player.set_streams(_make_wav(), _make_wav())
	player._on_all_players_stop()
	player.set_weights(Vector3(1, 0, 0))
	player.play()
	_check(player.players[0].playing and not player.players[1].playing, "Zero-weight one-shot is not started")
	player.set_weights(Vector3(0, 1, 0))
	_check(player.players[1].playing and not player._needs_restore[1], "Crossfade restores the active skipped tail")
	player._on_all_players_stop()
	player.set_weights(Vector3(1, 0, 0))
	player.play()
	player._recent_hits[1] = PackedFloat64Array([float(Time.get_ticks_usec()) / 1000000.0 - 4.0])
	player.set_weights(Vector3(0, 1, 0))
	_check(not player.players[1].playing, "Expired samples are not replayed")
	player._on_all_players_stop()

func _test_recording(scene: Node) -> void:
	var recorder: RecorderScript = scene.get_node("Managers/AudioManagers/TrackRecorder")
	var synth: SynthRecorderScript = scene.get_node("Managers/AudioManagers/SynthRecorder")
	var clock: BeatManager = scene.get_node("Managers/BeatManager")
	var status: SavingLabelScript = scene.get_node("UserInterface/SavingLabel")
	var recording_error: Label = scene.get_node("RecordingErrorOverlay/RecordingErrorLabel")
	var visualizer: TrackWaveformVisualizer = scene.get_node("UserInterface/BeatRing/Waveform_visualisers")
	var error_messages_were_enabled: bool = FeatureFlags.recording_error_messages_enabled
	FeatureFlags.recording_error_messages_enabled = true
	var messages: Array[String] = []
	var callback: Callable = func(message: String) -> void: messages.append(message)
	EventBus.status_message_requested.connect(callback)
	var track: SynthTrackData = SongState.get_track(0, 4) as SynthTrackData
	var previous := RecordingData.new(track, _make_wav())
	track.recording_data = previous
	track.recorded_audio_stream = previous.audio_stream
	recorder.current_recording_data = RecordingData.new(track)
	recorder.pre_recording_volume = AudioServer.get_bus_volume_db(0)
	GameState.is_recording = true
	clock.current_beat = 0
	clock.last_beat_time = 1000.0
	clock._advance_clock(1375.0)
	_check(not GameState.is_recording and recorder.current_recording_data == null, "Interrupted recording clears capture state")
	_check(track.recording_data == previous and track.recorded_audio_stream == previous.audio_stream, "Interrupted recording preserves previous take")
	_check(recording_error.visible and "timingvertraging" in recording_error.text and "375 ms" in recording_error.text, "Timing interruption shows its diagnostic")
	var error_rect: Rect2 = recording_error.get_global_rect()
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	_check(error_rect.end.y <= viewport_size.y and error_rect.end.y >= viewport_size.y - 20.0, "Recording diagnostic is at the bottom of the viewport")
	_check(messages.is_empty() and not status.visible, "Recording diagnostics do not replace save notifications")
	recorder.current_recording_data = RecordingData.new(track)
	GameState.is_recording = true
	synth._on_recording_started(recorder.current_recording_data)
	synth._capture_discarded_at_start = synth._audio_capture.get_discarded_frames() - 7
	synth._feed_voice_analyzer()
	_check(not GameState.is_recording and recorder.current_recording_data == null, "Capture overflow cancels recording")
	_check(recording_error.visible and "microfoonbuffer vol" in recording_error.text and "7 audioframes" in recording_error.text, "Capture overflow shows its diagnostic")
	recorder.current_recording_data = RecordingData.new(track, _make_wav())
	GameState.is_recording = true
	synth._on_recording_started(recorder.current_recording_data)
	synth._capture_discarded_at_start = synth._audio_capture.get_discarded_frames() - 9
	synth._on_recording_stopped(recorder.current_recording_data)
	_check(not GameState.is_recording and "9 audioframes" in recording_error.text, "Capture overflow at stop shows its diagnostic")
	_check(track.recording_data == previous and track.recorded_audio_stream == previous.audio_stream, "Capture overflow preserves previous take")
	recording_error.call("_process", 15.1)
	_check(not recording_error.visible, "Recording diagnostic expires after its display time")
	FeatureFlags.recording_error_messages_enabled = false
	recorder.current_recording_data = RecordingData.new(track)
	GameState.is_recording = true
	clock.current_beat = 0
	clock.last_beat_time = 1000.0
	clock._advance_clock(1375.0)
	_check(not recording_error.visible and not GameState.is_recording and recorder.current_recording_data == null, "Disabled diagnostics do not prevent recording cancellation")
	FeatureFlags.recording_error_messages_enabled = true
	EventBus.recording_interrupted.emit("Test diagnostic")
	_check(recording_error.visible, "Re-enabled diagnostics are shown")
	FeatureFlags.recording_error_messages_enabled = false
	recording_error.call("_process", 0.0)
	_check(not recording_error.visible, "Disabling diagnostics hides an existing message")
	FeatureFlags.recording_error_messages_enabled = error_messages_were_enabled
	messages.clear()
	status._process(4.1)
	var completed := RecordingData.new(track, _make_wav())
	var previous_offsets: PackedVector2Array = track.synth_waveform_visualizer.offsets.duplicate()
	synth._on_recording_started(completed)
	synth._on_recording_stopped(completed)
	_check(GameState.is_processing_recording and synth._post_stop_processing_active, "Recording plays during note conversion")
	var preview_stream: AudioStreamWAV = synth._preview_player.stream as AudioStreamWAV
	_check(synth._preview_player.playing and preview_stream != null and preview_stream.loop_mode == AudioStreamWAV.LOOP_FORWARD, "Preview loops the finalized recording")
	_check(not scene.has_node("RecordingErrorOverlay/RecordingProcessingLabel"), "Recording processing shows no text overlay")
	_check(visualizer.waveform_lines[0].visible and visualizer.waveform_lines[0].points == visualizer._preview_offsets and not visualizer._preview_offsets.is_empty(), "Preview waveform appears immediately")
	var synth_color: Color = visualizer.track_settings.get_synth_track(0).track_color
	_check(visualizer.waveform_lines[0].self_modulate.is_equal_approx(Color.WHITE), "Preview starts white")
	_check(visualizer._preview_overlay.points.is_empty(), "No part of the preview starts processed")
	visualizer.update_recording_preview(0.5)
	var overlay: Line2D = visualizer._preview_overlay
	var half_points: int = visualizer._preview_offsets.size() / 2
	_check(visualizer.waveform_lines[0].self_modulate.is_equal_approx(Color.WHITE) and overlay.self_modulate.is_equal_approx(synth_color), "Synth 0 uses white for unprocessed and yellow for processed audio")
	_check(overlay.points == visualizer._preview_offsets.slice(0, half_points + 1) and not overlay.closed, "Only the processed half is yellow")
	visualizer.update_recording_preview(0.25)
	_check(overlay.points.size() == half_points + 1, "Processed portion does not move backwards")
	_check(track.recording_data == previous and track.synth_waveform_visualizer.offsets == previous_offsets, "Preview preserves the previous take")
	recorder._start_recording()
	_check(recorder.current_recording_data == null, "New recording cannot synchronously flush analysis")
	EventBus.section_switch_requested.emit(1)
	_check(visualizer.waveform_lines[0].points != visualizer._preview_offsets, "Preview does not appear in another section")
	_check(visualizer.waveform_lines[0].self_modulate.is_equal_approx(synth_color) and not overlay.visible, "Other sections keep their normal synth color")
	EventBus.section_switch_requested.emit(0)
	_check(visualizer.waveform_lines[0].points == visualizer._preview_offsets, "Preview returns when switching back")
	_check(overlay.visible and overlay.points.size() == half_points + 1, "Processed portion returns when switching back")
	visualizer.update_recording_preview(1.0)
	_check(overlay.points == visualizer._preview_offsets and overlay.closed, "Fully processed preview is yellow around the entire circle")
	EventBus.recording_cancelled.emit()
	_check(not synth._preview_player.playing and not GameState.is_processing_recording, "Cancelling preview stops playback and clears processing")
	_check(visualizer._preview_overlay == null and visualizer.waveform_lines[0].self_modulate.is_equal_approx(synth_color), "Cancelling restores the normal waveform color")
	_check(track.recording_data == previous and track.synth_waveform_visualizer.offsets == previous_offsets, "Cancelling preview preserves the previous take")
	var other_track: SynthTrackData = SongState.get_track(0, 5) as SynthTrackData
	var other_recording := RecordingData.new(other_track, _make_wav())
	var other_color: Color = visualizer.track_settings.get_synth_track(1).track_color
	visualizer.show_recording_preview(other_recording)
	visualizer.update_recording_preview(0.5)
	_check(visualizer.waveform_lines[1].self_modulate.is_equal_approx(Color.WHITE) and visualizer._preview_overlay.self_modulate.is_equal_approx(other_color), "Synth 1 uses white for unprocessed and purple for processed audio")
	visualizer.clear_recording_preview()
	_check(visualizer.waveform_lines[1].self_modulate.is_equal_approx(other_color), "Clearing preview restores the synth color")
	completed = RecordingData.new(track, _make_wav())
	synth._on_recording_started(completed)
	synth._on_recording_stopped(completed)
	_check(synth._post_stop_processing_active and synth._preview_player.playing, "Conversion runs during playback")
	_check(messages.is_empty() and not status.visible, "Recording feedback does not replace save notifications")
	EventBus.saving_completed.emit("user://test.ritme")
	_check(status.visible, "Save confirmations remain visible during conversion")
	status._process(4.1)
	_check(not status.visible, "Conversion does not keep unrelated notifications visible indefinitely")
	EventBus.section_switch_requested.emit(1)
	var sequence := Sequence.new([])
	synth._emit_sequence_ready(sequence, completed)
	_check(track.recording_data == completed and track.sequence != null, "Completion updates its original section after switching")
	_check(not GameState.is_processing_recording and messages.is_empty() and not status.visible, "Conversion clears its processing state on completion")
	track.sequence = null
	EventBus.section_switch_requested.emit(0)
	EventBus.status_message_requested.disconnect(callback)

func _test_preview_playback(scene: Node) -> void:
	var synth: SynthRecorderScript = scene.get_node("Managers/AudioManagers/SynthRecorder")
	var track: SynthTrackData = SongState.get_track(0, 4) as SynthTrackData
	var completed := RecordingData.new(track, _make_wav())
	synth._on_recording_started(completed)
	var samples := PackedFloat32Array()
	samples.resize(4096)
	synth._voice_analyzer.push_samples(samples, 0)
	synth._on_recording_stopped(completed)
	_check(synth._post_stop_processing_active and synth._preview_player.playing, "Note conversion starts during playback")
	var deadline: int = Time.get_ticks_msec() + 10000
	while GameState.is_processing_recording and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	_check(not GameState.is_processing_recording and track.recording_data == completed and track.sequence != null, "Analysis automatically commits the recording")
	if GameState.is_processing_recording:
		synth._cleanup_voice_analyzer()
	if track.sequence:
		track.sequence = null

func _test_song_recording(scene: Node) -> void:
	var recorder: RecorderScript = scene.get_node("Managers/AudioManagers/TrackRecorder")
	var original_loop_count: int = SongState.sections[0].loop_count
	var original_stream: AudioStream = SongState.song_track.recorded_audio_stream
	var original_recording: RecordingData = SongState.song_track.recording_data
	var microphone: MicrophoneRecorder = scene.get_node("Managers/AudioManagers/MicrophoneCapture")
	EventBus.recording_started.disconnect(microphone._start_recording)
	EventBus.stop_recording_requested.disconnect(microphone._stop_recording)
	SongState.sections[0].loop_count = 2
	EventBus.playing_change_requested.emit(false)
	EventBus.track_selected.emit(SongTrackData.SONG_TRACK_INDEX)
	EventBus.section_switch_requested.emit(1)
	recorder._start_recording()
	_check(recorder.current_recording_data.state == RecordingData.State.NOT_STARTED, "Song capture waits for the countdown boundary")
	EventBus.beat_triggered.emit(1)
	_check(recorder.current_recording_data.state == RecordingData.State.NOT_STARTED, "Song capture does not start on an intermediate beat")
	EventBus.pre_beat_triggered.emit(0)
	EventBus.beat_triggered.emit(0)
	_check(recorder.current_recording_data.state == RecordingData.State.RECORDING, "Song capture starts on the loop boundary")
	_check(SongState.current_section_index == 0 and GameState.loop_cursor == 0, "Song capture starts at the first section and loop")
	var beats: int = SongState.beats_per_section * SongState.section_count()
	_check(recorder._song_beats_to_record == beats, "Song capture includes repeated sections")
	recorder._handle_recording(recorder.current_recording_data.max_recording_length * 2.0)
	_check(GameState.is_recording, "Elapsed frame time cannot stop song capture before the final beat")
	for step: int in range(1, beats):
		var beat: int = step % SongState.beats_per_section
		EventBus.pre_beat_triggered.emit(beat)
		EventBus.beat_triggered.emit(beat)
	_check(GameState.is_recording and SongState.current_section_index == SongState.sections.size() - 1, "Song capture reaches the final section")
	EventBus.pre_beat_triggered.emit(0)
	EventBus.beat_triggered.emit(0)
	_check(not GameState.is_recording and recorder.current_recording_data == null, "Song capture stops at the end of the last loop")
	SongState.sections[0].loop_count = original_loop_count
	SongState.song_track.recorded_audio_stream = original_stream
	SongState.song_track.recording_data = original_recording
	EventBus.playing_change_requested.emit(false)
	EventBus.track_selected.emit(0)
	EventBus.recording_started.connect(microphone._start_recording)
	EventBus.stop_recording_requested.connect(microphone._stop_recording)
	await get_tree().process_frame

func _test_export_interruption(scene: Node) -> void:
	var exporter: Exporter = scene.get_node("Managers/Exporter")
	var ui: ExportUI = scene.get_node("Managers/Exporter/ExportUI")
	var exported: Array[int] = [0]
	var callback: Callable = func(_data: ExportRecordingData) -> void: exported[0] += 1
	EventBus.export_recording_requested.connect(callback)
	EventBus.export_requested.emit(false, false)
	_check(GameState.is_exporting and ui.started, "Export marks its startup as busy")
	EventBus.export_failed.emit("Test: export onderbroken.")
	for frame: int in range(3):
		await get_tree().process_frame
	await get_tree().create_timer(0.15).timeout
	_check(not exporter.recording and not exporter.recorder.is_recording_active() and not GameState.is_exporting, "Cancelled export cannot restart after awaiting startup")
	_check(not ui.started and not ui.loading.visible and exported[0] == 0, "Cancelled export closes its UI without exporting a partial mix")
	exporter.recorder.set_recording_active(true)
	exporter.recording = true
	GameState.is_exporting = true
	exporter.stop_recording()
	EventBus.export_failed.emit("Test: export onderbroken.")
	await get_tree().create_timer(0.15).timeout
	_check(not exporter.recorder.is_recording_active() and exported[0] == 0, "Cancelled export cannot finish after awaiting its recording tail")
	EventBus.export_recording_requested.disconnect(callback)

func _test_quality() -> void:
	var feature_was_enabled: bool = FeatureFlags.performance_adjuster_enabled
	FeatureFlags.performance_adjuster_enabled = false
	GameState.performance_mode = 0
	GameState.lightweight_graphics = false
	PerformanceSettings._ignore_until_usec = 0
	PerformanceSettings._reset_window()
	for i: int in range(200):
		PerformanceSettings.record_frame(35.0)
	PerformanceSettings._process(0.0)
	_check(not GameState.lightweight_graphics, "Disabled feature flag prevents automatic downgrade")
	var robot: RobotQuality = get_tree().current_scene.get_node("UserInterface/Robot/Robot")
	EventBus.performance_quality_changed.emit(true)
	_check(robot._model != null and robot._sprite == null, "Disabled feature flag keeps the 3D robot")
	FeatureFlags.performance_adjuster_enabled = true
	PerformanceSettings._reset_window()
	for i: int in range(16):
		PerformanceSettings.record_frame(410.0)
	PerformanceSettings._process(0.0)
	_check(GameState.lightweight_graphics, "Auto detects sustained slow frames")
	GameState.performance_mode = 1
	PerformanceSettings._process(0.0)
	_check(not GameState.lightweight_graphics, "Manual Normal overrides automatic downgrade")
	GameState.performance_mode = 2
	GameState.is_recording = true
	PerformanceSettings._process(0.0)
	_check(not GameState.lightweight_graphics, "Quality change waits until recording finishes")
	GameState.is_recording = false
	PerformanceSettings._process(0.0)
	_check(GameState.lightweight_graphics, "Pending quality applies safely")
	_check(robot._sprite != null and robot._model == null, "Lightweight mode replaces the 3D viewport with a sprite")
	EventBus.trigger_animation_requested.emit(KlappyAnimations.AnimationType.CLAP_STOMP)
	_check(robot._sprite.animation == &"clap_stomp", "Combined beat plays the full-body clip")
	EventBus.utterance_started.emit(3)
	for kind: int in [KlappyAnimations.AnimationType.CLAP, KlappyAnimations.AnimationType.STAMP, KlappyAnimations.AnimationType.CLAP_STOMP]:
		EventBus.trigger_animation_requested.emit(kind)
		_check(robot._sprite.animation == &"mouth_talking", "Speech takes priority over beats")
	EventBus.utterance_ended.emit(3)
	_check(robot._sprite.animation == &"reset", "Skipped beats are discarded")
	EventBus.trigger_animation_requested.emit(KlappyAnimations.AnimationType.CLAP)
	_check(robot._sprite.animation == &"clap_solo", "Clapping resumes on the next beat")
	PerformanceSettings._on_scene_changed()
	PerformanceSettings.record_frame(35.0)
	PerformanceSettings._process(0.0)
	_check(PerformanceSettings._frames.is_empty(), "Startup frames are excluded")
	_check(GameState.performance_mode == 2 and GameState.lightweight_graphics, "Manual choice survives scene changes")
	PerformanceSettings._ignore_until_usec = 0
	PerformanceSettings._focused = false
	PerformanceSettings.record_frame(35.0)
	PerformanceSettings._process(0.0)
	_check(PerformanceSettings._frames.is_empty(), "Background frames are excluded")
	PerformanceSettings._focused = true
	PerformanceSettings._on_sampling_paused(true)
	PerformanceSettings._ignore_until_usec = 0
	PerformanceSettings.record_frame(35.0)
	PerformanceSettings._process(0.0)
	_check(PerformanceSettings._frames.is_empty(), "Loading frames are excluded")
	PerformanceSettings._on_sampling_paused(false)
	if OS.has_feature("web"):
		EventBus.performance_mode_requested.emit(1)
		GameState.performance_mode = 0
		PerformanceSettings._load_preference()
		_check(GameState.performance_mode == 1, "Manual preference reloads from disk")
		EventBus.performance_mode_requested.emit(0)
	FeatureFlags.performance_adjuster_enabled = feature_was_enabled
	PerformanceSettings._set_quality(false)

func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("FAIL: " + message)
