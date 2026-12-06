extends GutTest
## Hearth fields on the wire: snapshot zone and town, per-viewer gate
## deadline, ChangeClass, and the Hearth display name in the instance list.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const OTHER_CLASS := "gleamwright"
const THIRD_CLASS := "driftrunner"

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


func _new_host(in_wilds: bool = false) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.join_in_wilds = in_wilds
	return host


func _started(in_wilds: bool = false) -> LobbyHost:
	var host := _new_host(in_wilds)
	assert_eq(host.start(), OK)
	return host


func _stand_on(psim: LocalSim, sim_id: int, gate_id: int) -> void:
	var gate := psim.portal_by_id(gate_id)
	var sp := psim.get_player(sim_id)
	sp.x = gate.x
	sp.y = gate.y


func _wait_gate_cooldown(p: LobbyHost.HostPlayer) -> void:
	while _host.tick < p.gate_ready_tick:
		_host.run_tick()


func _snapshot(inst: LobbyHost.HostInstance = null, owner_id: int = -1):
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(_host._encode_snapshot_for([], inst, owner_id)), PB.PB_ERR.NO_ERRORS)
	assert_true(msg.has_snapshot())
	return msg.get_snapshot()


class _Remote:
	extends RefCounted
	var ws := WebSocketPeer.new()
	var snap = null
	var list = null
	var error_code: int = -1
	var player_id: int = 0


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
		if m.has_snapshot():
			r.snap = m.get_snapshot()
		elif m.has_instance_list():
			r.list = m.get_instance_list()
		elif m.has_error():
			r.error_code = m.get_error().get_code()


func _pump(r: _Remote, pred: Callable) -> bool:
	for i in range(500):
		_host.run_tick()
		_drain(r)
		if pred.call():
			return true
		OS.delay_msec(5)
	return false


func _fresh_snapshot(r: _Remote):
	var t := _host.tick
	assert_true(_pump(r, func() -> bool: return r.snap != null and r.snap.get_tick() > t))
	return r.snap


func _send_change_class(r: _Remote, class_id: String) -> void:
	var m = PB.ClientMessage.new()
	m.new_change_class().set_class_id(class_id)
	r.ws.send(m.to_bytes())


func _open_portal() -> PortalSnapshot:
	var id := _host.sim.spawn_practice_portal("hollowmere_vault")
	var portal := _host.sim.portal_by_id(id)
	portal.x += 1.0
	portal.persistent = false
	return portal


func test_snapshot_zone_id_and_is_town_in_wilds_and_hearth() -> void:
	_host = _new_host()
	var a := _host.add_local_player()
	_host.run_tick()
	var p := _host._find_player(a)
	assert_true(p.instance.is_hearth(), "a fresh join lands in the Hearth")
	var hearth = _snapshot(_host.hearth, a)
	assert_eq(hearth.get_zone_id(), LocalSim.ZONE_HEARTH)
	assert_true(hearth.get_is_town())
	_stand_on(_host.hearth.sim, p.sim_id, _host._hearth_gate_id)
	_host.run_tick()
	assert_true(p.instance.is_overworld())
	var wilds = _snapshot(_host.instances[0], a)
	assert_eq(wilds.get_zone_id(), "wilds")
	assert_false(wilds.get_is_town())
	var empty_hearth = _snapshot(_host.hearth, a)
	assert_eq(empty_hearth.get_zone_id(), LocalSim.ZONE_HEARTH)
	assert_true(empty_hearth.get_is_town())


func test_dungeon_snapshot_uses_the_packed_dungeon_id() -> void:
	_host = _new_host(true)
	var portal := _open_portal()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.place_player(a, portal.x + 0.5, portal.y)
	_host.submit_local_input(a, InputIntent.from_raw(1, 0.0, 0.0, 0.0, false, true, 0, portal.id))
	_host.run_tick()
	var inst := _host._find_player(a).instance
	assert_true(inst.is_dungeon())
	var snap = _snapshot(inst, a)
	assert_eq(snap.get_zone_id(), inst.dungeon_id)
	assert_false(snap.get_is_town())


func test_gate_ready_tick_is_the_viewers_own_deadline() -> void:
	_host = _new_host(true)
	var a := _host.add_local_player()
	var b := _host.add_local_player()
	_host.run_tick()
	assert_eq(_snapshot(_host.instances[0], a).get_gate_ready_tick(), 0)
	assert_eq(_snapshot(_host.instances[0], b).get_gate_ready_tick(), 0)
	var pa := _host._find_player(a)
	_stand_on(_host.sim, a, _host._wilds_gate_id)
	_host.run_tick()
	assert_eq(pa.instance, _host.hearth)
	var deadline: int = pa.gate_ready_tick
	assert_gt(deadline, _host.tick, "deadline is in the future")
	assert_eq(_snapshot(_host.hearth, a).get_gate_ready_tick(), deadline)
	assert_eq(_snapshot(_host.hearth, b).get_gate_ready_tick(), 0, "b is not in the Hearth")
	assert_eq(_snapshot(_host.instances[0], b).get_gate_ready_tick(), 0, "b did not cross")
	assert_eq(_snapshot(_host.hearth, -1).get_gate_ready_tick(), 0, "no viewer")
	_wait_gate_cooldown(pa)
	assert_eq(_snapshot(_host.hearth, a).get_gate_ready_tick(), 0, "0 after the deadline")


