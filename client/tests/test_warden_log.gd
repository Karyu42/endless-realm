extends GutTest
## Tallow Warden fight log (playtest-warden.md §2). Off by default; lines
## identify players by slot and class only.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0, "LocalSim must have a player")
	return ids[0]


func _vault_def() -> DungeonDef:
	return _catalog().dungeon("hollowmere_vault")


func _room(id: String) -> Dictionary:
	for room in _vault_def().rooms:
		if String(room.get("id", "")) == id:
			return room
	return {}


func _sanctum_stand() -> Vector2:
	# Inside Warden's Sanctum, west of the Warden, on the door-lane y.
	# The official 6-room vault puts the boss here, not in Wick Kennels.
	var room: Dictionary = _room("warden_sanctum")
	var origin: Array = room.get("origin", [0.0, 0.0])
	var size: Array = room.get("size", [0.0, 0.0])
	var cx := float(origin[0]) + float(size[0]) * 0.5
	return Vector2(cx - 6.0, 6.0)


func _vault(content_level: int = 1, m100: int = 100) -> LocalSim:
	var catalog := _catalog()
	var def := catalog.dungeon("hollowmere_vault")
	var sim := LocalSim.new(SimConfig.new(), 6.0, 6.0, catalog)
	sim.set_lobby_settings(LobbySettings.new())
	var pid := _pid(sim)
	sim.configure_dungeon(def, 42, m100, content_level, content_level, pid, content_level, def.grants_persistent)
	var p := sim.get_player(pid)
	var stand := _sanctum_stand()
	p.x = stand.x
	p.y = stand.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.class_id = "thornguard"
	# Activate Warden's Sanctum so the Warden spawns.
	sim.step()
	return sim


func _warden(sim: LocalSim) -> EnemySnapshot:
	for e in sim.snapshot().enemies:
		if e.def_id == "tallow_warden":
			return e
	return null


func _enable(sim: LocalSim) -> Array:
	var lines: Array = []
	sim.set_warden_log(true, func(line: String) -> void:
		lines.append(line)
	)
	return lines


func _parse(line: String) -> Dictionary:
	var out := {}
	var parts: PackedStringArray = line.split(" ")
	assert_gt(parts.size(), 0, "empty log line")
	out["_event"] = parts[0]
	for i in range(1, parts.size()):
		var eq: int = parts[i].find("=")
		assert_gt(eq, 0, "expected key=value in %s" % line)
		out[parts[i].substr(0, eq)] = parts[i].substr(eq + 1)
	return out


func _of(lines: Array, event: String) -> Array:
	var out: Array = []
	for line in lines:
		if String(line).begins_with(event + " ") or String(line) == event:
			out.append(line)
	return out


func _ids_in_sim(sim: LocalSim) -> Array[int]:
	var ids: Array[int] = []
	for id in sim.player_ids():
		ids.append(int(id))
	for e in sim.snapshot().enemies:
		ids.append(int(e.id))
	return ids


func _assert_no_ids(lines: Array) -> void:
	var forbidden := PackedStringArray([
		"id", "player_id", "attacker_id", "entity_id", "source_id",
		"character_id", "account_id", "target_id", "enemy_id",
	])
	for line in lines:
		var rec: Dictionary = _parse(String(line))
		for key in rec:
			if key == "_event":
				continue
			assert_false(String(key) in forbidden, "id key %s in %s" % [key, line])
		if rec.has("slot"):
			assert_true(String(rec["slot"]).begins_with("s"), "slot must be sN in %s" % line)


func _wait_event(sim: LocalSim, lines: Array, event: String, cap: int, keep_alive: Array = []) -> Dictionary:
	for _i in range(cap):
		for id in keep_alive:
			var occupant := sim.get_player(int(id))
			if occupant != null:
				occupant.hp = maxi(occupant.hp, 2000)
		sim.step()
		var found: Array = _of(lines, event)
		if not found.is_empty():
			return _parse(String(found[0]))
	assert_true(false, "did not see %s in %d steps" % [event, cap])
	return {}


func _threshold(sim: LocalSim, frac: float) -> int:
	var w := _warden(sim)
	return _catalog().scaling.hp_threshold(w.max_hp, frac)


func test_warden_log_is_silent_when_disabled() -> void:
	var sim := _vault()
	assert_false(sim.warden_log_enabled())
	var lines: Array = []
	sim.set_warden_log(false, func(line: String) -> void:
		lines.append(line)
	)
	assert_false(sim.warden_log_enabled())
	var w := _warden(sim)
	var pid := _pid(sim)
	sim.hurt_enemy(w.id, 200, pid)
	for _i in range(30):
		sim.step()
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid)
	sim.step()
	assert_eq(lines.size(), 0, "disabled log must emit no lines")


