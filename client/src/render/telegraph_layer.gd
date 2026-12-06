class_name TelegraphLayer
extends Node2D
## Placeholder art for the Orrery telegraphs (dungeon-2.md §3, GE-8): beam
## wedge and line, echo marker, wall gap, flooded cells. It reads one
## WorldSnapshot and nothing else, derives every shape from the snapshot tick
## and the shared state objects, and keeps one TelegraphMark child per live
## telegraph. A mark appears when its state appears and is freed when the state
## is gone or its telegraph is over. No sim rules live here.
##
## Hook that waits on other work (nothing is drawn for it yet):
##   - the Eel's `fx: "lane"` telegraph (#155): the lane is locked in the sim's
##     sequence state, which the snapshot does not expose yet; fill
##     `_collect_lanes` once it does.

const KIND_BEAM := "beam"
const KIND_ECHO := "echo"
const KIND_WALL := "wall"
const KIND_CELL := "cell"
const KIND_TETHER := "tether"
const KIND_LANE := "lane"

const BEAM_WEDGE_FILL := Color(0.78, 0.35, 0.95, 0.20)
const BEAM_WEDGE_FILL_ACTIVE := Color(0.78, 0.35, 0.95, 0.08)
const BEAM_WEDGE_EDGE := Color(0.88, 0.58, 1.00, 0.70)
const BEAM_START_LINE := Color(0.95, 0.80, 1.00, 0.55)
const BEAM_GLOW := Color(0.80, 0.30, 0.95, 0.55)
const BEAM_CORE := Color(1.00, 0.94, 1.00, 0.95)
const WALL_EDGE_FILL := Color(0.95, 0.30, 0.30, 0.22)
const WALL_EDGE_LINE := Color(0.95, 0.45, 0.40, 0.70)
const WALL_GAP_FILL := Color(0.45, 0.95, 0.55, 0.55)
const WALL_GAP_EDGE := Color(0.75, 1.00, 0.80, 0.95)
const CELL_WARN_FILL := Color(0.25, 0.65, 0.95, 0.14)
const CELL_WARN_EDGE := Color(0.55, 0.82, 1.00, 0.80)
const CELL_ACTIVE_FILL := Color(0.15, 0.50, 0.90, 0.38)
const CELL_ACTIVE_EDGE := Color(0.70, 0.90, 1.00, 0.95)
const TETHER_SLACK := Color(0.55, 0.90, 0.95, 0.80)
const TETHER_STRETCHED := Color(1.00, 0.45, 0.30, 0.95)
const TETHER_END := Color(0.85, 1.00, 1.00, 0.90)
const TETHER_END_RADIUS_TILES := 0.35
const ECHO_RING := Color(0.78, 0.88, 1.00, 0.85)
const ECHO_TICK := Color(0.78, 0.88, 1.00, 0.55)
const ECHO_RING_RADIUS_TILES := 0.7

var _marks: Dictionary = {}


## Rebuilds the marks for one snapshot. A null snapshot clears the layer.
func sync(snap: WorldSnapshot) -> void:
	var wanted: Dictionary = {}
	if snap != null:
		_collect_beams(snap, wanted)
		_collect_echoes(snap, wanted)
		_collect_walls(snap, wanted)
		_collect_cells(snap, wanted)
		_collect_tethers(snap, wanted)
		_collect_lanes(snap, wanted)
	for key in _marks.keys():
		if not wanted.has(key):
			var gone: TelegraphMark = _marks[key]
			_marks.erase(key)
			remove_child(gone)
			gone.queue_free()
	for key in wanted.keys():
		var entry: Dictionary = wanted[key]
		var mark: TelegraphMark = _marks.get(key, null) as TelegraphMark
		if mark == null:
			mark = TelegraphMark.new()
			mark.name = "Mark%d" % get_child_count()
			mark.kind = String(entry["kind"])
			mark.key = String(key)
			add_child(mark)
			_marks[key] = mark
		mark.set_shapes(entry["shapes"])


func mark_count() -> int:
	return _marks.size()


func mark_keys() -> Array:
	var out: Array = _marks.keys()
	out.sort()
	return out


func mark(key: String) -> TelegraphMark:
	return _marks.get(key, null) as TelegraphMark


func marks_of_kind(kind: String) -> Array[TelegraphMark]:
	var out: Array[TelegraphMark] = []
	for key in mark_keys():
		var m: TelegraphMark = _marks[key]
		if m.kind == kind:
			out.append(m)
	return out


