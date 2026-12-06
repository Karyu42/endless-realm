extends GutTest
## Official 6-room Hollowmere Vault (content-v0.1 §3, playtest-warden.md).


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _def() -> DungeonDef:
	return _catalog().dungeon("hollowmere_vault")


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func _room(id: String) -> Dictionary:
	for room in _def().rooms:
		if String(room.get("id", "")) == id:
			return room
	return {}


func _center(room: Dictionary) -> Vector2:
	var origin: Array = room.get("origin", [0.0, 0.0])
	var size: Array = room.get("size", [0.0, 0.0])
	return Vector2(float(origin[0]) + float(size[0]) * 0.5, float(origin[1]) + float(size[1]) * 0.5)


func _configure(content_level: int, m100: int = 100) -> LocalSim:
	var def := _def()
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.configure_dungeon(def, 42, m100, content_level, content_level, pid, content_level, def.grants_persistent)
	return sim


func _enter(sim: LocalSim, room_id: String) -> void:
	var p := sim.get_player(_pid(sim))
	var c := _center(_room(room_id))
	p.x = c.x
	p.y = c.y
	p.prev_x = p.x
	p.prev_y = p.y
	sim.step()


func _living_ids(sim: LocalSim, include_boss: bool = false) -> Array:
	var ids: Array = []
	for e in sim.snapshot().enemies:
		if not e.alive:
			continue
		if e.def_id == "tallow_warden" and not include_boss:
			continue
		ids.append(e.def_id)
	ids.sort()
	return ids


func _retreat_to_antechamber(sim: LocalSim) -> void:
	var p := sim.get_player(_pid(sim))
	p.x = 1.0
	p.y = 6.0
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = maxi(p.hp, 9999)
	sim.step()


func _idle(sim: LocalSim, ticks: int) -> void:
	for _i in range(ticks):
		sim.step()


func _stand(sim: LocalSim, id: int, x: float, y: float) -> void:
	var p := sim.get_player(id)
	p.x = x
	p.y = y
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = maxi(p.hp, 9999)


func _first_trash_id(sim: LocalSim) -> int:
	for e in sim.snapshot().enemies:
		if e.alive and e.def_id != "tallow_warden":
			return e.id
	return 0


func _keep_one_trash(sim: LocalSim) -> int:
	var kept: int = _first_trash_id(sim)
	assert_gt(kept, 0)
	var pid: int = _pid(sim)
	for e in sim.snapshot().enemies:
		if e.alive and e.def_id != "tallow_warden" and e.id != kept:
			sim.hurt_enemy(e.id, e.hp, pid)
	sim.step()
	assert_eq(_living_ids(sim).size(), 1)
	return kept


func test_official_six_rooms_load() -> void:
	var def := _def()
	assert_eq(def.base_level, 10)
	assert_eq(def.rooms.size(), 6)
	assert_eq(def.corridors.size(), 5)
	var expect := {
		"antechamber": [12.0, 12.0],
		"drip_hall": [18.0, 14.0],
		"wick_kennels": [16.0, 16.0],
		"censer_gallery": [20.0, 12.0],
		"wax_chapel": [18.0, 18.0],
		"warden_sanctum": [21.0, 21.0],
	}
	var names := {
		"antechamber": "Antechamber",
		"drip_hall": "Drip Hall",
		"wick_kennels": "Wick Kennels",
		"censer_gallery": "Censer Gallery",
		"wax_chapel": "Wax Chapel",
		"warden_sanctum": "Warden's Sanctum",
	}
	var seen: Dictionary = {}
	for room in def.rooms:
		var rid: String = String(room.get("id", ""))
		seen[rid] = true
		assert_eq(String(room.get("name", "")), names[rid])
		assert_eq(float(room["size"][0]), expect[rid][0])
		assert_eq(float(room["size"][1]), expect[rid][1])
	for rid in expect:
		assert_true(seen.has(rid), rid)
	assert_has(_room("antechamber"), "arrival")
	assert_eq(_room("warden_sanctum")["spawns"].size(), 1)
	assert_eq(String(_room("warden_sanctum")["spawns"][0]["enemy_id"]), "tallow_warden")
	assert_true(_room("warden_sanctum").has("exit_portal"))
	assert_eq(_room("warden_sanctum")["pillars"].size(), 4)
	assert_true(def.practice_yard_portal.has("practice_base_level"))
	assert_eq(int(def.practice_yard_portal["practice_base_level"]), 1)
	assert_false(def.practice_grants_persistent())


