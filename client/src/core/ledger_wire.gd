class_name LedgerWire
extends RefCounted
## Ledger ClientMessage / ServerMessage field numbers and LedgerCode values,
## plus the encoders and decoders over the generated proto/v1 classes.
## Consumes client/src/net/proto only; it does not edit proto/ or the host.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

## ClientMessage oneof. 7 is reserved for change_class (#110).
const CLIENT_TIER_UP := 8
const CLIENT_SALVAGE := 9
const CLIENT_SELL := 10
const CLIENT_VENDOR_BUY := 11

## TierUp { string item_uid = 1, uint32 steps = 2, uint64 request_id = 3 }
const TIER_UP_ITEM_UID := 1
const TIER_UP_STEPS := 2
const TIER_UP_REQUEST_ID := 3

## Salvage { string item_uid = 1, uint64 request_id = 2 }
const SALVAGE_ITEM_UID := 1
const SALVAGE_REQUEST_ID := 2

## Sell { string item_uid = 1, uint64 request_id = 2 }
const SELL_ITEM_UID := 1
const SELL_REQUEST_ID := 2

## VendorBuy { string offer_id = 1, uint64 request_id = 2 }
const VENDOR_BUY_OFFER_ID := 1
const VENDOR_BUY_REQUEST_ID := 2

## ServerMessage.ledger_result = 8; LedgerResult { uint64 request_id = 1, LedgerCode code = 2 }
const SERVER_LEDGER_RESULT := 8
const LEDGER_RESULT_REQUEST_ID := 1
const LEDGER_RESULT_CODE := 2

const CODE_UNSPECIFIED := 0
const CODE_OK := 1
const CODE_NOT_OWNER := 2
const CODE_FROZEN := 3
const CODE_INSUFFICIENT_FUNDS := 4
const CODE_TIER_MAX := 5
const CODE_INVALID_STEPS := 6
const CODE_ITEM_EQUIPPED := 7
const CODE_COMMAND_NOT_ALLOWED := 8
const CODE_INVALID_REQUEST := 9
const CODE_INVALID_ITEM := 10
const CODE_VENDOR_TIER := 11
const CODE_IDEMPOTENCY_CONFLICT := 12
const CODE_WALLET_FULL := 13
const CODE_FAULT := 14
const CODE_DUPLICATE_ITEM := 15

const RESULT_KEYS: PackedStringArray = [
	"UNSPECIFIED",
	"OK",
	"NOT_OWNER",
	"FROZEN",
	"INSUFFICIENT_FUNDS",
	"TIER_MAX",
	"INVALID_STEPS",
	"ITEM_EQUIPPED",
	"COMMAND_NOT_ALLOWED",
	"INVALID_REQUEST",
	"INVALID_ITEM",
	"VENDOR_TIER",
	"IDEMPOTENCY_CONFLICT",
	"WALLET_FULL",
	"FAULT",
	"DUPLICATE_ITEM",
]

const CMD_TIER_UP := "tier_up"
const CMD_SALVAGE := "salvage"
const CMD_SELL := "sell"
const CMD_VENDOR_BUY := "vendor_buy"


static func all_codes() -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in range(RESULT_KEYS.size()):
		out.append(i)
	return out


static func result_key(code: int) -> String:
	if code < 0 or code >= RESULT_KEYS.size():
		return ""
	return RESULT_KEYS[code]


static func encode_tier_up(item_uid: String, steps: int, request_id: int) -> Dictionary:
	return {
		"payload_field": CLIENT_TIER_UP,
		"payload_name": CMD_TIER_UP,
		"payload": {
			TIER_UP_ITEM_UID: item_uid,
			TIER_UP_STEPS: steps,
			TIER_UP_REQUEST_ID: request_id,
		},
	}


static func encode_salvage(item_uid: String, request_id: int) -> Dictionary:
	return {
		"payload_field": CLIENT_SALVAGE,
		"payload_name": CMD_SALVAGE,
		"payload": {
			SALVAGE_ITEM_UID: item_uid,
			SALVAGE_REQUEST_ID: request_id,
		},
	}


static func encode_sell(item_uid: String, request_id: int) -> Dictionary:
	return {
		"payload_field": CLIENT_SELL,
		"payload_name": CMD_SELL,
		"payload": {
			SELL_ITEM_UID: item_uid,
			SELL_REQUEST_ID: request_id,
		},
	}


static func encode_vendor_buy(offer_id: String, request_id: int) -> Dictionary:
	return {
		"payload_field": CLIENT_VENDOR_BUY,
		"payload_name": CMD_VENDOR_BUY,
		"payload": {
			VENDOR_BUY_OFFER_ID: offer_id,
			VENDOR_BUY_REQUEST_ID: request_id,
		},
	}


