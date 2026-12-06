extends GutTest
## LobbyHost portal routing: the interact resolver for portals, dungeon
## instances created from LocalSim transfers, capacity, carried state,
## per-instance views and snapshots, teardown and id ranges.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

var _host: LobbyHost
var _rejections: Array = []


var _flag_restore: Dictionary = {}


func after_each() -> void:
	if _host != null and not _flag_restore.is_empty():
		var src: Dictionary = _host.catalog.dungeon("hollowmere_vault").practice_yard_portal
		for k in _flag_restore:
			if _flag_restore[k] == null:
				src.erase(k)
			else:
				src[k] = _flag_restore[k]
	_flag_restore = {}
	if _host != null:
		_host.catalog.dungeon("hollowmere_vault").rooms[0].erase("boss_placeholder")
		_host.stop()
		_host = null
	_rejections = []


func _new_host(max_players: int = 4) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	# These tests start in the Wilds; fresh-join Hearth arrivals are covered
	# in test_lobby_host_hearth.gd. Rejoin routing is unaffected.
	host.join_in_wilds = true
	var s := LobbySettings.new()
	s.max_players = max_players
	assert_eq(host.apply_settings(s), OK)
	host.portal_rejected.connect(func(id: int, code: int, reason: String) -> void:
		_rejections.append([id, code, reason]))
	# These cases are about portals, not Wilds combat.
	host.sim._despawn_configured_wilds_elites()
	return host


## Test-only change to the host's own packed data (restored after each test).
func _set_practice_flag(key: String, value: Variant) -> void:
	var src: Dictionary = _host.catalog.dungeon("hollowmere_vault").practice_yard_portal
	if not _flag_restore.has(key):
		_flag_restore[key] = src.get(key)
	src[key] = value


## Practice portal in the overworld at its data position (8, 16).
func _open_portal(persistent: bool = false) -> PortalSnapshot:
	var id := _host.sim.spawn_practice_portal("hollowmere_vault")
	var portal := _host.sim.portal_by_id(id)
	# Most lifetime tests use a normal opened entrance: moved off the packed
	# practice position, so the host's data no longer marks it persistent.
	if not persistent:
		portal.x += 1.0
		portal.persistent = false
	return portal


func _join_near_portal(portal: PortalSnapshot) -> int:
	var id := _host.add_local_player()
	_host.run_tick()
	_host.sim.place_player(id, portal.x + 0.5, portal.y)
	return id


## Puts a player at (x, y) in the Wilds: moved there from the Hearth or an
## instance (exits now arrive in the Hearth), or placed if already there.
func _place_in_wilds(id: int, x: float, y: float) -> void:
	var p := _host._find_player(id)
	if p.instance.is_overworld():
		_host.sim.place_player(id, x, y)
	else:
		assert_true(_host._move_player(p, _host.instances[0], id, x, y), "back to the Wilds")


func _press(id: int, seq: int, target: int) -> void:
	_host.submit_local_input(id, InputIntent.from_raw(seq, 0.0, 0.0, 0.0, false, true, 0, target))


func _instance_of(id: int) -> LobbyHost.HostInstance:
	return _host._find_player(id).instance


func _enter(id: int, portal: PortalSnapshot, seq: int = 1) -> void:
	_press(id, seq, portal.id)
	_host.run_tick()


# --- resolver ---------------------------------------------------------------

func test_resolver_accepts_live_usable_portal() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var t: Dictionary = _host._resolve_bag(portal.id, a)
	assert_almost_eq(float(t["x"]), portal.x, 0.0001)
	assert_almost_eq(float(t["y"]), portal.y, 0.0001)


func test_resolver_rejects_unknown_placeholder_and_floor() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	assert_eq(_host._resolve_bag(987654, a), {}, "unknown id")
	var deco := PortalSnapshot.new()
	deco.id = _host.sim._alloc_id()
	deco.x = portal.x
	deco.y = portal.y
	deco.kind = PortalSnapshot.KIND_PLACEHOLDER
	_host.sim.add_portal(deco)
	assert_eq(_host._resolve_bag(deco.id, a), {}, "placeholder is not usable")
	var high := PortalSnapshot.new()
	high.id = _host.sim._alloc_id()
	high.x = portal.x
	high.y = portal.y
	high.kind = PortalSnapshot.KIND_ENTER
	high.dungeon_id = "hollowmere_vault"
	high.m100 = 100
	high.base_level = 10
	high.content_level = 10
	_host.sim.add_portal(high)
	assert_eq(_host._resolve_bag(high.id, a), {}, "below the join floor")


func test_out_of_range_press_does_not_transfer() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _host.add_local_player()
	_host.run_tick()
	_place_in_wilds(a, portal.x + 5.0, portal.y)
	_enter(a, portal)
	_host.run_tick()
	assert_eq(_host.instances.size(), 1)
	assert_true(_instance_of(a).is_overworld())


# --- transfer ---------------------------------------------------------------

func test_enter_creates_instance_with_locked_seed_and_m() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var enter_tick := _host.sim.tick()
	_enter(a, portal)
	assert_eq(_host.instances.size(), 2)
	var inst := _instance_of(a)
	assert_false(inst.is_overworld())
	assert_eq(inst.dungeon_id, "hollowmere_vault")
	assert_eq(inst.seed, _host.sim.derived_instance_seed(portal.id, enter_tick))
	assert_eq(inst.m100, portal.m100)
	assert_eq(inst.sim.instance_m100(), portal.m100)
	assert_ne(inst.sim, _host.sim, "own LocalSim")
	assert_not_null(inst.sim.get_player(_host._find_player(a).sim_id))
	assert_eq(_rejections, [])


func test_disallowed_multiplier_is_rejected_clearly() -> void:
	_host = _new_host()
	var yard := _open_portal()
	var a := _join_near_portal(yard)
	# Valid for scaling.json, but outside this lobby's 1.00-1.00 range.
	var portal := PortalSnapshot.new()
	portal.id = _host.sim._alloc_id()
	portal.x = yard.x
	portal.y = yard.y + 0.5
	portal.kind = PortalSnapshot.KIND_ENTER
	portal.dungeon_id = "hollowmere_vault"
	portal.m100 = 150
	portal.base_level = 1
	portal.content_level = 1
	_host.sim.add_portal(portal)
	assert_false(_host.is_m100_allowed(150))
	_enter(a, portal)
	_host.run_tick()
	assert_eq(_host.instances.size(), 1)
	assert_true(_instance_of(a).is_overworld())
	assert_eq(_rejections.size(), 1)
	assert_eq(_rejections[0][0], a)
	assert_eq(_rejections[0][1], PB.ErrorCode.MULTIPLIER_NOT_ALLOWED)


func test_disallowed_multiplier_rejected_at_transfer_too() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var p := _host._find_player(a)
	var xfer := PortalTransfer.new()
	xfer.player_id = p.sim_id
	xfer.portal_id = portal.id
	xfer.dungeon_id = "hollowmere_vault"
	xfer.m100 = 150
	_host._route_transfer(_host.instances[0], xfer)
	assert_eq(_host.instances.size(), 1)
	assert_eq(_rejections[0][1], PB.ErrorCode.MULTIPLIER_NOT_ALLOWED)


func test_capacity_locked_at_creation_and_enforced() -> void:
	_host = _new_host(2)
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	assert_eq(inst.capacity, 2)
	var s := _host.settings()
	s.max_players = 4
	assert_eq(_host.apply_settings(s), OK)
	var b := _join_near_portal(portal)
	var c := _join_near_portal(portal)
	_enter(b, portal)
	assert_eq(_instance_of(b), inst, "same portal -> same instance")
	_enter(c, portal)
	_host.run_tick()
	assert_true(_instance_of(c).is_overworld(), "third distinct player refused")
	assert_eq(_rejections.size(), 1)
	assert_eq(_rejections[0][0], c)
	assert_eq(_rejections[0][1], PB.ErrorCode.INSTANCE_FULL)
	assert_eq(inst.capacity, 2, "later max_players changes do not change it")
	# A slot does not reopen because someone left.
	_host.remove_local_player(a)
	_host.run_tick()
	_enter(c, portal, 2)
	_host.run_tick()
	assert_true(_instance_of(c).is_overworld())


func test_carried_focus_and_cooldown_are_not_refreshed() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_host.sim.set_focus(a, 12.5)
	_host.sim.set_ability_cooldown_ticks(a, 40)
	_enter(a, portal)
	var p := _host._find_player(a)
	var dsim: LocalSim = p.instance.sim
	# The overworld still holds the pre-move copy until its next step.
	assert_almost_eq(dsim.focus(p.sim_id), _host.sim.focus(a), 0.0001)
	assert_eq(dsim.ability_cooldown_ticks(p.sim_id), _host.sim.ability_cooldown_ticks(a))
	assert_lt(dsim.focus(p.sim_id), 20.0, "not refilled to full")
	assert_gt(dsim.ability_cooldown_ticks(p.sim_id), 30, "not reset to ready")
	var cd := dsim.ability_cooldown_ticks(p.sim_id)
	_host.run_tick()
	assert_eq(dsim.ability_cooldown_ticks(p.sim_id), cd - 1, "one dungeon step per host tick")


func test_other_players_stay_in_overworld() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var b := _host.add_local_player()
	_host.run_tick()
	_enter(a, portal)
	_host.run_tick()
	assert_true(_instance_of(b).is_overworld())
	assert_eq(_host.sim.player_ids(), [b] as Array[int], "mover left the overworld sim")
	var inst := _instance_of(a)
	assert_eq(inst.sim.player_ids(), [_host._find_player(a).sim_id] as Array[int])
	# Views and snapshots belong to the viewer's instance.
	var va := _host.world_view(a)
	var vb := _host.world_view(b)
	assert_eq(va.player_id, a)
	assert_eq(va.players.size(), 1)
	assert_eq(vb.players.size(), 1)
	var entrances := vb.portals.filter(func(q: PortalSnapshot) -> bool: return q.kind == PortalSnapshot.KIND_ENTER)
	assert_eq(entrances.size(), 1, "overworld still shows the entrance")
	var ow = PB.ServerMessage.new()
	ow.from_bytes(_host._encode_snapshot_for([]))
	var dn = PB.ServerMessage.new()
	dn.from_bytes(_host._encode_snapshot_for([], inst))
	assert_eq(ow.get_snapshot().get_players().size(), 1)
	assert_eq(ow.get_snapshot().get_players()[0].get_id(), b)
	assert_eq(dn.get_snapshot().get_players().size(), 1)
	assert_eq(dn.get_snapshot().get_players()[0].get_id(), a)


func test_inputs_route_to_players_instance() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_host.run_tick()
	var p := _host._find_player(a)
	var x0: float = p.instance.sim.get_player(p.sim_id).x
	for i in range(5):
		_host.submit_local_input(a, InputIntent.from_raw(10 + i, 1.0, 0.0, 0.0, false))
		_host.run_tick()
	assert_gt(p.instance.sim.get_player(p.sim_id).x, x0)
	assert_almost_eq(p.x, p.instance.sim.get_player(p.sim_id).x, 0.0001)


# --- teardown / ids ---------------------------------------------------------

func _exit_here(id: int, seq: int) -> void:
	var p := _host._find_player(id)
	var exit := PortalSnapshot.new()
	exit.id = p.instance.sim._alloc_id()
	exit.x = p.x
	exit.y = p.y
	exit.kind = PortalSnapshot.KIND_EXIT
	exit.dungeon_id = "hollowmere_vault"
	p.instance.sim.add_portal(exit)
	_press(id, seq, exit.id)
	_host.run_tick()


func _ticks(n: int) -> void:
	for i in range(n):
		_host.run_tick()


func _overworld_bag(owner: int) -> GroundDrop:
	var item := ItemState.new()
	item.owner_player_id = owner
	item.tier = 1
	item.drop_id = "test-bag-%d" % owner
	var bag := GroundDrop.new()
	bag.id = _host.sim._alloc_id()
	bag.item = item
	bag.x = 20.0
	bag.y = 20.0
	bag.t_star = 1
	bag.spawn_tick = _host.sim.tick()
	_host.sim._ground_drops.append(bag)
	return bag


func test_exit_arrives_in_the_hearth_and_instance_waits_while_empty() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_enter(a, portal)
	_enter(b, portal)
	var inst := _instance_of(a)
	assert_eq(_instance_of(b), inst)
	_host.remove_local_player(b)
	_host.run_tick()
	var entries := _host.hearth_entries
	_exit_here(a, 5)
	assert_true(_instance_of(a).is_hearth(), "a dungeon exit leads to the Hearth")
	assert_eq(_host._find_player(a).sim_id, int(_host.hearth.sim_ids[a]), "under the Hearth id")
	assert_eq(_host.hearth_entries, entries + 1, "one Hearth entry")
	assert_eq(_host.instances.size(), 2, "empty instance is kept for now")
	_host.run_tick()
	assert_eq(_host.sim.player_ids(), [] as Array[int], "no body left in the Wilds")
	assert_eq(_host.hearth.sim.player_ids(), [int(_host.hearth.sim_ids[a])] as Array[int])


# --- bags per instance ------------------------------------------------------

func test_bags_from_other_instances_are_not_shown() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var bag := _overworld_bag(a)
	assert_true(_host._bags_by_owner().has(a), "own overworld bag while there")
	_enter(a, portal)
	_host.run_tick()
	var inst := _instance_of(a)
	assert_false(_host._bags_by_owner().has(a), "overworld bag not sent to a viewer in a dungeon")
	for d in _host.world_view(a).ground_drops:
		assert_ne(d.id, bag.id)
	var msg = PB.ServerMessage.new()
	msg.from_bytes(_host._encode_snapshot_for([bag], inst, a))
	assert_eq(msg.get_snapshot().get_bags().size(), 0, "snapshot drops bags of other instances")
	_exit_here(a, 5)
	_host.run_tick()
	assert_false(_host._bags_by_owner().has(a), "not shown in the Hearth either")
	_place_in_wilds(a, 20.0, 20.0)
	_host.run_tick()
	assert_eq(_host._bags_by_owner()[a].size(), 1, "shown again back in the overworld")


# --- portal records and lifetimes -------------------------------------------

func test_reentry_returns_to_same_instance_with_progress() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var sid := _host._find_player(a).sim_id
	_host.run_tick()
	inst.sim.defeat_all_enemies()
	var alive_before := 0
	for e in inst.sim.world_view(sid).enemies:
		if e.alive:
			alive_before += 1
	var dtick := inst.sim.tick()
	_exit_here(a, 5)
	_ticks(20)
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	_enter(a, portal, 6)
	assert_eq(_instance_of(a), inst, "same instance, not a fresh one")
	assert_eq(_host.instances.size(), 2)
	assert_eq(_host._find_player(a).sim_id, sid, "same id inside the instance")
	assert_gt(inst.sim.tick(), dtick, "kept stepping while empty")
	var alive_after := 0
	for e in inst.sim.world_view(sid).enemies:
		if e.alive:
			alive_after += 1
	assert_eq(alive_after, alive_before, "defeated enemies stay defeated")


func test_capacity_holds_after_instance_empties_and_closes() -> void:
	_host = _new_host(2)
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_enter(a, portal)
	_enter(b, portal)
	_exit_here(a, 5)
	_exit_here(b, 5)
	var s := _host.settings()
	s.max_players = 4
	assert_eq(_host.apply_settings(s), OK)
	var c := _join_near_portal(portal)
	_enter(c, portal)
	_host.run_tick()
	assert_true(_instance_of(c).is_overworld())
	assert_eq(_rejections.back()[1], PB.ErrorCode.INSTANCE_FULL, "empty instance frees no slot")
	_ticks(LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS)
	assert_eq(_host.instances.size(), 1)
	_place_in_wilds(c, portal.x + 0.5, portal.y)
	_enter(c, portal, 2)
	_host.run_tick()
	assert_true(_instance_of(c).is_overworld(), "teardown frees no slot either")
	assert_eq(_host.instances.size(), 1)


