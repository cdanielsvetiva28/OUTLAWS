class_name Race
extends Node3D
## One event: builds the city, spawns cars, runs the rules and scoring.

signal finished(result: Dictionary)
signal popup(text: String, points: int)
signal message(text: String, hold: float)

enum Kind { CIRCUIT, TIME_ATTACK, CRUISE, ROAM }
enum State { GRID, RUN, DONE }

const RIVALS := 5
const NAMES := ["ZOLA", "HIRO", "VIPER", "SADE", "LINDIWE", "MACK", "JIN", "AMARA"]

var city_id := "lagos"
var kind := Kind.CIRCUIT
var laps := 3
var autopilot := false
var track: Track
var city: Dictionary
var builder: CityBuilder
var world: OpenWorld  ## the builder again in free roam, else null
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
var dispatch: PoliceDispatch
var zones: Array[Dictionary] = []
var traps: Array[Dictionary] = []
var wrong_way := 0.0

var _chain_hold := 0.0
var _clean := true
var earned := 0  ## credits already paid out during this event: drift zones and speed traps
var rep_won := 0
var _ticket := Progression.ticket()  # one payout per event, however often the finish fires
var _near := {}
var _air := 0.0
var _last_beep := 5
var _checked := 0.0
var _rain: GPUParticles3D
var _rng := RandomNumberGenerator.new()
var _mirror: PlanarMirror
var _voice := AudioStreamPlayer.new()
var _blur: MotionBlur
var _rays: RayLight


func setup(id: String, k := Kind.CIRCUIT) -> void:
	city_id = id
	kind = k


func _ready() -> void:
	_voice.bus = "SFX"
	_voice.volume_db = -5.0
	add_child(_voice)
	_rng.randomize()
	city = Game.cities[city_id]
	laps = int(city.laps) if kind < Kind.CRUISE else 9999
	rig = EnvironmentRig.new()
	add_child(rig)
	rig.setup(city_id, city)
	if kind == Kind.ROAM:
		world = OpenWorld.new()
		builder = world
		rig.env.fog_density *= 0.12  # the skyline has to read from across the map
	else:
		track = Track.from_points(city.points)
		builder = CityBuilder.new()
	add_child(builder)
	builder.build(city_id, city, track)
	if world:
		if autopilot:
			track = Track.from_points(_tour())
		world.preload_around(world.start().origin)
	_spawn()
	if world:
		world.focus = player
		_world_features()
	else:
		_find_features()
	if Game.save.police and kind != Kind.TIME_ATTACK:
		dispatch = PoliceDispatch.new(self)
		add_child(dispatch)
		dispatch.radio.connect(_on_radio)
		dispatch.escaped.connect(_on_escape)
	_weather()
	camera = ChaseCamera.new()
	add_child(camera)
	if world:
		camera.reach = OpenWorld.FAR + 1000.0
	camera.follow(player)
	camera.shot = true
	camera.current = true
	if RenderingServer.get_rendering_device() and float(city.puddles) > 0.0:
		add_child(WaterSim.new(self))
	apply_quality()


func apply_quality() -> void:
	var r: int = Game.save.reflect
	rig.apply(Game.save.quality, r as EnvironmentRig.Reflect)
	builder.show_probes(r == EnvironmentRig.Reflect.PROBES or r >= EnvironmentRig.Reflect.HYBRID)
	if RenderingServer.get_rendering_device() == null:
		return
	var planar := r == EnvironmentRig.Reflect.PLANAR
	if planar and _mirror == null:
		_mirror = PlanarMirror.new()
		add_child(_mirror)
		_mirror.setup(rig.env)
		_mirror.apply_to(builder.road_material)
	elif not planar and _mirror:
		_mirror.apply_to(builder.road_material, false)
		_mirror.queue_free()
		_mirror = null
	var fx: Array[CompositorEffect] = []
	_rays = null
	if Game.save.raytrace and world == null and RayLight.supported():
		_rays = RayLight.new(builder.ray_triangles())
		_rays.sun_dir = rig.sun.global_basis.z
		_rays.sun_energy = city.sun_energy
		_rays.sun_color = rig.sun.light_color
		_rays.night = city.night
		fx.append(_rays)
	if Game.save.motion_blur:
		fx.append(MotionBlur.new())
	var comp := Compositor.new()
	comp.compositor_effects = fx
	camera.compositor = comp


func _wet_grip() -> float:
	return 1.0 - 0.16 * float(city.wetness)


