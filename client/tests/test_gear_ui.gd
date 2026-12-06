extends GutTest
## Client gear tier UI: formatting, preview goldens, and visibility (G4).


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _ui() -> GearUiSettings:
	return GearUiSettings.load_default()


func _preview() -> GearPreview:
	return GearPreview.new(_catalog())


func _hud() -> GearHudFormat:
	return GearHudFormat.new(_catalog(), _ui())


func _item(slot: String, base: String, name: String, tier: int, drop_id: String = "") -> ItemState:
	var it := ItemState.new()
	it.slot = slot
	it.base_id = base
	it.display_base = name
	it.tier = tier
	it.drop_id = drop_id if drop_id != "" else "drop-%s-%d" % [base, tier]
	return it


func test_pack_loads_without_code_defaults() -> void:
	assert_true(FileAccess.file_exists("res://data/gear_ui.json"))
	var ui := _ui()
	assert_true(ui.is_valid())
	assert_eq(ui.tier_prefix, "T")
	assert_eq(ui.thousands_separator, ",")
	assert_eq(ui.default_batch_steps, 10)
	assert_eq(ui.text("no_extra_power"), "no extra power at your current level")
	assert_true(ui.command_ready("tier_up"))
	assert_true(ui.command_ready("salvage"))
	assert_true(ui.command_ready("sell"))
	assert_true(ui.command_ready("vendor_buy"))
	assert_eq(ui.input_action("tier_up"), "gear_tier_up")
	assert_eq(ui.text("ledger_pending"), "Waiting...")
	assert_eq(ui.text("ledger_timeout"), "No reply. You can try again.")
	assert_eq(ui.ledger_request_timeout_ms, 10000)
	assert_eq(ui.ledger_message(LedgerWire.CODE_COMMAND_NOT_ALLOWED), "Only in the Hearth.")
	assert_true(ui.ledger_message(LedgerWire.CODE_COMMAND_NOT_ALLOWED).ends_with("."))
	var brown: Color = ui.bag_color("brown")
	assert_gt(brown.a, 0.0)


func test_format_tier_boundaries() -> void:
	var ui := _ui()
	assert_eq(GearFormat.format_tier(0, ui), "T0")
	assert_eq(GearFormat.format_tier(999, ui), "T999")
	assert_eq(GearFormat.format_tier(1000, ui), "T1000")
	assert_eq(GearFormat.format_tier(250000, ui), "T250000")
	assert_eq(GearFormat.format_tier(250000, ui).length(), 7)
	assert_false(GearFormat.format_tier(250000, ui).contains(","))
	assert_eq(GearFormat.display_name("Lumen Rod", 4, ui), "Lumen Rod T4")
	var item := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 250000)
	assert_eq(item.display_name(), "Lumen Rod T250000")


func test_format_amount_boundaries() -> void:
	var ui := _ui()
	assert_eq(GearFormat.format_amount(0, ui), "0")
	assert_eq(GearFormat.format_amount(999, ui), "999")
	assert_eq(GearFormat.format_amount(1000, ui), "1,000")
	assert_eq(GearFormat.format_amount(1255, ui), "1,255")
	assert_eq(GearFormat.format_amount(2510, ui), "2,510")
	assert_eq(GearFormat.format_amount(10040, ui), "10,040")
	assert_eq(GearFormat.format_amount(12612500, ui), "12,612,500")
	assert_eq(GearFormat.format_amount(781278125000, ui), "781,278,125,000")
	assert_eq(GearFormat.format_amount(-1000, ui), "-1,000")


func test_preview_salvage_sell_vendor_goldens() -> void:
	var p := _preview()
	# content §4.4: salvage T0–T5
	var salv: Array[int] = [5, 6, 8, 9, 10, 11]
	for t in range(0, 6):
		assert_eq(p.salvage_dust(t), int(salv[t]), "salv.%d" % t)
	# Exact doc goldens
	assert_eq(p.salvage_dust(0), 5)
	assert_eq(p.salvage_dust(2), 8)
	assert_eq(p.salvage_dust(5), 11)
	assert_eq(p.salvage_dust(1000), 1255)
	assert_eq(p.sell_glint(0), 10)
	assert_eq(p.sell_glint(1), 13)
	assert_eq(p.sell_glint(1000), 2510)
	assert_eq(p.vendor_glint(1000), 10040)


func test_preview_salvage_t20() -> void:
	# (5 * g100(20) + 50) / 100; g100(20) = 600; 3050/100 = 30.5 -> 31
	var p := _preview()
	assert_eq(p.salvage_dust(20), 30)


