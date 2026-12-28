class_name PoliceDispatch
extends Node
## Runs the pursuit: heat, who is sent, box-in slots, roadblocks, spikes, line of sight, evasion, and the radio.
##   heat 1-2  patrol cruisers that tail and block
##   heat 3-4  heavy SUVs, PIT, coordinated box-in, static roadblocks (spikes from 4)
##   heat 5    tactical interceptors and rolling roadblocks
## The unit cap and the time needed to escape rise with heat.

## Hook dispatch voice, subtitles or anything else to this. `id` names the line (assets/audio/radio/<id>.wav).
signal radio(id: StringName, text: String)
signal unit_added(unit: PoliceUnit)
signal escaped(level: int, seconds: float)

const UNITS := [0, 1, 2, 3, 4, 5]
const LOOK := 0.12  ## seconds between line-of-sight checks
const SIGHT := 190.0

var race: Race
var units: Array[PoliceUnit] = []
var strips: Array[SpikeStrip] = []
var unseen := 0.0  ## seconds since anybody saw the player
var last_seen := Vector3.ZERO
var standing_down := false
var chase_time := 0.0
var _look := 0.0
var _block_wait := 14.0
var _spawn_wait := 0.0
var _quiet := 0.0  ## radio silence after a line
var _said := {}
var _call_in := 4.0
var _contact := false


func _init(r: Race) -> void:
	race = r


func level() -> int:
	return clampi(int(race.heat), 0, 5)


## Seconds out of sight needed to get away.
func escape_time() -> float:
	return (6.0 + 3.0 * level()) * (0.7 if race.player.upgrades.plates > 0 else 1.0)


func evading() -> float:
	return clampf(unseen / escape_time(), 0.0, 1.0) if level() > 0 and not units.is_empty() and unseen > 1.0 else 0.0


func obstacles() -> Array:
	var out: Array = []
	for u in units:
		out.append(u.car)
	out.append_array(race.traffic)
	return out


func _physics_process(dt: float) -> void:
	if race.state != Race.State.RUN:
		return
	var h := level()
	_quiet = maxf(_quiet - dt, 0.0)
	_spawn_wait = maxf(_spawn_wait - dt, 0.0)
	_watch(dt)
	if standing_down or h == 0:
		_withdraw()
		return
	chase_time += dt
	if _contact:
		_staff(h)
		_slots(h)
		_blocks(dt, h)
		_call(dt)
	if not units.is_empty() and unseen > escape_time():
		_lose(h)


# --- eyes -------------------------------------------------------------------

## Rays from every unit's windscreen to the player. Buildings, walls and hills block them; other cars do not.
func _watch(dt: float) -> void:
	_look -= dt
	if _look <= 0.0:
		_look = LOOK
		var space := race.get_world_3d().direct_space_state
		var p := race.player.global_position + Vector3.UP * 0.9
		_contact = units.is_empty() and level() > 0 and not standing_down
		for u in units:
			var e := u.car.global_position + Vector3.UP * 1.25
			u.sees = false
			var d := e.distance_to(p)
			if d < SIGHT:
				var q := PhysicsRayQueryParameters3D.create(e, p, 1)
				u.sees = d < 12.0 or space.intersect_ray(q).is_empty()
			_contact = _contact or u.sees
	if _contact:
		if unseen > 3.0:
			say(&"reacquired", "Visual regained. Pursuit is back on.", true)
		unseen = 0.0
		last_seen = race.player.global_position
	else:
		if unseen < 2.5 and unseen + dt >= 2.5 and level() > 0 and not units.is_empty():
			say(&"lost_visual", "Lost visual. All units, check your sectors.", true)
		unseen += dt


func _lose(h: int) -> void:
	standing_down = true
	say(&"lost_suspect", "Suspect is gone. Stand down.", true)
	escaped.emit(h, chase_time)
	race.heat = 0.0
	chase_time = 0.0


func _withdraw() -> void:
	for u in units.duplicate():
		if u.car.global_position.distance_to(race.player.global_position) > 110.0 or not u.sees:
			remove(u)
	_clear_strips()
	if units.is_empty():
		standing_down = false
		unseen = 0.0


# --- units ------------------------------------------------------------------

func _staff(h: int) -> void:
	var chasing := units.filter(func(u: PoliceUnit) -> bool: return u.post.is_empty()).size()
	if chasing < UNITS[h] and _spawn_wait <= 0.0:
		_spawn_wait = 2.5
		var n := units.size()
		var id := "police"
		if h >= 5:
			id = "police_suv" if n % 3 == 2 else "police_tac"
		elif h >= 3:
			id = "police" if n % 3 == 2 else "police_suv"
		var at := race.police_entry(units.size())
		add(id, at[0], at[1])
		if n == 0:
			say(&"engage", "Unit in pursuit. Suspect is not stopping.", true)
		elif id == "police_suv":
			say(&"suv", "Heavy interceptors are joining.")
		elif id == "police_tac":
			say(&"tactical", "Tactical units en route.")
	# stragglers are dropped only while somebody else is still on the player: a clean getaway has to end in an escape
	var close := units.any(func(u: PoliceUnit) -> bool: return u.car.global_position.distance_to(race.player.global_position) < 200.0)
	for u in units.duplicate():
		if (close and u.car.global_position.distance_to(race.player.global_position) > 420.0) or u.car.upside_down():
			if u.car.upside_down():
				say(&"unit_down", "Unit down. Continue without us.")
			remove(u)


