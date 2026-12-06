extends GutTest
## Wilds Glasswater Seer: one elite, three lairs, a found-portal roll, and a
## Hearth announcement on respawn (dungeon-2.md SE-4, acceptance test 11).

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const ORRERY := "sunken_orrery"
const SEER := "glasswater_seer"

var _host: LobbyHost


func _seer_src() -> Dictionary:
	for row in _host.catalog.wilds_elites:
		if String(row["enemy_id"]) == "glasswater_seer":
			return row
	return {}


func _seer_row() -> Dictionary:
	for row in _host.sim._wilds_elites:
		if String((row["src"] as Dictionary)["enemy_id"]) == "glasswater_seer":
			return row
	return {}


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _new_host() -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	var s := LobbySettings.new()
	s.max_players = 4
	assert_eq(host.apply_settings(s), OK)
	return host


func _seer_ids() -> Array:
	var row := _seer_row()
	if row.is_empty():
		return []
	var ids: Array = []
	for eid in row["alive_ids"]:
		ids.append(int(eid))
	return ids


func _seer() -> EnemyState:
	var ids: Array = _seer_ids()
	assert_eq(ids.size(), 1, "one Seer is alive")
	return _host.sim._enemy_by_id(int(ids[0]))


func _lairs() -> Array:
	return _seer_src()["lairs"]


func _lair_level(r: float) -> int:
	return LocalSim.wilds_content_level(r)


func _elite_ids(enemy_id: String) -> Array:
	var ids: Array = []
	for row in _host.sim._wilds_elites:
		if String((row["src"] as Dictionary).get("enemy_id", "")) != enemy_id:
			continue
		for eid in row["alive_ids"]:
			ids.append(int(eid))
	return ids


func _elite_alive_cap(enemy_id: String) -> int:
	for row in _host.catalog.wilds_elites:
		if String(row.get("enemy_id", "")) == enemy_id:
			return int(row.get("alive", 1))
	return 0


func _living_elites(enemy_id: String) -> int:
	var n: int = 0
	for e in _host.sim._enemies:
		if e != null and e.alive and e.def != null and e.def.id == enemy_id:
			n += 1
	return n


func test_content_level_matches_the_lair_ring() -> void:
	assert_eq(_lair_level(5.0), 20)
	assert_eq(_lair_level(15.0), 18)
	assert_eq(_lair_level(25.0), 16)


func test_one_seer_spawns_at_a_packed_lair() -> void:
	_host = _new_host()
	var e := _seer()
	assert_eq(e.def.id, SEER)
	assert_eq(e.def.rank, "elite")
	var found := false
	for lair in _lairs():
		var r: float = float(lair["r"])
		var at: Vector2 = _host.sim._wilds_lair_point(r, float(lair["angle_deg"]))
		if is_equal_approx(e.x, at.x) and is_equal_approx(e.y, at.y):
			found = true
			assert_eq(e.content_level, _lair_level(r))
	assert_true(found, "the Seer is on one of the three packed lairs")
	assert_eq(_host.hearth.sim.wilds_elite_ids().size(), 0, "the Hearth has no Seer")
	assert_eq(_host.last_wilds_announcement, "", "the first spawn is not announced")


func test_practice_yard_does_not_spawn_the_seer() -> void:
	var catalog := DataCatalog.load_default()
	var sim := LocalSim.new(SimConfig.new(), 16.0, 16.0, catalog)
	sim.set_bounds(0.0, 0.0, 32.0, 32.0)
	sim.set_practice_yard(true)
	# Even if someone calls it, tests use the host hook only. The yard path
	# never does, so the list stays empty.
	assert_eq(sim.wilds_elite_ids().size(), 0)


func test_found_portal_roll_is_deterministic() -> void:
	var hits := 0
	for seed in range(1, 201):
		if LocalSim.found_portal_drops(seed, 7, 11, 15):
			hits += 1
	assert_eq(LocalSim.found_portal_drops(1, 7, 11, 15), LocalSim.found_portal_drops(1, 7, 11, 15))
	assert_ne(LocalSim.found_portal_drops(1, 7, 11, 15), LocalSim.found_portal_drops(2, 7, 11, 15))
	assert_gt(hits, 10, "about 15% of draws should hit")
	assert_lt(hits, 50, "about 15% of draws should hit")
	assert_false(LocalSim.found_portal_drops(1, 7, 11, 0))
	assert_false(LocalSim.found_portal_drops(1, 7, 11, -1))
	var seed_changed := false
	for seed in range(1, 401):
		if LocalSim.found_portal_drops(seed, 7, 11, 15, 0) != LocalSim.found_portal_drops(seed, 7, 11, 15, 99):
			seed_changed = true
			break
	assert_true(seed_changed, "a host-side seed for drop rolls changes the draw")


