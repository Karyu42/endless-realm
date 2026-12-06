extends GutTest
## Orrery Regent boss (dungeon-2.md §4, GE-7): the row, HP goldens, the P1
## orbit, phase loops, transitions and their cancel list, soft enrage and death.

const E := 20
const CENTER := Vector2(116.5, 14.0)
const BIG_HP := 1000000000


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	return sim.player_ids()[0]


## A sim in the Orrery at E 20 with the first player standing in the chamber,
## west of the center, so the Regent's room is active after one step.
func _orrery(cat: DataCatalog = null, level: int = E) -> LocalSim:
	if cat == null:
		cat = _catalog()
	var def := cat.dungeon("sunken_orrery")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 14.0, cat)
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.configure_dungeon(def, 42, 100, level, level, pid, level, def.grants_persistent)
	var p := sim.get_player(pid)
	p.x = CENTER.x - 6.0
	p.y = CENTER.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.hp = BIG_HP
	sim.step() # the room wakes and the Regent spawns at the end of this step
	sim.step() # its first tick (phase age 0) runs
	return sim


## A room whose clock is already past tick 6,000, so a seal tick can be set
## 6,000 or more ticks back without going negative (-1 means "not sealed").
func _late_orrery() -> LocalSim:
	var sim := _orrery()
	_step(sim, 6000)
	return sim


func _boss(sim: LocalSim) -> EnemyState:
	for e in sim.snapshot().enemies:
		if e.def_id == "orrery_regent":
			return sim.get_enemy(e.id)
	return null


func _keep_alive(sim: LocalSim) -> void:
	for id in sim.player_ids():
		var p := sim.get_player(id)
		if p != null:
			p.hp = BIG_HP


## Lands the Regent exactly on a phase threshold (first damage seals the arena).
func _hurt_to(sim: LocalSim, e: EnemyState, hp: int) -> void:
	sim.hurt_enemy(e.id, e.hp - hp, _pid(sim))


func _step(sim: LocalSim, n: int) -> void:
	for _i in range(n):
		_keep_alive(sim)
		sim.step()


## Steps until the boss is `age` ticks into its current phase.
func _to_age(sim: LocalSim, e: EnemyState, age: int) -> void:
	while e.phase_age < age:
		_keep_alive(sim)
		sim.step()


## Steps until the boss leaves its current phase (a transition ends on its own).
func _wait_out(sim: LocalSim, e: EnemyState) -> void:
	var id: String = e.phase_id()
	var guard := 0
	while e.phase_id() == id and guard < 400:
		_keep_alive(sim)
		sim.step()
		guard += 1


func _threshold(e: EnemyState, fraction: float) -> int:
	return _catalog().scaling.hp_threshold(e.max_hp(), fraction)


## Crosses 66% and waits out Refocus, so the boss is at age 0 of P2.
func _enter_p2(sim: LocalSim, e: EnemyState) -> void:
	_hurt_to(sim, e, _threshold(e, 0.66))
	assert_eq(e.phase_id(), "t1")
	_wait_out(sim, e)
	assert_eq(e.phase_id(), "p2")


## Crosses 33% from P2 and waits out Occlusion, so the boss is at age 0 of P3.
func _enter_p3(sim: LocalSim, e: EnemyState) -> void:
	_hurt_to(sim, e, _threshold(e, 0.33))
	assert_eq(e.phase_id(), "t2")
	_wait_out(sim, e)
	assert_eq(e.phase_id(), "p3")


func _collect(sim: LocalSim, seen: Dictionary, made: Dictionary) -> void:
	var lists: Dictionary = {
		"beams": sim._beams, "echoes": sim._pending_echoes, "walls": sim._pending_walls,
		"hazards": sim._hazards, "tethers": sim._tethers,
	}
	for kind in lists.keys():
		for item in lists[kind]:
			if not seen.has(item.get_instance_id()):
				seen[item.get_instance_id()] = true
				(made[kind] as Array).append(item)


func _empty_made() -> Dictionary:
	return {"beams": [], "echoes": [], "walls": [], "hazards": [], "tethers": []}


