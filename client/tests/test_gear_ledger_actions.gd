extends GutTest
## Inspect-panel ledger hook: one request per action, status line, offline, no double-send.


var _sent: Array = []


func _ui() -> GearUiSettings:
	return GearUiSettings.load_default()


func _live_ledger() -> LedgerClient:
	_sent.clear()
	var ui := _ui()
	return LedgerClient.new(ui, Callable(self, "_record_send"))


func _record_send(encoded: Dictionary) -> void:
	_sent.append(encoded)


func _item(drop_id: String = "bag-1") -> ItemState:
	var it := ItemState.new()
	it.drop_id = drop_id
	it.slot = ItemState.SLOT_WEAPON
	it.base_id = "lumen_rod"
	it.display_base = "Lumen Rod"
	it.tier = 4
	it.location = ItemState.LOC_INVENTORY
	return it


func _hearth() -> WorldSnapshot:
	var snap := WorldSnapshot.new()
	snap.zone_known = true
	snap.is_town = true
	snap.zone_id = LocalSim.ZONE_HEARTH
	snap.player_level = 20
	return snap


func _hook(ready: bool = true) -> GearLedgerActions:
	_sent.clear()
	var ledger: LedgerClient = _live_ledger() if ready else null
	return GearLedgerActions.new(_ui(), ledger, ready)


func test_pack_exposes_action_keys_and_hook_copy() -> void:
	var ui := _ui()
	assert_true(ui.is_valid())
	assert_eq(ui.input_action("tier_up"), "gear_tier_up")
	assert_eq(ui.input_action("tier_up_batch"), "gear_tier_up_batch")
	assert_eq(ui.input_action("salvage"), "gear_salvage")
	assert_eq(ui.input_action("sell"), "gear_sell")
	assert_eq(ui.input_action("vendor_buy"), "gear_vendor_buy")
	assert_eq(ui.text("ledger_pending"), "Waiting...")
	assert_eq(ui.text("ledger_timeout"), "No reply. You can try again.")
	assert_eq(ui.ledger_request_timeout_ms, 10000)
	assert_ne(ui.text("ledger_offline"), "")
	assert_eq(ui.text("key_tier_up"), "T")
	assert_eq(ui.text("key_salvage"), "R")
	assert_eq(ui.text("key_sell"), "F")


