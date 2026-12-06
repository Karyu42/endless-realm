extends GutTest
## Onboarding hint presenter and packed copy (docs/design/onboarding.md GE-1).


func _def() -> OnboardingDef:
	var def := OnboardingDef.load_default()
	assert_true(def.is_valid(), "onboarding pack must load")
	return def


func _presenter() -> HintPresenter:
	return HintPresenter.new(_def())


func test_packed_copy_exists() -> void:
	assert_true(FileAccess.file_exists("res://data/onboarding.json"))


func test_rows_cover_every_beat_and_optional() -> void:
	var def := _def()
	var want: PackedStringArray = [
		"hearth_spawn", "class_pick", "movement", "aim_fire", "ability", "gate",
		"first_band", "first_loot", "first_death", "first_return", "first_portal",
		"portal_multiplier", "vendor_first", "stash_first", "focus_low",
	]
	assert_eq(def.beats.size(), want.size())
	for i in want.size():
		assert_eq(String(def.beats[i]["id"]), want[i], "beat order in the pack")
	assert_eq(def.ordered_beats().size(), 6)
	assert_eq(String(def.ordered_beats()[0]["id"]), "hearth_spawn")
	assert_eq(String(def.ordered_beats()[5]["id"]), "gate")


func test_desktop_and_android_strings_match_the_design() -> void:
	var def := _def()
	assert_eq(def.text("hearth_spawn", "prompt", false), "This is the Hearth. You're safe here — nothing can harm you.")
	assert_eq(def.text("hearth_spawn", "prompt", true), "This is the Hearth. You're safe here — nothing can harm you.")
	assert_eq(def.text("movement", "prompt", false), "Move with WASD. Walk a short way across the Hearth.")
	assert_eq(def.text("movement", "prompt", true), "Use the left stick to move. Walk a short way across the Hearth.")
	assert_eq(def.text("aim_fire", "prompt", false), "Aim with the mouse. Hold the left button to fire. Shots in the Hearth deal no damage.")
	assert_eq(def.text("aim_fire", "prompt", true), "Aim with the right stick. Hold it to fire. Shots in the Hearth deal no damage.")
	assert_eq(def.text("ability", "prompt", false), "Press Space or the right button to use your ability. It spends Focus, even here.")
	assert_eq(def.text("ability", "prompt", true), "Press the ability button to use your ability. It spends Focus, even here.")
	assert_eq(def.text("first_loot", "drop", false), "A drop. Walk over and press E to pick it up, then equip it from your bag.")
	assert_eq(def.text("first_loot", "drop", true), "A drop. Walk over and tap to pick it up, then equip it from your bag.")
	assert_true(def.line("class_pick", "creation")["unskippable"])
	assert_true(def.line("gate", "refused_touch")["shows_after_skip"])


func test_one_hint_at_a_time_and_replacement() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	assert_eq(p.active_beat_id, "hearth_spawn")
	assert_true(p.visible_text().begins_with("This is the Hearth."))
	# An event-triggered beat may arrive out of clock order and replaces the banner.
	assert_true(p.offer("first_band", "band"))
	assert_eq(p.active_beat_id, "first_band")
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_SHOWN, "replaced beat stays shown, not completed")
	assert_false(p.visible_text().begins_with("This is the Hearth."))
	assert_true(p.visible_text().begins_with("Enemies here are near your level."))


func test_already_done_completes_with_no_prompt() -> void:
	var p := _presenter()
	assert_false(p.offer("hearth_spawn", "prompt", true))
	assert_false(p.has_visible_hint())
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_COMPLETE)
	assert_false(p.offer("hearth_spawn"), "a completed beat never shows again")


func test_dismiss_skips_and_does_not_show_again() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	p.dismiss()
	assert_false(p.has_visible_hint())
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_SKIPPED)
	assert_false(p.offer("hearth_spawn"))


