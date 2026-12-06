class_name BoardClient
extends RefCounted
## Client side of the Hearth portal board: the dungeon list, the live board
## entrances, the multiplier picker and the pending request. It holds no UI
## and sends nothing; GameSession sends through LobbyClient (joined) or the
## local host (listen host). The host owns every rule: zone, range, the
## one-portal limit, the cooldown and the allowed multipliers.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

## A request with no reply for this long stops blocking the buttons.
const PENDING_MSEC := 4000
## The host drops list requests closer than half a second.
const LIST_DEBOUNCE_MSEC := 600

const PENDING_NONE := ""
const PENDING_LIST := "list"
const PENDING_OPEN := "open"

const STATUS_NONE := ""
const STATUS_OPENED := "opened"
const STATUS_ERROR := "error"

var dungeons: Array[String] = []
var dungeon_names: Dictionary = {}
var entries: Array[Dictionary] = []
var selected_dungeon: String = ""
var m100: int = 100
var m100_min: int = 0
var m100_max: int = 0
var m100_step: int = 0
## Bumped when the list changes, so a view redraws only then.
var list_seq: int = 0
var opened_seq: int = 0
var status: String = STATUS_NONE
var error_code: int = 0
var last_open: Dictionary = {}

var _pending: String = PENDING_NONE
var _pending_since: int = 0
var _last_list_msec: int = -1000000
var _scaling: SimScaling = null
var _lobby_min: int = 0
var _lobby_max: int = 0
var _list_min: int = 0
var _list_max: int = 0


## Multiplier bounds from the packed scaling (portal m100 min, max, step). A
## lobby range, when known (the listen host, or BoardPortalList.m100_min /
## m100_max on a joined client), narrows them. 0 or an absent list bound
## falls back to scaling (and any listen-host lobby range). The picker is
## off when the scaling has no usable step.
func configure(scaling: SimScaling, lobby_min: int = 0, lobby_max: int = 0) -> void:
	_scaling = scaling
	_lobby_min = lobby_min
	_lobby_max = lobby_max
	_list_min = 0
	_list_max = 0
	_apply_bounds()


func picker_enabled() -> bool:
	return m100_step > 0 and m100_max >= m100_min


func set_m100(value: int) -> void:
	if not picker_enabled():
		m100 = maxi(value, 1)
		return
	var stepped: int = _floor_to_step(value)
	m100 = clampi(stepped, m100_min, m100_max)


## Move the multiplier by whole steps (negative lowers it).
func nudge_m(steps: int) -> void:
	if not picker_enabled():
		return
	set_m100(m100 + steps * m100_step)


func select_dungeon(id: String) -> bool:
	if not dungeons.has(id):
		return false
	selected_dungeon = id
	return true


func display_name(id: String) -> String:
	var n: String = String(dungeon_names.get(id, ""))
	return n if n != "" else id


func is_pending(now_msec: int) -> bool:
	_expire(now_msec)
	return _pending != PENDING_NONE


func pending_kind(now_msec: int) -> String:
	_expire(now_msec)
	return _pending


## Arms a list request. False while another request is pending or inside the
## host's repeat window.
func begin_refresh(now_msec: int) -> bool:
	if is_pending(now_msec):
		return false
	if now_msec - _last_list_msec < LIST_DEBOUNCE_MSEC:
		return false
	_last_list_msec = now_msec
	_pending = PENDING_LIST
	_pending_since = now_msec
	return true


## Arms an open request for the selected dungeon.
func begin_open(now_msec: int) -> bool:
	if selected_dungeon == "" or is_pending(now_msec):
		return false
	_pending = PENDING_OPEN
	_pending_since = now_msec
	status = STATUS_NONE
	error_code = 0
	return true


func cancel_pending() -> void:
	_pending = PENDING_NONE


