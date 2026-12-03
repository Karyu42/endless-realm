extends GutTest
## Width audit (gear-tiers.md S5 / §5): values at E_MAX and T_MAX stay
## inside signed int64, and overflow-safe helpers match the integer formulas.


const I64_MAX: int = 9223372036854775807
const WARDEN_BASE: int = 5500


func _scaling() -> SimScaling:
	return DataCatalog.load_default().scaling


func test_guard_rails_match_the_design() -> void:
	assert_eq(SimScaling.E_MAX, 1000000)
	assert_eq(SimScaling.T_MAX, 250000)
	assert_eq(Int64Math.MAX, I64_MAX)


func test_int64_math_mul_add_div_and_add_sat() -> void:
	assert_eq(Int64Math.mul_add_div(3, 4, 2, 5), 2)
	assert_eq(Int64Math.mul_add_div(0, 10, 100, 7), 14)
	assert_eq(Int64Math.mul_add_div(10, 0, 100, 7), 14)
	assert_eq(Int64Math.mul_add_div(10, 10, 0, 0), 0)
	assert_eq(Int64Math.mul_add_div(-1, 10, 0, 1), 0)
	assert_eq(Int64Math.add_sat(10, 20), 30)
	assert_eq(Int64Math.add_sat(I64_MAX, 1), I64_MAX)
	assert_eq(Int64Math.add_sat(I64_MAX - 5, 3), I64_MAX - 2)
	assert_eq(Int64Math.mul_sat(I64_MAX, 2), I64_MAX)
	assert_eq(Int64Math.mul_sat(0, I64_MAX), 0)
	# Product that does not fit in int64; quotient is exact.
	assert_eq(Int64Math.mul_add_div(10000000000, 10000000000, 0, 10000000000), 10000000000)
	assert_eq(Int64Math.mul_add_div(I64_MAX, 1, 0, 1), I64_MAX)
	# Half-up remainder edges, including a denom that would overflow 2*denom
	# if doubled in place.
	assert_eq(Int64Math.div_half_up(50, 100), 1)
	assert_eq(Int64Math.div_half_up(49, 100), 0)
	assert_eq(Int64Math.div_half_up(150, 100), 2)
	assert_eq(Int64Math.div_half_up(0, 100), 0)
	assert_eq(Int64Math.div_half_up(51, 100), 1)
	assert_eq(Int64Math.div_half_up(5, 0), 0)
	assert_eq(Int64Math.div_half_up(-150, 100), -2)


func test_keep_hp_fraction_matches_published_and_e_max_cases() -> void:
	var s := _scaling()
	# Existing content-v0.1 / Warden golden at E=10, n 8→9.
	assert_eq(s.keep_hp_fraction(29906, 49844, 52874), 31724)
	# Warden at E_MAX: n=1 at full HP to n=50, and 60% n=8 to n=9.
	# Goldens are the §3.5 integer formula evaluated in unbounded ints.
	var max1: int = s.encounter_hp(WARDEN_BASE, SimScaling.E_MAX, 1, "boss")
	var max50: int = s.encounter_hp(WARDEN_BASE, SimScaling.E_MAX, 50, "boss")
	assert_eq(max1, 275005225)
	assert_eq(max50, 6107866047)
	assert_lt(max50, I64_MAX)
	assert_eq(s.keep_hp_fraction(max1, max1, max50), 6107866047)
	var max8: int = s.encounter_hp(WARDEN_BASE, SimScaling.E_MAX, 8, "boss")
	var max9: int = s.encounter_hp(WARDEN_BASE, SimScaling.E_MAX, 9, "boss")
	assert_eq(max8, 1718782656)
	assert_eq(max9, 1823284642)
	var cur8: int = (max8 * 60 + 50) / 100
	assert_eq(cur8, 1031269594)
	assert_eq(s.keep_hp_fraction(cur8, max8, max9), 1093970786)
	# Equal max HP, mid-life: identity.
	assert_eq(s.keep_hp_fraction(max50, max50, max50), max50)
	# A product of two E_MAX n=50 HPs does not fit in int64; the helper
	# must still return the exact integer quotient.
	assert_eq(Int64Math.mul_add_div(max50, max50, 0, max50), max50)
	assert_true(Int64Math.would_mul_overflow(max50, max50))


