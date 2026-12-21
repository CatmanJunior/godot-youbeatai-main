extends PadGlow

func _process(_delta: float) -> void:
	var level: float = BusHelper.get_volume(BusNames.MICROPHONE_BUS) * 8.0
	if not is_equal_approx(energy, level):
		energy = level
	visible = level > 0.001
