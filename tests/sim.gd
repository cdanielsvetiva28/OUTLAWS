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
	Progression.persist = false
	AudioServer.set_bus_mute(0, true)
	var a := OS.get_cmdline_user_args()
	var what := a[0] if a.size() > 0 else "data"
	if what == "data":
		_data()
	elif what == "cars":
		await _cars(a.slice(1))
	elif what == "physics":
		await _physics()
	elif what == "police":
		await _police(int(a[1]))
	elif what == "world":
		await _world(a[1], int(a[2]) if a.size() > 2 else 0)
	elif what == "bank":
		_bank()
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
	var per := [0, 0, 0, 0, 0]
	for id: String in Game.cars:
		var c: Dictionary = Game.cars[id]
		per[c.tier] += 1
		if not ResourceLoader.exists("res://assets/cars/%s.glb" % c.model) or not ResourceLoader.exists("res://data/tuning/%s.tres" % c["class"]):
			check(false, "%s has a model and a tuning file" % id)
	check(per[1] + per[2] + per[3] + per[4] > 100, "more than 100 cars: %s per tier" % [per.slice(1)])
	for f in DirAccess.get_files_at("res://assets/cars"):
		if f.ends_with(".glb"):
			var s := (load("res://assets/cars/" + f) as PackedScene).instantiate()
			check(s.find_child("Body") is MeshInstance3D and s.find_child("Wheel") is MeshInstance3D, "%s has Body and Wheel" % f)
			s.free()
	completed = true


## One name per handling class unless cars are named on the command line.
func _cars(ids: PackedStringArray) -> void:
	if ids.is_empty():
		ids = ["sable", "shango", "kaze", "veld", "mirage", "t4_18", "police", "police_suv", "police_tac"]
	var pad := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(8000, 1, 8000)
	cs.shape = b
	cs.position.y = -0.5
	pad.add_child(cs)
	add_child(pad)
	for id: String in ids:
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
		var veer := 100.0 * absf(v.global_position.x) / absf(v.global_position.z - 3000.0)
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
			v.throttle = 1.0 if i < 170 else 0.05
			await get_tree().physics_frame
			slide = maxf(slide, absf(v.drift_angle))
		check(absf(rest) < 0.08, "%s rests at %.3f m" % [id, rest])
		check(t100 > 1.7 and t100 < (10.5 if v.spec.tier == 1 else 6.5), "%s 0-100 km/h %.1f s" % [id, t100])
		check(absf(top / v.spec.top - 1.0) < 0.08, "%s top speed %.0f km/h" % [id, top * 3.6])
		check(veer < 1.5, "%s tracks straight (%.2f%% off line)" % [id, veer])
		check(stop < 45.0 and stop > 15.0, "%s 100-0 in %.0f m" % [id, stop])
		check(turned_right and peak > 0.9 and peak < 2.6 and not spun, "%s corners at %.2f g, right is right" % [id, peak])
		check(slide > 14.0 and slide < 95.0, "%s handbrake drift reaches %.0f deg" % [id, slide])
		check(absf(v.drift_angle) < 12.0 and v.global_basis.y.y > 0.95, "%s recovers from it (%.0f deg)" % [id, v.drift_angle])
		v.queue_free()
		await get_tree().physics_frame
	completed = true