func test_encounter_and_scaled_hp_at_e_max_stay_in_int64() -> void:
	var s := _scaling()
	assert_eq(s.encounter_hp(WARDEN_BASE, 1, 1, "boss"), 5500)
	assert_eq(s.encounter_hp(WARDEN_BASE, 10, 8, "boss"), 49844)
	var e_max_n50: int = s.encounter_hp(WARDEN_BASE, SimScaling.E_MAX, 50, "boss")
	assert_eq(e_max_n50, 6107866047)
	assert_gt(e_max_n50, 0)
	assert_lt(e_max_n50, I64_MAX)
	# E above the rail equals E_MAX.
	assert_eq(s.encounter_hp(WARDEN_BASE, SimScaling.E_MAX + 5000, 50, "boss"), e_max_n50)
	# Thornguard class HP at E_MAX, no gear.
	var player: int = s.scaled_hp(200, SimScaling.E_MAX, 0)
	assert_eq(player, 10000190)
	assert_lt(player, I64_MAX)
	# Armor + charm at T_MAX added to class HP still fits (gear-tiers.md §5).
	# Armor (30 × g100 + 50) div 100 and charm HP (20 × g100 + 50) div 100.
	var g100: int = 100 + 25 * SimScaling.T_MAX
	assert_eq(g100, 6250100)
	var armor_hp: int = Int64Math.div_half_up(30 * g100, 100)
	var charm_hp: int = Int64Math.div_half_up(20 * g100, 100)
	assert_eq(armor_hp, 1875030)
	assert_eq(charm_hp, 1250020)
	var stacked: int = s.scaled_hp(200, SimScaling.E_MAX, armor_hp + charm_hp)
	assert_eq(stacked, 10000190 + 1875030 + 1250020)
	assert_lt(stacked, I64_MAX)
	assert_lt(30 * g100, I64_MAX)


func test_t_star_and_portal_content_level_cap_e() -> void:
	var s := _scaling()
	assert_eq(s.t_star(1), 0)
	assert_eq(s.t_star(5), 1)
	assert_eq(s.t_star(SimScaling.E_MAX), 200000)
	assert_eq(s.t_star(SimScaling.E_MAX + 100), 200000)
	assert_eq(s.t_star(0), 0)
	assert_eq(s.portal_content_level(15, 50), 8)
	assert_eq(s.portal_content_level(10, 100), 10)
	# Uncapped, B=E_MAX and M=1.50 would be 1,500,000.
	assert_eq(s.portal_content_level(SimScaling.E_MAX, 150), SimScaling.E_MAX)
	assert_eq(s.instance_base_level(10, 20), 20)
	assert_eq(s.instance_base_level(SimScaling.E_MAX + 1, 1), SimScaling.E_MAX)
	assert_eq(s.m100_of_level(SimScaling.E_MAX), 5000095)
	assert_eq(s.m100_of_level(SimScaling.E_MAX + 9), 5000095)


func test_xp_and_published_costs_fit_int64_at_the_rails() -> void:
	var s := _scaling()
	var kill: int = s.kill_xp_tenths(SimScaling.E_MAX)
	assert_eq(kill, 5000095)
	assert_lt(kill, I64_MAX)
	assert_eq(s.kill_xp_tenths(SimScaling.E_MAX + 50), kill)
	var xp_next: int = s.xp_to_next(SimScaling.E_MAX)
	assert_gt(xp_next, 0)
	assert_lt(xp_next, I64_MAX)
	# Tight enough bound: every step is at most xp_to_next(E_MAX), so total
	# tenths to reach E_MAX cannot pass 2^63-1 (gear-tiers.md §5).
	assert_true(Int64Math.would_mul_overflow(SimScaling.E_MAX, xp_next) == false)
	var tenths_bound: int = Int64Math.mul_sat(Int64Math.mul_sat(SimScaling.E_MAX, xp_next), 10)
	assert_gt(tenths_bound, 0)
	assert_lt(tenths_bound, I64_MAX)
	# Published cumulative Glint T0→T_MAX and a 1000-step batch just below it.
	var t: int = SimScaling.T_MAX
	var cum_glint: int = 100 * t + 25 * t * (t + 1) / 2
	assert_eq(cum_glint, 781278125000)
	assert_lt(cum_glint, I64_MAX)
	var k: int = 1000
	var from_t: int = SimScaling.T_MAX - k
	var batch: int = k * (100 + 25 * from_t) + 25 * k * (k + 1) / 2
	assert_eq(batch, 6237612500)
	assert_lt(batch, I64_MAX)
	# Existing mid-range overflow test still holds past 2^31 whole XP.
	assert_gt(s.total_xp_to_reach(4000), s.total_xp_to_reach(1000))
	assert_lt(s.total_xp_to_reach(4000), I64_MAX)


