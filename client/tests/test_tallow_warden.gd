extends GutTest
## Tallow Warden boss: encounter HP, phases, exit gating, and read-only getters.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0, "LocalSim must have a player")
	return ids[0]


func _vault(content_level: int = 1, m100: int = 100) -> LocalSim:
	var catalog := _catalog()
	var def := catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.configure_dungeon(def, 42, m100, content_level, content_level, pid, content_level, def.grants_persistent)
	var p := sim.get_player(pid)
	# Stand in the door lane, clear of the Warden at room center and the pillars.
	var stand := _sanctum_stand()
	p.x = stand.x
	p.y = stand.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = maxi(p.hp, 9999)
	# Activate Warden's Sanctum so the Warden spawns.
	sim.step()
	return sim


func _vault_def() -> DungeonDef:
	return _catalog().dungeon("hollowmere_vault")


func _room(id: String) -> Dictionary:
	for room in _vault_def().rooms:
		if String(room.get("id", "")) == id:
			return room
	return {}


func _room_center(id: String) -> Vector2:
	var room: Dictionary = _room(id)
	var origin: Array = room.get("origin", [0.0, 0.0])
	var size: Array = room.get("size", [0.0, 0.0])
	return Vector2(float(origin[0]) + float(size[0]) * 0.5, float(origin[1]) + float(size[1]) * 0.5)


func _sanctum_inside() -> Vector2:
	return _room_center("warden_sanctum")


func _sanctum_stand() -> Vector2:
	# Inside the sanctum, west of the Warden, on the door-lane y so we miss the pillars.
	var c := _sanctum_inside()
	return Vector2(c.x - 6.0, 6.0)


func _sanctum_inside_offset() -> Vector2:
	# A second in-arena stand, clear of the Warden at room center and the pillars.
	var c := _sanctum_inside()
	return Vector2(c.x + 5.0, 6.0)


func _sanctum_approach() -> Vector2:
	# Mid-corridor, just west of the sanctum door.
	var room: Dictionary = _room("warden_sanctum")
	return Vector2(float(room["origin"][0]) - 3.0, 6.0)


func _sealed_stand() -> Vector2:
	# Midpoint of the west doorway, stepped 0.5 tiles outward.
	var room: Dictionary = _room("warden_sanctum")
	return Vector2(float(room["origin"][0]) - 0.5, 6.0)


func _in_arena(p: SimPlayerState) -> bool:
	return p != null and _vault_def().room_contains(_room("warden_sanctum"), p.x, p.y)


func _clear_prep_rooms(sim: LocalSim) -> void:
	# Open room 6's door (content-v0.1 §3.1) without leaving the opener in trash.
	var pid := _pid(sim)
	var p := sim.get_player(pid)
	var saved := Vector2(p.x, p.y)
	for id in ["drip_hall", "wick_kennels", "censer_gallery", "wax_chapel"]:
		var c := _room_center(id)
		p.x = c.x
		p.y = c.y
		p.prev_x = p.x
		p.prev_y = p.y
		sim.step()
		for _w in range(3):
			for e in sim.snapshot().enemies:
				if e.def_id == "tallow_warden":
					continue
				var es: EnemyState = sim.get_enemy(e.id)
				if es != null and es.alive:
					es.invulnerable = false
					sim.hurt_enemy(e.id, es.hp, pid)
			sim.step()
	p.x = saved.x
	p.y = saved.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = maxi(p.hp, 9999)
	sim.step()


func _warden(sim: LocalSim) -> EnemySnapshot:
	for e in sim.snapshot().enemies:
		if e.def_id == "tallow_warden":
			return e
	return null


func test_encounter_hp_matches_content_examples() -> void:
	var s := _catalog().scaling
	assert_eq(s.m100_of_level(10), 145)
	assert_eq(s.s100(1, "boss"), 100)
	assert_eq(s.s100(8, "boss"), 625)
	assert_eq(s.encounter_hp(5500, 1, 1, "boss"), 5500, "E=1 n=1 is base HP")
	assert_eq(s.encounter_hp(5500, 10, 1, "boss"), 7975, "E=10 solo")
	assert_eq(s.encounter_hp(5500, 10, 8, "boss"), 49844, "E=10 n=8 (content-v0.1 §0.3)")
	assert_eq(s.hp_threshold(5500, 0.66), 3630)
	assert_eq(s.hp_threshold(5500, 0.33), 1815)
	assert_eq(s.riftstone_yield(100), 4)
	assert_eq(s.riftstone_yield(150), 9)
	# Mid-fight HP rise keeps the current fraction (vision §3.5).
	var max8: int = s.encounter_hp(5500, 10, 8, "boss")
	var max9: int = s.encounter_hp(5500, 10, 9, "boss")
	assert_eq(max8, 49844)
	var cur: int = s.keep_hp_fraction((max8 * 60 + 50) / 100, max8, max8)
	assert_eq(cur, 29906, "60% of 49844")
	assert_eq(s.keep_hp_fraction(29906, max8, max9), 31724, "n 8→9 at E=10 keeps the fraction")


func test_getters_are_read_only_and_start_closed() -> void:
	var catalog := _catalog()
	var yard := LocalSim.new(SimConfig.new(), 16.0, 16.0, catalog)
	yard.set_lobby_settings(LobbySettings.new())
	yard.set_practice_yard(true)
	assert_false(yard.boss_defeated())
	assert_false(yard.vault_exit_open())
	assert_false(yard.arena_sealed())
	var yard_state: Dictionary = yard.dungeon_state()
	assert_eq(yard_state["boss_defeated"], false)
	assert_eq(yard_state["vault_exit_open"], false)
	assert_eq(yard_state["arena_sealed"], false)
	# Mutating the copy must not write back into the sim.
	yard_state["boss_defeated"] = true
	yard_state["vault_exit_open"] = true
	yard_state["arena_sealed"] = true
	assert_false(yard.boss_defeated())
	assert_false(yard.vault_exit_open())
	assert_false(yard.arena_sealed())
	assert_false(yard.dungeon_state()["boss_defeated"])

	var sim := _vault()
	assert_false(sim.boss_defeated(), "the Warden is alive on room entry")
	assert_false(sim.vault_exit_open())
	assert_false(sim.arena_sealed(), "the seal starts on first damage, not on entry")
	var state: Dictionary = sim.dungeon_state()
	assert_eq(state["boss_defeated"], false)
	assert_eq(state["vault_exit_open"], false)
	assert_eq(state["arena_sealed"], false)
	state["boss_defeated"] = true
	state["vault_exit_open"] = true
	state["arena_sealed"] = true
	assert_false(sim.boss_defeated())
	assert_false(sim.vault_exit_open())
	assert_false(sim.arena_sealed())
	# Calling the getters does not change sim state.
	var tick := sim.tick()
	assert_false(sim.boss_defeated())
	assert_false(sim.vault_exit_open())
	assert_false(sim.arena_sealed())
	var _ignored: Dictionary = sim.dungeon_state()
	assert_eq(sim.tick(), tick)


func test_warden_spawns_at_scaled_hp_and_starts_in_p1() -> void:
	var sim := _vault(1, 100)
	var w := _warden(sim)
	assert_not_null(w)
	assert_eq(w.max_hp, 5500)
	assert_eq(w.hp, 5500)
	assert_eq(w.phase_id, "p1")
	assert_false(w.invulnerable)
	assert_almost_eq(w.radius, 1.20, 0.0001)


func test_p1_fires_wickring_and_drip() -> void:
	var sim := _vault()
	for _i in range(33):
		sim.step()
	var rings := 0
	var drips := 0
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id == "warden_wickring":
			rings += 1
		elif b.pattern_id == "warden_drip":
			drips += 1
	assert_gt(rings, 0, "P1 wickring should have fired by tick 32")
	assert_gt(drips, 0, "P1 drip should have fired by tick 30")


func test_wickring_rotates_from_the_last_ring_not_from_other_loops() -> void:
	# The P1 loop fires wickring and drip on interleaved clocks; each pattern
	# counts only its own volleys, so consecutive rings turn by exactly one step.
	var sim := _vault()
	var rings := {} # spawn tick -> angle of bullet index 0
	for _i in range(32 * 5 + 2):
		sim.step()
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "warden_wickring" and b.index == 0 and not rings.has(b.spawn_tick):
				rings[b.spawn_tick] = b.angle_rad
	var ticks: Array = rings.keys()
	ticks.sort()
	assert_gte(ticks.size(), 5)
	var step: float = deg_to_rad(11.25)
	for i in range(1, ticks.size()):
		var d: float = wrapf(float(rings[ticks[i]]) - float(rings[ticks[i - 1]]), -PI, PI)
		assert_almost_eq(d, step, 1e-6, "ring %d turns +11.25 deg from the last ring" % i)
	var w := sim.get_enemy(_warden(sim).id)
	assert_eq(int(w.pattern_volleys.get("warden_wickring", 0)), ticks.size())
	assert_gt(int(w.pattern_volleys.get("warden_drip", 0)), 0)
	assert_eq(w.volley_index, int(w.pattern_volleys["warden_wickring"]) + int(w.pattern_volleys["warden_drip"]))


