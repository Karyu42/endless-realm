class_name GearLedgerActions
extends RefCounted
## Inspect-panel hook for ledger requests. Sends only when a real ClientMessage
## path is available (a welcomed LobbyClient). Solo and listen-host stay
## disabled; this layer never invents a successful result.


var ui: GearUiSettings
var ledger: LedgerClient
## True only when the injected ledger can put a ClientMessage on the wire.
var wire_ready: bool = false
## Sell / Salvage confirm state (hold on desktop, second tap on Android).
var confirm: GearConfirm
var pending_id: int = 0
var pending_command: String = ""
var pending_started_msec: int = 0
## Status copy per item (uid) so one item's "Done." never shows on another.
var _statuses: Dictionary = {}
var _pending_key: String = ""
## Timed-out request ids -> status key. The ledger row is kept until the
## session ends so an identical retry reuses the id (the host replays the first
## result); a late reply for one of these ids is applied once.
var _timed_out: Dictionary = {}
## "command|uid" -> yield the host reported for that item. Nothing on the wire
## carries one yet, so the confirm prompt shows no number until a host value is set.
var _host_yields: Dictionary = {}

const MAX_STATUS_ROWS := 64
const MAX_TIMED_OUT := 64


func _init(settings: GearUiSettings, client: LedgerClient = null, ready: bool = false) -> void:
	ui = settings
	ledger = client
	wire_ready = ready
	_make_confirm()


func _make_confirm() -> void:
	confirm = GearConfirm.new(
		ui.hold_confirm_ms if ui != null else 0,
		ui.tap_confirm_window_ms if ui != null else 0,
	)


func bind(client: LedgerClient, ready: bool) -> void:
	if client != ledger:
		# A new session: ids from the old one mean nothing here.
		pending_id = 0
		pending_command = ""
		pending_started_msec = 0
		_pending_key = ""
		_timed_out.clear()
		if confirm != null:
			confirm.cancel_hold()
			confirm.disarm()
	ledger = client
	wire_ready = ready


func is_pending() -> bool:
	return pending_id > 0


func can_send() -> bool:
	return wire_ready and ledger != null and ui != null and ui.is_valid()


## Status copy for one item. Empty when nothing was said about it.
func status_for(uid: String) -> String:
	return String(_statuses.get(uid, ""))


## The item key used for status rows.
static func status_key(item: ItemState, offer_id: String = "") -> String:
	if item != null and item.drop_id != "":
		return item.drop_id
	if offer_id != "":
		return "offer:%s" % offer_id
	return ""


## The host's yield for this item (Glint for sell, Dust for salvage), or -1
## when the host has not supplied one. Never computed here.
func host_yield(command: String, uid: String) -> int:
	return int(_host_yields.get("%s|%s" % [command, uid], -1))


func set_host_yield(command: String, uid: String, amount: int) -> void:
	if uid == "" or amount < 0:
		return
	_host_yields["%s|%s" % [command, uid]] = amount


## Clear the UI's pending state for a request that has waited longer than the
## packed bound. The ledger row stays until the session ends: an identical
## retry reuses the same request id (resent), so the host replays the first
## result instead of running the action again. A late reply for the id is
## applied once. now_msec lets tests inject a clock. Returns true when this
## call timed the request out.
func poll_timeout(now_msec: int = -1) -> bool:
	if pending_id <= 0 or ui == null or not ui.is_valid():
		return false
	var now: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	var bound: int = ui.ledger_request_timeout_ms
	if bound < 1 or now - pending_started_msec < bound:
		return false
	var key: String = _pending_key
	if not _timed_out.has(pending_id) and _timed_out.size() >= MAX_TIMED_OUT:
		_timed_out.erase(_timed_out.keys()[0])
	_timed_out[pending_id] = key
	pending_id = 0
	pending_command = ""
	pending_started_msec = 0
	_pending_key = ""
	_set_status(key, ui.text("ledger_timeout"))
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
## Ids: "tier_up", "tier_up:N", "vendor_buy:OFFER". "sell" and "salvage" are
## refused here (confirm_required): they go through hold_step or tap.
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
		LedgerWire.CMD_SALVAGE, LedgerWire.CMD_SELL:
			# One click or press never sells or salvages: use hold_step / tap.
			return _blocked("confirm_required", status_key(item))
		LedgerWire.CMD_VENDOR_BUY:
			return try_vendor_buy(rest, snap)
		_:
			return _blocked("unknown")


