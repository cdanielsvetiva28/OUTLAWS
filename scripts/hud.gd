class_name Hud
extends Control
## In-race overlay, drawn directly so it stays sharp at any resolution.

const INK := Color(0.96, 0.96, 0.94)
const DIM := Color(0.96, 0.96, 0.94, 0.82)
const HOT := Color("#ff5a12")
const COLD := Color("#36c2ff")
const BACK := Color(0.02, 0.02, 0.03, 0.55)

var race: Race
var _msg := ""
var _msg_t := 0.0
var _pops: Array[Dictionary] = []
var _map := PackedVector2Array()
var _lo := Vector2.ZERO
var _scale := 1.0
var _blur: ColorRect
var _radio := ""
var _radio_t := 0.0


func bind(r: Race) -> void:
	race = r
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.message.connect(func(t: String, h: float) -> void:
		_msg = t
		_msg_t = h)
	r.popup.connect(func(t: String, p: int) -> void:
		_pops.push_front({"t": t, "p": p, "a": 1.6})
		if _pops.size() > 4:
			_pops.pop_back())
	if r.dispatch:
		r.dispatch.radio.connect(func(_id: StringName, t: String) -> void:
			_radio = t
			_radio_t = 3.6)
	if r.world:
		_scale = 230.0 / 1600.0
	else:
		var lo := Vector2(INF, INF)
		var hi := -lo
		for i in range(0, r.track.count, 3):
			var p := Vector2(r.track.pos[i].x, r.track.pos[i].z)
			_map.append(p)
			lo = lo.min(p)
			hi = hi.max(p)
		_map.append(_map[0])
		_lo = (lo + hi) * 0.5
		_scale = 230.0 / maxf(hi.x - lo.x, hi.y - lo.y)
	_blur = ColorRect.new()
	_blur.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_blur.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blur.show_behind_parent = true
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/speed_blur.gdshader")
	_blur.material = m
	add_child(_blur)


func _process(dt: float) -> void:
	_msg_t = maxf(_msg_t - dt, 0.0)
	_radio_t = maxf(_radio_t - dt, 0.0)
	for p in _pops:
		p.a -= dt
	_pops = _pops.filter(func(p: Dictionary) -> bool: return p.a > 0.0)
	var c := race.player
	var amount := clampf((absf(c.speed) - 42.0) / 60.0, 0.0, 0.6) + (0.5 if c.nitro_active else 0.0)
	var m := _blur.material as ShaderMaterial
	var now: float = m.get_shader_parameter("amount") if m.get_shader_parameter("amount") != null else 0.0
	now = lerpf(now, amount * (0.45 if Game.save.motion_blur else 1.0) if race.state == Race.State.RUN else 0.0, minf(dt * 5.0, 1.0))
	m.set_shader_parameter("amount", now)
	_blur.visible = now > 0.02
	queue_redraw()