## Tyre, drivetrain and drift logic on their own, without a world.
func _physics() -> void:
	for f in DirAccess.get_files_at("res://data/tuning"):
		var t := load("res://data/tuning/" + f) as CarTuning
		var y := Tyre.new(t)
		var best := 0.0
		var at := 0.0
		for i in 900:
			if y.curve(i * 0.1) > best:
				best = y.curve(i * 0.1)
				at = i * 0.1
		check(absf(at - t.peak_slip) < 0.15 and absf(best - 1.0) < 0.001, "%s: tyre peaks at %.1f deg, %.2f left at 30 deg" % [f, at, y.curve(30.0)])
		var single := 1000.0 * y.load_factor(1000.0, 1000.0)
		var double := 2000.0 * y.load_factor(2000.0, 1000.0)
		check(double > single * 1.5 and double < single * 1.95, "%s: twice the load gives %.2fx the grip" % [f, double / single])
		check(y.camber_factor(t.camber_best) > y.camber_factor(-4.0), "%s: leaning out of the corner costs %.0f%%" % [f, 100.0 - 100.0 * y.camber_factor(-4.0)])
	var kaze: Dictionary = Game.cars.kaze
	var turbo := Drivetrain.new(load("res://data/tuning/tuner.tres"), kaze, 350000.0)
	var log := []
	turbo.blew_off.connect(func(b: float) -> void: log.append(b))
	var early := 0.0
	var full := 0.0
	for i in 240:
		var d := turbo.step(1.0 / 120.0, 30.0, 1.0, false, 1.0)
		if i == 12:
			early = d
		full = d
	check(full > early * 1.2 and turbo.boost > 0.8, "turbo lag: %.0f N at 0.1 s, %.0f N once spooled" % [early, full])
	log.clear()  # gear changes vent too
	var lift := 0
	while log.is_empty() and lift < 60:
		turbo.step(1.0 / 120.0, 30.0, 0.0, false, 1.0)
		lift += 1
	check(log.size() == 1 and lift >= 6 and lift <= 12 and turbo.boost < 0.05, "blow-off valve opens %.0f ms after the lift" % (lift * 1000.0 / 120.0))
	for id: String in ["sable", "kaze", "mirage", "t4_18"]:
		var c: Dictionary = Game.cars[id]
		var g := Drivetrain.new(load("res://data/tuning/%s.tres" % c["class"]), c, c.power * 1000.0)
		var ups := []
		g.shifted.connect(func(n: int) -> void: ups.append(n))
		var v := 0.0
		var dead := 0
		while v < c.top:
			v += 0.05
			dead += int(g.step(1.0 / 120.0, v, 1.0, false, 1.0) <= 0.0)
		check(ups == range(2, int(c.gears) + 1), "%s shifts %s in order, first gear to %.0f km/h, %.0f ms per shift" % [id, ups, g.gear_speed(1) * 3.6, dead * 1000.0 / 120.0 / ups.size()])
	# drift states: tap, hold, chain, leave
	var m := DriftControl.new(load("res://data/tuning/tuner.tres"))
	var dt := 1.0 / 120.0
	var run := func(sec: float, angle: float, steer: float, thr: float, brk: float, hand: bool) -> void:
		for i in int(sec / dt):
			m.step(dt, 25.0, angle, steer, thr, brk, hand, true)
	run.call(0.5, 2.0, 0.8, 1.0, 0.0, false)
	check(m.state == DriftControl.State.GRIP, "hard cornering alone does not start a drift")
	run.call(0.15, 2.0, 0.8, 1.0, 1.0, false)
	run.call(0.05, 2.0, 0.8, 1.0, 0.0, false)
	check(m.state == DriftControl.State.ENTRY, "a brake tap on the throttle does")
	run.call(0.5, 25.0, 0.6, 1.0, 0.0, false)
	check(m.state == DriftControl.State.HOLD and m.blend == 1.0, "the slide is held")
	var steps := []
	for i in 40:
		var was := m.blend
		m.step(dt, 25.0, 20.0, 0.0, 0.0, 0.0, false, true)
		steps.append(absf(m.blend - was))
	check(m.state == DriftControl.State.EXIT and steps.max() < 0.04, "lifting leaves it, no step above %.3f in the blend" % steps.max())
	run.call(1.0, 1.0, 0.0, 0.5, 0.0, false)
	check(m.state == DriftControl.State.GRIP and m.blend == 0.0, "and grip comes back")
	completed = true


