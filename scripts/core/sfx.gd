extends Node
## 小音效播放器（autoload：Sfx）。音效文件和音量在 data/audio.json。

const POOL_SIZE := 10

var cfg: Dictionary = {}
var muted: bool = false
var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next: int = 0
var _last_play_ms: Dictionary = {}
var _keys: Dictionary = {}
var _ducked: Dictionary = {}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	cfg = ConfigDB.audio
	muted = bool(cfg.get("startMuted", false))
	var bus := AudioServer.get_bus_index("Master")
	AudioServer.set_bus_volume_db(bus, float(cfg.get("masterVolumeDb", -6.0)))
	var sounds: Dictionary = cfg.get("sounds", {})
	for key in sounds.keys():
		var path := str(sounds[key].get("file", ""))
		if path != "" and ResourceLoader.exists(path):
			_streams[key] = load(path)
	for i in range(POOL_SIZE):
		var pl := AudioStreamPlayer.new()
		add_child(pl)
		_players.append(pl)

func toggle_muted() -> void:
	muted = not muted
	AudioServer.set_bus_mute(AudioServer.get_bus_index("Master"), muted)

func play(key: String, pitch_mul: float = 1.0, volume_add: float = 0.0) -> void:
	if not _streams.has(key) or _players.is_empty():
		return
	var sounds: Dictionary = cfg.get("sounds", {})
	var s: Dictionary = sounds.get(key, {})
	var min_iv := float(s.get("minInterval", 0.0))
	var now_ms := Time.get_ticks_msec()
	if min_iv > 0.0 and _last_play_ms.has(key):
		if float(now_ms - int(_last_play_ms[key])) < min_iv * 1000.0:
			return
	_last_play_ms[key] = now_ms
	# 优先使用空闲播放器，避免截断正在播放的音效。
	for i in range(_players.size()):
		var idx := (_next + i) % _players.size()
		if not _players[idx].playing:
			_next = idx
			break
	var pl := _players[_next]
	_next = (_next + 1) % _players.size()
	pl.stream = _streams[key]
	_keys[pl] = key
	_ducked.erase(pl)
	pl.volume_db = float(s.get("volumeDb", 0.0))
	var variation := float(s.get("pitchVariation", 0.0))
	pl.pitch_scale = (1.0 + randf_range(-variation, variation)) * pitch_mul
	pl.volume_db += volume_add
	pl.play()

func stop(key: String) -> void:
	for pl in _players:
		if _keys.get(pl, "") == key and pl.playing:
			pl.stop()
			_keys.erase(pl)
			_ducked.erase(pl)

## 命中时压低挥刀声等前置音效，让接触音更清楚。每次播放只压低一次。
func duck(key: String, amount_db: float) -> void:
	for pl in _players:
		if _keys.get(pl, "") == key and pl.playing and not _ducked.has(pl):
			pl.volume_db += amount_db
			_ducked[pl] = true