func test_class_creation_line_cannot_be_dismissed() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	p.complete()
	assert_true(p.offer("class_pick", "creation"))
	p.dismiss()
	assert_true(p.has_visible_hint(), "creation cannot be skipped")
	assert_eq(p.line_state("class_pick", "creation"), HintPresenter.STATE_SHOWN)
	p.complete()
	assert_eq(p.line_state("class_pick", "creation"), HintPresenter.STATE_COMPLETE)
	assert_false(p.has_visible_hint())


func test_beats_one_to_six_are_offered_in_order() -> void:
	var p := _presenter()
	# Creation is before first spawn (onboarding §3) and is not gated on beat 1.
	assert_true(p.offer("class_pick", "creation"))
	p.complete("class_pick", "creation")
	assert_true(p.is_terminal("class_pick"), "optional class_pick lines do not hold the beat open")
	assert_eq(p.line_state("class_pick", "hardcore_mode"), HintPresenter.STATE_UNSEEN)
	assert_eq(p.line_state("class_pick", "hearth_change"), HintPresenter.STATE_UNSEEN)
	assert_false(p.offer("movement"), "movement waits for beat 1, not beat 2")
	assert_true(p.offer("hearth_spawn"))
	p.complete()
	assert_true(p.offer("movement"), "movement opens once beat 1 is terminal")
	p.complete()
	assert_true(p.offer("aim_fire"))
	p.complete()
	assert_true(p.offer("ability"))
	p.complete()
	assert_true(p.offer("gate", "pre_cross"))


func test_creation_can_be_offered_before_beat_one() -> void:
	var p := _presenter()
	assert_true(p.offer("class_pick", "creation"), "creation is before first spawn")
	assert_eq(p.active_beat_id, "class_pick")
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_UNSEEN)
	# Beat 1 is not gated on beat 2.
	assert_true(p.offer("hearth_spawn"))
	assert_eq(p.active_beat_id, "hearth_spawn")


func test_movement_opens_after_beat_one_and_creation_alone() -> void:
	var p := _presenter()
	assert_false(p.offer("movement"), "beat 1 is still open")
	assert_true(p.offer("class_pick", "creation"))
	p.complete("class_pick", "creation")
	assert_true(p.is_terminal("class_pick"))
	assert_false(p.offer("movement"), "creation alone does not open movement")
	assert_true(p.offer("hearth_spawn"))
	p.complete()
	assert_true(p.offer("movement"), "unused hardcore_mode and hearth_change do not block movement")


func test_movement_opens_after_beat_one_when_class_pick_was_never_offered() -> void:
	var p := _presenter()
	assert_eq(p.state_of("class_pick"), HintPresenter.STATE_UNSEEN)
	assert_true(p.offer("hearth_spawn"))
	p.complete()
	assert_eq(p.state_of("class_pick"), HintPresenter.STATE_UNSEEN, "creation was never offered")
	assert_true(p.offer("movement"), "class_pick is not a prerequisite of movement")
	assert_eq(p.state_of("class_pick"), HintPresenter.STATE_UNSEEN)
	var q := _presenter()
	assert_true(q.offer("hearth_spawn"))
	q.dismiss()
	assert_true(q.offer("movement"), "a skipped beat 1 opens movement with class_pick unseen")


func test_gate_events_ignore_beat_order_and_other_lines_are_refused() -> void:
	var p := _presenter()
	assert_true(p.offer_gate_event("refused_touch"), "beats 1-5 are still open")
	p.dismiss()
	assert_true(p.offer_gate_event("refused_touch"), "shows again after a skip")
	assert_false(p.offer_gate_event("pre_cross"), "only the touch and crossing lines")
	assert_false(p.offer_gate_event("nope"))
	assert_true(p.offer_gate_event("first_crossing"))
	assert_eq(p.line_state("gate", "pre_cross"), HintPresenter.STATE_UNSEEN)


