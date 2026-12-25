extends Node

# Editor play only. Set both to false for 3D Klappy.
const EDITOR_SPRITE_ONLY: bool = false
const EDITOR_AUTO_QUALITY: bool = false

const SPRITE_ONLY: String = "ritme_robot/alleen_2d_klappy"
const OPTIONS: Dictionary[String, String] = {
	"ritme_robot/lichtgloed_met_sprites": "no_sprite_glow",
	"ritme_robot/stemanalyse_tijdens_opname": "no_live_analysis",
	"ritme_robot/directe_bestandsoverdracht_web": "no_direct_web_files",
	"ritme_robot/audio_in_een_keer_bijknippen": "no_single_trim",
	SPRITE_ONLY: "sprite_only",
	"ritme_robot/automatische_beeldkwaliteit": "no_auto_quality",
	"ritme_robot/foutmeldingen_bij_opname": "no_recording_errors",
	"ritme_robot/native_drums": "no_native_drums",
	"ritme_robot/noten_vooruit_plannen_met_native_drums": "no_note_lookahead",
	"ritme_robot/native_stemanalyse": "no_native_voice",
	"ritme_robot/native_audiobewerking": "no_native_audio",
	"ritme_robot/golfvormen_bewaren": "no_waveform_cache",
	"ritme_robot/prestaties_loggen": "performance_diagnostics",
	"synth_effecten/alt_met_synthnoten": "synth_wet_notes",
	"synth_effecten/alt_als_effectregelaar": "synth_alt_mix",
	"synth_effecten/noten_transponeren": "synth_transpose",
	"synth_effecten/pitch_shift_op_stem": "no_synth_voice_pitch",
	"synth_effecten/debugmenu": "synth_debug_menu",
	"synth_effecten/pitch_shift": "no_synth_pitch_shift",
	"synth_effecten/distortion": "no_synth_distortion",
	"synth_effecten/phaser": "no_synth_phaser",
	"synth_effecten/chorus": "no_synth_chorus",
	"synth_effecten/delay": "no_synth_delay",
	"synth_effecten/reverb": "no_synth_reverb",
	"synth_effecten/stereo_panning": "no_synth_stereo_panning",
}

var sprite_glow_enabled: bool = not OS.has_feature("no_sprite_glow")
var live_analysis_enabled: bool = not OS.has_feature("no_live_analysis")
var direct_web_files_enabled: bool = not OS.has_feature("no_direct_web_files")
var single_trim_enabled: bool = not OS.has_feature("no_single_trim")
var sprite_only_enabled: bool = EDITOR_SPRITE_ONLY if OS.has_feature("editor") else OS.has_feature("sprite_only")
var performance_adjuster_enabled: bool = EDITOR_AUTO_QUALITY if OS.has_feature("editor") else not OS.has_feature("no_auto_quality")
var recording_error_messages_enabled: bool = not OS.has_feature("no_recording_errors")
var synth_wet_notes_enabled: bool = OS.has_feature("synth_wet_notes")
var synth_alt_mix_enabled: bool = OS.has_feature("synth_alt_mix")
var synth_transpose_enabled: bool = OS.has_feature("synth_transpose")
var synth_voice_pitch_enabled: bool = not OS.has_feature("no_synth_voice_pitch")
var synth_debug_menu_enabled: bool = OS.has_feature("editor") or OS.has_feature("synth_debug_menu")
var synth_panning_enabled: bool = _synth_effect_enabled("stereo_panning")
var synth_effects: Dictionary = {
	EffectProfile.EffectType.PITCH_SHIFT: _synth_effect_enabled("pitch_shift"),
	EffectProfile.EffectType.DISTORTION: _synth_effect_enabled("distortion"),
	EffectProfile.EffectType.PHASER: _synth_effect_enabled("phaser"),
	EffectProfile.EffectType.CHORUS: _synth_effect_enabled("chorus"),
	EffectProfile.EffectType.DELAY: _synth_effect_enabled("delay"),
	EffectProfile.EffectType.REVERB: _synth_effect_enabled("reverb"),
}
var _export_synth_effects: Dictionary = synth_effects.duplicate()
var native_drums_enabled: bool = not OS.has_feature("no_native_drums")
var note_lookahead_enabled: bool = not OS.has_feature("no_note_lookahead")
var native_voice_enabled: bool = not OS.has_feature("no_native_voice")
var native_audio_enabled: bool = not OS.has_feature("no_native_audio")
var waveform_cache_enabled: bool = not OS.has_feature("no_waveform_cache")

# Opt-in Web freeze diagnostics. Keep the export preset as the control.
var freeze_probe: String = ""

func _init() -> void:
	if not OS.has_feature("web"):
		return
	var mode: Variant = JavaScriptBridge.eval("new URLSearchParams(location.search).get('rr_probe')")
	if mode == "preset" or mode == "script":
		freeze_probe = mode
		if mode == "script":
			native_drums_enabled = false
			native_voice_enabled = false
			native_audio_enabled = false

func reset_synth_effects() -> void:
	synth_voice_pitch_enabled = not OS.has_feature("no_synth_voice_pitch")
	synth_alt_mix_enabled = OS.has_feature("synth_alt_mix")
	synth_transpose_enabled = OS.has_feature("synth_transpose")
	synth_wet_notes_enabled = OS.has_feature("synth_wet_notes")
	synth_effects = _export_synth_effects.duplicate()
	synth_panning_enabled = _synth_effect_enabled("stereo_panning")

func _synth_effect_enabled(effect: String) -> bool:
	# Keep custom feature tags from older exports working.
	if OS.has_feature("no_synth_effects") or (effect != "reverb" and OS.has_feature("no_other_synth_effects")):
		return false
	return not OS.has_feature(OPTIONS["synth_effecten/" + effect])
