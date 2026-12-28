class_name Race
extends Node3D
## One event: builds the city, spawns cars, runs the rules and scoring.

signal finished(result: Dictionary)
signal popup(text: String, points: int)
signal message(text: String, hold: float)

enum Kind { CIRCUIT, TIME_ATTACK, CRUISE }
enum State { GRID, RUN, DONE }

const RIVALS := 5
const NAMES := ["ZOLA", "HIRO", "VIPER", "SADE", "LINDIWE", "MACK", "JIN", "AMARA"]
const PRIZE := [6000, 4000, 2800, 1800, 1200, 800]

var city_id := "lagos"
var kind := Kind.CIRCUIT
var laps := 3
var autopilot := false
var track: Track
var city: Dictionary
var builder: CityBuilder
var rig: EnvironmentRig
var player: Vehicle
var camera: ChaseCamera
var racers: Array[Dictionary] = []
var cops: Array[Dictionary] = []
var traffic: Array[TrafficCar] = []
var me: Dictionary
var state := State.GRID
var clock := 0.0
var countdown := 4.0
var kudos := 0  ## banked
var chain := 0.0  ## unbanked
var multiplier := 1
var heat := 0.0
var bust := 0.0
var wrong_way := 0.0

var _chain_hold := 0.0
var _clean := true
var _near := {}
var _air := 0.0
var _last_beep := 5
var _checked := 0.0
var _rain: GPUParticles3D
var _rng := RandomNumberGenerator.new()


func setup(id: String, k := Kind.CIRCUIT) -> void:
	city_id = id
	kind = k


func _ready() -> void:
	_rng.randomize()
	city = Game.cities[city_id]
	laps = int(city.laps) if kind != Kind.CRUISE else 9999
	track = Track.from_points(city.points)
	rig = EnvironmentRig.new()
	add_child(rig)
	rig.setup(city_id, city)
	builder = CityBuilder.new()
	add_child(builder)
	builder.build(city_id, city, track)
	apply_quality()
	_spawn()
	_weather()
	camera = ChaseCamera.new()
	add_child(camera)
	camera.follow(player)
	camera.shot = true
	camera.current = true


func apply_quality() -> void:
	var r: int = Game.save.reflect
	rig.apply(Game.save.quality, r as EnvironmentRig.Reflect)
	builder.show_probes(r == EnvironmentRig.Reflect.PROBES or r == EnvironmentRig.Reflect.HYBRID)


func _wet_grip() -> float:
	return 1.0 - 0.16 * float(city.wetness)


func _make(id: String, colour: Color, nm: String, ups := {}, is_player := false) -> Dictionary:
	var v := Vehicle.new()
	v.is_player = is_player
	v.setup(id, colour, ups)
	v.weather_grip = _wet_grip()
	add_child(v)
	var glow := Color(0, 0, 0, 0)
	if is_player:
		glow = Color(Game.GLOWS[Game.save.glow])
	elif id != "police" and _rng.randf() < 0.6:
		glow = Color(Game.GLOWS[_rng.randi_range(1, Game.GLOWS.size() - 1)])
	v.visual.equip(clampf(float(city.night) + 0.35 * float(city.rain), 0.0, 1.0), is_player, glow)
	v.visual.paint_mat.set_shader_parameter("rain", city.rain)
	return {"car": v, "name": nm, "s": 0.0, "lat": 0.0, "dist": 0.0, "lap": 0, "lap_start": 0.0, "best": INF, "done": 0.0, "driver": null, "place": 1}