func test_hide_hints_skips_remaining_but_not_creation() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	p.hide_all_hints()
	assert_false(p.has_visible_hint())
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_SKIPPED)
	assert_eq(p.state_of("movement"), HintPresenter.STATE_SKIPPED)
	assert_eq(p.line_state("class_pick", "creation"), HintPresenter.STATE_UNSEEN)
	assert_true(p.offer("class_pick", "creation"), "the creation step still shows")
	assert_false(p.offer("movement"))


func test_refused_touch_can_show_after_the_gate_hint_is_skipped() -> void:
	var p := _presenter()
	_pass_ordered_through(p, "ability")
	assert_true(p.offer("gate", "pre_cross"))
	p.dismiss()
	assert_eq(p.line_state("gate", "pre_cross"), HintPresenter.STATE_SKIPPED)
	# Dismissing the approach hint does not close the beat: the first-crossing
	# line is still open. The cooldown line still shows on a refused touch.
	assert_true(p.offer("gate", "refused_touch"), "cooldown line still shows after a skip")
	assert_eq(p.visible_text(), "The Gate won't let you through for a few seconds.")


func test_placeholders_fill_fee_and_level() -> void:
	var p := _presenter()
	assert_true(p.offer("first_death", "fee_paid", false, {"fee": 7}))
	assert_eq(p.visible_text(), "You fell. You'll return to the Hearth in 3 seconds. A fee of 7 Glint was taken from your banked wallet.")
	p.complete()
	assert_true(p.offer("first_band", "level_up"))
	assert_eq(p.visible_text(), "You reached level 2. Your health and power grew. There is no level cap.")
	# The same form is reused for a later first-session level-up by offering again
	# with a new {level} before the line is completed.
	assert_true(p.offer("first_band", "level_up", false, {"level": 3}))
	assert_eq(p.visible_text(), "You reached level 3. Your health and power grew. There is no level cap.")


func test_fee_and_level_placeholders_take_host_integers_only() -> void:
	# {fee} and {level} are host-provided integers (GE-4). The presenter does
	# not compute them, and a non-integer value is not interpolated.
	var packed := _def().text("first_death", "fee_paid", false)
	assert_true(packed.contains("{fee}"), "pack placeholder is {fee}")
	assert_false(packed.contains("{n}"))
	var fee_bad := _presenter()
	assert_true(fee_bad.offer("first_death", "fee_paid", false, {"fee": "12"}))
	assert_true(fee_bad.visible_text().contains("{fee}"), "non-integer fee is left unfilled")
	assert_false(fee_bad.visible_text().contains("12"))
	var fee_ok := _presenter()
	assert_true(fee_ok.offer("first_death", "fee_paid", false, {"fee": 12}))
	assert_true(fee_ok.visible_text().contains("12"))
	assert_false(fee_ok.visible_text().contains("{fee}"))
	var level_bad := _presenter()
	assert_true(level_bad.offer("first_band", "level_up", false, {"level": "3"}))
	assert_true(level_bad.visible_text().contains("{level}"), "non-integer level is left unfilled")


func test_presenter_never_blocks_the_world() -> void:
	var p := _presenter()
	p.offer("hearth_spawn")
	assert_false(p.blocks_world())
	p.hide_all_hints()
	assert_false(p.blocks_world())


func test_banner_is_non_blocking_and_wires_dismiss() -> void:
	var p := _presenter()
	var banner := HintBanner.new()
	add_child_autoqfree(banner)
	banner.bind(p)
	assert_true(p.offer("hearth_spawn"))
	assert_true(banner.visible)
	assert_eq(banner.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	var dismiss: Button = banner.find_child("Dismiss", true, false) as Button
	assert_not_null(dismiss)
	assert_eq(dismiss.mouse_filter, Control.MOUSE_FILTER_STOP)
	dismiss.pressed.emit()
	assert_false(p.has_visible_hint())
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_SKIPPED)
	assert_false(banner.visible)


