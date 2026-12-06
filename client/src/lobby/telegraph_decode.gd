class_name TelegraphDecode
extends RefCounted
## Client-side mapping from Snapshot.telegraphs (proto field 9) into the state
## objects the Orrery telegraph layer already draws (BeamState, PendingEcho,
## WallState, HazardState, TetherState). The host sends each telegraph
## self-contained: ticks are on the Snapshot.tick base, positions are tiles,
## angles are Godot 2D radians, and pattern ids name packed-data entries.
##
## What is accepted is bounded, since a host is not trusted to be well formed:
##   - at most MAX_TELEGRAPH_CANDIDATES entries are considered, in the order
##     sent, then at most MAX_TELEGRAPHS valid ones are kept;
##   - kept entries share a MAX_TELEGRAPH_SHAPES budget (echo ticks, cells,
##     and the small per-mark counts for beams, walls, and tethers);
##   - when the snapshot has own_position, nearer valid entries are kept
##     first (then the order sent); otherwise valid entries stay in send order;
##   - an echo keeps at most MAX_ECHO_ORIGINS origins and MAX_ECHO_ANGLES
##     angles, and a trailing unpaired origin float is dropped;
##   - a cell hazard keeps at most MAX_CELLS cells, and a cell outside its grid
##     is dropped;
##   - an entry with a non-finite or absurd number, an unknown pattern id, a
##     pattern of the wrong type, a pattern id over MAX_PATTERN_ID_LEN, or an
##     unusable grid or side is skipped;
##   - an echo pattern id is looked up in the packed catalog (type echo);
##   - a body this client does not know (a future kind) has no body set and is
##     ignored;
##   - the first kept entry for an id wins when ids repeat.
## A snapshot with no field 9 gives no telegraphs, so the layer draws nothing.

const MAX_TELEGRAPHS: int = 24
const MAX_TELEGRAPH_CANDIDATES: int = 64
## Upper bound on shapes the layer would build from the kept entries. One
## echo at the origin and angle caps is 16 * (1 + 64) = 1040; 2048 leaves
## room for that plus a full set of smaller marks, and is well below what
## 24 packed echoes would cost.
const MAX_TELEGRAPH_SHAPES: int = 2048
const MAX_ECHO_ORIGINS: int = 16
const MAX_ECHO_ANGLES: int = 64
const MAX_CELLS: int = 256
## Packed pattern ids are short; longer strings are dropped before lookup.
const MAX_PATTERN_ID_LEN: int = 64
## A grid side and a coordinate beyond these are not real arenas.
const MAX_GRID_SIDE: int = 64
const MAX_CELL_SIZE: float = 64.0
const MAX_COORD: float = 100000.0

const SIDE_NORTH_NAME := "north"
const SIDE_WEST_NAME := "west"

const PATTERN_ID_LEN_LOG := "TelegraphDecode: pattern id dropped (length limit %d)"

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

static var _pattern_id_len_logged: bool = false


static func reset_logs() -> void:
	_pattern_id_len_logged = false


## Replaces the telegraph arrays of `snap` with the ones in `proto_snap`.
static func fill(snap: WorldSnapshot, proto_snap, catalog: DataCatalog) -> void:
	if snap == null:
		return
	snap.beams = [] as Array[BeamState]
	snap.echoes = [] as Array[PendingEcho]
	snap.walls = [] as Array[WallState]
	snap.hazards = [] as Array[HazardState]
	snap.tethers = [] as Array[TetherState]
	if proto_snap == null or not proto_snap.has_method("get_telegraphs"):
		return
	var list = proto_snap.get_telegraphs()
	var viewer: Variant = _viewer_pos(proto_snap)
	var found: Array = []
	var n: int = mini(list.size(), MAX_TELEGRAPH_CANDIDATES)
	for i in range(n):
		var item: Variant = _decode_one(list[i], catalog, i, viewer)
		if item != null:
			found.append(item)
	if viewer != null and found.size() > 1:
		found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return a["dist"] < b["dist"] if a["dist"] != b["dist"] else a["idx"] < b["idx"])
	var seen: Dictionary = {}
	var used: int = 0
	var kept: int = 0
	for item in found:
		var rec: Dictionary = item
		if kept >= MAX_TELEGRAPHS:
			break
		if not _first(seen, String(rec["key"])):
			continue
		var cost: int = int(rec["cost"])
		if used + cost > MAX_TELEGRAPH_SHAPES:
			continue
		_append(snap, String(rec["kind"]), rec["obj"])
		used += cost
		kept += 1


