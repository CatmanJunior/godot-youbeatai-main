extends Node
class_name SongSaveLoadManager
## Saves locally on desktop and transfers .rrsong files in Web builds.

const SONG_DATA_VALIDATOR = preload("res://Scripts/Helpers/song_data_validator.gd")
const SAVE_PATH: String = "user://songs/last_save.tres"
const WEB_RESOURCE_PATH: String = "user://songs/web_song.res"
const WEB_IMPORT_PATH: String = "user://songs/imported_song.res"
const WEB_FILE_MAGIC: String = "RITME_ROBOT_SONG\n"
const WEB_FILE_EXTENSION: String = ".rrsong"
const WEB_FILE_MIME: String = "application/octet-stream"
const MAX_WEB_FILE_SIZE_BYTES: int = 64 * 1024 * 1024
const IMPORT_CONFIRMATION_ID: String = "song_import"

var _pending_import: SongData = null
var _web_file_input: JavaScriptObject = null
var _web_file_reader: JavaScriptObject = null
var _web_file_selected_callback: JavaScriptObject = null
var _web_file_loaded_callback: JavaScriptObject = null
var _web_file_error_callback: JavaScriptObject = null


func _ready() -> void:
	EventBus.save_song_requested.connect(_on_save_song_requested)
	EventBus.load_song_requested.connect(_on_load_song_requested)
	EventBus.confirmation_resolved.connect(_on_confirmation_resolved)


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo():
		return
	if event is InputEventKey:
		match event.keycode:
			KEY_S:
				_save_song()
			KEY_L:
				_load_song()


func _on_save_song_requested() -> void:
	_save_song()


func _on_load_song_requested() -> void:
	_load_song()


# ── Private ───────────────────────────────────────────────────────────────────

func _save_song() -> void:
	if not _ensure_save_dir():
		return
	var song: SongData = SongData.from_current()
	var validation_error: String = SONG_DATA_VALIDATOR.get_validation_error(song)
	if not validation_error.is_empty():
		_report_error("Cannot save this song: %s" % validation_error)
		return
	if OS.has_feature("web"):
		_download_song(song)
	else:
		_save_song_to_path(song, SAVE_PATH)


func _load_song() -> void:
	if OS.has_feature("web"):
		_open_web_song_picker()
		return
	var song: SongData = _load_valid_song(SAVE_PATH)
	if song == null:
		_report_error("No valid save file found at %s." % SAVE_PATH)
		return
	song.apply_to_current()
	print("SongSaveLoadManager: song loaded from %s" % SAVE_PATH)


func _save_song_to_path(song: SongData, path: String) -> void:
	var error: Error = song.save_to_file(path)
	if error != OK:
		_report_error("Failed to save song (error %d)." % error)
		return
	print("SongSaveLoadManager: song saved to %s" % path)
	EventBus.saving_completed.emit(path)


func _download_song(song: SongData) -> void:
	var error: Error = song.save_to_file(WEB_RESOURCE_PATH)
	if error != OK:
		_report_error("Failed to prepare song download (error %d)." % error)
		return
	var file := FileAccess.open(WEB_RESOURCE_PATH, FileAccess.READ)
	if file == null:
		_report_error("Failed to read the prepared song download.")
		return
	var resource_buffer: PackedByteArray = file.get_buffer(file.get_length())
	file.close()
	var download_buffer: PackedByteArray = wrap_web_file(resource_buffer)
	var file_name: String = _get_download_file_name()
	JavaScriptBridge.download_buffer(download_buffer, file_name, WEB_FILE_MIME)
	EventBus.saving_completed.emit(file_name)


func _open_web_song_picker() -> void:
	_pending_import = null
	var document: JavaScriptObject = JavaScriptBridge.get_interface("document")
	if document == null:
		_report_error("Browser file selection is unavailable.")
		return
	_web_file_input = document.createElement("input")
	_web_file_input.type = "file"
	_web_file_input.accept = WEB_FILE_EXTENSION
	_web_file_input.multiple = false
	_web_file_selected_callback = JavaScriptBridge.create_callback(_on_web_file_selected)
	_web_file_input.onchange = _web_file_selected_callback
	_web_file_input.click()


