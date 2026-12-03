class_name Int64Math
extends RefCounted
## Overflow-safe int64 helpers for gear, economy and §3.5 HP math.
## GDScript integers are signed 64-bit and wrap on overflow; these
## saturate or use a wide product so a result is never a wrapped value.
## gear-tiers.md §5 / P3.

const MAX: int = 9223372036854775807
const _BASE: int = 65536
const _MASK: int = 65535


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


## Half-up division for denom > 0. Uses remainders so 2 × numer is never
## formed (gear-tiers.md §5: (n × 2 + d) div (2 d)).
static func div_half_up(numer: int, denom: int) -> int:
	if denom <= 0:
		return 0
	if numer < 0:
		var v: int = div_half_up(-numer, denom)
		return -v
	var q: int = numer / denom
	var r: int = numer % denom
	# 2r >= denom, without doubling r or denom.
	if r > denom / 2 or (r == denom / 2 and denom % 2 == 0):
		if q < MAX:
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