func make_car(id: String, colour: Color, nm: String, ups := {}, is_player := false) -> Dictionary:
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
	v.visual.equip(clampf(float(city.night) + 0.35 * float(city.rain), 0.0, 1.0), is_player, glow, float(city.wetness) * clampf(float(city.puddles) * 2.4, 0.0, 1.0))
	v.visual.paint_mat.set_shader_parameter("rain", city.rain)
	return {"car": v, "name": nm, "s": 0.0, "lat": 0.0, "dist": 0.0, "lap": 0, "lap_start": 0.0, "best": INF, "done": 0.0, "driver": null, "place": 1}


func _spawn() -> void:
	var rivals := RIVALS if kind == Kind.CIRCUIT else 0
	# rivals come from around the player's own pace, so a starter car never lines up against a hypercar
	var my_top: float = Game.cars[Game.save.car].top
	var ids: Array = Game.cars.keys().filter(func(k: String) -> bool: return Game.cars[k].tier > 0)
	ids.sort_custom(func(a: String, b: String) -> bool: return absf(Game.cars[a].top - my_top) < absf(Game.cars[b].top - my_top))
	ids = ids.slice(0, 14)
	var names := NAMES.duplicate()
	names.shuffle()
	for i in rivals + 1:
		var is_me := i == rivals
		var e: Dictionary
		if is_me:
			e = make_car(Game.save.car, Color(Game.PAINTS[Game.save.paint]), "YOU", Progression.upgrades(Game.save.car), true)
			player = e.car
			me = e
		else:
			e = make_car(ids[_rng.randi() % ids.size()], Color(Game.PAINTS[_rng.randi() % Game.PAINTS.size()]), names[i], {"engine": Game.save.difficulty, "tyres": Game.save.difficulty})
			var d := Driver.new(e.car, track, [0.86, 0.95, 1.03][Game.save.difficulty] - 0.022 * i + 0.03)
			e.driver = d
			e.car.add_child(d)
		var back := Game.START_LINE - 7.0 - 7.5 * i
		if world:
			e.car.place(world.start())
		else:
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
		var n := 14 if world else 10
		for i in n:
			var t := TrafficCar.new()
			add_child(t)
			var way := 1.0 if i % 2 == 0 else -1.0
			if world:
				var loop := _loop()
				t.setup(loop, _hidden_spot(loop), side * _rng.randf_range(4.6, 5.2), 1.0, Color(city.traffic[_rng.randi() % city.traffic.size()]))
				traffic.append(t)
				continue
			t.setup(track, Game.START_LINE + 260.0 + i * (track.length - 320.0) / n, side * way * _rng.randf_range(4.8, 5.6), way, Color(city.traffic[_rng.randi() % city.traffic.size()]))
			traffic.append(t)
	share_cars()


func share_cars() -> void:
	var all: Array = []
	for e in racers + cops:
		all.append(e.car)
	all.append_array(traffic)
	for e in racers + cops:
		if e.driver is Driver:
			e.driver.others = all


func _on_radio(id: StringName, _text: String) -> void:
	var p := "res://assets/audio/radio/%s.wav" % id
	if ResourceLoader.exists(p):
		_voice.stream = load(p)
		_voice.play()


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
	if _mirror and player:
		var f := Transform3D() if world else track.frame(me.s)
		_mirror.plane_point = f.origin + Vector3.UP * 0.06
		_mirror.plane_normal = f.basis.y
	if _rays:
		var boxes: Array[Transform3D] = []
		var all: Array = []
		all.append_array(traffic)
		for e in racers + cops:
			all.append(e.car)
		for c: Node3D in all:
			# a little smaller than the body, so the paint does not shadow itself
			boxes.append(c.get_global_transform_interpolated() * Transform3D(Basis.from_scale(Vector3(1.5, 0.65, 3.9)), Vector3(0, 0.28, 0)))
		_rays.set_cars(boxes)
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
		_features(dt)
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
	if world:
		return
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
	if world:
		return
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
		_heat_up(0.55)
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
	if dispatch == null:
		return
	if not dispatch.standing_down:
		if absf(player.speed) > 45.0:
			_heat_up(dt * 0.022)
		elif heat >= 1.0 and dispatch.unseen < 0.5:
			_heat_up(dt * 0.010)  # simply staying in the chase raises it too
	var near := false
	for c in cops:
		_advance(c)
		near = near or c.car.global_position.distance_to(player.global_position) < 9.0
	if near and absf(player.speed) < 4.0:
		bust += dt / 3.2
		if bust >= 1.0:
			dispatch.say(&"busted", "Suspect is in custody.", true)
			finish("BUSTED")
	else:
		bust = maxf(bust - dt * 0.8, 0.0)