func _spawn() -> void:
	var rivals := RIVALS if kind == Kind.CIRCUIT else 0
	var ids: Array = Game.cars.keys().filter(func(k: String) -> bool: return not Game.cars[k].get("hidden", false))
	var names := NAMES.duplicate()
	names.shuffle()
	for i in rivals + 1:
		var is_me := i == rivals
		var e: Dictionary
		if is_me:
			e = _make(Game.save.car, Color(Game.PAINTS[Game.save.paint]), "YOU", Game.upgrades_for(Game.save.car), true)
			player = e.car
			me = e
		else:
			e = _make(ids[_rng.randi() % ids.size()], Color(Game.PAINTS[_rng.randi() % Game.PAINTS.size()]), names[i], {"engine": Game.save.difficulty})
			var d := Driver.new(e.car, track, [0.86, 0.95, 1.03][Game.save.difficulty] - 0.022 * i + 0.03)
			e.driver = d
			e.car.add_child(d)
		var back := Game.START_LINE - 7.0 - 7.5 * i
		e.car.place(track.frame(back, -2.9 if i % 2 == 0 else 2.9, 0.12))
		e.s = back
		e.dist = back - Game.START_LINE
		racers.append(e)
	if autopilot:
		me.driver = Driver.new(player, track, 1.0)
		player.add_child(me.driver)
	player.hit.connect(_on_hit)
	if Game.save.traffic and kind != Kind.TIME_ATTACK:
		var side := -1.0 if city.drive_left else 1.0
		var n := 10
		for i in n:
			var t := TrafficCar.new()
			add_child(t)
			var way := 1.0 if i % 2 == 0 else -1.0
			t.setup(track, Game.START_LINE + 260.0 + i * (track.length - 320.0) / n, side * way * _rng.randf_range(4.8, 5.6), way, Color(city.traffic[_rng.randi() % city.traffic.size()]))
			traffic.append(t)
	_share()


func _share() -> void:
	var all: Array = []
	for e in racers + cops:
		all.append(e.car)
	all.append_array(traffic)
	for e in racers + cops:
		if e.driver:
			e.driver.others = all


func _weather() -> void:
	if city.rain <= 0.0:
		return
	_rain = GPUParticles3D.new()
	_rain.amount = int(5000 * city.rain)
	_rain.lifetime = 0.8
	_rain.local_coords = false
	_rain.visibility_aabb = AABB(Vector3(-40, -30, -40), Vector3(80, 60, 80))
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(20, 1, 20)
	m.direction = Vector3(0.06, -1, 0)
	m.spread = 1.5
	m.initial_velocity_min = 20.0
	m.initial_velocity_max = 25.0
	m.gravity = Vector3.ZERO
	_rain.process_material = m
	var q := QuadMesh.new()
	q.size = Vector2(0.010, 0.62)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.75, 0.82, 0.95, 0.20)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	q.material = mat
	_rain.draw_pass_1 = q
	add_child(_rain)
	var a := AudioStreamPlayer.new()
	a.stream = Game.loop_sound("rain")
	a.volume_db = linear_to_db(city.rain * 0.22)
	a.bus = "SFX"
	a.autoplay = true
	add_child(a)


func _process(_dt: float) -> void:
	if _rain and camera:
		_rain.global_position = camera.global_position + Vector3(0, 13, 0) + player.linear_velocity * 0.45


func _physics_process(dt: float) -> void:
	if state == State.GRID:
		countdown -= dt
		if countdown < 3.0:
			camera.shot = false
		var n := ceili(countdown)
		if n < _last_beep and n > 0 and n <= 3:
			message.emit(str(n), 0.8)
			Game.play("beep", -6.0)
		_last_beep = n
		if countdown <= 0.0:
			state = State.RUN
			message.emit("GO", 0.9)
			Game.play("go", -5.0)
			for e in racers:
				e.car.locked = false
		if autopilot:
			return
		_read_input(dt)
		return
	if not autopilot:
		_read_input(dt)
	clock += dt
	for e in racers:
		_advance(e)
	_rank(dt)
	if state == State.RUN:
		_score(dt)
		_draft(dt)
		_police(dt)
		_recover(dt)
	_recycle_traffic()


func _read_input(_dt: float) -> void:
	if state == State.DONE:
		player.throttle = 0.0
		player.brake = 0.6
		player.steer = 0.0
		player.nitro_on = false
		return
	player.throttle = Input.get_action_strength("gas")
	player.brake = Input.get_action_strength("stop")
	player.steer = Input.get_axis("left", "right")
	player.handbrake = Input.is_action_pressed("drift")
	player.nitro_on = Input.is_action_pressed("nitro")
	if Input.is_action_just_pressed("camera"):
		camera.cycle()
	if Input.is_action_just_pressed("reset") and state == State.RUN:
		respawn(me)


