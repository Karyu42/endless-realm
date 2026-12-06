extends GutTest
## Onboarding beat triggers and completions (docs/design/onboarding.md GE-2).

const PLAYER_ID := 1
const GATE := Vector2(8.0, 2.0)
const ARRIVAL := Vector2(8.0, 4.0)
const BAND := Vector2(0.0, 100.0)
const OUTSIDE_BAND := Vector2(0.0, 40.0)
## Away from the Gate (more than 4 tiles) and from every landmark prompt range.
const FAR := Vector2(14.5, 4.0)
const BOARD := Vector2(8.0, 10.0)
const PORTAL_AT := Vector2(6.0, 8.0)

var _scaling: SimScaling = null
var _p: HintPresenter = null
var _t: OnboardingTracker = null
var _tick: int = 0


func before_all() -> void:
	_scaling = DataCatalog.load_default().scaling


func before_each() -> void:
	_p = HintPresenter.new(OnboardingDef.load_default())
	_t = OnboardingTracker.load_default(_p, _scaling)
	_tick = 0


# --- helpers ----------------------------------------------------------------

func _item(id: String, pending: bool) -> ItemState:
	var it := ItemState.new()
	it.drop_id = id
	it.pending = pending
	return it


## One snapshot at the next tick. zone: hearth, wilds, yard (no zone id, no
## gate), vault (a dungeon).
func _step(zone: String, pos: Vector2, o: Dictionary = {}) -> WorldSnapshot:
	_tick += int(o.get("dt", 1))
	var s := WorldSnapshot.new()
	s.tick = _tick
	s.player_id = PLAYER_ID
	s.player_x = pos.x
	s.player_y = pos.y
	s.player_max_hp = 100
	s.player_hp = int(o.get("hp", 100))
	s.player_level = int(o.get("level", 1))
	s.xp_tenths = int(o.get("xp", 0))
	s.zone_known = true
	match zone:
		"hearth":
			s.is_town = true
			s.zone_id = LocalSim.ZONE_HEARTH
		"wilds":
			s.zone_id = "wilds"
		"vault":
			s.zone_id = "hollowmere"
			s.dungeon_id = "hollowmere"
	s.ability_cooldown_ticks = int(o.get("cooldown", 0))
	s.player_focus_max = 100
	s.player_focus = float(o.get("focus", 100.0))
	s.player_class_id = String(o.get("class_id", "warden"))
	s.gate_ready_tick = int(o.get("gate_ready", 0))
	s.pending_glint = int(o.get("glint", 0))
	for spawn in o.get("volleys", []):
		var proj := SimProjectile.new()
		proj.owner_id = int(o.get("owner", PLAYER_ID))
		proj.spawn_tick = int(spawn)
		s.projectiles.append(proj)
	for i in int(o.get("drops", 0)):
		var drop := GroundDrop.new()
		drop.item = _item("g%d" % i, true)
		s.ground_drops.append(drop)
	for it in o.get("bags", []):
		var bag := GroundDrop.new()
		bag.item = it
		s.ground_drops.append(bag)
	for it in o.get("inventory", []):
		s.inventory.append(it)
	s.equipped_weapon = o.get("weapon", null)
	for pt in o.get("portals", []):
		s.portals.append(pt)
	_t.observe(s)
	return s


func _spawn() -> void:
	_step("hearth", ARRIVAL)
	_step("hearth", ARRIVAL)


func _idle(zone: String, pos: Vector2, ticks: int, o: Dictionary = {}) -> void:
	for i in ticks:
		_step(zone, pos, o)


func _walk(zone: String, from: Vector2, to: Vector2, steps: int, o: Dictionary = {}) -> void:
	for i in range(1, steps + 1):
		_step(zone, from.lerp(to, float(i) / float(steps)), o)


func _shown(beat: String, line: String) -> bool:
	return _p.active_beat_id == beat and _p.active_line_id == line


func _state(beat: String, line: String) -> String:
	return _p.line_state(beat, line)


func _gate_portal() -> PortalSnapshot:
	var g := PortalSnapshot.new()
	g.kind = PortalSnapshot.KIND_EXIT
	g.persistent = true
	g.x = GATE.x
	g.y = GATE.y
	g.radius = 1.0
	return g


func _entrance(pos: Vector2, persistent: bool, level: int) -> PortalSnapshot:
	var e := PortalSnapshot.new()
	e.kind = PortalSnapshot.KIND_ENTER
	e.x = pos.x
	e.y = pos.y
	e.radius = 1.0
	e.persistent = persistent
	e.content_level = level
	return e


## Beats 1-5 finished, standing at the arrival point.
func _finish_hearth_teaching() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS)
	_walk("hearth", ARRIVAL, FAR, 13)
	var volleys: Array = []
	for i in 3:
		volleys.append(_tick + 1 + i)
		_step("hearth", FAR, {"volleys": volleys.duplicate()})
	_step("hearth", FAR, {"volleys": volleys, "cooldown": 100})


## Teaching done, through the Gate, standing in the Wilds outside the first band
## with the crossing line finished.
func _to_wilds() -> void:
	_finish_hearth_teaching()
	_step("wilds", OUTSIDE_BAND)
	_idle("wilds", OUTSIDE_BAND, 100)


