extends Node
## Autoload: data tables, save file, settings, input map and shared resources.

const START_LINE := 78.0
const SAVE := "user://outlaws.json"
const PAINTS := ["#b0121b", "#e0560c", "#e8b400", "#0f7a45", "#0a5fb8", "#2b1c6b", "#c01a6b", "#d9dbe0", "#5b6068", "#0a0a0c"]
const GLOWS := ["#00000000", "#19c8ff", "#ff2bd0", "#38ff6a", "#ff5a12", "#8a4bff"]
const UPGRADE_COST := [4000, 9000, 18000]
const QUALITY := ["LOW", "MEDIUM", "HIGH", "ULTRA"]
const REFLECT := ["SCREEN SPACE", "PROBES", "SDFGI", "HYBRID"]

var cities: Dictionary
var cars: Dictionary
var font_body: Font
var font_bold: Font
var font_black: Font
var save := {
	"cash": 0, "rep": 0, "car": "shango", "city": "lagos", "mode": 0, "paint": 0, "glow": 1,
	"clearcoat": 1.0, "coat_gloss": 0.95, "flake": 0.35, "police": true, "traffic": true, "difficulty": 1,
	"quality": 2, "reflect": 3, "music": 0.6, "sfx": 0.9, "best": {}, "upgrades": {},
}
var persist := true
var _sounds := {}
var _smoke: StandardMaterial3D


func _ready() -> void:
	cities = JSON.parse_string(FileAccess.get_file_as_string("res://data/cities.json"))
	cars = JSON.parse_string(FileAccess.get_file_as_string("res://data/cars.json"))
	font_body = load("res://assets/fonts/barlow-condensed-latin-500-normal.woff2")
	font_bold = load("res://assets/fonts/barlow-condensed-latin-700-normal.woff2")
	font_black = load("res://assets/fonts/barlow-condensed-latin-800-italic.woff2")
	for b in ["SFX", "Music"]:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, b)
	var lim := AudioEffectHardLimiter.new()
	AudioServer.add_bus_effect(0, lim)
	_inputs()
	_load()
	apply_audio()


func _load() -> void:
	if not FileAccess.file_exists(SAVE):
		return
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	if d is Dictionary:
		for k: String in save:
			if d.has(k) and (typeof(d[k]) == typeof(save[k]) or (d[k] is float and save[k] is int)):
				save[k] = int(d[k]) if save[k] is int else d[k]
	# a hand-edited or old save must not be able to break the menus
	if not cars.has(save.car) or cars[save.car].get("hidden", false):
		save.car = "shango"
	if not cities.has(save.city):
		save.city = "lagos"
	save.paint = clampi(save.paint, 0, PAINTS.size() - 1)
	save.glow = clampi(save.glow, 0, GLOWS.size() - 1)
	save.quality = clampi(save.quality, 0, 3)
	save.reflect = clampi(save.reflect, 0, 3)
	save.difficulty = clampi(save.difficulty, 0, 2)
	save.mode = clampi(save.mode, 0, 2)


func store() -> void:
	if not persist:
		return
	var f := FileAccess.open(SAVE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(save))


func upgrades_for(car: String) -> Dictionary:
	var u: Dictionary = save.upgrades.get(car, {})
	return {"engine": clampi(int(u.get("engine", 0)), 0, 3), "tyres": clampi(int(u.get("tyres", 0)), 0, 3), "nitro": clampi(int(u.get("nitro", 0)), 0, 3)}


func buy(car: String, part: String) -> bool:
	var u := upgrades_for(car)
	if u[part] >= 3 or save.cash < UPGRADE_COST[u[part]]:
		return false
	save.cash -= UPGRADE_COST[u[part]]
	u[part] += 1
	save.upgrades[car] = u
	store()
	return true


func apply_audio() -> void:
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Music"), linear_to_db(maxf(save.music * 0.6, 0.0001)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("SFX"), linear_to_db(maxf(save.sfx, 0.0001)))


func apply_video() -> void:
	var vp := get_viewport()
	var q: int = save.quality
	vp.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][q]
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2 if q < 2 else Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = [0.6, 0.77, 1.0, 1.0][q]


func loop_sound(nm: String) -> AudioStream:
	if not _sounds.has(nm):
		var s := (load("res://assets/audio/%s.wav" % nm) as AudioStreamWAV).duplicate() as AudioStreamWAV
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		s.loop_end = int(s.get_length() * s.mix_rate)
		_sounds[nm] = s
	return _sounds[nm]


func play(nm: String, db := 0.0, pitch := 1.0) -> void:
	var p := AudioStreamPlayer.new()
	p.stream = load("res://assets/audio/%s.wav" % nm)
	p.volume_db = db
	p.pitch_scale = pitch
	p.bus = "SFX"
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


func smoke_material() -> StandardMaterial3D:
	if _smoke == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		g.add_point(0.45, Color(1, 1, 1, 0.45))
		var t := GradientTexture2D.new()
		t.gradient = g
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		_smoke = StandardMaterial3D.new()
		_smoke.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_smoke.albedo_texture = t
		_smoke.vertex_color_use_as_albedo = true
		_smoke.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_smoke.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
		_smoke.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
		_smoke.proximity_fade_enabled = true
		_smoke.proximity_fade_distance = 0.6
		_smoke.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _smoke


func _inputs() -> void:
	var map := {
		"gas": [KEY_W, KEY_UP, [JOY_AXIS_TRIGGER_RIGHT, 1.0]],
		"stop": [KEY_S, KEY_DOWN, [JOY_AXIS_TRIGGER_LEFT, 1.0]],
		"left": [KEY_A, KEY_LEFT, [JOY_AXIS_LEFT_X, -1.0]],
		"right": [KEY_D, KEY_RIGHT, [JOY_AXIS_LEFT_X, 1.0]],
		"drift": [KEY_SPACE, JOY_BUTTON_A],
		"nitro": [KEY_SHIFT, JOY_BUTTON_X],
		"camera": [KEY_C, JOY_BUTTON_Y],
		"look_back": [KEY_B, JOY_BUTTON_RIGHT_SHOULDER],
		"reset": [KEY_R, JOY_BUTTON_BACK],
		"pause": [KEY_ESCAPE, JOY_BUTTON_START],
	}
	for a: String in map:
		InputMap.add_action(a, 0.12)
		for i in map[a].size():
			var x: Variant = map[a][i]
			var ev: InputEvent
			if x is Array:
				ev = InputEventJoypadMotion.new()
				ev.axis = x[0]
				ev.axis_value = x[1]
			elif a in ["gas", "stop", "left", "right"] or i == 0:
				ev = InputEventKey.new()
				ev.physical_keycode = x
			else:
				ev = InputEventJoypadButton.new()
				ev.button_index = x
			ev.device = -1
			InputMap.action_add_event(a, ev)


static func clock(t: float) -> String:
	if t <= 0.0 or is_inf(t):
		return "-:--.--"
	return "%d:%05.2f" % [int(t / 60.0), fmod(t, 60.0)]
