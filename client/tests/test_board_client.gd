extends GutTest
## Hearth portal board model: picker bounds, pending request, list, refusals.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const VAULT := "hollowmere_vault"

var _ui: LobbyUiSettings
var _catalog: DataCatalog
var _b: BoardClient


func before_all() -> void:
	_catalog = DataCatalog.load_default()


func before_each() -> void:
	_ui = LobbyUiSettings.load_default()
	_b = BoardClient.new()
	_b.configure(_catalog.scaling)


func _listing() -> Dictionary:
	return {
		"dungeons": [VAULT, "alpha_dungeon"],
		"portals": [{
			"portal_id": 7, "dungeon_id": VAULT, "m100": 125, "base_level": 10,
			"content_level": 12, "capacity": 8, "admitted_count": 3, "closed": false,
			"found": false, "expire_tick": 900, "instance": 0,
		}],
	}


# --- picker ----------------------------------------------------------------

func test_picker_uses_the_packed_portal_range() -> void:
	var sc := _catalog.scaling
	assert_true(_b.picker_enabled())
	assert_eq(_b.m100_min, sc.portal_m100_min)
	assert_eq(_b.m100_max, sc.portal_m100_max)
	assert_eq(_b.m100_step, sc.portal_m100_step)
	assert_eq(_b.m100, 100, "default is M 1.00")


func test_nudge_moves_by_whole_steps_and_clamps() -> void:
	_b.nudge_m(1)
	assert_eq(_b.m100, 100 + _b.m100_step)
	_b.nudge_m(-3)
	assert_eq(_b.m100, 100 - 2 * _b.m100_step)
	_b.nudge_m(1000)
	assert_eq(_b.m100, _b.m100_max)
	_b.nudge_m(-1000)
	assert_eq(_b.m100, _b.m100_min)


func test_set_m100_snaps_down_to_a_step() -> void:
	_b.set_m100(103)
	assert_eq(_b.m100 % _b.m100_step, 0)
	assert_eq(_b.m100, 100)
	_b.set_m100(10000)
	assert_eq(_b.m100, _b.m100_max)


func test_lobby_range_narrows_the_picker() -> void:
	_b.configure(_catalog.scaling, 80, 120)
	assert_eq(_b.m100_min, 80)
	assert_eq(_b.m100_max, 120)
	_b.nudge_m(1000)
	assert_eq(_b.m100, 120)
	_b.configure(_catalog.scaling, 83, 117)
	assert_eq(_b.m100_min, 85, "rounded in to a whole step")
	assert_eq(_b.m100_max, 115)


func test_a_lobby_range_with_no_step_inside_turns_the_picker_off() -> void:
	_b.configure(_catalog.scaling, 101, 104)
	assert_false(_b.picker_enabled())
	_b.nudge_m(1)
	assert_eq(_b.m100, 100, "no picker, no change")


func test_no_scaling_means_no_picker() -> void:
	var b := BoardClient.new()
	b.configure(null)
	assert_false(b.picker_enabled())


# --- list ------------------------------------------------------------------

func test_accept_list_fills_rows_names_and_selects_the_first_dungeon() -> void:
	_b.accept_list(_listing(), _catalog)
	assert_eq(_b.dungeons.size(), 2)
	assert_eq(_b.entries.size(), 1)
	assert_eq(_b.selected_dungeon, VAULT)
	assert_eq(_b.display_name(VAULT), _catalog.dungeon(VAULT).name)
	assert_eq(_b.display_name("alpha_dungeon"), "alpha_dungeon", "an unknown id shows as itself")
	assert_eq(_b.list_seq, 1)


func test_refresh_keeps_a_still_valid_selection() -> void:
	_b.accept_list(_listing(), _catalog)
	assert_true(_b.select_dungeon("alpha_dungeon"))
	_b.accept_list(_listing(), _catalog)
	assert_eq(_b.selected_dungeon, "alpha_dungeon")
	_b.accept_list({"dungeons": [VAULT], "portals": []}, _catalog)
	assert_eq(_b.selected_dungeon, VAULT, "falls back when the choice went away")
	_b.accept_list({"dungeons": [], "portals": []}, _catalog)
	assert_eq(_b.selected_dungeon, "")


func test_select_dungeon_refuses_an_unlisted_id() -> void:
	_b.accept_list(_listing(), _catalog)
	assert_false(_b.select_dungeon("nope"))
	assert_eq(_b.selected_dungeon, VAULT)


func test_row_text_shows_name_level_multiplier_and_fill() -> void:
	_b.accept_list(_listing(), _catalog)
	var text := _b.row_text(_b.entries[0], _ui)
	assert_true(text.contains(_catalog.dungeon(VAULT).name))
	assert_true(text.contains("E12"))
	assert_true(text.contains("×1.25"))
	assert_true(text.contains("3/8"))
	assert_false(text.contains(_ui.text("instance_closed")))


