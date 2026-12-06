extends GutTest
## Snapshot.telegraphs (proto field 9): the host encodes the live beams,
## echoes, walls, cell hazards and tethers of a viewer's instance, culled by
## distance per viewer and capped. Ticks are in the Snapshot.tick time base.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const ORIGIN := Vector2(24.0, 24.0)

var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _pattern(id: String) -> PatternDef:
	var def: PatternDef = _catalog().pattern(id)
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


## A host with two players in the overworld sim and `sources` rooted enemies
## that never fire on their own.
func _setup(sources: int = 1) -> Dictionary:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.instance_seed = 11
	host.emitter_count = 0
	host.join_in_wilds = true
	assert_eq(host.start(), OK, "host listens")
	_host = host
	var a: int = host.add_local_player()
	var b: int = host.add_local_player()
	host.run_tick()
	var sim: LocalSim = host.instances[0].sim
	var srcs: Array[EnemyState] = []
	for i in range(sources):
		var eid: int = sim.spawn_enemy_from_def(_source_def(), ORIGIN.x + float(i), ORIGIN.y, 20)
		srcs.append(sim.get_enemy(eid))
	return {"host": host, "sim": sim, "a": a, "b": b, "srcs": srcs}


func _fire(ctx: Dictionary, id: String, idx: int = 0, aim: float = 0.0) -> void:
	var sim: LocalSim = ctx.sim
	sim._fire_pattern(ctx.srcs[idx], _pattern(id), sim.tick(), aim, 0)


## Decoded Snapshot message that player `owner` receives from instance 0.
func _snapshot_for(ctx: Dictionary, owner: int) -> Variant:
	var bytes: PackedByteArray = ctx.host._encode_snapshot_for([], ctx.host.instances[0], owner)
	var msg = PB.ServerMessage.new()
	assert_eq(msg.from_bytes(bytes), PB.PB_ERR.NO_ERRORS)
	return msg.get_snapshot()


func _telegraphs_for(ctx: Dictionary, owner: int) -> Array:
	return _snapshot_for(ctx, owner).get_telegraphs()


func _place(ctx: Dictionary, owner: int, x: float, y: float) -> void:
	var p = ctx.host._find_player(owner)
	p.x = x
	p.y = y


# --- every kind is encoded ------------------------------------------------------

func test_beam_is_encoded_with_origin_aim_and_spawn_tick() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep", 0, 0.5)
	var list := _telegraphs_for(ctx, ctx.a)
	assert_eq(list.size(), 1)
	assert_true(list[0].has_beam())
	var m = list[0].get_beam()
	var beam: BeamState = ctx.sim.live_beams()[0]
	assert_eq(m.get_id(), beam.id)
	assert_eq(m.get_source_id(), ctx.srcs[0].id)
	assert_eq(m.get_pattern_id(), "regent_sweep")
	assert_almost_eq(m.get_x(), ORIGIN.x, 0.001)
	assert_almost_eq(m.get_y(), ORIGIN.y, 0.001)
	assert_almost_eq(m.get_theta0(), 0.5, 0.001)
	var off: int = ctx.host.tick - ctx.sim.tick()
	assert_eq(m.get_spawn_tick(), beam.spawn_tick + off)


func test_beam_follows_its_source_while_it_moves() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep")
	ctx.srcs[0].x = 30.0
	ctx.srcs[0].y = 20.0
	var m = _telegraphs_for(ctx, ctx.a)[0].get_beam()
	assert_almost_eq(m.get_x(), 30.0, 0.001)
	assert_almost_eq(m.get_y(), 20.0, 0.001)


func test_echo_carries_origins_angles_and_fire_tick() -> void:
	var ctx := _setup()
	_fire(ctx, "cantor_echo")
	var pending: PendingEcho = ctx.sim.live_pending_echoes()[0]
	var list := _telegraphs_for(ctx, ctx.a)
	assert_eq(list.size(), 1)
	assert_true(list[0].has_echo())
	var m = list[0].get_echo()
	assert_eq(m.get_source_id(), pending.source_id)
	assert_eq(m.get_pattern_id(), pending.pattern_id)
	var off: int = ctx.host.tick - ctx.sim.tick()
	assert_eq(m.get_fire_tick(), pending.fire_tick + off)
	var origins: Array[Vector2] = TelegraphGeometry.echo_origins(pending)
	assert_eq(m.get_origins().size(), origins.size() * 2)
	assert_almost_eq(m.get_origins()[0], origins[0].x, 0.001)
	assert_almost_eq(m.get_origins()[1], origins[0].y, 0.001)
	var angles: Array[float] = TelegraphGeometry.echo_angles(pending)
	assert_eq(m.get_angles().size(), angles.size())
	for i in range(angles.size()):
		assert_almost_eq(m.get_angles()[i], angles[i], 0.001)