## Steps the boss's current phase up to (not including) `last_age` and records,
## per phase age, the new beams, pending echoes, walls, hazards and tethers
## that appeared on that tick. Anything already live when it starts is filed
## under the age of the step that made it (call it right after a step).
func _trace(sim: LocalSim, e: EnemyState, last_age: int) -> Dictionary:
	var seen: Dictionary = {}
	var out: Dictionary = {}
	if e.phase_age >= 1:
		var first: Dictionary = _empty_made()
		first["tick"] = sim.tick() - 1
		_collect(sim, seen, first)
		out[e.phase_age - 1] = first
	while e.phase_age < last_age:
		var age: int = e.phase_age
		_keep_alive(sim)
		var made: Dictionary = _empty_made()
		made["tick"] = sim.tick()
		sim.step()
		_collect(sim, seen, made)
		out[age] = made
	return out


func _ages(trace: Dictionary, kind: String) -> Array:
	var ages: Array = []
	for age in trace.keys():
		if (trace[age][kind] as Array).size() > 0:
			ages.append(age)
	ages.sort()
	return ages


func _live(list: Array) -> int:
	var n := 0
	for item in list:
		if item.live:
			n += 1
	return n


func _bullets(sim: LocalSim, pattern_id: String) -> Array:
	var out: Array = []
	for b in sim._pattern_bullets:
		if b.pattern_id == pattern_id:
			out.append(b)
	return out


# --- row and golden values ---------------------------------------------------------------

func test_row_matches_the_design_doc() -> void:
	var def := _catalog().enemy("orrery_regent")
	assert_not_null(def)
	assert_true(def.is_boss())
	assert_eq(def.base_hp, 6000)
	assert_eq(def.base_ward, 24.0)
	assert_eq(def.contact_damage, 45)
	assert_almost_eq(def.radius, 1.40, 0.0001)
	var ids: Array = []
	for ph in def.phases:
		ids.append(String(ph["id"]))
	assert_eq(ids, ["p1", "t1", "p2", "t2", "p3"])
	assert_eq(def.damage_for("p1_beam"), 20)
	assert_eq(def.damage_for("p1_echo"), 26)
	assert_eq(def.damage_for("p2_wall"), 24)
	assert_eq(def.damage_for("p2_tether"), 12)
	assert_eq(def.damage_for("p2_echo"), 26)
	assert_eq(def.damage_for("p3_tide"), 14)
	assert_eq(def.damage_for("p3_beam"), 22)
	assert_eq(def.damage_for("p3_lens"), 28)
	assert_eq(int(def.phases[1]["ticks"]), 60)
	assert_eq(int(def.phases[3]["ticks"]), 80)


func test_every_pattern_the_phases_use_resolves_and_has_a_damage_key() -> void:
	var cat := _catalog()
	var def := cat.enemy("orrery_regent")
	var used: Array = []
	for pid in def.pattern_ids():
		used.append(pid)
		var pat := cat.pattern(pid)
		assert_not_null(pat, pid)
		var key: String = pat.damage_key
		if pat.child != null:
			key = pat.child.damage_key
		assert_true(key != "", "%s has a damage key" % pid)
		assert_true(def.damage_for(key) > 0, "%s: key %s resolves on the Regent" % [pid, key])
	assert_eq(used.size(), 8, "the Regent runs 8 patterns")
	assert_eq(cat.unknown_reference_ids().size(), 0)


func test_the_orrery_chamber_spawns_the_regent_at_the_arena_center() -> void:
	var dungeon := _catalog().dungeon("sunken_orrery")
	var found := false
	for room in dungeon.rooms:
		if String(room.get("id", "")) != "orrery_chamber":
			continue
		for sp in room.get("spawns", []):
			if String(sp["enemy_id"]) == "orrery_regent":
				found = true
				assert_eq(float(sp["x"]), CENTER.x)
				assert_eq(float(sp["y"]), CENTER.y)
	assert_true(found)


func test_hp_goldens_at_e20() -> void:
	var s := _catalog().scaling
	assert_eq(s.encounter_hp(6000, 20, 1, "boss"), 11700)
	assert_eq(s.encounter_hp(6000, 20, 8, "boss"), 73125)
	assert_eq(s.encounter_hp(6000, 20, 16, "boss"), 108693)
	assert_eq(s.encounter_hp(6000, 20, 50, "boss"), 259857)


