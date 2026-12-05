extends GutTest
## Carried-in levels are clamped on load, and the join-floor and kill-XP paths
## saturate, so a level outside the normal range cannot wrap an int64.
## Also pins the documented input range of Int64Math.mul_add_div.


const I64_MAX: int = 9223372036854775807
const I64_MIN: int = -9223372036854775808


func _scaling() -> SimScaling:
	return DataCatalog.load_default().scaling


func test_below_join_floor_saturates() -> void:
	var s := _scaling()
	# In-range behaviour is unchanged.
	assert_true(s.below_join_floor(4, 10))
	assert_false(s.below_join_floor(5, 10))
	assert_false(s.below_join_floor(1, 1))
	# A huge level is never below the floor, whatever the content level.
	assert_false(s.below_join_floor(I64_MAX, 10))
	assert_false(s.below_join_floor(I64_MAX, SimScaling.E_MAX))
	assert_false(s.below_join_floor(I64_MAX, I64_MAX))
	assert_false(s.below_join_floor(I64_MAX / 2, 10))
	# A huge content level is capped, so a small level stays below it.
	assert_true(s.below_join_floor(1, I64_MAX))
	assert_true(s.below_join_floor(5, I64_MAX))
	# Negative levels are below any floor and never wrap.
	assert_true(s.below_join_floor(-1, 1))
	assert_true(s.below_join_floor(-1, 10))
	assert_true(s.below_join_floor(I64_MIN, 10))
	assert_true(s.below_join_floor(I64_MIN, I64_MIN))
	assert_true(s.below_join_floor(I64_MIN + 1, 1))
	# Negative content level never demands more than level 0.
	assert_false(s.below_join_floor(1, -5))
	assert_false(s.below_join_floor(1, I64_MIN))


func test_credited_kill_tenths_saturates() -> void:
	var s := _scaling()
	# In-range values are unchanged.
	assert_eq(s.credited_kill_tenths(10, 10, "normal"), 145)
	assert_eq(s.credited_kill_tenths(40, 25, "normal"), s.kill_xp_tenths(35))
	assert_eq(s.credited_kill_tenths(10, 15, "normal"), 109)
	# A level beyond E_MAX behaves exactly like E_MAX, never a wrapped value.
	for rank in ["normal", "elite", "boss"]:
		var at_cap: int = s.credited_kill_tenths(10, SimScaling.E_MAX, rank)
		assert_true(at_cap >= 0, "cap %s" % rank)
		for le in [SimScaling.E_MAX + 1, I64_MAX - 10, I64_MAX - 9, I64_MAX - 1, I64_MAX]:
			assert_eq(s.credited_kill_tenths(10, le, rank), at_cap, "%s le=%d" % [rank, le])
		# Negative levels act as level 1.
		var at_one: int = s.credited_kill_tenths(10, 1, rank)
		assert_gt(at_one, 0, "one %s" % rank)
		for le in [0, -1, -7, I64_MIN + 1, I64_MIN]:
			assert_eq(s.credited_kill_tenths(10, le, rank), at_one, "%s le=%d" % [rank, le])
	# Content level is capped too.
	assert_eq(s.credited_kill_tenths(I64_MAX, 5, "normal"), s.credited_kill_tenths(SimScaling.E_MAX, 5, "normal"))
	assert_eq(s.credited_kill_tenths(I64_MAX, I64_MAX, "boss"), s.credited_kill_tenths(SimScaling.E_MAX, SimScaling.E_MAX, "boss"))


func test_over_level_penalty_and_effective_level_do_not_wrap() -> void:
	var s := _scaling()
	assert_eq(s.over_level_penalty(I64_MAX, I64_MIN), s.over_level_penalty(SimScaling.E_MAX, I64_MIN))
	assert_eq(s.over_level_penalty(I64_MIN, I64_MAX), 1.0)
	assert_eq(s.effective_level(I64_MAX, I64_MAX, true), SimScaling.E_MAX)
	assert_eq(s.effective_level(I64_MAX, 10, true), 10 + s.sync_plus)
	assert_eq(s.effective_level(I64_MAX, 10, false), SimScaling.E_MAX)


func test_carried_level_is_clamped_on_load() -> void:
	var sim := LocalSim.new(SimConfig.new())
	var pid: int = 1  # LocalSim's built-in player
	var carry := PlayerCarry.from_sim(sim.get_player(pid), null)
	for case in [
		[I64_MAX, SimScaling.E_MAX],
		[SimScaling.E_MAX + 1, SimScaling.E_MAX],
		[SimScaling.E_MAX, SimScaling.E_MAX],
		[37, 37],
		[1, 1],
		[0, 1],
		[-5, 1],
		[I64_MIN, 1],
	]:
		carry.level = case[0]
		sim.apply_carried_player(carry, 1.0, 1.0)
		assert_eq(sim.get_player(pid).level, case[1], "apply_carried_player level %d" % case[0])
		carry.level = case[0]
		sim.apply_carried_progression(carry)
		assert_eq(sim.get_player(pid).level, case[1], "apply_carried_progression level %d" % case[0])
		assert_gt(sim.player_max_hp(), 0, "max HP stays positive at level %d" % case[0])


func test_mul_add_div_documented_range() -> void:
	# add at the top of the documented range is exact on the wide path:
	# (2^40 × 2^40 + (MAX - 65535)) ÷ 2^40 = 2^40 + 8388607.
	var big: int = 1 << 40
	assert_eq(Int64Math.mul_add_div(big, big, I64_MAX - 65535, big), 1099520016383)
	# add is exact whenever the narrow path applies, even at MAX.
	assert_eq(Int64Math.mul_add_div(0, 10, I64_MAX, 7), I64_MAX / 7)
	assert_eq(Int64Math.mul_add_div(1, 1, I64_MAX - 1, 2), I64_MAX / 2)
	# Ordinary callers (constants, half a denominator) stay far inside the range.
	assert_eq(Int64Math.mul_add_div(3, 4, 50, 100), 0)
	assert_eq(Int64Math.mul_add_div(I64_MAX, 2, 5000, 10000), 1844674407370955)
