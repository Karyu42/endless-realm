extends GutTest
## Host playtest flags: --warden-log and --playtest-vault.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _new_host() -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	return host


func _started(host: LobbyHost) -> Error:
	return host.start()


func test_both_flags_are_off_by_default() -> void:
	_host = _new_host()
	assert_false(_host.warden_log)
	assert_false(_host.playtest_vault)
	assert_eq(_started(_host), OK)
	assert_null(_host._playtest_instance)
	assert_null(_host._warden_sink)
	var id := _host.add_local_player()
	_host.run_tick()
	assert_gt(id, 0)
	assert_eq(_host._find_player(id).instance, _host.hearth, "fresh join still lands in the Hearth")
	assert_eq(_host._find_player(id).instance.sim.get_player(_host._find_player(id).sim_id).level, 1)


func test_warden_log_off_emits_nothing() -> void:
	_host = _new_host()
	assert_eq(_started(_host), OK)
	var lines: Array[String] = []
	# Even if a test attaches a capture, the sink stays off and unbound.
	var sink := WardenLogSink.new()
	sink.output = func(line: String) -> void: lines.append(line)
	sink.enabled = false
	var id := _host.add_local_player()
	_host.run_tick()
	_host.hearth.sim.warden_log = func(event: String, player_id: int) -> void:
		sink.emit(event, player_id)
	_host.hearth.sim.log_warden_event("FIGHT_START", _host._find_player(id).sim_id)
	assert_eq(lines, [] as Array[String])


func test_warden_log_emits_only_slot_and_class() -> void:
	_host = _new_host()
	_host.warden_log = true
	assert_eq(_started(_host), OK)
	assert_not_null(_host._warden_sink)
	assert_true(_host._warden_sink.enabled)
	var lines: Array[String] = []
	_host._warden_sink.output = func(line: String) -> void: lines.append(line)
	var id := _host.add_local_player("thornguard")
	_host.run_tick()
	var p := _host._find_player(id)
	p.instance.sim.log_warden_event("FIGHT_START", p.sim_id)
	assert_eq(lines.size(), 1)
	var line: String = lines[0]
	assert_true(line.begins_with("WARDEN_FIGHT_START"), line)
	assert_string_contains(line, "slot=s0")
	assert_string_contains(line, "class=thornguard")
	# Nothing but the event, slot and class.
	for token in line.split(" "):
		if token.begins_with("WARDEN_"):
			continue
		assert_true(token.begins_with("slot=") or token.begins_with("class="), token)
	for banned in ["hp", "pos", "tick", "token", "x=", "y=", "dmg", "deadline"]:
		assert_false(banned in line, "must not log %s: %s" % [banned, line])


func test_warden_log_strips_extra_fields_from_the_event_name() -> void:
	_host = _new_host()
	_host.warden_log = true
	assert_eq(_started(_host), OK)
	var lines: Array[String] = []
	_host._warden_sink.output = func(line: String) -> void: lines.append(line)
	var id := _host.add_local_player("gleamwright")
	_host.run_tick()
	var p := _host._find_player(id)
	p.instance.sim.log_warden_event("HIT hp=12 pos=3,4 token=abc", p.sim_id)
	assert_eq(lines.size(), 1)
	assert_eq(lines[0], "WARDEN_HIT slot=s0 class=gleamwright")


func test_warden_log_is_not_sent_to_clients_and_cannot_be_enabled_by_them() -> void:
	_host = _new_host()
	_host.warden_log = true
	assert_eq(_started(_host), OK)
	var lines: Array[String] = []
	_host._warden_sink.output = func(line: String) -> void: lines.append(line)
	var id := _host.add_local_player("driftrunner")
	_host.run_tick()
	var p := _host._find_player(id)
	p.instance.sim.log_warden_event("PHASE", p.sim_id)
	assert_eq(lines.size(), 1)
	var view := _host.world_view(id)
	assert_not_null(view)
	for prop in view.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var val: Variant = view.get(prop["name"])
		_assert_no_warden_payload(val, String(prop["name"]))
	# Lobby settings and apply_settings have no flag that turns the log on
	# (a client cannot enable it). A fresh host stays off.
	var s := _host.settings()
	for prop in s.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var name: String = String(prop["name"])
		assert_ne(name, "warden_log")
		assert_ne(name, "playtest_vault")
	var other := _new_host()
	assert_false(other.warden_log)
	assert_eq(other.apply_settings(s), OK)
	assert_false(other.warden_log)
	other.stop()


func _assert_no_warden_payload(val: Variant, path: String) -> void:
	if val is String:
		assert_false("WARDEN_" in String(val), path)
	elif val is Array:
		for item in val:
			_assert_no_warden_payload(item, path)
	elif val is Dictionary:
		for k in val:
			_assert_no_warden_payload(k, path)
			_assert_no_warden_payload(val[k], path)