func test_remote_snapshot_carries_zone_and_own_gate_deadline() -> void:
	_host = _started()
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_hearth())
	var hearth = _fresh_snapshot(r)
	assert_eq(hearth.get_zone_id(), LocalSim.ZONE_HEARTH)
	assert_true(hearth.get_is_town())
	assert_eq(hearth.get_gate_ready_tick(), 0)
	_stand_on(_host.hearth.sim, p.sim_id, _host._hearth_gate_id)
	assert_true(_pump(r, func() -> bool: return p.instance.is_overworld()))
	var wilds = _fresh_snapshot(r)
	assert_eq(wilds.get_zone_id(), "wilds")
	assert_false(wilds.get_is_town())
	assert_eq(wilds.get_gate_ready_tick(), p.gate_ready_tick)
	assert_gt(wilds.get_gate_ready_tick(), 0)


func test_change_class_accepted_in_the_hearth_without_a_refill() -> void:
	_host = _new_host()
	var a := _host.add_local_player()
	_host.run_tick()
	var p := _host._find_player(a)
	assert_true(p.instance.is_hearth())
	var sim: LocalSim = _host.hearth.sim
	var body := sim.get_player(p.sim_id)
	body.hp = 40
	sim.set_focus(p.sim_id, 20.0)
	sim.set_ability_cooldown_ticks(p.sim_id, 7)
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	var c := LobbyHost.HostConn.new()
	c.player = p
	_host._on_change_class(c, OTHER_CLASS)
	body = sim.get_player(p.sim_id)
	assert_eq(body.class_id, OTHER_CLASS)
	assert_eq(p.class_id, OTHER_CLASS, "host class record follows the sim")
	assert_eq(body.hp, 40, "HP is kept when it is already under the new max")
	assert_eq(sim.focus(p.sim_id), 0.0)
	assert_eq(sim.ability_cooldown_ticks(p.sim_id), sim.world_view(p.sim_id).ability_cooldown_max)


func test_change_class_refused_in_the_wilds_and_dungeon() -> void:
	_host = _started(true)
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_overworld())
	_send_change_class(r, OTHER_CLASS)
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED))
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	assert_eq(_host.sim.get_player(p.sim_id).class_id, LobbyHost.DEFAULT_CLASS_ID)
	var portal := _open_portal()
	_host._sync_portal_records()
	_host.sim.place_player(p.sim_id, portal.x + 0.5, portal.y)
	_host._sync_position(p, _host.sim, p.sim_id)
	r.error_code = -1
	var enter = PB.ClientMessage.new()
	var f = enter.new_input()
	f.set_seq(1)
	f.set_interact_target_id(portal.id)
	r.ws.send(enter.to_bytes())
	assert_true(_pump(r, func() -> bool: return p.instance.is_dungeon()), "remote entered the dungeon")
	# The Wilds refusal already used this peer's ChangeClass window.
	for i in range(SimConstants.TICK_HZ / 2 + 1):
		_host.run_tick()
		_drain(r)
	r.error_code = -1
	_send_change_class(r, OTHER_CLASS)
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED), "dungeon ChangeClass is refused")
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	assert_eq(p.instance.sim.get_player(p.sim_id).class_id, LobbyHost.DEFAULT_CLASS_ID)


func test_change_class_refuses_an_empty_class_id() -> void:
	_host = _started()
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_hearth())
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	_send_change_class(r, "")
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED))
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	assert_eq(_host.hearth.sim.get_player(p.sim_id).class_id, LobbyHost.DEFAULT_CLASS_ID)


func test_change_class_refuses_an_unknown_class_id() -> void:
	_host = _started()
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_hearth())
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	_send_change_class(r, "no-such-class")
	assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED))
	assert_push_error("DataCatalog: unknown id no-such-class")
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	assert_eq(_host.hearth.sim.get_player(p.sim_id).class_id, LobbyHost.DEFAULT_CLASS_ID)


func test_change_class_accepted_over_the_wire_in_the_hearth() -> void:
	_host = _started()
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_hearth())
	_send_change_class(r, OTHER_CLASS)
	assert_true(_pump(r, func() -> bool: return p.class_id == OTHER_CLASS))
	assert_eq(_host.hearth.sim.get_player(p.sim_id).class_id, OTHER_CLASS)
	assert_ne(r.error_code, PB.ErrorCode.COMMAND_NOT_ALLOWED)


