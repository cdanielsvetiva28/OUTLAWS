class_name WorldPlan
extends RefCounted
## Decides what stands where in the 10 x 10 km open world. Everything is a pure function of the seed and the cell, so
## worker threads can plan any cell at any time and always get the same answer. Nothing here touches the scene tree.
##
## A cell is CELL metres square and centred on a crossing. Its four quadrants belong to the four blocks around it.

const CELL := 204.0  ## 17 dashes of the 12 m lane pattern, so markings meet at every cell border
const N := 24  ## cells run from -N to N: 49 x 204 m = 9 996 m
const HALF := 8.0  ## road half width
const PLOT := 22.4
const FRONT := 12.4  ## building line, metres from the road centre
const EDGE := 5100.0
enum Block { BUILT, PARK, LANDMARK, WATERFRONT }

var city: Dictionary
var rseed := 0
var landmarks := {}  # Vector2i block -> model name
var nav := AStar2D.new()
var _coast := PackedInt32Array()


func _init(id: String, data: Dictionary) -> void:
	city = data
	rseed = hash(id + "/world")
	var phase := float(rseed % 628) / 100.0
	for j in range(-N, N + 1):
		_coast.append(16 + roundi(3.0 * sin(j * 0.21 + phase) + 1.5 * sin(j * 0.53 + phase * 2.0)))
	var spots := [Vector2i(-3, 0), Vector2i(1, -3), Vector2i(-6, -4), Vector2i(4, 2), Vector2i(-1, 4)]
	for l: Dictionary in city.landmarks:
		if not l.get("span", false) and not spots.is_empty():
			landmarks[spots.pop_front()] = l.model
	_build_nav()


## Last land column of a row. East of it is the beach, then the sea.
func coast(j: int) -> int:
	return _coast[clampi(j, -N, N) + N]


func land(i: int, j: int) -> bool:
	return absi(i) <= N and absi(j) <= N and i <= coast(j)


func _hash(i: int, j: int, k: int) -> float:
	return float(hash(Vector4i(i, j, k, rseed)) & 0xffff) / 65535.0


## 1 downtown, about 0.7 at the marina, 0 in the suburbs.
func urban(x: float, z: float) -> float:
	var a := exp(-Vector2(x + 400.0, z).length_squared() / (2.0 * 1300.0 * 1300.0))
	var b := 0.75 * exp(-Vector2(x - coast(-7) * CELL, z + 1450.0).length_squared() / (2.0 * 700.0 * 700.0))
	return maxf(a, b)


## Is there a road from (i, j) to the next crossing in +x (axis 0) or +z (axis 1)?
## Every third line is an arterial and never broken; a side street always keeps its link to the nearest arterial.
func road(i: int, j: int, axis: int) -> bool:
	var i2 := i + int(axis == 0)
	var j2 := j + int(axis == 1)
	if not land(i, j) or not land(i2, j2):
		return false
	if (posmod(j, 3) == 0) if axis == 0 else (posmod(i, 3) == 0):
		return true
	if axis == 0 and posmod(i, 3) != 1:
		return true
	if i2 >= coast(j) - 1 or i2 >= coast(j2) - 1:
		return true
	return _hash(i, j, axis) > 0.05 + 0.45 * (1.0 - urban(i * CELL, j * CELL))


## Which arms this crossing has: 1 = +x, 2 = +z, 4 = -x, 8 = -z.
func arms(i: int, j: int) -> int:
	return int(road(i, j, 0)) | int(road(i, j, 1)) << 1 | int(road(i - 1, j, 0)) << 2 | int(road(i, j - 1, 1)) << 3


func block(bi: int, bj: int) -> Block:
	if landmarks.has(Vector2i(bi, bj)):
		return Block.LANDMARK
	if not (land(bi, bj) and land(bi + 1, bj) and land(bi, bj + 1) and land(bi + 1, bj + 1)):
		return Block.WATERFRONT
	var u := urban((bi + 0.5) * CELL, (bj + 0.5) * CELL)
	return Block.PARK if _hash(bi, bj, 7) < lerpf(0.16, 0.05, u) else Block.BUILT