func add(id: String, at: Transform3D, vel := Vector3.ZERO, post := {}) -> PoliceUnit:
	var e := race.make_car(id, Color("#0b0d12") if id != "police_tac" else Color("#1b1e24"), "POLICE")
	e.car.place(at, vel)
	e.car.locked = false
	var u := PoliceUnit.new(e.car, race.make_nav(at.origin), self)
	u.post = post
	if not post.is_empty():
		u.state = PoliceUnit.State.ROADBLOCK
	e.driver = u
	e.car.add_child(u)
	units.append(u)
	race.cops.append(e)
	race.share_cars()
	unit_added.emit(u)
	return u


func remove(u: PoliceUnit) -> void:
	units.erase(u)
	race.cops = race.cops.filter(func(e: Dictionary) -> bool: return e.car != u.car)
	u.car.queue_free()
	race.share_cars()


## Hands out box-in positions to the nearest units, each to the slot it is already closest to.
func _slots(h: int) -> void:
	var near := units.filter(func(u: PoliceUnit) -> bool:
		return u.post.is_empty() and u.car.global_position.distance_to(race.player.global_position) < 45.0)
	if h < 3 or near.size() < 3:
		# keep a box that is already closing unless it has really fallen apart
		if near.size() < 2 or h < 3:
			for u in units:
				u.slot = -1
		return
	var free := [0, 1, 2, 3]
	for u: PoliceUnit in near:
		free.erase(u.slot)
	for u: PoliceUnit in near:
		if u.slot >= 0 or free.is_empty():
			continue
		var at := race.player.to_local(u.car.global_position)
		var best: int = free[0]
		for k: int in free:
			if at.distance_to(PoliceUnit.SLOTS[k]) < at.distance_to(PoliceUnit.SLOTS[best]):
				best = k
		u.slot = best
		free.erase(best)
	if boxed():
		say(&"box_in", "Box them in. Bring it to a stop.")


func boxed() -> bool:
	var n := 0
	for u in units:
		if u.state == PoliceUnit.State.BOX_IN and u.slot >= 0:
			n += int(race.player.to_local(u.car.global_position).distance_to(PoliceUnit.SLOTS[u.slot]) < 4.5)
	return n >= 2


# --- roadblocks and spikes ----------------------------------------------------

func _blocks(dt: float, h: int) -> void:
	var p := race.player
	for u in units.duplicate():
		if u.post.is_empty():
			continue
		var past: float = race.player.to_local(u.car.global_position).z
		if past > 25.0 and u.car.global_position.distance_to(p.global_position) < 200.0:
			# the player got through: join the chase if there is room, else leave
			if units.filter(func(x: PoliceUnit) -> bool: return x.post.is_empty()).size() < UNITS[h]:
				u.post = {}
			elif past > 70.0:
				remove(u)
			_block_wait = maxf(_block_wait, 16.0)
	for x in strips.duplicate():
		if p.to_local(x.global_position).z > 40.0:
			strips.erase(x)
			x.queue_free()
	if h < 3 or units.any(func(u: PoliceUnit) -> bool: return not u.post.is_empty()):
		return
	_block_wait -= dt
	if _block_wait > 0.0 or p.speed < 16.0:
		return
	_block_wait = lerpf(26.0, 15.0, (h - 3) / 2.0)
	var rolling := h >= 5
	var spots := race.block_spots(170.0 if rolling else 290.0, 3 if h >= 4 else 2)
	if spots.is_empty():
		return
	for k in spots.size() - 1:
		# parked nose to tail across the lanes, or rolling along abreast
		var f: Transform3D = spots[k].at
		if not rolling:
			f = f * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
		add("police_suv", f, -f.basis.z * 17.0 if rolling else Vector3.ZERO, {"moving": rolling, "offset": spots[k].offset, "dir": -f.basis.z})
	if h >= 4 and not rolling:
		var s := SpikeStrip.new(5.0)
		race.add_child(s)
		s.global_transform = spots[-1].at  # the last spot is the gap that was left open
		s.struck.connect(func(c: Vehicle) -> void:
			if c == race.player:
				say(&"spikes_hit", "Spikes hit. Suspect is losing grip.", true))
		strips.append(s)
		say(&"spikes", "Deploying spikes.", true)
	else:
		say(&"rolling" if rolling else &"roadblock", "Rolling roadblock is set." if rolling else "Roadblock ahead of the suspect.", true)


func _clear_strips() -> void:
	for x in strips:
		x.queue_free()
	strips.clear()


# --- radio --------------------------------------------------------------------

func _call(dt: float) -> void:
	_call_in -= dt
	if _call_in > 0.0:
		return
	_call_in = 11.0
	var v := race.player.linear_velocity
	if v.length() < 12.0:
		say(&"slow", "Suspect is slowing down.")
		return
	# -Z is north
	var k := posmod(roundi(atan2(v.x, -v.z) / (PI * 0.5)), 4)
	var way: String = ["north", "east", "south", "west"][k]
	say(StringName("heading_" + way), "Suspect heading %s%s." % [way, " at high speed" if v.length() > 38.0 else ""])


func say(id: StringName, text: String, urgent := false) -> void:
	var now := race.clock
	if (_quiet > 0.0 and not urgent) or now - _said.get(id, -99.0) < 9.0:
		return
	_said[id] = now
	_quiet = 3.5
	radio.emit(id, text)
