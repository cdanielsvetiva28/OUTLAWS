class_name Vehicle
extends RigidBody3D
## Arcade-leaning raycast car on Jolt. Forward is -Z, ground contact is y = 0.
##
## Car-specific numbers (mass, power) come from data/vehicles.json, class handling from data/tuning/<class>.tres.

signal hit(impulse: float, other: Node)

const G := 9.81
const TRAVEL := 0.16
const SAG := 0.075

@export var spec_id := "shango"

# driver inputs
var throttle := 0.0
var brake := 0.0
var steer := 0.0  ## + is right
var handbrake := false
var nitro_on := false
var locked := true  ## held on the grid

var spec: Dictionary
var paint := Color("#b0121b")
var upgrades := {}
var is_player := false
var weather_grip := 1.0

# state others read
var speed := 0.0  ## signed forward speed, m/s
var gear := 1
var rpm := 1000.0
var nitro := 1.0
var nitro_active := false
var drafting := 0.0
var drift_angle := 0.0  ## degrees
var drifting := false
var airborne := false
var skid := 0.0
var steer_angle := 0.0
var wheels: Array[Dictionary] = []
var visual: CarVisual
var tuning: CarTuning
var tyre: Tyre
var engine: Drivetrain
var drift: DriftControl

var _reverse := false
var _space: PhysicsDirectSpaceState3D
var _query := PhysicsRayQueryParameters3D.new()
var _drag := 0.0
var _grip := 1.0
var _last_v := Vector3.ZERO
var _turn := 0.0
var _drift_speed := 0.0


func setup(id: String, colour: Color, ups := {}) -> void:
	spec_id = id
	paint = colour
	upgrades = Progression.fit(ups)


func _ready() -> void:
	spec = Game.cars[spec_id]
	tuning = (load("res://data/tuning/%s.tres" % spec["class"]) as CarTuning).duplicate() as CarTuning
	tuning.spring_front *= 1.0 + 0.07 * upgrades.suspension
	tuning.spring_rear *= 1.0 + 0.07 * upgrades.suspension
	tuning.anti_roll_front *= 1.0 + 0.10 * upgrades.suspension
	tuning.anti_roll_rear *= 1.0 + 0.10 * upgrades.suspension
	tuning.camber_loss *= 1.0 - 0.15 * upgrades.suspension
	if upgrades.turbo > 0:
		tuning.turbo_share = minf(tuning.turbo_share + 0.06 * upgrades.turbo, 0.7)
		tuning.spool_time *= 1.0 - 0.10 * upgrades.turbo
	mass = spec.mass * (1.0 - 0.03 * upgrades.weight)
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	continuous_cd = true
	can_sleep = false
	contact_monitor = true
	max_contacts_reported = 4
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.6
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, 0.34, -0.05)
	inertia = Vector3(mass * 1.75, mass * 1.9, mass * 0.55)
	var pm := PhysicsMaterial.new()
	pm.friction = 0.08
	pm.bounce = 0.12
	physics_material_override = pm
	var tall: float = spec.height
	var long: float = spec.length
	_add_box(Vector3(1.86, tall * 0.40, long - 0.22), Vector3(0, 0.30 + tall * 0.20, 0))
	_add_box(Vector3(1.36, tall * 0.34, long * 0.44), Vector3(0, tall * 0.76, 0.35))
	var power: float = spec.power * 1000.0 * power_gain()
	_grip = spec.grip * (1.0 + 0.04 * upgrades.tyres)
	tyre = Tyre.new(tuning)
	engine = Drivetrain.new(tuning, spec, power)
	_drag = (engine.top_force(spec.top) / power_gain() - mass * 0.2) / pow(spec.top, 2.0)
	drift = DriftControl.new(tuning)
	var base: float = spec.axles[1] - spec.axles[0]
	for i in 4:
		var front := i < 2
		var s := -1.0 if i % 2 == 0 else 1.0
		wheels.append({
			"front": front, "x": s * spec.track, "z": spec.axles[0] if front else spec.axles[1],
			"comp": SAG, "contact": false, "point": Vector3.ZERO, "normal": Vector3.UP, "spin": 0.0, "slip": 0.0, "omega": 0.0,
			"load": 0.0, "speed": 0.0, "camber": 0.0, "health": 1.0,
			# static load from the centre of mass, so the car sits level whatever the springs
			"rest": mass * G * 0.5 * ((spec.axles[1] - center_of_mass.z) if front else (center_of_mass.z - spec.axles[0])) / base,
		})
	_query.collision_mask = 1
	_query.exclude = [get_rid()]
	visual = CarVisual.new()
	add_child(visual)
	visual.build(spec, paint, self)
	body_entered.connect(_on_body)


