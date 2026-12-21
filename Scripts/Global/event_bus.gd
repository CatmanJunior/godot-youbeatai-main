extends Node

@warning_ignore_start("unused_signal")

##Animation trigger signal, carries an AnimationType enum value to specify which animation to play.
signal trigger_animation_requested(animation_type: int)
signal metronome_do_amount(amount: int)
## level loading signals
signal level_loaded()
signal post_ready()
signal section_data_initialized()
signal players_initialized()

## Emitted when a full application restart is requested.
signal restart_requested()

## confirm popup signals
signal open_prompt(action: Callable)

## Emitted when a soundbank has been selected, carrying its associated themes and emotions.
signal soundbank_selected(themes: Array[String], emotions: Array[String])
## Emitted when note player settings have changed, carrying the new settings for each synth track.
signal note_player_settings_changed(new_settings: NotePlayerSettings, track_index: int)
## Emitted when a soundbank has been fully loaded and applied.
signal soundbank_loaded(bank: SoundBank)

# ── Playback ──
## Emitted when the playback state has changed (playing or stopped).
signal playing_changed(playing: bool)
## Emitted to request a change in the playback state.
signal playing_change_requested(playing: bool)
## Emitted to request toggling between play and pause.
signal play_pause_toggle_requested()

# ── BPM & Swing ──
## Emitted when the BPM value has changed.
signal bpm_changed(new_bpm: float)
## Emitted to request increasing the BPM by the given value.
signal bpm_up_requested(value: int)
## Emitted to request decreasing the BPM by the given value.
signal bpm_down_requested(value: int)
## Emitted to request setting the BPM to an exact value.
signal bpm_set_requested(value: int)
## Emitted to request setting the swing value (0.0 – 1.0).
signal swing_set_requested(value: float)
## Emitted when the swing value has changed.
signal swing_changed(new_swing: float)

# ── Beat Clock ──
## Emitted on every beat tick with the current beat index.
signal beat_triggered(beat: int)
## Emitted on every beat tick before beat_triggered
signal pre_beat_triggered(beat: int)
## Only for audio engines supporting timed events. UI stays on beat_triggered.
signal beat_upcoming(beat: int, seconds_until: float)
signal beat_schedule_cleared()
## Audio was already scheduled across a brief render stall in this section.
## Count the intervening steps without replaying them on the main thread.
signal scheduled_steps_elapsed(count: int)
## Emitted when a song-mode chord is played.
signal chord_played()
## Emitted to request seeking the beat clock to a specific beat.
signal beat_seek_requested(beat: int)
## Advance section state before notifying players of the recovered position.
signal transport_loops_skipped(loops: int)
signal transport_resynchronised(skipped_steps: int, loops: int)
signal recording_interrupted(details: String)
signal recording_cancelled()
signal recording_processing_changed(active: bool)
signal status_message_requested(message: String)
signal performance_mode_requested(mode: int)
signal performance_quality_changed(lightweight: bool)
signal performance_sampling_paused(paused: bool)
signal performance_sample(metric: StringName, value: float)

# ── Beat State ──
## Emitted when a beat sprite is clicked, identifying the track and beat.
signal beat_sprite_clicked(track: int, beat: int)
## Emitted when a beat's active state has changed on a given track.
signal beat_state_changed(track: int, beat: int, active: bool)
## Emitted to request setting a beat's active state on a given track.
signal beat_set_requested(track: int, beat: int, active: bool)
## Emitted when a beat template has been applied, carrying the active beat states.
signal template_set(actives: Array)
## Emitted to request applying a beat template by its index.
signal template_set_requested(template_index: int)
## Emitted to request applying a beat template by its index.
signal template_set_apply()

## show tip button
signal template_show_requested(active: bool)
## show tip
signal template_show(active: bool, template: Array)

# ── Beat Interaction ──
signal clap_stomp_detected(interaction_type: int)
signal clap_on_beat_detected()
signal stomp_on_beat_detected()

