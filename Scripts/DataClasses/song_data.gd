class_name SongData
extends Resource

## Top-level resource containing the full song state.
## Because SectionData → TrackData → AudioStreamWAV are all Resources,
## Godot serializes the entire tree — including recorded samples.
##
## At runtime [SongState] holds a live [SongData] instance and delegates all
## persistent song properties to it.  Use [method from_current] to create a
## deep-copy snapshot for saving, and [method apply_to_current] to restore a
## loaded snapshot into the live state.
##
## Save:  ResourceSaver.save(song, "user://songs/my_song.tres")
## Load:  var song := SongData.load_from_file("user://songs/my_song.tres")
##        song.apply_to_current()

const DEFAULT_BPM: int = 120
const DEFAULT_BEATS_PER_SECTION: int = 16
const DEFAULT_SWING: float = 0.05
const SAVE_FORMAT_VERSION: String = "2.0"


# ── Playback ─────────────────────────────────────────────────────────────────

@export var bpm: int = DEFAULT_BPM
@export var beats_per_section: int = DEFAULT_BEATS_PER_SECTION
@export var swing: float = DEFAULT_SWING

# ── Sections & song track ─────────────────────────────────────────────────────
@export var song_track: SongTrackData = null

## Full section resources — each contains its tracks, beats, knob positions, and recordings.
@export var sections: Array[SectionData] = []

## Index of the active section when saved.
@export var current_section_index: int = 0

# ── Soundbank ────────────────────────────────────────────────────────────────

@export var soundbank_name: String = ""
@export var soundbank: SoundBank

# ── Metadata ─────────────────────────────────────────────────────────────────

@export var title: String = ""
@export var created_at: String = ""
@export var version: String = SAVE_FORMAT_VERSION


# ══════════════════════════════════════════════════════════════════════════════
# Snapshot: capture live state → SongData
# ══════════════════════════════════════════════════════════════════════════════

## Create a deep-copy snapshot of the current live [SongData] for safe
## serialization.  Sections and song_track are duplicated so that saving
## does not mutate the running state.
static func from_current() -> SongData:
	var song := SongData.new()
	var live := SongState.data

	# Deep-copy mutable resources.
	# Build the sections array into a local variable first, then assign it in
	# one shot.  Appending directly to song.sections one-by-one can leave the
	# first element orphaned in the .tres file due to a Godot ResourceSaver
	# quirk with typed arrays that are mutated after construction.
	if live.song_track:
		song.song_track = live.song_track.duplicate_track() as SongTrackData
	var sections_snapshot: Array[SectionData] = []
	for section: SectionData in live.sections:
		sections_snapshot.append(section.duplicate_section())
	song.sections = sections_snapshot

	# Copy value-type fields from the live data
	song.bpm = live.bpm
	song.beats_per_section = live.beats_per_section
	song.swing = live.swing
	song.current_section_index = SongState.current_section_index

	# State originating outside SongData
	song.soundbank = live.soundbank
	song.soundbank_name = live.soundbank_name
	song.title = live.title
	song.created_at = live.created_at
	if song.created_at.is_empty():
		song.created_at = Time.get_datetime_string_from_system(true)
	song.version = SAVE_FORMAT_VERSION

	return song

# ══════════════════════════════════════════════════════════════════════════════
# Restore: SongData → live state
# ══════════════════════════════════════════════════════════════════════════════

## Push every field of this [SongData] into the live [member SongState.data]
## and emit the necessary signals so that managers and UI update.
func apply_to_current() -> void:
	# Stop playback so the beat clock does not tick during data replacement.
	EventBus.playing_change_requested.emit(false)

	# Null current_section immediately so that track_data returns null (instead of
	# a stale section that may have wrong track types) for the entire rebuild window.
	SongState.current_section = null

	# Playback settings (via signals so BeatManager picks them up)
	EventBus.bpm_set_requested.emit(bpm)
	EventBus.swing_set_requested.emit(swing)

	# BeatManager has its own swing var and does NOT echo back to SongState,
	# so we also write directly to keep data in sync.
	SongState.beats_per_section = beats_per_section
	SongState.swing = swing

	# Restore song track
	if song_track:
		SongState.song_track = song_track
		SongState.song_track.rebuild_runtime()
	else:
		SongState.song_track = SongTrackData.new()

	# Rebuild sections into the live array (preserves existing references)
	SongState.sections.clear()
	for i in range(sections.size()):
		var section: SectionData = sections[i]
		section.index = i
		section.rebuild_runtime()
		SongState.sections.append(section)

	# Sync metadata fields that have no delegated SongState property.
	# Note: `self` is the loaded SongData, NOT `SongState.data` — these
	# copy from the loaded file into the live data instance.
	SongState.data.soundbank = soundbank
	SongState.data.soundbank_name = soundbank_name
	SongState.data.title = title
	SongState.data.created_at = created_at
	SongState.data.version = version

	# Notify listeners (SectionUI, TrackWaveformVisualizer) to rebuild runtime objects
	# before the section_switch_requested signal triggers the full UI cascade below.
	EventBus.song_loaded.emit()

	# Switch to saved section
	if current_section_index >= 0 and current_section_index < SongState.sections.size():
		EventBus.section_switch_requested.emit(current_section_index)

	# Restore soundbank
	if soundbank:
		EventBus.soundbank_loaded.emit(soundbank)


# ══════════════════════════════════════════════════════════════════════════════
# File I/O
# ══════════════════════════════════════════════════════════════════════════════

func save_to_file(path: String) -> Error:
	var err := ResourceSaver.save(self, path)
	if err != OK:
		push_error("SongData: failed to save to %s — error %d" % [path, err])
	return err


static func load_from_file(path: String) -> SongData:
	if not ResourceLoader.exists(path):
		push_error("SongData: file not found: %s" % path)
		return null
	# CACHE_MODE_IGNORE: always deserialize fresh from disk so the loaded objects
	# are never shared with objects already in the live SongState (which would
	# cause type corruption on a second load).
	var res := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if res is SongData:
		return res as SongData
	push_error("SongData: loaded resource is not SongData: %s" % path)
	return null