func test_preview_tierup_and_batch_goldens() -> void:
	var p := _preview()
	var t1: Dictionary = p.batch_cost(0, 1)
	assert_eq(String(t1["refused"]), "")
	assert_eq(int(t1["dust"]), 25)
	assert_eq(int(t1["glint"]), 125)
	assert_eq(int(t1["into_tier"]), 1)
	assert_eq(p.step_dust(20), 120)
	assert_eq(p.step_glint(20), 600)
	var into5: Array = [[1, 25, 125], [2, 30, 150], [3, 35, 175], [4, 40, 200], [5, 45, 225]]
	for row in into5:
		assert_eq(p.step_dust(int(row[0])), int(row[1]), "tierup dust T%d" % int(row[0]))
		assert_eq(p.step_glint(int(row[0])), int(row[2]), "tierup glint T%d" % int(row[0]))
	var t20: Dictionary = p.batch_cost(19, 1)
	assert_eq(int(t20["dust"]), 120)
	assert_eq(int(t20["glint"]), 600)
	var t1000: Dictionary = p.batch_cost(999, 1)
	assert_eq(int(t1000["dust"]), 5020)
	assert_eq(int(t1000["glint"]), 25100)
	var cum10: Dictionary = p.batch_cost(0, 10)
	assert_eq(int(cum10["dust"]), 475)
	assert_eq(int(cum10["glint"]), 2375)
	var cum1000: Dictionary = p.batch_cost(0, 1000)
	assert_eq(int(cum1000["dust"]), 2522500)
	assert_eq(int(cum1000["glint"]), 12612500)
	var batch: Dictionary = p.batch_cost(990, 10)
	assert_eq(int(batch["dust"]), 49975)
	assert_eq(int(batch["glint"]), 249875)
	assert_eq(int(batch["into_tier"]), 1000)


func test_preview_cumulative_to_t_max() -> void:
	var p := _preview()
	var dust: int = 0
	var glint: int = 0
	var tier: int = 0
	# 250 batches of 1000 cover T0 -> T_MAX without a single out-of-range k.
	for _i in range(250):
		var step: Dictionary = p.batch_cost(tier, 1000)
		assert_eq(String(step["refused"]), "")
		dust = GearTiers.sat_add(dust, int(step["dust"]))
		glint = GearTiers.sat_add(glint, int(step["glint"]))
		tier = int(step["into_tier"])
	assert_eq(tier, 250000)
	assert_eq(glint, 781278125000)
	# Dust closed form: 20 T + 5 T (T + 1) / 2 at T=250000
	# 5,000,000 + 5 * 125000 * 250001 = 5,000,000 + 156,250,625,000 = 156,255,625,000
	assert_eq(dust, 156255625000)


func test_preview_refusals() -> void:
	var p := _preview()
	assert_eq(String(p.batch_cost(0, 0)["refused"]), GearPreview.REFUSED_INVALID_STEPS)
	assert_eq(String(p.batch_cost(0, 1001)["refused"]), GearPreview.REFUSED_INVALID_STEPS)
	assert_eq(int(p.batch_cost(0, 0)["dust"]), 0)
	assert_eq(String(p.batch_cost(249001, 1000)["refused"]), GearPreview.REFUSED_TIER_MAX)
	assert_eq(String(p.batch_cost(250000, 1)["refused"]), GearPreview.REFUSED_TIER_MAX)
	assert_eq(int(p.batch_cost(250000, 1)["dust"]), 0)
	assert_eq(int(p.batch_cost(250000, 1)["glint"]), 0)


