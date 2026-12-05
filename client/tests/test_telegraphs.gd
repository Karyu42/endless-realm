extends GutTest
## Orrery telegraphs (GE-8): the layer creates and frees marks with the sim
## state, and the drawn geometry matches the sim's own geometry. Headless:
## marks hold plain shape data, so no rendering is needed.


const ORIGIN := Vector2(13.5, 13.5)


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pattern(id: String) -> PatternDef:
	var def: PatternDef = _catalog().pattern(id)
	assert_not_null(def, id)
	return def


func _arena_def() -> DungeonDef:
	return DungeonDef.from_json({
		"id": "telegraph_arena",
		"name": "Telegraph Arena",
		"base_level": 20,
		"grants_persistent": false,
		"rooms": [
			{"id": "arena", "name": "Arena", "origin": [0.0, 0.0], "size": [27.0, 27.0], "arrival": [13.5, 13.5]},
		],
		"corridors": [],
	})


## A sim with one rooted source in the middle of a 27-tile arena and one
## player far from it (so nothing fires on its own).
func _sim() -> Dictionary:
	var sim := LocalSim.new(SimConfig.new(), 2.0, 2.0, _catalog())
	sim.set_lobby_settings(LobbySettings.new())
	var pid: int = sim.player_ids()[0]
	sim.configure_dungeon(_arena_def(), 42, 100, 20, 20, pid, 20, false)
	var p := sim.get_player(pid)
	p.x = 2.0
	p.y = 2.0
	p.prev_x = 2.0
	p.prev_y = 2.0
	p.hp = 1000000
	var def := EnemyDef.from_json({
		"id": "telegraph_source",
		"name": "Telegraph Source",
		"rank": "normal",
		"base": {"hp": 150, "ward": 6, "contact": 0, "damage": {}},
		"move_speed": 0,
		"radius": 0.45,
		"aggro_radius": 1,
		"ai": {"type": "rooted", "pattern": "regent_sweep", "fire_interval_ticks": 100000},
	})
	var eid: int = sim.spawn_enemy_from_def(def, ORIGIN.x, ORIGIN.y, 20)
	return {"sim": sim, "src": sim.get_enemy(eid)}


func _layer() -> TelegraphLayer:
	var layer := TelegraphLayer.new()
	add_child_autofree(layer)
	return layer


func _fire(ctx: Dictionary, id: String, aim: float = 0.0) -> void:
	var sim: LocalSim = ctx.sim
	sim._fire_pattern(ctx.src, _pattern(id), sim.tick(), aim, 0)


func _count(shapes: Array[Dictionary], kind: String) -> int:
	var n := 0
	for s in shapes:
		if String(s["t"]) == kind:
			n += 1
	return n


# --- layer lifecycle ---------------------------------------------------------------

func test_empty_snapshot_and_null_make_no_marks() -> void:
	var ctx := _sim()
	var layer := _layer()
	layer.sync(ctx.sim.snapshot())
	assert_eq(layer.mark_count(), 0)
	layer.sync(null)
	assert_eq(layer.mark_count(), 0)
	assert_eq(layer.get_child_count(), 0)


func test_marks_are_reused_for_the_same_state_and_freed_with_it() -> void:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var layer := _layer()
	_fire(ctx, "regent_sweep")
	layer.sync(sim.snapshot())
	assert_eq(layer.mark_count(), 1)
	var first: TelegraphMark = layer.marks_of_kind(TelegraphLayer.KIND_BEAM)[0]
	sim.step()
	layer.sync(sim.snapshot())
	assert_eq(layer.mark_count(), 1)
	assert_same(layer.marks_of_kind(TelegraphLayer.KIND_BEAM)[0], first, "same node for the same beam")
	assert_eq(layer.get_child_count(), 1)
	layer.sync(null)
	assert_eq(layer.mark_count(), 0)
	assert_eq(layer.get_child_count(), 0, "the node leaves the tree")
	assert_true(first.is_queued_for_deletion(), "and is freed")


