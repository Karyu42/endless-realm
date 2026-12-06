extends GutTest
## The host and the sim refuse classes that are not enabled. A missing
## enabled flag still counts as enabled. Covers join, ChangeClass, rejoin
## and pending-respawn restore, and the sim apply path.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const DISABLED_IDS := ["spindlewright", "kilnsworn"]
const STUB_ID := "stub_disabled"
const STUB_MISSING_ID := "stub_missing_enabled"

var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _new_host(in_wilds: bool = true) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.join_in_wilds = in_wilds
	return host


func _started() -> LobbyHost:
	var host := _new_host(false)
	assert_eq(host.start(), OK)
	return host


func _new_sim(catalog: DataCatalog = null) -> LocalSim:
	var cat := catalog if catalog != null else DataCatalog.load_default()
	return LocalSim.new(SimConfig.new(), 5.0, 5.0, cat)


func _hearth_body(id: int) -> SimPlayerState:
	var p := _host._find_player(id)
	if p == null or p.instance != _host.hearth:
		return null
	return _host.hearth.sim.get_player(p.sim_id)


func _kill(id: int) -> void:
	_host.sim.get_player(id).hp = 0
	_host.run_tick()


func _end_lingers() -> void:
	for i in range(LobbyHost.LINGER_TICKS + 1):
		_host.run_tick()


func _add_stub(cat: DataCatalog, id: String, enabled_set: bool, enabled_value: bool = false) -> void:
	var d := {"id": id, "name": "Stub %s" % id, "base_hp": 199, "base_ward": 1.0,
			"stride": 4.5, "tempo": 2.0, "focus": 100, "focus_regen": 5.0}
	if enabled_set:
		d["enabled"] = enabled_value
	cat.classes[id] = ClassDef.from_json(d)


func _func_body(src: String, name: String) -> String:
	var start := src.find("func %s" % name)
	assert_ne(start, -1, "missing func %s" % name)
	var nxt := src.find("\nfunc ", start + 1)
	if nxt < 0:
		return src.substr(start)
	return src.substr(start, nxt - start)


class _Remote:
	extends RefCounted
	var ws := WebSocketPeer.new()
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
	return r


func _drain(r: _Remote) -> void:
	r.ws.poll()
	while r.ws.get_available_packet_count() > 0:
		var m = PB.ServerMessage.new()
		if m.from_bytes(r.ws.get_packet()) != PB.PB_ERR.NO_ERRORS:
			continue
		if m.has_error():
			r.error_code = m.get_error().get_code()


func _pump(r: _Remote, pred: Callable) -> bool:
	for i in range(500):
		_host.run_tick()
		_drain(r)
		if pred.call():
			return true
		OS.delay_msec(5)
	return false


func _send_change_class(r: _Remote, class_id: String) -> void:
	var m = PB.ClientMessage.new()
	m.new_change_class().set_class_id(class_id)
	r.ws.send(m.to_bytes())


func _seated_class(id: int) -> String:
	var p := _host._find_player(id)
	assert_not_null(p, "expected a seated player")
	assert_false(p.is_unplaced(), "an unplaced character has no sim body")
	assert_not_null(p.instance, "expected a seated instance")
	var body: SimPlayerState = p.instance.sim.get_player(p.sim_id)
	assert_not_null(body, "expected a sim body")
	assert_eq(p.class_id, body.class_id, "host class record follows the sim")
	return body.class_id


# --- catalog helper --------------------------------------------------------

func test_class_is_enabled_treats_a_missing_flag_as_enabled() -> void:
	var cat := DataCatalog.load_default()
	assert_true(cat.class_is_enabled("thornguard"))
	assert_true(cat.class_is_enabled("gleamwright"))
	assert_true(cat.class_is_enabled("driftrunner"))
	for id in DISABLED_IDS:
		assert_false(cat.class_is_enabled(id), id)
	assert_false(cat.class_is_enabled(""))
	assert_false(cat.class_is_enabled("no-such-class"))
	assert_true(DataCatalog.class_def_is_enabled(ClassDef.from_json({"id": "x", "name": "X"})))
	assert_true(DataCatalog.class_def_is_enabled(ClassDef.new()))
	assert_true(DataCatalog.class_def_is_enabled(ClassDef.from_json({"id": "y", "enabled": true})))
	assert_false(DataCatalog.class_def_is_enabled(ClassDef.from_json({"id": "z", "enabled": false})))
	assert_false(DataCatalog.class_def_is_enabled(null))


# --- mutation: the shared check must be the one the host and sim use ------

