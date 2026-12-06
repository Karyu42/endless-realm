extends GutTest
## Hearth portal board end to end: a joined client talks to a real host over
## the socket, and the arena's prompt and panel follow the player's position.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const VAULT := "hollowmere_vault"

var _host: LobbyHost
var _ui: LobbyUiSettings


func before_each() -> void:
	_ui = LobbyUiSettings.load_default()
	GameSession.board.reset()


func after_each() -> void:
	GameSession.start_solo()
	GameSession.board.reset()
	GameSession.clear_portal_error()
	if _host != null:
		_host.stop()
		_host = null


func _started(m_min: int = 100, m_max: int = 100) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	var s := LobbySettings.new()
	s.max_players = 4
	s.m100_min = m_min
	s.m100_max = m_max
	assert_eq(host.apply_settings(s), OK)
	assert_eq(host.start(), OK)
	return host


func _pump(pred: Callable) -> bool:
	for i in range(600):
		_host.run_tick()
		if GameSession.lobby_client != null:
			GameSession.lobby_client.poll()
		if pred.call():
			return true
		OS.delay_msec(5)
	return false


func _join(m_min: int = 100, m_max: int = 100) -> int:
	_host = _started(m_min, m_max)
	assert_eq(GameSession.start_client("ws://127.0.0.1:%d/ws" % _host.port), OK)
	assert_true(_pump(func() -> bool:
		return GameSession.lobby_client.player_id != 0 and _host.players.size() == 1 and _host.players[0].in_sim))
	return GameSession.lobby_client.player_id


func _stand(id: int, at: Vector2) -> void:
	var p := _host._find_player(id)
	_host.hearth.sim.place_player(p.sim_id, at.x, at.y)


func _wait_debounce() -> void:
	OS.delay_msec(BoardClient.LIST_DEBOUNCE_MSEC + 50)


# --- availability ---------------------------------------------------------------

func test_solo_has_no_board_session() -> void:
	GameSession.start_solo()
	assert_false(GameSession.board_available())
	assert_false(GameSession.request_board_list())
	assert_false(GameSession.request_open_board_portal())


func test_a_joined_client_has_a_board_session() -> void:
	_join()
	assert_true(GameSession.board_available())


func test_leaving_the_session_clears_the_board() -> void:
	_join()
	GameSession.board.accept_list({"dungeons": [VAULT], "portals": []}, GameSession.catalog)
	GameSession.start_solo()
	assert_eq(GameSession.board.dungeons.size(), 0)
	assert_false(GameSession.board_available())


# --- joined client against a real host ----------------------------------------------

func test_list_at_the_board_fills_the_dungeons() -> void:
	var id := _join()
	_stand(id, LobbyHost.HEARTH_BOARD + Vector2(-1.0, 0.0))
	var before := GameSession.board.list_seq
	assert_true(GameSession.request_board_list())
	assert_true(_pump(func() -> bool: return GameSession.board.list_seq != before))
	assert_true(GameSession.board.dungeons.has(VAULT))
	assert_eq(GameSession.board.selected_dungeon, GameSession.board.dungeons[0])
	assert_false(GameSession.board.is_pending(Time.get_ticks_msec()))


func test_open_at_the_board_adds_an_entry_and_the_opened_line() -> void:
	var id := _join(50, 150)
	_stand(id, LobbyHost.HEARTH_BOARD + Vector2(-1.0, 0.0))
	GameSession.board.accept_list({"dungeons": [VAULT], "portals": []}, GameSession.catalog)
	GameSession.board.set_m100(125)
	assert_true(GameSession.request_open_board_portal())
	assert_true(_pump(func() -> bool: return GameSession.board.status == BoardClient.STATUS_OPENED))
	assert_eq(int(GameSession.board.last_open["m100"]), 125, "the picked multiplier went to the host")
	assert_eq(String(GameSession.board.last_open["dungeon_id"]), VAULT)
	_wait_debounce()
	assert_true(_pump(func() -> bool: return not GameSession.board.entries.is_empty()), "the list refreshed after the open")
	assert_eq(int(GameSession.board.entries[0]["m100"]), 125)
	assert_eq(GameSession.portal_error_text, "", "a board refusal or success never shows as a portal error")


