class_name GearFormat
extends RefCounted
## Display formatting for gear tiers and currency amounts (G4).
## Tiers use up to 6 digits (T0 .. T250000). Amounts use the packed separator.


static func format_tier(tier: int, ui: GearUiSettings) -> String:
	var prefix: String = "T"
	if ui != null and ui.is_valid() and ui.tier_prefix != "":
		prefix = ui.tier_prefix
	var t: int = tier
	if t < 0:
		t = 0
	return "%s%d" % [prefix, t]


static func format_amount(amount: int, ui: GearUiSettings) -> String:
	var sep: String = ","
	if ui != null and ui.is_valid():
		sep = ui.thousands_separator
	var sign: String = ""
	var n: int = amount
	if n < 0:
		sign = "-"
		if n == -9223372036854775807 - 1:
			# INT64_MIN: format INT64_MAX+1 via the known digits.
			return "-9%s223%s372%s036%s854%s775%s808" % [sep, sep, sep, sep, sep, sep]
		n = -n
	var digits: String = str(n)
	if sep == "" or digits.length() <= 3:
		return sign + digits
	var parts: PackedStringArray = PackedStringArray()
	var i: int = digits.length()
	while i > 3:
		parts.append(digits.substr(i - 3, 3))
		i -= 3
	parts.append(digits.substr(0, i))
	parts.reverse()
	return sign + sep.join(parts)


static func display_name(base: String, tier: int, ui: GearUiSettings) -> String:
	var body: String = base
	if body == "":
		body = "Item"
	return "%s %s" % [body, format_tier(tier, ui)]


## Exact weapon damage in display form: whole or one decimal (half).
static func format_damage_hundredths(hundredths: int, ui: GearUiSettings) -> String:
	if hundredths % 100 == 0:
		return format_amount(hundredths / 100, ui)
	if hundredths % 50 == 0:
		var whole: int = hundredths / 100
		var sign: String = ""
		if whole < 0:
			sign = "-"
			whole = -whole
		# 3750 -> 37.5
		return "%s%d.5" % [sign, whole]
	return format_amount(hundredths / 100, ui)

## Signed display of a damage (or other hundredths) delta in the same units
## as format_damage_hundredths. Integer-exact: no float rounding.
static func format_signed_hundredths(hundredths: int, ui: GearUiSettings) -> String:
	var sign: String = "+"
	var n: int = hundredths
	if n < 0:
		sign = "-"
		if n == -9223372036854775807 - 1:
			# |INT64_MIN| does not fit; format the known magnitude in hundredths.
			return "-" + format_damage_hundredths(9223372036854775807, ui)
		n = -n
	return sign + format_damage_hundredths(n, ui)