func test_wall_carries_side_gap_origin_and_ticks() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_walls")
	var wall: WallState = ctx.sim.live_pending_walls()[0]
	var list := _telegraphs_for(ctx, ctx.a)
	assert_eq(list.size(), 1)
	assert_true(list[0].has_wall())
	var m = list[0].get_wall()
	assert_eq(m.get_emission_id(), wall.emission_id)
	assert_eq(m.get_source_id(), wall.source_id)
	assert_eq(m.get_pattern_id(), "regent_walls")
	var off: int = ctx.host.tick - ctx.sim.tick()
	assert_eq(m.get_spawn_tick(), wall.spawn_tick + off)
	assert_eq(m.get_emit_tick(), wall.emit_tick + off)
	assert_eq(m.get_side(), PB.TelegraphSide.NORTH, "k = 0 is north")
	assert_almost_eq(m.get_gap_c(), wall.gap_c, 0.001)
	assert_almost_eq(m.get_x(), wall.origin_x, 0.001)
	assert_almost_eq(m.get_y(), wall.origin_y, 0.001)


func test_second_wall_comes_from_the_west() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_walls")
	_fire(ctx, "regent_walls")
	var sides: Array = []
	for t in _telegraphs_for(ctx, ctx.a):
		sides.append(t.get_wall().get_side())
	sides.sort()
	assert_eq(sides, [PB.TelegraphSide.NORTH, PB.TelegraphSide.WEST])


func _cell_hazard(ctx: Dictionary) -> HazardState:
	var h := HazardState.new()
	h.id = 4242
	h.shape = "cell"
	h.live = true
	h.spawn_tick = ctx.sim.tick()
	h.telegraph_ticks = 10
	h.duration_ticks = 20
	h.grid_cols = 3
	h.grid_rows = 3
	h.cell_size = 4.5
	h.origin_x = 10.0
	h.origin_y = 11.0
	h.cells = [0, 2, 5]
	return h


func test_cell_hazard_carries_grid_cells_and_timing() -> void:
	var ctx := _setup()
	var h := _cell_hazard(ctx)
	ctx.sim._hazards.append(h)
	var list := _telegraphs_for(ctx, ctx.a)
	assert_eq(list.size(), 1)
	assert_true(list[0].has_cell())
	var m = list[0].get_cell()
	assert_eq(m.get_id(), 4242)
	var off: int = ctx.host.tick - ctx.sim.tick()
	assert_eq(m.get_spawn_tick(), h.spawn_tick + off)
	assert_eq(m.get_telegraph_ticks(), 10)
	assert_eq(m.get_duration_ticks(), 20)
	assert_eq(m.get_grid_cols(), 3)
	assert_eq(m.get_grid_rows(), 3)
	assert_almost_eq(m.get_cell_size(), 4.5, 0.001)
	assert_almost_eq(m.get_x(), 10.0, 0.001)
	assert_almost_eq(m.get_y(), 11.0, 0.001)
	assert_eq(m.get_cells(), [0, 2, 5])


func test_round_ground_pool_is_not_a_telegraph() -> void:
	var ctx := _setup()
	var h := _cell_hazard(ctx)
	h.shape = "circle"
	ctx.sim._hazards.append(h)
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 0)