func test_thresholds_and_the_mid_fight_rise() -> void:
	var s := _catalog().scaling
	assert_eq(s.hp_threshold(11700, 0.66), 7722)
	assert_eq(s.hp_threshold(11700, 0.33), 3861)
	assert_eq(s.hp_threshold(73125, 0.66), 48263)
	assert_eq(s.hp_threshold(73125, 0.33), 24131)
	var max8: int = s.encounter_hp(6000, 20, 8, "boss")
	var max9: int = s.encounter_hp(6000, 20, 9, "boss")
	assert_eq(max9, 77571)
	var cur: int = (max8 * 60 + 50) / 100
	assert_eq(cur, 43875)
	assert_eq(s.keep_hp_fraction(cur, max8, max9), 46543)


func test_hp_goldens_at_m150_with_a_level_20_opener() -> void:
	var s := _catalog().scaling
	assert_eq(s.encounter_hp(6000, 30, 1, "boss"), 14700)
	assert_eq(s.encounter_hp(6000, 30, 8, "boss"), 91875)
	assert_eq(s.encounter_hp(6000, 30, 16, "boss"), 136563)
	assert_eq(s.encounter_hp(6000, 30, 50, "boss"), 326487)


func test_the_spawned_regent_has_scaled_hp_ward_and_starts_in_p1() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	assert_not_null(e)
	assert_eq(e.max_hp(), 11700)
	assert_eq(e.hp, 11700)
	assert_eq(e.phase_id(), "p1")
	assert_false(e.invulnerable)
	assert_eq(e.def.base_ward, 24.0)


func test_damage_after_ward_matches_the_design_doc() -> void:
	var cat := _catalog()
	var s := cat.scaling
	var ward: int = int(cat.enemy("orrery_regent").base_ward)
	var m: int = s.m100_of_level(20)
	var hits: Dictionary = {}
	for pair in [[24, 19], [60, 48], [28, 23]]:
		var raw_h: int = int(pair[0]) * 100
		hits[pair[0]] = SimScaling.div_half_up(raw_h * m, 100 * m + ward * m)
		assert_eq(hits[pair[0]], int(pair[1]), "T4 hit %d against Ward %d" % [pair[0], ward])


# --- P1: the orbit -----------------------------------------------------------------------

func test_p1_starts_at_the_east_point_and_orbits_clockwise_at_radius_5() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	# The first step ran with the Regent alive: it is on the start point.
	assert_eq(e.phase_id(), "p1")
	var step_angle: float = 1.5 * SimConstants.TICK_DT / 5.0
	var prev_angle: float = atan2(e.y - CENTER.y, e.x - CENTER.x)
	assert_almost_eq(prev_angle, step_angle * float(e.phase_age - 1), 0.0001)
	for _i in range(120):
		_step(sim, 1)
		var d: Vector2 = Vector2(e.x, e.y) - CENTER
		assert_almost_eq(d.length(), 5.0, 0.0001)
		var angle: float = atan2(d.y, d.x)
		var delta: float = wrapf(angle - prev_angle, -PI, PI)
		assert_almost_eq(delta, step_angle, 0.0001, "clockwise (growing angle) at 1.5 tiles/s")
		prev_angle = angle


func test_orbit_reads_start_direction_radius_and_speed_from_the_row() -> void:
	var cat := _catalog()
	var ph: Dictionary = cat.enemy("orrery_regent").phases[0]
	ph["orbit_dir"] = "ccw"
	ph["orbit_start_deg"] = 90
	ph["orbit_radius"] = 3.0
	ph["move_speed"] = 3.0
	var sim := _orrery(cat)
	var e := _boss(sim)
	var age: int = e.phase_age - 1
	var step_angle: float = 3.0 * SimConstants.TICK_DT / 3.0
	var angle: float = deg_to_rad(90.0) - step_angle * float(age)
	assert_almost_eq(e.x, CENTER.x + 3.0 * cos(angle), 0.0001)
	assert_almost_eq(e.y, CENTER.y + 3.0 * sin(angle), 0.0001)


# --- P1: loops ---------------------------------------------------------------------------

func test_p1_sweep_every_120_and_echo_fan_every_40_from_20() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	var trace := _trace(sim, e, 125)
	assert_eq(_ages(trace, "beams"), [0, 120])
	assert_eq(_ages(trace, "echoes"), [20, 60, 100])
	var echo: PendingEcho = trace[20]["echoes"][0]
	assert_eq(echo.mode, "mirror_point")
	assert_eq(echo.fire_tick - int(trace[20]["tick"]), 30, "the echo follows 30 ticks later")


