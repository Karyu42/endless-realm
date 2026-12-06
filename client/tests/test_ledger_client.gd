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


func test_pack_enables_ledger_commands_and_has_copy_for_every_code() -> void:
	var ui := _ui()
	assert_true(ui.is_valid())
	assert_true(ui.command_ready("tier_up"))
	assert_true(ui.command_ready("salvage"))
	assert_true(ui.command_ready("sell"))
	assert_true(ui.command_ready("vendor_buy"))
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
		var lc := _client()
		var sent: Dictionary = lc.request_sell(_item("code-%d" % code), _hearth())
		var handled: Dictionary = lc.handle_result({
			"payload_field": LedgerWire.SERVER_LEDGER_RESULT,
			"payload": {
				LedgerWire.LEDGER_RESULT_REQUEST_ID: int(sent["request_id"]),
				LedgerWire.LEDGER_RESULT_CODE: code,
			},
		})
		assert_eq(int(handled["code"]), code)
		assert_eq(String(handled["message"]), message)
		assert_false(bool(handled["ignored"]))
		assert_eq(lc.last_message, message)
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
	var off := _ui()
	for key in ["tier_up", "salvage", "sell", "vendor_buy"]:
		off.ledger_commands[key] = false
	var c := _client(off)
	var snap := _hearth()
	var item := _item("bag")
	assert_false(bool(c.request_tier_up(item, 1, snap)["sent"]))
	assert_false(bool(c.request_salvage(item, snap)["sent"]))
	assert_false(bool(c.request_sell(item, snap)["sent"]))
	assert_false(bool(c.request_vendor_buy("offer", snap)["sent"]))
	assert_eq(_sent.size(), 0)
	assert_eq(c.pending_count(), 0)
	assert_eq(String(c.request_tier_up(item, 1, snap)["refused"]), c.ui.text("action_unavailable"))


func _proto_result(request_id: int, code: int) -> PackedByteArray:
	var msg = LedgerWire.PB.ServerMessage.new()
	var r = msg.new_ledger_result()
	r.set_request_id(request_id)
	r.set_code(code)
	return msg.to_bytes()


func test_one_counter_gives_unique_ids_across_command_types() -> void:
	var c := _client()
	var snap := _hearth()
	var ids: Array = []
	for i in range(5):
		ids.append(int(c.request_tier_up(_item("t%d" % i), 1 + i, snap)["request_id"]))
		ids.append(int(c.request_salvage(_item("a%d" % i), snap)["request_id"]))
		ids.append(int(c.request_sell(_item("s%d" % i), snap)["request_id"]))
		ids.append(int(c.request_vendor_buy("offer-%d" % i, snap)["request_id"]))
	assert_eq(ids.size(), 20)
	var seen: Dictionary = {}
	for id in ids:
		assert_gt(int(id), 0)
		assert_false(seen.has(id), "request id %d reused" % id)
		seen[id] = true
	# One space: strictly increasing 1..20 in send order, whatever the command.
	for i in range(ids.size()):
		assert_eq(int(ids[i]), i + 1)
	assert_eq(c.pending_count(), 20)


