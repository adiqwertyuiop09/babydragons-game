extends Node

const MIX_RATE := 22050
const MUSIC_BUS := "Music"
const SFX_BUS := "SFX"
const SFX_POOL_SIZE := 6

const SFX_RECIPES := {
	"jump": [[380.0, 0.11, 0.12, 0, 560.0]],
	"dash": [[260.0, 0.16, 0.13, 2, 78.0]],
	"shoot": [[720.0, 0.10, 0.11, 1, 520.0]],
	"coin": [[880.0, 0.08, 0.12, 0, 880.0], [1320.0, 0.10, 0.10, 0, 1320.0]],
	"stomp": [[180.0, 0.10, 0.20, 1, 90.0]],
	"hurt": [[115.0, 0.24, 0.22, 2, 72.0]],
	"enemy_hit": [[220.0, 0.08, 0.10, 1, 150.0]],
	"enemy_defeat": [[310.0, 0.12, 0.15, 0, 470.0]],
	"boss_hit": [[150.0, 0.13, 0.18, 2, 110.0]],
	"boss_defeat": [[260.0, 0.16, 0.16, 0, 520.0], [520.0, 0.20, 0.13, 0, 780.0]],
	"boss_intro": [[130.0, 0.18, 0.16, 2, 92.0], [196.0, 0.24, 0.12, 0, 260.0]],
	"boss_windup": [[155.0, 0.50, 0.12, 2, 390.0]],
	"boss_swing": [[520.0, 0.20, 0.15, 2, 96.0]],
	"cage_release": [[392.0, 0.14, 0.13, 0, 523.0], [523.0, 0.18, 0.14, 0, 784.0]],
	"checkpoint": [[660.0, 0.10, 0.10, 0, 660.0], [880.0, 0.14, 0.10, 0, 880.0]],
	"shop": [[520.0, 0.10, 0.10, 0, 520.0], [780.0, 0.12, 0.10, 0, 780.0]],
	"level_complete": [[440.0, 0.16, 0.12, 0, 660.0], [660.0, 0.18, 0.12, 0, 880.0]],
}

var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cursor := 0
var _track_player: AudioStreamPlayer
var _sfx_cache: Dictionary = {}
var _fallback_music_cache: Dictionary = {}
var _suspended_by_os := false


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		return
	for index in range(SFX_POOL_SIZE):
		var player := AudioStreamPlayer.new()
		player.name = "SfxPlayer_%d" % index
		player.bus = SFX_BUS
		add_child(player)
		_sfx_players.append(player)
	_track_player = AudioStreamPlayer.new()
	_track_player.name = "MusicPlayer"
	_track_player.bus = MUSIC_BUS
	add_child(_track_player)


func _exit_tree() -> void:
	for player in _sfx_players:
		if is_instance_valid(player):
			player.stop()
			player.stream = null
			player.free()
	_sfx_players.clear()
	if is_instance_valid(_track_player):
		_track_player.stop()
		_track_player.stream = null
		_track_player.free()
	_track_player = null
	_sfx_cache.clear()
	_fallback_music_cache.clear()


func _notification(what: int) -> void:
	if not OS.has_feature("android"):
		return
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT:
			if not _suspended_by_os:
				_suspended_by_os = true
				var master_bus := AudioServer.get_bus_index("Master")
				if master_bus >= 0:
					AudioServer.set_bus_mute(master_bus, true)
				if is_instance_valid(_track_player):
					_track_player.stream_paused = true
		NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN:
			if _suspended_by_os:
				_suspended_by_os = false
				var master_bus := AudioServer.get_bus_index("Master")
				if master_bus >= 0:
					AudioServer.set_bus_mute(master_bus, false)
				if is_instance_valid(_track_player):
					_track_player.stream_paused = false


func _acquire_sfx_player() -> AudioStreamPlayer:
	if _sfx_players.is_empty():
		return null
	for index in range(_sfx_players.size()):
		var candidate := _sfx_players[(_sfx_cursor + index) % _sfx_players.size()]
		if is_instance_valid(candidate) and not candidate.playing:
			_sfx_cursor = (_sfx_cursor + index + 1) % _sfx_players.size()
			return candidate
	var fallback := _sfx_players[_sfx_cursor % _sfx_players.size()]
	_sfx_cursor = (_sfx_cursor + 1) % _sfx_players.size()
	return fallback


func _bake_tones_wav(tones: Array) -> AudioStreamWAV:
	var max_duration := 0.0
	for tone in tones:
		max_duration = maxf(max_duration, float(tone[1]))
	var frame_count := maxi(1, int(ceil(max_duration * float(MIX_RATE))))
	var mix_buffer := PackedFloat32Array()
	mix_buffer.resize(frame_count)
	mix_buffer.fill(0.0)
	var inv_rate := 1.0 / float(MIX_RATE)
	for tone in tones:
		var start_freq := float(tone[0])
		var duration := float(tone[1])
		var volume := float(tone[2])
		var wave := int(tone[3])
		var end_freq := float(tone[4]) if tone.size() > 4 and float(tone[4]) >= 0.0 else start_freq
		var tone_frames := mini(frame_count, maxi(1, int(ceil(duration * float(MIX_RATE)))))
		var phase := 0.0
		for frame in range(tone_frames):
			var elapsed := float(frame) * inv_rate
			var freq := lerpf(start_freq, end_freq, clampf(elapsed / maxf(duration, 0.001), 0.0, 1.0))
			phase += TAU * freq * inv_rate
			var wave_sample := sin(phase)
			match wave:
				1:
					wave_sample = 1.0 if wave_sample >= 0.0 else -1.0
				2:
					wave_sample = fmod(phase / TAU, 1.0) * 2.0 - 1.0
			var attack := minf(1.0, elapsed / 0.012)
			var release := minf(1.0, (duration - elapsed) / 0.045)
			var envelope := maxf(0.0, attack * release)
			mix_buffer[frame] += wave_sample * volume * envelope
	var pcm := PackedByteArray()
	pcm.resize(frame_count * 2)
	for frame in range(frame_count):
		var sample_i16 := clampi(int(round(clampf(mix_buffer[frame], -1.0, 1.0) * 32767.0)), -32768, 32767)
		pcm.encode_s16(frame * 2, sample_i16)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = pcm
	return wav