func test_p1_echo_comes_from_the_far_side_of_the_arena() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	var trace := _trace(sim, e, 21)
	var echo: PendingEcho = trace[20]["echoes"][0]
	var origin: Vector2 = echo.mirror_origin()
	assert_almost_eq(origin.x, 2.0 * CENTER.x - echo.spawn_x, 0.0001)
	assert_almost_eq(origin.y, 2.0 * CENTER.y - echo.spawn_y, 0.0001)
	assert_eq(echo.center, CENTER)
	assert_eq(echo.angles.size(), 3, "a fan of 3")


func test_p1_beam_golden_angles() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	# §8 test 12: the target is due west of the Regent's east point, so the
	# first beam is aimed at 180 degrees.
	var trace := _trace(sim, e, 5)
	var first: Array = trace[0]["beams"]
	assert_eq(first.size(), 1)
	var beam: BeamState = first[0]
	var sweep: PatternDef = beam.def
	assert_eq(sweep.id, "regent_sweep")
	assert_eq(sweep.beam_count, 2)
	assert_eq(sweep.telegraph_ticks, 30)
	assert_eq(sweep.sweep_ticks, 50)
	assert_almost_eq(absf(angle_difference(beam.theta0, PI)), 0.0, 0.001)
	var theta0_deg: float = rad_to_deg(beam.theta0)
	for k in [0, 49]:
		var a0: float = rad_to_deg(BeamState.angle_rad(beam.theta0, 0, 2, sweep.sweep_deg, sweep.sweep_ticks, k, sweep.alternate_dir))
		var a1: float = rad_to_deg(BeamState.angle_rad(beam.theta0, 1, 2, sweep.sweep_deg, sweep.sweep_ticks, k, sweep.alternate_dir))
		assert_almost_eq(wrapf(a0 - theta0_deg, -180.0, 180.0), 1.8 * float(k), 0.001)
		assert_almost_eq(wrapf(a1 - theta0_deg - 180.0, -180.0, 180.0), -1.8 * float(k), 0.001)


# --- transitions -------------------------------------------------------------------------

func test_crossing_66_starts_refocus_invulnerable_and_returns_to_the_center() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_step(sim, 3)
	_hurt_to(sim, e, _threshold(e, 0.66))
	assert_eq(e.hp, 7722)
	assert_eq(e.phase_id(), "t1")
	assert_true(e.invulnerable)
	_hurt_to(sim, e, 100)
	assert_eq(e.hp, 7722, "no damage during the transition")
	var prev := Vector2(e.x, e.y).distance_to(CENTER)
	var ticks := 0
	while e.phase_id() == "t1":
		_step(sim, 1)
		var d := Vector2(e.x, e.y).distance_to(CENTER)
		if e.phase_id() == "t1":
			assert_true(d <= prev + 0.0001, "moves toward the center")
		prev = d
		ticks += 1
	assert_eq(ticks, 60, "Refocus lasts 3.0 s")
	assert_eq(e.phase_id(), "p2")
	assert_false(e.invulnerable)
	assert_almost_eq(e.x, CENTER.x, 0.0001)
	assert_almost_eq(e.y, CENTER.y, 0.0001)


func test_refocus_moves_at_2_5_tiles_per_second() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_step(sim, 3)
	_hurt_to(sim, e, _threshold(e, 0.66))
	var before := Vector2(e.x, e.y)
	var start_d := before.distance_to(CENTER)
	_step(sim, 10)
	var moved := before.distance_to(Vector2(e.x, e.y))
	assert_almost_eq(moved, 2.5 * SimConstants.TICK_DT * 10.0, 0.001)
	assert_true(start_d > moved)


func test_occlusion_lasts_80_ticks_then_p3() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_step(sim, 5)
	_hurt_to(sim, e, _threshold(e, 0.33))
	assert_eq(e.phase_id(), "t2")
	assert_true(e.invulnerable)
	var ticks := 0
	while e.phase_id() == "t2":
		_step(sim, 1)
		ticks += 1
	assert_eq(ticks, 80)
	assert_eq(e.phase_id(), "p3")
	assert_false(e.invulnerable)