func test_row_text_marks_found_and_closed_entrances() -> void:
	_b.accept_list(_listing(), _catalog)
	var e: Dictionary = _b.entries[0].duplicate()
	e["found"] = true
	e["closed"] = true
	var text := _b.row_text(e, _ui)
	assert_true(text.contains(_ui.text("board_found")))
	assert_true(text.contains(_ui.text("instance_closed")))


func test_listing_from_a_snapshot_keeps_only_board_style_entrances() -> void:
	var snap := WorldSnapshot.new()
	var open := PortalSnapshot.new()
	open.id = 5
	open.kind = PortalSnapshot.KIND_ENTER
	open.dungeon_id = VAULT
	open.m100 = 110
	open.content_level = 11
	open.capacity = 8
	open.admitted_count = 2
	var door := PortalSnapshot.new()
	door.id = 6
	door.kind = PortalSnapshot.KIND_ENTER
	door.dungeon_id = VAULT
	door.persistent = true
	var gate := PortalSnapshot.new()
	gate.id = 9
	gate.kind = PortalSnapshot.KIND_EXIT
	gate.persistent = true
	snap.portals = [open, door, gate]
	var listing := BoardClient.listing_from_snapshot(snap, _catalog)
	var rows: Array = listing["portals"]
	assert_eq(rows.size(), 1, "the practice door and the gate are not board entrances")
	assert_eq(int((rows[0] as Dictionary)["portal_id"]), 5)
	assert_eq(int((rows[0] as Dictionary)["m100"]), 110)
	assert_true((listing["dungeons"] as Array).has(VAULT))


func test_proto_list_decodes_to_the_same_shape() -> void:
	var msg = PB.ServerMessage.new()
	var list = msg.new_board_portal_list()
	list.add_dungeons().set_dungeon_id(VAULT)
	var e = list.add_portals()
	e.set_portal_id(11)
	e.set_dungeon_id(VAULT)
	e.set_m100(150)
	e.set_base_level(10)
	e.set_content_level(15)
	e.set_capacity(8)
	e.set_admitted_count(1)
	e.set_closed(true)
	e.set_found(true)
	e.set_expire_tick(1234)
	e.set_instance(3)
	var back = PB.ServerMessage.new()
	assert_eq(back.from_bytes(msg.to_bytes()), PB.PB_ERR.NO_ERRORS)
	var out := SnapshotDecode.board_list_from_proto(back.get_board_portal_list())
	assert_eq(out["dungeons"], [VAULT])
	var row: Dictionary = (out["portals"] as Array)[0]
	assert_eq(int(row["portal_id"]), 11)
	assert_eq(int(row["m100"]), 150)
	assert_eq(int(row["content_level"]), 15)
	assert_eq(int(row["capacity"]), 8)
	assert_true(bool(row["closed"]))
	assert_true(bool(row["found"]))
	assert_eq(int(row["expire_tick"]), 1234)
	assert_eq(int(row["instance"]), 3)
	assert_eq(int(out["m100_min"]), 0, "absent list bounds decode as 0")
	assert_eq(int(out["m100_max"]), 0)


func test_proto_list_decodes_the_lobby_multiplier_range() -> void:
	var msg = PB.ServerMessage.new()
	var list = msg.new_board_portal_list()
	list.add_dungeons().set_dungeon_id(VAULT)
	list.set_m100_min(80)
	list.set_m100_max(120)
	var back = PB.ServerMessage.new()
	assert_eq(back.from_bytes(msg.to_bytes()), PB.PB_ERR.NO_ERRORS)
	var out := SnapshotDecode.board_list_from_proto(back.get_board_portal_list())
	assert_eq(int(out["m100_min"]), 80)
	assert_eq(int(out["m100_max"]), 120)


func test_list_bounds_clamp_the_picker() -> void:
	_b.set_m100(150)
	_b.accept_list({"dungeons": [VAULT], "portals": [], "m100_min": 80, "m100_max": 120}, _catalog)
	assert_eq(_b.m100_min, 80)
	assert_eq(_b.m100_max, 120)
	assert_eq(_b.m100, 120, "a value above the list max is clamped")
	_b.set_m100(50)
	assert_eq(_b.m100, 80)


