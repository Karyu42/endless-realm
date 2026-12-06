class_name WildsTables
extends RefCounted
## Spawn tables from data/wilds.json (overworld.md G-OW4). Even Reach `k` is
## Verdant; odd `k` is Tidewrack. Tidewrack reuses the Sunken Orrery trash
## (dungeon-2 GE-6) and the two new overworld enemies from G-OW1.
## Missing fields are not replaced with code defaults.

const PACKED_PATH := "res://data/wilds.json"
const BIOME_VERDANT := "verdant"
const BIOME_TIDEWRACK := "tidewrack"

var radius: float = 0.0
## biome id -> {id: String, reach_parity: int, rings: Array[Dictionary]}
var biomes: Dictionary = {}
var _parity_ids: PackedStringArray = PackedStringArray()
var _valid: bool = false


static func load_default() -> WildsTables:
	var path := PACKED_PATH
	if not FileAccess.file_exists(path):
		path = DataCatalog.repo_root().path_join("data/wilds.json")
	return from_json(DataCatalog._read_json(path))


static func from_json(d: Dictionary) -> WildsTables:
	var tables := WildsTables.new()
	if d.is_empty():
		push_error("WildsTables: missing or empty wilds pack")
		return tables
	var reach: Variant = d.get("reach", null)
	if not (reach is Dictionary) or not (reach as Dictionary).has("radius"):
		push_error("WildsTables: missing reach.radius")
		return tables
	var rad := float((reach as Dictionary)["radius"])
	if rad <= 0.0:
		push_error("WildsTables: invalid reach.radius")
		return tables
	var raw: Variant = d.get("biomes", null)
	if not (raw is Array) or (raw as Array).size() != 2:
		push_error("WildsTables: biomes must list Verdant and Tidewrack")
		return tables
	var by_parity: Dictionary = {}
	var packed: Dictionary = {}
	var shapes: Array = []
	for item in raw:
		if not (item is Dictionary):
			push_error("WildsTables: biome is not an object")
			return tables
		var biome := _parse_biome(item as Dictionary, rad)
		if biome.is_empty():
			return tables
		var bid: String = biome["id"]
		var parity: int = biome["reach_parity"]
		if packed.has(bid) or by_parity.has(parity):
			push_error("WildsTables: repeated biome id or reach_parity")
			return tables
		if parity != 0 and parity != 1:
			push_error("WildsTables: reach_parity must be 0 or 1")
			return tables
		packed[bid] = biome
		by_parity[parity] = bid
		var shape: Array = []
		for ring in biome["rings"]:
			shape.append([ring["r_min"], ring["r_max"], ring["population"]])
		shapes.append(shape)
	if not by_parity.has(0) or not by_parity.has(1):
		push_error("WildsTables: biomes must cover reach_parity 0 and 1 once each")
		return tables
	if shapes[0] != shapes[1]:
		push_error("WildsTables: every biome must use the same ring radii and populations")
		return tables
	tables.radius = rad
	tables.biomes = packed
	tables._parity_ids = PackedStringArray([String(by_parity[0]), String(by_parity[1])])
	tables._valid = true
	return tables


static func _is_int_like(v: Variant) -> bool:
	return v is int or (v is float and is_equal_approx(float(v), roundf(float(v))))


static func _as_int(v: Variant) -> int:
	return int(roundf(float(v)))


static func _parse_biome(row: Dictionary, radius: float) -> Dictionary:
	if not row.has("id") or String(row["id"]) == "":
		push_error("WildsTables: biome missing id")
		return {}
	if not row.has("reach_parity") or not _is_int_like(row["reach_parity"]):
		push_error("WildsTables: biome missing reach_parity")
		return {}
	var raw: Variant = row.get("rings", null)
	if not (raw is Array) or (raw as Array).size() != 4:
		push_error("WildsTables: biome %s must have rings 1-4" % String(row["id"]))
		return {}
	var rings: Array[Dictionary] = []
	var prev_min := radius
	for i in 4:
		var item: Variant = (raw as Array)[i]
		if not (item is Dictionary):
			push_error("WildsTables: ring is not an object")
			return {}
		var ring := _parse_ring(item as Dictionary, i + 1, prev_min, i == 3)
		if ring.is_empty():
			return {}
		prev_min = float(ring["r_min"])
		rings.append(ring)
	return {
		"id": String(row["id"]),
		"reach_parity": _as_int(row["reach_parity"]),
		"rings": rings,
	}