# --- one cell ---------------------------------------------------------------

## Buildings of a cell: [Transform3D, size, colour, mesh kind, faces the street], in world space.
func buildings(i: int, j: int) -> Array:
	var out := []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(i, j, rseed))
	var lo: float = city.height[0]
	var hi: float = city.height[1]
	var o := Vector3(i * CELL, 0.0, j * CELL)
	for q in 4:
		var sx := 1.0 if q & 1 else -1.0
		var sz := 1.0 if q & 2 else -1.0
		if block(i if sx > 0.0 else i - 1, j if sz > 0.0 else j - 1) != Block.BUILT:
			continue
		var u := urban(o.x + sx * 60.0, o.z + sz * 60.0)
		for a in 4:
			for b in 4:
				var front := a == 0 or b == 0
				if rng.randf() < ((1.0 - u) * 0.40 if front else 1.0 - u * 0.55):
					continue
				var h := lerpf(lo, hi, pow(rng.randf(), 1.7)) * lerpf(0.5, 1.0, u)
				if rng.randf() < u * u * 0.40:
					h = maxf(h, lerpf(hi, city.downtown, rng.randf() * u))
				var w := PLOT - 0.06 if front and u > 0.35 else PLOT - rng.randf_range(1.5, 8.0)
				var d := rng.randf_range(15.0, PLOT - 0.1)
				# stand on the building line of whichever street the plot faces
				var on_x := a == 0 and (b > 0 or rng.randf() < 0.5)
				var x := FRONT + (d * 0.5 if on_x else (a + 0.5) * PLOT)
				var z := FRONT + ((b + 0.5) * PLOT if on_x else d * 0.5 if b == 0 else (b + 0.5) * PLOT)
				var face := Vector3(-sx, 0, 0) if on_x else Vector3(0, 0, -sz)
				var style: int = city.styles[rng.randi() % city.styles.size()]
				if h > hi * 1.15:
					style = 0 if rng.randf() < 0.7 else 1
				var kind: int = [0, 1, 1, 2][rng.randi() % 4] if h > 60.0 else 0
				var col := Color(city.palette[rng.randi() % city.palette.size()])
				col = col.lightened(rng.randf() * 0.12).darkened(rng.randf() * 0.18).srgb_to_linear()
				col.a = style / 4.0
				out.append([Transform3D(Basis.looking_at(face), o + Vector3(sx * x, -0.1, sz * z)), Vector3(w, h, d), col, kind, front, q])
	return out