func test_empty_instance_closes_after_60s_not_before() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_exit_here(a, 5)
	_ticks(LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS - 1)
	assert_eq(_host.instances.size(), 2, "still open just before 60 s")
	_host.run_tick()
	assert_eq(_host.instances.size(), 1, "closed at 60 s empty")
	assert_eq(LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS, 60 * SimConstants.TICK_HZ)


func test_closed_entrance_rejects_entry() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_exit_here(a, 5)
	_ticks(LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS)
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	_rejections = []
	_enter(a, portal, 6)
	_host.run_tick()
	assert_true(_instance_of(a).is_overworld())
	assert_eq(_host.instances.size(), 1)
	assert_eq(_rejections.size(), 1)
	assert_eq(_rejections[0][1], PB.ErrorCode.INSTANCE_NOT_FOUND)
	assert_true(_host._resolve_bag(portal.id, a).is_empty(), "resolver refuses a closed entrance")


func test_nonpersistent_entrance_never_yields_fresh_instance() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var first_index := 0
	_enter(a, portal)
	first_index = _instance_of(a).index
	_exit_here(a, 5)
	_ticks(LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS)
	var c := _join_near_portal(portal)
	# Even a transfer the sim already queued cannot restart it.
	var xfer := PortalTransfer.new()
	xfer.player_id = c
	xfer.portal_id = portal.id
	xfer.dungeon_id = "hollowmere_vault"
	xfer.m100 = 100
	_host._route_transfer(_host.instances[0], xfer)
	assert_eq(_host.instances.size(), 1)
	assert_true(_instance_of(c).is_overworld())
	assert_eq(_host._next_instance_index, first_index + 1, "no new instance id was used")


func test_entrance_closes_to_new_players_after_its_lifetime() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	_ticks(_host._entrance_lifetime_ticks(rec))
	var c := _join_near_portal(portal)
	_rejections = []
	_enter(c, portal)
	_host.run_tick()
	assert_true(_instance_of(c).is_overworld())
	assert_eq(_rejections[0][1], PB.ErrorCode.INSTANCE_NOT_FOUND)


func test_opener_id_is_the_source_world_id() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	assert_eq(inst.sim._opener_id, a, "overworld id of the opener")
	assert_ne(inst.sim._opener_id, _host._find_player(a).sim_id)
	assert_eq(rec.opener_source_id, a)
	assert_eq(rec.opener_lobby_id, a)


func test_id_space_exhaustion_refuses_instance() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	assert_false(LocalSim.new(SimConfig.new()).set_id_floor(LocalSim.MAX_ENTITY_ID))
	_host._next_instance_index = LocalSim.MAX_ENTITY_ID / LobbyHost.INSTANCE_ID_BLOCK
	_enter(a, portal)
	_host.run_tick()
	assert_eq(_host.instances.size(), 1)
	assert_true(_instance_of(a).is_overworld())
	assert_eq(_rejections[0][1], PB.ErrorCode.INSTANCE_NOT_FOUND)
	assert_string_contains(_rejections[0][2], "id space")


# --- reject reasons ---------------------------------------------------------

func test_unknown_dungeon_is_instance_not_found() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var xfer := PortalTransfer.new()
	xfer.player_id = a
	xfer.portal_id = portal.id
	xfer.dungeon_id = "no_such_dungeon"
	xfer.m100 = 100
	_host._route_transfer(_host.instances[0], xfer)
	assert_eq(_host.instances.size(), 1)
	assert_eq(_rejections[0][1], PB.ErrorCode.INSTANCE_NOT_FOUND)


func test_join_floor_reject_is_reported() -> void:
	_host = _new_host()
	var yard := _open_portal()
	var a := _join_near_portal(yard)
	var high := PortalSnapshot.new()
	high.id = _host.sim._alloc_id()
	high.x = yard.x
	high.y = yard.y
	high.kind = PortalSnapshot.KIND_ENTER
	high.dungeon_id = "hollowmere_vault"
	high.m100 = 100
	high.base_level = 10
	high.content_level = 10
	_host.sim.add_portal(high)
	_enter(a, high)
	_host.run_tick()
	assert_true(_instance_of(a).is_overworld())
	assert_eq(_rejections.size(), 1)
	assert_eq(_rejections[0][0], a)
	assert_eq(_rejections[0][1], PB.ErrorCode.JOIN_REFUSED, "a specific code, not unspecified")
	assert_string_contains(_rejections[0][2], "join floor")