# --- remote snapshots and the flag-less default -----------------------------

func test_snapshot_without_player_state_is_ignored() -> void:
	var s := WorldSnapshot.new()
	s.tick = 5
	s.zone_known = true
	s.is_town = true
	_t.observe(s)
	_t.observe(s)
	assert_false(_p.has_visible_hint(), "a decoded remote snapshot has no player state")
	assert_eq(_p.state_of("hearth_spawn"), HintPresenter.STATE_UNSEEN)


func test_unknown_zone_is_ignored() -> void:
	var s := WorldSnapshot.new()
	s.tick = 5
	s.player_max_hp = 100
	s.player_hp = 100
	_t.observe(s)
	assert_false(_p.has_visible_hint())


func test_same_tick_twice_does_not_advance_the_clock() -> void:
	_spawn()
	var s := _step("hearth", ARRIVAL)
	for i in 500:
		_t.observe(s)
	assert_true(_shown("hearth_spawn", "prompt"), "repeat frames on one tick add no ticks")


# --- beats 1-5 ---------------------------------------------------------------

func test_first_spawn_shows_beat_one_and_finishes_after_four_seconds() -> void:
	_step("hearth", ARRIVAL)
	assert_false(_p.has_visible_hint(), "the first snapshot only sets the baseline")
	_step("hearth", ARRIVAL)
	assert_true(_shown("hearth_spawn", "prompt"))
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS - 2)
	assert_eq(_state("hearth_spawn", "prompt"), HintPresenter.STATE_SHOWN, "under 4 s")
	_idle("hearth", ARRIVAL, 2)
	assert_eq(_state("hearth_spawn", "prompt"), HintPresenter.STATE_COMPLETE)


func test_beat_one_finishes_after_two_tiles_of_movement() -> void:
	_spawn()
	_walk("hearth", ARRIVAL, ARRIVAL + Vector2(1.9, 0.0), 4)
	assert_eq(_state("hearth_spawn", "prompt"), HintPresenter.STATE_SHOWN)
	_step("hearth", ARRIVAL + Vector2(2.0, 0.0))
	assert_eq(_state("hearth_spawn", "prompt"), HintPresenter.STATE_COMPLETE)
	assert_true(_shown("movement", "prompt"), "movement opens once beat 1 is terminal")


func test_beat_one_completes_at_exactly_eighty_ticks() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, 79)
	assert_eq(_state("hearth_spawn", "prompt"), HintPresenter.STATE_SHOWN, "79 ticks")
	_step("hearth", ARRIVAL)
	assert_eq(_state("hearth_spawn", "prompt"), HintPresenter.STATE_COMPLETE, "exactly 80 ticks")


func test_movement_needs_six_tiles_of_actual_walking() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS)
	assert_true(_shown("movement", "prompt"))
	_idle("hearth", ARRIVAL, 200)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_SHOWN, "standing still never completes it")
	_walk("hearth", ARRIVAL, Vector2(13.0, 4.0), 10)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_SHOWN, "5 tiles")
	_walk("hearth", Vector2(13.0, 4.0), FAR, 3)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_COMPLETE)
	assert_true(_shown("aim_fire", "prompt"))


func test_movement_completes_at_exactly_six_tiles() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS)
	assert_true(_shown("movement", "prompt"))
	_walk("hearth", ARRIVAL, ARRIVAL + Vector2(5.9, 0.0), 12)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_SHOWN, "5.9 tiles")
	_step("hearth", ARRIVAL + Vector2(6.0, 0.0))
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_COMPLETE, "exactly 6.0 tiles")


func test_a_jump_is_not_walking() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS)
	_step("hearth", Vector2(8.0, 14.0))
	_step("hearth", ARRIVAL)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_SHOWN, "teleports add no distance")


func test_three_accepted_volleys_complete_aim_and_fire() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS)
	_walk("hearth", ARRIVAL, FAR, 13)
	assert_true(_shown("aim_fire", "prompt"))
	var pos := FAR
	_step("hearth", pos, {"volleys": [_tick + 1]})
	_step("hearth", pos, {"volleys": [_tick, _tick + 1], "owner": 2})
	assert_eq(_state("aim_fire", "prompt"), HintPresenter.STATE_SHOWN, "another player's shots do not count")
	var a := _tick + 1
	_step("hearth", pos, {"volleys": [a]})
	_step("hearth", pos, {"volleys": [a]})
	_step("hearth", pos, {"volleys": [a]})
	assert_eq(_state("aim_fire", "prompt"), HintPresenter.STATE_SHOWN, "one shot seen on many frames is one volley")
	_step("hearth", pos, {"volleys": [a, a + 1]})
	_step("hearth", pos, {"volleys": [a, a + 1, a + 2]})
	assert_eq(_state("aim_fire", "prompt"), HintPresenter.STATE_COMPLETE)
	assert_true(_shown("ability", "prompt"))


func test_ability_needs_an_accepted_cast() -> void:
	_finish_hearth_teaching()
	assert_eq(_state("ability", "prompt"), HintPresenter.STATE_COMPLETE, "the cooldown started by the cast")