func test_transition_clears_beams_walls_pending_echoes_tide_and_tethers_but_not_bullets() -> void:
	# §8 test 20, at the start of t1.
	var sim := _orrery()
	var e := _boss(sim)
	_to_age(sim, e, 25)
	assert_gt(_live(sim._beams), 0)
	assert_gt(_live(sim._pending_echoes), 0)
	var fan_bullets: int = _bullets(sim, "regent_echo_fan").size()
	assert_gt(fan_bullets, 0, "the fan is in flight")
	_hurt_to(sim, e, _threshold(e, 0.66))
	assert_eq(e.phase_id(), "t1")
	assert_eq(_live(sim._beams), 0)
	assert_eq(_live(sim._pending_echoes), 0)
	assert_eq(_bullets(sim, "regent_echo_fan").size(), fan_bullets, "bullets already in flight continue")
	var count_before: int = sim._pattern_bullets.size()
	_step(sim, 40)
	assert_true(sim._pattern_bullets.size() <= count_before, "the cancelled echo never fires")


func test_t2_clears_walls_and_tethers() -> void:
	var sim := _orrery()
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, CENTER.x - 3.0, CENTER.y)
	_keep_alive(sim)
	var e := _boss(sim)
	_enter_p2(sim, e)
	_step(sim, 10)
	assert_gt(_live(sim._pending_walls), 0, "a wall is on the field, telegraphing")
	assert_gt(_live(sim._tethers), 0, "the pair is linked")
	_hurt_to(sim, e, _threshold(e, 0.33))
	assert_eq(e.phase_id(), "t2")
	assert_eq(_live(sim._pending_walls), 0)
	assert_eq(_live(sim._tethers), 0)


func test_t2_clears_pending_echoes() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_step(sim, 35)
	assert_gt(_live(sim._pending_echoes), 0, "the age-30 echo fan is waiting")
	_hurt_to(sim, e, _threshold(e, 0.33))
	assert_eq(_live(sim._pending_echoes), 0)


func test_death_clears_tide_beams_echoes_and_bullets() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_enter_p3(sim, e)
	_step(sim, 45)
	assert_gt(_live(sim._hazards), 0, "tide cells are up")
	assert_gt(_live(sim._beams), 0, "the eclipse is sweeping")
	sim.hurt_enemy(e.id, e.hp, _pid(sim))
	# P3 is the last phase: the boss dies, and everything is gone (test 20).
	assert_false(e.alive)
	assert_eq(_live(sim._hazards), 0)
	assert_eq(_live(sim._beams), 0)
	assert_eq(_live(sim._pending_echoes), 0)
	assert_eq(sim._pattern_bullets.size(), 0, "death clears every live bullet")


func test_cancel_list_removes_only_the_listed_kinds() -> void:
	var cat := _catalog()
	cat.enemy("orrery_regent").phases[1]["cancel"] = ["beams"]
	var sim := _orrery(cat)
	var e := _boss(sim)
	_to_age(sim, e, 25)
	assert_gt(_live(sim._beams), 0)
	assert_gt(_live(sim._pending_echoes), 0)
	_hurt_to(sim, e, _threshold(e, 0.66))
	assert_eq(_live(sim._beams), 0, "listed")
	assert_gt(_live(sim._pending_echoes), 0, "not listed, so it stays")


func test_an_empty_cancel_list_removes_nothing_and_a_missing_one_removes_everything() -> void:
	var cat := _catalog()
	cat.enemy("orrery_regent").phases[1]["cancel"] = []
	var sim := _orrery(cat)
	var e := _boss(sim)
	_to_age(sim, e, 25)
	_hurt_to(sim, e, _threshold(e, 0.66))
	assert_gt(_live(sim._beams), 0)
	assert_gt(_live(sim._pending_echoes), 0)
	var cat2 := _catalog()
	cat2.enemy("orrery_regent").phases[1].erase("cancel")
	var sim2 := _orrery(cat2)
	var e2 := _boss(sim2)
	_to_age(sim2, e2, 25)
	_hurt_to(sim2, e2, _threshold(e2, 0.66))
	assert_eq(_live(sim2._beams), 0)
	assert_eq(_live(sim2._pending_echoes), 0)


# --- P2 ----------------------------------------------------------------------------------

