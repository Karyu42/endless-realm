class_name DataCatalog
extends RefCounted
## Loads the shared data pack. Editor and export both read `res://data/*.json`
## (synced from repo-root `data/`). The repo-root path is a fallback for tests
## or a checkout that has not been synced yet.

const PACKED_DATA_DIR := "res://data"


static func repo_root() -> String:
	var client_dir := ProjectSettings.globalize_path("res://").rstrip("/")
	return client_dir.path_join("..").simplify_path()


static func load_default() -> DataCatalog:
	if FileAccess.file_exists(PACKED_DATA_DIR.path_join("enemies.json")) \
			and FileAccess.file_exists(PACKED_DATA_DIR.path_join("patterns.json")):
		return load_from(PACKED_DATA_DIR)
	return load_from(repo_root().path_join("data"))


static func load_from(data_dir: String) -> DataCatalog:
	var cat := DataCatalog.new()
	cat.patterns = {}
	cat.enemies = {}
	cat.classes = {}
	cat.abilities = {}
	cat.dungeons = {}
	cat.weapons = {}
	cat.wilds_elites = []
	cat._load_patterns(data_dir.path_join("patterns.json"))
	cat._load_enemies(data_dir.path_join("enemies.json"))
	cat._load_classes(data_dir.path_join("classes.json"))
	cat._load_abilities(data_dir.path_join("abilities.json"))
	cat._load_weapons(data_dir.path_join("weapons.json"))
	cat._load_dungeons(data_dir.path_join("dungeons"))
	cat._load_wilds(data_dir.path_join("wilds.json"))
	cat.scaling = SimScaling.from_json(DataCatalog._read_json(data_dir.path_join("scaling.json")))
	cat.loot = LootTables.from_json(DataCatalog._read_json(data_dir.path_join("loot.json")))
	for cid in cat.classes.keys():
		var cdef: ClassDef = cat.classes[cid] as ClassDef
		if cdef != null and not cdef.enabled:
			cat.loot.hidden_classes[String(cid)] = true
	cat.feel = FeelSettings.from_json(DataCatalog._read_json(data_dir.path_join("feel.json")))
	cat.gear_tiers = GearTiers.from_json(DataCatalog._read_json(data_dir.path_join("gear_tiers.json")))
	cat.scaling.bind_gear_tiers(cat.gear_tiers)
	if cat.loot != null:
		cat.loot.attach_gear_tiers(cat.gear_tiers)
	cat._check_g100_parity()
	cat.report_unknown_ids()
	cat._warn_loop_interval_conflicts()
	return cat


var patterns: Dictionary = {} # String -> PatternDef
var enemies: Dictionary = {} # String -> EnemyDef
var classes: Dictionary = {} # String -> ClassDef
var abilities: Dictionary = {} # String -> AbilityDef
var dungeons: Dictionary = {} # String -> DungeonDef
var weapons: Dictionary = {} # String -> WeaponDef (data/weapons.json)
## Packed Wilds elite rows from data/wilds.json (lairs, respawn, found portals).
var wilds_elites: Array = []
var scaling: SimScaling = SimScaling.new()
var loot: LootTables = LootTables.new()
var feel: FeelSettings = FeelSettings.new()
var gear_tiers: GearTiers = GearTiers.new()


## Merge an extra { "patterns": [...] } file, used for fixtures-only defs.
func load_patterns_file(path: String) -> void:
	_load_patterns(path)


func pattern(id: String) -> PatternDef:
	return patterns.get(id, null) as PatternDef


func enemy(id: String) -> EnemyDef:
	return enemies.get(id, null) as EnemyDef


func class_def(id: String) -> ClassDef:
	return classes.get(id, null) as ClassDef


## True when `class_id` is in the catalog and may be selected. A missing
## `enabled` property counts as enabled; only an explicit false refuses.
func class_is_enabled(class_id: String) -> bool:
	if class_id == "":
		return false
	return class_def_is_enabled(class_def(class_id))


## True when a loaded class may be selected. A missing `enabled` property
## counts as enabled; only an explicit false refuses.
static func class_def_is_enabled(def: ClassDef) -> bool:
	if def == null:
		return false
	var value: Variant = def.get("enabled")
	if value == null:
		return true
	return bool(value)


## Sorted ids of the classes a player may pick: every class not marked
## `enabled: false` in classes.json.
func pickable_class_ids() -> Array:
	var ids: Array = []
	for id in classes.keys():
		var def: ClassDef = classes[id] as ClassDef
		if class_def_is_enabled(def):
			ids.append(String(id))
	ids.sort()
	return ids


func ability(id: String) -> AbilityDef:
	return abilities.get(id, null) as AbilityDef