func test_level_ups_stop_at_e_max() -> void:
	var catalog := DataCatalog.load_default()
	var cfg := SimConfig.new()
	cfg.fire_rate_shots_per_s = 0.0
	var sim := LocalSim.new(cfg, 0.0, 0.0, catalog)
	sim.set_player_class("thornguard")
	var p: SimPlayerState = sim.get_player(1)
	p.level = SimScaling.E_MAX
	p.xp_tenths = 0
	assert_eq(sim.grant_xp_tenths(5000095), 0)
	assert_eq(sim.player_level(), SimScaling.E_MAX)
	assert_eq(sim.xp_tenths(), 0)
	p.level = SimScaling.E_MAX - 1
	p.xp_tenths = 0
	var need: int = catalog.scaling.xp_to_next_tenths(SimScaling.E_MAX - 1)
	var gained: int = sim.grant_xp_tenths(need + 40)
	assert_eq(gained, 1)
	assert_eq(sim.player_level(), SimScaling.E_MAX)
	assert_eq(sim.xp_tenths(), 0, "leftover into a level past E_MAX is dropped")


func test_caps_and_div_delegate_to_int64_math() -> void:
	var s := _scaling()
	# Upper-only: negatives and zero are unchanged (GE semantics).
	assert_eq(s.cap_level(-7), -7)
	assert_eq(s.cap_tier(-7), -7)
	assert_eq(Int64Math.cap_level(-7), -7)
	assert_eq(Int64Math.cap_tier(-7), -7)
	assert_eq(s.cap_level(0), 0)
	assert_eq(s.cap_tier(0), 0)
	assert_eq(s.cap_level(SimScaling.E_MAX), SimScaling.E_MAX)
	assert_eq(s.cap_level(SimScaling.E_MAX + 1), SimScaling.E_MAX)
	assert_eq(s.cap_tier(SimScaling.T_MAX + 1), SimScaling.T_MAX)
	# SimScaling and Int64Math agree after a catalog bind.
	assert_eq(s.cap_level(1000005), Int64Math.cap_level(1000005))
	assert_eq(s.cap_tier(250001), Int64Math.cap_tier(250001))
	assert_eq(Int64Math.e_max(), 1000000)
	assert_eq(Int64Math.t_max(), 250000)
	var cases: Array = [
		[50, 100], [49, 100], [51, 100], [150, 100], [0, 100], [100, 100],
		[-50, 100], [-49, 100], [-51, 100], [-150, 100],
		[I64_MAX, 1], [I64_MAX, 2], [-I64_MAX, 1], [5, 0],
	]
	for c in cases:
		assert_eq(SimScaling.div_half_up(c[0], c[1]), Int64Math.div_half_up(c[0], c[1]), "div %s/%s" % [c[0], c[1]])
	# Fallback limits apply when no catalog is bound.
	Int64Math.bind_gear_tiers(null)
	assert_eq(Int64Math.e_max(), Int64Math.E_MAX)
	assert_eq(Int64Math.t_max(), Int64Math.T_MAX)
	assert_eq(Int64Math.cap_level(Int64Math.E_MAX + 8), Int64Math.E_MAX)
	assert_eq(Int64Math.cap_tier(Int64Math.T_MAX + 8), Int64Math.T_MAX)
	assert_eq(Int64Math.cap_level(-7), -7)
	# Restore the catalog bind so later tests see packed limits.
	DataCatalog.load_default()
	assert_eq(Int64Math.e_max(), 1000000)
