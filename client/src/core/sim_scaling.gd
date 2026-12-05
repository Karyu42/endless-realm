class_name SimScaling
extends RefCounted
## Vision §3 and §4 coefficients, loaded from data/scaling.json.
## Formulas live here; the JSON only stores the numbers.

## Fallback rails used only when DataCatalog.gear_tiers is not loaded.
## Live limits come from Int64Math (and so from gear_tiers.json).
const E_MAX: int = Int64Math.E_MAX
const T_MAX: int = Int64Math.T_MAX

var m_intercept: float = 1.0
var m_per_level: float = 0.05
var g_intercept: float = 1.0
var g_per_tier: float = 0.25
## Integer form of g: g100(T) = intercept + per_tier × T (gear-tiers.md §2).
## Filled from scaling.json as 100 × the floats, then checked against
## data/gear_tiers.json in DataCatalog.
var g100_intercept: int = 0
var g100_per_tier: int = 0
var kill_xp_coef: float = 10.0
var kills_to_level_base: float = 10.0
var kills_to_level_coef: float = 2.0
var kills_to_level_exp: float = 0.75
var type_mult_normal: int = 1
var type_mult_elite: int = 5
var type_mult_boss: int = 50
var under_level_cap: int = 10
var over_level_penalty_per_level: float = 0.05
var over_level_penalty_min: float = 0.1
var sync_plus: int = 5
## Client prompt / auto-select range, center to center, in tiles (content-v0.1 §1.5).
var interact_prompt_range_tiles: float = 0.0
## Host accept tolerance for interact_target_id, center to center (content-v0.1 §1.5).
var interact_accept_range_tiles: float = 0.0
## Fixed E for every practice-yard enemy (content-v0.1 §2.4).
var practice_yard_content_level: int = 0
## Portal M100 accept window and join floor (vision §6). 0 means the packed
## field was missing; is_valid_m100 then fails closed.
var portal_m100_min: int = 0
var portal_m100_max: int = 0
var portal_m100_step: int = 0
var portal_join_floor_numer: int = 0
var portal_join_floor_denom: int = 0
var portal_entrance_lifetime_ticks: int = 0
var _portal_present: Dictionary = {}
## Vision §3.5 group HP curve. 0 means the packed field was missing.
var group_kink: int = 0
var group_n_max: int = 0
var group_normal_k: int = 0
var group_normal_t: int = 0
var group_boss_k: int = 0
var group_boss_t: int = 0
## Vision §6 Riftstone yield coefficient (4 in the v0.1 pack).
var riftstone_yield_coef: int = 0
## Limits come from DataCatalog.gear_tiers (single source for e_max / t_max).
var _gear_tiers: GearTiers = null


