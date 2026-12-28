class_name Nav
extends RefCounted
## What a police unit needs from the road: a point to steer at and a safe speed. TrackNav follows a circuit's spline,
## RoadNav (scripts/world/road_nav.gd) an A* route over the open world's streets.


func update(_pos: Vector3, _goal: Vector3, _dt: float) -> void:
	pass


## Point `look` metres further along the route, moved sideways by `offset`.
func aim(_look: float, _offset: float) -> Vector3:
	return Vector3.ZERO


## Fastest speed that still lets a car with this much grip (in g) make the corners ahead.
func limit(_v: float, _grip: float) -> float:
	return 100.0


## Metres along the road to the goal. Negative: it is behind.
func gap() -> float:
	return 0.0


class TrackNav:
	extends Nav
	var track: Track
	var s := 0.0
	var _goal := 0.0

	func _init(t: Track, at: float) -> void:
		track = t
		s = at
		_goal = at

	func update(pos: Vector3, goal: Vector3, _dt: float) -> void:
		s = track.project(pos, s).x
		_goal = track.project(goal, _goal).x

	func aim(look: float, offset: float) -> Vector3:
		return track.at(s + look, clampf(track.line_at(s + look) + offset, -6.4, 6.4))

	func gap() -> float:
		return fposmod(_goal - s + track.length * 0.5, track.length) - track.length * 0.5

	func limit(v: float, grip: float) -> float:
		var out := 200.0
		var brake := minf(grip, 1.4) * 9.81 * 0.8
		var d := 0.0
		while d < v * v / (2.0 * brake) + 25.0:
			var vc: float = track.speed[int((s + d) / track.step) % track.count] * sqrt(grip * 0.92)
			out = minf(out, sqrt(vc * vc + 2.0 * brake * maxf(d - 4.0, 0.0)))
			d += track.step
		return out
