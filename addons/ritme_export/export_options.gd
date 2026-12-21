@tool
extends EditorExportPlugin

const Flags = preload("res://Scripts/Global/feature_flags.gd")
const MODEL_PATHS: Array[String] = [
	"Resources/Klappy/Textures/*", "Resources/Klappy/Materials/*",
	"Resources/Klappy/Animations/*", "Resources/Klappy/Robot_*.fbx",
	"Resources/Klappy/Klappy.tscn", "Scenes/Klappy_components/robot_3d.tscn",
	"Scenes/Klappy_components/KlappyModel.tscn",
]

func _get_name() -> String:
	return "RitmeRobot"

func _get_export_options(_platform: EditorExportPlatform) -> Array[Dictionary]:
	var options: Array[Dictionary] = []
	for key: String in Flags.OPTIONS:
		options.append({
			"option": {"name": key, "type": TYPE_BOOL},
			"default_value": Flags.OPTIONS[key].begins_with("no_"),
		})
	return options

func _get_export_features(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
	var tags := PackedStringArray()
	for key: String in Flags.OPTIONS:
		if bool(get_option(key)) != Flags.OPTIONS[key].begins_with("no_"):
			tags.append(Flags.OPTIONS[key])
	return tags

var _skip_model: bool = false

func _export_begin(features: PackedStringArray, _debug: bool, _path: String, _flags: int) -> void:
	_skip_model = bool(get_option(Flags.SPRITE_ONLY)) or features.has("sprite_only")

func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	if not _skip_model:
		return
	for pattern: String in MODEL_PATHS:
		if path.match("res://" + pattern):
			skip()
			return