func test_result_routes_by_request_id_to_the_right_command() -> void:
	var c := _client()
	var snap := _hearth()
	var up: Dictionary = c.request_tier_up(_item("u"), 3, snap)
	var sal: Dictionary = c.request_salvage(_item("v"), snap)
	var sell: Dictionary = c.request_sell(_item("w"), snap)
	var buy: Dictionary = c.request_vendor_buy("offer", snap)
	# Answer out of order; each result clears only its own request.
	var r_sell: Dictionary = c.handle_result({"request_id": int(sell["request_id"]), "code": LedgerWire.CODE_OK})
	assert_eq(String(r_sell["command"]), LedgerWire.CMD_SELL)
	assert_eq(c.pending_count(), 3)
	assert_true(c.has_pending(int(up["request_id"])))
	assert_true(c.has_pending(int(sal["request_id"])))
	var r_buy: Dictionary = c.handle_result({"request_id": int(buy["request_id"]), "code": LedgerWire.CODE_VENDOR_TIER})
	assert_eq(String(r_buy["command"]), LedgerWire.CMD_VENDOR_BUY)
	assert_eq(String(r_buy["message"]), c.ui.ledger_message(LedgerWire.CODE_VENDOR_TIER))
	var r_up: Dictionary = c.handle_result({"request_id": int(up["request_id"]), "code": LedgerWire.CODE_INSUFFICIENT_FUNDS})
	assert_eq(String(r_up["command"]), LedgerWire.CMD_TIER_UP)
	assert_false(bool(r_up["accepted"]))
	assert_true(c.has_pending(int(sal["request_id"])))
	var r_sal: Dictionary = c.handle_result({"request_id": int(sal["request_id"]), "code": LedgerWire.CODE_OK})
	assert_eq(String(r_sal["command"]), LedgerWire.CMD_SALVAGE)
	assert_true(bool(r_sal["accepted"]))
	assert_eq(c.pending_count(), 0)


func test_stale_or_unknown_request_id_is_ignored() -> void:
	var c := _client()
	var snap := _hearth()
	var sent: Dictionary = c.request_sell(_item("x"), snap)
	var id: int = int(sent["request_id"])
	# Unknown id, zero id and a negative id change nothing.
	for bad in [id + 1, 0, -1, 999999]:
		var ign: Dictionary = c.handle_result({"request_id": bad, "code": LedgerWire.CODE_OK})
		assert_true(bool(ign["ignored"]), "id %d" % bad)
		assert_false(bool(ign["pending_cleared"]))
		assert_eq(String(ign["message"]), "")
	assert_eq(c.last_message, "")
	assert_eq(c.pending_count(), 1)
	assert_true(c.has_pending(id))
	# The real answer applies once.
	var first: Dictionary = c.handle_result({"request_id": id, "code": LedgerWire.CODE_FROZEN})
	assert_false(bool(first["ignored"]))
	var shown: String = c.last_message
	assert_eq(shown, c.ui.ledger_message(LedgerWire.CODE_FROZEN))
	# A late duplicate with a different code is stale and must not replace the copy.
	var stale: Dictionary = c.handle_result({"request_id": id, "code": LedgerWire.CODE_OK})
	assert_true(bool(stale["ignored"]))
	assert_eq(c.last_message, shown)
	# An unparseable result is ignored too.
	assert_true(bool(c.handle_result(null)["ignored"]))
	assert_true(bool(c.handle_result("junk")["ignored"]))
	assert_eq(c.pending_count(), 0)


func test_unknown_code_on_a_pending_request_uses_the_unspecified_copy() -> void:
	var c := _client()
	var sent: Dictionary = c.request_sell(_item("y"), _hearth())
	var res: Dictionary = c.handle_result({"request_id": int(sent["request_id"]), "code": 99})
	assert_false(bool(res["ignored"]))
	assert_eq(String(res["message"]), c.ui.ledger_message(LedgerWire.CODE_UNSPECIFIED))
	assert_false(bool(res["accepted"]))
	assert_eq(c.pending_count(), 0)


func test_every_code_arrives_over_the_real_proto_and_clears_its_request() -> void:
	for code in LedgerWire.all_codes():
		var c := _client()
		var sent: Dictionary = c.request_tier_up(_item("p%d" % code), 2, _hearth())
		var res: Dictionary = c.handle_server_bytes(_proto_result(int(sent["request_id"]), code))
		assert_true(bool(res["ok"]), "code %d" % code)
		assert_false(bool(res["ignored"]))
		assert_eq(int(res["code"]), code)
		assert_eq(String(res["message"]), c.ui.ledger_message(code))
		assert_ne(String(res["message"]), "")
		assert_eq(c.pending_count(), 0)