func test_a_blocked_press_leaves_the_ability_hint_up() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS)
	_walk("hearth", ARRIVAL, FAR, 13)
	var volleys: Array = []
	for i in 3:
		volleys.append(_tick + 1 + i)
		_step("hearth", FAR, {"volleys": volleys.duplicate()})
	assert_true(_shown("ability", "prompt"))
	_idle("hearth", FAR, 20, {"cooldown": 0})
	assert_eq(_state("ability", "prompt"), HintPresenter.STATE_SHOWN, "no cooldown rise, no cast")
	_step("hearth", FAR, {"cooldown": 100})
	_step("hearth", FAR, {"cooldown": 99})
	assert_eq(_state("ability", "prompt"), HintPresenter.STATE_COMPLETE)


func test_a_falling_cooldown_is_not_an_accepted_cast() -> void:
	_step("hearth", ARRIVAL, {"cooldown": 80})
	_step("hearth", ARRIVAL, {"cooldown": 79})
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS, {"cooldown": 70})
	_walk("hearth", ARRIVAL, FAR, 13, {"cooldown": 60})
	var volleys: Array = []
	for i in 3:
		volleys.append(_tick + 1 + i)
		_step("hearth", FAR, {"volleys": volleys.duplicate(), "cooldown": 50 - i})
	assert_true(_shown("ability", "prompt"))
	_step("hearth", FAR, {"volleys": volleys, "cooldown": 40})
	_step("hearth", FAR, {"volleys": volleys, "cooldown": 20})
	assert_eq(_state("ability", "prompt"), HintPresenter.STATE_SHOWN, "a falling cooldown is not a cast")
	_step("hearth", FAR, {"volleys": volleys, "cooldown": 100})
	assert_eq(_state("ability", "prompt"), HintPresenter.STATE_COMPLETE, "a rise from 20 to 100 is a cast")


func test_a_beat_already_done_completes_with_no_prompt() -> void:
	_spawn()
	_walk("hearth", ARRIVAL, FAR, 13)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_COMPLETE, "walked before it was offered")


func test_replaced_beat_finishes_silently_when_its_condition_happened() -> void:
	_spawn()
	_idle("hearth", ARRIVAL, OnboardingTracker.SPAWN_COMPLETE_TICKS)
	assert_true(_shown("movement", "prompt"))
	_step("hearth", ARRIVAL, {"drops": 1})
	assert_true(_shown("first_loot", "drop"), "an event beat replaces the clock beat")
	_walk("hearth", ARRIVAL, FAR, 13)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_COMPLETE, "walked while the drop line was up")
	assert_ne(_p.active_beat_id, "movement")


func test_hide_hints_shows_nothing_and_stays_quiet() -> void:
	_p.hide_all_hints()
	var changes: Array = [0]
	_p.hint_changed.connect(func() -> void: changes[0] += 1)
	_spawn()
	_idle("hearth", ARRIVAL, 100)
	assert_false(_p.has_visible_hint())
	assert_lt(int(changes[0]), 8, "no per-tick change signals while hints are hidden")


func test_the_tracker_never_blocks_the_world() -> void:
	_spawn()
	assert_false(_p.blocks_world())


# --- beat 6: the Gate --------------------------------------------------------

func test_gate_hint_follows_beat_five_in_the_hearth() -> void:
	_finish_hearth_teaching()
	assert_true(_shown("gate", "pre_cross"))


func test_approach_arms_after_leaving_four_tiles_and_fires_on_return() -> void:
	_spawn()
	assert_true(_shown("hearth_spawn", "prompt"))
	_step("hearth", Vector2(8.0, 6.0))
	assert_false(_p.gate_approach_armed(), "exactly 4 tiles does not arm")
	_step("hearth", Vector2(8.0, 6.5))
	assert_true(_p.gate_approach_armed())
	_step("hearth", Vector2(8.0, 6.0))
	assert_true(_shown("gate", "pre_cross"), "back within 4 shows the Gate hint with beats 1-5 still open")
	assert_eq(_state("ability", "prompt"), HintPresenter.STATE_UNSEEN, "beats 1-5 are still open")


func test_arrival_inside_the_range_does_not_show_the_gate_line() -> void:
	_spawn()
	_idle("hearth", Vector2(8.0, 3.0), 5)
	assert_eq(_state("gate", "pre_cross"), HintPresenter.STATE_UNSEEN)


func test_straight_walk_through_the_gate_gets_only_the_crossing_line() -> void:
	_spawn()
	_walk("hearth", ARRIVAL, GATE, 4)
	_step("wilds", Vector2(0.0, 116.0))
	assert_true(_shown("gate", "first_crossing"))
	assert_eq(_state("gate", "pre_cross"), HintPresenter.STATE_COMPLETE, "done with no prompt")
	_idle("wilds", Vector2(0.0, 116.0), 100)
	assert_false(_shown("gate", "first_crossing"), "the line ends on its 5 s clock")
	assert_eq(_state("gate", "first_crossing"), HintPresenter.STATE_COMPLETE)


func test_crossing_with_the_gate_hint_up_completes_it() -> void:
	_finish_hearth_teaching()
	assert_true(_shown("gate", "pre_cross"))
	_step("wilds", Vector2(0.0, 116.0))
	assert_eq(_state("gate", "pre_cross"), HintPresenter.STATE_COMPLETE)
	assert_true(_shown("gate", "first_crossing"))


