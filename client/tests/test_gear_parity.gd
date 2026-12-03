extends GutTest
## Recomputes fixtures/gear from packed SimScaling / GearTiers (G5).


const CASES_PATH := "fixtures/gear/cases.json"
const GOLDEN_PATH := "fixtures/gear/golden.json"
const BATCH_MAX := 1000


var _catalog: DataCatalog
var _scaling: SimScaling
var _tiers: GearTiers
var _ttk: GearTtk
var _cases: Array = []
var _golden: Dictionary = {}


func before_all() -> void:
	_catalog = DataCatalog.load_default()
	_scaling = _catalog.scaling
	_tiers = _catalog.gear_tiers
	_ttk = GearTtk.new(_catalog)
	var cases_path := DataCatalog.repo_root().path_join(CASES_PATH)
	var golden_path := DataCatalog.repo_root().path_join(GOLDEN_PATH)
	assert_true(FileAccess.file_exists(cases_path), "missing %s" % cases_path)
	assert_true(FileAccess.file_exists(golden_path), "missing %s" % golden_path)
	var cases_raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(cases_path))
	var golden_raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(golden_path))
	assert_true(cases_raw is Dictionary)
	assert_true(golden_raw is Dictionary)
	_golden = golden_raw
	var listed: Variant = (cases_raw as Dictionary).get("cases", null)
	assert_true(listed is Array)
	_cases = listed
	assert_gt(_cases.size(), 0)


func test_every_case_recomputes_from_packed_functions() -> void:
	var seen: Dictionary = {}
	for raw in _cases:
		assert_true(raw is Dictionary)
		var c: Dictionary = raw
		var id: String = String(c.get("id", ""))
		var fn: String = String(c.get("fn", ""))
		assert_false(id == "", "case missing id")
		assert_false(seen.has(id), "duplicate case id %s" % id)
		seen[id] = true
		var inputs: Dictionary = c.get("in", {})
		var expect: Dictionary = c.get("expect", {})
		var got: Dictionary = _compute(fn, inputs)
		for key in expect.keys():
			var want: Variant = expect[key]
			assert_true(got.has(key), "%s: missing result field %s" % [id, key])
			if typeof(want) == TYPE_STRING and not str(want).is_valid_int() and key != "refused" and key != "text":
				assert_eq(String(got[key]), String(want), "%s.%s" % [id, key])
			elif key == "refused" or key == "text":
				assert_eq(String(got[key]), String(want), "%s.%s" % [id, key])
			else:
				assert_eq(_i64(got[key]), _i64(want), "%s.%s" % [id, key])


func test_golden_map_matches_recomputed_cases() -> void:
	var by_id: Dictionary = {}
	for raw in _cases:
		var c: Dictionary = raw
		by_id[String(c["id"])] = c
	assert_gt(_golden.size(), 0)
	for key in _golden.keys():
		var id: String = String(key)
		assert_true(by_id.has(id), "golden.json %s has no cases.json row" % id)
		var got: Dictionary = _compute(String(by_id[id]["fn"]), by_id[id].get("in", {}))
		var want: Variant = _golden[key]
		if typeof(want) == TYPE_STRING and String(want).contains("/"):
			assert_eq(String(got.get("text", "")), String(want), "golden %s" % id)
		elif id == "cum.max":
			assert_eq(_i64(got.get("glint", 0)), _i64(want), "golden cum.max is cumulative Glint")
		elif id.begins_with("w.") and String(by_id[id]["fn"]) == "weapon_damage_x2":
			assert_eq(_i64(got.get("value", 0)), _i64(want), "golden %s" % id)
		elif id.begins_with("hit."):
			assert_eq(_i64(got.get("player_hit", 0)), _i64(want), "golden %s" % id)
		elif id.begins_with("inc."):
			assert_eq(_i64(got.get("enemy_hit", 0)), _i64(want), "golden %s" % id)
		else:
			assert_eq(_i64(got.get("value", got.get("glint", 0))), _i64(want), "golden %s" % id)


func test_packed_coefs_match_case_declarations() -> void:
	# Cases that name a packed coef or weapon base must agree with the catalog.
	for raw in _cases:
		var c: Dictionary = raw
		var inputs: Dictionary = c.get("in", {})
		if inputs.has("class_id"):
			var class_id: String = String(inputs["class_id"])
			var weapon: Variant = _catalog.loot.weapons.get(class_id, {})
			assert_true(weapon is Dictionary, "%s unknown class" % class_id)
			assert_eq(_i64(inputs["base"]), int((weapon as Dictionary).get("base_damage", 0)), "%s base" % c["id"])
		if not inputs.has("stat"):
			continue
		var stat: String = String(inputs["stat"])
		var coef: int = _i64(inputs["coef"])
		match stat:
			"armor_hp":
				assert_eq(coef, int(_catalog.loot.armor_hp_coef), "%s coef" % c["id"])
			"armor_ward":
				assert_eq(coef, int(_catalog.loot.armor_ward_coef), "%s coef" % c["id"])
			"charm_hp":
				assert_eq(coef, int(_catalog.loot.charm_hp_coef()), "%s coef" % c["id"])
			"charm_ward":
				assert_eq(coef, _charm_ward_coef(), "%s coef" % c["id"])
			_:
				fail_test("%s: unknown stat %s" % [c["id"], stat])