func test_walkable_path_runs_from_entrance_to_boss() -> void:
	var def := _def()
	var start: Vector2 = def.arrival_point()
	assert_true(def.is_walkable(start.x, start.y), "arrival is walkable")
	var sanctum: Dictionary = _room("warden_sanctum")
	var goal := _center(sanctum)
	assert_true(def.is_walkable(goal.x, goal.y), "the Warden's tile is walkable")
	var reached: bool = _walkable_reaches(def, start, goal)
	assert_true(reached, "a walkable path joins the arrival point to the Warden")
	# Pillars are blocked and are not on that path.
	for pillar in sanctum.get("pillars", []):
		var pc := _center(pillar)
		assert_false(def.is_walkable(pc.x, pc.y), "a pillar is not walkable")


func _walkable_reaches(def: DungeonDef, start: Vector2, goal: Vector2) -> bool:
	var step: float = 0.5
	var key := func(x: float, y: float) -> Vector2i:
		return Vector2i(int(round(x / step)), int(round(y / step)))
	var open: Array[Vector2] = [start]
	var seen: Dictionary = {key.call(start.x, start.y): true}
	var guard: int = 0
	var dirs: Array[Vector2] = [Vector2(step, 0), Vector2(-step, 0), Vector2(0, step), Vector2(0, -step)]
	while not open.is_empty() and guard < 20000:
		var cur: Vector2 = open.pop_front()
		if cur.distance_to(goal) <= 1.0 and def.is_walkable(cur.x, cur.y):
			return true
		for d in dirs:
			var nxt: Vector2 = cur + d
			var k: Vector2i = key.call(nxt.x, nxt.y)
			if seen.has(k):
				continue
			if not def.is_walkable(nxt.x, nxt.y):
				continue
			seen[k] = true
			open.append(nxt)
		guard += 1
	return false


func test_room_enemy_counts_and_levels_match_the_doc() -> void:
	var rosters := {
		"drip_hall": {"waxen_acolyte": 4, "cinderwisp": 2},
		"wick_kennels": {"wickhound": 4},
		"censer_gallery": {"gloomlantern_sentinel": 2, "waxen_acolyte": 3},
		"wax_chapel": {"waxen_acolyte": 4, "wickhound": 4, "cinderwisp": 2},
		"warden_sanctum": {"tallow_warden": 1},
	}
	for e in [1, 10]:
		var sim := _configure(e)
		assert_eq(sim.snapshot().enemies.size(), 0, "Antechamber has no enemies at E=%d" % e)
		for rid in rosters:
			_enter(sim, rid)
			var got: Dictionary = {}
			for id in _living_ids(sim, true):
				if not got.has(id):
					got[id] = 0
				got[id] = int(got[id]) + 1
			assert_eq(got, rosters[rid], "%s at E=%d" % [rid, e])
			for enemy in sim.snapshot().enemies:
				assert_eq(enemy.content_level, e, "%s level at E=%d" % [enemy.def_id, e])
			if rid == "wick_kennels":
				# Wave 2: 4 more Wickhounds after wave 1 dies, at the same E.
				var pid := _pid(sim)
				for enemy in sim.snapshot().enemies:
					var es: EnemyState = sim.get_enemy(enemy.id)
					if es != null:
						es.invulnerable = false
						sim.hurt_enemy(enemy.id, es.hp, pid)
				sim.step()
				var wave2: Dictionary = {}
				for id in _living_ids(sim, true):
					if not wave2.has(id):
						wave2[id] = 0
					wave2[id] = int(wave2[id]) + 1
				assert_eq(wave2, {"wickhound": 4}, "Wick Kennels wave 2 at E=%d" % e)
				for enemy in sim.snapshot().enemies:
					assert_eq(enemy.content_level, e)
				sim.defeat_all_enemies()
				sim.step()
			elif rid != "warden_sanctum":
				sim.defeat_all_enemies()
				sim.step()