func test_leaving_the_hearth_makes_unseen_clock_beats_moot() -> void:
	_spawn()
	_step("wilds", Vector2(0.0, 116.0))
	_idle("wilds", Vector2(0.0, 116.0), 300)
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_UNSEEN, "not offered after leaving")
	assert_ne(_state("aim_fire", "prompt"), HintPresenter.STATE_SHOWN)


func test_returning_to_the_hearth_after_crossing_does_not_show_clock_beats() -> void:
	_spawn()
	_step("wilds", Vector2(0.0, 116.0))
	_idle("wilds", Vector2(0.0, 116.0), 100)
	_step("hearth", ARRIVAL)
	_step("hearth", ARRIVAL)
	assert_ne(_p.active_beat_id, "hearth_spawn")
	assert_ne(_p.active_beat_id, "movement")
	assert_ne(_p.active_beat_id, "aim_fire")
	assert_ne(_p.active_beat_id, "ability")
	assert_eq(_state("movement", "prompt"), HintPresenter.STATE_UNSEEN)
	assert_eq(_state("aim_fire", "prompt"), HintPresenter.STATE_UNSEEN)
	assert_eq(_state("ability", "prompt"), HintPresenter.STATE_UNSEEN)


func test_refused_touch_shows_even_with_beats_open_and_after_skip() -> void:
	_spawn()
	var gate := [_gate_portal()]
	_step("hearth", GATE, {"gate_ready": _tick + 100, "portals": gate})
	assert_true(_shown("gate", "refused_touch"), "beats 1-5 are still open")
	_p.dismiss()
	_step("hearth", GATE, {"gate_ready": _tick + 100, "portals": gate})
	assert_false(_shown("gate", "refused_touch"), "a dismissed line does not come back while still touching")
	_step("hearth", Vector2(8.0, 7.0), {"gate_ready": _tick + 100, "portals": gate})
	_step("hearth", GATE, {"gate_ready": _tick + 100, "portals": gate})
	assert_true(_shown("gate", "refused_touch"), "a later touch shows it again after a skip")


func test_refused_line_ends_when_the_touch_ends_or_the_cooldown_does() -> void:
	_spawn()
	var gate := [_gate_portal()]
	_step("hearth", GATE, {"gate_ready": _tick + 100, "portals": gate})
	assert_true(_shown("gate", "refused_touch"))
	_step("hearth", Vector2(8.0, 6.0), {"gate_ready": _tick + 100, "portals": gate})
	assert_false(_shown("gate", "refused_touch"))
	_step("hearth", GATE, {"gate_ready": _tick + 100, "portals": gate})
	assert_true(_shown("gate", "refused_touch"))
	_step("hearth", GATE, {"gate_ready": 0, "portals": gate})
	assert_false(_shown("gate", "refused_touch"), "the cooldown is over")


func test_no_refused_line_when_the_gate_is_ready() -> void:
	_spawn()
	_step("hearth", GATE, {"gate_ready": 0, "portals": [_gate_portal()]})
	assert_false(_shown("gate", "refused_touch"))


# --- beat 7: first band, kills, level-ups -------------------------------------

func test_first_band_prompt_only_in_ring_one_of_the_wilds() -> void:
	_step("wilds", OUTSIDE_BAND)
	_step("wilds", OUTSIDE_BAND)
	assert_false(_p.has_visible_hint())
	_step("wilds", BAND)
	assert_true(_shown("first_band", "band"))


func test_first_kill_completes_the_band_prompt_and_shows_the_kill_line() -> void:
	_step("wilds", BAND)
	_step("wilds", BAND)
	assert_true(_shown("first_band", "band"))
	_step("wilds", BAND, {"xp": 100})
	assert_eq(_state("first_band", "band"), HintPresenter.STATE_COMPLETE)
	assert_true(_shown("first_band", "first_kill"))
	_idle("wilds", BAND, 120, {"xp": 100})
	assert_eq(_state("first_band", "first_kill"), HintPresenter.STATE_COMPLETE, "clock")


func test_a_yard_kill_completes_the_kill_line_without_the_band_prompt() -> void:
	_step("yard", Vector2(10, 10))
	_step("yard", Vector2(10, 10), {"xp": 100})
	assert_true(_shown("first_band", "first_kill"))
	assert_eq(_state("first_band", "band"), HintPresenter.STATE_COMPLETE, "band line done with no prompt")


func test_level_up_line_uses_the_new_level_and_updates_in_place() -> void:
	_step("wilds", BAND)
	_step("wilds", BAND, {"xp": 100})
	_step("wilds", BAND, {"xp": 0, "level": 2})
	assert_true(_shown("first_band", "level_up"))
	assert_true(_p.visible_text().contains("level 2"))
	_step("wilds", BAND, {"xp": 0, "level": 3})
	assert_true(_p.visible_text().contains("level 3"), "{level} updated on the same line")
	_idle("wilds", BAND, 120, {"level": 3})
	assert_eq(_state("first_band", "level_up"), HintPresenter.STATE_COMPLETE)
	_step("wilds", BAND, {"level": 4})
	assert_false(_shown("first_band", "level_up"), "not re-offered once complete")