func _compute(fn: String, inputs: Dictionary) -> Dictionary:
	match fn:
		"g100":
			return {"value": _scaling.g100(_i64(inputs["tier"]))}
		"scaled_stat":
			return {"value": _scaling.scaled_stat(_i64(inputs["coef"]), _i64(inputs["tier"]))}
		"weapon_damage_hundredths":
			var h: int = _scaling.weapon_damage_hundredths(_i64(inputs["base"]), _i64(inputs["tier"]))
			var out_w: Dictionary = {"hundredths": h, "value": h / 100}
			return out_w
		"weapon_damage_x2":
			return {"value": _scaling.weapon_damage_x2(_i64(inputs["base"]), _i64(inputs["tier"]))}
		"t_star":
			return {"value": _scaling.t_star(_i64(inputs["content_level"]))}
		"t_eff":
			return {"value": _scaling.t_eff(_i64(inputs["tier"]), _i64(inputs["content_level"]))}
		"div_half_up":
			return {"value": SimScaling.div_half_up(_i64(inputs["numer"]), _i64(inputs["denom"]))}
		"salvage":
			return {"value": _half_up_coef(_tiers.salvage_dust_coef, _i64(inputs["tier"]))}
		"sell":
			return {"value": _half_up_coef(_tiers.sell_glint_coef, _i64(inputs["tier"]))}
		"vendor":
			return {"value": _half_up_coef(_tiers.vendor_glint_coef, _i64(inputs["tier"]))}
		"tierup_step":
			return _tierup_step(_i64(inputs["into_tier"]))
		"tierup_sum":
			return _tierup_range(_i64(inputs["from_tier"]), _i64(inputs["steps"]), false)
		"tierup_batch":
			return _tierup_range(_i64(inputs["from_tier"]), _i64(inputs["steps"]), true)
		"ttk_row":
			var row: Dictionary = _ttk.row(_i64(inputs["tier"]))
			return {
				"player_hit": int(row["player_hit"]),
				"enemy_hit": int(row["enemy_hit"]),
				"content_level": int(row["content_level"]),
			}
		_:
			fail_test("unknown fn %s" % fn)
			return {}


func _half_up_coef(coef: int, tier: int) -> int:
	return SimScaling.div_half_up(GearTiers.sat_mul(maxi(coef, 0), _scaling.g100(tier)), 100)


func _step_cost(into_tier: int, coef: int, pct_key: String) -> int:
	if into_tier < 1:
		return 0
	var band: Dictionary = _tiers.band_for_into_tier(into_tier)
	var pct: int = 0
	if not band.is_empty():
		pct = int(band.get(pct_key, 0))
	var g: int = _scaling.g100(into_tier)
	var prod: int = GearTiers.sat_mul(GearTiers.sat_mul(maxi(coef, 0), g), maxi(pct, 0))
	# (coef × g100 × pct + 5000) div 10000, same as the packed preview.
	if prod > GearTiers.INT64_MAX - 5000:
		return prod / 10000
	return (prod + 5000) / 10000


func _tierup_step(into_tier: int) -> Dictionary:
	var dust: int = _step_cost(into_tier, _tiers.tier_up_dust_coef, "dust_pct")
	var glint: int = _step_cost(into_tier, _tiers.tier_up_glint_coef, "glint_pct")
	return {"dust": dust, "glint": glint, "text": "%d/%d" % [dust, glint], "refused": ""}


func _tierup_range(from_tier: int, steps: int, enforce_batch: bool) -> Dictionary:
	var out: Dictionary = {"dust": 0, "glint": 0, "text": "0/0", "refused": ""}
	if enforce_batch and (steps < 1 or steps > BATCH_MAX):
		out["refused"] = "INVALID_STEPS"
		return out
	if steps < 1:
		out["refused"] = "INVALID_STEPS"
		return out
	var start: int = from_tier
	if start > _tiers.t_max or start + steps > _tiers.t_max:
		out["refused"] = "TIER_MAX"
		return out
	var dust: int = 0
	var glint: int = 0
	var t: int = start + 1
	var ending: int = start + steps
	while t <= ending:
		dust = GearTiers.sat_add(dust, _step_cost(t, _tiers.tier_up_dust_coef, "dust_pct"))
		glint = GearTiers.sat_add(glint, _step_cost(t, _tiers.tier_up_glint_coef, "glint_pct"))
		t += 1
	out["dust"] = dust
	out["glint"] = glint
	out["text"] = "%d/%d" % [dust, glint]
	return out


func _charm_ward_coef() -> int:
	for line in _catalog.loot.charm_lines:
		if line is Dictionary and String(line.get("id", "")) == "ward":
			return int(line.get("coef", 0))
	return 0


func _i64(v: Variant) -> int:
	match typeof(v):
		TYPE_INT:
			return v
		TYPE_FLOAT:
			return int(v)
		TYPE_STRING:
			var s: String = String(v).strip_edges()
			assert_true(s.is_valid_int(), "not an int64 decimal: %s" % s)
			return int(s)
		_:
			fail_test("cannot parse int64 from %s" % type_string(typeof(v)))
			return 0