func test_p2_spiral_locks_its_aim_when_the_volley_starts() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	sim.hurt_enemy(w.id, w.hp - 3630, pid)
	for _i in range(40):
		sim.step()
	assert_eq(sim.get_enemy(w.id).phase_id(), "p2")
	var p := sim.get_player(pid)
	var base := _sanctum_stand()
	var emits := {} # spawn tick -> angle of bullet index 0
	for i in range(80):
		# Walk the target around so a re-aiming spiral would visibly follow.
		p.x = base.x
		p.y = 6.0 + 0.04 * float(i)
		sim.step()
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "warden_spiral" and b.index == 0 and not emits.has(b.spawn_tick):
				emits[b.spawn_tick] = b.angle_rad
	var ticks: Array = emits.keys()
	ticks.sort()
	assert_gte(ticks.size(), 10)
	var step: float = deg_to_rad(9.0)
	for i in range(1, ticks.size()):
		var d: float = wrapf(float(emits[ticks[i]]) - float(emits[ticks[0]]) - step * float(i), -PI, PI)
		assert_almost_eq(d, 0.0, 1e-6, "emit %d is the locked angle plus %d steps" % [i, i])


func test_crossing_66_starts_invuln_transition_and_summons_acolytes() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	# Deal enough to land on the 66% threshold (3630 / 5500).
	sim.hurt_enemy(w.id, w.hp - 3630, pid)
	var mid := sim.get_enemy(w.id)
	assert_eq(mid.hp, 3630)
	assert_eq(mid.phase_id(), "t1")
	assert_true(mid.invulnerable)
	var before: int = mid.hp
	sim.hurt_enemy(w.id, 200, pid)
	assert_eq(sim.get_enemy(w.id).hp, before, "the Warden takes no damage during Melt")
	var acolytes := 0
	for e in sim.snapshot().enemies:
		if e.def_id == "waxen_acolyte":
			acolytes += 1
			assert_eq(e.max_hp, 150, "adds use normal-enemy scaling at n=1 E=1")
	assert_eq(acolytes, 4, "Melt spawns 4 Waxen Acolytes in the corners")
	# Adds drop no loot: kill one and confirm no bag / glint from it.
	var glint_before: int = sim.snapshot().pending_glint
	for e in sim.snapshot().enemies:
		if e.def_id == "waxen_acolyte":
			sim.hurt_enemy(e.id, e.hp, pid)
			break
	sim.step()
	assert_eq(sim.snapshot().pending_glint, glint_before)
	# 2.0 s transition (40 ticks) then P2.
	for _i in range(40):
		sim.step()
	var after := sim.get_enemy(w.id)
	assert_eq(after.phase_id(), "p2")
	assert_false(after.invulnerable)


func test_death_opens_exit_grants_loot_and_clears_bullets() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	# Fire a few ticks so bullets exist, then kill the Warden.
	# Non-idle input is required for boss-loot eligibility (vision §6.1 rule 7).
	for i in range(16):
		_hold_fire(sim, pid, i + 1)
		sim.step()
	assert_gt(sim.snapshot().pattern_bullets.size(), 0)
	sim.hurt_enemy(w.id, w.hp, pid)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_true(sim.vault_exit_open())
	assert_eq(sim.dungeon_state()["boss_defeated"], true)
	assert_eq(sim.dungeon_state()["vault_exit_open"], true)
	assert_eq(sim.snapshot().pattern_bullets.size(), 0, "death clears live enemy bullets")
	assert_eq(sim.snapshot().hazards.size(), 0)
	var exits := 0
	for item in sim.snapshot().portals:
		if item.kind == PortalSnapshot.KIND_EXIT:
			exits += 1
	assert_eq(exits, 1)
	# Boss loot: 2 guaranteed rolls at M=100, glint ×30, riftstone 4, XP ×50.
	assert_eq(sim.snapshot().ground_drops.size(), 2)
	assert_eq(sim.snapshot().pending_glint, 30, "ceil(m(1)) × 30")
	assert_eq(sim.snapshot().pending_riftstone, 4)
	assert_gt(sim.snapshot().xp_tenths, 0)
	# Acolytes from a mid-fight kill-from-full skip t1, so no adds required here.


func test_p2_and_p3_thresholds() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	sim.hurt_enemy(w.id, w.hp - 3630, pid)
	for _i in range(40):
		sim.step()
	assert_eq(sim.get_enemy(w.id).phase_id(), "p2")
	# P2 loop: pools at the start, spiral in the first 80 ticks.
	var saw_spiral := false
	var saw_pool := false
	for _i in range(8):
		sim.step()
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "warden_spiral":
				saw_spiral = true
		if sim.snapshot().hazards.size() > 0:
			saw_pool = true
	assert_true(saw_spiral, "P2 should start the 4-arm spiral")
	assert_true(saw_pool, "P2 should place wax pools at loop start")
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp - 1815, pid)
	assert_eq(sim.get_enemy(w.id).phase_id(), "t2")
	assert_true(sim.get_enemy(w.id).invulnerable)
	for _i in range(60):
		sim.step()
	var p3 := sim.get_enemy(w.id)
	assert_eq(p3.phase_id(), "p3")
	assert_false(p3.invulnerable)
	# Anchored near the kennels center (40, 6).
	var p3c := _sanctum_inside()
	assert_almost_eq(p3.x, p3c.x, 0.15)
	assert_almost_eq(p3.y, p3c.y, 0.15)
	for _i in range(6):
		sim.step()
	var spirals := 0
	var gaps := 0
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id.begins_with("warden_twinspiral"):
			spirals += 1
		elif b.pattern_id == "warden_gapring":
			gaps += 1
	assert_gt(spirals, 0, "P3 twin spirals should be running")
	assert_gt(gaps, 0, "P3 gap ring fires on phase enter (tick 0 of P3)")


func _hold_fire(sim: LocalSim, pid: int, seq: int) -> void:
	_pulse_fire(sim, pid, seq, true)


func _pulse_fire(sim: LocalSim, pid: int, seq: int, fire_held: bool) -> void:
	var p := sim.get_player(pid)
	var aim: float = p.aim if p != null else 0.0
	sim.apply_input(pid, InputIntent.from_raw(seq, 0.0, 0.0, aim, fire_held))


func _idle_steps(sim: LocalSim, steps: int, keep_alive: Array = []) -> void:
	for _i in range(steps):
		for id in keep_alive:
			var occupant := sim.get_player(int(id))
			if occupant != null:
				occupant.hp = maxi(occupant.hp, 200)
		sim.step()


func _add_at(sim: LocalSim, x: float, y: float) -> int:
	var id: int = sim.alloc_player_id()
	sim.place_player(id, x, y)
	return id


func test_antechamber_players_do_not_scale_the_warden() -> void:
	var sim := _vault()
	var w := _warden(sim)
	assert_not_null(w)
	assert_eq(sim.boss_n_peak(), 1)
	assert_eq(w.max_hp, 5500)
	# A second living player in the Antechamber is not in the arena.
	var pid2: int = _add_at(sim, 6.0, 6.0)
	assert_gt(pid2, 0)
	sim.step()
	var after := _warden(sim)
	assert_eq(sim.boss_n_peak(), 1, "n_peak counts living characters in the arena only")
	assert_eq(after.max_hp, 5500)
	assert_eq(after.hp, 5500)
	# Entering the arena raises n_peak; it never decreases if they leave.
	var p2 := sim.get_player(pid2)
	var enter := _sanctum_inside()
	p2.x = enter.x
	p2.y = enter.y
	p2.prev_x = p2.x
	p2.prev_y = p2.y
	sim.step()
	var scaled := _warden(sim)
	var expect: int = _catalog().scaling.encounter_hp(5500, 1, 2, "boss")
	assert_eq(sim.boss_n_peak(), 2)
	assert_eq(scaled.max_hp, expect)
	p2.x = 6.0
	p2.y = 6.0
	sim.step()
	assert_eq(sim.boss_n_peak(), 2, "n_peak never decreases during the encounter")
	assert_eq(_warden(sim).max_hp, expect)


