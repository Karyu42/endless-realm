extends GutTest
## Host --warden-log flag, wired to LocalSim.set_warden_log.

var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _new_host() -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	return host


func _enable_debug(host: LobbyHost) -> void:
	host.is_debug_build = func() -> bool: return true


## Stand inside Warden's Sanctum on the official vault layout. The 6-room
## pack spawns the boss here, not in Wick Kennels.
func _sanctum_stand(dy: float = 0.0) -> Vector2:
	var def: DungeonDef = DataCatalog.load_default().dungeon("hollowmere_vault")
	var room := {}
	if def != null:
		for r in def.rooms:
			if String(r.get("id", "")) == "warden_sanctum":
				room = r
				break
	var origin: Array = room.get("origin", [0.0, 0.0])
	var size: Array = room.get("size", [0.0, 0.0])
	var cx := float(origin[0]) + float(size[0]) * 0.5
	return Vector2(cx - 6.0, 6.0 + dy)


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


func _assert_slot_token(slot: String, line: String) -> void:
	assert_not_null(_slot_re().search(slot), "slot %s must match ^s\\d+$ in %s" % [slot, line])


func _assert_no_identity(line: String, forbidden_values: PackedStringArray = PackedStringArray()) -> void:
	var rec: Dictionary = _parse(line)
	var identity_keys := PackedStringArray([
		"id", "player_id", "player", "peer", "peer_id", "attacker_id",
		"entity_id", "source_id", "character_id", "account_id", "target_id",
		"enemy_id", "lobby_id", "token", "rejoin_token", "name", "player_name",
		"display_name", "address", "addr", "ip", "bind", "host",
	])
	for key in rec:
		if key == "_event":
			continue
		var k := String(key).to_lower()
		assert_false(k in identity_keys, "identity key %s in %s" % [key, line])
		assert_false(k.ends_with("_id") and k != "damage_key", "id key %s in %s" % [key, line])
	if rec.has("slot"):
		_assert_slot_token(String(rec["slot"]), line)
	if rec.has("slots"):
		for entry in String(rec["slots"]).split(",", false):
			var slot := entry.get_slice(":", 0)
			_assert_slot_token(slot, line)
	var lower := line.to_lower()
	for token in ["token=", "player_id=", "peer=", "lobby_id=", "address=", "ip="]:
		assert_false(token in lower, "identity marker %s in %s" % [token, line])
	for value in forbidden_values:
		if value == "" or value == "0":
			continue
		assert_false(value in line, "identity value %s in %s" % [value, line])


func test_warden_log_is_off_by_default_and_not_client_controlled() -> void:
	_host = _new_host()
	assert_false(_host.warden_log)
	assert_eq(_host.start(), OK)
	assert_false(_host.sim.warden_log_enabled())
	assert_false(_host.hearth.sim.warden_log_enabled())
	var s := _host.settings()
	for prop in s.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		assert_ne(String(prop["name"]), "warden_log")
	var other := _new_host()
	assert_false(other.warden_log)
	assert_eq(other.apply_settings(s), OK)
	assert_false(other.warden_log)
	other.stop()


func test_warden_log_is_refused_when_not_a_debug_build() -> void:
	_host = _new_host()
	_host.warden_log = true
	_host.is_debug_build = func() -> bool: return false
	assert_eq(_host.start(), ERR_UNAVAILABLE)
	assert_false(_host.sim.warden_log_enabled())
	assert_false(_host.hearth.sim.warden_log_enabled())


func test_warden_log_enables_the_sim_api_and_is_not_sent_to_clients() -> void:
	_host = _new_host()
	_host.warden_log = true
	_enable_debug(_host)
	var lines: Array[String] = []
	_host.warden_log_sink = func(line: String) -> void: lines.append(line)
	assert_eq(_host.start(), OK)
	assert_true(_host.sim.warden_log_enabled())
	assert_true(_host.hearth.sim.warden_log_enabled())
	var id := _host.add_local_player("thornguard")
	_host.run_tick()
	assert_eq(lines, [] as Array[String], "no fight yet, so no lines")
	var view := _host.world_view(id)
	assert_not_null(view)
	for prop in view.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var val: Variant = view.get(prop["name"])
		if val is String:
			assert_false("WARDEN_" in String(val), String(prop["name"]))


