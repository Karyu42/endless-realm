extends GutTest
## Onboarding SE-3: the ONBOARD_* debug log. Off by default, debug builds
## only, host stdout only, and no identity in a line.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _new_host(wilds: bool = true) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.instance_seed = 5
	host.emitter_count = 0
	host.join_in_wilds = wilds
	return host


func _debug(host: LobbyHost) -> void:
	host.is_debug_build = func() -> bool: return true


func _logging_host(lines: Array[String], wilds: bool = true) -> LobbyHost:
	var host := _new_host(wilds)
	host.onboard_log = true
	_debug(host)
	host.onboard_log_sink = func(line: String) -> void: lines.append(line)
	assert_eq(host.start(), OK)
	return host


func _parse(line: String) -> Dictionary:
	var out := {}
	var parts: PackedStringArray = line.split(" ")
	out["_event"] = parts[0]
	for i in range(1, parts.size()):
		var eq: int = parts[i].find("=")
		if eq <= 0:
			continue
		out[parts[i].substr(0, eq)] = parts[i].substr(eq + 1)
	return out


func _slot_re() -> RegEx:
	var re := RegEx.new()
	re.compile("^s\\d+$")
	return re


func _assert_no_identity(line: String, forbidden_values: PackedStringArray = PackedStringArray()) -> void:
	var rec: Dictionary = _parse(line)
	var identity_keys := PackedStringArray([
		"id", "player_id", "player", "peer", "peer_id", "entity_id", "character_id",
		"account_id", "lobby_id", "token", "rejoin_token", "name", "player_name",
		"display_name", "address", "addr", "ip", "bind", "host", "join_code", "code"])
	for key in rec:
		if key == "_event":
			continue
		var k := String(key).to_lower()
		assert_false(k in identity_keys, "identity key %s in %s" % [key, line])
		assert_false(k.ends_with("_id"), "id key %s in %s" % [key, line])
	assert_true(rec.has("slot"), line)
	assert_not_null(_slot_re().search(String(rec["slot"])), "slot must match ^s\\d+$ in %s" % line)
	var lower := line.to_lower()
	for marker in ["token=", "player_id=", "peer=", "lobby_id=", "address=", "ip=", "name=", "player-", "127.0.0.1", "ws://"]:
		assert_false(marker in lower, "identity marker %s in %s" % [marker, line])
	for value in forbidden_values:
		if value == "" or value.length() < 2:
			continue
		assert_false(value in line, "identity value %s in %s" % [value, line])


func test_log_is_off_by_default_and_prints_nothing() -> void:
	_host = _new_host()
	assert_false(_host.onboard_log)
	var lines: Array[String] = []
	_host.onboard_log_sink = func(line: String) -> void: lines.append(line)
	assert_eq(_host.start(), OK)
	_host.add_local_player("thornguard")
	_host.run_tick()
	assert_eq(lines, [] as Array[String])


func test_flag_is_refused_in_a_release_export() -> void:
	_host = _new_host()
	_host.onboard_log = true
	_host.is_debug_build = func() -> bool: return false
	var lines: Array[String] = []
	_host.onboard_log_sink = func(line: String) -> void: lines.append(line)
	assert_eq(_host.start(), ERR_UNAVAILABLE)
	assert_eq(lines, [] as Array[String])
	assert_false(_host._onboard.enabled())


func test_flag_is_not_a_lobby_setting_and_settings_cannot_enable_it() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var s := _host.settings()
	for prop in s.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		assert_ne(String(prop["name"]), "onboard_log")
	assert_eq(_host.apply_settings(s), OK)
	assert_false(_host.onboard_log)
	assert_false(_host._onboard.enabled())


func test_start_line_has_slot_class_and_mode_only() -> void:
	var lines: Array[String] = []
	_host = _logging_host(lines)
	var id: int = _host.add_local_player("gleamwright")
	_host.run_tick()
	assert_eq(lines.size(), 1, str(lines))
	var rec: Dictionary = _parse(lines[0])
	assert_eq(rec["_event"], "ONBOARD_START")
	assert_eq(rec["slot"], "s0")
	assert_eq(rec["class"], "gleamwright")
	assert_eq(rec["mode"], "standard")
	assert_eq(rec["character_is_new"], "1")
	assert_true(String(rec["tick"]).is_valid_int())
	assert_eq(rec.keys().size(), 6, "exactly: event, tick, slot, character_is_new, class, mode")
	_assert_no_identity(lines[0], PackedStringArray([str(id), "player-%d" % id]))


func test_second_character_gets_the_next_slot_and_a_rejoin_is_not_new() -> void:
	var lines: Array[String] = []
	_host = _logging_host(lines)
	var a: int = _host.add_local_player("thornguard")
	var b: int = _host.add_local_player("driftrunner")
	_host.run_tick()
	assert_eq(lines.size(), 2)
	assert_eq(_parse(lines[0])["slot"], "s0")
	assert_eq(_parse(lines[1])["slot"], "s1")
	var token: String = _host.remove_local_player(a)
	_host.run_tick()
	assert_ne(_host.add_local_player("thornguard", token), -1)
	_host.run_tick()
	assert_eq(lines.size(), 3)
	var rejoin: Dictionary = _parse(lines[2])
	assert_eq(rejoin["slot"], "s0", "same character, same slot")
	assert_eq(rejoin["character_is_new"], "0")
	for line in lines:
		_assert_no_identity(line, PackedStringArray([str(a), str(b), token]))