func test_proto_enum_values_match_the_wire_constants() -> void:
	var E = LedgerWire.PB.LedgerCode
	assert_eq(LedgerWire.CODE_UNSPECIFIED, E.LEDGER_CODE_UNSPECIFIED)
	assert_eq(LedgerWire.CODE_OK, E.LEDGER_OK)
	assert_eq(LedgerWire.CODE_NOT_OWNER, E.LEDGER_NOT_OWNER)
	assert_eq(LedgerWire.CODE_FROZEN, E.LEDGER_FROZEN)
	assert_eq(LedgerWire.CODE_INSUFFICIENT_FUNDS, E.LEDGER_INSUFFICIENT_FUNDS)
	assert_eq(LedgerWire.CODE_TIER_MAX, E.LEDGER_TIER_MAX)
	assert_eq(LedgerWire.CODE_INVALID_STEPS, E.LEDGER_INVALID_STEPS)
	assert_eq(LedgerWire.CODE_ITEM_EQUIPPED, E.LEDGER_ITEM_EQUIPPED)
	assert_eq(LedgerWire.CODE_COMMAND_NOT_ALLOWED, E.LEDGER_COMMAND_NOT_ALLOWED)
	assert_eq(LedgerWire.CODE_INVALID_REQUEST, E.LEDGER_INVALID_REQUEST)
	assert_eq(LedgerWire.CODE_INVALID_ITEM, E.LEDGER_INVALID_ITEM)
	assert_eq(LedgerWire.CODE_VENDOR_TIER, E.LEDGER_VENDOR_TIER)
	assert_eq(LedgerWire.CODE_IDEMPOTENCY_CONFLICT, E.LEDGER_IDEMPOTENCY_CONFLICT)
	assert_eq(LedgerWire.CODE_WALLET_FULL, E.LEDGER_WALLET_FULL)
	assert_eq(LedgerWire.CODE_FAULT, E.LEDGER_FAULT)
	assert_eq(LedgerWire.CODE_DUPLICATE_ITEM, E.LEDGER_DUPLICATE_ITEM)
	assert_eq(E.size(), LedgerWire.RESULT_KEYS.size())


func test_real_proto_bytes_carry_the_agreed_fields_and_one_id_space() -> void:
	var c := _client()
	var snap := _hearth()
	var rows: Array = [
		c.request_tier_up(_item("up-1"), 7, snap),
		c.request_salvage(_item("sv-1"), snap),
		c.request_sell(_item("sl-1"), snap),
		c.request_vendor_buy("offer-9", snap),
	]
	assert_eq(_sent.size(), 4)
	var ids: Dictionary = {}
	for i in range(4):
		var msg = LedgerWire.PB.ClientMessage.new()
		var bytes: PackedByteArray = c.to_bytes(_sent[i])
		assert_gt(bytes.size(), 0)
		assert_eq(msg.from_bytes(bytes), LedgerWire.PB.PB_ERR.NO_ERRORS)
		var rid: int = int(rows[i]["request_id"])
		match i:
			0:
				assert_true(msg.has_tier_up())
				assert_eq(msg.get_tier_up().get_item_uid(), "up-1")
				assert_eq(msg.get_tier_up().get_steps(), 7)
				assert_eq(msg.get_tier_up().get_request_id(), rid)
			1:
				assert_true(msg.has_salvage())
				assert_eq(msg.get_salvage().get_item_uid(), "sv-1")
				assert_eq(msg.get_salvage().get_request_id(), rid)
			2:
				assert_true(msg.has_sell())
				assert_eq(msg.get_sell().get_item_uid(), "sl-1")
				assert_eq(msg.get_sell().get_request_id(), rid)
			3:
				assert_true(msg.has_vendor_buy())
				assert_eq(msg.get_vendor_buy().get_offer_id(), "offer-9")
				assert_eq(msg.get_vendor_buy().get_request_id(), rid)
		ids[rid] = true
	assert_eq(ids.size(), 4)
	assert_eq(LedgerWire.to_client_bytes({"payload_name": "nope"}).size(), 0)


