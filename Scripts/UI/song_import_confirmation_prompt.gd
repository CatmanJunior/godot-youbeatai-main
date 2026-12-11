extends Panel

@export var confirmation_button_agree: Button
@export var confirmation_button_cancel: Button

@onready var title_label: Label = $Title

var _request_id: String = ""


func _ready() -> void:
	confirmation_button_agree.pressed.connect(_on_agree_pressed)
	confirmation_button_cancel.pressed.connect(_on_cancel_pressed)
	EventBus.confirmation_requested.connect(_on_confirmation_requested)
	visible = false


func _on_confirmation_requested(request_id: String, prompt: String) -> void:
	_request_id = request_id
	title_label.text = prompt
	position = Vector2(-224.0, -112.0)
	visible = true


func _on_agree_pressed() -> void:
	_resolve(true)


func _on_cancel_pressed() -> void:
	_resolve(false)


func _resolve(confirmed: bool) -> void:
	if _request_id.is_empty():
		return
	var resolved_request_id: String = _request_id
	_request_id = ""
	visible = false
	EventBus.confirmation_resolved.emit(resolved_request_id, confirmed)