func test_banner_hide_hints_button() -> void:
	var p := _presenter()
	var banner := HintBanner.new()
	add_child_autoqfree(banner)
	banner.bind(p)
	p.offer("hearth_spawn")
	var hide_btn: Button = banner.find_child("HideHints", true, false) as Button
	assert_not_null(hide_btn)
	hide_btn.pressed.emit()
	assert_true(p.hide_hints)
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_SKIPPED)
	assert_false(banner.visible)


func _pass_ordered_through(p: HintPresenter, last_id: String) -> void:
	for beat in p.def.ordered_beats():
		var bid := String(beat["id"])
		for item in beat["lines"]:
			var line: Dictionary = item
			var lid := String(line["id"])
			if bool(line.get("shows_after_skip", false)):
				continue
			if p.offer(bid, lid):
				p.complete(bid, lid)
			elif p.line_state(bid, lid) == HintPresenter.STATE_UNSEEN:
				p.offer(bid, lid, true)
		if bid == last_id:
			return


# --- gate approach: beat 6's second trigger -------------------------------------

func test_gate_approach_offers_beat_six_with_earlier_beats_open() -> void:
	var p := _presenter()
	assert_false(p.offer(HintPresenter.GATE_BEAT, HintPresenter.GATE_APPROACH_LINE), "in-order trigger is closed")
	assert_true(p.offer_gate_approach())
	assert_eq(p.active_beat_id, "gate")
	assert_eq(p.visible_text(), "The Gate leads to the Wilds. Walk through when you're ready.")
	assert_false(p.offer("movement"), "beats 1-5 keep their own order")


func test_gate_approach_fires_once_per_character() -> void:
	var p := _presenter()
	assert_true(p.offer_gate_approach())
	p.dismiss()
	assert_false(p.offer_gate_approach(), "already skipped")
	var q := _presenter()
	assert_true(q.offer_gate_approach())
	assert_false(q.offer_gate_approach(), "already shown")


func test_gate_approach_when_already_crossed_has_no_prompt() -> void:
	var p := _presenter()
	assert_false(p.offer_gate_approach(true))
	assert_false(p.has_visible_hint())
	assert_eq(p.line_state("gate", "pre_cross"), HintPresenter.STATE_COMPLETE)


func test_gate_approach_near_uses_the_four_tile_range() -> void:
	var layout := HearthLayout.load_default()
	assert_true(layout.is_valid())
	var gate: Vector2 = layout.landmark("gate")["pos"]
	var p := _presenter()
	assert_false(p.offer_gate_approach_near(gate + Vector2(4.01, 0.0), layout), "outside arms, does not fire")
	assert_true(p.gate_approach_armed())
	assert_false(p.has_visible_hint())
	assert_true(p.offer_gate_approach_near(gate + Vector2(3.99, 0.0), layout), "back inside after arming")
	assert_eq(p.active_beat_id, "gate")
	assert_false(p.offer_gate_approach_near(gate, null), "no layout, no trigger")


func test_gate_approach_arrival_does_not_arm_or_fire() -> void:
	var layout := HearthLayout.load_default()
	assert_true(layout.is_valid())
	var gate: Vector2 = layout.landmark("gate")["pos"]
	var arrival: Vector2 = layout.arrival
	assert_true(arrival.distance_to(gate) <= HintPresenter.GATE_APPROACH_RANGE, "packed arrival is inside the range")
	var p := _presenter()
	assert_false(p.offer_gate_approach_near(arrival, layout), "arrival must not fire on the first tick")
	assert_false(p.gate_approach_armed(), "arrival does not arm")
	assert_false(p.has_visible_hint())
	# Still inside the circle, never been outside: still no fire.
	assert_false(p.offer_gate_approach_near(gate + Vector2(3.99, 0.0), layout), "unarmed, inside, no fire")
	assert_false(p.gate_approach_armed())
	assert_eq(p.line_state("gate", "pre_cross"), HintPresenter.STATE_UNSEEN)
	# A new presenter starts unarmed, same as other per-character beat state.
	var q := _presenter()
	assert_false(q.gate_approach_armed())
	assert_false(q.offer_gate_approach_near(arrival, layout))
	assert_false(q.gate_approach_armed())


