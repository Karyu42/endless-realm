extends GutTest
## Client-facing ledger commands: the host sets in_hearth from the player's
## real zone, maps HostLedger refusals onto LedgerCode, and replies with
## LedgerResult.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const M: String = HostLedger.MODE_STANDARD


var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _start_host(in_wilds: bool = false) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.instance_seed = 11
	host.emitter_count = 0
	host.join_in_wilds = in_wilds
	assert_eq(host.start(), OK, "host listens")
	return host


func _pump(host: LobbyHost, ws: WebSocketPeer, pred: Callable) -> bool:
	for i in range(500):
		host.run_tick()
		ws.poll()
		if pred.call():
			return true
		OS.delay_msec(10)
	return false


func _hello() -> PackedByteArray:
	var msg = PB.ClientMessage.new()
	msg.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	return msg.to_bytes()


func _connect() -> Dictionary:
	var ws := WebSocketPeer.new()
	assert_eq(ws.connect_to_url("ws://127.0.0.1:%d/ws" % _host.port), OK)
	assert_true(_pump(_host, ws, func() -> bool: return ws.get_ready_state() == WebSocketPeer.STATE_OPEN), "client connects")
	ws.put_packet(_hello())
	var got: Array = []
	assert_true(_pump(_host, ws, func() -> bool:
		while ws.get_available_packet_count() > 0:
			var m = PB.ServerMessage.new()
			assert_eq(m.from_bytes(ws.get_packet()), PB.PB_ERR.NO_ERRORS)
			got.append(m)
		return got.size() >= 1 and got[0].has_welcome()
	), "welcome arrives")
	var pid: int = got[0].get_welcome().get_player_id()
	# Drain leftover snapshots so later LedgerResult is easy to find.
	while ws.get_available_packet_count() > 0:
		ws.get_packet()
	return {"ws": ws, "pid": pid}


func _profile(pid: int) -> String:
	return "player-%d" % pid


func _fund(pid: int, dust: int, glint: int) -> void:
	var p: String = _profile(pid)
	if dust > 0:
		assert_true(_host.ledger.grant(p, M, HostLedger.DUST, dust, "fd%d" % dust, true)["ok"])
	if glint > 0:
		assert_true(_host.ledger.grant(p, M, HostLedger.GLINT, glint, "fg%d" % glint, true)["ok"])


func _await_ledger(ws: WebSocketPeer, request_id: int) -> int:
	var code: Array = [-1]
	assert_true(_pump(_host, ws, func() -> bool:
		while ws.get_available_packet_count() > 0:
			var m = PB.ServerMessage.new()
			if m.from_bytes(ws.get_packet()) != PB.PB_ERR.NO_ERRORS:
				continue
			if m.has_ledger_result() and int(m.get_ledger_result().get_request_id()) == request_id:
				code[0] = int(m.get_ledger_result().get_code())
				return true
		return false
	), "ledger result for %d" % request_id)
	return int(code[0])


func test_tier_up_in_the_hearth_succeeds() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	var p: LobbyHost.HostPlayer = _host._find_player(pid)
	assert_true(p.instance.is_hearth(), "fresh joins land in the Hearth")
	_fund(pid, 1000, 1000)
	assert_eq(_host.ledger.register_item("i1", _profile(pid), M, "weapon", "thorn", 0, true), LedgerStore.OK)
	var msg = PB.ClientMessage.new()
	var t = msg.new_tier_up()
	t.set_item_uid("i1")
	t.set_steps(1)
	t.set_request_id(11)
	ws.put_packet(msg.to_bytes())
	assert_eq(_await_ledger(ws, 11), PB.LedgerCode.LEDGER_OK)
	assert_eq(_host.ledger.session.items["i1"]["tier"], 1)


func test_commands_outside_the_hearth_are_refused() -> void:
	_host = _start_host(true)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	var p: LobbyHost.HostPlayer = _host._find_player(pid)
	assert_false(p.instance.is_hearth(), "join_in_wilds stays in the Wilds")
	_fund(pid, 1000, 1000)
	assert_eq(_host.ledger.register_item("i1", _profile(pid), M, "weapon", "thorn", 0, true), LedgerStore.OK)
	var msg = PB.ClientMessage.new()
	var t = msg.new_tier_up()
	t.set_item_uid("i1")
	t.set_steps(1)
	t.set_request_id(21)
	ws.put_packet(msg.to_bytes())
	assert_eq(_await_ledger(ws, 21), PB.LedgerCode.LEDGER_COMMAND_NOT_ALLOWED)
	assert_eq(_host.ledger.session.items["i1"]["tier"], 0, "no change outside the Hearth")