func test_no_events_from_the_first_snapshot() -> void:
	_step("wilds", BAND, {"xp": 500, "level": 6})
	assert_eq(_state("first_band", "first_kill"), HintPresenter.STATE_UNSEEN, "baseline, not a kill")
	assert_eq(_state("first_band", "level_up"), HintPresenter.STATE_UNSEEN)


# --- beat 8: loot -------------------------------------------------------------

func test_a_drop_offers_the_drop_line_and_pickup_completes_it() -> void:
	_step("wilds", BAND)
	_step("wilds", OUTSIDE_BAND, {"drops": 1})
	assert_true(_shown("first_loot", "drop"))
	_step("wilds", OUTSIDE_BAND, {"drops": 0, "inventory": [_item("g0", true)]})
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_COMPLETE)


func test_equipping_a_pending_item_shows_the_equip_line() -> void:
	var bag := _item("a", true)
	_step("wilds", OUTSIDE_BAND, {"bags": [bag]})
	_step("wilds", OUTSIDE_BAND, {"inventory": [bag]})
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_COMPLETE)
	_step("wilds", OUTSIDE_BAND, {"weapon": bag})
	assert_true(_shown("first_loot", "equip"))
	_idle("wilds", OUTSIDE_BAND, 120, {"weapon": bag})
	assert_eq(_state("first_loot", "equip"), HintPresenter.STATE_COMPLETE)


func test_equipping_alone_does_not_complete_the_drop_line() -> void:
	# The item was already in inventory: it never left a personal bag.
	_step("wilds", OUTSIDE_BAND, {"inventory": [_item("a", true)]})
	_step("wilds", OUTSIDE_BAND, {"weapon": _item("a", true)})
	assert_true(_shown("first_loot", "equip"))
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_UNSEEN, "equip is not a bag pickup")


func test_beat_eight_completes_only_on_a_personal_bag_pickup() -> void:
	_step("wilds", BAND)
	_step("wilds", OUTSIDE_BAND, {"drops": 1})
	assert_true(_shown("first_loot", "drop"))
	# Unequip, vendor buy, stash withdrawal and trade all raise the inventory
	# count without taking the bag item.
	_step("wilds", OUTSIDE_BAND, {"drops": 1, "inventory": [_item("unequipped", false)], "weapon": null})
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_SHOWN, "unequip")
	_step("wilds", OUTSIDE_BAND, {"drops": 1, "inventory": [_item("bought", false)]})
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_SHOWN, "vendor buy")
	_step("wilds", OUTSIDE_BAND, {"drops": 1, "inventory": [_item("from_stash", false)]})
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_SHOWN, "stash withdrawal")
	_step("wilds", OUTSIDE_BAND, {"drops": 1, "inventory": [_item("traded", false)]})
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_SHOWN, "trade")
	_step("wilds", OUTSIDE_BAND, {"drops": 0, "inventory": [_item("g0", true)]})
	assert_eq(_state("first_loot", "drop"), HintPresenter.STATE_COMPLETE, "personal bag pickup")


func test_a_banked_starter_equip_is_not_the_equip_line() -> void:
	_step("hearth", ARRIVAL, {"weapon": _item("starter", false)})
	_step("hearth", ARRIVAL, {"weapon": _item("starter2", false)})
	assert_eq(_state("first_loot", "equip"), HintPresenter.STATE_UNSEEN)


func test_a_new_object_for_the_same_equipped_item_is_not_an_equip() -> void:
	_step("wilds", OUTSIDE_BAND, {"weapon": _item("a", true)})
	for i in 5:
		_step("wilds", OUTSIDE_BAND, {"weapon": _item("a", true)})
	assert_eq(_state("first_loot", "equip"), HintPresenter.STATE_UNSEEN)


func test_no_drop_means_the_loot_beat_is_not_presented() -> void:
	_step("wilds", BAND)
	_idle("wilds", BAND, 600, {"xp": 100})
	assert_eq(_p.state_of("first_loot"), HintPresenter.STATE_UNSEEN)


# --- beats 9 and 10: death and return ------------------------------------------

func _die_in_wilds() -> void:
	_to_wilds()
	_step("wilds", BAND)
	_step("wilds", BAND, {"hp": 0})


func test_first_wilds_death_with_a_fee_shows_the_fee_line() -> void:
	_die_in_wilds()
	_t.note_death_fee(20)
	assert_true(_shown("first_death", "fee_paid"))
	assert_true(_p.visible_text().contains("20 Glint"))


func test_zero_fee_shows_the_zero_fee_line() -> void:
	_die_in_wilds()
	_t.note_death_fee(0)
	assert_true(_shown("first_death", "fee_zero"))


func test_hardcore_first_death_shows_the_fallen_line() -> void:
	_t.hardcore = true
	_die_in_wilds()
	_t.note_death_fee(0)
	assert_true(_shown("first_death", "fallen"))
	_t.note_fallen_memorial_shown()
	assert_eq(_state("first_death", "fallen"), HintPresenter.STATE_COMPLETE)