## Everything the streamer needs to put a cell on screen, already packed for the GPU and the physics engine.
func detail(i: int, j: int) -> Dictionary:
	var list := buildings(i, j)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector4i(i, j, rseed, 1))
	var o := Vector3(i * CELL, 0.0, j * CELL)
	var bufs := [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	var faces := PackedVector3Array()
	var signs := PackedFloat32Array()
	for k in list.size():
		var b: Array = list[k]
		pack(bufs[b[3]], Transform3D((b[0] as Transform3D).basis * Basis.from_scale(b[1]), (b[0] as Transform3D).origin), b[2], custom(b[1], k))
		_walls(faces, b[0], b[1])
		if b[4]:
			_plan_signs(signs, b[0], b[1], rng)
	var lamps := PackedFloat32Array()
	var lights := PackedVector3Array()
	var trees := PackedFloat32Array()
	var mask := arms(i, j)
	for q in 4:
		if not mask & (1 << q):
			continue
		# arm frame: `out` runs away from the crossing, `side` across the road
		var out: Vector3 = [Vector3.RIGHT, Vector3.BACK, Vector3.LEFT, Vector3.FORWARD][q]
		var side := Vector3(-out.z, 0, out.x)
		for n in 2:
			var s := -1.0 if (n + q / 2) % 2 == 0 else 1.0
			var at := o + out * (34.0 + 46.0 * n) + side * s * 9.1 + Vector3.UP * 0.14
			var to := -side * s
			pack_plain(lamps, Transform3D(Basis(to, Vector3.UP, to.cross(Vector3.UP)), at))
			lights.append(at + to * 2.9 + Vector3.UP * 8.4)
		for n in 5:
			for s: float in [-1.0, 1.0]:
				if rng.randf() < 0.55:
					pack_plain(trees, _tree(o + out * (24.0 + 17.0 * n) + side * s * 10.7, rng))
	for q in 4:
		var sx := 1.0 if q & 1 else -1.0
		var sz := 1.0 if q & 2 else -1.0
		var kind := block(i if sx > 0.0 else i - 1, j if sz > 0.0 else j - 1)
		var u := urban(o.x + sx * 60.0, o.z + sz * 60.0)
		var n := 16 if kind == Block.PARK else 7 if kind == Block.WATERFRONT else int(6.0 * (1.0 - u)) if kind == Block.BUILT else 0
		for k in n:
			var p := o + Vector3(sx * rng.randf_range(14.0, 98.0), 0.14, sz * rng.randf_range(14.0, 98.0))
			if kind != Block.BUILT or list.all(func(b: Array) -> bool: return Vector2(b[0].origin.x - p.x, b[0].origin.z - p.z).length() > 17.0):
				pack_plain(trees, _tree(p, rng))
	return {"mask": mask, "buildings": bufs, "faces": faces, "signs": signs, "lamps": lamps, "lights": lights, "trees": trees}


## Far stand-in: one merged box per built quadrant plus every tower at its true size, so the skyline does not change
## when the detailed cell takes over.
func hlod(i: int, j: int) -> Array:
	var out := []
	var quads := [[], [], [], []]
	for b in buildings(i, j):
		if b[1].y > 42.0:
			out.append(b)
		else:
			quads[b[5]].append(b)
	for q in 4:
		if quads[q].size() < 3:
			out.append_array(quads[q])
			continue
		var h := 0.0
		for b: Array in quads[q]:
			h += b[1].y / quads[q].size()
		var c := FRONT + PLOT * 2.0
		var at := Vector3(i * CELL + (c if q & 1 else -c), -0.1, j * CELL + (c if q & 2 else -c))
		out.append([Transform3D(Basis(), at), Vector3(PLOT * 4.0, h, PLOT * 4.0), quads[q][0][2], 0, false, q])
	return out


func _tree(at: Vector3, rng: RandomNumberGenerator) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.85, 1.25)), at)


func _plan_signs(out: PackedFloat32Array, t: Transform3D, size: Vector3, rng: RandomNumberGenerator) -> void:
	if rng.randf() > city.signs * 0.8:
		return
	var hue: float = city.sign_hues[rng.randi() % city.sign_hues.size()] + rng.randf_range(-0.03, 0.03)
	var sh := rng.randf_range(3.0, minf(11.0, maxf(size.y * 0.45, 3.5)))
	var y := rng.randf_range(5.2, maxf(5.5, size.y * 0.6 - sh))
	var blade := t * Transform3D(Basis(Vector3.UP, PI * 0.5) * Basis.from_scale(Vector3(1.25, sh, 1)), Vector3(rng.randf_range(-0.46, 0.46) * size.x, y + sh * 0.5, -size.z * 0.5 - 0.85))
	_row(out, blade)
	out.append_array([1.25, sh, fposmod(hue, 1.0), float(rng.randi() % 97)])
	if size.y > 16.0 and rng.randf() < city.signs * 0.55:
		var bw := size.x * rng.randf_range(0.45, 0.8)
		var bh := bw * rng.randf_range(0.35, 0.6)
		_row(out, t * Transform3D(Basis(Vector3.UP, PI) * Basis.from_scale(Vector3(bw, bh, 1)), Vector3(0, minf(size.y - bh, 7.0 + rng.randf() * 9.0) + bh * 0.5, -size.z * 0.5 - 0.18)))
		out.append_array([bw, bh, fposmod(hue + 0.1, 1.0), float(rng.randi() % 97)])


