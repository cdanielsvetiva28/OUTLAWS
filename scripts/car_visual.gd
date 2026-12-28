class_name CarVisual
extends Node3D
## Car model, paint, lamps, wheels, smoke, skid marks and engine sound for one Vehicle (or the showroom).

const PAINT := preload("res://shaders/car_paint.gdshader")

var paint_mat: ShaderMaterial
var tail_mat: StandardMaterial3D
var glow: OmniLight3D
var car: Vehicle
var _wheels: Array[Node3D] = []
var _smoke: Array[GPUParticles3D] = []
var _spray: Array[GPUParticles3D] = []
var _sparks: GPUParticles3D
var _flame: Array[MeshInstance3D] = []
var _trails: Array[Node3D] = []
var _engine: AudioStreamPlayer3D
var _engine_hi: AudioStreamPlayer3D
var _skid: AudioStreamPlayer3D
var _nitro: AudioStreamPlayer3D
var _siren: Array[OmniLight3D] = []
var _siren_audio: AudioStreamPlayer3D
var _spec: Dictionary
var _t := 0.0
var dirt := 0.0
var hits := PackedVector4Array()  ## xyz in car space, w severity: read by the paint shader
var _hit_rest := 0.0


func build(spec: Dictionary, colour: Color, owner_car: Vehicle = null) -> void:
	_spec = spec
	car = owner_car
	var scene: Node = (load("res://assets/cars/%s.glb" % spec.model) as PackedScene).instantiate()
	var body := scene.find_child("Body", true, false) as MeshInstance3D
	var wheel := scene.find_child("Wheel", true, false) as MeshInstance3D
	body.owner = null
	body.get_parent().remove_child(body)
	add_child(body)
	body.transform = Transform3D.IDENTITY
	paint_mat = ShaderMaterial.new()
	paint_mat.shader = PAINT
	paint_mat.set_shader_parameter("grunge", load("res://assets/textures/puddle_noise.png"))
	paint_mat.set_shader_parameter("axles", Vector2(spec.axles[0], spec.axles[1]))
	apply_paint(colour, Game.save.clearcoat if car == null or car.is_player else 1.0, Game.save.coat_gloss if car == null or car.is_player else 0.95, Game.save.flake if car == null or car.is_player else 0.35)
	_dress(body)
	for i in 4:
		var w := wheel.duplicate() as MeshInstance3D
		w.owner = null
		_dress(w)
		var pivot := Node3D.new()
		var s := -1.0 if i % 2 == 0 else 1.0
		pivot.position = Vector3(s * spec.track, spec.radius, spec.axles[0] if i < 2 else spec.axles[1])
		var mirror := Node3D.new()
		mirror.rotation.y = PI if s < 0.0 else 0.0
		pivot.add_child(mirror)
		mirror.add_child(w)
		w.transform = Transform3D.IDENTITY
		add_child(pivot)
		_wheels.append(pivot)
	scene.queue_free()
	if spec.model == "police":
		for s in [1.0, -1.0]:
			var l := OmniLight3D.new()
			l.light_color = Color(1, 0.05, 0.05) if s > 0 else Color(0.08, 0.2, 1)
			l.omni_range = 16.0
			l.position = Vector3(s * 0.4, 1.6, 0.4)
			l.distance_fade_enabled = true
			l.distance_fade_begin = 90.0
			add_child(l)
			_siren.append(l)


func apply_paint(colour: Color, coat: float, gloss: float, flake: float) -> void:
	paint_mat.set_shader_parameter("base_color", colour)
	paint_mat.set_shader_parameter("clearcoat", coat)
	paint_mat.set_shader_parameter("clearcoat_gloss", gloss)
	paint_mat.set_shader_parameter("flake_amount", flake)


func _dress(m: MeshInstance3D) -> void:
	for i in m.mesh.get_surface_count():
		var src := m.mesh.surface_get_material(i)
		var nm := src.resource_name if src else ""
		if nm == "Paint":
			m.set_surface_override_material(i, paint_mat)
		elif nm == "Taillight":
			if tail_mat == null:
				tail_mat = src.duplicate()
				tail_mat.emission_energy_multiplier = 1.5
			m.set_surface_override_material(i, tail_mat)
		elif nm == "Glass":
			var g := src.duplicate() as StandardMaterial3D
			g.roughness = 0.02
			g.metallic_specular = 0.9
			g.clearcoat_enabled = true
			g.clearcoat_roughness = 0.0
			m.set_surface_override_material(i, g)