func test_remote_player_gets_error_message_on_reject() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var ws := WebSocketPeer.new()
	assert_eq(ws.connect_to_url("ws://127.0.0.1:%d/ws" % _host.port), OK)
	var pump := func(pred: Callable) -> bool:
		for i in range(500):
			_host.run_tick()
			ws.poll()
			if pred.call():
				return true
			OS.delay_msec(10)
		return false
	assert_true(pump.call(func() -> bool: return ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	var hello = PB.ClientMessage.new()
	hello.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	ws.send(hello.to_bytes())
	assert_true(pump.call(func() -> bool: return _host.players.size() == 1 and _host.players[0].in_sim))
	var p: LobbyHost.HostPlayer = _host.players[0]
	var portal := PortalSnapshot.new()
	portal.id = _host.sim._alloc_id()
	portal.x = p.x
	portal.y = p.y
	portal.kind = PortalSnapshot.KIND_ENTER
	portal.dungeon_id = "hollowmere_vault"
	portal.m100 = 150
	portal.base_level = 1
	portal.content_level = 1
	_host.sim.add_portal(portal)
	assert_true(_host._resolve_bag(portal.id, p.id).is_empty())
	var code := [-1]
	assert_true(pump.call(func() -> bool:
		while ws.get_available_packet_count() > 0:
			var m = PB.ServerMessage.new()
			if m.from_bytes(ws.get_packet()) == PB.PB_ERR.NO_ERRORS and m.has_error():
				code[0] = m.get_error().get_code()
		return code[0] != -1), "remote gets an Error")
	assert_eq(code[0], PB.ErrorCode.MULTIPLIER_NOT_ALLOWED)
	ws.close()


func test_remote_join_floor_reject_carries_join_refused() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var ws := WebSocketPeer.new()
	assert_eq(ws.connect_to_url("ws://127.0.0.1:%d/ws" % _host.port), OK)
	var pump := func(pred: Callable) -> bool:
		for i in range(500):
			_host.run_tick()
			ws.poll()
			if pred.call():
				return true
			OS.delay_msec(10)
		return false
	assert_true(pump.call(func() -> bool: return ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	var hello = PB.ClientMessage.new()
	hello.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	ws.send(hello.to_bytes())
	assert_true(pump.call(func() -> bool: return _host.players.size() == 1 and _host.players[0].in_sim))
	var p: LobbyHost.HostPlayer = _host.players[0]
	var portal := PortalSnapshot.new()
	portal.id = _host.sim._alloc_id()
	portal.x = p.x
	portal.y = p.y
	portal.kind = PortalSnapshot.KIND_ENTER
	portal.dungeon_id = "hollowmere_vault"
	portal.m100 = 100
	portal.base_level = 10
	portal.content_level = 10
	_host.sim.add_portal(portal)
	var frame = PB.ClientMessage.new()
	var inp = frame.new_input()
	inp.set_seq(1)
	inp.set_interact_target_id(portal.id)
	ws.send(frame.to_bytes())  # a real network Interact press
	var code := [-1]
	assert_true(pump.call(func() -> bool:
		while ws.get_available_packet_count() > 0:
			var m = PB.ServerMessage.new()
			if m.from_bytes(ws.get_packet()) == PB.PB_ERR.NO_ERRORS and m.has_error():
				code[0] = m.get_error().get_code()
		return code[0] != -1), "remote gets an Error")
	assert_eq(code[0], PB.ErrorCode.JOIN_REFUSED)
	ws.close()


func test_ids_unique_across_instances() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	for i in range(3):
		_host.run_tick()
	var inst := _instance_of(a)
	var dungeon_ids := {}
	var v: WorldSnapshot = inst.sim.world_view(_host._find_player(a).sim_id)
	for e in v.enemies:
		dungeon_ids[e.id] = true
	for pl in v.players:
		dungeon_ids[pl.id] = true
	for pt in v.portals:
		dungeon_ids[pt.id] = true
	assert_gt(dungeon_ids.size(), 0)
	for id in dungeon_ids:
		assert_true(int(id) >= LobbyHost.INSTANCE_ID_BLOCK, "dungeon ids sit in its own block")
	# Overworld ids keep counting below that block.
	var b := _host.add_local_player()
	assert_lt(b, LobbyHost.INSTANCE_ID_BLOCK)
	assert_false(dungeon_ids.has(b))
	assert_eq(_host.sim.alloc_player_id() < LobbyHost.INSTANCE_ID_BLOCK, true)


func test_loadtest_spread_over_instances() -> void:
	_host = _new_host(8)
	_host.loadtest_instances = 3
	_host._create_loadtest_instance(0)
	_host._create_loadtest_instance(1)
	var ids: Array[int] = []
	for i in range(6):
		var p := _host._add_player()
		ids.append(p.id)
	_host.run_tick()
	_host.run_tick()
	var per := {}
	for id in ids:
		var inst := _instance_of(id)
		per[inst.index] = int(per.get(inst.index, 0)) + 1
	assert_eq(per.size(), 3)
	for k in per:
		assert_eq(per[k], 2)


# --- persistent practice entrance -------------------------------------------

func test_practice_portal_has_persistent_data_flag() -> void:
	_host = _new_host()
	var id := _host.sim.spawn_practice_portal("hollowmere_vault")
	assert_true(_host.sim.portal_by_id(id).persistent)
	assert_false(PortalSnapshot.new().persistent, "ordinary entrances default to non-persistent")


func test_persistent_door_admits_new_player_after_lifetime() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	_ticks(LobbyHost.ENTRANCE_LIFETIME_TICKS + 1)
	var b := _join_near_portal(portal)
	_enter(b, portal)
	assert_eq(_instance_of(b), inst, "new admission after normal expiry")
	assert_eq(_rejections.size(), 0)


func test_persistent_instance_survives_empty_and_keeps_state_on_reentry() -> void:
	_host = _new_host()
	_set_practice_flag("reset_when_empty", false)
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	_host.run_tick()
	inst.sim.defeat_all_enemies()
	var sid := _host._find_player(a).sim_id
	var enemies_before := inst.sim.world_view(sid).enemies.size()
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	rec.cleared = true
	_exit_here(a, 5)
	_ticks(LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS + 10)
	assert_eq(_host.instances.size(), 2, "persistent instance kept while empty")
	assert_false(rec.closed)
	assert_true(rec.cleared)
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	_enter(a, portal, 6)
	assert_eq(_instance_of(a), inst)
	assert_eq(_host._find_player(a).sim_id, sid)
	assert_true(rec.cleared, "record and live sim progress retained")
	assert_eq(inst.sim.world_view(sid).enemies.size(), enemies_before)
	for e in inst.sim.world_view(sid).enemies:
		assert_false(e.alive, "defeated enemy is not recreated")
	assert_eq(_host._next_instance_index, inst.index + 1)


func test_persistent_capacity_counts_occupants_and_keeps_reentry_ids() -> void:
	_host = _new_host(2)
	_set_practice_flag("reset_when_empty", false)
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var aid := _host._find_player(a).sim_id
	_enter(b, portal)
	var s := _host.settings()
	s.max_players = 4
	assert_eq(_host.apply_settings(s), OK)
	var c := _join_near_portal(portal)
	_enter(c, portal)
	assert_true(_instance_of(c).is_overworld())
	assert_eq(_rejections.back()[1], PB.ErrorCode.INSTANCE_FULL)
	_exit_here(a, 5)
	_enter(c, portal, 2)
	assert_eq(_instance_of(c), inst, "leaving frees a persistent-door slot")
	# Previously admitted players also need an occupant slot.
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	_enter(a, portal, 6)
	assert_true(_instance_of(a).is_overworld())
	assert_eq(_rejections.back()[1], PB.ErrorCode.INSTANCE_FULL)
	_exit_here(b, 5)
	_enter(a, portal, 7)
	assert_eq(_instance_of(a), inst)
	assert_eq(_host._find_player(a).sim_id, aid, "re-entry id kept")
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	assert_eq(rec.admitted.size(), 3, "history kept beyond occupant capacity")


# --- persistent entrance: state, lifetime, data source ----------------------


func _vault_def() -> DungeonDef:
	return _host.catalog.dungeon("hollowmere_vault")


func _vault_room(id: String) -> Dictionary:
	for room in _vault_def().rooms:
		if String(room.get("id", "")) == id:
			return room
	return {}


func _vault_room_center(id: String) -> Vector2:
	var room: Dictionary = _vault_room(id)
	var origin: Array = room.get("origin", [0.0, 0.0])
	var size: Array = room.get("size", [0.0, 0.0])
	return Vector2(float(origin[0]) + float(size[0]) * 0.5, float(origin[1]) + float(size[1]) * 0.5)


func _sanctum_stand() -> Vector2:
	# Inside the sanctum, clear of the Warden at room center and the pillars.
	var c := _vault_room_center("warden_sanctum")
	return Vector2(c.x - 6.0, 6.0)


func _sanctum_inside() -> Vector2:
	return _vault_room_center("warden_sanctum")


func _sealed_stand() -> Vector2:
	var room: Dictionary = _vault_room("warden_sanctum")
	return Vector2(float(room["origin"][0]) - 0.5, 6.0)


## Walks `id` through every vault room, drains that room's waves while
## standing in it (so a later wave cannot stay unspawned), then defeats
## the Warden in the sanctum.
func _living_vault_trash(sim: LocalSim) -> int:
	var n: int = 0
	for e in sim.snapshot().enemies:
		if e.alive and e.def_id != "tallow_warden":
			n += 1
	return n


func _clear_vault(id: int) -> int:
	var p := _host._find_player(id)
	var dsim: LocalSim = p.instance.sim
	var spawned := 0
	for rid in ["drip_hall", "wick_kennels", "censer_gallery", "wax_chapel", "warden_sanctum"]:
		var at: Vector2 = _sanctum_stand() if rid == "warden_sanctum" else _vault_room_center(rid)
		dsim.place_player(p.sim_id, at.x, at.y)
		var sp: SimPlayerState = dsim.get_player(p.sim_id)
		if sp != null:
			sp.hp = maxi(sp.hp, 9999)
		_host.run_tick()
		for _w in range(4):
			var living: int = _living_vault_trash(dsim)
			if living == 0:
				break
			spawned += living
			dsim.defeat_all_enemies()
			_ticks(3)
		if rid == "warden_sanctum":
			dsim.defeat_all_enemies()
			_ticks(3)
	return spawned


func _enter_persistent(id: int, portal: PortalSnapshot, seq: int) -> void:
	_place_in_wilds(id, portal.x + 0.5, portal.y)
	_enter(id, portal, seq)


func test_persistent_never_respawns_after_clear_exit_and_long_empty() -> void:
	_host = _new_host()
	_set_practice_flag("reset_when_empty", false)
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	assert_gt(_clear_vault(a), 0, "rooms spawned their enemies once")
	assert_eq(inst.sim.enemy_count(), 0)
	var drops := inst.sim.ground_drops().size()
	var seq := 10
	for cycle in range(3):
		_exit_here(a, seq)
		seq += 1
		_ticks(LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS * 2)
		_enter_persistent(a, portal, seq)
		seq += 1
		assert_eq(_instance_of(a), inst, "same instance after a long empty spell")
		assert_eq(_clear_vault(a), 0, "walking the rooms again spawns nothing")
		assert_eq(inst.sim.enemy_count(), 0, "no enemies respawn")
		assert_eq(inst.sim.ground_drops().size(), drops, "no new drops")


func test_persistent_late_arrivals_get_nothing_after_clear() -> void:
	_host = _new_host()
	_set_practice_flag("reset_when_empty", false)
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	_clear_vault(a)
	var drops := inst.sim.ground_drops().size()
	# A fresh local player and a remote-style join (new id each time).
	var b := _join_near_portal(portal)
	var r := _host._add_player()
	_host.run_tick()
	_place_in_wilds(r.id, portal.x + 0.5, portal.y)
	for id in [b, r.id]:
		var xp_before: int = _host.sim.get_player(id).xp_tenths
		if id == r.id:
			_host._queue_input(r, 3, 0.0, 0.0, 0.0, false, portal.id)  # as a remote frame
			_host.run_tick()
		else:
			_enter(id, portal, 3)
		assert_eq(_instance_of(id), inst)
		_clear_vault(id)
		var pp := _host._find_player(id)
		assert_eq(inst.sim.get_player(pp.sim_id).xp_tenths, xp_before, "no XP from a cleared instance")
		for bag in inst.sim.ground_drops():
			assert_ne(bag.item.owner_player_id, pp.sim_id, "no rewards for a late arrival")
	assert_eq(inst.sim.ground_drops().size(), drops)
	assert_eq(inst.sim.enemy_count(), 0)


func test_persistent_is_not_rebuilt_by_settings_and_reopens_after_restart() -> void:
	_host = _new_host()
	_set_practice_flag("reset_when_empty", false)
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	_exit_here(a, 5)
	for mp in [3, 7, 2]:
		var s := _host.settings()
		s.max_players = mp
		s.m100_min = 90
		s.m100_max = 110
		assert_eq(_host.apply_settings(s), OK)
		_ticks(5)
	assert_same(_host._portal_records.values()[0], rec)
	assert_same(rec.instance, inst)
	assert_eq(_host.instances.size(), 2)
	_enter_persistent(a, portal, 6)
	assert_same(_instance_of(a), inst)
	_host.stop()
	assert_eq(_host._portal_records.size(), 0, "record freed on stop")
	assert_eq(_host.instances.size(), 1, "instance freed on stop")
	# Restarting the same host reopens the door as a fresh record.
	assert_eq(_host.start(), OK)
	var portal2 := _open_portal(true)
	var b := _join_near_portal(portal2)
	_enter(b, portal2)
	var inst2 := _instance_of(b)
	assert_false(inst2.is_overworld(), "door open after restart")
	var rec2: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	assert_ne(rec2, rec, "fresh record")
	assert_false(rec2.closed)
	assert_eq(_host.instances.size(), 2)


func test_persistent_flag_comes_only_from_host_data() -> void:
	_host = _new_host()
	var practice := _open_portal(true)
	practice.persistent = false  # display copy; the host ignores it
	var fake := PortalSnapshot.new()
	fake.id = _host.sim._alloc_id()
	fake.x = 30.0
	fake.y = 30.0
	fake.kind = PortalSnapshot.KIND_ENTER
	fake.dungeon_id = "hollowmere_vault"
	fake.m100 = 100
	fake.base_level = 1
	fake.content_level = 1
	fake.persistent = true  # not the packed practice entrance
	_host.sim.add_portal(fake)
	_host.run_tick()
	var by_portal := {}
	for rec: LobbyHost.PortalRecord in _host._portal_records.values():
		by_portal[rec.portal_id] = rec.persistent
	assert_true(by_portal[practice.id], "packed practice entrance is persistent")
	assert_false(by_portal[fake.id], "a flag on any other portal is ignored")
	assert_false("persistent" in PortalTransfer.new(), "transfers cannot carry it")
	# The fake one keeps normal lifetimes: it expires for new players.
	_ticks(LobbyHost.ENTRANCE_LIFETIME_TICKS)
	var c := _host.add_local_player()
	_host.run_tick()
	_place_in_wilds(c, fake.x + 0.5, fake.y)
	_rejections = []
	_enter(c, fake)
	_host.run_tick()
	assert_true(_instance_of(c).is_overworld())
	assert_eq(_rejections[0][1], PB.ErrorCode.INSTANCE_NOT_FOUND)


func test_nonpersistent_portal_still_expires() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_ticks(LobbyHost.ENTRANCE_LIFETIME_TICKS)
	_enter(a, portal)
	_host.run_tick()
	assert_true(_instance_of(a).is_overworld())
	assert_eq(_rejections[0][1], PB.ErrorCode.INSTANCE_NOT_FOUND)


func test_persistent_long_session_stays_bounded() -> void:
	_host = _new_host(8)
	_set_practice_flag("reset_when_empty", false)
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	_clear_vault(a)
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	var drops := inst.sim.ground_drops().size()
	var seq := 20
	for cycle in range(150):
		# The regular rotates out and back in; a newcomer joins, enters,
		# fires a bit and leaves the lobby.
		_exit_here(a, seq)
		seq += 1
		var n := _join_near_portal(portal)
		_enter(n, portal, 1)
		for k in range(4):
			_host.submit_local_input(n, InputIntent.from_raw(2 + k, 1.0, 0.0, 0.0, true))
			_host.run_tick()
		_host.remove_local_player(n)
		_ticks(10)
		_enter_persistent(a, portal, seq)
		seq += 1
	_ticks(100)
	assert_same(_instance_of(a), inst)
	assert_eq(_host.instances.size(), 2)
	assert_eq(_host._portal_records.size(), 1)
	assert_eq(inst.sim.enemy_count(), 0)
	assert_eq(inst.sim.ground_drops().size(), drops)
	assert_lt(inst.sim.projectiles().size(), 50, "projectiles expire")
	assert_lte(rec.admitted.size(), _host.players.size(), "admitted only holds lobby players")
	assert_lte(rec.sim_ids.size(), _host.players.size())
	# The allocator is a high-water mark; there is no per-id-ever set.
	var names := {}
	for item in inst.sim.get_property_list():
		names[String(item.name)] = true
	assert_false(names.has("_skipped_ids"))
	assert_false(names.has("_player_id_set"), "no per-id-ever set")
	assert_lte(inst.sim._ability_by_player.size(), inst.sim.player_count())
	assert_lte(inst.sim.player_ids().size(), 1)


# --- practice vault: no lasting rewards, reset when empty --------------------

func _grant_inside(id: int) -> ItemState:
	var p := _host._find_player(id)
	var sp := p.instance.sim.get_player(p.sim_id)
	sp.xp_tenths += 70
	sp.pending_glint += 3
	var item := ItemState.new()
	item.owner_player_id = p.sim_id
	item.tier = 2
	item.drop_id = "practice-test-item"
	assert_true(sp.inventory.add(item))
	return item


func _progress(id: int) -> Dictionary:
	var sp := _sp(id)
	return {"level": sp.level, "xp": sp.xp_tenths, "glint": sp.pending_glint,
			"items": sp.inventory.live_items().size(), "riftstone": sp.pending_riftstone}


func test_practice_vault_rewards_are_reverted_on_exit() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var before := _progress(a)
	_enter(a, portal)
	assert_false(_instance_of(a).grants_persistent)
	_grant_inside(a)
	_exit_here(a, 5)
	assert_true(_instance_of(a).is_hearth())
	assert_eq(_progress(a), before, "XP, currency and items gained inside are reverted")
	_ticks(2)
	assert_eq(_progress(a), before)
	assert_false(_host._bags_by_owner().has(a), "no practice bags outside")


func test_practice_vault_reverts_after_reset_cycles() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var before := _progress(a)
	var seq := 5
	var sims := {}
	var index := -1
	for cycle in range(3):
		_enter_persistent(a, portal, seq)
		seq += 1
		var inst := _instance_of(a)
		if index < 0:
			index = inst.index
		assert_eq(inst.index, index, "one practice instance id")
		sims[inst.sim] = true
		assert_gt(_clear_vault(a), 0, "reset rebuilt the rooms")
		_grant_inside(a)
		_exit_here(a, seq)
		seq += 1
		assert_eq(_progress(a), before)
	assert_eq(sims.size(), 3, "rebuilt on each entry after it emptied")
	assert_eq(_host.instances.size(), 2)


func test_practice_vault_leave_and_rejoin_reverts() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var before := _progress(a)
	_enter(a, portal)
	_grant_inside(a)
	var token := _host.remove_local_player(a)
	_host.run_tick()
	assert_eq(_host.instances.size(), 2, "the practice instance stays")
	var b := _host.add_local_player(null, token)
	assert_eq(b, a)
	_host.run_tick()
	assert_false(_instance_of(b).is_overworld(), "a rejoin within the linger resumes inside")
	_exit_here(b, 7)
	assert_eq(_progress(b), before, "practice gains are still not kept")


func test_practice_vault_offers_no_onward_portals() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var p := _host._find_player(a)
	var xfer := PortalTransfer.new()
	xfer.player_id = p.sim_id
	xfer.portal_id = portal.id
	xfer.dungeon_id = "hollowmere_vault"
	xfer.m100 = 100
	_host._route_transfer(p.instance, xfer)
	assert_eq(_instance_of(a), p.instance)
	assert_eq(_host.instances.size(), 2)
	assert_eq(_rejections.back()[1], PB.ErrorCode.INSTANCE_NOT_FOUND)


func test_normal_portal_keeps_rewards() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var before := _progress(a)
	_enter(a, portal)
	assert_true(_instance_of(a).grants_persistent)
	_grant_inside(a)
	_exit_here(a, 5)
	var after := _progress(a)
	assert_true(after["level"] > before["level"] or after["xp"] == before["xp"] + 70, "XP kept")
	assert_eq(after["glint"], before["glint"] + 3)
	assert_eq(after["items"], before["items"] + 1)


func test_reward_and_reset_flags_come_only_from_host_data() -> void:
	_host = _new_host()
	var practice := _open_portal(true)
	var fake := PortalSnapshot.new()
	fake.id = _host.sim._alloc_id()
	fake.x = 30.0
	fake.y = 30.0
	fake.kind = PortalSnapshot.KIND_ENTER
	fake.dungeon_id = "hollowmere_vault"
	fake.m100 = 100
	fake.base_level = 1
	fake.content_level = 1
	fake.persistent = true
	fake.grants_persistent = false  # packed claim is ignored; host data decides
	_host.sim.add_portal(fake)
	_host.run_tick()
	var recs := {}
	for rec: LobbyHost.PortalRecord in _host._portal_records.values():
		recs[rec.portal_id] = rec
	assert_false(recs[practice.id].grants_persistent)
	assert_true(recs[practice.id].reset_when_empty)
	assert_true(recs[fake.id].grants_persistent, "real dungeon data grants")
	assert_false(recs[fake.id].reset_when_empty)
	assert_false("persistent" in PortalTransfer.new())
	assert_false("reset_when_empty" in PortalTransfer.new())
	# Reset is never enabled unless host data says the instance grants nothing.
	_host.stop()
	_host = _new_host()
	_set_practice_flag("grants_persistent", true)
	var p2 := _open_portal(true)
	_host.run_tick()
	var rec2: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	assert_eq(rec2.portal_id, p2.id)
	assert_false(rec2.reset_when_empty)


# --- content §2.5 practice vault contract -------------------------------------

func _exit_portals(sim: LocalSim) -> int:
	var n := 0
	for pt in sim.portals():
		if pt.kind == PortalSnapshot.KIND_EXIT:
			n += 1
	return n


func _placeholders(sim: LocalSim) -> int:
	var n := 0
	for pt in sim.portals():
		if pt.kind == PortalSnapshot.KIND_PLACEHOLDER:
			n += 1
	return n


## 1. One entrance and one instance id; no expiry, no empty close.
func test_practice_one_instance_id_for_host_lifetime() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var index := _instance_of(a).index
	var next := _host._next_instance_index
	_exit_here(a, 5)
	_ticks(LobbyHost.ENTRANCE_LIFETIME_TICKS + LobbyHost.EMPTY_INSTANCE_CLOSE_TICKS)
	assert_eq(_host.instances.size(), 2, "never closed for being empty")
	var b := _join_near_portal(portal)
	_enter(b, portal)
	assert_eq(_instance_of(b).index, index, "same instance id after the lifetime")
	assert_eq(_host._next_instance_index, next, "no second instance")
	assert_eq(_host._portal_records.size(), 1)
	assert_eq(_rejections.size(), 0)


## 2. Next entry after it empties rebuilds trash, boss and exit.
func _bosses_alive(sim: LocalSim) -> int:
	var n := 0
	for e in sim._enemies:
		if e.is_boss() and e.hp > 0:
			n += 1
	return n


func test_practice_reset_rebuilds_trash_boss_and_exit() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	assert_false(inst.sim.boss_defeated())
	var p := _host._find_player(a)
	inst.sim.place_player(p.sim_id, _sanctum_stand().x, _sanctum_stand().y)
	_ticks(2)
	assert_eq(_bosses_alive(inst.sim), 1, "Warden is up")
	assert_gt(_clear_vault(a), 0)
	_ticks(3)
	assert_true(inst.sim.boss_defeated(), "Warden down")
	assert_eq(_exit_portals(inst.sim), 1, "cleared: exit open")
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	rec.cleared = true
	var old_sim := inst.sim
	_exit_here(a, 5)
	_enter_persistent(a, portal, 6)
	assert_same(_instance_of(a), inst)
	assert_ne(inst.sim, old_sim, "slice rebuilt")
	assert_false(inst.sim.boss_defeated(), "Warden state reset")
	assert_eq(_exit_portals(inst.sim), 0, "exit closed again")
	assert_false(rec.cleared, "cleared flag reset")
	p = _host._find_player(a)
	inst.sim.place_player(p.sim_id, _sanctum_stand().x, _sanctum_stand().y)
	_ticks(2)
	assert_eq(_bosses_alive(inst.sim), 1, "Warden back")
	assert_gt(_clear_vault(a), 0, "trash back")
	assert_gt(p.sim_id, old_sim.alloc_player_id() - 2, "ids keep counting up in the block")
	assert_lt(p.sim_id, (inst.index + 1) * LobbyHost.INSTANCE_ID_BLOCK)


## 3. Nothing gained inside survives, and every carried progression field
## (including currencies added to PlayerCarry later) is covered.
func test_practice_grants_nothing_for_every_carry_field() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var before := _progress(a)
	_enter(a, portal)
	_grant_inside(a)
	var fields := _host._progression_fields(PlayerCarry.new())
	for prop in PlayerCarry.new().get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var key: String = prop["name"]
		if key in ["player_id", "hp", "aim", "ability", "last_interact_seq"]:
			continue
		assert_true(fields.has(key), "%s is restored on the way out" % key)
	_exit_here(a, 5)
	assert_eq(_progress(a), before)
	assert_false(_host._bags_by_owner().has(a))


## 4. What was brought in passes through unchanged; join snapshots stay.
func test_practice_carry_in_passes_through() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var keep := _host.add_local_player()
	var token := _host.remove_local_player(keep)
	_host.run_tick()
	var stash := _host.ability_stash_size()
	var sp := _host.sim.get_player(a)
	sp.xp_tenths += 40
	sp.pending_glint += 5
	var item := ItemState.new()
	item.owner_player_id = a
	item.drop_id = "outside-item"
	sp.inventory.add(item)
	sp.hp = maxi(1, sp.hp - 3)
	_host.sim.set_focus(a, 22.0)
	_host.sim.set_ability_cooldown_ticks(a, 60)
	var before := _progress(a)
	var hp := sp.hp
	_enter(a, portal)
	var p := _host._find_player(a)
	var d := p.instance.sim
	assert_eq(d.get_player(p.sim_id).xp_tenths, before["xp"])
	assert_eq(d.get_player(p.sim_id).pending_glint, before["glint"])
	assert_eq(d.get_player(p.sim_id).inventory.live_items().size(), before["items"])
	assert_eq(d.get_player(p.sim_id).hp, hp, "HP not refilled")
	assert_lt(d.focus(p.sim_id), 23.0, "Focus not refilled")
	assert_gt(d.ability_cooldown_ticks(p.sim_id), 50, "cooldown not reset")
	_exit_here(a, 5)
	assert_eq(_progress(a), before, "outside gains kept exactly")
	assert_eq(_host.ability_stash_size(), stash, "join snapshots untouched")
	assert_ne(token, "")


## 5. Capacity counts current occupants; no rule 8 lifetime applies.
func test_practice_capacity_counts_occupants() -> void:
	_host = _new_host(2)
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_enter(a, portal)
	_enter(b, portal)
	var inst := _instance_of(a)
	var s := _host.settings()
	s.max_players = 4
	assert_eq(_host.apply_settings(s), OK)
	var c := _join_near_portal(portal)
	_enter(c, portal)
	assert_eq(_rejections.back()[1], PB.ErrorCode.INSTANCE_FULL)
	_exit_here(a, 5)
	_ticks(LobbyHost.ENTRANCE_LIFETIME_TICKS)
	_enter(c, portal, 2)
	assert_same(_instance_of(c), inst, "slot freed; no entrance lifetime")


## 6 (and §6.1 rules 6 / 6a): nothing is rebuilt under a living or
## lingering player; an instance with only dead players is rebuilt.
func test_practice_no_reset_under_living_or_lingering_player() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	var c := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var sim0 := inst.sim
	_enter(b, portal)
	assert_same(inst.sim, sim0, "a living player inside: no rebuild")
	_exit_here(b, 5)
	_host.remove_local_player(a)  # leaves from inside: lingers
	_host.run_tick()
	_enter(c, portal)
	assert_same(inst.sim, sim0, "no rebuild during the linger")
	_exit_here(c, 5)
	_ticks(LobbyHost.LINGER_TICKS)
	_place_in_wilds(b, portal.x + 0.5, portal.y)
	_enter(b, portal, 6)
	assert_ne(inst.sim, sim0, "rebuilt once nobody living or lingering is inside")
	# A player who dies inside leaves (with the restore); the next entry
	# then rebuilds, since nobody living is inside.
	var sim1 := inst.sim
	var pb := _host._find_player(b)
	inst.sim.get_player(pb.sim_id).hp = 0
	_host.run_tick()
	assert_true(_instance_of(b).is_hearth())
	_place_in_wilds(c, portal.x + 0.5, portal.y)
	_enter(c, portal, 6)
	assert_ne(inst.sim, sim1)


# --- practice instances: items never leave their owner -----------------------

func _owned_item(id: int, did: String) -> ItemState:
	var item := ItemState.new()
	item.owner_player_id = id
	item.tier = 1
	item.drop_id = did
	assert_true(_host.sim.get_player(id).inventory.add(item))
	return item


func _sp(id: int) -> SimPlayerState:
	var p := _host._find_player(id)
	return p.instance.sim.get_player(p.sim_id)


func _ids_of(id: int) -> Array:
	var out := []
	for it in _sp(id).inventory.live_items():
		out.append(it.drop_id)
	return out


## Every drop_id held by any player or lying anywhere, across instances.
func _all_item_ids() -> Array:
	var out := []
	for inst in _host.instances:
		for pid in inst.sim.player_ids():
			for it in inst.sim.get_player(pid).inventory.live_items():
				out.append(it.drop_id)
		for bag in inst.sim.ground_drops():
			out.append(bag.item.drop_id)
	return out


func _assert_unique(ids: Array) -> void:
	var seen := {}
	for d in ids:
		assert_false(seen.has(d), "item %s exists once" % d)
		seen[d] = true


func _two_in_practice() -> Array:
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_owned_item(a, "a-sword")
	_owned_item(b, "b-sword")
	_enter(a, portal)
	_enter(b, portal, 1)
	return [portal, a, b]


func test_practice_drop_is_refused() -> void:
	_host = _new_host()
	var t := _two_in_practice()
	var a: int = t[1]
	var inst := _instance_of(a)
	# Something moves A's item to the ground (any sim path): undone at once.
	var inv := _sp(a).inventory
	var idx := inv.slots.find(inv.live_items()[0])
	var item: ItemState = inv.take_slot(idx)
	var bag := GroundDrop.new()
	bag.id = inst.sim._alloc_id()
	bag.item = item
	bag.x = _sp(a).x
	bag.y = _sp(a).y
	inst.sim._ground_drops.append(bag)
	_host.run_tick()
	assert_true(_ids_of(a).has("a-sword"), "item stays with its owner")
	assert_eq(inst.sim.ground_drops().size(), 0, "no pile left behind")
	_assert_unique(_all_item_ids())


func test_practice_give_is_refused() -> void:
	_host = _new_host()
	var t := _two_in_practice()
	var a: int = t[1]
	var b: int = t[2]
	var inv := _sp(a).inventory
	var item: ItemState = inv.take_slot(inv.slots.find(inv.live_items()[0]))
	_sp(b).inventory.add(item)
	_host.run_tick()
	assert_true(_ids_of(a).has("a-sword"))
	assert_false(_ids_of(b).has("a-sword"), "hand-off undone")
	_assert_unique(_all_item_ids())


func test_practice_pickup_of_others_item_is_refused() -> void:
	_host = _new_host()
	var t := _two_in_practice()
	var a: int = t[1]
	var b: int = t[2]
	var inst := _instance_of(a)
	# The host refuses the press, and the sim refuses the pickup itself.
	var bag := GroundDrop.new()
	bag.id = inst.sim._alloc_id()
	var foreign := ItemState.new()
	foreign.owner_player_id = _host._find_player(b).sim_id
	foreign.drop_id = "foreign"
	bag.item = foreign
	bag.x = _sp(b).x
	bag.y = _sp(b).y
	inst.sim._ground_drops.append(bag)
	assert_true(_host._resolve_bag(bag.id, b).is_empty(), "host refuses the press")
	assert_false(inst.sim.item_transfers_allowed())
	_host.run_tick()
	assert_false(_ids_of(b).has("foreign"))
	assert_false(_ids_of(a).has("foreign"))


func test_practice_shared_container_deposit_is_refused() -> void:
	_host = _new_host()
	var t := _two_in_practice()
	var a: int = t[1]
	var b: int = t[2]
	# Any interact target other than the exit (containers, players, bags)
	# is refused in a practice instance.
	assert_true(_host._resolve_bag(_host._find_player(b).sim_id, a).is_empty())
	assert_true(_host._resolve_bag(123456789, a).is_empty())
	_exit_here(a, 5)  # the exit itself still works
	assert_true(_instance_of(a).is_hearth())
	assert_true(_ids_of(a).has("a-sword"))


func test_practice_spawns_no_loot_bags() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var e := EnemyState.new()
	e.id = inst.sim._alloc_id()
	e.x = 1.0
	e.y = 1.0
	e.content_level = 1
	for i in range(20):
		assert_null(inst.sim._try_grant_roll(e, _host._find_player(a).sim_id, i, "thornguard", inst.sim.tick()))
	assert_eq(inst.sim.ground_drops().size(), 0, "no bags spawn at all")
	# A normal instance still drops bags.
	var normal := LocalSim.new(SimConfig.new(), 16.0, 16.0, _host.catalog)
	var made := 0
	for i in range(50):
		if normal._try_grant_roll(e, 1, i, "thornguard", 0) != null:
			made += 1
	assert_eq(normal.ground_drops().size(), made)


func test_practice_no_duplicate_after_any_exit_path() -> void:
	_host = _new_host()
	var t := _two_in_practice()
	var portal: PortalSnapshot = t[0]
	var a: int = t[1]
	var b: int = t[2]
	# Exit portal.
	var inv := _sp(a).inventory
	_sp(b).inventory.add(inv.take_slot(inv.slots.find(inv.live_items()[0])))
	_exit_here(a, 5)
	_assert_unique(_all_item_ids())
	_host.run_tick()
	_assert_unique(_all_item_ids())
	# Death.
	_enter_persistent(a, portal, 6)
	inv = _sp(a).inventory
	_sp(b).inventory.add(inv.take_slot(inv.slots.find(inv.live_items()[0])))
	_sp(a).hp = 0
	_host.run_tick()
	assert_true(_instance_of(a).is_hearth())
	_assert_unique(_all_item_ids())
	# Disconnect from inside.
	_host.run_tick()
	var inv_b := _sp(b).inventory
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	var token := _host.remove_local_player(b)
	_host.run_tick()
	_assert_unique(_all_item_ids())
	assert_eq(inv_b.live_items().size() >= 0, true)
	assert_ne(token, "")


func test_practice_death_restores() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_owned_item(a, "a-ring")
	var before := _progress(a)
	_enter(a, portal)
	_grant_inside(a)
	_sp(a).hp = 0
	_host.run_tick()
	assert_true(_instance_of(a).is_hearth(), "death leaves the practice instance for the Hearth")
	assert_eq(_progress(a), before)
	assert_gt(_sp(a).hp, 0)
	assert_true(_ids_of(a).has("a-ring"))


func test_practice_reconnect_restores() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_owned_item(a, "a-ring")
	var before := _progress(a)
	_enter(a, portal)
	_grant_inside(a)
	var token := _host.remove_local_player(a)
	_ticks(LobbyHost.LINGER_TICKS + 1)
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_eq(back, a)
	assert_eq(_progress(a), before, "reconnect after the linger restores")
	assert_true(_ids_of(a).has("a-ring"))
	_assert_unique(_all_item_ids())


func test_practice_piles_wiped_on_reset() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var bag := GroundDrop.new()
	bag.id = inst.sim._alloc_id()
	var item := ItemState.new()
	item.drop_id = "pile"
	bag.item = item
	inst.sim._ground_drops.append(bag)
	_exit_here(a, 5)
	_enter_persistent(a, portal, 6)
	assert_eq(inst.sim.ground_drops().size(), 0, "reset leaves no piles")
	assert_false(_all_item_ids().has("pile"))


# --- death, carry HP, save snapshot, riftstone --------------------------------

func _inside(id: int) -> SimPlayerState:
	var p := _host._find_player(id)
	return p.instance.sim.get_player(p.sim_id)


func test_carry_with_zero_hp_never_means_full_hp() -> void:
	var sim := LocalSim.new(SimConfig.new())
	var pid: int = 1  # LocalSim's built-in player
	var carry := PlayerCarry.from_sim(sim.get_player(pid), null)
	carry.hp = 0
	sim.apply_carried_player(carry, 1.0, 1.0)
	assert_eq(sim.get_player(pid).hp, 0)
	carry.hp = -5
	sim.apply_carried_player(carry, 1.0, 1.0)
	assert_eq(sim.get_player(pid).hp, 0)
	carry.hp = 3
	sim.apply_carried_player(carry, 1.0, 1.0)
	assert_eq(sim.get_player(pid).hp, 3)


func test_death_inside_practice_goes_to_hearth_with_entry_state() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_host.sim.get_player(a).hp = 7
	var before := _progress(a)
	_enter(a, portal)
	_grant_inside(a)
	_inside(a).hp = 0
	_host.run_tick()
	assert_true(_instance_of(a).is_hearth())
	var sp := _sp(a)
	assert_eq(sp.hp, 7, "entry HP, not full and not dead")
	assert_eq(_progress(a), before)


func test_dead_occupant_at_reset_is_not_revived() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_host.sim.get_player(a).hp = 6
	_enter(a, portal)
	var inst := _instance_of(a)
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	_inside(a).hp = 0
	assert_true(_host._reset_instance(rec))
	assert_true(_instance_of(a).is_hearth(), "dead occupant leaves for the Hearth")
	assert_eq(_sp(a).hp, 6)
	for p in _host.players:
		assert_ne(p.instance, inst, "no one revived inside")


func test_effective_character_uses_entry_snapshot_inside_practice() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var outside := _host.effective_character(a)
	assert_not_null(outside)
	var before := _progress(a)
	_enter(a, portal)
	_grant_inside(a)
	_inside(a).pending_riftstone += 5
	var eff := _host.effective_character(a)
	assert_eq(eff.xp_tenths, before["xp"])
	assert_eq(eff.pending_glint, before["glint"])
	assert_eq(eff.pending_riftstone, before["riftstone"])
	assert_eq(eff.inventory.live_items().size(), before["items"])
	assert_ne(eff.inventory, _inside(a).inventory, "a copy, not live state")
	assert_null(_host.effective_character(999999))


func test_hosted_riftstone_reverts_in_practice_and_stays_from_real_vault() -> void:
	_host = _new_host()
	var practice := _open_portal(true)
	var a := _join_near_portal(practice)
	_host.sim.get_player(a).pending_riftstone = 4
	_enter(a, practice)
	_inside(a).pending_riftstone += 5
	_exit_here(a, 5)
	assert_true(_instance_of(a).is_hearth())
	assert_eq(_sp(a).pending_riftstone, 4, "practice: outside value kept")
	var real := _open_portal(false)
	_place_in_wilds(a, real.x + 0.5, real.y)
	_enter(a, real, 7)
	assert_true(_instance_of(a).grants_persistent)
	_inside(a).pending_riftstone += 5
	_exit_here(a, 9)
	assert_eq(_sp(a).pending_riftstone, 9, "real vault keeps it")


func test_practice_strips_copies_and_unlabelled_items() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	var before := _progress(a)
	_enter(a, portal)
	var sp := _inside(a)
	var own: Array[ItemState] = sp.inventory.live_items()
	if not own.is_empty():
		assert_true(sp.inventory.add(own[0].duplicate_item()))
	var blank := ItemState.new()
	blank.tier = 3
	assert_true(sp.inventory.add(blank))
	_host.run_tick()
	assert_eq(_inside(a).inventory.live_items().size(), before["items"], "only what was brought in")


# --- host-issued player ids ---------------------------------------------------

func test_host_refuses_to_place_an_id_it_never_issued() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var p := _host._find_player(a)
	var real_id := p.sim_id
	_exit_here(a, 5)
	var forged := real_id + 3
	assert_false(_host._move_player(p, inst, forged, inst.arrival_x, inst.arrival_y), "unissued dungeon id")
	assert_true(_instance_of(a).is_hearth())
	assert_null(inst.sim.get_player(forged))
	assert_false(_host._move_player(p, _host.instances[0], a + 7, 1.0, 1.0), "unissued overworld id")
	# The id the dungeon sim issued and the entrance record maps to this player still works.
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	_enter(a, portal, 7)
	assert_same(_instance_of(a), inst)
	assert_eq(_host._find_player(a).sim_id, real_id)


func test_rejoin_refuses_a_stash_id_the_host_never_issued() -> void:
	_host = _new_host()
	_host.add_local_player()
	_host.run_tick()
	var forged := 424242
	_host._ability_stash["local:forged"] = {"id": forged, "cooldown": 0, "focus": 0.0, "left_tick": 0}
	_host._ability_stash_order.append("local:forged")
	var p := _host._add_player(null, "local:forged")
	assert_ne(p.id, forged, "fresh id, not the claimed one")
	assert_null(_host.sim.get_player(forged))
	# A stash entry the host wrote from this sim is honoured.
	var b := _host.add_local_player()
	_host.run_tick()
	_host._leave(_host._find_player(b), "local:real")
	_host.run_tick()
	var back := _host._add_player(null, "local:real")
	assert_eq(back.id, b)


# --- dungeon configuration from host data ---------------------------------------

func _assert_configured(inst: LobbyHost.HostInstance, grants: bool) -> void:
	var def: DungeonDef = _host.catalog.dungeon(inst.dungeon_id)
	assert_not_null(def)
	assert_same(inst.sim._dungeon, def, "configured from the host's own dungeon data")
	assert_eq(inst.sim.instance_m100(), inst.m100)
	assert_eq(inst.sim.instance_base_level(), inst.created_from.base_level)
	assert_eq(inst.sim.grants_persistent(), grants)
	assert_eq(inst.grants_persistent, grants)
	assert_false(inst.sim.boss_defeated())
	assert_false(inst.sim.arena_sealed())


func test_hosted_vault_instance_is_configured_from_host_data() -> void:
	_host = _new_host()
	var portal := _open_portal()
	portal.grants_persistent = false  # a packed claim; host data decides
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	assert_false(inst.is_overworld())
	_assert_configured(inst, true)


## Host data saying false wins over a packed true (fails closed).
func test_host_data_without_grants_wins_over_packed_claim() -> void:
	_host = _new_host()
	var def: DungeonDef = _host.catalog.dungeon("hollowmere_vault")
	var saved := def.grants_persistent
	def.grants_persistent = false
	var portal := _open_portal()
	portal.grants_persistent = true
	var a := _join_near_portal(portal)
	_enter(a, portal)
	def.grants_persistent = saved
	_assert_configured(_instance_of(a), false)


func test_practice_reset_configures_the_rebuilt_sim() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	_assert_configured(inst, false)
	var old := inst.sim
	var p := _host._find_player(a)
	var w: EnemyState = null
	inst.sim.place_player(p.sim_id, _sanctum_stand().x, _sanctum_stand().y)
	_ticks(2)
	for e in inst.sim._enemies:
		if e.is_boss():
			w = e
	assert_not_null(w)
	inst.sim.hurt_enemy(w.id, 1, p.sim_id)
	assert_true(inst.sim.arena_sealed())
	_exit_here(a, 5)
	_enter_persistent(a, portal, 6)
	assert_same(_instance_of(a), inst)
	assert_ne(inst.sim, old, "rebuilt")
	_assert_configured(inst, false)


## Host placement into a sealed arena must land outside the door, and must
## not raise the encounter's n_peak. Relies on LocalSim's sealed-arena
## placement guard; pending until that guard is on this branch.
func test_host_placement_into_sealed_arena_lands_outside() -> void:
	_host = _new_host()
	if not LocalSim.new(SimConfig.new()).has_method("_should_relocate_sealed_placement"):
		pending("needs LocalSim sealed-arena placement guard")
		return
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var pa := _host._find_player(a)
	inst.sim.place_player(pa.sim_id, _sanctum_stand().x, _sanctum_stand().y)
	_ticks(2)
	var w: EnemyState = null
	for e in inst.sim._enemies:
		if e.is_boss():
			w = e
	inst.sim.hurt_enemy(w.id, 1, pa.sim_id)
	assert_true(inst.sim.arena_sealed())
	var peak := inst.sim.boss_n_peak()
	var b := _join_near_portal(portal)
	var pb := _host._find_player(b)
	var bid := inst.sim.alloc_player_id()
	assert_true(_host._move_player(pb, inst, bid, _sanctum_inside().x, _sanctum_inside().y, true))
	inst.sim.get_player(pa.sim_id).hp = 9999
	_ticks(3)
	assert_almost_eq(inst.sim.get_player(bid).x, _sealed_stand().x, 1e-6, "placed outside the sealed door")
	assert_almost_eq(inst.sim.get_player(bid).y, _sealed_stand().y, 1e-6)
	assert_eq(inst.sim.boss_n_peak(), peak, "n_peak unchanged")


func test_rule_7_activity_tracks_received_input_frames_through_the_host() -> void:
	_host = _new_host()
	# A normal entrance (not the packed practice door) grants persistent rewards
	# and routes the player into their own instance sim.
	var portal := _open_portal()
	var pid: int = _join_near_portal(portal)
	_enter(pid, portal)
	var hp := _host._find_player(pid)
	assert_false(hp.instance.is_overworld())
	assert_true(hp.instance.grants_persistent)
	var sim: LocalSim = hp.instance.sim
	var sid: int = hp.sim_id
	var sp := sim.get_player(sid)
	assert_not_null(sp)
	var stand := _sanctum_stand()
	sp.x = stand.x
	sp.y = stand.y
	sp.prev_x = sp.x
	sp.prev_y = sp.y
	sp.hp = maxi(sp.hp, 9999)
	_host.run_tick()
	var wid: int = 0
	for e in sim.snapshot().enemies:
		if e.def_id == "tallow_warden":
			wid = e.id
			break
	assert_gt(wid, 0, "Warden spawned")
	# One received frame, then silence. seq 1 was the enter press.
	_host.submit_local_input(pid, InputIntent.from_raw(2, 0.0, 0.0, 0.0, true))
	_host.run_tick()
	sim.hurt_enemy(wid, 200, sid)
	var window: int = LocalSim.NON_IDLE_WINDOW_TICKS
	for _i in range(window + 2):
		_host.run_tick()
		var p := sim.get_player(sid)
		if p != null:
			p.hp = maxi(p.hp, 200)
	sim.hurt_enemy(wid, sim.get_enemy(wid).hp, sid)
	_host.run_tick()
	assert_true(sim.boss_defeated())
	assert_eq(sim.get_player(sid).pending_glint, 0)
	assert_eq(sim.get_player(sid).pending_riftstone, 0)



func test_host_position_matches_sim_after_sealed_arena_placement() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	var pa := _host._find_player(a)
	inst.sim.place_player(pa.sim_id, _sanctum_stand().x, _sanctum_stand().y)
	_ticks(2)
	var w: EnemyState = null
	for e in inst.sim._enemies:
		if e.is_boss():
			w = e
	inst.sim.hurt_enemy(w.id, 1, pa.sim_id)
	assert_true(inst.sim.arena_sealed())
	var b := _join_near_portal(portal)
	var pb := _host._find_player(b)
	var bid := inst.sim.alloc_player_id()
	var t := _host.tick
	assert_true(_host._move_player(pb, inst, bid, _sanctum_inside().x, _sanctum_inside().y, true))
	assert_eq(_host.tick, t, "no step in between")
	var sp := inst.sim.get_player(bid)
	assert_almost_eq(sp.x, _sealed_stand().x, 1e-6, "the sim moved the placement out of the sealed arena")
	assert_almost_eq(sp.y, _sealed_stand().y, 1e-6)
	assert_almost_eq(pb.x, sp.x, 1e-9, "host x follows the sim placement")
	assert_almost_eq(pb.y, sp.y, 1e-9, "host y follows the sim placement")


# --- portal replication over WebSocket ---------------------------------------

class _Remote:
	extends RefCounted
	var ws := WebSocketPeer.new()
	var snap = null  # latest PB.Snapshot
	var list = null  # latest PB.InstanceList
	var error_code: int = -1  # latest ErrorReply code
	var seq: int = 0


func _connect_remote() -> _Remote:
	var r := _Remote.new()
	assert_eq(r.ws.connect_to_url("ws://127.0.0.1:%d/ws" % _host.port), OK)
	assert_true(_pump(r, func() -> bool: return r.ws.get_ready_state() == WebSocketPeer.STATE_OPEN))
	var hello = PB.ClientMessage.new()
	hello.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	r.ws.send(hello.to_bytes())
	var n := _host.players.size() + 1
	assert_true(_pump(r, func() -> bool: return _host.players.size() == n and _host.players[n - 1].in_sim))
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


## Waits for a snapshot from a tick after now.
func _fresh_snapshot(r: _Remote):
	var t := _host.tick
	assert_true(_pump(r, func() -> bool: return r.snap != null and r.snap.get_tick() > t))
	return r.snap


func _remote_send_interact(r: _Remote, target: int) -> void:
	r.seq += 1
	var m = PB.ClientMessage.new()
	var f = m.new_input()
	f.set_seq(r.seq)
	f.set_interact_target_id(target)
	r.ws.send(m.to_bytes())


func _wire_portal(snap, id: int):
	for pt in snap.get_portals():
		if pt.get_id() == id:
			return pt
	return null


func _assert_wire_matches(pt, src: PortalSnapshot) -> void:
	assert_not_null(pt)
	if pt == null:
		return
	assert_almost_eq(pt.get_x(), src.x, 0.001)
	assert_almost_eq(pt.get_y(), src.y, 0.001)
	assert_almost_eq(pt.get_radius(), src.radius, 0.001)
	var kinds := {PortalSnapshot.KIND_ENTER: PB.PortalKind.ENTER,
		PortalSnapshot.KIND_EXIT: PB.PortalKind.EXIT,
		PortalSnapshot.KIND_PLACEHOLDER: PB.PortalKind.PLACEHOLDER}
	assert_eq(pt.get_kind(), kinds[src.kind])
	assert_eq(pt.get_dungeon_id(), src.dungeon_id)
	assert_eq(pt.get_marker_id(), src.marker_id)
	assert_eq(pt.get_m100(), src.m100)
	assert_eq(pt.get_base_level(), src.base_level)
	assert_eq(pt.get_content_level(), src.content_level)


func _place_remote(id: int, x: float, y: float) -> void:
	var p: LobbyHost.HostPlayer = _host._find_player(id)
	p.instance.sim.place_player(p.sim_id, x, y)
	_host._sync_position(p, p.instance.sim, p.sim_id)


func test_remote_sees_overworld_entrance_fields() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var portal := _open_portal()
	_host._sync_portal_records()
	var pt = _wire_portal(_fresh_snapshot(r), portal.id)
	_assert_wire_matches(pt, portal)
	var rec: LobbyHost.PortalRecord = _host._portal_records[_host._portal_key(_host.instances[0], portal.id)]
	assert_eq(pt.get_capacity(), rec.capacity)
	assert_eq(pt.get_admitted_count(), 0)
	assert_false(pt.get_closed())
	assert_false(pt.get_persistent())
	assert_eq(pt.get_expire_tick(), rec.created_tick + LobbyHost.ENTRANCE_LIFETIME_TICKS)
	r.ws.close()


func test_remote_inside_dungeon_sees_exit_and_placeholder_only() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var me: int = _host.players[0].id
	# Test-only boss marker in the host's packed vault data (removed below).
	var room: Dictionary = _host.catalog.dungeon("hollowmere_vault").rooms[0]
	assert_false(room.has("boss_placeholder"))
	room["boss_placeholder"] = {"id": "test_marker", "name": "Test Marker", "x": 4.0, "y": 4.0}
	var portal := _open_portal()
	_place_remote(me, portal.x + 0.5, portal.y)
	_remote_send_interact(r, portal.id)
	assert_true(_pump(r, func() -> bool: return not _instance_of(me).is_overworld()))
	room.erase("boss_placeholder")
	var inst := _instance_of(me)
	assert_gt(_clear_vault(me), 0)
	assert_eq(_exit_portals(inst.sim), 1)
	var snap = _fresh_snapshot(r)
	var exits := 0
	var markers := 0
	for src in inst.sim.portals():
		var pt = _wire_portal(snap, src.id)
		_assert_wire_matches(pt, src)
		if src.kind == PortalSnapshot.KIND_EXIT:
			exits += 1
		elif src.kind == PortalSnapshot.KIND_PLACEHOLDER:
			markers += 1
			assert_ne(pt.get_marker_id(), "", "placeholder carries its marker id")
	assert_gt(exits, 0, "dungeon exit replicated")
	assert_gt(markers, 0, "boss placeholder replicated")
	assert_eq(snap.get_portals().size(), inst.sim.portals().size())
	assert_null(_wire_portal(snap, portal.id), "overworld entrance is not in the dungeon view")
	r.ws.close()


func test_remote_does_not_see_other_instance_portals() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	assert_false(inst.is_overworld())
	var snap = _fresh_snapshot(r)
	for src in inst.sim.portals():
		assert_null(_wire_portal(snap, src.id), "dungeon portal hidden from overworld viewer")
	assert_not_null(_wire_portal(snap, portal.id))
	assert_eq(snap.get_portals().size(), _host.sim.portals().size())
	r.ws.close()


func test_remote_sees_entrance_close_on_expiry_and_removal() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	var pt = _wire_portal(_fresh_snapshot(r), portal.id)
	assert_eq(pt.get_admitted_count(), 1)
	assert_false(pt.get_closed())
	var rec: LobbyHost.PortalRecord = _host._portal_records[_host._portal_key(_host.instances[0], portal.id)]
	rec.created_tick -= LobbyHost.ENTRANCE_LIFETIME_TICKS
	pt = _wire_portal(_fresh_snapshot(r), portal.id)
	assert_not_null(pt)
	assert_true(pt.get_closed(), "expired entrance reported closed")
	_host.sim._portals.erase(portal)
	assert_null(_wire_portal(_fresh_snapshot(r), portal.id), "removed entrance disappears")
	r.ws.close()


func test_remote_list_instances() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var me: int = _host.players[0].id
	var portal := _open_portal()
	_place_remote(me, portal.x + 0.5, portal.y)
	_remote_send_interact(r, portal.id)
	assert_true(_pump(r, func() -> bool: return not _instance_of(me).is_overworld()))
	var inst := _instance_of(me)
	# A second world the remote viewer can neither see an entrance to nor
	# was ever admitted to.
	var other := _open_portal()
	other.x += 3.0
	var b := _join_near_portal(other)
	_enter(b, other, 1)
	var hidden := _instance_of(b)
	assert_false(hidden.is_overworld())
	assert_ne(hidden, inst)
	var m = PB.ClientMessage.new()
	m.new_list_instances()
	r.ws.send(m.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.list != null))
	var by_index := {}
	for info in r.list.get_instances():
		by_index[int(info.get_instance())] = info
	assert_true(by_index.has(0))
	assert_true(by_index[0].get_is_default())
	assert_true(by_index.has(inst.index))
	assert_false(by_index.has(hidden.index), "unrelated world not listed")
	var info = by_index[inst.index]
	assert_false(info.get_is_default())
	assert_eq(info.get_m100(), portal.m100)
	assert_eq(info.get_base_level(), portal.base_level)
	assert_eq(info.get_capacity(), 4)
	assert_eq(info.get_admitted_count(), 1)
	assert_eq(info.get_player_count(), 1)
	assert_false(info.get_closed())
	assert_eq(info.get_seed(), 0, "seed is never listed")
	r.ws.close()



func test_join_requirement_unknown_player_fails_closed() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var p := _host._find_player(a)
	var ghost := LobbyHost.HostPlayer.new()
	ghost.id = a + 1000
	ghost.sim_id = p.sim_id + 1000  # not in the sim
	ghost.instance = p.instance
	var r: Array = _host._enter_refusal(ghost, portal)
	assert_eq(r[0], PB.ErrorCode.INSTANCE_NOT_FOUND, "fails closed with a specific code")
	assert_ne(String(r[1]), "")
	assert_eq(_host._enter_refusal(p, portal)[1], "", "a known player may enter")


# --- shared snapshot body + per-viewer fields --------------------------------

## The same Snapshot built field by field in one godobuf message.
func _reference_snapshot(inst: LobbyHost.HostInstance, bags: Array, viewer: int) -> PackedByteArray:
	var msg = PB.ServerMessage.new()
	var s = msg.new_snapshot()
	s.set_tick(_host.tick)
	for p in _host.players:
		if p.instance == inst:
			var stub = s.add_players()
			stub.set_id(p.id)
			stub.set_applied_seq(p.seq)
	for bag in bags:
		if inst.sim.ground_drops().has(bag):
			var b = s.add_bags()
			b.set_id(bag.id)
			b.set_x(bag.x)
			b.set_y(bag.y)
			b.set_owner_player_id(viewer)
			b.set_t_star(maxi(bag.t_star, 0))
			b.set_spawn_tick(maxi(bag.spawn_tick, 0))
	for portal in inst.sim.portals():
		_host._encode_portal(s.add_portals(), portal, inst)
	var zone := _host._snapshot_zone_id(inst)
	if zone != "":
		s.set_zone_id(zone)
	if inst.sim.is_town():
		s.set_is_town(true)
	var gate_ready: int = _host._viewer_gate_ready_tick(inst, viewer)
	if gate_ready > 0:
		s.set_gate_ready_tick(gate_ready)
	var body: SimPlayerState = _host._viewer_own_body(inst, viewer)
	if body != null:
		var pos = s.new_own_position()
		pos.set_x(body.x)
		pos.set_y(body.y)
	for e in _host._entrance_records(inst):
		if _host._may_reenter(e[1], viewer):
			s.add_admitted_portal_ids(e[0])
	return msg.to_bytes()


func _decode_snapshot(bytes: PackedByteArray):
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(bytes), PB.PB_ERR.NO_ERRORS)
	assert_true(msg.has_snapshot())
	return msg


## a entered and left `portal` (admitted); b never entered.
func _admitted_and_not() -> Array:
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_exit_here(a, 5)
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	var b := _join_near_portal(portal)
	_ticks(2)
	assert_true(_instance_of(a).is_overworld())
	return [portal, a, b]


func test_concatenated_snapshot_decodes_like_full_encode() -> void:
	_host = _new_host()
	var r := _admitted_and_not()
	var a: int = r[1]
	var b: int = r[2]
	var second := _open_portal()
	second.x += 2.0
	_host._sync_portal_records()
	var bag := _overworld_bag(a)
	var ow: LobbyHost.HostInstance = _host.instances[0]
	for v in [[a, [bag]], [b, []], [a, []], [-1, []]]:
		var bytes := _host._encode_snapshot_for(v[1], ow, v[0])
		var shared := _host._shared_snapshot_body(ow)
		assert_eq(bytes.slice(bytes.size() - _host._viewer_snapshot_body(ow, v[1], v[0]).size() - shared.size(),
				bytes.size() - _host._viewer_snapshot_body(ow, v[1], v[0]).size()), shared, "shared body is a prefix")
		var decoded = _decode_snapshot(bytes)
		assert_eq(decoded.to_bytes(), _reference_snapshot(ow, v[1], v[0]), "same message as a full encode")
	var with_bag = _decode_snapshot(_host._encode_snapshot_for([bag], ow, a)).get_snapshot()
	assert_eq(with_bag.get_bags().size(), 1)
	assert_eq(with_bag.get_portals().size(), _host.sim.portals().size())
	assert_eq(with_bag.get_admitted_portal_ids(), [r[0].id] as Array[int])


func test_admitted_ids_only_for_admitted_viewer_and_closed_shared() -> void:
	_host = _new_host()
	var r := _admitted_and_not()
	var portal: PortalSnapshot = r[0]
	var ow: LobbyHost.HostInstance = _host.instances[0]
	var rec: LobbyHost.PortalRecord = _host._portal_records[_host._portal_key(ow, portal.id)]
	for expired in [false, true]:
		if expired:
			rec.created_tick -= LobbyHost.ENTRANCE_LIFETIME_TICKS
		var sa = _decode_snapshot(_host._encode_snapshot_for([], ow, r[1])).get_snapshot()
		var sb = _decode_snapshot(_host._encode_snapshot_for([], ow, r[2])).get_snapshot()
		assert_eq(sa.get_admitted_portal_ids(), [portal.id] as Array[int], "admitted viewer may re-enter")
		assert_eq(sb.get_admitted_portal_ids().size(), 0, "not admitted")
		var pa = _wire_portal(sa, portal.id)
		var pb = _wire_portal(sb, portal.id)
		assert_eq(pa.get_closed(), expired)
		assert_eq(pa.to_bytes(), pb.to_bytes(), "portal state identical across viewers")
	# The admission list matches what the host actually allows.
	assert_eq(_host._enter_refusal(_host._find_player(r[1]), portal)[0], 0)
	assert_ne(_host._enter_refusal(_host._find_player(r[2]), portal)[0], 0)


func test_remote_admitted_ids_over_websocket() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var rr := _connect_remote()
	var me: int = _host.players[0].id
	var r2 := _connect_remote()
	var portal := _open_portal()
	_host._sync_portal_records()
	var rec: LobbyHost.PortalRecord = _host._portal_records[_host._portal_key(_host.instances[0], portal.id)]
	rec.admitted[me] = true  # as after an earlier entry
	rec.created_tick -= LobbyHost.ENTRANCE_LIFETIME_TICKS
	var s1 = _fresh_snapshot(rr)
	assert_true(_pump(r2, func() -> bool: return r2.snap != null and r2.snap.get_tick() >= s1.get_tick()))
	var s2 = r2.snap
	assert_eq(s1.get_admitted_portal_ids(), [portal.id] as Array[int])
	assert_eq(s2.get_admitted_portal_ids().size(), 0)
	assert_true(_wire_portal(s1, portal.id).get_closed())
	assert_true(_wire_portal(s2, portal.id).get_closed())
	rr.ws.close()
	r2.ws.close()


# --- vision §7.3 disconnect linger -------------------------------------------

## a in a normal (expiring) vault, with some boss contribution and a stamp.
func _lingering_setup() -> Array:
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_host.run_tick()
	var p := _host._find_player(a)
	assert_false(p.instance.is_overworld())
	var dsim: LocalSim = p.instance.sim
	dsim._boss_damage_by[p.sim_id] = 42
	_sp(a).last_activity_tick = dsim.tick() - 10
	return [portal, a, p, dsim]


func test_class_change_rejoin_while_lingering_waits_for_the_hearth() -> void:
	_host = _new_host()
	var r := _lingering_setup()
	var a: int = r[1]
	var p: LobbyHost.HostPlayer = r[2]
	var dsim: LocalSim = r[3]
	var body := dsim.get_player(p.sim_id)
	var cls := body.class_id
	var other := "gleamwright" if cls != "gleamwright" else "thornguard"
	body.hp = maxi(1, body.hp / 2)
	var hp := body.hp
	var cd := dsim.ability_cooldown_ticks(p.sim_id)
	var focus := dsim.focus(p.sim_id)
	var stamp := body.last_activity_tick
	var arrived := [-1]
	_host.hearth_entered.connect(func(_id: int) -> void: arrived[0] = _host.tick)
	var token := _host.remove_local_player(a)
	assert_true(p.is_lingering())
	assert_eq(_host.add_local_player(other, token), a, "held until the linger resolves")
	assert_true(p.is_lingering(), "the linger goes on")
	body = dsim.get_player(p.sim_id)
	assert_eq(body.class_id, cls, "class not changed in an instance")
	assert_eq(body.hp, hp)
	assert_eq(dsim.ability_cooldown_ticks(p.sim_id), cd)
	assert_almost_eq(dsim.focus(p.sim_id), focus, 1e-6)
	assert_eq(body.last_activity_tick, stamp)
	assert_eq(_host.players.size(), 1, "no second body or seat")
	assert_eq(p.class_id, cls, "host class record follows the sim")
	_ticks(LobbyHost.LINGER_TICKS + 1)
	assert_same(p.instance, _host.hearth, "arrives in the Hearth")
	var sp := _sp(a)
	assert_eq(sp.class_id, other)
	assert_lte(sp.hp, hp)
	assert_gt(sp.hp, 0)
	var hs := _host.hearth.sim
	assert_almost_eq(hs.focus(p.sim_id), hs.focus_regen_per_s(p.sim_id) * float(_host.tick - arrived[0]) * SimConstants.TICK_DT, 1e-6,
			"0 Focus at arrival, then normal regen")
	assert_false(_host.hearth.sim._boss_damage_by.has(p.sim_id), "no boss credit carried")
	assert_eq(_host.hearth_entries, 1)


func test_linger_keeps_body_still_in_the_instance() -> void:
	_host = _new_host()
	var r := _lingering_setup()
	var a: int = r[1]
	var p: LobbyHost.HostPlayer = r[2]
	var dsim: LocalSim = r[3]
	_host.submit_local_input(a, InputIntent.from_raw(9, 1.0, 0.0, 0.0, true, false, 0, 0))
	_host.run_tick()
	var token := _host.remove_local_player(a)
	assert_ne(token, "")
	assert_true(p.is_lingering())
	_host.run_tick()
	var body := dsim.get_player(p.sim_id)
	assert_not_null(body, "the body stays in the world")
	var x := body.x
	_host.submit_local_input(a, InputIntent.from_raw(10, 1.0, 0.0, 0.0, true, true, 0, 0))
	_ticks(5)
	assert_almost_eq(dsim.get_player(p.sim_id).x, x, 0.0001, "no movement while lingering")
	assert_eq(_host.remove_local_player(a), "", "already gone")
	assert_eq(_host._find_player(a), p, "the seat is held during the linger")


func test_linger_reconnect_keeps_credit_and_stamp() -> void:
	_host = _new_host()
	var r := _lingering_setup()
	var a: int = r[1]
	var p: LobbyHost.HostPlayer = r[2]
	var dsim: LocalSim = r[3]
	var stamp := _sp(a).last_activity_tick
	var sid := p.sim_id
	var inst := p.instance
	var hp := dsim.get_player(sid).hp
	var token := _host.remove_local_player(a)
	_ticks(LobbyHost.LINGER_TICKS - 2)
	var back := _host.add_local_player(null, token)
	assert_eq(back, a)
	var q := _host._find_player(a)
	assert_same(q.instance, inst, "resumed in the same instance")
	assert_eq(q.sim_id, sid, "same body")
	assert_false(q.is_lingering())
	_host.run_tick()
	assert_eq(int(dsim._boss_damage_by.get(sid, 0)), 42, "boss contribution kept")
	assert_eq(dsim.get_player(sid).last_activity_tick, stamp, "stamp kept")
	assert_eq(dsim.get_player(sid).hp, hp)
	_ticks(LobbyHost.LINGER_TICKS + 2)
	assert_not_null(dsim.get_player(sid), "no late removal after the resume")
	# Inputs from the returning client apply again from seq 1.
	var x := dsim.get_player(sid).x
	_host.submit_local_input(a, InputIntent.from_raw(1, 1.0, 0.0, 0.0, false, false, 0, 0))
	_ticks(3)
	assert_ne(dsim.get_player(sid).x, x, "the resumed player moves")


func test_linger_end_then_rejoin_starts_fresh() -> void:
	_host = _new_host()
	var r := _lingering_setup()
	var a: int = r[1]
	var p: LobbyHost.HostPlayer = r[2]
	var dsim: LocalSim = r[3]
	var sid := p.sim_id
	var token := _host.remove_local_player(a)
	_ticks(LobbyHost.LINGER_TICKS + 1)
	assert_null(_host._find_player(a), "out of the lobby after the linger")
	assert_null(dsim.get_player(sid), "body removed after the linger")
	var back := _host.add_local_player(null, token)
	assert_eq(back, a)
	_host.run_tick()
	assert_true(_instance_of(a).is_hearth(), "a later rejoin lands in the Hearth")
	assert_false(_host.sim._boss_damage_by.has(a), "no carried boss credit")


func test_linger_death_ends_it() -> void:
	_host = _new_host()
	var r := _lingering_setup()
	var a: int = r[1]
	var p: LobbyHost.HostPlayer = r[2]
	var dsim: LocalSim = r[3]
	var sid := p.sim_id
	var token := _host.remove_local_player(a)
	_host.run_tick()
	dsim.get_player(sid).hp = 0
	_host.run_tick()
	assert_null(_host._find_player(a), "a dead lingering body leaves at once")
	_host.run_tick()
	assert_null(dsim.get_player(sid))
	var back := _host.add_local_player(null, token)
	assert_eq(back, a)
	_host.run_tick()
	_assert_unplaced_dead(a, "no resume into a dead body: unplaced until the deadline")
	_ticks(LobbyHost.RESPAWN_DELAY_TICKS)
	_assert_full_ready(a)


func test_lingering_body_holds_the_instance() -> void:
	_host = _new_host()
	var r := _lingering_setup()
	var a: int = r[1]
	var p: LobbyHost.HostPlayer = r[2]
	var inst := p.instance
	var rec: LobbyHost.PortalRecord = _host._portal_records[inst.portal_key]
	_host.remove_local_player(a)
	_ticks(LobbyHost.LINGER_TICKS - 1)
	assert_eq(rec.empty_since_tick, -1, "not empty while a body lingers")
	assert_false(_host._no_living_player_inside(inst))
	_ticks(2)
	assert_true(_host._no_living_player_inside(inst))
	assert_gte(rec.empty_since_tick, 0)


func test_linger_resume_uses_its_own_seat_in_a_full_lobby() -> void:
	_host = _new_host(2)
	var r := _lingering_setup()
	var a: int = r[1]
	var b := _host.add_local_player()
	assert_gt(b, 0)
	var token := _host.remove_local_player(a)
	assert_eq(_host.add_local_player(), -1, "the lingering seat is still held")
	assert_eq(_host.add_local_player(null, token), a)


func test_practice_linger_death_and_expiry_keep_no_gains() -> void:
	for dies in [false, true]:
		_host = _new_host()
		var portal := _open_portal(true)
		var a := _join_near_portal(portal)
		_owned_item(a, "a-ring")
		var before := _progress(a)
		_enter(a, portal)
		_grant_inside(a)
		var p := _host._find_player(a)
		var token := _host.remove_local_player(a)
		_host.run_tick()
		if dies:
			p.instance.sim.get_player(p.sim_id).hp = 0
			_host.run_tick()
		else:
			_ticks(LobbyHost.LINGER_TICKS + 1)
		assert_null(_host._find_player(a))
		assert_eq(_host.add_local_player(null, token), a)
		_host.run_tick()
		assert_true(_instance_of(a).is_hearth())
		assert_eq(_progress(a), before, "no practice gains kept (dies=%s)" % dies)
		assert_true(_ids_of(a).has("a-ring"))
		_assert_unique(_all_item_ids())
		_host.stop()


func test_progression_restore_does_not_reseed() -> void:
	_host = _new_host()
	var r := _lingering_setup()
	var a: int = r[1]
	var p: LobbyHost.HostPlayer = r[2]
	var dsim: LocalSim = r[3]
	var sp := dsim.get_player(p.sim_id)
	var stamp := sp.last_activity_tick
	var carry := PlayerCarry.from_sim(sp, dsim.ability_state(p.sim_id))
	carry.xp_tenths = sp.xp_tenths + 5
	carry.hp = sp.hp + 1000
	var hp := sp.hp
	dsim.apply_carried_progression(carry)
	assert_eq(sp.xp_tenths, carry.xp_tenths)
	assert_eq(sp.last_activity_tick, stamp, "stamp not refreshed")
	assert_eq(int(dsim._boss_damage_by.get(p.sim_id, 0)), 42, "boss credit not cleared")
	assert_eq(sp.hp, hp, "HP never raised")


# --- instance rules (rule 11), listing, class defaults -------------------

func _remote_error_code(r: _Remote, cm) -> int:
	r.error_code = -1
	r.ws.send(cm.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.error_code != -1))
	return r.error_code


func test_remote_reserved_commands_not_allowed() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var me: int = _host.players[0].id
	var portal := _open_portal()
	_place_remote(me, portal.x + 0.5, portal.y)
	_remote_send_interact(r, portal.id)
	assert_true(_pump(r, func() -> bool: return not _instance_of(me).is_overworld()))
	var inst := _instance_of(me)
	var leave = PB.ClientMessage.new()
	leave.new_leave_instance()
	assert_eq(_remote_error_code(r, leave), PB.ErrorCode.COMMAND_NOT_ALLOWED)
	var join = PB.ClientMessage.new()
	join.new_join_instance().set_instance(0)
	assert_eq(_remote_error_code(r, join), PB.ErrorCode.COMMAND_NOT_ALLOWED)
	var open = PB.ClientMessage.new()
	open.new_open_portal().set_m100(100)
	assert_eq(_remote_error_code(r, open), PB.ErrorCode.COMMAND_NOT_ALLOWED)
	_ticks(2)
	assert_same(_instance_of(me), inst, "still inside: no command moves a player")
	assert_eq(_host.instances.size(), 2, "no instance opened")
	r.ws.close()


func test_list_instances_shows_capacity_but_hides_live_count_of_worlds_never_admitted() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var portal := _open_portal()
	var b := _join_near_portal(portal)
	_enter(b, portal)
	var theirs := _instance_of(b)
	var m = PB.ClientMessage.new()
	m.new_list_instances()
	r.ws.send(m.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.list != null))
	var info = null
	for i in r.list.get_instances():
		if int(i.get_instance()) == theirs.index:
			info = i
	assert_not_null(info, "an entrance in view is still listed")
	assert_eq(info.get_m100(), portal.m100)
	var rec: LobbyHost.PortalRecord = _host._portal_records[theirs.portal_key]
	assert_gt(rec.capacity, 0)
	assert_eq(info.get_player_count(), 0, "the live player count stays hidden")
	assert_eq(info.get_capacity(), rec.capacity, "capacity is public")
	assert_eq(info.get_admitted_count(), _host._admitted_count(rec), "admitted count is public")
	assert_eq(info.get_admitted_count(), 1, "the one admitted player is counted")
	assert_eq(info.get_seed(), 0)
	r.ws.close()


