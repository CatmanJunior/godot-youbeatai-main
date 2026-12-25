class_name EffectProfile
extends Resource

@export var pitch_shift: float
@export var distortion_db: float
@export var phaser: float
@export var delay: float
@export var reverb: float
@export var chorus: bool


enum EffectType {
	PITCH_SHIFT,
	DISTORTION,
	PHASER,
	CHORUS,
	DELAY,
	REVERB
}



func apply_effects(bus_index: int, enabled_effects: Dictionary = {}) -> void:
	if bus_index < 0 or bus_index >= AudioServer.bus_count:
		push_error("EffectProfile: invalid audio bus index %d." % bus_index)
		return
	# These layer buses are owned by the profile; replace the previous chain.
	for effect_index: int in range(AudioServer.get_bus_effect_count(bus_index) - 1, -1, -1):
		AudioServer.remove_bus_effect(bus_index, effect_index)
	var effect_values: Dictionary = {
		EffectType.PITCH_SHIFT: [AudioEffectPitchShift, _apply_pitch_shift, func(): return pitch_shift],
		EffectType.DISTORTION: [AudioEffectDistortion, _apply_distortion, func(): return distortion_db],
		EffectType.PHASER: [AudioEffectPhaser, _apply_phaser, func(): return phaser],
		EffectType.CHORUS: [AudioEffectChorus, _apply_chorus, func(): return 1 if chorus else 0],
		EffectType.DELAY: [AudioEffectDelay, _apply_delay, func(): return delay],
		EffectType.REVERB: [AudioEffectReverb, _apply_reverb, func(): return reverb]
	}
	var i : int = 0
	for effect_type in EffectType.values():
		if not enabled_effects.get(effect_type, true):
			continue
		var effect_class = effect_values[effect_type][0]
		var callable : Callable = effect_values[effect_type][1]
		var value = effect_values[effect_type][2].call()
		var effect_instance = effect_class.new()
		_add_effect_bus(effect_instance, bus_index, i, value)
		if callable:
			callable.call(effect_instance, value)
		i += 1

func semitone_offset(amount: float) -> int:
	if pitch_shift <= 0.0:
		return 0
	return roundi(12.0 * log(pitch_shift) / log(2.0) * amount)

# Update existing instances without rebuilding the chain or resetting delay tails.
func set_mix(bus: int, amount: float) -> void:
	if bus < 0:
		return
	AudioServer.set_bus_bypass_effects(bus, amount <= 0.0)
	if amount <= 0.0:
		return
	for index in AudioServer.get_bus_effect_count(bus):
		if not AudioServer.is_bus_effect_enabled(bus, index):
			continue
		var effect := AudioServer.get_bus_effect(bus, index)
		if effect is AudioEffectPitchShift:
			effect.pitch_scale = pow(pitch_shift, amount)
		elif effect is AudioEffectDistortion:
			effect.pre_gain = distortion_db * amount
		elif effect is AudioEffectPhaser:
			effect.depth = amount
			effect.feedback = 0.7 * amount
		elif effect is AudioEffectChorus or effect is AudioEffectReverb:
			effect.wet = 0.5 * amount
		elif effect is AudioEffectDelay:
			effect.tap1_level_db = maxf(-60.0, -6.0 + linear_to_db(amount))

func _add_effect_bus(effect: AudioEffect, bus_index: int, effect_index: int, value):
	AudioServer.add_bus_effect(bus_index, effect)
	AudioServer.set_bus_effect_enabled(bus_index, effect_index, value > 0)

func _apply_chorus(_bus_effect: AudioEffectChorus, _enabled: bool) -> void:
	pass

func _apply_pitch_shift(bus_effect: AudioEffectPitchShift, value: float) -> void:
	bus_effect.pitch_scale = value if value > 0 else 1.0

func _apply_distortion(bus_effect: AudioEffectDistortion, value: float) -> void:
	bus_effect.pre_gain = value

func _apply_phaser(bus_effect: AudioEffectPhaser, value: float) -> void:
	bus_effect.rate_hz = value

func _apply_delay(bus_effect: AudioEffectDelay, value: float) -> void:
	bus_effect.tap1_delay_ms = value
	bus_effect.tap2_active = false

func _apply_reverb(bus_effect: AudioEffectReverb, value: float) -> void:
	bus_effect.room_size = value