func test_gate_approach_fires_at_inclusive_four_after_arming() -> void:
	var layout := HearthLayout.load_default()
	assert_true(layout.is_valid())
	var gate: Vector2 = layout.landmark("gate")["pos"]
	var p := _presenter()
	assert_false(p.offer_gate_approach_near(gate + Vector2(4.01, 0.0), layout), "4.01 arms and does not fire")
	assert_true(p.gate_approach_armed())
	assert_false(p.has_visible_hint())
	# Still at 4.01: armed but out of range.
	assert_false(p.offer_gate_approach_near(gate + Vector2(4.01, 0.0), layout), "4.01 stays outside")
	# Exactly 4.0 is inclusive. A mutant that uses >= (exclusive) fails here.
	assert_true(p.offer_gate_approach_near(gate + Vector2(4.0, 0.0), layout), "exactly 4.0 fires after arming")
	assert_eq(p.active_beat_id, "gate")
	assert_eq(p.active_line_id, "pre_cross")


func test_gate_approach_edges_four_does_not_arm_and_four_oh_one_does() -> void:
	# Both edges, on one presenter: 4.0 does not arm (and does not fire
	# until later); 4.01 arms and does not fire; then 4.0 fires.
	var layout := HearthLayout.load_default()
	assert_true(layout.is_valid())
	var gate: Vector2 = layout.landmark("gate")["pos"]
	var p := _presenter()
	assert_eq(HintPresenter.GATE_APPROACH_RANGE_SQ, 16.0)
	assert_false(p.offer_gate_approach_near(gate + Vector2(4.0, 0.0), layout), "4.0 does not fire before arming")
	assert_false(p.gate_approach_armed(), "4.0 does not arm")
	assert_false(p.has_visible_hint())
	assert_false(p.offer_gate_approach_near(gate + Vector2(4.01, 0.0), layout), "4.01 arms but does not fire")
	assert_true(p.gate_approach_armed())
	assert_false(p.has_visible_hint())
	assert_true(p.offer_gate_approach_near(gate + Vector2(4.0, 0.0), layout), "4.0 fires after arming")
	assert_eq(p.active_line_id, "pre_cross")


func test_beat_five_alternate_offers_approach_while_in_hearth() -> void:
	var p := _presenter()
	_pass_ordered_through(p, "ability")
	assert_true(p.is_terminal("ability"))
	assert_false(p.gate_approach_armed(), "the beat-5 path does not use the armed trigger")
	assert_true(p.offer("gate", "pre_cross"), "beat 5 complete or skipped, still in the Hearth")
	assert_eq(p.active_line_id, "pre_cross")
	assert_eq(p.visible_text(), "The Gate leads to the Wilds. Walk through when you're ready.")


func test_straight_walk_from_arrival_to_gate_skips_approach() -> void:
	var layout := HearthLayout.load_default()
	assert_true(layout.is_valid())
	var gate: Vector2 = layout.landmark("gate")["pos"]
	var arrival: Vector2 = layout.arrival
	var p := _presenter()
	# Every step from arrival to the Gate stays inside 4 tiles, so the
	# approach trigger never arms and never fires.
	var steps: Array[Vector2] = [
		arrival,
		Vector2(arrival.x, (arrival.y + gate.y) * 0.5),
		gate,
	]
	for pos in steps:
		assert_true(pos.distance_to(gate) <= HintPresenter.GATE_APPROACH_RANGE)
		assert_false(p.offer_gate_approach_near(pos, layout), "straight walk must not offer the approach line")
	assert_false(p.gate_approach_armed())
	assert_eq(p.line_state("gate", "pre_cross"), HintPresenter.STATE_UNSEEN)
	assert_false(p.has_visible_hint())
	# The first-crossing line is still available when they walk through
	# (earlier clock beats marked already-done, without offering pre_cross).
	p.offer("hearth_spawn", "prompt", true)
	p.offer("class_pick", "creation", true)
	p.offer("movement", "prompt", true)
	p.offer("aim_fire", "prompt", true)
	p.offer("ability", "prompt", true)
	assert_true(p.offer("gate", "first_crossing"), "crossing still shows after a straight walk")
	assert_eq(p.active_line_id, "first_crossing")
	assert_eq(p.line_state("gate", "pre_cross"), HintPresenter.STATE_UNSEEN)