static func _parse_ring(row: Dictionary, expect: int, prev_min: float, innermost: bool) -> Dictionary:
	for field in ["ring", "name", "r_min", "r_max", "population", "roster"]:
		if not row.has(field):
			push_error("WildsTables: ring missing %s" % field)
			return {}
	if not _is_int_like(row["ring"]) or _as_int(row["ring"]) != expect:
		push_error("WildsTables: rings must be numbered 1, 2, 3, 4 in order")
		return {}
	if String(row["name"]) == "":
		push_error("WildsTables: ring %d missing name" % expect)
		return {}
	var r_min := float(row["r_min"])
	var r_max := float(row["r_max"])
	if not is_equal_approx(r_max, prev_min):
		push_error("WildsTables: ring %d r_max must meet the ring outside it" % expect)
		return {}
	if r_min < 0.0 or r_min >= r_max:
		push_error("WildsTables: ring %d has invalid radii" % expect)
		return {}
	if innermost and not is_equal_approx(r_min, 0.0):
		push_error("WildsTables: innermost ring must start at r_min 0")
		return {}
	if not _is_int_like(row["population"]) or _as_int(row["population"]) <= 0:
		push_error("WildsTables: ring %d has invalid population" % expect)
		return {}
	var roster := _parse_roster(row["roster"], expect)
	if roster.is_empty():
		return {}
	return {
		"ring": expect,
		"name": String(row["name"]),
		"r_min": r_min,
		"r_max": r_max,
		"population": _as_int(row["population"]),
		"roster": roster,
	}


static func _parse_roster(raw: Variant, ring: int) -> Array[Dictionary]:
	var empty: Array[Dictionary] = []
	if not (raw is Array) or (raw as Array).is_empty():
		push_error("WildsTables: ring %d roster is empty" % ring)
		return empty
	var roster: Array[Dictionary] = []
	var total := 0
	var seen: Dictionary = {}
	for item in raw:
		if not (item is Dictionary):
			push_error("WildsTables: ring %d roster member is not an object" % ring)
			return empty
		var row: Dictionary = item
		if not row.has("enemy_id") or String(row["enemy_id"]) == "":
			push_error("WildsTables: ring %d roster member has no enemy_id" % ring)
			return empty
		if not row.has("w") or not _is_int_like(row["w"]) or _as_int(row["w"]) < 1:
			push_error("WildsTables: ring %d roster weight is invalid" % ring)
			return empty
		var eid := String(row["enemy_id"])
		if seen.has(eid):
			push_error("WildsTables: ring %d roster lists an enemy twice" % ring)
			return empty
		seen[eid] = true
		var pack := 1
		if row.has("pack"):
			if not _is_int_like(row["pack"]) or _as_int(row["pack"]) < 2:
				push_error("WildsTables: ring %d pack must be at least 2" % ring)
				return empty
			pack = _as_int(row["pack"])
		var w := _as_int(row["w"])
		total += w
		roster.append({"enemy_id": eid, "w": w, "pack": pack})
	if total != 100:
		push_error("WildsTables: ring %d roster weights sum to %d, expected 100" % [ring, total])
		return empty
	return roster


func is_valid() -> bool:
	return _valid


func biome_id_for_reach(k: int) -> String:
	if not _valid or _parity_ids.size() != 2:
		return ""
	return _parity_ids[posmod(k, 2)]


func biome_for_reach(k: int) -> Dictionary:
	var bid := biome_id_for_reach(k)
	if bid == "" or not biomes.has(bid):
		return {}
	return biomes[bid]


func ring_for(k: int, ring: int) -> Dictionary:
	var biome := biome_for_reach(k)
	if biome.is_empty():
		return {}
	for row in biome["rings"]:
		if int(row["ring"]) == ring:
			return row
	return {}


func roster_for(k: int, ring: int) -> Array:
	var row := ring_for(k, ring)
	if row.is_empty():
		return []
	return row["roster"]


## `roll` is in 0..99 inclusive against the roster's weights, which sum to 100.
func pick_roster_member(roster: Array, roll: int) -> Dictionary:
	if roll < 0:
		return {}
	var acc := 0
	for item in roster:
		if not (item is Dictionary) or not (item as Dictionary).has("w"):
			return {}
		acc += int((item as Dictionary)["w"])
		if roll < acc:
			return item
	return {}

