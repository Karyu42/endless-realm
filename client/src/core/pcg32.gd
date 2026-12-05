class_name PCG32
extends RefCounted
## PCG-XSH-RR 64/32. Matches server/internal/sim and fixtures/README.md.
## GDScript ints are signed, so multiply and shifts are done as uint64.

# 6364136223846793005, which fits in signed int64.
const MULT: int = 6364136223846793005
const MASK32: int = 0xFFFFFFFF

var _state: int = 0
var _inc: int = 0


## Official pcg32_srandom. Pattern spawns use PCG32.new(seed, 1).
func _init(initstate: int = 0, initseq: int = 1) -> void:
	_state = 0
	_inc = _shl64(initseq, 1) | 1
	uint32()
	_state = _add64(_state, initstate)
	uint32()


func uint32() -> int:
	var old: int = _state
	_state = _add64(_mul64(old, MULT), _inc)
	var xorshifted: int = _lshr64(_xor64(_lshr64(old, 18), old), 27) & MASK32
	var rot: int = _lshr64(old, 59) & 31
	var left: int = _shl64(xorshifted, ((-rot) & 31)) & MASK32
	return ((_lshr64(xorshifted, rot) & MASK32) | left) & MASK32


## Uniform pick in 0 .. n-1 as uint32() % n, matching existing pattern rolls.
func bounded(n: int) -> int:
	if n <= 0:
		return 0
	return int(uint32() % (n as int))


static func _add64(a: int, b: int) -> int:
	# Signed wrap of two's complement is the same as uint64 wrap.
	return a + b


static func _xor64(a: int, b: int) -> int:
	return a ^ b


static func _shl64(a: int, n: int) -> int:
	if n <= 0:
		return a
	if n >= 64:
		return 0
	return a << n


static func _lshr64(a: int, n: int) -> int:
	if n <= 0:
		return a
	if n >= 64:
		return 0
	# Arithmetic >> sign-extends; mask back to a logical shift.
	return (a >> n) & ((1 << (64 - n)) - 1)


static func _mul64(a: int, b: int) -> int:
	# 64x64 -> low 64 using 32-bit limbs, so we never leave the integer domain.
	var a0: int = a & MASK32
	var a1: int = _lshr64(a, 32)
	var b0: int = b & MASK32
	var b1: int = _lshr64(b, 32)
	var lo: int = a0 * b0
	var mid: int = a0 * b1 + a1 * b0
	return lo + _shl64(mid & MASK32, 32)


## Parse a fixture u64 written as decimal or 0x hex. Returns the signed
## bit pattern of that u64 so values >= 2^63 stay exact (int("...") clamps).
static func parse_u64(text: String) -> int:
	var s := text.strip_edges()
	if s.begins_with("0x") or s.begins_with("0X"):
		return _parse_u64_digits(s.substr(2), 16)
	return _parse_u64_digits(s, 10)


# Floor((2^64-1) / 10) and Floor((2^64-1) / 16); both fit in signed int64.
const U64_MAX_DIV_10: int = 1844674407370955161
const U64_MAX_DIV_16: int = 0x0FFFFFFFFFFFFFFF


## Unsigned 64-bit greater-than on signed int bit patterns.
static func _u64_gt(a: int, b: int) -> bool:
	if (a < 0) != (b < 0):
		return a < 0
	return a > b


static func _parse_u64_digits(s: String, base: int) -> int:
	if s.is_empty():
		push_error("PCG32.parse_u64: empty value")
		return 0
	var acc: int = 0
	var max_acc: int = U64_MAX_DIV_10 if base == 10 else U64_MAX_DIV_16
	for i in s.length():
		var c: int = s.unicode_at(i)
		var d: int = -1
		if c >= 48 and c <= 57:
			d = c - 48
		elif base == 16 and c >= 97 and c <= 102:
			d = c - 97 + 10
		elif base == 16 and c >= 65 and c <= 70:
			d = c - 65 + 10
		if d < 0 or d >= base:
			push_error("PCG32.parse_u64: bad digit in %s" % s)
			return 0
		# Reject values above 2^64-1 instead of wrapping to a silent 0.
		if _u64_gt(acc, max_acc):
			push_error("PCG32.parse_u64: value exceeds 2^64-1")
			return 0
		acc = _mul64(acc, base)
		# -1 is the signed bit pattern of 2^64-1; -1 - d is 2^64-1 - d.
		if _u64_gt(acc, -1 - d):
			push_error("PCG32.parse_u64: value exceeds 2^64-1")
			return 0
		acc = _add64(acc, d)
	return acc
