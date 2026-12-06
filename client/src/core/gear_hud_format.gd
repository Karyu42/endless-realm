class_name GearHudFormat
extends RefCounted
## Player-facing item tooltip, comparison and ledger previews (G4).


var ui: GearUiSettings
var preview: GearPreview
var catalog: DataCatalog


func _init(cat: DataCatalog, settings: GearUiSettings) -> void:
	catalog = cat
	ui = settings
	preview = GearPreview.new(cat)


func is_ready() -> bool:
	return ui != null and ui.is_valid() and catalog != null and preview != null


func item_display_name(item: ItemState) -> String:
	if item == null:
		return ""
	return GearFormat.display_name(item.display_base, item.tier, ui)


## Full tooltip and preview block. Empty when there is no item or pack.
func panel_text(item: ItemState, equipped: ItemState, content_level: int, player_level: int, in_hearth: bool) -> String:
	if not is_ready() or item == null:
		return ""
	var lines: PackedStringArray = PackedStringArray()
	lines.append(item_display_name(item))
	var stats: PackedStringArray = _stat_lines(item)
	for line in stats:
		lines.append(line)
	if preview.no_extra_power(item.tier, content_level):
		lines.append(ui.text("no_extra_power"))
	var cmp: PackedStringArray = comparison_lines(item, equipped)
	for line in cmp:
		lines.append(line)
	if in_hearth:
		var previews: PackedStringArray = preview_lines(item, content_level, player_level, in_hearth)
		for line in previews:
			lines.append(line)
	return "\n".join(lines)


func comparison_lines(item: ItemState, equipped: ItemState) -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	if not is_ready() or item == null or equipped == null:
		return lines
	if equipped.slot != item.slot or equipped.drop_id == item.drop_id:
		return lines
	lines.append(ui.text("compare_header"))
	var a: Dictionary = _stat_map(item)
	var b: Dictionary = _stat_map(equipped)
	var keys: Array = a.keys()
	keys.sort()
	var any_delta: bool = false
	for key in keys:
		var got: int = int(a[key])
		var have: int = int(b.get(key, 0))
		var delta: int = got - have
		if delta == 0:
			continue
		any_delta = true
		var label: String = String(key)
		# Weapon stats are stored in hundredths; format the delta in the
		# same display units as the absolute "Damage" line.
		if String(key) == "Damage":
			lines.append(ui.text("stat_delta") % [label, GearFormat.format_signed_hundredths(delta, ui)])
		else:
			lines.append(ui.text("stat_delta") % [label, "%+d" % delta])
	if not any_delta:
		lines.append(ui.text("compare_same"))
	return lines