func test_change_class_repeats_are_ignored_until_the_window_passes() -> void:
	_host = _started()
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_hearth())
	_send_change_class(r, OTHER_CLASS)
	assert_true(_pump(r, func() -> bool: return p.class_id == OTHER_CLASS))
	_send_change_class(r, THIRD_CLASS)
	# A couple of ticks is inside the half-second window.
	for i in range(3):
		_host.run_tick()
		_drain(r)
	assert_eq(p.class_id, OTHER_CLASS, "repeat in the window is ignored")
	for i in range(SimConstants.TICK_HZ / 2 + 1):
		_host.run_tick()
		_drain(r)
	_send_change_class(r, THIRD_CLASS)
	assert_true(_pump(r, func() -> bool: return p.class_id == THIRD_CLASS))


func test_instance_list_display_name_is_the_hearth_only() -> void:
	_host = _new_host(true)
	var a := _host.add_local_player()
	_host.run_tick()
	var portal := _open_portal()
	_host.sim.place_player(a, portal.x + 0.5, portal.y)
	_host.submit_local_input(a, InputIntent.from_raw(1, 0.0, 0.0, 0.0, false, true, 0, portal.id))
	_host.run_tick()
	var dungeon := _host._find_player(a).instance
	assert_true(dungeon.is_dungeon())
	var lst = PB.ServerMessage.new()
	lst.from_bytes(_host._encode_instance_list(_host._find_player(a)))
	var seen_hearth := false
	var seen_wilds := false
	var seen_dungeon := false
	for info in lst.get_instance_list().get_instances():
		if info.get_instance() == _host.hearth.index:
			seen_hearth = true
			assert_eq(info.get_display_name(), "The Hearth")
		elif info.get_instance() == _host.instances[0].index:
			seen_wilds = true
			assert_eq(info.get_display_name(), "")
			assert_true(info.get_is_default())
		elif info.get_instance() == dungeon.index:
			seen_dungeon = true
			assert_eq(info.get_display_name(), "")
	assert_true(seen_hearth and seen_wilds and seen_dungeon)


func test_snapshot_own_position_matches_the_viewer_body() -> void:
	_host = _new_host()
	var a := _host.add_local_player()
	var b := _host.add_local_player()
	_host.run_tick()
	var pa := _host._find_player(a)
	var pb := _host._find_player(b)
	assert_true(pa.instance.is_hearth())
	var body_a := _host.hearth.sim.get_player(pa.sim_id)
	var body_b := _host.hearth.sim.get_player(pb.sim_id)
	body_a.x = 6.25
	body_a.y = 11.5
	body_b.x = 3.0
	body_b.y = 9.75
	var snap_a = _snapshot(_host.hearth, a)
	assert_true(snap_a.has_own_position())
	assert_almost_eq(snap_a.get_own_position().get_x(), body_a.x, 1e-5)
	assert_almost_eq(snap_a.get_own_position().get_y(), body_a.y, 1e-5)
	var snap_b = _snapshot(_host.hearth, b)
	assert_true(snap_b.has_own_position())
	assert_almost_eq(snap_b.get_own_position().get_x(), body_b.x, 1e-5)
	assert_almost_eq(snap_b.get_own_position().get_y(), body_b.y, 1e-5)
	assert_false(is_equal_approx(snap_a.get_own_position().get_x(), snap_b.get_own_position().get_x()),
			"each viewer sees their own position")
	body_a.x = 2.0
	body_a.y = 14.0
	var moved = _snapshot(_host.hearth, a)
	assert_almost_eq(moved.get_own_position().get_x(), 2.0, 1e-5)
	assert_almost_eq(moved.get_own_position().get_y(), 14.0, 1e-5)
	var no_viewer = _snapshot(_host.hearth, -1)
	assert_false(no_viewer.has_own_position(), "no viewer")
	var other_inst = _snapshot(_host.instances[0], a)
	assert_false(other_inst.has_own_position(), "the viewer has no body in the Wilds")


func test_snapshot_own_position_unset_when_unplaced() -> void:
	_host = _new_host(true)
	var portal := _open_portal()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.place_player(a, portal.x + 0.5, portal.y)
	_host.submit_local_input(a, InputIntent.from_raw(1, 0.0, 0.0, 0.0, false, true, 0, portal.id))
	_host.run_tick()
	var p := _host._find_player(a)
	var inst := p.instance
	assert_true(inst.is_dungeon())
	assert_true(_snapshot(inst, a).has_own_position())
	inst.sim.get_player(p.sim_id).hp = 0
	_host.run_tick()
	assert_true(_host.expire_instance_for_test(inst.index))
	_host.run_tick()
	assert_true(_host._find_player(a).is_unplaced(), "the dead character has no body")
	assert_false(_snapshot(_host.hearth, a).has_own_position())
	assert_false(_snapshot(_host.instances[0], a).has_own_position())