## Everything only a driven car needs. `night` 0..1, `hero` adds shadows and full audio.
func equip(night: float, hero: bool, underglow: Color, wet := 0.0) -> void:
	for s in [-1.0, 1.0]:
		if not hero and s < 0.0:
			continue
		var h := SpotLight3D.new()
		h.position = Vector3(s * 0.62 if hero else 0.0, 0.66, _spec.axles[0] - 0.85)
		h.rotation_degrees = Vector3(-4.0, 0, 0)
		h.spot_range = 60.0
		h.spot_angle = 27.0
		h.spot_attenuation = 0.8
		h.light_color = Color(0.92, 0.95, 1.0)
		h.light_energy = lerpf(0.0, 9.0 if hero else 7.0, night)
		h.light_volumetric_fog_energy = 0.35
		h.light_size = 0.08
		h.shadow_enabled = hero
		h.distance_fade_enabled = not hero
		h.distance_fade_begin = 80.0
		h.visible = night > 0.05
		add_child(h)
	if underglow.a > 0.0 and night > 0.1:
		glow = OmniLight3D.new()
		glow.position = Vector3(0, 0.12, 0)
		glow.light_color = underglow
		glow.light_energy = 2.2 * night
		glow.omni_range = 3.2
		glow.omni_attenuation = 1.2
		glow.distance_fade_enabled = true
		glow.distance_fade_begin = 60.0
		add_child(glow)
	for i in [2, 3]:
		_smoke.append(_make_smoke(i))
		if wet > 0.2:
			_spray.append(_make_spray(i, wet))
	_sparks = _make_sparks()
	for s in [-1.0, 1.0]:
		_trails.append(_make_trail(Vector3(s * 0.72, 0.80, _spec.axles[1] + 0.86), Color(1, 0.05, 0.02), 0.07, 0.16))
		var f := MeshInstance3D.new()
		var c := CylinderMesh.new()
		c.top_radius = 0.0
		c.bottom_radius = 0.055
		c.height = 0.7
		c.radial_segments = 10
		var fm := StandardMaterial3D.new()
		fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		fm.albedo_color = Color(0.5, 0.9, 3.0)
		c.material = fm
		f.mesh = c
		f.rotation_degrees.x = 90
		f.position = Vector3(s * (0.50 if _spec.model != "mirage" else 0.16), 0.30, _spec.axles[1] + 1.35)
		f.visible = false
		add_child(f)
		_flame.append(f)
	_engine = _sound(_spec.sound, -4.0 if hero else -9.0)
	_skid = _sound("skid", -80.0)
	_nitro = _sound("nitro", -80.0)
	if hero:
		car.engine.blew_off.connect(func(b: float) -> void: Game.play("blow_off", lerpf(-22.0, -9.0, b), randf_range(0.92, 1.1)))
	if not _siren.is_empty():
		_siren_audio = _sound("siren", -10.0)


func _sound(nm: String, db: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = Game.loop_sound(nm)
	p.volume_db = db
	p.unit_size = 9.0
	p.max_distance = 160.0
	p.bus = "SFX"
	p.autoplay = true
	add_child(p)
	return p


func _make_smoke(i: int) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 48
	p.lifetime = 1.3
	p.local_coords = false
	p.emitting = false
	p.position = Vector3((-1.0 if i % 2 == 0 else 1.0) * _spec.track, 0.12, _spec.axles[1] + 0.2)
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0.6)
	m.spread = 32.0
	m.initial_velocity_min = 0.6
	m.initial_velocity_max = 2.2
	m.gravity = Vector3(0, 0.7, 0)
	m.damping_min = 0.6
	m.damping_max = 1.2
	m.angle_min = -180.0
	m.angle_max = 180.0
	m.scale_min = 0.8
	m.scale_max = 1.5
	var grow := Curve.new()
	grow.add_point(Vector2(0, 0.22))
	grow.add_point(Vector2(1, 1.0))
	var gt := CurveTexture.new()
	gt.curve = grow
	m.scale_curve = gt
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.85, 0.85, 0.88, 0.30))
	ramp.set_color(1, Color(0.8, 0.8, 0.84, 0.0))
	var rt := GradientTexture1D.new()
	rt.gradient = ramp
	m.color_ramp = rt
	p.process_material = m
	var q := QuadMesh.new()
	q.size = Vector2(2.4, 2.4)
	q.material = Game.smoke_material()
	p.draw_pass_1 = q
	add_child(p)
	return p


## Water thrown up by the rear tyres.
func _make_spray(i: int, wet: float) -> GPUParticles3D:
	var p := _make_smoke(i)
	p.amount = 64
	p.lifetime = 0.75
	var m := p.process_material as ParticleProcessMaterial
	m.direction = Vector3(0, 0.75, 1)
	m.spread = 16.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 8.0
	m.gravity = Vector3(0, -5.0, 0)
	m.scale_min = 0.35
	m.scale_max = 0.9
	((m.color_ramp as GradientTexture1D).gradient as Gradient).set_color(0, Color(0.72, 0.78, 0.86, 0.16 * wet))
	return p


