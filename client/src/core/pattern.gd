class_name PatternDef
extends RefCounted
## Closed-form bullet pattern. Mirrors server/internal/sim and data/patterns.json.

const RADIUS_S: float = 0.15
const RADIUS_M: float = 0.25
const RADIUS_L: float = 0.40

var id: String = ""
var type: String = "fan"
var count: int = 1
var spread_deg: float = 0.0
var aim: String = "aimed"
var start_angle_deg: float = 0.0
var rotate_per_fire_deg: float = 0.0
var angle_offset_cycle_deg: Array[float] = []
var skip_consecutive: int = 0
var skip_start_rng: bool = false
var skip_start: int = 0
var speed: float = 1.0
var range_tiles: float = 1.0
var size: String = "S"
var damage_key: String = ""
var trigger: String = "timer"
var interval_ticks: int = 0
var arms: int = 0
var emit_interval_ticks: int = 0
var rotate_per_emit_deg: float = 0.0
var duration_ticks: int = 0
var repeats: int = 1
var reaim: bool = false
var angle_offset_per_repeat_deg: float = 0.0
var child: PatternDef = null
var shape: String = ""
var radius: float = 0.0
var placement: String = ""
var max_targets: int = 0
var telegraph_ticks: int = 0
var tick_interval_ticks: int = 0
var slow_pct: float = 0.0
var beam_count: int = 0
var sweep_deg: float = 0.0
var sweep_ticks: int = 0
var length_tiles: float = 0.0
var beam_width: float = 0.0
var alternate_dir: bool = false
var delay_ticks: int = 0
var echo_mode: String = ""
var echo_points: Array[Vector2] = []
var from_cycle: Array[String] = []
var spacing: float = 0.0
var gap_width: float = 0.0
var gap_min: float = 0.0
var gap_max: float = 0.0
var gap_step: float = 0.0
var gap_shift_max: float = 0.0
var one_hit_per_target: bool = false
var emits: int = 0
var angles_rel_heading: Array[float] = []
var pairs: int = 0
var max_length: float = 0.0
var min_living: int = 0
var grid_cols: int = 0
var grid_rows: int = 0
var cell_size: float = 0.0
var cells_per_wave: int = 0
var exclude_cells: Array[int] = []
var max_edge_cells: int = 0
var no_repeat_prev: bool = false
var _present: Dictionary = {}


static func required_pack_fields(pattern_id: String) -> PackedStringArray:
	if pattern_id == "spore_ring":
		return PackedStringArray(["count", "aim", "angle_offset_cycle_deg", "interval_ticks"])
	return PackedStringArray()


static func lifetime_ticks(range_tiles: float, speed: float) -> int:
	if speed <= SimConstants.MOVE_EPS:
		return 1
	return int(ceil(range_tiles / speed * float(SimConstants.TICK_HZ)))


static func size_radius(size: String) -> float:
	match size:
		"M":
			return RADIUS_M
		"L":
			return RADIUS_L
		_:
			return RADIUS_S