static func beam_key(id: int) -> String:
	return "beam:%d" % id


static func wall_key(emission_id: int) -> String:
	return "wall:%d" % emission_id


static func cell_key(id: int) -> String:
	return "cell:%d" % id


static func tether_key(id: int) -> String:
	return "tether:%d" % id


static func echo_key(e: PendingEcho) -> String:
	return "echo:%d:%d:%s" % [e.source_id, e.fire_tick, e.pattern_id]


static func px(v: Vector2) -> Vector2:
	return v * SimConstants.TILE_PX


static func px_pts(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(px(p))
	return out


static func rect_pts(r: Rect2) -> PackedVector2Array:
	return PackedVector2Array([
		px(r.position),
		px(Vector2(r.end.x, r.position.y)),
		px(r.end),
		px(Vector2(r.position.x, r.end.y)),
	])


static func _enemy_pos(snap: WorldSnapshot, id: int) -> Variant:
	for e in snap.enemies:
		if e.id == id and e.alive:
			return Vector2(e.x, e.y)
	return null


func _collect_beams(snap: WorldSnapshot, out: Dictionary) -> void:
	for b in snap.beams:
		if b == null or b.def == null or not b.live:
			continue
		var telegraph: bool = b.is_telegraph(snap.tick)
		var active: bool = b.is_active(snap.tick)
		if not telegraph and not active:
			continue
		# The origin is the source's position on this tick. A beam from a host
		# snapshot carries it, since the source may be out of range.
		var origin: Variant = Vector2(b.origin_x, b.origin_y) if b.has_origin \
				else _enemy_pos(snap, b.source_id)
		if origin == null:
			continue
		var o: Vector2 = origin
		var shapes: Array[Dictionary] = []
		for i in range(TelegraphGeometry.beam_count(b)):
			var wedge: PackedVector2Array = TelegraphGeometry.beam_wedge(b, i, o.x, o.y)
			shapes.append({
				"t": "poly",
				"pts": px_pts(wedge),
				"fill": BEAM_WEDGE_FILL if telegraph else BEAM_WEDGE_FILL_ACTIVE,
				"edge": BEAM_WEDGE_EDGE if telegraph else Color(0, 0, 0, 0),
				"w": 1.0,
			})
			if telegraph:
				var start: PackedVector2Array = TelegraphGeometry.beam_start_line(b, i, o.x, o.y)
				shapes.append({"t": "line", "a": px(start[0]), "b": px(start[1]), "color": BEAM_START_LINE, "w": 1.0})
			else:
				var seg: PackedVector2Array = TelegraphGeometry.beam_segment(b, i, snap.tick, o.x, o.y)
				var width_px: float = b.def.beam_width * SimConstants.TILE_PX
				shapes.append({"t": "line", "a": px(seg[0]), "b": px(seg[1]), "color": BEAM_GLOW, "w": width_px + 4.0})
				shapes.append({"t": "line", "a": px(seg[0]), "b": px(seg[1]), "color": BEAM_CORE, "w": maxf(1.5, width_px * 0.5)})
		out[beam_key(b.id)] = {"kind": KIND_BEAM, "shapes": shapes}


func _collect_echoes(snap: WorldSnapshot, out: Dictionary) -> void:
	for e in snap.echoes:
		if e == null or not e.live or snap.tick >= e.fire_tick:
			continue
		var shapes: Array[Dictionary] = []
		var angles: Array[float] = TelegraphGeometry.echo_angles(e)
		for origin in TelegraphGeometry.echo_origins(e):
			shapes.append({
				"t": "circle", "c": px(origin), "r": ECHO_RING_RADIUS_TILES * SimConstants.TILE_PX,
				"color": ECHO_RING, "w": 1.5,
			})
			for a in angles:
				var tip: Vector2 = origin + TelegraphGeometry.dir(a) * TelegraphGeometry.ECHO_TICK_TILES
				shapes.append({
					"t": "line",
					"a": px(origin + TelegraphGeometry.dir(a) * ECHO_RING_RADIUS_TILES),
					"b": px(tip), "color": ECHO_TICK, "w": 1.0,
				})
		out[echo_key(e)] = {"kind": KIND_ECHO, "shapes": shapes}


func _collect_walls(snap: WorldSnapshot, out: Dictionary) -> void:
	for w in snap.walls:
		if w == null or w.def == null or not w.live or snap.tick >= w.emit_tick:
			continue
		var edge: Rect2 = TelegraphGeometry.wall_edge_rect(w)
		var gap: Rect2 = TelegraphGeometry.wall_gap_rect(w)
		var shapes: Array[Dictionary] = []
		shapes.append({"t": "poly", "pts": rect_pts(edge), "fill": WALL_EDGE_FILL, "edge": WALL_EDGE_LINE, "w": 1.0})
		# The gap brightens as the wall gets closer to firing (ticks, not a timer).
		var total: int = maxi(1, w.emit_tick - w.spawn_tick)
		var t: float = clampf(float(snap.tick - w.spawn_tick) / float(total), 0.0, 1.0)
		var fill := WALL_GAP_FILL
		fill.a = lerpf(0.30, 0.65, t)
		shapes.append({"t": "poly", "pts": rect_pts(gap), "fill": fill, "edge": WALL_GAP_EDGE, "w": 1.5})
		out[wall_key(w.emission_id)] = {"kind": KIND_WALL, "shapes": shapes}


func _collect_cells(snap: WorldSnapshot, out: Dictionary) -> void:
	for h in snap.hazards:
		if h == null or h.shape != "cell" or not h.live:
			continue
		var warn: bool = h.is_telegraph(snap.tick)
		var active: bool = h.is_active(snap.tick)
		if not warn and not active:
			continue
		var shapes: Array[Dictionary] = []
		var cells: Array[Rect2] = TelegraphGeometry.cell_rects(h)
		for idx in range(cells.size()):
			var fill: Color = CELL_WARN_FILL if warn else CELL_ACTIVE_FILL
			if warn:
				# A shimmer driven by the tick, offset per cell.
				fill.a = CELL_WARN_FILL.a + 0.10 * (0.5 + 0.5 * sin(float(snap.tick) * 0.6 + float(idx) * 1.7))
			shapes.append({
				"t": "poly", "pts": rect_pts(cells[idx]), "fill": fill,
				"edge": CELL_WARN_EDGE if warn else CELL_ACTIVE_EDGE, "w": 1.5 if warn else 2.0,
			})
		out[cell_key(h.id)] = {"kind": KIND_CELL, "shapes": shapes}


## One line between the two tethered players while the link is active. The
## line turns warm once the pair is further apart than max_length (the same
## strict `>` rule the sim uses). Positions come from the snapshot's players, or
## from the tether itself when it came from a host snapshot.
func _collect_tethers(snap: WorldSnapshot, out: Dictionary) -> void:
	for t in snap.tethers:
		if t == null or not t.is_active(snap.tick):
			continue
		var ends := Vector2(t.a_x, t.a_y)
		var ende := Vector2(t.b_x, t.b_y)
		if not t.has_ends:
			var a: PlayerSnapshot = _player(snap, t.a_id)
			var b: PlayerSnapshot = _player(snap, t.b_id)
			if a == null or b == null or a.hp <= 0 or b.hp <= 0:
				continue
			ends = Vector2(a.x, a.y)
			ende = Vector2(b.x, b.y)
		var stretched: bool = TetherState.stretched(ends.x, ends.y, ende.x, ende.y, t.max_length)
		var color: Color = TETHER_STRETCHED if stretched else TETHER_SLACK
		var pa: Vector2 = px(ends)
		var pb: Vector2 = px(ende)
		var shapes: Array[Dictionary] = []
		shapes.append({"t": "line", "a": pa, "b": pb, "color": color, "w": 3.0 if stretched else 2.0})
		var r: float = TETHER_END_RADIUS_TILES * SimConstants.TILE_PX
		shapes.append({"t": "circle", "c": pa, "r": r, "color": TETHER_END, "w": 1.5})
		shapes.append({"t": "circle", "c": pb, "r": r, "color": TETHER_END, "w": 1.5})
		out[tether_key(t.id)] = {"kind": KIND_TETHER, "shapes": shapes}


static func _player(snap: WorldSnapshot, id: int) -> PlayerSnapshot:
	for p in snap.players:
		if p.id == id:
			return p
	return null


## Hook for the Eel's lane telegraph (`fx: "lane"`). Waits on #155 and on the
## sim exposing the locked lane.
func _collect_lanes(_snap: WorldSnapshot, _out: Dictionary) -> void:
	pass
