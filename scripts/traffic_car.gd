class_name TrafficCar
extends RigidBody3D
## Civilian van. Rolls along its lane on rails until something hits it, then becomes a real rigid body.

var track: Track
var s := 0.0
var lane := 0.0
var way := 1.0  ## +1 with the race, -1 oncoming
var pace := 12.0
var flow := Vector3.ZERO
var struck := false
var scored := false
var _since := 0.0


func setup(t: Track, at: float, lane_offset: float, direction: float, colour: Color) -> void:
	track = t
	s = at
	lane = lane_offset
	way = direction
	pace = randf_range(10.0, 14.5)
	mass = 1500.0
	collision_layer = 4
	collision_mask = 1 | 2 | 4
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	angular_damp = 1.2
	linear_damp = 0.5
	contact_monitor = true
	max_contacts_reported = 2
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(1.8, 1.75, 4.6)
	cs.shape = b
	cs.position.y = 1.15
	add_child(cs)
	var spec := {"model": "van", "radius": 0.33, "track": 0.80, "axles": [-1.45, 1.45]}
	var v := CarVisual.new()
	add_child(v)
	v.build(spec, colour)
	v.apply_paint(colour, 0.6, 0.7, 0.0)
	global_transform = _pose()


func _pose() -> Transform3D:
	var f := track.frame(s, lane, 0.06)
	return f if way > 0.0 else f * Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)


func _physics_process(dt: float) -> void:
	if struck:
		_since += dt
		return
	s = fposmod(s + pace * way * dt, track.length)
	flow = track.dir(s) * pace * way
	global_transform = _pose()


func strike(by: Vehicle) -> void:
	if struck:
		return
	struck = true
	_since = 0.0
	freeze = false
	linear_velocity = flow.lerp(by.linear_velocity, 0.55) + Vector3.UP * 1.5
	angular_velocity = Vector3(randf_range(-1, 1), randf_range(-2, 2), randf_range(-1, 1))
	flow = Vector3.ZERO


## Puts a wrecked van back into the flow, out of sight.
func recycle(at: float, on: Track = null) -> void:
	if on:
		track = on
	struck = false
	scored = false
	freeze = true
	s = at
	global_transform = _pose()
	reset_physics_interpolation()


func stale() -> bool:
	return struck and _since > 6.0
