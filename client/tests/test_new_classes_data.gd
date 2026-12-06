extends GutTest
## Spindlewright and Kilnsworn data (docs/design/classes-2.md C2-G1): class and
## ability rows, loot weapons and class order, and weapon damage goldens.
## The weapon and ability behaviour is C2-G2 to C2-G5; these rows are gated
## with `enabled: false` until then.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func test_spindlewright_class_row() -> void:
	var c: ClassDef = _catalog().class_def("spindlewright")
	assert_not_null(c)
	assert_eq(c.display_name, "Spindlewright")
	assert_eq(c.base_hp, 130)
	assert_eq(c.base_ward, 8.0)
	assert_eq(c.stride, 5.0)
	assert_eq(c.tempo, 2.0)
	assert_eq(c.focus, 100)
	assert_eq(c.focus_regen, 5.0)
	assert_eq(c.weapon_id, "spindle_quoit")
	assert_eq(c.ability_id, "hush_ring")


func test_kilnsworn_class_row() -> void:
	var c: ClassDef = _catalog().class_def("kilnsworn")
	assert_not_null(c)
	assert_eq(c.display_name, "Kilnsworn")
	assert_eq(c.base_hp, 130)
	assert_eq(c.base_ward, 6.0)
	assert_eq(c.stride, 5.5)
	assert_eq(c.tempo, 3.0)
	assert_eq(c.focus, 100)
	assert_eq(c.focus_regen, 5.0)
	assert_eq(c.weapon_id, "cinder_scythe")
	assert_eq(c.ability_id, "slagpool")


func test_new_class_stats_stay_inside_the_class_bands() -> void:
	# classes-2.md §1: HP 120-200, Ward 4-12, Stride 4.5-6.0, Tempo 2.0-3.5.
	for id in ["spindlewright", "kilnsworn"]:
		var c: ClassDef = _catalog().class_def(id)
		assert_gte(c.base_hp, 120)
		assert_lte(c.base_hp, 200)
		assert_gte(c.base_ward, 4.0)
		assert_lte(c.base_ward, 12.0)
		assert_gte(c.stride, 4.5)
		assert_lte(c.stride, 6.0)
		assert_gte(c.tempo, 2.0)
		assert_lte(c.tempo, 3.5)


func test_hush_ring_row() -> void:
	var a: AbilityDef = _catalog().ability("hush_ring")
	assert_not_null(a)
	assert_eq(a.class_id, "spindlewright")
	assert_eq(a.focus_cost, 50)
	assert_eq(a.cooldown_ticks, 200)
	assert_eq(a.bullet_clear_radius_tiles, 3.5)
	assert_eq(a.missing_effect_ids().size(), 0)


func test_slagpool_row() -> void:
	var a: AbilityDef = _catalog().ability("slagpool")
	assert_not_null(a)
	assert_eq(a.class_id, "kilnsworn")
	assert_eq(a.focus_cost, 35)
	assert_eq(a.cooldown_ticks, 140)
	assert_eq(a.pool_range_tiles, 6.0)
	assert_eq(a.pool_radius_tiles, 2.5)
	assert_eq(a.duration_ticks, 80)
	assert_eq(a.slow_mult_normal, 0.5)
	assert_eq(a.slow_mult_elite, 0.75)
	assert_eq(a.missing_effect_ids().size(), 0)


func test_a_missing_new_effect_field_is_reported() -> void:
	var hush := AbilityDef.from_json({
		"id": "hush_ring", "name": "Hush Ring", "class_id": "spindlewright",
		"focus_cost": 50, "cooldown_ticks": 200,
	})
	assert_eq(Array(hush.missing_effect_ids()), ["hush_ring.bullet_clear_radius_tiles"])
	var slag := AbilityDef.from_json({
		"id": "slagpool", "name": "Slagpool", "class_id": "kilnsworn",
		"focus_cost": 35, "cooldown_ticks": 140, "pool_radius_tiles": 2.5,
	})
	assert_eq(slag.missing_effect_ids().size(), 4)


func test_loot_has_both_weapons_and_the_five_class_order() -> void:
	var loot := _catalog().loot
	assert_eq(Array(loot.class_order), ["thornguard", "gleamwright", "driftrunner", "spindlewright", "kilnsworn"])
	var q: Dictionary = loot.weapons["spindlewright"]
	assert_eq(q["id"], "spindle_quoit")
	assert_eq(q["name"], "Spindle Quoit")
	assert_eq(int(q["base_damage"]), 22)
	var s: Dictionary = loot.weapons["kilnsworn"]
	assert_eq(s["id"], "cinder_scythe")
	assert_eq(s["name"], "Cinder Scythe")
	assert_eq(int(s["base_damage"]), 28)


