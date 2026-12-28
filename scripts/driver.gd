class_name Driver
extends Node
## Drives a Vehicle: follows the racing line, brakes for corners, avoids cars. Also used for police pursuit.

enum Mode { RACE, PURSUE }

var car: Vehicle
var track: Track
var mode := Mode.RACE
var skill := 1.0
var pace := 1.0  ## rubber band, set by the race
var target: Vehicle
var others: Array = []  ## every Node3D worth not hitting
var progress := 0.0
var lateral := 0.0

var _offset := 0.0
var _stuck := 0.0
var _back := 0.0
var _phase := randf() * TAU
var _time := 0.0


func _init(c: Vehicle, t: Track, s := 1.0) -> void:
	car = c
	track = t
	skill = s


func _physics_process(dt: float) -> void:
	if car == null or car.locked:
		return
	_time += dt
	var q := track.project(car.global_position, progress)
	progress = q.x
	lateral = q.y
	var v := maxf(car.speed, 0.0)
	var grip := car.grip_g() * 0.90 * skill

	# corner speed with braking distance
	var limit := 200.0
	var brake_g := minf(car.grip_g(), 1.4) * 9.81 * 0.80
	var reach := v * v / (2.0 * brake_g) + 25.0
	var s := 0.0
	while s < reach:
		var i := int((progress + s) / track.step) % track.count
		var vc: float = track.speed[i] * sqrt(grip)
		limit = minf(limit, sqrt(vc * vc + 2.0 * brake_g * maxf(s - 4.0, 0.0)))
		s += track.step
	limit *= pace

	var want_offset := _avoid(v, dt)
	_offset = move_toward(_offset, want_offset, dt * 6.0)
	var look := 7.0 + v * 0.42
	var aim := track.at(progress + look, clampf(track.line_at(progress + look) + _offset, -6.4, 6.4))
	if mode == Mode.PURSUE and is_instance_valid(target):
		var to := target.global_position - car.global_position
		if to.length() < 45.0 and to.dot(-car.global_basis.z) > -6.0:
			aim = target.global_position + target.linear_velocity * clampf(to.length() / 40.0, 0.0, 0.6)
			limit = minf(maxf(limit, 10.0), maxf(target.speed + 9.0, 14.0))
		elif to.length() < 45.0:
			limit = maxf(target.speed - 6.0, 6.0)  # overshot: let them come back

	var local := car.to_local(aim)
	var dist := maxf(Vector2(local.x, local.z).length(), 1.0)
	var curve := 2.0 * local.x / (dist * dist)
	var lock := clampf(atan(car.spec.wheelbase * car.grip_g() * 9.81 * 1.15 / maxf(v * v, 1.0)) + 0.045, 0.05, 0.62)
	car.steer = clampf(atan(curve * car.spec.wheelbase) / lock * 1.15, -1.0, 1.0)
	car.handbrake = false

	var err := limit - v
	car.throttle = clampf(err * 0.6 + 0.25, 0.0, 1.0)
	car.brake = clampf(-err * 0.28 - 0.1, 0.0, 1.0)
	if car.drifting:
		car.throttle *= 0.6
	car.nitro_on = err > 14.0 and absf(car.steer) < 0.25 and v > 22.0 and sin(_time * 0.35 + _phase) > 0.1

	# unstick: back off the wall, then ask for a reset
	if _back > 0.0:
		_back -= dt
		car.throttle = 0.0
		car.brake = 1.0
		car.steer = -signf(local.x)
		return
	if absf(car.speed) < 1.5:
		_stuck += dt
		if _stuck > 1.6:
			_stuck = 0.0
			_back = 1.1
	else:
		_stuck = maxf(_stuck - dt, 0.0)


func _avoid(v: float, _dt: float) -> float:
	var shift := 0.0
	var close := INF
	var here := car.global_position
	var fwd := -car.global_basis.z
	var reach := 9.0 + v * 0.8
	for o in others:
		if o == car or not is_instance_valid(o) or (mode == Mode.PURSUE and o == target):
			continue
		var d: Vector3 = o.global_position - here
		var ahead := d.dot(fwd)
		if ahead < 1.0 or ahead > reach or ahead > close:
			continue
		var ov: Vector3 = o.linear_velocity if o is RigidBody3D else Vector3.ZERO
		if o is TrafficCar:
			ov = o.flow
		if v - ov.dot(fwd) < 1.0:
			continue
		var line := track.line_at(progress + ahead)
		var there := track.project(o.global_position, fposmod(progress + ahead, track.length)).y
		if absf(there - (line + _offset)) < 2.7:
			close = ahead
			shift = there + (3.1 if there < 0.0 else -3.1) - line
	return shift