func test_a_practice_vault_death_is_not_beat_nine() -> void:
	_step("vault", Vector2(10, 10))
	_step("vault", Vector2(10, 10), {"hp": 0})
	# The host must not call note_death_fee for a practice death.
	assert_eq(_p.state_of("first_death"), HintPresenter.STATE_UNSEEN)
	_step("hearth", ARRIVAL, {"hp": 100})
	assert_eq(_p.state_of("first_death"), HintPresenter.STATE_UNSEEN)
	assert_eq(_p.state_of("first_return"), HintPresenter.STATE_UNSEEN)


func test_an_official_dungeon_death_is_beat_nine() -> void:
	_step("vault", Vector2(10, 10))
	_step("vault", Vector2(10, 10), {"hp": 0})
	_t.note_death_fee(20)
	assert_true(_shown("first_death", "fee_paid"))


func test_a_fee_with_no_death_is_ignored() -> void:
	_step("wilds", BAND)
	_t.note_death_fee(20)
	assert_eq(_p.state_of("first_death"), HintPresenter.STATE_UNSEEN)


func test_respawn_in_the_hearth_completes_the_fee_line() -> void:
	_die_in_wilds()
	_t.note_death_fee(20)
	_step("hearth", ARRIVAL, {"hp": 100})
	assert_eq(_state("first_death", "fee_paid"), HintPresenter.STATE_COMPLETE)


func test_after_a_fee_paying_death_the_return_line_shows() -> void:
	_die_in_wilds()
	_t.note_death_fee(20)
	_step("hearth", ARRIVAL, {"hp": 100})
	assert_true(_shown("first_return", "after_fee"))
	_idle("hearth", ARRIVAL, 60)
	assert_eq(_state("first_return", "after_fee"), HintPresenter.STATE_COMPLETE, "3 s")


func test_a_zero_fee_standard_death_shows_the_after_fee_return_line() -> void:
	_die_in_wilds()
	_t.note_death_fee(0)
	_step("hearth", ARRIVAL, {"hp": 100})
	assert_true(_shown("first_return", "after_fee"))
	assert_true(_p.visible_text().contains("Pending drops from that trip are gone"))
	_idle("hearth", ARRIVAL, 60)
	assert_eq(_state("first_return", "after_fee"), HintPresenter.STATE_COMPLETE, "3 s")


func test_a_dungeon_death_with_pending_loot_does_not_show_the_banked_line() -> void:
	_step("vault", Vector2(10, 10), {"glint": 4, "inventory": [_item("a", true)]})
	_step("vault", Vector2(10, 10), {"hp": 0, "glint": 4, "inventory": [_item("a", true)]})
	_t.note_death_fee(20)
	_step("hearth", ARRIVAL, {"hp": 100})
	assert_true(_shown("first_return", "after_fee"))
	assert_ne(_p.active_line_id, "banked")
	assert_eq(_state("first_return", "banked"), HintPresenter.STATE_UNSEEN)


func test_a_practice_death_with_pending_still_in_the_snapshot_shows_no_banked_line() -> void:
	_step("vault", Vector2(10, 10), {"glint": 5})
	_step("vault", Vector2(10, 10), {"hp": 0, "glint": 5})
	# No note_death_fee: a practice-vault death, or a late hook.
	_step("hearth", ARRIVAL, {"hp": 100})
	assert_eq(_p.state_of("first_return"), HintPresenter.STATE_UNSEEN)
	assert_eq(_state("first_return", "banked"), HintPresenter.STATE_UNSEEN)
	assert_eq(_p.state_of("first_death"), HintPresenter.STATE_UNSEEN)


func test_return_with_pending_glint_shows_the_banked_line() -> void:
	_to_wilds()
	_step("wilds", BAND)
	_step("wilds", BAND, {"glint": 3})
	_step("hearth", ARRIVAL)
	assert_true(_shown("first_return", "banked"))
	_idle("hearth", ARRIVAL, 60)
	assert_eq(_state("first_return", "banked"), HintPresenter.STATE_COMPLETE)


func test_return_with_a_pending_item_shows_the_banked_line() -> void:
	_to_wilds()
	_step("wilds", BAND)
	_step("wilds", BAND, {"inventory": [_item("a", true)]})
	_step("hearth", ARRIVAL, {"inventory": [_item("a", true)]})
	assert_true(_shown("first_return", "banked"))


func test_return_with_nothing_pending_shows_nothing() -> void:
	_to_wilds()
	_step("wilds", BAND)
	_step("hearth", ARRIVAL)
	assert_eq(_p.state_of("first_return"), HintPresenter.STATE_UNSEEN)


func test_only_the_first_return_shows_a_line() -> void:
	_to_wilds()
	_step("wilds", BAND)
	_step("wilds", BAND, {"glint": 3})
	_step("hearth", ARRIVAL)
	_p.dismiss()
	assert_eq(_state("first_return", "banked"), HintPresenter.STATE_SKIPPED)
	_step("wilds", BAND, {"glint": 5})
	_step("hearth", ARRIVAL)
	assert_ne(_p.active_beat_id, "first_return", "the line shows once")


# --- beats 11 and 12: portals and the board -----------------------------------