func _text(f: Font, at: Vector2, t: String, sz: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
	if align == HORIZONTAL_ALIGNMENT_RIGHT:
		at.x -= w
	elif align == HORIZONTAL_ALIGNMENT_CENTER:
		at.x -= w * 0.5
	draw_string_outline(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, maxi(5, sz / 9), Color(0, 0, 0, 0.42 * col.a))
	draw_string(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)


func _draw() -> void:
	if race == null or race.player == null:
		return
	var c := race.player
	var R := HORIZONTAL_ALIGNMENT_RIGHT
	var C := HORIZONTAL_ALIGNMENT_CENTER
	var black := Game.font_black
	var bold := Game.font_bold
	var body := Game.font_body
	if race.state != Race.State.DONE:
		# place and laps
		if race.kind == Race.Kind.CIRCUIT:
			_text(black, Vector2(60, 142), str(race.me.place), 130, INK)
			var w := black.get_string_size(str(race.me.place), HORIZONTAL_ALIGNMENT_LEFT, -1, 130).x
			_text(bold, Vector2(70 + w, 92), ["ST", "ND", "RD"][race.me.place - 1] if race.me.place < 4 else "TH", 38, INK)
			_text(body, Vector2(70 + w, 138), "OF %d" % race.racers.size(), 34, DIM)
		if race.kind < Race.Kind.CRUISE:
			_text(bold, Vector2(size.x - 60, 84), "LAP %d / %d" % [mini(race.me.lap + 1, race.laps), race.laps], 44, INK, R)
			_text(bold, Vector2(size.x - 60, 128), Game.clock(race.clock - race.me.lap_start) if race.state == Race.State.RUN else "0:00.00", 38, DIM, R)
			_text(body, Vector2(size.x - 60, 166), "BEST  " + Game.clock(race.me.best), 30, DIM, R)
		# running order
		if race.kind == Race.Kind.CIRCUIT:
			var order := race.racers.duplicate()
			order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.place < b.place)
			for i in order.size():
				var e: Dictionary = order[i]
				var mine: bool = is_same(e, race.me)
				var y := 212.0 + i * 36.0
				_text(bold, Vector2(64, y), str(i + 1), 28, HOT if mine else DIM)
				_text(bold if mine else body, Vector2(94, y), e.name, 28, INK if mine else DIM)
				if not mine:
					var gap: float = e.dist - race.me.dist
					_text(body, Vector2(290, y), "%+d m" % int(gap), 26, DIM, R)
		# heat
		if Game.save.police and race.heat > 0.4 and race.kind != Race.Kind.TIME_ATTACK:
			_text(bold, Vector2(size.x * 0.5 - 130, 62), "HEAT", 32, INK, R)
			for i in 5:
				var x := size.x * 0.5 - 112 + i * 52
				draw_rect(Rect2(x, 42, 44, 16), BACK)
				draw_rect(Rect2(x, 42, 44 * clampf(race.heat - i, 0.0, 1.0), 16), HOT if fmod(race.clock, 0.6) < 0.3 or race.cops.is_empty() else COLD)
		if race.dispatch and race.dispatch.evading() > 0.0:
			_text(bold, Vector2(size.x * 0.5 - 130, 96), "EVADE", 32, COLD, R)
			draw_rect(Rect2(size.x * 0.5 - 112, 76, 252, 16), BACK)
			draw_rect(Rect2(size.x * 0.5 - 112, 76, 252 * race.dispatch.evading(), 16), COLD)
		if _radio_t > 0.0:
			_text(body, Vector2(size.x * 0.5, 134), "RADIO   " + _radio, 30, Color(INK, minf(_radio_t * 2.0, 1.0)), C)
		if race.bust > 0.0:
			_text(black, Vector2(size.x * 0.5, 180), "GET MOVING", 64, HOT, C)
			draw_rect(Rect2(size.x * 0.5 - 160, 200, 320, 12), BACK)
			draw_rect(Rect2(size.x * 0.5 - 160, 200, 320 * race.bust, 12), HOT)
		_gauge(c, Vector2(size.x - 230, size.y - 200))
		_minimap(Vector2(200, size.y - 180))
		# style chain
		if race.chain > 40.0:
			_text(black, Vector2(size.x * 0.5, size.y - 150), "%d" % int(race.chain), 76, INK, C)
			_text(bold, Vector2(size.x * 0.5, size.y - 112), "KUDOS  x%d" % race.multiplier, 32, HOT, C)
		_text(body, Vector2(size.x * 0.5, size.y - 56), "%d KUDOS" % race.kudos, 30, DIM, C)
	for i in _pops.size():
		var p := _pops[i]
		_text(bold, Vector2(size.x * 0.5, 300 + i * 46), "%s  +%d" % [p.t, p.p] if p.p > 0 else p.t, 40, Color(INK if i > 0 else HOT, minf(p.a, 1.0)), C)
	if _msg_t > 0.0:
		_text(black, Vector2(size.x * 0.5, size.y * 0.40), _msg, 170 if _msg.length() < 4 else 96, Color(INK, minf(_msg_t * 3.0, 1.0)), C)
	if race.wrong_way > 0.8:
		_text(black, Vector2(size.x * 0.5, size.y * 0.5), "WRONG WAY", 90, HOT, C)


