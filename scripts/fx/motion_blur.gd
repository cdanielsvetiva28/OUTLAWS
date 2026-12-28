class_name MotionBlur
extends CompositorEffect

var shutter := 0.5
var _rd: RenderingDevice
var _blur: ComputePass
var _copy: ComputePass
var _linear: RID


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	needs_motion_vectors = true
	access_resolved_color = true
	access_resolved_depth = true


func _render_callback(_type: int, data: RenderData) -> void:
	if _rd == null:
		_rd = RenderingServer.get_rendering_device()
		if _rd == null:
			return
		_blur = ComputePass.new(_rd, "res://shaders/compute/motion_blur.glsl")
		_copy = ComputePass.new(_rd, "res://shaders/compute/copy.glsl")
		var s := RDSamplerState.new()
		s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		_linear = _rd.sampler_create(s)
	var buf := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buf == null:
		return
	var size := buf.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	if not buf.has_texture("outlaws", "blur"):
		buf.create_texture("outlaws", "blur", RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT, RenderingDevice.TEXTURE_SAMPLES_1, size, 1, 1, true, false)
	var tmp := buf.get_texture("outlaws", "blur")
	var color := buf.get_color_layer(0)
	var push := StreamPeerBuffer.new()
	push.put_32(size.x)
	push.put_32(size.y)
	push.put_float(shutter)
	push.put_float(0.045)
	_blur.run([ComputePass.sampled(0, _linear, color), ComputePass.sampled(1, _linear, buf.get_velocity_layer(0)), ComputePass.sampled(2, _linear, buf.get_depth_layer(0)), ComputePass.image(3, tmp)], push.data_array, size.x, size.y)
	_copy.run([ComputePass.sampled(0, _linear, tmp), ComputePass.image(1, color)], PackedByteArray(), size.x, size.y)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for p in [_blur, _copy]:
			if p:
				p.release()
		if _linear.is_valid():
			_rd.free_rid(_linear)
