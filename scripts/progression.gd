extends Node
## Autoload "Progression": bank, street rep, the garage, and every rule about them. The rest of the game may read, but
## money, rep and ownership only change through the functions below.
##
## Deterministic: no clocks and no random numbers, so the same calls from the same save always give the same save.
## Safe against repeats and races:
##   - every change is a transaction with an id; a repeated id returns the first result instead of running again
##   - transactions are serialised by a mutex and work on a copy; memory changes only after the copy is on disk
##   - the file is written beside the old one, read back, then renamed, with the previous save kept as a backup
##   - amounts are whole numbers and can never go below zero or past MAX_BANK
## Being an offline game, the checksum catches damage and casual edits, not a determined cheater.

signal changed
signal unlocked(tier: int)

enum Code { OK, UNKNOWN, ALREADY_OWNED, NOT_OWNED, REP_TOO_LOW, NOT_ENOUGH_CREDITS, MAXED, PRICE_CHANGED, SAVE_FAILED }

const VERSION := 1
const MAX_BANK := 999_999_999
const TIERS := ["", "STREET", "TUNED", "EXOTIC", "HYPERCAR"]
const MAX_LEVEL := 25
const RECEIPTS := 64
## part: [highest stage, base cost as a share of the car price, cheapest, rep level needed, black market]
const PARTS := {
	"engine": [3, 0.10, 2500, 1, false], "turbo": [3, 0.09, 2500, 2, false], "tyres": [3, 0.06, 1500, 1, false],
	"suspension": [3, 0.06, 1500, 1, false], "weight": [3, 0.08, 2000, 3, false], "nitro": [3, 0.05, 1200, 1, false],
	"ecu": [1, 0.35, 30000, 8, true], "runflats": [1, 0.18, 18000, 6, true], "plates": [1, 0.22, 22000, 10, true],
}

var path := "user://progression.json"
var persist := true
var catalogue: Dictionary = {}
var starter := ""
var _state := {}
var _lock := Mutex.new()


func _ready() -> void:
	catalogue = JSON.parse_string(FileAccess.get_file_as_string("res://data/vehicles.json"))
	for id: String in catalogue:
		if catalogue[id].get("starter", false):
			starter = id
	_state = _read(path)
	if _state.is_empty():
		_state = _read(path + ".bak")
	if _state.is_empty():
		_state = fresh()


func fresh() -> Dictionary:
	return {"version": VERSION, "seq": 0, "bank": 0, "rep": 0, "garage": {starter: {"installedUpgrades": fit({})}}, "receipts": []}


# --- reading ----------------------------------------------------------------

var bank: int:
	get:
		return _state.bank
var rep: int:
	get:
		return _state.rep


## Total rep needed for a level: 1 is free, 4 opens tier 2, 9 tier 3, 15 tier 4.
static func rep_for(level: int) -> int:
	return 0 if level <= 1 else int(round(420.0 * pow(level - 1, 1.55) / 10.0)) * 10


func level() -> int:
	var l := 1
	while l < MAX_LEVEL and rep >= rep_for(l + 1):
		l += 1
	return l


func owns(id: String) -> bool:
	return _state.garage.has(id)


## The full record for one vehicle: catalogue data plus this player's state.
func vehicle(id: String) -> Dictionary:
	var c: Dictionary = catalogue[id]
	return {
		"id": id, "name": c.name, "tier": int(c.tier), "requiredRepLevel": int(c.requiredRepLevel), "price": int(c.price),
		"owned": owns(id), "installedUpgrades": upgrades(id),
	}


## A complete, clamped upgrade set, whatever is missing or wrong in the input.
static func fit(raw: Dictionary) -> Dictionary:
	var out := {}
	for p: String in PARTS:
		out[p] = clampi(int(raw.get(p, 0)), 0, PARTS[p][0])
	return out


func upgrades(id: String) -> Dictionary:
	return fit(_state.garage[id].installedUpgrades if owns(id) else {})


func part_price(id: String, part: String) -> int:
	var p: Array = PARTS[part]
	var stage: int = upgrades(id)[part]
	return int(maxf(p[2], catalogue[id].price * p[1]) * [1.0, 1.8, 3.0][mini(stage, 2)] / 100.0) * 100


func can_buy_vehicle(id: String) -> Code:
	if not catalogue.has(id) or catalogue[id].get("hidden", false):
		return Code.UNKNOWN
	if owns(id):
		return Code.ALREADY_OWNED
	if level() < int(catalogue[id].requiredRepLevel):
		return Code.REP_TOO_LOW
	if bank < int(catalogue[id].price):
		return Code.NOT_ENOUGH_CREDITS
	return Code.OK


func can_buy_part(id: String, part: String) -> Code:
	if not PARTS.has(part) or not catalogue.has(id):
		return Code.UNKNOWN
	if not owns(id):
		return Code.NOT_OWNED
	if upgrades(id)[part] >= PARTS[part][0]:
		return Code.MAXED
	if level() < PARTS[part][3]:
		return Code.REP_TOO_LOW
	if bank < part_price(id, part):
		return Code.NOT_ENOUGH_CREDITS
	return Code.OK


# --- payouts: fixed tables, whole numbers -----------------------------------