func test_scripted_fight_emits_each_event_with_section_two_fields() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var pid2: int = sim.alloc_player_id()
	var stand := _sanctum_stand()
	sim.place_player(pid2, stand.x, stand.y + 2.0)
	sim.get_player(pid2).class_id = "gleamwright"
	sim.step()
	var lines: Array = _enable(sim)
	sim.set_test_warden_enrage_after(8)
	var w := _warden(sim)
	assert_not_null(w)
	var max_hp: int = w.max_hp
	sim.hurt_enemy(w.id, 200, pid)
	assert_true(sim.arena_sealed())

	var starts: Array = _of(lines, "WARDEN_FIGHT_START")
	assert_eq(starts.size(), 1)
	var start: Dictionary = _parse(String(starts[0]))
	assert_eq(start["E"], "1")
	assert_eq(start["M100"], "100")
	assert_eq(start["n_peak"], "2")
	assert_eq(start["max_hp"], str(max_hp))
	assert_eq(start["slots"], "s0:thornguard,s1:gleamwright")
	assert_true(start.has("tick"))

	var p1: Array = _of(lines, "WARDEN_PHASE")
	assert_gt(p1.size(), 0)
	var p1rec: Dictionary = _parse(String(p1[0]))
	assert_eq(p1rec["phase"], "p1")
	assert_true(p1rec.has("tick"))
	assert_true(p1rec.has("boss_hp"))
	assert_eq(p1rec["max_hp"], str(max_hp))
	assert_eq(p1rec["living"], "2")

	_wait_event(sim, lines, "WARDEN_ENRAGE", 16, [pid, pid2])
	var enrage: Dictionary = _parse(String(_of(lines, "WARDEN_ENRAGE")[0]))
	assert_true(enrage.has("tick"))
	assert_eq(enrage.keys(), ["_event", "tick"], "ENRAGE fields are tick only")

	_wait_event(sim, lines, "WARDEN_BOSS_DMG", 24, [pid, pid2])
	var dmg: Dictionary = _parse(String(_of(lines, "WARDEN_BOSS_DMG")[0]))
	assert_eq(dmg["slot"], "s0")
	assert_eq(dmg["dealt"], "200")
	assert_eq(dmg["phase"], "p1")
	assert_true(dmg.has("tick"))

	_wait_event(sim, lines, "WARDEN_TARGET", 40, [pid, pid2])
	var target: Dictionary = _parse(String(_of(lines, "WARDEN_TARGET")[0]))
	assert_eq(target["pattern"], "warden_drip")
	assert_true(String(target["slot"]).begins_with("s"))
	assert_true(target.has("living"))
	assert_true(target.has("tick"))

	_wait_event(sim, lines, "WARDEN_HIT", 40, [pid, pid2])
	var hit: Dictionary = _parse(String(_of(lines, "WARDEN_HIT")[0]))
	assert_true(String(hit["slot"]).begins_with("s"))
	assert_true(hit.has("pattern"))
	assert_true(hit.has("damage_key"))
	assert_true(hit.has("dmg"))
	assert_true(hit.has("hp_after"))
	assert_true(hit.has("dist_boss"))
	assert_true(hit.has("phase"))
	if hit["pattern"] != "warden_gapring":
		assert_false(hit.has("ring_serial"), "ring_serial is only on gap-ring hits")

	# Lethal hit on s0; s1 stays in the arena so the fight does not reset.
	var victim := sim.get_player(pid)
	victim.hp = 1
	var deaths_before: int = _of(lines, "WARDEN_DEATH").size()
	for _j in range(80):
		var p2 := sim.get_player(pid2)
		if p2 != null:
			p2.hp = maxi(p2.hp, 2000)
		sim.step()
		if _of(lines, "WARDEN_DEATH").size() > deaths_before:
			break
	var deaths: Array = _of(lines, "WARDEN_DEATH")
	assert_gt(deaths.size(), 0, "expected a DEATH line")
	var death: Dictionary = _parse(String(deaths[0]))
	assert_eq(death["slot"], "s0")
	assert_eq(death["class"], "thornguard")
	assert_true(death.has("pattern"))
	assert_true(death.has("damage_key"))
	assert_true(death.has("dist_boss"))
	assert_true(death.has("phase"))
	assert_true(death.has("tick"))

	var t66: int = _threshold(sim, 0.66)
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp - t66, pid2)
	var phases := _of(lines, "WARDEN_PHASE")
	var saw_t1 := false
	for line in phases:
		if _parse(String(line))["phase"] == "t1":
			saw_t1 = true
			var t1rec: Dictionary = _parse(String(line))
			assert_true(t1rec.has("tick"))
			assert_true(t1rec.has("boss_hp"))
			assert_true(t1rec.has("max_hp"))
			assert_true(t1rec.has("living"))
	assert_true(saw_t1, "expected PHASE t1")

	_wait_event(sim, lines, "WARDEN_ADD", 2, [pid2])
	var adds: Array = _of(lines, "WARDEN_ADD")
	var spawn_indexes: Dictionary = {}
	for line in adds:
		var rec: Dictionary = _parse(String(line))
		assert_eq(rec["event"], "spawn")
		assert_true(rec.has("tick"))
		assert_true(rec.has("max_hp"))
		spawn_indexes[rec["add_index"]] = true
	assert_eq(spawn_indexes.size(), 4, "four acolytes at indexes 0-3")
	for i in range(4):
		assert_true(spawn_indexes.has(str(i)), "missing add_index %d" % i)

	# t1 lasts 40 ticks, then p2 places pools.
	_wait_event(sim, lines, "WARDEN_POOL", 80, [pid2])
	var saw_placed := false
	var saw_active := false
	var saw_expired := false
	for _k in range(140):
		var ally := sim.get_player(pid2)
		if ally != null:
			ally.hp = maxi(ally.hp, 2000)
		sim.step()
		for line in _of(lines, "WARDEN_POOL"):
			var prec: Dictionary = _parse(String(line))
			assert_true(prec.has("tick"))
			assert_true(String(prec["slot"]).begins_with("s"))
			assert_true(prec["event"] in ["placed", "active", "expired"])
			if prec["event"] == "placed":
				assert_false(prec.has("first_hit_tick"))
				saw_placed = true
			elif prec["event"] == "active":
				assert_false(prec.has("first_hit_tick"))
				saw_active = true
			elif prec["event"] == "expired":
				assert_true(prec.has("first_hit_tick"))
				saw_expired = true
		if saw_placed and saw_active and saw_expired:
			break
	assert_true(saw_placed, "expected POOL placed")
	assert_true(saw_active, "expected POOL active")
	assert_true(saw_expired, "expected POOL expired")

	var t33: int = _threshold(sim, 0.33)
	var live := sim.get_enemy(w.id)
	assert_not_null(live)
	# From t1, crossing 0.33 enters p2 then may continue into t2/p3 after holds.
	# Walk the remaining HP to the p3 threshold and wait out t2 (60 ticks).
	sim.hurt_enemy(w.id, maxi(live.hp - t33, 1), pid2)
	for _t in range(80):
		var stay := sim.get_player(pid2)
		if stay != null:
			stay.hp = maxi(stay.hp, 2000)
		sim.step()
		if sim.get_enemy(w.id) != null and sim.get_enemy(w.id).phase_id() == "p3":
			break
	assert_eq(sim.get_enemy(w.id).phase_id(), "p3")

	_wait_event(sim, lines, "WARDEN_GAPRING", 80, [pid2])
	var ring: Dictionary = _parse(String(_of(lines, "WARDEN_GAPRING")[0]))
	assert_eq(ring["ring_serial"], "1")
	var gap: int = int(ring["gap_start"])
	assert_gte(gap, 0)
	assert_lt(gap, 24)
	assert_true(ring.has("tick"))

	var add_deaths_before: int = 0
	for line in _of(lines, "WARDEN_ADD"):
		if _parse(String(line))["event"] == "death":
			add_deaths_before += 1
	sim.hurt_enemy(w.id, sim.get_enemy(w.id).hp, pid2)
	var ends: Array = _of(lines, "WARDEN_FIGHT_END")
	assert_eq(ends.size(), 1)
	var end: Dictionary = _parse(String(ends[0]))
	assert_eq(end["outcome"], "clear")
	assert_eq(end["seal_tick"], start["tick"])
	assert_true(end.has("tick"))
	var add_deaths: int = 0
	for line in _of(lines, "WARDEN_ADD"):
		var arec: Dictionary = _parse(String(line))
		if arec["event"] == "death":
			add_deaths += 1
			assert_true(arec.has("add_index"))
			assert_true(arec.has("max_hp"))
			assert_true(arec.has("tick"))
	assert_eq(add_deaths, 4, "four acolytes die with the Warden")

	var saw := {}
	for event in [
		"WARDEN_FIGHT_START", "WARDEN_PHASE", "WARDEN_BOSS_DMG", "WARDEN_HIT",
		"WARDEN_DEATH", "WARDEN_POOL", "WARDEN_GAPRING", "WARDEN_TARGET",
		"WARDEN_ADD", "WARDEN_ENRAGE", "WARDEN_FIGHT_END",
	]:
		assert_gt(_of(lines, event).size(), 0, "missing %s" % event)
		saw[event] = true
	_assert_no_ids(lines)


