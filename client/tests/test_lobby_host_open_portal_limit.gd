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