func test_a_second_open_is_refused_with_the_packed_copy() -> void:
	var id := _join()
	_stand(id, LobbyHost.HEARTH_BOARD + Vector2(-1.0, 0.0))
	GameSession.board.accept_list({"dungeons": [VAULT], "portals": []}, GameSession.catalog)
	assert_true(GameSession.request_open_board_portal())
	assert_true(_pump(func() -> bool: return GameSession.board.status == BoardClient.STATUS_OPENED))
	assert_true(_pump(func() -> bool: return not GameSession.board.is_pending(Time.get_ticks_msec())), "the list refresh after the open answers")
	assert_true(GameSession.request_open_board_portal())
	assert_true(_pump(func() -> bool: return GameSession.board.status == BoardClient.STATUS_ERROR))
	assert_eq(GameSession.board.error_code, PB.ErrorCode.OPEN_PORTAL_LIMIT)
	assert_eq(GameSession.board.status_text(_ui), _ui.error_message(PB.ErrorCode.OPEN_PORTAL_LIMIT))
	assert_eq(GameSession.portal_error_text, "", "the board owns its refusal")


func test_a_multiplier_the_lobby_refuses_shows_the_packed_copy() -> void:
	var id := _join()
	_stand(id, LobbyHost.HEARTH_BOARD + Vector2(-1.0, 0.0))
	GameSession.board.accept_list({"dungeons": [VAULT], "portals": []}, GameSession.catalog)
	GameSession.board.set_m100(150)
	assert_true(GameSession.request_open_board_portal())
	assert_true(_pump(func() -> bool: return GameSession.board.status != BoardClient.STATUS_NONE))
	assert_eq(GameSession.board.error_code, PB.ErrorCode.MULTIPLIER_NOT_ALLOWED, "the default lobby allows M 1.00 only")
	assert_eq(GameSession.board.status_text(_ui), _ui.error_message(PB.ErrorCode.MULTIPLIER_NOT_ALLOWED))


func test_out_of_range_reads_as_step_closer() -> void:
	var id := _join()
	_stand(id, Vector2(2.0, 14.0))
	assert_true(GameSession.request_board_list())
	assert_true(_pump(func() -> bool: return GameSession.board.status == BoardClient.STATUS_ERROR))
	assert_eq(GameSession.board.error_code, PB.ErrorCode.COMMAND_NOT_ALLOWED)
	assert_eq(GameSession.board.status_text(_ui), _ui.text("board_out_of_range"))
	assert_eq(GameSession.portal_error_text, "")


func test_an_error_with_no_board_request_still_reaches_the_portal_line() -> void:
	_join()
	GameSession.lobby_client.error_received.emit(PB.ErrorCode.INSTANCE_FULL, "")
	assert_eq(GameSession.portal_error_text, _ui.error_message(PB.ErrorCode.INSTANCE_FULL))
	assert_eq(GameSession.board.status, BoardClient.STATUS_NONE)


func test_requests_are_dropped_before_the_session_has_a_player() -> void:
	var client := LobbyClient.new()
	add_child_autofree(client)
	assert_false(client.request_board_list())
	assert_false(client.send_open_board_portal(VAULT, 100))


func test_the_client_decodes_the_host_replies_into_signals() -> void:
	var client := LobbyClient.new()
	add_child_autofree(client)
	watch_signals(client)
	var msg = PB.ServerMessage.new()
	var list = msg.new_board_portal_list()
	list.add_dungeons().set_dungeon_id(VAULT)
	client._on_packet(msg.to_bytes())
	assert_signal_emitted(client, "board_list_received")
	var ok_msg = PB.ServerMessage.new()
	var ok = ok_msg.new_open_board_portal_ok()
	ok.set_portal_id(4)
	ok.set_dungeon_id(VAULT)
	ok.set_m100(100)
	client._on_packet(ok_msg.to_bytes())
	assert_signal_emitted_with_parameters(client, "board_open_ok", [{"portal_id": 4, "dungeon_id": VAULT, "m100": 100}])


