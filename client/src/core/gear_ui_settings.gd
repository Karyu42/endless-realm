class_name GearUiSettings
extends RefCounted
## Packed gear UI copy, bag colours, number format, ledger result copy
## and ledger action keys from data/gear_ui.json.
## Missing fields are not replaced with code defaults.

const PACKED_PATH := "res://data/gear_ui.json"
const REQUIRED_STRINGS: PackedStringArray = [
	"no_extra_power",
	"action_unavailable",
	"hearth_only",
	"tier_up_one",
	"tier_up_batch",
	"tier_up_max",
	"tier_up_invalid_steps",
	"salvage",
	"sell",
	"vendor_price",
	"vendor_max",
	"vendor_too_high",
	"compare_header",
	"compare_same",
	"stat_damage",
	"stat_hp",
	"stat_ward",
	"stat_focus_regen",
	"stat_stride",
	"stat_tempo",
	"stat_delta",
	"bag_brown",
	"bag_teal",
	"bag_gold",
	"ledger_pending",
	"ledger_offline",
	"ledger_timeout",
	"key_tier_up",
	"key_tier_up_batch",
	"key_salvage",
	"key_sell",
	"key_vendor_buy",
	"hold_sell",
	"hold_salvage",
	"hold_sell_prompt",
	"hold_sell_prompt_yield",
	"hold_salvage_prompt",
	"hold_salvage_prompt_yield",
	"button_sell",
	"button_salvage",
	"confirm_sell",
	"confirm_sell_yield",
	"confirm_salvage",
	"confirm_salvage_yield",
]

var tier_prefix: String = ""
var thousands_separator: String = ""
var default_batch_steps: int = 0
var ledger_request_timeout_ms: int = 0
## Sell / Salvage confirm rules (GD): desktop hold time, Android second-tap
## window, and Android button size and gap in dp.
var hold_confirm_ms: int = 0
var tap_confirm_window_ms: int = 0
var touch_min_dp: int = 0
var touch_gap_dp: int = 0
var bag_colors: Dictionary = {}
var ledger_commands: Dictionary = {}
var ledger_keys: Dictionary = {}
var strings: Dictionary = {}
var ledger_results: Dictionary = {}
var _valid: bool = false


static func load_default() -> GearUiSettings:
	var path := PACKED_PATH
	if not FileAccess.file_exists(path):
		path = DataCatalog.repo_root().path_join("data/gear_ui.json")
	return from_json(DataCatalog._read_json(path))


