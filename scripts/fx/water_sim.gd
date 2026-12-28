class_name WaterSim
extends Node
## Runs water.glsl in a 32 m window that follows the player and feeds the road shader.

const N := 256
const METRES := 32.0

var output := Texture2DRD.new()
var origin := Vector2.ZERO  ## world XZ of texel (0, 0)
var race: Race
var ready_ok := false
var _rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _tex: Array[RID] = []
var _sets: Array[RID] = []
var _flip := 0
var _cell := Vector2i.ZERO


func _init(r: Race) -> void:
	race = r


func _ready() -> void:
	RenderingServer.call_on_render_thread(_start)


func _start() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:  # headless, or the Compatibility renderer
		return
	var f := RDTextureFormat.new()
	f.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	f.width = N
	f.height = N
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	for i in 2:
		_tex.append(_rd.texture_create(f, RDTextureView.new()))
		_rd.texture_clear(_tex[i], Color(0, 0, 0, 1), 0, 1, 0, 1)
	_shader = _rd.shader_create_from_spirv((load("res://shaders/compute/water.glsl") as RDShaderFile).get_spirv())
	_pipe = _rd.compute_pipeline_create(_shader)
	for i in 2:
		var a := RDUniform.new()
		a.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		a.binding = 0
		a.add_id(_tex[i])
		var b := RDUniform.new()
		b.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		b.binding = 1
		b.add_id(_tex[1 - i])
		_sets.append(_rd.uniform_set_create([a, b], _shader, 0))
	output.texture_rd_rid = _tex[0]
	ready_ok = true


func _process(_dt: float) -> void:
	if not ready_ok or race.player == null:
		return
	var res := N / METRES
	var c := race.player.global_position
	var cell := Vector2i(roundi(c.x * res) - N / 2, roundi(c.z * res) - N / 2)
	var shift := cell - _cell
	_cell = cell
	origin = Vector2(cell) / res
	var push := StreamPeerBuffer.new()
	push.put_32(shift.x)
	push.put_32(shift.y)
	push.put_float(0.985)
	var hits: Array[Vector4] = []
	for e in race.racers + race.cops:
		var car: Vehicle = e.car
		if car.global_position.distance_squared_to(c) > 256.0:
			continue
		for i in [2, 3] if car != race.player else [0, 1, 2, 3]:
			var w: Dictionary = car.wheels[i]
			if w.contact and hits.size() < 6:
				hits.append(Vector4(w.point.x * res - cell.x, w.point.z * res - cell.y, clampf(absf(car.speed) / 60.0, 0.0, 0.5), 1.4))
	push.put_float(hits.size())
	for i in 6:
		var h := hits[i] if i < hits.size() else Vector4.ZERO
		for k in 4:
			push.put_float(h[k])
	RenderingServer.call_on_render_thread(_step.bind(push.data_array))
	var m := race.builder.road_material
	m.set_shader_parameter("water_sim", output)
	m.set_shader_parameter("water_window", Vector3(origin.x, origin.y, METRES))


func _step(push: PackedByteArray) -> void:
	if not _pipe.is_valid():
		return
	var still := push.duplicate()
	still.encode_s32(0, 0)
	still.encode_s32(4, 0)
	still.encode_float(12, 0.0)
	for k in 2:
		var cl := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _pipe)
		_rd.compute_list_bind_uniform_set(cl, _sets[_flip], 0)
		_rd.compute_list_set_push_constant(cl, push if k == 0 else still, push.size())
		_rd.compute_list_dispatch(cl, N / 8, N / 8, 1)
		_rd.compute_list_end()
		_flip = 1 - _flip
	# two steps per frame, so the result is always back in texture 0


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		output.texture_rd_rid = RID()
		RenderingServer.call_on_render_thread(_free_all.bind(_rd, _tex, _shader))


static func _free_all(rd: RenderingDevice, tex: Array[RID], shader: RID) -> void:
	for t in tex:
		rd.free_rid(t)
	rd.free_rid(shader)