func test_host_and_sim_gates_use_the_shared_enabled_check() -> void:
	# If the enabled check is removed from the shared helper, or the host
	# and sim go back to an existence-only check, these assertions fail.
	var cat_src := FileAccess.get_file_as_string("res://src/data/data_catalog.gd")
	assert_false(cat_src.is_empty(), "could not read DataCatalog")
	var helper := _func_body(cat_src, "class_is_enabled")
	assert_true(helper.contains("class_def_is_enabled"), "class_is_enabled must use the shared flag helper")
	var flag := _func_body(cat_src, "class_def_is_enabled")
	assert_true(flag.contains("enabled"), "class_def_is_enabled must read the enabled flag")
	assert_true(flag.contains("value == null") or flag.contains("== null"),
			"a missing enabled flag must count as enabled")
	var host_fn := _func_body(FileAccess.get_file_as_string("res://src/net/host/lobby_host.gd"), "_catalog_has_class")
	assert_true(host_fn.contains("class_is_enabled"),
			"LobbyHost._catalog_has_class must use the shared enabled check")
	assert_false(host_fn.contains("class_def(") and not host_fn.contains("class_is_enabled"),
			"LobbyHost._catalog_has_class must not be existence-only")
	var sim_fn := _func_body(FileAccess.get_file_as_string("res://src/session/local_sim.gd"), "_reject_class_apply")
	assert_true(sim_fn.contains("class_is_enabled"),
			"LocalSim._reject_class_apply must use the shared enabled check")


# --- join ------------------------------------------------------------------

func test_player_1_join_with_a_disabled_class_gets_the_default() -> void:
	for id in DISABLED_IDS:
		_host = _new_host()
		assert_eq(_host.add_local_player(id), 1, id)
		assert_eq(_host.sim.get_player(1).class_id, LobbyHost.DEFAULT_CLASS_ID, id)
		assert_eq(_host._find_player(1).class_id, LobbyHost.DEFAULT_CLASS_ID, id)
		_host.stop()
		_host = null
	_host = _new_host()
	_add_stub(_host.catalog, STUB_ID, true, false)
	assert_eq(_host.add_local_player(STUB_ID), 1)
	assert_eq(_host.sim.get_player(1).class_id, LobbyHost.DEFAULT_CLASS_ID)
	assert_ne(_host.sim.get_player(1).hp, 199, "stub stats must not apply")


func test_later_join_with_a_disabled_class_is_refused() -> void:
	_host = _new_host()
	var first := _host.add_local_player()
	_host.run_tick()
	var seats := _host.players.size()
	var issued := _host.issued_player_id_count()
	_add_stub(_host.catalog, STUB_ID, true, false)
	for id in DISABLED_IDS + [STUB_ID]:
		assert_eq(_host.add_local_player(id), -1, id)
		assert_null(_host._add_player(id), id)
		assert_null(_host._add_player({"class_id": id}), id)
	assert_eq(_host.players.size(), seats, "no seat")
	assert_eq(_host.issued_player_id_count(), issued, "no issued id")
	assert_eq(_host.sim.get_player(first).class_id, LobbyHost.DEFAULT_CLASS_ID)
	var ok := _host.add_local_player("gleamwright")
	assert_gt(ok, 0)
	_host.run_tick()
	assert_eq(_host.sim.get_player(ok).class_id, "gleamwright")


func test_join_with_a_class_missing_the_flag_is_accepted() -> void:
	_host = _new_host()
	_host.add_local_player()
	_host.run_tick()
	_add_stub(_host.catalog, STUB_MISSING_ID, false)
	assert_true(_host.catalog.class_is_enabled(STUB_MISSING_ID))
	var id := _host.add_local_player(STUB_MISSING_ID)
	assert_gt(id, 0)
	_host.run_tick()
	assert_eq(_host.sim.get_player(id).class_id, STUB_MISSING_ID)


# --- ChangeClass -----------------------------------------------------------

func test_change_class_refuses_a_disabled_class() -> void:
	_host = _started()
	_add_stub(_host.catalog, STUB_ID, true, false)
	var r := _connect_remote()
	var p := _host._find_player(r.player_id)
	assert_true(p.instance.is_hearth())
	var before := p.class_id
	assert_eq(before, LobbyHost.DEFAULT_CLASS_ID)
	for id in DISABLED_IDS + [STUB_ID]:
		r.error_code = -1
		_send_change_class(r, id)
		assert_true(_pump(r, func() -> bool: return r.error_code == PB.ErrorCode.COMMAND_NOT_ALLOWED), id)
		assert_eq(p.class_id, before, id)
		assert_eq(_host.hearth.sim.get_player(p.sim_id).class_id, before, id)
		for i in range(SimConstants.TICK_HZ / 2 + 1):
			_host.run_tick()
			_drain(r)
	_send_change_class(r, "gleamwright")
	assert_true(_pump(r, func() -> bool: return p.class_id == "gleamwright"))
	assert_eq(_host.hearth.sim.get_player(p.sim_id).class_id, "gleamwright")
	r.ws.close()


