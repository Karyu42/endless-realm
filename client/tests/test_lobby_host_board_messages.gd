extends GutTest
## Hearth board list/open messages: zone, range, and the reserved commands
## stay refused. JoinInstance by id stays disabled.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const VAULT := "hollowmere_vault"

var _host: LobbyHost
var _remotes: Array = []


func after_each() -> void:
	for r in _remotes:
		if r != null and r.ws != null:
			r.ws.close()
	_remotes = []
	if _host != null:
		_host.stop()
		_host = null


func _started() -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	var s := LobbySettings.new()
	s.max_players = 4
	assert_eq(host.apply_settings(s), OK)
	assert_eq(host.start(), OK)
	return host


class _Remote:
	extends RefCounted
	var ws := WebSocketPeer.new()
	var error_code: int = -1
	var player_id: int = 0
	var list = null
	var open_ok = null


func _connect_remote() -> _Remote:
	var r := _Remote.new()
	assert_eq(r.ws.connect_to_url("ws://127.0.0.1:%d/ws" % _host.port), OK)
	assert_true(_pump(r, func() -> bool: return r.ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	var hello = PB.ClientMessage.new()
	hello.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	r.ws.send(hello.to_bytes())
	var n := _host.players.size() + 1
	assert_true(_pump(r, func() -> bool: return _host.players.size() == n and _host.players[n - 1].in_sim))
	r.player_id = _host.players[n - 1].id
	_remotes.append(r)
	return r


func _drain(r: _Remote) -> void:
	r.ws.poll()
	while r.ws.get_available_packet_count() > 0:
		var m = PB.ServerMessage.new()
		if m.from_bytes(r.ws.get_packet()) != PB.PB_ERR.NO_ERRORS:
			continue
		if m.has_error():
			r.error_code = m.get_error().get_code()
		elif m.has_board_portal_list():
			r.list = m.get_board_portal_list()
		elif m.has_open_board_portal_ok():
			r.open_ok = m.get_open_board_portal_ok()


func _pump(r: _Remote, pred: Callable) -> bool:
	for i in range(500):
		_host.run_tick()
		_drain(r)
		if pred.call():
			return true
		OS.delay_msec(5)
	return false


func _stand_at_board(id: int) -> void:
	var p := _host._find_player(id)
	_host.hearth.sim.place_player(p.sim_id, LobbyHost.HEARTH_BOARD.x - 1.0, LobbyHost.HEARTH_BOARD.y)


func test_list_and_open_work_at_the_board() -> void:
	_host = _started()
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_hearth())
	_stand_at_board(r.player_id)
	var list_msg = PB.ClientMessage.new()
	list_msg.new_list_board_portals()
	r.ws.send(list_msg.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.list != null))
	var ids: Array = []
	for choice in r.list.get_dungeons():
		ids.append(choice.get_dungeon_id())
	assert_true(ids.has(VAULT))
	assert_eq(r.list.get_portals().size(), 0)
	var open_msg = PB.ClientMessage.new()
	var req = open_msg.new_open_board_portal()
	req.set_dungeon_id(VAULT)
	req.set_m100(100)
	r.ws.send(open_msg.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.open_ok != null))
	assert_eq(r.open_ok.get_dungeon_id(), VAULT)
	assert_eq(r.open_ok.get_m100(), 100)
	assert_gt(r.open_ok.get_portal_id(), 0)
	assert_ne(r.error_code, PB.ErrorCode.COMMAND_NOT_ALLOWED)
	r.list = null
	# Wait out the list rate limit (half a second of ticks).
	for _i in range(SimConstants.TICK_HZ):
		_host.run_tick()
	r.ws.send(list_msg.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.list != null and r.list.get_portals().size() == 1))
	var entry = r.list.get_portals()[0]
	assert_eq(entry.get_dungeon_id(), VAULT)
	assert_eq(entry.get_m100(), 100)
	assert_eq(entry.get_portal_id(), r.open_ok.get_portal_id())
	assert_false(entry.get_found())
	assert_false(entry.get_closed())


func test_list_and_open_are_refused_away_from_the_board() -> void:
	_host = _started()
	var r := _connect_remote()
	# Fresh joins arrive at (8, 4), outside board range.
	var list_msg = PB.ClientMessage.new()
	list_msg.new_list_board_portals()
	r.ws.send(list_msg.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED))
	assert_null(r.list)
	r.error_code = -1
	var open_msg = PB.ClientMessage.new()
	var req = open_msg.new_open_board_portal()
	req.set_dungeon_id(VAULT)
	req.set_m100(100)
	r.ws.send(open_msg.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED))
	assert_null(r.open_ok)
	assert_eq(_host._live_board_portal_count(), 0)