func test_scripted_fight_is_deterministic() -> void:
	var a: Array = _run_short_log()
	var b: Array = _run_short_log()
	assert_eq(a.size(), b.size())
	for i in range(a.size()):
		assert_eq(String(a[i]), String(b[i]), "line %d" % i)


func _run_short_log() -> Array:
	var sim := _vault()
	var pid := _pid(sim)
	var lines: Array = _enable(sim)
	sim.set_test_warden_enrage_after(8)
	var w := _warden(sim)
	sim.hurt_enemy(w.id, 200, pid)
	for _i in range(24):
		var p := sim.get_player(pid)
		if p != null:
			p.hp = maxi(p.hp, 2000)
		sim.step()
	return lines.duplicate()


func test_wipe_and_collapse_end_the_fight() -> void:
	var sim := _vault()
	var pid := _pid(sim)
	var lines: Array = _enable(sim)
	var w := _warden(sim)
	sim.hurt_enemy(w.id, 200, pid)
	var start: Dictionary = _parse(String(_of(lines, "WARDEN_FIGHT_START")[0]))
	# Leave the arena so the seal lifts and the boss resets.
	var p := sim.get_player(pid)
	p.x = 6.0
	p.y = 6.0
	p.prev_x = p.x
	p.prev_y = p.y
	sim.step()
	var ends: Array = _of(lines, "WARDEN_FIGHT_END")
	assert_eq(ends.size(), 1)
	var wipe: Dictionary = _parse(String(ends[0]))
	assert_eq(wipe["outcome"], "wipe")
	assert_eq(wipe["seal_tick"], start["tick"])
	assert_true(wipe.has("tick"))
	_assert_no_ids(lines)

	var sim2 := _vault()
	var pid2 := _pid(sim2)
	var lines2: Array = _enable(sim2)
	var w2 := _warden(sim2)
	sim2.hurt_enemy(w2.id, 200, pid2)
	sim2.notify_warden_collapse()
	var ends2: Array = _of(lines2, "WARDEN_FIGHT_END")
	assert_eq(ends2.size(), 1)
	var collapse: Dictionary = _parse(String(ends2[0]))
	assert_eq(collapse["outcome"], "collapse")
	assert_true(collapse.has("tick"))
	assert_true(collapse.has("seal_tick"))
	_assert_no_ids(lines2)
	# A second notify after the fight has ended is a no-op.
	sim2.notify_warden_collapse()
	assert_eq(_of(lines2, "WARDEN_FIGHT_END").size(), 1)


