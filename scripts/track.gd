class_name Track
extends RefCounted
## A closed street circuit: corner list -> evenly spaced samples, racing line and speed profile.

const ROAD_HALF := 8.0
const CURB := 12.0  ## barrier distance from the centreline
const STEP := 4.0
const LINE_LIMIT := 5.6

var pos := PackedVector3Array()
var tan := PackedVector3Array()
var right := PackedVector3Array()
var line := PackedFloat32Array()  ## racing line offset from the centre, + is right
var speed := PackedFloat32Array()  ## cornering speed for 1 g of grip, m/s
var length := 0.0
var step := STEP
var count := 0


## Traffic loops do not need a racing line: `solve` false skips it.
static func from_points(points: Array, solve := true) -> Track:
	var t := Track.new()
	t._build(points)
	if solve:
		t._solve_line()
	return t


func _build(points: Array) -> void:
	var n := points.size()
	var flat := PackedVector3Array()  # x, height, z
	for i in n:
		var a := _p(points[(i - 1 + n) % n])
		var b := _p(points[i])
		var c := _p(points[(i + 1) % n])
		var u := (b - a).normalized()
		var v := (c - b).normalized()
		var r: float = points[i][2]
		var h: float = points[i][3]
		var angle := acos(clampf(u.dot(v), -1.0, 1.0))
		var cut := r * tan(angle * 0.5)
		var side := signf(u.x * v.y - u.y * v.x)
		var inward := Vector2(-u.y, u.x) * side
		var centre := b - u * cut + inward * r
		var arc_steps := maxi(4, int(angle * r / 2.0))
		for q in arc_steps + 1:
			var f := angle * q / arc_steps
			var p := centre - inward * r * cos(f) + u * r * sin(f)
			flat.append(Vector3(p.x, h, p.y))
	# even resampling
	var cum := PackedFloat32Array([0.0])
	for i in flat.size():
		var d := flat[(i + 1) % flat.size()] - flat[i]
		cum.append(cum[i] + Vector2(d.x, d.z).length())
	length = cum[-1]
	count = int(length / STEP)
	step = length / count
	var seg := 0
	for i in count:
		var s := i * step
		while cum[seg + 1] < s:
			seg += 1
		var f := (s - cum[seg]) / maxf(cum[seg + 1] - cum[seg], 0.0001)
		pos.append(flat[seg].lerp(flat[(seg + 1) % flat.size()], f))
	# ease corner heights into flowing crests, without moving the plan
	for _pass in 60:
		var ys := PackedFloat32Array()
		for i in count:
			ys.append((pos[(i - 2 + count) % count].y + pos[(i - 1 + count) % count].y + pos[i].y * 2.0 + pos[(i + 1) % count].y + pos[(i + 2) % count].y) / 6.0)
		for i in count:
			pos[i].y = ys[i]
	for i in count:
		var d := (pos[(i + 1) % count] - pos[(i - 1 + count) % count]).normalized()
		tan.append(d)
		right.append(d.cross(Vector3.UP).normalized())
	line.resize(count)


func _p(a: Array) -> Vector2:
	return Vector2(a[0], a[1])


func _solve_line() -> void:
	## Relaxes an elastic band inside the kerbs: close to minimum curvature, cheap, stable.
	var o := PackedFloat32Array()
	o.resize(count)
	for it in 260:
		var k := 6 if it < 120 else 3 if it < 200 else 1
		for i in count:
			var a := (i - k + count) % count
			var b := (i + k) % count
			var mid := ((pos[a] + right[a] * o[a]) + (pos[b] + right[b] * o[b])) * 0.5
			o[i] = clampf(lerpf(o[i], (mid - pos[i]).dot(right[i]), 0.6), -LINE_LIMIT, LINE_LIMIT)
	line = o
	speed.resize(count)
	for i in count:
		speed[i] = sqrt(9.81 / maxf(absf(line_curvature(i)), 0.0008))


func line_curvature(i: int) -> float:
	var k := 3
	var a := line_point(i - k)
	var b := line_point(i)
	var c := line_point(i + k)
	var u := Vector2(b.x - a.x, b.z - a.z)
	var v := Vector2(c.x - b.x, c.z - b.z)
	return u.angle_to(v) / ((u.length() + v.length()) * 0.5)


func line_point(i: int) -> Vector3:
	i = posmod(i, count)
	return pos[i] + right[i] * line[i]


func _split(s: float) -> Array:
	var f := fposmod(s, length) / step
	var i := int(f) % count
	return [i, (i + 1) % count, f - int(f)]


func at(s: float, lateral := 0.0) -> Vector3:
	var q := _split(s)
	return (pos[q[0]] + right[q[0]] * lateral).lerp(pos[q[1]] + right[q[1]] * lateral, q[2])


func line_at(s: float) -> float:
	var q := _split(s)
	return lerpf(line[q[0]], line[q[1]], q[2])


func dir(s: float) -> Vector3:
	var q := _split(s)
	return tan[q[0]].lerp(tan[q[1]], q[2]).normalized()


func side(s: float) -> Vector3:
	var q := _split(s)
	return right[q[0]].lerp(right[q[1]], q[2]).normalized()


func frame(s: float, lateral := 0.0, up := 0.0) -> Transform3D:
	return Transform3D(Basis.looking_at(dir(s)), at(s, lateral) + Vector3.UP * up)


## Nearest point on the centreline: x = distance along the lap, y = signed offset (+ right).
## Pass the previous distance as `hint` to search locally.
func project(p: Vector3, hint := -1.0) -> Vector2:
	var best := INF
	var bi := 0
	if hint >= 0.0:
		var h := int(hint / step)
		for k in range(-12, 13):
			var i := posmod(h + k, count)
			var d := Vector2(p.x - pos[i].x, p.z - pos[i].z).length_squared()
			if d < best:
				best = d
				bi = i
	if hint < 0.0 or best > 900.0:
		best = INF
		for i in count:
			var d := Vector2(p.x - pos[i].x, p.z - pos[i].z).length_squared()
			if d < best:
				best = d
				bi = i
	var t2 := Vector2(tan[bi].x, tan[bi].z).normalized()
	var r2 := Vector2(right[bi].x, right[bi].z)
	var e := Vector2(p.x - pos[bi].x, p.z - pos[bi].z)
	return Vector2(fposmod(bi * step + e.dot(t2), length), e.dot(r2))