func handle_result(request_id: int, code: int, command: String, message: String) -> bool:
	var key: String = ""
	if pending_id > 0 and request_id == pending_id:
		key = _pending_key
		pending_id = 0
		pending_command = ""
		pending_started_msec = 0
		_pending_key = ""
		_timed_out.erase(request_id)
	elif _timed_out.has(request_id):
		# A late reply for a timed-out request: applied once.
		key = String(_timed_out[request_id])
		_timed_out.erase(request_id)
	else:
		return false
	var line: String = message
	if line == "" and ui != null and ui.is_valid():
		line = ui.ledger_message(code)
		if line == "":
			line = ui.ledger_message(LedgerWire.CODE_UNSPECIFIED)
	if line != "":
		_set_status(key, line)
	return true


# --- Sell / Salvage confirm ------------------------------------------------------

## Desktop: call every frame with the Sell and Salvage key states. Fires the
## request only when a key has been held for the packed time on the same
## selected item. Returns {"fired": action or "", "result": request dict}.
func hold_step(sell_down: bool, salvage_down: bool, item: ItemState, snap: WorldSnapshot, now_msec: int = -1) -> Dictionary:
	var now: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	var uid: String = item.drop_id if item != null else ""
	confirm.note_selection(uid)
	var fired: String = confirm.hold_step(sell_down, salvage_down, uid, now)
	if fired == "":
		return {"fired": "", "result": {}}
	var res: Dictionary = try_sell(item, snap) if fired == GearConfirm.ACTION_SELL else try_salvage(item, snap)
	return {"fired": fired, "result": res}


## Android: one tap on the Sell or Salvage button. The first tap only arms the
## button ("Tap again to ..."); a second tap on the same item inside the packed
## window sends the request. A refused action (offline, outside the Hearth,
## equipped item) never arms: it writes its refusal and sends nothing.
func tap(action: String, item: ItemState, snap: WorldSnapshot, now_msec: int = -1) -> Dictionary:
	var now: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	var uid: String = item.drop_id if item != null else ""
	confirm.note_selection(uid)
	if not GearConfirm.is_confirm_action(action):
		return _blocked("unknown", uid)
	if pending_id > 0:
		return _blocked("pending", uid)
	var refused: bool = not can_send() or not ui.command_ready(action) \
		or not ledger.in_hearth(snap) or uid == "" or ledger.is_equipped(item, snap)
	if refused:
		return try_sell(item, snap) if action == GearConfirm.ACTION_SELL else try_salvage(item, snap)
	if confirm.tap(action, uid, now):
		return try_sell(item, snap) if action == GearConfirm.ACTION_SELL else try_salvage(item, snap)
	return _blocked("armed", uid)


## The button caption: "Sell" / "Salvage", or "Tap again to ..." while armed.
## The host's yield is shown only when one was supplied.
func button_label(action: String, uid: String, now_msec: int = -1) -> String:
	if ui == null or not ui.is_valid() or not GearConfirm.is_confirm_action(action):
		return ""
	var now: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	if confirm.is_armed(action, uid, now):
		return _yield_text(action, uid, "confirm")
	return ui.text("button_%s" % action)


## Line shown while a desktop key is held on this item. Empty otherwise.
func hold_prompt(uid: String) -> String:
	if ui == null or not ui.is_valid() or not confirm.is_holding() or confirm.hold_uid() != uid:
		return ""
	return _yield_text(confirm.hold_action(), uid, "hold")


func _yield_text(action: String, uid: String, kind: String) -> String:
	var base: String = "confirm_%s" % action if kind == "confirm" else "hold_%s_prompt" % action
	var amount: int = host_yield(action, uid)
	if amount >= 0:
		return ui.text(base + "_yield") % GearFormat.format_amount(amount, ui)
	return ui.text(base)


func _set_status(key: String, text: String) -> void:
	if not _statuses.has(key) and _statuses.size() >= MAX_STATUS_ROWS:
		_statuses.erase(_statuses.keys()[0])
	_statuses[key] = text


func _submit(command: String, item: ItemState, snap: WorldSnapshot, steps: int, offer_id: String) -> Dictionary:
	var key: String = status_key(item, offer_id)
	if not can_send():
		if ui != null and ui.is_valid():
			_set_status(key, ui.text("ledger_offline"))
		return _blocked("offline", key)
	if pending_id > 0:
		return _blocked("pending", key)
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
			return _blocked("unknown", key)
	if not bool(raw.get("sent", false)):
		_set_status(key, String(raw.get("refused", raw.get("message", ""))))
		return raw
	pending_id = int(raw.get("request_id", 0))
	pending_command = command
	pending_started_msec = Time.get_ticks_msec()
	_pending_key = key
	_set_status(key, ui.text("ledger_pending"))
	return raw


func _blocked(reason: String, key: String = "") -> Dictionary:
	var line: String = status_for(key)
	return {
		"ok": false,
		"sent": false,
		"resent": false,
		"request_id": 0,
		"message": line,
		"refused": line,
		"blocked": reason,
	}
