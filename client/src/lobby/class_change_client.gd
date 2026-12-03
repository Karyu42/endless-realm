class_name ClassChangeClient
extends RefCounted
## Client-side class change requests. The host applies ChangeClass only when
## class_change_allowed; a refusal is ErrorReply COMMAND_NOT_ALLOWED.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

## Matches the host window: repeats within half a second are ignored.
const DEBOUNCE_SEC: float = 0.5

var last_sent_class: String = ""
var last_sent_at: float = -1000.0


## The picker is enabled only in a known town, the same condition as
## LocalSim.class_change_allowed for a new packed class.
static func picker_enabled(snap: WorldSnapshot) -> bool:
	return snap != null and snap.zone_known and snap.is_town


## Packed refusal line for COMMAND_NOT_ALLOWED. Empty when the pack has none.
static func refusal_message(ui: LobbyUiSettings) -> String:
	if ui == null or not ui.is_valid():
		return ""
	return ui.error_message(PB.ErrorCode.COMMAND_NOT_ALLOWED)


func should_send(class_id: String, current_class: String, now_sec: float) -> bool:
	if class_id == "":
		return false
	if current_class != "" and class_id == current_class:
		return false
	if now_sec - last_sent_at < DEBOUNCE_SEC:
		return false
	return true


func mark_sent(class_id: String, now_sec: float) -> void:
	last_sent_class = class_id
	last_sent_at = now_sec