func test_disabled_log_bookkeeping_is_unchanged_during_a_scripted_fight() -> void:
	var sim := _vault()
	assert_false(sim.warden_log_enabled())
	var before: Dictionary = sim.warden_log_bookkeeping()
	_scripted_fight(sim)
	var after: Dictionary = sim.warden_log_bookkeeping()
	var before_flags: Array = before.get("hazard_log_flags", [])
	var after_flags: Array = after.get("hazard_log_flags", [])
	before.erase("hazard_log_flags")
	after.erase("hazard_log_flags")
	assert_eq(after, before, "log bookkeeping must not change while the log is off")
	for flags in after_flags:
		assert_false(bool(flags.get("log_active_emitted", false)))
		assert_false(bool(flags.get("log_expired_emitted", false)))
	# Existing flags from the start of the fight (none) also stayed false.
	for flags in before_flags:
		assert_false(bool(flags.get("log_active_emitted", false)))
		assert_false(bool(flags.get("log_expired_emitted", false)))


func test_combat_trace_is_identical_with_the_log_on_and_off() -> void:
	var off_trace: Array = _scripted_combat_trace(false)
	var on_trace: Array = _scripted_combat_trace(true)
	assert_gt(off_trace.size(), 0)
	assert_eq(off_trace, on_trace, "HP, positions and outcomes must match with the log on and off")


func _scripted_combat_trace(log_on: bool) -> Array:
	var sim := _vault()
	if log_on:
		_enable(sim)
	var frames: Array = []
	frames.append(_combat_frame(sim))
	_scripted_fight(sim, frames)
	return frames


