class_name GearTiers
extends RefCounted
## data/gear_tiers.json: limits, integer g100, tier-up bands, and the
## boss_deep drop row (gear-tiers.md §8). Stat formulas live on SimScaling.

## Vision §4.1 / gear-tiers.md: T_eff = min(T, T*(E) + this).
const T_EFF_ABOVE_STAR: int = 3
const INT64_MAX: int = 9223372036854775807


## Product of two non-negative ints, clamped at INT64_MAX. Negatives yield 0.
static func sat_mul(a: int, b: int) -> int:
	if a <= 0 or b <= 0:
		return 0
	if a > INT64_MAX / b:
		return INT64_MAX
	return a * b


## Sum of two non-negative ints, clamped at INT64_MAX. Negatives are treated as 0.
static func sat_add(a: int, b: int) -> int:
	if a < 0:
		a = 0
	if b < 0:
		b = 0
	if a > INT64_MAX - b:
		return INT64_MAX
	return a + b

var e_max: int = 0
var t_max: int = 0
var tier_up_batch_max: int = 0
var g100_intercept: int = 0
var g100_per_tier: int = 0
var tier_up_dust_coef: int = 0
var tier_up_glint_coef: int = 0
## Sorted by from_tier ascending: {id, from_tier, dust_pct, glint_pct}.
var bands: Array[Dictionary] = []
var salvage_dust_coef: int = 0
var sell_glint_coef: int = 0
var vendor_glint_coef: int = 0
var vendor_max_tier_offset: int = 0
## row name -> Array[{offset, w}]. Packed pack has boss_deep only; loot.json
## still holds normal and boss (the host adds boss_deep there).
var tier_rows: Dictionary = {}
var _present: Dictionary = {}


static func from_json(d: Dictionary) -> GearTiers:
	var g := GearTiers.new()
	if d.is_empty():
		return g
	var limits: Variant = d.get("limits", {})
	if limits is Dictionary:
		var lim: Dictionary = limits
		_take_int(g, lim, "e_max", "limits.e_max")
		_take_int(g, lim, "t_max", "limits.t_max")
		_take_int(g, lim, "tier_up_batch_max", "limits.tier_up_batch_max")
		if g._present.has("limits.e_max"):
			g.e_max = int(lim["e_max"])
		if g._present.has("limits.t_max"):
			g.t_max = int(lim["t_max"])
		if g._present.has("limits.tier_up_batch_max"):
			g.tier_up_batch_max = int(lim["tier_up_batch_max"])
	var g100: Variant = d.get("g100", {})
	if g100 is Dictionary:
		var coef: Dictionary = g100
		if coef.has("intercept"):
			g.g100_intercept = int(coef["intercept"])
			g._present["g100.intercept"] = true
		if coef.has("per_tier"):
			g.g100_per_tier = int(coef["per_tier"])
			g._present["g100.per_tier"] = true
	var tier_up: Variant = d.get("tier_up", {})
	if tier_up is Dictionary:
		var tu: Dictionary = tier_up
		if tu.has("dust_coef"):
			g.tier_up_dust_coef = int(tu["dust_coef"])
			g._present["tier_up.dust_coef"] = true
		if tu.has("glint_coef"):
			g.tier_up_glint_coef = int(tu["glint_coef"])
			g._present["tier_up.glint_coef"] = true
		var raw_bands: Variant = tu.get("bands", [])
		if raw_bands is Array:
			g._present["tier_up.bands"] = true
			for item in raw_bands:
				if not (item is Dictionary):
					continue
				var b: Dictionary = item
				g.bands.append({
					"id": String(b.get("id", "")),
					"from_tier": int(b.get("from_tier", 0)),
					"dust_pct": int(b.get("dust_pct", 0)),
					"glint_pct": int(b.get("glint_pct", 0)),
				})
			g.bands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				return int(a["from_tier"]) < int(b["from_tier"])
			)
	var salvage: Variant = d.get("salvage", {})
	if salvage is Dictionary and (salvage as Dictionary).has("dust_coef"):
		g.salvage_dust_coef = int((salvage as Dictionary)["dust_coef"])
		g._present["salvage.dust_coef"] = true
	var sell: Variant = d.get("sell", {})
	if sell is Dictionary and (sell as Dictionary).has("glint_coef"):
		g.sell_glint_coef = int((sell as Dictionary)["glint_coef"])
		g._present["sell.glint_coef"] = true
	var vendor: Variant = d.get("vendor", {})
	if vendor is Dictionary:
		var v: Dictionary = vendor
		if v.has("glint_coef"):
			g.vendor_glint_coef = int(v["glint_coef"])
			g._present["vendor.glint_coef"] = true
		if v.has("max_tier_offset"):
			g.vendor_max_tier_offset = int(v["max_tier_offset"])
			g._present["vendor.max_tier_offset"] = true
	var rows: Variant = d.get("tier_rows", {})
	if rows is Dictionary:
		g.tier_rows = rows
		if (rows as Dictionary).has("boss_deep"):
			g._present["tier_rows.boss_deep"] = true
	return g


static func _take_int(g: GearTiers, d: Dictionary, key: String, present_key: String) -> void:
	if d.has(key):
		g._present[present_key] = true


func missing_pack_ids() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for field in [
		"limits.e_max",
		"limits.t_max",
		"limits.tier_up_batch_max",
		"g100.intercept",
		"g100.per_tier",
		"tier_up.dust_coef",
		"tier_up.glint_coef",
		"tier_up.bands",
		"salvage.dust_coef",
		"sell.glint_coef",
		"vendor.glint_coef",
		"vendor.max_tier_offset",
		"tier_rows.boss_deep",
	]:
		if not _present.has(field):
			ids.append("gear_tiers.%s" % field)
	return ids


## g100(T) = intercept + per_tier × T, integer, T in [0, t_max] (gear-tiers.md §2).
func g100(tier: int) -> int:
	var t: int = clampi(tier, 0, maxi(t_max, 0))
	return sat_add(g100_intercept, sat_mul(g100_per_tier, t))


## Last band with from_tier ≤ into_tier (a step into T'). Empty if none.
func band_for_into_tier(into_tier: int) -> Dictionary:
	var found: Dictionary = {}
	for b in bands:
		if int(b["from_tier"]) <= into_tier:
			found = b
		else:
			break
	return found


func boss_deep_row() -> Array:
	var row: Variant = tier_rows.get("boss_deep", [])
	if row is Array:
		return row
	return []