func test_snapshot_copy_keeps_beams_walls_and_echoes() -> void:
	var ctx := _sim()
	_fire(ctx, "regent_sweep")
	_fire(ctx, "regent_walls")
	_fire(ctx, "cantor_echo")
	var snap: WorldSnapshot = ctx.sim.snapshot()
	var copy := snap.duplicate_snapshot()
	assert_eq(copy.beams.size(), 1)
	assert_eq(copy.walls.size(), 1)
	assert_eq(copy.echoes.size(), 1)


func test_eel_lane_hook_draws_nothing_yet() -> void:
	var ctx := _sim()
	var layer := _layer()
	_fire(ctx, "regent_sweep")
	layer.sync(ctx.sim.snapshot())
	assert_eq(layer.marks_of_kind(TelegraphLayer.KIND_LANE).size(), 0)


func test_arena_script_still_loads() -> void:
	var script: GDScript = load("res://src/render/arena.gd")
	assert_not_null(script)
	assert_true(script.can_instantiate())


# --- beam ----------------------------------------------------------------------------

func test_beam_telegraph_then_active_line_then_gone() -> void:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var layer := _layer()
	var def := _pattern("regent_sweep")
	_fire(ctx, "regent_sweep")
	var beam: BeamState = sim.live_beams()[0]
	var telegraph_ticks := 0
	var active_ticks := 0
	for _i in range(def.telegraph_ticks + def.sweep_ticks + 5):
		var snap: WorldSnapshot = sim.snapshot()
		layer.sync(snap)
		var marks := layer.marks_of_kind(TelegraphLayer.KIND_BEAM)
		if beam.is_telegraph(snap.tick):
			telegraph_ticks += 1
			assert_eq(marks.size(), 1)
			assert_eq(_count(marks[0].shapes, "poly"), 2, "one wedge per beam")
			assert_eq(_count(marks[0].shapes, "line"), 2, "a faint start line per beam")
			assert_eq(marks[0].shapes[0]["edge"], TelegraphLayer.BEAM_WEDGE_EDGE)
		elif beam.is_active(snap.tick):
			active_ticks += 1
			assert_eq(marks.size(), 1)
			assert_eq(_count(marks[0].shapes, "line"), 4, "glow and core per beam")
		else:
			assert_eq(marks.size(), 0, "no mark outside the telegraph and the sweep (tick %d)" % snap.tick)
		sim.step()
	assert_eq(telegraph_ticks, def.telegraph_ticks)
	assert_eq(active_ticks, def.sweep_ticks)


func test_active_beam_line_is_drawn_on_the_sim_angle_from_the_sources_position() -> void:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var layer := _layer()
	var def := _pattern("regent_sweep")
	_fire(ctx, "regent_sweep", 0.3)
	var beam: BeamState = sim.live_beams()[0]
	for _i in range(def.telegraph_ticks + 17):
		sim.step()
	var snap: WorldSnapshot = sim.snapshot()
	assert_true(beam.is_active(snap.tick))
	var k: int = beam.active_k(snap.tick)
	assert_eq(k, 17)
	layer.sync(snap)
	var shapes: Array[Dictionary] = layer.marks_of_kind(TelegraphLayer.KIND_BEAM)[0].shapes
	var lines: Array[Dictionary] = []
	for s in shapes:
		if String(s["t"]) == "line" and float(s["w"]) > 2.0 and s["color"] == TelegraphLayer.BEAM_CORE:
			lines.append(s)
	assert_eq(lines.size(), 2)
	for i in range(2):
		var angle: float = BeamState.angle_rad(beam.theta0, i, 2, def.sweep_deg, def.sweep_ticks, k, def.alternate_dir)
		var want: Vector2 = (ORIGIN + Vector2(cos(angle), sin(angle)) * def.length_tiles) * SimConstants.TILE_PX
		assert_true((lines[i]["a"] as Vector2).is_equal_approx(ORIGIN * SimConstants.TILE_PX), "starts at the source")
		assert_true((lines[i]["b"] as Vector2).is_equal_approx(want), "beam %d ends on the sim angle" % i)