func test_far_wilds_players_do_not_scale_a_burrmite() -> void:
	var catalog := _catalog()
	var sim := LocalSim.new(SimConfig.new(), 16.0, 16.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	sim.set_practice_yard(true)
	var pid := _pid(sim)
	sim.place_player(pid, 16.0, 16.0)
	var eid: int = sim.spawn_enemy("burrmite", 16.0, 16.5, 1)
	var cl: int = sim.get_enemy(eid).content_level
	var solo: int = catalog.scaling.encounter_hp(60, cl, 1, "normal")
	assert_eq(sim.get_enemy(eid).max_hp(), solo)
	# Four living players well outside the 12-tile pack range.
	for i in range(4):
		_add_at(sim, 40.0 + float(i), 40.0)
	# Aggro the burrmite on the nearby player.
	for _i in range(4):
		sim.step()
	assert_eq(sim.get_enemy(eid).n_peak, 1)
	assert_eq(sim.get_enemy(eid).max_hp(), solo)
	# A second player entering range raises this pack's n_peak only.
	var pid2: int = _add_at(sim, 16.5, 16.0)
	for _j in range(4):
		sim.step()
	var expect: int = catalog.scaling.encounter_hp(60, cl, 2, "normal")
	assert_eq(sim.get_enemy(eid).n_peak, 2)
	assert_eq(sim.get_enemy(eid).max_hp(), expect)
	assert_gt(pid2, 0)


func test_boss_loot_follows_rule_7() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	# A nearby fighter who damages the Warden but stays idle is not eligible.
	# The join seed counts as activity, so wait past the 600-tick window.
	_idle_steps(sim, LocalSim.ACTIVITY_WINDOW_TICKS + 2, [pid])
	sim.hurt_enemy(w.id, 200, pid)
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.snapshot().pending_glint, 0, "damage without recent activity is not enough")
	assert_eq(sim.snapshot().pending_riftstone, 0)
	assert_eq(sim.snapshot().ground_drops.size(), 0)

	# A second run: contribution plus recent non-idle input qualifies.
	var sim2 := _vault()
	var pid_a: int = _pid(sim2)
	var w2 := _warden(sim2)
	# A player who only arrives in loot range at the kill, with no contribution,
	# is not eligible under vision §6.1 rule 7.
	var pid_b: int = _add_at(sim2, 6.0, 6.0)
	# Open the fight with a real hit so fight ticks accrue before B arrives.
	_hold_fire(sim2, pid_a, 1)
	sim2.step()
	sim2.hurt_enemy(w2.id, 200, pid_a)
	for i in range(16):
		_hold_fire(sim2, pid_a, i + 2)
		sim2.step()
	# Move B next to the Warden only at the end, and give them input too.
	var pb := sim2.get_player(pid_b)
	var next_to := _sanctum_inside_offset()
	pb.x = next_to.x
	pb.y = next_to.y
	_hold_fire(sim2, pid_b, 30)
	sim2.step()
	_hold_fire(sim2, pid_a, 31)
	# Use current HP: B's arena entry can raise n_peak mid-fight.
	sim2.hurt_enemy(w2.id, sim2.get_enemy(w2.id).hp, pid_a)
	sim2.step()
	assert_eq(sim2.get_player(pid_a).pending_glint, 30)
	assert_eq(sim2.get_player(pid_a).pending_riftstone, 4)
	assert_eq(sim2.get_player(pid_b).pending_glint, 0, "loot-range presence alone does not qualify")
	assert_eq(sim2.get_player(pid_b).pending_riftstone, 0)
	assert_eq(sim2.snapshot().ground_drops.size(), 2)


func test_boss_seeds_use_their_own_domains() -> void:
	var sim := _vault()
	var w := _warden(sim)
	var tick: int = 20
	var aim: int = sim.boss_aim_seed(w.id, tick)
	var pool: int = sim.boss_pool_seed(w.id, tick)
	var volley: int = sim.pattern_volley_seed(w.id, tick, 0)
	var collide_aim: int = sim.pattern_volley_seed(w.id, tick, 7919)
	var collide_pool: int = sim.pattern_volley_seed(w.id, tick, 4243)
	assert_ne(aim, collide_aim, "aim seed is not mix(world, id, tick+7919)")
	assert_ne(pool, collide_pool, "pool seed is not mix(world, id, tick+4243)")
	assert_ne(aim, pool)
	assert_ne(aim, volley)
	assert_ne(pool, volley)


func test_one_hit_crossing_both_thresholds_latches_t1_then_t2() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	# Drop below the 33% mark in one P1 hit: Melt (t1) starts, not P2.
	sim.hurt_enemy(w.id, w.hp - 1815, pid)
	assert_eq(sim.get_enemy(w.id).hp, 1815)
	assert_eq(sim.get_enemy(w.id).phase_id(), "t1")
	assert_true(sim.get_enemy(w.id).invulnerable)
	# After Melt, P2 is entered and immediately latches Congeal (t2).
	for _i in range(40):
		sim.step()
	assert_eq(sim.get_enemy(w.id).phase_id(), "t2")
	assert_true(sim.get_enemy(w.id).invulnerable)
	# Congeal (t2) holds for 60 ticks, then P3.
	for _j in range(60):
		sim.step()
	assert_eq(sim.get_enemy(w.id).phase_id(), "p3")
	assert_false(sim.get_enemy(w.id).invulnerable)


func test_boss_rewards_are_not_granted_twice() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	for i in range(4):
		_hold_fire(sim, pid, i + 1)
		sim.step()
	sim.hurt_enemy(w.id, w.hp, pid)
	assert_eq(sim.snapshot().pending_glint, 30)
	assert_eq(sim.snapshot().pending_riftstone, 4)
	assert_eq(sim.snapshot().ground_drops.size(), 2)
	var xp: int = sim.snapshot().xp_tenths
	# A second grant attempt (re-kill hook / extra step) must not add rewards.
	# Don't defeat_all here: Wick Kennels also has a Driftcap whose trash loot
	# would change the pending totals.
	sim.hurt_enemy(w.id, 1, pid)
	sim.step()
	assert_eq(sim.snapshot().pending_glint, 30)
	assert_eq(sim.snapshot().pending_riftstone, 4)
	assert_eq(sim.snapshot().ground_drops.size(), 2)
	assert_eq(sim.snapshot().xp_tenths, xp)


func test_player_carry_round_trips_pending_riftstone() -> void:
	var catalog := _catalog()
	var src := LocalSim.new(SimConfig.new(), 16.0, 16.0, catalog)
	src.set_lobby_settings(LobbySettings.new())
	var pid := _pid(src)
	var p := src.get_player(pid)
	p.pending_riftstone = 7
	p.pending_glint = 11
	p.xp_tenths = 40
	var carry := PlayerCarry.from_sim(p, src.ability_state(pid))
	assert_eq(carry.pending_riftstone, 7)
	var dst := LocalSim.new(SimConfig.new(), 6.0, 6.0, catalog)
	dst.set_lobby_settings(LobbySettings.new())
	if dst.get_player(pid) == null:
		assert_true(dst.add_player(pid, {"x": 6.0, "y": 6.0}))
		dst.step()
	dst.apply_carried_player(carry, 6.0, 6.0)
	var out := dst.get_player(pid)
	assert_eq(out.pending_riftstone, 7)
	assert_eq(out.pending_glint, 11)
	assert_eq(out.xp_tenths, 40)
	var carry2 := PlayerCarry.from_sim(out, dst.ability_state(pid))
	assert_eq(carry2.pending_riftstone, 7)


func test_acolytes_die_with_the_warden_no_rewards_and_death_flash() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	sim.hurt_enemy(w.id, w.hp - 3630, pid)
	for _i in range(40):
		sim.step()
	assert_eq(sim.get_enemy(w.id).phase_id(), "p2")
	var acolyte_ids: Array[int] = []
	for e in sim.snapshot().enemies:
		if e.def_id == "waxen_acolyte":
			acolyte_ids.append(e.id)
	assert_eq(acolyte_ids.size(), 4)
	for i in range(4):
		_hold_fire(sim, pid, i + 1)
		sim.step()
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid)
	var living := 0
	var flashing := 0
	for e in sim.snapshot().enemies:
		if e.def_id != "waxen_acolyte":
			continue
		if e.alive:
			living += 1
		else:
			flashing += 1
			assert_gt(e.flash_ticks, 0, "adds play the normal death flash, they do not silently despawn")
	assert_eq(living, 0, "every living Waxen Acolyte dies on the Warden's death tick")
	assert_eq(flashing, 4)
	# Boss rewards only: no acolyte loot or XP (drops_loot is off).
	assert_eq(sim.snapshot().pending_glint, 30)
	assert_eq(sim.snapshot().pending_riftstone, 4)
	assert_eq(sim.snapshot().ground_drops.size(), 2)