# --- listen host -----------------------------------------------------------------------

func test_the_listen_host_lists_from_its_own_hearth_snapshot() -> void:
	_host = _started()
	GameSession.lobby_host = _host
	var snap := WorldSnapshot.new()
	var p := PortalSnapshot.new()
	p.id = 3
	p.kind = PortalSnapshot.KIND_ENTER
	p.dungeon_id = VAULT
	p.m100 = 100
	snap.portals = [p]
	GameSession.curr_snapshot = snap
	assert_true(GameSession.board_available())
	assert_true(GameSession.request_board_list())
	assert_eq(GameSession.board.entries.size(), 1)
	assert_true(GameSession.board.dungeons.has(VAULT))
	GameSession.lobby_host = null


# --- arena -----------------------------------------------------------------------------------

func _hearth_snapshot(at: Vector2) -> WorldSnapshot:
	var s := WorldSnapshot.new()
	s.zone_known = true
	s.is_town = true
	s.zone_id = LocalSim.ZONE_HEARTH
	s.player_max_hp = 100
	s.player_hp = 100
	s.player_x = at.x
	s.player_y = at.y
	return s


func _arena() -> Node2D:
	var arena: Node2D = load("res://src/render/arena.gd").new()
	add_child_autofree(arena)
	return arena


func test_prompt_range_is_the_packed_one_at_the_board() -> void:
	var arena := _arena()
	var board: Vector2 = LobbyHost.HEARTH_BOARD
	GameSession.curr_snapshot = _hearth_snapshot(board + Vector2(1.4, 0.0))
	assert_true(arena._board_in_prompt_range())
	GameSession.curr_snapshot = _hearth_snapshot(board + Vector2(1.6, 0.0))
	assert_false(arena._board_in_prompt_range(), "more than 1.5 tiles")
	assert_true(arena._board_in_accept_range(), "inside the host's 2.0")
	GameSession.curr_snapshot = _hearth_snapshot(board + Vector2(2.1, 0.0))
	assert_false(arena._board_in_accept_range())


func test_the_board_is_only_in_the_hearth() -> void:
	var arena := _arena()
	var s := _hearth_snapshot(LobbyHost.HEARTH_BOARD)
	s.is_town = false
	s.zone_id = "wilds"
	GameSession.curr_snapshot = s
	assert_false(arena._board_in_prompt_range())


func test_a_viewer_with_no_position_is_not_told_it_is_near() -> void:
	var arena := _arena()
	var s := _hearth_snapshot(LobbyHost.HEARTH_BOARD)
	s.player_max_hp = 0
	GameSession.curr_snapshot = s
	assert_false(arena._board_in_prompt_range(), "a joined client's snapshot has no position yet")


func test_the_prompt_names_the_board_in_range() -> void:
	var arena := _arena()
	GameSession.curr_snapshot = _hearth_snapshot(LobbyHost.HEARTH_BOARD + Vector2(1.0, 0.0))
	arena._update_hud()
	assert_eq(arena._prompt.text, _ui.text("board_prompt"))
	assert_true(arena._prompt.visible)


func test_interact_at_the_board_opens_the_panel() -> void:
	var arena := _arena()
	GameSession.curr_snapshot = _hearth_snapshot(LobbyHost.HEARTH_BOARD + Vector2(1.0, 0.0))
	assert_false(arena._board_panel.is_open())
	arena._board_interact()
	assert_true(arena._board_panel.is_open())


func test_interact_away_from_the_board_does_nothing() -> void:
	var arena := _arena()
	GameSession.curr_snapshot = _hearth_snapshot(Vector2(2.0, 2.0))
	arena._board_interact()
	assert_false(arena._board_panel.is_open())


func test_solo_panel_says_it_needs_a_hosted_session() -> void:
	var arena := _arena()
	GameSession.start_solo()
	GameSession.curr_snapshot = _hearth_snapshot(LobbyHost.HEARTH_BOARD + Vector2(1.0, 0.0))
	arena._board_interact()
	arena._update_board()
	var status := arena._board_panel.find_child("Status", true, false) as Label
	assert_eq(status.text, _ui.text("board_needs_host"))


