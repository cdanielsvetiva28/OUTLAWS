class_name Menu
extends Node3D
## Garage: the selected car on wet asphalt under the selected city's sky, with its landmark behind.

signal launch(city: String, kind: int)

const EVENTS := ["CIRCUIT", "TIME ATTACK", "FREE CRUISE"]
const TABS := ["RACE", "GARAGE", "SETTINGS"]

var _rig: EnvironmentRig
var _set: Node3D
var _car: CarVisual
var _pivot := Node3D.new()
var _cam := Camera3D.new()
var _ui := Control.new()
var _rows: Rows
var _tab := 0
var _t := 0.6
var _shown := ""


func _ready() -> void:
	add_child(_pivot)
	add_child(_cam)
	_cam.fov = 38.0
	_cam.far = 3000.0
	_cam.current = true
	var layer := CanvasLayer.new()
	add_child(layer)
	_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui.draw.connect(_paint)
	layer.add_child(_ui)
	_stage()
	_show_car()
	_build(0)


func _stage() -> void:
	var id: String = Game.save.city
	if _shown == id:
		return
	_shown = id
	if _rig:
		_rig.queue_free()
		_set.queue_free()
	var city: Dictionary = Game.cities[id]
	_rig = EnvironmentRig.new()
	add_child(_rig)
	_rig.setup(id, city)
	_rig.apply(mini(Game.save.quality, 2), EnvironmentRig.Reflect.SSR)
	_rig.env.volumetric_fog_enabled = false
	_set = Node3D.new()
	add_child(_set)
	var floor_mesh := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(900, 900)
	floor_mesh.mesh = pm
	var m := ShaderMaterial.new()
	m.shader = CityBuilder.ROAD
	for k: Array in [["albedo_tex", "asphalt_albedo"], ["normal_tex", "asphalt_normal"], ["orm_tex", "asphalt_orm"], ["puddle_noise", "puddle_noise"]]:
		m.set_shader_parameter(k[0], load("res://assets/textures/%s.png" % k[1]))
	m.set_shader_parameter("wetness", 0.7)
	m.set_shader_parameter("puddle_amount", 0.42)
	m.set_shader_parameter("lanes", 0)
	m.set_shader_parameter("line_color", Color(0, 0, 0, 0))
	floor_mesh.material_override = m
	_set.add_child(floor_mesh)
	var x := -70.0
	for l: Dictionary in city.landmarks:
		var n := (load("res://assets/landmarks/%s.glb" % l.model) as PackedScene).instantiate() as Node3D
		n.position = Vector3(x, 0, -230)
		n.rotation.y = PI
		_set.add_child(n)
		x += 170.0
	var key := SpotLight3D.new()
	key.position = Vector3(4, 5, 5)
	key.look_at_from_position(key.position, Vector3(0, 0.5, 0))
	key.spot_range = 16.0
	key.spot_angle = 38.0
	key.light_energy = lerpf(1.5, 7.0, city.night)
	key.shadow_enabled = true
	_set.add_child(key)


func _show_car() -> void:
	if _car:
		_car.queue_free()
	_car = CarVisual.new()
	_pivot.add_child(_car)
	_car.build(Game.cars[Game.save.car], Color(Game.PAINTS[Game.save.paint]))
	var g := Color(Game.GLOWS[Game.save.glow])
	if g.a > 0.0:
		var l := OmniLight3D.new()
		l.position.y = 0.15
		l.light_color = g
		l.light_energy = 2.5
		l.omni_range = 3.4
		_car.add_child(l)
	_ui.queue_redraw()


func _repaint() -> void:
	_car.apply_paint(Color(Game.PAINTS[Game.save.paint]), Game.save.clearcoat, Game.save.coat_gloss, Game.save.flake)


func _cycle(key: String, list: Array, step: int) -> void:
	Game.save[key] = list[posmod(list.find(Game.save[key]) + step, list.size())]


