extends GutTest
## Sell / Salvage confirm rules in isolation: hold on desktop, second tap on Android.

const HOLD := 600
const WINDOW := 3000


func _c() -> GearConfirm:
	return GearConfirm.new(HOLD, WINDOW)


func test_a_single_press_frame_never_fires() -> void:
	var c := _c()
	assert_eq(c.hold_step(true, false, "a", 0), "")
	assert_eq(c.hold_step(false, false, "a", 16), "")
	assert_eq(c.hold_step(false, true, "a", 32), "")
	assert_eq(c.hold_step(false, false, "a", 48), "")


func test_hold_fires_at_exactly_the_hold_time_and_only_once() -> void:
	var c := _c()
	assert_eq(c.hold_step(true, false, "a", 100), "")
	assert_eq(c.hold_step(true, false, "a", 100 + HOLD - 1), "")
	assert_eq(c.hold_step(true, false, "a", 100 + HOLD), "sell")
	assert_eq(c.hold_step(true, false, "a", 100 + HOLD + 10), "", "no repeat while held")
	assert_eq(c.hold_step(true, false, "a", 100 + HOLD * 4), "", "still none")
	assert_eq(c.hold_step(false, false, "a", 100 + HOLD * 4 + 1), "")
	assert_eq(c.hold_step(true, false, "a", 5000), "")
	assert_eq(c.hold_step(true, false, "a", 5000 + HOLD), "sell", "a fresh hold after release fires again")


func test_salvage_is_its_own_action() -> void:
	var c := _c()
	c.hold_step(false, true, "a", 0)
	assert_eq(c.hold_action(), "salvage")
	assert_eq(c.hold_step(false, true, "a", HOLD), "salvage")


func test_release_before_the_time_cancels() -> void:
	var c := _c()
	c.hold_step(true, false, "a", 0)
	assert_true(c.is_holding())
	assert_eq(c.hold_step(false, false, "a", HOLD - 1), "")
	assert_false(c.is_holding())
	assert_eq(c.hold_progress(HOLD - 1), 0.0)
	# The next press starts from zero.
	c.hold_step(true, false, "a", HOLD)
	assert_eq(c.hold_step(true, false, "a", HOLD + HOLD - 1), "")


func test_selection_change_cancels_and_needs_a_release() -> void:
	var c := _c()
	c.hold_step(true, false, "a", 0)
	assert_eq(c.hold_step(true, false, "b", 300), "")
	assert_false(c.is_holding())
	assert_eq(c.hold_step(true, false, "b", 300 + HOLD * 2), "", "still held from before the change")
	c.hold_step(false, false, "b", 2000)
	c.hold_step(true, false, "b", 2001)
	assert_eq(c.hold_step(true, false, "b", 2001 + HOLD), "sell")


func test_note_selection_cancels_a_hold() -> void:
	var c := _c()
	c.hold_step(true, false, "a", 0)
	c.note_selection("b")
	assert_false(c.is_holding())
	assert_eq(c.hold_step(true, false, "b", HOLD * 2), "")


func test_no_selection_never_holds() -> void:
	var c := _c()
	assert_eq(c.hold_step(true, false, "", 0), "")
	assert_eq(c.hold_step(true, false, "", HOLD * 2), "")
	assert_false(c.is_holding())


func test_progress_fills_to_one() -> void:
	var c := _c()
	c.hold_step(true, false, "a", 1000)
	assert_eq(c.hold_progress(1000), 0.0)
	assert_almost_eq(c.hold_progress(1000 + HOLD / 2), 0.5, 0.001)
	assert_eq(c.hold_progress(1000 + HOLD * 3), 1.0)


func test_first_tap_arms_and_second_inside_the_window_confirms() -> void:
	var c := _c()
	assert_false(c.tap("sell", "a", 0))
	assert_true(c.is_armed("sell", "a", 1))
	assert_false(c.is_armed("salvage", "a", 1))
	assert_true(c.tap("sell", "a", WINDOW - 1))
	assert_false(c.is_armed("sell", "a", WINDOW - 1), "confirming spends the arm")
	assert_false(c.tap("sell", "a", WINDOW), "a third tap arms again")


func test_tap_window_ends_at_exactly_the_window() -> void:
	var c := _c()
	c.tap("salvage", "a", 500)
	assert_true(c.is_armed("salvage", "a", 500 + WINDOW - 1))
	assert_false(c.is_armed("salvage", "a", 500 + WINDOW))
	assert_false(c.tap("salvage", "a", 500 + WINDOW), "expired: arms again, no confirm")
	assert_true(c.tap("salvage", "a", 500 + WINDOW + 10))


func test_other_item_or_button_or_selection_change_disarms() -> void:
	var c := _c()
	c.tap("sell", "a", 0)
	assert_false(c.tap("sell", "b", 10))
	assert_false(c.tap("salvage", "b", 20))
	c.tap("sell", "b", 30)
	c.note_selection("c")
	assert_false(c.is_armed("sell", "b", 40))
	assert_false(c.tap("sell", "b", 50))


func test_unknown_actions_and_empty_items_never_fire() -> void:
	var c := _c()
	assert_false(c.tap("tier_up", "a", 0))
	assert_false(c.tap("tier_up", "a", 1))
	assert_false(c.tap("sell", "", 0))
	assert_false(c.tap("sell", "", 1))
	assert_false(GearConfirm.is_confirm_action("tier_up"))


func test_release_after_cancel_is_required_before_a_new_hold() -> void:
	var c := _c()
	c.hold_step(true, false, "a", 0)
	assert_true(c.is_holding())
	c.cancel_hold()
	assert_false(c.is_holding())
	assert_eq(c.hold_step(true, false, "a", HOLD * 2), "", "still held after cancel: no new hold")
	assert_false(c.is_holding())
	c.hold_step(false, false, "a", HOLD * 2 + 1)
	c.hold_step(true, false, "a", HOLD * 2 + 2)
	assert_eq(c.hold_step(true, false, "a", HOLD * 2 + 2 + HOLD), "sell")