func _make_sparks() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 70
	p.lifetime = 0.55
	p.local_coords = false
	p.emitting = false
	p.explosiveness = 0.1
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 0.6, 1)
	m.spread = 38.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 11.0
	m.gravity = Vector3(0, -9.8, 0)
	m.particle_flag_align_y = true
	var ramp := Gradient.new()
	ramp.set_color(0, Color(6.0, 3.6, 1.4))
	ramp.set_color(1, Color(1.6, 0.25, 0.02, 0.0))
	var rt := GradientTexture1D.new()
	rt.use_hdr = true
	rt.gradient = ramp
	m.color_ramp = rt
	p.process_material = m
	var q := QuadMesh.new()
	q.size = Vector2(0.014, 0.20)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	sm.vertex_color_use_as_albedo = true
	sm.cull_mode = BaseMaterial3D.CULL_DISABLED
	q.material = sm
	p.draw_pass_1 = q
	add_child(p)
	return p


## Records an impact: it dents the panel and scratches through the paint. Nearby hits add up, old ones make room.
func add_damage(at: Vector3, severity: float) -> void:
	severity = clampf(severity, 0.0, 1.0)
	for i in hits.size():
		var h := hits[i]
		if Vector3(h.x, h.y, h.z).distance_to(at) < 0.35:
			hits[i] = Vector4(h.x, h.y, h.z, minf(h.w + severity * 0.6, 1.0))
			_send_hits()
			return
	if hits.size() == 8:
		hits.remove_at(0)
	hits.append(Vector4(at.x, at.y, at.z, severity))
	_send_hits()


func _send_hits() -> void:
	var full := hits.duplicate()
	full.resize(8)
	paint_mat.set_shader_parameter("hits", full)


func _physics_process(dt: float) -> void:
	if car == null or _sparks == null:
		return
	_hit_rest = maxf(_hit_rest - dt, 0.0)
	if car.is_player:
		# wet roads throw up more film
		dirt = minf(dirt + absf(car.speed) * dt * (0.00002 if _spray.is_empty() else 0.00005), 0.85)
		paint_mat.set_shader_parameter("dirt", dirt)
		paint_mat.set_shader_parameter("airflow", absf(car.speed))
	var st := PhysicsServer3D.body_get_direct_state(car.get_rid())
	var on := false
	if st and absf(car.speed) > 7.0:
		for i in st.get_contact_count():
			if absf(st.get_contact_local_normal(i).y) < 0.5:
				var blow := st.get_contact_impulse(i).length() / car.mass  # change of speed, m/s
				if blow > 1.2 and _hit_rest <= 0.0:
					_hit_rest = 0.15
					add_damage(car.to_local(st.get_contact_collider_position(i)), 0.25 + blow * 0.06)
				_sparks.global_position = st.get_contact_collider_position(i)
				on = true
				break
	_sparks.emitting = on


func _make_trail(at: Vector3, colour: Color, width: float, life: float) -> Node3D:
	var t := Trail3D.new()  # new in Godot 4.8
	t.position = at
	t.width = width
	t.lifetime = life
	t.color = Color(colour, 0.55)
	t.emitting = false
	var g := Gradient.new()
	g.set_color(0, Color(colour * 2.0, 0.6))
	g.set_color(1, Color(colour, 0.0))
	t.color_gradient = g
	add_child(t)
	return t


func _process(dt: float) -> void:
	_t += dt
	if not _siren.is_empty():
		var on := fmod(_t * 3.2, 1.0) < 0.5
		_siren[0].light_energy = 7.0 if on else 0.0
		_siren[1].light_energy = 0.0 if on else 9.0
	if car == null:
		return
	for i in 4:
		var w: Dictionary = car.wheels[i]
		var p := _wheels[i]
		p.position.y = lerpf(p.position.y, _spec.radius + w.comp - Vehicle.SAG, minf(dt * 25.0, 1.0))
		p.rotation.y = -car.steer_angle if i < 2 else 0.0
		(p.get_child(0).get_child(0) as Node3D).rotation.x = -w.spin * (1.0 if i % 2 == 1 else -1.0)
	if tail_mat:
		tail_mat.emission_energy_multiplier = 7.0 if car.brake > 0.05 or car.handbrake or car.locked else 1.6
	for k in _smoke.size():
		_smoke[k].emitting = car.wheels[2 + k].slip > 0.35 and car.wheels[2 + k].contact
	for k in _spray.size():
		_spray[k].emitting = car.wheels[2 + k].contact and absf(car.speed) > 9.0
		_spray[k].amount_ratio = clampf(absf(car.speed) / 45.0, 0.15, 1.0)
	for f in _flame:
		f.visible = car.nitro_active
		if f.visible:
			f.scale = Vector3.ONE * randf_range(0.75, 1.25)
	for t in _trails:
		t.emitting = car.nitro_active or car.speed > 45.0
	if _engine:
		_engine.pitch_scale = clampf(car.rpm / 4200.0, 0.22, 2.4)
		_engine.volume_db = lerpf(-14.0, -3.0, clampf(car.throttle * 0.6 + car.rpm / car.spec.redline * 0.4, 0.0, 1.0)) - (0.0 if car.is_player else 5.0)
		_skid.volume_db = linear_to_db(maxf(car.skid * 0.5, 0.0001))
		_skid.pitch_scale = 0.85 + car.skid * 0.3
		_nitro.volume_db = -7.0 if car.nitro_active else -80.0
