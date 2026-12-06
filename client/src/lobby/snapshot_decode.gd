class_name SnapshotDecode
extends RefCounted
## Client-side mapping from proto Snapshot / InstanceList into game types.
## Does not edit generated proto or host code.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

## Upper bound on portals applied from one snapshot, and on unique unknown
## ids logged from this decoder.
const MAX_PORTALS_PER_SNAPSHOT: int = 64
const UNKNOWN_ID_LOG_CAP: int = 64
## Incoming ServerMessage / snapshot frame size accepted for parse. A 50-player
## snapshot today is a few kilobytes (player stubs, the viewer's bags, portals,
## and telegraphs); 1 MiB leaves room if later fields grow, and still drops an
## oversized frame before it is parsed.
const MAX_SNAPSHOT_BYTES: int = 1_048_576

const PORTAL_OVERFLOW_LOG := "SnapshotDecode: extra portals dropped (limit %d)"
const UNKNOWN_ID_SUPPRESSED_LOG := "DataCatalog: further unknown ids suppressed"
const SNAPSHOT_OVERSIZE_LOG := "SnapshotDecode: snapshot dropped (size limit %d)"

static var _logged_unknown_ids: Dictionary = {}
static var _unknown_suppressed: bool = false
static var _portal_overflow_logged: bool = false
static var _snapshot_oversize_logged: bool = false


static func reset_log_limits() -> void:
	reset_unknown_id_logs()
	_portal_overflow_logged = false


## Clears the per-id log-once set and the suppression flag. Called when a
## lobby session ends so a later host's unknown ids are logged again.
static func reset_unknown_id_logs() -> void:
	_logged_unknown_ids.clear()
	_unknown_suppressed = false
	_snapshot_oversize_logged = false
	TelegraphDecode.reset_logs()


## True when `buf` may be parsed. Oversized frames are dropped and logged once
## per session so a large payload is never turned into proto objects.
static func accept_message_bytes(buf: PackedByteArray) -> bool:
	if buf.size() <= MAX_SNAPSHOT_BYTES:
		return true
	_log_snapshot_oversize()
	return false


static func _log_snapshot_oversize() -> void:
	if _snapshot_oversize_logged:
		return
	_snapshot_oversize_logged = true
	push_error(SNAPSHOT_OVERSIZE_LOG % MAX_SNAPSHOT_BYTES)


static func fill_world(snap: WorldSnapshot, proto_snap, catalog: DataCatalog) -> void:
	if snap == null or proto_snap == null:
		return
	snap.tick = int(proto_snap.get_tick())
	var admitted: Dictionary = {}
	for pid in proto_snap.get_admitted_portal_ids():
		admitted[int(pid)] = true
	var states = proto_snap.get_portals()
	if states.size() > MAX_PORTALS_PER_SNAPSHOT:
		_log_portal_overflow()
	var portals: Array[PortalSnapshot] = []
	for state in _trimmed_portal_states(states, admitted):
		portals.append(portal_from_state(state, admitted, catalog))
	snap.portals = portals
	_fill_zone_fields(snap, proto_snap)
	_fill_own_position(snap, proto_snap)
	TelegraphDecode.fill(snap, proto_snap, catalog)


## When a snapshot has more portals than the cap, keep exits and this
## viewer's admitted entrances first, then the rest, all in host order.
static func _trimmed_portal_states(states, admitted: Dictionary) -> Array:
	if states.size() <= MAX_PORTALS_PER_SNAPSHOT:
		return states
	var exits: Array = []
	var admitted_enters: Array = []
	var rest: Array = []
	for state in states:
		var kind: String = kind_from_proto(state.get_kind())
		if kind == PortalSnapshot.KIND_EXIT:
			exits.append(state)
		elif kind == PortalSnapshot.KIND_ENTER and admitted.has(int(state.get_id())):
			admitted_enters.append(state)
		else:
			rest.append(state)
	var ordered: Array = []
	ordered.append_array(exits)
	ordered.append_array(admitted_enters)
	ordered.append_array(rest)
	return ordered.slice(0, MAX_PORTALS_PER_SNAPSHOT)


static func _log_portal_overflow() -> void:
	if _portal_overflow_logged:
		return
	_portal_overflow_logged = true
	push_error(PORTAL_OVERFLOW_LOG % MAX_PORTALS_PER_SNAPSHOT)


static func report_unknown_id(id: String) -> void:
	if id == "":
		return
	if _logged_unknown_ids.has(id):
		return
	if _logged_unknown_ids.size() >= UNKNOWN_ID_LOG_CAP:
		if not _unknown_suppressed:
			_unknown_suppressed = true
			push_error(UNKNOWN_ID_SUPPRESSED_LOG)
		return
	_logged_unknown_ids[id] = true
	DataCatalog.report_unknown_id(id)


## Snapshot.zone_id (6), is_town (7), and gate_ready_tick (8) are filled
## when the generated proto exposes them. Until the host sends a zone id
## or town flag, the snapshot stays zone-unknown.
static func _fill_zone_fields(snap: WorldSnapshot, proto_snap) -> void:
	if snap == null or proto_snap == null:
		return
	if proto_snap.has_method("get_zone_id"):
		snap.zone_id = String(proto_snap.get_zone_id())
	if proto_snap.has_method("get_is_town"):
		snap.is_town = bool(proto_snap.get_is_town())
	if proto_snap.has_method("get_gate_ready_tick"):
		snap.gate_ready_tick = int(proto_snap.get_gate_ready_tick())
	snap.zone_known = snap.is_town or snap.zone_id != ""