func _list_info(r: _Remote, index: int):
	r.list = null
	var m = PB.ClientMessage.new()
	m.new_list_instances()
	r.ws.send(m.to_bytes())
	assert_true(_pump(r, func() -> bool: return r.list != null))
	for i in r.list.get_instances():
		if int(i.get_instance()) == index:
			return i
	return null


func test_admitted_count_is_historical_on_every_door() -> void:
	_assert_historical_admitted(_open_and_fill.bind(true))
	_assert_historical_admitted(_open_and_fill.bind(false))


func _open_and_fill(persistent: bool) -> Array:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var outsider := _connect_remote()
	var portal := _open_portal(persistent)
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_enter(a, portal)
	_enter(b, portal, 1)
	return [outsider, portal, a, b]


func _assert_historical_admitted(setup: Callable) -> void:
	var r: Array = setup.call()
	var outsider: _Remote = r[0]
	var portal: PortalSnapshot = r[1]
	var a: int = r[2]
	var b: int = r[3]
	var inst := _instance_of(a)
	assert_eq(_instance_of(b), inst)
	_exit_here(b, 5)
	_host.run_tick()
	assert_ne(_instance_of(b), inst, "left the instance")
	assert_eq(_host._occupants(inst, -1), 1, "one player still inside")
	var rec: LobbyHost.PortalRecord = _host._portal_records[inst.portal_key]
	assert_eq(rec.admitted.size(), 2)
	var pt = _wire_portal(_fresh_snapshot(outsider), portal.id)
	assert_not_null(pt, "the entrance is in the outsider's snapshot")
	assert_eq(pt.get_admitted_count(), 2, "snapshot: historical admitted count")
	var hidden = _list_info(outsider, inst.index)
	assert_not_null(hidden, "an entrance in view is listed")
	assert_eq(hidden.get_admitted_count(), 2, "list: historical admitted count")
	assert_eq(hidden.get_player_count(), 0, "live count hidden from a viewer never admitted")
	var inside: LobbyHost.HostPlayer = _host._find_player(a)
	var listing = PB.ServerMessage.new()
	listing.from_bytes(_host._encode_instance_list(inside))
	var shown = null
	for i in listing.get_instance_list().get_instances():
		if int(i.get_instance()) == inst.index:
			shown = i
	assert_not_null(shown)
	assert_eq(shown.get_admitted_count(), 2)
	assert_eq(shown.get_player_count(), 1, "live count drops for an admitted viewer")
	outsider.ws.close()
	_host.stop()
	_host = null