func test_p2_walls_every_60_alternate_north_and_west_and_emit_48_at_plus_20() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	var trace := _trace(sim, e, 125)
	assert_eq(_ages(trace, "walls"), [0, 60, 120])
	var sides: Array = []
	for age in [0, 60, 120]:
		sides.append((trace[age]["walls"][0] as WallState).side)
	assert_eq(sides, ["north", "west", "north"])
	var w0: WallState = trace[0]["walls"][0]
	assert_eq(w0.emit_tick - w0.spawn_tick, 20, "bullets come on tick 60k + 20")
	# The wall emitted at age 20 carries 48 bullets (3-tile gap removes 6 of 54).
	var sim2 := _orrery()
	var e2 := _boss(sim2)
	_enter_p2(sim2, e2)
	_to_age(sim2, e2, 22)
	assert_eq(_bullets(sim2, "regent_walls").size(), 48)
	assert_eq(_bullets(sim2, "regent_walls")[0].lifetime_ticks, 184)


func test_p2_echo_fan_every_60_from_30_and_tether_loop() -> void:
	var sim := _orrery()
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, CENTER.x - 3.0, CENTER.y)
	var e := _boss(sim)
	_enter_p2(sim, e)
	var trace := _trace(sim, e, 245)
	assert_eq(_ages(trace, "echoes"), [30, 90, 150, 210])
	assert_eq(_ages(trace, "tethers"), [0, 240])
	var t: TetherState = trace[0]["tethers"][0]
	assert_eq(t.duration_ticks, 160)
	assert_eq(t.max_length, 9.0)
	assert_eq(t.tick_interval_ticks, 10)


func test_the_tether_lasts_160_ticks_then_4_seconds_of_none() -> void:
	var sim := _orrery()
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, CENTER.x - 3.0, CENTER.y)
	var e := _boss(sim)
	_enter_p2(sim, e)
	_step(sim, 100)
	assert_eq(_live(sim._tethers), 1, "linked at 100")
	_to_age(sim, e, 161)
	assert_eq(_live(sim._tethers), 0, "no tether in the 4 s after it")
	_to_age(sim, e, 245)
	assert_eq(_live(sim._tethers), 1, "the next loop links a pair again")


func test_a_solo_run_has_no_tether() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	var trace := _trace(sim, e, 5)
	assert_eq(_ages(trace, "tethers"), [])


func test_p2_anchors_at_the_center() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_step(sim, 50)
	assert_almost_eq(e.x, CENTER.x, 0.0001)
	assert_almost_eq(e.y, CENTER.y, 0.0001)


# --- P3 ----------------------------------------------------------------------------------

func test_p3_tide_eclipse_and_lens_fan_timings() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_enter_p3(sim, e)
	var trace := _trace(sim, e, 165)
	assert_eq(_ages(trace, "hazards"), [0, 160])
	assert_eq(_ages(trace, "beams"), [40])
	assert_eq(_ages(trace, "echoes"), [25, 75, 125])
	var tide: HazardState = trace[0]["hazards"][0]
	assert_eq(tide.shape, "cell")
	assert_eq(tide.cells.size(), 3)
	assert_false(tide.cells.has(4), "the center cell never floods")
	assert_eq(tide.telegraph_ticks, 30)
	assert_eq(tide.duration_ticks, 90)
	assert_eq(tide.slow_pct, 25.0)
	var edge := 0
	for c in tide.cells:
		if HazardState.is_edge_cell(c, tide.grid_cols, tide.grid_rows):
			edge += 1
	assert_true(edge <= 2)
	var eclipse: BeamState = trace[40]["beams"][0]
	assert_eq(eclipse.def.id, "regent_eclipse")
	assert_eq(eclipse.def.beam_count, 3)
	assert_eq(eclipse.def.telegraph_ticks, 40)
	var lens: PendingEcho = trace[25]["echoes"][0]
	assert_eq(lens.mode, "points")


func test_a_player_in_a_flooded_cell_is_slowed_a_quarter() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_enter_p3(sim, e)
	var trace := _trace(sim, e, 35)
	var tide: HazardState = trace[0]["hazards"][0]
	assert_true(tide.is_active(sim.tick()) or tide.age(sim.tick()) >= 30)
	var p := sim.get_player(_pid(sim))
	var cell: int = tide.cells[0]
	var col: int = cell % tide.grid_cols
	var row: int = cell / tide.grid_cols
	p.x = tide.origin_x + (float(col) + 0.5) * tide.cell_size
	p.y = tide.origin_y + (float(row) + 0.5) * tide.cell_size
	assert_almost_eq(sim._player_stride_mult(p), 0.75, 0.0001)


