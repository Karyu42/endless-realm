class_name TetherState
extends RefCounted
## A link between two players (dungeon-2.md §3.5). Render-safe.


var id: int = 0
var source_id: int = 0
var pattern_id: String = ""
var a_id: int = 0
var b_id: int = 0
var max_length: float = 9.0
var duration_ticks: int = 0
var tick_interval_ticks: int = 1
var damage_key: String = ""
var spawn_tick: int = 0
var live: bool = true
## Set by a client that got this tether from a host snapshot: both endpoints'
## positions on the snapshot tick. The sim never sets them.
var has_ends: bool = false
var a_x: float = 0.0
var a_y: float = 0.0
var b_x: float = 0.0
var b_y: float = 0.0
## Tick of the last pair hit, or -1 if none yet.
var last_hit_tick: int = -1


func age(tick: int) -> int:
	return tick - spawn_tick


func is_active(tick: int) -> bool:
	return live and age(tick) >= 0 and age(tick) < duration_ticks


func expired(tick: int) -> bool:
	return not live or age(tick) >= duration_ticks


## Center-to-center distance is strictly greater than max_length.
static func stretched(ax: float, ay: float, bx: float, by: float, max_length: float) -> bool:
	var dx: float = bx - ax
	var dy: float = by - ay
	return sqrt(dx * dx + dy * dy) > max_length


func can_hit(tick: int) -> bool:
	if not is_active(tick):
		return false
	if tick_interval_ticks <= 0:
		return false
	if last_hit_tick < 0:
		return true
	return tick >= last_hit_tick + tick_interval_ticks


func mark_hit(tick: int) -> void:
	last_hit_tick = tick


static func same_pair(a: int, b: int, c: int, d: int) -> bool:
	return (a == c and b == d) or (a == d and b == c)


## Pick up to pair_count distinct pairs from living ids sorted by entity id.
## Each accepted member is `uint32() % n`. With 3 or more living players,
## the previous unordered pair is dropped from the second roll when a
## candidate remains.
static func choose_pairs(
	rng: PCG32,
	living: Array[int],
	pair_count: int,
	min_living: int,
	prev: Array
) -> Array:
	var ids: Array[int] = living.duplicate()
	ids.sort()
	var out: Array = []
	if ids.size() < min_living or pair_count < 1:
		return out
	var unused: Array[int] = ids.duplicate()
	for _i in range(pair_count):
		if unused.size() < 2:
			break
		var fi: int = int(rng.uint32() % (unused.size() as int))
		var first: int = unused[fi]
		var rest: Array[int] = []
		for j in unused.size():
			if j == fi:
				continue
			rest.append(unused[j])
		var eligible: Array[int] = rest
		if ids.size() >= 3 and prev.size() > 0:
			var filtered: Array[int] = []
			for cand in rest:
				var blocked: bool = false
				for pr in prev:
					if pr is Array and (pr as Array).size() >= 2:
						if same_pair(first, cand, int(pr[0]), int(pr[1])):
							blocked = true
							break
				if not blocked:
					filtered.append(cand)
			if not filtered.is_empty():
				eligible = filtered
		var si: int = int(rng.uint32() % (eligible.size() as int))
		var second: int = eligible[si]
		out.append([first, second])
		var nxt: Array[int] = []
		for pid in unused:
			if pid != first and pid != second:
				nxt.append(pid)
		unused = nxt
	return out