func _heat_up(x: float) -> void:
	heat = minf(heat + x * (0.6 if player.upgrades.plates > 0 else 1.0), 5.9)


func _on_escape(level: int, seconds: float) -> void:
	var rep := Progression.escape_rep(level, int(seconds))
	rep_won += rep
	if not autopilot:
		Progression.earn(0, rep, Progression.ticket())
	message.emit("ESCAPED   +%d REP" % rep, 2.6)


## Navigation for a police unit starting at a point.
func make_nav(at: Vector3) -> Nav:
	if world:
		return RoadNav.new(world.plan)
	return Nav.TrackNav.new(track, track.project(at).x)


## Where the next unit enters: [transform, velocity], behind the player and clear of other cars.
func police_entry(n: int) -> Array:
	if world:
		var way := player.linear_velocity.normalized() if player.speed > 5.0 else -player.global_basis.z
		var p := player.global_position
		if player.speed > 32.0 and n % 2 == 1:
			# too quick to run down: head them off from the street ahead
			var g := world.plan.snap(p + way * 300.0, way, _rng.randf_range(-4.0, 4.0))
			return [g, -g.basis.z * 14.0]
		var f := world.plan.snap(p - way * (100.0 + 22.0 * n), way)
		if f.origin.distance_to(p) < 45.0:
			f = world.plan.snap(p - way * 204.0, way)
		return [f, -f.basis.z * (minf(absf(player.speed) + 4.0, 34.0) if -f.basis.z.dot(way) > 0.9 else 8.0)]
	var s := fposmod(me.s - 75.0 - 18.0 * n, track.length)
	for e in racers + cops:
		if absf(fposmod(e.s - s + 20.0, track.length) - 20.0) < 10.0:
			s = fposmod(s - 22.0, track.length)
	return [track.frame(s, 0.0, 0.15), track.dir(s) * minf(absf(player.speed) + 6.0, 50.0)]


## Places across the road ahead for a roadblock of `n` slots; the last one stays open.
func block_spots(ahead: float, n: int) -> Array:
	var lanes := [-5.2, 0.0, 5.2] if n >= 3 else [-4.2, 4.2]
	lanes.shuffle()
	if world:
		# halfway along the street the player is on, if that street goes on that far
		var c := WorldPlan.CELL
		var v := player.linear_velocity
		var ax := Vector3(signf(v.x), 0, 0) if absf(v.x) > absf(v.z) else Vector3(0, 0, signf(v.z))
		var p := player.global_position + ax * ahead
		var mid := Vector3((floorf(p.x / c) + 0.5) * c, 0.12, roundf(p.z / c) * c) if ax.x != 0.0 else Vector3(roundf(p.x / c) * c, 0.12, (floorf(p.z / c) + 0.5) * c)
		if not world.plan.road(floori(mid.x / c), floori(mid.z / c), 0 if ax.x != 0.0 else 1) or mid.distance_to(player.global_position) < 120.0:
			return []
		var f := Transform3D(Basis.looking_at(ax), mid)
		return lanes.map(func(x: float) -> Dictionary: return {"at": f * Transform3D(Basis(), Vector3(x, 0, 0)), "offset": x})
	var s := fposmod(me.s + ahead, track.length)
	# on a straight, or there is no fair way through
	var tries := 0
	while track.speed[int(s / track.step) % track.count] < 42.0:
		s = fposmod(s + 20.0, track.length)
		tries += 1
		if tries > 12:
			return []
	return lanes.map(func(x: float) -> Dictionary: return {"at": track.frame(s, x, 0.12), "offset": x})


# --- drift zones and speed traps ----------------------------------------------

## Picked from the circuit's own shape: the two twistiest stretches and the two fastest points.
func _find_features() -> void:
	var win := int(150.0 / track.step)
	var bend := []
	for i in track.count:
		var sum := 0.0
		for k in range(0, win, 3):
			sum += absf(track.line_curvature(i + k))
		bend.append([sum, i * track.step])
	bend.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var far := func(s: float, list: Array, gap: float) -> bool:
		return list.all(func(o: Dictionary) -> bool: return absf(fposmod(s - o.s + track.length * 0.5, track.length) - track.length * 0.5) > gap)
	for b: Array in bend:
		if zones.size() < 2 and far.call(b[1], zones, 500.0) and b[1] > Game.START_LINE + 60.0 and b[1] < track.length - 180.0:
			zones.append({"s": b[1], "end": b[1] + 150.0, "points": 0.0, "lap": -1})
	bend.reverse()
	for b: Array in bend:
		var mid: float = fposmod(b[1] + 130.0, track.length)
		if traps.size() < 2 and far.call(mid, traps, 700.0) and far.call(mid, zones, 200.0) and absf(mid - Game.START_LINE) > 150.0:
			traps.append({"s": mid, "target": 170, "lap": -1, "was": 0.0})