func test_hide_hints_skips_the_gate_approach() -> void:
	var p := _presenter()
	p.hide_all_hints()
	assert_false(p.offer_gate_approach())
	assert_false(p.has_visible_hint())


# --- a replaced beat comes back ----------------------------------------------------

func test_replaced_beat_three_returns_and_does_not_strand_four_to_six() -> void:
	var p := _presenter()
	_pass_ordered_through(p, "class_pick")
	assert_true(p.offer("movement"))
	assert_true(p.offer("first_band", "band"))
	assert_eq(p.state_of("movement"), HintPresenter.STATE_SHOWN)
	assert_false(p.offer("aim_fire"), "beat 3 is still open")
	p.dismiss()
	assert_eq(p.active_beat_id, "movement", "the replaced beat comes back")
	assert_eq(p.visible_text(), "Move with WASD. Walk a short way across the Hearth.")
	p.complete()
	assert_true(p.offer("aim_fire"), "beat 4 is no longer stranded")
	p.complete()
	assert_true(p.offer("ability"))
	p.complete()
	assert_true(p.offer(HintPresenter.GATE_BEAT, HintPresenter.GATE_APPROACH_LINE))


func test_replacing_hint_that_completes_also_brings_the_old_one_back() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	assert_true(p.offer("first_loot", "drop"))
	p.complete()
	assert_eq(p.active_beat_id, "hearth_spawn")


func test_oldest_shown_line_returns_first() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	assert_true(p.offer("first_band", "band"))
	assert_true(p.offer("first_loot", "drop"))
	p.dismiss()
	assert_eq(p.active_beat_id, "hearth_spawn", "oldest first")
	p.dismiss()
	assert_eq(p.active_beat_id, "first_band")
	p.dismiss()
	assert_false(p.has_visible_hint())


func test_replaced_beat_already_done_is_completed_with_no_prompt() -> void:
	var p := _presenter()
	_pass_ordered_through(p, "class_pick")
	assert_true(p.offer("movement"))
	assert_true(p.offer("first_band", "band"))
	p.completion_check = func(beat_id: String, _line_id: String) -> bool:
		return beat_id == "movement"
	p.dismiss()
	assert_false(p.has_visible_hint(), "no prompt for a beat that is already done")
	assert_eq(p.state_of("movement"), HintPresenter.STATE_COMPLETE)
	assert_true(p.offer("aim_fire"))


func test_already_done_chain_falls_through_to_the_next_shown_line() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	assert_true(p.offer("first_band", "band"))
	assert_true(p.offer("first_loot", "drop"))
	p.completion_check = func(beat_id: String, _line_id: String) -> bool:
		return beat_id == "hearth_spawn"
	p.dismiss()
	assert_eq(p.state_of("hearth_spawn"), HintPresenter.STATE_COMPLETE)
	assert_eq(p.active_beat_id, "first_band", "next oldest shown line is offered")


# --- level-up line ---------------------------------------------------------------------