# --- packing ----------------------------------------------------------------

static func custom(size: Vector3, k: int) -> Color:
	return Color(size.x, size.y, size.z, float(k % 61) + 40.0)


## MultiMesh buffer layout: three rows of basis + origin, then colour, then custom data.
static func _row(b: PackedFloat32Array, t: Transform3D) -> void:
	var x := t.basis.x
	var y := t.basis.y
	var z := t.basis.z
	var o := t.origin
	b.append_array([x.x, y.x, z.x, o.x, x.y, y.y, z.y, o.y, x.z, y.z, z.z, o.z])


static func pack(b: PackedFloat32Array, t: Transform3D, col: Color, cust: Color) -> void:
	_row(b, t)
	b.append_array([col.r, col.g, col.b, col.a, cust.r, cust.g, cust.b, cust.a])


static func pack_plain(b: PackedFloat32Array, t: Transform3D) -> void:
	_row(b, t)


## Collision only needs the walls, and only as high as a flying car.
func _walls(f: PackedVector3Array, t: Transform3D, size: Vector3) -> void:
	var up := Vector3.UP * minf(size.y, 14.0)
	var x := size.x * 0.5
	var z := size.z * 0.5
	var c := [t * Vector3(-x, -1, -z), t * Vector3(x, -1, -z), t * Vector3(x, -1, z), t * Vector3(-x, -1, z)]
	for k in 4:
		var a: Vector3 = c[k]
		var b: Vector3 = c[(k + 1) % 4]
		f.append_array([a, b, b + up, a, b + up, a + up])


# --- finding the way ----------------------------------------------------------

func node_id(i: int, j: int) -> int:
	return (i + N) * (2 * N + 1) + j + N


func cell_of(p: Vector3) -> Vector2i:
	return Vector2i(roundi(p.x / CELL), roundi(p.z / CELL))


func _build_nav() -> void:
	for i in range(-N, N + 1):
		for j in range(-N, N + 1):
			if land(i, j):
				nav.add_point(node_id(i, j), Vector2(i, j) * CELL)
	for i in range(-N, N + 1):
		for j in range(-N, N + 1):
			if road(i, j, 0):
				nav.connect_points(node_id(i, j), node_id(i + 1, j))
			if road(i, j, 1):
				nav.connect_points(node_id(i, j), node_id(i, j + 1))


## Nearest place on a road, facing as close to `dir` as the road allows. `offset` moves it to the right of the centre.
func snap(p: Vector3, dir: Vector3, offset := 0.0) -> Transform3D:
	var c := cell_of(p)
	c.y = clampi(c.y, -N, N)
	c.x = clampi(c.x, -N, coast(c.y))
	var o := Vector3(c.x, 0, c.y) * CELL
	var l := p - o
	var best := INF
	var out := Transform3D(Basis(), o)
	var mask := arms(c.x, c.y)
	for q in 4:
		if mask & (1 << q):
			var ax: Vector3 = [Vector3.RIGHT, Vector3.BACK, Vector3.LEFT, Vector3.FORWARD][q]
			var at := ax * clampf(l.dot(ax), 18.0, CELL * 0.5)
			var d := at.distance_to(Vector3(l.x, 0, l.z))
			if d < best:
				best = d
				var face := ax if ax.dot(dir) >= 0.0 else -ax
				out = Transform3D(Basis.looking_at(face), o + at + face.cross(Vector3.UP) * offset + Vector3.UP * 0.12)
	return out
