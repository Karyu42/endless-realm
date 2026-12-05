extends GutTest
## Overworld enemies and patterns from docs/design/overworld.md (G-OW1):
## Brine Skitter, Undertow Hulk, Briarhorn Stag and Gravelamp Sexton.


const ENEMY_IDS := ["brine_skitter", "undertow_hulk", "briarhorn_stag", "gravelamp_sexton"]
const PATTERN_IDS := [
	"skitter_spit", "hulk_surge", "stag_antlers", "stag_hoofbeat", "sexton_embers", "sexton_toll",
]


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _enemy(id: String) -> EnemyDef:
	var def: EnemyDef = _catalog().enemy(id)
	assert_not_null(def, id)
	return def


func _pattern(id: String) -> PatternDef:
	var def: PatternDef = _catalog().pattern(id)
	assert_not_null(def, id)
	return def


## A wilds sim with the player at (20, 20), nearly unkillable, and one enemy
## `dist` tiles to the east. Returns {sim, id, pid}.
func _fight(enemy_id: String, dist: float, level: int = 1) -> Dictionary:
	var sim := LocalSim.new(SimConfig.new(), 20.0, 20.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	var p := sim.get_player(pid)
	p.hp = 1000000
	var eid: int = sim.spawn_enemy(enemy_id, 20.0 + dist, 20.0, level)
	assert_gt(eid, 0, enemy_id)
	return {"sim": sim, "id": eid, "pid": pid}


## Steps until `volleys` volleys have fired. Each entry is
## {tick, pattern_id, bullets}, where bullets are that tick's shots from the
## enemy sorted by index.
func _collect_volleys(ctx: Dictionary, volleys: int, max_ticks: int = 600) -> Array:
	var sim: LocalSim = ctx["sim"]
	var eid: int = ctx["id"]
	var out: Array = []
	var seen: int = 0
	for _i in range(max_ticks):
		var fired_tick: int = sim.tick()
		sim.step()
		var e: EnemyState = sim.get_enemy(eid)
		if e == null or not e.alive:
			break
		if e.volley_index > seen:
			seen = e.volley_index
			var shots: Array = []
			for b in sim.snapshot().pattern_bullets:
				if b.source_id == eid and b.spawn_tick == fired_tick:
					shots.append(b)
			shots.sort_custom(func(a, c): return a.index < c.index)
			out.append({"tick": fired_tick, "aim": e.aim, "bullets": shots})
			if out.size() >= volleys:
				break
	return out


func _angle_diff(a: float, b: float) -> float:
	return absf(wrapf(a - b, -PI, PI))


func _hp(enemy_id: String, level: int, n: int) -> int:
	var def := _enemy(enemy_id)
	return _catalog().scaling.encounter_hp(def.base_hp, level, n, "normal")


# --- data rows ---------------------------------------------------------------


func test_enemy_rows_match_the_overworld_doc() -> void:
	var rows := {
		"brine_skitter": {
			"name": "Brine Skitter", "rank": "normal", "hp": 50, "ward": 0.0, "contact": 8,
			"damage": {"spit": 9}, "move": 4.0, "radius": 0.3, "aggro": 8.0, "deaggro": 12.0,
			"leash": 16.0, "hover": 2.5, "strafe": 30, "wander": 1.5,
			"pattern": "skitter_spit", "alt": "", "alt_every": 0, "fire": 28,
		},
		"undertow_hulk": {
			"name": "Undertow Hulk", "rank": "normal", "hp": 240, "ward": 12.0, "contact": 30,
			"damage": {"surge": 22}, "move": 1.0, "radius": 0.65, "aggro": 8.0, "deaggro": 12.0,
			"leash": 16.0, "hover": 4.0, "strafe": 60, "wander": 1.0,
			"pattern": "hulk_surge", "alt": "", "alt_every": 0, "fire": 50,
		},
		"briarhorn_stag": {
			"name": "Briarhorn Stag", "rank": "elite", "hp": 1400, "ward": 10.0, "contact": 28,
			"damage": {"antlers": 20, "hoofbeat": 22}, "move": 1.8, "radius": 0.8,
			"aggro": 12.0, "deaggro": 20.0, "leash": 16.0, "hover": 5.0, "strafe": 40, "wander": 1.8,
			"pattern": "stag_antlers", "alt": "stag_hoofbeat", "alt_every": 3, "fire": 36,
		},
		"gravelamp_sexton": {
			"name": "Gravelamp Sexton", "rank": "elite", "hp": 1450, "ward": 12.0, "contact": 30,
			"damage": {"embers": 16, "toll": 22}, "move": 1.4, "radius": 0.85,
			"aggro": 12.0, "deaggro": 20.0, "leash": 16.0, "hover": 5.0, "strafe": 40, "wander": 1.4,
			"pattern": "sexton_embers", "alt": "sexton_toll", "alt_every": 2, "fire": 50,
		},
	}
	for id in rows:
		var want: Dictionary = rows[id]
		var def := _enemy(id)
		assert_eq(def.display_name, want["name"], id)
		assert_eq(def.rank, want["rank"], id)
		assert_eq(def.base_hp, want["hp"], id)
		assert_eq(def.base_ward, want["ward"], id)
		assert_eq(def.contact_damage, want["contact"], id)
		assert_eq(def.damage.size(), (want["damage"] as Dictionary).size(), id)
		for key in want["damage"]:
			assert_eq(float(def.damage[key]), float(want["damage"][key]), "%s damage %s" % [id, key])
		assert_eq(def.move_speed, want["move"], id)
		assert_eq(def.radius, want["radius"], id)
		assert_eq(def.aggro_radius, want["aggro"], id)
		assert_eq(def.deaggro_radius, want["deaggro"], id)
		assert_eq(def.leash, want["leash"], id)
		assert_eq(def.hover_radius, want["hover"], id)
		assert_eq(def.strafe_switch_ticks, want["strafe"], id)
		assert_eq(def.wander_speed, want["wander"], id)
		assert_eq(def.ai_type, "chase_hover", id)
		assert_eq(def.pattern_id, want["pattern"], id)
		assert_eq(def.alt_pattern_id, want["alt"], id)
		assert_eq(def.alt_every_cycles, want["alt_every"], id)
		assert_eq(def.fire_interval_ticks, want["fire"], id)
		assert_false(def.no_leash, id)
		assert_eq(def.party_scaling, "normal", id)


func test_every_new_pattern_and_damage_key_resolves() -> void:
	for id in ENEMY_IDS:
		var def := _enemy(id)
		for pid in def.pattern_ids():
			var pat := _pattern(pid)
			assert_gt(def.damage_for(pat.damage_key), 0, "%s: %s damage_key %s" % [id, pid, pat.damage_key])


func test_pattern_rows_match_the_overworld_doc() -> void:
	var spit := _pattern("skitter_spit")
	assert_eq(spit.type, "fan")
	assert_eq(spit.count, 1)
	assert_eq(spit.aim, "aimed")
	assert_eq(spit.speed, 6.5)
	assert_eq(spit.range_tiles, 5.5)
	assert_eq(spit.size, "S")
	assert_eq(spit.damage_key, "spit")
	assert_eq(spit.trigger, "timer")

	var surge := _pattern("hulk_surge")
	assert_eq(surge.type, "ring")
	assert_eq(surge.count, 10)
	assert_eq(surge.aim, "fixed")
	assert_eq(surge.rotate_per_fire_deg, 18.0)
	assert_eq(surge.speed, 4.5)
	assert_eq(surge.range_tiles, 8.0)
	assert_eq(surge.size, "M")
	assert_eq(surge.damage_key, "surge")

	var antlers := _pattern("stag_antlers")
	assert_eq(antlers.type, "fan")
	assert_eq(antlers.count, 5)
	assert_eq(antlers.spread_deg, 60.0)
	assert_eq(antlers.aim, "aimed")
	assert_eq(antlers.speed, 7.0)
	assert_eq(antlers.range_tiles, 9.0)
	assert_eq(antlers.size, "M")
	assert_eq(antlers.damage_key, "antlers")

	var hoof := _pattern("stag_hoofbeat")
	assert_eq(hoof.type, "ring")
	assert_eq(hoof.count, 12)
	assert_eq(hoof.aim, "fixed")
	assert_eq(hoof.rotate_per_fire_deg, 15.0)
	assert_eq(hoof.speed, 5.0)
	assert_eq(hoof.range_tiles, 9.0)
	assert_eq(hoof.size, "M")
	assert_eq(hoof.damage_key, "hoofbeat")

	var embers := _pattern("sexton_embers")
	assert_eq(embers.type, "spiral")
	assert_eq(embers.arms, 2)
	assert_eq(embers.emit_interval_ticks, 4, "1 bullet per arm every 0.2 s")
	assert_eq(embers.duration_ticks, 60, "for 3.0 s")
	assert_eq(embers.rotate_per_emit_deg, 20.0)
	assert_eq(embers.aim, "aimed")
	assert_eq(embers.speed, 4.0)
	assert_eq(embers.range_tiles, 8.0)
	assert_eq(embers.size, "S")
	assert_eq(embers.damage_key, "embers")

	var toll := _pattern("sexton_toll")
	assert_eq(toll.type, "ring")
	assert_eq(toll.count, 10)
	assert_eq(toll.aim, "fixed")
	assert_eq(toll.rotate_per_fire_deg, 18.0)
	assert_eq(toll.speed, 5.0)
	assert_eq(toll.range_tiles, 9.0)
	assert_eq(toll.size, "M")
	assert_eq(toll.damage_key, "toll")
	for id in PATTERN_IDS:
		assert_eq(_pattern(id).trigger, "timer", id)


# --- stats -------------------------------------------------------------------


func test_encounter_hp_matches_the_doc_table() -> void:
	# overworld.md §7: E 6 n 1, E 21 n 1, E 100 n 8, E 5,000 n 1.
	var table := {
		"brine_skitter": [63, 100, 1547, 12548],
		"undertow_hulk": [300, 480, 7426, 60228],
		"briarhorn_stag": [1750, 2800, 43316, 351330],
		"gravelamp_sexton": [1813, 2900, 44863, 363878],
	}
	for id in table:
		var want: Array = table[id]
		assert_eq(_hp(id, 6, 1), want[0], "%s E 6 n 1" % id)
		assert_eq(_hp(id, 21, 1), want[1], "%s E 21 n 1" % id)
		assert_eq(_hp(id, 100, 8), want[2], "%s E 100 n 8" % id)
		assert_eq(_hp(id, 5000, 1), want[3], "%s E 5,000 n 1" % id)


func test_spawned_enemies_use_the_scaled_hp_and_rank() -> void:
	var table := {
		"brine_skitter": [63, 100],
		"undertow_hulk": [300, 480],
		"briarhorn_stag": [1750, 2800],
		"gravelamp_sexton": [1813, 2900],
	}
	for id in table:
		var want: Array = table[id]
		for i in range(2):
			var level: int = [6, 21][i]
			var sim := LocalSim.new(SimConfig.new(), 20.0, 20.0, _catalog())
			sim.set_lobby_settings(LobbySettings.new())
			var eid: int = sim.spawn_enemy(id, 40.0, 40.0, level)
			var e: EnemyState = sim.get_enemy(eid)
			assert_not_null(e, id)
			assert_eq(e.content_level, level, id)
			assert_eq(e.max_hp(), want[i], "%s spawns at E %d" % [id, level])
			assert_eq(e.hp, want[i], id)
	assert_eq(_enemy("briarhorn_stag").rank, "elite")
	assert_eq(_enemy("gravelamp_sexton").rank, "elite")
	assert_eq(_enemy("brine_skitter").rank, "normal")
	assert_eq(_enemy("undertow_hulk").rank, "normal")


# --- behaviour ---------------------------------------------------------------


func test_brine_skitter_spits_one_aimed_bullet_every_28_ticks() -> void:
	var ctx := _fight("brine_skitter", 6.0)
	var volleys := _collect_volleys(ctx, 4)
	assert_eq(volleys.size(), 4)
	var pat := _pattern("skitter_spit")
	for i in range(volleys.size()):
		var shots: Array = volleys[i]["bullets"]
		assert_eq(shots.size(), 1, "one bullet per spit")
		var b: PatternBullet = shots[0]
		assert_eq(b.pattern_id, "skitter_spit")
		assert_eq(b.damage_key, "spit")
		assert_eq(b.speed, 6.5)
		assert_eq(b.range_tiles, 5.5)
		assert_eq(b.radius_tiles, PatternDef.RADIUS_S)
		assert_eq(b.lifetime_ticks, PatternDef.lifetime_ticks(5.5, 6.5))
		assert_almost_eq(b.angle_rad, float(volleys[i]["aim"]), 1e-9, "aimed at the target")
		if i > 0:
			assert_eq(int(volleys[i]["tick"]) - int(volleys[i - 1]["tick"]), 28, "fire interval 1.4 s")
	assert_eq(pat.count, 1)


func test_brine_skitter_closes_to_its_hover_range_and_wanders_slowly() -> void:
	var ctx := _fight("brine_skitter", 7.0)
	var sim: LocalSim = ctx["sim"]
	var pid: int = ctx["pid"]
	var p := sim.get_player(pid)
	for _i in range(100):
		sim.step()
	var e: EnemyState = sim.get_enemy(ctx["id"])
	var dist: float = Vector2(e.x - p.x, e.y - p.y).length()
	assert_lt(dist, 3.5, "closed in from 7 tiles")
	assert_gt(dist, 1.0, "does not pile onto the player")
	# Idle (nobody within aggro 8): it stays by its spawn and never moves
	# faster than its own move speed.
	var idle := _fight("brine_skitter", 10.0)
	var isim: LocalSim = idle["sim"]
	var ie: EnemyState = isim.get_enemy(idle["id"])
	var hx: float = ie.home_x
	var hy: float = ie.home_y
	for _i in range(100):
		var px: float = ie.x
		var py: float = ie.y
		isim.step()
		assert_lte(Vector2(ie.x - px, ie.y - py).length(), 4.0 * SimConstants.TICK_DT + 1e-6)
		assert_lt(Vector2(ie.x - hx, ie.y - hy).length(), 1.0, "stays near its spawn")
		assert_false(ie.aggro, "not aggroed beyond 8 tiles")


func test_undertow_hulk_fires_a_ring_of_ten_rotating_18_degrees() -> void:
	var ctx := _fight("undertow_hulk", 6.0)
	var volleys := _collect_volleys(ctx, 3)
	assert_eq(volleys.size(), 3)
	for i in range(volleys.size()):
		var shots: Array = volleys[i]["bullets"]
		assert_eq(shots.size(), 10)
		var base: float = deg_to_rad(18.0 * float(i))
		for k in range(shots.size()):
			var b: PatternBullet = shots[k]
			assert_eq(b.pattern_id, "hulk_surge")
			assert_eq(b.damage_key, "surge")
			assert_eq(b.speed, 4.5)
			assert_eq(b.range_tiles, 8.0)
			assert_eq(b.radius_tiles, PatternDef.RADIUS_M)
			assert_almost_eq(_angle_diff(b.angle_rad, base + float(k) * deg_to_rad(36.0)), 0.0, 1e-9, "36 degrees apart, ring %d" % i)
		if i > 0:
			assert_eq(int(volleys[i]["tick"]) - int(volleys[i - 1]["tick"]), 50, "every 2.5 s")


func test_undertow_hulk_walks_slowly_and_hovers_at_four_tiles() -> void:
	var ctx := _fight("undertow_hulk", 7.0)
	var sim: LocalSim = ctx["sim"]
	var p := sim.get_player(ctx["pid"])
	var e: EnemyState = sim.get_enemy(ctx["id"])
	var fastest := 0.0
	for _i in range(200):
		var px: float = e.x
		var py: float = e.y
		sim.step()
		fastest = maxf(fastest, Vector2(e.x - px, e.y - py).length())
	assert_lte(fastest, 1.0 * SimConstants.TICK_DT + 1e-6, "1.0 tile/s")
	var dist: float = Vector2(e.x - p.x, e.y - p.y).length()
	assert_lt(dist, 4.6, "closed to about its 4 tile hover range")
	assert_gt(dist, 3.0)


func test_briarhorn_stag_fires_antlers_with_a_hoofbeat_every_third_cycle() -> void:
	var ctx := _fight("briarhorn_stag", 8.0)
	var volleys := _collect_volleys(ctx, 6)
	assert_eq(volleys.size(), 6)
	var ids: Array = []
	for v in volleys:
		ids.append(v["bullets"][0].pattern_id)
	assert_eq(ids, [
		"stag_antlers", "stag_antlers", "stag_hoofbeat",
		"stag_antlers", "stag_antlers", "stag_hoofbeat",
	], "hoofbeat replaces every third fan")
	for i in range(volleys.size()):
		if i > 0:
			assert_eq(int(volleys[i]["tick"]) - int(volleys[i - 1]["tick"]), 36, "every 1.8 s")
		var shots: Array = volleys[i]["bullets"]
		if shots[0].pattern_id == "stag_antlers":
			assert_eq(shots.size(), 5)
			var aim: float = volleys[i]["aim"]
			for k in range(5):
				var want: float = aim - deg_to_rad(30.0) + float(k) * deg_to_rad(15.0)
				assert_almost_eq(_angle_diff(shots[k].angle_rad, want), 0.0, 1e-9, "60 degree fan, bullet %d" % k)
				assert_eq(shots[k].damage_key, "antlers")
				assert_eq(shots[k].speed, 7.0)
				assert_eq(shots[k].range_tiles, 9.0)
				assert_eq(shots[k].radius_tiles, PatternDef.RADIUS_M)
		else:
			assert_eq(shots.size(), 12)
			for k in range(12):
				assert_eq(shots[k].damage_key, "hoofbeat")
				assert_eq(shots[k].speed, 5.0)
				assert_eq(shots[k].range_tiles, 9.0)
				assert_eq(shots[k].radius_tiles, PatternDef.RADIUS_M)
				if k > 0:
					assert_almost_eq(_angle_diff(shots[k].angle_rad, shots[k - 1].angle_rad), deg_to_rad(30.0), 1e-9)


func test_each_pattern_keeps_its_own_volley_count() -> void:
	var ctx := _fight("briarhorn_stag", 8.0)
	var volleys := _collect_volleys(ctx, 6)
	assert_eq(volleys.size(), 6)
	var e: EnemyState = (ctx["sim"] as LocalSim).get_enemy(ctx["id"])
	assert_eq(e.volley_index, 6, "total volleys")
	assert_eq(int(e.pattern_volleys.get("stag_antlers", 0)), 4)
	assert_eq(int(e.pattern_volleys.get("stag_hoofbeat", 0)), 2)
	# A single-pattern enemy's own count is its total.
	var hulk := _fight("undertow_hulk", 6.0)
	_collect_volleys(hulk, 3)
	var h: EnemyState = (hulk["sim"] as LocalSim).get_enemy(hulk["id"])
	assert_eq(int(h.pattern_volleys.get("hulk_surge", 0)), h.volley_index)


func test_sentinel_lantern_ring_turns_15_degrees_per_ring_volley() -> void:
	# content §3: lantern_ring is rotated +15 deg from the last ring, so the
	# fan volleys between rings do not count toward the rotation.
	var ctx := _fight("gloomlantern_sentinel", 8.0)
	var volleys := _collect_volleys(ctx, 6)
	assert_eq(volleys.size(), 6)
	var rings: Array = []
	for v in volleys:
		var shots: Array = v["bullets"]
		if shots.size() > 0 and shots[0].pattern_id == "lantern_ring":
			rings.append(shots[0].angle_rad)
	assert_gte(rings.size(), 3)
	for i in range(1, rings.size()):
		assert_almost_eq(_angle_diff(rings[i], rings[i - 1]), deg_to_rad(15.0), 1e-9)


func test_briarhorn_stag_hoofbeat_turns_15_degrees_per_ring_volley() -> void:
	# Each pattern counts its own volleys: the 3rd, 6th and 9th volleys are the
	# 1st, 2nd and 3rd rings, so they start at 0, 15 and 30 degrees.
	var ctx := _fight("briarhorn_stag", 8.0)
	var volleys := _collect_volleys(ctx, 9)
	assert_eq(volleys.size(), 9)
	var ring_index := 0
	for i in range(volleys.size()):
		var shots: Array = volleys[i]["bullets"]
		if shots[0].pattern_id != "stag_hoofbeat":
			continue
		assert_almost_eq(
			_angle_diff(shots[0].angle_rad, deg_to_rad(15.0 * float(ring_index))), 0.0, 1e-9,
			"hoofbeat %d starts at +%d degrees" % [ring_index, 15 * ring_index])
		ring_index += 1
	assert_eq(ring_index, 3, "three rings in nine volleys")


func test_gravelamp_sexton_alternates_embers_and_toll() -> void:
	var ctx := _fight("gravelamp_sexton", 8.0)
	var volleys := _collect_volleys(ctx, 4)
	assert_eq(volleys.size(), 4)
	var ids: Array = []
	for v in volleys:
		ids.append(v["bullets"][0].pattern_id)
	assert_eq(ids, ["sexton_embers", "sexton_toll", "sexton_embers", "sexton_toll"])
	for i in range(1, volleys.size()):
		assert_eq(int(volleys[i]["tick"]) - int(volleys[i - 1]["tick"]), 50, "every 2.5 s")
	for i in [1, 3]:
		var shots: Array = volleys[i]["bullets"]
		assert_eq(shots.size(), 10)
		for k in range(10):
			assert_eq(shots[k].damage_key, "toll")
			assert_eq(shots[k].speed, 5.0)
			assert_eq(shots[k].range_tiles, 9.0)
			assert_eq(shots[k].radius_tiles, PatternDef.RADIUS_M)
			if k > 0:
				assert_almost_eq(_angle_diff(shots[k].angle_rad, shots[k - 1].angle_rad), deg_to_rad(36.0), 1e-9)


func test_gravelamp_sexton_toll_turns_18_degrees_per_ring_volley() -> void:
	# Toll is every second volley, so a shared counter would turn it a full
	# 36 degrees (one ring step) at a time and it would never visibly rotate.
	var ctx := _fight("gravelamp_sexton", 8.0)
	var volleys := _collect_volleys(ctx, 8)
	assert_eq(volleys.size(), 8)
	var ring_index := 0
	for i in range(volleys.size()):
		var shots: Array = volleys[i]["bullets"]
		if shots[0].pattern_id != "sexton_toll":
			continue
		assert_almost_eq(
			_angle_diff(shots[0].angle_rad, deg_to_rad(18.0 * float(ring_index))), 0.0, 1e-9,
			"toll %d starts at +%d degrees" % [ring_index, 18 * ring_index])
		ring_index += 1
	assert_eq(ring_index, 4)


## Runs `enemy_id` against a player circling it and returns the spiral's first
## arm per emit: [{tick, angle, enemy_aim}]. Only `pattern_id` emits count.
func _spiral_emits_with_moving_target(enemy_id: String, pattern_id: String, dist: float, ticks: int) -> Array:
	var ctx := _fight(enemy_id, dist)
	var sim: LocalSim = ctx["sim"]
	var p := sim.get_player(ctx["pid"])
	var e: EnemyState = sim.get_enemy(ctx["id"])
	var out: Array = []
	var seen := {}
	for i in range(ticks):
		var a: float = float(i) * TAU / 90.0
		p.x = 20.0 + 5.0 * cos(a)
		p.y = 20.0 + 5.0 * sin(a)
		sim.step()
		for b in sim.snapshot().pattern_bullets:
			if b.source_id == e.id and b.pattern_id == pattern_id and b.index == 0 and not seen.has(b.spawn_tick):
				seen[b.spawn_tick] = true
				out.append({"tick": b.spawn_tick, "angle": b.angle_rad, "enemy_aim": e.aim})
	return out


func test_sexton_embers_lock_the_aim_when_the_volley_starts() -> void:
	var emits := _spiral_emits_with_moving_target("gravelamp_sexton", "sexton_embers", 8.0, 50 + 60 + 2)
	assert_gte(emits.size(), 15, "a full spiral was fired")
	var locked: float = emits[0]["angle"]
	var aim_lo: float = INF
	var aim_hi: float = -INF
	for i in range(15):
		assert_almost_eq(
			_angle_diff(emits[i]["angle"], locked + deg_to_rad(20.0) * float(i)), 0.0, 1e-9,
			"emit %d is the locked angle plus 20 degrees each" % i)
		var aim: float = wrapf(emits[i]["enemy_aim"], -PI, PI)
		aim_lo = minf(aim_lo, aim)
		aim_hi = maxf(aim_hi, aim)
	assert_gt(aim_hi - aim_lo, deg_to_rad(20.0), "the target really moved while the spiral ran")


func test_sexton_second_embers_volley_locks_its_own_aim() -> void:
	var emits := _spiral_emits_with_moving_target("gravelamp_sexton", "sexton_embers", 8.0, 50 + 100 + 60 + 2)
	assert_gte(emits.size(), 30)
	# Volley 2 starts 100 ticks after volley 1 and turns from its own aim.
	var first: float = emits[15]["angle"]
	assert_eq(int(emits[15]["tick"]) - int(emits[0]["tick"]), 100)
	for i in range(15):
		assert_almost_eq(
			_angle_diff(emits[15 + i]["angle"], first + deg_to_rad(20.0) * float(i)), 0.0, 1e-9)


func test_every_spiral_locks_its_aim_when_the_volley_starts() -> void:
	# Arm 0 points at the target on emit 0; every later emit adds the fixed
	# per-emit step to that locked angle, even while the target moves.
	for spec in [["cinderwisp", "wisp_spiral", 6.0, 25.0], ["gravelamp_sexton", "sexton_embers", 8.0, 20.0]]:
		assert_false(_pattern(spec[1]).reaim, "%s carries no reaim flag" % spec[1])
		var emits := _spiral_emits_with_moving_target(spec[0], spec[1], spec[2], 200)
		assert_gte(emits.size(), 4, spec[1])
		for i in range(1, emits.size()):
			if int(emits[i]["tick"]) - int(emits[i - 1]["tick"]) > 10:
				break # next volley starts and locks anew
			assert_almost_eq(
				_angle_diff(emits[i]["angle"], float(emits[0]["angle"]) + deg_to_rad(spec[3]) * float(i)), 0.0, 1e-9, spec[1])
	assert_false(_pattern("warden_spiral").reaim)


func test_gravelamp_sexton_embers_is_a_two_arm_spiral_for_three_seconds() -> void:
	var ctx := _fight("gravelamp_sexton", 8.0)
	var sim: LocalSim = ctx["sim"]
	var eid: int = ctx["id"]
	var emits := {} # spawn tick -> bullets
	var first_tick := -1
	# First volley comes 50 ticks after aggro, then the job runs 60 ticks.
	for _i in range(50 + 60 + 2):
		var t: int = sim.tick()
		sim.step()
		for b in sim.snapshot().pattern_bullets:
			if b.source_id == eid and b.pattern_id == "sexton_embers":
				if first_tick < 0:
					first_tick = b.spawn_tick
				if not emits.has(b.spawn_tick):
					emits[b.spawn_tick] = []
				if not (emits[b.spawn_tick] as Array).has(b):
					emits[b.spawn_tick].append(b)
	assert_gte(first_tick, 0, "embers fired")
	# 60 ticks every 4 -> 15 emits of 2 bullets, one per arm.
	var ticks: Array = emits.keys()
	ticks.sort()
	assert_eq(ticks.size(), 15, "15 emits over 3.0 s")
	for i in range(ticks.size()):
		assert_eq(int(ticks[i]), first_tick + 4 * i, "an emit every 0.2 s")
		var arms: Array = emits[ticks[i]]
		assert_eq(arms.size(), 2, "one bullet per arm")
		arms.sort_custom(func(a, c): return a.index < c.index)
		assert_almost_eq(_angle_diff(arms[0].angle_rad, arms[1].angle_rad), PI, 1e-9, "arms are opposite")
		assert_eq(arms[0].damage_key, "embers")
		assert_eq(arms[0].speed, 4.0)
		assert_eq(arms[0].range_tiles, 8.0)
		assert_eq(arms[0].radius_tiles, PatternDef.RADIUS_S)
	# The spiral turns +20 degrees per emit from the locked aim.
	var pat := _pattern("sexton_embers")
	var rot: Array[PatternBullet] = pat.emit(1, 0.0, 0.0, 0.0, 1)
	assert_almost_eq(rot[0].angle_rad, deg_to_rad(20.0), 1e-9)
	assert_almost_eq(rot[1].angle_rad, deg_to_rad(200.0), 1e-9)
	var all_bullets: Array[PatternBullet] = pat.emit(1, 0.0, 0.0, 0.0, 0)
	assert_eq(all_bullets.size(), 2)


func test_every_new_enemy_hits_for_its_contact_damage() -> void:
	for id in ENEMY_IDS:
		var def := _enemy(id)
		assert_gt(def.contact_damage, 0, id)