func _build(tab: int) -> void:
	_tab = tab
	if _rows:
		_rows.queue_free()
	_rows = Rows.new()
	_rows.position = Vector2(90, 330)
	_ui.add_child(_rows)
	if tab == 0:
		_rows.action("START", func() -> void:
			Game.store()
			launch.emit(Game.save.city, Game.save.mode))
		_rows.row("CITY", func() -> String: return Game.cities[Game.save.city].name, func(s: int) -> void:
			_cycle("city", Game.cities.keys(), s)
			_stage())
		_rows.pick("EVENT", "mode", EVENTS)
		_rows.pick("RIVALS", "difficulty", ["STREET", "PRO", "OUTLAW"])
		_rows.toggle("POLICE", "police")
		_rows.toggle("TRAFFIC", "traffic")
	elif tab == 1:
		var ids: Array = Game.cars.keys().filter(func(k: String) -> bool: return not Game.cars[k].get("hidden", false))
		_rows.row("CAR", func() -> String: return Game.cars[Game.save.car].name, func(s: int) -> void:
			_cycle("car", ids, s)
			_show_car())
		_rows.pick("PAINT", "paint", ["OXBLOOD", "EMBER", "TAXI", "EMERALD", "COBALT", "MIDNIGHT", "MAGENTA", "SILVER", "GUNMETAL", "BLACK"], _repaint)
		_rows.pick("UNDERGLOW", "glow", ["OFF", "ICE", "PINK", "LIME", "ORANGE", "VIOLET"], _show_car)
		_rows.amount("CLEARCOAT", "clearcoat", _repaint)
		_rows.amount("COAT GLOSS", "coat_gloss", _repaint)
		_rows.amount("METAL FLAKE", "flake", _repaint)
		for part: String in ["engine", "tyres", "nitro"]:
			_rows.row(part.to_upper(), func() -> String:
				var n: int = Game.upgrades_for(Game.save.car)[part]
				return "STAGE 3" if n >= 3 else "STAGE %d   $%d" % [n, Game.UPGRADE_COST[n]],
				func(s: int) -> void:
					if s > 0 and Game.buy(Game.save.car, part):
						Game.play("go", -12.0))
	else:
		var video := func() -> void:
			Game.apply_video()
			_rig.apply(mini(Game.save.quality, 2), EnvironmentRig.Reflect.SSR)
			_rig.env.volumetric_fog_enabled = false
		_rows.pick("QUALITY", "quality", Game.QUALITY, video)
		_rows.pick("REFLECTIONS", "reflect", Game.REFLECT)
		_rows.amount("MUSIC", "music", Game.apply_audio)
		_rows.amount("EFFECTS", "sfx", Game.apply_audio)
		_rows.action("QUIT", func() -> void:
			Game.store()
			get_tree().quit())
	for r in _rows.get_children():
		(r as Control).focus_entered.connect(_ui.queue_redraw)
	_rows.start()
	_ui.queue_redraw()


func _input(ev: InputEvent) -> void:
	var step := 0
	if ev is InputEventKey and ev.pressed and not ev.echo:
		if ev.physical_keycode == KEY_Q:
			step = -1
		elif ev.physical_keycode == KEY_E or ev.physical_keycode == KEY_TAB:
			step = 1
	elif ev is InputEventJoypadButton and ev.pressed:
		if ev.button_index == JOY_BUTTON_LEFT_SHOULDER:
			step = -1
		elif ev.button_index == JOY_BUTTON_RIGHT_SHOULDER:
			step = 1
	elif ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		for i in 3:
			if _tab_rect(i).has_point(_ui.get_local_mouse_position()):
				step = i - _tab
				if step == 0:
					return
	if step != 0:
		get_viewport().set_input_as_handled()
		_build(posmod(_tab + step, 3))


func _tab_rect(i: int) -> Rect2:
	return Rect2(90 + i * 190, 250, 180, 58)


