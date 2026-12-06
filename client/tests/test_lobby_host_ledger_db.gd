extends GutTest
## --ledger-db on the lobby host: a trusted file backs the persistent ledger, a
## file that is missing or damaged leaves the host up with every ledger command
## refused, and a second host on the same file does not start.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const M: String = HostLedger.MODE_STANDARD

var _dir: String = ""
var _hosts: Array[LobbyHost] = []


func before_each() -> void:
	_dir = ProjectSettings.globalize_path("user://ledger_host_tests/%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)


func after_each() -> void:
	for h in _hosts:
		h.stop()
	_hosts.clear()
	for f in DirAccess.get_files_at(_dir):
		DirAccess.remove_absolute(_dir.path_join(f))
	DirAccess.remove_absolute(_dir)


func _expect_sql_errors(at_least: int = 1) -> void:
	var n: int = 0
	for e in get_errors():
		if e.is_engine_error() and e.contains_text("SQL error"):
			e.handled = true
			n += 1
	assert_gte(n, at_least, "the failed statements were reported")


func _host(db: String, create: bool = false) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.instance_seed = 11
	host.emitter_count = 0
	host.ledger_db_path = db
	host.ledger_db_create = create
	_hosts.append(host)
	return host


func _pump(host: LobbyHost, ws: WebSocketPeer, pred: Callable) -> bool:
	for i in range(500):
		host.run_tick()
		ws.poll()
		if pred.call():
			return true
		OS.delay_msec(10)
	return false


func _connect(host: LobbyHost) -> Dictionary:
	var ws := WebSocketPeer.new()
	assert_eq(ws.connect_to_url("ws://127.0.0.1:%d/ws" % host.port), OK)
	assert_true(_pump(host, ws, func() -> bool: return ws.get_ready_state() == WebSocketPeer.STATE_OPEN), "client connects")
	var hello = PB.ClientMessage.new()
	hello.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	ws.put_packet(hello.to_bytes())
	var got: Array = []
	assert_true(_pump(host, ws, func() -> bool:
		while ws.get_available_packet_count() > 0:
			var m = PB.ServerMessage.new()
			assert_eq(m.from_bytes(ws.get_packet()), PB.PB_ERR.NO_ERRORS)
			got.append(m)
		return got.size() >= 1 and got[0].has_welcome()
	), "welcome arrives")
	return {"ws": ws, "pid": got[0].get_welcome().get_player_id()}


func _tier_up(host: LobbyHost, request_id: int) -> int:
	var c: Dictionary = _connect(host)
	var ws: WebSocketPeer = c["ws"]
	var profile: String = "player-%d" % int(c["pid"])
	assert_true(host.ledger.grant(profile, M, HostLedger.DUST, 1000, "fd", true)["ok"])
	assert_true(host.ledger.grant(profile, M, HostLedger.GLINT, 1000, "fg", true)["ok"])
	assert_eq(host.ledger.register_item("i1", profile, M, "weapon", "thorn", 0, true), LedgerStore.OK)
	var msg = PB.ClientMessage.new()
	var t = msg.new_tier_up()
	t.set_item_uid("i1")
	t.set_steps(1)
	t.set_request_id(request_id)
	ws.put_packet(msg.to_bytes())
	var code: Array = [-1]
	assert_true(_pump(host, ws, func() -> bool:
		while ws.get_available_packet_count() > 0:
			var m = PB.ServerMessage.new()
			if m.from_bytes(ws.get_packet()) != PB.PB_ERR.NO_ERRORS:
				continue
			if m.has_ledger_result() and int(m.get_ledger_result().get_request_id()) == request_id:
				code[0] = int(m.get_ledger_result().get_code())
				return true
		return false
	), "ledger result arrives")
	return int(code[0])


func test_without_a_ledger_db_the_ledger_is_in_memory_and_available() -> void:
	var host := _host("")
	assert_eq(host.start(), OK)
	assert_true(host.ledger.available())
	assert_eq(_tier_up(host, 1), PB.LedgerCode.LEDGER_OK)


func test_a_created_database_backs_the_ledger() -> void:
	var db: String = _dir.path_join("l.db")
	var host := _host(db, true)
	assert_eq(host.start(), OK)
	assert_true(FileAccess.file_exists(db))
	assert_true(host.ledger.available())
	assert_eq(_tier_up(host, 2), PB.LedgerCode.LEDGER_OK)


func test_a_missing_database_without_create_leaves_commands_refused() -> void:
	var db: String = _dir.path_join("absent.db")
	var host := _host(db, false)
	assert_eq(host.start(), OK, "the host still runs")
	assert_false(host.ledger.available())
	assert_eq(_tier_up(host, 3), PB.LedgerCode.LEDGER_FAULT)
	assert_false(FileAccess.file_exists(db), "no silent creation")


func test_a_damaged_database_leaves_commands_refused_and_is_not_reset() -> void:
	var db: String = _dir.path_join("bad.db")
	var f := FileAccess.open(db, FileAccess.WRITE)
	f.store_string("this is not a database " + "x".repeat(4000))
	f.close()
	var before: String = FileAccess.get_sha256(db)
	var host := _host(db, true)
	assert_eq(host.start(), OK)
	_expect_sql_errors()
	assert_false(host.ledger.available())
	assert_eq(_tier_up(host, 4), PB.LedgerCode.LEDGER_FAULT)
	assert_eq(FileAccess.get_sha256(db), before, "the file is untouched")
	host.stop()
	assert_eq(FileAccess.get_sha256(db), before, "still untouched after stop")


func test_a_second_host_on_the_same_database_does_not_start() -> void:
	var db: String = _dir.path_join("shared.db")
	var first := _host(db, true)
	assert_eq(first.start(), OK)
	var second := _host(db, false)
	assert_eq(second.start(), ERR_ALREADY_IN_USE)
	_expect_sql_errors()
	assert_eq(_tier_up(first, 5), PB.LedgerCode.LEDGER_OK, "the first host is not disturbed")
	first.stop()
	var third := _host(db, false)
	assert_eq(third.start(), OK, "the lock is released when the first host stops")
	assert_true(third.ledger.available())