func preview_lines(item: ItemState, content_level: int, player_level: int, in_hearth: bool) -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	if not is_ready() or item == null:
		return lines
	var one: Dictionary = preview.batch_cost(item.tier, 1)
	if String(one["refused"]) == GearPreview.REFUSED_TIER_MAX:
		lines.append(ui.text("tier_up_max") % GearFormat.format_tier(catalog.gear_tiers.t_max, ui))
	else:
		var into: int = int(one["into_tier"])
		lines.append(ui.text("tier_up_one") % [
			GearFormat.format_tier(into, ui),
			GearFormat.format_amount(int(one["dust"]), ui),
			GearFormat.format_amount(int(one["glint"]), ui),
		])
		if preview.step_has_no_extra_power(item.tier, 1, content_level) and not preview.no_extra_power(item.tier, content_level):
			lines.append(ui.text("no_extra_power"))
	var k: int = ui.default_batch_steps
	if k > 1:
		var batch: Dictionary = preview.batch_cost(item.tier, k)
		if String(batch["refused"]) == GearPreview.REFUSED_INVALID_STEPS:
			lines.append(ui.text("tier_up_invalid_steps") % catalog.gear_tiers.tier_up_batch_max)
		elif String(batch["refused"]) == GearPreview.REFUSED_TIER_MAX:
			lines.append(ui.text("tier_up_max") % GearFormat.format_tier(catalog.gear_tiers.t_max, ui))
		else:
			lines.append(ui.text("tier_up_batch") % [
				k,
				GearFormat.format_tier(int(batch["into_tier"]), ui),
				GearFormat.format_amount(int(batch["dust"]), ui),
				GearFormat.format_amount(int(batch["glint"]), ui),
			])
			if preview.step_has_no_extra_power(item.tier, k, content_level) and not preview.no_extra_power(item.tier, content_level):
				lines.append(ui.text("no_extra_power"))
	lines.append(ui.text("salvage") % GearFormat.format_amount(preview.salvage_dust(item.tier), ui))
	lines.append(ui.text("sell") % GearFormat.format_amount(preview.sell_glint(item.tier), ui))
	var vmax: int = preview.vendor_max_tier(player_level)
	if vmax >= 0:
		lines.append(ui.text("vendor_max") % GearFormat.format_tier(vmax, ui))
	if preview.vendor_offers(item.tier, player_level):
		lines.append(ui.text("vendor_price") % GearFormat.format_amount(preview.vendor_glint(item.tier), ui))
	else:
		lines.append(ui.text("vendor_too_high") % GearFormat.format_tier(item.tier, ui))
	if not in_hearth:
		lines.append(ui.text("hearth_only"))
	if not actions_available():
		lines.append(ui.text("action_unavailable"))
	return lines


## Ledger actions are shown only in the Hearth, and stay disabled until
## the host exposes the matching client commands.
func show_actions(in_hearth: bool) -> bool:
	return is_ready() and in_hearth


func actions_available() -> bool:
	if not is_ready():
		return false
	return ui.command_ready(GearPreview.CMD_TIER_UP) \
		or ui.command_ready(GearPreview.CMD_SALVAGE) \
		or ui.command_ready(GearPreview.CMD_SELL) \
		or ui.command_ready(GearPreview.CMD_VENDOR_BUY)


func action_enabled(command: String, in_hearth: bool) -> bool:
	return show_actions(in_hearth) and ui.command_ready(command)



## Clickable / keyed action rows for the inspect hook. Vendor buy is included
## only when offer_id is non-empty. Each text is the preview line plus the
## packed key hint.
func action_rows(item: ItemState, content_level: int, player_level: int, offer_id: String = "") -> Array:
	var rows: Array = []
	if not is_ready() or item == null:
		return rows
	if ui.command_ready(GearPreview.CMD_TIER_UP):
		var one: Dictionary = preview.batch_cost(item.tier, 1)
		if String(one["refused"]) != GearPreview.REFUSED_TIER_MAX:
			var line: String = ui.text("tier_up_one") % [
				GearFormat.format_tier(int(one["into_tier"]), ui),
				GearFormat.format_amount(int(one["dust"]), ui),
				GearFormat.format_amount(int(one["glint"]), ui),
			]
			rows.append(_action_row("tier_up:1", GearPreview.CMD_TIER_UP, 1, "", line, "key_tier_up"))
		var k: int = ui.default_batch_steps
		if k > 1:
			var batch: Dictionary = preview.batch_cost(item.tier, k)
			if String(batch.get("refused", "")) == "":
				var bline: String = ui.text("tier_up_batch") % [
					k,
					GearFormat.format_tier(int(batch["into_tier"]), ui),
					GearFormat.format_amount(int(batch["dust"]), ui),
					GearFormat.format_amount(int(batch["glint"]), ui),
				]
				rows.append(_action_row("tier_up:%d" % k, GearPreview.CMD_TIER_UP, k, "", bline, "key_tier_up_batch"))
	# Salvage and Sell are hold-to-confirm (GD): the row is a hint with the key,
	# not a click target, and it shows no yield (the host's value appears in
	# the confirm prompt when the host supplies one).
	if ui.command_ready(GearPreview.CMD_SALVAGE):
		var sline: String = ui.text("hold_salvage") % ui.text("key_salvage")
		rows.append(_hold_row("salvage", GearPreview.CMD_SALVAGE, sline))
	if ui.command_ready(GearPreview.CMD_SELL):
		var eline: String = ui.text("hold_sell") % ui.text("key_sell")
		rows.append(_hold_row("sell", GearPreview.CMD_SELL, eline))
	if offer_id != "" and ui.command_ready(GearPreview.CMD_VENDOR_BUY) and preview.vendor_offers(item.tier, player_level):
		var vline: String = ui.text("vendor_price") % GearFormat.format_amount(preview.vendor_glint(item.tier), ui)
		rows.append(_action_row("vendor_buy:%s" % offer_id, GearPreview.CMD_VENDOR_BUY, 0, offer_id, vline, "key_vendor_buy"))
	return rows


