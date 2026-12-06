extends GutTest
## classes-2.md §3.2 (C2-G4): the bullet_clear ability (Hush Ring) in LocalSim,
## with the §10 radius goldens and the "does not remove" list.

var _catalog: DataCatalog


func before_all() -> void:
	_catalog = DataCatalog.load_default()
	# The classes stay disabled until G6; this catalog enables them for the sim.
	for id in ["spindlewright", "kilnsworn"]:
		_catalog.class_def(id).enabled = true


func _sim() -> LocalSim:
	var sim := LocalSim.new(SimConfig.new(), 0.0, 0.0, _catalog)
	sim.set_player_class("spindlewright")
	return sim


func _cast(sim: LocalSim, seq: int) -> void:
	sim.apply_input(1, InputIntent.from_raw(seq, 0.0, 0.0, 0.0, false, false, 0, 0, true))


## A stationary enemy bullet at (x, y), live for a long time.
func _bullet(sim: LocalSim, x: float, y: float, pattern_id: String = "") -> PatternBullet:
	var b := PatternBullet.new()
	b.id = sim._alloc_id()
	b.spawn_tick = 0
	b.origin_x = x
	b.origin_y = y
	b.speed = 0.0
	b.range_tiles = 10.0
	b.lifetime_ticks = 1000
	b.radius_tiles = 0.1
	b.pattern_id = pattern_id
	sim._pattern_bullets.append(b)
	return b


func _live(sim: LocalSim, b: PatternBullet) -> bool:
	return sim._pattern_bullets.has(b)


func test_the_ability_row_is_the_spec() -> void:
	var a: AbilityDef = _catalog.ability("hush_ring")
	assert_eq(a.focus_cost, 50)
	assert_eq(a.cooldown_ticks, 200, "hush.cooldown_max")
	assert_eq(a.bullet_clear_radius_tiles, 3.5)


func test_radius_goldens_inclusive_at_3_50_and_not_at_3_51() -> void:
	var sim := _sim()
	var edge := _bullet(sim, 3.5, 0.0)
	var outside := _bullet(sim, 3.51, 0.0)
	var inside := _bullet(sim, 0.0, -3.4)
	var diagonal := _bullet(sim, 2.5, 2.5)
	_cast(sim, 1)
	sim.step()
	assert_false(_live(sim, edge), "hush.radius_hit_d3.50")
	assert_true(_live(sim, outside), "hush.radius_hit_d3.51")
	assert_false(_live(sim, inside))
	assert_true(_live(sim, diagonal), "3.54 tiles diagonally is outside")
	assert_eq(sim._pattern_bullets.size(), 2, "the outside bullet and the diagonal one stay")


func test_a_cast_with_no_bullet_in_range_still_spends_focus_and_cooldown() -> void:
	var sim := _sim()
	var before: float = sim.focus(1)
	_bullet(sim, 9.0, 0.0)
	_cast(sim, 1)
	sim.step()
	assert_almost_eq(before - sim.focus(1), 50.0 - 5.0 * SimConstants.TICK_DT, 1e-6, "50 Focus spent, then one tick of regen")
	assert_eq(sim._ability_of(1).cooldown_ticks, 199, "200 ticks, one already served")
	assert_eq(sim._pattern_bullets.size(), 1)


func test_an_accepted_cast_counts_for_the_activity_check_even_with_nothing_in_range() -> void:
	var sim := _sim()
	var p := sim.get_player(1)
	p.last_activity_tick = -5000
	_cast(sim, 1)
	sim.step()
	assert_eq(p.last_activity_tick, 0)


func test_a_refused_cast_removes_nothing_and_is_not_activity() -> void:
	var sim := _sim()
	var near := _bullet(sim, 1.0, 0.0)
	sim._ability_of(1).focus = 10.0
	var p := sim.get_player(1)
	p.last_activity_tick = -5000
	_cast(sim, 1)
	sim.step()
	assert_true(_live(sim, near), "not enough Focus")
	assert_eq(p.last_activity_tick, -5000)


