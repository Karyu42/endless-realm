class_name GearTtk
extends RefCounted
## Closed-form TTK / TTD harness for gear-tiers.md §6.3.
## Uses packed SimScaling / DataCatalog numbers; it does not tick LocalSim.

## content-v0.1 §1.4 fire rate and the §6.3 hit-rate model.
const PLAYER_SHOTS_PER_SEC: float = 2.5
const PLAYER_HIT_RATE: float = 0.8
const ENEMY_HITS_PER_SEC: float = 1.0
## Gloomlantern Sentinel reference numbers (content-v0.1 §2.2). The packed
## enemy list does not include this id yet, so the harness uses the documented
## values as the §6.3 reference enemy.
const REF_BASE_HP: int = 260
const REF_BASE_WARD: int = 10
const REF_PROJECTILE: int = 18
const CLASS_ID: String = "gleamwright"
## Official §9 acceptance band for TTK / TTD.
const RATIO_MIN: float = 0.43
const RATIO_MAX: float = 0.47


var _scaling: SimScaling
var _loot: LootTables
var _class: ClassDef


func _init(catalog: DataCatalog) -> void:
	_scaling = catalog.scaling
	_loot = catalog.loot
	_class = catalog.class_def(CLASS_ID)


static func matching_e(tier: int) -> int:
	return maxi(1, 5 * maxi(tier, 0))


func weapon_base() -> int:
	var raw: Variant = _loot.weapons.get(CLASS_ID, {})
	if raw is Dictionary:
		return int((raw as Dictionary).get("base_damage", 0))
	return 0


func armor_hp_coef() -> int:
	return int(_loot.armor_hp_coef)


func armor_ward_coef() -> int:
	return int(_loot.armor_ward_coef)


func class_base_hp() -> int:
	if _class == null:
		return 0
	return _class.base_hp


func class_base_ward() -> int:
	if _class == null:
		return 0
	return SimScaling.round_half_up(_class.base_ward)


## One §6.3 row at matching E = max(1, 5 T), T_eff = T, D = 1, no charm.
func row(tier: int) -> Dictionary:
	var t: int = maxi(tier, 0)
	var e: int = matching_e(t)
	var t_eff: int = _scaling.t_eff(t, e)
	var w: int = maxi(1, 5 * t_eff)
	var m_w: int = _scaling.m100_of_level(w)
	var m_e: int = _scaling.m100_of_level(e)
	var weapon_h: int = _scaling.weapon_damage_hundredths(weapon_base(), t_eff)
	var enemy_ward_h: int = REF_BASE_WARD * m_w
	var player_hit: int = _final_hit(weapon_h, m_w, enemy_ward_h)
	var armor_hp: int = _scaling.scaled_stat(armor_hp_coef(), t)
	var armor_ward: int = _scaling.scaled_stat(armor_ward_coef(), t)
	var player_hp: int = _scaling.scaled_hp(class_base_hp(), e, armor_hp)
	var player_ward_h: int = class_base_ward() * m_e + armor_ward * 100
	var enemy_raw_h: int = REF_PROJECTILE * m_e
	var enemy_hit: int = _final_hit(enemy_raw_h, m_e, player_ward_h)
	var enemy_hp: int = _scaling.encounter_hp(REF_BASE_HP, e, 1, "normal")
	var ttk: float = 0.0
	var ttd: float = 0.0
	var ratio: float = 0.0
	var dps: float = PLAYER_SHOTS_PER_SEC * PLAYER_HIT_RATE * float(player_hit)
	if dps > 0.0:
		ttk = float(enemy_hp) / dps
	if enemy_hit > 0:
		ttd = float(player_hp) / (ENEMY_HITS_PER_SEC * float(enemy_hit))
	if ttd > 0.0:
		ratio = ttk / ttd
	return {
		"tier": t,
		"content_level": e,
		"t_eff": t_eff,
		"enemy_hp": enemy_hp,
		"player_hit": player_hit,
		"player_hp": player_hp,
		"enemy_hit": enemy_hit,
		"ttk": ttk,
		"ttd": ttd,
		"ratio": ratio,
	}


## Vision §3.2 final hit: one half-up, minimum 1. Intermediates stay unrounded.
func _final_hit(raw_hundredths: int, attacker_m100: int, defender_ward_h: int) -> int:
	if attacker_m100 <= 0:
		return 1
	var numer: int = GearTiers.sat_mul(raw_hundredths, attacker_m100)
	var denom: int = GearTiers.sat_add(GearTiers.sat_mul(100, attacker_m100), maxi(defender_ward_h, 0))
	if denom <= 0:
		return 1
	return maxi(1, SimScaling.div_half_up(numer, denom))