static func from_json(d: Dictionary) -> SimScaling:
	var s := SimScaling.new()
	s.m_intercept = float(d.get("m_intercept", 1.0))
	s.m_per_level = float(d.get("m_per_level", 0.05))
	s.g_intercept = float(d.get("g_intercept", 1.0))
	s.g_per_tier = float(d.get("g_per_tier", 0.25))
	s.g100_intercept = round_half_up(s.g_intercept * 100.0)
	s.g100_per_tier = round_half_up(s.g_per_tier * 100.0)
	var xp: Variant = d.get("xp", {})
	if xp is Dictionary:
		s.kill_xp_coef = float(xp.get("kill_xp_coef", 10.0))
		s.kills_to_level_base = float(xp.get("kills_to_level_base", 10.0))
		s.kills_to_level_coef = float(xp.get("kills_to_level_coef", 2.0))
		s.kills_to_level_exp = float(xp.get("kills_to_level_exp", 0.75))
		s.under_level_cap = int(xp.get("under_level_cap", 10))
		s.over_level_penalty_per_level = float(xp.get("over_level_penalty_per_level", 0.05))
		s.over_level_penalty_min = float(xp.get("over_level_penalty_min", 0.1))
		var tm: Variant = xp.get("type_mult", {})
		if tm is Dictionary:
			s.type_mult_normal = int(tm.get("normal", 1))
			s.type_mult_elite = int(tm.get("elite", 5))
			s.type_mult_boss = int(tm.get("boss", 50))
	var sync: Variant = d.get("sync_plus", 5)
	s.sync_plus = int(sync)
	s.interact_prompt_range_tiles = float(d.get("interact_prompt_range_tiles", 0.0))
	s.interact_accept_range_tiles = float(d.get("interact_accept_range_tiles", 0.0))
	s.practice_yard_content_level = int(d.get("practice_yard_content_level", 0))
	var portal: Variant = d.get("portal", {})
	if portal is Dictionary:
		var pd: Dictionary = portal
		for key in pd.keys():
			s._portal_present[String(key)] = true
		if pd.has("m100_min"):
			s.portal_m100_min = int(pd["m100_min"])
		if pd.has("m100_max"):
			s.portal_m100_max = int(pd["m100_max"])
		if pd.has("m100_step"):
			s.portal_m100_step = int(pd["m100_step"])
		if pd.has("join_floor_numer"):
			s.portal_join_floor_numer = int(pd["join_floor_numer"])
		if pd.has("join_floor_denom"):
			s.portal_join_floor_denom = int(pd["join_floor_denom"])
		if pd.has("entrance_lifetime_ticks"):
			s.portal_entrance_lifetime_ticks = int(pd["entrance_lifetime_ticks"])
	var gh: Variant = d.get("group_hp", {})
	if gh is Dictionary:
		s.group_kink = int(gh.get("kink", 0))
		s.group_n_max = int(gh.get("n_max", 0))
		var normal: Variant = gh.get("normal", {})
		if normal is Dictionary:
			s.group_normal_k = int(normal.get("k", 0))
			s.group_normal_t = int(normal.get("t", 0))
		var boss: Variant = gh.get("boss", {})
		if boss is Dictionary:
			s.group_boss_k = int(boss.get("k", 0))
			s.group_boss_t = int(boss.get("t", 0))
	var rs: Variant = d.get("riftstone", {})
	if rs is Dictionary:
		s.riftstone_yield_coef = int(rs.get("yield_coef", 0))
	return s


static func round_half_up(x: float) -> int:
	## Positive-side half-up, as used in vision §3.4 and content-v0.1.
	if x >= 0.0:
		return int(floor(x + 0.5))
	return int(ceil(x - 0.5))


func m(level: int) -> float:
	return m_intercept + m_per_level * float(cap_level(level) - 1)


func g(tier: int) -> float:
	return g_intercept + g_per_tier * float(maxi(cap_tier(tier), 0))


func bind_gear_tiers(gear: GearTiers) -> void:
	_gear_tiers = gear
	Int64Math.bind_gear_tiers(gear)


## Upper-only cap so existing floors (level 0, negative tiers) stay as they are.
## Limits come from DataCatalog.gear_tiers when bound, else Int64Math fallbacks.
func cap_level(level: int) -> int:
	return Int64Math.cap_level(level, _level_hi())


func cap_tier(tier: int) -> int:
	return Int64Math.cap_tier(tier, _tier_hi())


func _level_hi() -> int:
	if _gear_tiers != null and _gear_tiers.e_max > 0:
		return _gear_tiers.e_max
	return Int64Math.e_max()


func _tier_hi() -> int:
	if _gear_tiers != null and _gear_tiers.t_max > 0:
		return _gear_tiers.t_max
	return Int64Math.t_max()


## g100(T) = 100 + 25 T at the packed coefficients. Integer, T in [0, t_max].
func g100(tier: int) -> int:
	var t: int = maxi(cap_tier(tier), 0)
	return GearTiers.sat_add(g100_intercept, GearTiers.sat_mul(g100_per_tier, t))


func t_star(content_level: int) -> int:
	var e: int = cap_level(content_level)
	if e <= 0:
		return 0
	var t: int = int(e / 5)
	return cap_tier(t)


## T_eff = min(T, T*(E) + 3) (vision §4.1). T in [0, t_max], E capped at e_max.
func t_eff(tier: int, content_level: int) -> int:
	var t: int = maxi(cap_tier(tier), 0)
	return mini(t, t_star(content_level) + GearTiers.T_EFF_ABOVE_STAR)


## Half-up of coef × g(T) in integer hundredths: (coef × g100 + 50) div 100.
## Used for armor HP/Ward and charm HP/Ward (gear-tiers.md §2).
func scaled_stat(coef: int, tier: int) -> int:
	return div_half_up(GearTiers.sat_mul(coef, g100(tier)), 100)


