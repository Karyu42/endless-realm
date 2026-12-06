class_name HostTelegraphEncoder
extends RefCounted
## Encodes an instance's live floor telegraphs (beams, echoes, walls, cell
## hazards, tethers) as Snapshot.telegraphs entries (proto field 9), and picks
## the ones one viewer needs.
##
## Two steps, so the work is shared:
##   1. records(): once per instance per host tick, one pre-encoded entry per
##      live telegraph with its interest circle.
##   2. select(): per viewer, the entries whose circle reaches the viewer's
##      interest range, nearest first, at most MAX_PER_SNAPSHOT. The returned
##      bytes are complete field-9 entries and are appended to the viewer's own
##      Snapshot fields (protobuf concatenation, same as bags).
##
## Time: the instance's sim has its own tick counter; every absolute tick is
## shifted by (host tick - sim tick) so it is in the Snapshot.tick time base.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

## Snapshot.telegraphs, length-delimited.
const FIELD_TAG: int = (9 << 3) | 2
## A telegraph is sent when any part of it can be within this many tiles of
## the viewer. The client view is 80 x 45 tiles at zoom 1, so this covers the
## whole screen with margin; the overworld is the only place it culls.
const INTEREST_TILES: float = 48.0
## Per viewer per snapshot. A boss fight peaks well below this.
const MAX_PER_SNAPSHOT: int = 24
## Bounds on the variable-length lists of one entry.
const MAX_ECHO_ORIGINS: int = 16
const MAX_ECHO_ANGLES: int = 64
const MAX_CELLS: int = 256

# Index of each field in a record.
const R_CX := 0
const R_CY := 1
const R_RADIUS := 2
const R_BYTES := 3


## Records for every live telegraph of `sim`. `lobby_id` maps a sim player id
## to the lobby player id (Callable(int) -> int); a tether whose endpoint has
## no player is left out. Empty when the sim has none.
static func records(sim: LocalSim, host_tick: int, lobby_id: Callable) -> Array:
	var out: Array = []
	if sim == null:
		return out
	var sim_tick: int = sim.tick()
	var off: int = host_tick - sim_tick
	for b in sim.live_beams():
		var rec: Variant = _beam(sim, b, sim_tick, off)
		if rec != null:
			out.append(rec)
	for e in sim.live_pending_echoes():
		var rec: Variant = _echo(e, sim_tick, off)
		if rec != null:
			out.append(rec)
	for w in sim.live_pending_walls():
		var rec: Variant = _wall(w, sim_tick, off)
		if rec != null:
			out.append(rec)
	for h in sim.live_hazards():
		var rec: Variant = _cell(h, sim_tick, off)
		if rec != null:
			out.append(rec)
	for t in sim.live_tethers():
		var rec: Variant = _tether(sim, t, sim_tick, off, lobby_id)
		if rec != null:
			out.append(rec)
	return out


## The entries one viewer at (vx, vy) receives, as one byte string of
## complete field-9 entries. Nearest first (distance to the telegraph's edge,
## then the order records() produced them) when more than MAX_PER_SNAPSHOT
## qualify, so the cut is stable from tick to tick.
static func select(recs: Array, vx: float, vy: float) -> PackedByteArray:
	var out := PackedByteArray()
	if recs.is_empty():
		return out
	var picked: Array = []
	for i in range(recs.size()):
		var r: Array = recs[i]
		var d: float = maxf(Vector2(float(r[R_CX]) - vx, float(r[R_CY]) - vy).length() - float(r[R_RADIUS]), 0.0)
		if d <= INTEREST_TILES:
			picked.append([d, i])
	if picked.size() > MAX_PER_SNAPSHOT:
		picked.sort_custom(func(a: Array, b: Array) -> bool:
			return a[0] < b[0] if a[0] != b[0] else a[1] < b[1])
		picked.resize(MAX_PER_SNAPSHOT)
		# Back to production order: the bytes do not depend on the distances.
		picked.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	for p in picked:
		out.append_array((recs[int(p[1])] as Array)[R_BYTES])
	return out


static func _entry(t, cx: float, cy: float, radius: float) -> Array:
	var body: PackedByteArray = t.to_bytes()
	var bytes := PackedByteArray([FIELD_TAG])
	bytes.append_array(PB.PBPacker.pack_varint(body.size()))
	bytes.append_array(body)
	return [cx, cy, radius, bytes]


static func _tick(v: int) -> int:
	return maxi(v, 0)


static func _beam(sim: LocalSim, b: BeamState, sim_tick: int, off: int) -> Variant:
	if b == null or b.def == null or not b.live:
		return null
	if not b.is_telegraph(sim_tick) and not b.is_active(sim_tick):
		return null
	var src: EnemyState = sim.get_enemy(b.source_id)
	if src == null or not src.alive:
		return null
	var t = PB.Telegraph.new()
	var m = t.new_beam()
	m.set_id(b.id)
	m.set_source_id(b.source_id)
	m.set_pattern_id(b.def.id)
	m.set_x(src.x)
	m.set_y(src.y)
	m.set_theta0(b.theta0)
	m.set_spawn_tick(_tick(b.spawn_tick + off))
	return _entry(t, src.x, src.y, b.def.length_tiles + TelegraphGeometry.beam_half_width(b))