func _paint() -> void:
	var ink := Color(0.96, 0.96, 0.94)
	var dim := Color(ink, 0.6)
	var hot := Color("#ff5a12")
	# soft shade behind the text so it holds up under a noon sky
	var none := Color(0.02, 0.02, 0.03, 0.0)
	var shade := Color(0.02, 0.02, 0.03, 0.72)
	var w := _ui.size.x
	var h := _ui.size.y
	_ui.draw_polygon([Vector2.ZERO, Vector2(w * 0.5, 0), Vector2(w * 0.5, h), Vector2(0, h)], [shade, none, none, shade])
	_ui.draw_polygon([Vector2(0, h - 330), Vector2(w, h - 330), Vector2(w, h), Vector2(0, h)], [none, none, shade, shade])
	_ui.draw_polygon([Vector2(w * 0.7, 0), Vector2(w, 0), Vector2(w, 220), Vector2(w * 0.7, 220)], [none, shade, none, none])
	_ui.draw_string(Game.font_black, Vector2(88, 186), "OUTLAWS", HORIZONTAL_ALIGNMENT_LEFT, -1, 160, Color(0, 0, 0, 0.4))
	_ui.draw_string(Game.font_black, Vector2(84, 180), "OUTLAWS", HORIZONTAL_ALIGNMENT_LEFT, -1, 160, ink)
	for i in 3:
		var r := _tab_rect(i)
		_ui.draw_string(Game.font_bold, r.position + Vector2(0, 42), TABS[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 40, hot if i == _tab else dim)
	var right := _ui.size.x - 90
	_ui.draw_string(Game.font_bold, Vector2(right - 500, 110), "$%d" % Game.save.cash, HORIZONTAL_ALIGNMENT_RIGHT, 500, 56, ink)
	_ui.draw_string(Game.font_body, Vector2(right - 500, 150), "%d REP" % Game.save.rep, HORIZONTAL_ALIGNMENT_RIGHT, 500, 32, dim)
	var y := _ui.size.y - 170
	if _tab == 0:
		var c: Dictionary = Game.cities[Game.save.city]
		var best: float = Game.save.best.get("%s/%d" % [Game.save.city, Game.save.mode], 0.0)
		_ui.draw_string(Game.font_black, Vector2(90, y), c.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 76, ink)
		_ui.draw_string(Game.font_bold, Vector2(90, y + 42), "%s  /  %s  /  BEST LAP %s" % [c.route.to_upper(), c.country.to_upper(), Game.clock(best)], HORIZONTAL_ALIGNMENT_LEFT, -1, 30, hot)
		_ui.draw_string(Game.font_body, Vector2(90, y + 82), c.blurb, HORIZONTAL_ALIGNMENT_LEFT, -1, 30, ink)
	elif _tab == 1:
		var c: Dictionary = Game.cars[Game.save.car]
		_ui.draw_string(Game.font_bold, Vector2(right - 700, y - 40), "%s  /  %s" % [c.name, c["class"]], HORIZONTAL_ALIGNMENT_RIGHT, 700, 44, hot)
		_ui.draw_string(Game.font_body, Vector2(right - 700, y), "%d kW   %d kg   %d km/h" % [c.power, c.mass, roundi(c.top * 3.6)], HORIZONTAL_ALIGNMENT_RIGHT, 700, 34, ink)
		_ui.draw_string(Game.font_body, Vector2(right - 700, y + 42), c.blurb, HORIZONTAL_ALIGNMENT_RIGHT, 700, 30, ink)
	_ui.draw_string(Game.font_body, Vector2(right - 700, _ui.size.y - 50), "Q / E  or  LB / RB   change tab", HORIZONTAL_ALIGNMENT_RIGHT, 700, 26, dim)


func _process(dt: float) -> void:
	_t += dt * 0.12
	_pivot.rotation.y = PI * 0.80 + sin(_t) * 0.55
	_cam.look_at_from_position(Vector3(0.6, 1.25, 8.2), Vector3(-1.35, 0.95, 0))
