extends GutTest
## Remote telegraphs (GE-8 client side): Snapshot.telegraphs (proto field 9) is
## decoded into the state objects the telegraph layer draws, so a remote client
## sees the same marks a local one does. Covers each body type, removal, an
## unknown body, a snapshot without field 9, the caps, malformed input, and the
## real host's encoding end to end.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const ORIGIN := Vector2(24.0, 24.0)

var _catalog: DataCatalog
var _host: LobbyHost


func before_all() -> void:
	_catalog = DataCatalog.load_default()


func before_each() -> void:
	SnapshotDecode.reset_log_limits()


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


# --- builders ---------------------------------------------------------------------

func _snap_msg(tick: int = 100):
	var s = PB.Snapshot.new()
	s.set_tick(tick)
	return s


func _beam(s, id: int = 7, pattern: String = "regent_sweep", spawn: int = 100, theta: float = 0.5):
	var m = s.add_telegraphs().new_beam()
	m.set_id(id)
	m.set_source_id(3)
	m.set_pattern_id(pattern)
	m.set_x(20.0)
	m.set_y(21.0)
	m.set_theta0(theta)
	m.set_spawn_tick(spawn)
	return m


func _echo(s, origins: Array, angles: Array, fire: int = 130):
	var m = s.add_telegraphs().new_echo()
	m.set_source_id(3)
	m.set_pattern_id("cantor_echo")
	m.set_fire_tick(fire)
	for v in origins:
		m.add_origins(v)
	for a in angles:
		m.add_angles(a)
	return m


func _wall(s, id: int = 9, side: int = PB.TelegraphSide.NORTH):
	var m = s.add_telegraphs().new_wall()
	m.set_emission_id(id)
	m.set_source_id(3)
	m.set_pattern_id("regent_walls")
	m.set_spawn_tick(100)
	m.set_emit_tick(140)
	m.set_side(side)
	m.set_gap_c(10.0)
	m.set_x(5.0)
	m.set_y(6.0)
	return m


func _cell(s, cells: Array, id: int = 4, cols: int = 3, rows: int = 3):
	var m = s.add_telegraphs().new_cell()
	m.set_id(id)
	m.set_spawn_tick(100)
	m.set_telegraph_ticks(10)
	m.set_duration_ticks(20)
	m.set_grid_cols(cols)
	m.set_grid_rows(rows)
	m.set_cell_size(4.5)
	m.set_x(10.0)
	m.set_y(11.0)
	for c in cells:
		m.add_cells(c)
	return m


func _tether(s, id: int = 5, bx: float = 14.0):
	var m = s.add_telegraphs().new_tether()
	m.set_id(id)
	m.set_a_id(1)
	m.set_b_id(2)
	m.set_spawn_tick(100)
	m.set_duration_ticks(60)
	m.set_max_length(9.0)
	m.set_a_x(10.0)
	m.set_a_y(10.0)
	m.set_b_x(bx)
	m.set_b_y(10.0)
	return m


## Round trip through the wire so the decode sees what a client sees.
func _decode(s) -> WorldSnapshot:
	var back = PB.Snapshot.new()
	assert_eq(back.from_bytes(s.to_bytes()), PB.PB_ERR.NO_ERRORS)
	var snap := WorldSnapshot.new()
	SnapshotDecode.fill_world(snap, back, _catalog)
	return snap


func _layer() -> TelegraphLayer:
	var layer := TelegraphLayer.new()
	add_child_autofree(layer)
	return layer


func _count(shapes: Array[Dictionary], kind: String) -> int:
	var n := 0
	for sh in shapes:
		if String(sh["t"]) == kind:
			n += 1
	return n


# --- one test per body type -------------------------------------------------------

func test_beam_is_drawn_from_the_wire_origin_with_no_enemy_in_the_snapshot() -> void:
	var s = _snap_msg(105)
	_beam(s)
	var snap := _decode(s)
	assert_eq(snap.enemies.size(), 0, "the source is not in the snapshot")
	assert_eq(snap.beams.size(), 1)
	var b: BeamState = snap.beams[0]
	assert_eq(b.id, 7)
	assert_eq(b.source_id, 3)
	assert_eq(b.def.id, "regent_sweep")
	assert_eq(b.spawn_tick, 100)
	assert_almost_eq(b.theta0, 0.5, 1e-6)
	var layer := _layer()
	layer.sync(snap)
	var mark := layer.mark(TelegraphLayer.beam_key(7))
	assert_not_null(mark, "a beam mark")
	assert_eq(mark.kind, TelegraphLayer.KIND_BEAM)
	var start: PackedVector2Array = TelegraphGeometry.beam_start_line(b, 0, 20.0, 21.0)
	var drawn: Array = []
	for sh in mark.shapes:
		if String(sh["t"]) == "line":
			drawn.append(sh)
	assert_eq(drawn.size() >= 1, true)
	assert_eq(drawn[0]["a"], TelegraphLayer.px(start[0]), "the line starts at the wire origin")