func test_practice_door_in_range_shows_its_line() -> void:
	_step("hearth", ARRIVAL)
	_step("hearth", Vector2(13.0, 8.0))
	assert_ne(_state("first_portal", "practice_door"), HintPresenter.STATE_SHOWN, "more than 4 tiles away")
	_step("hearth", Vector2(13.0, 9.0))
	assert_true(_shown("first_portal", "practice_door"))


func test_beat_eleven_door_shows_at_exactly_four_tiles() -> void:
	# Practice door is at (13.0, 12.5); (13.0, 8.5) is exactly NEAR_TILES away.
	_step("hearth", ARRIVAL)
	_step("hearth", Vector2(13.0, 8.5 - 0.0001))
	assert_ne(_state("first_portal", "practice_door"), HintPresenter.STATE_SHOWN, "just over 4 tiles")
	_step("hearth", Vector2(13.0, 8.5))
	assert_true(_shown("first_portal", "practice_door"), "exactly 4.0 tiles")


func test_beat_eleven_portal_shows_at_exactly_four_tiles() -> void:
	_spawn()
	# Portal at PORTAL_AT (6, 8); (10, 8) is exactly NEAR_TILES away and
	# outside the practice-door range.
	var portal := _entrance(PORTAL_AT, false, 10)
	_step("hearth", Vector2(10.0001, 8.0), {"level": 8, "portals": [portal]})
	assert_ne(_state("first_portal", "official_portal"), HintPresenter.STATE_SHOWN, "just over 4 tiles")
	_step("hearth", Vector2(10.0, 8.0), {"level": 8, "portals": [portal]})
	assert_true(_shown("first_portal", "official_portal"), "exactly 4.0 tiles")


func test_a_live_portal_the_viewer_can_enter_shows_the_official_line() -> void:
	_spawn()
	var portal := _entrance(PORTAL_AT, false, 10)
	_step("hearth", PORTAL_AT, {"level": 8, "portals": [portal]})
	_step("hearth", PORTAL_AT, {"level": 8, "portals": [portal]})
	assert_true(_shown("first_portal", "official_portal"))


func test_a_portal_below_the_join_floor_shows_the_floor_line() -> void:
	_spawn()
	var portal := _entrance(PORTAL_AT, false, 20)
	_step("hearth", PORTAL_AT, {"level": 2, "portals": [portal]})
	_step("hearth", PORTAL_AT, {"level": 2, "portals": [portal]})
	assert_true(_shown("first_portal", "join_floor"))


func test_a_closed_portal_the_viewer_is_not_in_shows_no_line() -> void:
	_spawn()
	var portal := _entrance(PORTAL_AT, false, 10)
	portal.closed = true
	_step("hearth", PORTAL_AT, {"level": 8, "portals": [portal]})
	_step("hearth", PORTAL_AT, {"level": 8, "portals": [portal]})
	assert_eq(_state("first_portal", "official_portal"), HintPresenter.STATE_UNSEEN)


func test_entering_the_yard_completes_beat_eleven_and_offers_beat_twelve() -> void:
	_spawn()
	_step("hearth", Vector2(13.0, 9.0))
	_step("hearth", Vector2(13.0, 9.0))
	assert_true(_shown("first_portal", "practice_door"))
	_step("yard", Vector2(10, 10))
	assert_eq(_p.state_of("first_portal"), HintPresenter.STATE_COMPLETE)
	assert_true(_shown("portal_multiplier", "prompt"), "beat 12 follows beat 11")
	_idle("yard", Vector2(10, 10), 120)
	assert_eq(_state("portal_multiplier", "prompt"), HintPresenter.STATE_COMPLETE, "6 s")


func test_entering_a_dungeon_completes_beat_eleven() -> void:
	_spawn()
	_step("vault", Vector2(10, 10))
	assert_eq(_p.state_of("first_portal"), HintPresenter.STATE_COMPLETE)


func test_board_and_portal_in_range_together_show_beat_eleven_first() -> void:
	_spawn()
	# (10.5, 11.5) is within the board's interact range and within 4 tiles of
	# this portal, so both beats would fire on the same tick.
	var stand := Vector2(10.5, 11.5)
	var portal := _entrance(Vector2(9.0, 8.5), false, 10)
	_step("hearth", stand, {"level": 8, "portals": [portal]})
	_step("hearth", stand, {"level": 8, "portals": [portal]})
	assert_eq(_p.active_beat_id, "first_portal", "beat 11 first when both fire together")
	assert_eq(_state("portal_multiplier", "prompt"), HintPresenter.STATE_UNSEEN)
	_step("vault", stand, {"level": 8})
	assert_true(_shown("portal_multiplier", "prompt"), "beat 12 follows once beat 11 completes")


func test_dismissing_beat_eleven_offers_beat_twelve() -> void:
	_step("hearth", ARRIVAL)
	_step("hearth", Vector2(13.0, 9.0))
	assert_true(_shown("first_portal", "practice_door"))
	_p.dismiss()
	assert_eq(_state("first_portal", "practice_door"), HintPresenter.STATE_SKIPPED)
	_step("hearth", Vector2(13.0, 9.0))
	assert_true(_shown("portal_multiplier", "prompt"), "beat 12 follows a skipped beat 11")