## Weapon projectile damage in hundredths: base × g100. Exact, never rounded.
func weapon_damage_hundredths(base: int, tier: int) -> int:
	return GearTiers.sat_mul(base, g100(tier))


## Twice the projectile damage. Exact for the packed even bases (12, 14, 30),
## so a half-damage like 37.5 is 75 (gear-tiers.md §9 w.*.x2 goldens).
## Uses prod / 50 so 2 × (base × g100) is never formed.
func weapon_damage_x2(base: int, tier: int) -> int:
	return GearTiers.sat_mul(base, g100(tier)) / 50


## Remainder-based half-up division for denom > 0 (gear-tiers.md §5).
## Delegates to Int64Math so there is one implementation.
static func div_half_up(numer: int, denom: int) -> int:
	return Int64Math.div_half_up(numer, denom)


func type_mult(rank: String) -> int:
	match rank:
		"elite":
			return type_mult_elite
		"boss":
			return type_mult_boss
		_:
			return type_mult_normal


## killXP(E) = 10 × m(E), stored as tenths so L10 is exactly 145.
func kill_xp_tenths(content_level: int) -> int:
	# 10 * 10 * m(L) = 100 * (1 + 0.05*(L-1)) = 100 + 5*(L-1) at the default coefficients.
	return round_half_up(kill_xp_coef * 10.0 * m(content_level))


func kills_to_level(level: int) -> float:
	return kills_to_level_base + kills_to_level_coef * pow(float(level), kills_to_level_exp)


## Whole XP to go from `level` to `level+1` (vision table). Stored XP uses tenths.
func xp_to_next(level: int) -> int:
	return round_half_up(float(kill_xp_tenths(level)) / 10.0 * kills_to_level(level))


func xp_to_next_tenths(level: int) -> int:
	return xp_to_next(level) * 10


## Sum of xpToNext(1)..xpToNext(level-1), in whole XP. Safe for level 1000+.
func total_xp_to_reach(level: int) -> int:
	var total: int = 0
	var l: int = 1
	while l < level:
		total += xp_to_next(l)
		l += 1
	return total


func over_level_penalty(le: int, content_level: int) -> float:
	# Both levels are clamped to [0, e_max] first so the difference cannot wrap.
	var steps: int = maxi(0, maxi(cap_level(le), 0) - maxi(cap_level(content_level), 0))
	var p: float = 1.0 - over_level_penalty_per_level * float(steps)
	if p < over_level_penalty_min:
		p = over_level_penalty_min
	if p > 1.0:
		p = 1.0
	return p


## Credited tenths for one kill (vision §3.4). M scales XP only through E.
func credited_kill_tenths(content_level: int, le: int, rank: String) -> int:
	# Levels start at 1 and stop at e_max. Clamping first keeps le + cap from
	# wrapping for a level that was never produced by normal play.
	var lv: int = maxi(1, cap_level(le))
	var e_eff: int = mini(cap_level(content_level), lv + under_level_cap)
	var raw: float = float(kill_xp_tenths(e_eff) * type_mult(rank)) * over_level_penalty(lv, content_level)
	return round_half_up(raw)


func effective_level(lp: int, content_level: int, in_portal: bool) -> int:
	var le: int = lp
	if in_portal:
		le = mini(lp, cap_level(content_level) + sync_plus)
	return cap_level(le)


## Max HP from a class base, rounded half-up in integer hundredths of m.
func scaled_hp(base_hp: int, level: int, gear_hp: int = 0) -> int:
	var m100: int = m100_of_level(level)
	var prod: int = GearTiers.sat_mul(maxi(base_hp, 0), m100)
	return Int64Math.add_sat(div_half_up(prod, 100), maxi(gear_hp, 0))


func in_prompt_range(distance: float) -> bool:
	return distance <= interact_prompt_range_tiles


func in_accept_range(distance: float) -> bool:
	return distance <= interact_accept_range_tiles


func missing_pack_ids() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for field in [
		"m100_min", "m100_max", "m100_step",
		"join_floor_numer", "join_floor_denom", "entrance_lifetime_ticks"
	]:
		if not _portal_present.has(field):
			ids.append("scaling.portal.%s" % field)
	return ids