func _features(dt: float) -> void:
	if world:
		_world_watch(dt)
		return
	var s: float = me.s
	for z in zones:
		var inside: bool = s > z.s and s < z.end
		if inside and player.drifting and absf(player.speed) > 9.0:
			z.points += absf(player.drift_angle) * absf(player.speed) * dt * 0.62
		elif not inside and z.points > 0.0:
			var pay := Progression.drift_pay(int(z.points))
			if pay > 0 and z.lap != me.lap:
				z.lap = me.lap
				_pay(pay, "DRIFT ZONE")
			z.points = 0.0
	for t in traps:
		var off := fposmod(s - t.s + track.length * 0.5, track.length) - track.length * 0.5
		if t.was < 0.0 and off >= 0.0 and off < 20.0 and t.lap != me.lap:
			t.lap = me.lap
			var kmh := int(player.speed * 3.6)
			var pay := Progression.trap_pay(kmh, t.target)
			_heat_up(0.12 if kmh > t.target else 0.0)
			if pay > 0:
				_pay(pay, "SPEED TRAP %d KM/H" % kmh)
			else:
				message.emit("%d KM/H   NEED %d" % [kmh, t.target], 1.4)
		t.was = off


## Open world: drift zones are arterial crossings, speed traps stand halfway along arterial streets.
func _world_features() -> void:
	var plan := world.plan
	var rng := RandomNumberGenerator.new()
	rng.seed = plan.rseed
	while zones.size() < 16:
		var c := Vector2i(rng.randi_range(-7, 5) * 3, rng.randi_range(-7, 7) * 3)
		if plan.land(c.x, c.y) and zones.all(func(z: Dictionary) -> bool: return z.cell != c):
			zones.append({"cell": c, "at": Vector3(c.x, 0, c.y) * WorldPlan.CELL, "points": 0.0, "last": -999.0})
	while traps.size() < 20:
		var axis := rng.randi() % 2
		var i := rng.randi_range(-22, 16)
		var j := rng.randi_range(-22, 22)
		if axis == 0:
			j = roundi(j / 3.0) * 3
		else:
			i = roundi(i / 3.0) * 3
		var at := Vector3(i + (0.5 if axis == 0 else 0.0), 0, j + (0.5 if axis == 1 else 0.0)) * WorldPlan.CELL
		if plan.road(i, j, axis) and traps.all(func(t: Dictionary) -> bool: return t.at.distance_to(at) > 600.0):
			traps.append({"at": at, "ax": Vector3.RIGHT if axis == 0 else Vector3.BACK, "target": 160 + 10 * rng.randi_range(0, 6), "was": 0.0, "last": -999.0})
	for t in traps:
		_posts(t.at, t.ax.cross(Vector3.UP), Color("#7dff6a"))
	for z in zones:
		for k: Vector3 in [Vector3(1, 0, 1), Vector3(1, 0, -1)]:
			_posts(z.at, k.normalized() * 1.9, Color("#b26bff"))


## A pair of lit posts either side of the road.
func _posts(at: Vector3, across: Vector3, col: Color) -> void:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = 3.0
	var b := BoxMesh.new()
	b.size = Vector3(0.16, 3.4, 0.16)
	b.material = m
	for s: float in [-1.0, 1.0]:
		var mi := MeshInstance3D.new()
		mi.mesh = b
		mi.position = at + across * s * 8.7 + Vector3.UP * 1.8
		mi.visibility_range_end = 900.0
		add_child(mi)


func _world_watch(dt: float) -> void:
	var p := player.global_position
	for z in zones:
		var inside: bool = p.distance_to(z.at) < 48.0
		if inside and player.drifting and absf(player.speed) > 9.0:
			z.points += absf(player.drift_angle) * absf(player.speed) * dt * 0.62
		elif not inside and z.points > 0.0:
			var pay := Progression.drift_pay(int(z.points))
			if pay > 0 and clock - z.last > 60.0:
				z.last = clock
				_pay(pay, "DRIFT ZONE")
			z.points = 0.0
	for t in traps:
		var d: Vector3 = p - t.at
		var off: float = d.dot(t.ax)
		if d.length() < 25.0 and off * t.was < 0.0 and clock - t.last > 20.0:
			t.last = clock
			var kmh := int(player.speed * 3.6)
			var pay := Progression.trap_pay(kmh, t.target)
			_heat_up(0.25 if kmh > t.target else 0.0)
			if pay > 0:
				_pay(pay, "SPEED TRAP %d KM/H" % kmh)
			else:
				message.emit("%d KM/H   NEED %d" % [kmh, t.target], 1.4)
		t.was = off if d.length() < 25.0 else 0.0


