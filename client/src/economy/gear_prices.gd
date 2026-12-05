class_name GearPrices
extends RefCounted
## Tier-up costs, salvage, sell and vendor prices (gear-tiers.md §3.1),
## whole-unit int64 amounts computed in integer hundredths with half-up
## rounding per step. No floats. A tier outside 0..t_max returns -1.

var _gt: GearTiers
var _t_max: int


func _init(gear_tiers: GearTiers) -> void:
	_gt = gear_tiers
	_t_max = gear_tiers.t_max if gear_tiers.t_max > 0 else SimScaling.T_MAX


func t_max() -> int:
	return _t_max


func in_range(tier: int) -> bool:
	return tier >= 0 and tier <= _t_max


## (coef × g100(T) × pct + 5000) div 10000.
func _banded(coef: int, tier: int, pct: int) -> int:
	if not in_range(tier) or pct < 0 or coef < 0:
		return -1
	var base: int = Int64Math.mul_sat(coef, _gt.g100(tier))
	return Int64Math.mul_add_div(base, pct, 5000, 10000)


## (coef × g100(T) + 50) div 100.
func _hundredths(coef: int, tier: int) -> int:
	if not in_range(tier) or coef < 0:
		return -1
	return Int64Math.mul_add_div(coef, _gt.g100(tier), 50, 100)


## Dust for the step into `into_tier` (from into_tier - 1), into_tier >= 1.
func tier_up_dust(into_tier: int) -> int:
	if into_tier < 1:
		return -1
	var band: Dictionary = _gt.band_for_into_tier(into_tier)
	if band.is_empty():
		return -1
	return _banded(_gt.tier_up_dust_coef, into_tier, int(band["dust_pct"]))


func tier_up_glint(into_tier: int) -> int:
	if into_tier < 1:
		return -1
	var band: Dictionary = _gt.band_for_into_tier(into_tier)
	if band.is_empty():
		return -1
	return _banded(_gt.tier_up_glint_coef, into_tier, int(band["glint_pct"]))


func salvage_dust(tier: int) -> int:
	return _hundredths(_gt.salvage_dust_coef, tier)


func sell_glint(tier: int) -> int:
	return _hundredths(_gt.sell_glint_coef, tier)


func vendor_glint(tier: int) -> int:
	return _hundredths(_gt.vendor_glint_coef, tier)


## Highest tier the vendor sells to a character of real level lp.
func vendor_max_tier(lp: int, scaling: SimScaling) -> int:
	return maxi(0, scaling.t_star(lp) + _gt.vendor_max_tier_offset)


func batch_max() -> int:
	return _gt.tier_up_batch_max if _gt.tier_up_batch_max > 0 else 1000


## Sum of per-step costs for k steps from `from_tier`. Rejects a bad k
## (or a climb past t_max) before any step is costed. Never forms from_tier+k
## when that add would pass t_max or wrap.
func batch_cost(from_tier: int, k: int) -> Dictionary:
	if k < 1 or k > batch_max():
		return {"ok": false, "error": "INVALID_STEPS", "dust": 0, "glint": 0, "new_tier": from_tier}
	if from_tier < 0 or from_tier > _t_max:
		return {"ok": false, "error": "INVALID_ITEM", "dust": 0, "glint": 0, "new_tier": from_tier}
	if k > _t_max - from_tier:
		return {"ok": false, "error": "TIER_MAX", "dust": 0, "glint": 0, "new_tier": from_tier}
	var dust: int = 0
	var glint: int = 0
	for i in range(1, k + 1):
		var into: int = from_tier + i
		var d: int = tier_up_dust(into)
		var g: int = tier_up_glint(into)
		if d < 0 or g < 0:
			return {"ok": false, "error": "INVALID_ITEM", "dust": 0, "glint": 0, "new_tier": from_tier}
		if dust > Int64Math.MAX - d or glint > Int64Math.MAX - g:
			return {"ok": false, "error": "INVALID_ITEM", "dust": 0, "glint": 0, "new_tier": from_tier}
		dust += d
		glint += g
	return {"ok": true, "error": "", "dust": dust, "glint": glint, "new_tier": from_tier + k}
