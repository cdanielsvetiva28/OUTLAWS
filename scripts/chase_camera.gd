class_name ChaseCamera
extends Camera3D

enum View { CHASE, FAR, HOOD, CINEMA }

var car: Vehicle
var view := View.CHASE
var orbit := 0.0  ## used by the start and finish shots
var shot := false
var reach := 3200.0  ## far plane; the open world sets 20 km
var _shake := 0.0
var _heading := Vector3.FORWARD
var _t := 0.0
var _height := 0.0


func follow(c: Vehicle) -> void:
	car = c
	_heading = -c.global_basis.z
	_height = c.global_position.y
	near = 0.12
	far = reach
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	c.hit.connect(func(i: float, _o: Node) -> void: _shake = minf(_shake + i * 0.012, 0.9))


func _process(dt: float) -> void:
	if car == null or not is_instance_valid(car):
		return
	_t += dt
	_shake = maxf(_shake - dt * 1.8, 0.0)
	var xf := car.get_global_transform_interpolated()
	var v := absf(car.speed)
	if shot:
		orbit += dt * 0.35
		var p := xf.origin + Vector3(cos(orbit) * 6.0, 1.15 + 0.5 * sin(orbit * 0.7), sin(orbit) * 6.0)
		look_at_from_position(p, xf.origin + Vector3.UP * 0.65)
		fov = 48.0
		return
	var back := Input.is_action_pressed("look_back")
	var want := car.linear_velocity if v > 6.0 and car.speed > 0.0 else -xf.basis.z
	want.y = 0.0
	want = want.normalized().slerp(-Vector3(xf.basis.z.x, 0, xf.basis.z.z).normalized(), 0.45).normalized()
	if want.length() > 0.5 and _heading.dot(want) > -0.98:
		_heading = _heading.slerp(want, 1.0 - exp(-dt * 6.5)).normalized()
	else:
		_heading = want
	_height = lerpf(_height, xf.origin.y, 1.0 - exp(-dt * 12.0))
	var kick := clampf(v / 80.0, 0.0, 1.0)
	fov = lerpf(fov, 60.0 + kick * 20.0 + (9.0 if car.nitro_active else 0.0), 1.0 - exp(-dt * 5.0))
	var jitter := Vector3(sin(_t * 47.0), sin(_t * 61.0 + 1.3), 0.0) * (_shake * 0.10 + kick * kick * 0.006 + (0.010 if car.nitro_active else 0.0))
	if view == View.HOOD:
		var h := xf * Vector3(0, 1.12, -0.62)
		look_at_from_position(h, h + xf.basis.z * (12.0 if back else -12.0), xf.basis.y)
	else:
		var dist := (4.9 if view == View.CHASE else 7.2) + kick * 0.7
		var high := 1.62 if view == View.CHASE else 2.5
		var dirv := -_heading if back else _heading
		var base := Vector3(xf.origin.x, _height, xf.origin.z)
		look_at_from_position(base - dirv * dist + Vector3.UP * high, base + dirv * 6.0 + Vector3.UP * 0.75)
	translate_object_local(jitter)


func cycle() -> void:
	view = (view + 1) % 3 as View
