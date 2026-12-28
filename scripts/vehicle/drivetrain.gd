class_name Drivetrain
extends RefCounted
## Engine torque curve, turbo, automatic gearbox. All in SI units: N m, rad/s, m/s.

signal blew_off(boost: float)
signal shifted(gear: int)

const IDLE := 950.0
const LIMITER := 1.015  ## fuel cut, share of the redline

var t: CarTuning
var redline := 7000.0
var radius := 0.34
var ratios := PackedFloat32Array()  ## overall, engine to wheel
var peak_torque := 0.0
var gear := 1
var rpm := IDLE
var boost := 0.0  ## 0..1
var shift := 0.0  ## time left without drive
var _dump := -1.0
var _hold := 0.0


func _init(tuning: CarTuning, spec: Dictionary, power: float, boost_gain := 1.0) -> void:
	t = tuning
	redline = spec.redline
	radius = spec.radius
	var best := 0.0
	var at := 1.0
	for i in 101:
		if shape(i * 0.01) * i * 0.01 > best:
			best = shape(i * 0.01) * i * 0.01
			at = i * 0.01
	peak_torque = power / (best * redline * TAU / 60.0) * boost_gain
	# top gear puts peak power at top speed, with a little room under the limiter for tuned engines
	var n: int = spec.gears
	var last: float = redline * TAU / 60.0 * radius * minf(at, 0.93) / spec.top
	for i in n:
		# progressive steps: wide low gears, close high ones
		var f := float(i) / (n - 1)
		ratios.append(last * pow(t.ratio_spread, pow(1.0 - f, 1.25)))


## Torque at rpm / redline, share of peak.
func shape(x: float) -> float:
	var p := t.torque_curve
	if x <= p[0].x:
		return p[0].y
	for i in range(1, p.size()):
		if x <= p[i].x:
			return lerpf(p[i - 1].y, p[i].y, (x - p[i - 1].x) / (p[i].x - p[i - 1].x))
	return p[-1].y


## Drive force in top gear at a road speed, full throttle and full boost.
func top_force(v: float) -> float:
	var r := ratios[-1]
	return peak_torque * shape(v / radius * r * 60.0 / TAU / redline) * r * t.efficiency / radius


func gear_speed(g: int) -> float:
	return redline * TAU / 60.0 * radius / ratios[g - 1]


## Advances one step and returns the drive force at the wheels in newtons.
func step(dt: float, speed: float, throttle: float, launch: bool, nitro: float) -> float:
	var v := absf(speed)
	var road := v / radius * ratios[gear - 1] * 60.0 / TAU
	shift = maxf(shift - dt, 0.0)
	_hold = maxf(_hold - dt, 0.0)
	if shift <= 0.0 and _hold <= 0.0 and not launch:
		if gear < ratios.size() and road > redline * lerpf(0.72, 0.97, throttle):
			_change(gear + 1, t.shift_up_time)
		elif gear > 1 and v < gear_speed(gear - 1) * lerpf(0.50, 0.80, throttle):
			_change(gear - 1, t.shift_down_time)
		road = v / radius * ratios[gear - 1] * 60.0 / TAU
	# below walking pace the clutch slips and holds the engine up
	var clutch := IDLE + throttle * redline * (0.62 if launch else 0.42)
	var target := maxf(road, clutch if (launch or gear == 1) else IDLE)
	if shift > 0.0:
		target = maxf(road, IDLE)
	rpm = lerpf(rpm, minf(target, redline * 1.02), 1.0 - exp(-dt * 16.0))

	_spool(dt, throttle)
	if launch or shift > 0.0 or throttle <= 0.0:
		return 0.0
	var x := rpm / redline
	var torque := peak_torque * shape(x) * (1.0 - t.turbo_share + t.turbo_share * boost) * throttle * nitro
	if gear == ratios.size():
		torque *= clampf((LIMITER * redline * (1.08 if nitro > 1.0 else 1.0) - road) / (redline * 0.03), 0.0, 1.0)
	return torque * ratios[gear - 1] * t.efficiency / radius


func _change(g: int, time: float) -> void:
	gear = g
	shift = time
	_hold = time + 0.30  # no hunting between two gears
	shifted.emit(g)


func _spool(dt: float, throttle: float) -> void:
	if t.turbo_share <= 0.0:
		return
	var load := throttle if shift <= 0.0 else 0.0
	if load > 0.35:
		_dump = -1.0
		# exhaust flow grows with revs, so the turbo lags low down and answers quickly near the redline
		var flow := clampf((rpm / redline - t.spool_from) / 0.35, 0.0, 1.0)
		boost = move_toward(boost, load * flow, dt / t.spool_time * lerpf(0.35, 1.3, flow))
	elif boost > 0.02:
		if _dump < 0.0:
			_dump = t.blow_off_delay
		_dump -= dt
		if _dump <= 0.0:
			if boost > 0.35:
				blew_off.emit(boost)
			# a quick shift only loses part of the boost
			boost = maxf(boost * (0.55 if shift > 0.0 and throttle > 0.35 else 0.0), 0.0)
			_dump = 0.12
