extends GutTest
## Ledger request ids, result mapping, decode adapter and UI guards.


var _sent: Array = []


func _ui() -> GearUiSettings:
	return GearUiSettings.load_default()


func _live_ui() -> GearUiSettings:
	var ui := _ui()
	ui.ledger_commands["tier_up"] = true
	ui.ledger_commands["salvage"] = true
	ui.ledger_commands["sell"] = true
	ui.ledger_commands["vendor_buy"] = true
	return ui


func _client(ui: GearUiSettings = null) -> LedgerClient:
	_sent.clear()
	var settings: GearUiSettings = ui if ui != null else _live_ui()
	return LedgerClient.new(settings, Callable(self, "_record_send"))


func _record_send(encoded: Dictionary) -> void:
	_sent.append(encoded)


func _item(drop_id: String, location: String = ItemState.LOC_INVENTORY) -> ItemState:
	var it := ItemState.new()
	it.drop_id = drop_id
	it.slot = ItemState.SLOT_WEAPON
	it.base_id = "lumen_rod"
	it.display_base = "Lumen Rod"
	it.tier = 4
	it.location = location
	return it


func _snap(known: bool, town: bool, zone_id: String = "") -> WorldSnapshot:
	var snap := WorldSnapshot.new()
	snap.zone_known = known
	snap.is_town = town
	snap.zone_id = zone_id
	return snap


func _hearth() -> WorldSnapshot:
	return _snap(true, true, LocalSim.ZONE_HEARTH)


func test_pack_keeps_ledger_commands_disabled() -> void:
	var ui := _ui()
	assert_true(ui.is_valid())
	assert_false(ui.command_ready("tier_up"))
	assert_false(ui.command_ready("salvage"))
	assert_false(ui.command_ready("sell"))
	assert_false(ui.command_ready("vendor_buy"))
	for key in LedgerWire.RESULT_KEYS:
		assert_true(ui.ledger_results.has(key), key)
		assert_gt(String(ui.ledger_results[key]).length(), 0, key)


func test_request_ids_are_monotonic_and_never_zero() -> void:
	var c := _client()
	var snap := _hearth()
	var a: Dictionary = c.request_tier_up(_item("a"), 1, snap)
	var b: Dictionary = c.request_tier_up(_item("b"), 1, snap)
	var d: Dictionary = c.request_salvage(_item("c"), snap)
	assert_eq(int(a["request_id"]), 1)
	assert_eq(int(b["request_id"]), 2)
	assert_eq(int(d["request_id"]), 3)
	assert_gt(int(a["request_id"]), 0)
	assert_gt(int(b["request_id"]), int(a["request_id"]))
	assert_gt(int(d["request_id"]), int(b["request_id"]))
	c._next_id = 9223372036854775807
	var last: Dictionary = c.request_sell(_item("d"), snap)
	assert_eq(int(last["request_id"]), 9223372036854775807)
	var wrapped: Dictionary = c.request_vendor_buy("offer-1", snap)
	assert_eq(int(wrapped["request_id"]), 1)
	assert_ne(int(wrapped["request_id"]), 0)


func test_idempotent_resend_reuses_pending_request_id() -> void:
	var c := _client()
	var snap := _hearth()
	var item := _item("same")
	var first: Dictionary = c.request_tier_up(item, 10, snap)
	var again: Dictionary = c.request_tier_up(item, 10, snap)
	assert_true(bool(first["sent"]))
	assert_false(bool(first["resent"]))
	assert_true(bool(again["sent"]))
	assert_true(bool(again["resent"]))
	assert_eq(int(again["request_id"]), int(first["request_id"]))
	assert_eq(_sent.size(), 2)
	assert_eq(int(_sent[0]["payload"][LedgerWire.TIER_UP_REQUEST_ID]), int(first["request_id"]))
	assert_eq(int(_sent[1]["payload"][LedgerWire.TIER_UP_REQUEST_ID]), int(first["request_id"]))
	assert_eq(c.pending_count(), 1)
	# A different step count is a new request.
	var other: Dictionary = c.request_tier_up(item, 11, snap)
	assert_false(bool(other["resent"]))
	assert_ne(int(other["request_id"]), int(first["request_id"]))
	assert_eq(c.pending_count(), 2)
	var handled: Dictionary = c.handle_result({
		"request_id": int(first["request_id"]),
		"code": LedgerWire.CODE_OK,
	})
	assert_true(bool(handled["pending_cleared"]))
	assert_eq(c.pending_count(), 1)
	# After the result, the same body allocates a new id.
	var next: Dictionary = c.request_tier_up(item, 10, snap)
	assert_false(bool(next["resent"]))
	assert_ne(int(next["request_id"]), int(first["request_id"]))


