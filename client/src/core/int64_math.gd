class_name Int64Math
extends RefCounted
## Overflow-safe int64 helpers for gear, economy and §3.5 HP math.
## GDScript integers are signed 64-bit and wrap on overflow; these
## saturate or use a wide product so a result is never a wrapped value.
## gear-tiers.md §5 / P3.

const MAX: int = 9223372036854775807
## Packed fallbacks used when DataCatalog.gear_tiers is not loaded.
const E_MAX: int = 1000000
const T_MAX: int = 250000
const _BASE: int = 65536
const _MASK: int = 65535

## Live limits from the last DataCatalog.load_from() / SimScaling.bind_gear_tiers().
static var _gear_tiers: GearTiers = null


static func bind_gear_tiers(gear: GearTiers) -> void:
	_gear_tiers = gear


## Upper limits from DataCatalog.gear_tiers when bound; otherwise the packed fallbacks.
static func e_max() -> int:
	if _gear_tiers != null and _gear_tiers.e_max > 0:
		return _gear_tiers.e_max
	return E_MAX


static func t_max() -> int:
	if _gear_tiers != null and _gear_tiers.t_max > 0:
		return _gear_tiers.t_max
	return T_MAX


## Upper-only cap: values at or below 0, including negatives, are unchanged.
## Pass hi >= 0 to use an explicit limit; hi < 0 reads e_max().
static func cap_level(level: int, hi: int = -1) -> int:
	if hi < 0:
		hi = e_max()
	if hi > 0 and level > hi:
		return hi
	return level


static func cap_tier(tier: int, hi: int = -1) -> int:
	if hi < 0:
		hi = t_max()
	if hi > 0 and tier > hi:
		return hi
	return tier


static func add_sat(a: int, b: int) -> int:
	if a < 0:
		a = 0
	if b < 0:
		b = 0
	if a > MAX - b:
		return MAX
	return a + b


static func would_mul_overflow(a: int, b: int) -> bool:
	if a < 0 or b < 0:
		return true
	if a == 0 or b == 0:
		return false
	return a > MAX / b


static func mul_sat(a: int, b: int) -> int:
	if a < 0 or b < 0:
		return 0
	if would_mul_overflow(a, b):
		return MAX
	return a * b


## (a × b + add) ÷ denom, truncating toward zero, for a, b, add ≥ 0
## and denom > 0. Saturates at MAX if the quotient would not fit.
##
## Valid input range: a, b ≥ 0, denom > 0, and add ≤ MAX - 65535 whenever
## the wide path runs (a × b does not fit in int64, or a × b + add does not).
## When the narrow path applies, any add ≥ 0 is exact. The wide path adds
## `add` into 16-bit limbs and is wrong for add above MAX - 65535. Callers
## pass small constants or half a denominator, so they stay in range.
## Debug builds assert the range on the wide path.
static func mul_add_div(a: int, b: int, add: int, denom: int) -> int:
	if denom <= 0:
		return 0
	if a < 0 or b < 0 or add < 0:
		return 0
	if a == 0 or b == 0:
		return add / denom
	if not would_mul_overflow(a, b):
		var prod: int = a * b
		if add <= MAX - prod:
			return (prod + add) / denom
	return _mul_add_div_wide(a, b, add, denom)


## Remainder-based half-up division for denom > 0 (gear-tiers.md §5).
## Never forms numer × 2 + denom or 2 × denom. Negative numer uses the
## same half-away-from-zero rule as SimScaling.round_half_up. INT64_MIN
## is handled without negating it (that value has no positive int64).
static func div_half_up(numer: int, denom: int) -> int:
	if denom <= 0:
		return 0
	if numer < 0:
		if numer < -MAX:
			var q_min: int = MAX / denom
			var r_min: int = MAX % denom
			r_min += 1
			if r_min == denom:
				if q_min >= MAX:
					return -MAX - 1
				q_min += 1
				r_min = 0
			if r_min >= denom - r_min:
				if q_min >= MAX:
					return -MAX - 1
				q_min += 1
			return -q_min
		return -div_half_up(-numer, denom)
	var q: int = numer / denom
	var r: int = numer % denom
	if r >= denom - r and q < MAX:
		q += 1
	return q


static func _to_limbs4(x: int) -> Array[int]:
	var out: Array[int] = [0, 0, 0, 0]
	out[0] = x & _MASK
	out[1] = (x >> 16) & _MASK
	out[2] = (x >> 32) & _MASK
	out[3] = (x >> 48) & _MASK
	return out


static func _mul_add_div_wide(a: int, b: int, add: int, denom: int) -> int:
	assert(add <= MAX - _MASK, "Int64Math.mul_add_div: add is outside the documented range")
	var da: Array[int] = _to_limbs4(a)
	var db: Array[int] = _to_limbs4(b)
	var acc: Array[int] = [0, 0, 0, 0, 0, 0, 0, 0]
	for i in range(4):
		for j in range(4):
			acc[i + j] += da[i] * db[j]
	var carry: int = 0
	for k in range(8):
		var v: int = acc[k] + carry
		acc[k] = v & _MASK
		carry = v / _BASE
	carry = add
	for k in range(8):
		if carry == 0:
			break
		var v2: int = acc[k] + carry
		acc[k] = v2 & _MASK
		carry = v2 / _BASE
	return _div_limbs8(acc, denom)


static func _div_limbs8(num: Array[int], d: int) -> int:
	var rem: Array[int] = [0, 0, 0, 0, 0]
	var quot: int = 0
	for bit in range(127, -1, -1):
		var c: int = 0
		for i in range(5):
			var sh: int = (rem[i] << 1) | c
			rem[i] = sh & _MASK
			c = (sh >> 16) & 1
		var limb: int = int(bit / 16)
		var off: int = bit % 16
		if ((num[limb] >> off) & 1) != 0:
			rem[0] |= 1
		if _rem_ge(rem, d):
			_rem_sub(rem, d)
			if bit >= 63:
				return MAX
			quot |= (1 << bit)
	return quot


static func _rem_ge(rem: Array[int], d: int) -> bool:
	if rem[4] > 0:
		return true
	var dd: Array[int] = _to_limbs4(d)
	for i in range(3, -1, -1):
		if rem[i] > dd[i]:
			return true
		if rem[i] < dd[i]:
			return false
	return true


static func _rem_sub(rem: Array[int], d: int) -> void:
	var dd: Array[int] = _to_limbs4(d)
	var borrow: int = 0
	for i in range(4):
		var v: int = rem[i] - dd[i] - borrow
		if v < 0:
			v += _BASE
			borrow = 1
		else:
			borrow = 0
		rem[i] = v
	rem[4] -= borrow