func test_beam_follows_a_moving_source() -> void:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var layer := _layer()
	var def := _pattern("regent_sweep")
	_fire(ctx, "regent_sweep")
	for _i in range(def.telegraph_ticks + 2):
		sim.step()
	ctx.src.x += 3.0
	var snap: WorldSnapshot = sim.snapshot()
	layer.sync(snap)
	var shapes: Array[Dictionary] = layer.marks_of_kind(TelegraphLayer.KIND_BEAM)[0].shapes
	for s in shapes:
		if String(s["t"]) == "line":
			assert_true((s["a"] as Vector2).is_equal_approx(Vector2(ORIGIN.x + 3.0, ORIGIN.y) * SimConstants.TILE_PX))
			break


func test_wedge_covers_everything_the_sim_can_hit() -> void:
	var ctx := _sim()
	var def := _pattern("regent_sweep")
	_fire(ctx, "regent_sweep", 0.7)
	var beam: BeamState = ctx.sim.live_beams()[0]
	var wedges: Array[PackedVector2Array] = []
	for i in range(def.beam_count):
		wedges.append(TelegraphGeometry.beam_wedge(beam, i, ORIGIN.x, ORIGIN.y))
	var hits := 0
	for gx in range(-20, 21):
		for gy in range(-20, 21):
			var p := ORIGIN + Vector2(float(gx), float(gy)) * 0.5
			# Shrink the hit width a little so boundary points are not ambiguous.
			if beam.point_outside_wedge(ORIGIN.x, ORIGIN.y, p.x, p.y):
				continue
			var strict := false
			for k in range(def.sweep_ticks):
				for i in range(def.beam_count):
					var a: float = BeamState.angle_rad(beam.theta0, i, def.beam_count, def.sweep_deg, def.sweep_ticks, k, def.alternate_dir)
					if BeamState.hits_target(ORIGIN.x, ORIGIN.y, a, def.length_tiles, def.beam_width - 0.04, p.x, p.y):
						strict = true
			if not strict:
				continue
			hits += 1
			var inside := false
			for w in wedges:
				if Geometry2D.is_point_in_polygon(p, w):
					inside = true
			assert_true(inside, "hit point %s is inside a drawn wedge" % str(p))
	assert_gt(hits, 100, "the sweep crosses a real area")
	# The hit test is a capsule, so the rounded tip past `length` is covered too.
	var hw: float = def.beam_width * 0.5 + BeamState.HIT_PAD
	for k in [0, 10, 25, 49]:
		for i in range(def.beam_count):
			var a: float = BeamState.angle_rad(beam.theta0, i, def.beam_count, def.sweep_deg, def.sweep_ticks, k, def.alternate_dir)
			var tip := ORIGIN + Vector2(cos(a), sin(a)) * (def.length_tiles + hw * 0.9)
			assert_true(BeamState.hits_target(ORIGIN.x, ORIGIN.y, a, def.length_tiles, def.beam_width, tip.x, tip.y))
			assert_true(Geometry2D.is_point_in_polygon(tip, wedges[i]) or Geometry2D.is_point_in_polygon(tip, wedges[1 - i]), "tip k=%d beam %d" % [k, i])


func test_fixed_beam_wedge_is_its_line_as_a_rectangle() -> void:
	var ctx := _sim()
	_fire(ctx, "sentry_beam", 0.0)
	var beam: BeamState = ctx.sim.live_beams()[0]
	var poly := TelegraphGeometry.beam_wedge(beam, 0, ORIGIN.x, ORIGIN.y)
	var def := _pattern("sentry_beam")
	var hw: float = def.beam_width * 0.5 + BeamState.HIT_PAD
	assert_true(Geometry2D.is_point_in_polygon(ORIGIN + Vector2(def.length_tiles * 0.5, hw * 0.9), poly))
	assert_false(Geometry2D.is_point_in_polygon(ORIGIN + Vector2(def.length_tiles * 0.5, hw * 1.2), poly))
	assert_false(Geometry2D.is_point_in_polygon(ORIGIN + Vector2(-1.0, 0.0), poly))