func _bake_pattern_wav(notes: Array) -> AudioStreamWAV:
	var step_duration := 0.34
	var note_duration := 0.30
	var step_frames := int(round(step_duration * float(MIX_RATE)))
	var total_frames := maxi(1, step_frames * notes.size())
	var pcm := PackedByteArray()
	pcm.resize(total_frames * 2)
	var inv_rate := 1.0 / float(MIX_RATE)
	var note_frames := mini(step_frames, int(round(note_duration * float(MIX_RATE))))
	for note_idx in range(notes.size()):
		var freq := float(notes[note_idx])
		var phase := 0.0
		var base_frame := note_idx * step_frames
		for frame in range(step_frames):
			var sample := 0.0
			if frame < note_frames:
				var elapsed := float(frame) * inv_rate
				phase += TAU * freq * inv_rate
				var attack := minf(1.0, elapsed / 0.012)
				var release := minf(1.0, (note_duration - elapsed) / 0.045)
				sample = sin(phase) * 0.025 * maxf(0.0, attack * release)
			var sample_i16 := clampi(int(round(clampf(sample, -1.0, 1.0) * 32767.0)), -32768, 32767)
			pcm.encode_s16((base_frame + frame) * 2, sample_i16)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = total_frames
	wav.data = pcm
	return wav


func play_tone(
	frequency: float,
	duration: float,
	volume: float,
	wave: int,
	end_frequency: float = -1.0,
	channel: StringName = &"sfx"
) -> void:
	if _sfx_players.is_empty():
		return
	var target_end := frequency if end_frequency < 0.0 else end_frequency
	var stream := _bake_tones_wav([[frequency, duration, volume, wave, target_end]])
	if channel == &"music":
		if is_instance_valid(_track_player):
			_track_player.stream = stream
			_track_player.play()
		return
	var player := _acquire_sfx_player()
	if is_instance_valid(player):
		player.stream = stream
		player.play()


func play_sfx(sound_name: String) -> void:
	if _sfx_players.is_empty() or not SFX_RECIPES.has(sound_name):
		return
	var stream := _sfx_cache.get(sound_name) as AudioStreamWAV
	if stream == null:
		stream = _bake_tones_wav(SFX_RECIPES[sound_name])
		_sfx_cache[sound_name] = stream
	var player := _acquire_sfx_player()
	if is_instance_valid(player):
		player.stream = stream
		player.play()


func play_music(level: int) -> void:
	if not is_instance_valid(_track_player):
		return
	var music_paths := {
		1: "res://assets/audio/music/menu_theme.ogg",
		2: "res://assets/audio/music/village_theme.ogg",
		3: "res://assets/audio/music/castle_theme.ogg",
		4: "res://assets/audio/music/boss_theme.ogg",
		5: "res://assets/audio/music/boss_theme.ogg",
		6: "res://assets/audio/music/cavern_theme.wav",
		7: "res://assets/audio/music/boss_theme.ogg"
	}
	var music_path: String = music_paths.get(level, "")
	if not music_path.is_empty() and ResourceLoader.exists(music_path):
		var music_stream := load(music_path) as AudioStream
		if music_stream is AudioStreamOggVorbis:
			(music_stream as AudioStreamOggVorbis).loop = true
		elif music_stream is AudioStreamWAV:
			(music_stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
		_track_player.stream = music_stream
		_track_player.play()
		return
	var patterns := [
		[220.0, 277.0, 330.0, 277.0],
		[196.0, 247.0, 294.0, 247.0],
		[165.0, 196.0, 247.0, 196.0],
		[130.0, 165.0, 196.0, 165.0]
	]
	var pattern_index := clampi(level, 1, 4) - 1
	var cache_key := "level_%d" % pattern_index
	var fallback_stream := _fallback_music_cache.get(cache_key) as AudioStreamWAV
	if fallback_stream == null:
		fallback_stream = _bake_pattern_wav(patterns[pattern_index])
		_fallback_music_cache[cache_key] = fallback_stream
	_track_player.stream = fallback_stream
	_track_player.play()


func play_menu_music() -> void:
	if not is_instance_valid(_track_player):
		return
	var menu_stream := load("res://assets/audio/music/menu_theme.ogg") as AudioStreamOggVorbis
	if menu_stream != null:
		menu_stream.loop = true
		_track_player.stream = menu_stream
		_track_player.play()
		return
	var fallback_stream := _fallback_music_cache.get("menu") as AudioStreamWAV
	if fallback_stream == null:
		fallback_stream = _bake_pattern_wav([
			261.63, 329.63, 392.0, 329.63,
			293.66, 349.23, 440.0, 349.23
		])
		_fallback_music_cache["menu"] = fallback_stream
	_track_player.stream = fallback_stream
	_track_player.play()


func stop_music() -> void:
	if is_instance_valid(_track_player):
		_track_player.stop()
