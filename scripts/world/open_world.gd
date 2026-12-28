class_name OpenWorld
extends CityBuilder
## The 10 x 10 km world. Three levels of detail, and no loading screen after the first:
##   near   7 x 7 cells round the player: kerbs, instanced buildings, signs, lamps, trees, collision
##   HLOD   the rest of the city as merged blocks and full-size towers, always resident
##   far    hills, coast and sea out to 20 km, one static mesh each
## Worker threads plan cells; the main thread only creates nodes, at most one cell per frame.

const LOAD := 3  ## near ring radius, cells
const KEEP := 4  ## a cell is dropped only beyond this, so driving along a border does not thrash
const REGION := 7
const FAR := 20000.0
const LOT := 176.0  ## widest landmark that fits between two streets

var plan: WorldPlan
var focus: Vehicle
var cells := {}  # Vector2i -> Node3D
var worst_attach := 0.0  ## ms, for the streaming test
var _jobs := {}  # Vector2i -> task id
var _done := {}  # Vector2i -> detail, filled by workers
var _lock := Mutex.new()
var _hlod := {}  # Vector2i -> [[MultiMesh, index, Transform3D], ...]
var _tiles := {}  # arms mask -> [road mesh, pavement mesh, [shapes]]
var _box: Array[Mesh] = []
var _facade: ShaderMaterial
var _sign_mat: ShaderMaterial
var _lamp: Mesh
var _tree_mesh: Mesh
var _quad := QuadMesh.new()
var _paving: Material
var _kerb: Material


func build(city_id: String, data: Dictionary, _t: Track) -> void:
	id = city_id
	city = data
	night = city.night
	plan = WorldPlan.new(city_id, city)
	_make_road_material()
	_paving = _pbr("paving", 0.42, Color.WHITE, city.wetness)
	_kerb = _pbr("concrete", 0.5, Color(0.9, 0.9, 0.9), city.wetness)
	_facade = _facade_material()
	_sign_mat = ShaderMaterial.new()
	_sign_mat.shader = SIGN
	_sign_mat.set_shader_parameter("night", clampf(night * 1.1, 0.0, 1.0))
	_quad.size = Vector2.ONE
	_box = [_box_mesh(), _setback_mesh(), _round_mesh()]
	_lamp = _mesh_of("lamp")
	_tree_mesh = _mesh_of(city.tree)
	_base()
	_beach()
	_sea()
	_hills()
	_place_landmarks()
	_build_hlod()


## Where the player starts: an arterial just south of downtown, in the correct lane.
func start() -> Transform3D:
	return Transform3D(Basis(), Vector3(-3 * WorldPlan.CELL + (-4.0 if city.drive_left else 4.0), 0.12, 3 * WorldPlan.CELL + 100.0))


## Blocks until everything within `radius` cells is in place. Only used before the first frame.
func preload_around(p: Vector3, radius := 2) -> void:
	var c := plan.cell_of(p)
	var todo: Array[Vector2i] = []
	for x in range(-radius, radius + 1):
		for z in range(-radius, radius + 1):
			if plan.land(c.x + x, c.y + z):
				todo.append(c + Vector2i(x, z))
	var got := []
	got.resize(todo.size())
	var g := WorkerThreadPool.add_group_task(func(k: int) -> void: got[k] = plan.detail(todo[k].x, todo[k].y), todo.size(), -1, true)
	WorkerThreadPool.wait_for_group_task_completion(g)
	for k in todo.size():
		_attach(todo[k], got[k])


func _process(_dt: float) -> void:
	if focus:
		_stream()