func test_beam_goes_from_warning_to_active_and_then_is_not_drawn() -> void:
	var snap := _decode(_beam_only(100))
	var def: PatternDef = snap.beams[0].def
	var layer := _layer()
	snap.tick = 100 + def.telegraph_ticks - 1
	layer.sync(snap)
	assert_eq(layer.mark_count(), 1, "warning")
	snap.tick = 100 + def.telegraph_ticks
	layer.sync(snap)
	assert_eq(layer.mark_count(), 1, "active")
	snap.tick = 100 + def.telegraph_ticks + def.sweep_ticks
	layer.sync(snap)
	assert_eq(layer.mark_count(), 0, "over")


func _beam_only(tick: int):
	var s = _snap_msg(tick)
	_beam(s)
	return s


func test_echo_uses_the_final_origins_and_angles_without_flipping_again() -> void:
	var s = _snap_msg(110)
	_echo(s, [1.0, 2.0, 3.0, 4.0], [0.0, 1.5, -2.25])
	var snap := _decode(s)
	assert_eq(snap.echoes.size(), 1)
	var e: PendingEcho = snap.echoes[0]
	assert_eq(TelegraphGeometry.echo_origins(e), [Vector2(1.0, 2.0), Vector2(3.0, 4.0)] as Array[Vector2])
	var angles: Array[float] = TelegraphGeometry.echo_angles(e)
	assert_eq(angles.size(), 3)
	assert_almost_eq(angles[0], 0.0, 1e-6)
	assert_almost_eq(angles[1], 1.5, 1e-6)
	assert_almost_eq(angles[2], -2.25, 1e-6)
	var layer := _layer()
	layer.sync(snap)
	var mark := layer.marks_of_kind(TelegraphLayer.KIND_ECHO)[0]
	assert_eq(_count(mark.shapes, "circle"), 2, "one ring per origin")
	assert_eq(_count(mark.shapes, "line"), 6, "a tick per origin and angle")


func test_echo_is_gone_once_it_fires() -> void:
	var s = _snap_msg(110)
	_echo(s, [1.0, 2.0], [0.0], 130)
	var snap := _decode(s)
	var layer := _layer()
	snap.tick = 129
	layer.sync(snap)
	assert_eq(layer.mark_count(), 1)
	snap.tick = 130
	layer.sync(snap)
	assert_eq(layer.mark_count(), 0)


func test_wall_is_drawn_for_each_side_and_until_it_fires() -> void:
	for side in [PB.TelegraphSide.NORTH, PB.TelegraphSide.WEST]:
		var s = _snap_msg(110)
		_wall(s, 9, side)
		var snap := _decode(s)
		assert_eq(snap.walls.size(), 1)
		var w: WallState = snap.walls[0]
		assert_eq(w.side, "north" if side == PB.TelegraphSide.NORTH else "west")
		assert_eq(w.emission_id, 9)
		assert_almost_eq(w.gap_c, 10.0, 1e-6)
		assert_almost_eq(w.origin_x, 5.0, 1e-6)
		assert_almost_eq(w.origin_y, 6.0, 1e-6)
		var layer := _layer()
		layer.sync(snap)
		var mark := layer.mark(TelegraphLayer.wall_key(9))
		assert_not_null(mark)
		assert_eq(_count(mark.shapes, "poly"), 2, "the edge strip and the gap")
		snap.tick = 140
		layer.sync(snap)
		assert_eq(layer.mark_count(), 0, "fired")


func test_cell_hazard_floods_the_listed_cells_warned_then_active() -> void:
	var s = _snap_msg(105)
	_cell(s, [0, 2, 5])
	var snap := _decode(s)
	assert_eq(snap.hazards.size(), 1)
	var h: HazardState = snap.hazards[0]
	assert_eq(h.shape, "cell")
	assert_eq(h.cells, [0, 2, 5] as Array[int])
	var rects: Array[Rect2] = TelegraphGeometry.cell_rects(h)
	assert_eq(rects[1], Rect2(10.0 + 2.0 * 4.5, 11.0, 4.5, 4.5), "cell 2 is column 2, row 0")
	assert_eq(rects[2], Rect2(10.0 + 2.0 * 4.5, 11.0 + 4.5, 4.5, 4.5), "cell 5 is column 2, row 1")
	var layer := _layer()
	layer.sync(snap)
	var mark := layer.mark(TelegraphLayer.cell_key(4))
	assert_eq(_count(mark.shapes, "poly"), 3)
	snap.tick = 110
	layer.sync(snap)
	assert_eq(layer.mark_count(), 1, "active")
	snap.tick = 130
	layer.sync(snap)
	assert_eq(layer.mark_count(), 0, "over")