# ── Sections ──
## Emitted to request adding a new section with the given emoji label.
signal add_section_requested(tex: Texture2D)
## Emitted to request switching to a section by its index.
signal section_switch_requested(section_index: int)
## Emitted on loop
signal section_next_requested()
## Emitted on loop
signal section_loop(section_index: int, loop_cursor: int)
## Emitted to request copying the current section data.
signal section_copy_requested()
## Emitted to request pasting previously copied section data.
signal section_paste_requested()
## Emitted to request removing a section by its index.
signal section_remove_requested(section_index: int)
## Emitted when a section switch has completed, carrying the new section data.
signal section_switched(section_data: SectionData)
## Emitted when a new section has been added at the given index with an emoji label.
signal section_added(new_section_index: int, tex: Texture2D)
## Emitted when a section has been removed at the given index.
signal section_removed(section_index: int)
## Emitted when the current section has been cleared of all beats.
signal section_cleared()
## Emitted to request clearing all beats in the current section.
signal section_clear_requested()

## Emitted when loop count is assigned a new value
signal on_set_loop_count(section_index: int, loop_count: int)
## Emitted when loop count change is requested through the UI
signal set_loop_count_requested(section_index: int, loop_count: int)


# ── Audio Playback ──
## Emitted to request playing audio for the given track.
signal play_track_requested(track: int)
## Emitted to request playing a one-shot sound effect.
signal play_sfx_requested(stream: AudioStream)
## Emitted to request stopping all audio players immediately.
signal all_players_stop_requested()

# ── Mixing ──
## Emitted when a track has been selected for mixing, carrying its index.
signal track_selected(new_track_index: int)
## Emitted when the mixing weights have changed (master volume and per-layer weights).
signal mixing_weights_changed(track_index: int, weights: Vector3)
## Emitted to request setting the volume for a specific track with master volume and layer weights.
signal set_track_volume_requested(track_index: int, master_volume: float)

# ── Chaos Pad ──
## Emitted while the chaos pad knob is being dragged, carrying the knob position.
signal chaos_pad_dragging(knob_position: Vector2)


# ── Particles ──
## Emitted to request spawning particles at a given position with a given color.
signal particles_requested(position: Vector2, color: Color)
## Emitted to request spawning particles on the progress bar.
signal progress_bar_particles_requested()
## Emitted to request spawning particles for an achievement celebration.
signal achievement_particles_requested()

# ── UI ──
## Emitted to request toggling the settings menu open or closed.
signal toggle_settings_menu_requested()

# ── Buttons ──
## Emitted when the recording sample button is toggled on or off.
signal record_button_toggled(toggled: bool)
## Emitted when the song select button is toggled on or off.
signal song_select_button_toggled(toggled: bool)

# ── Recording ──
## Emitted to request stopping audio recording.
signal stop_recording_requested(recording_data: RecordingData)
## Emitted when audio recording has started.
signal recording_started(recording_data: RecordingData)
## Emitted when audio recording has stopped, carrying the recorded audio stream.
signal recording_stopped(recording_data: RecordingData)
## Emitted to request setting a recorded audio stream on a specific track.
signal set_recorded_stream_requested(recording_data: RecordingData)
## Emitted when voice processing is complete and a sequence is ready for playback.
signal sequence_ready(sequence: Sequence, track_data: TrackData)

# ── Set Audio Streams ──
## Emitted to request setting an audio stream on a specific track and audio layer.
signal set_stream_requested(track: int, audio_layer: int, audio: AudioStream)
## Emitted to request muting or unmuting all audio tracks.
signal mute_all_requested(mute: bool)

signal set_master_volume_db(value: float)

# ── Saving / Exporting ──
## Emitted to request starting audio recording.
signal export_recording_requested(recording_data: ExportRecordingData)

signal export_progress_update(progress: float)
signal export_failed(message: String)

## Emitted when saving has completed successfully, carrying the output file path.
signal saving_completed(path: String)
## Emitted to request saving the current song to a location chosen by the player.
signal save_song_requested()
## Emitted to request loading a song file chosen by the player.
signal load_song_requested()
## Emitted when saving or loading a song file failed, with a player-facing (Dutch) message.
signal song_file_failed(message: String)
## Emitted after a song has been fully loaded into SongState.
## Handlers should rebuild any runtime objects (section buttons, waveform visualizers)
## before the section_switch_requested signal fires the full UI cascade.
signal song_loaded()

