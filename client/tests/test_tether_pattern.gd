extends GutTest
## Tether goldens from docs/design/dungeon-2.md §8 test 18, plus cancel coverage.


const SEED_COUNT := 10000


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _arena_def() -> DungeonDef:
	return DungeonDef.from_json({
		"id": "tether_arena",
		"name": "Tether Arena",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "arena", "name": "Arena", "origin": [0.0, 0.0], "size": [27.0, 27.0], "arrival": [13.5, 13.5]},
		],
		"corridors": [],
	})


func _sim_in_arena(px: float, py: float) -> LocalSim:
	var cat := _catalog()
	var sim := LocalSim.new(SimConfig.new(), px, py, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var p := sim.get_player(_pid(sim))
	p.hp = maxi(p.hp, 9999)
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, _pid(sim), 20, false)
	p.x = px
	p.y = py
	p.prev_x = p.x
	p.prev_y = p.y
	return sim


func _add_player(sim: LocalSim, x: float, y: float) -> int:
	var pid: int = sim.alloc_player_id()
	assert_true(sim.add_player(pid, {"x": x, "y": y}))
	sim._apply_pending_roster()
	var p := sim.get_player(pid)
	assert_not_null(p)
	p.hp = maxi(p.hp, 9999)
	p.x = x
	p.y = y
	p.prev_x = p.x
	p.prev_y = p.y
	return pid


