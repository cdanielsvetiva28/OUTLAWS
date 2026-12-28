class_name PoliceUnit
extends Node
## One police car's brain. Every THINK seconds each state is given a utility score; the unit changes state only when
## another one beats the current one by MARGIN and the current state has had its minimum time. That is the hysteresis
## that stops units flickering between two manoeuvres. The chosen state produces an aim point and a speed, and two PID
## controllers turn those into steering and pedals.

signal state_changed(unit: PoliceUnit, from: State, to: State)

enum State { PATROL, INTERCEPT, PIT_MANEUVER, BOX_IN, ROADBLOCK, LOST_CONTACT }

const THINK := 0.1
const MARGIN := 0.18
const DWELL := [1.0, 0.8, 1.6, 3.0, 4.0, 2.0]  ## least seconds in each state
const PIT_LIMIT := 4.0  ## give up after this long
const PIT_REST := 5.0  ## and do something else for this long
## Box-in slots around the target: x right, z back.
const SLOTS := [Vector3(0, 0, -7.0), Vector3(0, 0, 6.6), Vector3(-2.75, 0, 0.3), Vector3(2.75, 0, 0.3)]

var car: Vehicle
var nav: Nav
var dispatch: PoliceDispatch
var target: Vehicle
var state := State.PATROL
var since := 0.0  ## seconds in this state
var slot := -1  ## box-in slot from dispatch
var post := {}  ## roadblock order from dispatch: {"moving": bool, "offset": float}
var sees := false
var scores := PackedFloat32Array([0, 0, 0, 0, 0, 0])
var _think := randf() * THINK
var _pit_rest := 0.0
var _pit_side := 1.0
var _wheel := Pid.new(1.5, 0.10, 0.16)
var _pedal := Pid.new(0.30, 0.03, 0.02)
var _back := 0.0
var _stuck := 0.0


func _init(c: Vehicle, n: Nav, d: PoliceDispatch) -> void:
	car = c
	nav = n
	dispatch = d
	target = d.race.player


## 0..1: how hard this unit pushes. Heat sets the base; it eases off a player who is crawling or already far behind
## the pace, and leans in when the player is quick and close.
func aggression() -> float:
	var d := car.global_position.distance_to(target.global_position)
	var base: float = [0.0, 0.30, 0.45, 0.65, 0.80, 1.0][dispatch.level()]
	var pace := clampf(target.speed / 45.0, 0.0, 1.0)
	return clampf(base * lerpf(0.75, 1.15, pace) * lerpf(1.1, 0.85, clampf(d / 200.0, 0.0, 1.0)), 0.0, 1.0)


func _score() -> void:
	var h := dispatch.level()
	var to := target.global_position - car.global_position
	var d := to.length()
	var at := target.to_local(car.global_position)  # where we are, seen from the player: +z behind
	var hot := h > 0 and not dispatch.standing_down
	scores[State.PATROL] = 0.0 if hot else 1.0
	scores[State.LOST_CONTACT] = 0.95 if hot and dispatch.unseen > 2.0 else 0.0
	scores[State.INTERCEPT] = 0.55 + 0.15 * clampf(d / 80.0, 0.0, 1.0) if hot else 0.0
	# PIT: wants to be just behind or beside a rear wheel at a sensible speed, from heat 3
	var place := clampf(1.0 - Vector2(absf(at.x) - 1.6, at.z - 4.0).length() / 9.0, 0.0, 1.0)
	var pit := place * lerpf(0.75, 1.25, aggression()) * float(target.speed > 13.0 and target.speed < 62.0)
	if h < 3 or _pit_rest > 0.0 or slot >= 0 or not hot or (state == State.PIT_MANEUVER and since > PIT_LIMIT):
		pit = 0.0
	scores[State.PIT_MANEUVER] = pit
	scores[State.BOX_IN] = 1.05 * clampf(1.5 - d / 60.0, 0.0, 1.0) if slot >= 0 and hot else 0.0
	scores[State.ROADBLOCK] = 2.0 if not post.is_empty() and hot else 0.0


func _choose() -> void:
	_score()
	var best := state
	for i in scores.size():
		if scores[i] > scores[best]:
			best = i as State
	if best == state:
		return
	# a state that scores nothing any more is over at once; otherwise it is defended
	var dead := scores[state] <= 0.0
	if dead or (since >= DWELL[state] and scores[best] > scores[state] + MARGIN):
		var was := state
		if was == State.PIT_MANEUVER:
			_pit_rest = PIT_REST
		if best == State.PIT_MANEUVER:
			_pit_side = signf(target.to_local(car.global_position).x)
		state = best
		since = 0.0
		_wheel.reset()
		state_changed.emit(self, was, state)