func _on_web_file_selected(arguments: Array) -> void:
	if arguments.is_empty():
		_report_error("No song file was selected.")
		_clear_web_file_objects()
		return
	var event: JavaScriptObject = arguments[0] as JavaScriptObject
	var files: JavaScriptObject = event.target.files
	if files == null or int(files.length) != 1:
		_report_error("Select exactly one song file.")
		_clear_web_file_objects()
		return
	var selected_file: JavaScriptObject = files.item(0)
	var file_name: String = str(selected_file.name)
	var file_size: int = int(selected_file.size)
	if not file_name.to_lower().ends_with(WEB_FILE_EXTENSION):
		_report_error("Select a %s file." % WEB_FILE_EXTENSION)
		_clear_web_file_objects()
		return
	if file_size <= 0 or file_size > MAX_WEB_FILE_SIZE_BYTES:
		_report_error("The selected song file is empty or larger than 64 MB.")
		_clear_web_file_objects()
		return
	_web_file_reader = JavaScriptBridge.create_object("FileReader")
	_web_file_loaded_callback = JavaScriptBridge.create_callback(_on_web_file_loaded)
	_web_file_error_callback = JavaScriptBridge.create_callback(_on_web_file_error)
	_web_file_reader.onload = _web_file_loaded_callback
	_web_file_reader.onerror = _web_file_error_callback
	_web_file_reader.readAsArrayBuffer(selected_file)


func _on_web_file_loaded(_arguments: Array) -> void:
	var result: JavaScriptObject = _web_file_reader.result
	if result == null or not JavaScriptBridge.is_js_buffer(result):
		_report_error("The browser could not read the selected song file.")
		_clear_web_file_objects()
		return
	var file_buffer: PackedByteArray = JavaScriptBridge.js_buffer_to_packed_byte_array(result)
	var resource_buffer: PackedByteArray = unwrap_web_file(file_buffer)
	if resource_buffer.is_empty():
		_report_error("The selected file is not a valid Ritme Robot song.")
		_clear_web_file_objects()
		return
	if not _write_import_buffer(resource_buffer):
		_clear_web_file_objects()
		return
	_pending_import = _load_valid_song(WEB_IMPORT_PATH)
	_clear_web_file_objects()
	if _pending_import == null:
		_report_error("The selected song file is invalid or unsupported.")
		return
	EventBus.confirmation_requested.emit(
		IMPORT_CONFIRMATION_ID,
		"Wil je je huidige liedje vervangen?"
	)


func _on_web_file_error(_arguments: Array) -> void:
	_report_error("The browser failed to read the selected song file.")
	_clear_web_file_objects()


func wrap_web_file(resource_buffer: PackedByteArray) -> PackedByteArray:
	var file_buffer: PackedByteArray = WEB_FILE_MAGIC.to_utf8_buffer()
	file_buffer.append_array(resource_buffer)
	return file_buffer


func unwrap_web_file(file_buffer: PackedByteArray) -> PackedByteArray:
	var magic: PackedByteArray = WEB_FILE_MAGIC.to_utf8_buffer()
	if file_buffer.size() <= magic.size():
		return PackedByteArray()
	if file_buffer.slice(0, magic.size()) != magic:
		return PackedByteArray()
	return file_buffer.slice(magic.size())


func _write_import_buffer(buffer: PackedByteArray) -> bool:
	if not _ensure_save_dir():
		return false
	var file := FileAccess.open(WEB_IMPORT_PATH, FileAccess.WRITE)
	if file == null:
		_report_error("Failed to store the uploaded song temporarily.")
		return false
	file.store_buffer(buffer)
	file.close()
	return true


func _load_valid_song(path: String) -> SongData:
	var song: SongData = SongData.load_from_file(path)
	if song == null:
		return null
	var validation_error: String = SONG_DATA_VALIDATOR.get_validation_error(song)
	if not validation_error.is_empty():
		push_error("SongSaveLoadManager: invalid song resource: %s" % validation_error)
		return null
	return song


func _on_confirmation_resolved(request_id: String, confirmed: bool) -> void:
	if request_id != IMPORT_CONFIRMATION_ID:
		return
	var song: SongData = _pending_import
	_pending_import = null
	if confirmed and song != null:
		song.apply_to_current()


func _clear_web_file_objects() -> void:
	_web_file_input = null
	_web_file_reader = null
	_web_file_selected_callback = null
	_web_file_loaded_callback = null
	_web_file_error_callback = null


func _get_download_file_name() -> String:
	var timestamp: String = Time.get_datetime_string_from_system().replace(":", "-")
	timestamp = timestamp.replace("T", "_")
	return "ritme-robot_%s%s" % [timestamp, WEB_FILE_EXTENSION]


func _ensure_save_dir() -> bool:
	var dir := DirAccess.open("user://")
	if dir == null:
		_report_error("Cannot open browser storage (error %d)." % DirAccess.get_open_error())
		return false
	if not dir.dir_exists("songs"):
		var error: Error = dir.make_dir("songs")
		if error != OK:
			_report_error("Cannot create song storage (error %d)." % error)
			return false
	return true


func _report_error(message: String) -> void:
	push_error("SongSaveLoadManager: %s" % message)
	EventBus.song_io_failed.emit(message)