func test_tether_is_drawn_between_the_wire_endpoints_with_no_players_in_the_snapshot() -> void:
	var s = _snap_msg(110)
	_tether(s, 5, 14.0)
	var snap := _decode(s)
	assert_eq(snap.players.size(), 0)
	assert_eq(snap.tethers.size(), 1)
	var layer := _layer()
	layer.sync(snap)
	var mark := layer.mark(TelegraphLayer.tether_key(5))
	assert_not_null(mark)
	var line: Dictionary = mark.shapes[0]
	assert_eq(line["a"], TelegraphLayer.px(Vector2(10.0, 10.0)))
	assert_eq(line["b"], TelegraphLayer.px(Vector2(14.0, 10.0)))
	assert_eq(line["color"], TelegraphLayer.TETHER_SLACK, "within max_length")
	var s2 = _snap_msg(110)
	_tether(s2, 5, 19.5)
	layer.sync(_decode(s2))
	assert_eq(layer.mark(TelegraphLayer.tether_key(5)).shapes[0]["color"], TelegraphLayer.TETHER_STRETCHED)
	snap.tick = 160
	layer.sync(snap)
	assert_eq(layer.mark_count(), 0, "the link is over")


# --- removal, unknown body, old snapshots -------------------------------------------

func test_a_telegraph_missing_from_the_next_snapshot_is_removed() -> void:
	var layer := _layer()
	var s = _snap_msg(110)
	_beam(s)
	_wall(s)
	_cell(s, [1])
	_tether(s)
	_echo(s, [1.0, 2.0], [0.0])
	layer.sync(_decode(s))
	assert_eq(layer.mark_count(), 5)
	var kept = _snap_msg(111)
	_wall(kept)
	layer.sync(_decode(kept))
	assert_eq(layer.mark_keys(), [TelegraphLayer.wall_key(9)])
	layer.sync(_decode(_snap_msg(112)))
	assert_eq(layer.mark_count(), 0)


func test_a_mark_is_reused_while_its_telegraph_stays_in_the_snapshot() -> void:
	var layer := _layer()
	var s = _snap_msg(110)
	_wall(s)
	layer.sync(_decode(s))
	var first := layer.mark(TelegraphLayer.wall_key(9))
	var again = _snap_msg(111)
	_wall(again)
	layer.sync(_decode(again))
	assert_same(layer.mark(TelegraphLayer.wall_key(9)), first)


func test_an_unknown_body_is_ignored_and_the_others_still_decode() -> void:
	var s = _snap_msg(110)
	_wall(s)
	var bytes: PackedByteArray = s.to_bytes()
	# Field 9, length 4: a Telegraph whose body is number 6 (the Eel lane kind).
	bytes.append_array(PackedByteArray([0x4a, 0x04, 0x32, 0x02, 0x08, 0x01]))
	var tail = _snap_msg(110)
	_cell(tail, [0])
	var tail_bytes: PackedByteArray = tail.to_bytes()
	# Skip the tick field (2 bytes) so only the cell entry is appended.
	bytes.append_array(tail_bytes.slice(2))
	var back = PB.Snapshot.new()
	assert_eq(back.from_bytes(bytes), PB.PB_ERR.NO_ERRORS)
	assert_eq(back.get_telegraphs().size(), 3)
	var snap := WorldSnapshot.new()
	SnapshotDecode.fill_world(snap, back, _catalog)
	assert_eq(snap.walls.size(), 1)
	assert_eq(snap.hazards.size(), 1)
	assert_eq(snap.beams.size() + snap.echoes.size() + snap.tethers.size(), 0)


func test_an_empty_telegraph_entry_is_ignored() -> void:
	var s = _snap_msg(110)
	s.add_telegraphs()
	var snap := _decode(s)
	assert_eq(snap.beams.size() + snap.echoes.size() + snap.walls.size() + snap.hazards.size() + snap.tethers.size(), 0)


func test_a_snapshot_without_field_9_renders_nothing() -> void:
	var layer := _layer()
	var s = _snap_msg(110)
	_wall(s)
	layer.sync(_decode(s))
	assert_eq(layer.mark_count(), 1)
	var old := _decode(_snap_msg(111))
	assert_eq(old.walls.size(), 0)
	layer.sync(old)
	assert_eq(layer.mark_count(), 0)
	var plain := WorldSnapshot.new()
	TelegraphDecode.fill(plain, null, _catalog)
	assert_eq(plain.beams.size(), 0)


