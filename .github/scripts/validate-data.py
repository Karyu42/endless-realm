#!/usr/bin/env python3
"""Validate the shared game-data pack under data/.

1. Every data/**/*.json file must parse as JSON.
2. Every schema in data/schema/ must be a valid JSON Schema (metaschema check).
3. Schema lookup per data file, first match wins:
     data/schema/<file stem>.schema.json        (e.g. data/xp_curve.json)
     data/schema/<parent dir name>.schema.json  (e.g. data/patterns/spiral.json -> patterns.schema.json)
4. Every schema must be used by at least one data file, and every data file outside
   data/schema/ must have a schema (no unvalidated data).

Requires check-jsonschema on PATH.
"""
import json
import pathlib
import subprocess
import sys

root = pathlib.Path("data")
schema_dir = root / "schema"
errors = 0

def err(msg):
    global errors
    errors += 1
    print(f"::error::{msg}")

json_files = sorted(p for p in root.rglob("*.json") if p.is_file())
for p in json_files:
    try:
        json.loads(p.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001
        err(f"{p}: invalid JSON: {exc}")

schemas = sorted(schema_dir.glob("*.schema.json"))
if not schemas:
    err(f"{schema_dir}/ exists but contains no *.schema.json files")

if schemas:
    r = subprocess.run(["check-jsonschema", "--check-metaschema", *map(str, schemas)])
    if r.returncode != 0:
        err("one or more schemas failed the JSON Schema metaschema check")

data_files = [p for p in json_files if schema_dir not in p.parents]
by_schema = {}
for p in data_files:
    candidates = [schema_dir / f"{p.stem}.schema.json", schema_dir / f"{p.parent.name}.schema.json"]
    s = next((c for c in candidates if c.exists()), None)
    if s is not None:
        by_schema.setdefault(s, []).append(p)
    else:
        err(f"{p}: no matching schema (looked for {', '.join(map(str, candidates))})")

for s in schemas:
    if s not in by_schema:
        print(f"::warning::{s}: no data file uses this schema yet")

for s, files in sorted(by_schema.items()):
    r = subprocess.run(["check-jsonschema", "--schemafile", str(s), *map(str, files)])
    if r.returncode != 0:
        err(f"data files failed validation against {s}")

# --- content-v0.1 §5: pattern references and damage_key ---
enemies_path = root / "enemies.json"
patterns_path = root / "patterns.json"
if enemies_path.exists() and patterns_path.exists():
    enemies_doc = json.loads(enemies_path.read_text(encoding="utf-8"))
    patterns_doc = json.loads(patterns_path.read_text(encoding="utf-8"))
    pattern_ids = {
        str(p.get("id"))
        for p in patterns_doc.get("patterns", [])
        if isinstance(p, dict) and p.get("id")
    }
    patterns_by_id = {
        str(p.get("id")): p
        for p in patterns_doc.get("patterns", [])
        if isinstance(p, dict) and p.get("id")
    }

    def pattern_refs(obj, acc, path=""):
        if isinstance(obj, dict):
            fire = obj.get("fire")
            if isinstance(fire, str) and fire:
                acc.append((f"{path}.fire" if path else "fire", fire))
            for key in ("pattern", "pattern_id", "alt_pattern", "on_death_pattern"):
                val = obj.get(key)
                if isinstance(val, str) and val:
                    acc.append((f"{path}.{key}" if path else key, val))
            child = obj.get("child")
            if isinstance(child, str) and child:
                acc.append((f"{path}.child" if path else "child", child))
            for k, v in obj.items():
                if k in ("pattern", "pattern_id", "alt_pattern", "on_death_pattern", "fire", "child") and isinstance(v, str):
                    continue
                pattern_refs(v, acc, f"{path}.{k}" if path else k)
        elif isinstance(obj, list):
            for i, v in enumerate(obj):
                pattern_refs(v, acc, f"{path}[{i}]")

    for i, enemy in enumerate(enemies_doc.get("enemies", [])):
        if not isinstance(enemy, dict):
            continue
        eid = str(enemy.get("id", f"enemies[{i}]"))
        refs = []
        pattern_refs(enemy, refs, eid)
        damage = {}
        base = enemy.get("base", {})
        if isinstance(base, dict) and isinstance(base.get("damage"), dict):
            damage = {str(k): v for k, v in base["damage"].items()}
        used_keys = set()
        for loc, pid in refs:
            if pid not in pattern_ids:
                err(f"{loc}: pattern reference {pid!r} is not in patterns.json")
                continue
            def damage_keys(pat: dict) -> list:
                keys = []
                key = str(pat.get("damage_key") or "")
                if key:
                    keys.append(key)
                child = pat.get("child")
                if isinstance(child, dict):
                    keys.extend(damage_keys(child))
                return keys

            for key in damage_keys(patterns_by_id[pid]):
                used_keys.add(key)
                if key not in damage:
                    err(
                        f"{eid}: pattern {pid!r} damage_key {key!r} is missing from base.damage"
                    )
        for key in sorted(damage):
            if key not in used_keys:
                print(f"::warning::{eid}: unused damage_key {key!r} in base.damage")

# --- content-v0.1 §5: loot weight sums ---
loot_path = root / "loot.json"
if loot_path.exists():
    loot = json.loads(loot_path.read_text(encoding="utf-8"))

    def sum_ok(name, values, expect=100):
        total = sum(int(v) for v in values)
        if total != expect:
            err(f"{name} weights sum to {total}, expected {expect}")

    for row_name, row in (loot.get("tier_rows") or {}).items():
        if isinstance(row, list):
            sum_ok(f"loot.json tier_rows.{row_name}", [e.get("w", 0) for e in row if isinstance(e, dict)])
    sw = loot.get("slot_weights") or {}
    if sw:
        sum_ok("loot.json slot_weights", [sw.get("weapon", 0), sw.get("armor", 0), sw.get("charm", 0)])
    ww = loot.get("weapon_class_weights") or {}
    if ww:
        # own + (N − 1) × other_each = 100, with N from class_order, else classes.json.
        order = loot.get("class_order") or []
        n = len(order) if isinstance(order, list) else 0
        if n == 0:
            classes_for_n = root / "classes.json"
            if classes_for_n.exists():
                classes_doc = json.loads(classes_for_n.read_text(encoding="utf-8"))
                n = sum(
                    1
                    for c in (classes_doc.get("classes") or [])
                    if isinstance(c, dict) and c.get("id")
                )
        if n <= 0:
            err("loot.json weapon_class_weights need a class count (class_order or classes.json)")
        else:
            total = int(ww.get("own", 0)) + (n - 1) * int(ww.get("other_each", 0))
            if total != 100:
                err(
                    f"loot.json weapon_class_weights own + (N-1)×other_each = {total}, "
                    f"expected 100 (N={n})"
                )
    lines = loot.get("charm_lines") or []
    if lines:
        sum_ok("loot.json charm_lines", [e.get("w", 0) for e in lines if isinstance(e, dict)])

# --- loot / class id cross-references ---
classes_path = root / "classes.json"
loot_path = root / "loot.json"
if loot_path.exists():
    loot = json.loads(loot_path.read_text(encoding="utf-8"))
    tables = loot.get("tables") or {}
    tier_rows = loot.get("tier_rows") or {}
    for rank, tid in (loot.get("rank_tables") or {}).items():
        if tid not in tables:
            err(f"loot.json rank_tables.{rank}: unknown id {tid!r} (not in tables)")
    for tid, tab in tables.items():
        if isinstance(tab, dict):
            row = tab.get("row")
            if row not in tier_rows:
                err(f"loot.json tables.{tid}.row: unknown id {row!r} (not in tier_rows)")
    class_ids = set()
    if classes_path.exists():
        classes_doc = json.loads(classes_path.read_text(encoding="utf-8"))
        for c in classes_doc.get("classes") or []:
            if isinstance(c, dict) and c.get("id"):
                class_ids.add(str(c["id"]))
    weapons = loot.get("weapons") or {}
    weapon_ids = set()
    for cid, w in weapons.items():
        if class_ids and cid not in class_ids:
            err(f"loot.json weapons.{cid}: unknown id {cid!r} (not in classes.json)")
        if isinstance(w, dict) and w.get("id"):
            weapon_ids.add(str(w["id"]))
    for cid in loot.get("class_order") or []:
        if class_ids and cid not in class_ids:
            err(f"loot.json class_order: unknown id {cid!r} (not in classes.json)")
    if classes_path.exists():
        for c in classes_doc.get("classes") or []:
            if not isinstance(c, dict):
                continue
            wid = c.get("weapon_id")
            if wid and wid not in weapon_ids:
                err(
                    f"classes.json {c.get('id')}.weapon_id: unknown id {wid!r} "
                    f"(not in loot.json weapons.*.id)"
                )

# Timer patterns: interval_ticks must match the enemy's fire_interval_ticks.
if enemies_path.exists() and patterns_path.exists():
    for i, enemy in enumerate(enemies_doc.get("enemies") or []):
        if not isinstance(enemy, dict):
            continue
        ai = enemy.get("ai") or {}
        pid = ai.get("pattern")
        if not pid or pid not in patterns_by_id:
            continue
        pat = patterns_by_id[pid]
        if pat.get("trigger") != "timer":
            continue
        if "interval_ticks" in pat and "fire_interval_ticks" in ai:
            if int(pat["interval_ticks"]) != int(ai["fire_interval_ticks"]):
                err(
                    f"enemies.json {enemy.get('id', i)}: fire_interval_ticks "
                    f"{ai['fire_interval_ticks']} != {pid}.interval_ticks {pat['interval_ticks']}"
                )

# Negative checks: packed Driftcap / spore_ring effect fields are required.
_DRIFTCAP_REQUIRED = {
    "spore_ring": ("count", "aim", "angle_offset_cycle_deg", "interval_ticks"),
    "driftcap_spore.ai": ("type", "pattern", "fire_interval_ticks"),
}


def _schema_rejects_missing(schema_path, pack_path, kind, key, field, drop):
    import tempfile

    doc = json.loads(pack_path.read_text(encoding="utf-8"))
    found = False
    for item in doc.get(kind) or []:
        if not isinstance(item, dict) or item.get("id") != key:
            continue
        found = True
        drop(item)
        break
    if not found:
        err(f"{pack_path.name}: missing packed {key!r}")
        return
    with tempfile.TemporaryDirectory() as tmp:
        path = pathlib.Path(tmp) / pack_path.name
        path.write_text(json.dumps(doc), encoding="utf-8")
        r = subprocess.run(
            ["check-jsonschema", "--schemafile", str(schema_path), str(path)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        if r.returncode == 0:
            err(f"{schema_path.name}: missing {key}.{field} should fail validation")


if (schema_dir / "patterns.schema.json").exists() and patterns_path.exists():
    for field in _DRIFTCAP_REQUIRED["spore_ring"]:
        _schema_rejects_missing(
            schema_dir / "patterns.schema.json",
            patterns_path,
            "patterns",
            "spore_ring",
            field,
            lambda item, f=field: item.pop(f, None),
        )

if (schema_dir / "enemies.schema.json").exists() and enemies_path.exists():
    for field in _DRIFTCAP_REQUIRED["driftcap_spore.ai"]:
        def _drop(item, f=field):
            if isinstance(item.get("ai"), dict):
                item["ai"].pop(f, None)
        _schema_rejects_missing(
            schema_dir / "enemies.schema.json",
            enemies_path,
            "enemies",
            "driftcap_spore",
            f"ai.{field}",
            _drop,
        )
if "class_ids" not in globals():
    class_ids = set()
    classes_doc = {"classes": []}

abilities_path = root / "abilities.json"
ability_ids = set()
if abilities_path.exists():
    abilities_doc = json.loads(abilities_path.read_text(encoding="utf-8"))
    for a in abilities_doc.get("abilities") or []:
        if not isinstance(a, dict):
            continue
        aid = a.get("id")
        if aid:
            if aid in ability_ids:
                err(f"abilities.json: duplicate id {aid!r}")
            ability_ids.add(str(aid))
        cid = a.get("class_id")
        if cid and class_ids and cid not in class_ids:
            err(f"abilities.json {aid}: unknown class_id {cid!r} (not in classes.json)")
if class_ids:
    # classes_doc is set when classes.json exists in the loot block above.
    for c in classes_doc.get("classes") or []:
        if not isinstance(c, dict):
            continue
        aid = c.get("ability_id")
        if aid and aid not in ability_ids:
            err(
                f"classes.json {c.get('id')}.ability_id: unknown id {aid!r} "
                f"(not in abilities.json)"
            )

# Negative checks: each v0.1 ability must fail validation if an effect field is missing.
_ABILITY_REQUIRED = {
    "thorn_ward": ("duration_ticks", "damage_taken_mult"),
    "kindle_pulse": ("cast_lock_ticks", "heal_radius_tiles", "heal_max_hp_frac"),
    "slipstep": ("blink_tiles", "invuln_ticks"),
    "hush_ring": ("bullet_clear_radius_tiles",),
    "slagpool": (
        "pool_range_tiles", "pool_radius_tiles", "duration_ticks", "slow_mult_normal", "slow_mult_elite",
    ),
}


def _ability_schema_rejects_missing_fields():
    schema = schema_dir / "abilities.schema.json"
    pack = root / "abilities.json"
    if not schema.exists() or not pack.exists():
        return
    import copy
    import tempfile

    doc = json.loads(pack.read_text(encoding="utf-8"))
    found = {a.get("id") for a in doc.get("abilities") or [] if isinstance(a, dict)}
    for aid, fields in _ABILITY_REQUIRED.items():
        if aid not in found:
            err(f"abilities.json: missing packed ability {aid!r}")
            continue
        for field in fields:
            trial = copy.deepcopy(doc)
            for a in trial.get("abilities") or []:
                if isinstance(a, dict) and a.get("id") == aid:
                    a.pop(field, None)
                    break
            with tempfile.TemporaryDirectory() as tmp:
                path = pathlib.Path(tmp) / "abilities.json"
                path.write_text(json.dumps(trial), encoding="utf-8")
                r = subprocess.run(
                    ["check-jsonschema", "--schemafile", str(schema), str(path)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
                if r.returncode == 0:
                    err(
                        f"abilities.schema.json: missing {aid}.{field} should fail validation"
                    )


_ability_schema_rejects_missing_fields()

# Dungeon spawn enemy ids must exist in enemies.json.
enemy_ids = set()
if enemies_path.exists():
    if "enemies_doc" not in globals():
        enemies_doc = json.loads(enemies_path.read_text(encoding="utf-8"))
    enemy_ids = {
        str(e.get("id"))
        for e in enemies_doc.get("enemies") or []
        if isinstance(e, dict) and e.get("id")
    }
dungeons_dir = root / "dungeons"


def check_summon_refs(enemies, known_ids, where="enemies.json"):
    """Messages for sequence `summon` steps whose `enemy` is not an enemies.json id."""
    msgs = []
    for e in enemies or []:
        if not isinstance(e, dict):
            continue
        ai = e.get("ai") if isinstance(e.get("ai"), dict) else {}
        for i, step in enumerate(ai.get("steps") or []):
            if isinstance(step, dict) and step.get("action") == "summon":
                sid = step.get("enemy")
                if sid not in known_ids:
                    msgs.append(f"{where}: {e.get('id')}.ai.steps[{i}] summons unknown enemy {sid!r}")
    return msgs


if enemies_path.exists():
    for m in check_summon_refs(enemies_doc.get("enemies"), enemy_ids):
        err(m)
    if check_summon_refs([{"id": "x", "ai": {"steps": [{"action": "summon", "enemy": "zz"}]}}], enemy_ids) == []:
        err("check_summon_refs accepted an unknown summon enemy id")

# --- dungeon-2 SE-6: pattern types, found-portal dungeon, dungeon file ids ---
# The pattern type table: content-v0.1 §5 plus the additions in dungeon-2 §3.
# `patterns.schema.json` still decides which of these a file may use today.
PATTERN_TYPES = frozenset({
    "fan", "ring", "spiral", "burst", "line_drop", "hazard",
    "beam", "echo", "wall", "tether",
})


# Fields each pattern type may carry. Shared schema properties would otherwise let a ring carry
# spiral fields, which the sim ignores. A type with no entry here (the dungeon-2 additions) is not
# field-checked until its schema entries land with the gameplay claim.
_PATTERN_BASE_FIELDS = frozenset({"id", "type", "trigger"})
_PATTERN_SHOT_FIELDS = frozenset({"aim", "damage_key", "range", "size", "speed", "start_angle_deg"})
PATTERN_TYPE_FIELDS = {
    "fan": _PATTERN_BASE_FIELDS | _PATTERN_SHOT_FIELDS | {"count", "spread_deg"},
    "ring": _PATTERN_BASE_FIELDS | _PATTERN_SHOT_FIELDS | {
        "count", "interval_ticks", "rotate_per_fire_deg", "angle_offset_cycle_deg", "skip",
    },
    "spiral": _PATTERN_BASE_FIELDS | _PATTERN_SHOT_FIELDS | {
        "arms", "duration_ticks", "emit_interval_ticks", "rotate_per_emit_deg",
    },
    "burst": _PATTERN_BASE_FIELDS | {
        "child", "interval_ticks", "repeats", "reaim", "angle_offset_per_repeat_deg",
    },
    "line_drop": _PATTERN_BASE_FIELDS | _PATTERN_SHOT_FIELDS | {
        "angles_rel_heading_deg", "emit_interval_ticks", "emits",
    },
    "hazard": _PATTERN_BASE_FIELDS | {
        "damage_key", "duration_ticks", "max_targets", "placement", "radius", "shape",
        "slow_pct", "telegraph_ticks", "tick_interval_ticks",
        "grid", "cell_size", "cells_per_wave", "exclude_cells", "max_edge_cells",
        "no_repeat_prev",
    },
    "tether": _PATTERN_BASE_FIELDS | {
        "damage_key", "duration_ticks", "max_length", "min_living", "pairs",
        "tick_interval_ticks",
    },
}


def check_pattern_types(patterns, where="patterns.json"):
    """Messages for every pattern (and nested child) with an unknown type or a field its type does not use."""
    msgs = []

    def walk(item, loc):
        if not isinstance(item, dict):
            return
        t = item.get("type")
        if t is not None and t not in PATTERN_TYPES:
            msgs.append(f"{loc}: pattern type {t!r} is not one of {sorted(PATTERN_TYPES)}")
        allowed = PATTERN_TYPE_FIELDS.get(t) if isinstance(t, str) else None
        if allowed is not None:
            for field in sorted(set(item) - allowed):
                msgs.append(f"{loc}: field {field!r} is not used by pattern type {t!r}")
        child = item.get("child")
        if isinstance(child, dict):
            walk(child, f"{loc}.child")

    for i, pat in enumerate(patterns or []):
        pid = pat.get("id", f"[{i}]") if isinstance(pat, dict) else f"[{i}]"
        walk(pat, f"{where}: {pid}")
    return msgs


def check_found_portal_dungeons(tables, dungeon_ids, where="loot.json"):
    """Messages for portal loot rows: found_portal_dungeon is required and must name a dungeon file."""
    msgs = []
    for name, row in sorted((tables or {}).items()):
        if not isinstance(row, dict):
            continue
        if "found_portal_chance" in row and "found_portal_dungeon" not in row:
            msgs.append(
                f"{where}: tables.{name} has found_portal_chance but no found_portal_dungeon"
            )
        if "found_portal_dungeon" not in row:
            continue
        did = row["found_portal_dungeon"]
        if not isinstance(did, str) or did not in dungeon_ids:
            msgs.append(
                f"{where}: tables.{name}.found_portal_dungeon {did!r} does not name a file in data/dungeons/"
            )
    return msgs


def check_dungeon_doc(doc, stem, enemy_ids):
    """Messages for one dungeon file: its id must match the file name and every spawn must resolve."""
    msgs = []
    if doc.get("id") != stem:
        msgs.append(f"dungeons/{stem}.json: id {doc.get('id')!r} must equal the file name {stem!r}")
    for i, room in enumerate(doc.get("rooms") or []):
        if not isinstance(room, dict):
            continue
        rid = room.get("id", f"[{i}]")
        for j, spawn in enumerate(room.get("spawns") or []):
            eid = spawn.get("enemy_id") if isinstance(spawn, dict) else None
            if not isinstance(eid, str) or not eid:
                msgs.append(f"dungeons/{stem}.json: room {rid!r} spawn [{j}] has no enemy_id")
            elif eid not in enemy_ids:
                msgs.append(
                    f"dungeons/{stem}.json: room {rid!r} spawn enemy_id {eid!r} is not in enemies.json"
                )
    return msgs


# --- overworld.md §6/§7 (G-OW2): wilds.json ---
# overworld.md lists these enemies in wilds.json before their rows exist in enemies.json. Each is
# waiting on the claim named here. An id in this set may be unresolved; any other roster or elite
# id must resolve (§7 test 5). Remove an id once its row lands: it then resolves like the rest.
# (Empty now: the dungeon-2 GE-6 rows landed with #155.)
WILDS_ENEMY_IDS_PENDING = frozenset()


def wilds_ring_level(r):
    """content §2.1: e(r) = clamp(20 - floor(r / 6), 1, 20)."""
    return max(1, min(20, 20 - int(r // 6)))


def check_wilds_doc(doc, enemy_ranks, pending=frozenset(), dungeon_ids=None, where="wilds.json"):
    """Messages for wilds.json: ring geometry, roster weights, enemy ids, elite lairs, and found portals."""
    msgs = []
    reach = doc.get("reach") or {}
    radius = float(reach.get("radius", 0.0))
    gate = reach.get("gate") or {}
    gx, gy = float(gate.get("x", 0.0)), float(gate.get("y", 0.0))
    free = float(gate.get("spawn_free_radius", 0.0))
    arrival = gate.get("arrival") or [0.0, 0.0]
    if len(arrival) == 2 and (arrival[0] ** 2 + arrival[1] ** 2) ** 0.5 >= radius:
        msgs.append(f"{where}: reach.gate.arrival {arrival} is not inside the Reach (radius {radius})")
    scale = reach.get("population_scale") or []
    for i, row in enumerate(scale):
        want_first = i == 0
        if want_first and row.get("from_players") != 0:
            msgs.append(f"{where}: reach.population_scale[0].from_players must be 0")
        if i > 0 and (
            row.get("from_players", 0) <= scale[i - 1].get("from_players", 0)
            or row.get("mult", 0) <= scale[i - 1].get("mult", 0)
        ):
            msgs.append(f"{where}: reach.population_scale[{i}] must rise in from_players and mult")

    def resolves(eid):
        return eid in enemy_ranks or eid in pending

    biomes = doc.get("biomes") or []
    biome_ids = [b.get("id") for b in biomes]
    if len(set(biome_ids)) != len(biome_ids):
        dupes = sorted({i for i in biome_ids if biome_ids.count(i) > 1})
        msgs.append(f"{where}: biome id {dupes[0]!r} is listed twice")
    parities = sorted(b.get("reach_parity") for b in biomes)
    if parities != [0, 1]:
        msgs.append(f"{where}: biomes must cover reach_parity 0 and 1 once each, got {parities}")
    shapes = []
    ring_by_number = {}
    for b in biomes:
        bid = b.get("id", "?")
        rings = b.get("rings") or []
        if [r.get("ring") for r in rings] != [1, 2, 3, 4]:
            msgs.append(f"{where}: biome {bid!r} rings must be numbered 1, 2, 3, 4 in order")
        shapes.append([(r.get("r_min"), r.get("r_max"), r.get("population")) for r in rings])
        prev_min = radius
        for r in rings:
            n = r.get("ring")
            ring_by_number.setdefault(n, r)
            if r.get("r_max") != prev_min:
                msgs.append(
                    f"{where}: biome {bid!r} ring {n} r_max {r.get('r_max')} must meet the ring "
                    f"outside it at {prev_min}"
                )
            prev_min = r.get("r_min", 0.0)
            roster = r.get("roster") or []
            total = sum(int(m.get("w", 0)) for m in roster)
            if total != 100:
                msgs.append(f"{where}: biome {bid!r} ring {n} roster weights sum to {total}, expected 100")
            ids = [m.get("enemy_id") for m in roster]
            if len(set(ids)) != len(ids):
                msgs.append(f"{where}: biome {bid!r} ring {n} roster lists an enemy twice")
            for m in roster:
                eid = m.get("enemy_id")
                if not resolves(eid):
                    msgs.append(f"{where}: biome {bid!r} ring {n} enemy_id {eid!r} is not in enemies.json")
                elif eid in enemy_ranks and enemy_ranks[eid] != "normal":
                    msgs.append(
                        f"{where}: biome {bid!r} ring {n} enemy_id {eid!r} is {enemy_ranks[eid]}, "
                        "rosters hold normal enemies (elites use lairs)"
                    )
        if rings and rings[-1].get("r_min") != 0.0:
            msgs.append(f"{where}: biome {bid!r} innermost ring must start at r_min 0")
    if len({json.dumps(x) for x in shapes}) > 1:
        msgs.append(f"{where}: every biome must use the same ring radii and populations")

    seen_elites = set()
    for e in doc.get("elites") or []:
        eid = e.get("enemy_id")
        if eid in seen_elites:
            msgs.append(f"{where}: elite {eid!r} is listed twice")
        seen_elites.add(eid)
        if not resolves(eid):
            msgs.append(f"{where}: elite enemy_id {eid!r} is not in enemies.json")
        elif eid in enemy_ranks and enemy_ranks[eid] != "elite":
            msgs.append(f"{where}: elite enemy_id {eid!r} has rank {enemy_ranks[eid]!r}, expected 'elite'")
        ring = ring_by_number.get(e.get("ring"))
        if ring is None:
            msgs.append(f"{where}: elite {eid!r} names ring {e.get('ring')}, which does not exist")
            continue
        lairs = e.get("lairs") or []
        if int(e.get("alive", 0)) > len(lairs):
            msgs.append(f"{where}: elite {eid!r} has alive {e.get('alive')} but only {len(lairs)} lairs")
        import math
        for i, lair in enumerate(lairs):
            r = float(lair.get("r", 0.0))
            a = math.radians(float(lair.get("angle_deg", 0.0)))
            # Half-open rings; the outermost ring also owns r == radius (content §2.1).
            top_ok = r <= ring["r_max"] if ring["r_max"] == radius else r < ring["r_max"]
            if not (ring["r_min"] <= r and top_ok):
                msgs.append(
                    f"{where}: elite {eid!r} lair [{i}] r {r} is outside ring {e.get('ring')} "
                    f"({ring['r_min']} to {ring['r_max']})"
                )
            x, y = r * math.cos(a), r * math.sin(a)  # angle 0 = +X, clockwise; +Y is down
            if math.hypot(x - gx, y - gy) < free:
                msgs.append(
                    f"{where}: elite {eid!r} lair [{i}] is within {free} tiles of the gate"
                )
        if "found_portal_chance" in e:
            if "found_portal_dungeon" not in e:
                msgs.append(
                    f"{where}: elite {eid!r} has found_portal_chance but no found_portal_dungeon"
                )
            else:
                did = e["found_portal_dungeon"]
                if not isinstance(did, str) or did == "":
                    msgs.append(
                        f"{where}: elite {eid!r} found_portal_dungeon must be a non-empty string"
                    )
                elif dungeon_ids is not None and did not in dungeon_ids:
                    msgs.append(
                        f"{where}: elite {eid!r} found_portal_dungeon {did!r} does not name a file in data/dungeons/"
                    )
    return msgs


def check_wilds_pending(doc, enemy_ranks, pending=None):
    """Messages when a pending id is unused, or already has an enemies.json row."""
    if pending is None:
        pending = WILDS_ENEMY_IDS_PENDING
    msgs = []
    used = {
        m.get("enemy_id")
        for b in doc.get("biomes") or []
        for r in b.get("rings") or []
        for m in r.get("roster") or []
    } | {e.get("enemy_id") for e in doc.get("elites") or []}
    stale = sorted(i for i in pending if i not in used)
    if stale:
        msgs.append(
            f"WILDS_ENEMY_IDS_PENDING lists ids wilds.json does not use: {', '.join(stale)}"
        )
    resolved = sorted(i for i in pending if i in enemy_ranks)
    if resolved:
        msgs.append(
            "WILDS_ENEMY_IDS_PENDING lists ids that already have an enemies.json row: "
            + ", ".join(resolved)
        )
    return msgs


# --- classes-2.md §9 (C2-G1): weapons.json against classes.json and loot.json ---
def check_weapons_doc(weapons_doc, classes_doc, loot_doc, where="weapons.json"):
    """Messages for weapons.json: ids, owning class, and agreement with classes.json and loot.json."""
    msgs = []
    class_weapon = {
        c.get("id"): c.get("weapon_id")
        for c in (classes_doc or {}).get("classes") or []
        if isinstance(c, dict)
    }
    loot_weapons = (loot_doc or {}).get("weapons") or {}
    seen_ids = set()
    seen_classes = set()
    for w in (weapons_doc or {}).get("weapons") or []:
        if not isinstance(w, dict):
            continue
        wid, cid = w.get("id"), w.get("class_id")
        if wid in seen_ids:
            msgs.append(f"{where}: duplicate id {wid!r}")
        seen_ids.add(wid)
        if cid in seen_classes:
            msgs.append(f"{where}: class {cid!r} has more than one weapon row")
        seen_classes.add(cid)
        if cid not in class_weapon:
            msgs.append(f"{where} {wid}: unknown class_id {cid!r} (not in classes.json)")
        elif class_weapon[cid] != wid:
            msgs.append(
                f"{where} {wid}: classes.json gives {cid!r} the weapon {class_weapon[cid]!r}"
            )
        lw = loot_weapons.get(cid)
        if not isinstance(lw, dict):
            msgs.append(f"{where} {wid}: loot.json weapons has no row for class {cid!r}")
            continue
        for field, mine in (("id", wid), ("name", w.get("name")), ("base_damage", w.get("base_damage"))):
            if lw.get(field) != mine:
                msgs.append(
                    f"{where} {wid}: {field} {mine!r} differs from loot.json weapons.{cid}.{field} {lw.get(field)!r}"
                )
    return msgs


_weapons_path = root / "weapons.json"
if _weapons_path.exists() and (root / "classes.json").exists() and (root / "loot.json").exists():
    for _m in check_weapons_doc(
        json.loads(_weapons_path.read_text(encoding="utf-8")),
        json.loads((root / "classes.json").read_text(encoding="utf-8")),
        json.loads((root / "loot.json").read_text(encoding="utf-8")),
    ):
        err(_m)
_W_CLASSES = {"classes": [{"id": "c", "weapon_id": "w"}]}
_W_LOOT = {"weapons": {"c": {"id": "w", "name": "W", "base_damage": 5}}}
_W_ROW = {"id": "w", "name": "W", "class_id": "c", "base_damage": 5}
if check_weapons_doc({"weapons": [_W_ROW]}, _W_CLASSES, _W_LOOT) != []:
    err("check_weapons_doc rejected a consistent weapon row")
if not any("unknown class_id" in m for m in check_weapons_doc({"weapons": [{**_W_ROW, "class_id": "z"}]}, _W_CLASSES, _W_LOOT)):
    err("check_weapons_doc accepted an unknown class_id")
if not any("base_damage" in m for m in check_weapons_doc({"weapons": [{**_W_ROW, "base_damage": 6}]}, _W_CLASSES, _W_LOOT)):
    err("check_weapons_doc accepted a base_damage that differs from loot.json")
if not any("classes.json gives" in m for m in check_weapons_doc({"weapons": [{**_W_ROW, "id": "x"}]}, _W_CLASSES, _W_LOOT)):
    err("check_weapons_doc accepted a weapon the class does not use")
if not any("duplicate id" in m for m in check_weapons_doc({"weapons": [_W_ROW, _W_ROW]}, _W_CLASSES, _W_LOOT)):
    err("check_weapons_doc accepted a duplicate weapon id")
if not any("no row for class" in m for m in check_weapons_doc({"weapons": [_W_ROW]}, _W_CLASSES, {"weapons": {}})):
    err("check_weapons_doc accepted a class with no loot.json weapon")


def _rect_contains(rect, x, y):
    """Half-open AABB test, matching DungeonDef.room_contains."""
    if not isinstance(rect, dict):
        return False
    origin = rect.get("origin") or []
    size = rect.get("size") or []
    if not (isinstance(origin, list) and isinstance(size, list)):
        return False
    if len(origin) < 2 or len(size) < 2:
        return False
    try:
        ox, oy = float(origin[0]), float(origin[1])
        w, h = float(size[0]), float(size[1])
    except (TypeError, ValueError):
        return False
    return ox <= x < ox + w and oy <= y < oy + h


def dungeon_is_walkable(doc, x, y):
    """True when (x, y) is in a room or corridor and not in a pillar."""
    for room in doc.get("rooms") or []:
        if not isinstance(room, dict):
            continue
        for pillar in room.get("pillars") or []:
            if isinstance(pillar, dict) and _rect_contains(pillar, x, y):
                return False
    for area in list(doc.get("rooms") or []) + list(doc.get("corridors") or []):
        if isinstance(area, dict) and _rect_contains(area, x, y):
            return True
    return False


def dungeon_bounds_contains(doc, x, y):
    xs = []
    ys = []
    for area in list(doc.get("rooms") or []) + list(doc.get("corridors") or []):
        if not isinstance(area, dict):
            continue
        origin = area.get("origin") or []
        size = area.get("size") or []
        if not (isinstance(origin, list) and isinstance(size, list)):
            continue
        if len(origin) < 2 or len(size) < 2:
            continue
        try:
            ox, oy = float(origin[0]), float(origin[1])
            w, h = float(size[0]), float(size[1])
        except (TypeError, ValueError):
            continue
        xs.extend([ox, ox + w])
        ys.extend([oy, oy + h])
    if not xs:
        return False
    return min(xs) <= x <= max(xs) and min(ys) <= y <= max(ys)


def check_sealed_relocate(doc, stem):
    """Messages when a sealed_relocate point is unwalkable, out of bounds, or inside the sealed room."""
    msgs = []
    for room in doc.get("rooms") or []:
        if not isinstance(room, dict) or "sealed_relocate" not in room:
            continue
        raw = room.get("sealed_relocate")
        rid = room.get("id", "?")
        loc = f"dungeons/{stem}.json: room {rid!r} sealed_relocate"
        if not (isinstance(raw, list) and len(raw) >= 2):
            msgs.append(f"{loc} must be a pair of numbers")
            continue
        try:
            x, y = float(raw[0]), float(raw[1])
        except (TypeError, ValueError):
            msgs.append(f"{loc} must be a pair of numbers")
            continue
        if not dungeon_bounds_contains(doc, x, y):
            msgs.append(f"{loc} {x},{y} is outside the dungeon bounds")
            continue
        if _rect_contains(room, x, y):
            msgs.append(f"{loc} {x},{y} must be outside the sealed room")
            continue
        if not dungeon_is_walkable(doc, x, y):
            msgs.append(f"{loc} {x},{y} is not walkable")
    return msgs


if patterns_path.exists():
    for m in check_pattern_types(json.loads(patterns_path.read_text(encoding="utf-8")).get("patterns")):
        err(m)

dungeon_docs = {}
if dungeons_dir.exists():
    for path in sorted(dungeons_dir.glob("*.json")):
        dungeon_docs[path.stem] = json.loads(path.read_text(encoding="utf-8"))
if loot_path.exists():
    for m in check_found_portal_dungeons(
        json.loads(loot_path.read_text(encoding="utf-8")).get("tables"), set(dungeon_docs)
    ):
        err(m)
if enemy_ids:
    for stem, doc in dungeon_docs.items():
        for m in check_dungeon_doc(doc, stem, enemy_ids):
            err(m)
        for m in check_sealed_relocate(doc, stem):
            err(m)

# wilds.json (overworld.md §7 tests 5 and 6).
wilds_path = root / "wilds.json"
if wilds_path.exists() and enemy_ids:
    _ranks = {
        str(e.get("id")): str(e.get("rank", "normal"))
        for e in enemies_doc.get("enemies") or []
        if isinstance(e, dict) and e.get("id")
    }
    _wilds = json.loads(wilds_path.read_text(encoding="utf-8"))
    for m in check_wilds_doc(_wilds, _ranks, WILDS_ENEMY_IDS_PENDING, set(dungeon_docs)):
        err(m)
    _used = {
        m.get("enemy_id")
        for b in _wilds.get("biomes") or []
        for r in b.get("rings") or []
        for m in r.get("roster") or []
    } | {e.get("enemy_id") for e in _wilds.get("elites") or []}
    _waiting = sorted(i for i in _used if i not in _ranks)
    if _waiting:
        print(f"note: wilds.json enemy ids not in enemies.json yet (allowed, pending): {', '.join(_waiting)}")
    for m in check_wilds_pending(_wilds, _ranks, WILDS_ENEMY_IDS_PENDING):
        err(m)

# The checks themselves must flag bad input.
if check_pattern_types([{"id": "x", "type": "swirl"}]) == []:
    err("check_pattern_types accepted an unknown pattern type")
if check_pattern_types([{"id": "x", "type": "echo", "child": {"type": "swirl"}}]) == []:
    err("check_pattern_types accepted an unknown child pattern type")
if check_pattern_types([{"id": "x", "type": "echo", "child": {"type": "fan"}}]) != []:
    err("check_pattern_types rejected a known pattern type")
if check_pattern_types([{"id": "x", "type": "ring", "arms": 3}]) == []:
    err("check_pattern_types accepted a spiral field on a ring")
if check_pattern_types([{"id": "x", "type": "burst", "child": {"type": "fan", "interval_ticks": 4}}]) == []:
    err("check_pattern_types accepted a field its type does not use on a child pattern")
if check_pattern_types([{"id": "x", "type": "beam", "anything": 1}]) != []:
    err("check_pattern_types field-checked a type that has no field table")
if check_found_portal_dungeons({"t": {"found_portal_dungeon": "nowhere"}}, {"a"}) == []:
    err("check_found_portal_dungeons accepted an unknown dungeon")
if check_found_portal_dungeons({"t": {"found_portal_dungeon": "a"}}, {"a"}) != []:
    err("check_found_portal_dungeons rejected a known dungeon")
if check_found_portal_dungeons({"t": {"found_portal_chance": 0.1}}, {"a"}) == []:
    err("check_found_portal_dungeons accepted a portal row with no found_portal_dungeon")
if check_found_portal_dungeons({"t": {"found_portal_chance": 0.1, "found_portal_dungeon": "a"}}, {"a"}) != []:
    err("check_found_portal_dungeons rejected a portal row with a known dungeon")
if check_found_portal_dungeons({"t": {"item_chance": 0.04}}, {"a"}) != []:
    err("check_found_portal_dungeons required found_portal_dungeon on a non-portal row")
_unknown_spawn = check_dungeon_doc(
    {"id": "a", "rooms": [{"id": "drip_hall", "spawns": [{"enemy_id": "zz"}]}]}, "a", {"e"}
)
if len(_unknown_spawn) != 1 or "drip_hall" not in _unknown_spawn[0] or "'zz'" not in _unknown_spawn[0]:
    err("check_dungeon_doc did not report an unknown enemy id once, naming the room")
_no_enemy = check_dungeon_doc(
    {"id": "a", "rooms": [{"id": "drip_hall", "spawns": [{"enemy_id": ""}, {"x": 1}]}]}, "a", {"e"}
)
if len(_no_enemy) != 2 or any("drip_hall" not in m or "no enemy_id" not in m for m in _no_enemy):
    err("check_dungeon_doc did not report an empty or missing enemy_id, naming the room")
if check_dungeon_doc({"id": "a", "rooms": [{"id": "r", "spawns": [{"enemy_id": "e"}]}]}, "a", {"e"}) != []:
    err("check_dungeon_doc rejected a known enemy id")
if check_dungeon_doc({"id": "b", "rooms": []}, "a", {"e"}) == []:
    err("check_dungeon_doc accepted an id that differs from the file name")

def _wilds_ok():
    return json.loads(json.dumps(json.loads((root / "wilds.json").read_text(encoding="utf-8"))))


if wilds_path.exists():
    _r = {"x": "normal"}
    _w = _wilds_ok()
    _elite_ids = {e.get("enemy_id") for e in _wilds_ok()["elites"]}
    _all = {
        str(e.get("id")): str(e.get("rank", "normal"))
        for e in (enemies_doc.get("enemies") if "enemies_doc" in globals() else None) or []
        if isinstance(e, dict) and e.get("id")
    }
    _all.update({i: ("elite" if i in _elite_ids else "normal") for i in WILDS_ENEMY_IDS_PENDING})
    _dungeon_ids = set(dungeon_docs) if "dungeon_docs" in globals() else set()
    if check_wilds_doc(_w, _all, dungeon_ids=_dungeon_ids) != []:
        err("check_wilds_doc rejected the shipped wilds.json with every id known")
    _w = _wilds_ok()
    _w["biomes"][0]["rings"][0]["roster"][0]["w"] = 59
    if not any("sum to 99" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted roster weights that do not sum to 100")
    _w = _wilds_ok()
    _w["biomes"][0]["rings"][0]["roster"][0]["enemy_id"] = "zz"
    if not any("'zz'" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted an unknown roster enemy id")
    _w = _wilds_ok()
    _w["elites"][0]["enemy_id"] = "zz"
    if not any("'zz'" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted an unknown elite enemy id")
    _w = _wilds_ok()
    _w["biomes"][1]["id"] = _w["biomes"][0]["id"]
    if not any("listed twice" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted a duplicate biome id")
    _w = _wilds_ok()
    _w["elites"][0]["lairs"][0]["r"] = 40.0
    if not any("outside ring" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted a lair outside its ring")
    _w = _wilds_ok()
    _w["elites"][0]["ring"] = 1
    _w["elites"][0]["lairs"][0] = {"r": 118.0, "angle_deg": 90}
    if not any("gate" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted a lair next to the gate")
    _w = _wilds_ok()
    _w["biomes"][1]["rings"][1]["r_max"] = 91.0
    if not any("must meet" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted rings that do not meet")
    _w = _wilds_ok()
    if not any("rosters hold normal" in m for m in check_wilds_doc(_w, {**_all, "burrmite": "elite"})):
        err("check_wilds_doc accepted an elite in a roster")
    _w = _wilds_ok()
    if not any("expected 'elite'" in m for m in check_wilds_doc(_w, {**_all, "briarhorn_stag": "normal"})):
        err("check_wilds_doc accepted a non-elite as an elite")
    if not any("not in enemies.json" in m for m in check_wilds_doc(_wilds_ok(), {"burrmite": "normal"})):
        err("check_wilds_doc accepted ids that are neither known nor pending")
    _w = _wilds_ok()
    _w["elites"].append(json.loads(json.dumps(_w["elites"][0])))
    if not any("listed twice" in m for m in check_wilds_doc(_w, _all)):
        err("check_wilds_doc accepted a duplicate elite")
    _w = _wilds_ok()
    _seer = next(e for e in _w["elites"] if e.get("enemy_id") == "glasswater_seer")
    del _seer["found_portal_dungeon"]
    if not any("no found_portal_dungeon" in m for m in check_wilds_doc(_w, _all, dungeon_ids=_dungeon_ids)):
        err("check_wilds_doc accepted a portal-dropping elite with no found_portal_dungeon")
    _w = _wilds_ok()
    _seer = next(e for e in _w["elites"] if e.get("enemy_id") == "glasswater_seer")
    _seer["found_portal_dungeon"] = "nowhere"
    if not any("nowhere" in m for m in check_wilds_doc(_w, _all, dungeon_ids=_dungeon_ids)):
        err("check_wilds_doc accepted a found_portal_dungeon that does not name a dungeon file")
    _real_ranks = {
        str(e.get("id")): str(e.get("rank", "normal"))
        for e in (enemies_doc.get("enemies") if "enemies_doc" in globals() else None) or []
        if isinstance(e, dict) and e.get("id")
    }
    if check_wilds_pending(_wilds_ok(), _real_ranks, WILDS_ENEMY_IDS_PENDING):
        err("check_wilds_pending rejected the shipped pending set")
    # The shipped set may be empty once every row has landed; pin the rule with a roster id instead.
    _left = sorted(i for i in WILDS_ENEMY_IDS_PENDING if i not in _real_ranks)
    _probe = _left[0] if _left else str(_wilds_ok()["biomes"][0]["rings"][0]["roster"][0]["enemy_id"])
    _hit = dict(_real_ranks)
    _hit[_probe] = "normal"
    _pending_msgs = check_wilds_pending(_wilds_ok(), _hit, WILDS_ENEMY_IDS_PENDING | {_probe})
    if not any("already have an enemies.json row" in m and _probe in m for m in _pending_msgs):
        err("check_wilds_pending accepted a pending id that already has a row")


_SEALED_DOC = {
    "id": "a",
    "rooms": [
        {
            "id": "arena",
            "origin": [10.0, 0.0],
            "size": [10.0, 10.0],
            "sealed_relocate": [5.0, 5.0],
        }
    ],
    "corridors": [
        {"origin": [4.0, 4.0], "size": [6.0, 3.0]},
    ],
}
if check_sealed_relocate(
    {**_SEALED_DOC, "rooms": [{**_SEALED_DOC["rooms"][0], "sealed_relocate": [-999, -999]}]},
    "a",
) == []:
    err("check_sealed_relocate accepted a point outside the dungeon bounds")
if check_sealed_relocate(
    {**_SEALED_DOC, "rooms": [{**_SEALED_DOC["rooms"][0], "sealed_relocate": [15.0, 5.0]}]},
    "a",
) == []:
    err("check_sealed_relocate accepted a point inside the sealed room")
if check_sealed_relocate(_SEALED_DOC, "a") != []:
    err("check_sealed_relocate rejected a walkable point outside the sealed room")
if check_sealed_relocate({"id": "a", "rooms": [{"id": "arena", "origin": [0, 0], "size": [10, 10]}]}, "a") != []:
    err("check_sealed_relocate required a sealed_relocate field")

# Negative checks: packed dungeon and practice portal fields are required.
_DUNGEON_REQUIRED = ("id", "name", "base_level", "rooms", "corridors")
_PRACTICE_PORTAL_REQUIRED = ("x", "y", "radius", "m100", "practice_base_level", "placeholder")


def _dungeon_schema_rejects_missing():
    schema = schema_dir / "dungeons.schema.json"
    pack = root / "dungeons" / "hollowmere_vault.json"
    if not schema.exists() or not pack.exists():
        err("dungeons.schema.json or hollowmere_vault.json is missing")
        return
    import copy
    import tempfile

    doc = json.loads(pack.read_text(encoding="utf-8"))
    for field in _DUNGEON_REQUIRED:
        trial = copy.deepcopy(doc)
        trial.pop(field, None)
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "hollowmere_vault.json"
            path.write_text(json.dumps(trial), encoding="utf-8")
            r = subprocess.run(
                ["check-jsonschema", "--schemafile", str(schema), str(path)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if r.returncode == 0:
                err(f"dungeons.schema.json: missing {field} should fail validation")
    for field in _PRACTICE_PORTAL_REQUIRED:
        trial = copy.deepcopy(doc)
        portal = trial.get("practice_yard_portal")
        if isinstance(portal, dict):
            portal.pop(field, None)
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "hollowmere_vault.json"
            path.write_text(json.dumps(trial), encoding="utf-8")
            r = subprocess.run(
                ["check-jsonschema", "--schemafile", str(schema), str(path)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if r.returncode == 0:
                err(
                    f"dungeons.schema.json: missing practice_yard_portal.{field} should fail validation"
                )


_dungeon_schema_rejects_missing()

# --- gear-tiers.md §8: g100 parity, band order, boss_deep weights ---
gear_tiers_path = root / "gear_tiers.json"
scaling_path = root / "scaling.json"
if gear_tiers_path.exists() and scaling_path.exists():
    gear = json.loads(gear_tiers_path.read_text(encoding="utf-8"))
    scaling = json.loads(scaling_path.read_text(encoding="utf-8"))

    def hundredths(x):
        # Positive-side half-up of x * 100, matching SimScaling.round_half_up.
        v = float(x) * 100.0
        if v >= 0.0:
            return int(v + 0.5)
        return int(v - 0.5) if v % 1 == 0.5 else int(round(v))

    g100 = gear.get("g100") or {}
    got_i = int(g100.get("intercept", 0))
    got_p = int(g100.get("per_tier", 0))
    want_i = hundredths(scaling.get("g_intercept", 0))
    want_p = hundredths(scaling.get("g_per_tier", 0))
    if got_i != want_i:
        err(
            f"gear_tiers.json g100.intercept {got_i} != 100 × scaling.json "
            f"g_intercept ({want_i})"
        )
    if got_p != want_p:
        err(
            f"gear_tiers.json g100.per_tier {got_p} != 100 × scaling.json "
            f"g_per_tier ({want_p})"
        )
    bands = ((gear.get("tier_up") or {}).get("bands")) or []
    prev = None
    for i, b in enumerate(bands):
        if not isinstance(b, dict):
            err(f"gear_tiers.json tier_up.bands[{i}] is not an object")
            continue
        ft = int(b.get("from_tier", -1))
        if i == 0 and ft != 0:
            err("gear_tiers.json tier_up.bands[0].from_tier must be 0")
        if prev is not None and ft <= prev:
            err(
                f"gear_tiers.json tier_up.bands[{i}].from_tier {ft} must be "
                f"strictly greater than {prev}"
            )
        prev = ft
        for pct_key in ("dust_pct", "glint_pct"):
            pct = int(b.get(pct_key, 0))
            if pct < 1:
                err(f"gear_tiers.json tier_up.bands[{i}].{pct_key} is {pct}, expected ≥ 1")
    rows = gear.get("tier_rows") or {}
    # T_eff = min(T, T*(E) + 3); a drop row offset above that is not reachable.
    t_eff_above_star = 3
    for row_name, row in rows.items():
        if not isinstance(row, list):
            continue
        total = 0
        for i, entry in enumerate(row):
            if not isinstance(entry, dict):
                continue
            total += int(entry.get("w", 0))
            off = int(entry.get("offset", 0))
            if off > t_eff_above_star:
                err(
                    f"gear_tiers.json tier_rows.{row_name}[{i}].offset {off} "
                    f"is above {t_eff_above_star}"
                )
        if total != 100:
            err(f"gear_tiers.json tier_rows.{row_name} weights sum to {total}, expected 100")
    if "boss_deep" not in rows:
        err("gear_tiers.json tier_rows.boss_deep is missing")

print(f"data-validate: {len(data_files)} data files, {len(schemas)} schemas, {errors} errors")
sys.exit(1 if errors else 0)