func _add_box(size: Vector3, at: Vector3) -> void:
	var c := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	c.shape = b
	c.position = at
	add_child(c)


func top_speed() -> float:
	return spec.top * pow(power_gain(), 1.0 / 3.0)


func power_gain() -> float:
	return 1.0 + 0.07 * upgrades.engine + 0.05 * upgrades.turbo + 0.10 * upgrades.ecu


## Cornering grip in g, with weather and upgrades: the AI plans with the same number.
func grip_g() -> float:
	return _grip * weather_grip


func _physics_process(dt: float) -> void:
	_space = get_world_3d().direct_space_state
	var b := global_transform.basis
	var fwd := -b.z
	var com := to_global(center_of_mass)
	# backstop: a car squeezed between two others can be fired out at hundreds of metres per second
	linear_velocity = linear_velocity.limit_length(top_speed() * 1.25)
	angular_velocity = angular_velocity.limit_length(9.0)
	speed = linear_velocity.dot(fwd)
	var v := absf(speed)
	var g := grip_g()

	# steering: lock shrinks with speed so full input sits just past the peak slip angle
	var limit := clampf(atan(spec.wheelbase * g * G * 1.05 / maxf(v * v, 1.0)) + deg_to_rad(tuning.peak_slip) * 0.75, 0.05, deg_to_rad(tuning.max_lock))
	if drifting:
		limit = maxf(limit, deg_to_rad(minf(absf(drift_angle) + 8.0, tuning.max_lock + 4.0)))
	var rate := tuning.steer_rate if signf(steer) == signf(steer_angle) or steer == 0.0 else tuning.steer_rate * 1.6
	steer_angle = move_toward(steer_angle, clampf(steer, -1.0, 1.0) * limit, rate * limit * dt * 1.8)

	var flat_v := linear_velocity - b.y * linear_velocity.dot(b.y)
	drift_angle = rad_to_deg(fwd.signed_angle_to(flat_v, b.y)) if v > 6.0 and speed > 0.0 else 0.0
	drift.step(dt, v, drift_angle, steer, throttle, brake, handbrake and not locked, not airborne)
	drifting = v > 9.0 and not airborne and absf(drift_angle) > 11.0 and absf(drift_angle) < 100.0
	# how fast the direction of travel itself is turning, needed to hold a slide angle
	if flat_v.length() > 6.0 and _last_v.length() > 6.0:
		_turn = lerpf(_turn, _last_v.signed_angle_to(flat_v, b.y) / dt, minf(dt * 9.0, 1.0))
	_last_v = flat_v

	var thr := 0.0 if locked else throttle
	var brk := 1.0 if locked else brake
	# pulling the brake at rest selects reverse
	if not locked:
		if speed < 0.8 and brake > 0.1 and throttle < 0.1:
			_reverse = true
		elif throttle > 0.1 or brake < 0.05:
			_reverse = _reverse and throttle < 0.1 and speed < -0.3
	_nitrous(dt)
	var drive := engine.step(dt, speed, throttle if not _reverse else brake * 0.5, locked, 1.6 if nitro_active else 1.0)
	gear = engine.gear
	rpm = engine.rpm
	if _reverse:
		drive = -brake * mass * 4.5 * clampf(1.0 + speed / 12.0, 0.0, 1.0)
		brk = 0.0

	# suspension first: both wheels of an axle have to be known before the anti-roll bar can act
	var radius: float = spec.radius
	var contacts := 0
	for w in wheels:
		var mount := to_global(Vector3(w.x, radius + TRAVEL, w.z))
		_query.from = mount + b.y * 0.35
		_query.to = mount - b.y * (radius + TRAVEL)
		var r := _space.intersect_ray(_query)
		var was: bool = w.contact
		w.contact = not r.is_empty() and r.normal.dot(b.y) > 0.4
		if not w.contact:
			w.comp = move_toward(w.comp, 0.0, dt * 1.5)
			w.load = 0.0
			w.slip = 0.0
			w.omega = lerpf(w.omega, speed / radius + thr * 20.0, dt * 3.0)
			w.spin += w.omega * dt
			continue
		contacts += 1
		var dist: float = (r.position - mount).dot(-b.y)
		var comp := clampf(radius + TRAVEL + SAG - dist, 0.0, TRAVEL + SAG + 0.1)
		w.speed = (comp - w.comp) / dt if was else 0.0
		w.comp = comp
		w.point = r.position
		w.normal = r.normal
	for i in 4:
		var w := wheels[i]
		if not w.contact:
			continue
		var hz: float = tuning.spring_front if w.front else tuning.spring_rear
		var corner: float = w.rest / G
		var k := pow(TAU * hz, 2.0) * corner
		var c := 2.0 * tuning.damping * TAU * hz * corner
		var bar: float = (tuning.anti_roll_front if w.front else tuning.anti_roll_rear) * k * (w.comp - wheels[i ^ 1].comp) * 0.5
		w.load = clampf(w.rest + k * (w.comp - SAG) + c * clampf(w.speed, -4.0, 4.0) + bar, 0.0, w.rest * 6.0)

	var worst := 0.0
	var roll := rad_to_deg(asin(clampf(b.y.dot(_road_right(b)), -1.0, 1.0)))
	var rear_grip := lerpf(1.0, tuning.drift_rear_grip * (0.62 if handbrake else 1.0), drift.blend) * (0.72 if handbrake and not locked else 1.0)
	for i in 4:
		var w := wheels[i]
		if not w.contact:
			continue
		var n: Vector3 = w.normal
		var load: float = w.load
		var pv := linear_velocity + angular_velocity.cross(w.point - com)
		var wf := fwd.rotated(b.y, -steer_angle) if w.front else fwd
		wf = (wf - n * wf.dot(n)).normalized()
		var wr := wf.cross(n)
		var vlong := pv.dot(wf)
		var vlat := pv.dot(wr)
		var slip := rad_to_deg(atan2(absf(vlat), absf(vlong) + 0.8))

		# grip available here: base x load sensitivity x camber x tyre damage
		var side := signf(w.x)
		var camber: float = (tuning.camber_front if w.front else tuning.camber_rear) - tuning.camber_gain * (w.comp - SAG) * 100.0
		# negative camber leans the top towards the car; roll then tips all four the same way
		var lean := (camber * side + roll) * -signf(vlat)
		w.camber = camber
		var peak: float = g * tuning.mu * tyre.load_factor(load, w.rest) * tyre.camber_factor(lean) * (w.health as float)
		if not w.front:
			peak *= rear_grip
		var cap := peak * load

		var share: float = (spec.rear if not w.front else 1.0 - spec.rear) * 0.5
		var fx := drive * share
		var spinning := absf(fx) > cap
		if spinning:
			# traction control hands back the peak; without it the tyre falls to its sliding value
			fx = signf(fx) * cap * lerpf(tuning.spin_grip * 0.85, tuning.launch_grip, tuning.traction_control)
		var resist := brk * mass * G * (0.32 if w.front else 0.20) * minf(g, 1.4)
		if handbrake and not w.front and not locked:
			resist = maxf(resist, mass * G * 0.14)
		resist = minf(resist, cap * 0.98) + mass * 0.05
		fx -= signf(vlong) * minf(resist, absf(vlong) * mass * 0.25 / dt * 0.7)
		fx = clampf(fx, -cap, cap)
		var fy := -signf(vlat) * minf(cap * tyre.curve(slip), absf(vlat) * mass * 0.25 / dt * 0.55)
		# friction ellipse: braking and drive steal from cornering
		var room := sqrt(maxf(cap * cap - fx * fx * 0.55, 0.0))
		fy = clampf(fy, -room, room)
		apply_force(n * load, w.point - global_position)
		# tyre forces act a little above the road, which trades body roll for stability
		apply_force(wf * fx + wr * fy, w.point + b.y * 0.20 - global_position)

		var spin_target := vlong / radius
		if not w.front and handbrake and v > 2.0:
			spin_target = 0.0
		elif spinning:
			spin_target += signf(drive) * lerpf(34.0, 8.0, tuning.traction_control)
		w.omega = lerpf(w.omega, spin_target, minf(dt * 18.0, 1.0))
		w.spin = fmod(w.spin + w.omega * dt, TAU)
		w.slip = clampf((slip - tuning.peak_slip - 2.0) / 14.0, 0.0, 1.0) * clampf(v / 8.0, 0.0, 1.0)
		if absf(w.omega * radius - vlong) > 4.0 and v > 1.0:
			w.slip = maxf(w.slip, 0.7)
		worst = maxf(worst, w.slip)
	skid = lerpf(skid, worst, minf(dt * 14.0, 1.0))
	airborne = contacts == 0
	for w in wheels:
		w.health = move_toward(w.health, 1.0, dt / 28.0)

	# aero: drag on the body, downforce on each axle
	var vel := linear_velocity
	apply_central_force(-vel * vel.length() * _drag * lerpf(1.0, 0.60, drafting))
	if contacts > 0:
		apply_force(-b.y * v * v * tuning.downforce_front, b * Vector3(0, 0, spec.axles[0]))
		apply_force(-b.y * v * v * tuning.downforce_rear, b * Vector3(0, 0, spec.axles[1]))
		_assist(b, v, g)
	else:
		# level out in the air so jumps land on the wheels
		var tilt := b.y.cross(Vector3.UP)
		apply_torque(tilt * mass * 6.0 - angular_velocity * mass * 0.8)