func test_exit_opens_only_on_the_wardens_death() -> void:
	var sim := _configure(10)
	_enter(sim, "warden_sanctum")
	assert_false(sim.vault_exit_open())
	assert_false(sim.boss_defeated())
	var def := _def()
	var portal: Dictionary = _room("warden_sanctum")["exit_portal"]
	# Entering the packed exit coordinate while the Warden lives does not open it.
	var p := sim.get_player(_pid(sim))
	p.x = float(portal["x"])
	p.y = float(portal["y"])
	sim.step()
	assert_false(sim.vault_exit_open())
	var warden_id: int = 0
	for e in sim.snapshot().enemies:
		if e.def_id == "tallow_warden":
			warden_id = e.id
	assert_gt(warden_id, 0)
	sim.hurt_enemy(warden_id, sim.get_enemy(warden_id).hp, _pid(sim))
	sim.step()
	assert_true(sim.boss_defeated())
	assert_true(sim.vault_exit_open())
	var exits := 0
	for item in sim.snapshot().portals:
		if item.kind == PortalSnapshot.KIND_EXIT:
			exits += 1
			assert_almost_eq(item.x, float(portal["x"]), 0.0001)
			assert_almost_eq(item.y, float(portal["y"]), 0.0001)
	assert_eq(exits, 1)
	# Practice flags stay packed: the yard door is still E=1 and non-persistent.
	assert_eq(int(def.practice_yard_portal["practice_base_level"]), 1)
	assert_eq(int(def.practice_yard_portal["m100"]), 100)
	assert_false(def.practice_grants_persistent())


func test_sanctum_door_waits_until_rooms_two_through_five_are_cleared() -> void:
	var sim := _configure(1)
	var p := sim.get_player(_pid(sim))
	# Stand in the last corridor, just west of the sanctum door, and walk east.
	# Starting here avoids activating Wax Chapel and its trash on the locked walk.
	p.x = float(_room("warden_sanctum")["origin"][0]) - 2.0
	p.y = 6.0
	p.prev_x = p.x
	p.prev_y = p.y
	for _i in range(80):
		sim.apply_input(_pid(sim), InputIntent.from_raw(_i + 1, 1.0, 0.0, 0.0, false))
		sim.step()
	assert_false(_def().room_contains(_room("warden_sanctum"), p.x, p.y), "the sanctum door stays shut")
	# Clear rooms 2–5, then the same walk enters the sanctum.
	for rid in ["drip_hall", "wick_kennels", "censer_gallery", "wax_chapel"]:
		_enter(sim, rid)
		for _w in range(3):
			sim.defeat_all_enemies()
			sim.step()
	# Approach from the last corridor, just west of the sanctum door.
	p.hp = maxi(p.hp, 9999)
	p.x = float(_room("warden_sanctum")["origin"][0]) - 2.0
	p.y = 6.0
	p.prev_x = p.x
	p.prev_y = p.y
	for _j in range(80):
		sim.apply_input(_pid(sim), InputIntent.from_raw(_j + 200, 1.0, 0.0, 0.0, false))
		sim.step()
	assert_true(_def().room_contains(_room("warden_sanctum"), p.x, p.y), "the door opens after rooms 2-5 are cleared")


func test_cleared_vault_rooms_stay_down_for_the_instance() -> void:
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	assert_gt(_living_ids(sim).size(), 0)
	assert_false(sim.room_cleared("drip_hall"))
	for _w in range(3):
		sim.defeat_all_enemies()
		sim.step()
	assert_true(sim.room_cleared("drip_hall"))
	assert_eq(sim.room_n_peak("drip_hall"), 0)
	assert_eq(_living_ids(sim).size(), 0)
	_retreat_to_antechamber(sim)
	_idle(sim, 600)
	_enter(sim, "drip_hall")
	assert_eq(_living_ids(sim).size(), 0, "a cleared room does not respawn")
	assert_true(sim.room_cleared("drip_hall"))