func _stream() -> void:
	var p := focus.global_position
	var c := plan.cell_of(p)
	# finished plans: one cell a frame
	_lock.lock()
	var ready := _done.keys()
	_lock.unlock()
	if not ready.is_empty():
		var k: Vector2i = ready[0]
		_lock.lock()
		var d: Dictionary = _done[k]
		_done.erase(k)
		_lock.unlock()
		WorkerThreadPool.wait_for_task_completion(_jobs[k])
		_jobs.erase(k)
		if maxi(absi(k.x - c.x), absi(k.y - c.y)) <= KEEP and not cells.has(k):
			var t := Time.get_ticks_usec()
			_attach(k, d)
			worst_attach = maxf(worst_attach, (Time.get_ticks_usec() - t) / 1000.0)
	else:
		for k: Vector2i in cells:
			if maxi(absi(k.x - c.x), absi(k.y - c.y)) > KEEP:
				_detach(k)
				break
	# ask for what is missing, cells ahead of the car first
	if _jobs.size() >= 4:
		return
	var lead := p + focus.linear_velocity * 2.0
	var best := INF
	var pick := Vector2i.ZERO
	for x in range(-LOAD, LOAD + 1):
		for z in range(-LOAD, LOAD + 1):
			var k := c + Vector2i(x, z)
			if cells.has(k) or _jobs.has(k) or not plan.land(k.x, k.y):
				continue
			var d := Vector2(k.x * WorldPlan.CELL - lead.x, k.y * WorldPlan.CELL - lead.z).length_squared()
			if d < best:
				best = d
				pick = k
	if best < INF:
		_jobs[pick] = WorkerThreadPool.add_task(_work.bind(pick))


func _work(k: Vector2i) -> void:
	var d := plan.detail(k.x, k.y)
	_lock.lock()
	_done[k] = d
	_lock.unlock()


func _exit_tree() -> void:
	for k: Vector2i in _jobs:
		WorkerThreadPool.wait_for_task_completion(_jobs[k])
	_jobs.clear()


func _attach(k: Vector2i, d: Dictionary) -> void:
	var o := Vector3(k.x, 0, k.y) * WorldPlan.CELL
	var root := Node3D.new()
	var tile: Array = _tile(d.mask)
	for m in 2:
		var mi := MeshInstance3D.new()
		mi.mesh = tile[m]
		mi.position = o
		mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		if m == 0:
			mi.layers = PlanarMirror.LAYER
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
	var kerbs := StaticBody3D.new()
	kerbs.name = "Floor"
	kerbs.position = o
	for s: Shape3D in tile[2]:
		var cs := CollisionShape3D.new()
		cs.shape = s
		kerbs.add_child(cs)
	root.add_child(kerbs)
	if not d.faces.is_empty():
		var body := StaticBody3D.new()
		var pm := PhysicsMaterial.new()
		pm.friction = 0.05
		body.physics_material_override = pm
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(d.faces)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		root.add_child(body)
	for m in 3:
		_instances(root, _box[m], d.buildings[m], 20, _facade)
	_instances(root, _quad, d.signs, 16, _sign_mat, false)
	_instances(root, _lamp, d.lamps, 12, null)
	_instances(root, _tree_mesh, d.trees, 12, null)
	if night > 0.15:
		for at: Vector3 in d.lights:
			var l := SpotLight3D.new()
			l.position = at
			l.rotation_degrees.x = -90
			l.spot_range = 17.0
			l.spot_angle = 66.0
			l.spot_attenuation = 0.9
			l.light_energy = 9.0 * night
			l.light_color = Color(1.0, 0.80, 0.55)
			l.light_volumetric_fog_energy = 0.6
			l.distance_fade_enabled = true
			l.distance_fade_begin = 150.0
			l.distance_fade_length = 40.0
			root.add_child(l)
	add_child(root)
	cells[k] = root
	_show_hlod(k, false)


func _detach(k: Vector2i) -> void:
	cells[k].queue_free()
	cells.erase(k)
	_show_hlod(k, true)


func _instances(root: Node3D, mesh: Mesh, buf: PackedFloat32Array, stride: int, mat: Material, shadows := true) -> void:
	if buf.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = stride == 20
	mm.use_custom_data = stride > 12
	mm.mesh = mesh
	mm.instance_count = buf.size() / stride
	mm.buffer = buf
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


# --- street tiles -------------------------------------------------------------

