extends GutTest
## Gear stat functions (int64, half-up) and data/gear_tiers.json (G1, G2).
## Goldens are gear-tiers.md §2, §6.1, §9.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _scaling() -> SimScaling:
	return _catalog().scaling


func test_packed_gear_tiers_loads() -> void:
	assert_true(FileAccess.file_exists("res://data/gear_tiers.json"))
	var catalog := _catalog()
	var gt: GearTiers = catalog.gear_tiers
	assert_not_null(gt)
	assert_eq(gt.missing_pack_ids().size(), 0)
	assert_eq(gt.e_max, 1000000)
	assert_eq(gt.t_max, 250000)
	assert_eq(gt.tier_up_batch_max, 1000)
	assert_eq(gt.g100_intercept, 100)
	assert_eq(gt.g100_per_tier, 25)
	assert_eq(gt.tier_up_dust_coef, 20)
	assert_eq(gt.tier_up_glint_coef, 100)
	assert_eq(gt.salvage_dust_coef, 5)
	assert_eq(gt.sell_glint_coef, 10)
	assert_eq(gt.vendor_glint_coef, 40)
	assert_eq(gt.vendor_max_tier_offset, -2)
	assert_eq(gt.bands.size(), 5)
	assert_eq(String(gt.bands[0]["id"]), "foundation")
	assert_eq(int(gt.bands[0]["from_tier"]), 0)
	assert_eq(String(gt.bands[4]["id"]), "endless")
	assert_eq(int(gt.bands[4]["from_tier"]), 1000)
	assert_eq(String(gt.band_for_into_tier(0)["id"]), "foundation")
	assert_eq(String(gt.band_for_into_tier(14)["id"]), "foundation")
	assert_eq(String(gt.band_for_into_tier(15)["id"]), "climb")
	assert_eq(String(gt.band_for_into_tier(199)["id"]), "deep")
	assert_eq(String(gt.band_for_into_tier(200)["id"]), "far")
	assert_eq(String(gt.band_for_into_tier(1000)["id"]), "endless")
	assert_eq(String(gt.band_for_into_tier(250000)["id"]), "endless")
	var row: Array = gt.boss_deep_row()
	assert_eq(row.size(), 4)
	var weight: int = 0
	for entry in row:
		assert_true(entry is Dictionary)
		weight += int(entry["w"])
	assert_eq(weight, 100, "boss_deep weights sum to 100")
	assert_eq(int(row[0]["offset"]), 0)
	assert_eq(int(row[0]["w"]), 40)
	assert_eq(int(row[3]["offset"]), 3)
	assert_eq(int(row[3]["w"]), 5)


func test_g100_matches_scaling_json_and_goldens() -> void:
	var catalog := _catalog()
	var s: SimScaling = catalog.scaling
	var gt: GearTiers = catalog.gear_tiers
	assert_eq(s.g100_intercept, gt.g100_intercept)
	assert_eq(s.g100_per_tier, gt.g100_per_tier)
	assert_eq(s.g100_intercept, SimScaling.round_half_up(s.g_intercept * 100.0))
	assert_eq(s.g100_per_tier, SimScaling.round_half_up(s.g_per_tier * 100.0))
	# gear-tiers.md §9 g100.*
	assert_eq(s.g100(0), 100)
	assert_eq(s.g100(1), 125)
	assert_eq(s.g100(1000), 25100)
	assert_eq(s.g100(250000), 6250100)
	assert_eq(gt.g100(0), 100)
	assert_eq(gt.g100(250000), 6250100)
	assert_eq(s.g100(-3), 100, "negative tiers use T = 0")