func _scripted_fight(sim: LocalSim, frames = null) -> void:
	var pid := _pid(sim)
	var w := _warden(sim)
	assert_not_null(w)
	sim.hurt_enemy(w.id, 200, pid)
	_record_frame(sim, frames)
	for _i in range(40):
		_keep(sim, pid)
		sim.step()
		_record_frame(sim, frames)
	var live := sim.get_enemy(w.id)
	if live != null:
		var t66: int = _threshold(sim, 0.66)
		sim.hurt_enemy(w.id, maxi(live.hp - t66, 1), pid)
		_record_frame(sim, frames)
	for _j in range(80):
		_keep(sim, pid)
		sim.step()
		_record_frame(sim, frames)
	live = sim.get_enemy(w.id)
	if live != null:
		var t33: int = _threshold(sim, 0.33)
		if live.hp > t33:
			sim.hurt_enemy(w.id, maxi(live.hp - t33, 1), pid)
			_record_frame(sim, frames)
	for _k in range(100):
		_keep(sim, pid)
		sim.step()
		_record_frame(sim, frames)
		if sim.get_enemy(w.id) != null and sim.get_enemy(w.id).phase_id() == "p3":
			break
	for _g in range(80):
		_keep(sim, pid)
		sim.step()
		_record_frame(sim, frames)


func _keep(sim: LocalSim, pid: int) -> void:
	var p := sim.get_player(pid)
	if p != null:
		p.hp = maxi(p.hp, 2000)


func _record_frame(sim: LocalSim, frames) -> void:
	if frames == null:
		return
	frames.append(_combat_frame(sim))


func _combat_frame(sim: LocalSim) -> String:
	var snap := sim.snapshot()
	var parts: PackedStringArray = PackedStringArray()
	parts.append("t=%d" % snap.tick)
	parts.append("seal=%s:%d" % [str(snap.arena_sealed), snap.seal_tick])
	var players: Array[PlayerSnapshot] = snap.players.duplicate()
	players.sort_custom(func(a: PlayerSnapshot, b: PlayerSnapshot) -> bool:
		return a.id < b.id
	)
	for p in players:
		parts.append("p%d:%.4f,%.4f,hp=%d,aim=%.5f" % [p.id, p.x, p.y, p.hp, p.aim])
	var enemies: Array[EnemySnapshot] = snap.enemies.duplicate()
	enemies.sort_custom(func(a: EnemySnapshot, b: EnemySnapshot) -> bool:
		return a.id < b.id
	)
	for e in enemies:
		parts.append(
			"e%d:%s:%.4f,%.4f,hp=%d,ph=%s,al=%s,inv=%s,aim=%.5f"
			% [e.id, e.def_id, e.x, e.y, e.hp, e.phase_id, str(e.alive), str(e.invulnerable), e.aim]
		)
	var bullets: Array[PatternBullet] = snap.pattern_bullets.duplicate()
	bullets.sort_custom(func(a: PatternBullet, b: PatternBullet) -> bool:
		return a.id < b.id
	)
	for b in bullets:
		parts.append(
			"b%d:%s:o=%.4f,%.4f,ang=%.5f,sp=%.4f,st=%d,ix=%d,c=%s"
			% [b.id, b.pattern_id, b.origin_x, b.origin_y, b.angle_rad, b.speed, b.spawn_tick, b.index, str(b.consumed)]
		)
	var hazards: Array[HazardState] = snap.hazards.duplicate()
	hazards.sort_custom(func(a: HazardState, b: HazardState) -> bool:
		return a.id < b.id
	)
	for h in hazards:
		parts.append(
			"h%d:%.4f,%.4f,r=%.4f,tg=%d,dur=%d,int=%d,sl=%.3f,k=%s,src=%d,st=%d,tgt=%d,fh=%d"
			% [
				h.id, h.x, h.y, h.radius, h.telegraph_ticks, h.duration_ticks,
				h.tick_interval_ticks, h.slow_pct, h.damage_key, h.source_id,
				h.spawn_tick, h.target_id, h.first_hit_tick,
			]
		)
	var detailed := "|".join(parts)
	# Keep the compared line short; include a hash of the full combat fields.
	return "t=%d|sealed=%s|players=%d|enemies=%d|bullets=%d|hazards=%d|h=%d" % [
		snap.tick,
		str(snap.arena_sealed),
		players.size(),
		enemies.size(),
		bullets.size(),
		hazards.size(),
		detailed.hash(),
	]