## The sixteen possible crossings share their meshes and collision shapes across the whole world.
func _tile(mask: int) -> Array:
	if not _tiles.has(mask):
		_tiles[mask] = [_street(mask), _pavement(mask), _kerb_shapes(mask)]
	return _tiles[mask]


## One flat rectangle. uv: which local axis runs across the lane; plain: no markings.
func _slab(st: SurfaceTool, x0: float, x1: float, z0: float, z1: float, y: float, along_x: bool, plain: float) -> void:
	for p: Vector2 in [Vector2(x0, z1), Vector2(x0, z0), Vector2(x1, z1), Vector2(x1, z1), Vector2(x0, z0), Vector2(x1, z0)]:
		st.set_normal(Vector3.UP)
		st.set_tangent(Plane(Vector3.RIGHT, 1.0))
		st.set_uv(Vector2(p.y, p.x) if along_x else p)
		st.set_uv2(Vector2(WorldPlan.HALF, plain))
		st.add_vertex(Vector3(p.x, y, p.y))


func _street(mask: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := WorldPlan.HALF
	var e := WorldPlan.CELL * 0.5
	_slab(st, -14, 14, -14, 14, -0.002, false, 1.0)
	# arms in two lengths, so per-vertex interpolation stays precise
	for part: Array in [[14.0, 58.0], [58.0, e]]:
		if mask & 1:
			_slab(st, part[0], part[1], -h, h, 0.0, true, 0.0)
		if mask & 2:
			_slab(st, -h, h, part[0], part[1], 0.0, false, 0.0)
		if mask & 4:
			_slab(st, -part[1], -part[0], -h, h, 0.0, true, 0.0)
		if mask & 8:
			_slab(st, -h, h, -part[1], -part[0], 0.0, false, 0.0)
	st.set_material(road_material)
	return st.commit()


## Street edge of a quadrant, from one street round the corner to the other.
func _corner(inset: float) -> PackedVector2Array:
	var h := WorldPlan.HALF + inset
	var e := WorldPlan.CELL * 0.5
	var out := PackedVector2Array([Vector2(h, e)])
	for k in 7:
		var a := PI + k * PI / 12.0
		out.append(Vector2(14, 14) + Vector2(cos(a), sin(a)) * (14.0 - h))
	out.append(Vector2(e, h))
	return out


func _pavement(mask: int) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var top := SurfaceTool.new()
	var side := SurfaceTool.new()
	top.begin(Mesh.PRIMITIVE_TRIANGLES)
	side.begin(Mesh.PRIMITIVE_TRIANGLES)
	var e := WorldPlan.CELL * 0.5
	var tri := func(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, want: Vector3) -> void:
		# order the corners so the face looks along `want`
		var n := (c - a).cross(b - a)
		var list := [a, b, c] if n.dot(want) > 0.0 else [a, c, b]
		for p: Vector3 in list:
			st.set_normal(want)
			st.set_tangent(Plane(Vector3.RIGHT if want.y > 0.5 else Vector3.UP.cross(want), 1.0))
			st.set_uv(Vector2(p.x, p.z) if want.y > 0.5 else Vector2(p.x + p.z, p.y))
			st.add_vertex(p)
	var strip := func(a: Vector2, b: Vector2, out: Vector2) -> void:
		# a 0.24 m kerb stone: face, then top edge
		var n := Vector3(out.x, 0, out.y)
		var a0 := Vector3(a.x, -0.05, a.y)
		var b0 := Vector3(b.x, -0.05, b.y)
		var up := Vector3.UP * 0.20
		tri.call(side, a0, b0, b0 + up, n)
		tri.call(side, a0, b0 + up, a0 + up, n)
		var back := -n * 0.24
		tri.call(side, a0 + up, b0 + up, b0 + up + back, Vector3.UP)
		tri.call(side, a0 + up, b0 + up + back, a0 + up + back, Vector3.UP)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var f := Vector2(sx, sz)
			var chain := _corner(0.0)
			var hub := Vector3(e * sx, 0.14, e * sz)
			for k in chain.size() - 1:
				var a := chain[k] * f
				var b := chain[k + 1] * f
				tri.call(top, hub, Vector3(a.x, 0.14, a.y), Vector3(b.x, 0.14, b.y), Vector3.UP)
				var t := chain[k + 1] - chain[k]
				strip.call(a, b, (Vector2(t.y, -t.x).normalized() * f) if Vector2(t.y, -t.x).dot(Vector2(-1, -1)) > 0.0 else (Vector2(-t.y, t.x).normalized() * f))
	# a missing arm is paved over
	for q in 4:
		if mask & (1 << q):
			continue
		var ax: Vector2 = [Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1)][q]
		var sd := Vector2(-ax.y, ax.x)
		var a := ax * WorldPlan.HALF - sd * 14.0
		var b := ax * WorldPlan.HALF + sd * 14.0
		var c := ax * e + sd * 14.0
		var d := ax * e - sd * 14.0
		tri.call(top, Vector3(a.x, 0.142, a.y), Vector3(b.x, 0.142, b.y), Vector3(c.x, 0.142, c.y), Vector3.UP)
		tri.call(top, Vector3(a.x, 0.142, a.y), Vector3(c.x, 0.142, c.y), Vector3(d.x, 0.142, d.y), Vector3.UP)
		strip.call(a, b, -ax)
	top.set_material(_paving)
	top.commit(mesh)
	side.set_material(_kerb)
	side.commit(mesh)
	return mesh


