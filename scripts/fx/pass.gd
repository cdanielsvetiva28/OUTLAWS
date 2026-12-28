class_name ComputePass
extends RefCounted
## One compute shader and its bindings. Uniform sets go through UniformSetCacheRD.

var rd: RenderingDevice
var shader: RID
var pipe: RID


func _init(device: RenderingDevice, path: String) -> void:
	rd = device
	var spirv := (load(path) as RDShaderFile).get_spirv()
	if spirv.compile_error_compute != "":
		push_error("%s: %s" % [path, spirv.compile_error_compute])
		return
	shader = rd.shader_create_from_spirv(spirv)
	pipe = rd.compute_pipeline_create(shader)


static func image(binding: int, t: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(t)
	return u


static func sampled(binding: int, sampler: RID, t: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(sampler)
	u.add_id(t)
	return u


func run(uniforms: Array[RDUniform], push: PackedByteArray, w: int, h: int) -> void:
	if not pipe.is_valid():
		return
	var s := UniformSetCacheRD.get_cache(shader, 0, uniforms)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipe)
	rd.compute_list_bind_uniform_set(cl, s, 0)
	if not push.is_empty():
		rd.compute_list_set_push_constant(cl, push, push.size())
	rd.compute_list_dispatch(cl, ceili(w / 8.0), ceili(h / 8.0), 1)
	rd.compute_list_end()


func release() -> void:
	if shader.is_valid():
		rd.free_rid(shader)
		shader = RID()
		pipe = RID()
