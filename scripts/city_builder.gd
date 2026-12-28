class_name CityBuilder
extends Node3D
## Builds a city around a Track: road, pavements, barriers, instanced buildings, signs, lamps, landmarks, probes.

const FACADE := preload("res://shaders/facade.gdshader")
const SIGN := preload("res://shaders/sign.gdshader")
const ROAD := preload("res://shaders/road.gdshader")
const CHUNK := 110.0

var track: Track
var city: Dictionary
var id: String
var night := 0.0
var road_material: ShaderMaterial
var road_meshes: Array[MeshInstance3D] = []
var probes: Array[ReflectionProbe] = []
var building_count := 0
var _solids: Array[Transform3D] = []  # building boxes for ray tracing
var _solid_nodes: Array[Node3D] = []
var _rng := RandomNumberGenerator.new()
var _taken: Array[Vector3] = []  # x, z, radius
var _glow := {}


func build(city_id: String, data: Dictionary, t: Track) -> void:
	id = city_id
	city = data
	track = t
	night = city.night
	_rng.seed = hash(city_id)
	_road()
	_ground()
	_landmarks()
	_buildings()
	_furniture()
	_start_line()
	_probes()


func _tex(nm: String) -> Texture2D:
	return load("res://assets/textures/%s.png" % nm)