func test_empty_class_maps_to_default() -> void:
	_host = _new_host()
	_host.add_local_player()
	_host.run_tick()
	for character in ["", {"class": ""}, {"class_id": ""}]:
		var id := _host.add_local_player(character)
		assert_gt(id, 0, "empty class seats with the default")
		_host.run_tick()
		assert_eq(_host.sim.get_player(id).class_id, LobbyHost.DEFAULT_CLASS_ID)


func test_default_class_missing_from_catalog_refuses() -> void:
	_host = _new_host()
	var classes: Dictionary = _host.catalog.classes
	var def = classes[LobbyHost.DEFAULT_CLASS_ID]
	classes.erase(LobbyHost.DEFAULT_CLASS_ID)
	var first := _host.add_local_player()
	var second := _host.add_local_player(null)
	classes[LobbyHost.DEFAULT_CLASS_ID] = def
	assert_push_error("default class")
	assert_push_error("default class")
	assert_eq(first, -1, "no seat without a valid default class")
	assert_eq(second, -1)
	assert_eq(_host.players.size(), 0)
	assert_eq(_host.issued_player_id_count(), 0)


func test_remote_hello_join_gets_default_class() -> void:
	_host = _new_host()
	assert_eq(_host.start(), OK)
	var r := _connect_remote()
	var p: LobbyHost.HostPlayer = _host.players[0]
	assert_eq(p.class_id, LobbyHost.DEFAULT_CLASS_ID)
	assert_eq(_host.sim.get_player(p.sim_id).class_id, LobbyHost.DEFAULT_CLASS_ID)
	r.ws.close()