## Car's right, flattened onto the road under it, so banking is not mistaken for body roll.
func _road_right(b: Basis) -> Vector3:
	var n := Vector3.ZERO
	for w in wheels:
		if w.contact:
			n += w.normal
	n = n.normalized() if n.length() > 0.1 else Vector3.UP
	return (b.x - n * b.x.dot(n)).normalized()


## Yaw control. Grip driving damps towards the path the front wheels ask for; a drift holds a slide angle instead.
## drift.blend mixes the two, so lateral damping never jumps.
func _assist(b: Basis, v: float, g: float) -> void:
	if v < 3.0:
		return
	var yaw := angular_velocity.dot(b.y)
	var path := clampf(-speed * tan(steer_angle) / spec.wheelbase, -g * G / v * 1.08, g * G / v * 1.08)
	if absf(drift_angle) > 6.0 and speed > 0.0:
		# a slide nobody asked for: bring the nose back, harder the further it is out
		path += deg_to_rad(drift_angle - signf(drift_angle) * 6.0) * 2.4 * (1.0 - drift.blend)
	var want := path
	var gain := 5.0
	if drift.blend > 0.0:
		var goal := drift.target(steer, throttle) if drift.active() else 0.0
		if handbrake and drift.state == DriftControl.State.ENTRY:
			goal = drift.side * tuning.drift_angle_max
		# d(angle)/dt = turn of the path - yaw, so this yaw rate closes in on the wanted angle
		var hold := _turn - clampf(deg_to_rad(goal - drift_angle) * 3.2, -1.9, 1.9)
		var spun := clampf((absf(drift_angle) - tuning.drift_angle_max - 4.0) / 14.0, 0.0, 1.0)
		var assist := maxf(tuning.drift_assist, spun)  # past the limit angle everybody gets help
		want = lerpf(path, lerpf(path, hold, assist), drift.blend)
		gain = lerpf(5.0, 6.0, drift.blend)
		if drift.active() and throttle > 0.3 and v < _drift_speed:
			# part of the speed scrubbed off by the slide comes back while the throttle is held
			apply_central_force(linear_velocity.normalized() * mass * 4.2 * throttle * tuning.drift_assist)
	if not drift.active():
		_drift_speed = v
	apply_torque(b.y * (want - yaw) * inertia.y * gain)


