class_name DriftControl
extends RefCounted
## Handbrake or tap-to-drift state machine.
##   GRIP -> ENTRY  handbrake with some steering, or a quick brake tap while turning on the throttle
##   ENTRY -> HOLD  the slide has built up            ENTRY -> EXIT  it never did
##   HOLD -> EXIT   throttle lifted, held counter-steer, too slow, or the angle has gone
##   EXIT -> GRIP   blend finished                    EXIT -> ENTRY  chained into the next corner
## `blend` moves smoothly between the two handling modes, so there is no step in grip or yaw damping.

enum State { GRIP, ENTRY, HOLD, EXIT }

const TAP := 0.28  ## longest brake press that still counts as a tap

var t: CarTuning
var state := State.GRIP
var blend := 0.0
var side := 0.0  ## +1 sliding through a right-hander
var time := 0.0
var _brake_time := 0.0
var _counter := 0.0


func _init(tuning: CarTuning) -> void:
	t = tuning


func _go(s: State) -> void:
	state = s
	time = 0.0


func step(dt: float, v: float, angle: float, steer: float, throttle: float, brake: float, handbrake: bool, grounded: bool) -> void:
	time += dt
	var tapped := false
	if brake > 0.3:
		_brake_time += dt
	else:
		tapped = _brake_time > 0.0 and _brake_time < TAP
		_brake_time = 0.0
	var asks := v > 11.0 and grounded and absf(steer) > 0.15 and (handbrake or (tapped and throttle > 0.4 and absf(steer) > 0.45))
	match state:
		State.GRIP, State.EXIT:
			if asks:
				side = signf(steer)
				_go(State.ENTRY)
			elif state == State.EXIT and blend <= 0.0:
				_go(State.GRIP)
		State.ENTRY:
			if absf(angle) > t.drift_angle_min * 0.8 and signf(angle) == side:
				_go(State.HOLD)
			elif time > 0.9 and not handbrake:
				_go(State.EXIT)
		State.HOLD:
			_counter = _counter + dt if steer * side < -0.6 else 0.0
			if asks and signf(steer) != side and absf(angle) < t.drift_angle_min:
				side = signf(steer)  # flick into the other direction
				_go(State.ENTRY)
			elif (throttle < 0.15 and not handbrake) or v < 8.0 or _counter > 0.55 or (time > 0.4 and absf(angle) < 6.0) or not grounded:
				_go(State.EXIT)
	var want := 1.0 if state == State.ENTRY or state == State.HOLD else 0.0
	blend = move_toward(blend, want, dt / t.drift_blend_time * (1.0 if want > 0.0 else 0.7))


func active() -> bool:
	return state == State.ENTRY or state == State.HOLD


## Slide angle the player is asking for: steering into the corner opens it up, easing off closes it.
func target(steer: float, throttle: float) -> float:
	var into := clampf(steer * side * 0.5 + 0.5, 0.0, 1.0)
	return side * lerpf(t.drift_angle_min, t.drift_angle_max, into) * lerpf(0.55, 1.0, clampf(throttle * 1.4, 0.0, 1.0))