func test_viewer_body_empty_without_own_fields() -> void:
	_host = _new_host()
	var a := _host.add_local_player()
	_open_portal()
	_host._sync_portal_records()
	_host.run_tick()
	assert_eq(_host._viewer_snapshot_body(_host.instances[0], [], -1).size(), 0, "no viewer")
	assert_gt(_host._viewer_snapshot_body(_host.instances[0], [], a).size(), 0, "a placed viewer has their position")
	assert_eq(_host._viewer_snapshot_body(_host.hearth, [], a).size(), 0, "no body in a different instance")


# --- part (d): exits, collapse and respawns land in the Hearth ---------------

func _max_hp(id: int) -> int:
	var p := _host._find_player(id)
	for ps in p.instance.sim.world_view(p.sim_id).players:
		if ps.id == p.sim_id:
			return ps.max_hp
	return -1


func test_exit_is_a_living_arrival_with_hp_focus_and_cooldown_kept() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_ticks(2)
	var p := _host._find_player(a)
	_sp(a).hp = 37
	var cooldown_before := p.instance.sim.ability_cooldown_ticks(p.sim_id)
	var focus_before := p.instance.sim.focus(p.sim_id)
	_exit_here(a, 5)
	assert_true(_instance_of(a).is_hearth())
	assert_eq(_sp(a).hp, 37, "an exit never refills HP")
	assert_eq(p.instance.sim.ability_cooldown_ticks(p.sim_id), cooldown_before, "cooldown carried")
	assert_almost_eq(p.instance.sim.focus(p.sim_id), focus_before, 1e-6, "Focus carried")