func test_the_decoded_snapshot_survives_the_copy_the_world_source_makes() -> void:
	var s = _snap_msg(110)
	_beam(s)
	_tether(s)
	var copy := _decode(s).duplicate_snapshot()
	assert_eq(copy.beams.size(), 1)
	assert_true(copy.beams[0].has_origin)
	assert_eq(copy.tethers.size(), 1)
	assert_true(copy.tethers[0].has_ends)


# --- caps and malformed input ---------------------------------------------------------

func test_at_most_24_telegraphs_are_read() -> void:
	var s = _snap_msg(110)
	for i in range(30):
		_wall(s, 100 + i)
	var snap := _decode(s)
	assert_eq(snap.walls.size(), 24)
	assert_eq(snap.walls[0].emission_id, 100, "the first ones, in the order sent")


func test_echo_lists_are_capped_at_16_origins_and_64_angles() -> void:
	var s = _snap_msg(110)
	var origins: Array = []
	for i in range(40):
		origins.append(float(i))
	var angles: Array = []
	for i in range(100):
		angles.append(float(i) * 0.01)
	_echo(s, origins, angles)
	var e: PendingEcho = _decode(s).echoes[0]
	assert_eq(e.wire_origins.size(), 16)
	assert_eq(e.wire_angles.size(), 64)


func test_an_unpaired_trailing_origin_float_is_dropped() -> void:
	var s = _snap_msg(110)
	_echo(s, [1.0, 2.0, 3.0], [0.0])
	var e: PendingEcho = _decode(s).echoes[0]
	assert_eq(e.wire_origins, [Vector2(1.0, 2.0)] as Array[Vector2])
	var lone = _snap_msg(110)
	_echo(lone, [5.0], [0.0])
	assert_eq(_decode(lone).echoes.size(), 0, "no complete pair, nothing to draw")


func test_cells_are_capped_at_256_and_cells_outside_the_grid_are_dropped() -> void:
	var s = _snap_msg(110)
	var cells: Array = []
	for i in range(300):
		cells.append(i % 64)
	_cell(s, cells, 4, 8, 8)
	var h: HazardState = _decode(s).hazards[0]
	assert_eq(h.cells.size(), 256)
	var t = _snap_msg(110)
	_cell(t, [0, 8, 9, 4000000000], 4, 3, 3)
	assert_eq(_decode(t).hazards[0].cells, [0, 8] as Array[int], "9 and 4e9 are outside a 3 x 3 grid")


func test_unusable_grids_and_sides_are_skipped() -> void:
	var s = _snap_msg(110)
	_cell(s, [0], 1, 0, 3)
	_cell(s, [0], 2, 3, 0)
	_cell(s, [0], 3, 65, 3)
	_wall(s, 5, PB.TelegraphSide.UNSPECIFIED)
	_wall(s, 6, 77)
	var snap := _decode(s)
	assert_eq(snap.hazards.size(), 0)
	assert_eq(snap.walls.size(), 0)
	var zero_size = _snap_msg(110)
	zero_size.add_telegraphs().new_cell().set_grid_cols(2)
	assert_eq(_decode(zero_size).hazards.size(), 0, "cell_size 0")


func test_non_finite_numbers_are_skipped() -> void:
	var s = _snap_msg(110)
	_beam(s, 1, "regent_sweep", 100, NAN)
	var b = _beam(s, 2)
	b.set_x(INF)
	_echo(s, [NAN, 1.0], [0.0])
	_echo(s, [1.0, 2.0], [INF])
	_tether(s, 3, NAN)
	var w = _wall(s, 4)
	w.set_gap_c(NAN)
	var snap := _decode(s)
	assert_eq(snap.beams.size() + snap.echoes.size() + snap.tethers.size() + snap.walls.size(), 0)


func test_a_repeated_id_keeps_the_first() -> void:
	var s = _snap_msg(110)
	_wall(s, 9, PB.TelegraphSide.NORTH)
	_wall(s, 9, PB.TelegraphSide.WEST)
	var snap := _decode(s)
	assert_eq(snap.walls.size(), 1)
	assert_eq(snap.walls[0].side, "north")


func test_an_unknown_pattern_id_is_skipped_and_logged_once() -> void:
	var s = _snap_msg(110)
	_beam(s, 1, "no_such_pattern")
	_beam(s, 2, "no_such_pattern")
	var snap := _decode(s)
	assert_eq(snap.beams.size(), 0)
	assert_push_error("DataCatalog: unknown id no_such_pattern")
	assert_push_error_count(1)


