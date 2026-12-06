class_name TelegraphGeometry
extends RefCounted
## Pure geometry for the Orrery telegraphs (dungeon-2.md §3). Everything is in
## tile units and derived from the shared sim state (BeamState, WallState,
## HazardState, PendingEcho) and the snapshot tick. No sim rules live here: the
## angle, timeline and cell numbering come from the same helpers the sim uses.

## Angular step of the wedge's arc, in degrees.
const ARC_STEP_DEG: float = 6.0
## Length of the heading ticks drawn at an echo origin, in tiles.
const ECHO_TICK_TILES: float = 1.4


## Unit vector for an angle in radians (clockwise-positive, y down).
static func dir(angle: float) -> Vector2:
	return Vector2(cos(angle), sin(angle))


static func beam_count(b: BeamState) -> int:
	if b == null or b.def == null:
		return 0
	return b.def.beam_count if b.def.beam_count > 0 else 1


static func beam_angle(b: BeamState, i: int, k: int) -> float:
	return BeamState.angle_rad(
		b.theta0, i, beam_count(b), b.def.sweep_deg, b.def.sweep_ticks, k, b.def.alternate_dir
	)


## Half of the hit width in tiles: the line's half width plus the player radius pad.
static func beam_half_width(b: BeamState) -> float:
	return b.def.beam_width * 0.5 + BeamState.HIT_PAD


## The area beam i will cross over its whole sweep, widened by the hit pad so a
## player outside the polygon cannot be hit by that beam. A fixed beam
## (sweep 0) gives its line as a rectangle. Order: start edge, arc, end edge.
static func beam_wedge(b: BeamState, i: int, ox: float, oy: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if b == null or b.def == null:
		return out
	var origin := Vector2(ox, oy)
	var length: float = b.def.length_tiles
	var hw: float = beam_half_width(b)
	var a0: float = beam_angle(b, i, 0)
	var a1: float = beam_angle(b, i, b.def.sweep_ticks)
	# The turn direction is the sign of the actual sweep (clockwise is positive).
	var d: float = 1.0 if a1 >= a0 else -1.0
	var n_start: Vector2 = dir(a0 - d * PI * 0.5)
	var n_end: Vector2 = dir(a1 + d * PI * 0.5)
	# The hit test is a capsule (distance to the segment), so the wedge reaches
	# `hw` past the end of the line too.
	var reach: float = length + hw
	out.append(origin + n_start * hw)
	out.append(origin + dir(a0) * reach + n_start * hw)
	var span: float = a1 - a0
	var steps: int = int(ceil(absf(rad_to_deg(span)) / ARC_STEP_DEG))
	for s in range(1, steps):
		var a: float = a0 + span * float(s) / float(steps)
		out.append(origin + dir(a) * reach)
	out.append(origin + dir(a1) * reach + n_end * hw)
	out.append(origin + n_end * hw)
	return out


## The line of beam i on this tick as [start, end], or empty when the beam is
## not active. The same angle as the sim's hit test (k is the active index).
static func beam_segment(b: BeamState, i: int, tick: int, ox: float, oy: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if b == null or b.def == null or not b.is_active(tick):
		return out
	var angle: float = beam_angle(b, i, b.active_k(tick))
	var origin := Vector2(ox, oy)
	out.append(origin)
	out.append(origin + dir(angle) * b.def.length_tiles)
	return out


## The line of beam i as it will start, shown faintly during the telegraph.
static func beam_start_line(b: BeamState, i: int, ox: float, oy: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if b == null or b.def == null:
		return out
	var origin := Vector2(ox, oy)
	out.append(origin)
	out.append(origin + dir(beam_angle(b, i, 0)) * b.def.length_tiles)
	return out


## One Rect2 (tiles) per cell of a cell hazard, from the sim's own numbering:
## cell = cols * row + col, laid out from the top-left of the arena.
static func cell_rects(h: HazardState) -> Array[Rect2]:
	var out: Array[Rect2] = []
	if h == null or h.grid_cols < 1 or h.grid_rows < 1 or h.cell_size <= 0.0:
		return out
	for c in h.cells:
		var cell: int = int(c)
		var col: int = cell % h.grid_cols
		var row: int = int(cell / h.grid_cols)
		out.append(Rect2(
			h.origin_x + float(col) * h.cell_size,
			h.origin_y + float(row) * h.cell_size,
			h.cell_size,
			h.cell_size
		))
	return out


## Length of a wall row in tiles (54 bullets at 0.5 spacing = 27).
static func wall_row_length(w: WallState) -> float:
	if w == null or w.def == null:
		return 0.0
	return float(WallState.ROW_COUNT) * w.def.spacing


## The strip along the edge a wall will come from, one tile deep.
static func wall_edge_rect(w: WallState) -> Rect2:
	var length: float = wall_row_length(w)
	if w.side == "north":
		return Rect2(w.origin_x, w.origin_y, length, 1.0)
	return Rect2(w.origin_x, w.origin_y, 1.0, length)


## The gap on that edge: the same span the sim leaves out of the row.
static func wall_gap_rect(w: WallState) -> Rect2:
	var lo: float = w.gap_c - w.def.gap_width * 0.5
	if w.side == "north":
		return Rect2(w.origin_x + lo, w.origin_y, w.def.gap_width, 1.0)
	return Rect2(w.origin_x, w.origin_y + lo, 1.0, w.def.gap_width)


## Where a pending echo will fire from (one point for mirror_point, several for points).
static func echo_origins(e: PendingEcho) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if e == null:
		return out
	if e.mode == PendingEcho.MODE_WIRE:
		out.append_array(e.wire_origins)
		return out
	if e.mode == "points" and e.def != null:
		for pt in e.def.echo_points:
			out.append(e.center + pt)
	else:
		out.append(e.mirror_origin())
	return out


## Headings of the echoed shot (mirror_point flips every angle by 180 degrees).
static func echo_angles(e: PendingEcho) -> Array[float]:
	var out: Array[float] = []
	if e == null:
		return out
	if e.mode == PendingEcho.MODE_WIRE:
		out.append_array(e.wire_angles)
		return out
	var flip: float = 0.0 if e.mode == "points" else PI
	for a in e.angles:
		out.append(a + flip)
	return out
