class_name RayLight
extends CompositorEffect
## Hardware ray-traced ambient occlusion and one light bounce, using Godot 4.8's acceleration structures.
## Buildings, road and barriers are one static BLAS; each car is a box instance refreshed every frame.

var strength := 0.85
var sun_dir := Vector3.UP
var sun_energy := 1.0
var sun_color := Color.WHITE
var night := 0.0
var triangles := 0
var _rd: RenderingDevice
var _trace: ComputePass
var _apply: ComputePass
var _linear: RID
var _nearest: RID
var _owned: Array[RID] = []
var _world_blas: RID
var _car_blas: RID
var _tlas: RID
var _verts: PackedFloat32Array
var _boxes: Array[Transform3D] = []
var _lock := Mutex.new()
var _failed := false
var _table_shader: RID
var _table_pipe: RID
var _table: RID
var _range := 0


static func supported() -> bool:
	var rd := RenderingServer.get_rendering_device()
	return rd != null and rd.has_feature(RenderingDevice.SUPPORTS_RAY_QUERY)


func _init(tris: PackedVector3Array) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT  # later than the MSAA resolve
	needs_normal_roughness = true
	access_resolved_color = true
	access_resolved_depth = true
	triangles = tris.size() / 3
	_verts = tris.to_byte_array().to_float32_array()


## Car boxes for this frame: unit cube transforms.
func set_cars(list: Array[Transform3D]) -> void:
	_lock.lock()
	_boxes = list
	_lock.unlock()


func _blas(data: PackedFloat32Array) -> RID:
	var bits := RenderingDevice.BUFFER_CREATION_DEVICE_ADDRESS_BIT | RenderingDevice.BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT
	var bytes := data.to_byte_array()
	var n := data.size() / 3
	var vb := _rd.vertex_buffer_create(bytes.size(), bytes, bits)
	var idx := PackedInt32Array()
	idx.resize(n)
	for i in n:
		idx[i] = i
	var ib := _rd.index_buffer_create(n, RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, idx.to_byte_array(), false, bits)
	var g := RDAccelerationStructureGeometry.new()
	g.vertex_buffer = vb
	g.vertex_count = n
	g.vertex_stride = 12
	g.vertex_format = RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT
	g.index_buffer = ib
	g.index_count = n
	g.flags = RenderingDevice.ACCELERATION_STRUCTURE_GEOMETRY_OPAQUE_BIT
	var b := _rd.blas_create([g], RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_TRACE_BIT)
	_owned.append_array([vb, ib])
	if not b.is_valid() or _rd.blas_build(b) != OK:
		_failed = true
	return b


func _setup() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null or not _rd.has_feature(RenderingDevice.SUPPORTS_RAY_QUERY):
		_failed = true
		return
	_trace = ComputePass.new(_rd, "res://shaders/compute/ray_trace.glsl")
	_apply = ComputePass.new(_rd, "res://shaders/compute/ray_apply.glsl")
	var s := RDSamplerState.new()
	_nearest = _rd.sampler_create(s)
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_linear = _rd.sampler_create(s)
	_world_blas = _blas(_verts)
	_verts.clear()
	var cube := PackedFloat32Array()
	for v in box_triangles(Transform3D(Basis(), Vector3(-0.5, 0, -0.5))):
		cube.append_array([v.x, v.y, v.z])
	_car_blas = _blas(cube)
	_table_shader = _rd.shader_create_from_spirv((load("res://shaders/compute/ray_table.glsl") as RDShaderFile).get_spirv())
	var stage := RDPipelineShader.new()
	stage.shader = _table_shader
	var hit := RDHitGroup.new()
	hit.closest_hit_shader = stage
	_table_pipe = _rd.raytracing_pipeline_create([stage], [stage], [hit], 1)
	_table = _rd.hit_sbt_create(_table_pipe, 1)
	_range = _rd.hit_sbt_range_alloc(_table, 1)
	_rd.hit_sbt_range_update(_table, _range, 0, PackedInt32Array([0]))
	_tlas = _rd.tlas_create(33, RenderingDevice.ACCELERATION_STRUCTURE_PREFER_FAST_BUILD_BIT)


## 12 triangles of the 0..1 cube under a transform.
static func box_triangles(t: Transform3D) -> PackedVector3Array:
	var c: Array[Vector3] = []
	for i in 8:
		c.append(t * Vector3(i & 1, (i >> 1) & 1, (i >> 2) & 1))
	var out := PackedVector3Array()
	for q: Array in [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]:
		out.append_array([c[q[0]], c[q[1]], c[q[2]], c[q[0]], c[q[2]], c[q[3]]])
	return out


func _render_callback(_type: int, data: RenderData) -> void:
	if _failed:
		return
	if _rd == null:
		_setup()
		if _failed:
			push_warning("Ray traced lighting is not available on this GPU")
			return
	var buf := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := data.get_render_scene_data()
	if buf == null or scene == null:
		return
	var size := buf.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	var inst: Array[RDAccelerationStructureInstance] = []
	var w := RDAccelerationStructureInstance.new()
	w.blas = _world_blas
	w.hit_sbt_range = _range
	inst.append(w)
	_lock.lock()
	for b in _boxes.slice(0, 32):
		var c := RDAccelerationStructureInstance.new()
		c.blas = _car_blas
		c.hit_sbt_range = _range
		c.transform = b
		inst.append(c)
	_lock.unlock()
	if _rd.tlas_build(_tlas, inst) != OK:
		_failed = true
		return
	var half := Vector2i(maxi(size.x / 2, 1), maxi(size.y / 2, 1))
	if not buf.has_texture("outlaws", "rt"):
		buf.create_texture("outlaws", "rt", RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT, RenderingDevice.TEXTURE_SAMPLES_1, half, 1, 1, true, false)
	var gi := buf.get_texture("outlaws", "rt")
	var depth := buf.get_depth_layer(0)
	var normal := buf.get_texture("forward_clustered", "normal_roughness")
	var proj := scene.get_cam_projection()
	var cam := scene.get_cam_transform()
	var push := StreamPeerBuffer.new()
	for v: Vector3 in [cam.basis.x, cam.basis.y, cam.basis.z, cam.origin]:
		for f: float in [v.x, v.y, v.z, 0.0]:
			push.put_float(f)
	for f: float in [proj.x.x, proj.y.y, proj.z.z, proj.w.z, sun_dir.x, sun_dir.y, sun_dir.z, sun_energy, sun_color.r, sun_color.g, sun_color.b, night]:
		push.put_float(f)
	var acc := RDUniform.new()
	acc.uniform_type = RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE
	acc.binding = 0
	acc.add_id(_tlas)
	_trace.run([acc, ComputePass.sampled(1, _nearest, depth), ComputePass.sampled(2, _nearest, normal), ComputePass.image(3, gi)], push.data_array, half.x, half.y)
	push.clear()
	for f: float in [proj.x.x, proj.y.y, proj.z.z, proj.w.z]:
		push.put_float(f)
	push.put_32(size.x)
	push.put_32(size.y)
	push.put_float(strength)
	push.put_float(night)
	_apply.run([ComputePass.sampled(0, _linear, gi), ComputePass.sampled(1, _nearest, depth), ComputePass.sampled(2, _nearest, normal), ComputePass.image(3, buf.get_color_layer(0))], push.data_array, size.x, size.y)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for p in [_trace, _apply]:
			if p:
				p.release()
		for r in [_tlas, _world_blas, _car_blas] + _owned + [_table, _table_pipe, _table_shader, _linear, _nearest]:
			if r.is_valid():
				_rd.free_rid(r)