func test_tether_carries_both_players_and_positions() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_tether")
	var th: TetherState = ctx.sim.live_tethers()[0]
	ctx.sim.get_player(ctx.a).x = 20.0
	ctx.sim.get_player(ctx.a).y = 21.0
	ctx.sim.get_player(ctx.b).x = 27.0
	ctx.sim.get_player(ctx.b).y = 22.0
	var list := _telegraphs_for(ctx, ctx.a)
	assert_eq(list.size(), 1)
	assert_true(list[0].has_tether())
	var m = list[0].get_tether()
	assert_eq(m.get_id(), th.id)
	var ids := [m.get_a_id(), m.get_b_id()]
	ids.sort()
	assert_eq(ids, [ctx.a, ctx.b], "lobby player ids")
	assert_eq(m.get_duration_ticks(), th.duration_ticks)
	assert_almost_eq(m.get_max_length(), th.max_length, 0.001)
	var off: int = ctx.host.tick - ctx.sim.tick()
	assert_eq(m.get_spawn_tick(), th.spawn_tick + off)
	var pa := Vector2(m.get_a_x(), m.get_a_y())
	var pb := Vector2(m.get_b_x(), m.get_b_y())
	var want := {ctx.a: Vector2(20.0, 21.0), ctx.b: Vector2(27.0, 22.0)}
	assert_almost_eq(pa.distance_to(want[m.get_a_id()]), 0.0, 0.001)
	assert_almost_eq(pb.distance_to(want[m.get_b_id()]), 0.0, 0.001)


func test_tether_is_left_out_while_an_endpoint_is_down() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_tether")
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 1)
	ctx.sim.get_player(ctx.b).hp = 0
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 0)


# --- what is left out ----------------------------------------------------------

func test_nothing_to_send_adds_no_bytes() -> void:
	var ctx := _setup()
	var host: LobbyHost = ctx.host
	var bytes: PackedByteArray = host._encode_snapshot_for([], host.instances[0], ctx.a)
	var body := host._shared_snapshot_body(host.instances[0])
	body.append_array(host._viewer_snapshot_body(host.instances[0], [], ctx.a))
	assert_eq(bytes, LobbyHost._wrap_snapshot(body), "same bytes as before the field existed")
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 0)


func test_beam_is_gone_after_its_sweep_and_with_a_dead_source() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep")
	var beam: BeamState = ctx.sim.live_beams()[0]
	ctx.srcs[0].alive = false
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 0, "dead source: no origin")
	ctx.srcs[0].alive = true
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 1)
	var end_tick: int = beam.telegraph_end_tick() + beam.def.sweep_ticks
	while ctx.sim.tick() < end_tick:
		ctx.sim.step()
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 0, "swept out")


func test_beam_shows_through_its_sweep_not_only_the_warning() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep")
	var beam: BeamState = ctx.sim.live_beams()[0]
	while ctx.sim.tick() < beam.telegraph_end_tick() + 1:
		ctx.sim.step()
	assert_true(beam.is_active(ctx.sim.tick()))
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 1)


func test_wall_and_echo_are_gone_once_they_fire() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_walls")
	_fire(ctx, "cantor_echo")
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 2)
	var last: int = 0
	for w in ctx.sim.live_pending_walls():
		last = maxi(last, w.emit_tick)
	for e in ctx.sim.live_pending_echoes():
		last = maxi(last, e.fire_tick)
	while ctx.sim.tick() < last:
		ctx.sim.step()
	assert_eq(HostTelegraphEncoder.records(ctx.sim, ctx.host.tick, func(i: int) -> int: return i).size(), 0)


func test_viewer_in_another_instance_or_unknown_gets_none() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep")
	var host: LobbyHost = ctx.host
	var recs: Array = host._telegraph_records(host.instances[0])
	assert_eq(recs.size(), 1)
	assert_eq(host._viewer_telegraph_body(host.instances[0], 9999, recs).size(), 0, "unknown id")
	assert_eq(host._viewer_telegraph_body(host.instances[0], -1, recs).size(), 0, "no viewer")
	assert_gt(host._viewer_telegraph_body(host.instances[0], ctx.a, recs).size(), 0)
	assert_eq(host._viewer_telegraph_body(host.hearth, ctx.a, recs).size(), 0, "not their instance")


# --- interest range ------------------------------------------------------------

func test_a_telegraph_in_range_is_encoded_and_one_out_of_range_is_not() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep")
	_place(ctx, ctx.a, ORIGIN.x + 10.0, ORIGIN.y)
	_place(ctx, ctx.b, ORIGIN.x + 500.0, ORIGIN.y)
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 1, "near viewer")
	assert_eq(_telegraphs_for(ctx, ctx.b).size(), 0, "far viewer")