## Decode a LedgerResult. Accepts a plain {request_id, code} dictionary,
## a wire-shaped {payload_field, payload} dictionary using the field
## numbers above, or a payload keyed only by those field numbers.
static func decode_result(raw: Variant) -> Dictionary:
	var out: Dictionary = {"request_id": 0, "code": CODE_UNSPECIFIED, "ok": false}
	if raw == null:
		return out
	var d: Dictionary = {}
	if raw is Dictionary:
		d = raw
	elif typeof(raw) == TYPE_OBJECT and raw.has_method("get"):
		# Future generated LedgerResult / ServerMessage wrapper.
		if raw.get("request_id") != null:
			d["request_id"] = raw.get("request_id")
		if raw.get("code") != null:
			d["code"] = raw.get("code")
	else:
		return out
	if d.has("payload") and d["payload"] is Dictionary:
		var payload: Dictionary = d["payload"]
		if int(d.get("payload_field", SERVER_LEDGER_RESULT)) != SERVER_LEDGER_RESULT:
			return out
		out["request_id"] = int(payload.get(LEDGER_RESULT_REQUEST_ID, payload.get("request_id", 0)))
		out["code"] = int(payload.get(LEDGER_RESULT_CODE, payload.get("code", CODE_UNSPECIFIED)))
		out["ok"] = true
		return out
	if d.has(LEDGER_RESULT_REQUEST_ID) or d.has(LEDGER_RESULT_CODE):
		# Field-number keys only. A bare {1: id, 2: code} has no name keys.
		if d.has("request_id") or d.has("code"):
			out["request_id"] = int(d.get("request_id", 0))
			out["code"] = int(d.get("code", CODE_UNSPECIFIED))
		else:
			out["request_id"] = int(d.get(LEDGER_RESULT_REQUEST_ID, 0))
			out["code"] = int(d.get(LEDGER_RESULT_CODE, CODE_UNSPECIFIED))
		out["ok"] = true
		return out
	if d.has("request_id") or d.has("code"):
		out["request_id"] = int(d.get("request_id", 0))
		out["code"] = int(d.get("code", CODE_UNSPECIFIED))
		out["ok"] = true
		return out
	return out


## Build the real ClientMessage bytes for an encoded command dictionary
## (the shape returned by the encode_* helpers). Empty on an unknown command.
static func to_client_bytes(encoded: Dictionary) -> PackedByteArray:
	var payload: Dictionary = encoded.get("payload", {})
	var msg = PB.ClientMessage.new()
	match String(encoded.get("payload_name", "")):
		CMD_TIER_UP:
			var m = msg.new_tier_up()
			m.set_item_uid(String(payload.get(TIER_UP_ITEM_UID, "")))
			m.set_steps(int(payload.get(TIER_UP_STEPS, 0)))
			m.set_request_id(int(payload.get(TIER_UP_REQUEST_ID, 0)))
		CMD_SALVAGE:
			var m = msg.new_salvage()
			m.set_item_uid(String(payload.get(SALVAGE_ITEM_UID, "")))
			m.set_request_id(int(payload.get(SALVAGE_REQUEST_ID, 0)))
		CMD_SELL:
			var m = msg.new_sell()
			m.set_item_uid(String(payload.get(SELL_ITEM_UID, "")))
			m.set_request_id(int(payload.get(SELL_REQUEST_ID, 0)))
		CMD_VENDOR_BUY:
			var m = msg.new_vendor_buy()
			m.set_offer_id(String(payload.get(VENDOR_BUY_OFFER_ID, "")))
			m.set_request_id(int(payload.get(VENDOR_BUY_REQUEST_ID, 0)))
		_:
			return PackedByteArray()
	return msg.to_bytes()


## Decode ServerMessage bytes. ok is true only when the message carries a
## ledger_result; any other server message, or bytes that do not parse,
## returns ok false so the caller can fall through to its other handlers.
static func decode_server_bytes(buf: PackedByteArray) -> Dictionary:
	var msg = PB.ServerMessage.new()
	if msg.from_bytes(buf) != PB.PB_ERR.NO_ERRORS:
		return {"request_id": 0, "code": CODE_UNSPECIFIED, "ok": false}
	return decode_server_message(msg)


static func decode_server_message(msg) -> Dictionary:
	var out: Dictionary = {"request_id": 0, "code": CODE_UNSPECIFIED, "ok": false}
	if msg == null or not msg.has_ledger_result():
		return out
	var res = msg.get_ledger_result()
	out["request_id"] = int(res.get_request_id())
	out["code"] = int(res.get_code())
	out["ok"] = true
	return out