func test_acolyte_third_cycle_fires_aim_and_sidesteps() -> void:
	var catalog := _catalog()
	var sim := LocalSim.new(SimConfig.new(), 8.0, 8.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	sim.set_practice_yard(true)
	var pid := _pid(sim)
	sim.place_player(pid, 8.0, 8.0)
	var eid: int = sim.spawn_enemy("waxen_acolyte", 8.0, 10.0, 1)
	var saw_cross := 0
	var saw_aim := 0
	var saw_sidestep := false
	for _i in range(200):
		sim.step()
		var pids := sim.live_pattern_ids()
		if "acolyte_cross" in pids:
			saw_cross += 1
		if "acolyte_aim" in pids:
			saw_aim += 1
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id == "acolyte_aim":
				saw_aim += 1
		var st: EnemyState = sim.get_enemy(eid)
		if st != null and st.sidestep_left > 0:
			saw_sidestep = true
	var st_end: EnemyState = sim.get_enemy(eid)
	assert_not_null(st_end)
	assert_gte(st_end.fire_cycle, 3, "three fire cycles should have completed")
	assert_gt(saw_cross, 0, "the first cycles fire acolyte_cross")
	assert_gt(saw_aim, 0, "every third cycle fires acolyte_aim")
	assert_true(saw_sidestep, "the Acolyte starts a sidestep on its 60-tick timer")


func _practice_vault() -> LocalSim:
	var catalog := _catalog()
	var def := catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	var base: int = int(def.practice_yard_portal["practice_base_level"])
	sim.configure_dungeon(def, 42, 100, base, base, pid, base, def.practice_grants_persistent())
	var p := sim.get_player(pid)
	var stand := _sanctum_stand()
	p.x = stand.x
	p.y = stand.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = maxi(p.hp, 9999)
	sim.step()
	return sim


func test_packed_grants_persistent_flags() -> void:
	var def := _catalog().dungeon("hollowmere_vault")
	assert_true(def.grants_persistent, "official vault runs grant persistent rewards")
	assert_false(def.practice_grants_persistent(), "the yard entrance does not")
	assert_true(def.practice_yard_portal.has("grants_persistent"))


func test_practice_warden_grants_nothing_and_carry_out_is_unchanged() -> void:
	var sim := _practice_vault()
	assert_false(sim.grants_persistent())
	var pid := _pid(sim)
	var p := sim.get_player(pid)
	var entry := PlayerCarry.from_sim(p, sim.ability_state(pid))
	entry.xp_tenths = 123
	entry.pending_glint = 8
	entry.pending_riftstone = 2
	var token := ItemState.new()
	token.drop_id = "practice-token"
	token.display_base = "Practice Token"
	token.tier = 1
	assert_true(entry.inventory.add(token))
	sim.apply_carried_player(entry, p.x, p.y)
	# Trash and the Warden both grant nothing that persists.
	var drift_id: int = 0
	for e in sim.snapshot().enemies:
		if e.def_id == "driftcap_spore":
			drift_id = e.id
			break
	if drift_id != 0:
		var cap: EnemyState = sim.get_enemy(drift_id)
		if cap != null:
			sim.hurt_enemy(drift_id, cap.hp, pid)
	var w := _warden(sim)
	assert_not_null(w)
	for i in range(4):
		_hold_fire(sim, pid, i + 1)
		sim.step()
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_true(sim.vault_exit_open())
	var after := sim.get_player(pid)
	assert_eq(after.xp_tenths, 123)
	assert_eq(after.pending_glint, 8)
	assert_eq(after.pending_riftstone, 2)
	assert_eq(sim.snapshot().ground_drops.size(), 0, "no loot bags in a practice vault")
	var out := sim.carry_out(pid)
	assert_eq(out.xp_tenths, 123)
	assert_eq(out.pending_glint, 8)
	assert_eq(out.pending_riftstone, 2)
	assert_eq(out.inventory.slots[0].drop_id, "practice-token")
	var extra := 0
	for item in out.inventory.slots:
		if item != null:
			extra += 1
	assert_eq(extra, 1, "no gear or item rolls leave a practice vault")


func test_non_practice_vault_still_grants_per_rule_7() -> void:
	var sim := _vault()
	assert_true(sim.grants_persistent())
	var pid := _pid(sim)
	var w := _warden(sim)
	for i in range(4):
		_hold_fire(sim, pid, i + 1)
		sim.step()
	sim.hurt_enemy(w.id, w.hp, pid)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.snapshot().pending_glint, 30)
	assert_eq(sim.snapshot().pending_riftstone, 4)
	assert_eq(sim.snapshot().ground_drops.size(), 2)
	assert_gt(sim.snapshot().xp_tenths, 0)
	var out := sim.carry_out(pid)
	assert_eq(out.pending_glint, 30)
	assert_eq(out.pending_riftstone, 4)
	assert_gt(out.xp_tenths, 0)



func test_rule_7_activity_tracks_received_input_frames() -> void:
	var sim := _vault()
	var pid_a: int = _pid(sim)
	var pid_b: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	var w := _warden(sim)
	assert_not_null(w)
	# One fire rising edge from A, then silence. B keeps pulsing fire
	# (a rising edge every other tick) so held fire alone is not what
	# keeps B eligible.
	_hold_fire(sim, pid_a, 1)
	_pulse_fire(sim, pid_b, 1, true)
	sim.step()
	sim.hurt_enemy(w.id, 200, pid_a)
	sim.hurt_enemy(w.id, 200, pid_b)
	var window: int = LocalSim.ACTIVITY_WINDOW_TICKS
	for i in range(window + 2):
		_pulse_fire(sim, pid_b, i + 2, i % 2 == 0)
		sim.step()
		var pa := sim.get_player(pid_a)
		var pb := sim.get_player(pid_b)
		if pa != null:
			pa.hp = maxi(pa.hp, 200)
		if pb != null:
			pb.hp = maxi(pb.hp, 200)
	_pulse_fire(sim, pid_b, window + 20, true)
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid_b)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.get_player(pid_a).pending_glint, 0)
	assert_eq(sim.get_player(pid_a).pending_riftstone, 0)
	assert_eq(sim.get_player(pid_b).pending_glint, 30)
	assert_eq(sim.get_player(pid_b).pending_riftstone, 4)


func test_boss_credit_survives_a_mid_fight_rejoin() -> void:
	var sim := _vault()
	var pid: int = _pid(sim)
	# A partner stays in the arena so leaving does not reset the fight.
	var partner: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	var w := _warden(sim)
	assert_not_null(w)
	_hold_fire(sim, pid, 1)
	_hold_fire(sim, partner, 1)
	sim.step()
	sim.hurt_enemy(w.id, 1000, pid)
	sim.step()
	assert_gt(int(sim._boss_damage_by.get(pid, 0)), 0)
	sim.remove_player(pid)
	sim.step()
	var stay := sim.get_player(partner)
	if stay != null:
		stay.hp = maxi(stay.hp, 200)
	assert_gt(int(sim._boss_damage_by.get(pid, 0)), 0, "credit remains while the player is gone")
	assert_true(sim.add_player(pid, {"x": _sanctum_inside().x, "y": _sanctum_inside().y}))
	# Seed and bookkeeping clear run when the pending add is applied.
	sim.step()
	assert_eq(int(sim._boss_damage_by.get(pid, 0)), 0, "fresh re-entry clears damage credit")
	assert_eq(int(sim._boss_ally_heals.get(pid, 0)), 0)
	assert_lte(int(sim._boss_near_ticks.get(pid, 0)), 1, "only proximity from this entry")
	var p := sim.get_player(pid)
	var inside := _sanctum_inside()
	p.x = inside.x
	p.y = inside.y
	p.prev_x = p.x
	p.prev_y = p.y
	# A new contribution after re-entry can still qualify.
	_hold_fire(sim, pid, 2)
	_hold_fire(sim, partner, 2)
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.get_player(pid).pending_glint, 30)
	assert_eq(sim.get_player(pid).pending_riftstone, 4)
	assert_eq(sim._boss_damage_by.size(), 0)