func test_p3_is_anchored_and_the_tide_wave_never_reuses_cells() -> void:
	var sim := _orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_enter_p3(sim, e)
	var trace := _trace(sim, e, 165)
	var a: HazardState = trace[0]["hazards"][0]
	var b: HazardState = trace[160]["hazards"][0]
	for c in b.cells:
		assert_false(a.cells.has(c), "no cell of the previous wave")
	assert_almost_eq(e.x, CENTER.x, 0.0001)
	assert_almost_eq(e.y, CENTER.y, 0.0001)


# --- soft enrage -------------------------------------------------------------------------

func test_enrage_scales_the_p3_loop_from_tick_6000_after_the_seal() -> void:
	var sim := _late_orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_enter_p3(sim, e)
	var phase: Dictionary = e.current_phase()
	var t: int = sim.tick()
	e.seal_tick = t - 5999
	assert_eq(sim._boss_scaled_interval(e, phase, 160, t), 160, "tick 5,999: loop 160")
	e.seal_tick = t - 6000
	assert_eq(sim._boss_scaled_interval(e, phase, 160, t), 128, "tick 6,000: loop 128")
	assert_eq(sim._boss_scaled_interval(e, phase, 50, t), 40)
	assert_eq(sim._boss_scaled_interval(e, phase, 3, t), 2, "floor(x * 4 / 5)")
	assert_eq(sim._boss_scaled_interval(e, phase, 7, t), 5, "floor(5.6) is 5, not 6")


func test_enrage_never_changes_p1_or_p2_intervals() -> void:
	var sim := _late_orrery()
	var e := _boss(sim)
	e.seal_tick = 0
	var p1: Dictionary = e.current_phase()
	assert_eq(sim._boss_scaled_interval(e, p1, 120, sim.tick()), 120)
	var p2: Dictionary = e.def.phases[2]
	assert_eq(sim._boss_scaled_interval(e, p2, 60, sim.tick()), 60)
	var trace := _trace(sim, e, e.phase_age + 125)
	var ages: Array = _ages(trace, "beams")
	assert_gt(ages.size(), 0)
	for a in ages:
		assert_eq(int(a) % 120, 0, "P1 keeps its 120 cadence however late it is")
	if ages.size() == 2:
		assert_eq(int(ages[1]) - int(ages[0]), 120)


func test_p3_started_after_tick_6000_is_enraged_from_its_first_tick() -> void:
	var sim := _late_orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_enter_p3(sim, e)
	e.seal_tick = 0
	var trace := _trace(sim, e, 135)
	assert_eq(_ages(trace, "hazards"), [0, 128])
	assert_eq(_ages(trace, "beams"), [32])
	assert_eq(_ages(trace, "echoes"), [20, 60, 100])


func test_unenraged_p3_has_the_160_loop() -> void:
	var sim := _late_orrery()
	var e := _boss(sim)
	_enter_p2(sim, e)
	_enter_p3(sim, e)
	var trace := _trace(sim, e, 135)
	assert_eq(_ages(trace, "hazards"), [0])
	assert_eq(_ages(trace, "beams"), [40])
	assert_eq(_ages(trace, "echoes"), [25, 75, 125])


func test_enraged_tide_and_beams_never_overlap_their_telegraphs() -> void:
	# 30 telegraph + 90 active is shorter than the 128-tick enraged loop.
	var def := _catalog().pattern("regent_tide")
	assert_lt(def.telegraph_ticks + def.duration_ticks, 128)


# --- death -------------------------------------------------------------------------------

func test_boss_death_clears_every_effect_the_regent_owns() -> void:
	var sim := _orrery()
	var pid2: int = sim.alloc_player_id()
	sim.place_player(pid2, CENTER.x - 3.0, CENTER.y)
	var e := _boss(sim)
	_enter_p2(sim, e)
	_step(sim, 10)
	assert_gt(_live(sim._pending_walls), 0)
	assert_gt(_live(sim._tethers), 0)
	sim.hurt_enemy(e.id, e.hp, _pid(sim))
	assert_false(e.alive)
	assert_eq(_live(sim._pending_walls), 0)
	assert_eq(_live(sim._tethers), 0)
	assert_eq(_live(sim._pending_echoes), 0)
	assert_eq(_live(sim._beams), 0)
	assert_eq(_live(sim._hazards), 0)
	assert_eq(sim._pattern_bullets.size(), 0)