func test_join_instance_and_open_portal_stay_refused() -> void:
	_host = _started()
	var r := _connect_remote()
	_stand_at_board(r.player_id)
	var join = PB.ClientMessage.new()
	join.new_join_instance().set_instance(1)
	r.ws.send(join.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED))
	r.error_code = -1
	var open = PB.ClientMessage.new()
	open.new_open_portal().set_m100(100)
	r.ws.send(open.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED))
	assert_eq(_host._live_board_portal_count(), 0)


## Occupies every floor slot with a board entrance whose lifetime has ended
## but whose instance is still live, so the slot stays taken.
func _fill_board_with_live_instances() -> Array:
	var recs: Array = []
	for slot in range(_host._board_slot_count()):
		var portal := PortalSnapshot.new()
		portal.id = _host.hearth.sim._alloc_id()
		var at: Vector2 = _host._board_slot_position(slot)
		portal.x = at.x
		portal.y = at.y
		portal.radius = LobbyHost.BOARD_ENTRANCE_RADIUS
		portal.kind = PortalSnapshot.KIND_ENTER
		portal.dungeon_id = VAULT
		portal.m100 = 100
		portal.base_level = 10
		portal.content_level = 10
		_host.hearth.sim.add_portal(portal)
		_host._sync_portal_records()
		var rec: LobbyHost.PortalRecord = _host._record_for(_host.hearth, portal.id)
		rec.is_board = true
		rec.board_slot = slot
		rec.created_tick = _host.tick - _host._entrance_lifetime_ticks(rec) - 5
		var inst := LobbyHost.HostInstance.new()
		inst.index = 2000 + slot
		rec.instance = inst
		recs.append(rec)
	return recs


func _listed_portals() -> Array:
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(_host._encode_board_portal_list()), PB.PB_ERR.NO_ERRORS)
	assert_true(msg.has_board_portal_list())
	return msg.get_board_portal_list().get_portals()


func _board_list():
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(_host._encode_board_portal_list()), PB.PB_ERR.NO_ERRORS)
	assert_true(msg.has_board_portal_list())
	return msg.get_board_portal_list()


func test_a_full_board_lists_held_entrances_and_refuses_a_new_open() -> void:
	_host = _started()
	var r := _connect_remote()
	_stand_at_board(r.player_id)
	var recs: Array = _fill_board_with_live_instances()
	# Held slots survive a prune after the entrance lifetime.
	_host._prune_board_portals()
	var listed: Array = _listed_portals()
	assert_eq(listed.size(), recs.size(), "every held entrance is in the list")
	for entry in listed:
		assert_false(entry.get_found())
		assert_true(entry.get_closed(), "new admissions ended; the entrance remains for its instance")
		assert_gt(entry.get_instance(), 0)
	var refused: Array = _host.open_board_portal(r.player_id, VAULT, 100)
	assert_eq(int(refused[0]), PB.ErrorCode.INSTANCE_FULL, "a new open is refused while every slot is held")
	# Closing one instance frees its slot; the entrance leaves the list.
	var freed: LobbyHost.PortalRecord = recs[0]
	var freed_id: int = freed.portal_id
	freed.closed = true
	freed.instance = null
	_host._prune_board_portals()
	var after: Array = _listed_portals()
	assert_eq(after.size(), recs.size() - 1)
	for entry in after:
		assert_ne(entry.get_portal_id(), freed_id)
	var opened: Array = _host.open_board_portal(r.player_id, VAULT, 100)
	assert_eq(int(opened[0]), 0, "a new entrance can take the freed slot")
	assert_ne(int(opened[2]), freed_id)


func _enter(player_id: int, portal: PortalSnapshot, seq: int = 1) -> void:
	var p := _host._find_player(player_id)
	var sp := p.instance.sim.get_player(p.sim_id)
	sp.x = portal.x
	sp.y = portal.y
	_host.submit_local_input(player_id, InputIntent.from_raw(seq, 0.0, 0.0, 0.0, false, true, 0, portal.id))
	_host.run_tick()


func _place_board_entrance(slot: int) -> LobbyHost.PortalRecord:
	var portal := PortalSnapshot.new()
	portal.id = _host.hearth.sim._alloc_id()
	var at: Vector2 = _host._board_slot_position(slot)
	portal.x = at.x
	portal.y = at.y
	portal.radius = LobbyHost.BOARD_ENTRANCE_RADIUS
	portal.kind = PortalSnapshot.KIND_ENTER
	portal.dungeon_id = VAULT
	portal.m100 = 100
	portal.base_level = 10
	portal.content_level = 10
	_host.hearth.sim.add_portal(portal)
	_host._sync_portal_records()
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.hearth, portal.id)
	rec.is_board = true
	rec.board_slot = slot
	return rec