func test_no_line_for_a_failed_grant() -> void:
	var lines: Array[String] = []
	_host = _logging_host(lines)
	_host.ledger.session.fault_hook = func(_stage: String) -> bool: return true
	_host.add_local_player("thornguard")
	_host.run_tick()
	assert_eq(lines, [] as Array[String], "nothing granted, nothing logged as a start")


func test_death_line_reports_the_fee_the_host_took() -> void:
	var lines: Array[String] = []
	_host = _logging_host(lines)
	var id: int = _host.add_local_player("thornguard")
	_host.run_tick()
	lines.clear()
	var profile: String = "player-%d" % id
	assert_true(_host.ledger.grant(profile, "STANDARD", HostLedger.GLINT, 7, "g7", true)["ok"])
	_host.sim.get_player(id).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1)
	assert_eq(lines.size(), 1, str(lines))
	var rec: Dictionary = _parse(lines[0])
	assert_eq(rec["_event"], "ONBOARD_DEATH")
	assert_eq(rec["slot"], "s0")
	assert_eq(rec["fee"], "0", "no fee is taken by the host yet, so none is reported")
	assert_eq(rec["banked_before"], "7")
	assert_eq(rec["lp"], "1")
	assert_eq(_host.ledger.balance(profile, "STANDARD", HostLedger.GLINT, true), 7, "the log never moves currency")
	_assert_no_identity(lines[0], PackedStringArray([str(id), profile]))
	# A second death event for the same body (none) adds no line.
	_host.run_tick()
	assert_eq(lines.size(), 1)


func test_other_line_types_are_whitelisted_and_carry_no_identity() -> void:
	var olog := OnboardLog.new()
	var lines: Array[String] = []
	olog.set_enabled(true, func(line: String) -> void: lines.append(line))
	var secret: int = 987654321
	olog.start(5, secret, "thornguard", "Hardcore", true)
	olog.beat(6, secret, "beat_6", "shown")
	olog.beat(6, secret, "beat_6", "freeform text")
	olog.milestone(7, secret, "kill", "burrmite")
	olog.milestone(7, secret, "kill", "Alice the Bold 10.0.0.1")
	olog.milestone(7, secret, "not_a_kind", "x")
	olog.death(8, secret, 20, 50, 3)
	olog.end(9, secret, "quit")
	olog.end(9, secret, "because")
	olog.start(1, secret, "Bob's class; token=abc", "standard", false)
	olog.start(1, secret, "thornguard", "FOO", true)
	assert_eq(lines.size(), 7, str(lines))
	assert_true(lines[0].begins_with("ONBOARD_START tick=5 slot=s0 character_is_new=1 class=thornguard mode=hardcore"))
	assert_true(lines[1].begins_with("ONBOARD_BEAT tick=6 slot=s0 beat=beat_6 event=shown"))
	assert_true(lines[2].ends_with("detail=burrmite"))
	assert_true(lines[3].ends_with("detail=none"), "free text is replaced")
	assert_eq(lines[4], "ONBOARD_DEATH tick=8 slot=s0 fee=20 banked_before=50 lp=3")
	assert_eq(lines[5], "ONBOARD_END tick=9 slot=s0 reason=quit")
	assert_true(lines[6].contains("class=unknown"), "a class that is not an id is not written")
	for line in lines:
		_assert_no_identity(line, PackedStringArray([str(secret), "Alice", "Bob", "10.0.0.1", "abc"]))


func test_log_is_never_sent_to_clients() -> void:
	var lines: Array[String] = []
	_host = _logging_host(lines, false)
	var ws := WebSocketPeer.new()
	assert_eq(ws.connect_to_url("ws://127.0.0.1:%d/ws" % _host.port), OK)
	var hello = PB.ClientMessage.new()
	hello.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	var sent := false
	var welcomed := false
	var texts: Array[String] = []
	for i in range(300):
		_host.run_tick()
		ws.poll()
		if not sent and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			ws.put_packet(hello.to_bytes())
			sent = true
		while ws.get_available_packet_count() > 0:
			var raw: PackedByteArray = ws.get_packet()
			texts.append(raw.get_string_from_utf8())
			var m = PB.ServerMessage.new()
			if m.from_bytes(raw) == PB.PB_ERR.NO_ERRORS and m.has_welcome():
				welcomed = true
		if welcomed and i > 60:
			break
		OS.delay_msec(5)
	assert_true(welcomed)
	assert_gte(lines.size(), 1, "the host logged the new character")
	assert_true(_parse(lines[0])["_event"] == "ONBOARD_START")
	for t in texts:
		assert_false("ONBOARD" in t, "no ONBOARD text reaches a client")
	var view := _host.world_view(_host.players[0].id)
	assert_not_null(view)
	for prop in view.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var val: Variant = view.get(prop["name"])
		if val is String:
			assert_false("ONBOARD" in String(val), String(prop["name"]))
	ws.close()