func _pbr(nm: String, uv: float, tint := Color.WHITE, wet := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = _tex(nm + "_albedo")
	m.albedo_color = tint.darkened(wet * 0.35)
	m.normal_enabled = true
	m.normal_texture = _tex(nm + "_normal")
	m.orm_texture = null
	m.roughness_texture = _tex(nm + "_orm")
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.roughness = lerpf(1.0, 0.45, wet)
	m.ao_enabled = true
	m.ao_texture = _tex(nm + "_orm")
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.uv1_scale = Vector3(uv, uv, uv)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


# --- road -------------------------------------------------------------------

func _make_road_material() -> void:
	road_material = ShaderMaterial.new()
	road_material.shader = ROAD
	road_material.set_shader_parameter("albedo_tex", _tex("asphalt_albedo"))
	road_material.set_shader_parameter("normal_tex", _tex("asphalt_normal"))
	road_material.set_shader_parameter("orm_tex", _tex("asphalt_orm"))
	road_material.set_shader_parameter("puddle_noise", _tex("puddle_noise"))
	road_material.set_shader_parameter("wetness", city.wetness)
	road_material.set_shader_parameter("puddle_amount", city.puddles)
	road_material.set_shader_parameter("ripple_strength", city.rain)
	road_material.set_shader_parameter("lanes", 4)
	if city.drive_left:
		road_material.set_shader_parameter("centre_color", Color(0.86, 0.86, 0.82))


func _road() -> void:
	_make_road_material()
	var paving := _pbr("paving", 0.42, Color.WHITE, city.wetness)
	var kerb := _pbr("concrete", 0.5, Color(0.9, 0.9, 0.9), city.wetness)

	var per := int(CHUNK / track.step)
	var i := 0
	var h := Track.ROAD_HALF
	var c := Track.CURB
	while i < track.count:
		var n := mini(per, track.count - i)
		var r := _ribbon(i, n, [Vector2(-h, 0), Vector2(-h * 0.5, 0.05), Vector2(0, 0.09), Vector2(h * 0.5, 0.05), Vector2(h, 0)], road_material, true)
		road_meshes.append(r)
		for s in [-1.0, 1.0]:
			var edge := [Vector2(s * h, -0.02), Vector2(s * (h + 0.10), 0.13), Vector2(s * (h + 0.34), 0.14)]
			var walk := [Vector2(s * (h + 0.34), 0.14), Vector2(s * (c + 3.2), 0.18)]
			var skirt := [Vector2(s * (c + 3.2), 0.18), Vector2(s * (c + 3.4), -16.0)]
			for part: Array in [[edge, kerb], [walk, paving], [skirt, kerb]]:
				var pts: Array = part[0]
				if s < 0.0:
					pts = pts.duplicate()
					pts.reverse()
				_ribbon(i, n, pts, part[1], false)
		i += n
	_collision()


## Sweeps a left-to-right profile (x across, y up) along samples [from, from + n].
func _ribbon(from: int, n: int, prof: Array, mat: Material, is_road: bool) -> MeshInstance3D:
	var v := PackedVector3Array()
	var nm := PackedVector3Array()
	var tg := PackedFloat32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	var m := prof.size()
	# dash pattern is 12 m, so stretch V until it closes exactly at the start line
	var vscale := roundf(track.length / 12.0) * 12.0 / track.length
	for j in n + 1:
		var k := (from + j) % track.count
		var s := (from + j) * track.step
		for q in m:
			var a: Vector2 = prof[maxi(q - 1, 0)]
			var b: Vector2 = prof[mini(q + 1, m - 1)]
			var across := (track.right[k] * (b.x - a.x) + Vector3.UP * (b.y - a.y)).normalized()
			v.append(track.pos[k] + track.right[k] * prof[q].x + Vector3.UP * prof[q].y)
			nm.append(across.cross(track.tan[k]).normalized())
			tg.append_array([across.x, across.y, across.z, 1.0])
			uv.append(Vector2(prof[q].x, s * vscale) if is_road else Vector2(prof[q].x + prof[q].y, s))
			uv2.append(Vector2(Track.ROAD_HALF, 0))
	for j in n:
		for q in m - 1:
			var a := j * m + q
			idx.append_array([a, a + m, a + 1, a + 1, a + m, a + m + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nm
	arr[Mesh.ARRAY_TANGENT] = tg
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	if is_road:
		mi.layers = PlanarMirror.LAYER
	add_child(mi)
	return mi


func _collision() -> void:
	var floor_f := PackedVector3Array()
	var wall_f := PackedVector3Array()
	var c := Track.CURB
	var prof: Array[Vector2] = [Vector2(-c - 1.0, 0.16), Vector2(-Track.ROAD_HALF - 0.5, 0.14), Vector2(-Track.ROAD_HALF, 0.0), Vector2(0, 0.09), Vector2(Track.ROAD_HALF, 0.0), Vector2(Track.ROAD_HALF + 0.5, 0.14), Vector2(c + 1.0, 0.16)]
	for i in track.count:
		var j := (i + 1) % track.count
		for q in prof.size() - 1:
			var a := track.pos[i] + track.right[i] * prof[q].x + Vector3.UP * prof[q].y
			var b := track.pos[i] + track.right[i] * prof[q + 1].x + Vector3.UP * prof[q + 1].y
			var d := track.pos[j] + track.right[j] * prof[q].x + Vector3.UP * prof[q].y
			var e := track.pos[j] + track.right[j] * prof[q + 1].x + Vector3.UP * prof[q + 1].y
			floor_f.append_array([a, d, b, b, d, e])
		for s: float in [-1.0, 1.0]:
			var a := track.pos[i] + track.right[i] * s * (c - 0.3) - Vector3.UP * 0.5
			var b := track.pos[j] + track.right[j] * s * (c - 0.3) - Vector3.UP * 0.5
			var up := Vector3.UP * 7.0
			wall_f.append_array([a, a + up, b, b, a + up, b + up])
	for f in [floor_f, wall_f]:
		var body := StaticBody3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(f)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		body.name = "Floor" if f == floor_f else "Wall"
		var pm := PhysicsMaterial.new()
		pm.friction = 0.6 if f == floor_f else 0.05
		body.physics_material_override = pm
		add_child(body)


func _ground() -> void:
	var g := MeshInstance3D.new()
	var p := PlaneMesh.new()
	p.size = Vector2(5000, 5000)
	g.mesh = p
	g.position.y = -0.25
	g.material_override = _pbr("concrete", 500.0, Color(0.42, 0.42, 0.44), city.wetness * 0.5)
	add_child(g)


# --- placement --------------------------------------------------------------

func _clear_of_road(at: Vector3, radius: float) -> bool:
	var lim := Track.CURB + 1.6 + radius
	lim *= lim
	for i in range(0, track.count, 2):
		var d := track.pos[i] - at
		if d.x * d.x + d.z * d.z < lim:
			return false
	return true


## True when a rotated footprint stays off the street, corners included.
func _fits(t: Transform3D, w: float, d: float) -> bool:
	for x in [-0.5, 0.0, 0.5]:
		for z in [-0.5, 0.0, 0.5]:
			if not _clear_of_road(t * Vector3(x * w, 0, z * d), 0.0):
				return false
	return true


func _free(at: Vector3, radius: float) -> bool:
	for q in _taken:
		if Vector2(q.x - at.x, q.y - at.z).length() < q.z + radius:
			return false
	return true


func _landmarks() -> void:
	for l: Dictionary in city.landmarks:
		var s: float = l.at * track.length
		var node := (load("res://assets/landmarks/%s.glb" % l.model) as PackedScene).instantiate() as Node3D
		_light_up(node)
		add_child(node)
		_solid_nodes.append(node)
		if l.get("span", false):
			var f := track.frame(s)
			node.transform = f
			for z in [-90, -45, 0, 45, 90]:
				_taken.append(Vector3((f * Vector3(0, 0, z)).x, (f * Vector3(0, 0, z)).z, 24.0))
			continue
		var dist: float = l.dist
		var at := track.at(s, l.side * dist)
		while not _clear_of_road(at, dist * 0.72) and dist < 170.0:
			dist += 6.0
			at = track.at(s, l.side * dist)
		at.y = -0.3
		var face := track.side(s) * -float(l.side)
		face.y = 0.0
		# Blender +Y is the front, which is -Z here
		node.transform = Transform3D(Basis.looking_at(face.normalized()), at)
		_taken.append(Vector3(at.x, at.z, minf(l.dist * 0.72, 62.0)))


## Glow* materials in the Blender files follow the time of day.
func _light_up(node: Node) -> void:
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		for i in mi.mesh.get_surface_count():
			mi.set_surface_override_material(i, _tuned(mi.mesh.surface_get_material(i)))


func _tuned(m: Material) -> Material:
	if m and m.resource_name in ["Leaf", "PalmLeaf"]:
		if not _glow.has(m.resource_name):
			# light through thin leaves: screen-space scattering plus shadow-map transmittance
			var s := m.duplicate() as StandardMaterial3D
			s.subsurf_scatter_enabled = true
			s.subsurf_scatter_strength = 0.35
			s.subsurf_scatter_transmittance_enabled = true
			s.subsurf_scatter_transmittance_color = Color(0.45, 0.80, 0.12)
			s.subsurf_scatter_transmittance_depth = 0.6
			s.subsurf_scatter_transmittance_boost = 0.35
			_glow[m.resource_name] = s
		return _glow[m.resource_name]
	if m == null or not m.resource_name.begins_with("Glow"):
		return m
	if not _glow.has(m.resource_name):
		var g := m.duplicate() as StandardMaterial3D
		var full := {"GlowLamp": 9.0, "GlowGantry": 5.0}
		g.emission_energy_multiplier = lerpf(0.12, full.get(m.resource_name, 2.6), clampf(night * 1.25, 0.0, 1.0))
		_glow[m.resource_name] = g
	return _glow[m.resource_name]


func _height(at: Vector3) -> float:
	var lo: float = city.height[0]
	var hi: float = city.height[1]
	var h := lerpf(lo, hi, pow(_rng.randf(), 1.7))
	# towers cluster in two downtown knots
	for k: Vector2 in [Vector2(120, -60), Vector2(-260, 120)]:
		var near := exp(-Vector2(at.x - k.x, at.z - k.y).length_squared() / 52000.0)
		if _rng.randf() < near * 0.55:
			h = maxf(h, lerpf(hi, city.downtown, _rng.randf() * near))
	return h


func _buildings() -> void:
	var meshes := [_box_mesh(), _setback_mesh(), _round_mesh()]
	var bins := {}  # Vector3i(cell x, cell z, mesh) -> [[Transform3D, size, colour]]
	var signs := []
	var add := func(t: Transform3D, w: float, h: float, d: float, front: bool) -> void:
		var style: int = city.styles[_rng.randi() % city.styles.size()]
		if h > city.height[1] * 1.15:
			style = 0 if _rng.randf() < 0.7 else 1
		var kind := 0
		if h > 60.0:
			kind = [0, 1, 1, 2][_rng.randi() % 4]
		var col := Color(city.palette[_rng.randi() % city.palette.size()])
		col = col.lightened(_rng.randf() * 0.12).darkened(_rng.randf() * 0.18).srgb_to_linear()
		col.a = style / 4.0
		var key := Vector3i(floori(t.origin.x / 260.0), floori(t.origin.z / 260.0), kind)
		if not bins.has(key):
			bins[key] = []
		bins[key].append([t, Vector3(w, h, d), col])
		building_count += 1
		if kind == 1:
			_solids.append(t * Transform3D(Basis.from_scale(Vector3(w, h * 0.34, d)), Vector3(-w * 0.5, 0, -d * 0.5)))
			_solids.append(t * Transform3D(Basis.from_scale(Vector3(w * 0.8, h * 0.6, d * 0.8)), Vector3(-w * 0.4, h * 0.34, -d * 0.4)))
		else:
			_solids.append(t * Transform3D(Basis.from_scale(Vector3(w, h, d)), Vector3(-w * 0.5, 0, -d * 0.5)))
		if front:
			_plan_signs(signs, t, w, h, d)

	# street frontage
	for s: float in [-1.0, 1.0]:
		var at := 0.0
		while at < track.length - 12.0:
			var w := _rng.randf_range(9.0, 14.0) if city.get("terrace", false) else _rng.randf_range(15.0, 30.0)
			var d := _rng.randf_range(14.0, 24.0)
			var mid := at + w * 0.5
			var off := Track.CURB + 3.0 + d * 0.5 + _rng.randf_range(0.0, 1.6)
			var p := track.at(mid, s * off)
			var face := track.side(mid) * -s
			face.y = 0.0
			var t := Transform3D(Basis.looking_at(face.normalized()), Vector3(p.x, minf(p.y, 0.0) - 0.3, p.z))
			if _fits(t, w, d) and _free(p, w * 0.42):
				var h := _height(p) + maxf(track.at(mid).y, 0.0)
				add.call(t, w - 0.05, h, d, true)
				_taken.append(Vector3(p.x, p.z, w * 0.46))
				at += w
			else:
				at += 4.0
	# blocks behind
	var cell := 34.0
	for ix in range(-26, 27):
		for iz in range(-22, 23):
			var p := Vector3(ix * cell, -0.3, iz * cell)
			var w := _rng.randf_range(20.0, 29.0)
			var d := _rng.randf_range(20.0, 29.0)
			if _rng.randf() < 0.08 or not _clear_of_road(p, 24.0) or not _free(p, 17.0):
				continue
			var far := maxf(absf(p.x) - 520.0, absf(p.z) - 380.0)
			var h := _height(p) * (1.25 if far < 0.0 else 1.0)
			add.call(Transform3D(Basis(), p), w, h, d, false)

	var mat := _facade_material()
	for key: Vector3i in bins:
		var list: Array = bins[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = meshes[key.z]
		mm.instance_count = list.size()
		for i in list.size():
			var t: Transform3D = list[i][0]
			var size: Vector3 = list[i][1]
			mm.set_instance_transform(i, Transform3D(t.basis * Basis.from_scale(size), t.origin))
			mm.set_instance_color(i, list[i][2])
			mm.set_instance_custom_data(i, Color(size.x, size.y, size.z, float(i % 61) + key.x * 3.0 + 40.0))
		_add_multimesh(mm, mat)
	_signs(signs)


func _facade_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = FACADE
	mat.set_shader_parameter("wall_albedo", _tex("concrete_albedo"))
	mat.set_shader_parameter("wall_normal", _tex("concrete_normal"))
	mat.set_shader_parameter("wall_orm", _tex("concrete_orm"))
	mat.set_shader_parameter("rooms", _tex("rooms_emission"))
	mat.set_shader_parameter("night", night)
	mat.set_shader_parameter("wetness", city.wetness)
	mat.set_shader_parameter("sign_strength", city.signs)
	return mat


func _add_multimesh(mm: MultiMesh, mat: Material, shadows := true) -> MultiMeshInstance3D:
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func _plan_signs(out: Array, t: Transform3D, w: float, h: float, d: float) -> void:
	if _rng.randf() > city.signs:
		return
	var hue: float = city.sign_hues[_rng.randi() % city.sign_hues.size()] + _rng.randf_range(-0.03, 0.03)
	# blade signs hang over the pavement
	for k in _rng.randi_range(1, 3):
		var sh := _rng.randf_range(3.0, minf(11.0, maxf(h * 0.45, 3.5)))
		var y := _rng.randf_range(5.2, maxf(5.5, h * 0.6 - sh))
		var x := _rng.randf_range(-0.46, 0.46) * w
		var at := t * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(x, y + sh * 0.5, -d * 0.5 - 0.85))
		out.append([at, Vector2(1.25, sh), hue])
	# large face-mounted boards
	if h > 16.0 and _rng.randf() < city.signs * 0.55:
		var bw := w * _rng.randf_range(0.45, 0.8)
		var bh := bw * _rng.randf_range(0.35, 0.6)
		var at := t * Transform3D(Basis(Vector3.UP, PI), Vector3(0, minf(h - bh, 7.0 + _rng.randf() * 9.0) + bh * 0.5, -d * 0.5 - 0.18))
		out.append([at, Vector2(bw, bh), hue + 0.1])


func _signs(list: Array) -> void:
	if list.is_empty():
		return
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = q
	mm.instance_count = list.size()
	for i in list.size():
		var sz: Vector2 = list[i][1]
		mm.set_instance_transform(i, (list[i][0] as Transform3D) * Transform3D(Basis.from_scale(Vector3(sz.x, sz.y, 1)), Vector3.ZERO))
		mm.set_instance_custom_data(i, Color(sz.x, sz.y, fposmod(list[i][2], 1.0), float(i % 97)))
	var mat := ShaderMaterial.new()
	mat.shader = SIGN
	mat.set_shader_parameter("night", clampf(night * 1.1, 0.0, 1.0))
	_add_multimesh(mm, mat, false)
	# a share of the signs throw real coloured light on the street
	if night > 0.6:
		for i in range(0, list.size(), 5):
			var l := OmniLight3D.new()
			var at: Transform3D = list[i][0]
			l.position = at.origin + Vector3(0, -1.0, 0)
			l.light_color = Color.from_hsv(fposmod(list[i][2], 1.0), 0.8, 1.0)
			l.light_energy = 2.2 * night
			l.omni_range = 13.0
			l.distance_fade_enabled = true
			l.distance_fade_begin = 110.0
			l.distance_fade_length = 30.0
			add_child(l)


# --- unit building meshes (1 m cube footprint, base at y = 0) ---------------

func _prism(st: SurfaceTool, ring0: PackedVector2Array, y0: float, ring1: PackedVector2Array, y1: float, cap: bool, smooth := false) -> void:
	var n := ring0.size()
	for i in n:
		var j := (i + 1) % n
		var a := Vector3(ring0[i].x, y0, ring0[i].y)
		var b := Vector3(ring0[j].x, y0, ring0[j].y)
		var c := Vector3(ring1[j].x, y1, ring1[j].y)
		var d := Vector3(ring1[i].x, y1, ring1[i].y)
		var flat := (c - a).cross(b - a).normalized()
		for q: Array in [[a, ring0[i]], [b, ring0[j]], [c, ring0[j]], [a, ring0[i]], [c, ring0[j]], [d, ring0[i]]]:
			var nn := Vector3(q[1].x, 0, q[1].y).normalized() if smooth else flat
			st.set_normal(nn)
			st.set_tangent(Plane(Vector3.UP.cross(nn).normalized(), 1.0))
			st.set_uv(Vector2.ZERO)
			st.add_vertex(q[0])
	if cap:
		for i in range(1, n - 1):
			for p: Vector2 in [ring1[0], ring1[i], ring1[i + 1]]:
				st.set_normal(Vector3.UP)
				st.set_tangent(Plane(Vector3.RIGHT, 1.0))
				st.set_uv(Vector2.ZERO)
				st.add_vertex(Vector3(p.x, y1, p.y))


func _rect(s: float) -> PackedVector2Array:
	s *= 0.5
	return PackedVector2Array([Vector2(-s, -s), Vector2(s, -s), Vector2(s, s), Vector2(-s, s)])


func _box_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_prism(st, _rect(1.0), 0.0, _rect(1.0), 1.0, true)
	return st.commit()


func _setback_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_prism(st, _rect(1.0), 0.0, _rect(1.0), 0.34, true)
	_prism(st, _rect(0.80), 0.34, _rect(0.80), 0.78, true)
	_prism(st, _rect(0.56), 0.78, _rect(0.56), 0.95, true)
	_prism(st, _rect(0.22), 0.95, _rect(0.10), 1.08, true)
	return st.commit()


func _round_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ring := PackedVector2Array()
	for i in 28:
		var a := TAU * i / 28.0
		var c := cos(a)
		var s := sin(a)
		ring.append(Vector2(signf(c) * pow(absf(c), 0.55), signf(s) * pow(absf(s), 0.55)) * 0.5)
	_prism(st, ring, 0.0, ring, 1.0, true, true)
	return st.commit()


# --- street furniture -------------------------------------------------------

func _mesh_of(model: String) -> Mesh:
	var n := (load("res://assets/landmarks/%s.glb" % model) as PackedScene).instantiate()
	var mi := n.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var m := mi.mesh.duplicate() as Mesh
	for i in m.get_surface_count():
		m.surface_set_material(i, _tuned(m.surface_get_material(i)))
	n.free()
	return m


func _scatter(model: String, list: Array[Transform3D], visible_to := 0.0) -> void:
	var mesh := _mesh_of(model)
	var bins := {}
	for t in list:
		var k := Vector2i(floori(t.origin.x / 180.0), floori(t.origin.z / 180.0))
		if not bins.has(k):
			bins[k] = []
		bins[k].append(t)
	for k: Vector2i in bins:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = bins[k].size()
		for i in bins[k].size():
			mm.set_instance_transform(i, bins[k][i])
		var mi := _add_multimesh(mm, null)
		mi.visibility_range_end = visible_to


func _spanned(s: float) -> bool:
	for l: Dictionary in city.landmarks:
		if l.get("span", false) and absf(s - l.at * track.length) < 112.0:
			return true
	return false


func _furniture() -> void:
	var lamps: Array[Transform3D] = []
	var trees: Array[Transform3D] = []
	var walls: Array[Transform3D] = []
	var gap := track.length / roundf(track.length / 34.0)
	var i := 0
	var s := 6.0
	while s < track.length:
		var side := -1.0 if i % 2 == 0 else 1.0
		# lamp arm points along +X in the model: turn it over the road
		var f := track.frame(s, side * (Track.ROAD_HALF + 1.0), 0.15)
		lamps.append(f * Transform3D(Basis(Vector3.UP, PI if side > 0.0 else 0.0), Vector3.ZERO))
		if night > 0.15:
			var l := SpotLight3D.new()
			l.position = track.at(s, side * (Track.ROAD_HALF - 1.9)) + Vector3.UP * 8.6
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
			add_child(l)
		if not _spanned(s + gap * 0.5):
			for z: float in [-1.0, 1.0]:
				if _rng.randf() < 0.8:
					var t := track.frame(s + gap * 0.5, z * (Track.CURB + 1.35), 0.12)
					trees.append(t * Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * _rng.randf_range(0.85, 1.2)), Vector3.ZERO))
		s += gap
		i += 1
	var n := int(track.length / 3.0)
	for k in n:
		var d := (k + 0.5) * track.length / n
		for z: float in [-1.0, 1.0]:
			var t := track.frame(d, z * Track.CURB, 0.12)
			# outside of a bend needs slightly longer sections to stay closed
			t.basis = t.basis * Basis.from_scale(Vector3(1, 1, (track.at(d + 1.5, z * Track.CURB) - track.at(d - 1.5, z * Track.CURB)).length() / 2.94))
			walls.append(t)
	_scatter("lamp", lamps)
	_scatter(city.tree, trees, 420.0)
	_scatter("barrier", walls, 380.0)


func _start_line() -> void:
	var f := track.frame(grid_line())
	var arch := (load("res://assets/landmarks/arch.glb") as PackedScene).instantiate() as Node3D
	_light_up(arch)
	arch.transform = f
	add_child(arch)
	for back in [false, true]:
		var l := Label3D.new()
		l.text = "OUTLAWS  /  %s" % city.name
		l.font = Game.font_black
		l.font_size = 150
		l.pixel_size = 0.0075
		l.outline_size = 0
		l.modulate = Color(1.0, 0.42, 0.08) * (1.0 + night * 1.6)
		l.shaded = false
		l.double_sided = false
		l.transform = f * Transform3D(Basis(Vector3.UP, PI if back else 0.0), Vector3(0, 8.3, -0.27 if back else 0.27))
		add_child(l)
	# chequered line as a thin mesh, so the road material below stays the shared puddle shader
	var q := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(Track.ROAD_HALF * 2.0 - 0.6, 1.6)
	q.mesh = pm
	var img := Image.create_empty(32, 4, false, Image.FORMAT_RGB8)
	for x in 32:
		for y in 4:
			img.set_pixel(x, y, Color(0.85, 0.85, 0.82) if (x + y) % 2 == 0 else Color(0.03, 0.03, 0.03))
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	m.roughness = lerpf(0.8, 0.25, city.wetness)
	pm.material = m
	q.transform = f.translated_local(Vector3(0, 0.105, 0))
	add_child(q)


## The start line sits part-way down the opening straight.
func grid_line() -> float:
	return Game.START_LINE


func _probes() -> void:
	var n := mini(int(track.length / 52.0), 60)
	for i in n:
		var s := (i + 0.5) * track.length / n
		var p := ReflectionProbe.new()
		p.size = Vector3(34, 60, track.length / n + 26.0)
		p.transform = track.frame(s, 0.0, 0.0)
		p.position.y += 27.0
		p.origin_offset = Vector3(0, -24.6, 0)
		p.box_projection = true
		p.max_distance = 220.0
		p.update_mode = ReflectionProbe.UPDATE_ONCE
		p.enable_shadows = false
		p.cull_mask = 1 | PlanarMirror.LAYER
		p.blend_distance = 9.0
		p.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
		p.mesh_lod_threshold = 4.0
		add_child(p)
		probes.append(p)


## Everything the ray tracer needs to know about: ground, road, barriers, buildings, landmarks.
func ray_triangles() -> PackedVector3Array:
	var out := PackedVector3Array()
	var g := 3000.0
	out.append_array([Vector3(-g, -0.25, -g), Vector3(g, -0.25, -g), Vector3(g, -0.25, g), Vector3(-g, -0.25, -g), Vector3(g, -0.25, g), Vector3(-g, -0.25, g)])
	var c := Track.CURB
	for i in track.count:
		var j := (i + 1) % track.count
		var a := track.pos[i] - track.right[i] * c
		var b := track.pos[i] + track.right[i] * c
		var d := track.pos[j] - track.right[j] * c
		var e := track.pos[j] + track.right[j] * c
		var up := Vector3.UP * 0.9
		out.append_array([a, d, b, b, d, e, a, a + up, d, d, a + up, d + up, b, e, b + up, e, e + up, b + up])
	for t in _solids:
		out.append_array(RayLight.box_triangles(t))
	for n in _solid_nodes:
		for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
			for p in mi.mesh.get_faces():
				out.append(mi.global_transform * p)
	return out


func show_probes(on: bool) -> void:
	for p in probes:
		p.visible = on
