class_name TrackPanSettings
extends Resource

@export_group("Sample Track Pan")
@export var sample_track_pans: Array[float] = [-0.375, -0.125, 0.125, 0.375]

@export_group("Synth Track Pan")
@export var synth_track_pans: Array[float] = [-0.5, 0.5]

@export_group("Song Track Pan")
@export var song_track_pan: float = 0.0

func get_sample_track_pan(track_index: int) -> float:
	if track_index >= 0 and track_index < sample_track_pans.size():
		return clampf(sample_track_pans[track_index], -1.0, 1.0)
	return 0.0

func get_synth_track_pan(synth_index: int) -> float:
	if synth_index >= 0 and synth_index < synth_track_pans.size():
		return clampf(synth_track_pans[synth_index], -1.0, 1.0)
	return 0.0