func test_every_ledger_code_maps_to_packed_copy() -> void:
	var ui := _ui()
	var seen: Dictionary = {}
	var codes: PackedInt32Array = LedgerWire.all_codes()
	assert_eq(codes.size(), 16)
	for code in codes:
		var key: String = LedgerWire.result_key(code)
		var message: String = ui.ledger_message(code)
		assert_ne(key, "", "code %d" % code)
		assert_ne(message, "", "code %s has no packed copy" % key)
		assert_false(seen.has(message) and key != "UNSPECIFIED" and key != "FAULT", "duplicate copy for %s" % key)
		# UNSPECIFIED and FAULT may share a generic line; every other code is distinct.
		if key != "UNSPECIFIED" and key != "FAULT":
			seen[message] = key
		var handled: Dictionary = LedgerClient.new(ui).handle_result({
			"payload_field": LedgerWire.SERVER_LEDGER_RESULT,
			"payload": {
				LedgerWire.LEDGER_RESULT_REQUEST_ID: 7,
				LedgerWire.LEDGER_RESULT_CODE: code,
			},
		})
		assert_eq(int(handled["code"]), code)
		assert_eq(String(handled["message"]), message)
	# No code fallback for an unknown value.
	assert_eq(ui.ledger_message(99), "")
	assert_eq(LedgerWire.result_key(99), "")


func test_decode_adapter_accepts_named_and_field_number_shapes() -> void:
	var named: Dictionary = LedgerWire.decode_result({"request_id": 11, "code": LedgerWire.CODE_FROZEN})
	assert_true(bool(named["ok"]))
	assert_eq(int(named["request_id"]), 11)
	assert_eq(int(named["code"]), LedgerWire.CODE_FROZEN)
	var fields: Dictionary = LedgerWire.decode_result({
		LedgerWire.LEDGER_RESULT_REQUEST_ID: 12,
		LedgerWire.LEDGER_RESULT_CODE: LedgerWire.CODE_WALLET_FULL,
	})
	assert_eq(int(fields["request_id"]), 12)
	assert_eq(int(fields["code"]), LedgerWire.CODE_WALLET_FULL)
	var wrapped: Dictionary = LedgerWire.decode_result({
		"payload_field": LedgerWire.SERVER_LEDGER_RESULT,
		"payload": {
			LedgerWire.LEDGER_RESULT_REQUEST_ID: 13,
			LedgerWire.LEDGER_RESULT_CODE: LedgerWire.CODE_TIER_MAX,
		},
	})
	assert_eq(int(wrapped["request_id"]), 13)
	assert_eq(int(wrapped["code"]), LedgerWire.CODE_TIER_MAX)
	var missing: Dictionary = LedgerWire.decode_result(null)
	assert_false(bool(missing["ok"]))