func test_non_ledger_server_messages_fall_through() -> void:
	var c := _client()
	var sent: Dictionary = c.request_sell(_item("z"), _hearth())
	var other = LedgerWire.PB.ServerMessage.new()
	other.new_welcome().set_player_id(3)
	var res: Dictionary = c.handle_server_bytes(other.to_bytes())
	assert_false(bool(res["ok"]))
	assert_true(bool(res["ignored"]))
	assert_true(c.has_pending(int(sent["request_id"])))
	var junk := PackedByteArray([0xff, 0xff, 0xff])
	assert_true(bool(c.handle_server_bytes(junk)["ignored"]))
	assert_true(c.has_pending(int(sent["request_id"])))


func test_lobby_client_routes_results_and_ignores_stale_ones() -> void:
	var lc := LobbyClient.new()
	add_child_autofree(lc)
	var ledger: LedgerClient = lc.ledger
	ledger.ui = _live_ui()
	var sent: Dictionary = ledger.request_sell(_item("lobby"), _hearth())
	var got: Array = []
	lc.ledger_result_received.connect(func(rid, code, command, message): got.append([rid, code, command, message]))
	lc._on_packet(_proto_result(int(sent["request_id"]) + 50, LedgerWire.CODE_OK))
	assert_eq(got.size(), 0)
	lc._on_packet(_proto_result(int(sent["request_id"]), LedgerWire.CODE_NOT_OWNER))
	assert_eq(got.size(), 1)
	assert_eq(int(got[0][0]), int(sent["request_id"]))
	assert_eq(int(got[0][1]), LedgerWire.CODE_NOT_OWNER)
	assert_eq(String(got[0][2]), LedgerWire.CMD_SELL)
	assert_eq(String(got[0][3]), ledger.ui.ledger_message(LedgerWire.CODE_NOT_OWNER))
	lc._on_packet(_proto_result(int(sent["request_id"]), LedgerWire.CODE_OK))
	assert_eq(got.size(), 1)
	lc.stop()
	assert_eq(ledger.pending_count(), 0)


func test_result_keys_match_enum_key_names_in_order() -> void:
	var E = LedgerWire.PB.LedgerCode
	assert_eq(E.size(), LedgerWire.RESULT_KEYS.size())
	for i in range(LedgerWire.RESULT_KEYS.size()):
		var found := ""
		for name in E:
			if int(E[name]) == i:
				found = String(name)
				break
		assert_ne(found, "", "enum value %d" % i)
		var stripped: String = found
		if stripped.begins_with("LEDGER_CODE_"):
			stripped = stripped.substr("LEDGER_CODE_".length())
		elif stripped.begins_with("LEDGER_"):
			stripped = stripped.substr("LEDGER_".length())
		assert_eq(LedgerWire.RESULT_KEYS[i], stripped, "code %d key %s" % [i, found])


func test_stop_clears_pending_and_keeps_the_counter() -> void:
	var lc := LobbyClient.new()
	add_child_autofree(lc)
	var ledger: LedgerClient = lc.ledger
	ledger.ui = _live_ui()
	var sent: Dictionary = ledger.request_sell(_item("pending-stop"), _hearth())
	assert_true(bool(sent["sent"]))
	assert_eq(ledger.pending_count(), 1)
	var first_id: int = int(sent["request_id"])
	lc.stop()
	assert_eq(ledger.pending_count(), 0)
	assert_false(ledger.has_pending(first_id))
	var again: Dictionary = ledger.request_salvage(_item("after-stop"), _hearth())
	assert_true(bool(again["sent"]))
	assert_gt(int(again["request_id"]), first_id)
	assert_eq(ledger.pending_count(), 1)


func test_pending_sell_and_salvage_of_the_same_item_use_different_ids() -> void:
	var c := _client()
	var item := _item("same-item")
	var snap := _hearth()
	var sell: Dictionary = c.request_sell(item, snap)
	var sal: Dictionary = c.request_salvage(item, snap)
	assert_true(bool(sell["sent"]))
	assert_true(bool(sal["sent"]))
	assert_ne(int(sell["request_id"]), int(sal["request_id"]))
	assert_eq(c.pending_count(), 2)
	assert_true(c.has_pending(int(sell["request_id"])))
	assert_true(c.has_pending(int(sal["request_id"])))


