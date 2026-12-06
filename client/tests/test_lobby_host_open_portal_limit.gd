extends GutTest
## LobbyHost board-portal rate limits (vision §6.1 rule 10): one open
## entrance per player and a cooldown shared across dungeons.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const VAULT := "hollowmere_vault"
const OTHER := "other_vault"

var _host: LobbyHost
var _rejections: Array = []


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null
	_rejections = []


func _new_host() -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	var s := LobbySettings.new()
	s.max_players = 4
	assert_eq(host.apply_settings(s), OK)
	host.portal_rejected.connect(func(id: int, code: int, reason: String) -> void:
		_rejections.append([id, code, reason]))
	return host


func _join_hearth(level: int = 25) -> int:
	var id := _host.add_local_player()
	_host.run_tick()
	var p := _host._find_player(id)
	assert_true(p.instance.is_hearth(), "fresh joins land in the Hearth")
	_host.hearth.sim.get_player(p.sim_id).level = level
	_stand_at_board(id)
	return id


func _stand_at_board(id: int) -> void:
	var p := _host._find_player(id)
	_host.hearth.sim.place_player(p.sim_id, LobbyHost.HEARTH_BOARD.x - 1.0, LobbyHost.HEARTH_BOARD.y)


func _inject_other_dungeon() -> void:
	var other := DungeonDef.from_json({
		"id": OTHER,
		"name": "the Other Vault",
		"base_level": 20,
		"grants_persistent": true,
		"rooms": [{"id": "entry", "origin": [0.0, 0.0], "size": [12.0, 12.0], "arrival": [6.0, 6.0]}],
		"corridors": [],
	})
	_host.catalog.dungeons[OTHER] = other


func _portal(id: int) -> PortalSnapshot:
	return _host.hearth.sim.portal_by_id(id)


func _enter(player_id: int, portal: PortalSnapshot, seq: int = 1) -> void:
	var p := _host._find_player(player_id)
	var sp := p.instance.sim.get_player(p.sim_id)
	sp.x = portal.x
	sp.y = portal.y
	_host.submit_local_input(player_id, InputIntent.from_raw(seq, 0.0, 0.0, 0.0, false, true, 0, portal.id))
	_host.run_tick()


func test_open_creates_a_hearth_entrance_with_opener_and_base_level() -> void:
	_host = _new_host()
	var a := _join_hearth(1)
	var result: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(result[0]), 0, "first open succeeds")
	var portal := _portal(int(result[2]))
	assert_not_null(portal)
	assert_eq(portal.dungeon_id, VAULT)
	assert_eq(portal.m100, 100)
	assert_eq(portal.base_level, 10, "B is the dungeon's base level when the opener is lower")
	assert_eq(portal.content_level, 10)
	assert_true(portal.grants_persistent)
	assert_false(portal.persistent)
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.hearth, portal.id)
	assert_eq(rec.opener_lobby_id, a)
	assert_eq(_host._find_player(a).open_portal_ready_tick, _host.tick + LobbyHost.OPEN_PORTAL_COOLDOWN_TICKS)


func test_base_level_uses_the_opener_when_higher() -> void:
	_host = _new_host()
	var a := _join_hearth(25)
	var result: Array = _host.open_board_portal(a, VAULT, 100)
	var portal := _portal(int(result[2]))
	assert_eq(portal.base_level, 25)
	assert_eq(portal.content_level, 25)


func test_second_open_is_refused_while_the_first_is_live() -> void:
	_host = _new_host()
	var a := _join_hearth()
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), 0)
	_rejections = []
	var result: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(result[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT)
	assert_eq(_rejections[0][1], PB.ErrorCode.OPEN_PORTAL_LIMIT)
	assert_eq(int(result[2]), 0)


func test_limit_is_shared_across_dungeons() -> void:
	_host = _new_host()
	_inject_other_dungeon()
	var a := _join_hearth()
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), 0)
	var result: Array = _host.open_board_portal(a, OTHER, 100)
	assert_eq(int(result[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT, "a second dungeon does not get a second open")


func test_another_player_can_open_their_own() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var b := _join_hearth()
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), 0)
	assert_eq(int(_host.open_board_portal(b, VAULT, 100)[0]), 0)


