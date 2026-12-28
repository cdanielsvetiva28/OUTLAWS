class_name EnvironmentRig
extends Node3D
## Sun, photo-matched sky, volumetric clouds, fog, GI and screen-space effects for one city.

## What the comparison in docs/RENDERING.md settled on is HYBRID.
enum Reflect { SSR, PROBES, SDFGI, HYBRID, PLANAR }

const SKY := preload("res://shaders/sky.gdshader")

var env := Environment.new()
var sun := DirectionalLight3D.new()
var sky_mat := ShaderMaterial.new()
var night := 0.0
var _clouds := 0.0

static var _noise: ImageTexture3D


func setup(id: String, city: Dictionary) -> void:
	night = city.night
	var ref: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/sky/%s.json" % id))
	var el := deg_to_rad(ref.sun_elevation)
	var az := deg_to_rad(city.sun_azimuth)
	var to_sun := Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
	var sc := Color(ref.sun_color[0], ref.sun_color[1], ref.sun_color[2])
	if night > 0.8:
		sc = Color(0.62, 0.74, 1.0)  # moonlight; the photo's brightest patch is a village lamp

	var w: int = ref.size[0]
	var h: int = ref.size[1]
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBAF)
	for y in h:
		for x in w:
			var k := (y * w + x) * 3
			img.set_pixel(x, y, Color(ref.table[k], ref.table[k + 1], ref.table[k + 2]))
	sky_mat.shader = SKY
	sky_mat.set_shader_parameter("sky_table", ImageTexture.create_from_image(img))
	sky_mat.set_shader_parameter("cloud_noise", cloud_noise())
	sky_mat.set_shader_parameter("sun_dir", to_sun)
	sky_mat.set_shader_parameter("sun_color", sc)
	sky_mat.set_shader_parameter("sun_energy", city.sun_energy)
	sky_mat.set_shader_parameter("sky_energy", city.sky_energy)
	sky_mat.set_shader_parameter("night", clampf(night * 1.4 - 0.5, 0.0, 1.0))
	sky_mat.set_shader_parameter("cloud_coverage", city.cloud_coverage)
	sky_mat.set_shader_parameter("hdri", load("res://assets/sky/hdri/%s.hdr" % id))
	if city.has("horizon_glow"):
		sky_mat.set_shader_parameter("city_glow", Color(city.horizon_glow) * 0.12)

	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	if city.has("ambient"):
		# sunlit facades bounce warm light into shaded streets; a pure sky ambient leaves them blue
		env.ambient_light_color = Color(city.ambient)
		env.ambient_light_energy = city.sky_energy
		env.ambient_light_sky_contribution = 0.25
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = city.exposure * 1.15
	env.tonemap_white = 8.0
	env.glow_enabled = true
	env.glow_intensity = lerpf(0.35, 0.7, night)
	env.glow_bloom = 0.02
	env.glow_hdr_threshold = 1.1
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT if night < 0.3 else Environment.GLOW_BLEND_MODE_SCREEN
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.12
	env.adjustment_color_correction = grade_lut(Color(city.grade[0]), Color(city.grade[1]), city.grade[2])

	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = city.fog * 0.55
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = 0.85
	env.fog_sun_scatter = 0.15
	env.fog_light_energy = city.sky_energy
	env.volumetric_fog_density = city.fog * 0.9
	env.volumetric_fog_length = 90.0
	env.volumetric_fog_sky_affect = 0.0
	env.volumetric_fog_anisotropy = 0.45
	env.volumetric_fog_ambient_inject = 0.15

	# ambient occlusion: a project-setting fade (35-110 m) keeps it on objects near the camera
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 2.6
	env.ssao_power = 1.4
	env.ssao_detail = 0.6
	env.ssao_light_affect = 0.12
	env.ssil_radius = 6.0
	env.ssil_intensity = 0.9

	env.ssr_max_steps = 96
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 1.6
	env.ssr_depth_tolerance = 0.6

	env.sdfgi_use_occlusion = true
	env.sdfgi_cascades = 5
	env.sdfgi_min_cell_size = 0.35
	env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	env.sdfgi_bounce_feedback = 0.45
	env.sdfgi_energy = 1.0

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun.look_at_from_position(to_sun * 10.0, Vector3.ZERO)
	sun.light_color = sc.lerp(Color.WHITE, 0.25)
	sun.light_energy = city.sun_energy
	sun.light_angular_distance = 0.55
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_max_distance = 320.0
	sun.directional_shadow_split_1 = 0.045
	sun.directional_shadow_split_2 = 0.14
	sun.directional_shadow_split_3 = 0.40
	sun.directional_shadow_fade_start = 0.85
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	sun.shadow_opacity = 0.97 if city.cloud_coverage < 0.7 else 0.7
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(sun)


