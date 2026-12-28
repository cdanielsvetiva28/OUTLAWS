extends Node
## Headless checks.  godot --headless --fixed-fps 120 --path . res://tests/sim.tscn -- <data|cars|flow|city id> [laps]
## Prints PASS/FAIL lines and exits non-zero on any failure.

var fails := 0
var completed := false  ## a script error aborts a test silently; this turns that into a failure


func check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		fails += 1


func _ready() -> void:
	Game.persist = false
	AudioServer.set_bus_mute(0, true)
	var a := OS.get_cmdline_user_args()
	var what := a[0] if a.size() > 0 else "data"
	if what == "data":
		_data()
	elif what == "cars":
		await _cars()
	elif what == "flow":
		await _flow()
	else:
		await _race(what, int(a[1]) if a.size() > 1 else 1)
	check(completed, "%s ran to the end" % what)
	print("%s: %d failure(s)" % [what, fails])
	get_tree().quit(1 if fails else 0)


func _data() -> void:
	check(Game.cities.size() == 8, "eight cities")
	for id: String in Game.cities:
		var c: Dictionary = Game.cities[id]
		var t := Track.from_points(c.points)
		var gap := 0.0
		var sharp := INF
		var grade := 0.0
		for i in t.count:
			var d := t.pos[(i + 1) % t.count] - t.pos[i]
			gap = maxf(gap, d.length())
			grade = maxf(grade, absf(d.y) / Vector2(d.x, d.z).length())
			sharp = minf(sharp, 1.0 / maxf(absf(t.line_curvature(i)), 1e-5))
		check(gap < 4.6 and t.length > 2000.0, "%s closes, %.0f m, tightest line radius %.0f m, steepest %.0f%%" % [id, t.length, sharp, grade * 100])
		var q := t.project(t.at(500.0, 3.0))
		check(absf(q.x - 500.0) < 1.0 and absf(q.y - 3.0) < 0.2, "%s projection round-trips" % id)
		check(t.dir(100.0).cross(Vector3.UP).dot(t.side(100.0)) > 0.99, "%s right vector points right" % id)
		check(FileAccess.file_exists("res://assets/sky/%s.json" % id), "%s has a matched sky" % id)
		for l: Dictionary in c.landmarks:
			check(ResourceLoader.exists("res://assets/landmarks/%s.glb" % l.model), "%s landmark %s" % [id, l.model])
	for id: String in Game.cars:
		var s := (load("res://assets/cars/%s.glb" % Game.cars[id].model) as PackedScene).instantiate()
		check(s.find_child("Body") is MeshInstance3D and s.find_child("Wheel") is MeshInstance3D, "%s model has Body and Wheel" % id)
		s.free()
	completed = true


func _cars() -> void:
	var pad := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(8000, 1, 8000)
	cs.shape = b
	cs.position.y = -0.5
	pad.add_child(cs)
	add_child(pad)
	for id: String in Game.cars:
		var v := Vehicle.new()
		v.setup(id, Color.RED)
		add_child(v)
		v.place(Transform3D(Basis(), Vector3(0, 0.05, 3000)))
		for i in 120:
			await get_tree().physics_frame
		var rest := v.global_position.y
		v.locked = false
		v.throttle = 1.0
		var t := 0.0
		var t100 := 0.0
		while t < 40.0:
			await get_tree().physics_frame
			t += 1.0 / 120.0
			if t100 == 0.0 and v.speed > 27.78:
				t100 = t
		var top := v.speed
		var veer := absf(v.global_position.x)
		# 100-0 braking
		v.linear_velocity = -v.global_basis.z * 27.78
		v.throttle = 0.0
		v.brake = 1.0
		var from := v.global_position
		while v.speed > 0.5:
			await get_tree().physics_frame
		var stop := v.global_position.distance_to(from)
		v.brake = 0.0
		# skidpad at 30 m/s, full lock
		v.place(Transform3D(Basis(), Vector3(0, 0.05, 0)), Vector3(0, 0, -30))
		var peak := 0.0
		v.steer = 1.0
		for i in 240:
			v.throttle = clampf(30.0 - v.speed, 0, 1)
			await get_tree().physics_frame
			if i > 100:
				peak = maxf(peak, absf(v.angular_velocity.y) * v.linear_velocity.length() / 9.81)
		var turned_right := v.global_position.x > 5.0
		var spun := absf(v.drift_angle) > 40.0
		# handbrake drift then recovery
		v.place(Transform3D(Basis(), Vector3(0, 0.05, 0)), Vector3(0, 0, -28))
		var slide := 0.0
		for i in 360:
			v.steer = 1.0 if i < 100 else -0.35 if i < 170 else 0.0
			v.handbrake = i < 70
			v.throttle = 1.0 if i < 170 else 0.3
			await get_tree().physics_frame
			slide = maxf(slide, absf(v.drift_angle))
		check(absf(rest) < 0.08, "%s rests at %.3f m" % [id, rest])
		check(t100 > 2.0 and t100 < 6.5, "%s 0-100 km/h %.1f s" % [id, t100])
		check(absf(top / v.spec.top - 1.0) < 0.08, "%s top speed %.0f km/h" % [id, top * 3.6])
		check(veer < 3.0, "%s tracks straight (%.1f m)" % [id, veer])
		check(stop < 45.0 and stop > 15.0, "%s 100-0 in %.0f m" % [id, stop])
		check(turned_right and peak > 0.9 and peak < 2.2 and not spun, "%s corners at %.2f g, right is right" % [id, peak])
		check(slide > 14.0 and slide < 95.0, "%s handbrake drift reaches %.0f deg" % [id, slide])
		check(absf(v.drift_angle) < 12.0 and v.global_basis.y.y > 0.95, "%s recovers from it (%.0f deg)" % [id, v.drift_angle])
		v.queue_free()
		await get_tree().physics_frame
	completed = true