func weapon(id: String) -> WeaponDef:
	return weapons.get(id, null) as WeaponDef


func dungeon(id: String) -> DungeonDef:
	return dungeons.get(id, null) as DungeonDef


func _load_patterns(path: String) -> void:
	var d := _read_json(path)
	if d.is_empty():
		return
	var list: Variant = d.get("patterns", [])
	if list is Array:
		for item in list:
			if item is Dictionary:
				var p := PatternDef.from_json(item)
				if p.id != "":
					patterns[p.id] = p


func _load_enemies(path: String) -> void:
	var d := _read_json(path)
	if d.is_empty():
		return
	var list: Variant = d.get("enemies", [])
	if list is Array:
		for item in list:
			if item is Dictionary:
				var e := EnemyDef.from_json(item)
				if e.id != "":
					enemies[e.id] = e


func _load_classes(path: String) -> void:
	var d := _read_json(path)
	if d.is_empty():
		return
	var list: Variant = d.get("classes", [])
	if list is Array:
		for item in list:
			if item is Dictionary:
				var c := ClassDef.from_json(item)
				if c.id != "":
					classes[c.id] = c


func _load_weapons(path: String) -> void:
	var d := _read_json(path)
	if d.is_empty():
		return
	var list: Variant = d.get("weapons", [])
	if list is Array:
		for item in list:
			if item is Dictionary:
				var w := WeaponDef.from_json(item)
				if w.id != "":
					for problem in w.problems():
						push_error("weapons.json: %s" % problem)
					weapons[w.id] = w


func _load_abilities(path: String) -> void:
	var d := _read_json(path)
	if d.is_empty():
		return
	var list: Variant = d.get("abilities", [])
	if list is Array:
		for item in list:
			if item is Dictionary:
				var a := AbilityDef.from_json(item)
				if a.id != "":
					abilities[a.id] = a


func _load_dungeons(dir_path: String) -> void:
	var da := DirAccess.open(dir_path)
	if da == null:
		return
	da.list_dir_begin()
	var fn := da.get_next()
	while fn != "":
		if not da.current_is_dir() and fn.ends_with(".json"):
			var d := _read_json(dir_path.path_join(fn))
			if not d.is_empty():
				var def := DungeonDef.from_json(d)
				if def.id != "":
					dungeons[def.id] = def
		fn = da.get_next()
	da.list_dir_end()


func _load_wilds(path: String) -> void:
	var d := _read_json(path)
	var rows: Variant = d.get("elites", [])
	if rows is Array:
		for item in rows:
			if item is Dictionary:
				wilds_elites.append((item as Dictionary).duplicate(true))