# --- wall ------------------------------------------------------------------------------

func test_wall_gap_marker_matches_the_bullets_the_sim_emits_and_lasts_the_telegraph() -> void:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var layer := _layer()
	var def := _pattern("regent_walls")
	_fire(ctx, "regent_walls")
	var wall: WallState = sim.live_pending_walls()[0]
	var gap: Rect2 = TelegraphGeometry.wall_gap_rect(wall)
	assert_eq(wall.side, "north")
	var shown := 0
	for _i in range(def.telegraph_ticks + 3):
		layer.sync(sim.snapshot())
		var marks := layer.marks_of_kind(TelegraphLayer.KIND_WALL)
		if sim.tick() < wall.emit_tick:
			shown += 1
			assert_eq(marks.size(), 1)
		else:
			assert_eq(marks.size(), 0, "gone once the bullets are emitted")
		sim.step()
	assert_eq(shown, def.telegraph_ticks)
	# Every row position is either inside the lit gap and not emitted, or outside it and emitted.
	var emitted: Dictionary = {}
	for b in sim.snapshot().pattern_bullets:
		if b.pattern_id == "regent_walls":
			emitted[b.index] = b
	assert_eq(emitted.size(), 48)
	var positions := WallState.row_positions(WallState.ROW_START, def.spacing, WallState.ROW_COUNT)
	var removed := 0
	for i in range(positions.size()):
		var x: float = wall.origin_x + positions[i]
		var in_gap: bool = x > gap.position.x and x < gap.end.x
		assert_eq(emitted.has(i), not in_gap, "position %d" % i)
		if in_gap:
			removed += 1
	assert_eq(removed, 6)


func test_wall_marker_geometry_for_each_side() -> void:
	var ctx := _sim()
	_fire(ctx, "regent_walls")
	var north: WallState = ctx.sim.live_pending_walls()[0]
	var edge := TelegraphGeometry.wall_edge_rect(north)
	assert_eq(edge.size, Vector2(27.0, 1.0))
	assert_eq(edge.position, Vector2(north.origin_x, north.origin_y))
	var gap := TelegraphGeometry.wall_gap_rect(north)
	assert_almost_eq(gap.size.x, 3.0, 1e-6)
	assert_almost_eq(gap.get_center().x, north.origin_x + north.gap_c, 1e-6)
	var west := WallState.new()
	west.def = north.def
	west.side = "west"
	west.gap_c = 10.0
	var wedge := TelegraphGeometry.wall_gap_rect(west)
	assert_eq(wedge.size, Vector2(1.0, 3.0))
	assert_almost_eq(wedge.get_center().y, 10.0, 1e-6)
	assert_eq(TelegraphGeometry.wall_edge_rect(west).size, Vector2(1.0, 27.0))


# --- cell hazards ------------------------------------------------------------------------

func test_cell_marks_cover_exactly_the_sims_flooded_cells_warned_then_active() -> void:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var layer := _layer()
	var def := _pattern("regent_tide")
	_fire(ctx, "regent_tide")
	var h: HazardState = sim.snapshot().hazards[0]
	assert_eq(h.shape, "cell")
	assert_eq(h.cells.size(), 3)
	var warned := 0
	var active := 0
	for _i in range(def.telegraph_ticks + def.duration_ticks + 4):
		var snap: WorldSnapshot = sim.snapshot()
		layer.sync(snap)
		var marks := layer.marks_of_kind(TelegraphLayer.KIND_CELL)
		if h.is_telegraph(snap.tick):
			warned += 1
			assert_eq(marks.size(), 1)
			assert_eq(marks[0].shapes.size(), 3)
			assert_eq(marks[0].shapes[0]["edge"], TelegraphLayer.CELL_WARN_EDGE)
		elif h.is_active(snap.tick):
			active += 1
			assert_eq(marks.size(), 1)
			assert_eq(marks[0].shapes[0]["edge"], TelegraphLayer.CELL_ACTIVE_EDGE)
			assert_eq(marks[0].shapes[0]["fill"], TelegraphLayer.CELL_ACTIVE_FILL)
		else:
			assert_eq(marks.size(), 0)
		sim.step()
	assert_eq(warned, def.telegraph_ticks)
	assert_eq(active, def.duration_ticks)