func test_range_is_measured_from_the_edge_of_the_telegraph() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep")
	var beam: BeamState = ctx.sim.live_beams()[0]
	var reach: float = beam.def.length_tiles + TelegraphGeometry.beam_half_width(beam) + HostTelegraphEncoder.INTEREST_TILES
	_place(ctx, ctx.a, ORIGIN.x + reach - 0.5, ORIGIN.y)
	_place(ctx, ctx.b, ORIGIN.x + reach + 0.5, ORIGIN.y)
	assert_eq(_telegraphs_for(ctx, ctx.a).size(), 1, "just inside")
	assert_eq(_telegraphs_for(ctx, ctx.b).size(), 0, "just outside")


func test_each_viewer_gets_their_own_set() -> void:
	var ctx := _setup(2)
	ctx.srcs[1].x = ORIGIN.x + 600.0
	_fire(ctx, "regent_sweep", 0)
	_fire(ctx, "regent_sweep", 1)
	_place(ctx, ctx.a, ORIGIN.x, ORIGIN.y)
	_place(ctx, ctx.b, ORIGIN.x + 600.0, ORIGIN.y)
	var near_a := _telegraphs_for(ctx, ctx.a)
	var near_b := _telegraphs_for(ctx, ctx.b)
	assert_eq(near_a.size(), 1)
	assert_eq(near_b.size(), 1)
	assert_eq(near_a[0].get_beam().get_source_id(), ctx.srcs[0].id)
	assert_eq(near_b[0].get_beam().get_source_id(), ctx.srcs[1].id)


# --- cap ---------------------------------------------------------------------

func test_a_viewer_gets_at_most_the_cap_nearest_first() -> void:
	var n: int = HostTelegraphEncoder.MAX_PER_SNAPSHOT + 6
	var ctx := _setup(n)
	# Source i sits (n - 1 - i) tiles from the nearest one; the viewer stands
	# off to the side so every beam is in range but at a different distance.
	for i in range(n):
		ctx.srcs[i].x = ORIGIN.x + float(n - 1 - i)
		_fire(ctx, "regent_sweep", i)
	var beam: BeamState = ctx.sim.live_beams()[0]
	var reach: float = beam.def.length_tiles + TelegraphGeometry.beam_half_width(beam)
	_place(ctx, ctx.a, ORIGIN.x - 13.0 - reach, ORIGIN.y)
	var list: Array = _telegraphs_for(ctx, ctx.a)
	assert_eq(list.size(), HostTelegraphEncoder.MAX_PER_SNAPSHOT, "capped")
	var got: Array = []
	for t in list:
		got.append(t.get_beam().get_source_id())
	got.sort()
	var want: Array = []
	for i in range(n - HostTelegraphEncoder.MAX_PER_SNAPSHOT, n):
		want.append(ctx.srcs[i].id)
	want.sort()
	assert_eq(got, want, "the nearest telegraphs are kept")


func test_the_cut_is_stable_from_one_call_to_the_next() -> void:
	var n: int = HostTelegraphEncoder.MAX_PER_SNAPSHOT + 3
	var ctx := _setup(n)
	for i in range(n):
		ctx.srcs[i].x = ORIGIN.x  # all at the same distance: the order breaks ties
		_fire(ctx, "regent_sweep", i)
	var recs := HostTelegraphEncoder.records(ctx.sim, ctx.host.tick, func(i: int) -> int: return i)
	assert_eq(HostTelegraphEncoder.select(recs, ORIGIN.x, ORIGIN.y), HostTelegraphEncoder.select(recs, ORIGIN.x, ORIGIN.y))
	var first := HostTelegraphEncoder.select(recs, ORIGIN.x, ORIGIN.y)
	var want := PackedByteArray()
	for i in range(HostTelegraphEncoder.MAX_PER_SNAPSHOT):
		want.append_array((recs[i] as Array)[HostTelegraphEncoder.R_BYTES])
	assert_eq(first, want, "ties keep production order")


func test_lists_inside_one_entry_are_bounded() -> void:
	var ctx := _setup()
	var e := PendingEcho.new()
	e.source_id = 1
	e.pattern_id = "x"
	e.fire_tick = ctx.sim.tick() + 5
	e.mode = "mirror_point"
	for i in range(HostTelegraphEncoder.MAX_ECHO_ANGLES + 20):
		e.angles.append(float(i) * 0.01)
	ctx.sim._pending_echoes.append(e)
	var m = _telegraphs_for(ctx, ctx.a)[0].get_echo()
	assert_eq(m.get_angles().size(), HostTelegraphEncoder.MAX_ECHO_ANGLES)
	var h := _cell_hazard(ctx)
	h.grid_cols = 32
	h.grid_rows = 32
	h.cells = []
	for i in range(HostTelegraphEncoder.MAX_CELLS + 50):
		h.cells.append(i)
	ctx.sim._hazards.append(h)
	var found = null
	for t in _telegraphs_for(ctx, ctx.a):
		if t.has_cell():
			found = t.get_cell()
	assert_not_null(found)
	assert_eq(found.get_cells().size(), HostTelegraphEncoder.MAX_CELLS)