func test_a_board_interact_shows_beat_twelve_directly() -> void:
	_step("hearth", ARRIVAL)
	_step("hearth", ARRIVAL)
	assert_eq(_p.state_of("first_portal"), HintPresenter.STATE_UNSEEN)
	_t.note_portal_board_opened()
	assert_true(_shown("portal_multiplier", "prompt"), "board interact shows 12 without beat 11")
	assert_eq(_p.state_of("first_portal"), HintPresenter.STATE_UNSEEN)


func test_the_board_in_range_offers_beat_twelve_first() -> void:
	_step("hearth", ARRIVAL)
	_step("hearth", Vector2(8.0, 6.0))
	assert_ne(_state("portal_multiplier", "prompt"), HintPresenter.STATE_SHOWN, "5 tiles from the board")
	_step("hearth", BOARD)
	assert_true(_shown("portal_multiplier", "prompt"))


func test_closing_the_board_completes_beat_twelve() -> void:
	_step("hearth", ARRIVAL)
	_step("hearth", BOARD)
	_t.note_portal_board_closed()
	assert_eq(_state("portal_multiplier", "prompt"), HintPresenter.STATE_COMPLETE)


func test_m_picker_line_is_offered_only_when_the_board_reports_it() -> void:
	_step("hearth", BOARD)
	_step("hearth", BOARD)
	assert_eq(_state("portal_multiplier", "m_picker"), HintPresenter.STATE_UNSEEN)
	_t.note_m_picker_inspected()
	assert_true(_shown("portal_multiplier", "m_picker"))


# --- optional prompts -----------------------------------------------------------

func test_vendor_and_stash_lines_show_on_interact_in_range() -> void:
	_step("hearth", Vector2(3.5, 8.0))
	_step("hearth", Vector2(3.5, 8.0))
	_t.note_interact_pressed()
	assert_true(_shown("vendor_first", "prompt"))
	assert_eq(_state("stash_first", "prompt"), HintPresenter.STATE_UNSEEN)
	_step("hearth", Vector2(12.5, 8.0))
	_t.note_interact_pressed()
	assert_true(_shown("stash_first", "prompt"))


func test_interact_out_of_range_shows_no_vendor_line() -> void:
	_step("hearth", Vector2(8.0, 4.0))
	_step("hearth", Vector2(8.0, 4.0))
	_t.note_interact_pressed()
	assert_eq(_state("vendor_first", "prompt"), HintPresenter.STATE_UNSEEN)


func test_interact_at_exactly_the_prompt_range_shows_the_vendor_line() -> void:
	var vendor: Dictionary = _t.layout.landmark("vendor")
	var reach: float = float(vendor["radius"]) + _scaling.interact_prompt_range_tiles
	var at_range := Vector2(vendor["pos"].x, vendor["pos"].y + reach)
	var just_out := Vector2(vendor["pos"].x, vendor["pos"].y + reach + 0.0001)
	_step("hearth", just_out)
	_step("hearth", just_out)
	_t.note_interact_pressed()
	assert_eq(_state("vendor_first", "prompt"), HintPresenter.STATE_UNSEEN, "just outside range")
	_step("hearth", at_range)
	_t.note_interact_pressed()
	assert_true(_shown("vendor_first", "prompt"), "exactly at range")


func test_low_focus_line_shows_in_the_wilds_not_in_the_hearth() -> void:
	_step("hearth", ARRIVAL, {"focus": 5.0})
	_step("hearth", ARRIVAL, {"focus": 5.0})
	assert_eq(_state("focus_low", "prompt"), HintPresenter.STATE_UNSEEN)
	_step("wilds", OUTSIDE_BAND, {"focus": 19.0})
	assert_true(_shown("focus_low", "prompt"))
	_idle("wilds", OUTSIDE_BAND, 120, {"focus": 19.0})
	assert_eq(_state("focus_low", "prompt"), HintPresenter.STATE_COMPLETE)


func test_focus_at_twenty_percent_is_not_low() -> void:
	_step("wilds", OUTSIDE_BAND, {"focus": 20.0})
	_step("wilds", OUTSIDE_BAND, {"focus": 20.0})
	assert_eq(_state("focus_low", "prompt"), HintPresenter.STATE_UNSEEN)


# --- class (beat 2) ---------------------------------------------------------------

func test_a_class_on_the_character_completes_creation() -> void:
	_step("hearth", ARRIVAL)
	assert_eq(_state("class_pick", "creation"), HintPresenter.STATE_COMPLETE)


func test_hearth_class_change_shows_the_change_line() -> void:
	_step("hearth", ARRIVAL, {"class_id": "warden"})
	_step("hearth", ARRIVAL, {"class_id": "warden"})
	_step("hearth", ARRIVAL, {"class_id": "ranger"})
	assert_true(_shown("class_pick", "hearth_change"))


func test_creation_hooks_follow_the_ui_signals() -> void:
	_t.note_creation_shown()
	assert_true(_shown("class_pick", "creation"))
	_t.note_hardcore_option_seen()
	assert_true(_shown("class_pick", "hardcore_mode"))
	_t.note_class_committed()
	assert_eq(_state("class_pick", "creation"), HintPresenter.STATE_COMPLETE)
