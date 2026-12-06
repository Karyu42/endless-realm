class_name GearLedgerActions
extends RefCounted
## Inspect-panel hook for ledger requests. Sends only when a real ClientMessage
## path is available (a welcomed LobbyClient). Solo and listen-host stay
## disabled; this layer never invents a successful result.


var ui: GearUiSettings
var ledger: LedgerClient
## True only when the injected ledger can put a ClientMessage on the wire.
var wire_ready: bool = false
var status: String = ""
var pending_id: int = 0
var pending_command: String = ""
var pending_started_msec: int = 0


func _init(settings: GearUiSettings, client: LedgerClient = null, ready: bool = false) -> void:
	ui = settings
	ledger = client
	wire_ready = ready


func bind(client: LedgerClient, ready: bool) -> void:
	ledger = client
	wire_ready = ready


func is_pending() -> bool:
	return pending_id > 0


func can_send() -> bool:
	return wire_ready and ledger != null and ui != null and ui.is_valid()


## Clear a pending request that has waited longer than the packed bound.
## now_msec lets tests inject a clock; a late result for the abandoned id
## is ignored. Returns true when this call timed the request out.
func poll_timeout(now_msec: int = -1) -> bool:
	if pending_id <= 0 or ui == null or not ui.is_valid():
		return false
	var now: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	var bound: int = ui.ledger_request_timeout_ms
	if bound < 1 or now - pending_started_msec < bound:
		return false
	var id: int = pending_id
	pending_id = 0
	pending_command = ""
	pending_started_msec = 0
	if ledger != null:
		ledger.abandon(id)
	status = ui.text("ledger_timeout")
	return true


func try_tier_up(item: ItemState, snap: WorldSnapshot, steps: int) -> Dictionary:
	return _submit(LedgerWire.CMD_TIER_UP, item, snap, steps, "")


func try_salvage(item: ItemState, snap: WorldSnapshot) -> Dictionary:
	return _submit(LedgerWire.CMD_SALVAGE, item, snap, 0, "")


func try_sell(item: ItemState, snap: WorldSnapshot) -> Dictionary:
	return _submit(LedgerWire.CMD_SELL, item, snap, 0, "")


## Vendor buy is omitted from the panel when offer_id is empty.
func try_vendor_buy(offer_id: String, snap: WorldSnapshot) -> Dictionary:
	if offer_id == "":
		return _blocked("omitted")
	return _submit(LedgerWire.CMD_VENDOR_BUY, null, snap, 0, offer_id)


## Activate a packed action id from a key or a clicked preview line.
## Ids: "tier_up", "tier_up:N", "salvage", "sell", "vendor_buy:OFFER".
func activate(action_id: String, item: ItemState, snap: WorldSnapshot) -> Dictionary:
	var parts: PackedStringArray = action_id.split(":", false, 1)
	var command: String = action_id if parts.is_empty() else String(parts[0])
	var rest: String = "" if parts.size() < 2 else String(parts[1])
	match command:
		LedgerWire.CMD_TIER_UP:
			var steps: int = 1
			if rest != "":
				steps = int(rest)
			return try_tier_up(item, snap, steps)
		"tier_up_batch":
			var batch: int = ui.default_batch_steps if ui != null else 0
			return try_tier_up(item, snap, batch)
		LedgerWire.CMD_SALVAGE:
			return try_salvage(item, snap)
		LedgerWire.CMD_SELL:
			return try_sell(item, snap)
		LedgerWire.CMD_VENDOR_BUY:
			return try_vendor_buy(rest, snap)
		_:
			return _blocked("unknown")


func handle_result(request_id: int, code: int, command: String, message: String) -> bool:
	if pending_id <= 0 or request_id != pending_id:
		return false
	pending_id = 0
	pending_command = ""
	pending_started_msec = 0
	if message != "":
		status = message
	elif ui != null and ui.is_valid():
		status = ui.ledger_message(code)
		if status == "":
			status = ui.ledger_message(LedgerWire.CODE_UNSPECIFIED)
	return true


func _submit(command: String, item: ItemState, snap: WorldSnapshot, steps: int, offer_id: String) -> Dictionary:
	if not can_send():
		if ui != null and ui.is_valid():
			status = ui.text("ledger_offline")
		return _blocked("offline")
	if pending_id > 0:
		return _blocked("pending")
	var raw: Dictionary = {}
	match command:
		LedgerWire.CMD_TIER_UP:
			raw = ledger.request_tier_up(item, steps, snap)
		LedgerWire.CMD_SALVAGE:
			raw = ledger.request_salvage(item, snap)
		LedgerWire.CMD_SELL:
			raw = ledger.request_sell(item, snap)
		LedgerWire.CMD_VENDOR_BUY:
			raw = ledger.request_vendor_buy(offer_id, snap)
		_:
			return _blocked("unknown")
	if not bool(raw.get("sent", false)):
		status = String(raw.get("refused", raw.get("message", "")))
		return raw
	pending_id = int(raw.get("request_id", 0))
	pending_command = command
	pending_started_msec = Time.get_ticks_msec()
	status = ui.text("ledger_pending")
	return raw


func _blocked(reason: String) -> Dictionary:
	return {
		"ok": false,
		"sent": false,
		"resent": false,
		"request_id": 0,
		"message": status,
		"refused": status,
		"blocked": reason,
	}
