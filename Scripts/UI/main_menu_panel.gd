extends Panel

@export var pro_button: Button
@export var credits_button: Button
@export var back_button: Button
@export var tutorial_button: Button
@export var credits_panel: Panel

@export var fullscreen_button: Button
@export var mute_toggle: CheckButton
@export var load_project_button: Button

const PAN_ID := 100
const RESET_ID := 101
const WET_NOTES_ID := 102
const ALT_MIX_ID := 103
const TRANSPOSE_ID := 104
const VOICE_PITCH_ID := 105

var _debug_menu: MenuButton

func _ready():
	if FeatureFlags.synth_debug_menu_enabled:
		_debug_menu = _add_synth_debug_menu()
	load_project_button.pressed.connect(EventBus.load_song_requested.emit)
	tutorial_button.pressed.connect(_on_tutorial_button_pressed)
	pro_button.pressed.connect(_on_pro_button_pressed)
	credits_button.pressed.connect(_on_credits_button_pressed)
	back_button.pressed.connect(_on_back_button_pressed)
	mute_toggle.toggled.connect(func(value: bool): GameState.mute_speech = value)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
	fullscreen_button.pressed.connect(func():
		if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
	)

func _unhandled_key_input(event: InputEvent) -> void:
	if not _debug_menu or not credits_panel.is_visible_in_tree():
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_D:
		_debug_menu.visible = not _debug_menu.visible
		get_viewport().set_input_as_handled()

func _add_synth_debug_menu() -> MenuButton:
	var menu := MenuButton.new()
	menu.name = "SynthDebugMenu"
	menu.text = "Debug · Synth ▾"
	menu.position = Vector2(1074, 16)
	menu.hide()
	menu.custom_minimum_size = Vector2(190, 44)
	menu.flat = false
	menu.add_theme_font_size_override("font_size", 18)
	credits_panel.add_child(menu)

	var popup := menu.get_popup()
	popup.hide_on_checkable_item_selection = false
	popup.add_theme_font_size_override("font_size", 18)
	popup.add_theme_constant_override("v_separation", 12)
	popup.add_check_item("Alt met synthnoten", WET_NOTES_ID)
	popup.add_check_item("Alt als effectregelaar", ALT_MIX_ID)
	popup.add_check_item("Noten transponeren", TRANSPOSE_ID)
	popup.add_check_item("Pitch shift op stem", VOICE_PITCH_ID)
	popup.add_separator()
	for key in EffectProfile.EffectType:
		popup.add_check_item(String(key).capitalize(), EffectProfile.EffectType[key])
	popup.add_check_item("Stereo panning", PAN_ID)
	popup.add_separator()
	popup.add_item("Exportinstellingen herstellen", RESET_ID)
	popup.id_pressed.connect(_on_synth_option.bind(popup))
	_sync_synth_checks(popup)
	return menu

func _on_synth_option(id: int, popup: PopupMenu) -> void:
	match id:
		RESET_ID:
			FeatureFlags.reset_synth_effects()
		ALT_MIX_ID:
			FeatureFlags.synth_alt_mix_enabled = not FeatureFlags.synth_alt_mix_enabled
		VOICE_PITCH_ID:
			FeatureFlags.synth_voice_pitch_enabled = not FeatureFlags.synth_voice_pitch_enabled
		TRANSPOSE_ID:
			FeatureFlags.synth_transpose_enabled = not FeatureFlags.synth_transpose_enabled
		WET_NOTES_ID:
			FeatureFlags.synth_wet_notes_enabled = not FeatureFlags.synth_wet_notes_enabled
		PAN_ID:
			FeatureFlags.synth_panning_enabled = not FeatureFlags.synth_panning_enabled
		_:
			FeatureFlags.synth_effects[id] = not FeatureFlags.synth_effects[id]
	_sync_synth_checks(popup)

func _sync_synth_checks(popup: PopupMenu) -> void:
	popup.set_item_checked(popup.get_item_index(WET_NOTES_ID), FeatureFlags.synth_wet_notes_enabled)
	popup.set_item_checked(popup.get_item_index(ALT_MIX_ID), FeatureFlags.synth_alt_mix_enabled)
	popup.set_item_checked(popup.get_item_index(TRANSPOSE_ID), FeatureFlags.synth_transpose_enabled)
	popup.set_item_checked(popup.get_item_index(VOICE_PITCH_ID), FeatureFlags.synth_voice_pitch_enabled)
	for id in FeatureFlags.synth_effects:
		popup.set_item_checked(popup.get_item_index(id), FeatureFlags.synth_effects[id])
	popup.set_item_checked(popup.get_item_index(PAN_ID), FeatureFlags.synth_panning_enabled)

func _on_tutorial_button_pressed():
	GameState.use_tutorial = true
	_switch_to_scene()

func _on_pro_button_pressed():
	GameState.use_tutorial = false
	_switch_to_scene()

func _switch_to_scene():
	TTSHelper.init()
	await get_tree().create_timer(0.1).timeout
	SceneChanger.go_to_soundbank()

func _on_credits_button_pressed():
	credits_panel.visible = true

func _on_back_button_pressed():
	if _debug_menu:
		_debug_menu.get_popup().hide()
		_debug_menu.hide()
	credits_panel.visible = false