func test_abandoned_vault_room_heals_after_idle_and_does_not_duplicate() -> void:
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	var target: int = 0
	for e in sim.snapshot().enemies:
		if e.alive and e.def_id != "tallow_warden":
			target = e.id
			break
	assert_gt(target, 0)
	var start_hp: int = sim.get_enemy(target).hp
	sim.hurt_enemy(target, start_hp / 2, _pid(sim))
	assert_lt(sim.get_enemy(target).hp, start_hp)
	assert_eq(sim.room_n_peak("drip_hall"), 1)
	_retreat_to_antechamber(sim)
	_idle(sim, 500)
	assert_false(sim.room_cleared("drip_hall"))
	assert_lt(sim.get_enemy(target).hp, sim.get_enemy(target).max_hp())
	_idle(sim, 150)
	assert_false(sim.room_cleared("drip_hall"))
	assert_eq(sim.room_n_peak("drip_hall"), 0)
	var healed: EnemyState = sim.get_enemy(target)
	assert_not_null(healed)
	assert_true(healed.alive)
	assert_eq(healed.hp, healed.max_hp())
	assert_eq(healed.n_peak, 1)
	_enter(sim, "drip_hall")
	assert_eq(_living_ids(sim).size(), 6, "re-entry does not duplicate the roster")
	assert_false(sim.room_cleared("drip_hall"))


func test_unspawned_kennel_wave_stays_unspawned_across_a_room_reset() -> void:
	var sim := _configure(1)
	_enter(sim, "wick_kennels")
	assert_eq(_living_ids(sim).size(), 4, "wave 1 only")
	sim.defeat_all_enemies()
	_retreat_to_antechamber(sim)
	assert_eq(_living_ids(sim).size(), 0, "wave 2 did not spawn after leaving")
	_idle(sim, 600)
	assert_false(sim.room_cleared("wick_kennels"))
	_enter(sim, "wick_kennels")
	assert_eq(_living_ids(sim).size(), 4, "wave 2 starts on re-entry")
	for _w in range(3):
		sim.defeat_all_enemies()
		sim.step()
	assert_true(sim.room_cleared("wick_kennels"))
	_retreat_to_antechamber(sim)
	_idle(sim, 600)
	_enter(sim, "wick_kennels")
	assert_eq(_living_ids(sim).size(), 0, "a cleared room does not respawn")



func test_reset_vault_room_reactivates_from_in_range_players_outside_bounds() -> void:
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	assert_eq(sim.room_n_peak("drip_hall"), 1)
	_retreat_to_antechamber(sim)
	_idle(sim, 600)
	assert_eq(sim.room_n_peak("drip_hall"), 0)
	assert_false(sim.room_cleared("drip_hall"))
	var pinned: EnemyState = sim.get_enemy(_first_trash_id(sim))
	assert_not_null(pinned)
	# Pin one survivor near the west doorway so the first corridor is in range.
	pinned.x = 16.0
	pinned.y = 6.0
	pinned.prev_x = pinned.x
	pinned.prev_y = pinned.y
	var room := _room("drip_hall")
	var def := _def()
	var spots: Array[Vector2] = [
		Vector2(13.0, 5.5),
		Vector2(13.5, 6.0),
		Vector2(14.0, 6.5),
		Vector2(14.5, 6.0),
	]
	var ids: Array[int] = [_pid(sim)]
	for _i in range(3):
		ids.append(sim.alloc_player_id())
	for i in range(4):
		var at: Vector2 = spots[i]
		assert_false(def.room_contains(room, at.x, at.y), "corridor spots stay outside the room")
		if sim.get_player(ids[i]) == null:
			sim.place_player(ids[i], at.x, at.y)
		else:
			_stand(sim, ids[i], at.x, at.y)
	sim.step()
	assert_false(sim.room_cleared("drip_hall"))
	assert_eq(sim.room_n_peak("drip_hall"), 4)
	for e in sim.snapshot().enemies:
		if e.alive and e.def_id != "tallow_warden":
			assert_eq(sim.get_enemy(e.id).n_peak, 4)