func test_a_cast_on_cooldown_is_refused() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	var near := _bullet(sim, 1.0, 0.0)
	_cast(sim, 2)
	sim.step()
	assert_true(_live(sim, near), "still cooling down")


func test_no_cast_lock_and_no_invulnerability() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	var st := sim._ability_of(1)
	assert_eq(st.cast_lock_ticks, 0)
	assert_eq(st.invuln_ticks, 0)
	assert_eq(st.ward_ticks, 0)
	assert_false(sim.is_fire_blocked())


func test_it_does_not_count_toward_boss_eligibility_rule_b() -> void:
	var sim := _sim()
	_cast(sim, 1)
	sim.step()
	assert_eq(sim._ability_of(1).ally_ability_heals, 0)
	assert_true(sim._boss_ally_heals.is_empty())


func test_beams_hazards_tethers_walls_and_a_pending_echo_are_untouched() -> void:
	var sim := _sim()
	var beam := BeamState.new()
	sim._beams.append(beam)
	var hazard := HazardState.new()
	sim._hazards.append(hazard)
	var tether := TetherState.new()
	sim._tethers.append(tether)
	var echo := PendingEcho.new()
	sim._pending_echoes.append(echo)
	var wall := WallState.new()
	sim._pending_walls.append(wall)
	var wall_bullet := _bullet(sim, 1.0, 0.0, "regent_walls")
	var plain := _bullet(sim, 1.0, 1.0, "")
	var echo_bullet := _bullet(sim, 2.0, 0.0, "cantor_echo")
	var st := sim._ability_of(1)
	st.focus = 100.0
	sim._apply_hush_ring(1, st, 0)
	assert_true(sim._beams.has(beam), "beam")
	assert_true(sim._hazards.has(hazard), "hazard")
	assert_true(sim._tethers.has(tether), "tether")
	assert_true(sim._pending_echoes.has(echo), "an unemitted echo")
	assert_true(sim._pending_walls.has(wall), "wall")
	assert_true(_live(sim, wall_bullet), "the bullets of a wall pattern")
	assert_false(_live(sim, plain), "an ordinary bullet goes")
	assert_false(_live(sim, echo_bullet), "an echo bullet already emitted is a bullet")


func test_a_bullet_spawned_later_on_the_cast_tick_is_not_removed() -> void:
	var sim := _sim()
	var def := EnemyDef.new()
	def.aggro_radius = 8.0
	def.leash = 16.0
	def.move_speed = 0.0
	def.wander_speed = 0.0
	def.hover_radius = 3.0
	def.strafe_switch_ticks = 40
	def.fire_interval_ticks = 50
	def.pattern_id = "wickhound_snap"
	def.base_hp = 100000
	def.radius = 0.35
	var pat: PatternDef = null
	for id in _catalog.patterns.keys():
		var cand: PatternDef = _catalog.patterns[id]
		if cand.type == "fan":
			pat = cand
			break
	assert_not_null(pat, "a fan pattern in the pack")
	def.pattern_id = pat.id
	var eid: int = sim.spawn_enemy_from_def(def, 2.0, 0.0)
	sim.step()
	sim.get_enemy(eid).fire_cooldown = 0
	_cast(sim, 1)
	sim.step()
	assert_gt(sim.pattern_bullet_count(), 0, "the enemy fired after the ability step and kept its bullets")


func test_in_the_hearth_it_spends_focus_and_cooldown_and_does_nothing_else() -> void:
	var sim := _sim()
	sim.configure_zone(LocalSim.ZONE_HEARTH)
	var near := _bullet(sim, 1.0, 0.0)
	var before: float = sim.focus(1)
	_cast(sim, 1)
	sim.step()
	assert_true(_live(sim, near))
	assert_lt(sim.focus(1), before - 40.0)
	assert_gt(sim._ability_of(1).cooldown_ticks, 150)


func test_a_dead_caster_casts_nothing() -> void:
	var sim := _sim()
	var near := _bullet(sim, 1.0, 0.0)
	sim._players[1].hp = 0
	_cast(sim, 1)
	sim.step()
	assert_true(_live(sim, near))