func test_vendor_offer_range() -> void:
	var p := _preview()
	var hud := _hud()
	var t0 := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 0)
	# max(0, T*(Lp) − 2): T0 is always for sale.
	# Lp 1–4: T*=0 → max 0. Lp 5–9: T*=1 → max 0. Lp 10–14: T*=2 → max 0.
	assert_eq(p.vendor_max_tier(1), 0)
	assert_true(p.vendor_offers(0, 1))
	assert_false(p.vendor_offers(1, 1))
	var at1: String = hud.panel_text(t0, null, 1, 1, true)
	assert_true(at1.contains("Vendor offers up to T0"))
	assert_true(at1.contains("Vendor: 40 Glint"))
	assert_false(at1.contains("Vendor does not offer T0"))
	assert_eq(p.vendor_max_tier(9), 0)
	assert_true(p.vendor_offers(0, 9))
	assert_false(p.vendor_offers(1, 9))
	var at9: String = hud.panel_text(t0, null, 9, 9, true)
	assert_true(at9.contains("Vendor offers up to T0"))
	assert_true(at9.contains("Vendor: 40 Glint"))
	assert_false(at9.contains("Vendor does not offer T0"))
	assert_eq(p.vendor_max_tier(10), 0)
	assert_true(p.vendor_offers(0, 10))
	assert_false(p.vendor_offers(1, 10))
	var at10: String = hud.panel_text(t0, null, 10, 10, true)
	assert_true(at10.contains("Vendor offers up to T0"))
	assert_false(at10.contains("Vendor does not offer T0"))
	# Lp 15: T*=3 → max 1.
	assert_eq(p.vendor_max_tier(15), 1)
	assert_true(p.vendor_offers(0, 15))
	assert_true(p.vendor_offers(1, 15))
	assert_false(p.vendor_offers(2, 15))
	# T*(1_000_000) = 200000, max = 199998.
	assert_eq(p.vendor_max_tier(1000000), 199998)
	assert_true(p.vendor_offers(199998, 1000000))
	assert_false(p.vendor_offers(199999, 1000000))


func test_no_extra_power_hint_range() -> void:
	var p := _preview()
	# E=10 => T*=2, T_eff cap = 5. T5 is still in range; T6 is not.
	assert_false(p.no_extra_power(5, 10))
	assert_true(p.no_extra_power(6, 10))
	assert_false(p.step_has_no_extra_power(4, 1, 10))
	assert_true(p.step_has_no_extra_power(5, 1, 10))
	var hud := _hud()
	var item5 := _item(ItemState.SLOT_ARMOR, "wardweave", "Wardweave", 5)
	var item6 := _item(ItemState.SLOT_ARMOR, "wardweave", "Wardweave", 6)
	var low: String = hud.panel_text(item5, null, 10, 10, false)
	var high: String = hud.panel_text(item6, null, 10, 10, false)
	assert_false(low.contains("no extra power at your current level"))
	assert_true(high.contains("no extra power at your current level"))
	# A step from T5 in the Hearth also shows the hint on the preview.
	var step: String = hud.panel_text(item5, null, 10, 10, true)
	assert_true(step.contains("no extra power at your current level"))
	assert_false(p.no_extra_power(5, 10))


func test_actions_enabled_only_in_the_hearth() -> void:
	var hud := _hud()
	assert_true(hud.actions_available())
	assert_true(hud.show_actions(true))
	assert_false(hud.show_actions(false))
	assert_true(hud.action_enabled("tier_up", true))
	assert_true(hud.action_enabled("salvage", true))
	assert_true(hud.action_enabled("sell", true))
	assert_true(hud.action_enabled("vendor_buy", true))
	assert_false(hud.action_enabled("tier_up", false))
	assert_false(hud.action_enabled("sell", false))
	var item := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 4)
	var outside: String = hud.panel_text(item, null, 20, 20, false)
	assert_eq(hud.panel_text(null, null, 20, 20, true), "")
	assert_true(outside.begins_with("Lumen Rod T4"))
	assert_false(outside.contains("Tier-up"))
	assert_false(outside.contains("Salvage:"))
	assert_false(outside.contains("Sell:"))
	assert_false(outside.contains("Vendor:"))
	assert_false(outside.contains("Only in the Hearth"))
	assert_false(outside.contains("Unavailable"))
	var inside: String = hud.panel_text(item, null, 20, 20, true)
	assert_true(inside.contains("Tier-up to T5:"))
	assert_true(inside.contains("45 Dust"))
	assert_true(inside.contains("225 Glint"))
	assert_true(inside.contains("Tier-up 10 steps to T14:"))
	assert_true(inside.contains("Salvage:"))
	assert_true(inside.contains("Sell:"))
	assert_true(inside.contains("Vendor"))
	assert_false(inside.contains("Unavailable"))
	assert_false(inside.contains("Only in the Hearth"))
	# At T_MAX the one-step preview is a refusal, not a cost.
	var cap := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 250000)
	var capped: String = hud.panel_text(cap, null, 20, 20, true)
	assert_true(capped.contains("Cannot raise this past T250000"))
	assert_false(capped.contains("Unavailable"))