func test_zero_or_absent_list_bounds_keep_scaling() -> void:
	var sc: SimScaling = _catalog.scaling
	_b.accept_list({"dungeons": [VAULT], "portals": []}, _catalog)
	assert_eq(_b.m100_min, sc.portal_m100_min)
	assert_eq(_b.m100_max, sc.portal_m100_max)
	_b.accept_list({"dungeons": [VAULT], "portals": [], "m100_min": 0, "m100_max": 0}, _catalog)
	assert_eq(_b.m100_min, sc.portal_m100_min)
	assert_eq(_b.m100_max, sc.portal_m100_max)
	_b.accept_list({"dungeons": [VAULT], "portals": [], "m100_min": 80, "m100_max": 120}, _catalog)
	assert_eq(_b.m100_min, 80)
	_b.accept_list({"dungeons": [VAULT], "portals": [], "m100_min": 0, "m100_max": 0}, _catalog)
	assert_eq(_b.m100_min, sc.portal_m100_min, "a later list with no bounds restores scaling")
	assert_eq(_b.m100_max, sc.portal_m100_max)


func test_list_bounds_do_not_drop_a_listen_host_lobby_range() -> void:
	_b.configure(_catalog.scaling, 80, 120)
	_b.accept_list({"dungeons": [VAULT], "portals": []}, _catalog)
	assert_eq(_b.m100_min, 80, "a snapshot listing has no bounds, so the lobby range stays")
	assert_eq(_b.m100_max, 120)


func test_own_position_decodes_when_set() -> void:
	var proto = PB.Snapshot.new()
	proto.set_tick(4)
	proto.set_zone_id("hearth")
	proto.set_is_town(true)
	var pos = proto.new_own_position()
	pos.set_x(8.0)
	pos.set_y(11.0)
	var snap := WorldSnapshot.new()
	SnapshotDecode.fill_world(snap, proto, _catalog)
	assert_true(snap.own_position_known)
	assert_almost_eq(snap.own_x, 8.0, 0.0001)
	assert_almost_eq(snap.own_y, 11.0, 0.0001)
	assert_eq(snap.player_max_hp, 0, "a remote snapshot still has no local vitals")


func test_own_position_is_cleared_when_the_field_is_unset() -> void:
	var proto = PB.Snapshot.new()
	proto.set_tick(4)
	var pos = proto.new_own_position()
	pos.set_x(8.0)
	pos.set_y(11.0)
	var snap := WorldSnapshot.new()
	SnapshotDecode.fill_world(snap, proto, _catalog)
	assert_true(snap.own_position_known)
	var later = PB.Snapshot.new()
	later.set_tick(5)
	SnapshotDecode.fill_world(snap, later, _catalog)
	assert_false(snap.own_position_known, "a reused snapshot drops a stale position")
	assert_eq(snap.own_x, 0.0)
	assert_eq(snap.own_y, 0.0)


# --- pending requests ---------------------------------------------------------

func test_refresh_is_debounced_to_the_host_window() -> void:
	assert_true(_b.begin_refresh(1000))
	_b.accept_list(_listing(), _catalog)
	assert_false(_b.begin_refresh(1000 + BoardClient.LIST_DEBOUNCE_MSEC - 1), "inside the host's repeat window")
	assert_true(_b.begin_refresh(1000 + BoardClient.LIST_DEBOUNCE_MSEC))


func test_a_pending_request_blocks_a_second_one_until_it_answers_or_times_out() -> void:
	_b.accept_list(_listing(), _catalog)
	assert_true(_b.begin_open(0))
	assert_true(_b.is_pending(1))
	assert_false(_b.begin_open(1))
	assert_false(_b.begin_refresh(2), "a list request waits for the open to answer")
	assert_false(_b.is_pending(BoardClient.PENDING_MSEC), "no reply for 4 s stops blocking")


func test_open_needs_a_selected_dungeon() -> void:
	assert_false(_b.begin_open(0))
	_b.accept_list(_listing(), _catalog)
	assert_true(_b.begin_open(0))


func test_open_ok_clears_pending_and_sets_the_status() -> void:
	_b.accept_list(_listing(), _catalog)
	_b.begin_open(0)
	_b.accept_open_ok({"portal_id": 7, "dungeon_id": VAULT, "m100": 100})
	assert_false(_b.is_pending(1))
	assert_eq(_b.status, BoardClient.STATUS_OPENED)
	assert_eq(_b.status_text(_ui), _ui.text("board_open_ok"))
	assert_eq(_b.opened_seq, 1)


func test_a_refusal_is_taken_only_while_a_request_is_pending() -> void:
	_b.accept_list(_listing(), _catalog)
	assert_false(_b.take_refusal(PB.ErrorCode.OPEN_PORTAL_LIMIT, 0), "nothing pending: another handler gets it")
	_b.begin_open(0)
	assert_true(_b.take_refusal(PB.ErrorCode.OPEN_PORTAL_LIMIT, 1))
	assert_false(_b.is_pending(2))
	assert_eq(_b.status, BoardClient.STATUS_ERROR)
	assert_eq(_b.status_text(_ui), _ui.error_message(PB.ErrorCode.OPEN_PORTAL_LIMIT))