func test_focus_and_cooldown_survive_a_wilds_pack_reset() -> void:
	# GD ruling for #155: player-owned effects are not touched by a pack reset.
	var sim := _sim()
	var def := EnemyDef.new()
	def.aggro_radius = 8.0
	def.leash = 16.0
	def.move_speed = 0.0
	def.wander_speed = 0.0
	def.fire_interval_ticks = 100000
	def.base_hp = 1000
	def.radius = 0.35
	sim.place_player(1, 5.0, 0.0)
	var eid: int = sim.spawn_enemy_from_def(def, 0.0, 0.0)
	sim.step()
	assert_eq(sim.enemy_target_id(eid), 1, "aggroed")
	_cast(sim, 1)
	sim.step()
	var cd: int = sim.ability_cooldown_ticks(1)
	var foc: float = sim.focus(1)
	assert_gt(cd, 150)
	assert_lt(foc, 80.0)
	sim.place_player(1, 30.0, 0.0)
	sim.step()
	assert_eq(sim.enemy_target_id(eid), 0, "the pack reset fired")
	assert_gt(sim.ability_cooldown_ticks(1), 150, "cooldown is still running")
	assert_lt(sim.focus(1), 80.0, "Focus stays spent")


func test_the_radius_is_measured_from_the_caster() -> void:
	# Existing radius tests leave the caster at the world origin, so they
	# would still pass if the ring ignored the caster's position.
	var sim := _sim()
	sim.place_player(1, 10.0, 5.0)
	var near := _bullet(sim, 13.0, 5.0)
	var far := _bullet(sim, 14.51, 5.0)
	var at_world_origin := _bullet(sim, 3.0, 0.0)
	_cast(sim, 1)
	sim.step()
	assert_false(_live(sim, near), "3.0 tiles from the caster is inside")
	assert_true(_live(sim, far), "4.51 tiles from the caster is outside")
	assert_true(_live(sim, at_world_origin), "near the world origin, not the caster")


func test_a_moving_bullet_is_read_at_the_previous_tick() -> void:
	# The ring uses the bullet's position at sim_tick-1. A shot whose
	# previous-tick center is at 3.0 is removed; an inbound shot still at
	# 4.5 then is kept, even if it would be inside on the cast tick.
	var sim := _sim()
	sim.place_player(1, 10.0, 5.0)
	const CAST_TICK := 10
	const SPEED := 30.0
	var near := PatternBullet.new()
	near.id = sim._alloc_id()
	near.spawn_tick = 0
	near.origin_x = 13.0
	near.origin_y = 5.0
	near.speed = 0.0
	near.range_tiles = 100.0
	near.lifetime_ticks = 1000
	sim._pattern_bullets.append(near)
	var inbound := PatternBullet.new()
	inbound.id = sim._alloc_id()
	inbound.spawn_tick = 0
	inbound.origin_x = 28.0
	inbound.origin_y = 5.0
	inbound.angle_rad = PI
	inbound.speed = SPEED
	inbound.range_tiles = 100.0
	inbound.lifetime_ticks = 1000
	sim._pattern_bullets.append(inbound)
	var at := SimVec2.new()
	near.write_position_at_time(float(CAST_TICK - 1), at)
	assert_almost_eq(at.x, 13.0, 1e-6)
	assert_almost_eq(at.y, 5.0, 1e-6)
	inbound.write_position_at_time(float(CAST_TICK - 1), at)
	assert_almost_eq(at.x, 14.5, 1e-6, "4.5 tiles from the caster on the previous tick")
	inbound.write_position_at_time(float(CAST_TICK), at)
	assert_almost_eq(at.x, 13.0, 1e-6, "would be inside on the cast tick")
	var st := sim._ability_of(1)
	st.focus = 100.0
	sim._apply_hush_ring(1, st, CAST_TICK)
	assert_false(_live(sim, near), "3.0 tiles on the previous tick is removed")
	assert_true(_live(sim, inbound), "4.5 tiles on the previous tick stays")