func test_walking_out_of_range_closes_the_panel() -> void:
	var arena := _arena()
	GameSession.curr_snapshot = _hearth_snapshot(LobbyHost.HEARTH_BOARD + Vector2(1.0, 0.0))
	arena._board_interact()
	assert_true(arena._board_panel.is_open())
	GameSession.curr_snapshot = _hearth_snapshot(LobbyHost.HEARTH_BOARD + Vector2(3.0, 0.0))
	arena._update_board()
	assert_false(arena._board_panel.is_open())


func test_leaving_the_hearth_closes_the_panel() -> void:
	var arena := _arena()
	GameSession.curr_snapshot = _hearth_snapshot(LobbyHost.HEARTH_BOARD + Vector2(1.0, 0.0))
	arena._board_interact()
	var s := _hearth_snapshot(LobbyHost.HEARTH_BOARD)
	s.is_town = false
	s.zone_id = "wilds"
	GameSession.curr_snapshot = s
	arena._update_board()
	assert_false(arena._board_panel.is_open())


func test_a_portal_in_reach_takes_the_press_before_the_board() -> void:
	var arena := _arena()
	var board: Vector2 = LobbyHost.HEARTH_BOARD
	var s := _hearth_snapshot(board + Vector2(1.0, 0.0))
	var portal := PortalSnapshot.new()
	portal.id = 5
	portal.kind = PortalSnapshot.KIND_ENTER
	portal.dungeon_id = VAULT
	portal.x = board.x + 1.0
	portal.y = board.y
	s.portals = [portal]
	GameSession.curr_snapshot = s
	arena._board_interact()
	assert_false(arena._board_panel.is_open(), "the nearer entrance gets the interact")


func test_a_viewer_with_no_position_gets_the_board_button_in_the_hearth() -> void:
	var arena := _arena()
	var s := _hearth_snapshot(Vector2.ZERO)
	s.player_max_hp = 0
	GameSession.curr_snapshot = s
	arena._update_board()
	assert_true(arena._board_btn.visible)
	arena._on_board_button()
	assert_true(arena._board_panel.is_open())
	arena._update_board()
	assert_true(arena._board_panel.is_open(), "no position, so range is the host's call")
	assert_false(arena._board_btn.visible)


func test_the_board_button_is_hidden_when_the_position_is_known() -> void:
	var arena := _arena()
	GameSession.curr_snapshot = _hearth_snapshot(Vector2(2.0, 2.0))
	arena._update_board()
	assert_false(arena._board_btn.visible)


func test_own_position_near_the_board_shows_the_prompt() -> void:
	var arena := _arena()
	var s := _hearth_snapshot(Vector2.ZERO)
	s.player_max_hp = 0
	s.player_x = 0.0
	s.player_y = 0.0
	s.own_position_known = true
	s.own_x = LobbyHost.HEARTH_BOARD.x + 1.0
	s.own_y = LobbyHost.HEARTH_BOARD.y
	GameSession.curr_snapshot = s
	assert_true(arena._board_position_known(s))
	assert_true(arena._board_in_prompt_range())
	arena._update_hud()
	assert_eq(arena._prompt.text, _ui.text("board_prompt"))
	assert_true(arena._prompt.visible)
	arena._update_board()
	assert_false(arena._board_btn.visible, "the E prompt replaces the fallback button")
	arena._board_interact()
	assert_true(arena._board_panel.is_open())


func test_own_position_out_of_range_hides_the_button() -> void:
	var arena := _arena()
	var s := _hearth_snapshot(Vector2.ZERO)
	s.player_max_hp = 0
	s.own_position_known = true
	s.own_x = 2.0
	s.own_y = 2.0
	GameSession.curr_snapshot = s
	assert_true(arena._board_position_known(s))
	assert_false(arena._board_in_prompt_range())
	arena._update_board()
	assert_false(arena._board_btn.visible, "position is known, so no fallback button")
	arena._board_interact()
	assert_false(arena._board_panel.is_open())