## Split-tone colour grade baked to a 3D LUT: shadows lean to `lo`, highlights to `hi`, luminance is kept.
static func grade_lut(lo: Color, hi: Color, amount: float) -> ImageTexture3D:
	const N := 24
	var w := Vector3(0.2126, 0.7152, 0.0722)
	var a := Vector3(lo.r, lo.g, lo.b)
	var b := Vector3(hi.r, hi.g, hi.b)
	a = a / maxf(a.dot(w), 0.01)
	b = b / maxf(b.dot(w), 0.01)
	var slices: Array[Image] = []
	for z in N:
		var px := PackedByteArray()
		for y in N:
			for x in N:
				var c := Vector3(x, y, z) / (N - 1.0)
				var l := c.dot(w)
				var tint := a.lerp(b, smoothstep(0.15, 0.75, l))
				# strongest in the mid tones, nothing at black and white
				c = c.lerp(c * tint, amount * smoothstep(0.0, 0.12, l) * (1.0 - smoothstep(0.8, 1.0, l) * 0.8))
				for k in 3:
					px.append(clampi(roundi(c[k] * 255.0), 0, 255))
		slices.append(Image.create_from_data(N, N, false, Image.FORMAT_RGB8, px))
	var t := ImageTexture3D.new()
	t.create(Image.FORMAT_RGB8, N, N, N, false, slices)
	return t


static func cloud_noise() -> ImageTexture3D:
	if _noise:
		return _noise
	var atlas := (load("res://assets/sky/cloud_noise.png") as Texture2D).get_image()
	atlas.decompress()
	atlas.convert(Image.FORMAT_RGB8)
	var slices: Array[Image] = []
	for z in 64:
		slices.append(atlas.get_region(Rect2i((z % 8) * 64, (z / 8) * 64, 64, 64)))
	_noise = ImageTexture3D.new()
	_noise.create(Image.FORMAT_RGB8, 64, 64, 64, false, slices)
	return _noise


## quality 0 low .. 3 ultra
func apply(quality: int, reflect: Reflect) -> void:
	sky_mat.set_shader_parameter("hdri_mode", Game.save.sky * 2)
	env.ssr_enabled = reflect != Reflect.PROBES and reflect != Reflect.SDFGI
	env.sdfgi_enabled = reflect == Reflect.SDFGI or (reflect >= Reflect.HYBRID and quality >= 2)
	env.ssil_enabled = quality >= 3
	env.volumetric_fog_enabled = quality >= 1
	env.ssr_max_steps = [24, 40, 72, 112][quality]
	sky_mat.set_shader_parameter("cloud_steps", [14, 24, 36, 56][quality])
	sun.directional_shadow_max_distance = [140.0, 200.0, 320.0, 420.0][quality]
	RenderingServer.directional_shadow_atlas_set_size([2048, 4096, 8192, 8192][quality], false)


func _process(dt: float) -> void:
	_clouds += dt
	sky_mat.set_shader_parameter("cloud_time", _clouds)
