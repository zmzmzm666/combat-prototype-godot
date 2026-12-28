extends Node
## 从 data/*.json 加载配置。策划改表后重新运行 / 重新导出即可。

var player: Dictionary = {}
var boss: Dictionary = {}
var arena: Dictionary = {}
var audio: Dictionary = {}
var feedback: Dictionary = {}

func _ready() -> void:
	reload()
	_setup_input()

func reload() -> void:
	player = _load_json("res://data/player.json")
	boss = _load_json("res://data/boss.json")
	arena = _load_json("res://data/arena.json")
	audio = _load_json("res://data/audio.json")
	feedback = _load_json("res://data/feedback.json")

func _load_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("无法打开配置: %s" % path)
		return {}
	var data = JSON.parse_string(f.get_as_text())
	if data == null or not (data is Dictionary):
		push_error("JSON 解析失败: %s" % path)
		return {}
	return data

func p(key: String, fallback: Variant = null) -> Variant:
	return player.get(key, fallback)

func b(key: String, fallback: Variant = null) -> Variant:
	return boss.get(key, fallback)

func a(key: String, fallback: Variant = null) -> Variant:
	return arena.get(key, fallback)

func f(key: String, fallback: Variant = null) -> Variant:
	return feedback.get(key, fallback)

func fcol(key: String, fallback: Color) -> Color:
	var v = feedback.get(key, null)
	if v is Array and v.size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	return fallback

func _add_action(name: String, events: Array) -> void:
	if not InputMap.has_action(name):
		InputMap.add_action(name, 0.25)
	for e in events:
		InputMap.action_add_event(name, e)

func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	return e

func _mouse(btn: MouseButton) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	return e

func _joy_btn(btn: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = btn
	return e

func _joy_axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	return e

func _setup_input() -> void:
	_add_action("move_up", [_key(KEY_W), _joy_axis(JOY_AXIS_LEFT_Y, -1.0)])
	_add_action("move_down", [_key(KEY_S), _joy_axis(JOY_AXIS_LEFT_Y, 1.0)])
	_add_action("move_left", [_key(KEY_A), _joy_axis(JOY_AXIS_LEFT_X, -1.0)])
	_add_action("move_right", [_key(KEY_D), _joy_axis(JOY_AXIS_LEFT_X, 1.0)])
	_add_action("attack", [_mouse(MOUSE_BUTTON_LEFT), _joy_btn(JOY_BUTTON_RIGHT_SHOULDER)])
	_add_action("block", [_mouse(MOUSE_BUTTON_RIGHT), _joy_btn(JOY_BUTTON_LEFT_SHOULDER)])
	_add_action("dodge", [_key(KEY_SPACE), _joy_btn(JOY_BUTTON_B)])
	_add_action("break_skill", [_key(KEY_F), _joy_btn(JOY_BUTTON_Y)])
	_add_action("potion", [_key(KEY_R), _joy_btn(JOY_BUTTON_X)])
	_add_action("confirm", [_key(KEY_ENTER), _key(KEY_SPACE), _joy_btn(JOY_BUTTON_A)])
	_add_action("mute", [_key(KEY_M)])