func _physics_process(dt: float) -> void:
	if car.locked or not is_instance_valid(target):
		return
	since += dt
	_pit_rest = maxf(_pit_rest - dt, 0.0)
	_think -= dt
	if _think <= 0.0:
		_think = THINK
		_choose()
	var goal := dispatch.last_seen if state == State.LOST_CONTACT else target.global_position
	if post.get("moving", false):
		goal = car.global_position + post.dir * 420.0  # keep rolling along the same street
	# ahead of a fast suspect on open streets: keep rolling the same way and let them come
	var waiting := state == State.INTERCEPT and nav is RoadNav and target.speed > 20.0 and target.to_local(car.global_position).z < -12.0 and car.global_position.distance_to(target.global_position) < 360.0
	if waiting:
		goal = car.global_position + target.linear_velocity.normalized() * 300.0
	nav.update(car.global_position, goal, dt)
	var v := maxf(car.speed, 0.0)
	var offset := _keep_apart(v)
	var aim := nav.aim(7.0 + v * 0.45, offset)
	var safe := nav.limit(v, car.grip_g())
	var want := safe
	var to := target.global_position - car.global_position
	var d := to.length()
	var push := aggression()
	var at := target.to_local(car.global_position)
	match state:
		State.PATROL:
			want = minf(safe, 16.0)
		State.LOST_CONTACT:
			# race to the last known position, then search the road beyond it
			want = minf(safe, 60.0 if nav.gap() > 30.0 else 24.0)
		State.INTERCEPT:
			if waiting and d > 40.0:
				want = minf(safe, maxf(target.speed * 0.6, 12.0))
			elif d < 40.0 and to.dot(-car.global_basis.z) > -4.0:
				var lead := clampf(d / 35.0, 0.1, 0.7)
				aim = target.global_position + target.linear_velocity * lead
				if dispatch.level() >= 2 and at.z < 2.0:
					# level with the player or past: move across the nose and slow down
					aim = target.global_transform * Vector3(clampf(at.x, -1.0, 1.0), 0, -9.0)
					want = target.speed * 0.92
				else:
					# tail at a distance that shrinks with aggression
					var room := lerpf(9.0, 3.0, push)
					want = target.speed + clampf((d - room) * 0.55, -8.0, 6.0 + 14.0 * push)
			elif nav.gap() < 0.0 and d < 160.0:
				want = maxf(target.speed - 7.0, 5.0)  # overshot: let them come back
			else:
				want = minf(safe * lerpf(0.94, 1.03, push), target.speed + 10.0 + 25.0 * push)
		State.PIT_MANEUVER:
			# draw level with the rear wheel, then turn into it
			if at.z > 3.0 or absf(at.x) > 2.6:
				aim = target.global_transform * Vector3(_pit_side * 2.1, 0, 1.4) + target.linear_velocity * 0.25
			else:
				aim = target.global_transform * Vector3(-_pit_side * 1.6, 0, -1.5) + target.linear_velocity * 0.20
			want = target.speed + 2.0 + 5.0 * push
		State.BOX_IN:
			var spot: Vector3 = SLOTS[slot] if slot >= 0 else SLOTS[1]
			aim = target.global_transform * spot + target.linear_velocity * 0.35
			want = target.speed + clampf((at.z - spot.z) * 1.1, -9.0, 12.0)
			if slot == 0 and at.z < -4.0 and dispatch.boxed():
				want = target.speed * 0.72  # everybody is in place: the front car brings it to a stop
		State.ROADBLOCK:
			if post.get("moving", false):
				aim = nav.aim(10.0 + v * 0.4, post.offset - _line_offset(v))
				want = minf(safe, 17.0)
			else:
				want = 0.0
	_drive(dt, aim, minf(want, safe * 1.06) if state != State.PIT_MANEUVER else want, v)


## The rolling block holds a lane, not the racing line.
func _line_offset(v: float) -> float:
	return nav.track.line_at(nav.s + 10.0 + v * 0.4) if nav is Nav.TrackNav else 0.0


func _drive(dt: float, aim: Vector3, want: float, v: float) -> void:
	var local := car.to_local(aim)
	var bearing := atan2(local.x, maxf(-local.z, 0.01) if v > 3.0 else -local.z)
	# less gain at speed, where the same wheel angle turns the car much harder
	car.steer = _wheel.step(bearing, dt, lerpf(1.9, 0.95, clampf(v / 55.0, 0.0, 1.0)) / deg_to_rad(28.0) * 0.5)
	car.handbrake = state == State.ROADBLOCK and not post.get("moving", false)
	var pedal := _pedal.step(want - v, dt)
	car.throttle = clampf(pedal + (0.15 if want > 5.0 else 0.0), 0.0, 1.0)
	car.brake = clampf(-pedal, 0.0, 1.0) if v > 0.8 else 0.0
	car.nitro_on = dispatch.level() >= 5 and want - v > 12.0 and absf(car.steer) < 0.2
	if _back > 0.0:
		_back -= dt
		car.throttle = 0.0
		car.brake = 1.0
		car.steer = -signf(local.x)
	elif want > 6.0 and absf(car.speed) < 1.5:
		_stuck += dt
		if _stuck > 1.6:
			_stuck = 0.0
			_back = 1.1
	else:
		_stuck = maxf(_stuck - dt, 0.0)


## Sideways shift so units do not drive into each other or into roadblocks.
func _keep_apart(v: float) -> float:
	var out := 0.0
	for o in dispatch.obstacles():
		if o == car or o == target or not is_instance_valid(o):
			continue
		var l := car.to_local(o.global_position)
		if l.z < -1.0 and l.z > -8.0 - v * 0.7 and absf(l.x) < 2.5:
			var other: float = (o.linear_velocity as Vector3).length() if o is RigidBody3D else 0.0
			if o is TrafficCar:
				other = (o as TrafficCar).flow.dot(-car.global_basis.z)
			if v - other > 1.0:
				out += -3.2 if l.x >= 0.0 else 3.2
	return clampf(out, -4.5, 4.5)
