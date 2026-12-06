class_name BeamState
extends RefCounted
## Telegraphed line that damages while it is active (dungeon-2.md §3.1).
## Render-safe; the origin is the source's position on each tick.

const HIT_PAD: float = 0.30

var id: int = 0
var source_id: int = 0
var def: PatternDef = null
var spawn_tick: int = 0
## Aim locked on the spawn tick. Never re-aimed.
var theta0: float = 0.0
var live: bool = true
## Set by a client that got this beam from a host snapshot: the source's
## position on the snapshot tick, which the snapshot carries because the source
## itself may be out of range. The sim never sets it.
var has_origin: bool = false
var origin_x: float = 0.0
var origin_y: float = 0.0
## beam_index -> target_id -> last hit tick
var last_hit_tick: Dictionary = {}


func telegraph_end_tick() -> int:
	if def == null:
		return spawn_tick
	return spawn_tick + def.telegraph_ticks


func is_telegraph(tick: int) -> bool:
	return live and tick >= spawn_tick and tick < telegraph_end_tick()


func is_active(tick: int) -> bool:
	if def == null or not live:
		return false
	var start: int = telegraph_end_tick()
	return tick >= start and tick < start + def.sweep_ticks


## Active-period index k, 0 on the first damaging tick.
func active_k(tick: int) -> int:
	return tick - telegraph_end_tick()


func expired(tick: int) -> bool:
	if not live or def == null:
		return true
	return tick >= telegraph_end_tick() + def.sweep_ticks


## θ_i(k) = θ0 + i × 360/beams + dir_i × sweep_deg × k / sweep_ticks.
## Clockwise is positive, which matches Godot's y-down radians.
static func angle_rad(
	theta0: float,
	beam_i: int,
	beam_count: int,
	sweep_deg: float,
	sweep_ticks: int,
	k: int,
	alternate_dir: bool
) -> float:
	var n: int = beam_count if beam_count > 0 else 1
	var dir: float = 1.0
	if alternate_dir and (beam_i % 2) == 1:
		dir = -1.0
	var spacing: float = TAU * float(beam_i) / float(n)
	var sweep: float = 0.0
	if sweep_ticks > 0:
		sweep = deg_to_rad(sweep_deg) * float(k) / float(sweep_ticks)
	return theta0 + spacing + dir * sweep


static func dist_point_to_segment(
	px: float, py: float, ax: float, ay: float, bx: float, by: float
) -> float:
	var abx: float = bx - ax
	var aby: float = by - ay
	var apx: float = px - ax
	var apy: float = py - ay
	var ab2: float = abx * abx + aby * aby
	var t: float = 0.0
	if ab2 > 0.0:
		t = clampf((apx * abx + apy * aby) / ab2, 0.0, 1.0)
	var dx: float = px - (ax + abx * t)
	var dy: float = py - (ay + aby * t)
	return sqrt(dx * dx + dy * dy)


## A target's center is hit when its distance to the segment is at most width/2 + 0.30.
static func hits_target(
	ox: float,
	oy: float,
	angle: float,
	length_tiles: float,
	beam_width: float,
	px: float,
	py: float
) -> bool:
	var ex: float = ox + cos(angle) * length_tiles
	var ey: float = oy + sin(angle) * length_tiles
	var limit: float = beam_width * 0.5 + HIT_PAD
	return dist_point_to_segment(px, py, ox, oy, ex, ey) <= limit


func can_hit(beam_i: int, target_id: int, tick: int) -> bool:
	if def == null:
		return false
	var interval: int = def.tick_interval_ticks
	if interval <= 0:
		return false
	var by_target: Variant = last_hit_tick.get(beam_i, null)
	if not (by_target is Dictionary):
		return true
	if not (by_target as Dictionary).has(target_id):
		return true
	return tick >= int((by_target as Dictionary)[target_id]) + interval


func mark_hit(beam_i: int, target_id: int, tick: int) -> void:
	if not last_hit_tick.has(beam_i):
		last_hit_tick[beam_i] = {}
	var by_target: Dictionary = last_hit_tick[beam_i]
	by_target[target_id] = tick


## True when a point is outside every active segment of this sweep, including the hit pad.
func point_outside_wedge(ox: float, oy: float, px: float, py: float) -> bool:
	if def == null:
		return true
	var n: int = def.beam_count if def.beam_count > 0 else 1
	var ticks: int = def.sweep_ticks
	for k in range(ticks):
		for i in range(n):
			var ang: float = angle_rad(
				theta0, i, n, def.sweep_deg, ticks, k, def.alternate_dir
			)
			if hits_target(ox, oy, ang, def.length_tiles, def.beam_width, px, py):
				return false
	return true
