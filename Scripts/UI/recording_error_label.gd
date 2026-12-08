extends Label

const DISPLAY_SECONDS: float = 15.0

var _remaining: float = 0.0

func _ready() -> void:
	EventBus.recording_interrupted.connect(_on_recording_interrupted)
	visible = false

func _process(delta: float) -> void:
	if not FeatureFlags.recording_error_messages_enabled:
		visible = false
		return
	if not visible:
		return
	_remaining -= delta
	if _remaining <= 0.0:
		visible = false

func _on_recording_interrupted(details: String) -> void:
	if not FeatureFlags.recording_error_messages_enabled:
		visible = false
		return
	text = details
	_remaining = DISPLAY_SECONDS
	visible = true