func _hold_row(action_id: String, command: String, line: String) -> Dictionary:
	return {
		"id": action_id,
		"command": command,
		"steps": 0,
		"offer_id": "",
		"text": line,
		"hold": true,
	}


func _action_row(action_id: String, command: String, steps: int, offer_id: String, line: String, key_name: String) -> Dictionary:
	var hint: String = ui.text(key_name)
	var labelled: String = line if hint == "" else "%s  (%s)" % [line, hint]
	return {
		"id": action_id,
		"command": command,
		"steps": steps,
		"offer_id": offer_id,
		"text": labelled,
	}


## Inspect panel for the hook: header, keyed action rows, then flags and status.
## When as_bbcode is true, clickable action rows are wrapped in [url] tags and
## every other line is escaped so an item name cannot inject markup.
## Hold-to-confirm rows (Sell, Salvage) are never clickable; on touch they are
## left out because the panel has Sell and Salvage buttons instead.
func inspect_panel(item: ItemState, equipped: ItemState, content_level: int, player_level: int, in_hearth: bool, wire_ready: bool, offer_id: String, status: String, as_bbcode: bool = false, touch: bool = false) -> String:
	if not is_ready() or item == null:
		return ""
	var lines: PackedStringArray = PackedStringArray()
	lines.append(_plain(item_display_name(item), as_bbcode))
	for line in _stat_lines(item):
		lines.append(_plain(line, as_bbcode))
	if preview.no_extra_power(item.tier, content_level):
		lines.append(_plain(ui.text("no_extra_power"), as_bbcode))
	for line in comparison_lines(item, equipped):
		lines.append(_plain(line, as_bbcode))
	if in_hearth:
		var one: Dictionary = preview.batch_cost(item.tier, 1)
		if String(one["refused"]) == GearPreview.REFUSED_TIER_MAX:
			lines.append(_plain(ui.text("tier_up_max") % GearFormat.format_tier(catalog.gear_tiers.t_max, ui), as_bbcode))
		# no_extra_power for a one-step raise, matching preview_lines.
		if String(one["refused"]) != GearPreview.REFUSED_TIER_MAX \
				and preview.step_has_no_extra_power(item.tier, 1, content_level) \
				and not preview.no_extra_power(item.tier, content_level):
			lines.append(_plain(ui.text("no_extra_power"), as_bbcode))
		for row in action_rows(item, content_level, player_level, offer_id):
			var d: Dictionary = row
			var labelled: String = String(d["text"])
			if bool(d.get("hold", false)):
				if not touch:
					lines.append(_plain(labelled, as_bbcode))
			elif as_bbcode:
				lines.append("[url=%s]%s[/url]" % [String(d["id"]), _bbcode_escape(labelled)])
			else:
				lines.append(labelled)
		var vmax: int = preview.vendor_max_tier(player_level)
		if vmax >= 0:
			lines.append(_plain(ui.text("vendor_max") % GearFormat.format_tier(vmax, ui), as_bbcode))
		if offer_id == "":
			if preview.vendor_offers(item.tier, player_level):
				lines.append(_plain(ui.text("vendor_price") % GearFormat.format_amount(preview.vendor_glint(item.tier), ui), as_bbcode))
			else:
				lines.append(_plain(ui.text("vendor_too_high") % GearFormat.format_tier(item.tier, ui), as_bbcode))
		if not actions_available():
			lines.append(_plain(ui.text("action_unavailable"), as_bbcode))
		if not wire_ready:
			lines.append(_plain(ui.text("ledger_offline"), as_bbcode))
	if status != "":
		lines.append(_plain(status, as_bbcode))
	return "\n".join(lines)


