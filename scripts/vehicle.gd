class_name Vehicle
extends RigidBody3D
## Arcade-leaning raycast car on Jolt. Forward is -Z, ground contact is y = 0.
##
## Tyre curves start from Jolt's own defaults (WheelSettingsWV in jrouwe/JoltPhysics: peak 1.2 at 3 degrees,
## 1.0 at 20 degrees) and keep falling past that so long drifts stay controllable.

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
var upgrades := {"engine": 0, "tyres": 0, "nitro": 0}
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

var _shift := 0.0
var _reverse := false
var _space: PhysicsDirectSpaceState3D
var _query := PhysicsRayQueryParameters3D.new()
var _drag := 0.0
var _power := 0.0
var _grip := 1.0


func setup(id: String, colour: Color, ups := {}) -> void:
	spec_id = id
	paint = colour
	upgrades.merge(ups, true)


func _ready() -> void:
	spec = Game.cars[spec_id]
	mass = spec.mass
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
	_add_box(Vector3(1.86, 0.52, 4.40), Vector3(0, 0.56, 0))
	_add_box(Vector3(1.36, 0.42, 1.9), Vector3(0, 1.02, 0.35))
	_power = spec.power * 1000.0 * (1.0 + 0.08 * upgrades.engine)
	_grip = spec.grip * (1.0 + 0.045 * upgrades.tyres)
	_drag = spec.power * 1000.0 / pow(spec.top, 3.0)
	for i in 4:
		var front := i < 2
		var s := -1.0 if i % 2 == 0 else 1.0
		wheels.append({
			"front": front, "x": s * spec.track, "z": spec.axles[0] if front else spec.axles[1],
			"comp": SAG, "contact": false, "point": Vector3.ZERO, "normal": Vector3.UP, "spin": 0.0, "slip": 0.0, "omega": 0.0,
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
	return spec.top * pow(1.0 + 0.08 * upgrades.engine, 1.0 / 3.0)


## Cornering grip in g, with weather and upgrades: the AI plans with the same number.
func grip_g() -> float:
	return _grip * weather_grip


static func tyre(slip_deg: float, slide: float) -> float:
	if slip_deg < 3.0:
		return slip_deg / 3.0
	if slip_deg < 20.0:
		return lerpf(1.0, 0.86, (slip_deg - 3.0) / 17.0)
	return lerpf(0.86, slide, minf((slip_deg - 20.0) / 30.0, 1.0))


func _physics_process(dt: float) -> void:
	_space = get_world_3d().direct_space_state
	var b := global_transform.basis
	var fwd := -b.z
	var com := to_global(center_of_mass)
	speed = linear_velocity.dot(fwd)
	var v := absf(speed)
	var g := grip_g()

	# steering: lock shrinks with speed so full input sits just past the grip limit
	var limit := clampf(atan(spec.wheelbase * g * G * 1.15 / maxf(v * v, 1.0)) + 0.045, 0.05, 0.62)
	if drifting:
		limit = maxf(limit, deg_to_rad(minf(absf(drift_angle) + 8.0, 38.0)))
	var rate := 3.4 if signf(steer) == signf(steer_angle) or steer == 0.0 else 5.5
	steer_angle = move_toward(steer_angle, clampf(steer, -1.0, 1.0) * limit, rate * limit * dt * 1.8)

	var flat_v := linear_velocity - b.y * linear_velocity.dot(b.y)
	drift_angle = rad_to_deg(fwd.signed_angle_to(flat_v, b.y)) if v > 6.0 and speed > 0.0 else 0.0
	drifting = v > 9.0 and absf(drift_angle) > 11.0 and absf(drift_angle) < 100.0 and not airborne

	_drivetrain(dt, v)
	var thr := 0.0 if locked else throttle
	var brk := 1.0 if locked else brake
	# pulling the brake at rest selects reverse
	if not locked:
		if speed < 0.8 and brake > 0.1 and throttle < 0.1:
			_reverse = true
		elif throttle > 0.1 or brake < 0.05:
			_reverse = _reverse and throttle < 0.1 and speed < -0.3
	var drive := 0.0
	if _reverse:
		drive = -brake * mass * 4.5 * clampf(1.0 + speed / 12.0, 0.0, 1.0)
		brk = 0.0
	elif thr > 0.0 and _shift <= 0.0:
		drive = thr * minf(_power * (1.6 if nitro_active else 1.0) / maxf(v, 9.0), mass * G * 1.05)

	var contacts := 0
	var worst := 0.0
	var stiffness := mass * G * 0.25 / SAG
	var damping := 2.0 * 0.62 * sqrt(stiffness * mass * 0.25)
	var radius: float = spec.radius
	for i in 4:
		var w := wheels[i]
		var mount := to_global(Vector3(w.x, radius + TRAVEL, w.z))
		_query.from = mount + b.y * 0.35
		_query.to = mount - b.y * (radius + TRAVEL)
		var r := _space.intersect_ray(_query)
		var was: bool = w.contact
		w.contact = not r.is_empty() and r.normal.dot(b.y) > 0.4
		if not w.contact:
			w.comp = move_toward(w.comp, 0.0, dt * 1.5)
			w.slip = 0.0
			w.omega = lerpf(w.omega, speed / radius + thr * 20.0, dt * 3.0)
			w.spin += w.omega * dt
			continue
		contacts += 1
		var dist: float = (r.position - mount).dot(-b.y)
		var comp := clampf(radius + TRAVEL + SAG - dist, 0.0, TRAVEL + SAG + 0.1)
		var cv: float = (comp - w.comp) / dt if was else 0.0
		w.comp = comp
		w.point = r.position
		w.normal = r.normal
		var load := clampf(stiffness * comp + damping * clampf(cv, -4.0, 4.0), 0.0, mass * G * 1.6)
		var arm: Vector3 = r.position - com
		var pv := linear_velocity + angular_velocity.cross(arm)
		var n: Vector3 = r.normal
		var wf := fwd.rotated(b.y, -steer_angle) if w.front else fwd
		wf = (wf - n * wf.dot(n)).normalized()
		var wr := wf.cross(n)
		var vlong := pv.dot(wf)
		var vlat := pv.dot(wr)
		var slip := rad_to_deg(atan2(absf(vlat), absf(vlong) + 0.8))

		var mu := g * tyre(slip, spec.slide)
		var peak := g
		if not w.front:
			if handbrake and not locked:
				mu *= 0.42
				peak *= 0.55
			elif drifting and thr > 0.3:
				mu *= 0.88
		var share: float = (spec.rear if not w.front else 1.0 - spec.rear) * 0.5
		var fx := drive * share
		var resist := brk * mass * G * (0.32 if w.front else 0.20) * minf(g, 1.4)
		if handbrake and not w.front and not locked:
			resist = maxf(resist, mass * G * 0.20)
		resist += mass * 0.05
		fx -= signf(vlong) * minf(resist, absf(vlong) * mass * 0.25 / dt * 0.7)
		var fy := -signf(vlat) * minf(mu * load, absf(vlat) * mass * 0.25 / dt * 0.55)
		# friction ellipse: longitudinal force steals from cornering
		var cap := peak * load
		fx = clampf(fx, -cap, cap)
		var room := sqrt(maxf(cap * cap - fx * fx * 0.55, 0.0))
		fy = clampf(fy, -room, room)
		apply_force(n * load, r.position - global_position)
		# tyre forces act a little above the road, which trades body roll for stability
		apply_force(wf * fx + wr * fy, r.position + b.y * 0.20 - global_position)

		var spin_target := vlong / radius
		if not w.front and handbrake and v > 2.0:
			spin_target = 0.0
		elif absf(drive * share) > cap * 0.95:
			spin_target += signf(drive) * 25.0
		w.omega = lerpf(w.omega, spin_target, minf(dt * 18.0, 1.0))
		w.spin = fmod(w.spin + w.omega * dt, TAU)
		w.slip = clampf((slip - 7.0) / 14.0, 0.0, 1.0) * clampf(v / 8.0, 0.0, 1.0)
		if absf(w.omega * radius - vlong) > 4.0 and v > 1.0:
			w.slip = maxf(w.slip, 0.7)
		worst = maxf(worst, w.slip)
	skid = lerpf(skid, worst, minf(dt * 14.0, 1.0))
	airborne = contacts == 0

	# aero
	var vel := linear_velocity
	var draft := lerpf(1.0, 0.60, drafting)
	apply_central_force(-vel * vel.length() * _drag * draft)
	if contacts > 0:
		apply_central_force(-b.y * v * v * mass * 0.0011)
		_assist(dt, b, v, g)
	else:
		# level out in the air so jumps land on the wheels
		var tilt := b.y.cross(Vector3.UP)
		apply_torque(tilt * mass * 6.0 - angular_velocity * mass * 0.8)


func _assist(_dt: float, b: Basis, v: float, g: float) -> void:
	if v < 3.0:
		return
	var yaw := angular_velocity.dot(b.y)
	var want: float = -speed * tan(steer_angle) / spec.wheelbase
	var most := g * G / v * (1.5 if drifting or handbrake else 1.08)
	want = clampf(want, -most, most)
	var gain := 5.0
	if handbrake:
		want = -steer * minf(2.1, 26.0 / v)
		gain = 4.0
	elif drifting:
		# hold the slide while the driver keeps throttle on, otherwise bring the nose back
		var hold := clampf(throttle * 0.75, 0.0, 0.75)
		want = lerpf(want + deg_to_rad(drift_angle) * 1.9, want, hold)
		if absf(drift_angle) > 42.0:
			want = deg_to_rad(drift_angle) * 1.6
	apply_torque(b.y * (want - yaw) * inertia.y * gain)


func _drivetrain(dt: float, v: float) -> void:
	_shift = maxf(_shift - dt, 0.0)
	var gears: int = spec.gears
	var top: float = spec.top * 1.04
	var tops := func(n: int) -> float: return top * pow(float(n) / gears, 0.82)
	if _shift <= 0.0:
		if gear < gears and v > tops.call(gear) * 0.97:
			gear += 1
			_shift = 0.11
		elif gear > 1 and v < tops.call(gear - 1) * 0.72:
			gear -= 1
	var target: float = spec.redline * clampf(v / tops.call(gear), 0.0, 1.03)
	if locked or v < 4.0:
		target = maxf(target, 1000.0 + throttle * (spec.redline * 0.62))
	rpm = lerpf(rpm, maxf(target, 950.0), minf(dt * 11.0, 1.0))
	var wants := nitro_on and not locked and nitro > 0.0 and throttle > 0.1 and speed > 4.0
	nitro_active = wants and (nitro_active or nitro > 0.06)
	if nitro_active:
		nitro = maxf(nitro - dt / (3.6 + 0.6 * upgrades.nitro), 0.0)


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
	reset_physics_interpolation()


func upside_down() -> bool:
	return global_transform.basis.y.y < 0.35


func _on_body(other: Node) -> void:
	var rel := linear_velocity
	if other is RigidBody3D:
		rel -= (other as RigidBody3D).linear_velocity
	hit.emit(rel.length() * mass * 0.001, other)