static func _viewer_pos(proto_snap) -> Variant:
	if proto_snap == null or not proto_snap.has_method("has_own_position"):
		return null
	if not proto_snap.has_own_position():
		return null
	var p = proto_snap.get_own_position()
	var x: float = p.get_x()
	var y: float = p.get_y()
	if not (is_finite(x) and is_finite(y)):
		return null
	return Vector2(x, y)


static func _decode_one(t, catalog: DataCatalog, idx: int, viewer: Variant) -> Variant:
	if t == null:
		return null
	if t.has_beam():
		var b: BeamState = beam_from(t.get_beam(), catalog)
		if b == null:
			return null
		return _item("beam", b, TelegraphLayer.beam_key(b.id), _cost_beam(b), _dist(viewer, b.origin_x, b.origin_y), idx)
	if t.has_echo():
		var e: PendingEcho = echo_from(t.get_echo(), catalog)
		if e == null:
			return null
		return _item("echo", e, TelegraphLayer.echo_key(e), _cost_echo(e), _echo_dist(viewer, e), idx)
	if t.has_wall():
		var w: WallState = wall_from(t.get_wall(), catalog)
		if w == null:
			return null
		return _item("wall", w, TelegraphLayer.wall_key(w.emission_id), 2, _dist(viewer, w.origin_x, w.origin_y), idx)
	if t.has_cell():
		var h: HazardState = cell_from(t.get_cell())
		if h == null:
			return null
		return _item("cell", h, TelegraphLayer.cell_key(h.id), maxi(h.cells.size(), 1), _dist(viewer, h.origin_x, h.origin_y), idx)
	if t.has_tether():
		var th: TetherState = tether_from(t.get_tether())
		if th == null:
			return null
		var d: float = _tether_dist(viewer, th)
		return _item("tether", th, TelegraphLayer.tether_key(th.id), 3, d, idx)
	# Anything else is a body added after this client was built: ignored.
	return null


static func _item(kind: String, obj, key: String, cost: int, dist: float, idx: int) -> Dictionary:
	return {"kind": kind, "obj": obj, "key": key, "cost": cost, "dist": dist, "idx": idx}


static func _append(snap: WorldSnapshot, kind: String, obj) -> void:
	match kind:
		"beam":
			snap.beams.append(obj)
		"echo":
			snap.echoes.append(obj)
		"wall":
			snap.walls.append(obj)
		"cell":
			snap.hazards.append(obj)
		"tether":
			snap.tethers.append(obj)


static func _cost_beam(b: BeamState) -> int:
	var n: int = TelegraphGeometry.beam_count(b)
	return maxi(n, 1) * 2


static func _cost_echo(e: PendingEcho) -> int:
	return e.wire_origins.size() * (1 + e.wire_angles.size())


static func _dist(viewer: Variant, x: float, y: float) -> float:
	if viewer == null:
		return 0.0
	var v: Vector2 = viewer
	return v.distance_squared_to(Vector2(x, y))


static func _echo_dist(viewer: Variant, e: PendingEcho) -> float:
	if viewer == null or e.wire_origins.is_empty():
		return 0.0
	var best: float = _dist(viewer, e.wire_origins[0].x, e.wire_origins[0].y)
	for i in range(1, e.wire_origins.size()):
		var d: float = _dist(viewer, e.wire_origins[i].x, e.wire_origins[i].y)
		if d < best:
			best = d
	return best


static func _tether_dist(viewer: Variant, t: TetherState) -> float:
	var a: float = _dist(viewer, t.a_x, t.a_y)
	var b: float = _dist(viewer, t.b_x, t.b_y)
	return a if a < b else b


static func _first(seen: Dictionary, key: String) -> bool:
	if seen.has(key):
		return false
	seen[key] = true
	return true


static func _ok(v: float) -> bool:
	return is_finite(v) and absf(v) <= MAX_COORD


static func _pattern(catalog: DataCatalog, id: String, type: String) -> PatternDef:
	if catalog == null or id == "":
		return null
	if id.length() > MAX_PATTERN_ID_LEN:
		_log_pattern_id_len()
		return null
	var def: PatternDef = catalog.pattern(id)
	if def == null:
		SnapshotDecode.report_unknown_id(id)
		return null
	if def.type != type:
		return null
	return def


static func _log_pattern_id_len() -> void:
	if _pattern_id_len_logged:
		return
	_pattern_id_len_logged = true
	push_error(PATTERN_ID_LEN_LOG % MAX_PATTERN_ID_LEN)