func test_weapon_armor_charm_goldens() -> void:
	var s := _scaling()
	var loot: LootTables = _catalog().loot
	var thorn: int = int((loot.weapons["thornguard"] as Dictionary)["base_damage"])
	var gleam: int = int((loot.weapons["gleamwright"] as Dictionary)["base_damage"])
	var drift: int = int((loot.weapons["driftrunner"] as Dictionary)["base_damage"])
	assert_eq(thorn, 12)
	assert_eq(gleam, 30)
	assert_eq(drift, 14)
	var armor_hp: int = int(loot.armor_hp_coef)
	var armor_ward: int = int(loot.armor_ward_coef)
	var charm_hp: int = int(loot.charm_hp_coef())
	var charm_ward: int = 0
	for line in loot.charm_lines:
		if line is Dictionary and String(line.get("id", "")) == "ward":
			charm_ward = int(line.get("coef", 0))
	assert_eq(armor_hp, 30)
	assert_eq(armor_ward, 4)
	assert_eq(charm_hp, 20)
	assert_eq(charm_ward, 3)
	# §9 weapon goldens. x2 holds a half-damage in int64 (37.5 -> 75).
	assert_eq(s.weapon_damage_x2(gleam, 1), 75)
	assert_eq(s.weapon_damage_hundredths(gleam, 1), 3750)
	assert_eq(s.weapon_damage_x2(gleam, 1000), 15060)
	assert_eq(s.weapon_damage_hundredths(gleam, 1000), 753000)
	assert_eq(s.weapon_damage_hundredths(gleam, 1000) / 100, 7530)
	assert_eq(s.weapon_damage_x2(thorn, 1000), 6024)
	assert_eq(s.weapon_damage_hundredths(thorn, 1000) / 100, 3012)
	assert_eq(s.weapon_damage_x2(drift, 1), 35)
	assert_eq(s.weapon_damage_x2(drift, 1000), 7028)
	assert_eq(s.weapon_damage_hundredths(drift, 1000) / 100, 3514)
	# T0 / T1 / high / T_MAX weapon values from §2 (exact, no rounding).
	assert_eq(s.weapon_damage_hundredths(thorn, 0), 1200)
	assert_eq(s.weapon_damage_hundredths(thorn, 1), 1500)
	assert_eq(s.weapon_damage_hundredths(gleam, 0), 3000)
	assert_eq(s.weapon_damage_hundredths(gleam, 250000) / 100, 1875030)
	# Armor and charm, including .5 half-up edges.
	assert_eq(s.scaled_stat(armor_hp, 0), 30)
	assert_eq(s.scaled_stat(armor_hp, 1), 38, "37.5 half-up")
	assert_eq(s.scaled_stat(armor_hp, 2), 45)
	assert_eq(s.scaled_stat(armor_hp, 3), 53, "52.5 half-up")
	assert_eq(s.scaled_stat(armor_ward, 3), 7)
	assert_eq(s.scaled_stat(armor_hp, 1000), 7530)
	assert_eq(s.scaled_stat(armor_ward, 1000), 1004)
	assert_eq(s.scaled_stat(charm_ward, 1), 4, "3.75 half-up")
	assert_eq(s.scaled_stat(charm_ward, 2), 5, "4.5 half-up")
	assert_eq(s.scaled_stat(charm_hp, 1000), 5020)
	# Remaining §2 / §6.1 table rows used as goldens.
	assert_eq(s.scaled_stat(armor_hp, 25), 218)
	assert_eq(s.scaled_stat(armor_hp, 50), 405)
	assert_eq(s.scaled_stat(charm_hp, 0), 20)
	assert_eq(s.scaled_stat(charm_hp, 1), 25)
	assert_eq(s.scaled_stat(charm_ward, 3), 5)
	assert_eq(s.scaled_stat(charm_ward, 6), 8, "7.5 half-up")
	assert_eq(s.scaled_stat(armor_hp, 250000), 1875030)
	assert_eq(s.scaled_stat(armor_ward, 250000), 250004)
	assert_eq(s.scaled_stat(charm_hp, 250000), 1250020)
	assert_eq(s.scaled_stat(charm_ward, 250000), 187503)