func test_cell_rects_match_the_sims_cell_membership() -> void:
	var ctx := _sim()
	_fire(ctx, "regent_tide")
	var h: HazardState = ctx.sim.snapshot().hazards[0]
	var rects := TelegraphGeometry.cell_rects(h)
	assert_eq(rects.size(), h.cells.size())
	for idx in range(rects.size()):
		var r: Rect2 = rects[idx]
		var cell: int = h.cells[idx]
		assert_eq(r.size, Vector2(h.cell_size, h.cell_size))
		assert_eq(r.position, Vector2(h.origin_x + float(cell % 3) * h.cell_size, h.origin_y + float(cell / 3) * h.cell_size))
		for corner in [Vector2(0.01, 0.01), Vector2(0.99, 0.01), Vector2(0.01, 0.99), Vector2(0.99, 0.99), Vector2(0.5, 0.5)]:
			var p: Vector2 = r.position + corner * h.cell_size
			assert_true(h.contains(p.x, p.y), "inside cell %d" % cell)
	# Every other cell's center is dry.
	for cell in range(9):
		if h.cells.has(cell):
			continue
		var c := Vector2(h.origin_x + (float(cell % 3) + 0.5) * h.cell_size, h.origin_y + (float(cell / 3) + 0.5) * h.cell_size)
		assert_false(h.contains(c.x, c.y), "cell %d is not flooded" % cell)


func test_cell_marks_are_drawn_in_pixels_over_the_sims_rects() -> void:
	var ctx := _sim()
	var layer := _layer()
	_fire(ctx, "regent_tide")
	var snap: WorldSnapshot = ctx.sim.snapshot()
	layer.sync(snap)
	var h: HazardState = snap.hazards[0]
	var rects := TelegraphGeometry.cell_rects(h)
	var shapes: Array[Dictionary] = layer.marks_of_kind(TelegraphLayer.KIND_CELL)[0].shapes
	for i in range(rects.size()):
		var pts: PackedVector2Array = shapes[i]["pts"]
		assert_eq(pts[0], rects[i].position * SimConstants.TILE_PX)
		assert_eq(pts[2], rects[i].end * SimConstants.TILE_PX)


# --- echo ------------------------------------------------------------------------------------

func test_echo_marker_sits_at_the_mirror_point_until_the_echo_fires() -> void:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var layer := _layer()
	var def := _pattern("cantor_echo")
	# Move the source off-center so the mirror point is not the source.
	ctx.src.x = 8.0
	ctx.src.y = 10.0
	_fire(ctx, "cantor_echo", 0.4)
	var echo: PendingEcho = sim.snapshot().echoes[0]
	var want: Vector2 = echo.mirror_origin()
	assert_almost_eq(want.x, 19.0, 1e-6)
	assert_almost_eq(want.y, 17.0, 1e-6)
	var shown := 0
	for _i in range(def.delay_ticks + 3):
		var snap: WorldSnapshot = sim.snapshot()
		layer.sync(snap)
		var marks := layer.marks_of_kind(TelegraphLayer.KIND_ECHO)
		if snap.tick < echo.fire_tick:
			shown += 1
			assert_eq(marks.size(), 1)
			var ring: Dictionary = marks[0].shapes[0]
			assert_eq(String(ring["t"]), "circle")
			assert_eq(ring["c"], want * SimConstants.TILE_PX)
			# One heading tick per echoed angle, flipped by 180 degrees.
			var tick_line: Dictionary = marks[0].shapes[1]
			var expect_dir := Vector2(cos(0.4 + PI), sin(0.4 + PI))
			var got_dir: Vector2 = ((tick_line["b"] as Vector2) - (tick_line["a"] as Vector2)).normalized()
			assert_true(got_dir.is_equal_approx(expect_dir))
		else:
			assert_eq(marks.size(), 0)
		sim.step()
	assert_eq(shown, def.delay_ticks)


