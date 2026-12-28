class_name PlanarMirror
extends Node
## True planar reflection: renders the scene from a camera mirrored in the road plane under the viewer.

const LAYER := 2  ## reflective ground lives on its own render layer, so the mirror never draws itself

var view := SubViewport.new()
var cam := Camera3D.new()
var plane_point := Vector3.ZERO
var plane_normal := Vector3.UP


func setup(sky_env: Environment, scale := 0.5) -> void:
	view.use_hdr_2d = true  # linear, unclamped: the road shader does the tonemapping
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.positional_shadow_atlas_size = 1024
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.set_meta("scale", scale)
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = sky_env.sky
	e.ambient_light_source = sky_env.ambient_light_source
	e.ambient_light_color = sky_env.ambient_light_color
	e.ambient_light_energy = sky_env.ambient_light_energy
	e.ambient_light_sky_contribution = sky_env.ambient_light_sky_contribution
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.fog_enabled = sky_env.fog_enabled
	e.fog_density = sky_env.fog_density
	e.fog_light_energy = sky_env.fog_light_energy
	e.fog_aerial_perspective = sky_env.fog_aerial_perspective
	e.fog_sky_affect = 0.0
	cam.environment = e
	add_child(view)
	view.add_child(cam)
	cam.current = true
	cam.cull_mask = 0xFFFFF ^ LAYER
	cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	process_priority = 100  # after the chase camera has moved


func _process(_dt: float) -> void:
	var main := get_viewport().get_camera_3d()
	if main == null:
		return
	var s := Vector2i(get_viewport().get_visible_rect().size * get_viewport().get_screen_transform().get_scale() * float(view.get_meta("scale")))
	s = s.max(Vector2i(16, 16))
	if view.size != s:
		view.size = s
	var n := plane_normal.normalized()
	var t := main.global_transform
	var b := t.basis.orthonormalized()
	var mirror := func(v: Vector3) -> Vector3: return v - 2.0 * v.dot(n) * n
	# a reflection flips handedness, so X is negated and the shader samples 1 - u
	var pos: Vector3 = t.origin - 2.0 * (t.origin - plane_point).dot(n) * n
	cam.global_transform = Transform3D(Basis(-mirror.call(b.x), mirror.call(b.y), mirror.call(b.z)), pos)
	cam.fov = main.fov
	cam.keep_aspect = main.keep_aspect
	cam.near = main.near
	cam.far = main.far


func apply_to(m: ShaderMaterial, on := true) -> void:
	m.set_shader_parameter("planar_tex", view.get_texture() if on else null)
	m.set_shader_parameter("planar_strength", 1.0 if on else 0.0)