func test_a_late_refusal_after_the_timeout_is_not_taken() -> void:
	_b.accept_list(_listing(), _catalog)
	_b.begin_open(0)
	assert_false(_b.take_refusal(PB.ErrorCode.OPEN_PORTAL_LIMIT, BoardClient.PENDING_MSEC))


func test_reset_clears_the_list_status_and_pending() -> void:
	_b.accept_list(_listing(), _catalog)
	_b.begin_open(0)
	_b.reset()
	assert_eq(_b.entries.size(), 0)
	assert_eq(_b.selected_dungeon, "")
	assert_false(_b.is_pending(1))
	assert_eq(_b.status_text(_ui), "")


# --- error copy ---------------------------------------------------------------

func test_refusal_copy_uses_the_packed_mapping_where_it_fits() -> void:
	for code in [PB.ErrorCode.OPEN_PORTAL_LIMIT, PB.ErrorCode.MULTIPLIER_NOT_ALLOWED, PB.ErrorCode.INSTANCE_NOT_FOUND]:
		assert_eq(BoardClient.refusal_text(code, _ui), _ui.error_message(code), "code %d" % code)
		assert_ne(BoardClient.refusal_text(code, _ui), "")


func test_range_and_full_refusals_name_the_board_not_a_portal() -> void:
	assert_eq(BoardClient.refusal_text(PB.ErrorCode.COMMAND_NOT_ALLOWED, _ui), _ui.text("board_out_of_range"))
	assert_ne(BoardClient.refusal_text(PB.ErrorCode.COMMAND_NOT_ALLOWED, _ui), _ui.error_message(PB.ErrorCode.COMMAND_NOT_ALLOWED))
	assert_eq(BoardClient.refusal_text(PB.ErrorCode.INSTANCE_FULL, _ui), _ui.text("board_full"))
	assert_ne(BoardClient.refusal_text(PB.ErrorCode.INSTANCE_FULL, _ui), _ui.error_message(PB.ErrorCode.INSTANCE_FULL))


func test_unmapped_codes_show_a_generic_fallback() -> void:
	for code in [PB.ErrorCode.ERROR_CODE_UNSPECIFIED, PB.ErrorCode.INVALID_MULTIPLIER, PB.ErrorCode.ALREADY_IN_INSTANCE]:
		var text := BoardClient.refusal_text(code, _ui)
		assert_eq(text, _ui.text("board_unknown_error"), "code %d" % code)
		assert_ne(text, "")
		assert_push_error("DataCatalog: unknown id %s" % ErrorCodes.catalog_id(code))


func test_a_pending_open_ignores_an_unrelated_error() -> void:
	_b.accept_list(_listing(), _catalog)
	assert_true(_b.begin_open(0))
	assert_false(_b.take_refusal(PB.ErrorCode.JOIN_REFUSED, 1), "JOIN_REFUSED is not a board-open refusal")
	assert_true(_b.is_pending(1), "the open is still waiting")
	assert_eq(_b.status, BoardClient.STATUS_NONE)
	assert_true(_b.take_refusal(PB.ErrorCode.INSTANCE_FULL, 2))
	assert_eq(_b.status, BoardClient.STATUS_ERROR)


func test_a_pending_list_only_takes_a_range_refusal() -> void:
	assert_true(_b.begin_refresh(0))
	assert_false(_b.take_refusal(PB.ErrorCode.INSTANCE_FULL, 1), "INSTANCE_FULL answers an open, not a list")
	assert_false(_b.take_refusal(PB.ErrorCode.OPEN_PORTAL_LIMIT, 1))
	assert_true(_b.is_pending(1))
	assert_true(_b.take_refusal(PB.ErrorCode.COMMAND_NOT_ALLOWED, 2))
	assert_eq(_b.error_code, PB.ErrorCode.COMMAND_NOT_ALLOWED)
	assert_eq(_b.status_text(_ui), _ui.text("board_out_of_range"))


func test_board_strings_are_all_packed() -> void:
	for key in ["board_title", "board_prompt", "board_open_prompt", "board_needs_host", "board_refresh",
			"board_open", "board_close", "board_waiting", "board_empty", "board_open_ok",
			"board_dungeon_label", "board_m_label", "board_m_value", "board_entry", "board_found",
			"board_out_of_range", "board_full", "board_no_dungeons", "board_unknown_error"]:
		assert_ne(_ui.text(key), "", key)


func test_reset_puts_the_multiplier_back_to_one() -> void:
	_b.set_m100(150)
	_b.reset()
	assert_eq(_b.m100, 100)
