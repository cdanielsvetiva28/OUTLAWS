class_name Tyre
extends RefCounted
## Simplified Pacejka "Magic Formula" with load sensitivity and camber.
##   mu(a) = D sin(C atan(B a - E (B a - atan(B a))))
## Pure functions of the inputs, so the tests can sweep them.

var b := 0.0
var c := 0.0
var e := 0.0
var t: CarTuning


func _init(tuning: CarTuning) -> void:
	t = tuning
	c = t.shape_c
	e = t.curve_e
	# the peak is where the argument of the outer atan reaches tan(pi / 2C); solve x - E (x - atan x) for it
	var goal := tan(PI / (2.0 * c))
	var lo := 0.0
	var hi := 200.0
	for i in 60:
		var x := (lo + hi) * 0.5
		if x - e * (x - atan(x)) < goal:
			lo = x
		else:
			hi = x
	b = lo / t.peak_slip


## 0..1 of peak lateral grip at a slip angle in degrees.
func curve(slip_deg: float) -> float:
	var x := b * absf(slip_deg)
	return sin(c * atan(x - e * (x - atan(x))))


## Grip coefficient multiplier for wheel load `n` against its static load: doubling the weight does not double the grip.
func load_factor(n: float, rest: float) -> float:
	return clampf(1.0 - t.load_sensitivity * (n / maxf(rest, 1.0) - 1.0), 0.55, 1.2)


## `lean`: degrees the wheel leans into the corner (towards the force it is making).
func camber_factor(lean: float) -> float:
	var d := lean - t.camber_best
	return clampf(1.0 - t.camber_loss * d * d, 0.7, 1.0)