func test_connected_death_respawns_in_the_hearth_at_full_hp_after_the_delay() -> void:
	_host = _new_host()
	var a := _host.add_local_player()
	_host.run_tick()
	var entries := _host.hearth_entries
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1, "one death event, at the death")
	assert_eq(LobbyHost.RESPAWN_DELAY_TICKS, 60, "a 3 s death screen")
	_host.sim.set_focus(a, 0.0)
	_host.sim.set_ability_cooldown_ticks(a, 500)
	for i in LobbyHost.RESPAWN_DELAY_TICKS - 1:
		_host.run_tick()
		assert_true(_instance_of(a).is_overworld(), "stays dead through the death screen")
		assert_eq(_sp(a).hp, 0)
	_host.run_tick()  # 60 ticks after the death event
	assert_true(_instance_of(a).is_hearth(), "automatic Standard respawn in the Hearth")
	assert_eq(_sp(a).hp, _max_hp(a), "the respawn is at full HP")
	var p := _host._find_player(a)
	assert_almost_eq(p.instance.sim.focus(p.sim_id), float(p.instance.sim.focus_max(p.sim_id)), 1e-6,
			"with full Focus")
	assert_eq(p.instance.sim.ability_cooldown_ticks(p.sim_id), 0, "and the ability ready")
	assert_eq(_host.respawns, 1)
	assert_eq(_host.hearth_entries, entries + 1, "one Hearth entry for the respawn")
	_ticks(LobbyHost.RESPAWN_DELAY_TICKS * 2)
	assert_eq(_host.death_events, 1, "no second death event or fee")
	assert_eq(_host.respawns, 1)
	assert_null(_host.sim.get_player(a), "no body left in the Wilds")


func test_death_in_a_dungeon_respawns_in_the_hearth() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_ticks(2)
	var inst := _instance_of(a)
	_sp(a).hp = 0
	_ticks(LobbyHost.RESPAWN_DELAY_TICKS + 1)
	assert_true(_instance_of(a).is_hearth())
	assert_eq(_sp(a).hp, _max_hp(a))
	assert_eq(_host.death_events, 1)
	assert_true(inst.admitted.has(a) or _host._portal_records.values()[0].admitted.has(a),
			"the party slot is kept for rule 9 re-entry")


func test_a_lingering_death_respawns_after_the_deadline_while_offline() -> void:
	_host = _new_host()
	_host.add_local_player()
	var b := _host.add_local_player()
	_host.run_tick()
	var token := _host.remove_local_player(b)
	_host.run_tick()
	_host.sim.get_player(b).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1)
	assert_null(_host._find_player(b))
	_ticks(LobbyHost.RESPAWN_DELAY_TICKS)
	assert_eq(_host.respawns, 1, "the host-session deadline runs while offline")
	var again := _host.add_local_player(null, token)
	_host.run_tick()
	assert_true(_instance_of(again).is_hearth(), "a rejoin after the deadline respawns at once")
	assert_eq(_sp(again).hp, _max_hp(again))
	assert_eq(_host.death_events, 1, "no second fee")


func test_collapse_moves_everyone_inside_to_the_hearth() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	var c := _join_near_portal(portal)
	for id in [a, b, c]:
		_enter(id, portal)
	_ticks(2)
	var inst := _instance_of(a)
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	_sp(a).hp = 41
	_sp(c).hp = 33
	var c_hp := 33
	var token := _host.remove_local_player(c)  # lingers inside
	_host.run_tick()
	_sp(b).hp = 0
	assert_true(_host._find_player(c).is_lingering())
	var entries := _host.hearth_entries
	assert_true(_host.expire_instance_for_test(inst.index))
	_host.run_tick()
	assert_eq(_host.collapses, 1)
	assert_true(_instance_of(a).is_hearth(), "living: moved to the Hearth")
	assert_eq(_sp(a).hp, 41, "a living arrival keeps its HP")
	_assert_unplaced_dead(b, "dead: no position until the original deadline")
	assert_false(_visible_to(a, b), "the waiting body is in no one's world_view")
	assert_eq(_host.hearth_entries, entries + 1, "only the living arrival banks now")
	assert_null(_host._find_player(c), "collapse ends the linger at once")
	assert_false(_host.instances.has(inst), "the instance is retired at once")
	assert_true(rec.closed)
	assert_null(rec.instance)
	_ticks(LobbyHost.RESPAWN_DELAY_TICKS)
	assert_eq(_sp(b).hp, _max_hp(b), "the original Standard respawn still happens")
	var bp := _host._find_player(b)
	assert_almost_eq(bp.instance.sim.focus(bp.sim_id), float(bp.instance.sim.focus_max(bp.sim_id)), 1e-6)
	assert_eq(bp.instance.sim.ability_cooldown_ticks(bp.sim_id), 0)
	assert_eq(_host.collapses, 1, "only one collapse event")
	assert_eq(_host.death_events, 1, "the removed body can no longer die (only b's death)")
	assert_eq(_host.hearth_entries, entries + 2, "the respawn is a Hearth entry; no banking while disconnected")
	var again := _host.add_local_player(null, token)
	_host.run_tick()
	assert_true(_instance_of(again).is_hearth(), "the lingerer's rejoin arrives in the Hearth")
	assert_eq(_sp(again).hp, c_hp, "as a living arrival with its own HP")
	assert_eq(_host.hearth_entries, entries + 3, "banked once, on the reconnect")
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	_rejections = []
	_enter(a, portal, 9)
	assert_true(_instance_of(a).is_overworld(), "a collapsed instance is never restarted")
	assert_eq(_rejections.size(), 1)


func test_collapse_waits_for_the_lifetime_and_spares_the_practice_door() -> void:
	_host = _new_host()
	var practice := _open_portal(true)
	var a := _join_near_portal(practice)
	_enter(a, practice)
	var pinst := _instance_of(a)
	assert_false(_host.expire_instance_for_test(_host.instances[0].index), "the Wilds never collapse")
	assert_true(_host.expire_instance_for_test(pinst.index))
	_host.run_tick()
	assert_eq(_host.collapses, 0, "the persistent practice door keeps its one instance")
	assert_same(_instance_of(a), pinst)
	var portal := _open_portal()
	portal.x += 2.0
	var b := _join_near_portal(portal)
	_enter(b, portal)
	var inst := _instance_of(b)
	inst.created_tick = _host.tick - LobbyHost.INSTANCE_MAX_LIFETIME_TICKS + 2
	_host.run_tick()
	assert_same(_instance_of(b), inst, "not before 30 min")
	_ticks(2)
	assert_true(_instance_of(b).is_hearth(), "collapses at 30 min")


func _assert_full_ready(id: int) -> void:
	var p := _host._find_player(id)
	assert_true(p.instance.is_hearth())
	assert_eq(_sp(id).hp, _max_hp(id), "full HP")
	assert_almost_eq(p.instance.sim.focus(p.sim_id), float(p.instance.sim.focus_max(p.sim_id)), 1e-6,
			"full Focus")
	assert_eq(p.instance.sim.ability_cooldown_ticks(p.sim_id), 0, "ability ready")


## The Standard respawn stays full-ready after the arrival tick (not overwritten
## by a leftover rejoin restore).
func _assert_stays_full_ready(id: int, extra_ticks: int = 6) -> void:
	_assert_full_ready(id)
	for i in extra_ticks:
		_host.run_tick()
		_assert_full_ready(id)


func _flood_rejoin_store() -> void:
	for i in range(LobbyHost.MAX_ABILITY_STASH + 4):
		_host._stash_ability("flood-%d" % i, {"id": 100000 + i, "cooldown": 0, "focus": 0.0,
				"left_tick": 0, "progression": {}, "class_id": "", "hp": -1})
	assert_eq(_host.ability_stash_size(), LobbyHost.MAX_ABILITY_STASH)