func test_weapon_class_weights_are_68_and_8() -> void:
	var loot := _catalog().loot
	assert_eq(loot.weapon_own, 68)
	assert_eq(loot.weapon_other_each, 8)
	assert_eq(loot.weapon_own + (loot.class_order.size() - 1) * loot.weapon_other_each, 100)


func test_the_existing_three_classes_are_unchanged() -> void:
	var cat := _catalog()
	var want := {
		"thornguard": [200, 12.0, 4.5, 2.0, "bramble_scattergun", "thorn_ward"],
		"gleamwright": [140, 6.0, 5.0, 2.5, "lumen_rod", "kindle_pulse"],
		"driftrunner": [120, 4.0, 6.0, 3.5, "gale_sling", "slipstep"],
	}
	for id in want:
		var c: ClassDef = cat.class_def(id)
		assert_eq([c.base_hp, c.base_ward, c.stride, c.tempo, c.weapon_id, c.ability_id], want[id], id)
		assert_true(c.enabled, id)
	assert_eq(int(cat.loot.weapons["thornguard"]["base_damage"]), 12)
	assert_eq(int(cat.loot.weapons["gleamwright"]["base_damage"]), 30)
	assert_eq(int(cat.loot.weapons["driftrunner"]["base_damage"]), 14)


func test_weapon_damage_x4_goldens() -> void:
	# classes-2.md §10: damage_x4 is the weapon damage times 4. Weapon damage
	# in hundredths is base x g100(T), so x4 is hundredths / 25.
	var cat := _catalog()
	var quoit: int = int(cat.loot.weapons["spindlewright"]["base_damage"])
	var scythe: int = int(cat.loot.weapons["kilnsworn"]["base_damage"])
	var quoit_x4 := {0: 88, 1: 110, 4: 176, 100: 2288, 1000: 22088}
	var scythe_x4 := {0: 112, 1: 140, 4: 224, 100: 2912, 1000: 28112}
	for t in quoit_x4:
		assert_eq(cat.scaling.weapon_damage_hundredths(quoit, t) / 25, quoit_x4[t], "quoit T%d" % t)
		assert_eq(cat.scaling.weapon_damage_hundredths(quoit, t) % 25, 0, "quoit T%d exact" % t)
	for t in scythe_x4:
		assert_eq(cat.scaling.weapon_damage_hundredths(scythe, t) / 25, scythe_x4[t], "scythe T%d" % t)
		assert_eq(cat.scaling.weapon_damage_hundredths(scythe, t) % 25, 0, "scythe T%d exact" % t)


func test_weapon_damage_by_tier_table() -> void:
	# classes-2.md §6, in tenths (so 27.5 is 275): quoit 22 g(T), scythe 28 g(T).
	var cat := _catalog()
	var quoit := {0: 220, 1: 275, 2: 330, 3: 385, 4: 440, 5: 495, 10: 770, 25: 1595, 50: 2970, 100: 5720, 1000: 55220}
	var scythe := {0: 280, 1: 350, 2: 420, 3: 490, 4: 560, 5: 630, 10: 980, 25: 2030, 50: 3780, 100: 7280, 1000: 70280}
	for t in quoit:
		assert_eq(cat.scaling.weapon_damage_hundredths(22, t) / 10, quoit[t], "quoit T%d" % t)
	for t in scythe:
		assert_eq(cat.scaling.weapon_damage_hundredths(28, t) / 10, scythe[t], "scythe T%d" % t)


func test_new_classes_are_not_pickable_until_their_behaviour_lands() -> void:
	var cat := _catalog()
	assert_false(cat.class_def("spindlewright").enabled)
	assert_false(cat.class_def("kilnsworn").enabled)
	assert_eq(cat.pickable_class_ids(), ["driftrunner", "gleamwright", "thornguard"])


func test_a_class_row_without_the_flag_is_pickable() -> void:
	var c := ClassDef.from_json({"id": "x", "name": "X"})
	assert_true(c.enabled)
	var off := ClassDef.from_json({"id": "y", "name": "Y", "enabled": false})
	assert_false(off.enabled)