## Holds one heat level for 75 s against the autopilot, then hides the player and times the escape.
func _police(h: int) -> void:
	seed(h)
	Progression._state.garage["kaze"] = {"installedUpgrades": Progression.fit({"nitro": 3})}
	Game.save.car = "kaze"
	Game.save.difficulty = 1
	Game.save.traffic = false
	var r := Race.new()
	r.autopilot = true
	r.setup("dubai", Race.Kind.CRUISE)
	add_child(r)
	r.countdown = 0.0
	var N := PoliceUnit.State.keys()
	var seen := {}
	var kinds := {}
	var flips := 0
	var changes := 0
	var last := {}
	var held := 0.0
	var lines := {}
	var won := []
	r.dispatch.radio.connect(func(id: StringName, _t: String) -> void: lines[id] = 1)
	r.dispatch.escaped.connect(func(l: int, sec: float) -> void: won.append([l, sec]))
	r.dispatch.unit_added.connect(func(u: PoliceUnit) -> void:
		kinds[u.car.spec_id] = kinds.get(u.car.spec_id, 0) + 1
		seen[N[u.state]] = seen.get(N[u.state], 0) + 1)
	var most := 0
	var closest := INF
	for i in 75 * 120:
		r.heat = h + 0.3
		r.bust = 0.0
		# hold the player to a pace where manoeuvres are possible
		r.me.driver.pace = 0.8
		await get_tree().physics_frame
		held += float(r.player.speed < 6.0) / 120.0
		most = maxi(most, r.dispatch.units.size())
		for u in r.dispatch.units:
			closest = minf(closest, u.car.global_position.distance_to(r.player.global_position))
			var id := u.get_instance_id()
			if last.has(id) and last[id][0] != u.state:
				changes += 1
				seen[N[u.state]] = seen.get(N[u.state], 0) + 1
				# a flip is going straight back to the state it had less than a second before
				if last[id][1] == u.state and i - last[id][2] < 120:
					flips += 1
				last[id] = [u.state, last[id][0], i]
			elif not last.has(id):
				last[id] = [u.state, -1, i]
	print("  heat %d: units %s, most at once %d, closest %.1f m, states %s, %d changes, player stopped %.0f s, radio %s" % [h, kinds, most, closest, seen, changes, held, lines.keys()])
	check(closest < 12.0, "heat %d: units reach the player (%.1f m)" % [h, closest])
	check(flips == 0, "heat %d: no unit flickers between states" % h)
	check(kinds.has(["", "police", "police", "police_suv", "police_suv", "police_tac"][h]), "heat %d sends the right cars" % h)
	if h <= 2:
		check(not seen.has("PIT_MANEUVER") and not seen.has("BOX_IN") and not seen.has("ROADBLOCK"), "heat %d only tails and blocks" % h)
	else:
		check(seen.has("ROADBLOCK") and (seen.has("PIT_MANEUVER") or seen.has("BOX_IN")), "heat %d uses roadblocks and contact manoeuvres" % h)
	# out of sight: jump half a lap ahead and stop
	r.me.driver.queue_free()
	r.me.driver = null
	for u in r.dispatch.units.duplicate():
		if not u.post.is_empty():
			r.dispatch.remove(u)
	r.heat = h + 0.3
	r.player.place(r.track.frame(r.me.s + r.track.length * 0.5, 0.0, 0.2))
	r.me.s = fposmod(r.me.s + r.track.length * 0.5, r.track.length)
	r.player.locked = true
	var need := r.dispatch.escape_time()
	var t := 0.0
	var searching := false
	while won.is_empty() and t < 60.0:
		r.heat = h + 0.3
		await get_tree().physics_frame
		t += 1.0 / 120.0
		searching = searching or r.dispatch.units.any(func(u: PoliceUnit) -> bool: return u.state == PoliceUnit.State.LOST_CONTACT)
	check(not won.is_empty() and searching and r.rep_won > 0, "heat %d: hidden for %.0f s (needs %.0f) loses them, +%d rep" % [h, t, need, r.rep_won])
	completed = true