func test_unset_own_position_keeps_the_fallback_button() -> void:
	var arena := _arena()
	var s := _hearth_snapshot(LobbyHost.HEARTH_BOARD)
	s.player_max_hp = 0
	s.own_position_known = false
	GameSession.curr_snapshot = s
	assert_false(arena._board_position_known(s))
	assert_false(arena._board_in_prompt_range())
	arena._update_board()
	assert_true(arena._board_btn.visible)


func test_walking_away_via_own_position_closes_the_panel() -> void:
	var arena := _arena()
	var s := _hearth_snapshot(Vector2.ZERO)
	s.player_max_hp = 0
	s.own_position_known = true
	s.own_x = LobbyHost.HEARTH_BOARD.x + 1.0
	s.own_y = LobbyHost.HEARTH_BOARD.y
	GameSession.curr_snapshot = s
	arena._board_interact()
	assert_true(arena._board_panel.is_open())
	s.own_x = LobbyHost.HEARTH_BOARD.x + 3.0
	arena._update_board()
	assert_false(arena._board_panel.is_open())


func test_a_joined_client_decodes_own_position_from_the_host() -> void:
	var id := _join()
	_stand(id, LobbyHost.HEARTH_BOARD + Vector2(-1.0, 0.0))
	assert_true(_pump(func() -> bool:
		if GameSession.source == null or GameSession.lobby_client == null:
			return false
		if GameSession.lobby_client.last_snapshot == null:
			return false
		if not GameSession.lobby_client.last_snapshot.has_own_position():
			return false
		GameSession.curr_snapshot = GameSession.source.snapshot()
		return GameSession.curr_snapshot.own_position_known
	), "the host snapshot carries the viewer's position")
	var snap := GameSession.curr_snapshot
	assert_almost_eq(snap.own_x, LobbyHost.HEARTH_BOARD.x - 1.0, 0.05)
	assert_almost_eq(snap.own_y, LobbyHost.HEARTH_BOARD.y, 0.05)
	var arena := _arena()
	assert_true(arena._board_in_prompt_range())
	arena._update_board()
	assert_false(arena._board_btn.visible)
	arena._update_hud()
	assert_eq(arena._prompt.text, _ui.text("board_prompt"))


func test_the_list_tells_a_joined_client_the_lobby_multiplier_range() -> void:
	var id := _join(80, 120)
	_stand(id, LobbyHost.HEARTH_BOARD + Vector2(-1.0, 0.0))
	var before := GameSession.board.list_seq
	assert_true(GameSession.request_board_list())
	assert_true(_pump(func() -> bool: return GameSession.board.list_seq != before))
	assert_eq(GameSession.board.m100_min, 80)
	assert_eq(GameSession.board.m100_max, 120)
	GameSession.board.set_m100(150)
	assert_eq(GameSession.board.m100, 120)


func test_the_board_button_uses_the_packed_touch_size() -> void:
	var arena := _arena()
	var want: float = maxf(_ui.min_target_mm / 25.4 * _ui.dpi(), 24.0)
	assert_gte(arena._board_btn.custom_minimum_size.y, want - 0.01)
	assert_gte(arena._board_btn.custom_minimum_size.x, want - 0.01)
	assert_eq(arena._board_btn.custom_minimum_size, Vector2(arena._board_touch_px(), arena._board_touch_px()))


func test_an_unrelated_error_during_a_board_request_stays_on_the_portal_line() -> void:
	_join()
	GameSession.board.accept_list({"dungeons": [VAULT], "portals": []}, GameSession.catalog)
	assert_true(GameSession.board.begin_open(Time.get_ticks_msec()))
	GameSession.lobby_client.error_received.emit(PB.ErrorCode.JOIN_REFUSED, "")
	assert_eq(GameSession.portal_error_text, _ui.error_message(PB.ErrorCode.JOIN_REFUSED))
	assert_true(GameSession.board.is_pending(Time.get_ticks_msec()), "the open is still waiting")
	assert_eq(GameSession.board.status, BoardClient.STATUS_NONE)