func accept_list(listing: Dictionary, catalog: DataCatalog = null) -> void:
	var ids: Array[String] = []
	var raw_ids: Variant = listing.get("dungeons", [])
	if raw_ids is Array:
		for id in raw_ids:
			ids.append(String(id))
	dungeons = ids
	dungeon_names = {}
	for id in dungeons:
		var def: DungeonDef = catalog.dungeon(id) if catalog != null else null
		dungeon_names[id] = def.name if def != null and def.name != "" else id
	var rows: Array[Dictionary] = []
	var raw_rows: Variant = listing.get("portals", [])
	if raw_rows is Array:
		for row in raw_rows:
			var r: Dictionary = (row as Dictionary).duplicate()
			var did: String = String(r.get("dungeon_id", ""))
			if not dungeon_names.has(did):
				var d2: DungeonDef = catalog.dungeon(did) if catalog != null else null
				dungeon_names[did] = d2.name if d2 != null and d2.name != "" else did
			rows.append(r)
	entries = rows
	if not dungeons.has(selected_dungeon):
		selected_dungeon = dungeons[0] if not dungeons.is_empty() else ""
	if _pending == PENDING_LIST:
		_pending = PENDING_NONE
	_list_min = int(listing.get("m100_min", 0))
	_list_max = int(listing.get("m100_max", 0))
	_apply_bounds()
	list_seq += 1


func accept_open_ok(info: Dictionary) -> void:
	if _pending == PENDING_OPEN:
		_pending = PENDING_NONE
	last_open = info.duplicate()
	status = STATUS_OPENED
	error_code = 0
	opened_seq += 1


## ErrorCodes a list_board_portals request can be refused with.
const LIST_REFUSAL_CODES: Array[int] = [
	PB.ErrorCode.COMMAND_NOT_ALLOWED,
]
## ErrorCodes an open_board_portal request can be refused with.
const OPEN_REFUSAL_CODES: Array[int] = [
	PB.ErrorCode.COMMAND_NOT_ALLOWED,
	PB.ErrorCode.INSTANCE_NOT_FOUND,
	PB.ErrorCode.MULTIPLIER_NOT_ALLOWED,
	PB.ErrorCode.OPEN_PORTAL_LIMIT,
	PB.ErrorCode.INSTANCE_FULL,
]


## An ErrorReply that answers this panel's pending request. Returns false
## when nothing is pending, or the code is not one this request can
## receive, so other handlers (the portal line) see the error.
func take_refusal(code: int, now_msec: int) -> bool:
	if not is_pending(now_msec):
		return false
	if not refusal_matches_pending(_pending, code):
		return false
	_pending = PENDING_NONE
	status = STATUS_ERROR
	error_code = code
	return true


## True when this ErrorCode is a host refusal of the given pending kind
## (list or open). ErrorReply has no command field, so the match is by
## the codes each request can actually receive.
static func refusal_matches_pending(kind: String, code: int) -> bool:
	match kind:
		PENDING_LIST:
			return LIST_REFUSAL_CODES.has(code)
		PENDING_OPEN:
			return OPEN_REFUSAL_CODES.has(code)
		_:
			return false


func clear_status() -> void:
	status = STATUS_NONE
	error_code = 0


func reset() -> void:
	dungeons = []
	dungeon_names = {}
	entries = []
	selected_dungeon = ""
	status = STATUS_NONE
	error_code = 0
	last_open = {}
	list_seq += 1
	_pending = PENDING_NONE
	_last_list_msec = -1000000
	_list_min = 0
	_list_max = 0
	_apply_bounds()
	set_m100(100)


## Player-facing line for the current status. A refusal uses the packed
## ErrorReply copy, except where it would name the wrong thing at the board.
## Empty when there is nothing to say, or the pack has no line.
func status_text(ui: LobbyUiSettings) -> String:
	if ui == null or not ui.is_valid():
		return ""
	if status == STATUS_OPENED:
		return ui.text("board_open_ok")
	if status == STATUS_ERROR:
		return refusal_text(error_code, ui)
	return ""


