class_name HintBanner
extends Control
## Non-blocking onboarding banner. The world does not pause; movement, fire,
## abilities and interact keep working (onboarding.md §2). Dismiss skips the
## visible line. "Hide hints" skips every remaining skippable beat.

var presenter: HintPresenter = null
var _label: Label
var _dismiss: Button
var _hide_all: Button


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_INHERIT
	anchor_left = 0.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_left = 16.0
	offset_right = -16.0
	offset_top = 16.0
	offset_bottom = 96.0
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(box)
	_label = Label.new()
	_label.name = "HintText"
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_label)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	_dismiss = Button.new()
	_dismiss.name = "Dismiss"
	_dismiss.text = "Dismiss"
	_dismiss.mouse_filter = Control.MOUSE_FILTER_STOP
	_dismiss.pressed.connect(_on_dismiss)
	row.add_child(_dismiss)
	_hide_all = Button.new()
	_hide_all.name = "HideHints"
	_hide_all.text = "Hide hints"
	_hide_all.mouse_filter = Control.MOUSE_FILTER_STOP
	_hide_all.pressed.connect(_on_hide_all)
	row.add_child(_hide_all)
	refresh()


## Sit the banner along the bottom edge, clear of the top-left HUD column.
func dock_bottom() -> void:
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_top = -120.0
	offset_bottom = -24.0


func bind(p: HintPresenter) -> void:
	if presenter != null and presenter.hint_changed.is_connected(refresh):
		presenter.hint_changed.disconnect(refresh)
	presenter = p
	if presenter != null:
		presenter.hint_changed.connect(refresh)
	refresh()


func refresh() -> void:
	if _label == null:
		return
	var text := presenter.visible_text() if presenter != null else ""
	visible = text != ""
	_label.text = text
	if _dismiss != null:
		_dismiss.visible = presenter != null and presenter.has_visible_hint() and not presenter.active_line_unskippable()
	if _hide_all != null:
		_hide_all.visible = presenter != null and not presenter.hide_hints


func _on_dismiss() -> void:
	if presenter != null:
		presenter.dismiss()


func _on_hide_all() -> void:
	if presenter != null:
		presenter.hide_all_hints()
