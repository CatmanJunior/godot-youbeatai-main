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
	"ritme_robot/debugmenu": "synth_debug_menu",
}

var sprite_glow_enabled: bool = not OS.has_feature("no_sprite_glow")
var live_analysis_enabled: bool = not OS.has_feature("no_live_analysis")
var direct_web_files_enabled: bool = not OS.has_feature("no_direct_web_files")
var single_trim_enabled: bool = not OS.has_feature("no_single_trim")
var sprite_only_enabled: bool = EDITOR_SPRITE_ONLY if OS.has_feature("editor") else OS.has_feature("sprite_only")
var performance_adjuster_enabled: bool = EDITOR_AUTO_QUALITY if OS.has_feature("editor") else not OS.has_feature("no_auto_quality")
var recording_error_messages_enabled: bool = not OS.has_feature("no_recording_errors")
var synth_wet_notes_enabled := false
var synth_alt_mix_enabled := false
var synth_transpose_enabled := true
var synth_debug_menu_enabled: bool = OS.has_feature("editor") or OS.has_feature("synth_debug_menu")
var synth_panning_enabled := true
var synth_effects: Dictionary = {}
var native_drums_enabled: bool = not OS.has_feature("no_native_drums")
var note_lookahead_enabled: bool = not OS.has_feature("no_note_lookahead")
var native_voice_enabled: bool = not OS.has_feature("no_native_voice")
var native_audio_enabled: bool = not OS.has_feature("no_native_audio")
var waveform_cache_enabled: bool = not OS.has_feature("no_waveform_cache")

# Opt-in Web freeze diagnostics. Keep the export preset as the control.
var freeze_probe: String = ""

func _init() -> void:
	reset_synth_effects()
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
	synth_alt_mix_enabled = false
	synth_wet_notes_enabled = false
	synth_transpose_enabled = true
	synth_panning_enabled = true
	for effect in EffectProfile.EffectType.values():
		synth_effects[effect] = true