# --- rejoin / pending-respawn restore --------------------------------------

func test_rejoin_of_a_stored_disabled_class_falls_back() -> void:
	for id in DISABLED_IDS + [STUB_ID]:
		_host = _new_host()
		_add_stub(_host.catalog, STUB_ID, true, false)
		_host.add_local_player()
		var b := _host.add_local_player("thornguard")
		_host.run_tick()
		var token := _host.remove_local_player(b)
		_end_lingers()
		var key := "local:" + token
		assert_true(_host._ability_stash.has(key), id)
		_host._ability_stash[key]["class_id"] = id
		var back := _host.add_local_player(null, token)
		assert_gt(back, 0, id)
		_host.run_tick()
		assert_eq(_seated_class(back), LobbyHost.DEFAULT_CLASS_ID, id)
		_host.stop()
		_host = null


func test_pending_respawn_restore_of_a_disabled_class_falls_back() -> void:
	for id in DISABLED_IDS + [STUB_ID]:
		_host = _new_host()
		_add_stub(_host.catalog, STUB_ID, true, false)
		_host.add_local_player()
		var b := _host.add_local_player("thornguard")
		_host.run_tick()
		_kill(b)
		var deadline := _host._find_player(b).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
		var token := _host.remove_local_player(b)
		var key := "local:" + token
		assert_true(_host._pending_respawns.has(key), id)
		for i in range(LobbyHost.MAX_ABILITY_STASH + 4):
			_host._stash_ability("flood-%d" % i, {"id": 100000 + i, "cooldown": 0, "focus": 0.0,
					"left_tick": 0, "progression": {}, "class_id": "", "hp": -1})
		assert_false(_host._ability_stash.has(key), id)
		assert_true(_host._pending_respawns.has(key), id)
		_host._pending_respawns[key]["class_id"] = id
		var back := _host.add_local_player(null, token)
		assert_gt(back, 0, id)
		_host.run_tick()
		# Mid-wait rejoin is unplaced until the original deadline; the
		# stored class that is not enabled is not applied.
		var waiting := _host._find_player(back)
		assert_not_null(waiting, "expected a waiting player")
		assert_true(waiting.is_unplaced(), id)
		assert_eq(waiting.class_id, LobbyHost.DEFAULT_CLASS_ID, id)
		assert_ne(waiting.class_id, id, id)
		while _host.tick < deadline:
			_host.run_tick()
		assert_eq(_seated_class(back), LobbyHost.DEFAULT_CLASS_ID, id)
		assert_ne(_seated_class(back), id, id)
		_host.stop()
		_host = null


# --- sim apply -------------------------------------------------------------

func test_sim_refuses_to_apply_a_disabled_class() -> void:
	var cat := DataCatalog.load_default()
	_add_stub(cat, STUB_ID, true, false)
	_add_stub(cat, STUB_MISSING_ID, false)
	var sim := _new_sim(cat)
	var pid: int = sim.alloc_player_id()
	var next_id: int = sim._next_id
	for id in DISABLED_IDS + [STUB_ID]:
		assert_false(sim.add_player(pid, id), id)
		assert_eq(sim.get_player(pid), null, id)
		assert_false(sim._pending_adds.has(pid), id)
	assert_eq(sim._next_id, next_id)
	assert_true(sim.add_player(pid, "thornguard"))
	sim.step()
	assert_eq(sim.get_player(pid).class_id, "thornguard")
	sim.configure_zone(LocalSim.ZONE_HEARTH)
	for id in DISABLED_IDS + [STUB_ID]:
		assert_false(sim.class_change_allowed(pid, id), id)
		assert_false(sim.apply_class_change_arrival(pid, id), id)
		sim.set_player_class_for(pid, id)
		assert_eq(sim.get_player(pid).class_id, "thornguard", id)
	assert_true(sim.apply_class_change_arrival(pid, "gleamwright"))
	assert_eq(sim.get_player(pid).class_id, "gleamwright")
	var other: int = sim.alloc_player_id()
	assert_true(sim.add_player(other, STUB_MISSING_ID))
	sim.step()
	assert_eq(sim.get_player(other).class_id, STUB_MISSING_ID)