func _walk_east(sim: LocalSim, pid: int, steps: int, seq0: int, keep_alive: int = 0) -> void:
	for i in range(steps):
		if keep_alive != 0:
			var occupant := sim.get_player(keep_alive)
			if occupant != null:
				occupant.hp = maxi(occupant.hp, 9999)
		sim.apply_input(pid, InputIntent.from_raw(seq0 + i, 1.0, 0.0, 0.0, false))
		sim.step()


func test_late_entrant_after_first_damage_is_blocked_and_does_not_raise_n_peak() -> void:
	var sim := _vault()
	var w := _warden(sim)
	assert_not_null(w)
	var opener: int = sim.player_ids()[0]
	sim.hurt_enemy(w.id, 1, opener)
	assert_true(sim.arena_sealed(), "the arena seals on the tick the boss first takes damage")
	assert_eq(sim.boss_n_peak(), 1)
	assert_gt(sim.arena_seal_segments().size(), 0, "the sealed doorway is visible")
	var pid2: int = sim.alloc_player_id()
	# Place in the last corridor (a teleport is not door-clipped). The door can
	# stay shut; the seal is what must block the walk in.
	var approach := _sanctum_approach()
	sim.place_player(pid2, approach.x, approach.y)
	assert_true(sim.player_ids().has(pid2))
	# Keep the already-inside player alive so a wipe cannot lift the seal mid-test.
	_walk_east(sim, pid2, 80, 1, opener)
	var late := sim.get_player(pid2)
	assert_not_null(late)
	assert_lt(late.x, float(_room("warden_sanctum")["origin"][0]), "a late arrival cannot walk into the sealed arena")
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 1, "newcomers after the first damage do not raise n_peak")
	assert_eq(_warden(sim).max_hp, 5500)


func test_entrant_before_first_damage_still_counts() -> void:
	var sim := _vault()
	assert_false(sim.arena_sealed())
	_clear_prep_rooms(sim)
	var pid2: int = sim.alloc_player_id()
	var approach := _sanctum_approach()
	sim.place_player(pid2, approach.x, approach.y)
	assert_true(sim.player_ids().has(pid2))
	_walk_east(sim, pid2, 80, 1)
	var early := sim.get_player(pid2)
	assert_not_null(early)
	assert_true(_in_arena(early), "a player can still walk in before the first damage")
	assert_eq(sim.boss_n_peak(), 2, "entrants before the first damage still count")
	var expect: int = _catalog().scaling.encounter_hp(5500, 1, 2, "boss")
	assert_eq(_warden(sim).max_hp, expect)
	var opener: int = sim.player_ids()[0]
	sim.hurt_enemy(_warden(sim).id, 1, opener)
	sim.step()
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 2, "n_peak stays at the pre-seal count")
	assert_eq(_warden(sim).max_hp, expect)


func test_leaving_the_arena_before_first_damage_resets_n_peak() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var p := sim.get_player(pid)
	assert_true(_in_arena(p))
	assert_eq(sim.boss_n_peak(), 1)
	assert_false(sim.arena_sealed())
	var full: int = _warden(sim).hp
	var outside := _sanctum_approach()
	p.x = outside.x
	p.y = outside.y
	p.prev_x = p.x
	p.prev_y = p.y
	sim.step()
	assert_false(_in_arena(sim.get_player(pid)))
	assert_eq(sim.boss_n_peak(), 0, "n_peak resets when the party leaves before first damage")
	assert_false(sim.arena_sealed())
	assert_eq(_warden(sim).hp, full)
	var stand := _sanctum_stand()
	p = sim.get_player(pid)
	p.x = stand.x
	p.y = stand.y
	p.prev_x = p.x
	p.prev_y = p.y
	sim.step()
	assert_eq(sim.boss_n_peak(), 1, "re-entry starts a fresh peak")


func test_a_wipe_resets_the_warden_adds_and_n_peak() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	var full: int = w.hp
	sim.hurt_enemy(w.id, w.hp - 3630, pid)
	assert_eq(sim.get_enemy(w.id).hp, 3630)
	assert_true(sim.arena_sealed())
	var acolytes := 0
	for e in sim.snapshot().enemies:
		if e.def_id == "waxen_acolyte":
			acolytes += 1
	assert_eq(acolytes, 4)
	sim.get_player(pid).hp = 0
	sim.step()
	assert_false(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 0)
	var boss: EnemyState = sim.get_enemy(w.id)
	assert_not_null(boss)
	assert_true(boss.alive)
	assert_eq(boss.hp, full)
	assert_eq(boss.phase_id(), "p1")
	assert_true(boss.invulnerable)
	sim.step()
	var living_adds := 0
	for e in sim.snapshot().enemies:
		if e.def_id == "waxen_acolyte":
			living_adds += 1
	assert_eq(living_adds, 0, "adds are cleared when the fight is abandoned")
	for _i in range(LocalSim.BOSS_RESET_UNTOUCHED_TICKS):
		sim.step()
	assert_false(sim.get_enemy(w.id).invulnerable)


func test_leaving_the_instance_resets_an_open_warden_fight() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	var full: int = w.hp
	sim.hurt_enemy(w.id, 10, pid)
	sim.step()
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 1)
	sim.remove_player(pid)
	sim.step()
	assert_false(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 0)
	assert_eq(sim.get_enemy(w.id).hp, full)
	assert_true(sim.get_enemy(w.id).invulnerable)


func _keep_alive(sim: LocalSim, pid: int) -> void:
	var p := sim.get_player(pid)
	if p != null:
		p.hp = maxi(p.hp, 9999)



func _assert_sealed_placement_outside(sim: LocalSim, p: SimPlayerState, n_peak: int, max_hp: int, hp: int) -> void:
	assert_not_null(p)
	assert_false(_in_arena(p), "sealed arena placement lands outside the arena")
	var stand := _sealed_stand()
	assert_almost_eq(p.x, stand.x, 1e-6)
	assert_almost_eq(p.y, stand.y, 1e-6)
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), n_peak, "n_peak does not change after a sealed placement")
	assert_eq(_warden(sim).max_hp, max_hp)
	assert_eq(_warden(sim).hp, hp)


func test_sealed_arena_placement_invariants_on_each_entry_point() -> void:
	# After the seal, place_player, add_player with {x,y}, and apply_carried_player
	# all land outside the doorway and leave n_peak and HP unchanged.
	var inside := _sanctum_inside()
	var inside_x := inside.x
	var inside_y := inside.y
	var sim := _vault()
	var opener: int = sim.player_ids()[0]
	sim.hurt_enemy(_warden(sim).id, 1, opener)
	_keep_alive(sim, opener)
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 1)
	var max_hp: int = _warden(sim).max_hp
	var hp: int = _warden(sim).hp
	assert_eq(max_hp, 5500)

	# place_player
	var pid_place: int = sim.alloc_player_id()
	sim.place_player(pid_place, inside_x, inside_y)
	_assert_sealed_placement_outside(sim, sim.get_player(pid_place), 1, max_hp, hp)
	_keep_alive(sim, opener)
	sim.step()
	_assert_sealed_placement_outside(sim, sim.get_player(pid_place), 1, max_hp, hp)

	# add_player with {x,y} takes effect at the start of the next step.
	var pid_add: int = sim.alloc_player_id()
	assert_true(sim.add_player(pid_add, {"x": inside_x, "y": inside_y}))
	_keep_alive(sim, opener)
	sim.step()
	_assert_sealed_placement_outside(sim, sim.get_player(pid_add), 1, max_hp, hp)

	# apply_carried_player is a position restore onto an already-present player.
	var pid_carry: int = sim.alloc_player_id()
	sim.place_player(pid_carry, 6.0, 6.0)
	var carry := PlayerCarry.from_sim(sim.get_player(pid_carry), sim.ability_state(pid_carry))
	sim.apply_carried_player(carry, inside_x, inside_y)
	_assert_sealed_placement_outside(sim, sim.get_player(pid_carry), 1, max_hp, hp)
	_keep_alive(sim, opener)
	sim.step()
	_assert_sealed_placement_outside(sim, sim.get_player(pid_carry), 1, max_hp, hp)