func test_abandoned_vault_room_resets_on_the_idle_boundary() -> void:
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	var target: int = _first_trash_id(sim)
	assert_gt(target, 0)
	var start_hp: int = sim.get_enemy(target).hp
	sim.hurt_enemy(target, start_hp / 2, _pid(sim))
	assert_lt(sim.get_enemy(target).hp, start_hp)
	# Leave without a step so the idle count is exact.
	_stand(sim, _pid(sim), 1.0, 6.0)
	_idle(sim, 599)
	assert_eq(sim.room_n_peak("drip_hall"), 1)
	assert_lt(sim.get_enemy(target).hp, sim.get_enemy(target).max_hp(), "599 out-of-range ticks do not reset")
	# Coming back in range at tick 599 restarts the window.
	var c := _center(_room("drip_hall"))
	_stand(sim, _pid(sim), c.x, c.y)
	sim.step()
	assert_eq(sim.room_n_peak("drip_hall"), 1)
	assert_lt(sim.get_enemy(target).hp, sim.get_enemy(target).max_hp())
	_stand(sim, _pid(sim), 1.0, 6.0)
	_idle(sim, 599)
	assert_eq(sim.room_n_peak("drip_hall"), 1)
	assert_lt(sim.get_enemy(target).hp, sim.get_enemy(target).max_hp())
	_idle(sim, 1)
	assert_eq(sim.room_n_peak("drip_hall"), 0)
	var healed: EnemyState = sim.get_enemy(target)
	assert_not_null(healed)
	assert_true(healed.alive)
	assert_eq(healed.hp, healed.max_hp())
	assert_eq(healed.n_peak, 1)


func test_vault_room_range_includes_the_twelve_tile_edge() -> void:
	var room := _room("drip_hall")
	# Pin the survivor at a known west-side stand, and put the second
	# player in the walkable antechamber so movement cannot slide them.
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	assert_eq(sim.room_n_peak("drip_hall"), 1)
	var kept: int = _keep_one_trash(sim)
	var e: EnemyState = sim.get_enemy(kept)
	e.x = 19.0
	e.y = 6.0
	e.prev_x = e.x
	e.prev_y = e.y
	var at := Vector2(e.x - LocalSim.N_PEAK_RANGE_TILES, e.y)
	assert_false(_def().room_contains(room, at.x, at.y))
	assert_true(_def().is_walkable(at.x, at.y))
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, at.x, at.y)
	sim.step()
	assert_eq(sim.room_n_peak("drip_hall"), 2, "a player at exactly 12 tiles counts")

	var sim2 := _configure(1)
	_enter(sim2, "drip_hall")
	var kept2: int = _keep_one_trash(sim2)
	var e2: EnemyState = sim2.get_enemy(kept2)
	e2.x = 19.0
	e2.y = 6.0
	e2.prev_x = e2.x
	e2.prev_y = e2.y
	var over := Vector2(e2.x - (LocalSim.N_PEAK_RANGE_TILES + 0.5), e2.y)
	assert_false(_def().room_contains(room, over.x, over.y))
	assert_true(_def().is_walkable(over.x, over.y))
	var pid3: int = sim2.alloc_player_id()
	sim2.place_player(pid3, over.x, over.y)
	sim2.step()
	assert_eq(sim2.room_n_peak("drip_hall"), 1, "a player just beyond 12 tiles does not count")


