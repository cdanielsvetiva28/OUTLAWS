class_name Rows
extends VBoxContainer
## A list of "LABEL  < value >" rows that works the same on mouse, keyboard and gamepad.


class Row:
	extends Button
	var change: Callable  ## func(step: int)
	var value: Callable  ## func() -> String
	var label := ""

	func refresh() -> void:
		queue_redraw()

	func _init(l: String, v: Callable, c: Callable) -> void:
		label = l
		value = v
		change = c
		custom_minimum_size = Vector2(560, 56)
		flat = true
		focus_mode = Control.FOCUS_ALL
		mouse_entered.connect(grab_focus)
		focus_entered.connect(func() -> void:
			Game.play("click", -16.0)
			queue_redraw())
		focus_exited.connect(queue_redraw)

	func _gui_input(ev: InputEvent) -> void:
		var step := 0
		if ev.is_action_pressed("ui_left", true):
			step = -1
		elif ev.is_action_pressed("ui_right", true) or ev.is_action_pressed("ui_accept"):
			step = 1
		elif ev is InputEventMouseButton and ev.pressed and ev.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			step = -1 if ev.button_index == MOUSE_BUTTON_RIGHT or (value.is_valid() and ev.position.x < size.x * 0.52 and ev.position.x > size.x * 0.40) else 1
		if step != 0:
			accept_event()
			Game.play("click", -8.0, 1.0 + step * 0.12)
			change.call(step)
			for r in get_parent().get_children():
				if r is Row:
					r.refresh()

	func _draw() -> void:
		var on := has_focus()
		var ink := Color(0.03, 0.03, 0.035) if on else Color(0.96, 0.96, 0.94)
		draw_rect(Rect2(Vector2.ZERO, size - Vector2(0, 4)), Color("#ff5a12") if on else Color(0.02, 0.02, 0.03, 0.62))
		draw_string(Game.font_bold, Vector2(22, 37), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 32, ink)
		if value.is_valid():
			var t: String = value.call()
			var x0 := size.x * 0.42
			var w := size.x - x0 - 22
			draw_string(Game.font_body, Vector2(x0, 37), t, HORIZONTAL_ALIGNMENT_CENTER, w, 32, ink)
			if on:
				draw_string(Game.font_bold, Vector2(x0, 37), "<", HORIZONTAL_ALIGNMENT_LEFT, -1, 32, ink)
				draw_string(Game.font_bold, Vector2(x0, 37), ">", HORIZONTAL_ALIGNMENT_RIGHT, w, 32, ink)


func _init() -> void:
	add_theme_constant_override("separation", 2)


func row(label: String, value: Callable, change: Callable) -> Row:
	var r := Row.new(label, value, change)
	add_child(r)
	return r


func action(label: String, run: Callable) -> Row:
	return row(label, Callable(), func(_s: int) -> void: run.call())


func pick(label: String, key: String, names: Array, after := Callable()) -> Row:
	return row(label, func() -> String: return names[Game.save[key]], func(s: int) -> void:
		Game.save[key] = posmod(int(Game.save[key]) + s, names.size())
		if after.is_valid():
			after.call())


func toggle(label: String, key: String, after := Callable()) -> Row:
	return row(label, func() -> String: return "ON" if Game.save[key] else "OFF", func(_s: int) -> void:
		Game.save[key] = not Game.save[key]
		if after.is_valid():
			after.call())


func amount(label: String, key: String, after := Callable()) -> Row:
	return row(label, func() -> String: return "%d%%" % roundi(Game.save[key] * 100.0), func(s: int) -> void:
		Game.save[key] = clampf(snappedf(Game.save[key] + s * 0.05, 0.05), 0.0, 1.0)
		if after.is_valid():
			after.call())


func video(after: Callable) -> void:
	pick("QUALITY", "quality", Game.QUALITY, after)
	pick("REFLECTIONS", "reflect", Game.REFLECT, after)
	pick("SKY", "sky", Game.SKIES, after)
	toggle("MOTION BLUR", "motion_blur", after)
	if RayLight.supported():
		toggle("RAY TRACED LIGHT", "raytrace", after)


func start() -> void:
	(get_child(0) as Control).grab_focus.call_deferred()
