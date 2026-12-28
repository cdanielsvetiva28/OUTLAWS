extends Node
## Renders stills.  godot --fixed-fps 30 --path . res://tests/shot.tscn -- <city|menu> out.png [at=0.2] [reflect=3] [q=2] [frames=40] [view=0] [cam=x,y,z,tx,ty,tz] [hud=1]

var _drawn := 7


func _ready() -> void:
	Game.persist = false
	Progression.persist = false
	AudioServer.set_bus_mute(0, true)
	var a := OS.get_cmdline_user_args()
	var o := {"at": "0.2", "reflect": "3", "q": "2", "frames": "40", "view": "0", "hud": "1", "speed": "42", "tab": "0", "car": "", "city": "", "side": "0", "drawn": "7", "blur": "0", "rt": "0", "sky": "0"}
	for x in a.slice(2):
		var kv := x.split("=")
		o[kv[0]] = kv[1]
	_drawn = int(o.drawn)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	Game.save.quality = int(o.q)
	Game.save.reflect = int(o.reflect)
	Game.save.motion_blur = o.blur == "1"
	Game.save.raytrace = o.rt == "1"
	Game.save.sky = int(o.sky)
	if o.car != "":
		Progression._state.garage[o.car] = {"installedUpgrades": {}}
		Game.save.car = o.car
	Game.apply_video()
	seed(3)
	if a[0] == "menu":
		if o.city != "":
			Game.save.city = o.city
		Progression._state.bank = 148500
		Progression._state.rep = 5200
		var m := Menu.new()
		add_child(m)
		if o.tab != "0":
			m._build(int(o.tab))
		if o.has("worn"):
			var pm := m._car.paint_mat
			pm.set_shader_parameter("dirt", 0.8)
			pm.set_shader_parameter("rain", float(o.get("rain", "0")))
			m._car.add_damage(Vector3(0.75, 0.55, -2.0), 0.9)
			m._car.add_damage(Vector3(0.95, 0.60, 0.1), 0.6)
			m._car.add_damage(Vector3(-0.9, 0.6, -0.4), 0.7)
		if o.has("close"):
			m._cam.fov = 15.0
			m._ui.visible = false
			m._pivot.position.x = -1.35
		await _wait(int(o.frames))
	else:
		var r := Race.new()
		r.autopilot = true
		r.setup(a[0], int(o.get("kind", "0")) as Race.Kind)
		r._rng.seed = 5
		add_child(r)
		r.kudos = 5400
		if o.hud == "1":
			var c := CanvasLayer.new()
			add_child(c)
			var h := Hud.new()
			c.add_child(h)
			h.bind(r)
		r.countdown = 0.0
		if o.has("heat"):
			r.heat = float(o.heat)
		var s: float = float(o.at) * r.track.length
		var spd := float(o.speed)
		for i in r.racers.size():
			var e: Dictionary = r.racers[i]
			if r.world:
				r.world.preload_around(r.track.at(s), 3)
				if o.has("coast"):
					var row := int(o.coast)
					r.world.focus = null
					r.world.preload_around(Vector3(r.world.plan.coast(row), 0, row) * WorldPlan.CELL, 2)
			var q := s + (r.racers.size() - 1 - i) * 13.0 - (0.0 if not is_same(e, r.me) else 0.0)
			e.car.locked = false
			e.car.place(r.track.frame(q, r.track.line_at(q) + (2.4 if i % 2 else -2.0), 0.1), r.track.dir(q) * spd)
			e.s = fposmod(q, r.track.length)
			e.dist = q - Game.START_LINE
			e.driver.progress = e.s
		r.camera.shot = false
		r.camera.view = int(o.view) as ChaseCamera.View
		r.camera._heading = r.track.dir(s)
		r.camera._height = r.player.global_position.y
		if o.has("cam"):
			var v: PackedFloat64Array = (o.cam as String).split_floats(",")
			var f := r.track.frame(s)
			r.camera.set_process(false)
			r.camera.look_at_from_position(f * Vector3(v[0], v[1], v[2]), f * Vector3(v[3], v[4], v[5]))
			if o.has("coast"):
				var c := Vector3(r.world.plan.coast(int(o.coast)), 0, int(o.coast)) * WorldPlan.CELL
				r.camera.look_at_from_position(c + Vector3(v[0], v[1], v[2]), c + Vector3(v[3], v[4], v[5]))
			r.camera.far = 21000.0 if r.world else 6000.0
		if o.has("cop"):
			r.dispatch.add(o.cop, r.track.frame(s - 7.5, r.track.line_at(s) + 2.2, 0.1), r.track.dir(s) * spd)
		# only probes that can matter to this still: each one costs six renders
		var kept := 0
		for p in r.builder.probes:
			var near := p.global_position.distance_to(r.track.at(s + spd * int(o.frames) / 30.0)) < 95.0
			kept += int(near)
			if not near:
				p.queue_free()
		await _wait(int(o.frames))
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(a[1])
	print("saved ", a[1], "  draw calls ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), "  gpu ms ", snappedf(RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()), 1), "  prims ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	get_tree().quit()


## Only the last frames are drawn (enough for the sky, probes and GI to settle), the rest just simulate.
func _wait(n: int) -> void:
	get_viewport().disable_3d = true
	for i in n:
		if i == n - _drawn:
			get_viewport().disable_3d = false
		await get_tree().process_frame