func test_placement_inside_arena_works_before_the_seal() -> void:
	# Before the first damage, all three entry points still place normally.
	var inside := _sanctum_inside()
	var inside_x := inside.x
	var inside_y := inside.y
	var sim := _vault()
	assert_false(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 1)

	var pid_place: int = sim.alloc_player_id()
	sim.place_player(pid_place, inside_x, inside_y)
	var placed := sim.get_player(pid_place)
	assert_not_null(placed)
	assert_almost_eq(placed.x, inside_x, 1e-9)
	assert_almost_eq(placed.y, inside_y, 1e-9)
	assert_true(_in_arena(placed))
	sim.step()
	assert_eq(sim.boss_n_peak(), 2)
	var expect: int = _catalog().scaling.encounter_hp(5500, 1, 2, "boss")
	assert_eq(_warden(sim).max_hp, expect)

	# Reset a fresh vault so each entry point is measured from n_peak = 1.
	sim = _vault()
	var pid_add: int = sim.alloc_player_id()
	assert_true(sim.add_player(pid_add, {"x": inside_x, "y": inside_y}))
	sim.step()
	var added := sim.get_player(pid_add)
	assert_not_null(added)
	assert_almost_eq(added.x, inside_x, 1e-9)
	assert_almost_eq(added.y, inside_y, 1e-9)
	assert_true(_in_arena(added))
	assert_eq(sim.boss_n_peak(), 2)
	assert_eq(_warden(sim).max_hp, expect)

	sim = _vault()
	var pid_carry: int = sim.alloc_player_id()
	sim.place_player(pid_carry, 6.0, 6.0)
	var carry := PlayerCarry.from_sim(sim.get_player(pid_carry), sim.ability_state(pid_carry))
	sim.apply_carried_player(carry, inside_x, inside_y)
	var restored := sim.get_player(pid_carry)
	assert_not_null(restored)
	assert_almost_eq(restored.x, inside_x, 1e-9)
	assert_almost_eq(restored.y, inside_y, 1e-9)
	assert_true(_in_arena(restored))
	sim.step()
	assert_eq(sim.boss_n_peak(), 2)
	assert_eq(_warden(sim).max_hp, expect)


func test_n_peak_does_not_grow_after_the_arena_is_sealed() -> void:
	# Defense in depth: even if a living player is already inside the sealed
	# bounds, n_peak and max HP stay at the pre-seal values.
	var sim := _vault()
	var opener: int = sim.player_ids()[0]
	sim.hurt_enemy(_warden(sim).id, 1, opener)
	_keep_alive(sim, opener)
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 1)
	var hp: int = _warden(sim).hp
	var pid2: int = sim.alloc_player_id()
	# Place outside first (the placement API would relocate an inside point),
	# then write the coordinates directly to occupy the sealed room.
	sim.place_player(pid2, _sanctum_approach().x, _sanctum_approach().y)
	var late := sim.get_player(pid2)
	var occupied := _sanctum_inside()
	late.x = occupied.x
	late.y = occupied.y
	late.prev_x = late.x
	late.prev_y = late.y
	_keep_alive(sim, opener)
	_keep_alive(sim, pid2)
	sim.step()
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 1, "n_peak is locked once the arena is sealed")
	assert_eq(_warden(sim).max_hp, 5500)
	assert_eq(_warden(sim).hp, hp)


func test_same_tick_remove_then_readd_into_a_sealed_arena_lands_outside_the_door() -> void:
	# place_player of a player already queued to leave this tick is a
	# same-tick re-add. After the seal, that placement lands outside the
	# doorway, the leave is cancelled, and n_peak and HP stay unchanged.
	# A partner stays in the arena so leaving the room does not reset the fight.
	var sim := _vault()
	var pid: int = _pid(sim)
	var partner: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	sim.hurt_enemy(_warden(sim).id, 1, pid)
	_keep_alive(sim, pid)
	_keep_alive(sim, partner)
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 2)
	var max_hp: int = _warden(sim).max_hp
	var hp: int = _warden(sim).hp
	sim.remove_player(pid)
	sim.place_player(pid, _sanctum_inside().x, _sanctum_inside().y)
	assert_true(sim.player_ids().has(pid))
	assert_true(_in_arena(sim.get_player(partner)))
	_assert_sealed_placement_outside(sim, sim.get_player(pid), 2, max_hp, hp)
	_keep_alive(sim, pid)
	_keep_alive(sim, partner)
	sim.step()
	assert_true(sim.player_ids().has(pid), "the same-tick leave is cancelled")
	assert_true(_in_arena(sim.get_player(partner)))
	_assert_sealed_placement_outside(sim, sim.get_player(pid), 2, max_hp, hp)


func test_same_tick_remove_then_add_player_into_a_sealed_arena_lands_outside_the_door() -> void:
	# add_player of a player already queued to leave this tick is a
	# same-tick re-add. After the seal, that placement lands outside the
	# doorway, the leave is cancelled, and n_peak and HP stay unchanged.
	# A partner stays in the arena so leaving the room does not reset the fight.
	var sim := _vault()
	var pid: int = _pid(sim)
	var partner: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	sim.hurt_enemy(_warden(sim).id, 1, pid)
	_keep_alive(sim, pid)
	_keep_alive(sim, partner)
	assert_true(sim.arena_sealed())
	assert_eq(sim.boss_n_peak(), 2)
	var max_hp: int = _warden(sim).max_hp
	var hp: int = _warden(sim).hp
	sim.remove_player(pid)
	assert_true(sim.add_player(pid, {"x": _sanctum_inside().x, "y": _sanctum_inside().y}))
	assert_true(sim.player_ids().has(pid))
	assert_true(_in_arena(sim.get_player(partner)))
	_assert_sealed_placement_outside(sim, sim.get_player(pid), 2, max_hp, hp)
	_keep_alive(sim, pid)
	_keep_alive(sim, partner)
	sim.step()
	assert_true(sim.player_ids().has(pid), "the same-tick leave is cancelled")
	assert_true(_in_arena(sim.get_player(partner)))
	_assert_sealed_placement_outside(sim, sim.get_player(pid), 2, max_hp, hp)


func test_held_fire_for_thirty_seconds_is_idle() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	_hold_fire(sim, pid, 1)
	sim.step()
	sim.hurt_enemy(w.id, 200, pid)
	# Keep fire held (no rising edge) past the 30 s window.
	for i in range(LocalSim.ACTIVITY_WINDOW_TICKS + 2):
		_hold_fire(sim, pid, i + 2)
		var p := sim.get_player(pid)
		if p != null:
			p.hp = maxi(p.hp, 200)
		sim.step()
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.get_player(pid).pending_glint, 0, "held fire alone is idle")
	assert_eq(sim.get_player(pid).pending_riftstone, 0)


func test_aim_change_of_nine_degrees_is_idle_and_ten_is_active() -> void:
	var sim := LocalSim.new(SimConfig.new(), 5.0, 5.0, _catalog())
	var pid := _pid(sim)
	assert_eq(sim.get_player(pid).last_activity_tick, 0)
	sim.apply_input(pid, InputIntent.from_raw(1, 0.0, 0.0, deg_to_rad(9.0), false))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 0, "9° is idle")
	sim.apply_input(pid, InputIntent.from_raw(2, 0.0, 0.0, deg_to_rad(10.0), false))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 1, "10° is active")


