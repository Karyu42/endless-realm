extends GutTest
## Real LobbyHost + LobbyClient over a socket: a stalled host, a UI timeout, a
## retry of the same action, and the result applied once.

const M: String = HostLedger.MODE_STANDARD

var _host: LobbyHost
var _lc: LobbyClient


func after_each() -> void:
	if _lc != null:
		_lc.stop()
		_lc = null
	if _host != null:
		_host.stop()
		_host = null


func _pump(pred: Callable, n: int = 600) -> bool:
	for i in range(n):
		_host.run_tick()
		_lc.poll()
		if pred.call():
			return true
		OS.delay_msec(10)
	return false


func _start() -> void:
	_host = LobbyHost.new(SimConfig.new())
	_host.port = 0
	_host.instance_seed = 11
	_host.emitter_count = 0
	assert_eq(_host.start(), OK, "host listens")
	_lc = LobbyClient.new()
	add_child_autofree(_lc)
	assert_eq(_lc.connect_to("ws://127.0.0.1:%d/ws" % _host.port), OK)
	assert_true(_pump(func() -> bool: return _lc.player_id != 0 and _lc.connected), "welcomed")


func _profile() -> String:
	return "player-%d" % _lc.player_id


func _item(uid: String) -> ItemState:
	var it := ItemState.new()
	it.drop_id = uid
	it.slot = ItemState.SLOT_WEAPON
	it.base_id = "thorn"
	it.location = ItemState.LOC_INVENTORY
	return it


func _hearth() -> WorldSnapshot:
	var s := WorldSnapshot.new()
	s.zone_known = true
	s.is_town = true
	s.zone_id = LocalSim.ZONE_HEARTH
	s.player_level = 20
	return s


func _setup_item(uid: String) -> void:
	var p: String = _profile()
	assert_true(_host.ledger.grant(p, M, HostLedger.DUST, 100000, "fd", true)["ok"])
	assert_true(_host.ledger.grant(p, M, HostLedger.GLINT, 100000, "fg", true)["ok"])
	assert_eq(_host.ledger.register_item(uid, p, M, "weapon", "thorn", 0, true), LedgerStore.OK)


func _hook(results: Array) -> GearLedgerActions:
	var hook := GearLedgerActions.new(GearUiSettings.load_default(), _lc.ledger, true)
	_lc.ledger_result_received.connect(func(rid: int, code: int, cmd: String, msg: String) -> void:
		results.append([rid, code, cmd])
		hook.handle_result(rid, code, cmd, msg))
	return hook


func _settle() -> void:
	for i in range(40):
		_host.run_tick()
		_lc.poll()
		OS.delay_msec(10)


func test_stalled_host_timeout_then_retry_runs_the_action_once() -> void:
	_start()
	_setup_item("i1")
	var results: Array = []
	var hook := _hook(results)
	var first: Dictionary = hook.try_tier_up(_item("i1"), _hearth(), 1)
	assert_true(bool(first["sent"]))
	_lc.poll() # the request leaves the client; the host is not ticked: stalled
	assert_true(hook.poll_timeout(hook.pending_started_msec + hook.ui.ledger_request_timeout_ms))
	assert_false(hook.is_pending())
	assert_eq(hook.status_for("i1"), hook.ui.text("ledger_timeout"))
	var retry: Dictionary = hook.try_tier_up(_item("i1"), _hearth(), 1)
	assert_true(bool(retry["sent"]))
	assert_true(bool(retry["resent"]), "the retry is a resend of the same request")
	assert_eq(int(retry["request_id"]), int(first["request_id"]))
	assert_true(_pump(func() -> bool: return results.size() >= 1))
	_settle()
	assert_eq(_host.ledger.session.items["i1"]["tier"], 1, "the host ran the tier-up once")
	assert_eq(results.size(), 1, "the second reply for the same id never reaches the UI")
	assert_eq(int(results[0][1]), LedgerWire.CODE_OK)
	assert_false(hook.is_pending())
	assert_eq(hook.status_for("i1"), hook.ui.ledger_message(LedgerWire.CODE_OK), "applied once")


func test_a_late_reply_after_a_timeout_with_no_retry_is_applied_once() -> void:
	_start()
	_setup_item("i2")
	var results: Array = []
	var hook := _hook(results)
	var first: Dictionary = hook.try_tier_up(_item("i2"), _hearth(), 1)
	_lc.poll()
	assert_true(hook.poll_timeout(hook.pending_started_msec + hook.ui.ledger_request_timeout_ms))
	assert_eq(hook.status_for("i2"), hook.ui.text("ledger_timeout"))
	assert_true(_pump(func() -> bool: return results.size() >= 1))
	_settle()
	assert_eq(int(results[0][0]), int(first["request_id"]))
	assert_eq(hook.status_for("i2"), hook.ui.ledger_message(LedgerWire.CODE_OK), "the slow success is not lost")
	assert_eq(_host.ledger.session.items["i2"]["tier"], 1)
	assert_eq(results.size(), 1)


func test_salvage_after_a_timeout_and_retry_does_not_show_a_false_refusal() -> void:
	_start()
	_setup_item("i3")
	var results: Array = []
	var hook := _hook(results)
	var first: Dictionary = hook.hold_step(false, true, _item("i3"), _hearth(), 0)
	assert_eq(String(first["fired"]), "")
	var fired: Dictionary = hook.hold_step(false, true, _item("i3"), _hearth(), hook.ui.hold_confirm_ms)
	assert_eq(String(fired["fired"]), "salvage")
	_lc.poll()
	assert_true(hook.poll_timeout(hook.pending_started_msec + hook.ui.ledger_request_timeout_ms))
	hook.hold_step(false, false, _item("i3"), _hearth(), 20000)
	hook.hold_step(false, true, _item("i3"), _hearth(), 20001)
	var again: Dictionary = hook.hold_step(false, true, _item("i3"), _hearth(), 20001 + hook.ui.hold_confirm_ms)
	assert_eq(String(again["fired"]), "salvage")
	assert_true(bool(again["result"]["resent"]))
	assert_true(_pump(func() -> bool: return results.size() >= 1))
	_settle()
	assert_eq(int(results[0][1]), LedgerWire.CODE_OK, "the host replays the first success")
	assert_eq(hook.status_for("i3"), hook.ui.ledger_message(LedgerWire.CODE_OK))
	assert_ne(String(_host.ledger.session.items["i3"]["state"]), "LIVE", "salvaged once")