func test_salvage_and_sell_of_an_equipped_item_are_refused() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	_fund(pid, 1000, 1000)
	assert_eq(_host.ledger.register_item("eq1", _profile(pid), M, "weapon", "thorn", 1, true), LedgerStore.OK)
	_host.ledger.set_item_equipped("eq1", true, true)
	var salvage = PB.ClientMessage.new()
	salvage.new_salvage().set_item_uid("eq1")
	salvage.get_salvage().set_request_id(31)
	ws.put_packet(salvage.to_bytes())
	assert_eq(_await_ledger(ws, 31), PB.LedgerCode.LEDGER_ITEM_EQUIPPED)
	var sell = PB.ClientMessage.new()
	sell.new_sell().set_item_uid("eq1")
	sell.get_sell().set_request_id(32)
	ws.put_packet(sell.to_bytes())
	assert_eq(_await_ledger(ws, 32), PB.LedgerCode.LEDGER_ITEM_EQUIPPED)
	# Tier-up of an equipped item is allowed in the Hearth.
	var up = PB.ClientMessage.new()
	up.new_tier_up().set_item_uid("eq1")
	up.get_tier_up().set_steps(1)
	up.get_tier_up().set_request_id(33)
	ws.put_packet(up.to_bytes())
	assert_eq(_await_ledger(ws, 33), PB.LedgerCode.LEDGER_OK)
	assert_eq(_host.ledger.session.items["eq1"]["tier"], 2)
	assert_true(_host.ledger.session.items["eq1"]["equipped"])


func test_vendor_buy_and_zero_request_id() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	_fund(pid, 0, 1000)
	_host.register_vendor_offer("offer-a", "weapon", "thorn", 0)
	var zero = PB.ClientMessage.new()
	zero.new_vendor_buy().set_offer_id("offer-a")
	zero.get_vendor_buy().set_request_id(0)
	ws.put_packet(zero.to_bytes())
	assert_eq(_await_ledger(ws, 0), PB.LedgerCode.LEDGER_INVALID_REQUEST)
	var buy = PB.ClientMessage.new()
	buy.new_vendor_buy().set_offer_id("offer-a")
	buy.get_vendor_buy().set_request_id(41)
	ws.put_packet(buy.to_bytes())
	assert_eq(_await_ledger(ws, 41), PB.LedgerCode.LEDGER_OK)
	assert_true(_host.ledger.session.items.has("v-%s-41" % _profile(pid)))
	var missing = PB.ClientMessage.new()
	missing.new_vendor_buy().set_offer_id("no-such")
	missing.get_vendor_buy().set_request_id(42)
	ws.put_packet(missing.to_bytes())
	assert_eq(_await_ledger(ws, 42), PB.LedgerCode.LEDGER_INVALID_ITEM)


func test_unknown_item_and_bad_steps_map_to_named_codes() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	_fund(pid, 1000, 1000)
	var unknown = PB.ClientMessage.new()
	unknown.new_salvage().set_item_uid("nope")
	unknown.get_salvage().set_request_id(51)
	ws.put_packet(unknown.to_bytes())
	assert_eq(_await_ledger(ws, 51), PB.LedgerCode.LEDGER_NOT_OWNER)
	assert_eq(_host.ledger.register_item("i2", _profile(pid), M, "armor", "ward", 0, true), LedgerStore.OK)
	var steps = PB.ClientMessage.new()
	steps.new_tier_up().set_item_uid("i2")
	steps.get_tier_up().set_steps(0)
	steps.get_tier_up().set_request_id(52)
	ws.put_packet(steps.to_bytes())
	assert_eq(_await_ledger(ws, 52), PB.LedgerCode.LEDGER_INVALID_STEPS)


func test_vendor_offer_is_bounded_by_the_hosts_own_level() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	_fund(pid, 0, 100000)
	# A fresh character is level 1. The message has no level field, so an
	# offer above that level is refused whatever the client sends.
	var probe = PB.VendorBuy.new()
	assert_false(probe.has_method("set_lp"))
	assert_false(probe.has_method("set_level"))
	_host.register_vendor_offer("offer-deep", "weapon", "thorn", 8)
	var buy = PB.ClientMessage.new()
	buy.new_vendor_buy().set_offer_id("offer-deep")
	buy.get_vendor_buy().set_request_id(61)
	ws.put_packet(buy.to_bytes())
	assert_eq(_await_ledger(ws, 61), PB.LedgerCode.LEDGER_VENDOR_TIER)
	assert_false(_host.ledger.session.items.has("v-%s-61" % _profile(pid)))
	assert_eq(_host.ledger.character_level(_profile(pid)), 1)