func test_level_up_shows_the_new_lp_and_completes_after_six_seconds() -> void:
	var p := _presenter()
	assert_true(p.offer("first_band", "level_up", false, {"level": 7}))
	assert_eq(p.visible_text(), "You reached level 7. Your health and power grew. There is no level cap.")
	p.advance(119)
	assert_true(p.has_visible_hint(), "119 ticks is under 6 s")
	p.advance(1)
	assert_false(p.has_visible_hint(), "120 ticks (6 s) completes it")
	assert_eq(p.line_state("first_band", "level_up"), HintPresenter.STATE_COMPLETE)


func test_level_up_falls_back_to_two_only_without_a_level() -> void:
	var p := _presenter()
	assert_true(p.offer("first_band", "level_up"))
	assert_true(p.visible_text().begins_with("You reached level 2."))


func test_second_level_up_updates_the_line_in_place_while_it_is_up() -> void:
	var p := _presenter()
	assert_true(p.offer("first_band", "level_up", false, {"level": 2}))
	p.advance(60)
	assert_true(p.offer("first_band", "level_up", false, {"level": 3}))
	assert_eq(p.visible_text(), "You reached level 3. Your health and power grew. There is no level cap.")
	p.advance(59)
	assert_true(p.has_visible_hint(), "the clock was not restarted by the update")
	p.advance(1)
	assert_false(p.has_visible_hint())


func test_second_level_up_while_queued_updates_level_and_waits() -> void:
	var p := _presenter()
	assert_true(p.offer("first_band", "level_up", false, {"level": 2}))
	p.advance(30)
	assert_true(p.offer("first_loot", "drop"))
	assert_false(p.offer("first_band", "level_up", false, {"level": 3}), "queued, not shown over the loot hint")
	assert_eq(p.active_beat_id, "first_loot")
	p.complete()
	assert_eq(p.active_beat_id, "first_band", "it comes back")
	assert_eq(p.active_line_id, "level_up")
	assert_true(p.visible_text().begins_with("You reached level 3."))
	p.advance(89)
	assert_true(p.has_visible_hint(), "only the 30 ticks shown before count; the clock paused while replaced")
	p.advance(1)
	assert_false(p.has_visible_hint())


func test_level_up_dismiss_is_terminal_with_no_reoffer() -> void:
	var p := _presenter()
	assert_true(p.offer("first_band", "level_up", false, {"level": 2}))
	p.dismiss()
	assert_eq(p.line_state("first_band", "level_up"), HintPresenter.STATE_SKIPPED)
	assert_false(p.offer("first_band", "level_up", false, {"level": 3}))
	assert_false(p.has_visible_hint())


func test_level_up_complete_is_terminal_with_no_reoffer() -> void:
	var p := _presenter()
	assert_true(p.offer("first_band", "level_up", false, {"level": 2}))
	p.advance(120)
	assert_false(p.offer("first_band", "level_up", false, {"level": 3}))
	assert_false(p.has_visible_hint())
	assert_eq(p.line_state("first_band", "level_up"), HintPresenter.STATE_COMPLETE)


func test_only_lines_with_a_clock_complete_on_advance() -> void:
	var p := _presenter()
	assert_true(p.offer("hearth_spawn"))
	p.advance(10000)
	assert_true(p.has_visible_hint(), "a line without complete_after_ticks ends on its trigger, not a timer")
	assert_eq(int(_def().line("first_band", "level_up")["complete_after_ticks"]), 120)
	assert_eq(int(_def().line("portal_multiplier", "prompt")["complete_after_ticks"]), 120)


func test_portal_multiplier_first_prompt_completes_after_six_seconds() -> void:
	var p := _presenter()
	assert_true(p.offer("portal_multiplier", "prompt"))
	p.advance(119)
	assert_true(p.has_visible_hint(), "119 ticks is under 6 s")
	p.advance(1)
	assert_false(p.has_visible_hint(), "120 ticks (6 s) completes the first prompt")
	assert_eq(p.line_state("portal_multiplier", "prompt"), HintPresenter.STATE_COMPLETE)
