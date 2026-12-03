extends GutTest
## TTK / TTD harness for gear-tiers.md §6.3 / G3.
## Default suite covers the required sample points. A 0–1000 sweep is cheap
## enough for CI, so it stays on; set ER_GEAR_TTK_SWEEP=0 to skip it.


func _harness() -> GearTtk:
	return GearTtk.new(DataCatalog.load_default())


func _ratio_in_band(row: Dictionary) -> void:
	var ratio: float = float(row["ratio"])
	var t: int = int(row["tier"])
	assert_gte(ratio, GearTtk.RATIO_MIN, "T%s ratio %s below 0.43" % [t, ratio])
	assert_lte(ratio, GearTtk.RATIO_MAX, "T%s ratio %s above 0.47" % [t, ratio])


func test_g3_hit_and_inc_goldens_and_ratio_band() -> void:
	# G3: T = 0, 10, 100, 1000; §9 hit.* / inc.* and the 0.43–0.47 band.
	var h := _harness()
	var expect: Dictionary = {
		0: {"hit": 27, "inc": 16},
		10: {"hit": 95, "inc": 56},
		100: {"hit": 709, "inc": 425},
		1000: {"hit": 6845, "inc": 4106},
	}
	for t in [0, 10, 100, 1000]:
		var row: Dictionary = h.row(t)
		var gold: Dictionary = expect[t]
		assert_eq(int(row["content_level"]), GearTtk.matching_e(t))
		assert_eq(int(row["t_eff"]), t, "on-level T_eff equals T")
		assert_eq(int(row["player_hit"]), int(gold["hit"]), "hit.%s" % t)
		assert_eq(int(row["enemy_hit"]), int(gold["inc"]), "inc.%s" % t)
		_ratio_in_band(row)


func test_section_6_3_sample_points_match_the_table() -> void:
	# §9: TTK / TTD is within 0.43–0.47 at T0–T10, 25, 50, 100, 1000.
	# Integer columns are the published table; TTK / TTD are checked to 2 dp.
	var h := _harness()
	var table: Array = [
		[0, 1, 260, 27, 4.81, 170, 16, 10.62, 0.453],
		[1, 5, 312, 34, 4.59, 206, 20, 10.30, 0.445],
		[2, 10, 377, 41, 4.60, 248, 24, 10.33, 0.445],
		[3, 15, 442, 48, 4.60, 291, 28, 10.39, 0.443],
		[4, 20, 507, 55, 4.61, 333, 32, 10.41, 0.443],
		[5, 25, 572, 61, 4.69, 376, 36, 10.44, 0.449],
		[6, 30, 637, 68, 4.68, 418, 40, 10.45, 0.448],
		[7, 35, 702, 75, 4.68, 461, 44, 10.48, 0.447],
		[8, 40, 767, 82, 4.68, 503, 48, 10.48, 0.446],
		[9, 45, 832, 89, 4.67, 546, 52, 10.50, 0.445],
		[10, 50, 897, 95, 4.72, 588, 56, 10.50, 0.450],
		[25, 125, 1872, 198, 4.73, 1226, 118, 10.39, 0.455],
		[50, 250, 3497, 368, 4.75, 2288, 220, 10.40, 0.457],
		[100, 500, 6747, 709, 4.76, 4413, 425, 10.38, 0.458],
		[1000, 5000, 65247, 6845, 4.77, 42663, 4106, 10.39, 0.459],
	]
	for line in table:
		var t: int = int(line[0])
		var row: Dictionary = h.row(t)
		assert_eq(int(row["content_level"]), int(line[1]), "T%s E" % t)
		assert_eq(int(row["enemy_hp"]), int(line[2]), "T%s enemy HP" % t)
		assert_eq(int(row["player_hit"]), int(line[3]), "T%s player hit" % t)
		assert_almost_eq(float(row["ttk"]), float(line[4]), 0.005, "T%s TTK" % t)
		assert_eq(int(row["player_hp"]), int(line[5]), "T%s player max HP" % t)
		assert_eq(int(row["enemy_hit"]), int(line[6]), "T%s enemy hit" % t)
		assert_almost_eq(float(row["ttd"]), float(line[7]), 0.005, "T%s TTD" % t)
		assert_almost_eq(float(row["ratio"]), float(line[8]), 0.0005, "T%s ratio" % t)
		_ratio_in_band(row)


func test_vision_3_2_lumen_rod_example_is_unchanged() -> void:
	# T4 Lumen Rod (60), E = 20, baseWard = 10, D = 1 → 55.
	var h := _harness()
	var row: Dictionary = h.row(4)
	assert_eq(int(row["content_level"]), 20)
	assert_eq(h.weapon_base(), 30)
	var catalog := DataCatalog.load_default()
	assert_eq(catalog.scaling.weapon_damage_hundredths(h.weapon_base(), 4) / 100, 60)
	assert_eq(int(row["player_hit"]), 55)


func test_ttk_ttd_band_from_t0_to_t1000() -> void:
	# Closed-form, so the 0–1000 sweep is safe for CI. Skip with ER_GEAR_TTK_SWEEP=0.
	if OS.get_environment("ER_GEAR_TTK_SWEEP") == "0":
		pass_test("T0–T1000 sweep skipped (ER_GEAR_TTK_SWEEP=0)")
		return
	var h := _harness()
	for t in range(0, 1001):
		_ratio_in_band(h.row(t))