func test_abandoned_vault_room_heals_to_full_at_n_one_after_a_scaled_group() -> void:
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	var target: int = _first_trash_id(sim)
	assert_gt(target, 0)
	var c := _center(_room("drip_hall"))
	_stand(sim, _pid(sim), c.x, c.y)
	for i in range(3):
		var id: int = sim.alloc_player_id()
		sim.place_player(id, c.x + 0.3 * float(i), c.y)
	sim.step()
	assert_eq(sim.room_n_peak("drip_hall"), 4)
	var scaled: EnemyState = sim.get_enemy(target)
	assert_eq(scaled.n_peak, 4)
	var scaled_max: int = scaled.max_hp()
	sim.hurt_enemy(target, scaled.hp / 2, _pid(sim))
	assert_lt(sim.get_enemy(target).hp, scaled_max)
	for id in sim.player_ids():
		_stand(sim, id, 1.0, 6.0)
	_idle(sim, 600)
	var healed: EnemyState = sim.get_enemy(target)
	assert_not_null(healed)
	assert_true(healed.alive)
	assert_eq(healed.n_peak, 1)
	assert_eq(healed.hp, healed.max_hp())
	assert_lt(healed.max_hp(), scaled_max)
	assert_eq(sim.room_n_peak("drip_hall"), 0)


func test_idle_timer_counts_a_player_at_exactly_twelve_tiles() -> void:
	# The same 12-tile rule that counts for n_peak also holds the idle timer.
	# n_peak is a peak, so both players must be counted on the same tick
	# before the host leaves the room.
	var room := _room("drip_hall")
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	var kept: int = _keep_one_trash(sim)
	var e: EnemyState = sim.get_enemy(kept)
	var pin := Vector2(19.0, 6.0)
	e.x = pin.x
	e.y = pin.y
	e.prev_x = pin.x
	e.prev_y = pin.y
	var start_hp: int = e.hp
	sim.hurt_enemy(kept, start_hp / 2, _pid(sim))
	assert_true(e.damaged_by.has(_pid(sim)))
	var at := Vector2(pin.x - 12.0, pin.y)
	assert_false(_def().room_contains(room, at.x, at.y))
	assert_true(_def().is_walkable(at.x, at.y))
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, at.x, at.y)
	e.x = pin.x
	e.y = pin.y
	e.prev_x = pin.x
	e.prev_y = pin.y
	sim.step()
	assert_eq(sim.room_n_peak("drip_hall"), 2, "a player at exactly 12 tiles counts")
	# The host leaves; the player at exactly 12 tiles keeps the idle timer from firing.
	_stand(sim, _pid(sim), 1.0, 6.0)
	for _i in range(600):
		e.x = pin.x
		e.y = pin.y
		e.prev_x = pin.x
		e.prev_y = pin.y
		sim.step()
	assert_eq(sim.room_n_peak("drip_hall"), 2, "a player at exactly 12 tiles holds the room")
	assert_lt(sim.get_enemy(kept).hp, sim.get_enemy(kept).max_hp(), "the idle timer does not fire")


func test_idle_timer_ignores_a_player_just_beyond_twelve_tiles() -> void:
	var room := _room("drip_hall")
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	var kept: int = _keep_one_trash(sim)
	var e: EnemyState = sim.get_enemy(kept)
	e.x = 19.0
	e.y = 6.0
	e.prev_x = e.x
	e.prev_y = e.y
	var start_hp: int = e.hp
	sim.hurt_enemy(kept, start_hp / 2, _pid(sim))
	_stand(sim, _pid(sim), 1.0, 6.0)
	var over := Vector2(e.x - 12.5, e.y)
	assert_false(_def().room_contains(room, over.x, over.y))
	assert_true(_def().is_walkable(over.x, over.y))
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, over.x, over.y)
	sim.step()
	assert_eq(sim.room_n_peak("drip_hall"), 1, "a player just beyond 12 tiles does not count")
	var pin := Vector2(e.x, e.y)
	for _i in range(600):
		e.x = pin.x
		e.y = pin.y
		e.prev_x = pin.x
		e.prev_y = pin.y
		sim.step()
	assert_eq(sim.room_n_peak("drip_hall"), 0, "a player just beyond 12 tiles does not hold the room")
	var healed: EnemyState = sim.get_enemy(kept)
	assert_eq(healed.hp, healed.max_hp())
	assert_eq(healed.n_peak, 1)