## Free roam: the street graph is whole, cells stream in ahead of a fast car, and police can hunt through the grid.
func _world(id: String, h: int) -> void:
	seed(4)
	Progression._state.garage["veld"] = {"installedUpgrades": Progression.fit({"nitro": 3})}
	Game.save.car = "veld"
	var r := Race.new()
	r.autopilot = true
	r.setup(id, Race.Kind.ROAM)
	var t0 := Time.get_ticks_msec()
	add_child(r)
	var blocked := 0
	for b: Vector2i in r.world.plan.landmarks:
		# rays down the four streets round each landmark, at bumper and roof height
		var c := WorldPlan.CELL
		for y: float in [0.6, 1.4]:
			for x: float in [-6.0, 0.0, 6.0]:
				for k: Array in [[Vector3(b.x * c - 60, y, b.y * c + x), Vector3(b.x * c + c + 60, y, b.y * c + x)], [Vector3(b.x * c - 60, y, b.y * c + c + x), Vector3(b.x * c + c + 60, y, b.y * c + c + x)],
						[Vector3(b.x * c + x, y, b.y * c - 60), Vector3(b.x * c + x, y, b.y * c + c + 60)], [Vector3(b.x * c + c + x, y, b.y * c - 60), Vector3(b.x * c + c + x, y, b.y * c + c + 60)]]:
					await get_tree().physics_frame
					blocked += int(not r.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(k[0], k[1], 1)).is_empty())
	check(blocked == 0, "%s: no landmark stands in a street (%d rays blocked)" % [id, blocked])
	print("  built in %d ms, %d far instances" % [Time.get_ticks_msec() - t0, r.world.building_count])
	var plan := r.world.plan
	var ids := plan.nav.get_point_ids()
	var home := plan.node_id(-3, 3)
	var cut := 0
	for k in ids:
		cut += int(plan.nav.get_id_path(home, k).is_empty())
	check(cut == 0 and ids.size() > 1500, "%s: all %d crossings can be reached" % [id, ids.size()])
	check(str(plan.detail(2, 1)) == str(WorldPlan.new(id, r.city).detail(2, 1)), "%s: planning a cell twice gives the same cell" % id)
	r.countdown = 0.0
	var top := 0.0
	var travelled := 0.0
	var gaps := 0
	var seen := {}
	var states := {}
	var closest := INF
	var from := r.player.global_position
	for i in 60 * 120:
		r.heat = h + 0.3 if h > 0 else 0.0
		r.bust = 0.0
		await get_tree().physics_frame
		if i % 12 == 0:
			var p := r.player.global_position
			travelled += p.distance_to(from)
			from = p
			top = maxf(top, r.player.speed)
			var c := plan.cell_of(p)
			seen[c] = true
			for x in range(-1, 2):
				for z in range(-1, 2):
					gaps += int(plan.land(c.x + x, c.y + z) and not r.world.cells.has(c + Vector2i(x, z)))
			if r.dispatch:
				for u in r.dispatch.units:
					states[PoliceUnit.State.keys()[u.state]] = 1
					closest = minf(closest, u.car.global_position.distance_to(p))
	print("  %.1f km, top %d km/h, %d cells crossed, %d loaded, slowest cell %.1f ms, police %s closest %.1f m" % [travelled / 1000.0, int(top * 3.6), seen.size(), r.world.cells.size(), r.world.worst_attach, states.keys(), closest])
	check(travelled > (900.0 if h > 0 else 1500.0), "%s: the car gets around (%.1f km)" % [id, travelled / 1000.0])
	check(gaps == 0, "%s: every neighbouring cell was there in time" % id)
	check(r.world.cells.size() <= 81, "%s: old cells are dropped (%d loaded)" % [id, r.world.cells.size()])
	if h > 1:  # one heat 1 cruiser is allowed to lose a hypercar
		check(closest < 15.0, "%s: police find the player through the streets (%.1f m)" % [id, closest])
	completed = true