## Snapshot.own_position is set only when the viewer has a sim body in
## this instance. A reused WorldSnapshot must drop a stale position when
## the field is unset.
static func _fill_own_position(snap: WorldSnapshot, proto_snap) -> void:
	if snap == null:
		return
	snap.own_position_known = false
	snap.own_x = 0.0
	snap.own_y = 0.0
	if proto_snap == null or not proto_snap.has_method("has_own_position"):
		return
	if not proto_snap.has_own_position():
		return
	var pos = proto_snap.get_own_position()
	if pos == null:
		return
	snap.own_position_known = true
	snap.own_x = float(pos.get_x())
	snap.own_y = float(pos.get_y())


static func portal_from_state(state, admitted: Dictionary, catalog: DataCatalog) -> PortalSnapshot:
	var portal := PortalSnapshot.new()
	if state == null:
		return portal
	portal.id = int(state.get_id())
	portal.x = float(state.get_x())
	portal.y = float(state.get_y())
	portal.radius = float(state.get_radius())
	portal.kind = kind_from_proto(state.get_kind())
	portal.dungeon_id = String(state.get_dungeon_id())
	portal.marker_id = String(state.get_marker_id())
	portal.m100 = int(state.get_m100())
	portal.base_level = int(state.get_base_level())
	portal.content_level = int(state.get_content_level())
	portal.capacity = int(state.get_capacity())
	portal.admitted_count = int(state.get_admitted_count())
	portal.closed = bool(state.get_closed())
	portal.persistent = bool(state.get_persistent())
	portal.grants_persistent = bool(state.get_grants_persistent())
	portal.expire_tick = int(state.get_expire_tick())
	portal.admitted_for_me = admitted.has(portal.id)
	fill_names(portal, catalog)
	return portal


static func kind_from_proto(kind) -> String:
	match int(kind):
		PB.PortalKind.ENTER:
			return PortalSnapshot.KIND_ENTER
		PB.PortalKind.EXIT:
			return PortalSnapshot.KIND_EXIT
		PB.PortalKind.PLACEHOLDER:
			return PortalSnapshot.KIND_PLACEHOLDER
		_:
			return ""


static func fill_names(portal: PortalSnapshot, catalog: DataCatalog) -> void:
	if portal == null:
		return
	# Names come only from packed data. Unknown ids are logged once; no fallbacks.
	if portal.dungeon_id != "":
		var def: DungeonDef = catalog.dungeon(portal.dungeon_id) if catalog != null else null
		if def == null:
			report_unknown_id(portal.dungeon_id)
		else:
			portal.dungeon_name = def.name
			if portal.marker_id != "":
				var marker_name: String = _marker_name(def, portal.marker_id)
				if marker_name == "":
					report_unknown_id("%s.%s" % [portal.dungeon_id, portal.marker_id])
				else:
					portal.marker_name = marker_name
	elif portal.marker_id != "":
		report_unknown_id(portal.marker_id)


static func _marker_name(def: DungeonDef, marker_id: String) -> String:
	for room in def.rooms:
		var src: Variant = room.get("boss_placeholder", null)
		if src is Dictionary and String((src as Dictionary).get("id", "")) == marker_id:
			return String((src as Dictionary).get("name", ""))
	return ""


static func instance_from_info(info) -> Dictionary:
	if info == null:
		return {}
	var row := {
		"instance": int(info.get_instance()),
		"m100": int(info.get_m100()),
		"seed": int(info.get_seed()),
		"player_count": int(info.get_player_count()),
		"is_default": bool(info.get_is_default()),
		"base_level": int(info.get_base_level()),
		"closed": bool(info.get_closed()),
		"display_name": "",
	}
	# Proto3 uint32: an unset field and 0 look the same, and has_capacity()
	# is true for the default 0. A published capacity is always > 0 (#100),
	# so only copy the pair when capacity is set; do not invent 0/0.
	if info.has_method("get_capacity"):
		var capacity: int = int(info.get_capacity())
		if capacity > 0:
			row["capacity"] = capacity
			var admitted: int = 0
			if info.has_method("get_admitted_count"):
				admitted = int(info.get_admitted_count())
			row["admitted_count"] = admitted
	if info.has_method("get_display_name"):
		row["display_name"] = String(info.get_display_name())
	return row


static func instances_from_list(listing) -> Array:
	var out: Array = []
	if listing == null:
		return out
	for info in listing.get_instances():
		out.append(instance_from_info(info))
	return out


## BoardPortalList (Hearth board): the dungeons that can be opened and the
## live board entrances, as plain dictionaries.
static func board_list_from_proto(listing) -> Dictionary:
	var dungeons: Array[String] = []
	var portals: Array[Dictionary] = []
	if listing != null:
		for choice in listing.get_dungeons():
			dungeons.append(String(choice.get_dungeon_id()))
		for e in listing.get_portals():
			portals.append({
				"portal_id": int(e.get_portal_id()),
				"dungeon_id": String(e.get_dungeon_id()),
				"m100": int(e.get_m100()),
				"base_level": int(e.get_base_level()),
				"content_level": int(e.get_content_level()),
				"capacity": int(e.get_capacity()),
				"admitted_count": int(e.get_admitted_count()),
				"closed": bool(e.get_closed()),
				"found": bool(e.get_found()),
				"expire_tick": int(e.get_expire_tick()),
				"instance": int(e.get_instance()),
			})
	var m100_min: int = 0
	var m100_max: int = 0
	if listing != null:
		if listing.has_method("get_m100_min"):
			m100_min = int(listing.get_m100_min())
		if listing.has_method("get_m100_max"):
			m100_max = int(listing.get_m100_max())
	return {"dungeons": dungeons, "portals": portals, "m100_min": m100_min, "m100_max": m100_max}
