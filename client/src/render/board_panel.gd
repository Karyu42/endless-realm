class_name BoardPanel
extends PanelContainer
## Hearth portal board: the live board entrances, a dungeon choice, the level
## multiplier picker, Refresh and Open. It shows a BoardClient and raises
## signals; the arena sends the requests. Without a hosted session it only
## says that the board needs one. Nothing here blocks movement or the world.

signal refresh_requested
signal open_requested
signal closed
## The multiplier picker was used (onboarding beat 12 can listen).
signal multiplier_adjusted

var board: BoardClient = null
var hosted: bool = false

var _ui: LobbyUiSettings
var _title: Label
var _status: Label
var _list: ItemList
var _dungeon_row: HBoxContainer
var _dungeon: OptionButton
var _m_row: HBoxContainer
var _m_label: Label
var _minus: Button
var _plus: Button
var _value: Label
var _refresh: Button
var _open: Button
var _close: Button
var _seen_list_seq: int = -1
var _built: bool = false


func _ready() -> void:
	_build()
	visible = false


func setup(b: BoardClient, ui: LobbyUiSettings = null) -> void:
	board = b
	_ui = ui if ui != null else LobbyUiSettings.load_default()
	_build()
	_seen_list_seq = -1
	sync(hosted)


func is_open() -> bool:
	return visible


func open_panel() -> void:
	if not _built:
		_build()
	visible = true
	if hosted:
		refresh_requested.emit()
	sync(hosted)


func close_panel() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


## Redraw from the board state. Cheap: the list is rebuilt only when it changed.
func sync(is_hosted: bool, now_msec: int = -1) -> void:
	hosted = is_hosted
	if not _built or board == null or _ui == null or not _ui.is_valid():
		return
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	_title.text = _ui.text("board_title")
	_refresh.text = _ui.text("board_refresh")
	_open.text = _ui.text("board_open")
	_close.text = _ui.text("board_close")
	if not hosted:
		_status.text = _ui.text("board_needs_host")
		_status.visible = true
		_list.visible = false
		_dungeon_row.visible = false
		_m_row.visible = false
		_refresh.visible = false
		_open.visible = false
		return
	_list.visible = true
	_dungeon_row.visible = true
	_refresh.visible = true
	_open.visible = true
	_m_row.visible = board.picker_enabled()
	if _seen_list_seq != board.list_seq:
		_seen_list_seq = board.list_seq
		_fill_list()
		_fill_dungeons()
	var pending: bool = board.is_pending(now_msec)
	var text: String = ""
	if pending:
		text = _ui.text("board_waiting")
	else:
		text = board.status_text(_ui)
	if text == "" and board.dungeons.is_empty() and board.list_seq > 0:
		text = _ui.text("board_no_dungeons")
	_status.text = text
	_status.visible = text != ""
	_refresh.disabled = pending
	_open.disabled = pending or board.selected_dungeon == ""
	_value.text = _ui.text("board_m_value") % (float(board.m100) / 100.0)
	_minus.disabled = not board.picker_enabled() or board.m100 <= board.m100_min
	_plus.disabled = not board.picker_enabled() or board.m100 >= board.m100_max


func _fill_list() -> void:
	_list.clear()
	if board.entries.is_empty():
		var i: int = _list.add_item(_ui.text("board_empty"))
		_list.set_item_disabled(i, true)
		return
	for e in board.entries:
		_list.add_item(board.row_text(e, _ui))


func _fill_dungeons() -> void:
	_dungeon.clear()
	var pick: int = -1
	for i in board.dungeons.size():
		var id: String = board.dungeons[i]
		_dungeon.add_item(board.display_name(id), i)
		_dungeon.set_item_metadata(i, id)
		if id == board.selected_dungeon:
			pick = i
	if pick >= 0:
		_dungeon.select(pick)


func _on_dungeon_selected(index: int) -> void:
	if board == null or index < 0 or index >= _dungeon.item_count:
		return
	board.select_dungeon(String(_dungeon.get_item_metadata(index)))
	sync(hosted)


func _on_minus() -> void:
	_nudge(-1)


func _on_plus() -> void:
	_nudge(1)


func _nudge(steps: int) -> void:
	if board == null:
		return
	board.nudge_m(steps)
	multiplier_adjusted.emit()
	sync(hosted)


func _on_refresh() -> void:
	refresh_requested.emit()


func _on_open() -> void:
	open_requested.emit()


func _target_px() -> float:
	if _ui == null or not _ui.is_valid():
		return 48.0
	return maxf(_ui.min_target_mm / 25.4 * _ui.dpi(), 24.0)


func _build() -> void:
	if _built:
		return
	if _ui == null:
		_ui = LobbyUiSettings.load_default()
	_built = true
	name = "BoardPanel"
	custom_minimum_size = Vector2(340.0, 0.0)
	var box := VBoxContainer.new()
	add_child(box)
	_title = Label.new()
	_title.name = "Title"
	box.add_child(_title)
	_status = Label.new()
	_status.name = "Status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)
	_list = ItemList.new()
	_list.name = "Entries"
	_list.custom_minimum_size = Vector2(0.0, 96.0)
	_list.select_mode = ItemList.SELECT_SINGLE
	box.add_child(_list)
	_dungeon_row = HBoxContainer.new()
	_dungeon_row.name = "DungeonRow"
	var dl := Label.new()
	dl.text = _ui.text("board_dungeon_label") if _ui.is_valid() else ""
	_dungeon_row.add_child(dl)
	_dungeon = OptionButton.new()
	_dungeon.name = "Dungeon"
	_dungeon.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dungeon.custom_minimum_size = Vector2(0.0, _target_px())
	_dungeon.item_selected.connect(_on_dungeon_selected)
	_dungeon_row.add_child(_dungeon)
	box.add_child(_dungeon_row)
	_m_row = HBoxContainer.new()
	_m_row.name = "MultiplierRow"
	var ml := Label.new()
	ml.text = _ui.text("board_m_label") if _ui.is_valid() else ""
	_m_row.add_child(ml)
	_minus = Button.new()
	_minus.name = "MultiplierDown"
	_minus.text = "−"
	_minus.custom_minimum_size = Vector2(_target_px(), _target_px())
	_minus.pressed.connect(_on_minus)
	_m_row.add_child(_minus)
	_value = Label.new()
	_value.name = "MultiplierValue"
	_value.custom_minimum_size = Vector2(64.0, 0.0)
	_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_m_row.add_child(_value)
	_plus = Button.new()
	_plus.name = "MultiplierUp"
	_plus.text = "+"
	_plus.custom_minimum_size = Vector2(_target_px(), _target_px())
	_plus.pressed.connect(_on_plus)
	_m_row.add_child(_plus)
	box.add_child(_m_row)
	var buttons := HBoxContainer.new()
	box.add_child(buttons)
	_refresh = Button.new()
	_refresh.name = "Refresh"
	_refresh.custom_minimum_size = Vector2(0.0, _target_px())
	_refresh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_refresh.pressed.connect(_on_refresh)
	buttons.add_child(_refresh)
	_open = Button.new()
	_open.name = "Open"
	_open.custom_minimum_size = Vector2(0.0, _target_px())
	_open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_open.pressed.connect(_on_open)
	buttons.add_child(_open)
	_close = Button.new()
	_close.name = "Close"
	_close.custom_minimum_size = Vector2(0.0, _target_px())
	_close.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_close.pressed.connect(close_panel)
	buttons.add_child(_close)