## Progression rules, repeats and crash safety, on a scratch save.
func _bank() -> void:
	var P: Node = (load("res://scripts/progression.gd") as GDScript).new()
	P.path = "user://test_progression.json"
	for x in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute(P.path + x)
	add_child(P)
	check(P._state.garage.keys() == ["sable"] and P.bank == 0 and P.level() == 1, "a new player owns one tier 1 car")
	check(P.buy_vehicle("t1_01", P.ticket()).code == P.Code.NOT_ENOUGH_CREDITS, "no credits, no car")
	P.earn(5000000, 0, P.ticket())
	check(P.buy_vehicle("mirage", P.ticket()).code == P.Code.REP_TOO_LOW and P.bank == 5000000, "credits do not beat the rep gate")
	check(P.buy_vehicle("police", P.ticket()).code == P.Code.UNKNOWN and P.buy_vehicle("nope", P.ticket()).code == P.Code.UNKNOWN, "hidden and made-up cars cannot be bought")
	var t: String = P.ticket()
	var price: int = Game.cars.t1_01.price
	var a: Dictionary = P.buy_vehicle("t1_01", t, price)
	var b: Dictionary = P.buy_vehicle("t1_01", t, price)
	check(a.ok and a == b and P.bank == 5000000 - price, "a repeated purchase is charged once")
	check(P.buy_vehicle("t1_01", P.ticket()).code == P.Code.ALREADY_OWNED, "a car cannot be bought twice")
	check(P.buy_vehicle("t1_02", P.ticket(), 1).code == P.Code.PRICE_CHANGED, "a stale price is refused")
	check(P.buy_part("mirage", "engine", P.ticket()).code == P.Code.NOT_OWNED, "parts need an owned car")
	for i in 3:
		P.buy_part("sable", "engine", P.ticket())
	check(P.upgrades("sable").engine == 3 and P.buy_part("sable", "engine", P.ticket()).code == P.Code.MAXED, "parts stop at their last stage")
	check(P.buy_part("sable", "ecu", P.ticket()).code == P.Code.REP_TOO_LOW, "the black market wants rep")
	# many threads, one ticket, then many threads with their own
	var before: int = P.bank
	var same: String = P.ticket()
	var threads: Array[Thread] = []
	for i in 8:
		var th := Thread.new()
		th.start(func() -> void:
			P.earn(100, 0, same)
			P.earn(1, 0, P.ticket()))
		threads.append(th)
	for th in threads:
		th.wait_to_finish()
	check(P.bank == before + 108, "eight threads: one shared payout and eight separate ones, nothing lost")
	var rep := 0
	for h in range(1, 6):
		check(P.escape_rep(h, 60) > P.escape_rep(h - 1, 60), "heat %d escape pays %d rep" % [h, P.escape_rep(h, 60)])
	while P.level() < 9:
		P.earn(0, P.escape_rep(4, 90), P.ticket())
		rep += 1
	check(P.buy_vehicle("t3_01", P.ticket()).ok, "tier 3 opens at rep level 9, after %d heat 4 escapes" % rep)
	# reload, then damage the file
	var saved: Dictionary = P._state.duplicate(true)
	check(P._read(P.path) == saved, "the save reads back exactly")
	var text := FileAccess.get_file_as_string(P.path)
	var f := FileAccess.open(P.path, FileAccess.WRITE)
	f.store_string(text.replace("bank\\\":", "bank\\\":9"))
	f.close()
	check(text != FileAccess.get_file_as_string(P.path) and P._read(P.path).is_empty() and not P._read(P.path + ".bak").is_empty(), "an edited save is rejected and the backup still loads")
	P.path = "user://missing_folder/x.json"
	var keep: int = P.bank
	check(P.earn(999, 0, P.ticket()).code == P.Code.SAVE_FAILED and P.bank == keep, "if the disk fails, nothing is granted")
	print("  record: ", JSON.stringify(P.vehicle("sable")))
	for x in ["", ".bak", ".tmp"]:
		DirAccess.remove_absolute("user://test_progression.json" + x)
	completed = true


func _race(id: String, laps: int) -> void:
	seed(5)
	Game.save.difficulty = 2
	Game.save.police = false  # a bust would end the race; the police have their own tests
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
	var fastest := 0.0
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
			fastest = maxf(fastest, e.car.linear_velocity.length() / e.car.top_speed())
			worst_lat = maxf(worst_lat, absf(e.lat))
			if e.car.airborne:
				air += 1.0 / 120.0
		top = maxf(top, r.player.speed)
	check(not done.is_empty() and done[0].how == "FINISHED", "%s: autopilot finished %d lap(s) in %.1f s" % [id, laps, done[0].time if done else -1.0])
	check(fastest < 1.3, "%s: nobody is ever flung (%.2f x top speed at most)" % [id, fastest])
	check(resets <= 3, "%s: %d resets" % [id, resets])
	check(top > r.player.spec.top * 0.6, "%s: top speed %.0f km/h, widest %.1f m, air %.1f s, kudos %d, cops %d, heat %.1f" % [id, top * 3.6, worst_lat, air, r.kudos, r.cops.size(), r.heat])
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
	for tab in 4:
		await _tap(KEY_E)
	await _tap(KEY_DOWN)
	var before: String = Game.save.city
	await _tap(KEY_RIGHT)
	check(Game.save.city != before, "right arrow changes city (%s)" % Game.save.city)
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
	check(r.state == Race.State.RUN and r.player.speed > 9.0, "W accelerates after GO (%.0f km/h)" % (r.player.speed * 3.6))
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
	var cash: int = Progression.bank
	r.finish("FINISHED")
	await _frames(300)
	check(m.overlay != null and Progression.bank > cash, "results show and pay out $%d" % (Progression.bank - cash))
	await _tap(KEY_ENTER)
	await _frames(20)
	check(m.race != null and m.race != r and m.race.state == Race.State.GRID, "race again restarts")
	m.open_menu()
	await _frames(5)
	check(m.menu != null and m.race == null, "back to the garage")
	completed = true