static func beam_from(m, catalog: DataCatalog) -> BeamState:
	if m == null:
		return null
	var x: float = m.get_x()
	var y: float = m.get_y()
	var theta: float = m.get_theta0()
	if not (_ok(x) and _ok(y) and is_finite(theta)):
		return null
	var def: PatternDef = _pattern(catalog, String(m.get_pattern_id()), "beam")
	if def == null:
		return null
	var b := BeamState.new()
	b.id = int(m.get_id())
	b.source_id = int(m.get_source_id())
	b.def = def
	b.spawn_tick = int(m.get_spawn_tick())
	b.theta0 = theta
	b.has_origin = true
	b.origin_x = x
	b.origin_y = y
	return b


## `origins` is packed x, y pairs and `angles` the headings, both already final.
static func echo_from(m, catalog: DataCatalog) -> PendingEcho:
	if m == null:
		return null
	var def: PatternDef = _pattern(catalog, String(m.get_pattern_id()), "echo")
	if def == null:
		return null
	var floats = m.get_origins()
	var pairs: int = mini(floats.size() / 2, MAX_ECHO_ORIGINS)
	var origins: Array[Vector2] = []
	for i in range(pairs):
		var x: float = floats[2 * i]
		var y: float = floats[2 * i + 1]
		if not (_ok(x) and _ok(y)):
			return null
		origins.append(Vector2(x, y))
	if origins.is_empty():
		return null
	var angles: Array[float] = []
	var raw = m.get_angles()
	for i in range(mini(raw.size(), MAX_ECHO_ANGLES)):
		var a: float = raw[i]
		if not is_finite(a):
			return null
		angles.append(a)
	var e := PendingEcho.new()
	e.source_id = int(m.get_source_id())
	e.pattern_id = def.id
	e.fire_tick = int(m.get_fire_tick())
	e.mode = PendingEcho.MODE_WIRE
	e.wire_origins = origins
	e.wire_angles = angles
	return e


static func wall_from(m, catalog: DataCatalog) -> WallState:
	if m == null:
		return null
	var side: String = ""
	match int(m.get_side()):
		PB.TelegraphSide.NORTH:
			side = SIDE_NORTH_NAME
		PB.TelegraphSide.WEST:
			side = SIDE_WEST_NAME
		_:
			return null
	var gap_c: float = m.get_gap_c()
	var x: float = m.get_x()
	var y: float = m.get_y()
	if not (_ok(gap_c) and _ok(x) and _ok(y)):
		return null
	var def: PatternDef = _pattern(catalog, String(m.get_pattern_id()), "wall")
	if def == null:
		return null
	var w := WallState.new()
	w.emission_id = int(m.get_emission_id())
	w.source_id = int(m.get_source_id())
	w.def = def
	w.spawn_tick = int(m.get_spawn_tick())
	w.emit_tick = int(m.get_emit_tick())
	w.side = side
	w.gap_c = gap_c
	w.origin_x = x
	w.origin_y = y
	return w


static func cell_from(m) -> HazardState:
	if m == null:
		return null
	var cols: int = int(m.get_grid_cols())
	var rows: int = int(m.get_grid_rows())
	var size: float = m.get_cell_size()
	var x: float = m.get_x()
	var y: float = m.get_y()
	if cols < 1 or rows < 1 or cols > MAX_GRID_SIDE or rows > MAX_GRID_SIDE:
		return null
	if not is_finite(size) or size <= 0.0 or size > MAX_CELL_SIZE:
		return null
	if not (_ok(x) and _ok(y)):
		return null
	var h := HazardState.new()
	h.id = int(m.get_id())
	h.shape = "cell"
	h.spawn_tick = int(m.get_spawn_tick())
	h.telegraph_ticks = int(m.get_telegraph_ticks())
	h.duration_ticks = int(m.get_duration_ticks())
	h.grid_cols = cols
	h.grid_rows = rows
	h.cell_size = size
	h.origin_x = x
	h.origin_y = y
	var raw = m.get_cells()
	var limit: int = cols * rows
	for i in range(mini(raw.size(), MAX_CELLS)):
		var c: int = int(raw[i])
		if c >= 0 and c < limit:
			h.cells.append(c)
	return h


static func tether_from(m) -> TetherState:
	if m == null:
		return null
	var max_length: float = m.get_max_length()
	var ax: float = m.get_a_x()
	var ay: float = m.get_a_y()
	var bx: float = m.get_b_x()
	var by: float = m.get_b_y()
	if not (_ok(max_length) and _ok(ax) and _ok(ay) and _ok(bx) and _ok(by)):
		return null
	var t := TetherState.new()
	t.id = int(m.get_id())
	t.a_id = int(m.get_a_id())
	t.b_id = int(m.get_b_id())
	t.spawn_tick = int(m.get_spawn_tick())
	t.duration_ticks = int(m.get_duration_ticks())
	t.max_length = max_length
	t.has_ends = true
	t.a_x = ax
	t.a_y = ay
	t.b_x = bx
	t.b_y = by
	return t
