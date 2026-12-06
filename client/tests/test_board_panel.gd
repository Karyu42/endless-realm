extends GutTest
## Hearth portal board panel: hosted and not hosted states, the list, the
## multiplier picker and the buttons.

const VAULT := "hollowmere_vault"

var _ui: LobbyUiSettings
var _catalog: DataCatalog
var _board: BoardClient
var _panel: BoardPanel


func before_all() -> void:
	_catalog = DataCatalog.load_default()


func before_each() -> void:
	_ui = LobbyUiSettings.load_default()
	_board = BoardClient.new()
	_board.configure(_catalog.scaling)
	_panel = BoardPanel.new()
	add_child_autofree(_panel)
	_panel.setup(_board, _ui)


func _node(n: String) -> Node:
	return _panel.find_child(n, true, false)


func _listing(rows: int = 1) -> Dictionary:
	var portals: Array = []
	for i in rows:
		portals.append({
			"portal_id": 10 + i, "dungeon_id": VAULT, "m100": 100, "base_level": 10,
			"content_level": 10, "capacity": 8, "admitted_count": i, "closed": false,
			"found": false, "expire_tick": 0, "instance": 0,
		})
	return {"dungeons": [VAULT], "portals": portals}


func test_starts_closed() -> void:
	assert_false(_panel.is_open())


func test_without_a_hosted_session_it_says_so_and_offers_nothing() -> void:
	_panel.open_panel()
	assert_true(_panel.is_open())
	var status := _node("Status") as Label
	assert_eq(status.text, _ui.text("board_needs_host"))
	assert_true(status.visible)
	assert_false((_node("Entries") as Control).visible)
	assert_false((_node("Open") as Control).visible)
	assert_false((_node("Refresh") as Control).visible)
	assert_false((_node("MultiplierRow") as Control).visible)
	assert_true((_node("Close") as Control).visible, "it can always be closed")


func test_opening_when_not_hosted_asks_for_no_list() -> void:
	watch_signals(_panel)
	_panel.open_panel()
	assert_signal_not_emitted(_panel, "refresh_requested")


func test_opening_when_hosted_asks_for_the_list() -> void:
	_panel.hosted = true
	watch_signals(_panel)
	_panel.open_panel()
	assert_signal_emitted(_panel, "refresh_requested")


func test_hosted_shows_rows_dungeons_and_the_picker() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list(_listing(2), _catalog)
	_panel.sync(true)
	var list := _node("Entries") as ItemList
	assert_true(list.visible)
	assert_eq(list.item_count, 2)
	assert_true(list.get_item_text(0).contains("E10"))
	var dungeon := _node("Dungeon") as OptionButton
	assert_eq(dungeon.item_count, 1)
	assert_eq(dungeon.get_item_text(0), _catalog.dungeon(VAULT).name)
	assert_true((_node("MultiplierRow") as Control).visible)
	assert_eq((_node("MultiplierValue") as Label).text, "×1.00")
	assert_false((_node("Open") as Button).disabled)


func test_an_empty_board_says_so() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list(_listing(0), _catalog)
	_panel.sync(true)
	var list := _node("Entries") as ItemList
	assert_eq(list.item_count, 1)
	assert_eq(list.get_item_text(0), _ui.text("board_empty"))
	assert_true(list.is_item_disabled(0))


func test_no_dungeons_says_so_and_open_is_off() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list({"dungeons": [], "portals": []}, _catalog)
	_panel.sync(true)
	assert_eq((_node("Status") as Label).text, _ui.text("board_no_dungeons"))
	assert_true((_node("Open") as Button).disabled)


func test_multiplier_buttons_step_the_picker_and_clamp_at_the_ends() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list(_listing(), _catalog)
	_panel.sync(true)
	watch_signals(_panel)
	(_node("MultiplierUp") as Button).pressed.emit()
	assert_eq(_board.m100, 100 + _board.m100_step)
	assert_eq((_node("MultiplierValue") as Label).text, "×%.2f" % (float(_board.m100) / 100.0))
	assert_signal_emitted(_panel, "multiplier_adjusted")
	for i in 100:
		(_node("MultiplierUp") as Button).pressed.emit()
	assert_eq(_board.m100, _board.m100_max)
	assert_true((_node("MultiplierUp") as Button).disabled)
	assert_false((_node("MultiplierDown") as Button).disabled)
	for i in 200:
		(_node("MultiplierDown") as Button).pressed.emit()
	assert_eq(_board.m100, _board.m100_min)
	assert_true((_node("MultiplierDown") as Button).disabled)


func test_picking_a_dungeon_selects_it() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list({"dungeons": [VAULT, "zz_other"], "portals": []}, _catalog)
	_panel.sync(true)
	var dungeon := _node("Dungeon") as OptionButton
	dungeon.item_selected.emit(1)
	assert_eq(_board.selected_dungeon, "zz_other")


func test_open_and_refresh_buttons_raise_requests() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list(_listing(), _catalog)
	_panel.sync(true)
	watch_signals(_panel)
	(_node("Open") as Button).pressed.emit()
	assert_signal_emitted(_panel, "open_requested")
	(_node("Refresh") as Button).pressed.emit()
	assert_signal_emitted(_panel, "refresh_requested")


func test_a_pending_request_shows_waiting_and_locks_the_buttons() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list(_listing(), _catalog)
	var now := 10000
	assert_true(_board.begin_open(now))
	_panel.sync(true, now + 1)
	assert_eq((_node("Status") as Label).text, _ui.text("board_waiting"))
	assert_true((_node("Open") as Button).disabled)
	assert_true((_node("Refresh") as Button).disabled)
	_panel.sync(true, now + BoardClient.PENDING_MSEC)
	assert_false((_node("Open") as Button).disabled, "a lost reply does not lock the panel")


func test_a_refusal_shows_its_copy() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list(_listing(), _catalog)
	_board.begin_open(0)
	assert_true(_board.take_refusal(BoardClient.PB.ErrorCode.INSTANCE_FULL, 1))
	_panel.sync(true, 2)
	assert_eq((_node("Status") as Label).text, _ui.text("board_full"))


func test_success_shows_the_opened_line() -> void:
	_panel.hosted = true
	_panel.open_panel()
	_board.accept_list(_listing(), _catalog)
	_board.begin_open(0)
	_board.accept_open_ok({"portal_id": 3, "dungeon_id": VAULT, "m100": 100})
	_panel.sync(true, 2)
	assert_eq((_node("Status") as Label).text, _ui.text("board_open_ok"))


func test_close_hides_and_signals_once() -> void:
	_panel.open_panel()
	watch_signals(_panel)
	(_node("Close") as Button).pressed.emit()
	assert_false(_panel.is_open())
	assert_signal_emit_count(_panel, "closed", 1)
	_panel.close_panel()
	assert_signal_emit_count(_panel, "closed", 1, "closing a closed panel does nothing")


func test_touch_targets_follow_the_packed_minimum() -> void:
	var want: float = maxf(_ui.min_target_mm / 25.4 * _ui.dpi(), 24.0)
	assert_gte((_node("Open") as Button).custom_minimum_size.y, want - 0.01)
	assert_gte((_node("MultiplierUp") as Button).custom_minimum_size.x, want - 0.01)