func test_unknown_zone_is_not_treated_as_town() -> void:
	var c := _client()
	var unknown_town := _snap(false, true, LocalSim.ZONE_HEARTH)
	assert_false(c.in_hearth(unknown_town))
	var refused: Dictionary = c.request_sell(_item("unknown-zone"), unknown_town)
	assert_false(bool(refused["sent"]))
	assert_eq(String(refused["refused"]), c.ui.text("hearth_only"))
	assert_eq(c.pending_count(), 0)


func test_tier_up_step_cap_comes_from_the_catalog() -> void:
	var c := _client()
	c.catalog = DataCatalog.load_default()
	assert_eq(c.catalog.gear_tiers.tier_up_batch_max, 1000)
	c.catalog.gear_tiers.tier_up_batch_max = 7
	var snap := _hearth()
	var bag := _item("cap")
	var ok: Dictionary = c.request_tier_up(bag, 7, snap)
	var bad: Dictionary = c.request_tier_up(_item("cap-2"), 8, snap)
	assert_true(bool(ok["sent"]))
	assert_false(bool(bad["sent"]))
	assert_eq(String(bad["refused"]), c.ui.text("tier_up_invalid_steps") % 7)
	assert_true(String(bad["refused"]).contains("7"))
	assert_false(String(bad["refused"]).contains("1000"))


func test_lobby_client_seeds_request_ids_per_session() -> void:
	var a := LobbyClient.new()
	var b := LobbyClient.new()
	add_child_autofree(a)
	add_child_autofree(b)
	a.ledger.ui = _live_ui()
	b.ledger.ui = _live_ui()
	var ra: Dictionary = a.ledger.request_sell(_item("seed-a"), _hearth())
	var rb: Dictionary = b.ledger.request_sell(_item("seed-b"), _hearth())
	assert_true(bool(ra["sent"]))
	assert_true(bool(rb["sent"]))
	assert_gt(int(ra["request_id"]), 1)
	assert_gt(int(rb["request_id"]), 1)
	assert_ne(int(ra["request_id"]), 1)
	assert_ne(int(rb["request_id"]), 1)
	assert_ne(int(ra["request_id"]), int(rb["request_id"]))


func test_pending_cap_evicts_the_oldest() -> void:
	var c := _client()
	var snap := _hearth()
	var ids: Array = []
	for i in range(LedgerClient.MAX_PENDING + 1):
		var r: Dictionary = c.request_sell(_item("pend-%d" % i), snap)
		assert_true(bool(r["sent"]), "row %d" % i)
		ids.append(int(r["request_id"]))
	assert_eq(c.pending_count(), LedgerClient.MAX_PENDING)
	assert_false(c.has_pending(int(ids[0])), "the oldest row is evicted")
	assert_true(c.has_pending(int(ids[1])))
	assert_true(c.has_pending(int(ids[LedgerClient.MAX_PENDING])))
	var evicted: Dictionary = c.handle_result({"request_id": int(ids[0]), "code": LedgerWire.CODE_OK})
	assert_true(bool(evicted["ignored"]))
	assert_eq(c.pending_count(), LedgerClient.MAX_PENDING)
	# A resend of a row still in the map reuses its id and does not grow.
	var again: Dictionary = c.request_sell(_item("pend-%d" % LedgerClient.MAX_PENDING), snap)
	assert_true(bool(again["resent"]))
	assert_eq(int(again["request_id"]), int(ids[LedgerClient.MAX_PENDING]))
	assert_eq(c.pending_count(), LedgerClient.MAX_PENDING)
	var kept: Dictionary = c.handle_result({"request_id": int(ids[1]), "code": LedgerWire.CODE_OK})
	assert_false(bool(kept["ignored"]))
	assert_eq(c.pending_count(), LedgerClient.MAX_PENDING - 1)