func test_warden_log_lines_from_the_sim_and_collapse_notify() -> void:
	_host = _new_host()
	_host.warden_log = true
	_enable_debug(_host)
	var lines: Array[String] = []
	_host.warden_log_sink = func(line: String) -> void: lines.append(line)
	assert_eq(_host.start(), OK)
	_host._create_loadtest_instance(0)
	var inst: LobbyHost.HostInstance = _host._instance_by_portal["loadtest:0"]
	assert_not_null(inst)
	assert_true(inst.sim.warden_log_enabled(), "new dungeon sims get the sink")
	var dest_id: int = inst.sim.alloc_player_id()
	var stand := _sanctum_stand()
	assert_true(inst.sim.add_player(dest_id, {"class_id": "thornguard", "x": stand.x, "y": stand.y}))
	inst.sim.step()
	var warden_id := 0
	for e in inst.sim.snapshot().enemies:
		if e.def_id == "tallow_warden":
			warden_id = e.id
			break
	assert_gt(warden_id, 0)
	inst.sim.hurt_enemy(warden_id, 200, dest_id)
	inst.sim.step()
	var start_lines: Array = []
	for line in lines:
		if String(line).begins_with("WARDEN_FIGHT_START"):
			start_lines.append(line)
	assert_eq(start_lines.size(), 1, "seal emits a fight-start line")
	var rec: Dictionary = _parse(String(start_lines[0]))
	assert_true(rec.has("slots"), start_lines[0])
	assert_true(String(rec["slots"]).begins_with("s0:"), rec["slots"])
	var record := LobbyHost.PortalRecord.new()
	record.source = _host.instances[0]
	record.portal_id = 1
	record.instance = inst
	record.persistent = false
	record.instance_id = inst.index
	_host._portal_records["test-collapse"] = record
	inst.created_tick = _host.tick - LobbyHost.INSTANCE_MAX_LIFETIME_TICKS
	_host.run_tick()
	var ends: Array = []
	for line in lines:
		if String(line).begins_with("WARDEN_FIGHT_END"):
			ends.append(line)
	assert_eq(ends.size(), 1)
	var end_rec: Dictionary = _parse(String(ends[0]))
	assert_eq(end_rec.get("outcome", ""), "collapse")


func test_warden_log_full_fight_has_no_player_identity() -> void:
	_host = _new_host()
	_host.warden_log = true
	_enable_debug(_host)
	var lines: Array[String] = []
	_host.warden_log_sink = func(line: String) -> void: lines.append(line)
	assert_eq(_host.start(), OK)
	_host._create_loadtest_instance(0)
	var inst: LobbyHost.HostInstance = _host._instance_by_portal["loadtest:0"]
	var dest_id: int = inst.sim.alloc_player_id()
	var stand := _sanctum_stand()
	assert_true(inst.sim.add_player(dest_id, {"class_id": "thornguard", "x": stand.x, "y": stand.y}))
	var dest2: int = inst.sim.alloc_player_id()
	var stand2 := _sanctum_stand(2.0)
	assert_true(inst.sim.add_player(dest2, {"class_id": "gleamwright", "x": stand2.x, "y": stand2.y}))
	inst.sim.step()
	var warden_id := 0
	for e in inst.sim.snapshot().enemies:
		if e.def_id == "tallow_warden":
			warden_id = e.id
			break
	assert_gt(warden_id, 0)
	inst.sim.set_test_warden_enrage_after(8)
	inst.sim.hurt_enemy(warden_id, 200, dest_id)
	for _i in range(40):
		for pid in [dest_id, dest2]:
			var body = inst.sim.get_player(pid)
			if body != null:
				body.hp = maxi(body.hp, 2000)
		inst.sim.step()
	var live = inst.sim.get_enemy(warden_id)
	assert_not_null(live, "warden should still be up mid-fight")
	inst.sim.hurt_enemy(warden_id, live.hp, dest2)
	inst.sim.step()
	var starts: int = 0
	var ends: int = 0
	var slot_lines: int = 0
	for line in lines:
		var rec: Dictionary = _parse(String(line))
		if rec.get("_event", "") == "WARDEN_FIGHT_START":
			starts += 1
		elif rec.get("_event", "") == "WARDEN_FIGHT_END":
			ends += 1
		if rec.has("slot") or rec.has("slots"):
			slot_lines += 1
	assert_eq(starts, 1, "expected a fight start")
	assert_eq(ends, 1, "expected a fight end")
	assert_gt(slot_lines, 1, "expected slot fields across the fight, not only a start line")
	var forbidden := PackedStringArray([
		str(dest_id),
		str(dest2),
		str(warden_id),
		_host.settings().join_code,
		_host.bind_address,
	])
	assert_gt(lines.size(), 2, "expected a full fight log, not a single sample line")
	for line in lines:
		_assert_no_identity(String(line), forbidden)