func _race(id: String, laps: int) -> void:
	seed(5)
	Game.save.difficulty = 2
	var r := Race.new()
	r.autopilot = true
	r.setup(id)
	add_child(r)
	r.laps = laps
	var done := []
	r.finished.connect(func(d: Dictionary) -> void: done.append(d))
	for m in r.builder.road_meshes:
		if (m.mesh.surface_get_material(0) as ShaderMaterial).shader != CityBuilder.ROAD:
			check(false, "%s road segment without puddle shader" % id)
	check(r.builder.road_meshes.size() > 10 and float(r.builder.road_material.get_shader_parameter("puddle_amount")) > 0.1, "%s: puddle shader on all %d road segments" % [id, r.builder.road_meshes.size()])
	check(r.builder.building_count > 250, "%s: %d instanced buildings" % [id, r.builder.building_count])
	var t := 0.0
	var resets := 0
	var top := 0.0
	var worst_lat := 0.0
	var air := 0.0
	var last := {}
	var limit := 150.0 * laps
	while done.is_empty() and t < limit:
		await get_tree().physics_frame
		t += 1.0 / 120.0
		for e in r.racers:
			var p: Vector3 = e.car.global_position
			if last.has(e.name) and (last[e.name] as Vector3).distance_to(p) > 4.0:
				resets += 1
				print("  reset %s at %.0f m, t=%.0f, lat %.1f" % [e.name, e.s, t, e.lat])
			last[e.name] = p
			worst_lat = maxf(worst_lat, absf(e.lat))
			if e.car.airborne:
				air += 1.0 / 120.0
		top = maxf(top, r.player.speed)
	check(not done.is_empty(), "%s: autopilot finished %d lap(s) in %.1f s" % [id, laps, done[0].time if done else -1.0])
	check(resets <= 3, "%s: %d resets" % [id, resets])
	check(top > 40.0, "%s: top speed %.0f km/h, widest %.1f m, air %.1f s, kudos %d, cops %d, heat %.1f" % [id, top * 3.6, worst_lat, air, r.kudos, r.cops.size(), r.heat])
	completed = true


func _key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = down
	Input.parse_input_event(e)


func _tap(code: Key) -> void:
	_key(code, true)
	await _frames(3)
	_key(code, false)
	await _frames(3)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## The path a player takes, driven by real key events: garage, race, pause, finish, race again, garage.
func _flow() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var m: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(m)
	await _frames(5)
	check(m.menu != null, "game opens in the garage")
	for tab in 3:
		await _tap(KEY_E)
	await _tap(KEY_DOWN)
	var before: String = Game.save.city
	await _tap(KEY_RIGHT)
	check(Game.save.city != before, "right arrow changes city (%s)" % Game.save.city)
	Game.save.cash = 5000
	check(Game.buy("shango", "engine") and Game.save.cash == 1000 and not Game.buy("shango", "engine"), "upgrades cost cash and stop when it runs out")
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	await _frames(10)
	check(m.race != null and m.race.city_id == Game.save.city, "enter starts the race")
	var r: Race = m.race
	var grid: Vector3 = r.player.global_position
	_key(KEY_W, true)
	await _frames(240)
	check(r.player.global_position.distance_to(grid) < 0.5, "held on the grid during the countdown")
	await _frames(500)
	check(r.state == Race.State.RUN and r.player.speed > 15.0, "W accelerates after GO (%.0f km/h)" % (r.player.speed * 3.6))
	_key(KEY_SHIFT, true)
	await _frames(60)
	check(r.player.nitro < 0.95, "shift burns nitro")
	_key(KEY_SHIFT, false)
	var h := -r.player.global_basis.z
	_key(KEY_D, true)
	await _frames(40)
	check(h.cross(-r.player.global_basis.z).y < -0.01, "D turns right")
	_key(KEY_D, false)
	await _tap(KEY_ESCAPE)
	var at: Vector3 = r.player.global_position
	await _frames(60)
	check(get_tree().paused and r.player.global_position == at, "escape pauses")
	await _tap(KEY_ESCAPE)
	await _frames(30)
	check(not get_tree().paused and r.player.global_position != at, "escape resumes")
	_key(KEY_W, false)
	_key(KEY_S, true)
	await _frames(700)
	check(r.player.speed < -1.0, "holding S brakes, then reverses (%.1f m/s)" % r.player.speed)
	_key(KEY_S, false)
	r.heat = 3.0
	r.clock = 20.0
	await _frames(600)
	check(r.cops.size() > 0, "police respond to heat (%d)" % r.cops.size())
	var cash: int = Game.save.cash
	r.finish("FINISHED")
	await _frames(300)
	check(m.overlay != null and Game.save.cash > cash, "results show and pay out $%d" % (Game.save.cash - cash))
	await _tap(KEY_ENTER)
	await _frames(20)
	check(m.race != null and m.race != r and m.race.state == Race.State.GRID, "race again restarts")
	m.open_menu()
	await _frames(5)
	check(m.menu != null and m.race == null, "back to the garage")
	completed = true
