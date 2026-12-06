extends GutTest
## Inspect-panel ledger hook: one request per action, status line, offline, no double-send.


var _sent: Array = []
var _restore_session: bool = false
var _saved_lobby: LobbyClient
var _saved_snap: WorldSnapshot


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


func after_each() -> void:
	if not _restore_session:
		return
	GameSession.lobby_client = _saved_lobby
	GameSession.curr_snapshot = _saved_snap
	_restore_session = false
	_saved_lobby = null
	_saved_snap = null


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
	assert_eq(ui.text("key_salvage"), "C")
	assert_eq(ui.text("key_sell"), "X")
	assert_eq(ui.hold_confirm_ms, 600)
	assert_eq(ui.tap_confirm_window_ms, 3000)
	assert_eq(ui.touch_min_dp, 48)
	assert_eq(ui.touch_gap_dp, 8)


func test_each_action_sends_exactly_one_request_with_a_fresh_id() -> void:
	var hook := _hook(true)
	var snap := _hearth()
	var ids: Array = []
	var r1: Dictionary = hook.try_tier_up(_item("a"), snap, 1)
	assert_true(bool(r1["sent"]))
	ids.append(int(r1["request_id"]))
	assert_eq(hook.status_for("a"), hook.ui.text("ledger_pending"))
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
	assert_eq(hook.status_for("bag-1"), hook.ui.text("ledger_pending"))
	var ok_copy: String = hook.ui.ledger_message(LedgerWire.CODE_OK)
	assert_true(hook.handle_result(int(sent["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_SELL, ok_copy))
	assert_eq(hook.status_for("bag-1"), ok_copy)
	assert_false(hook.is_pending())
	# A later refusal replaces the line.
	var up: Dictionary = hook.try_tier_up(_item("e"), _hearth(), 3)
	var froze: String = hook.ui.ledger_message(LedgerWire.CODE_FROZEN)
	assert_true(hook.handle_result(int(up["request_id"]), LedgerWire.CODE_FROZEN, LedgerWire.CMD_TIER_UP, froze))
	assert_eq(hook.status_for("e"), froze)
	assert_eq(hook.status_for("bag-1"), ok_copy, "another item's line is untouched")
	# A client-side refusal also writes the line and sends nothing.
	var equipped := _item("eq")
	equipped.location = ItemState.LOC_EQUIPPED
	var refused: Dictionary = hook.try_sell(equipped, _hearth())
	assert_false(bool(refused["sent"]))
	assert_eq(hook.status_for("eq"), hook.ui.ledger_message(LedgerWire.CODE_ITEM_EQUIPPED))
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
		assert_eq(hook.status_for("bag-1"), hook.ui.text("ledger_offline"))
	assert_eq(_sent.size(), 0)
	assert_eq(hook.pending_id, 0)
	var hud := GearHudFormat.new(DataCatalog.load_default(), hook.ui)
	var text: String = hud.inspect_panel(item, null, 20, 20, true, false, "", hook.status_for("bag-1"), false)
	assert_true(text.contains(hook.ui.text("ledger_offline")))
	assert_true(text.contains("Lumen Rod T4"))
	# Listen-host / solo must not invent a success line.
	assert_false(text.contains(hook.ui.ledger_message(LedgerWire.CODE_OK)))


func test_no_double_send_while_pending() -> void:
	var hook := _hook(true)
	var snap := _hearth()
	var first: Dictionary = hook.try_tier_up(_item("p"), snap, 1)
	assert_true(bool(first["sent"]))
	var waiting: String = hook.status_for("p")
	assert_eq(waiting, hook.ui.text("ledger_pending"))
	var second: Dictionary = hook.try_salvage(_item("q"), snap)
	assert_false(bool(second["sent"]))
	assert_eq(String(second["blocked"]), "pending")
	assert_eq(hook.status_for("p"), waiting)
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
	assert_false(text.contains("[url=salvage]"), "salvage is hold-to-confirm, not a click")
	assert_false(text.contains("[url=sell]"), "sell is hold-to-confirm, not a click")
	assert_true(text.contains("(T)"))
	assert_true(text.contains("Salvage: hold C"))
	assert_true(text.contains("Sell: hold X"))
	assert_false(text.contains("(R)"))
	assert_false(text.contains("(F)"))
	assert_false(text.contains("vendor_buy:"))
	assert_false(text.contains(ui.text("ledger_offline")))
	assert_true(text.contains("Vendor:"))


func test_stale_result_does_not_replace_the_line() -> void:
	var hook := _hook(true)
	var sent: Dictionary = hook.try_sell(_item(), _hearth())
	assert_false(hook.handle_result(int(sent["request_id"]) + 1, LedgerWire.CODE_OK, LedgerWire.CMD_SELL, hook.ui.ledger_message(LedgerWire.CODE_OK)))
	assert_eq(hook.status_for("bag-1"), hook.ui.text("ledger_pending"))
	assert_true(hook.is_pending())


func test_timeout_clears_only_the_ui_state_and_keeps_the_ledger_row() -> void:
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
	assert_eq(hook.status_for("bag-1"), hook.ui.text("ledger_pending"))
	assert_true(hook.poll_timeout(start + bound))
	assert_false(hook.is_pending())
	assert_eq(hook.status_for("bag-1"), hook.ui.text("ledger_timeout"))
	assert_true(ledger.has_pending(int(sent["request_id"])), "the ledger row stays until the session ends")


func test_retry_after_a_timeout_reuses_the_request_id() -> void:
	var hook := _hook(true)
	var sent: Dictionary = hook.try_tier_up(_item("t"), _hearth(), 1)
	hook.poll_timeout(hook.pending_started_msec + hook.ui.ledger_request_timeout_ms)
	var again: Dictionary = hook.try_tier_up(_item("t"), _hearth(), 1)
	assert_true(bool(again["sent"]))
	assert_true(bool(again["resent"]), "an identical retry is a resend")
	assert_eq(int(again["request_id"]), int(sent["request_id"]))
	assert_true(hook.is_pending())
	assert_eq(hook.status_for("t"), hook.ui.text("ledger_pending"))
	assert_eq(_sent.size(), 2, "the same id goes out twice; the host dedupes by id")
	# A different action still gets a new id.
	hook.handle_result(int(sent["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, "")
	var other: Dictionary = hook.try_tier_up(_item("t"), _hearth(), 2)
	assert_ne(int(other["request_id"]), int(sent["request_id"]))
	assert_false(bool(other["resent"]))


func test_a_late_reply_after_a_timeout_is_applied_once() -> void:
	var hook := _hook(true)
	var sent: Dictionary = hook.try_tier_up(_item("t"), _hearth(), 1)
	var id: int = int(sent["request_id"])
	hook.poll_timeout(hook.pending_started_msec + hook.ui.ledger_request_timeout_ms)
	var ok_copy: String = hook.ui.ledger_message(LedgerWire.CODE_OK)
	assert_true(hook.handle_result(id, LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, ok_copy), "a slow success is not lost")
	assert_eq(hook.status_for("t"), ok_copy)
	assert_false(hook.handle_result(id, LedgerWire.CODE_FROZEN, LedgerWire.CMD_TIER_UP, hook.ui.ledger_message(LedgerWire.CODE_FROZEN)), "a second reply for the same id changes nothing")
	assert_eq(hook.status_for("t"), ok_copy)


func test_a_reply_for_the_retry_clears_both_the_pending_and_timed_out_id() -> void:
	var hook := _hook(true)
	var sent: Dictionary = hook.try_sell(_item("s"), _hearth())
	var id: int = int(sent["request_id"])
	hook.poll_timeout(hook.pending_started_msec + hook.ui.ledger_request_timeout_ms)
	hook.try_sell(_item("s"), _hearth())
	assert_true(hook.is_pending())
	assert_true(hook.handle_result(id, LedgerWire.CODE_OK, LedgerWire.CMD_SELL, hook.ui.ledger_message(LedgerWire.CODE_OK)))
	assert_false(hook.is_pending())
	assert_false(hook.handle_result(id, LedgerWire.CODE_OK, LedgerWire.CMD_SELL, hook.ui.ledger_message(LedgerWire.CODE_OK)))


func test_a_status_line_belongs_to_its_item() -> void:
	var hook := _hook(true)
	var a: Dictionary = hook.try_tier_up(_item("a"), _hearth(), 1)
	hook.handle_result(int(a["request_id"]), LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, hook.ui.ledger_message(LedgerWire.CODE_OK))
	assert_eq(hook.status_for("a"), hook.ui.ledger_message(LedgerWire.CODE_OK))
	assert_eq(hook.status_for("b"), "", "another item shows no stale Done.")
	var hud := GearHudFormat.new(DataCatalog.load_default(), hook.ui)
	var other: String = hud.inspect_panel(_item("b"), null, 20, 20, true, true, "", hook.status_for("b"), true)
	assert_false(other.contains(hook.ui.ledger_message(LedgerWire.CODE_OK)))


func test_binding_a_new_ledger_drops_ids_from_the_old_session() -> void:
	var hook := _hook(true)
	var sent: Dictionary = hook.try_tier_up(_item("t"), _hearth(), 1)
	var id: int = int(sent["request_id"])
	hook.poll_timeout(hook.pending_started_msec + hook.ui.ledger_request_timeout_ms)
	hook.bind(_live_ledger(), true)
	assert_false(hook.handle_result(id, LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, "x"), "an old session's id means nothing here")


func test_session_start_ids_are_random_52_bit_and_leave_headroom() -> void:
	var seen: Dictionary = {}
	for i in 50:
		var s: int = LedgerClient.new_session_start_id()
		assert_gt(s, 1)
		assert_lt(s, 1 << 52)
		assert_lt(s + 1000000, 1 << 52, "a million requests stay inside 52 bits")
		seen[s] = true
	assert_eq(seen.size(), 50, "fresh starts do not collide")
	var big := false
	for s in seen:
		if int(s) > 1000000000:
			big = true
	assert_true(big, "starts are spread over the 52-bit range, not a small counter")


func test_wire_not_ready_cannot_send_and_says_so() -> void:
	var ui := _ui()
	var hook := GearLedgerActions.new(ui, _live_ledger(), false)
	assert_false(hook.can_send(), "wire_ready=false")
	var res: Dictionary = hook.try_tier_up(_item("w"), _hearth(), 1)
	assert_false(bool(res["sent"]))
	assert_eq(String(res["blocked"]), "offline")
	assert_eq(hook.status_for("w"), ui.text("ledger_offline"))
	assert_eq(_sent.size(), 0)
	var ready_but_no_ledger := GearLedgerActions.new(ui, null, true)
	assert_false(ready_but_no_ledger.can_send(), "no ledger, no send")


func test_tier_up_batch_uses_the_default_steps() -> void:
	var hook := _hook(true)
	var res: Dictionary = hook.activate("tier_up_batch", _item("batch"), _hearth())
	assert_true(bool(res["sent"]))
	assert_eq(hook.ui.default_batch_steps, 10)
	assert_eq(int(_sent[0]["payload"][LedgerWire.TIER_UP_STEPS]), hook.ui.default_batch_steps)


func test_action_rows_are_hidden_outside_the_hearth() -> void:
	var ui := _ui()
	var hud := GearHudFormat.new(DataCatalog.load_default(), ui)
	var t0 := _item()
	t0.tier = 0
	var out: String = hud.inspect_panel(t0, null, 20, 20, false, true, "", "", true)
	assert_false(out.contains("[url="), "no clickable rows outside the Hearth")
	assert_false(out.contains("Sell: hold"))
	assert_false(out.contains("Salvage: hold"))
	assert_true(out.contains("Lumen Rod"))
	var inside: String = hud.inspect_panel(t0, null, 20, 20, true, true, "", "", true)
	assert_true(inside.contains("[url=tier_up:1]"))
	assert_true(inside.contains("Sell: hold X"))


func test_item_names_and_status_are_bbcode_escaped() -> void:
	var ui := _ui()
	var hud := GearHudFormat.new(DataCatalog.load_default(), ui)
	var it := _item()
	it.display_base = "[b]Evil[/b] [url=sell]Rod"
	var out: String = hud.inspect_panel(it, null, 20, 20, true, true, "", "[color=red]hi[/color]", true)
	assert_false(out.contains("[b]"), "item name cannot open a tag")
	assert_false(out.contains("[url=sell]Rod"))
	assert_false(out.contains("[color=red]"))
	assert_true(out.contains("[lb]b[rb]Evil[lb]/b[rb]"))
	assert_true(out.contains("[lb]color=red[rb]hi[lb]/color[rb]"))
	var plain: String = hud.inspect_panel(it, null, 20, 20, true, true, "", "", false)
	assert_true(plain.contains("[b]Evil[/b]"), "plain text is left alone")


# --- Sell and Salvage need a confirm -------------------------------------------

func test_activate_never_sells_or_salvages_on_one_press() -> void:
	var hook := _hook(true)
	for action in ["sell", "salvage"]:
		var res: Dictionary = hook.activate(action, _item("one"), _hearth())
		assert_false(bool(res["sent"]), "%s: a single press does nothing" % action)
		assert_eq(String(res["blocked"]), "confirm_required")
	assert_eq(_sent.size(), 0)
	assert_false(hook.is_pending())


func test_holding_a_key_for_the_full_time_sends_exactly_one_request() -> void:
	var hook := _hook(true)
	var item := _item("h")
	var snap := _hearth()
	var hold: int = hook.ui.hold_confirm_ms
	assert_eq(hold, 600)
	var r: Dictionary = hook.hold_step(true, false, item, snap, 1000)
	assert_eq(String(r["fired"]), "")
	r = hook.hold_step(true, false, item, snap, 1000 + hold - 1)
	assert_eq(String(r["fired"]), "")
	assert_eq(_sent.size(), 0, "just under 0.6 s sends nothing")
	assert_true(hook.confirm.hold_progress(1000 + hold - 1) > 0.99)
	r = hook.hold_step(true, false, item, snap, 1000 + hold)
	assert_eq(String(r["fired"]), "sell")
	assert_eq(_sent.size(), 1)
	assert_eq(_sent[0]["payload_name"], LedgerWire.CMD_SELL)
	# Still holding does not fire again.
	hook.hold_step(true, false, item, snap, 1000 + hold * 3)
	assert_eq(_sent.size(), 1)


func test_salvage_key_holds_to_salvage() -> void:
	var hook := _hook(true)
	var item := _item("h2")
	var snap := _hearth()
	hook.hold_step(false, true, item, snap, 0)
	var r: Dictionary = hook.hold_step(false, true, item, snap, hook.ui.hold_confirm_ms)
	assert_eq(String(r["fired"]), "salvage")
	assert_eq(_sent[0]["payload_name"], LedgerWire.CMD_SALVAGE)


func test_releasing_early_cancels_with_no_effect() -> void:
	var hook := _hook(true)
	var item := _item("h3")
	var snap := _hearth()
	hook.hold_step(true, false, item, snap, 0)
	hook.hold_step(true, false, item, snap, 400)
	hook.hold_step(false, false, item, snap, 450)
	assert_false(hook.confirm.is_holding())
	# Pressing again starts a fresh clock: the earlier 450 ms does not count.
	hook.hold_step(true, false, item, snap, 500)
	var r: Dictionary = hook.hold_step(true, false, item, snap, 500 + hook.ui.hold_confirm_ms - 1)
	assert_eq(String(r["fired"]), "")
	assert_eq(_sent.size(), 0)
	assert_false(hook.is_pending())


func test_changing_the_selection_cancels_the_hold() -> void:
	var hook := _hook(true)
	var snap := _hearth()
	hook.hold_step(true, false, _item("one"), snap, 0)
	hook.hold_step(true, false, _item("one"), snap, 500)
	var r: Dictionary = hook.hold_step(true, false, _item("two"), snap, 700)
	assert_eq(String(r["fired"]), "", "the selection changed")
	assert_false(hook.confirm.is_holding())
	# Still holding on the new item does not start a hold or fire until released.
	r = hook.hold_step(true, false, _item("two"), snap, 5000)
	assert_eq(String(r["fired"]), "")
	assert_eq(_sent.size(), 0)
	hook.hold_step(false, false, _item("two"), snap, 5001)
	hook.hold_step(true, false, _item("two"), snap, 5002)
	r = hook.hold_step(true, false, _item("two"), snap, 5002 + hook.ui.hold_confirm_ms)
	assert_eq(String(r["fired"]), "sell")
	assert_eq(_sent.size(), 1)


func test_both_keys_at_once_never_fire() -> void:
	var hook := _hook(true)
	var item := _item("both")
	var snap := _hearth()
	hook.hold_step(true, false, item, snap, 0)
	hook.hold_step(true, true, item, snap, 100)
	var r: Dictionary = hook.hold_step(true, true, item, snap, 5000)
	assert_eq(String(r["fired"]), "")
	assert_eq(_sent.size(), 0)


func test_a_held_key_in_the_hearth_only_rules_still_goes_to_the_ledger_guard() -> void:
	var hook := _hook(true)
	var equipped := _item("eq")
	equipped.location = ItemState.LOC_EQUIPPED
	hook.hold_step(true, false, equipped, _hearth(), 0)
	var r: Dictionary = hook.hold_step(true, false, equipped, _hearth(), hook.ui.hold_confirm_ms)
	assert_eq(String(r["fired"]), "sell")
	assert_false(bool(r["result"]["sent"]), "the ledger refuses an equipped item; nothing is sent")
	assert_eq(_sent.size(), 0)
	assert_eq(hook.status_for("eq"), hook.ui.ledger_message(LedgerWire.CODE_ITEM_EQUIPPED))


func test_one_tap_never_sells_or_salvages() -> void:
	var hook := _hook(true)
	var item := _item("tap")
	var snap := _hearth()
	for action in ["sell", "salvage"]:
		var r: Dictionary = hook.tap(action, item, snap, 0)
		assert_false(bool(r["sent"]), "%s: the first tap only arms" % action)
		assert_eq(String(r["blocked"]), "armed")
		hook.confirm.disarm()
	assert_eq(_sent.size(), 0)
	assert_false(hook.is_pending())


func test_second_tap_inside_the_window_confirms() -> void:
	var hook := _hook(true)
	var item := _item("tap2")
	var snap := _hearth()
	assert_eq(hook.button_label("sell", "tap2", 0), "Sell")
	hook.tap("sell", item, snap, 1000)
	assert_eq(hook.button_label("sell", "tap2", 1000), "Tap again to sell")
	assert_eq(hook.button_label("salvage", "tap2", 1000), "Salvage", "only the tapped button changes")
	var r: Dictionary = hook.tap("sell", item, snap, 1000 + hook.ui.tap_confirm_window_ms - 1)
	assert_true(bool(r["sent"]))
	assert_eq(_sent.size(), 1)
	assert_eq(_sent[0]["payload_name"], LedgerWire.CMD_SELL)
	assert_eq(hook.button_label("sell", "tap2", 1500), "Sell", "the prompt is gone after the confirm")


func test_tap_window_expires_after_three_seconds() -> void:
	var hook := _hook(true)
	var item := _item("tap3")
	var snap := _hearth()
	assert_eq(hook.ui.tap_confirm_window_ms, 3000)
	hook.tap("salvage", item, snap, 0)
	assert_eq(hook.button_label("salvage", "tap3", 2999), "Tap again to salvage")
	assert_eq(hook.button_label("salvage", "tap3", 3000), "Salvage", "the caption reverts when the window ends")
	var late: Dictionary = hook.tap("salvage", item, snap, 3000)
	assert_false(bool(late["sent"]), "a tap after the window only re-arms")
	assert_eq(_sent.size(), 0)
	var again: Dictionary = hook.tap("salvage", item, snap, 3500)
	assert_true(bool(again["sent"]), "and the next tap inside the new window confirms")
	assert_eq(_sent.size(), 1)


func test_tap_on_another_item_or_button_does_not_confirm() -> void:
	var hook := _hook(true)
	var snap := _hearth()
	hook.tap("sell", _item("a"), snap, 0)
	var r: Dictionary = hook.tap("sell", _item("b"), snap, 100)
	assert_false(bool(r["sent"]), "the selection changed")
	r = hook.tap("salvage", _item("b"), snap, 200)
	assert_false(bool(r["sent"]), "the other button only arms itself")
	assert_eq(_sent.size(), 0)


func test_refused_taps_never_arm() -> void:
	var hook := _hook(true)
	var item := _item("x")
	var r: Dictionary = hook.tap("sell", item, WorldSnapshot.new(), 0)
	assert_false(bool(r["sent"]))
	assert_eq(hook.button_label("sell", "x", 0), "Sell", "outside the Hearth: no prompt")
	var offline := _hook(false)
	r = offline.tap("sell", item, _hearth(), 0)
	assert_eq(String(r["blocked"]), "offline")
	assert_eq(offline.button_label("sell", "x", 0), "Sell")


func test_confirm_prompt_shows_the_host_yield_only_when_it_has_one() -> void:
	var hook := _hook(true)
	var item := _item("y")
	hook.tap("sell", item, _hearth(), 0)
	assert_eq(hook.button_label("sell", "y", 10), "Tap again to sell", "no host value: no number")
	assert_eq(hook.host_yield("sell", "y"), -1)
	hook.set_host_yield("sell", "y", 1234)
	assert_eq(hook.button_label("sell", "y", 10), "Tap again to sell for 1,234 Glint")
	hook.confirm.cancel_hold()
	hook.confirm.hold_step(false, false, "y", 0)
	hook.confirm.hold_step(false, true, "y", 1)
	hook.set_host_yield("salvage", "y", 77)
	assert_eq(hook.hold_prompt("y"), "Keep holding to salvage for 77 Dust")
	hook.confirm.cancel_hold()
	hook.confirm.hold_step(false, false, "z", 2)
	hook.confirm.hold_step(true, false, "z", 3)
	assert_eq(hook.hold_prompt("z"), "Keep holding to sell", "no host value for z")
	assert_eq(hook.hold_prompt("y"), "", "the prompt belongs to the held item")


func test_touch_panel_leaves_out_the_hold_rows() -> void:
	var ui := _ui()
	var hud := GearHudFormat.new(DataCatalog.load_default(), ui)
	var t0 := _item()
	t0.tier = 0
	var out: String = hud.inspect_panel(t0, null, 20, 20, true, true, "", "", true, true)
	assert_false(out.contains("hold X"))
	assert_false(out.contains("hold C"))
	assert_true(out.contains("[url=tier_up:1]"))


func test_status_rows_cap_evicts_the_oldest() -> void:
	var hook := _hook(true)
	var snap := WorldSnapshot.new()
	for i in range(GearLedgerActions.MAX_STATUS_ROWS + 1):
		hook.try_sell(_item("stat-%d" % i), snap)
	assert_eq(hook._statuses.size(), GearLedgerActions.MAX_STATUS_ROWS)
	assert_eq(hook.status_for("stat-0"), "")
	assert_eq(hook.status_for("stat-1"), hook.ui.text("hearth_only"))
	assert_eq(hook.status_for("stat-%d" % GearLedgerActions.MAX_STATUS_ROWS), hook.ui.text("hearth_only"))


func test_timed_out_rows_cap_evicts_the_oldest() -> void:
	var hook := _hook(true)
	var snap := _hearth()
	var bound: int = hook.ui.ledger_request_timeout_ms
	var ids: Array = []
	for i in range(GearLedgerActions.MAX_TIMED_OUT + 1):
		var r: Dictionary = hook.try_tier_up(_item("to-%d" % i), snap, 1)
		assert_true(bool(r["sent"]), "row %d" % i)
		ids.append(int(r["request_id"]))
		assert_true(hook.poll_timeout(hook.pending_started_msec + bound))
	assert_eq(hook._timed_out.size(), GearLedgerActions.MAX_TIMED_OUT)
	assert_false(hook._timed_out.has(int(ids[0])))
	assert_true(hook._timed_out.has(int(ids[1])))
	assert_true(hook._timed_out.has(int(ids[GearLedgerActions.MAX_TIMED_OUT])))
	assert_false(hook.handle_result(int(ids[0]), LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, "Done."))
	assert_true(hook.handle_result(int(ids[1]), LedgerWire.CODE_OK, LedgerWire.CMD_TIER_UP, "Done."))
	assert_eq(hook.status_for("to-1"), "Done.")
	assert_eq(hook._timed_out.size(), GearLedgerActions.MAX_TIMED_OUT - 1)


func test_touch_slot_press_then_tap_again_sells() -> void:
	var arena_script := load("res://src/render/arena.gd")
	var arena: Node2D = arena_script.new()
	add_child_autofree(arena)
	_saved_lobby = GameSession.lobby_client
	_saved_snap = GameSession.curr_snapshot
	_restore_session = true
	var item := _item("touch-sell")
	var snap := _hearth()
	var inv: Array[ItemState] = []
	inv.resize(8)
	inv[0] = item
	snap.inventory = inv
	GameSession.curr_snapshot = snap
	var lc := LobbyClient.new()
	add_child_autofree(lc)
	lc.player_id = 1
	lc.connected = true
	lc.ledger.bind_send(Callable(self, "_record_send"))
	GameSession.lobby_client = lc
	_sent.clear()
	arena._sticks.using_touch = true
	arena._update_gear_inspect(snap)
	var slots: VBoxContainer = arena._gear_slots
	assert_not_null(slots)
	assert_true(slots.visible, "slot buttons show on touch")
	var slot1: Button = slots.find_child("GearSlot1", true, false)
	assert_not_null(slot1)
	var min_px: float = arena._touch_min_px()
	var gap_px: int = arena._touch_gap_px()
	assert_gte(slot1.custom_minimum_size.x, min_px)
	assert_gte(slot1.custom_minimum_size.y, min_px)
	assert_eq(slots.get_theme_constant("separation"), gap_px)
	assert_false(arena._gear_buttons.visible, "Sell is hidden until a slot is selected")
	assert_eq(arena._gear_inspect_slot, 0)
	slot1.pressed.emit()
	assert_eq(arena._gear_inspect_slot, 1)
	assert_true(arena._gear_buttons.visible)
	assert_true(arena._gear_sell_btn.visible)
	assert_eq(arena._gear_sell_btn.text, "Sell")
	arena._gear_sell_btn.pressed.emit()
	assert_eq(arena._gear_sell_btn.text, "Tap again to sell")
	assert_eq(_sent.size(), 0)
	assert_false(arena._ledger_actions.is_pending())
	arena._gear_sell_btn.pressed.emit()
	assert_eq(_sent.size(), 1, "the second tap inside the window sends one request")
	assert_eq(String(_sent[0]["payload_name"]), LedgerWire.CMD_SELL)
	assert_true(arena._ledger_actions.is_pending())
