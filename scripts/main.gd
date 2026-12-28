extends Node
## Switches between garage and race, and owns pause, results and music.

var menu: Menu
var race: Race
var hud_layer: CanvasLayer
var overlay: CanvasLayer
var music := AudioStreamPlayer.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Game.apply_video()
	var s := load("res://assets/audio/music.ogg") as AudioStreamOggVorbis
	s.loop = true
	music.stream = s
	music.bus = "Music"
	add_child(music)
	music.play()
	open_menu()


func _clear() -> void:
	get_tree().paused = false
	for n in [menu, race, hud_layer, overlay]:
		if is_instance_valid(n):
			n.queue_free()
	menu = null
	race = null
	hud_layer = null
	overlay = null


func open_menu() -> void:
	_clear()
	menu = Menu.new()
	menu.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(menu)
	menu.launch.connect(start_race)


func start_race(city: String, kind: int) -> void:
	_clear()
	# one frame of loading card before the city build blocks
	overlay = CanvasLayer.new()
	add_child(overlay)
	var card := ColorRect.new()
	card.color = Color(0.02, 0.02, 0.025)
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(card)
	card.add_child(_label(Game.cities[city].name, Game.font_black, 170, Vector2(90, 560), Color(0.96, 0.96, 0.94)))
	card.add_child(_label(Game.cities[city].route.to_upper(), Game.font_bold, 48, Vector2(96, 760), Color("#ff5a12")))
	await get_tree().process_frame
	await get_tree().process_frame
	race = Race.new()
	race.process_mode = Node.PROCESS_MODE_PAUSABLE
	race.setup(city, kind as Race.Kind)
	add_child(race)
	race.finished.connect(_results)
	hud_layer = CanvasLayer.new()
	add_child(hud_layer)
	var hud := Hud.new()
	hud_layer.add_child(hud)
	hud.bind(race)
	overlay.queue_free()
	overlay = null


func _label(t: String, f: Font, sz: int, at: Vector2, col: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", sz)
	l.add_theme_color_override("font_color", col)
	l.position = at
	return l


func _panel(title: String, lines: Array) -> Rows:
	overlay = CanvasLayer.new()
	overlay.layer = 5
	add_child(overlay)
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.02, 0.03, 0.55)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(shade)
	shade.add_child(_label(title, Game.font_black, 150, Vector2(86, 120), Color(0.96, 0.96, 0.94)))
	var y := 320.0
	for l: String in lines:
		shade.add_child(_label(l, Game.font_bold, 42, Vector2(92, y), Color(0.96, 0.96, 0.94, 0.85)))
		y += 54.0
	var rows := Rows.new()
	rows.position = Vector2(90, y + 30.0)
	shade.add_child(rows)
	return rows


func _unhandled_input(ev: InputEvent) -> void:
	if ev.is_action_pressed("pause") and race and race.state != Race.State.DONE:
		get_viewport().set_input_as_handled()
		if get_tree().paused:
			_resume()
		else:
			get_tree().paused = true
			var r := _panel("PAUSED", [])
			r.action("RESUME", _resume)
			r.action("RESTART", func() -> void: start_race(race.city_id, race.kind))
			var video := func() -> void:
				Game.apply_video()
				race.apply_quality()
			r.pick("QUALITY", "quality", Game.QUALITY, video)
			r.pick("REFLECTIONS", "reflect", Game.REFLECT, video)
			r.amount("MUSIC", "music", Game.apply_audio)
			r.amount("EFFECTS", "sfx", Game.apply_audio)
			r.action("GARAGE", open_menu)
			r.start()


func _resume() -> void:
	Game.store()
	get_tree().paused = false
	if is_instance_valid(overlay):
		overlay.queue_free()
	overlay = null


func _results(r: Dictionary) -> void:
	await get_tree().create_timer(1.8).timeout
	if race == null or is_instance_valid(overlay):
		return
	var title: String = r.how
	if r.how == "FINISHED" and race.kind == Race.Kind.CIRCUIT:
		title = "YOU WIN" if r.place == 1 else "%d%s PLACE" % [r.place, ["ST", "ND", "RD"][r.place - 1] if r.place < 4 else "TH"]
	var rows := _panel(title, ["TIME   " + Game.clock(r.time), "BEST LAP   " + Game.clock(r.best), "KUDOS   %d" % r.kudos, "PAYOUT   $%d" % r.cash])
	var city := race.city_id
	var kind := race.kind
	rows.action("RACE AGAIN", func() -> void: start_race(city, kind))
	rows.action("GARAGE", open_menu)
	rows.start()
