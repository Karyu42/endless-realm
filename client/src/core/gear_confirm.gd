class_name GearConfirm
extends RefCounted
## Confirm rules for the destructive ledger actions (Sell, Salvage).
## One press or tap never fires. Desktop: hold the key for hold_ms on the
## same selected item; letting go early or changing the selection cancels with
## no effect. Android: the first tap arms the button, a second tap on the same
## item inside the window fires; expiry or a selection change disarms it.
## Times come from the caller (msec), so tests inject a clock.

const ACTION_SELL := "sell"
const ACTION_SALVAGE := "salvage"

var hold_ms: int = 0
var tap_window_ms: int = 0

var _hold_action: String = ""
var _hold_uid: String = ""
var _hold_start: int = 0
## After a fire or a cancel the key must be released before a new hold starts.
var _needs_release: bool = false
var _armed_action: String = ""
var _armed_uid: String = ""
var _armed_at: int = 0


func _init(hold: int = 0, window: int = 0) -> void:
	hold_ms = hold
	tap_window_ms = window


static func is_confirm_action(action: String) -> bool:
	return action == ACTION_SELL or action == ACTION_SALVAGE


## Call once per frame with whether the Sell and Salvage keys are down and
## which item is selected. Returns the action ("sell" or "salvage") on the
## single frame its hold completes, otherwise "". After a fire or a cancel the
## keys must be let go before a new hold can start.
func hold_step(sell_down: bool, salvage_down: bool, uid: String, now_msec: int) -> String:
	if hold_ms < 1:
		return ""
	if not sell_down and not salvage_down:
		_clear_hold()
		_needs_release = false
		return ""
	if sell_down and salvage_down:
		_clear_hold()
		_needs_release = true
		return ""
	var action: String = ACTION_SELL if sell_down else ACTION_SALVAGE
	if uid == "":
		_clear_hold()
		_needs_release = true
		return ""
	if _needs_release:
		return ""
	if _hold_action == "":
		_hold_action = action
		_hold_uid = uid
		_hold_start = now_msec
		return ""
	if _hold_action != action or _hold_uid != uid:
		_clear_hold()
		_needs_release = true
		return ""
	if now_msec - _hold_start >= hold_ms:
		_clear_hold()
		_needs_release = true
		return action
	return ""


func is_holding() -> bool:
	return _hold_action != ""


func hold_action() -> String:
	return _hold_action


func hold_uid() -> String:
	return _hold_uid


## 0..1 fill for the ring on the selected item.
func hold_progress(now_msec: int) -> float:
	if _hold_action == "" or hold_ms < 1:
		return 0.0
	return clampf(float(now_msec - _hold_start) / float(hold_ms), 0.0, 1.0)


func cancel_hold() -> void:
	if _hold_action != "":
		# After a cancel the key must be released before a new hold starts.
		_needs_release = true
	_clear_hold()


## One tap on the Sell or Salvage button. Returns true only for the second tap
## on the same item and action inside the window. The first tap (and any tap
## after the window ended, or on another item or action) just arms.
func tap(action: String, uid: String, now_msec: int) -> bool:
	if not is_confirm_action(action) or tap_window_ms < 1 or uid == "":
		return false
	if _armed_action == action and _armed_uid == uid and now_msec - _armed_at < tap_window_ms:
		_disarm()
		return true
	_armed_action = action
	_armed_uid = uid
	_armed_at = now_msec
	return false


## True while the button for this action and item shows "Tap again".
func is_armed(action: String, uid: String, now_msec: int) -> bool:
	return _armed_action == action and _armed_uid == uid and uid != "" \
		and now_msec - _armed_at < tap_window_ms


func disarm() -> void:
	_disarm()


## The selection moved to another item (or none): cancel a hold and disarm.
func note_selection(uid: String) -> void:
	if _hold_action != "" and _hold_uid != uid:
		_clear_hold()
		_needs_release = true
	if _armed_action != "" and _armed_uid != uid:
		_disarm()


func _clear_hold() -> void:
	_hold_action = ""
	_hold_uid = ""
	_hold_start = 0


func _disarm() -> void:
	_armed_action = ""
	_armed_uid = ""
	_armed_at = 0