## Emitted to request exporting the project. [code]mode_export_song[/code]: false for beat, true for song.
signal export_requested(mail: bool, mode_export_song: bool)
## Emitted to request opening the export dialog. [code]mode_export_song[/code]: false for beat, true for song.
signal open_export_dialog_requested(mode_export_song: bool)
## Emitted when the export button is pressed. [code]mode_export_song[/code]: false for beat, true for song.
signal export_button_pressed(mode_export_song: bool)

signal on_song_mode_changed()

# ── Achievements ──
## Emitted when an achievement has been completed, carrying its ID.
signal achievement_done(achievement_id: int)
## Emitted when all achievements have been unlocked.
signal all_achievements_unlocked()
## Emitted to request skipping the tutorial.
signal skip_tutorial_requested()
## Emitted when the tutorial has been completed.
signal on_tutorial_done()
## Emitted when energy points have changed, carrying the new total.
signal energy_points_changed(points: int)
## Emitted when an action is attempted that requires more energy than the player currently has.
signal not_enough_energy()
## Emitted to request a change in energy points by the given delta (positive = gain, negative = cost).
signal energy_change_requested(delta: float)
## Emitted to request showing the achievements panel. If instruction_text is "", panel is closed.
signal set_klappy_speech_bubble(instruction: String, title: String, show_continue: bool)

# ── TTS ──
## Emitted when a text-to-speech utterance has finished, carrying its utterance ID.
signal utterance_ended(utterance_id: int)

signal utterance_started(utterance_id: int)

## Emitted when a text-to-speech utterance was interrupted before finishing.
signal utterance_canceled(utterance_id: int)

signal utterance_content_changed(text: String)

## Emitted by Tutorial when it starts speaking a tutorial step, carrying the utterance ID.
## Allows TutorialConditions to track only tutorial-owned TTS events.
signal tutorial_utterance_started(utterance_id: int)

# ── Countdown ──
## Emitted to request showing the countdown overlay.
signal countdown_show_requested()
## Emitted to request closing the countdown overlay.
signal countdown_close_requested()
## Emitted each time the displayed countdown integer decrements (e.g. 4→3→2→1).
signal countdown_tick(seconds_remaining: int)

# ── Keyboard ──
## Emitted to request toggling fullscreen mode.
signal fullscreen_toggle_requested()

# ── Recording UI ──
## Emitted to request disabling or enabling UI buttons during recording workflows.
signal buttons_disabled_requested(disabled: bool)

# -- Visibility --
## Emitted to request setting the visibility of a UI element by UIVisibilityListener.UIElement enum.
## See UIVisibilityListener.UIElement for all available targets.
signal ui_visibility_requested(element: int, visible: bool)
## Emitted to request setting the visibility of a specific track's sprites.
signal track_sprites_visibility_requested(track: int, visible: bool)
## Emitted to request setting the visibility of a specific track's select button.
signal track_select_button_visibility_requested(track: int, visible: bool)
## Emitted to request setting the visibility of a specific synth track's progress bar.
signal synth_progress_bar_visible_requested(bar: int, visible: bool)

## Emitted when the continue button is pressed in the tutorial.
signal continue_button_pressed()
## Emitted to request showing a tutorial instruction text, carrying the instruction string.
signal tutorial_instruction_text_requested(instruction_text: String)
## Emitted to request setting the text of the AmountLeft tutorial counter label.
signal amount_left_text_requested(text: String)

# ── Tutorial Chaos Pad ──
## Emitted to request snapping the chaos pad knob to the given world position.
signal chaos_pad_knob_position_set_requested(position: Vector2)
## Emitted to request stopping the chaos pad activation button's animation player.
signal chaos_pad_button_animation_stop_requested()
## Emitted to request stopping the record button's animation player.
signal record_button_animation_stop_requested()
