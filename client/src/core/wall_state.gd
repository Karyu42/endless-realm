class_name WallState
extends RefCounted
## A telegraphed wall of bullets with a moving gap (dungeon-2.md §3.3).

const ROW_START: float = 0.25
const ROW_COUNT: int = 54

var source_id: int = 0
var def: PatternDef = null
var spawn_tick: int = 0
var emit_tick: int = 0
var k: int = 0
var side: String = "north"
var gap_c: float = 0.0
var emission_id: int = 0
var origin_x: float = 0.0
var origin_y: float = 0.0
var live: bool = true


static func roll_max(gap_min: float, gap_max: float, gap_step: float) -> int:
	if gap_step <= 0.0:
		return 0
	return int(round((gap_max - gap_min) / gap_step))


static func gap_from_r(gap_min: float, gap_step: float, r: int) -> float:
	return gap_min + gap_step * float(r)


static func roll_r(rng: PCG32, gap_min: float, gap_max: float, gap_step: float) -> int:
	var hi: int = roll_max(gap_min, gap_max, gap_step)
	if hi <= 0:
		return 0
	return int(rng.uint32() % (hi + 1))


static func apply_shift(rolled: float, prev: float, shift_max: float, has_prev: bool) -> float:
	if not has_prev:
		return rolled
	var delta: float = rolled - prev
	if abs(delta) > shift_max:
		return prev + signf(delta) * shift_max
	return rolled


static func in_gap(position: float, gap_c: float, gap_width: float) -> bool:
	return abs(position - gap_c) < gap_width * 0.5


static func row_positions(start: float, spacing: float, count: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count)
	for i in range(count):
		out[i] = start + spacing * float(i)
	return out


static func side_for_k(from_cycle: Array[String], k: int) -> String:
	if from_cycle.is_empty():
		return ""
	return from_cycle[k % from_cycle.size()]