func test_each_action_sends_exactly_one_request_with_a_fresh_id() -> void:
	var hook := _hook(true)
	var snap := _hearth()
	var ids: Array = []
	var r1: Dictionary = hook.try_tier_up(_item("a"), snap, 1)
	assert_true(bool(r1["sent"]))
	ids.append(int(r1["request_id"]))
	assert_eq(hook.status, hook.ui.text("ledger_pending"))
	hook.handle_result(int(r1["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, hook.ui.ledger_message(LedgerWire.CODE_OK))
	var r2: Dictionary = hook.try_salvage(_item("b"), snap)
	assert_true(bool(r2["sent"]))
	ids.append(int(r2["request_id"]))
	hook.handle_result(int(r2["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_SALVAGE, hook.ui.ledger_message(LedgerWire.CODE_OK))
	var r3: Dictionary = hook.try_sell(_item("c"), snap)
	assert_true(bool(r3["sent"]))
	ids.append(int(r3["request_id"]))
	hook.handle_result(int(r3["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_SELL, hook.ui.ledger_message(LedgerWire.CODE_OK))
	var r4: Dictionary = hook.try_vendor_buy("offer-7", snap)
	assert_true(bool(r4["sent"]))
	ids.append(int(r4["request_id"]))
	assert_eq(_sent.size(), 4)
	var seen: Dictionary = {}
	for i in range(ids.size()):
		assert_gt(int(ids[i]), 0)
		assert_false(seen.has(ids[i]), "id %d reused" % ids[i])
		seen[ids[i]] = true
		assert_eq(int(ids[i]), i + 1)
	hook.handle_result(int(r4["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_VENDOR_BUY, hook.ui.ledger_message(LedgerWire.CODE_OK))
	# Activate ids use the same path and keep allocating new ids.
	var again: Dictionary = hook.activate("tier_up:1", _item("d"), snap)
	assert_true(bool(again["sent"]))
	assert_eq(int(again["request_id"]), 5)
	assert_eq(_sent.size(), 5)


func test_results_update_the_status_line() -> void:
	var hook := _hook(true)
	var sent: Dictionary = hook.try_sell(_item(), _hearth())
	assert_eq(hook.status, hook.ui.text("ledger_pending"))
	var ok_copy: String = hook.ui.ledger_message(LedgerWire.CODE_OK)
	assert_true(hook.handle_result(int(sent["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_SELL, ok_copy))
	assert_eq(hook.status, ok_copy)
	assert_false(hook.is_pending())
	# A later refusal replaces the line.
	var up: Dictionary = hook.try_tier_up(_item("e"), _hearth(), 3)
	var froze: String = hook.ui.ledger_message(LedgerWire.CODE_FROZEN)
	assert_true(hook.handle_result(int(up["request_id"]), LedgerWire.CODE_FROZEN, LedgerWire.CMD_TIER_UP, froze))
	assert_eq(hook.status, froze)
	# A client-side refusal also writes the line and sends nothing.
	var equipped := _item("eq")
	equipped.location = ItemState.LOC_EQUIPPED
	var refused: Dictionary = hook.try_sell(equipped, _hearth())
	assert_false(bool(refused["sent"]))
	assert_eq(hook.status, hook.ui.ledger_message(LedgerWire.CODE_ITEM_EQUIPPED))
	assert_eq(_sent.size(), 2)


func test_disabled_offline_does_not_send_and_shows_the_hint() -> void:
	var hook := _hook(false)
	var snap := _hearth()
	var item := _item()
	assert_false(hook.can_send())
	for raw in [hook.try_tier_up(item, snap, 1), hook.try_salvage(item, snap), hook.try_sell(item, snap), hook.try_vendor_buy("offer", snap)]:
		var res: Dictionary = raw
		assert_false(bool(res["sent"]))
		assert_eq(String(res["blocked"]), "offline")
		assert_eq(hook.status, hook.ui.text("ledger_offline"))
	assert_eq(_sent.size(), 0)
	assert_eq(hook.pending_id, 0)
	var hud := GearHudFormat.new(DataCatalog.load_default(), hook.ui)
	var text: String = hud.inspect_panel(item, null, 20, 20, true, false, "", hook.status, false)
	assert_true(text.contains(hook.ui.text("ledger_offline")))
	assert_true(text.contains("Lumen Rod T4"))
	# Listen-host / solo must not invent a success line.
	assert_false(text.contains(hook.ui.ledger_message(LedgerWire.CODE_OK)))


func test_no_double_send_while_pending() -> void:
	var hook := _hook(true)
	var snap := _hearth()
	var first: Dictionary = hook.try_tier_up(_item("p"), snap, 1)
	assert_true(bool(first["sent"]))
	var waiting: String = hook.status
	assert_eq(waiting, hook.ui.text("ledger_pending"))
	var second: Dictionary = hook.try_salvage(_item("q"), snap)
	assert_false(bool(second["sent"]))
	assert_eq(String(second["blocked"]), "pending")
	assert_eq(hook.status, waiting)
	assert_eq(hook.pending_id, int(first["request_id"]))
	assert_eq(_sent.size(), 1)
	# A click or key while pending is also ignored.
	var third: Dictionary = hook.activate("sell", _item("r"), snap)
	assert_false(bool(third["sent"]))
	assert_eq(_sent.size(), 1)
	# After the result, a new action may send under a new id.
	hook.handle_result(int(first["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, hook.ui.ledger_message(LedgerWire.CODE_OK))
	var later: Dictionary = hook.try_sell(_item("s"), snap)
	assert_true(bool(later["sent"]))
	assert_ne(int(later["request_id"]), int(first["request_id"]))
	assert_eq(_sent.size(), 2)


func test_vendor_buy_is_omitted_without_an_offer_id() -> void:
	var hook := _hook(true)
	var hud := GearHudFormat.new(DataCatalog.load_default(), hook.ui)
	var item := _item()
	item.tier = 0
	var rows_without: Array = hud.action_rows(item, 20, 20, "")
	for raw in rows_without:
		assert_ne(String((raw as Dictionary)["command"]), LedgerWire.CMD_VENDOR_BUY)
	var omitted: Dictionary = hook.try_vendor_buy("", _hearth())
	assert_false(bool(omitted["sent"]))
	assert_eq(String(omitted["blocked"]), "omitted")
	assert_eq(_sent.size(), 0)
	var rows_with: Array = hud.action_rows(item, 20, 20, "offer-9")
	var found := false
	for raw in rows_with:
		var d: Dictionary = raw
		if String(d["command"]) == LedgerWire.CMD_VENDOR_BUY:
			found = true
			assert_eq(String(d["id"]), "vendor_buy:offer-9")
			assert_eq(String(d["offer_id"]), "offer-9")
			assert_true(String(d["text"]).contains("Vendor:"))
			assert_true(String(d["text"]).contains("(V)"))
	assert_true(found)
	var sent: Dictionary = hook.activate("vendor_buy:offer-9", item, _hearth())
	assert_true(bool(sent["sent"]))
	assert_eq(_sent.size(), 1)
	assert_eq(_sent[0]["payload_name"], LedgerWire.CMD_VENDOR_BUY)


func test_action_rows_include_key_hints_for_tier_salvage_and_sell() -> void:
	var ui := _ui()
	var hud := GearHudFormat.new(DataCatalog.load_default(), ui)
	var rows: Array = hud.action_rows(_item(), 20, 20, "")
	var ids: Array = []
	for raw in rows:
		ids.append(String((raw as Dictionary)["id"]))
	assert_true(ids.has("tier_up:1"))
	assert_true(ids.has("tier_up:10"))
	assert_true(ids.has("salvage"))
	assert_true(ids.has("sell"))
	var t0 := _item()
	t0.tier = 0
	var text: String = hud.inspect_panel(t0, null, 20, 20, true, true, "", "", true)
	assert_true(text.contains("[url=tier_up:1]"))
	assert_true(text.contains("[url=salvage]"))
	assert_true(text.contains("[url=sell]"))
	assert_true(text.contains("(T)"))
	assert_true(text.contains("(R)"))
	assert_true(text.contains("(F)"))
	assert_false(text.contains("vendor_buy:"))
	assert_false(text.contains(ui.text("ledger_offline")))
	assert_true(text.contains("Vendor:"))


func test_stale_result_does_not_replace_the_line() -> void:
	var hook := _hook(true)
	var sent: Dictionary = hook.try_sell(_item(), _hearth())
	assert_false(hook.handle_result(int(sent["request_id"]) + 1, LedgerWire.CODE_OK, LedgerWire.CMD_SELL, hook.ui.ledger_message(LedgerWire.CODE_OK)))
	assert_eq(hook.status, hook.ui.text("ledger_pending"))
	assert_true(hook.is_pending())


func test_pending_request_times_out_and_ignores_a_late_reply() -> void:
	var hook := _hook(true)
	var ledger: LedgerClient = hook.ledger
	var sent: Dictionary = hook.try_sell(_item(), _hearth())
	assert_true(bool(sent["sent"]))
	assert_true(hook.is_pending())
	assert_true(ledger.has_pending(int(sent["request_id"])))
	var start: int = hook.pending_started_msec
	var bound: int = hook.ui.ledger_request_timeout_ms
	assert_eq(bound, 10000)
	assert_false(hook.poll_timeout(start + bound - 1))
	assert_true(hook.is_pending())
	assert_eq(hook.status, hook.ui.text("ledger_pending"))
	assert_true(hook.poll_timeout(start + bound))
	assert_false(hook.is_pending())
	assert_eq(hook.status, hook.ui.text("ledger_timeout"))
	assert_false(ledger.has_pending(int(sent["request_id"])))
	# A late result does not replace the retry copy.
	assert_false(hook.handle_result(int(sent["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_SELL, hook.ui.ledger_message(LedgerWire.CODE_OK)))
	assert_eq(hook.status, hook.ui.text("ledger_timeout"))
	# The action can be retried under a new id.
	var again: Dictionary = hook.try_sell(_item(), _hearth())
	assert_true(bool(again["sent"]))
	assert_ne(int(again["request_id"]), int(sent["request_id"]))
	assert_true(hook.is_pending())
	assert_eq(hook.status, hook.ui.text("ledger_pending"))