func _gauge(c: Vehicle, at: Vector2) -> void:
	var a0 := deg_to_rad(140)
	var a1 := deg_to_rad(400)
	var f := clampf(c.rpm / c.spec.redline, 0.0, 1.0)
	draw_arc(at, 140, a0, a1, 72, BACK, 26, true)
	draw_arc(at, 140, a0, lerpf(a0, a1, f), 72, HOT if f > 0.9 else INK, 12, true)
	draw_arc(at, 140, lerpf(a0, a1, 0.9), a1, 12, HOT, 3, true)
	draw_arc(at, 116, a0, a1, 64, Color(0, 0, 0, 0.35), 9, true)
	if c.nitro > 0.005:
		draw_arc(at, 116, a0, lerpf(a0, a1, c.nitro), 64, COLD if not c.nitro_active else Color.WHITE, 8, true)
	_text(Game.font_black, at + Vector2(0, 34), str(int(absf(c.speed) * 3.6)), 104, INK, HORIZONTAL_ALIGNMENT_CENTER)
	_text(Game.font_body, at + Vector2(0, 66), "KM/H", 26, DIM, HORIZONTAL_ALIGNMENT_CENTER)
	_text(Game.font_bold, at + Vector2(0, 122), "R" if c.speed < -0.5 else str(c.gear), 50, HOT if f > 0.9 else INK, HORIZONTAL_ALIGNMENT_CENTER)
	if c.tuning and c.tuning.turbo_share > 0.0:
		draw_arc(at, 98, a0, lerpf(a0, a1, c.engine.boost), 48, HOT, 4, true)
	if c.drafting > 0.3:
		_text(Game.font_bold, at + Vector2(0, -64), "SLIPSTREAM", 24, Color(COLD, c.drafting), HORIZONTAL_ALIGNMENT_CENTER)


func _minimap(at: Vector2) -> void:
	if race.world:
		_street_map(at)
	else:
		var pts := PackedVector2Array()
		for p in _map:
			pts.append(at + (p - _lo) * _scale)
		draw_polyline(pts, BACK, 14, true)
		draw_polyline(pts, Color(INK, 0.8), 5, true)
	var dot := func(p: Vector3, col: Color, r: float) -> void:
		var q := at + (Vector2(p.x, p.z) - _lo) * _scale
		if q.distance_to(at) > 150.0:
			return
		draw_circle(q, r + 2.5, Color(0, 0, 0, 0.7))
		draw_circle(q, r, col)
	for z in race.zones:
		dot.call(z.at if race.world else race.track.at(z.s + 75.0), Color("#b26bff"), 5.0)
	for t in race.traps:
		dot.call(t.at if race.world else race.track.at(t.s), Color("#7dff6a"), 5.0)
	for e in race.racers:
		if not is_same(e, race.me):
			dot.call(e.car.global_position, Color("#ffd23a"), 5.0)
	for e in race.cops:
		dot.call(e.car.global_position, COLD if fmod(race.clock, 0.4) < 0.2 else Color("#ff2222"), 6.0)
	dot.call(race.player.global_position, HOT, 8.0)


## Free roam: the streets within 800 m, north up, centred on the player.
func _street_map(at: Vector2) -> void:
	var p := race.player.global_position
	_lo = Vector2(p.x, p.z)
	draw_circle(at, 140, BACK)
	var plan := race.world.plan
	var c := plan.cell_of(p)
	var segs := PackedVector2Array()
	for i in range(c.x - 5, c.x + 5):
		for j in range(c.y - 5, c.y + 5):
			for axis in 2:
				if plan.road(i, j, axis):
					var a := (Vector2(i, j) * WorldPlan.CELL - _lo) * _scale
					var b := (Vector2(i + int(axis == 0), j + int(axis == 1)) * WorldPlan.CELL - _lo) * _scale
					# cut the line to the dial
					var hit := Geometry2D.segment_intersects_circle(a, b, Vector2.ZERO, 134.0)
					var back := Geometry2D.segment_intersects_circle(b, a, Vector2.ZERO, 134.0)
					if a.length() > 134.0 and hit < 0.0:
						continue
					segs.append(at + (a if a.length() <= 134.0 else a.lerp(b, hit)))
					segs.append(at + (b if b.length() <= 134.0 else b.lerp(a, back)))
	if not segs.is_empty():
		draw_multiline(segs, Color(INK, 0.75), 3.0)