func test_abandoned_vault_room_clears_damaged_by_on_the_idle_reset() -> void:
	var sim := _configure(1)
	_enter(sim, "drip_hall")
	var target: int = _first_trash_id(sim)
	assert_gt(target, 0)
	var start_hp: int = sim.get_enemy(target).hp
	sim.hurt_enemy(target, start_hp / 2, _pid(sim))
	assert_true(sim.get_enemy(target).damaged_by.has(_pid(sim)))
	_stand(sim, _pid(sim), 1.0, 6.0)
	_idle(sim, 600)
	var healed: EnemyState = sim.get_enemy(target)
	assert_eq(healed.hp, healed.max_hp())
	assert_true(healed.damaged_by.is_empty(), "the idle reset clears damaged_by")


func test_sanctum_door_stays_shut_when_prep_rooms_are_entered_but_not_cleared() -> void:
	var sim := _configure(1)
	var p := sim.get_player(_pid(sim))
	for rid in ["drip_hall", "wick_kennels", "censer_gallery", "wax_chapel"]:
		_enter(sim, rid)
		assert_false(sim.room_cleared(rid))
		assert_gt(_living_ids(sim).size(), 0)
	p.hp = maxi(p.hp, 9999)
	p.x = float(_room("warden_sanctum")["origin"][0]) - 2.0
	p.y = 6.0
	p.prev_x = p.x
	p.prev_y = p.y
	for _i in range(80):
		sim.apply_input(_pid(sim), InputIntent.from_raw(_i + 1, 1.0, 0.0, 0.0, false))
		sim.step()
	assert_false(_def().room_contains(_room("warden_sanctum"), p.x, p.y), "the sanctum door stays shut")


func test_sealed_relocation_lands_on_a_walkable_tile() -> void:
	var sim := _configure(1)
	_enter(sim, "warden_sanctum")
	var opener: int = _pid(sim)
	var warden_id: int = 0
	for e in sim.snapshot().enemies:
		if e.def_id == "tallow_warden":
			warden_id = e.id
	sim.hurt_enemy(warden_id, 1, opener)
	assert_true(sim.arena_sealed())
	var inside := _center(_room("warden_sanctum"))
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, inside.x, inside.y)
	var p := sim.get_player(pid2)
	assert_not_null(p)
	assert_false(_def().room_contains(_room("warden_sanctum"), p.x, p.y))
	assert_true(_def().is_walkable(p.x, p.y), "sealed relocation lands on a walkable tile")
	assert_false(_def().pillar_contains(p.x, p.y))


func test_corridor_walls_collide_on_full_tile_bounds() -> void:
	# The first corridor is packed as y = [4.5, 7.5). Walls use each tile's
	# full bounds, so a body in the door lane cannot walk past either edge.
	var sim := _configure(1)
	var pid := _pid(sim)
	var p := sim.get_player(pid)
	p.x = 13.5
	p.y = 6.0
	p.prev_x = p.x
	p.prev_y = p.y
	for i in range(40):
		sim.apply_input(pid, InputIntent.from_raw(i + 1, 0.0, -1.0, 0.0, false))
		sim.step()
	p = sim.get_player(pid)
	assert_almost_eq(p.x, 13.5, 1e-4, "axis-aligned walk stays in the corridor")
	assert_gte(p.y, 4.5, "the south edge is not past the packed corridor")
	assert_lt(p.y, 6.0, "the body did move toward the south edge")
	p.x = 13.5
	p.y = 6.0
	p.prev_x = p.x
	p.prev_y = p.y
	for j in range(40):
		sim.apply_input(pid, InputIntent.from_raw(j + 100, 0.0, 1.0, 0.0, false))
		sim.step()
	p = sim.get_player(pid)
	assert_almost_eq(p.x, 13.5, 1e-4)
	assert_lt(p.y, 7.5, "the north edge is not past the packed corridor")
	assert_gt(p.y, 6.0, "the body did move toward the north edge")