## Unwrapped distance: going backwards over the line cannot earn a lap.
func _advance(e: Dictionary) -> void:
	var q := track.project(e.car.global_position, e.s)
	var d := q.x - float(e.s)
	if d > track.length * 0.5:
		d -= track.length
	elif d < -track.length * 0.5:
		d += track.length
	e.s = q.x
	e.lat = q.y
	e.dist += d
	if e.done > 0.0:
		return
	if e.dist >= track.length * (e.lap + 1):
		e.lap += 1
		var t: float = clock - e.lap_start
		e.lap_start = clock
		e.best = minf(e.best, t)
		if is_same(e, me):
			_lap_done(t)
		if e.lap >= laps:
			e.done = clock
			if is_same(e, me):
				finish("FINISHED")


func _lap_done(t: float) -> void:
	var key := "%s/%d" % [city_id, kind]
	var record: bool = not Game.save.best.has(key) or t < Game.save.best[key]
	if record and not autopilot:
		Game.save.best[key] = t
		Game.store()
	if me.lap < laps:
		message.emit("%s%s" % ["RECORD  " if record else "LAP  ", Game.clock(t)], 2.0)
	if _clean:
		award("CLEAN LAP", 1500)
	_clean = true


func _rank(_dt: float) -> void:
	var order := racers.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.done > 0.0 or b.done > 0.0:
			return a.done > 0.0 and (b.done == 0.0 or a.done < b.done)
		return a.dist > b.dist)
	for i in order.size():
		order[i].place = i + 1
	for e in racers:
		if e.driver and not is_same(e, me):
			# light rubber band: rivals ease off when far ahead and push when dropped
			var gap: float = e.dist - me.dist
			e.driver.pace = clampf(1.0 - gap / 2600.0, 0.92, 1.07)
			if e.done > 0.0:
				e.driver.pace = 0.6


# --- style, slipstream ------------------------------------------------------

func award(what: String, points: int) -> void:
	chain += points
	multiplier = mini(multiplier + 1, 8)
	_chain_hold = 2.6
	player.add_nitro(points / 5000.0)
	popup.emit(what, points)


func _bank() -> void:
	if chain > 0.0:
		kudos += int(chain * multiplier)
	chain = 0.0
	multiplier = 1


func _score(dt: float) -> void:
	var v := absf(player.speed)
	if player.drifting and player.skid > 0.2:
		var g := absf(player.drift_angle) * v * dt * 0.62
		chain += g
		_chain_hold = 1.6
		player.add_nitro(g / 5200.0)
	if player.airborne:
		_air += dt
	else:
		if _air > 0.55:
			award("AIR", int(_air * 900.0))
		_air = 0.0
	for t in traffic:
		var d := t.global_position.distance_to(player.global_position)
		var k := t.get_instance_id()
		if not t.struck and v > 24.0 and d < 3.9:
			_near[k] = true
		elif _near.has(k) and d > 6.5:
			_near.erase(k)
			if not t.struck:
				award("NEAR MISS", 250)
	for e in racers:
		if is_same(e, me):
			continue
		var ahead: bool = e.dist > me.dist
		if e.has("was_ahead") and e.was_ahead and not ahead and clock > 6.0:
			award("OVERTAKE", 400)
		e.was_ahead = ahead
	_chain_hold -= dt
	if _chain_hold <= 0.0:
		_bank()
	var facing := -player.global_basis.z.dot(track.dir(me.s))
	wrong_way = wrong_way + dt if facing < -0.4 and v > 5.0 else 0.0


func _draft(dt: float) -> void:
	for e in racers + cops:
		var c: Vehicle = e.car
		var want := 0.0
		if c.speed > 26.0:
			for o in racers:
				if o.car == c:
					continue
				var l := c.to_local(o.car.global_position)
				if l.z < -4.0 and l.z > -26.0 and absf(l.x) < 1.7 and o.car.speed > 22.0:
					want = 1.0
		c.drafting = move_toward(c.drafting, want, dt * (0.7 if want > 0.0 else 1.6))
	if player.drafting > 0.6:
		player.add_nitro(dt * 0.10)


