extends GutTest
## Bounds on snapshot decode cost: incoming frame size (128 KiB, including the ledger byte path), a shared telegraph
## shape budget that prefers nearer valid entries, and catalog checks on
## echo pattern ids (including a length cap).

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

var _catalog: DataCatalog


func before_all() -> void:
	_catalog = DataCatalog.load_default()


func before_each() -> void:
	SnapshotDecode.reset_log_limits()


func _snap_msg(tick: int = 100):
	var s = PB.Snapshot.new()
	s.set_tick(tick)
	return s


func _set_own(s, x: float, y: float) -> void:
	var pos = s.new_own_position()
	pos.set_x(x)
	pos.set_y(y)


func _beam(s, id: int, x: float, y: float, pattern: String = "regent_sweep"):
	var m = s.add_telegraphs().new_beam()
	m.set_id(id)
	m.set_source_id(3)
	m.set_pattern_id(pattern)
	m.set_x(x)
	m.set_y(y)
	m.set_theta0(0.5)
	m.set_spawn_tick(100)
	return m


func _echo(s, source_id: int, origins: Array, angles: Array, pattern: String = "cantor_echo"):
	var m = s.add_telegraphs().new_echo()
	m.set_source_id(source_id)
	m.set_pattern_id(pattern)
	m.set_fire_tick(130)
	for v in origins:
		m.add_origins(v)
	for a in angles:
		m.add_angles(a)
	return m


func _wall(s, id: int, x: float, y: float):
	var m = s.add_telegraphs().new_wall()
	m.set_emission_id(id)
	m.set_source_id(3)
	m.set_pattern_id("regent_walls")
	m.set_spawn_tick(100)
	m.set_emit_tick(140)
	m.set_side(PB.TelegraphSide.NORTH)
	m.set_gap_c(10.0)
	m.set_x(x)
	m.set_y(y)
	return m


func _cell(s, id: int, cells: Array, cols: int = 16, rows: int = 16):
	var m = s.add_telegraphs().new_cell()
	m.set_id(id)
	m.set_spawn_tick(100)
	m.set_telegraph_ticks(10)
	m.set_duration_ticks(20)
	m.set_grid_cols(cols)
	m.set_grid_rows(rows)
	m.set_cell_size(1.0)
	m.set_x(40.0)
	m.set_y(40.0)
	for c in cells:
		m.add_cells(c)
	return m


func _decode(s) -> WorldSnapshot:
	var back = PB.Snapshot.new()
	assert_eq(back.from_bytes(s.to_bytes()), PB.PB_ERR.NO_ERRORS)
	var snap := WorldSnapshot.new()
	SnapshotDecode.fill_world(snap, back, _catalog)
	return snap


func _shape_total(snap: WorldSnapshot) -> int:
	var n: int = 0
	for b in snap.beams:
		n += TelegraphGeometry.beam_count(b) * 2
	for e in snap.echoes:
		n += e.wire_origins.size() * (1 + e.wire_angles.size())
	n += snap.walls.size() * 2
	for h in snap.hazards:
		n += maxi(h.cells.size(), 1)
	n += snap.tethers.size() * 3
	return n



func _ledger_item() -> ItemState:
	var it := ItemState.new()
	it.drop_id = "cap-1"
	it.slot = ItemState.SLOT_WEAPON
	it.base_id = "lumen_rod"
	it.display_base = "Lumen Rod"
	it.tier = 4
	it.location = ItemState.LOC_INVENTORY
	return it


func _hearth_snap() -> WorldSnapshot:
	var snap := WorldSnapshot.new()
	snap.zone_known = true
	snap.is_town = true
	snap.zone_id = LocalSim.ZONE_HEARTH
	return snap


func test_a_frame_just_over_the_size_limit_is_dropped() -> void:
	assert_eq(SnapshotDecode.MAX_SNAPSHOT_BYTES, 131072, "128 KiB")
	var big := PackedByteArray()
	big.resize(SnapshotDecode.MAX_SNAPSHOT_BYTES + 1)
	assert_false(SnapshotDecode.accept_message_bytes(big))
	assert_push_error("SnapshotDecode: snapshot dropped")
	assert_false(SnapshotDecode.accept_message_bytes(big), "logged once, still dropped")
	assert_push_error_count(1)


func test_a_frame_just_under_the_size_limit_is_accepted() -> void:
	var under := PackedByteArray()
	under.resize(SnapshotDecode.MAX_SNAPSHOT_BYTES - 1)
	assert_true(SnapshotDecode.accept_message_bytes(under))
	var at_cap := PackedByteArray()
	at_cap.resize(SnapshotDecode.MAX_SNAPSHOT_BYTES)
	assert_true(SnapshotDecode.accept_message_bytes(at_cap))
	assert_true(SnapshotDecode.accept_message_bytes(PackedByteArray()))
	assert_push_error_count(0)


func test_lobby_client_does_not_parse_an_oversized_frame() -> void:
	var client := LobbyClient.new()
	add_child_autofree(client)
	var big := PackedByteArray()
	big.resize(SnapshotDecode.MAX_SNAPSHOT_BYTES + 1)
	client._on_packet(big)
	assert_eq(client.last_snapshot, null)
	assert_eq(client.last_tick, 0)
	assert_push_error("SnapshotDecode: snapshot dropped")
	var msg = PB.ServerMessage.new()
	msg.new_snapshot().set_tick(9)
	client._on_packet(msg.to_bytes())
	assert_eq(client.last_tick, 9)
	assert_not_null(client.last_snapshot)