static func refusal_text(code: int, ui: LobbyUiSettings) -> String:
	if ui == null or not ui.is_valid():
		return ""
	match code:
		PB.ErrorCode.COMMAND_NOT_ALLOWED:
			return ui.text("board_out_of_range")
		PB.ErrorCode.INSTANCE_FULL:
			return ui.text("board_full")
	if ui.maps_error(code):
		return ui.error_message(code)
	DataCatalog.report_unknown_id(ErrorCodes.catalog_id(code))
	return ui.text("board_unknown_error")


## One list row: name, base level, multiplier, then fill and state.
func row_text(entry: Dictionary, ui: LobbyUiSettings) -> String:
	var parts: PackedStringArray = []
	parts.append(ui.text("board_entry") % [
		display_name(String(entry.get("dungeon_id", ""))),
		int(entry.get("content_level", 0)),
		float(int(entry.get("m100", 100))) / 100.0,
	])
	if int(entry.get("capacity", 0)) > 0:
		parts.append(ui.text("instance_admitted") % [
			int(entry.get("admitted_count", 0)),
			int(entry.get("capacity", 0)),
		])
	if bool(entry.get("found", false)):
		parts.append(ui.text("board_found"))
	if bool(entry.get("closed", false)):
		parts.append(ui.text("instance_closed"))
	return "  ".join(parts)


## The listen host reads its own Hearth snapshot: entrances are the
## non-persistent entrance portals, the dungeons are every packed dungeon.
static func listing_from_snapshot(snap: WorldSnapshot, catalog: DataCatalog) -> Dictionary:
	var ids: Array[String] = []
	if catalog != null:
		var keys: Array = catalog.dungeons.keys()
		keys.sort()
		for k in keys:
			ids.append(String(k))
	var rows: Array[Dictionary] = []
	if snap != null:
		for p in snap.portals:
			if p == null or p.kind != PortalSnapshot.KIND_ENTER or p.persistent or p.dungeon_id == "":
				continue
			rows.append({
				"portal_id": p.id,
				"dungeon_id": p.dungeon_id,
				"m100": p.m100,
				"base_level": p.base_level,
				"content_level": p.content_level,
				"capacity": p.capacity,
				"admitted_count": p.admitted_count,
				"closed": p.closed,
				"found": false,
				"expire_tick": p.expire_tick,
				"instance": 0,
			})
	return {"dungeons": ids, "portals": rows}


## List bounds, when both ends are > 0, narrow the packed scaling the
## same way a listen-host lobby range does. 0 or absent keeps the
## configure() lobby range, or scaling alone.
func _apply_bounds() -> void:
	m100_min = 0
	m100_max = 0
	m100_step = 0
	if _scaling != null and _scaling.portal_m100_step > 0 and _scaling.portal_m100_max >= _scaling.portal_m100_min:
		m100_min = _scaling.portal_m100_min
		m100_max = _scaling.portal_m100_max
		m100_step = _scaling.portal_m100_step
		var lo: int = _list_min if _list_min > 0 else _lobby_min
		var hi: int = _list_max if _list_max > 0 else _lobby_max
		if lo > 0:
			m100_min = maxi(m100_min, _ceil_to_step(lo))
		if hi > 0:
			m100_max = mini(m100_max, _floor_to_step(hi))
		if m100_max < m100_min:
			m100_min = 0
			m100_max = 0
			m100_step = 0
	set_m100(m100)


func _expire(now_msec: int) -> void:
	if _pending != PENDING_NONE and now_msec - _pending_since >= PENDING_MSEC:
		_pending = PENDING_NONE


func _floor_to_step(value: int) -> int:
	if m100_step <= 0:
		return value
	return int(floor(float(value) / float(m100_step))) * m100_step


func _ceil_to_step(value: int) -> int:
	if m100_step <= 0:
		return value
	return int(ceil(float(value) / float(m100_step))) * m100_step
