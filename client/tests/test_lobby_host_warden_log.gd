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


func test_warden_log_enables_the_sim_api_and_is_not_sent_to_clients() -> void:
	_host = _new_host()
	_host.warden_log = true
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
	var lines: Array[String] = []
	_host.warden_log_sink = func(line: String) -> void: lines.append(line)
	assert_eq(_host.start(), OK)
	_host._create_loadtest_instance(0)
	var inst: LobbyHost.HostInstance = _host._instance_by_portal["loadtest:0"]
	assert_not_null(inst)
	assert_true(inst.sim.warden_log_enabled(), "new dungeon sims get the sink")
	# Seat a player in the vault and start the fight the same way the sim tests do.
	var dest_id: int = inst.sim.alloc_player_id()
	assert_true(inst.sim.add_player(dest_id, {"class_id": "thornguard", "x": 36.0, "y": 6.0}))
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
	# Slot/class identification (slots=s0:class). The sim also emits other
	# fight fields; this test records them rather than hiding them.
	assert_true(rec.has("slots"), start_lines[0])
	assert_true(String(rec["slots"]).begins_with("s0:"), rec["slots"])
	# Collapse path: put the instance on a non-persistent record and expire it.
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