func test_vendor_limit_follows_the_hosts_recorded_level() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	_fund(pid, 0, 100000)
	_host.register_vendor_offer("offer-mid", "weapon", "thorn", 8)
	var p: LobbyHost.HostPlayer = _host._find_player(pid)
	# A fresh character is level 1, which is below this offer.
	assert_eq(int(p.instance.sim.get_player(p.sim_id).level), 1)
	var low = PB.ClientMessage.new()
	low.new_vendor_buy().set_offer_id("offer-mid")
	low.get_vendor_buy().set_request_id(71)
	ws.put_packet(low.to_bytes())
	assert_eq(_await_ledger(ws, 71), PB.LedgerCode.LEDGER_VENDOR_TIER)
	# Raising the host's own character level raises the vendor limit.
	# The request itself still has no level field.
	p.instance.sim.get_player(p.sim_id).level = 50
	var high = PB.ClientMessage.new()
	high.new_vendor_buy().set_offer_id("offer-mid")
	high.get_vendor_buy().set_request_id(72)
	ws.put_packet(high.to_bytes())
	assert_eq(_await_ledger(ws, 72), PB.LedgerCode.LEDGER_OK)
	assert_eq(_host.ledger.character_level(_profile(pid)), 50)
	assert_true(_host.ledger.session.items.has("v-%s-72" % _profile(pid)))


func test_repeated_request_is_refused_outside_the_hearth() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	var p: LobbyHost.HostPlayer = _host._find_player(pid)
	_fund(pid, 1000, 1000)
	assert_eq(_host.ledger.register_item("i1", _profile(pid), M, "weapon", "thorn", 0, true), LedgerStore.OK)
	var first = PB.ClientMessage.new()
	first.new_tier_up().set_item_uid("i1")
	first.get_tier_up().set_steps(1)
	first.get_tier_up().set_request_id(81)
	ws.put_packet(first.to_bytes())
	assert_eq(_await_ledger(ws, 81), PB.LedgerCode.LEDGER_OK)
	assert_eq(_host.ledger.session.items["i1"]["tier"], 1)
	# Leave the Hearth and send the same request again. The command is
	# not allowed in this zone, even as a repeat of an earlier success.
	p.gate_ready_tick = 0
	_host._cross_zone_gate(p)
	assert_true(p.instance.is_overworld(), "now outside the Hearth")
	var again = PB.ClientMessage.new()
	again.new_tier_up().set_item_uid("i1")
	again.get_tier_up().set_steps(1)
	again.get_tier_up().set_request_id(81)
	ws.put_packet(again.to_bytes())
	assert_eq(_await_ledger(ws, 81), PB.LedgerCode.LEDGER_COMMAND_NOT_ALLOWED)
	assert_eq(_host.ledger.session.items["i1"]["tier"], 1, "no further change")


func test_reused_request_id_across_commands_is_a_conflict() -> void:
	_host = _start_host(false)
	var c: Dictionary = _connect()
	var ws: WebSocketPeer = c["ws"]
	var pid: int = int(c["pid"])
	_fund(pid, 1000, 1000)
	assert_eq(_host.ledger.register_item("i1", _profile(pid), M, "weapon", "thorn", 0, true), LedgerStore.OK)
	assert_eq(_host.ledger.register_item("i2", _profile(pid), M, "armor", "ward", 1, true), LedgerStore.OK)
	var up = PB.ClientMessage.new()
	up.new_tier_up().set_item_uid("i1")
	up.get_tier_up().set_steps(1)
	up.get_tier_up().set_request_id(91)
	ws.put_packet(up.to_bytes())
	assert_eq(_await_ledger(ws, 91), PB.LedgerCode.LEDGER_OK)
	var salvage = PB.ClientMessage.new()
	salvage.new_salvage().set_item_uid("i2")
	salvage.get_salvage().set_request_id(91)
	ws.put_packet(salvage.to_bytes())
	assert_eq(_await_ledger(ws, 91), PB.LedgerCode.LEDGER_IDEMPOTENCY_CONFLICT)
	assert_eq(_host.ledger.session.items["i2"]["state"], "LIVE")