func test_a_pattern_of_the_wrong_type_is_skipped() -> void:
	var s = _snap_msg(110)
	_beam(s, 1, "regent_walls")
	var w = _wall(s, 2)
	w.set_pattern_id("regent_sweep")
	var snap := _decode(s)
	assert_eq(snap.beams.size() + snap.walls.size(), 0)


# --- the real host, end to end ----------------------------------------------------------

func _pattern(id: String) -> PatternDef:
	var def: PatternDef = _catalog.pattern(id)
	assert_not_null(def, id)
	return def


func _source_def() -> EnemyDef:
	return EnemyDef.from_json({
		"id": "telegraph_source",
		"name": "Telegraph Source",
		"rank": "normal",
		"base": {"hp": 150, "ward": 6, "contact": 0, "damage": {}},
		"move_speed": 0,
		"radius": 0.45,
		"aggro_radius": 1,
		"ai": {"type": "rooted", "pattern": "regent_sweep", "fire_interval_ticks": 100000},
	})


func _same_shapes(a: Array[Dictionary], b: Array[Dictionary], label: String) -> void:
	assert_eq(a.size(), b.size(), "%s: shape count" % label)
	for i in range(mini(a.size(), b.size())):
		assert_eq(String(a[i]["t"]), String(b[i]["t"]), "%s: shape %d type" % [label, i])
		for key in ["pts", "a", "b", "c"]:
			if not a[i].has(key):
				continue
			if key == "pts":
				var pa: PackedVector2Array = a[i]["pts"]
				var pb: PackedVector2Array = b[i]["pts"]
				assert_eq(pa.size(), pb.size(), "%s: points" % label)
				for j in range(mini(pa.size(), pb.size())):
					assert_lt(pa[j].distance_to(pb[j]), 0.05, "%s: point %d.%d" % [label, i, j])
			else:
				assert_lt((a[i][key] as Vector2).distance_to(b[i][key]), 0.05, "%s: %s of %d" % [label, key, i])


func test_a_remote_client_draws_what_the_hosts_own_sim_draws() -> void:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.instance_seed = 11
	host.emitter_count = 0
	host.join_in_wilds = true
	assert_eq(host.start(), OK, "host listens")
	_host = host
	var a: int = host.add_local_player()
	host.add_local_player()
	host.run_tick()
	var sim: LocalSim = host.instances[0].sim
	var src: EnemyState = sim.get_enemy(sim.spawn_enemy_from_def(_source_def(), ORIGIN.x, ORIGIN.y, 20))
	sim._fire_pattern(src, _pattern("regent_sweep"), sim.tick(), 0.5, 0)
	sim._fire_pattern(src, _pattern("regent_walls"), sim.tick(), 0.0, 0)
	sim._fire_pattern(src, _pattern("cantor_echo"), sim.tick(), 0.0, 0)
	var h := HazardState.new()
	h.id = 4242
	h.shape = "cell"
	h.spawn_tick = sim.tick()
	h.telegraph_ticks = 10
	h.duration_ticks = 20
	h.grid_cols = 3
	h.grid_rows = 3
	h.cell_size = 4.5
	h.origin_x = 10.0
	h.origin_y = 11.0
	h.cells = [0, 2, 5]
	sim._hazards.append(h)
	var bytes: PackedByteArray = host._encode_snapshot_for([], host.instances[0], a)
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(bytes), PB.PB_ERR.NO_ERRORS)
	var remote := WorldSnapshot.new()
	SnapshotDecode.fill_world(remote, msg.get_snapshot(), _catalog)
	var local: WorldSnapshot = sim.snapshot()
	var local_layer := _layer()
	local_layer.sync(local)
	var remote_layer := _layer()
	remote_layer.sync(remote)
	assert_gt(local_layer.mark_count(), 3, "beam, wall, echo and cell are all live")
	assert_eq(remote_layer.mark_count(), local_layer.mark_count(), "same number of marks")
	for kind in [TelegraphLayer.KIND_BEAM, TelegraphLayer.KIND_WALL, TelegraphLayer.KIND_ECHO, TelegraphLayer.KIND_CELL]:
		var lm: Array[TelegraphMark] = local_layer.marks_of_kind(kind)
		var rm: Array[TelegraphMark] = remote_layer.marks_of_kind(kind)
		assert_eq(rm.size(), lm.size(), kind)
		if not lm.is_empty() and not rm.is_empty():
			_same_shapes(rm[0].shapes, lm[0].shapes, kind)