func test_t_eff_clamps_to_t_star_plus_three() -> void:
	var s := _scaling()
	assert_eq(s.t_star(1), 0)
	assert_eq(s.t_star(4), 0)
	assert_eq(s.t_star(5), 1)
	assert_eq(s.t_star(20), 4)
	assert_eq(s.t_star(1000000), 200000)
	assert_eq(s.t_eff(0, 1), 0)
	assert_eq(s.t_eff(1, 1), 1)
	# A T*(E)+10 item fights at T*+3.
	assert_eq(s.t_eff(14, 20), 7)
	assert_eq(s.t_eff(4, 20), 4)
	assert_eq(s.t_eff(7, 20), 7)
	assert_eq(s.t_eff(8, 20), 7)
	assert_eq(s.t_eff(250000, 1000000), 200003)
	assert_eq(s.t_eff(-1, 20), 0)


func test_max_hp_rounds_class_part_half_up_then_adds_gear() -> void:
	# P2: MaxHP = (classBaseHP × m100(Le) + 50) div 100 + armor HP + charm HP.
	var s := _scaling()
	var gleam_base: int = 140
	# §6.3 T0 E=1, armor T0, no charm: 170.
	assert_eq(s.scaled_hp(gleam_base, 1, s.scaled_stat(30, 0)), 170)
	# §6.3 T1 E=5, armor T1, no charm: 206.
	assert_eq(s.scaled_hp(gleam_base, 5, s.scaled_stat(30, 1)), 206)
	# §6.3 T10 E=50: 588; T1000 E=5000: 42663.
	assert_eq(s.scaled_hp(gleam_base, 50, s.scaled_stat(30, 10)), 588)
	assert_eq(s.scaled_hp(gleam_base, 5000, s.scaled_stat(30, 1000)), 42663)
	# Class part alone at L1 is exact 140; gear charm HP stacks.
	assert_eq(s.scaled_hp(gleam_base, 1, 0), 140)
	assert_eq(s.scaled_hp(gleam_base, 1, s.scaled_stat(30, 0) + s.scaled_stat(20, 0)), 190)


func test_int64_width_at_t_max_and_half_up_edges() -> void:
	var s := _scaling()
	var t_max: int = _catalog().gear_tiers.t_max
	assert_eq(t_max, 250000)
	var g: int = s.g100(t_max)
	assert_eq(g, 6250100)
	# Intermediates used by the §2 integer forms stay inside int64.
	assert_lt(30 * g, GearTiers.INT64_MAX)
	assert_lt(30 * g + 50, GearTiers.INT64_MAX)
	assert_lt(4 * g + 50, GearTiers.INT64_MAX)
	assert_lt(2 * 30 * g, GearTiers.INT64_MAX)
	assert_gt(s.scaled_stat(30, t_max), 0)
	assert_gt(s.weapon_damage_hundredths(30, t_max), 0)
	# div_half_up .5 edges: n rem 50 goes up; rem 0 stays exact; rem 49 down.
	assert_eq(SimScaling.div_half_up(50, 100), 1)
	assert_eq(SimScaling.div_half_up(150, 100), 2)
	assert_eq(SimScaling.div_half_up(0, 100), 0)
	assert_eq(SimScaling.div_half_up(49, 100), 0)
	assert_eq(SimScaling.div_half_up(51, 100), 1)
	assert_eq(SimScaling.div_half_up(100, 100), 1)


