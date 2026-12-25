extends TrackPlayerBase
## Shared pad routing for synth notes and song chords.
## Song Mix, Chord and VoiceOver occupy the same slots as Alt, Note and Rec.

enum SynthLayer {
	ALT = 0,
	NOTE = 1,
	REC = 2
}

# Layer roles stay fixed for the lifetime of the track.
var _note_layers: Array[int] = [SynthLayer.NOTE]
var _recording_layers: Array[int] = [SynthLayer.ALT, SynthLayer.REC]
var _single_source := false
var _wet_layer := SynthLayer.ALT
var _wet_amount := 1.0
var _profile: EffectProfile

func setup(index: int, parent_bus: String, settings = null, pan: float = 0.0) -> void:
	_single_source = FeatureFlags.synth_alt_mix_enabled
	if _single_source:
		_wet_layer = SynthLayer.NOTE if FeatureFlags.synth_wet_notes_enabled else SynthLayer.REC
		_recording_layers.erase(SynthLayer.ALT)
	elif FeatureFlags.synth_wet_notes_enabled:
		_note_layers.append(SynthLayer.ALT)
		_recording_layers.erase(SynthLayer.ALT)
	super.setup(index, parent_bus, settings, pan)
	if _single_source:
		_update_mix(_weights)

func get_playback_position() -> float:
	return players[SynthLayer.REC].get_playback_position() if not players.is_empty() else 0.0

func _apply_stereo_pan(pan: float) -> void:
	if FeatureFlags.synth_panning_enabled:
		super._apply_stereo_pan(pan)

func set_weights(weights: Vector3) -> void:
	if not _single_source:
		super.set_weights(weights)
		return
	_weights = weights
	track_data.weights = weights
	_update_mix(weights)

func _update_mix(weights: Vector3) -> void:
	# Keep the pad coordinates for saving. Alt now contributes gain to its source.
	var total := weights.x + weights[_wet_layer]
	_wet_amount = clampf(weights.x / total, 0.0, 1.0) if total > 0.0 else 0.0
	weights[_wet_layer] = total
	weights.x = 0.0
	BusHelper.crossfade3(sub_bus_names, weights)
	if _profile:
		_profile.set_mix(AudioServer.get_bus_index(sub_bus_names[_wet_layer]), _wet_amount)

func _transpose_layer(layer: int) -> bool:
	return FeatureFlags.synth_transpose_enabled and layer in _note_layers and (
		layer == _wet_layer or _wet_layer in _recording_layers
	)

func _note_offset(layer: int) -> int:
	if not _profile or not _transpose_layer(layer) or not FeatureFlags.synth_effects[EffectProfile.EffectType.PITCH_SHIFT]:
		return 0
	var amount := _wet_amount if layer == _wet_layer else 1.0
	return _profile.semitone_offset(amount)

func apply_effect_profile(effect_profile: EffectProfile) -> void:
	_profile = effect_profile
	_set_bus_effect(_wet_layer, effect_profile)
	if _wet_layer in _recording_layers:
		_set_bus_effect(SynthLayer.NOTE, effect_profile)
	if _single_source:
		_update_mix(_weights)

func _set_bus_effect(layer: SynthLayer, effect_profile: EffectProfile) -> void:
	var bus_idx := AudioServer.get_bus_index(sub_bus_names[layer])
	if bus_idx == -1:
		push_error("Bus '%s' not found for applying effect profile." % sub_bus_names[layer])
		return
	var effects := FeatureFlags.synth_effects.duplicate()
	var skip_voice_pitch := layer in _recording_layers and not FeatureFlags.synth_voice_pitch_enabled
	if skip_voice_pitch or _transpose_layer(layer):
		effects[EffectProfile.EffectType.PITCH_SHIFT] = false
	effect_profile.apply_effects(bus_idx, effects)