## Vision §6: 50 ≤ M100 ≤ 150 and M100 % step == 0. Fails closed if step is 0.
func is_valid_m100(m100: int) -> bool:
	if portal_m100_step <= 0:
		return false
	if m100 < portal_m100_min or m100 > portal_m100_max:
		return false
	return m100 % portal_m100_step == 0


## B is the higher of the dungeon base level and the opener's real Lp.
func instance_base_level(dungeon_base: int, opener_lp: int) -> int:
	return cap_level(maxi(dungeon_base, opener_lp))


## E = max(1, (B × M100 + 50) div 100), vision §6, then capped at e_max.
func portal_content_level(base_level: int, m100: int) -> int:
	var b: int = cap_level(base_level)
	var mul: int = m100 if m100 > 0 else 0
	var e: int = maxi(1, Int64Math.mul_add_div(b, mul, 50, 100))
	return cap_level(e)


## True when real Lp is below the join floor (Lp < numer/denom × E).
## Saturating: a level below 1 is below any floor, and both sides are formed
## with overflow-safe products, so no input can wrap the comparison.
func below_join_floor(lp: int, content_level: int) -> bool:
	if portal_join_floor_denom <= 0:
		return true
	if lp < 0:
		return true
	var lhs: int = Int64Math.mul_sat(cap_level(lp), portal_join_floor_denom)
	var rhs: int = Int64Math.mul_sat(maxi(cap_level(content_level), 0), maxi(portal_join_floor_numer, 0))
	return lhs < rhs


## m100(E) = 100 + 5 × (E − 1) at the packed m coefficients, in integer hundredths.
func m100_of_level(content_level: int) -> int:
	var e: int = cap_level(content_level)
	var intercept: int = round_half_up(m_intercept * 100.0)
	var per: int = round_half_up(m_per_level * 100.0)
	var steps: int = e - 1
	if steps >= 0:
		return GearTiers.sat_add(intercept, GearTiers.sat_mul(per, steps))
	var drop: int = GearTiers.sat_mul(per, -steps)
	return intercept - drop


## s100(n) for a normal or boss encounter (vision §3.5).
func s100(n: int, kind: String) -> int:
	var cap: int = group_n_max if group_n_max > 0 else 1
	var count: int = clampi(n, 1, cap)
	var k: int = group_boss_k if kind == "boss" else group_normal_k
	var t_coef: int = group_boss_t if kind == "boss" else group_normal_t
	var kink: int = group_kink if group_kink > 0 else 8
	if count <= kink:
		return 100 + k * (count - 1)
	return 100 + k * (kink - 1) + t_coef * (count - kink)


## Encounter max HP: (baseHP × m100(E) × s100(n) + 5000) div 10000.
func encounter_hp(base_hp: int, content_level: int, n: int, kind: String) -> int:
	if base_hp <= 0:
		return 0
	var m100: int = m100_of_level(content_level)
	var scale: int = s100(n, kind)
	var prod: int = Int64Math.mul_sat(base_hp, m100)
	return Int64Math.mul_add_div(prod, scale, 5000, 10000)


## Threshold HP: max HP × fraction, rounded half-up in hundredths.
func hp_threshold(max_hp: int, fraction: float) -> int:
	if max_hp <= 0:
		return 0
	var hundredths: int = round_half_up(fraction * 100.0)
	if hundredths < 0:
		hundredths = 0
	return Int64Math.mul_add_div(max_hp, hundredths, 50, 100)


## Riftstone grant: (yield_coef × M100² + 5000) div 10000, i.e. round(4 × M²).
func riftstone_yield(m100: int) -> int:
	var mul: int = m100 if m100 > 0 else 0
	var sq: int = Int64Math.mul_sat(mul, mul)
	return Int64Math.mul_add_div(riftstone_yield_coef, sq, 5000, 10000)


## Mid-encounter HP: curHP' = (curHP × maxHP' + maxHP div 2) div maxHP (vision §3.5).
func keep_hp_fraction(cur_hp: int, old_max: int, new_max: int) -> int:
	if old_max <= 0:
		return new_max if new_max > 0 else 0
	if cur_hp <= 0:
		return 0
	if new_max < 0:
		new_max = 0
	var hp: int = Int64Math.mul_add_div(cur_hp, new_max, int(old_max / 2), old_max)
	if hp < 1:
		hp = 1
	if hp > new_max:
		hp = new_max
	return hp