# --- tether ---------------------------------------------------------------------------

func _tether_ctx(bx: float) -> Dictionary:
	var ctx := _sim()
	var sim: LocalSim = ctx.sim
	var a: int = sim.player_ids()[0]
	var b: int = sim.alloc_player_id()
	assert_true(sim.add_player(b, {"x": bx, "y": 13.5}))
	sim._apply_pending_roster()
	for pid in [a, b]:
		var p := sim.get_player(pid)
		p.hp = 1000000
		p.prev_x = p.x
		p.prev_y = p.y
	var pa := sim.get_player(a)
	pa.x = 13.5
	pa.y = 13.5
	pa.prev_x = pa.x
	pa.prev_y = pa.y
	var pb := sim.get_player(b)
	pb.x = bx
	pb.prev_x = bx
	var t := TetherState.new()
	t.id = 1
	t.source_id = ctx.src.id
	t.a_id = a
	t.b_id = b
	t.max_length = 9.0
	t.duration_ticks = 100
	t.tick_interval_ticks = 1000
	t.spawn_tick = sim.tick()
	sim._tethers.append(t)
	ctx["a"] = a
	ctx["b"] = b
	ctx["t"] = t
	return ctx


func test_tether_line_joins_the_pair_and_follows_them() -> void:
	var ctx := _tether_ctx(18.0)
	var layer := _layer()
	var sim: LocalSim = ctx.sim
	layer.sync(sim.snapshot())
	assert_eq(layer.marks_of_kind(TelegraphLayer.KIND_TETHER).size(), 1)
	var mark: TelegraphMark = layer.mark(TelegraphLayer.tether_key(ctx.t.id))
	assert_not_null(mark)
	var line: Dictionary = {}
	for s in mark.shapes:
		if String(s["t"]) == "line":
			line = s
	assert_eq(line["a"], Vector2(13.5, 13.5) * SimConstants.TILE_PX)
	assert_eq(line["b"], Vector2(18.0, 13.5) * SimConstants.TILE_PX)
	sim.get_player(ctx.b).y = 16.0
	layer.sync(sim.snapshot())
	mark = layer.mark(TelegraphLayer.tether_key(ctx.t.id))
	for s in mark.shapes:
		if String(s["t"]) == "line":
			assert_eq(s["b"], Vector2(18.0, 16.0) * SimConstants.TILE_PX)


func test_tether_line_changes_colour_only_past_max_length() -> void:
	var ctx := _tether_ctx(13.5 + 9.0)
	var layer := _layer()
	var sim: LocalSim = ctx.sim
	layer.sync(sim.snapshot())
	var key: String = TelegraphLayer.tether_key(ctx.t.id)
	assert_eq(layer.mark(key).shapes[0]["color"], TelegraphLayer.TETHER_SLACK, "exactly 9.0 is not stretched")
	sim.get_player(ctx.b).x = 13.5 + 9.01
	layer.sync(sim.snapshot())
	assert_eq(layer.mark(key).shapes[0]["color"], TelegraphLayer.TETHER_STRETCHED)


func test_tether_mark_is_freed_when_the_link_ends() -> void:
	var ctx := _tether_ctx(18.0)
	var layer := _layer()
	var sim: LocalSim = ctx.sim
	layer.sync(sim.snapshot())
	assert_eq(layer.mark_count(), 1)
	ctx.t.live = false
	layer.sync(sim.snapshot())
	assert_eq(layer.mark_count(), 0)
	ctx.t.live = true
	ctx.t.duration_ticks = 0
	layer.sync(sim.snapshot())
	assert_eq(layer.mark_count(), 0, "an expired link draws nothing")


func test_tether_mark_is_freed_when_a_member_is_down() -> void:
	var ctx := _tether_ctx(18.0)
	var layer := _layer()
	var sim: LocalSim = ctx.sim
	layer.sync(sim.snapshot())
	assert_eq(layer.mark_count(), 1)
	sim.get_player(ctx.b).hp = 0
	layer.sync(sim.snapshot())
	assert_eq(layer.mark_count(), 0)