static func from_json(d: Dictionary) -> PatternDef:
	var p := PatternDef.new()
	for k in d.keys():
		p._present[String(k)] = true
	p.id = String(d.get("id", ""))
	p.type = String(d.get("type", "fan"))
	p.count = int(d.get("count", 1))
	p.spread_deg = float(d.get("spread_deg", 0.0))
	p.aim = String(d.get("aim", "aimed"))
	p.start_angle_deg = float(d.get("start_angle_deg", 0.0))
	p.rotate_per_fire_deg = float(d.get("rotate_per_fire_deg", 0.0))
	p.speed = float(d.get("speed", 1.0))
	p.range_tiles = float(d.get("range", 1.0))
	p.size = String(d.get("size", "S"))
	p.damage_key = String(d.get("damage_key", ""))
	p.trigger = String(d.get("trigger", "timer"))
	if p._present.has("interval_ticks"):
		p.interval_ticks = int(d.get("interval_ticks", 0))
	p.arms = int(d.get("arms", 0))
	p.emit_interval_ticks = int(d.get("emit_interval_ticks", 0))
	p.rotate_per_emit_deg = float(d.get("rotate_per_emit_deg", 0.0))
	p.duration_ticks = int(d.get("duration_ticks", 0))
	p.repeats = int(d.get("repeats", 1))
	p.reaim = bool(d.get("reaim", false))
	p.angle_offset_per_repeat_deg = float(d.get("angle_offset_per_repeat_deg", 0.0))
	p.shape = String(d.get("shape", ""))
	p.radius = float(d.get("radius", 0.0))
	p.placement = String(d.get("placement", ""))
	p.max_targets = int(d.get("max_targets", 0))
	p.telegraph_ticks = int(d.get("telegraph_ticks", 0))
	p.tick_interval_ticks = int(d.get("tick_interval_ticks", 0))
	p.slow_pct = float(d.get("slow_pct", 0.0))
	var grid_raw: Variant = d.get("grid", [])
	if grid_raw is Array and (grid_raw as Array).size() >= 2:
		p.grid_cols = int(grid_raw[0])
		p.grid_rows = int(grid_raw[1])
	p.cell_size = float(d.get("cell_size", 0.0))
	p.cells_per_wave = int(d.get("cells_per_wave", 0))
	var exclude_raw: Variant = d.get("exclude_cells", [])
	if exclude_raw is Array:
		for item in exclude_raw:
			p.exclude_cells.append(int(item))
	p.max_edge_cells = int(d.get("max_edge_cells", 0))
	p.no_repeat_prev = bool(d.get("no_repeat_prev", false))
	p.beam_count = int(d.get("beams", 0))
	p.sweep_deg = float(d.get("sweep_deg", 0.0))
	p.sweep_ticks = int(d.get("sweep_ticks", 0))
	p.length_tiles = float(d.get("length", 0.0))
	p.beam_width = float(d.get("width", 0.0))
	p.alternate_dir = bool(d.get("alternate_dir", false))
	p.delay_ticks = int(d.get("delay_ticks", 0))
	p.echo_mode = String(d.get("mode", ""))
	var points_raw: Variant = d.get("points", [])
	if points_raw is Array:
		for item in points_raw:
			if item is Array and (item as Array).size() >= 2:
				p.echo_points.append(Vector2(float(item[0]), float(item[1])))
	var cycle_sides: Variant = d.get("from_cycle", [])
	if cycle_sides is Array:
		for item in cycle_sides:
			p.from_cycle.append(String(item))
	p.spacing = float(d.get("spacing", 0.0))
	p.gap_width = float(d.get("gap_width", 0.0))
	p.gap_min = float(d.get("gap_min", 0.0))
	p.gap_max = float(d.get("gap_max", 0.0))
	p.gap_step = float(d.get("gap_step", 0.0))
	p.gap_shift_max = float(d.get("gap_shift_max", 0.0))
	p.one_hit_per_target = bool(d.get("one_hit_per_target", false))
	p.emits = int(d.get("emits", 0))
	var rel_raw: Variant = d.get("angles_rel_heading_deg", [])
	if rel_raw is Array:
		for item in rel_raw:
			p.angles_rel_heading.append(float(item))
	p.pairs = int(d.get("pairs", 0))
	p.max_length = float(d.get("max_length", 0.0))
	p.min_living = int(d.get("min_living", 0))
	var child_raw: Variant = d.get("child", null)
	if child_raw is Dictionary:
		p.child = PatternDef.from_json(child_raw)
	var cycle: Variant = d.get("angle_offset_cycle_deg", [])
	if cycle is Array:
		for v in cycle:
			p.angle_offset_cycle_deg.append(float(v))
	var skip: Variant = d.get("skip", null)
	if skip is Dictionary:
		p.skip_consecutive = int(skip.get("consecutive", 0))
		var start: Variant = skip.get("start", 0)
		if start is String and String(start) == "rng":
			p.skip_start_rng = true
		else:
			p.skip_start = int(start)
	if p.count < 1:
		p.count = 1
	return p


func missing_pack_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for field in required_pack_fields(id):
		if not _present.has(field):
			out.append("%s.%s" % [id, field])
	return out


## Deterministic gap start for a ring with skip.start = rng. Matches emit().
func ring_gap_start(seed: int) -> int:
	if skip_start_rng and count > 0:
		return int(PCG32.new(seed, 1).uint32() % (count as int))
	return skip_start