static func _echo(e: PendingEcho, sim_tick: int, off: int) -> Variant:
	if e == null or not e.live or sim_tick >= e.fire_tick:
		return null
	var origins: Array[Vector2] = TelegraphGeometry.echo_origins(e)
	if origins.is_empty():
		return null
	if origins.size() > MAX_ECHO_ORIGINS:
		origins.resize(MAX_ECHO_ORIGINS)
	var angles: Array[float] = TelegraphGeometry.echo_angles(e)
	if angles.size() > MAX_ECHO_ANGLES:
		angles.resize(MAX_ECHO_ANGLES)
	var t = PB.Telegraph.new()
	var m = t.new_echo()
	m.set_source_id(e.source_id)
	m.set_pattern_id(e.pattern_id)
	m.set_fire_tick(_tick(e.fire_tick + off))
	var centroid := Vector2.ZERO
	for o in origins:
		m.add_origins(o.x)
		m.add_origins(o.y)
		centroid += o
	centroid /= float(origins.size())
	var radius: float = 0.0
	for o in origins:
		radius = maxf(radius, o.distance_to(centroid))
	for a in angles:
		m.add_angles(a)
	return _entry(t, centroid.x, centroid.y, radius + TelegraphGeometry.ECHO_TICK_TILES)


static func _wall(w: WallState, sim_tick: int, off: int) -> Variant:
	if w == null or w.def == null or not w.live or sim_tick >= w.emit_tick:
		return null
	var side: int = PB.TelegraphSide.NORTH if w.side == "north" \
			else PB.TelegraphSide.WEST
	var t = PB.Telegraph.new()
	var m = t.new_wall()
	m.set_emission_id(w.emission_id)
	m.set_source_id(w.source_id)
	m.set_pattern_id(w.def.id)
	m.set_spawn_tick(_tick(w.spawn_tick + off))
	m.set_emit_tick(_tick(w.emit_tick + off))
	m.set_side(side)
	m.set_gap_c(w.gap_c)
	m.set_x(w.origin_x)
	m.set_y(w.origin_y)
	var edge: Rect2 = TelegraphGeometry.wall_edge_rect(w)
	return _entry(t, edge.get_center().x, edge.get_center().y, edge.size.length() * 0.5)


static func _cell(h: HazardState, sim_tick: int, off: int) -> Variant:
	if h == null or h.shape != "cell" or not h.live:
		return null
	if not h.is_telegraph(sim_tick) and not h.is_active(sim_tick):
		return null
	var rects: Array[Rect2] = TelegraphGeometry.cell_rects(h)
	if rects.is_empty():
		return null
	var t = PB.Telegraph.new()
	var m = t.new_cell()
	m.set_id(h.id)
	m.set_spawn_tick(_tick(h.spawn_tick + off))
	m.set_telegraph_ticks(maxi(h.telegraph_ticks, 0))
	m.set_duration_ticks(maxi(h.duration_ticks, 0))
	m.set_grid_cols(h.grid_cols)
	m.set_grid_rows(h.grid_rows)
	m.set_cell_size(h.cell_size)
	m.set_x(h.origin_x)
	m.set_y(h.origin_y)
	var n: int = 0
	var bounds: Rect2 = rects[0]
	for i in range(h.cells.size()):
		if n >= MAX_CELLS:
			break
		m.add_cells(int(h.cells[i]))
		n += 1
	for r in rects:
		bounds = bounds.merge(r)
	return _entry(t, bounds.get_center().x, bounds.get_center().y, bounds.size.length() * 0.5)


static func _tether(sim: LocalSim, th: TetherState, sim_tick: int, off: int, lobby_id: Callable) -> Variant:
	if th == null or not th.is_active(sim_tick):
		return null
	var a: SimPlayerState = sim.get_player(th.a_id)
	var b: SimPlayerState = sim.get_player(th.b_id)
	if a == null or b == null or a.hp <= 0 or b.hp <= 0:
		return null
	var t = PB.Telegraph.new()
	var m = t.new_tether()
	m.set_id(th.id)
	m.set_a_id(int(lobby_id.call(th.a_id)))
	m.set_b_id(int(lobby_id.call(th.b_id)))
	m.set_spawn_tick(_tick(th.spawn_tick + off))
	m.set_duration_ticks(maxi(th.duration_ticks, 0))
	m.set_max_length(th.max_length)
	m.set_a_x(a.x)
	m.set_a_y(a.y)
	m.set_b_x(b.x)
	m.set_b_y(b.y)
	var mid := Vector2((a.x + b.x) * 0.5, (a.y + b.y) * 0.5)
	return _entry(t, mid.x, mid.y, Vector2(b.x - a.x, b.y - a.y).length() * 0.5)
