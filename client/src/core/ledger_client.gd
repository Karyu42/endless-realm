class_name LedgerClient
extends RefCounted
## Client ledger request layer: request ids, pending map, UI guards and results.
## The host decides whether the player is in the Hearth; the client never
## sends that flag. Sends go through an injected Callable until the SE binds
## the generated ClientMessage codecs.


var ui: GearUiSettings
var send: Callable
var last_message: String = ""
var _next_id: int = 1
## request_id -> {command, item_uid, offer_id, steps, fingerprint}
var _pending: Dictionary = {}


func _init(settings: GearUiSettings, send_fn: Callable = Callable()) -> void:
	ui = settings
	send = send_fn


func bind_send(send_fn: Callable) -> void:
	send = send_fn


func pending_count() -> int:
	return _pending.size()


func has_pending(request_id: int) -> bool:
	return _pending.has(request_id)


## True only when the snapshot's zone is known and it is the Hearth.
## An unknown zone is not treated as town.
func in_hearth(snap: WorldSnapshot) -> bool:
	if snap == null or not snap.zone_known:
		return false
	return snap.is_town or snap.zone_id == LocalSim.ZONE_HEARTH


func is_equipped(item: ItemState, snap: WorldSnapshot) -> bool:
	if item == null:
		return false
	if item.location == ItemState.LOC_EQUIPPED:
		return true
	if snap == null:
		return false
	return _same_item(item, snap.equipped_weapon) \
		or _same_item(item, snap.equipped_armor) \
		or _same_item(item, snap.equipped_charm)


func request_tier_up(item: ItemState, steps: int, snap: WorldSnapshot) -> Dictionary:
	var guard: Dictionary = _guard_item_command(LedgerWire.CMD_TIER_UP, item, snap, false)
	if bool(guard.get("ok", false)) and (steps < 1 or steps > 1000):
		guard = _refuse(ui.text("tier_up_invalid_steps") % 1000)
	if not bool(guard.get("ok", false)):
		return guard
	return _submit(LedgerWire.CMD_TIER_UP, _item_uid(item), "", steps)


func request_salvage(item: ItemState, snap: WorldSnapshot) -> Dictionary:
	var guard: Dictionary = _guard_item_command(LedgerWire.CMD_SALVAGE, item, snap, true)
	if not bool(guard.get("ok", false)):
		return guard
	return _submit(LedgerWire.CMD_SALVAGE, _item_uid(item), "", 0)


func request_sell(item: ItemState, snap: WorldSnapshot) -> Dictionary:
	var guard: Dictionary = _guard_item_command(LedgerWire.CMD_SELL, item, snap, true)
	if not bool(guard.get("ok", false)):
		return guard
	return _submit(LedgerWire.CMD_SELL, _item_uid(item), "", 0)


func request_vendor_buy(offer_id: String, snap: WorldSnapshot) -> Dictionary:
	var guard: Dictionary = _guard_zone_and_command(LedgerWire.CMD_VENDOR_BUY, snap)
	if not bool(guard.get("ok", false)):
		return guard
	if offer_id == "":
		return _refuse(ui.ledger_message(LedgerWire.CODE_INVALID_ITEM) if ui != null else "")
	return _submit(LedgerWire.CMD_VENDOR_BUY, "", offer_id, 0)


## Apply a LedgerResult. Maps every known LedgerCode to packed copy.
## A matching pending request is dropped. The same request_id can then be
## reused only by a later allocate, never as 0.
func handle_result(raw: Variant) -> Dictionary:
	var decoded: Dictionary = LedgerWire.decode_result(raw)
	var request_id: int = int(decoded.get("request_id", 0))
	var code: int = int(decoded.get("code", LedgerWire.CODE_UNSPECIFIED))
	var message: String = ""
	if ui != null and ui.is_valid():
		message = ui.ledger_message(code)
	last_message = message
	var pending: Variant = _pending.get(request_id, null)
	var found: bool = pending != null
	if found:
		_pending.erase(request_id)
	return {
		"ok": bool(decoded.get("ok", false)),
		"request_id": request_id,
		"code": code,
		"message": message,
		"pending_cleared": found,
		"sent": false,
		"resent": false,
	}