## Convex slabs with a half-metre ramp at the kerb, like the circuits have.
func _kerb_shapes(mask: int) -> Array:
	var out := []
	var e := WorldPlan.CELL * 0.5
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var pts := PackedVector3Array()
			for lift: Array in [[0.0, -0.02], [0.5, 0.14]]:
				for p in _corner(lift[0]):
					pts.append(Vector3(p.x * sx, lift[1], p.y * sz))
				pts.append(Vector3(e * sx, lift[1], e * sz))
			var c := ConvexPolygonShape3D.new()
			c.points = pts
			out.append(c)
	for q in 4:
		if mask & (1 << q):
			continue
		var ax: Vector3 = [Vector3.RIGHT, Vector3.BACK, Vector3.LEFT, Vector3.FORWARD][q]
		var sd := ax.cross(Vector3.UP)
		var pts := PackedVector3Array()
		for lift: Array in [[8.0, -0.02], [8.5, 0.14]]:
			for w: float in [-14.0, 14.0]:
				pts.append(ax * lift[0] + sd * w + Vector3.UP * lift[1])
				pts.append(ax * e + sd * w + Vector3.UP * lift[1])
		var c := ConvexPolygonShape3D.new()
		c.points = pts
		out.append(c)
	return out


# --- always resident ------------------------------------------------------------

## Solid ground under every land cell, so nothing can fall through a cell that is still streaming in, plus the distant
## street grid.
func _base() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	var land := SurfaceTool.new()
	var road := SurfaceTool.new()
	land.begin(Mesh.PRIMITIVE_TRIANGLES)
	road.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := WorldPlan.CELL
	var h := WorldPlan.HALF
	for j in range(-WorldPlan.N, WorldPlan.N + 1):
		var east := plan.coast(j) * c + c * 0.5
		var west := -WorldPlan.N * c - c * 0.5
		var cs := CollisionShape3D.new()
		var b := BoxShape3D.new()
		b.size = Vector3(east - west, 4.0, c)
		cs.shape = b
		cs.position = Vector3((east + west) * 0.5, -2.0, j * c)
		body.add_child(cs)
		_slab(land, west, east, j * c - c * 0.5, j * c + c * 0.5, -0.30, false, 1.0)
		for i in range(-WorldPlan.N, WorldPlan.N + 1):
			if plan.road(i, j, 0):
				_slab(road, i * c, i * c + c, j * c - h, j * c + h, -0.16, false, 1.0)
			if plan.road(i, j, 1):
				_slab(road, i * c - h, i * c + h, j * c, j * c + c, -0.16, false, 1.0)
	var pm := PhysicsMaterial.new()
	pm.friction = 0.6
	body.physics_material_override = pm
	add_child(body)
	land.set_material(_pbr("concrete", 0.12, Color(0.40, 0.42, 0.38), city.wetness * 0.5))
	road.set_material(_pbr("asphalt", 0.33, Color(0.9, 0.9, 0.9), city.wetness))
	for st: SurfaceTool in [land, road]:
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


