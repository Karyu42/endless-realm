class_name GearPreview
extends RefCounted
## Closed-form salvage, sell, vendor and tier-up previews (gear-tiers.md §3.1).
## These are display numbers only; they do not change a wallet or item.

const CMD_TIER_UP := "tier_up"
const CMD_SALVAGE := "salvage"
const CMD_SELL := "sell"
const CMD_VENDOR_BUY := "vendor_buy"

const REFUSED_NONE := ""
const REFUSED_TIER_MAX := "TIER_MAX"
const REFUSED_INVALID_STEPS := "INVALID_STEPS"


var _scaling: SimScaling
var _tiers: GearTiers
var _loot: LootTables


func _init(catalog: DataCatalog) -> void:
	_scaling = catalog.scaling
	_tiers = catalog.gear_tiers
	_loot = catalog.loot


func salvage_dust(tier: int) -> int:
	return _half_up_hundredths(_tiers.salvage_dust_coef, _tiers.g100(tier))


func sell_glint(tier: int) -> int:
	return _half_up_hundredths(_tiers.sell_glint_coef, _tiers.g100(tier))


func vendor_glint(tier: int) -> int:
	return _half_up_hundredths(_tiers.vendor_glint_coef, _tiers.g100(tier))


## Highest vendor offer at the player's real level (vision §5, T*(Lp) + offset).
## May be negative, in which case the vendor has no offers.
func vendor_max_tier(player_level: int) -> int:
	return _scaling.t_star(player_level) + _tiers.vendor_max_tier_offset


func vendor_offers(tier: int, player_level: int) -> bool:
	return tier >= 0 and tier <= vendor_max_tier(player_level)


func step_dust(into_tier: int) -> int:
	return _step_cost(into_tier, _tiers.tier_up_dust_coef, "dust_pct")


func step_glint(into_tier: int) -> int:
	return _step_cost(into_tier, _tiers.tier_up_glint_coef, "glint_pct")


## Cost to raise an item at `from_tier` by `steps`. On a refusal both amounts are 0.
func batch_cost(from_tier: int, steps: int) -> Dictionary:
	var out: Dictionary = {"dust": 0, "glint": 0, "into_tier": from_tier, "refused": REFUSED_NONE}
	var k: int = steps
	var lo: int = 1
	var hi: int = _tiers.tier_up_batch_max
	if k < lo or k > hi:
		out["refused"] = REFUSED_INVALID_STEPS
		return out
	var start: int = maxi(from_tier, 0)
	if start > _tiers.t_max or start + k > _tiers.t_max:
		out["refused"] = REFUSED_TIER_MAX
		return out
	var dust: int = 0
	var glint: int = 0
	var t: int = start + 1
	var end: int = start + k
	while t <= end:
		dust = GearTiers.sat_add(dust, step_dust(t))
		glint = GearTiers.sat_add(glint, step_glint(t))
		t += 1
	out["dust"] = dust
	out["glint"] = glint
	out["into_tier"] = end
	return out


## True when this tier already adds no power against content level E (D7).
func no_extra_power(tier: int, content_level: int) -> bool:
	return _scaling.t_eff(tier, content_level) < maxi(tier, 0)


## True when a step from `from_tier` into `from_tier + steps` would still
## add no extra power against content level E.
func step_has_no_extra_power(from_tier: int, steps: int, content_level: int) -> bool:
	return no_extra_power(maxi(from_tier, 0) + maxi(steps, 1), content_level)


func _step_cost(into_tier: int, coef: int, pct_key: String) -> int:
	if into_tier < 1:
		return 0
	var band: Dictionary = _tiers.band_for_into_tier(into_tier)
	var pct: int = 0
	if not band.is_empty():
		pct = int(band.get(pct_key, 0))
	var g: int = _tiers.g100(into_tier)
	# (coef × g100 × pct + 5000) div 10000
	var prod: int = GearTiers.sat_mul(GearTiers.sat_mul(maxi(coef, 0), g), maxi(pct, 0))
	if prod > GearTiers.INT64_MAX - 5000:
		return prod / 10000
	return (prod + 5000) / 10000


func _half_up_hundredths(coef: int, g100: int) -> int:
	return SimScaling.div_half_up(GearTiers.sat_mul(maxi(coef, 0), g100), 100)
