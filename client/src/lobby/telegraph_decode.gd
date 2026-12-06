class_name TelegraphDecode
extends RefCounted
## Client-side mapping from Snapshot.telegraphs (proto field 9) into the state
## objects the Orrery telegraph layer already draws (BeamState, PendingEcho,
## WallState, HazardState, TetherState). The host sends each telegraph
## self-contained: ticks are on the Snapshot.tick base, positions are tiles,
## angles are Godot 2D radians, and pattern ids name packed-data entries.
##
## What is accepted is bounded, since a host is not trusted to be well formed:
##   - at most MAX_TELEGRAPHS entries are read, in the order sent;
##   - an echo keeps at most MAX_ECHO_ORIGINS origins and MAX_ECHO_ANGLES
##     angles, and a trailing unpaired origin float is dropped;
##   - a cell hazard keeps at most MAX_CELLS cells, and a cell outside its grid
##     is dropped;
##   - an entry with a non-finite or absurd number, an unknown pattern id, a
##     pattern of the wrong type, or an unusable grid or side is skipped;
##   - a body this client does not know (a future kind) has no body set and is
##     ignored;
##   - the first entry for an id wins when ids repeat.
## A snapshot with no field 9 gives no telegraphs, so the layer draws nothing.

const MAX_TELEGRAPHS: int = 24
const MAX_ECHO_ORIGINS: int = 16
const MAX_ECHO_ANGLES: int = 64
const MAX_CELLS: int = 256
## A grid side and a coordinate beyond these are not real arenas.
const MAX_GRID_SIDE: int = 64
const MAX_CELL_SIZE: float = 64.0
const MAX_COORD: float = 100000.0

const SIDE_NORTH_NAME := "north"
const SIDE_WEST_NAME := "west"

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")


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
	var seen: Dictionary = {}
	var n: int = mini(list.size(), MAX_TELEGRAPHS)
	for i in range(n):
		var t = list[i]
		if t == null:
			continue
		if t.has_beam():
			var b: BeamState = beam_from(t.get_beam(), catalog)
			if b != null and _first(seen, TelegraphLayer.beam_key(b.id)):
				snap.beams.append(b)
		elif t.has_echo():
			var e: PendingEcho = echo_from(t.get_echo())
			if e != null and _first(seen, TelegraphLayer.echo_key(e)):
				snap.echoes.append(e)
		elif t.has_wall():
			var w: WallState = wall_from(t.get_wall(), catalog)
			if w != null and _first(seen, TelegraphLayer.wall_key(w.emission_id)):
				snap.walls.append(w)
		elif t.has_cell():
			var h: HazardState = cell_from(t.get_cell())
			if h != null and _first(seen, TelegraphLayer.cell_key(h.id)):
				snap.hazards.append(h)
		elif t.has_tether():
			var th: TetherState = tether_from(t.get_tether())
			if th != null and _first(seen, TelegraphLayer.tether_key(th.id)):
				snap.tethers.append(th)
		# Anything else is a body added after this client was built: ignored.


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
	var def: PatternDef = catalog.pattern(id)
	if def == null:
		SnapshotDecode.report_unknown_id(id)
		return null
	if def.type != type:
		return null
	return def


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
static func echo_from(m) -> PendingEcho:
	if m == null:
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
	e.pattern_id = String(m.get_pattern_id())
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