func test_ledger_client_does_not_parse_an_oversized_frame() -> void:
	var ui := GearUiSettings.load_default()
	ui.ledger_commands["sell"] = true
	var c := LedgerClient.new(ui, Callable())
	var pending: Dictionary = c.request_sell(_ledger_item(), _hearth_snap())
	assert_true(bool(pending["ok"]))
	var rid: int = int(pending["request_id"])
	assert_true(c.has_pending(rid))
	var big := PackedByteArray()
	big.resize(SnapshotDecode.MAX_SNAPSHOT_BYTES + 1)
	var res: Dictionary = c.handle_server_bytes(big)
	assert_false(bool(res["ok"]))
	assert_true(bool(res["ignored"]))
	assert_push_error("SnapshotDecode: snapshot dropped")
	assert_true(c.has_pending(rid), "pending row is unchanged")
	# A normal-sized non-ledger frame is still accepted for parse and ignored.
	var tiny := PackedByteArray([0xff, 0xff, 0xff])
	var again: Dictionary = c.handle_server_bytes(tiny)
	assert_true(bool(again["ignored"]))
	assert_true(c.has_pending(rid))


func test_telegraph_shapes_stay_within_the_shared_budget() -> void:
	var s = _snap_msg(110)
	# Each echo at the origin and angle caps costs 16 * (1 + 64) = 1040.
	# 24 of them would overflow MAX_TELEGRAPH_SHAPES (2048).
	var origins: Array = []
	for i in range(TelegraphDecode.MAX_ECHO_ORIGINS):
		origins.append(float(i))
		origins.append(float(i))
	var angles: Array = []
	for i in range(TelegraphDecode.MAX_ECHO_ANGLES):
		angles.append(float(i) * 0.01)
	for i in range(24):
		_echo(s, 10 + i, origins, angles)
	var snap := _decode(s)
	assert_eq(snap.echoes.size(), 1, "one packed echo fills most of the budget")
	assert_lte(_shape_total(snap), TelegraphDecode.MAX_TELEGRAPH_SHAPES)
	# A later small mark still fits in the remaining budget.
	var mixed = _snap_msg(110)
	_echo(mixed, 10, origins, angles)
	_wall(mixed, 1, 5.0, 6.0)
	var both := _decode(mixed)
	assert_eq(both.echoes.size(), 1)
	assert_eq(both.walls.size(), 1)
	assert_lte(_shape_total(both), TelegraphDecode.MAX_TELEGRAPH_SHAPES)


func test_nearer_valid_telegraphs_are_kept_ahead_of_farther_ones() -> void:
	var s = _snap_msg(110)
	_set_own(s, 0.0, 0.0)
	# 24 far walls, then a near beam. The beam is kept; one far wall is not.
	for i in range(24):
		_wall(s, 100 + i, 80.0, 80.0)
	_beam(s, 7, 1.0, 1.0)
	var snap := _decode(s)
	assert_eq(snap.beams.size(), 1)
	assert_eq(snap.beams[0].id, 7)
	assert_eq(snap.walls.size(), 23)
	assert_eq(snap.echoes.size() + snap.hazards.size() + snap.tethers.size(), 0)


func test_valid_entries_past_the_first_24_are_still_considered() -> void:
	var s = _snap_msg(110)
	# 24 entries with an unknown pattern, then a valid wall.
	for i in range(24):
		_beam(s, 1 + i, 5.0, 5.0, "no_such_pattern")
	_wall(s, 50, 6.0, 6.0)
	var snap := _decode(s)
	assert_eq(snap.beams.size(), 0)
	assert_eq(snap.walls.size(), 1)
	assert_eq(snap.walls[0].emission_id, 50)
	assert_push_error("DataCatalog: unknown id no_such_pattern")


func test_an_echo_with_an_unknown_pattern_id_is_skipped_and_logged() -> void:
	var s = _snap_msg(110)
	_echo(s, 3, [1.0, 2.0], [0.0], "no_such_echo")
	assert_eq(_decode(s).echoes.size(), 0)
	assert_push_error("DataCatalog: unknown id no_such_echo")
	assert_push_error_count(1)


func test_an_echo_with_a_non_echo_pattern_id_is_skipped() -> void:
	var s = _snap_msg(110)
	_echo(s, 3, [1.0, 2.0], [0.0], "regent_sweep")
	assert_eq(_decode(s).echoes.size(), 0)
	assert_push_error_count(0)


func test_an_echo_with_a_catalog_echo_pattern_is_kept() -> void:
	var s = _snap_msg(110)
	_echo(s, 3, [1.0, 2.0], [0.0], "cantor_echo")
	var snap := _decode(s)
	assert_eq(snap.echoes.size(), 1)
	assert_eq(snap.echoes[0].pattern_id, "cantor_echo")


func test_a_pattern_id_over_the_length_limit_is_skipped_and_logged_once() -> void:
	var long_id := "x".repeat(TelegraphDecode.MAX_PATTERN_ID_LEN + 1)
	var s = _snap_msg(110)
	_echo(s, 3, [1.0, 2.0], [0.0], long_id)
	_beam(s, 8, 2.0, 2.0, long_id)
	var snap := _decode(s)
	assert_eq(snap.echoes.size() + snap.beams.size(), 0)
	assert_push_error("TelegraphDecode: pattern id dropped (length limit %d)" % TelegraphDecode.MAX_PATTERN_ID_LEN)
	assert_push_error_count(1)