func test_found_portal_is_the_orrery_at_e20_with_no_opener() -> void:
	# Search a few host seeds for a drop so the packed 15% still has a stable case.
	var dropped: PortalSnapshot = null
	var seer_level: int = 0
	var death_pos := Vector2.ZERO
	for seed in range(1, 80):
		if _host != null:
			_host.stop()
		_host = LobbyHost.new(SimConfig.new())
		_host.port = 0
		_host.instance_seed = seed
		_host.sim.set_world_seed(seed)
		var settings := LobbySettings.new()
		assert_eq(_host.apply_settings(settings), OK)
		var e := _seer()
		seer_level = e.content_level
		death_pos = Vector2(e.x, e.y)
		_host.sim.kill_enemy_for_test(e.id)
		for p in _host.sim.portals():
			if p.kind == PortalSnapshot.KIND_ENTER and p.dungeon_id == ORRERY:
				dropped = p
				break
		if dropped != null:
			break
	assert_not_null(dropped, "a found portal dropped in the seed search")
	assert_true(seer_level == 16 or seer_level == 18 or seer_level == 20)
	assert_eq(dropped.dungeon_id, ORRERY)
	assert_eq(dropped.m100, 100)
	assert_eq(dropped.base_level, 20, "B is the dungeon's base, not the Seer's level")
	assert_eq(dropped.content_level, 20, "E is 20 at M 1.00 for every Seer lair")
	assert_almost_eq(dropped.x, death_pos.x, 0.0001)
	assert_almost_eq(dropped.y, death_pos.y, 0.0001)
	_host._sync_portal_records()
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.instances[0], dropped.id)
	assert_eq(rec.opener_lobby_id, 0, "a found portal has no opener")
	assert_false(dropped.persistent)
	assert_true(dropped.grants_persistent)


func test_missed_roll_leaves_no_orrery_portal() -> void:
	var missed := false
	for seed in range(1, 80):
		if _host != null:
			_host.stop()
		_host = LobbyHost.new(SimConfig.new())
		_host.port = 0
		_host.instance_seed = seed
		_host.sim.set_world_seed(seed)
		assert_eq(_host.apply_settings(LobbySettings.new()), OK)
		var e := _seer()
		var id: int = e.id
		_host.sim.kill_enemy_for_test(id)
		var found := false
		for p in _host.sim.portals():
			if p.kind == PortalSnapshot.KIND_ENTER and p.dungeon_id == ORRERY:
				found = true
		if not found:
			missed = true
			break
	assert_true(missed, "some seeds should not drop a portal")


func test_respawn_is_one_alive_and_announces() -> void:
	_host = _new_host()
	_seer_src()["respawn_ticks"] = 3
	# Re-read the packed row already copied into the sim: poke the live copy.
	_seer_row()["src"]["respawn_ticks"] = 3
	var first := _seer()
	var first_id: int = first.id
	_host.sim.kill_enemy_for_test(first_id)
	assert_eq(_seer_ids().size(), 0)
	assert_eq(_host.last_wilds_announcement, "")
	for _i in range(3):
		_host.run_tick()
	assert_eq(_seer_ids().size(), 1, "exactly one Seer after the respawn wait")
	assert_ne(int(_seer_ids()[0]), first_id)
	var e := _seer()
	var on_lair := false
	for lair in _lairs():
		var at: Vector2 = _host.sim._wilds_lair_point(float(lair["r"]), float(lair["angle_deg"]))
		if is_equal_approx(e.x, at.x) and is_equal_approx(e.y, at.y):
			on_lair = true
	assert_true(on_lair)
	assert_eq(_host.last_wilds_announcement, "The Seer's lamps gutter in the Hollow Heart.")


func test_missing_dungeon_id_drops_nothing() -> void:
	_host = _new_host()
	_seer_row()["src"].erase("found_portal_dungeon")
	var e := _seer()
	_host.sim.kill_enemy_for_test(e.id)
	for p in _host.sim.portals():
		assert_ne(p.dungeon_id, ORRERY)



