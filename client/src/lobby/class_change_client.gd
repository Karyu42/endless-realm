class_name ClassChangeClient
extends RefCounted
## Client-side class change requests. The host applies ChangeClass only when
## class_change_allowed; a refusal is ErrorReply COMMAND_NOT_ALLOWED.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

## Matches the host window: repeats within half a second are ignored.
const DEBOUNCE_SEC: float = 0.5

var last_sent_class: String = ""
var last_sent_at: float = -1000.0
var last_requested_class: String = ""
var last_accepted_class: String = ""
var pending_class: String = ""
var pending_until_tick: int = -1


## The picker is enabled only in a known town, the same condition as
## LocalSim.class_change_allowed for a new packed class.
static func picker_enabled(snap: WorldSnapshot) -> bool:
	return snap != null and snap.zone_known and snap.is_town


## Packed class-change refusal line. Empty when the pack has none.
## Does not use the COMMAND_NOT_ALLOWED portal wording.
static func refusal_message(ui: LobbyUiSettings) -> String:
	if ui == null or not ui.is_valid():
		return ""
	return ui.text("class_change_refused")


## Packed pending window in ticks. 0 when the pack has no usable value
## (no code fallback): the client must not arm a pending refusal.
static func pending_window_ticks(ui: LobbyUiSettings) -> int:
	if ui == null or not ui.is_valid():
		return 0
	if ui.class_change_pending_ticks < 1:
		return 0
	return ui.class_change_pending_ticks


func current_class(snap_class: String = "") -> String:
	if snap_class != "":
		return snap_class
	return last_accepted_class


func should_send(class_id: String, snap_class: String, now_sec: float, now_tick: int) -> bool:
	if class_id == "":
		return false
	observe_tick(now_tick)
	if snap_class != "":
		note_snapshot_class(snap_class)
	var current: String = current_class(snap_class)
	if current != "" and class_id == current:
		return false
	if last_accepted_class != "" and class_id == last_accepted_class:
		return false
	if pending_class != "" and class_id == pending_class:
		return false
	if now_sec - last_sent_at < DEBOUNCE_SEC:
		return false
	return true


func arm(class_id: String, send_tick: int, window_ticks: int, now_sec: float) -> void:
	last_sent_class = class_id
	last_sent_at = now_sec
	last_requested_class = class_id
	if class_id == "" or window_ticks < 1:
		pending_class = ""
		pending_until_tick = -1
		return
	pending_class = class_id
	pending_until_tick = send_tick + window_ticks


func observe_tick(now_tick: int) -> void:
	if pending_class == "":
		return
	if now_tick >= pending_until_tick:
		last_accepted_class = pending_class
		pending_class = ""
		pending_until_tick = -1


func note_snapshot_class(class_id: String) -> void:
	if class_id == "":
		return
	last_accepted_class = class_id
	if pending_class != "" and class_id == pending_class:
		pending_class = ""
		pending_until_tick = -1


func take_refusal(code: int, now_tick: int) -> bool:
	observe_tick(now_tick)
	if pending_class == "":
		return false
	if code != PB.ErrorCode.COMMAND_NOT_ALLOWED:
		return false
	pending_class = ""
	pending_until_tick = -1
	return true


func accept(class_id: String) -> void:
	if class_id == "":
		return
	last_accepted_class = class_id
	last_requested_class = class_id
	pending_class = ""
	pending_until_tick = -1


func is_pending(now_tick: int) -> bool:
	observe_tick(now_tick)
	return pending_class != ""


func reset() -> void:
	pending_class = ""
	pending_until_tick = -1
	last_requested_class = ""
	last_accepted_class = ""
	last_sent_class = ""
	last_sent_at = -1000.0