static func _plain(s: String, as_bbcode: bool) -> String:
	return _bbcode_escape(s) if as_bbcode else s


## One pass: replacing "[" first and then "]" would also hit the "]" inside
## the "[lb]" it just wrote.
static func _bbcode_escape(s: String) -> String:
	var out: String = ""
	for i in range(s.length()):
		var ch: String = s[i]
		if ch == "[":
			out += "[lb]"
		elif ch == "]":
			out += "[rb]"
		else:
			out += ch
	return out


func _stat_lines(item: ItemState) -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var stats: Dictionary = _stat_map(item)
	match item.slot:
		ItemState.SLOT_WEAPON:
			lines.append(ui.text("stat_damage") % GearFormat.format_damage_hundredths(int(stats.get("Damage", 0)), ui))
		ItemState.SLOT_ARMOR:
			lines.append(ui.text("stat_hp") % GearFormat.format_amount(int(stats.get("HP", 0)), ui))
			lines.append(ui.text("stat_ward") % GearFormat.format_amount(int(stats.get("Ward", 0)), ui))
		ItemState.SLOT_CHARM:
			if stats.has("HP"):
				lines.append(ui.text("stat_hp") % GearFormat.format_amount(int(stats["HP"]), ui))
			if stats.has("Ward"):
				lines.append(ui.text("stat_ward") % GearFormat.format_amount(int(stats["Ward"]), ui))
			if stats.has("Focus regen"):
				lines.append(ui.text("stat_focus_regen") % GearFormat.format_amount(int(stats["Focus regen"]), ui))
			if stats.has("Stride"):
				lines.append(ui.text("stat_stride") % int(stats["Stride"]))
			if stats.has("Tempo"):
				lines.append(ui.text("stat_tempo") % int(stats["Tempo"]))
	return lines


func _stat_map(item: ItemState) -> Dictionary:
	var out: Dictionary = {}
	if item == null or catalog == null:
		return out
	var scaling: SimScaling = catalog.scaling
	var loot: LootTables = catalog.loot
	match item.slot:
		ItemState.SLOT_WEAPON:
			var base: int = _weapon_base(item.base_id)
			out["Damage"] = scaling.weapon_damage_hundredths(base, item.tier)
		ItemState.SLOT_ARMOR:
			out["HP"] = scaling.scaled_stat(int(loot.armor_hp_coef), item.tier)
			out["Ward"] = scaling.scaled_stat(int(loot.armor_ward_coef), item.tier)
		ItemState.SLOT_CHARM:
			match item.charm_line:
				"hp":
					out["HP"] = scaling.scaled_stat(int(loot.charm_hp_coef()), item.tier)
				"ward":
					out["Ward"] = scaling.scaled_stat(_charm_ward_coef(), item.tier)
				"focus_regen":
					out["Focus regen"] = 1
				"stride":
					out["Stride"] = item.charm_pct
				"tempo":
					out["Tempo"] = item.charm_pct
	return out


func _weapon_base(base_id: String) -> int:
	var weapons: Dictionary = catalog.loot.weapons
	for cid in weapons.keys():
		var raw: Variant = weapons[cid]
		if raw is Dictionary and String((raw as Dictionary).get("id", "")) == base_id:
			return int((raw as Dictionary).get("base_damage", 0))
	return 0


func _charm_ward_coef() -> int:
	for line in catalog.loot.charm_lines:
		if line is Dictionary and String(line.get("id", "")) == "ward":
			return int(line.get("coef", 0))
	return 0