## A lap through downtown and along the arterials towards the coast, for tests and demos.
func _tour() -> Array:
	var c := WorldPlan.CELL
	return [[-3, 9], [-3, -6], [9, -6], [9, 9]].map(func(n: Array) -> Array: return [n[0] * c, n[1] * c, 16.0, 0.0])


## A lap round one city block near the player, for a civilian car.
func _loop() -> Track:
	var plan := world.plan
	var c := plan.cell_of(player.global_position)
	var at := c
	for _try in 40:
		var b := c + Vector2i(_rng.randi_range(-3, 2), _rng.randi_range(-3, 2))
		if plan.road(b.x, b.y, 0) and plan.road(b.x, b.y + 1, 0) and plan.road(b.x, b.y, 1) and plan.road(b.x + 1, b.y, 1):
			at = b
			break
	var pts := [at, at + Vector2i(1, 0), at + Vector2i(1, 1), at + Vector2i(0, 1)]
	if _rng.randf() < 0.5:
		pts.reverse()
	return Track.from_points(pts.map(func(n: Vector2i) -> Array: return [n.x * WorldPlan.CELL, n.y * WorldPlan.CELL, 12.0, 0.0]), false)


func _hidden_spot(loop: Track) -> float:
	var s := 0.0
	for _try in 12:
		s = _rng.randf() * loop.length
		if loop.at(s).distance_to(player.global_position) > 140.0:
			break
	return s


func _pay(credits: int, what: String) -> void:
	earned += credits
	if not autopilot:
		Progression.earn(credits, 0, Progression.ticket())
	message.emit("%s   +$%d" % [what, credits], 1.8)


# --- housekeeping -----------------------------------------------------------

func respawn(e: Dictionary) -> void:
	if world:
		var f := world.plan.snap(e.car.global_position, -e.car.global_basis.z, -4.0 if city.drive_left else 4.0)
		e.car.place(f, -f.basis.z * 6.0)
		e.stuck = 0.0
		return
	e.car.place(track.frame(e.s, clampf(e.lat, -5.0, 5.0), 0.25), track.dir(e.s) * 8.0)
	e.stuck = 0.0


func _recover(dt: float) -> void:
	for e in racers + cops:
		var c: Vehicle = e.car
		var p := c.global_position
		var lost: bool = p.y < -2.2 or maxf(absf(p.x), absf(p.z)) > WorldPlan.EDGE if world else p.y < track.at(e.s).y - 3.0 or absf(e.lat) > Track.CURB + 1.5
		var stopped: bool = absf(c.speed) < 1.2 and (not is_same(e, me) or autopilot)
		e.stuck = e.get("stuck", 0.0) + dt if stopped or c.upside_down() else 0.0
		if lost or e.stuck > (2.2 if c.upside_down() else 5.0):
			respawn(e)


func _recycle_traffic() -> void:
	for t in traffic:
		if world and t.global_position.distance_to(player.global_position) > (90.0 if t.stale() else 640.0):
			var loop := _loop()
			t.recycle(_hidden_spot(loop), loop)
			continue
		if world and t.stale():
			continue
		if t.stale() and t.global_position.distance_to(player.global_position) > 90.0:
			t.recycle(fposmod(me.s + 420.0 + _rng.randf() * 500.0, track.length))
		elif not t.struck:
			for e in racers + cops:
				# Free the van just before contact. While it rides its rail it is an immovable object, and cars bounce off.
				var l := t.to_local(e.car.global_position)
				if absf(l.x) < 1.95 and absf(l.z) < 5.0 and (e.car.linear_velocity - t.flow).dot(t.global_position - e.car.global_position) > 0.0:
					t.strike(e.car)
					if is_same(e, me):
						_heat_up(0.55)
					break


func finish(how: String) -> void:
	if state == State.DONE:
		return
	state = State.DONE
	_bank()
	camera.shot = true
	if how != "FINISHED":
		kudos /= 2
	var cash := earned + Progression.race_pay(me.place, kudos, kind) if how == "FINISHED" else earned + kudos / 10
	if not autopilot:
		Progression.earn(cash - earned, 0, _ticket)
	finished.emit({"how": how, "place": me.place, "time": clock, "best": me.best, "kudos": kudos, "cash": cash, "rep": rep_won})