func test_disabled_pack_flags_show_unavailable_and_no_actions() -> void:
	var ui := _ui()
	for key in ["tier_up", "salvage", "sell", "vendor_buy"]:
		ui.ledger_commands[key] = false
	var hud := GearHudFormat.new(_catalog(), ui)
	assert_false(hud.actions_available())
	assert_false(hud.action_enabled("tier_up", true))
	var item := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 4)
	assert_true(hud.panel_text(item, null, 20, 20, true).contains("Unavailable"))


func test_hearth_previews_match_formatted_goldens() -> void:
	var hud := _hud()
	var item := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 0)
	var text: String = hud.panel_text(item, null, 1, 15, true)
	assert_true(text.contains("Tier-up to T1: 25 Dust, 125 Glint"))
	assert_true(text.contains("Salvage: 5 Dust"))
	# T0 sell: (10*100 + 50) div 100 = 10
	assert_true(text.contains("Sell: 10 Glint"))
	assert_true(text.contains("Vendor offers up to T1"))
	assert_true(text.contains("Vendor: 40 Glint"))
	var mid := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 1000)
	var mid_text: String = hud.panel_text(mid, null, 5000, 15, true)
	assert_true(mid_text.contains("Salvage: 1,255 Dust"))
	assert_true(mid_text.contains("Sell: 2,510 Glint"))
	assert_true(mid_text.contains("Vendor does not offer T1000"))


func test_comparison_against_equipped() -> void:
	var hud := _hud()
	var bag := _item(ItemState.SLOT_ARMOR, "wardweave", "Wardweave", 4, "bag")
	var worn := _item(ItemState.SLOT_ARMOR, "wardweave", "Wardweave", 2, "worn")
	var lines: PackedStringArray = hud.comparison_lines(bag, worn)
	assert_gt(lines.size(), 0)
	assert_eq(lines[0], "Compared with equipped")
	var joined: String = "\n".join(lines)
	assert_true(joined.contains("HP") or joined.contains("Ward"))
	assert_true(joined.contains("+"))
	var same: PackedStringArray = hud.comparison_lines(bag, bag)
	assert_eq(same.size(), 0)
	var text: String = hud.panel_text(bag, worn, 20, 20, false)
	assert_true(text.contains("Compared with equipped"))


func test_weapon_comparison_delta_uses_display_units() -> void:
	# T4 Lumen Rod is 60 damage; T2 is 45. The delta is +15, not +1500 hundredths.
	var hud := _hud()
	var bag := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 4, "bag")
	var worn := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 2, "worn")
	var text: String = hud.panel_text(bag, worn, 20, 20, false)
	assert_true(text.contains("Damage 60"))
	assert_true(text.contains("Damage +15"))
	assert_false(text.contains("Damage +1500"))
	assert_eq(GearFormat.format_signed_hundredths(1500, _ui()), "+15")
	assert_eq(GearFormat.format_signed_hundredths(-1500, _ui()), "-15")
	# Half-damage stays exact: Gale Sling T1 is 17.5, T0 is 14, delta +3.5.
	assert_eq(GearFormat.format_signed_hundredths(350, _ui()), "+3.5")



func test_bag_colors_at_any_depth() -> void:
	# content §4.1: brown ≤ T*, teal T*+1, gold T*+2 or higher.
	var low := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 0)
	assert_eq(low.bag_color_kind(0), "brown")
	var teal := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 1)
	assert_eq(teal.bag_color_kind(0), "teal")
	var gold := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 2)
	assert_eq(gold.bag_color_kind(0), "gold")
	var deep_t := 200000
	var on := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", deep_t)
	assert_eq(on.bag_color_kind(deep_t), "brown")
	var plus1 := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", deep_t + 1)
	assert_eq(plus1.bag_color_kind(deep_t), "teal")
	var plus2 := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", deep_t + 2)
	assert_eq(plus2.bag_color_kind(deep_t), "gold")
	var plus3 := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", deep_t + 3)
	assert_eq(plus3.bag_color_kind(deep_t), "gold")


func test_tooltip_includes_stats() -> void:
	var hud := _hud()
	var rod := _item(ItemState.SLOT_WEAPON, "lumen_rod", "Lumen Rod", 4)
	var text: String = hud.panel_text(rod, null, 20, 20, false)
	assert_true(text.contains("Damage"))
	var armor := _item(ItemState.SLOT_ARMOR, "wardweave", "Wardweave", 4)
	var at: String = hud.panel_text(armor, null, 20, 20, false)
	assert_true(at.contains("HP +"))
	assert_true(at.contains("Ward +"))