func _source(sim: LocalSim, x: float = 13.5, y: float = 13.5) -> EnemyState:
	var def := EnemyDef.from_json({
		"id": "tether_source",
		"name": "Tether Source",
		"rank": "normal",
		"base": {"hp": 150, "ward": 6, "contact": 0, "damage": {"p2_tether": 12}},
		"move_speed": 0,
		"radius": 0.45,
		"aggro_radius": 16,
		"ai": {"type": "rooted", "pattern": "regent_tether", "fire_interval_ticks": 1000},
	})
	var eid: int = sim.spawn_enemy_from_def(def, x, y, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	return e


func _official() -> PatternDef:
	var def: PatternDef = _catalog().pattern("regent_tether")
	assert_not_null(def)
	return def


func _fixture() -> Dictionary:
	var path := DataCatalog.repo_root().path_join("fixtures/tethers/pairs.json")
	var f := FileAccess.open(path, FileAccess.READ)
	assert_not_null(f, path)
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	assert_typeof(parsed, TYPE_DICTIONARY)
	return parsed


func _ints2(raw: Variant) -> Array:
	var out: Array = []
	for pair in raw:
		var one: Array = []
		for v in pair:
			one.append(int(v))
		out.append(one)
	return out


func _choose(seed: int, living: Array[int], prev: Array = []) -> Array:
	var rng := PCG32.new(seed, 1)
	return TetherState.choose_pairs(rng, living, 1, 2, prev)


func test_official_tether_pattern_loads() -> void:
	var def := _official()
	assert_eq(def.type, "tether")
	assert_eq(def.pairs, 1)
	assert_eq(def.max_length, 9.0)
	assert_eq(def.duration_ticks, 160)
	assert_eq(def.tick_interval_ticks, 10)
	assert_eq(def.min_living, 2)
	assert_eq(def.damage_key, "p2_tether")
	assert_eq(def.trigger, "timer")


func test_tether_pair_choice_matches_the_golden() -> void:
	var fixture := _fixture()
	for case in fixture["cases"]:
		var seed: int = PCG32.parse_u64(String(case["seed"]))
		var living2: Array[int] = [1, 2]
		var living3: Array[int] = [1, 2, 3]
		var living4: Array[int] = [1, 2, 3, 4]
		assert_eq(_choose(seed, [1], []), _ints2(case["solo"]), "solo seed %s" % case["seed"])
		assert_eq(_choose(seed, living2, []), _ints2(case["two"]), "two seed %s" % case["seed"])
		var w1: Array = _choose(seed, living3, [])
		assert_eq(w1, _ints2(case["three_wave1"]), "three_wave1 seed %s" % case["seed"])
		assert_eq(_choose(seed, living3, w1), _ints2(case["three_wave2"]), "three_wave2 seed %s" % case["seed"])
		var f1: Array = _choose(seed, living4, [])
		assert_eq(f1, _ints2(case["four_wave1"]), "four_wave1 seed %s" % case["seed"])
		assert_eq(_choose(seed, living4, f1), _ints2(case["four_wave2"]), "four_wave2 seed %s" % case["seed"])


func test_tether_invariants_hold_across_10000_seeds() -> void:
	var living3: Array[int] = [1, 2, 3]
	for seed in range(SEED_COUNT):
		assert_eq(_choose(seed, [1], []).size(), 0, "solo seed %d" % seed)
		var two: Array = _choose(seed, [1, 2] as Array[int], [])
		assert_eq(two.size(), 1, "two seed %d" % seed)
		assert_eq(two[0].size(), 2)
		assert_true(TetherState.same_pair(int(two[0][0]), int(two[0][1]), 1, 2), "two seed %d" % seed)
		var w1: Array = _choose(seed, living3, [])
		var w2: Array = _choose(seed, living3, w1)
		assert_eq(w1.size(), 1, "three seed %d" % seed)
		assert_eq(w2.size(), 1, "three seed %d" % seed)
		assert_false(
			TetherState.same_pair(int(w1[0][0]), int(w1[0][1]), int(w2[0][0]), int(w2[0][1])),
			"seed %d reused pair" % seed
		)
		assert_eq(_choose(seed, living3, []), w1, "seed %d is deterministic" % seed)


func test_one_living_player_spawns_no_tether() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var e := _source(sim)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	assert_eq(sim.live_tethers().size(), 0)


func test_two_living_players_are_linked_and_damage_follows_length() -> void:
	# Test 18: with 2 they are linked. 9.0 deals nothing; 9.01 deals 12 to both,
	# then again 10 ticks later and no sooner.
	var sim := _sim_in_arena(13.5, 13.5)
	var a := _pid(sim)
	var b := _add_player(sim, 22.5, 13.5)
	var pa := sim.get_player(a)
	var pb := sim.get_player(b)
	pa.hp = 9999
	pb.hp = 9999
	var e := _source(sim)
	var spawn_tick: int = sim.tick()
	sim._fire_pattern(e, _official(), spawn_tick, 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	var tether: TetherState = sim.live_tethers()[0]
	assert_true(TetherState.same_pair(tether.a_id, tether.b_id, a, b))
	assert_eq(sqrt((pb.x - pa.x) * (pb.x - pa.x) + (pb.y - pa.y) * (pb.y - pa.y)), 9.0)
	assert_false(TetherState.stretched(pa.x, pa.y, pb.x, pb.y, 9.0))
	sim._tick_tethers(spawn_tick)
	assert_eq(pa.hp, 9999)
	assert_eq(pb.hp, 9999)
	pb.x = 13.5 + 9.01
	pb.prev_x = pb.x
	assert_true(TetherState.stretched(pa.x, pa.y, pb.x, pb.y, 9.0))
	sim._tick_tethers(spawn_tick)
	assert_eq(pa.hp, 9999 - 12)
	assert_eq(pb.hp, 9999 - 12)
	for i in range(1, 10):
		sim._tick_tethers(spawn_tick + i)
		assert_eq(pa.hp, 9999 - 12, "no hit at +%d" % i)
		assert_eq(pb.hp, 9999 - 12, "no hit at +%d" % i)
	sim._tick_tethers(spawn_tick + 10)
	assert_eq(pa.hp, 9999 - 24)
	assert_eq(pb.hp, 9999 - 24)


func test_a_transition_cancels_tethers() -> void:
	var sim := LocalSim.new(SimConfig.new(), 40.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var a := _pid(sim)
	sim.get_player(a).hp = 9999
	var b := _add_player(sim, 42.0, 6.0)
	sim.get_player(b).hp = 9999
	var eid: int = sim.spawn_enemy("tallow_warden", 42.0, 6.0, 1)
	var e: EnemyState = sim.get_enemy(eid)
	assert_not_null(e)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	sim.hurt_enemy(eid, e.hp - 3630, a)
	assert_eq(e.phase_id(), "t1")
	assert_eq(sim.live_tethers().size(), 0, "a transition cancels tethers")


func test_configure_and_defeat_clear_tethers() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var a := _pid(sim)
	var b := _add_player(sim, 16.0, 13.5)
	sim.get_player(a).hp = 9999
	sim.get_player(b).hp = 9999
	var e := _source(sim)
	sim._fire_pattern(e, _official(), sim.tick(), 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, a, 20, false)
	assert_eq(sim.live_tethers().size(), 0, "configure clears tethers")
	# Re-add the second player after configure rebuilds the roster.
	b = _add_player(sim, 16.0, 13.5)
	sim.get_player(a).hp = 9999
	sim.get_player(b).hp = 9999
	var bid: int = sim.spawn_enemy("tallow_warden", 13.5, 13.5, 1)
	var boss: EnemyState = sim.get_enemy(bid)
	assert_not_null(boss)
	sim._fire_pattern(boss, _official(), sim.tick(), 0.0, 0)
	assert_gt(sim.live_tethers().size(), 0)
	sim.hurt_enemy(bid, boss.hp, a)
	assert_eq(sim.live_tethers().size(), 0, "boss defeat clears tethers")


func test_death_or_leaving_the_arena_ends_the_tether() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var a := _pid(sim)
	var b := _add_player(sim, 16.0, 13.5)
	var pa := sim.get_player(a)
	var pb := sim.get_player(b)
	pa.hp = 9999
	pb.hp = 9999
	var e := _source(sim)
	var spawn_tick: int = sim.tick()
	sim._fire_pattern(e, _official(), spawn_tick, 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	pb.hp = 0
	sim._tick_tethers(spawn_tick)
	assert_eq(sim.live_tethers().size(), 0, "death ends the tether")
	assert_eq(pa.hp, 9999, "the surviving player is not hit after the partner dies")
	pb.hp = 9999
	sim._fire_pattern(e, _official(), spawn_tick + 1, 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	pb.x = 40.0
	pb.prev_x = pb.x
	sim._tick_tethers(spawn_tick + 1)
	assert_eq(sim.live_tethers().size(), 0, "leaving the arena ends the tether")
	assert_eq(pa.hp, 9999)


func _prev_key_count(sim: LocalSim) -> int:
	return sim._tether_prev.size()


func test_previous_pair_memory_survives_expiry_death_and_leaving() -> void:
	var sim := _sim_in_arena(13.5, 13.5)
	var a := _pid(sim)
	var b := _add_player(sim, 14.5, 13.5)
	var c := _add_player(sim, 15.5, 13.5)
	var e := _source(sim)
	var def := _official()
	# Natural expiry: the tether ends, the memory stays.
	var t0: int = sim.tick()
	sim._fire_pattern(e, def, t0, 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	var first: TetherState = sim.live_tethers()[0]
	var first_pair: Array = [first.a_id, first.b_id]
	assert_eq(_prev_key_count(sim), 1)
	sim._tick_tethers(t0 + def.duration_ticks)
	sim._cull_tethers(t0 + def.duration_ticks)
	assert_eq(sim.live_tethers().size(), 0, "expired")
	assert_eq(_prev_key_count(sim), 1, "memory survives a natural expiry")
	# Early end from a death: memory stays.
	var t1: int = t0 + 1000
	sim._fire_pattern(e, def, t1, 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	var second: TetherState = sim.live_tethers()[0]
	assert_false(TetherState.same_pair(first_pair[0], first_pair[1], second.a_id, second.b_id))
	sim.get_player(second.a_id).hp = 0
	sim._tick_tethers(t1)
	sim._cull_tethers(t1)
	assert_eq(sim.live_tethers().size(), 0, "ended by a death")
	assert_eq(_prev_key_count(sim), 1, "memory survives an early end by death")
	sim.get_player(second.a_id).hp = 9999
	# Early end from leaving the arena: memory stays.
	var t2: int = t0 + 2000
	sim._fire_pattern(e, def, t2, 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	var third: TetherState = sim.live_tethers()[0]
	sim.get_player(third.b_id).x = 40.0
	sim._tick_tethers(t2)
	sim._cull_tethers(t2)
	assert_eq(sim.live_tethers().size(), 0, "ended by leaving")
	assert_eq(_prev_key_count(sim), 1, "memory survives an early end by leaving")
	# A transition cancel does clear it.
	sim._cancel_tethers_from(e.id)
	assert_eq(_prev_key_count(sim), 0, "a cancel clears the memory")
	assert_true([a, b, c].size() == 3)


# --- step()-driven coverage ---------------------------------------------------------


func _wide_arena_def() -> DungeonDef:
	return DungeonDef.from_json({
		"id": "tether_wide_arena",
		"name": "Tether Wide Arena",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "arena", "name": "Arena", "origin": [0.0, 0.0], "size": [40.0, 27.0], "arrival": [13.5, 13.5]},
		],
		"corridors": [],
	})


func _loop_boss_def() -> EnemyDef:
	return EnemyDef.from_json({
		"id": "tether_loop_boss",
		"name": "Tether Loop Boss",
		"rank": "boss",
		"party_scaling": "boss",
		"target_rule": "living_in_arena",
		"base": {"hp": 6000, "ward": 24, "contact": 0, "damage": {"p2_tether": 12}},
		"move_speed": 0.0,
		"radius": 1.4,
		"aggro_radius": 40.0,
		"deaggro_radius": 60.0,
		"no_leash": true,
		"ai": {"type": "boss"},
		"phases": [
			{
				"id": "p1",
				"hp_above": 0.0,
				"move_speed": 0,
				"move": "anchor_center",
				"loops": [{"pattern": "regent_tether", "every_ticks": 240, "offset_ticks": 0}],
			},
		],
	})


func _wide_sim(xs: Array, hp: int = 100000) -> Dictionary:
	var sim := LocalSim.new(SimConfig.new(), float(xs[0]), 13.5, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var first: int = _pid(sim)
	sim.configure_dungeon(_wide_arena_def(), 42, 100, 20, 20, first, 20, false)
	var ids: Array[int] = [first]
	for i in range(1, xs.size()):
		ids.append(_add_player(sim, float(xs[i]), 13.5))
	for i in ids.size():
		var p := sim.get_player(ids[i])
		p.x = float(xs[i])
		p.y = 13.5
		p.prev_x = p.x
		p.prev_y = p.y
		p.hp = hp
	return {"sim": sim, "ids": ids}


func test_boss_loop_hits_follow_the_schedule_through_step() -> void:
	# Two players 10 tiles apart for the whole run: stretched on every tick.
	# Loop of 240 ticks: the tether is up for 160 and hits every 10 (ticks 0..150),
	# nothing on 160..239, and the next loop hits again on 240.
	var ctx := _wide_sim([10.0, 20.0])
	var sim: LocalSim = ctx.sim
	var a: SimPlayerState = sim.get_player(ctx.ids[0])
	var b: SimPlayerState = sim.get_player(ctx.ids[1])
	var boss_id: int = sim.spawn_enemy_from_def(_loop_boss_def(), 20.0, 13.5, 20)
	assert_gt(boss_id, 0)
	var start_hp: int = a.hp
	var last_hp: int = start_hp
	var hit_ticks: Array[int] = []
	for i in 500:
		sim.step()
		if a.hp != last_hp:
			hit_ticks.append(i)
			assert_eq(last_hp - a.hp, 12, "12 per hit at step %d" % i)
			assert_eq(start_hp - a.hp, start_hp - b.hp, "both players share each hit (step %d)" % i)
			last_hp = a.hp
		a.x = 10.0
		b.x = 20.0
	assert_eq(hit_ticks.slice(0, 16), [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140, 150])
	for t in range(160, 240):
		assert_false(hit_ticks.has(t), "no hit on tick %d" % t)
	assert_eq(hit_ticks[16], 240, "the next loop hits on its first tick")
	assert_eq(hit_ticks.slice(16, 32), range(240, 400, 10))
	assert_eq(hit_ticks.slice(32), [480, 490])
	assert_eq(sim.live_tethers().size(), 1, "an expired tether is culled from the live list")


func test_step_culls_an_expired_tether() -> void:
	var ctx := _wide_sim([10.0, 14.0])
	var sim: LocalSim = ctx.sim
	var src := _source(sim, 20.0, 13.5)
	sim._fire_pattern(src, _official(), sim.tick(), 0.0, 0)
	assert_eq(sim.live_tethers().size(), 1)
	for _i in 165:
		sim.step()
	assert_eq(sim.live_tethers().size(), 0)
	assert_eq(sim.snapshot().tethers.size(), 0)


func test_tether_stops_when_its_source_dies() -> void:
	var ctx := _wide_sim([10.0, 20.0])
	var sim: LocalSim = ctx.sim
	var a: SimPlayerState = sim.get_player(ctx.ids[0])
	var src := _source(sim, 20.0, 13.5)
	var t0: int = sim.tick()
	sim._fire_pattern(src, _official(), t0, 0.0, 0)
	sim._tick_tethers(t0)
	assert_eq(a.hp, 100000 - 12, "a live source's tether hits")
	src.alive = false
	sim._tick_tethers(t0 + 10)
	assert_eq(a.hp, 100000 - 12, "no further hit once the source is dead")
	assert_eq(sim.live_tethers().size(), 0)


func test_tether_stops_when_its_source_is_removed() -> void:
	var ctx := _wide_sim([10.0, 20.0])
	var sim: LocalSim = ctx.sim
	var a: SimPlayerState = sim.get_player(ctx.ids[0])
	var src := _source(sim, 20.0, 13.5)
	var t0: int = sim.tick()
	sim._fire_pattern(src, _official(), t0, 0.0, 0)
	sim._enemies.erase(src)
	sim._tick_tethers(t0)
	assert_eq(a.hp, 100000)
	assert_eq(sim.live_tethers().size(), 0)


func test_min_living_gates_the_tether() -> void:
	var raw: Dictionary = {
		"id": "tether_min_living_three",
		"type": "tether",
		"pairs": 1,
		"max_length": 9.0,
		"duration_ticks": 160,
		"tick_interval_ticks": 10,
		"min_living": 3,
		"damage_key": "p2_tether",
		"trigger": "timer",
	}
	var strict: PatternDef = PatternDef.from_json(raw)
	assert_eq(strict.min_living, 3)
	var two := _wide_sim([10.0, 20.0])
	var sim2: LocalSim = two.sim
	sim2._fire_pattern(_source(sim2, 20.0, 13.5), strict, sim2.tick(), 0.0, 0)
	assert_eq(sim2.live_tethers().size(), 0, "two living is below min_living 3")
	var three := _wide_sim([10.0, 20.0, 30.0])
	var sim3: LocalSim = three.sim
	sim3._fire_pattern(_source(sim3, 20.0, 13.5), strict, sim3.tick(), 0.0, 0)
	assert_eq(sim3.live_tethers().size(), 1, "three living meets it")
	# The data value (2) links two players.
	var sim2b: LocalSim = _wide_sim([10.0, 20.0]).sim
	sim2b._fire_pattern(_source(sim2b, 20.0, 13.5), _official(), sim2b.tick(), 0.0, 0)
	assert_eq(sim2b.live_tethers().size(), 1)


func test_a_killing_hit_ends_the_tether_for_both() -> void:
	var ctx := _wide_sim([10.0, 20.0], 12)
	var sim: LocalSim = ctx.sim
	var src := _source(sim, 20.0, 13.5)
	var t0: int = sim.tick()
	sim._fire_pattern(src, _official(), t0, 0.0, 0)
	sim._tick_tethers(t0)
	assert_eq(sim.get_player(ctx.ids[0]).hp, 0)
	assert_eq(sim.get_player(ctx.ids[1]).hp, 0)
	assert_eq(sim.live_tethers().size(), 0)


func test_tether_damage_uses_the_source_level() -> void:
	var results: Array[int] = []
	for level in [5, 20]:
		var ctx := _wide_sim([10.0, 20.0])
		var sim: LocalSim = ctx.sim
		sim.set_test_armor_ward(100.0)
		var def := EnemyDef.from_json({
			"id": "tether_leveled_source",
			"name": "Tether Leveled Source",
			"rank": "normal",
			"base": {"hp": 150, "ward": 6, "contact": 0, "damage": {"p2_tether": 12}},
			"move_speed": 0,
			"radius": 0.45,
			"aggro_radius": 16,
			"ai": {"type": "rooted", "pattern": "regent_tether", "fire_interval_ticks": 100000},
		})
		var eid: int = sim.spawn_enemy_from_def(def, 20.0, 13.5, level)
		var src: EnemyState = sim.get_enemy(eid)
		sim._fire_pattern(src, _official(), sim.tick(), 0.0, 0)
		sim._tick_tethers(sim.tick())
		var lost: int = 100000 - sim.get_player(ctx.ids[0]).hp
		var m: float = sim._scaling.m(level)
		assert_eq(lost, SimScaling.round_half_up(12.0 * 100.0 / (100.0 + 100.0 / m)), "level %d" % level)
		results.append(lost)
	assert_ne(results[0], results[1], "a different source level changes the damage")


func test_pair_choice_does_not_depend_on_the_order_of_the_ids() -> void:
	for s in 200:
		var sorted_ids: Array[int] = [1, 2, 3]
		var shuffled: Array[int] = [3, 1, 2]
		assert_eq(_choose(s, shuffled), _choose(s, sorted_ids), "seed %d" % s)
		var reversed_prev: Array = _choose(s, sorted_ids, [[2, 1]])
		assert_false(TetherState.same_pair(reversed_prev[0][0], reversed_prev[0][1], 1, 2), "reversed prev, seed %d" % s)