func test_playtest_vault_is_refused_when_not_a_debug_build() -> void:
	_host = _new_host()
	_host.playtest_vault = true
	_host.is_debug_build = func() -> bool: return false
	assert_eq(_started(_host), ERR_UNAVAILABLE)
	assert_null(_host._playtest_instance)
	assert_eq(_host.instances.size(), 1, "no vault instance is opened")


func test_playtest_vault_opens_official_hollowmere_at_e10_and_grants_session_kit() -> void:
	_host = _new_host()
	_host.playtest_vault = true
	_host.is_debug_build = func() -> bool: return true
	assert_eq(_started(_host), OK)
	var inst := _host._playtest_instance
	assert_not_null(inst)
	assert_true(inst.is_dungeon())
	assert_eq(inst.dungeon_id, "hollowmere_vault")
	assert_eq(inst.m100, 100)
	assert_eq(inst.created_from.content_level, 10)
	assert_eq(inst.created_from.base_level, 10)
	assert_true(inst.grants_persistent, "official vault, not the practice door")
	# No overworld or Hearth entrance was added for it.
	assert_eq(_host.sim.portals().size(), 1, "only the Wilds gate")
	assert_eq(_host.hearth.sim.portals().size(), 1, "only the Hearth gate")
	var id := _host.add_local_player("thornguard")
	_host.run_tick()
	var p := _host._find_player(id)
	assert_eq(p.instance, inst, "fresh join is seated in the vault")
	var body := inst.sim.get_player(p.sim_id)
	assert_not_null(body)
	assert_eq(body.level, 10)
	var expect_tier: int = _host.catalog.scaling.t_star(10)
	assert_eq(expect_tier, 2, "T*(10) is floor(10/5)")
	for slot in [ItemState.SLOT_WEAPON, ItemState.SLOT_ARMOR, ItemState.SLOT_CHARM]:
		var item: ItemState = body.inventory.equipped_for(slot)
		assert_not_null(item, slot)
		assert_eq(item.tier, expect_tier, slot)
		assert_eq(item.content_level, 10, slot)
		assert_false(item.pending, slot)
		assert_true(item.drop_id.begins_with("playtest:"), item.drop_id)
	assert_eq(body.inventory.equipped_weapon.base_id, "bramble_scattergun")
	assert_eq(body.inventory.equipped_armor.base_id, "wardweave")
	assert_eq(body.inventory.equipped_charm.base_id, "ember_charm")
	assert_eq(body.pending_glint, 0)
	assert_eq(body.pending_riftstone, 0)


func test_playtest_preset_is_session_only_and_is_never_banked() -> void:
	_host = _new_host()
	_host.playtest_vault = true
	_host.is_debug_build = func() -> bool: return true
	assert_eq(_started(_host), OK)
	var id := _host.add_local_player("thornguard")
	_host.run_tick()
	var p := _host._find_player(id)
	var body := p.instance.sim.get_player(p.sim_id)
	var before_weapon: String = body.inventory.equipped_weapon.drop_id
	assert_eq(_host.playtest_bank_writes, 0)
	# A later Hearth entry (the banking event) must not bank or write the kit.
	assert_true(_host.place_in_hearth_for_test(id))
	_host.run_tick()
	p = _host._find_player(id)
	assert_eq(p.instance, _host.hearth)
	body = p.instance.sim.get_player(p.sim_id)
	assert_eq(body.level, 10)
	assert_eq(body.inventory.equipped_weapon.drop_id, before_weapon)
	assert_false(body.inventory.equipped_weapon.pending)
	assert_eq(_host.playtest_bank_writes, 0)
	assert_eq(body.pending_glint, 0)
	assert_eq(body.pending_riftstone, 0)
	# In-memory only: the host character helper keeps the kit in session
	# memory, and nothing is written to a ledger (there is no ledger path).
	var carry := _host.effective_character(id)
	assert_eq(carry.level, 10)
	assert_eq(carry.inventory.equipped_weapon.drop_id, before_weapon)
	# A new host without the flag does not restore the kit.
	_host.stop()
	_host = _new_host()
	assert_eq(_started(_host), OK)
	var id2 := _host.add_local_player("thornguard")
	_host.run_tick()
	var p2 := _host._find_player(id2)
	assert_eq(p2.instance, _host.hearth, "no vault is waiting on a new host")
	var body2 := p2.instance.sim.get_player(p2.sim_id)
	assert_eq(body2.level, 1)
	assert_null(body2.inventory.equipped_weapon)
	assert_eq(_host.playtest_bank_writes, 0)