func test_cooldown_holds_after_the_entrance_closes() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.hearth, int(first[2]))
	rec.closed = true
	_rejections = []
	var early: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(early[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT, "cooldown still applies after the entrance closes")
	for _i in range(LobbyHost.OPEN_PORTAL_COOLDOWN_TICKS):
		_host.run_tick()
	var later: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(later[0]), 0, "open is allowed once the cooldown has elapsed")
	assert_ne(int(later[2]), int(first[2]))


func test_open_is_allowed_again_after_the_entrance_lifetime() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.hearth, int(first[2]))
	for _i in range(_host._entrance_lifetime_ticks(rec)):
		_host.run_tick()
	var later: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(later[0]), 0, "the cooldown is shorter than the entrance lifetime")


func test_practice_entrance_does_not_count() -> void:
	_host = _new_host()
	var a := _join_hearth()
	_host.sim.spawn_practice_portal(VAULT)
	_host._sync_portal_records()
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), 0)


func test_disallowed_multiplier_is_rejected() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var result: Array = _host.open_board_portal(a, VAULT, 150)
	assert_eq(int(result[0]), PB.ErrorCode.MULTIPLIER_NOT_ALLOWED)


func test_unknown_dungeon_is_rejected() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var result: Array = _host.open_board_portal(a, "no_such_dungeon", 100)
	assert_eq(int(result[0]), PB.ErrorCode.INSTANCE_NOT_FOUND)


func test_open_from_the_wilds_is_refused() -> void:
	_host = _new_host()
	_host.join_in_wilds = true
	var a := _host.add_local_player()
	_host.run_tick()
	assert_true(_host._find_player(a).instance.is_overworld())
	var result: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(result[0]), PB.ErrorCode.COMMAND_NOT_ALLOWED)


func test_a_hearth_entrance_can_be_entered() -> void:
	_host = _new_host()
	var a := _join_hearth(25)
	var result: Array = _host.open_board_portal(a, VAULT, 100)
	var portal := _portal(int(result[2]))
	_enter(a, portal)
	var inst := _host._find_player(a).instance
	assert_true(inst.is_dungeon())
	assert_eq(inst.dungeon_id, VAULT)
	assert_eq(inst.created_from.base_level, 25)



func test_open_is_refused_out_of_range_of_the_board() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var p := _host._find_player(a)
	# Arrival is in the Hearth but farther than accept range from the board.
	_host.hearth.sim.place_player(p.sim_id, LobbyHost.HEARTH_ARRIVAL.x, LobbyHost.HEARTH_ARRIVAL.y)
	var result: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(result[0]), PB.ErrorCode.COMMAND_NOT_ALLOWED)
	assert_eq(_host._live_board_portal_count(), 0)


func _ticks(n: int) -> void:
	for _i in range(n):
		_host.run_tick()


func _hearth_entrances() -> Array:
	var out: Array = []
	for portal in _host.hearth.sim.portals():
		if portal.kind == PortalSnapshot.KIND_ENTER:
			out.append(portal)
	return out


func test_another_player_entering_first_keeps_the_opener() -> void:
	_host = _new_host()
	var a := _join_hearth(30)
	var b := _join_hearth(25)
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.hearth, int(first[2]))
	var a_sim := _host._find_player(a).sim_id
	_enter(b, _portal(int(first[2])))
	var inst := _host._find_player(b).instance
	assert_true(inst.is_dungeon(), "b entered a's entrance")
	assert_eq(rec.opener_lobby_id, a, "the opener is unchanged")
	assert_eq(rec.opener_source_id, a_sim)
	assert_eq(inst.created_from.opener_id, a_sim, "the dungeon records a, not the first entrant")
	assert_eq(inst.created_from.opener_lp, 30, "the opener's level, not the entrant's")
	_ticks(LobbyHost.OPEN_PORTAL_COOLDOWN_TICKS)
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT,
		"a's entrance is still open at +60 s")
	_host._enter_hearth(_host._find_player(b))
	_host.run_tick()
	_stand_at_board(b)
	var other: Array = _host.open_board_portal(b, VAULT, 100)
	assert_eq(int(other[0]), 0, "b never opened one; a's entrance does not count against b")