static func race_pay(place: int, kudos: int, event: int) -> int:
	return ([6000, 4000, 2800, 1800, 1200, 800][clampi(place, 1, 6) - 1] if event == 0 else 1500) + maxi(kudos, 0) / 10


static func drift_pay(points: int) -> int:
	return 0 if points < 400 else mini(points / 2, 4000)


static func trap_pay(kmh: int, target: int) -> int:
	return 0 if kmh < target else 400 + mini((kmh - target) * 25, 2600)


## Street cred only comes from losing the police, and climbs steeply with heat.
static func escape_rep(heat: int, seconds: int) -> int:
	return [0, 60, 150, 420, 800, 1500][clampi(heat, 0, 5)] + clampi(seconds, 0, 300) * clampi(heat, 0, 5) / 2


# --- changing ---------------------------------------------------------------

## An id for one user action. Take it when the action starts; pass the same one if the action is retried.
func ticket() -> String:
	_lock.lock()
	_state.seq += 1
	var t := "t%d" % _state.seq
	_lock.unlock()
	return t


## `seen_price` is what the shop showed the player; the sale is refused if it no longer matches.
func buy_vehicle(id: String, txn: String, seen_price := -1) -> Dictionary:
	return _run(txn, func(s: Dictionary) -> Code:
		var c := can_buy_vehicle(id)
		if c == Code.OK and seen_price >= 0 and seen_price != int(catalogue[id].price):
			c = Code.PRICE_CHANGED
		if c == Code.OK:
			s.bank -= int(catalogue[id].price)
			s.garage[id] = {"installedUpgrades": fit({})}
		return c)


func buy_part(id: String, part: String, txn: String, seen_price := -1) -> Dictionary:
	return _run(txn, func(s: Dictionary) -> Code:
		var c := can_buy_part(id, part)
		if c == Code.OK and seen_price >= 0 and seen_price != part_price(id, part):
			c = Code.PRICE_CHANGED
		if c == Code.OK:
			s.bank -= part_price(id, part)
			var u := upgrades(id)
			u[part] += 1
			s.garage[id].installedUpgrades = u
		return c)


func earn(credits: int, street: int, txn: String) -> Dictionary:
	var before := level()
	var r := _run(txn, func(s: Dictionary) -> Code:
		s.bank = mini(s.bank + maxi(credits, 0), MAX_BANK)
		s.rep = mini(s.rep + maxi(street, 0), MAX_BANK)
		return Code.OK)
	for t in [4, 9, 15]:
		if before < t and level() >= t:
			unlocked.emit.call_deferred([4, 9, 15].find(t) + 2)
	return r


func _run(txn: String, work: Callable) -> Dictionary:
	_lock.lock()
	for r: Dictionary in _state.receipts:
		if r.txn == txn:
			_lock.unlock()
			return r.duplicate()
	var next: Dictionary = _state.duplicate(true)
	var code: Code = work.call(next)
	var result := {"txn": txn, "ok": code == Code.OK, "code": code, "bank": int(next.bank), "rep": int(next.rep)}
	if code == Code.OK:
		next.receipts.append(result)
		if next.receipts.size() > RECEIPTS:
			next.receipts.pop_front()
		if _write(next):
			_state = next
		else:
			result = {"txn": txn, "ok": false, "code": Code.SAVE_FAILED, "bank": bank, "rep": rep}
	_lock.unlock()
	if result.ok:
		changed.emit.call_deferred()  # callers may be on any thread
	return result.duplicate()


# --- disk -------------------------------------------------------------------

func _seal(body: String) -> String:
	return ("outlaws/%d/" % VERSION + body).sha256_text()


func _write(s: Dictionary) -> bool:
	if not persist:
		return true
	var body := JSON.stringify(s, "", true)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"seal": _seal(body), "body": body}))
	f.flush()
	var bad := f.get_error() != OK
	f.close()
	if bad or _read(tmp).is_empty():
		return false
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null:
		return false
	if FileAccess.file_exists(path) and dir.rename(path, path + ".bak") != OK:
		return false
	return dir.rename(tmp, path) == OK


## Empty when the file is missing, damaged or makes no sense.
func _read(from: String) -> Dictionary:
	if not FileAccess.file_exists(from):
		return {}
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(from)) != OK or not j.data is Dictionary:
		return {}
	var body: String = str(j.data.get("body", ""))
	if j.data.get("seal", "") != _seal(body) or j.parse(body) != OK or not j.data is Dictionary:
		return {}
	var d: Dictionary = j.data
	var s := fresh()
	s.seq = int(d.get("seq", 0))
	s.bank = clampi(int(d.get("bank", 0)), 0, MAX_BANK)
	s.rep = clampi(int(d.get("rep", 0)), 0, MAX_BANK)
	for id: String in d.get("garage", {}):
		if catalogue.has(id):
			s.garage[id] = {"installedUpgrades": fit(d.garage[id].get("installedUpgrades", {}))}
	for r: Dictionary in d.get("receipts", []):
		s.receipts.append({"txn": str(r.txn), "ok": bool(r.ok), "code": int(r.code), "bank": int(r.bank), "rep": int(r.rep)})
	return s