func test_tier_and_level_rails_and_div_half_up() -> void:
	var catalog := _catalog()
	var s: SimScaling = catalog.scaling
	var gt: GearTiers = catalog.gear_tiers
	var t_max: int = gt.t_max
	var e_max: int = gt.e_max
	var imax: int = GearTiers.INT64_MAX
	assert_eq(t_max, 250000)
	assert_eq(e_max, 1000000)
	# T_MAX+1 stays on the packed T_MAX goldens.
	assert_eq(s.g100(t_max + 1), 6250100)
	assert_eq(gt.g100(t_max + 1), 6250100)
	assert_eq(s.scaled_stat(30, t_max + 1), 1875030, "armor HP at T_MAX+1")
	assert_eq(s.g100(imax), 6250100)
	assert_eq(s.scaled_stat(30, imax), 1875030)
	assert_eq(s.weapon_damage_hundredths(30, t_max + 1), s.weapon_damage_hundredths(30, t_max))
	assert_eq(s.weapon_damage_x2(30, t_max + 1), s.weapon_damage_x2(30, t_max))
	# E past e_max uses the same values as E = e_max.
	assert_eq(s.t_star(1000005), s.t_star(1000000))
	assert_eq(s.t_star(1000005), 200000)
	assert_eq(s.t_star(e_max + 1), 200000)
	assert_eq(s.t_star(imax), 200000)
	assert_eq(s.t_eff(t_max, 1000005), 200003)
	assert_eq(s.t_eff(imax, imax), 200003)
	assert_eq(s.m100_of_level(1000005), s.m100_of_level(1000000))
	assert_eq(s.m100_of_level(1000000), 5000095)
	assert_eq(s.scaled_hp(140, 1000005, 0), s.scaled_hp(140, 1000000, 0))
	assert_eq(s.portal_content_level(1000005, 100), s.portal_content_level(1000000, 100))
	assert_eq(s.portal_content_level(1000000, 100), 1000000)
	assert_eq(s.encounter_hp(5500, 1000005, 1, "boss"), s.encounter_hp(5500, 1000000, 1, "boss"))
	# Huge coef: the product saturates; the result stays in [0, INT64_MAX].
	var huge_stat: int = s.scaled_stat(imax, t_max)
	assert_gt(huge_stat, 0)
	assert_lte(huge_stat, imax)
	assert_eq(huge_stat, SimScaling.div_half_up(imax, 100))
	assert_eq(s.weapon_damage_hundredths(imax, t_max), imax)
	var huge_x2: int = s.weapon_damage_x2(imax, 1)
	assert_gt(huge_x2, 0)
	assert_lte(huge_x2, imax)
	assert_eq(huge_x2, imax / 50)
	# Negative inputs use the existing floors (T or E at or below 0).
	assert_eq(s.g100(-1), s.g100(0))
	assert_eq(gt.g100(-3), 100)
	assert_eq(s.scaled_stat(-30, 10), 0)
	assert_eq(s.weapon_damage_hundredths(-12, 10), 0)
	assert_eq(s.weapon_damage_x2(-12, 10), 0)
	assert_eq(s.t_star(-1), 0)
	assert_eq(s.t_star(-imax), 0)
	assert_eq(s.t_eff(-5, -5), 0)
	# Remainder div_half_up: sell T1 stays 13; values near int64 max do not wrap.
	assert_eq(SimScaling.div_half_up(gt.sell_glint_coef * s.g100(1), 100), 13)
	assert_eq(SimScaling.div_half_up(imax, 1), imax)
	assert_eq(SimScaling.div_half_up(imax, 2), 4611686018427387904)
	var n50: int = imax - 57
	assert_eq(n50 % 100, 50)
	assert_eq(SimScaling.div_half_up(n50, 100), n50 / 100 + 1)
	var n49: int = n50 - 1
	assert_eq(SimScaling.div_half_up(n49, 100), n49 / 100)
	assert_eq(SimScaling.div_half_up(-50, 100), -1)
	assert_eq(SimScaling.div_half_up(-49, 100), 0)
	assert_eq(SimScaling.div_half_up(-51, 100), -1)
	assert_eq(SimScaling.div_half_up(-150, 100), -2)
	assert_eq(SimScaling.div_half_up(-imax, 1), -imax)
	# Limits are read from the bound DataCatalog.gear_tiers object.
	gt.e_max = 20
	assert_eq(s.t_star(100), 4)
	gt.t_max = 2
	assert_eq(s.g100(100), s.g100(2))
	assert_eq(s.g100(2), 150)