func emit(seed: int, origin_x: float, origin_y: float, aim_rad: float, volley_index: int) -> Array[PatternBullet]:
	if type == "hazard" or type == "beam" or type == "wall" or type == "tether":
		return []
	if type == "echo":
		if child == null:
			return []
		var bullets: Array[PatternBullet] = child.emit(seed, origin_x, origin_y, aim_rad, volley_index)
		for b in bullets:
			if b.pattern_id == "":
				b.pattern_id = id
		return bullets
	if type == "line_drop":
		return _emit_line_drop(origin_x, origin_y, aim_rad)
	if type == "burst":
		return _emit_burst(seed, origin_x, origin_y, aim_rad, volley_index)
	var base: float = _base_angle(aim_rad, volley_index)
	if type == "ring":
		var rng: PCG32 = PCG32.new(seed, 1) if skip_start_rng else null
		return _emit_ring(rng, origin_x, origin_y, base)
	if type == "spiral":
		return _emit_spiral(origin_x, origin_y, base, volley_index)
	return _emit_fan(origin_x, origin_y, base)


## One emit of a line_drop: a bullet per relative angle, from the source's
## position, measured from its heading (`aim_rad`).
func _emit_line_drop(ox: float, oy: float, heading: float) -> Array[PatternBullet]:
	var out: Array[PatternBullet] = []
	for i in angles_rel_heading.size():
		out.append(_bullet(i, heading + deg_to_rad(angles_rel_heading[i]), ox, oy))
	return out


func _base_angle(aim_rad: float, volley_index: int) -> float:
	var angle: float = aim_rad
	if aim == "fixed":
		angle = deg_to_rad(start_angle_deg)
	angle += deg_to_rad(rotate_per_fire_deg * float(volley_index))
	var n: int = angle_offset_cycle_deg.size()
	if n > 0:
		angle += deg_to_rad(angle_offset_cycle_deg[volley_index % n])
	return angle


func _emit_fan(ox: float, oy: float, base: float) -> Array[PatternBullet]:
	var out: Array[PatternBullet] = []
	if count <= 1:
		out.append(_bullet(0, base, ox, oy))
		return out
	var spread: float = deg_to_rad(spread_deg)
	var step: float = spread / float(count - 1)
	var start: float = base - spread * 0.5
	for i in range(count):
		out.append(_bullet(i, start + float(i) * step, ox, oy))
	return out


func _emit_ring(rng: PCG32, ox: float, oy: float, base: float) -> Array[PatternBullet]:
	var start_i: int = skip_start
	if skip_start_rng and rng != null:
		start_i = int(rng.uint32() % (count as int))
	var step: float = TAU / float(count)
	var out: Array[PatternBullet] = []
	for i in range(count):
		if skip_consecutive > 0 and _in_skip(i, start_i, skip_consecutive, count):
			continue
		out.append(_bullet(i, base + float(i) * step, ox, oy))
	return out


static func _in_skip(i: int, start: int, consecutive: int, n: int) -> bool:
	for k in range(consecutive):
		if i == (start + k) % n:
			return true
	return false


func _bullet(index: int, angle: float, ox: float, oy: float) -> PatternBullet:
	var b := PatternBullet.new()
	b.index = index
	b.angle_rad = angle
	b.origin_x = ox
	b.origin_y = oy
	b.speed = speed
	b.range_tiles = range_tiles
	b.lifetime_ticks = lifetime_ticks(range_tiles, speed)
	b.radius_tiles = size_radius(size)
	b.damage_key = damage_key
	b.pattern_id = id
	return b


func _emit_spiral(ox: float, oy: float, base: float, emit_index: int) -> Array[PatternBullet]:
	var n: int = arms if arms > 0 else 1
	var step: float = TAU / float(n)
	var rot: float = deg_to_rad(rotate_per_emit_deg * float(emit_index))
	var out: Array[PatternBullet] = []
	for i in range(n):
		out.append(_bullet(i, base + float(i) * step + rot, ox, oy))
	return out


func _emit_burst(seed: int, ox: float, oy: float, aim_rad: float, repeat_index: int) -> Array[PatternBullet]:
	if child == null:
		return []
	var extra: float = deg_to_rad(angle_offset_per_repeat_deg * float(repeat_index))
	# Child volley is 0: rotation/offset for the burst lives on the parent.
	# Fixed children ignore aim_rad, so the offset is applied after emit.
	var bullets: Array[PatternBullet] = child.emit(seed, ox, oy, aim_rad + extra, 0)
	if child.aim == "fixed" and extra != 0.0:
		for b in bullets:
			b.angle_rad += extra
	return bullets
