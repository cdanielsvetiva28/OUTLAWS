class_name Pid
extends RefCounted
## PID controller with a filtered derivative and a clamped integral.

var kp: float
var ki: float
var kd: float
var limit: float  ## output range is -limit..limit
var _sum := 0.0
var _last := 0.0
var _rate := 0.0
var _fresh := true


func _init(p: float, i: float, d: float, out := 1.0) -> void:
	kp = p
	ki = i
	kd = d
	limit = out


func step(error: float, dt: float, gain := 1.0) -> float:
	if _fresh:
		_last = error
		_fresh = false
	_rate = lerpf(_rate, (error - _last) / dt, 1.0 - exp(-dt * 25.0))
	_last = error
	var raw := gain * (kp * error + kd * _rate) + _sum
	# only integrate while the output is not already saturated in that direction
	if absf(raw) < limit or signf(raw) != signf(error):
		_sum = clampf(_sum + ki * error * dt, -limit * 0.4, limit * 0.4)
	return clampf(raw, -limit, limit)


func reset() -> void:
	_sum = 0.0
	_rate = 0.0
	_fresh = true
