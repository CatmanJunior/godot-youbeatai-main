extends Node
class_name AudioPlayerManager

var track_players: Array[TrackPlayerBase] = []
var song_track_player: SongTrackPlayer
var sfx_player: AudioStreamPlayer

# Audio files
@export var main_audio_files: Array[AudioStream] = []
@export var alt_audio_files: Array[AudioStream] = []

@export var metronome_sfx: AudioStream
@export var metronome_alt_sfx: AudioStream
@export var achievement_sfx: AudioStream

@export var note_player_settings: Array[NotePlayerSettings] = []
@export var chord_player_settings: ChordPlayerSettings
@export var track_pan_settings: TrackPanSettings

func _ready():
	# Connect to EventBus instead of direct manager references
	EventBus.play_sfx_requested.connect(play_sfx)
	EventBus.set_master_volume_db.connect(set_volume_db)
	EventBus.section_data_initialized.connect(sections_loaded)

func sections_loaded():
	# initialize audio players after the scene is ready to ensure everything is set up
	_init_audio_players() 
	_init_sfx_player()

	EventBus.players_initialized.emit.call_deferred()

func _init_sfx_player():
	sfx_player = AudioStreamPlayer.new()
	sfx_player.name = "SFXPlayer"
	add_child(sfx_player)

func _init_audio_players():
	# Create sample track players
	for i in range(SectionData.SAMPLE_TRACKS_PER_SECTION):
		var player = SampleTrackPlayer.new()
		var pan: float = 0.0
		if track_pan_settings:
			pan = track_pan_settings.get_sample_track_pan(i)
		player.setup(i, BusNames.SUBMASTER_BUS, null, pan)
		player.set_streams(main_audio_files[i], alt_audio_files[i]) # set initial streams from exported arrays
		track_players.append(player)
		add_child(player)

	# Create synth track players
	for i in range(SectionData.SYNTH_TRACKS_PER_SECTION):
		var player : SynthTrackPlayer = SynthTrackPlayer.new()
		var pan: float = 0.0
		if track_pan_settings:
			pan = track_pan_settings.get_synth_track_pan(i)
		player.setup(track_players.size(), BusNames.SUBMASTER_BUS, note_player_settings[i], pan) # pass settings for note player
		track_players.append(player)
		add_child(player)

	# Create the song track player
	song_track_player = SongTrackPlayer.new()
	var song_pan: float = 0.0
	if track_pan_settings:
		song_pan = track_pan_settings.song_track_pan
	song_track_player.setup(SongTrackData.SONG_TRACK_INDEX, BusNames.SUBMASTER_BUS, chord_player_settings, song_pan)
	add_child(song_track_player)

func set_volume_db(volume: float):
	AudioServer.set_bus_volume_db(0, volume) # master bus is 0

func play_sfx(stream: AudioStream):
	"""Play a sound effect"""
	if stream:
		sfx_player.stream = stream
		sfx_player.play()