func test_aim_wrap_from_359_to_9_counts_as_ten_degrees() -> void:
	# Stamp at 359° so the reference is set, then turn without firing.
	# 9° is 10° the short way and must stamp; 5° is 6° and must not.
	# A raw |a-b| of 350°/354° would treat both as a large turn.
	var sim := LocalSim.new(SimConfig.new(), 5.0, 5.0, _catalog())
	var pid := _pid(sim)
	sim.apply_input(pid, InputIntent.from_raw(1, 0.0, 0.0, deg_to_rad(359.0), true))
	sim.step()
	assert_almost_eq(sim.get_player(pid).activity_aim_ref, deg_to_rad(359.0), 1e-6)
	var stamped: int = sim.get_player(pid).last_activity_tick
	sim.apply_input(pid, InputIntent.from_raw(2, 0.0, 0.0, deg_to_rad(5.0), true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "359° to 5° is 6° and does not stamp")
	sim.apply_input(pid, InputIntent.from_raw(3, 0.0, 0.0, deg_to_rad(9.0), true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 2, "359° to 9° is 10° and stamps")


func test_walking_into_a_wall_is_idle() -> void:
	# Pressed into a corner, alternating into the east wall and along the
	# blocked north wall. Requested travel is well over the 1-tile path
	# threshold, but the body does not move. A pre-#83 intent-change rule
	# would have stamped on the direction change; actual path does not.
	var sim := LocalSim.new(SimConfig.new(), 11.0 - SimConstants.MOVE_EPS, 9.0 - SimConstants.MOVE_EPS, _catalog())
	var pid := _pid(sim)
	sim.set_blocking_tile(11, 8, true)
	sim.set_blocking_tile(11, 9, true)
	sim.set_blocking_tile(10, 9, true)
	var p := sim.get_player(pid)
	var x0: float = p.x
	var y0: float = p.y
	var stamped: int = p.last_activity_tick
	var wall_ticks: int = 40
	var prev_mx := 0.0
	var prev_my := 0.0
	var intent_changes := 0
	for i in range(wall_ticks):
		var mx: float = 1.0 if i % 2 == 0 else 0.0
		var my: float = 0.0 if i % 2 == 0 else 1.0
		if absf(mx - prev_mx) > SimConstants.MOVE_EPS or absf(my - prev_my) > SimConstants.MOVE_EPS:
			intent_changes += 1
		prev_mx = mx
		prev_my = my
		sim.apply_input(pid, InputIntent.from_raw(i + 1, mx, my, 0.0, false))
		sim.step()
	p = sim.get_player(pid)
	assert_almost_eq(p.x, x0, 1e-6, "blocked by the wall")
	assert_almost_eq(p.y, y0, 1e-6, "blocked by the corner")
	assert_gt(intent_changes, 1, "direction changes would stamp on pre-#83 intent-change logic")
	assert_eq(p.last_activity_tick, stamped, "a wall push does not stamp")
	assert_lt(p.activity_path, 1.0)
	assert_gt(float(wall_ticks) * 5.0 * SimConstants.TICK_DT, 1.0)


func test_small_steps_adding_up_to_one_tile_are_active() -> void:
	var sim := LocalSim.new(SimConfig.new(), 5.0, 5.0, _catalog())
	var pid := _pid(sim)
	# 5 tiles/s at 20 Hz is 0.25 tiles/tick; three steps are 0.75, four reach 1.
	for i in range(3):
		sim.apply_input(pid, InputIntent.from_raw(i + 1, 1.0, 0.0, 0.0, false))
		sim.step()
		assert_eq(sim.get_player(pid).last_activity_tick, 0, "under 1 tile is idle")
	sim.apply_input(pid, InputIntent.from_raw(4, 1.0, 0.0, 0.0, false))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 3, "1 tile of actual path stamps")


func test_fire_rising_edge_is_active() -> void:
	var sim := LocalSim.new(SimConfig.new(), 5.0, 5.0, _catalog())
	var pid := _pid(sim)
	sim.apply_input(pid, InputIntent.from_raw(1, 0.0, 0.0, 0.0, true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 0, "released to pressed stamps")
	sim.apply_input(pid, InputIntent.from_raw(2, 0.0, 0.0, 0.0, true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 0, "held fire does not stamp again")
	sim.apply_input(pid, InputIntent.from_raw(3, 0.0, 0.0, 0.0, false))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 0, "release does not stamp")
	sim.apply_input(pid, InputIntent.from_raw(4, 0.0, 0.0, 0.0, true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, 3, "a later rising edge stamps")


func test_refused_ability_is_idle() -> void:
	var sim := LocalSim.new(SimConfig.new(), 5.0, 5.0, _catalog())
	var pid: int = sim.alloc_player_id()
	assert_true(sim.add_player(pid, "thornguard"))
	sim.step()
	# Accepted cast stamps.
	sim.apply_input(pid, InputIntent.from_raw(1, 0.0, 0.0, 0.0, false, false, 0, 0, true))
	sim.step()
	var stamped: int = sim.get_player(pid).last_activity_tick
	assert_gt(stamped, 0)
	# Still on cooldown: the press is refused and must not stamp.
	sim.apply_input(pid, InputIntent.from_raw(2, 0.0, 0.0, 0.0, false, false, 0, 0, true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "a refused ability is idle")
	# Interact alone does not stamp.
	sim.apply_input(pid, InputIntent.from_raw(3, 0.0, 0.0, 0.0, false, true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "interact does not stamp")


func test_activity_window_is_inclusive_at_kill_tick_minus_600() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var w := _warden(sim)
	sim.hurt_enemy(w.id, 200, pid)
	var p := sim.get_player(pid)
	var kill_tick: int = sim._tick
	p.last_activity_tick = kill_tick - LocalSim.ACTIVITY_WINDOW_TICKS
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(p.pending_glint, 30, "exactly kill_tick - 600 is eligible")
	assert_eq(p.pending_riftstone, 4)

	var sim2 := _vault()
	var pid2 := _pid(sim2)
	var w2 := _warden(sim2)
	sim2.hurt_enemy(w2.id, 200, pid2)
	var p2 := sim2.get_player(pid2)
	var kill2: int = sim2._tick
	p2.last_activity_tick = kill2 - LocalSim.ACTIVITY_WINDOW_TICKS - 1
	sim2.hurt_enemy(w2.id, sim2.get_enemy(w2.id).hp, pid2)
	sim2.step()
	assert_true(sim2.boss_defeated())
	assert_eq(p2.pending_glint, 0, "kill_tick - 601 is not eligible")
	assert_eq(p2.pending_riftstone, 0)


func test_reentry_starts_fresh_fight_bookkeeping() -> void:
	# A leaves after contributing, is gone for a step, then re-enters with
	# the same id and stays idle. Fight bookkeeping for that id is cleared,
	# and A receives no reward when B lands the kill.
	var sim := _vault()
	var pid_a: int = _pid(sim)
	var pid_b: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	var w := _warden(sim)
	_hold_fire(sim, pid_a, 1)
	_hold_fire(sim, pid_b, 1)
	sim.step()
	sim.hurt_enemy(w.id, 200, pid_a)
	# B also meets the damage floor so a later kill still qualifies B
	# after a long idle, independent of proximity over the full fight.
	sim.hurt_enemy(w.id, 200, pid_b)
	sim.step()
	# Release fire and let in-flight shots land before idling.
	_pulse_fire(sim, pid_a, 2, false)
	_pulse_fire(sim, pid_b, 2, false)
	_idle_steps(sim, 8, [pid_a, pid_b])
	sim._boss_ally_heals[pid_a] = 2
	var dmg: int = int(sim._boss_damage_by.get(pid_a, 0))
	var near: int = int(sim._boss_near_ticks.get(pid_a, 0))
	assert_gte(dmg, 200)
	assert_gt(near, 0)
	assert_eq(int(sim._boss_ally_heals.get(pid_a, 0)), 2)
	_idle_steps(sim, LocalSim.ACTIVITY_WINDOW_TICKS + 2, [pid_a, pid_b])
	sim.remove_player(pid_a)
	sim.step()
	var stay := sim.get_player(pid_b)
	if stay != null:
		stay.hp = maxi(stay.hp, 9999)
	assert_eq(int(sim._boss_damage_by.get(pid_a, 0)), dmg, "credit remains while A is gone")
	assert_eq(int(sim._boss_near_ticks.get(pid_a, 0)), near + LocalSim.ACTIVITY_WINDOW_TICKS + 2)
	assert_eq(int(sim._boss_ally_heals.get(pid_a, 0)), 2)
	assert_true(sim.add_player(pid_a, {"x": _sanctum_inside().x, "y": _sanctum_inside().y}))
	sim.step()
	assert_eq(int(sim._boss_damage_by.get(pid_a, 0)), 0)
	assert_eq(int(sim._boss_ally_heals.get(pid_a, 0)), 0)
	assert_lt(int(sim._boss_near_ticks.get(pid_a, 0)), 5, "only proximity from this entry")
	assert_eq(sim.get_player(pid_a).last_activity_tick, sim._tick - 1, "re-entry seeds a new stamp")
	if stay != null:
		stay.hp = maxi(stay.hp, 9999)
	# Stamp B on a tick before the kill; hurt_enemy grants immediately.
	_pulse_fire(sim, pid_b, 3, true)
	sim.step()
	if stay != null:
		stay.hp = maxi(stay.hp, 9999)
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid_b)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.get_player(pid_a).pending_glint, 0)
	assert_eq(sim.get_player(pid_a).pending_riftstone, 0)
	assert_eq(sim.get_player(pid_b).pending_glint, 30)
	assert_eq(sim.get_player(pid_b).pending_riftstone, 4)


func test_instance_entry_starts_fresh_fight_bookkeeping() -> void:
	# Rule 9 instance entry seeds a new stamp and clears fight bookkeeping
	# for the reused id.
	var sim := _vault()
	var pid: int = _pid(sim)
	var partner: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	var w := _warden(sim)
	_hold_fire(sim, pid, 1)
	_hold_fire(sim, partner, 1)
	sim.step()
	sim.hurt_enemy(w.id, 200, pid)
	sim.step()
	_pulse_fire(sim, pid, 2, false)
	_pulse_fire(sim, partner, 2, false)
	_idle_steps(sim, 8, [pid, partner])
	sim._boss_ally_heals[pid] = 2
	assert_gte(int(sim._boss_damage_by.get(pid, 0)), 200)
	assert_gt(int(sim._boss_near_ticks.get(pid, 0)), 0)
	assert_eq(int(sim._boss_ally_heals.get(pid, 0)), 2)
	var prior_stamp: int = sim.get_player(pid).last_activity_tick
	var p := sim.get_player(pid)
	var carry := PlayerCarry.from_sim(p, sim.ability_state(pid))
	sim.apply_carried_player(carry, p.x, p.y)
	assert_eq(int(sim._boss_damage_by.get(pid, 0)), 0)
	assert_eq(int(sim._boss_near_ticks.get(pid, 0)), 0)
	assert_eq(int(sim._boss_ally_heals.get(pid, 0)), 0)
	assert_eq(sim.get_player(pid).last_activity_tick, sim._tick)
	assert_ne(sim.get_player(pid).last_activity_tick, prior_stamp)


func test_cancelled_leave_keeps_fight_bookkeeping() -> void:
	# Same-tick cancelled-leave re-add is not a seed: damage, proximity,
	# and ally-heal counters stay in place, and the existing stamp is kept.
	var sim := _vault()
	var pid: int = _pid(sim)
	var partner: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	var w := _warden(sim)
	_hold_fire(sim, pid, 1)
	_hold_fire(sim, partner, 1)
	sim.step()
	sim.hurt_enemy(w.id, 200, pid)
	sim.step()
	_pulse_fire(sim, pid, 2, false)
	_pulse_fire(sim, partner, 2, false)
	for _i in range(8):
		var pa := sim.get_player(pid)
		var pb := sim.get_player(partner)
		if pa != null:
			pa.hp = maxi(pa.hp, 200)
		if pb != null:
			pb.hp = maxi(pb.hp, 200)
		sim.step()
	sim._boss_ally_heals[pid] = 2
	var dmg: int = int(sim._boss_damage_by.get(pid, 0))
	var near: int = int(sim._boss_near_ticks.get(pid, 0))
	var heals: int = int(sim._boss_ally_heals.get(pid, 0))
	var stamped: int = sim.get_player(pid).last_activity_tick
	var aim_ref: float = sim.get_player(pid).activity_aim_ref
	assert_gte(dmg, 200)
	assert_gt(near, 0)
	assert_eq(heals, 2)
	sim.remove_player(pid)
	assert_true(sim.add_player(pid, {"x": _sanctum_inside().x, "y": _sanctum_inside().y}))
	assert_eq(int(sim._boss_damage_by.get(pid, 0)), dmg)
	assert_eq(int(sim._boss_near_ticks.get(pid, 0)), near)
	assert_eq(int(sim._boss_ally_heals.get(pid, 0)), heals)
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "cancelled leave keeps the stamp")
	assert_almost_eq(sim.get_player(pid).activity_aim_ref, aim_ref, 1e-6)
	assert_not_null(sim.get_player(pid))
	# Reward still follows the kept credit and a recent stamp from the hold.
	var pb := sim.get_player(partner)
	if pb != null:
		pb.hp = maxi(pb.hp, 9999)
	_hold_fire(sim, partner, 3)
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, partner)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.get_player(pid).pending_glint, 30)
	assert_eq(sim.get_player(pid).pending_riftstone, 4)