func _on_hit(impulse: float, other: Node) -> void:
	if other.name == "Floor":
		return
	if other is TrafficCar and not other.struck:
		other.strike(player)
		heat = minf(heat + 0.55, 5.0)
		impulse = maxf(impulse, 12.0)
	if impulse > 7.0:
		Game.play("crash", clampf(linear_to_db(impulse / 60.0), -24.0, -4.0), randf_range(0.85, 1.15))
		if impulse > 14.0:
			_clean = false
			if chain > 300.0:
				popup.emit("CHAIN LOST", 0)
			chain = 0.0
			multiplier = 1


# --- police -----------------------------------------------------------------

func _police(dt: float) -> void:
	if not Game.save.police or kind == Kind.TIME_ATTACK:
		return
	if absf(player.speed) > 45.0:
		heat = minf(heat + dt * 0.022, 5.0)
	var want := int(heat) if clock > 14.0 else 0
	if cops.size() < mini(want, 3):
		_add_cop()
	var near := false
	for i in range(cops.size() - 1, -1, -1):
		var c := cops[i]
		_advance(c)
		var d: float = c.car.global_position.distance_to(player.global_position)
		near = near or d < 9.0
		if d > 330.0 or c.car.upside_down():
			c.car.queue_free()
			cops.remove_at(i)
			heat = maxf(heat - 0.8, 0.0)
			award("LOST A TAIL", 800)
			_share()
	if near and absf(player.speed) < 4.0:
		bust += dt / 3.2
		if bust >= 1.0:
			finish("BUSTED")
	else:
		bust = maxf(bust - dt * 0.8, 0.0)


func _add_cop() -> void:
	var c := _make("police", Color("#0b0d12"), "POLICE")
	var s := fposmod(me.s - 75.0 - 18.0 * cops.size(), track.length)
	for e in racers:
		if absf(fposmod(e.s - s + 20.0, track.length) - 20.0) < 10.0:
			s = fposmod(s - 22.0, track.length)
	c.car.place(track.frame(s, 0.0, 0.15), track.dir(s) * minf(absf(player.speed) + 6.0, 50.0))
	c.car.locked = false
	c.s = s
	var d := Driver.new(c.car, track, 1.0)
	d.mode = Driver.Mode.PURSUE
	d.target = player
	d.progress = s
	c.driver = d
	c.car.add_child(d)
	cops.append(c)
	_share()
	message.emit("POLICE", 1.6)


# --- housekeeping -----------------------------------------------------------

func respawn(e: Dictionary) -> void:
	e.car.place(track.frame(e.s, clampf(e.lat, -5.0, 5.0), 0.25), track.dir(e.s) * 8.0)
	e.stuck = 0.0


func _recover(dt: float) -> void:
	for e in racers + cops:
		var c: Vehicle = e.car
		var lost: bool = c.global_position.y < track.at(e.s).y - 3.0 or absf(e.lat) > Track.CURB + 1.5
		var stopped: bool = absf(c.speed) < 1.2 and (not is_same(e, me) or autopilot)
		e.stuck = e.get("stuck", 0.0) + dt if stopped or c.upside_down() else 0.0
		if lost or e.stuck > (2.2 if c.upside_down() else 5.0):
			respawn(e)


func _recycle_traffic() -> void:
	for t in traffic:
		if t.stale() and t.global_position.distance_to(player.global_position) > 90.0:
			t.recycle(fposmod(me.s + 420.0 + _rng.randf() * 500.0, track.length))
		elif not t.struck:
			for e in racers + cops:
				if not is_same(e, me) and t.global_position.distance_squared_to(e.car.global_position) < 13.0:
					t.strike(e.car)
					break


func finish(how: String) -> void:
	if state == State.DONE:
		return
	state = State.DONE
	_bank()
	camera.shot = true
	var prize := 0
	if how == "FINISHED":
		if kind == Kind.CIRCUIT:
			prize = PRIZE[mini(me.place - 1, PRIZE.size() - 1)]
		else:
			prize = 1500
	else:
		kudos /= 2
	var cash := prize + kudos / 10
	if not autopilot:
		Game.save.cash += cash
		Game.save.rep += kudos
		Game.store()
	finished.emit({"how": how, "place": me.place, "time": clock, "best": me.best, "kudos": kudos, "cash": cash, "prize": prize})
