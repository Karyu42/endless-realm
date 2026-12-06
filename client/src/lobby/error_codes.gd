class_name ErrorCodes
extends RefCounted
## proto/v1 ErrorCode names for lobby and portal UI copy. Packed messages live
## in data/lobby_ui.json. This does not change the wire enum.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

const NAMES: Dictionary = {
	PB.ErrorCode.MULTIPLIER_NOT_ALLOWED: "MULTIPLIER_NOT_ALLOWED",
	PB.ErrorCode.INSTANCE_FULL: "INSTANCE_FULL",
	PB.ErrorCode.INSTANCE_NOT_FOUND: "INSTANCE_NOT_FOUND",
	PB.ErrorCode.JOIN_REFUSED: "JOIN_REFUSED",
	PB.ErrorCode.COMMAND_NOT_ALLOWED: "COMMAND_NOT_ALLOWED",
	PB.ErrorCode.OPEN_PORTAL_LIMIT: "OPEN_PORTAL_LIMIT",
}


## Codes that must have packed player-facing copy.
static func packed() -> PackedInt32Array:
	return PackedInt32Array([
		PB.ErrorCode.MULTIPLIER_NOT_ALLOWED,
		PB.ErrorCode.INSTANCE_FULL,
		PB.ErrorCode.INSTANCE_NOT_FOUND,
		PB.ErrorCode.JOIN_REFUSED,
		PB.ErrorCode.COMMAND_NOT_ALLOWED,
		PB.ErrorCode.OPEN_PORTAL_LIMIT,
	])


static func name_of(code: int) -> String:
	return String(NAMES.get(code, "UNKNOWN"))


## Id logged through DataCatalog when a code has no packed message.
static func catalog_id(code: int) -> String:
	var name: String = name_of(code)
	if name == "UNKNOWN":
		return "ErrorCode.%d" % code
	return "ErrorCode.%s" % name
