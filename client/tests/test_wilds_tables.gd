extends GutTest
## Wilds spawn tables from docs/design/overworld.md G-OW4: even Reach `k` is
## Verdant, odd `k` is Tidewrack. Tidewrack uses the Orrery trash from
## dungeon-2 GE-6 (Lumen Eel, Mirror Cantor, Gearclaw Crab, Spyglass Sentry)
## plus Brine Skitter and Undertow Hulk from G-OW1.


const ORRERY_TRASH: PackedStringArray = [
	"lumen_eel", "mirror_cantor", "gearclaw_crab", "spyglass_sentry",
]

## overworld.md §3.2: (enemy_id, weight, pack). Pack 1 means a single spawn.
const TIDEWRACK_ROSTERS := {
	1: [["brine_skitter", 60, 4], ["lumen_eel", 40, 1]],
	2: [["mirror_cantor", 50, 1], ["gearclaw_crab", 50, 1]],
	3: [["spyglass_sentry", 50, 1], ["undertow_hulk", 50, 1]],
	4: [["gearclaw_crab", 40, 1], ["mirror_cantor", 30, 1], ["undertow_hulk", 30, 1]],
}

const VERDANT_ROSTERS := {
	1: [["burrmite", 60, 3], ["driftcap_spore", 40, 1]],
	2: [["mossback_boar", 50, 1], ["reedling_slinger", 50, 2]],
	3: [["cinderwisp", 55, 2], ["gloomlantern_sentinel", 45, 1]],
	4: [["thornwing_harrier", 70, 1], ["gloomlantern_sentinel", 30, 1]],
}

const RING_SHAPES := [
	[1, "Brinewash Verge", 90.0, 120.0, 60],
	[2, "Sluice Moor", 60.0, 90.0, 50],
	[3, "Lamplit Shoals", 30.0, 60.0, 40],
	[4, "Drowned Heart", 0.0, 30.0, 30],
]

const ORRERY_PATTERNS := {
	"lumen_eel": "eel_wake",
	"mirror_cantor": "cantor_echo",
	"gearclaw_crab": "crab_clack",
	"spyglass_sentry": "sentry_beam",
	"brine_skitter": "skitter_spit",
	"undertow_hulk": "hulk_surge",
}


func _tables() -> WildsTables:
	var tables := WildsTables.load_default()
	assert_true(tables.is_valid())
	return tables


func _roster_triples(roster: Array) -> Array:
	var out: Array = []
	for item in roster:
		out.append([String(item["enemy_id"]), int(item["w"]), int(item["pack"])])
	return out


func test_packed_copy_exists() -> void:
	assert_true(FileAccess.file_exists("res://data/wilds.json"))


func test_even_reach_is_verdant_and_odd_reach_is_tidewrack() -> void:
	var tables := _tables()
	for k in [0, 2, 4, 20, 248]:
		assert_eq(tables.biome_id_for_reach(k), WildsTables.BIOME_VERDANT, "Reach %d" % k)
	for k in [1, 3, 21, 249, 2499]:
		assert_eq(tables.biome_id_for_reach(k), WildsTables.BIOME_TIDEWRACK, "Reach %d" % k)


func test_tidewrack_rosters_match_the_overworld_doc() -> void:
	var tables := _tables()
	for ring in TIDEWRACK_ROSTERS.keys():
		var n: int = int(ring)
		var row := tables.ring_for(1, n)
		assert_false(row.is_empty(), "Tidewrack ring %d" % n)
		var shape: Array = RING_SHAPES[n - 1]
		assert_eq(row["name"], shape[1], "ring %d name" % n)
		assert_eq(row["r_min"], shape[2], "ring %d r_min" % n)
		assert_eq(row["r_max"], shape[3], "ring %d r_max" % n)
		assert_eq(row["population"], shape[4], "ring %d population" % n)
		assert_eq(_roster_triples(tables.roster_for(1, n)), TIDEWRACK_ROSTERS[n], "ring %d roster" % n)


func test_verdant_rosters_are_unchanged() -> void:
	var tables := _tables()
	for ring in VERDANT_ROSTERS.keys():
		var n: int = int(ring)
		assert_eq(_roster_triples(tables.roster_for(0, n)), VERDANT_ROSTERS[n], "Verdant ring %d" % n)


func test_tidewrack_uses_the_orrery_trash() -> void:
	var tables := _tables()
	var ids: Dictionary = {}
	for ring in range(1, 5):
		for item in tables.roster_for(1, ring):
			ids[String(item["enemy_id"])] = true
	for eid in ORRERY_TRASH:
		assert_true(ids.has(eid), eid)
	assert_true(ids.has("brine_skitter"))
	assert_true(ids.has("undertow_hulk"))


func test_every_tidewrack_roster_id_resolves_and_can_spawn() -> void:
	var tables := _tables()
	var cat := DataCatalog.load_default()
	var sim := LocalSim.new(SimConfig.new(), 20.0, 20.0, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var seen: Dictionary = {}
	var x := 22.0
	for ring in range(1, 5):
		for item in tables.roster_for(1, ring):
			var eid: String = String(item["enemy_id"])
			if seen.has(eid):
				continue
			seen[eid] = true
			assert_not_null(cat.enemy(eid), eid)
			var pattern_id: String = String(ORRERY_PATTERNS[eid])
			assert_not_null(cat.pattern(pattern_id), pattern_id)
			var idn: int = sim.spawn_enemy(eid, x, 20.0, 1)
			assert_gt(idn, 0, eid)
			x += 3.0
	assert_eq(seen.size(), 6)


func test_weight_rolls_pick_the_orrery_eel_after_the_skitter() -> void:
	var tables := _tables()
	var roster: Array = tables.roster_for(1, 1)
	for roll in [0, 59]:
		assert_eq(String(tables.pick_roster_member(roster, roll)["enemy_id"]), "brine_skitter", "roll %d" % roll)
	for roll in [60, 99]:
		assert_eq(String(tables.pick_roster_member(roster, roll)["enemy_id"]), "lumen_eel", "roll %d" % roll)
	assert_true(tables.pick_roster_member(roster, 100).is_empty())
	assert_true(tables.pick_roster_member(roster, -1).is_empty())


func test_missing_fields_and_a_broken_roster_are_rejected() -> void:
	var good := JSON.parse_string(FileAccess.get_file_as_string("res://data/wilds.json")) as Dictionary
	assert_true(WildsTables.from_json(good).is_valid())
	for key in ["reach", "biomes"]:
		var bad := good.duplicate(true)
		bad.erase(key)
		assert_false(WildsTables.from_json(bad).is_valid(), "no %s" % key)
	var one := good.duplicate(true)
	(one["biomes"] as Array).pop_back()
	assert_false(WildsTables.from_json(one).is_valid(), "one biome")
	var weights := good.duplicate(true)
	((weights["biomes"] as Array)[1]["rings"] as Array)[0]["roster"][0]["w"] = 61
	assert_false(WildsTables.from_json(weights).is_valid(), "weights off 100")
	var unknown_shape := good.duplicate(true)
	((unknown_shape["biomes"] as Array)[1]["rings"] as Array)[0]["r_max"] = 119.0
	assert_false(WildsTables.from_json(unknown_shape).is_valid(), "ring gap")
	assert_push_error_count(5)