# --- time base ---------------------------------------------------------------

func test_ticks_are_shifted_into_the_snapshot_tick_base() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_walls")
	var wall: WallState = ctx.sim.live_pending_walls()[0]
	var ident := func(i: int) -> int: return i
	for shift in [0, 7, 1000]:
		var recs := HostTelegraphEncoder.records(ctx.sim, ctx.sim.tick() + shift, ident)
		var snap = PB.Snapshot.new()
		assert_eq(snap.from_bytes(HostTelegraphEncoder.select(recs, ORIGIN.x, ORIGIN.y)), PB.PB_ERR.NO_ERRORS)
		var m = snap.get_telegraphs()[0].get_wall()
		assert_eq(m.get_spawn_tick(), wall.spawn_tick + shift)
		assert_eq(m.get_emit_tick(), wall.emit_tick + shift)
		assert_eq(m.get_emit_tick() - m.get_spawn_tick(), wall.emit_tick - wall.spawn_tick, "length unchanged")


func test_a_sent_snapshot_tick_matches_the_telegraph_clock() -> void:
	# The decoded telegraph evaluates like the sim does at that snapshot's tick.
	var ctx := _setup()
	var host: LobbyHost = ctx.host
	_fire(ctx, "regent_sweep")
	for i in range(3):
		host.run_tick()
	var snap = _snapshot_for(ctx, ctx.a)
	var m = snap.get_telegraphs()[0].get_beam()
	var beam: BeamState = ctx.sim.live_beams()[0]
	var age_client: int = snap.get_tick() - m.get_spawn_tick()
	assert_eq(age_client, ctx.sim.tick() - beam.spawn_tick)


# --- wire ----------------------------------------------------------------------

func test_bytes_equal_the_generated_codec() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep", 0, 0.5)
	var recs := HostTelegraphEncoder.records(ctx.sim, ctx.host.tick, func(i: int) -> int: return i)
	var snap = PB.Snapshot.new()
	var t = snap.add_telegraphs()
	var m = t.new_beam()
	var beam: BeamState = ctx.sim.live_beams()[0]
	m.set_id(beam.id)
	m.set_source_id(ctx.srcs[0].id)
	m.set_pattern_id("regent_sweep")
	m.set_x(ORIGIN.x)
	m.set_y(ORIGIN.y)
	m.set_theta0(0.5)
	m.set_spawn_tick(beam.spawn_tick + ctx.host.tick - ctx.sim.tick())
	assert_eq((recs[0] as Array)[HostTelegraphEncoder.R_BYTES], snap.to_bytes())
	assert_eq(snap.to_bytes()[0], 0x4a, "field 9, length-delimited")


func test_cost_per_kind_stays_small() -> void:
	var ctx := _setup()
	_fire(ctx, "regent_sweep")
	_fire(ctx, "regent_walls")
	_fire(ctx, "cantor_echo")
	_fire(ctx, "regent_tether")
	ctx.sim._hazards.append(_cell_hazard(ctx))
	var sizes := {}
	for r in HostTelegraphEncoder.records(ctx.sim, ctx.host.tick, func(i: int) -> int: return i):
		var snap = PB.Snapshot.new()
		snap.from_bytes(r[HostTelegraphEncoder.R_BYTES])
		var t = snap.get_telegraphs()[0]
		var kind: String = "beam" if t.has_beam() else "echo" if t.has_echo() else "wall" if t.has_wall() \
				else "cell" if t.has_cell() else "tether"
		sizes[kind] = (r[HostTelegraphEncoder.R_BYTES] as PackedByteArray).size()
	gut.p("telegraph entry bytes: %s" % [sizes])
	assert_eq(sizes.size(), 5)
	for kind in sizes:
		assert_lt(int(sizes[kind]), 160, kind)