static func from_json(d: Dictionary) -> GearUiSettings:
	var u := GearUiSettings.new()
	if d.is_empty():
		push_error("GearUiSettings: missing or empty gear UI pack")
		return u
	var fmt: Variant = d.get("format", null)
	var colors: Variant = d.get("bag_colors", null)
	var cmds: Variant = d.get("ledger_commands", null)
	var keys: Variant = d.get("ledger_keys", null)
	var strs: Variant = d.get("strings", null)
	if not (fmt is Dictionary and colors is Dictionary and cmds is Dictionary and keys is Dictionary and strs is Dictionary):
		push_error("GearUiSettings: missing required group")
		return u
	var fd: Dictionary = fmt
	if not fd.has("tier_prefix") or typeof(fd["tier_prefix"]) != TYPE_STRING or String(fd["tier_prefix"]) == "":
		push_error("GearUiSettings: missing format.tier_prefix")
		return u
	if not fd.has("thousands_separator") or typeof(fd["thousands_separator"]) != TYPE_STRING:
		push_error("GearUiSettings: missing format.thousands_separator")
		return u
	if not fd.has("default_batch_steps"):
		push_error("GearUiSettings: missing format.default_batch_steps")
		return u
	u.tier_prefix = String(fd["tier_prefix"])
	u.thousands_separator = String(fd["thousands_separator"])
	u.default_batch_steps = int(fd["default_batch_steps"])
	if u.default_batch_steps < 1:
		push_error("GearUiSettings: invalid default_batch_steps")
		return u
	if not d.has("ledger_request_timeout_ms"):
		push_error("GearUiSettings: missing ledger_request_timeout_ms")
		return u
	u.ledger_request_timeout_ms = int(d["ledger_request_timeout_ms"])
	if u.ledger_request_timeout_ms < 1:
		push_error("GearUiSettings: invalid ledger_request_timeout_ms")
		return u
	var confirm: Variant = d.get("confirm", null)
	if not (confirm is Dictionary):
		push_error("GearUiSettings: missing confirm")
		return u
	var cf: Dictionary = confirm
	for key in ["hold_ms", "tap_window_ms", "touch_min_dp", "touch_gap_dp"]:
		if not cf.has(key) or typeof(cf[key]) != TYPE_FLOAT and typeof(cf[key]) != TYPE_INT:
			push_error("GearUiSettings: missing confirm.%s" % key)
			return u
	u.hold_confirm_ms = int(cf["hold_ms"])
	u.tap_confirm_window_ms = int(cf["tap_window_ms"])
	u.touch_min_dp = int(cf["touch_min_dp"])
	u.touch_gap_dp = int(cf["touch_gap_dp"])
	if u.hold_confirm_ms < 1 or u.tap_confirm_window_ms < 1 or u.touch_min_dp < 1 or u.touch_gap_dp < 0:
		push_error("GearUiSettings: invalid confirm values")
		return u
	var cd: Dictionary = colors
	for key in ["brown", "teal", "gold"]:
		if not cd.has(key) or typeof(cd[key]) != TYPE_STRING or not String(cd[key]).begins_with("#"):
			push_error("GearUiSettings: missing bag colour %s" % key)
			return u
		u.bag_colors[key] = String(cd[key])
	var md: Dictionary = cmds
	for key in ["tier_up", "salvage", "sell", "vendor_buy"]:
		if not md.has(key) or typeof(md[key]) != TYPE_BOOL:
			push_error("GearUiSettings: missing ledger command flag %s" % key)
			return u
		u.ledger_commands[key] = bool(md[key])
	var kd: Dictionary = keys
	for key in ["tier_up", "tier_up_batch", "salvage", "sell", "vendor_buy"]:
		if not kd.has(key) or typeof(kd[key]) != TYPE_STRING or String(kd[key]) == "":
			push_error("GearUiSettings: missing ledger key %s" % key)
			return u
		u.ledger_keys[key] = String(kd[key])
	var sd: Dictionary = strs
	for key in REQUIRED_STRINGS:
		if not sd.has(key) or typeof(sd[key]) != TYPE_STRING or String(sd[key]) == "":
			push_error("GearUiSettings: missing string %s" % key)
			return u
		u.strings[key] = String(sd[key])
	var results: Variant = d.get("ledger_results", null)
	if not (results is Dictionary):
		push_error("GearUiSettings: missing ledger_results")
		return u
	var rd: Dictionary = results
	for key in LedgerWire.RESULT_KEYS:
		if not rd.has(key) or typeof(rd[key]) != TYPE_STRING or String(rd[key]) == "":
			push_error("GearUiSettings: missing ledger result %s" % key)
			return u
		u.ledger_results[key] = String(rd[key])
	u._valid = true
	return u


func is_valid() -> bool:
	return _valid


func text(key: String) -> String:
	return String(strings.get(key, ""))


## Player-facing copy for a LedgerCode. Empty when the pack has no row;
## there is no code fallback.
func ledger_message(code: int) -> String:
	var key: String = LedgerWire.result_key(code)
	if key == "" or not ledger_results.has(key):
		return ""
	return String(ledger_results[key])


func command_ready(name: String) -> bool:
	return bool(ledger_commands.get(name, false))


## Packed InputMap action for a ledger hook. Empty when the pack has no row.
func input_action(name: String) -> String:
	return String(ledger_keys.get(name, ""))


func bag_color(kind: String) -> Color:
	var hex: String = String(bag_colors.get(kind, ""))
	if hex.length() != 7 or not hex.begins_with("#"):
		return Color(0, 0, 0, 0)
	return Color.html(hex)