## Sand falls away with the distance to the nearest land cell. That is one continuous function, so cells always meet.
func _shore(x: float, z: float) -> float:
	var c := WorldPlan.CELL
	var at := plan.cell_of(Vector3(x, 0, z))
	var d := INF
	for i in range(at.x - 1, at.x + 2):
		for j in range(at.y - 1, at.y + 2):
			if plan.land(i, clampi(j, -WorldPlan.N, WorldPlan.N)):
				d = minf(d, Vector2(maxf(absf(x - i * c) - c * 0.5, 0.0), maxf(absf(z - j * c) - c * 0.5, 0.0)).length())
	return -5.0 * smoothstep(0.0, 130.0, minf(d, 130.0)) + 0.14


func _beach() -> void:
	const K := 12
	var c := WorldPlan.CELL
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := PackedVector3Array()
	for j in range(-WorldPlan.N, WorldPlan.N + 1):
		for i in range(plan.coast(j) + 1, plan.coast(j) + 9):
			var by_land := false
			for a in range(-1, 2):
				for b in range(-1, 2):
					by_land = by_land or plan.land(i + a, j + b)
			if not by_land:
				continue
			var g := []
			for a in K + 1:
				for b in K + 1:
					var x := i * c - c * 0.5 + a * c / K
					var z := j * c - c * 0.5 + b * c / K
					g.append(Vector3(x, _shore(x, z), z))
			for a in K:
				for b in K:
					var p := a * (K + 1) + b
					for v: int in [p + 1, p, p + K + 2, p + K + 2, p, p + K + 1]:
						st.set_uv(Vector2(g[v].x, g[v].z))
						st.add_vertex(g[v])
						faces.append(g[v])
	st.generate_normals()
	st.generate_tangents()
	st.set_material(_pbr("concrete", 0.21, Color(1.35, 1.12, 0.80)))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	add_child(mi)
	var body := StaticBody3D.new()
	body.name = "Floor"
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	cs.shape = shape
	body.add_child(cs)
	add_child(body)