func test_list_keeps_a_closed_entrance_that_still_holds_a_slot() -> void:
	_host = LobbyHost.new(SimConfig.new())
	_host.port = 0
	var settings := LobbySettings.new()
	settings.max_players = 4
	assert_eq(_host.apply_settings(settings), OK)
	var a := _host.add_local_player()
	_host.run_tick()
	var pa := _host._find_player(a)
	_host.hearth.sim.get_player(pa.sim_id).level = 25
	_stand_at_board(a)
	for slot in range(_host._board_slot_count() - 1):
		_place_board_entrance(slot)
	var opened: Array = _host.open_board_portal(a, VAULT, 100)
	assert_eq(int(opened[0]), 0)
	var portal := _host.hearth.sim.portal_by_id(int(opened[2]))
	_enter(a, portal)
	assert_true(_host._find_player(a).instance.is_dungeon())
	var rec: LobbyHost.PortalRecord = _host._record_for(_host.hearth, portal.id)
	assert_not_null(rec.instance, "entering created the dungeon")
	assert_true(_host._enter_hearth(_host._find_player(a)))
	_stand_at_board(a)
	assert_true(_host._find_player(a).instance.is_hearth())
	assert_not_null(rec.instance, "the dungeon is still up after the opener left")
	if rec.empty_since_tick < 0:
		rec.empty_since_tick = _host.tick
	# Advance past the empty grace period without expiring the entrance lifetime.
	_host.tick += LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS
	_host._teardown_empty_instances()
	assert_true(rec.closed, "the empty-instance cleanup closed the entrance")
	assert_eq(rec.instance, null)
	_host._prune_board_portals()
	assert_gte(rec.board_slot, 0, "the slot is still held before the entrance lifetime ends")
	assert_eq(_host._live_board_portal_count(), _host._board_slot_count() - 1, "a closed entrance does not count as live")
	var listed: Array = _listed_portals()
	assert_eq(listed.size(), _host._board_slot_count(), "the closed entrance stays in the list")
	var seen := false
	for entry in listed:
		if int(entry.get_portal_id()) == portal.id:
			seen = true
			assert_true(entry.get_closed())
	assert_true(seen)
	# A second player has no one-open cap of their own; the board is still full.
	var b := _host.add_local_player()
	_host.run_tick()
	_stand_at_board(b)
	var refused: Array = _host.open_board_portal(b, VAULT, 100)
	assert_eq(int(refused[0]), PB.ErrorCode.INSTANCE_FULL, "a new open is refused while the slot is still held")


func test_list_is_rate_limited() -> void:
	_host = _started()
	var r := _connect_remote()
	_stand_at_board(r.player_id)
	var list_msg = PB.ClientMessage.new()
	list_msg.new_list_board_portals()
	r.ws.send(list_msg.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.list != null))
	r.list = null
	r.ws.send(list_msg.to_bytes())
	for _i in range(SimConstants.TICK_HZ / 2 - 1):
		_host.run_tick()
		_drain(r)
	assert_null(r.list, "a second list inside the window is ignored")
	for _i in range(3):
		_host.run_tick()
		_drain(r)
	r.ws.send(list_msg.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.list != null), "a list is sent once the window has elapsed")


func test_board_list_carries_the_lobby_multiplier_range() -> void:
	_host = _started()
	var defaults = _board_list()
	assert_eq(defaults.get_m100_min(), 100)
	assert_eq(defaults.get_m100_max(), 100)
	var s := _host.settings()
	s.m100_min = 80
	s.m100_max = 120
	assert_eq(_host.apply_settings(s), OK)
	var listing = _board_list()
	assert_eq(listing.get_m100_min(), 80)
	assert_eq(listing.get_m100_max(), 120)
	assert_eq(listing.get_m100_min(), _host.settings().m100_min)
	assert_eq(listing.get_m100_max(), _host.settings().m100_max)
	assert_false(_host.is_m100_allowed(75), "below the lobby min")
	assert_true(_host.is_m100_allowed(80))
	assert_true(_host.is_m100_allowed(100))
	assert_true(_host.is_m100_allowed(120))
	assert_false(_host.is_m100_allowed(125), "above the lobby max")
	var a := _host.add_local_player()
	_host.run_tick()
	_stand_at_board(a)
	assert_eq(int(_host.open_board_portal(a, VAULT, 75)[0]), PB.ErrorCode.MULTIPLIER_NOT_ALLOWED)
	assert_eq(int(_host.open_board_portal(a, VAULT, 125)[0]), PB.ErrorCode.MULTIPLIER_NOT_ALLOWED)
	var ok: Array = _host.open_board_portal(a, VAULT, 80)
	assert_eq(int(ok[0]), 0, "the list min is accepted")
	assert_gt(int(ok[2]), 0)