func _drop_found_portal(max_seed: int = 80) -> PortalSnapshot:
	var dropped: PortalSnapshot = null
	for seed in range(1, max_seed + 1):
		if _host != null:
			_host.stop()
		_host = LobbyHost.new(SimConfig.new())
		_host.port = 0
		_host.instance_seed = seed
		_host.sim.set_world_seed(seed)
		assert_eq(_host.apply_settings(LobbySettings.new()), OK)
		var e := _seer()
		_host.sim.kill_enemy_for_test(e.id)
		for p in _host.sim.portals():
			if p.kind == PortalSnapshot.KIND_ENTER and p.dungeon_id == ORRERY and p.found:
				dropped = p
				break
		if dropped != null:
			break
	assert_not_null(dropped, "a found portal dropped in the seed search")
	_host._sync_portal_records()
	return dropped


func test_found_portal_follows_entrance_lifetime_and_is_marked() -> void:
	var dropped := _drop_found_portal()
	assert_true(dropped.found)
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.instances[0], dropped.id)
	assert_true(rec.found)
	assert_eq(rec.opener_lobby_id, 0)
	assert_false(_host._entrance_closed(rec))
	var expire: int = rec.created_tick + LobbyHost.ENTRANCE_LIFETIME_TICKS
	# Snapshot carries the found mark and the same lifetime as an opened entrance.
	var a := _host.add_local_player()
	_host.run_tick()
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(_host._encode_snapshot_for([], _host.instances[0], a)), PB.PB_ERR.NO_ERRORS)
	var found_state = null
	for st in msg.get_snapshot().get_portals():
		if int(st.get_id()) == dropped.id:
			found_state = st
			break
	assert_not_null(found_state)
	assert_true(found_state.get_found())
	assert_eq(found_state.get_expire_tick(), expire)
	# Listed in the open-portal rows with the found mark, before anyone enters.
	var list_msg = PB.ServerMessage.new()
	assert_eq(list_msg.from_bytes(_host._encode_instance_list(_host._find_player(a))), PB.PB_ERR.NO_ERRORS)
	var listed := 0
	for info in list_msg.get_instance_list().get_instances():
		if info.get_found() and info.get_dungeon_id() == ORRERY:
			listed += 1
			assert_eq(info.get_m100(), 100)
			assert_false(info.get_closed())
	assert_eq(listed, 1, "the unentered found entrance is in the open-portal list")
	assert_eq(_host.last_wilds_announcement, "", "a found portal is not announced")
	rec.created_tick = _host.tick - LobbyHost.ENTRANCE_LIFETIME_TICKS
	assert_true(_host._entrance_closed(rec), "the entrance closes after the packed lifetime")


func test_entering_a_found_portal_does_not_assign_an_opener() -> void:
	var dropped := _drop_found_portal()
	_host.join_in_wilds = true
	var a := _host.add_local_player()
	_host.run_tick()
	var p := _host._find_player(a)
	assert_true(p.instance.is_overworld())
	_host.sim.place_player(p.sim_id, dropped.x, dropped.y)
	_host.sim.get_player(p.sim_id).level = 20
	_host.submit_local_input(a, InputIntent.from_raw(1, 0.0, 0.0, 0.0, false, true, 0, dropped.id))
	_host.run_tick()
	p = _host._find_player(a)
	assert_true(p.instance.is_dungeon(), "the found entrance admits the player")
	assert_eq(p.instance.dungeon_id, ORRERY)
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.instances[0], dropped.id)
	assert_eq(rec.opener_lobby_id, 0, "a found portal still has no opener after entry")
	assert_true(rec.found)
	var list_msg = PB.ServerMessage.new()
	assert_eq(list_msg.from_bytes(_host._encode_instance_list(p)), PB.PB_ERR.NO_ERRORS)
	var listed := 0
	for info in list_msg.get_instance_list().get_instances():
		if info.get_found() and info.get_dungeon_id() == ORRERY:
			listed += 1
			assert_eq(info.get_instance(), p.instance.index)
	assert_eq(listed, 1)