func _sea() -> void:
	var mi := MeshInstance3D.new()
	var p := PlaneMesh.new()
	p.size = Vector2(FAR * 2.0, FAR * 2.0)
	p.subdivide_width = 40
	p.subdivide_depth = 40
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/ocean.gdshader")
	m.set_shader_parameter("noise", _tex("puddle_noise"))
	p.material = m
	mi.mesh = p
	mi.position = Vector3(0, -1.6, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## Hills from the edge of the map to 20 km on every side but the sea.
func _hills() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = plan.rseed & 0xffff
	noise.frequency = 0.00022
	noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	noise.fractal_octaves = 5
	const A := 320
	const R := 40
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var g := PackedVector3Array()
	for r in R + 1:
		var s := lerpf(4998.0, FAR, pow(float(r) / R, 1.6))
		for a in A:
			# walk round a square, so the inner edge fits the map exactly
			var t := float(a) / A * 4.0
			var k := int(t)
			var f := (t - k) * 2.0 - 1.0
			var p: Vector2 = [Vector2(f, -1), Vector2(1, f), Vector2(-f, 1), Vector2(-1, -f)][k] * s
			var shore := plan.coast(roundi(p.y / WorldPlan.CELL)) * WorldPlan.CELL + 102.0
			var ground := 1.0 - smoothstep(shore - 500.0, shore + 60.0, p.x)
			var rise := smoothstep(0.0, 4200.0, s - 4998.0)
			var y := (noise.get_noise_2d(p.x, p.y) * 0.5 + 0.5) * rise * 780.0
			g.append(Vector3(p.x, lerpf(-9.0, y - 0.3, ground), p.y))
	for r in R:
		for a in A:
			var b := (a + 1) % A
			for v: int in [r * A + a, r * A + b, (r + 1) * A + a, (r + 1) * A + a, r * A + b, (r + 1) * A + b]:
				var h := g[v].y
				var dry := Color(city.palette[0]).lerp(Color(0.20, 0.26, 0.12), 0.75)
				st.set_color(dry.lerp(Color(0.34, 0.31, 0.27), smoothstep(180.0, 520.0, h)).srgb_to_linear())
				st.add_vertex(g[v])
	st.generate_normals()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(m)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _place_landmarks() -> void:
	for b: Vector2i in plan.landmarks:
		var node := (load("res://assets/landmarks/%s.glb" % plan.landmarks[b]) as PackedScene).instantiate() as Node3D
		_light_up(node)
		add_child(node)
		# centre the footprint on the block and shrink the few that are wider than one, so nothing stands in a street
		var box := AABB()
		for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
			var part := mi.global_transform * mi.get_aabb()
			box = part if box.size == Vector3.ZERO else box.merge(part)
		var fit := minf(1.0, LOT / maxf(box.size.x, box.size.z))
		var mid := box.get_center() * fit
		node.scale = Vector3.ONE * fit
		node.position = Vector3((b.x + 0.5) * WorldPlan.CELL - mid.x, 0.0, (b.y + 0.5) * WorldPlan.CELL - mid.z)
		var faces := PackedVector3Array()
		for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
			for p in mi.mesh.get_faces():
				faces.append(mi.global_transform * p)
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		cs.shape = shape
		body.add_child(cs)
		add_child(body)


func _build_hlod() -> void:
	var list: Array[Vector2i] = []
	for i in range(-WorldPlan.N, WorldPlan.N + 1):
		for j in range(-WorldPlan.N, WorldPlan.N + 1):
			if plan.land(i, j):
				list.append(Vector2i(i, j))
	var got := []
	got.resize(list.size())
	var g := WorkerThreadPool.add_group_task(func(k: int) -> void: got[k] = plan.hlod(list[k].x, list[k].y), list.size(), -1, true)
	WorkerThreadPool.wait_for_group_task_completion(g)
	var bins := {}  # Vector3i(region x, region z, mesh) -> [[cell, building], ...]
	for k in list.size():
		for b: Array in got[k]:
			var key := Vector3i(floori(list[k].x / float(REGION)), floori(list[k].y / float(REGION)), b[3])
			if not bins.has(key):
				bins[key] = []
			bins[key].append([list[k], b])
			building_count += 1
	for key: Vector3i in bins:
		var buf := PackedFloat32Array()
		var refs := []
		for e: Array in bins[key]:
			var b: Array = e[1]
			var t := Transform3D((b[0] as Transform3D).basis * Basis.from_scale(b[1]), (b[0] as Transform3D).origin)
			WorldPlan.pack(buf, t, b[2], WorldPlan.custom(b[1], refs.size()))
			refs.append([e[0], t])
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _box[key.z]
		mm.instance_count = refs.size()
		mm.buffer = buf
		_add_multimesh(mm, _facade, false)
		for n in refs.size():
			if not _hlod.has(refs[n][0]):
				_hlod[refs[n][0]] = []
			_hlod[refs[n][0]].append([mm, n, refs[n][1]])


## Swaps the stand-in for the real cell in the same frame.
func _show_hlod(k: Vector2i, on: bool) -> void:
	for e: Array in _hlod.get(k, []):
		e[0].set_instance_transform(e[1], e[2] if on else Transform3D(Basis.from_scale(Vector3.ONE * 0.001), Vector3(e[2].origin.x, -50.0, e[2].origin.z)))


func ray_triangles() -> PackedVector3Array:
	return PackedVector3Array()