func _guard_item_command(command: String, item: ItemState, snap: WorldSnapshot, reject_equipped: bool) -> Dictionary:
	var guard: Dictionary = _guard_zone_and_command(command, snap)
	if not bool(guard.get("ok", false)):
		return guard
	if item == null or _item_uid(item) == "":
		return _refuse(ui.ledger_message(LedgerWire.CODE_INVALID_ITEM) if ui != null else "")
	if reject_equipped and is_equipped(item, snap):
		return _refuse(ui.ledger_message(LedgerWire.CODE_ITEM_EQUIPPED) if ui != null else "")
	return {"ok": true, "sent": false, "resent": false, "request_id": 0, "message": "", "refused": ""}


func _guard_zone_and_command(command: String, snap: WorldSnapshot) -> Dictionary:
	if ui == null or not ui.is_valid():
		return _refuse("")
	if not ui.command_ready(command):
		return _refuse(ui.text("action_unavailable"))
	if not in_hearth(snap):
		return _refuse(ui.text("hearth_only"))
	return {"ok": true, "sent": false, "resent": false, "request_id": 0, "message": "", "refused": ""}


func _submit(command: String, item_uid: String, offer_id: String, steps: int) -> Dictionary:
	var fingerprint: String = _fingerprint(command, item_uid, offer_id, steps)
	var request_id: int = 0
	var resent: bool = false
	for raw in _pending.values():
		var row: Dictionary = raw
		if String(row.get("fingerprint", "")) == fingerprint:
			request_id = int(row.get("request_id", 0))
			resent = true
			break
	if request_id <= 0:
		request_id = _allocate_id()
		_pending[request_id] = {
			"command": command,
			"item_uid": item_uid,
			"offer_id": offer_id,
			"steps": steps,
			"fingerprint": fingerprint,
			"request_id": request_id,
		}
	var encoded: Dictionary = _encode(command, item_uid, offer_id, steps, request_id)
	if send.is_valid():
		send.call(encoded)
	last_message = ""
	return {
		"ok": true,
		"sent": true,
		"resent": resent,
		"request_id": request_id,
		"message": "",
		"refused": "",
		"encoded": encoded,
	}


func _encode(command: String, item_uid: String, offer_id: String, steps: int, request_id: int) -> Dictionary:
	match command:
		LedgerWire.CMD_TIER_UP:
			return LedgerWire.encode_tier_up(item_uid, steps, request_id)
		LedgerWire.CMD_SALVAGE:
			return LedgerWire.encode_salvage(item_uid, request_id)
		LedgerWire.CMD_SELL:
			return LedgerWire.encode_sell(item_uid, request_id)
		LedgerWire.CMD_VENDOR_BUY:
			return LedgerWire.encode_vendor_buy(offer_id, request_id)
		_:
			return {}


func _allocate_id() -> int:
	var id: int = _next_id
	if id <= 0:
		id = 1
	var nxt: int = id + 1
	if nxt <= 0:
		nxt = 1
	_next_id = nxt
	return id


func _fingerprint(command: String, item_uid: String, offer_id: String, steps: int) -> String:
	return "%s|%s|%s|%d" % [command, item_uid, offer_id, steps]


func _item_uid(item: ItemState) -> String:
	if item == null:
		return ""
	return item.drop_id


func _same_item(item: ItemState, other: ItemState) -> bool:
	if item == null or other == null:
		return false
	if item == other:
		return true
	return item.drop_id != "" and item.drop_id == other.drop_id


func _refuse(message: String) -> Dictionary:
	last_message = message
	return {
		"ok": false,
		"sent": false,
		"resent": false,
		"request_id": 0,
		"message": message,
		"refused": message,
	}