func test_hearth_board_is_clear_and_reachable() -> void:
	_host = _new_host()
	var board: Vector2 = LobbyHost.HEARTH_BOARD
	assert_gt(board.x, 0.0)
	assert_lt(board.x, LobbyHost.HEARTH_SIZE)
	assert_gt(board.y, 0.0)
	assert_lt(board.y, LobbyHost.HEARTH_SIZE)
	var gate_gap: float = board.distance_to(LobbyHost.HEARTH_GATE)
	assert_gt(gate_gap, LobbyHost.GATE_RADIUS + _host.hearth.sim.scaling().interact_accept_range_tiles)
	var arrival_gap: float = board.distance_to(LobbyHost.HEARTH_ARRIVAL)
	assert_gt(arrival_gap, 0.0)
	# The board stays clear of other landmark footprints and of placed portals.
	for row in LobbyHost.HEARTH_KEEP_CLEAR:
		var at: Vector2 = row[0]
		if at.is_equal_approx(board):
			continue
		assert_gt(board.distance_to(at), float(row[1]))
	for portal in _host.hearth.sim.portals():
		assert_gt(board.distance_to(Vector2(portal.x, portal.y)), portal.radius)
	# The floor is open, so a player can walk from arrival to a tile inside
	# the accept range of the board without leaving the Hearth.
	var accept: float = _host.hearth.sim.scaling().interact_accept_range_tiles
	assert_gt(accept, 0.0)
	var stand := Vector2(board.x - 1.0, board.y)
	assert_gte(stand.x, 0.0)
	assert_lte(stand.x, LobbyHost.HEARTH_SIZE)
	assert_true(_host.hearth.sim.scaling().in_accept_range(stand.distance_to(board)))
	var a := _host.add_local_player()
	_host.run_tick()
	var p := _host._find_player(a)
	assert_true(p.instance.is_hearth())
	assert_not_null(_host.hearth.sim.get_player(p.sim_id))
	_host.hearth.sim.place_player(p.sim_id, stand.x, stand.y)
	var body := _host.hearth.sim.get_player(p.sim_id)
	assert_almost_eq(body.x, stand.x, 0.0001)
	assert_almost_eq(body.y, stand.y, 0.0001)
	assert_true(_host.hearth.sim.scaling().in_accept_range(
		SimConstants.interact_distance(body.x, body.y, board.x, board.y)
	), "a player can stand in interact range of the board")


func test_board_list_leaves_found_unset_on_a_board_entrance() -> void:
	var dropped := _drop_found_portal()
	assert_true(dropped.found)
	var a := _host.add_local_player()
	_host.run_tick()
	_host.hearth.sim.place_player(_host._find_player(a).sim_id, LobbyHost.HEARTH_BOARD.x - 1.0, LobbyHost.HEARTH_BOARD.y)
	var opened: Array = _host.open_board_portal(a, "hollowmere_vault", 100)
	assert_eq(int(opened[0]), 0)
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(_host._encode_board_portal_list()), PB.PB_ERR.NO_ERRORS)
	var entries: Array = msg.get_board_portal_list().get_portals()
	assert_eq(entries.size(), 1)
	assert_eq(int(entries[0].get_portal_id()), int(opened[2]))
	assert_false(entries[0].get_found(), "a board-opened entrance is not a found portal")
	# Found drops stay in the Wilds / open-portal list, not on the board list.
	for entry in entries:
		assert_ne(int(entry.get_portal_id()), dropped.id)

func _elite_lair_indices(enemy_id: String) -> Array:
	var idxs: Array = []
	for row in _host.sim._wilds_elites:
		if String((row["src"] as Dictionary).get("enemy_id", "")) != enemy_id:
			continue
		var lair_of: Dictionary = row.get("lair_of", {})
		for eid in row.get("alive_ids", []):
			var id: int = int(eid)
			assert_true(lair_of.has(id), "each living %s records its lair" % enemy_id)
			idxs.append(int(lair_of[id]))
	return idxs