func test_open_is_refused_between_the_cooldown_and_the_lifetime() -> void:
	_host = _new_host()
	var a := _join_hearth()
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), 0)
	_ticks(LobbyHost.OPEN_PORTAL_COOLDOWN_TICKS + 1)
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT, "+60 s")
	_ticks(30 * SimConstants.TICK_HZ)
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT, "+90 s")
	_ticks(25 * SimConstants.TICK_HZ)
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT, "+115 s")
	_ticks(10 * SimConstants.TICK_HZ)
	assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), 0, "after the entrance lifetime")


func test_rejoin_keeps_the_open_limit_and_cooldown() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var token := _host.remove_local_player(a)
	_ticks(20)
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_eq(back, a, "same player id on a token rejoin")
	_stand_at_board(back)
	assert_eq(int(_host.open_board_portal(back, VAULT, 100)[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT, "open entrance still counts")
	# Only the cooldown is left once the entrance is closed.
	_host._record_for(_host.hearth, int(first[2])).closed = true
	assert_eq(int(_host.open_board_portal(back, VAULT, 100)[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT, "cooldown survives the rejoin")
	var token2 := _host.remove_local_player(back)
	_ticks(LobbyHost.OPEN_PORTAL_COOLDOWN_TICKS)
	var again := _host.add_local_player(null, token2)
	_host.run_tick()
	_stand_at_board(again)
	assert_eq(int(_host.open_board_portal(again, VAULT, 100)[0]), 0, "time offline counts toward the cooldown")


func test_expired_board_entrances_are_removed() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var id := int(first[2])
	var life := _host._entrance_lifetime_ticks(_host._record_for(_host.hearth, id))
	_ticks(life - 2)
	assert_not_null(_portal(id), "still there before it expires")
	_ticks(3)
	assert_null(_portal(id), "removed once it has expired with nobody inside")
	assert_false(_host._portal_records.has(_host._portal_key(_host.hearth, id)), "its record is gone too")


func test_entrances_do_not_accumulate_over_many_cycles() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var life := _host._entrance_lifetime_ticks(
		_host._record_for(_host.hearth, int(_host.open_board_portal(a, VAULT, 100)[2])))
	var records_after_first: int = _host._portal_records.size()
	for _cycle in range(12):
		_ticks(life)
		assert_eq(int(_host.open_board_portal(a, VAULT, 100)[0]), 0)
		assert_lte(_hearth_entrances().size(), 1, "at most the live entrance is in the Hearth")
	assert_lte(_host._portal_records.size(), records_after_first + 1, "records are bounded too")


func test_an_entrance_with_a_live_instance_is_kept_until_it_closes() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var id := int(first[2])
	_enter(a, _portal(id))
	var inst := _host._find_player(a).instance
	_ticks(_host.ENTRANCE_LIFETIME_TICKS + 5)
	assert_not_null(_portal(id), "re-entry stays possible while the instance lives")
	assert_true(_host.expire_instance_for_test(inst.index))
	_ticks(5)
	assert_null(_portal(id), "removed after the instance has closed")


func test_a_new_entrance_never_lands_on_a_live_one() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var b := _join_hearth()
	var c := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	_ticks(LobbyHost.OPEN_PORTAL_COOLDOWN_TICKS)
	var second: Array = _host.open_board_portal(b, VAULT, 100)
	var live := _portal(int(second[2]))
	var live_at := Vector2(live.x, live.y)
	# a's entrance expires and is removed while b's is still live.
	_ticks(_host.ENTRANCE_LIFETIME_TICKS - LobbyHost.OPEN_PORTAL_COOLDOWN_TICKS + 1)
	assert_null(_portal(int(first[2])), "a's entrance is gone")
	assert_not_null(_portal(int(second[2])), "b's entrance is live")
	var third: Array = _host.open_board_portal(c, VAULT, 100)
	assert_eq(int(third[0]), 0)
	var created := _portal(int(third[2]))
	assert_gt(Vector2(created.x, created.y).distance_to(live_at), 1.4, "clear of the live entrance")
	assert_eq(Vector2(created.x, created.y), _host._board_slot_position(0), "takes the freed slot")


func test_board_slots_are_distinct_and_on_the_hearth_floor() -> void:
	_host = _new_host()
	var seen := {}
	for slot in range(_host._board_slot_count()):
		var at: Vector2 = _host._board_slot_position(slot)
		assert_false(seen.has(at), "slot %d is distinct" % slot)
		seen[at] = true
		assert_true(at.x >= 1.0 and at.x <= 15.0 and at.y >= 8.0 and at.y <= 15.0, "slot %d is inside the Hearth" % slot)


func test_a_full_board_refuses_without_starting_the_cooldown() -> void:
	_host = _new_host()
	var a := _join_hearth()
	for slot in range(_host._board_slot_count()):
		var rec := LobbyHost.PortalRecord.new()
		rec.source = _host.hearth
		rec.portal_id = 900000 + slot
		rec.is_board = true
		rec.board_slot = slot
		rec.created_tick = _host.tick
		_host._portal_records["fill:%d" % slot] = rec
	var result: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(result[0]), PB.ErrorCode.INSTANCE_FULL)
	assert_eq(_host._find_player(a).open_portal_ready_tick, 0, "no cooldown for a refused open")


func _die_inside(player_id: int) -> LobbyHost.HostInstance:
	var p := _host._find_player(player_id)
	var inst := p.instance
	_ticks(2)
	inst.sim.get_player(p.sim_id).hp = 0
	_host.run_tick()
	return inst


func test_cooldown_survives_an_unplaced_leave() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var ready: int = _host._find_player(a).open_portal_ready_tick
	assert_gt(ready, 0)
	_enter(a, _portal(int(first[2])))
	var inst := _die_inside(a)
	assert_true(_host.expire_instance_for_test(inst.index))
	_host.run_tick()
	assert_true(_host._find_player(a).is_unplaced(), "the dead character has no body in any sim")
	var token := _host.remove_local_player(a)
	assert_ne(token, "")
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_eq(_host._find_player(back).open_portal_ready_tick, ready, "the board cooldown is kept")


func test_cooldown_survives_a_pending_respawn_after_store_eviction() -> void:
	_host = _new_host()
	var a := _join_hearth()
	var first: Array = _host.open_board_portal(a, VAULT, 100)
	var ready: int = _host._find_player(a).open_portal_ready_tick
	_enter(a, _portal(int(first[2])))
	_die_inside(a)
	var token := _host.remove_local_player(a)
	_host.run_tick()
	for i in range(LobbyHost.MAX_ABILITY_STASH + 4):
		_host._stash_ability("flood-%d" % i, {"id": 100000 + i, "cooldown": 0, "focus": 0.0,
				"left_tick": 0, "progression": {}, "class_id": "", "hp": -1})
	assert_eq(_host.ability_stash_size(), LobbyHost.MAX_ABILITY_STASH)
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_gt(back, 0)
	assert_eq(_host._find_player(back).open_portal_ready_tick, ready, "the board cooldown is kept")
	_host._record_for(_host.hearth, int(first[2])).closed = true
	_ticks(_host._find_player(back).respawn_tick - _host.tick + 1)
	assert_true(_host._find_player(back).instance.is_hearth())
	_stand_at_board(back)
	assert_eq(int(_host.open_board_portal(back, VAULT, 100)[0]), PB.ErrorCode.OPEN_PORTAL_LIMIT,
		"the cooldown still applies after the respawn")


func test_the_board_and_slots_match_the_hearth_layout() -> void:
	_host = _new_host()
	var layout := HearthLayout.load_default()
	assert_true(layout.is_valid())
	assert_eq(LobbyHost.HEARTH_BOARD, layout.position_of("portal_board"), "the host board is the drawn board")
	for slot in range(_host._board_slot_count()):
		var at: Vector2 = _host._board_slot_position(slot)
		for row in layout.landmarks:
			var gap := at.distance_to(row["pos"]) - float(row["radius"]) - LobbyHost.BOARD_ENTRANCE_RADIUS
			assert_gt(gap, 0.0, "slot %d is clear of %s" % [slot, row["kind"]])
	assert_gte(_host._board_slot_count(), 12, "enough room for a busy lobby")