func _nitrous(dt: float) -> void:
	var wants := nitro_on and not locked and nitro > 0.0 and throttle > 0.1 and speed > 4.0
	nitro_active = wants and (nitro_active or nitro > 0.06)
	if nitro_active:
		nitro = maxf(nitro - dt / (3.6 + 0.6 * upgrades.nitro), 0.0)


## Spike strips: grip comes back slowly as the self-sealing tyres fill up.
func puncture() -> void:
	if upgrades.get("runflats", 0) > 0:
		return
	for w in wheels:
		w.health = 0.55


func add_nitro(x: float) -> void:
	nitro = clampf(nitro + x, 0.0, 1.0)


func place(t: Transform3D, vel := Vector3.ZERO) -> void:
	global_transform = t
	linear_velocity = vel
	angular_velocity = Vector3.ZERO
	steer_angle = 0.0
	for w in wheels:
		w.comp = SAG
		w.contact = false
		w.health = 1.0
	_last_v = Vector3.ZERO
	_turn = 0.0
	drift = DriftControl.new(tuning)
	reset_physics_interpolation()


func upside_down() -> bool:
	return global_transform.basis.y.y < 0.35


func _on_body(other: Node) -> void:
	var rel := linear_velocity
	if other is RigidBody3D:
		rel -= (other as RigidBody3D).linear_velocity
	hit.emit(rel.length() * mass * 0.001, other)