func test_start_spawns_each_elite_once() -> void:
	_host = _new_host()
	var stag_cap: int = _elite_alive_cap("briarhorn_stag")
	assert_eq(stag_cap, 2)
	assert_eq(_living_elites("glasswater_seer"), 1, "one Seer after init")
	assert_eq(_living_elites("briarhorn_stag"), stag_cap, "the packed Stag count after init")
	_assert_distinct_lairs("briarhorn_stag")
	assert_eq(_host.start(), OK)
	assert_eq(_living_elites("glasswater_seer"), 1, "start does not spawn a second Seer")
	assert_eq(_living_elites("briarhorn_stag"), stag_cap, "start does not double the Stags")
	for row in _host.catalog.wilds_elites:
		var eid: String = String(row.get("enemy_id", ""))
		if eid == "" or _host.catalog.enemy(eid) == null:
			continue
		var cap: int = int(row.get("alive", 1))
		assert_eq(_living_elites(eid), _elite_ids(eid).size(), "every living %s is tracked" % eid)
		assert_eq(_living_elites(eid), cap, "start leaves the packed living count for %s" % eid)
		_assert_distinct_lairs(eid)


func _assert_distinct_lairs(enemy_id: String) -> void:
	var idxs: Array = _elite_lair_indices(enemy_id)
	var seen := {}
	for idx in idxs:
		assert_false(seen.has(int(idx)), "each living %s is at a distinct lair" % enemy_id)
		seen[int(idx)] = true
	assert_eq(idxs.size(), _living_elites(enemy_id))


func test_expired_found_portals_are_pruned() -> void:
	var dropped := _drop_found_portal()
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.instances[0], dropped.id)
	assert_not_null(_host.sim.portal_by_id(dropped.id))
	rec.created_tick = _host.tick - LobbyHost.ENTRANCE_LIFETIME_TICKS
	_host._prune_found_portals()
	assert_eq(_host.sim.portal_by_id(dropped.id), null, "the expired found portal leaves the Wilds")
	assert_false(_host._portal_records.has(_host._portal_key(_host.instances[0], dropped.id)))
	var a := _host.add_local_player()
	_host.run_tick()
	var list_msg = PB.ServerMessage.new()
	assert_eq(list_msg.from_bytes(_host._encode_instance_list(_host._find_player(a))), PB.PB_ERR.NO_ERRORS)
	for info in list_msg.get_instance_list().get_instances():
		assert_false(info.get_found() and info.get_dungeon_id() == ORRERY, "the open-portal list drops the expired entrance")


func test_run_tick_prunes_expired_found_portals() -> void:
	var dropped := _drop_found_portal()
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.instances[0], dropped.id)
	assert_not_null(_host.sim.portal_by_id(dropped.id))
	rec.created_tick = _host.tick - LobbyHost.ENTRANCE_LIFETIME_TICKS
	_host.run_tick()
	assert_eq(_host.sim.portal_by_id(dropped.id), null, "run_tick drops an expired found entrance")
	assert_false(_host._portal_records.has(_host._portal_key(_host.instances[0], dropped.id)))
	var a := _host.add_local_player()
	_host.run_tick()
	var list_msg = PB.ServerMessage.new()
	assert_eq(list_msg.from_bytes(_host._encode_instance_list(_host._find_player(a))), PB.PB_ERR.NO_ERRORS)
	for info in list_msg.get_instance_list().get_instances():
		assert_false(info.get_found() and info.get_dungeon_id() == ORRERY)


func test_prune_keeps_a_found_portal_with_a_live_instance() -> void:
	var dropped := _drop_found_portal()
	_host.join_in_wilds = true
	var a := _host.add_local_player()
	_host.run_tick()
	var p := _host._find_player(a)
	_host.sim.place_player(p.sim_id, dropped.x, dropped.y)
	_host.sim.get_player(p.sim_id).level = 20
	_host.submit_local_input(a, InputIntent.from_raw(1, 0.0, 0.0, 0.0, false, true, 0, dropped.id))
	_host.run_tick()
	p = _host._find_player(a)
	assert_true(p.instance.is_dungeon())
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.instances[0], dropped.id)
	assert_not_null(rec.instance)
	var inst = rec.instance
	rec.created_tick = _host.tick - LobbyHost.ENTRANCE_LIFETIME_TICKS
	_host.run_tick()
	assert_not_null(_host.sim.portal_by_id(dropped.id), "an expired found entrance with a live instance stays")
	assert_true(_host._portal_records.has(_host._portal_key(_host.instances[0], dropped.id)))
	assert_same(_host._record_for(_host.instances[0], dropped.id).instance, inst)
	assert_true(_host._find_player(a).instance.is_dungeon())


func test_host_sets_a_drop_roll_seed() -> void:
	_host = _new_host()
	assert_ne(_host.sim.drop_roll_seed, 0, "the host sets a host-side seed for drop rolls")
