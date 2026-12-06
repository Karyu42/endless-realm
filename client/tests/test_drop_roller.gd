extends GutTest
## S4: drop-tier roller. Offsets merge into T0, E and T are clamped at
## the catalog limits, weights must sum to 100, and a fixed seed is
## deterministic (exact histograms, not statistical bounds).

const SEED: int = 12345
const STREAM: int = 1
const N: int = 10000


func _loot() -> LootTables:
	return DataCatalog.load_default().loot


func _hist(loot: LootTables, e: int, row: String) -> Dictionary:
	var counts: Dictionary = {}
	var rng := PCG32.new(SEED, STREAM)
	for _i in range(N):
		var t: int = loot.roll_tier(rng, e, row)
		counts[t] = int(counts.get(t, 0)) + 1
	return counts


func test_normal_row_histograms_are_exact_for_a_fixed_seed() -> void:
	var loot := _loot()
	# E=1 → T* = 0; offsets -1 and 0 both land on T0 (90%).
	assert_eq(_hist(loot, 1, "normal"), {0: 8992, 1: 907, 2: 101})
	# E=5 → T* = 1; the four offsets stay distinct.
	assert_eq(_hist(loot, 5, "normal"), {0: 2512, 1: 6480, 2: 907, 3: 101})


func test_boss_deep_row_histogram_and_determinism() -> void:
	var loot := _loot()
	assert_true(loot.row_weights_ok(loot.tier_rows["boss_deep"]))
	assert_eq(_hist(loot, 5, "boss_deep"), {1: 3953, 2: 3469, 3: 2061, 4: 517})
	# The same seed and stream always yields the same sequence.
	var a := PCG32.new(SEED, STREAM)
	var b := PCG32.new(SEED, STREAM)
	for i in range(64):
		assert_eq(loot.roll_tier(a, 20, "boss_deep"), loot.roll_tier(b, 20, "boss_deep"), "draw %d" % i)


func test_negative_offset_merges_into_t0() -> void:
	var loot := _loot()
	assert_eq(loot.resolve_rolled_tier(0, -1), 0)
	assert_eq(loot.resolve_rolled_tier(0, 0), 0)
	assert_eq(loot.resolve_rolled_tier(1, -1), 0)
	assert_eq(loot.resolve_rolled_tier(2, -1), 1)
	# A normal roll at E=1 never produces a negative stored tier.
	var rng := PCG32.new(7, 1)
	for _i in range(2000):
		assert_gte(loot.roll_tier(rng, 1, "normal"), 0)


func test_e_max_and_t_max_clamps() -> void:
	var loot := _loot()
	# Content levels above e_max use T*(e_max), so the first draw matches.
	var over := PCG32.new(99, 2)
	var cap := PCG32.new(99, 2)
	assert_eq(loot.roll_tier(over, loot.e_max + 5000, "normal"), loot.roll_tier(cap, loot.e_max, "normal"))
	assert_eq(loot.e_max, 1000000)
	assert_eq(loot.t_max, 250000)
	# At E_MAX, T* is 200,000; a +3 offset stays under T_MAX with the
	# published limits, so the test also covers a lowered cap.
	loot.t_max = 200000
	assert_eq(loot.resolve_rolled_tier(200000, 0), 200000)
	assert_eq(loot.resolve_rolled_tier(200000, 1), 200000)
	assert_eq(loot.resolve_rolled_tier(200000, 3), 200000)
	assert_eq(loot.resolve_rolled_tier(199999, 0), 199999)
	assert_eq(loot.resolve_rolled_tier(199999, 1), 200000)
	# Addition is capped, not wrapped, even for a huge offset.
	assert_eq(loot.resolve_rolled_tier(200000, 9223372036854775807), 200000)
	var rng := PCG32.new(3, 1)
	for _i in range(200):
		assert_lte(loot.roll_tier(rng, SimScaling.E_MAX, "boss_deep"), 200000)


func test_invalid_weights_fail_closed_to_t0() -> void:
	var loot := _loot()
	loot.tier_rows["bad_sum"] = [{"offset": 2, "w": 40}, {"offset": 3, "w": 40}]
	loot.tier_rows["neg_w"] = [{"offset": 2, "w": -1}, {"offset": 0, "w": 101}]
	assert_false(loot.row_weights_ok(loot.tier_rows["bad_sum"]))
	assert_false(loot.row_weights_ok(loot.tier_rows["neg_w"]))
	var ids: PackedStringArray = loot.invalid_tier_row_ids()
	assert_true(ids.has("loot.tier_rows.bad_sum"))
	assert_true(ids.has("loot.tier_rows.neg_w"))
	var rng := PCG32.new(SEED, STREAM)
	var before: int = rng.uint32()
	var rng2 := PCG32.new(SEED, STREAM)
	assert_eq(loot.roll_tier(rng2, 25, "bad_sum"), 0, "invalid row does not roll")
	# Fail closed without drawing, so the stream is unused.
	assert_eq(rng2.uint32(), before)
	assert_eq(loot.roll_tier(PCG32.new(SEED, STREAM), 25, "neg_w"), 0)
	# Catalog rows still validate.
	assert_true(loot.row_weights_ok(loot.tier_rows["normal"]))
	assert_true(loot.row_weights_ok(loot.tier_rows["boss"]))
	assert_true(loot.row_weights_ok(loot.tier_rows["boss_deep"]))
