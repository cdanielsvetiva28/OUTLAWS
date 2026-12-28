class_name RoadNav
extends Nav
## Follows an A* route over the open world's streets. The route is refreshed twice a second.

const CORNER := 13.0  ## radius a car can take a right-angle crossing at, m

var plan: WorldPlan
var path := PackedVector2Array()  # from the car to the goal, metres
var _wait := 0.0
var _here := Vector2.ZERO


func _init(p: WorldPlan) -> void:
	plan = p


func update(pos: Vector3, goal: Vector3, dt: float) -> void:
	_here = Vector2(pos.x, pos.z)
	_wait -= dt
	if _wait <= 0.0:
		_wait = 0.5
		_plan(_here, Vector2(goal.x, goal.z))
	# drop corners that have been passed
	while path.size() > 2 and (_here - path[1]).dot(path[2] - path[1]) > 0.0 and _here.distance_to(path[1]) < 22.0:
		path.remove_at(0)


func _plan(a: Vector2, b: Vector2) -> void:
	var ids := plan.nav.get_id_path(plan.nav.get_closest_point(a), plan.nav.get_closest_point(b), true)
	path = PackedVector2Array([a])
	for k in ids.size():
		path.append(plan.nav.get_point_position(ids[k]))
	path.append(b)
	# leave out a first or last crossing that would mean doubling back
	if path.size() > 3 and (path[1] - path[0]).dot(path[2] - path[1]) < 0.0:
		path.remove_at(1)
	if path.size() > 3 and (path[-2] - path[-3]).dot(path[-1] - path[-2]) < 0.0:
		path.remove_at(path.size() - 2)


func aim(look: float, offset: float) -> Vector3:
	var at := _here
	var dir := Vector2.ZERO
	for k in range(1, path.size()):
		# project onto the first leg, so the car converges on the street instead of on its own position
		if k == 1 and path.size() > 1:
			var l := (path[1] - at)
			if l.length() < 0.5:
				continue
		var d := at.distance_to(path[k])
		dir = (path[k] - at).normalized()
		if d >= look or k == path.size() - 1:
			at += dir * minf(look, d)
			break
		look -= d
		at = path[k]
	at += Vector2(-dir.y, dir.x) * offset
	return Vector3(at.x, 0.1, at.y)


func gap() -> float:
	var d := 0.0
	for k in range(1, path.size()):
		d += path[k - 1].distance_to(path[k])
	return d


func limit(v: float, grip: float) -> float:
	var brake := minf(grip, 1.4) * 9.81 * 0.75
	var out := 200.0
	var d := 0.0
	for k in range(1, path.size() - 1):
		d += (path[k] - (path[k - 1] if k > 1 else _here)).length()
		if d > v * v / (2.0 * brake) + 40.0:
			break
		var turn := absf((path[k] - path[k - 1]).angle_to(path[k + 1] - path[k]))
		if turn > 0.35:
			var vc := sqrt(grip * 9.81 * CORNER / clampf(turn / (PI * 0.5), 0.3, 1.5)) * 0.92
			out = minf(out, sqrt(vc * vc + 2.0 * brake * maxf(d - 14.0, 0.0)))
	return out