static func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_warning("DataCatalog: cannot read %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		return parsed
	push_warning("DataCatalog: invalid JSON at %s" % path)
	return {}


func unknown_reference_ids() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	var seen: Dictionary = {}
	var tables: Dictionary = loot.tables if loot != null else {}
	var rows: Dictionary = loot.tier_rows if loot != null else {}
	var ranks: Dictionary = loot.rank_tables if loot != null else {}
	for rank in ranks.keys():
		var tid: String = String(ranks[rank])
		if not tables.has(tid):
			if not seen.has(tid):
				ids.append(tid)
				seen[tid] = true
	for tid in tables.keys():
		var tab: Variant = tables[tid]
		if tab is Dictionary:
			var row: String = String(tab.get("row", ""))
			if row != "" and not rows.has(row):
				if not seen.has(row):
					ids.append(row)
					seen[row] = true
	var loot_weapons: Dictionary = loot.weapons if loot != null else {}
	var weapon_ids: Dictionary = {}
	for cid in loot_weapons.keys():
		var class_key: String = String(cid)
		if not classes.has(class_key):
			if not seen.has(class_key):
				ids.append(class_key)
				seen[class_key] = true
		var w: Variant = loot_weapons[cid]
		if w is Dictionary:
			var wid: String = String(w.get("id", ""))
			if wid != "":
				weapon_ids[wid] = true
	if loot != null:
		for cid in loot.class_order:
			var class_key: String = String(cid)
			if class_key != "" and not classes.has(class_key) and not seen.has(class_key):
				ids.append(class_key)
				seen[class_key] = true
	for cid in classes.keys():
		var def: ClassDef = classes[cid] as ClassDef
		if def == null:
			continue
		if def.weapon_id != "" and not weapon_ids.has(def.weapon_id):
			if not seen.has(def.weapon_id):
				ids.append(def.weapon_id)
				seen[def.weapon_id] = true
		if def.ability_id != "" and not abilities.has(def.ability_id):
			if not seen.has(def.ability_id):
				ids.append(def.ability_id)
				seen[def.ability_id] = true
	for eid in enemies.keys():
		var edef: EnemyDef = enemies[eid] as EnemyDef
		if edef == null:
			continue
		if edef.pattern_id != "" and not patterns.has(edef.pattern_id):
			if not seen.has(edef.pattern_id):
				ids.append(edef.pattern_id)
				seen[edef.pattern_id] = true
		for ref in edef.pattern_ids():
			if ref.begins_with("summon:"):
				var sid: String = ref.substr(7)
				if sid != "" and not enemies.has(sid) and not seen.has(sid):
					ids.append(sid)
					seen[sid] = true
			elif ref != "" and not patterns.has(ref) and not seen.has(ref):
				ids.append(ref)
				seen[ref] = true
		for mid in edef.missing_pack_ids():
			if not seen.has(mid):
				ids.append(mid)
				seen[mid] = true
	for pid in patterns.keys():
		var pdef: PatternDef = patterns[pid] as PatternDef
		if pdef == null:
			continue
		for mid in pdef.missing_pack_ids():
			if not seen.has(mid):
				ids.append(mid)
				seen[mid] = true
	for aid in abilities.keys():
		var adef: AbilityDef = abilities[aid] as AbilityDef
		if adef == null:
			continue
		for mid in adef.missing_effect_ids():
			if not seen.has(mid):
				ids.append(mid)
				seen[mid] = true
	if scaling != null:
		for mid in scaling.missing_pack_ids():
			if not seen.has(mid):
				ids.append(mid)
				seen[mid] = true
	for row in wilds_elites:
		if not (row is Dictionary):
			continue
		# Elite rows whose enemy has no row yet belong to other claims and spawn nothing.
		var did: String = String(row.get("found_portal_dungeon", ""))
		if did != "" and not dungeons.has(did) and not seen.has(did):
			ids.append(did)
			seen[did] = true
	if loot != null:
		for mid in loot.invalid_tier_row_ids():
			if not seen.has(mid):
				ids.append(mid)
				seen[mid] = true
	if gear_tiers != null:
		for mid in gear_tiers.missing_pack_ids():
			if not seen.has(mid):
				ids.append(mid)
				seen[mid] = true
	for did in dungeons.keys():
		var ddef: DungeonDef = dungeons[did] as DungeonDef
		if ddef == null:
			continue
		for mid in ddef.missing_pack_ids():
			if not seen.has(mid):
				ids.append(mid)
				seen[mid] = true
		for room in ddef.rooms:
			var spawns: Variant = room.get("spawns", [])
			if not (spawns is Array):
				continue
			for spawn in spawns:
				if not (spawn is Dictionary):
					continue
				var eid: String = String(spawn.get("enemy_id", ""))
				if eid != "" and not enemies.has(eid) and not seen.has(eid):
					ids.append(eid)
					seen[eid] = true
	return ids


func _check_g100_parity() -> void:
	# gear-tiers.md §8.1: g100 must equal 100 × scaling.json g_intercept / g_per_tier.
	if gear_tiers == null or scaling == null:
		return
	if not gear_tiers._present.has("g100.intercept") or not gear_tiers._present.has("g100.per_tier"):
		return
	if gear_tiers.g100_intercept != scaling.g100_intercept:
		report_unknown_id("gear_tiers.g100.intercept")
	if gear_tiers.g100_per_tier != scaling.g100_per_tier:
		report_unknown_id("gear_tiers.g100.per_tier")


func report_unknown_ids() -> void:
	for id in unknown_reference_ids():
		report_unknown_id(id)


static func report_unknown_id(id: String) -> void:
	push_error("DataCatalog: unknown id %s" % id)


## A phase-loop pattern must not also set interval_ticks (the loop's
## every_ticks is the cadence). Burst.interval_ticks is the gap between
## repeats, not a loop period, and is allowed.
func _warn_loop_interval_conflicts() -> void:
	var logged: Dictionary = {}
	for eid in enemies:
		var e: EnemyDef = enemies[eid] as EnemyDef
		if e == null:
			continue
		for phase in e.phases:
			var loops: Variant = phase.get("loops", [])
			if not (loops is Array):
				continue
			for loop in loops:
				if not (loop is Dictionary) or not loop.has("every_ticks"):
					continue
				var pid: String = String(loop.get("pattern", ""))
				if pid == "" or logged.has(pid):
					continue
				var def: PatternDef = pattern(pid)
				if def == null or def.type == "burst":
					continue
				if def._present.has("interval_ticks") and def.interval_ticks > 0:
					logged[pid] = true
					push_error("DataCatalog: %s.interval_ticks conflicts with a phase loop every_ticks" % pid)