func test_encoded_shapes_use_the_bound_field_numbers() -> void:
	var c := _client()
	var snap := _hearth()
	var up: Dictionary = c.request_tier_up(_item("uid-1"), 3, snap)
	var enc: Dictionary = up["encoded"]
	assert_eq(int(enc["payload_field"]), LedgerWire.CLIENT_TIER_UP)
	assert_eq(int(LedgerWire.CLIENT_TIER_UP), 8)
	assert_eq(int(LedgerWire.CLIENT_SALVAGE), 9)
	assert_eq(int(LedgerWire.CLIENT_SELL), 10)
	assert_eq(int(LedgerWire.CLIENT_VENDOR_BUY), 11)
	assert_eq(int(LedgerWire.SERVER_LEDGER_RESULT), 8)
	assert_eq(String(enc["payload"][LedgerWire.TIER_UP_ITEM_UID]), "uid-1")
	assert_eq(int(enc["payload"][LedgerWire.TIER_UP_STEPS]), 3)
	assert_eq(int(enc["payload"][LedgerWire.TIER_UP_REQUEST_ID]), int(up["request_id"]))
	var sal: Dictionary = c.request_salvage(_item("uid-2"), snap)["encoded"]
	assert_eq(int(sal["payload_field"]), 9)
	assert_eq(String(sal["payload"][LedgerWire.SALVAGE_ITEM_UID]), "uid-2")
	assert_true(sal["payload"].has(LedgerWire.SALVAGE_REQUEST_ID))
	var sell: Dictionary = c.request_sell(_item("uid-3"), snap)["encoded"]
	assert_eq(int(sell["payload_field"]), 10)
	var buy: Dictionary = c.request_vendor_buy("offer-9", snap)["encoded"]
	assert_eq(int(buy["payload_field"]), 11)
	assert_eq(String(buy["payload"][LedgerWire.VENDOR_BUY_OFFER_ID]), "offer-9")


func test_guards_block_steps_equipped_and_non_hearth() -> void:
	var c := _client()
	var hearth := _hearth()
	var wilds := _snap(true, false, "wilds")
	var unknown := _snap(false, false, "")
	var bag := _item("bag")
	var worn := _item("worn", ItemState.LOC_EQUIPPED)
	hearth.equipped_weapon = worn
	var bad0: Dictionary = c.request_tier_up(bag, 0, hearth)
	var bad1001: Dictionary = c.request_tier_up(bag, 1001, hearth)
	assert_false(bool(bad0["sent"]))
	assert_false(bool(bad1001["sent"]))
	assert_eq(int(bad0["request_id"]), 0)
	assert_true(String(bad0["refused"]).contains("1"))
	var ok1: Dictionary = c.request_tier_up(bag, 1, hearth)
	var ok1000: Dictionary = c.request_tier_up(_item("bag-2"), 1000, hearth)
	assert_true(bool(ok1["sent"]))
	assert_true(bool(ok1000["sent"]))
	var salvage_eq: Dictionary = c.request_salvage(worn, hearth)
	var sell_eq: Dictionary = c.request_sell(worn, hearth)
	assert_false(bool(salvage_eq["sent"]))
	assert_false(bool(sell_eq["sent"]))
	assert_eq(String(salvage_eq["refused"]), c.ui.ledger_message(LedgerWire.CODE_ITEM_EQUIPPED))
	# Equipped-by-drop-id, even if location is still inventory.
	var also := _item("worn", ItemState.LOC_INVENTORY)
	assert_true(c.is_equipped(also, hearth))
	assert_false(bool(c.request_sell(also, hearth)["sent"]))
	# Tier-up of an equipped item is still allowed; only sell/salvage are blocked.
	assert_true(bool(c.request_tier_up(worn, 1, hearth)["sent"]))
	var sent_before: int = _sent.size()
	assert_false(bool(c.request_tier_up(bag, 1, unknown)["sent"]))
	assert_false(bool(c.request_salvage(bag, wilds)["sent"]))
	assert_eq(String(c.request_sell(bag, unknown)["refused"]), c.ui.text("hearth_only"))
	assert_eq(_sent.size(), sent_before)
	# A known Hearth via zone_id only (is_town false would be inconsistent,
	# but zone_id == hearth still counts when the zone is known).
	var by_id := _snap(true, false, LocalSim.ZONE_HEARTH)
	assert_true(c.in_hearth(by_id))
	assert_true(bool(c.request_vendor_buy("offer-2", by_id)["sent"]))


func test_disabled_ledger_commands_do_not_send() -> void:
	var c := _client(_ui())
	var snap := _hearth()
	var item := _item("bag")
	assert_false(bool(c.request_tier_up(item, 1, snap)["sent"]))
	assert_false(bool(c.request_salvage(item, snap)["sent"]))
	assert_false(bool(c.request_sell(item, snap)["sent"]))
	assert_false(bool(c.request_vendor_buy("offer", snap)["sent"]))
	assert_eq(_sent.size(), 0)
	assert_eq(c.pending_count(), 0)
	assert_eq(String(c.request_tier_up(item, 1, snap)["refused"]), c.ui.text("action_unavailable"))