func test_dead_player_aim_or_fire_does_not_stamp() -> void:
	var sim := LocalSim.new(SimConfig.new(), 5.0, 5.0, _catalog())
	var pid := _pid(sim)
	sim.apply_input(pid, InputIntent.from_raw(1, 0.0, 0.0, 0.0, true))
	sim.step()
	var stamped: int = sim.get_player(pid).last_activity_tick
	assert_eq(stamped, 0)
	sim.get_player(pid).hp = 0
	sim.apply_input(pid, InputIntent.from_raw(2, 0.0, 0.0, deg_to_rad(20.0), false))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "aim while dead does not stamp")
	sim.apply_input(pid, InputIntent.from_raw(3, 0.0, 0.0, deg_to_rad(20.0), true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "fire while dead does not stamp")
	sim.apply_input(pid, InputIntent.from_raw(4, 1.0, 0.0, deg_to_rad(20.0), true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "move input while dead does not stamp")
	sim.apply_input(pid, InputIntent.from_raw(5, 0.0, 0.0, deg_to_rad(20.0), false, false, 0, 0, true))
	sim.step()
	assert_eq(sim.get_player(pid).last_activity_tick, stamped, "ability while dead does not stamp")


func test_dead_on_kill_tick_is_not_rewarded_and_a_living_active_player_is() -> void:
	var sim := _vault()
	var pid_a: int = _pid(sim)
	var pid_b: int = _add_at(sim, _sanctum_inside_offset().x, _sanctum_inside_offset().y)
	sim.step()
	var w := _warden(sim)
	_hold_fire(sim, pid_a, 1)
	_hold_fire(sim, pid_b, 1)
	sim.step()
	sim.hurt_enemy(w.id, 200, pid_a)
	sim.hurt_enemy(w.id, 200, pid_b)
	# A was active this window but is dead when the boss dies.
	sim.get_player(pid_a).hp = 0
	_pulse_fire(sim, pid_b, 2, true)
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid_b)
	sim.step()
	assert_true(sim.boss_defeated())
	assert_eq(sim.get_player(pid_a).pending_glint, 0, "dead on the kill tick is not rewarded")
	assert_eq(sim.get_player(pid_a).pending_riftstone, 0)
	assert_eq(sim.get_player(pid_b).pending_glint, 30)
	assert_eq(sim.get_player(pid_b).pending_riftstone, 4)

func _set_p3_gapring_every_ticks(sim: LocalSim, ticks: int) -> void:
	var snap := _warden(sim)
	assert_not_null(snap)
	var st: EnemyState = sim.get_enemy(snap.id)
	assert_not_null(st)
	assert_not_null(st.def)
	for phase in st.def.phases:
		if String(phase.get("id", "")) != "p3":
			continue
		var loops: Variant = phase.get("loops", [])
		if not (loops is Array):
			continue
		for loop in loops:
			if loop is Dictionary and String(loop.get("pattern", "")) == "warden_gapring":
				loop["every_ticks"] = ticks
				return
	assert_true(false, "p3 warden_gapring loop is missing")


func _enter_p3(sim: LocalSim) -> void:
	var pid := _pid(sim)
	var w := _warden(sim)
	assert_not_null(w)
	sim.hurt_enemy(w.id, w.hp - 3630, pid)
	_idle_steps(sim, 40, [pid])
	w = _warden(sim)
	assert_not_null(w)
	sim.hurt_enemy(w.id, w.hp - 1815, pid)
	_idle_steps(sim, 60, [pid])
	assert_eq(_warden(sim).phase_id, "p3")


func _count_gapring_volleys(sim: LocalSim, steps: int) -> int:
	var fires: int = 0
	var seen: Dictionary = {}
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id == "warden_gapring":
			seen[b.id] = true
	if not seen.is_empty():
		fires += 1
	for _i in range(steps):
		sim.step()
		var new_volley: bool = false
		for b in sim.snapshot().pattern_bullets:
			if b.pattern_id != "warden_gapring":
				continue
			if not seen.has(b.id):
				seen[b.id] = true
				new_volley = true
		if new_volley:
			fires += 1
	return fires


func test_p3_gapring_cadence_follows_every_ticks() -> void:
	var packed: PatternDef = _catalog().pattern("warden_gapring")
	assert_not_null(packed)
	assert_false(packed._present.has("interval_ticks"), "the cadence lives on the p3 loop")
	var sim60 := _vault()
	_set_p3_gapring_every_ticks(sim60, 60)
	_enter_p3(sim60)
	var n60: int = _count_gapring_volleys(sim60, 80)
	var sim20 := _vault()
	_set_p3_gapring_every_ticks(sim20, 20)
	_enter_p3(sim20)
	var n20: int = _count_gapring_volleys(sim20, 80)
	assert_gt(n20, n60, "a shorter p3 every_ticks fires the gap ring more often")
	assert_eq(n60, 2, "every_ticks 60 fires at phase age 0 and 60")