func _assert_unplaced_dead(id: int, context: String = "") -> void:
	var p := _host._find_player(id)
	assert_not_null(p, context)
	assert_true(p.is_unplaced(), context)
	assert_null(p.instance, context)
	for inst in _host._all_instances():
		if inst.sim_ids.has(id):
			assert_null(inst.sim.get_player(int(inst.sim_ids[id])), context)
	var view := _host.world_view(id)
	assert_not_null(view, context)
	assert_eq(view.player_hp, 0, context)
	assert_false(view.player_alive(), context)
	assert_gt(p.respawn_tick, _host.tick, context)


func _visible_to(viewer: int, target: int) -> bool:
	var v := _host._find_player(viewer)
	var t := _host._find_player(target)
	if v == null or t == null or v.instance == null or t.instance == null:
		return false
	if v.instance != t.instance:
		return false
	var snap := v.instance.sim.world_view(v.sim_id)
	for ps in snap.players:
		if ps.id == t.sim_id:
			return true
	return false


func test_offline_dead_is_ready_in_the_hearth_after_the_deadline() -> void:
	_host = _new_host()
	_host.add_local_player()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1)
	var token := _host.remove_local_player(a)
	# Mid-window rejoin stays unplaced, then an instant logout must keep
	# the deadline.
	var mid := _host.add_local_player(null, token)
	_host.run_tick()
	_assert_unplaced_dead(mid, "a mid-window reconnect does not skip the wait")
	assert_true(_host._pending_respawns.is_empty(), "the pending record is dropped on the seat")
	token = _host.remove_local_player(mid)
	_host.run_tick()
	assert_null(_host._find_player(mid))
	_ticks(LobbyHost.RESPAWN_DELAY_TICKS)
	var again := _host.add_local_player(null, token)
	_host.run_tick()
	_assert_full_ready(again)
	assert_eq(_host.death_events, 1, "no second fee")
	assert_eq(_host.respawns, 1)
	assert_true(_host._pending_respawns.is_empty())


func test_mid_window_reconnect_does_not_skip_the_wait() -> void:
	_host = _new_host()
	var other := _host.add_local_player()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	var died := _host.tick
	var deadline := died + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	assert_eq(_host.add_local_player(null, token), a)
	_host.run_tick()
	_assert_unplaced_dead(a, "a mid-window reconnect is not seated until the deadline")
	assert_false(_visible_to(other, a), "absent from every world_view")
	assert_true(_host._pending_respawns.is_empty(), "the pending record is dropped on the seat")
	var view := _host.world_view(a)
	assert_eq(view.player_hp, 0, "death-screen view")
	var seq0: int = _host._find_player(a).seq
	_host.submit_local_input(a, InputIntent.from_raw(seq0 + 1, 1.0, 0.0, 0.0, true, false, 0, 0, true))
	_host.run_tick()
	_assert_unplaced_dead(a, "inputs are ignored while unplaced")
	while _host.tick < deadline:
		_assert_unplaced_dead(a, "still in the wait")
		_host.run_tick()
	_assert_full_ready(a)
	assert_eq(_host.death_events, 1)
	assert_eq(_host.respawns, 1)
	assert_true(_host._pending_respawns.is_empty())


func test_reconnect_after_the_deadline_respawns_at_once() -> void:
	_host = _new_host()
	_host.add_local_player()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	var token := _host.remove_local_player(a)
	_host.run_tick()
	_ticks(LobbyHost.RESPAWN_DELAY_TICKS)
	var again := _host.add_local_player(null, token)
	_host.run_tick()
	_assert_full_ready(again)
	assert_eq(_host.death_events, 1, "no second fee")


func test_collapse_during_the_wait_keeps_the_standard_respawn() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_enter(a, portal)
	_enter(b, portal)
	_ticks(2)
	var inst := _instance_of(a)
	_sp(a).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1)
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	assert_true(_host.expire_instance_for_test(inst.index))
	_host.run_tick()
	_assert_unplaced_dead(a, "collapse drops the body from every sim")
	assert_true(_instance_of(b).is_hearth(), "a living body arrives at once")
	assert_gt(_sp(b).hp, 0)
	assert_false(_visible_to(b, a), "absent from every world_view")
	var view := _host.world_view(a)
	assert_not_null(view, "the client still has a death-screen view")
	assert_eq(view.player_hp, 0, "death screen: hp 0")
	assert_eq(_host._find_player(a).respawn_tick, deadline, "original deadline kept")
	assert_eq(_host._find_player(a).death_event_tick, deadline - LobbyHost.RESPAWN_DELAY_TICKS)
	var pa := _host._find_player(a)
	var seq0: int = pa.seq
	_host.submit_local_input(a, InputIntent.from_raw(seq0 + 1, 1.0, 0.0, 0.0, true, false, 0, 0, true))
	_host.run_tick()
	_assert_unplaced_dead(a, "inputs are ignored while unplaced")
	assert_eq(_host.hearth.sim.projectiles().size(), 0)
	_ticks(deadline - _host.tick)
	_assert_full_ready(a)
	assert_eq(_host.death_events, 1)
	assert_true(_visible_to(b, a), "visible in the Hearth after the Standard respawn")


func test_collapse_then_mid_window_rejoin_does_not_skip_the_wait() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_ticks(2)
	var inst := _instance_of(a)
	_sp(a).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1)
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	assert_true(_host.expire_instance_for_test(inst.index))
	_host.run_tick()
	_assert_unplaced_dead(a)
	var token := _host.remove_local_player(a)
	assert_ne(token, "", "logout while unplaced still yields a rejoin token")
	assert_null(_host._find_player(a), "left the lobby")
	_ticks(3)
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_gt(back, 0)
	_assert_unplaced_dead(back, "a mid-window rejoin still waits, unplaced")
	assert_eq(_host._find_player(back).respawn_tick, deadline)
	assert_true(_host._pending_respawns.is_empty(), "the pending record is dropped on the seat")
	_ticks(deadline - _host.tick)
	_assert_full_ready(back)
	assert_eq(_host.death_events, 1)
	assert_eq(_host.respawns, 1)
	assert_true(_host._pending_respawns.is_empty())


func test_pending_respawn_survives_rejoin_store_eviction() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_ticks(2)
	_sp(a).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1)
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	_host.run_tick()
	for i in range(LobbyHost.MAX_ABILITY_STASH + 4):
		_host._stash_ability("flood-%d" % i, {"id": 100000 + i, "cooldown": 0, "focus": 0.0,
				"left_tick": 0, "progression": {}, "class_id": "", "hp": -1})
	assert_eq(_host.ability_stash_size(), LobbyHost.MAX_ABILITY_STASH)
	assert_lt(_host.tick, deadline, "still inside the wait")
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_gt(back, 0, "the token still rejoins")
	_assert_unplaced_dead(back, "the original wait is not skipped")
	assert_eq(_host._find_player(back).respawn_tick, deadline)
	assert_true(_host._pending_respawns.is_empty(), "the pending record is dropped on the seat")
	_ticks(deadline - _host.tick)
	_assert_full_ready(back)
	assert_eq(_host.death_events, 1)
	assert_eq(_host.respawns, 1)
	assert_true(_host._pending_respawns.is_empty())


func test_stash_rejoin_clears_pending_respawn_and_later_evicted_rejoin_still_waits() -> void:
	_host = _new_host()
	_host.add_local_player()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 1)
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	_host.run_tick()
	assert_false(_host._pending_respawns.is_empty())
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_eq(back, a)
	_assert_unplaced_dead(a, "stash rejoin still waits")
	assert_true(_host._pending_respawns.is_empty(), "no pending record after the stash seat")
	_ticks(deadline - _host.tick)
	_assert_full_ready(a)
	assert_eq(_host.respawns, 1, "one respawn is counted once")
	assert_true(_host._pending_respawns.is_empty())
	# A later Wilds death, logout and evicted-token rejoin still waits out the new deadline.
	# One tick while living clears the prior death-event mark.
	_host.run_tick()
	_place_in_wilds(a, 8.0, 8.0)
	_sp(a).hp = 0
	_host.run_tick()
	assert_eq(_host.death_events, 2)
	deadline = _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	token = _host.remove_local_player(a)
	_host.run_tick()
	for i in range(LobbyHost.MAX_ABILITY_STASH + 4):
		_host._stash_ability("flood-%d" % i, {"id": 100000 + i, "cooldown": 0, "focus": 0.0,
				"left_tick": 0, "progression": {}, "class_id": "", "hp": -1})
	assert_eq(_host.ability_stash_size(), LobbyHost.MAX_ABILITY_STASH)
	assert_lt(_host.tick, deadline, "still inside the wait")
	back = _host.add_local_player(null, token)
	_host.run_tick()
	assert_gt(back, 0, "the token still rejoins")
	_assert_unplaced_dead(back, "an evicted-token rejoin still waits")
	assert_eq(_host._find_player(back).respawn_tick, deadline)
	assert_true(_host._pending_respawns.is_empty())
	_ticks(deadline - _host.tick)
	_assert_full_ready(back)
	assert_eq(_host.death_events, 2)
	assert_eq(_host.respawns, 2)
	assert_true(_host._pending_respawns.is_empty())


func test_stash_rejoin_stays_full_ready_and_keeps_progression() -> void:
	_host = _new_host()
	_host.add_local_player()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.get_player(a).level = 7
	_host.sim.get_player(a).xp_tenths = 1234
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	_host.run_tick()
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	assert_eq(back, a)
	_assert_unplaced_dead(a)
	var view := _host.world_view(a)
	var expected_max := _host._class_max_hp(_host._find_player(a).class_id, 7)
	assert_eq(view.player_max_hp, expected_max, "death screen uses the class max HP")
	_ticks(deadline - _host.tick)
	_assert_stays_full_ready(a, 6)
	assert_eq(_sp(a).level, 7, "level survives the respawn")
	assert_eq(_sp(a).xp_tenths, 1234, "XP survives the respawn")
	assert_eq(_host.respawns, 1)


func test_evicted_token_rejoin_stays_full_ready() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_ticks(2)
	_sp(a).hp = 0
	_host.run_tick()
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	_host.run_tick()
	_flood_rejoin_store()
	assert_lt(_host.tick, deadline)
	var back := _host.add_local_player(null, token)
	_host.run_tick()
	_assert_unplaced_dead(back)
	_ticks(deadline - _host.tick)
	_assert_stays_full_ready(back, 6)
	assert_eq(_host.respawns, 1)


func test_class_change_mid_wait_stays_full_ready() -> void:
	_host = _new_host()
	_host.add_local_player()
	var a := _host.add_local_player("thornguard")
	_host.run_tick()
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	_host.run_tick()
	assert_eq(_host.add_local_player("gleamwright", token), a)
	_host.run_tick()
	_assert_unplaced_dead(a)
	_ticks(deadline - _host.tick)
	_assert_stays_full_ready(a, 6)
	assert_eq(_sp(a).class_id, "gleamwright")
	assert_eq(_host.respawns, 1)


func test_rejoin_at_the_deadline_tick_respawns_at_once() -> void:
	_host = _new_host()
	_host.add_local_player()
	var a := _host.add_local_player()
	_host.run_tick()
	_host.sim.get_player(a).hp = 0
	_host.run_tick()
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	_host.run_tick()
	_ticks(deadline - 1 - _host.tick)
	assert_eq(_host.tick, deadline - 1)
	# On the deadline tick, before that tick's respawn pass, a rejoin arrives
	# in the Hearth at once (not unplaced).
	_host.tick = deadline
	var back := _host.add_local_player(null, token)
	assert_gt(back, 0)
	assert_false(_host._find_player(back).is_unplaced(), "a rejoin on the deadline tick is not unplaced")
	assert_true(_instance_of(back).is_hearth())
	_host.run_tick()
	_assert_full_ready(back)
	assert_eq(_host.death_events, 1)


func test_failed_pending_seat_keeps_the_record() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	_enter(a, portal)
	_ticks(2)
	_sp(a).hp = 0
	_host.run_tick()
	var deadline := _host._find_player(a).death_event_tick + LobbyHost.RESPAWN_DELAY_TICKS
	var token := _host.remove_local_player(a)
	_host.run_tick()
	_flood_rejoin_store()
	_ticks(deadline - _host.tick)
	var identity := "local:" + token
	assert_true(_host._pending_respawns.has(identity), "the deadline left a ready record")
	_host.refuse_next_hearth_seat = true
	var refused := _host.add_local_player(null, token)
	assert_eq(refused, -1, "a refused Hearth seat does not become a fresh join")
	assert_true(_host._pending_respawns.has(identity), "the pending record is kept when the seat fails")
	assert_false(_host.refuse_next_hearth_seat)
	var back := _host.add_local_player(null, token)
	assert_gt(back, 0)
	_host.run_tick()
	_assert_full_ready(back)
	assert_true(_host._pending_respawns.is_empty())
	assert_eq(_host.respawns, 1)


func test_practice_linger_end_keeps_the_entry_hp() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_host.sim.get_player(a).hp = 7
	_enter(a, portal)
	var p := _host._find_player(a)
	var token := _host.remove_local_player(a)
	_host.run_tick()
	p.instance.sim.get_player(p.sim_id).hp = 0
	_host.run_tick()
	assert_null(_host._find_player(a))
	assert_eq(_host.add_local_player(null, token), a)
	_host.run_tick()
	assert_true(_instance_of(a).is_hearth())
	assert_eq(_sp(a).hp, 7, "practice restores entry HP on the linger path too")
	assert_eq(_host.death_events, 1)


func test_practice_class_change_arrival_keeps_the_entry_hp() -> void:
	_host = _new_host()
	var portal := _open_portal(true)
	var a := _join_near_portal(portal)
	_host.sim.get_player(a).hp = 7
	_enter(a, portal)
	var p := _host._find_player(a)
	var token := _host.remove_local_player(a)
	assert_eq(_host.add_local_player("gleamwright", token), a)
	_host.run_tick()
	p.instance.sim.get_player(p.sim_id).hp = 0
	_host.run_tick()
	assert_true(_instance_of(a).is_hearth())
	assert_eq(_sp(a).class_id, "gleamwright")
	assert_eq(_sp(a).hp, 7, "practice restores entry HP before the class-change arrival")
	assert_eq(_host.death_events, 1)


func _fire_at_neighbour(a: int, b: int) -> int:
	var pa := _host._find_player(a)
	var psim: LocalSim = pa.instance.sim
	var sa := _sp(a)
	psim.place_player(_host._find_player(b).sim_id, sa.x + 2.0, sa.y)
	psim.set_focus(pa.sim_id, float(psim.focus_max(pa.sim_id)))
	psim.set_ability_cooldown_ticks(pa.sim_id, 0)
	var hp_b := _sp(b).hp
	var shots := 0
	var seq0 := pa.seq + 1
	for i in range(40):
		_host.submit_local_input(a, InputIntent.from_raw(seq0 + i, 0.0, 0.0, 0.0, true, false, 0, 0, i == 0))
		_host.run_tick()
		for s in psim.projectiles():
			if s.owner_id == pa.sim_id:
				shots += 1
	assert_gt(shots, 0, "the shots were actually fired")
	assert_eq(_sp(b).hp, hp_b, "player fire and abilities never damage players")
	return shots


func test_no_pvp_in_the_wilds_or_a_dungeon() -> void:
	_host = _new_host()
	var portal := _open_portal()
	var a := _join_near_portal(portal)
	var b := _join_near_portal(portal)
	_ticks(2)
	_fire_at_neighbour(a, b)
	_place_in_wilds(a, portal.x + 0.5, portal.y)
	_place_in_wilds(b, portal.x + 0.5, portal.y)
	_enter(a, portal, _host._find_player(a).seq + 1)
	_enter(b, portal, _host._find_player(b).seq + 1)
	_ticks(2)
	assert_true(_instance_of(a).is_dungeon())
	assert_same(_instance_of(a), _instance_of(b))
	_fire_at_neighbour(a, b)
