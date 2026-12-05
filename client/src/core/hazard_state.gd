class_name HazardState
extends RefCounted
## Ground pool, cell wave, or telegraph (content-v0.1 / dungeon-2 hazard patterns). Render-safe.

var id: int = 0
var x: float = 0.0
var y: float = 0.0
var radius: float = 1.5
var telegraph_ticks: int = 0
var duration_ticks: int = 0
var tick_interval_ticks: int = 1
var slow_pct: float = 0.0
var damage_key: String = ""
var source_id: int = 0
var spawn_tick: int = 0
## Targeted player id (internal; never written to the Warden log).
var target_id: int = 0
## First tick the targeted player took damage from this pool, or -1.
var first_hit_tick: int = -1
var log_active_emitted: bool = false
var log_expired_emitted: bool = false
var live: bool = true
var pattern_id: String = ""
var shape: String = "circle"
var cells: Array[int] = []
var grid_cols: int = 0
var grid_rows: int = 0
var cell_size: float = 0.0
var origin_x: float = 0.0
var origin_y: float = 0.0


func age(tick: int) -> int:
	return tick - spawn_tick


func is_telegraph(tick: int) -> bool:
	if not live:
		return false
	var a: int = age(tick)
	return a >= 0 and a < telegraph_ticks


func is_active(tick: int) -> bool:
	if not live:
		return false
	var a: int = age(tick)
	return a >= telegraph_ticks and a < telegraph_ticks + duration_ticks


## Active-period age, 0 on the first damaging tick.
func active_age(tick: int) -> int:
	return age(tick) - telegraph_ticks


func should_damage(tick: int) -> bool:
	if not is_active(tick):
		return false
	if tick_interval_ticks <= 0:
		return false
	var a: int = active_age(tick)
	return a < duration_ticks and a % tick_interval_ticks == 0


func expired(tick: int) -> bool:
	return not live or age(tick) >= telegraph_ticks + duration_ticks


func contains(px: float, py: float) -> bool:
	if shape == "cell":
		return _cell_contains(px, py)
	var dx: float = px - x
	var dy: float = py - y
	return dx * dx + dy * dy <= radius * radius


func _cell_contains(px: float, py: float) -> bool:
	for i in cells:
		if point_in_cell(px, py, int(i)):
			return true
	return false


## Half-open on interior edges so a shared boundary belongs to one cell.
## The far edges of the last row and column are inclusive.
func point_in_cell(px: float, py: float, cell: int) -> bool:
	if grid_cols < 1 or grid_rows < 1 or cell_size <= 0.0:
		return false
	var col: int = cell % grid_cols
	var row: int = int(cell / grid_cols)
	var x0: float = origin_x + float(col) * cell_size
	var y0: float = origin_y + float(row) * cell_size
	var x1: float = x0 + cell_size
	var y1: float = y0 + cell_size
	var in_x: bool = px >= x0 and (px <= x1 if col == grid_cols - 1 else px < x1)
	var in_y: bool = py >= y0 and (py <= y1 if row == grid_rows - 1 else py < y1)
	return in_x and in_y


static func is_outer_cell(cell: int, cols: int, rows: int) -> bool:
	if cols < 1 or rows < 1:
		return false
	var col: int = cell % cols
	var row: int = int(cell / cols)
	return row == 0 or row == rows - 1 or col == 0 or col == cols - 1


## Mid-side cells (exactly one of row or column is on the border).
## On a 3×3 grid these are 1, 3, 5 and 7.
static func is_edge_cell(cell: int, cols: int, rows: int) -> bool:
	if cols < 1 or rows < 1:
		return false
	var col: int = cell % cols
	var row: int = int(cell / cols)
	var on_c: bool = col == 0 or col == cols - 1
	var on_r: bool = row == 0 or row == rows - 1
	return on_c != on_r


## Official cell-choice rule (dungeon-2.md §3.4). `bounded(len)` is uint32() % n.
static func choose_cells(
		rng: PCG32,
		cols: int,
		rows: int,
		cells_per_wave: int,
		exclude: Array,
		max_edge_cells: int,
		prev: Array,
		no_repeat_prev: bool
	) -> Array[int]:
	var excluded: Dictionary = {}
	for v in exclude:
		excluded[int(v)] = true
	if no_repeat_prev:
		for v in prev:
			excluded[int(v)] = true
	var eligible: Array[int] = []
	for i in range(cols * rows):
		if not is_outer_cell(i, cols, rows):
			continue
		if excluded.has(i):
			continue
		eligible.append(i)
	var chosen: Array[int] = []
	var edges: int = 0
	for _k in range(cells_per_wave):
		if eligible.is_empty():
			break
		while true:
			var idx: int = rng.bounded(eligible.size())
			var cell: int = eligible[idx]
			if is_edge_cell(cell, cols, rows) and edges >= max_edge_cells:
				continue
			eligible.remove_at(idx)
			chosen.append(cell)
			if is_edge_cell(cell, cols, rows):
				edges += 1
			break
	return chosen
