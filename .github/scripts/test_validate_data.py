#!/usr/bin/env python3
"""Checks for validate-data.py rules that the packed pack alone cannot cover."""
from __future__ import annotations

import json
import pathlib
import shutil
import subprocess
import sys
import tempfile

REPO = pathlib.Path(__file__).resolve().parents[2]
VALIDATE = REPO / ".github/scripts/validate-data.py"


def _run_validate(data_root: pathlib.Path) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(VALIDATE)],
        cwd=data_root,
        capture_output=True,
        text=True,
    )


def test_rejects_tier_row_offset_above_three() -> None:
    with tempfile.TemporaryDirectory() as td:
        root = pathlib.Path(td)
        shutil.copytree(REPO / "data", root / "data")
        path = root / "data" / "gear_tiers.json"
        gear = json.loads(path.read_text(encoding="utf-8"))
        # Weight 0 keeps the row sum at 100, so only the offset cap should fail.
        gear["tier_rows"]["boss_deep"].append({"offset": 4, "w": 0})
        path.write_text(json.dumps(gear), encoding="utf-8")
        result = _run_validate(root)
        log = result.stdout + result.stderr
        if result.returncode == 0:
            raise SystemExit(
                "expected data-validate to reject offset 4, but it passed\n" + log
            )
        if "offset 4" not in log and "maximum" not in log.lower() and "offset" not in log:
            raise SystemExit("data-validate failed but did not mention the offset:\n" + log)
        print("test_rejects_tier_row_offset_above_three: ok")


def test_rejects_sealed_relocate_outside_the_dungeon() -> None:
    with tempfile.TemporaryDirectory() as td:
        root = pathlib.Path(td)
        shutil.copytree(REPO / "data", root / "data")
        path = root / "data" / "dungeons" / "hollowmere_vault.json"
        doc = json.loads(path.read_text(encoding="utf-8"))
        found = False
        for room in doc.get("rooms") or []:
            if room.get("id") == "warden_sanctum":
                room["sealed_relocate"] = [-999, -999]
                found = True
        if not found:
            raise SystemExit("warden_sanctum sealed_relocate is missing from the pack")
        path.write_text(json.dumps(doc), encoding="utf-8")
        result = _run_validate(root)
        log = result.stdout + result.stderr
        if result.returncode == 0:
            raise SystemExit(
                "expected data-validate to reject sealed_relocate [-999, -999], but it passed\n" + log
            )
        if "sealed_relocate" not in log:
            raise SystemExit("data-validate failed but did not mention sealed_relocate:\n" + log)
        print("test_rejects_sealed_relocate_outside_the_dungeon: ok")



def _mutate_pack(root: pathlib.Path, extra_class_ids=(), own=None, other_each=None) -> None:
    classes_path = root / "data" / "classes.json"
    abilities_path = root / "data" / "abilities.json"
    loot_path = root / "data" / "loot.json"
    classes = json.loads(classes_path.read_text(encoding="utf-8"))
    abilities = json.loads(abilities_path.read_text(encoding="utf-8"))
    loot = json.loads(loot_path.read_text(encoding="utf-8"))
    for cid in extra_class_ids:
        classes["classes"].append(
            {
                "id": cid,
                "name": cid,
                "base_hp": 100,
                "base_ward": 1,
                "stride": 5.0,
                "tempo": 2.0,
                "focus": 100,
                "focus_regen": 5.0,
                "weapon_id": f"{cid}_weapon",
                "ability_id": f"{cid}_ability",
            }
        )
        abilities["abilities"].append(
            {
                "id": f"{cid}_ability",
                "name": cid,
                "class_id": cid,
                "focus_cost": 10,
                "cooldown_ticks": 10,
            }
        )
        loot.setdefault("weapons", {})[cid] = {
            "id": f"{cid}_weapon",
            "name": cid,
            "base_damage": 1,
        }
        loot.setdefault("class_order", []).append(cid)
    if own is not None or other_each is not None:
        ww = dict(loot.get("weapon_class_weights") or {})
        if own is not None:
            ww["own"] = own
        if other_each is not None:
            ww["other_each"] = other_each
        loot["weapon_class_weights"] = ww
    classes_path.write_text(json.dumps(classes), encoding="utf-8")
    abilities_path.write_text(json.dumps(abilities), encoding="utf-8")
    loot_path.write_text(json.dumps(loot), encoding="utf-8")


def test_weapon_class_weights_pass_on_the_current_pack() -> None:
    result = _run_validate(REPO)
    log = result.stdout + result.stderr
    if result.returncode != 0:
        raise SystemExit("expected the current pack to pass data-validate\n" + log)
    print("test_weapon_class_weights_pass_on_the_current_pack: ok")


def test_weapon_class_weights_pass_for_a_larger_roster() -> None:
    # The shipped pack has five classes; two more make N = 7, and own 70 with
    # other_each 5 gives 70 + 6 x 5 = 100.
    with tempfile.TemporaryDirectory() as td:
        root = pathlib.Path(td)
        shutil.copytree(REPO / "data", root / "data")
        _mutate_pack(root, extra_class_ids=("class_d", "class_e"), own=70, other_each=5)
        result = _run_validate(root)
        log = result.stdout + result.stderr
        if result.returncode != 0:
            raise SystemExit(
                "expected own 70 and other_each 5 to pass with seven classes\n" + log
            )
        print("test_weapon_class_weights_pass_for_a_larger_roster: ok")


def test_weapon_class_weights_reject_when_the_sum_does_not_match_class_count() -> None:
    cases = [
        {
            "name": "68/8 with six classes",
            "extra": ("class_d",),
            "own": 68,
            "other_each": 8,
            "n": 6,
            "total": 108,
        },
        {
            "name": "70/15 with the five-class pack",
            "extra": (),
            "own": 70,
            "other_each": 15,
            "n": 5,
            "total": 130,
        },
    ]
    for case in cases:
        with tempfile.TemporaryDirectory() as td:
            root = pathlib.Path(td)
            shutil.copytree(REPO / "data", root / "data")
            _mutate_pack(
                root,
                extra_class_ids=case["extra"],
                own=case["own"],
                other_each=case["other_each"],
            )
            result = _run_validate(root)
            log = result.stdout + result.stderr
            if result.returncode == 0:
                raise SystemExit(
                    f"expected data-validate to reject {case['name']}, but it passed\n"
                    + log
                )
            if "weapon_class_weights" not in log:
                raise SystemExit(
                    f"data-validate failed for {case['name']} but did not mention "
                    f"weapon_class_weights:\n" + log
                )
            if f"N={case['n']}" not in log:
                raise SystemExit(
                    f"data-validate failed for {case['name']} but did not report N={case['n']}:\n"
                    + log
                )
            if str(case["total"]) not in log:
                raise SystemExit(
                    f"data-validate failed for {case['name']} but did not report "
                    f"total {case['total']}:\n" + log
                )
            print(f"test_weapon_class_weights_reject ({case['name']}): ok")


def _wilds() -> dict:
    return json.loads((REPO / "data" / "wilds.json").read_text(encoding="utf-8"))


def _load_validator():
    """Load check functions from validate-data.py without walking the pack."""
    import ast

    tree = ast.parse(VALIDATE.read_text(encoding="utf-8"), filename=str(VALIDATE))
    body = []
    for node in tree.body:
        if isinstance(node, (ast.Import, ast.ImportFrom, ast.FunctionDef, ast.ClassDef)):
            body.append(node)
        elif isinstance(node, ast.Assign):
            names = [t.id for t in node.targets if isinstance(t, ast.Name)]
            if names and all(n.isupper() or n.startswith("WILDS_") for n in names):
                body.append(node)
    mod = ast.Module(body=body, type_ignores=[])
    ast.fix_missing_locations(mod)
    ns = {"__name__": "validate_data_fns"}
    exec(compile(mod, str(VALIDATE), "exec"), ns)
    return ns


def _enemy_ranks_with_pending(api) -> dict:
    enemies = json.loads((REPO / "data" / "enemies.json").read_text(encoding="utf-8"))
    ranks = {e["id"]: e.get("rank", "normal") for e in enemies.get("enemies") or [] if e.get("id")}
    elite_ids = {e.get("enemy_id") for e in _wilds().get("elites") or []}
    ranks.update({
        i: ("elite" if i in elite_ids else "normal")
        for i in api["WILDS_ENEMY_IDS_PENDING"]
    })
    return ranks


def _wilds_doc_rejects(name: str, mutate, needle: str) -> None:
    api = _load_validator()
    doc = _wilds()
    mutate(doc)
    msgs = api["check_wilds_doc"](doc, _enemy_ranks_with_pending(api), api["WILDS_ENEMY_IDS_PENDING"])
    log = "\n".join(msgs)
    if not any(needle in m for m in msgs):
        raise SystemExit(f"{name}: expected check_wilds_doc to mention {needle!r}, got:\n" + log)
    print(f"{name}: ok")


def _schema_rejects_wilds(name: str, mutate, needle: str) -> None:
    # Pin wilds.schema.json directly. A full data-validate subprocess is unnecessary
    # and is what pushed the CI job over 10 minutes.
    schema = REPO / "data" / "schema" / "wilds.schema.json"
    doc = _wilds()
    mutate(doc)
    with tempfile.TemporaryDirectory() as td:
        path = pathlib.Path(td) / "wilds.json"
        path.write_text(json.dumps(doc), encoding="utf-8")
        result = subprocess.run(
            ["check-jsonschema", "--schemafile", str(schema), str(path)],
            capture_output=True,
            text=True,
        )
    log = result.stdout + result.stderr + "\n" + schema.name
    if result.returncode == 0:
        raise SystemExit(f"{name}: expected {schema.name} to reject it, but it passed")
    if needle not in log:
        raise SystemExit(f"{name}: schema check failed but did not mention {needle!r}:\n" + log)
    print(f"{name}: ok")


def test_wilds_pack_passes() -> None:
    api = _load_validator()
    doc = _wilds()
    ranks = _enemy_ranks_with_pending(api)
    # Pending ids are not in enemies.json; check_wilds_pending uses raw ranks.
    enemies = json.loads((REPO / "data" / "enemies.json").read_text(encoding="utf-8"))
    raw_ranks = {e["id"]: e.get("rank", "normal") for e in enemies.get("enemies") or [] if e.get("id")}
    doc_msgs = api["check_wilds_doc"](doc, ranks, api["WILDS_ENEMY_IDS_PENDING"])
    pending_msgs = api["check_wilds_pending"](doc, raw_ranks, api["WILDS_ENEMY_IDS_PENDING"])
    if doc_msgs or pending_msgs:
        raise SystemExit(
            "the shipped wilds.json should pass the wilds checks:\n"
            + "\n".join(doc_msgs + pending_msgs)
        )
    schema = REPO / "data" / "schema" / "wilds.schema.json"
    result = subprocess.run(
        ["check-jsonschema", "--schemafile", str(schema), str(REPO / "data" / "wilds.json")],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise SystemExit(
            "the shipped wilds.json should pass wilds.schema.json:\n"
            + result.stdout + result.stderr
        )
    print("test_wilds_pack_passes: ok")


def test_wilds_rejects_roster_weights_off_100() -> None:
    def mutate(doc):
        doc["biomes"][1]["rings"][3]["roster"][0]["w"] = 41
    _wilds_doc_rejects("test_wilds_rejects_roster_weights_off_100", mutate, "sum to 101")


def test_wilds_rejects_an_unknown_enemy_id() -> None:
    def mutate(doc):
        doc["biomes"][0]["rings"][1]["roster"][0]["enemy_id"] = "no_such_enemy"
    _wilds_doc_rejects("test_wilds_rejects_an_unknown_enemy_id", mutate, "'no_such_enemy'")


def test_wilds_rejects_an_unknown_elite_id() -> None:
    def mutate(doc):
        doc["elites"][0]["enemy_id"] = "no_such_elite"
    _wilds_doc_rejects("test_wilds_rejects_an_unknown_elite_id", mutate, "'no_such_elite'")


def test_wilds_rejects_a_lair_outside_its_ring() -> None:
    def mutate(doc):
        doc["elites"][1]["lairs"][0]["r"] = 61.0  # Sexton is ring 3 (30 to 60)
    _wilds_doc_rejects("test_wilds_rejects_a_lair_outside_its_ring", mutate, "outside ring 3")


def test_wilds_rejects_a_lair_inside_the_gate_free_zone() -> None:
    def mutate(doc):
        doc["elites"][0]["ring"] = 1
        doc["elites"][0]["lairs"][0] = {"r": 110.0, "angle_deg": 90}  # 10 tiles from the gate
    _wilds_doc_rejects("test_wilds_rejects_a_lair_inside_the_gate_free_zone", mutate, "of the gate")


def test_wilds_rejects_rings_that_leave_a_gap() -> None:
    def mutate(doc):
        doc["biomes"][0]["rings"][2]["r_max"] = 55.0
    _wilds_doc_rejects("test_wilds_rejects_rings_that_leave_a_gap", mutate, "must meet")


def test_wilds_rejects_a_pending_id_that_already_has_an_enemies_row() -> None:
    # A WILDS_ENEMY_IDS_PENDING id must leave the set once its enemies.json row lands.
    api = _load_validator()
    pending = api["WILDS_ENEMY_IDS_PENDING"]
    enemies = json.loads((REPO / "data" / "enemies.json").read_text(encoding="utf-8"))
    have = {e.get("id") for e in enemies.get("enemies") or []}
    leftover = sorted(i for i in pending if i not in have)
    # The shipped set may be empty once every row has landed; pin the rule with a roster id then.
    eid = leftover[0] if leftover else str(_wilds()["biomes"][0]["rings"][0]["roster"][0]["enemy_id"])
    pending = frozenset(pending) | {eid}
    ranks = {e["id"]: e.get("rank", "normal") for e in enemies.get("enemies") or [] if e.get("id")}
    if api["check_wilds_pending"](_wilds(), ranks, api["WILDS_ENEMY_IDS_PENDING"]):
        raise SystemExit("check_wilds_pending rejected the shipped pending set")
    ranks[eid] = "normal"
    msgs = api["check_wilds_pending"](_wilds(), ranks, pending)
    log = "\n".join(msgs)
    if not any("already have an enemies.json row" in m and eid in m for m in msgs):
        raise SystemExit(
            "expected check_wilds_pending to reject a pending id that already has a row:\n" + log
        )
    print("test_wilds_rejects_a_pending_id_that_already_has_an_enemies_row: ok")


def test_wilds_rejects_a_duplicate_biome_id() -> None:
    api = _load_validator()
    doc = _wilds()
    doc["biomes"][1]["id"] = doc["biomes"][0]["id"]
    # Keep reach_parity distinct so only the id clash is under test.
    enemies = json.loads((REPO / "data" / "enemies.json").read_text(encoding="utf-8"))
    ranks = {e["id"]: e.get("rank", "normal") for e in enemies.get("enemies") or [] if e.get("id")}
    ranks.update({i: "normal" for i in api["WILDS_ENEMY_IDS_PENDING"]})
    msgs = api["check_wilds_doc"](doc, ranks, api["WILDS_ENEMY_IDS_PENDING"])
    if not any("listed twice" in m for m in msgs):
        raise SystemExit(
            "test_wilds_rejects_a_duplicate_biome_id: expected check_wilds_doc to reject it:\n"
            + "\n".join(msgs)
        )
    print("test_wilds_rejects_a_duplicate_biome_id: ok")


def test_wilds_schema_rejects_additional_properties() -> None:
    def mutate(doc):
        doc["unexpected_field"] = True
    _schema_rejects_wilds(
        "test_wilds_schema_rejects_additional_properties",
        mutate,
        "Additional properties are not allowed",
    )


def test_wilds_schema_rejects_a_negative_roster_weight() -> None:
    def mutate(doc):
        roster = doc["biomes"][0]["rings"][0]["roster"]
        # Keep the ring sum at 100 so only the schema minimum is under test.
        roster[1]["w"] = int(roster[1]["w"]) + int(roster[0]["w"]) + 1
        roster[0]["w"] = -1
    _schema_rejects_wilds(
        "test_wilds_schema_rejects_a_negative_roster_weight",
        mutate,
        "less than the minimum of 1",
    )


def test_wilds_rejects_a_duplicate_elite() -> None:
    api = _load_validator()
    doc = _wilds()
    doc["elites"].append(json.loads(json.dumps(doc["elites"][0])))
    enemies = json.loads((REPO / "data" / "enemies.json").read_text(encoding="utf-8"))
    ranks = {e["id"]: e.get("rank", "normal") for e in enemies.get("enemies") or [] if e.get("id")}
    ranks.update({i: "normal" for i in api["WILDS_ENEMY_IDS_PENDING"]})
    msgs = api["check_wilds_doc"](doc, ranks, api["WILDS_ENEMY_IDS_PENDING"])
    if not any("listed twice" in m for m in msgs):
        raise SystemExit(
            "test_wilds_rejects_a_duplicate_elite: expected check_wilds_doc to reject it:\n"
            + "\n".join(msgs)
        )
    print("test_wilds_rejects_a_duplicate_elite: ok")


def test_wilds_rejects_a_missing_found_portal_dungeon() -> None:
    api = _load_validator()
    doc = _wilds()
    seer = next(e for e in doc["elites"] if e.get("enemy_id") == "glasswater_seer")
    del seer["found_portal_dungeon"]
    enemies = json.loads((REPO / "data" / "enemies.json").read_text(encoding="utf-8"))
    ranks = {e["id"]: e.get("rank", "normal") for e in enemies.get("enemies") or [] if e.get("id")}
    ranks.update({i: "normal" for i in api["WILDS_ENEMY_IDS_PENDING"]})
    dungeons = {path.stem for path in (REPO / "data" / "dungeons").glob("*.json")}
    msgs = api["check_wilds_doc"](doc, ranks, api["WILDS_ENEMY_IDS_PENDING"], dungeons)
    if not any("no found_portal_dungeon" in m for m in msgs):
        raise SystemExit(
            "test_wilds_rejects_a_missing_found_portal_dungeon: expected a rejection:\n"
            + "\n".join(msgs)
        )
    print("test_wilds_rejects_a_missing_found_portal_dungeon: ok")


def test_wilds_rejects_an_unknown_found_portal_dungeon() -> None:
    api = _load_validator()
    doc = _wilds()
    seer = next(e for e in doc["elites"] if e.get("enemy_id") == "glasswater_seer")
    seer["found_portal_dungeon"] = "nowhere"
    enemies = json.loads((REPO / "data" / "enemies.json").read_text(encoding="utf-8"))
    ranks = {e["id"]: e.get("rank", "normal") for e in enemies.get("enemies") or [] if e.get("id")}
    ranks.update({i: "normal" for i in api["WILDS_ENEMY_IDS_PENDING"]})
    dungeons = {path.stem for path in (REPO / "data" / "dungeons").glob("*.json")}
    msgs = api["check_wilds_doc"](doc, ranks, api["WILDS_ENEMY_IDS_PENDING"], dungeons)
    if not any("nowhere" in m for m in msgs):
        raise SystemExit(
            "test_wilds_rejects_an_unknown_found_portal_dungeon: expected a rejection:\n"
            + "\n".join(msgs)
        )
    print("test_wilds_rejects_an_unknown_found_portal_dungeon: ok")


def test_wilds_schema_rejects_missing_fields() -> None:
    for field in ("reach", "biomes", "elites"):
        def mutate(doc, field=field):
            doc.pop(field)
        _schema_rejects_wilds(f"test_wilds_schema_rejects_missing_{field}", mutate, "is a required property")
    for field in ("respawn_ticks", "pack_radius", "population_scale"):
        def mutate(doc, field=field):
            doc["reach"].pop(field)
        _schema_rejects_wilds(f"test_wilds_schema_rejects_missing_reach_{field}", mutate, "is a required property")
    for field in ("alive", "lairs", "announce", "respawn_ticks"):
        def mutate(doc, field=field):
            doc["elites"][0].pop(field)
        _schema_rejects_wilds(f"test_wilds_schema_rejects_missing_elite_{field}", mutate, "is a required property")


def test_wilds_lairs_match_the_doc_table() -> None:
    # overworld.md section 4: ring, respawn, alive, and each lair's (r, angle) and level e.
    want = {
        "briarhorn_stag": (2, 3600, 2, [(62.0, 30, 10), (75.0, 150, 8), (88.0, 270, 6)]),
        "gravelamp_sexton": (3, 4800, 2, [(36.0, 210, 14), (54.0, 330, 11)]),
        "mirebell_matron": (4, 4800, 2, [(5.0, 200, 20), (10.0, 290, 19), (21.0, 80, 17), (28.0, 350, 16)]),
        "glasswater_seer": (4, 6000, 1, [(5.0, 20, 20), (15.0, 140, 18), (25.0, 260, 16)]),
    }
    got = {e["enemy_id"]: e for e in _wilds()["elites"]}
    if set(got) != set(want):
        raise SystemExit(f"elite set {sorted(got)} != {sorted(want)}")
    for eid, (ring, respawn, alive, lairs) in want.items():
        e = got[eid]
        if (e["ring"], e["respawn_ticks"], e["alive"]) != (ring, respawn, alive):
            raise SystemExit(f"{eid}: ring/respawn/alive {(e['ring'], e['respawn_ticks'], e['alive'])}")
        if [(l["r"], l["angle_deg"]) for l in e["lairs"]] != [(r, a) for r, a, _ in lairs]:
            raise SystemExit(f"{eid}: lairs differ from the doc")
        for lair, (_, _, level) in zip(e["lairs"], lairs):
            # E(0, r) = clamp(20 - floor(r / 6), 1, 20)
            e0 = max(1, min(20, 20 - int(lair["r"] // 6)))
            if e0 != level:
                raise SystemExit(f"{eid}: lair r {lair['r']} gives E(0, r) {e0}, doc says {level}")
    print("test_wilds_lairs_match_the_doc_table: ok")


def test_wilds_rings_and_rosters_match_the_doc() -> None:
    doc = _wilds()
    rings = [(r["ring"], r["r_min"], r["r_max"], r["population"]) for r in doc["biomes"][0]["rings"]]
    if rings != [(1, 90.0, 120.0, 60), (2, 60.0, 90.0, 50), (3, 30.0, 60.0, 40), (4, 0.0, 30.0, 30)]:
        raise SystemExit(f"rings {rings}")
    want = {
        ("verdant", 1): [("burrmite", 60, 3), ("driftcap_spore", 40, None)],
        ("verdant", 2): [("mossback_boar", 50, None), ("reedling_slinger", 50, 2)],
        ("verdant", 3): [("cinderwisp", 55, 2), ("gloomlantern_sentinel", 45, None)],
        ("verdant", 4): [("thornwing_harrier", 70, None), ("gloomlantern_sentinel", 30, None)],
        ("tidewrack", 1): [("brine_skitter", 60, 4), ("lumen_eel", 40, None)],
        ("tidewrack", 2): [("mirror_cantor", 50, None), ("gearclaw_crab", 50, None)],
        ("tidewrack", 3): [("spyglass_sentry", 50, None), ("undertow_hulk", 50, None)],
        ("tidewrack", 4): [("gearclaw_crab", 40, None), ("mirror_cantor", 30, None), ("undertow_hulk", 30, None)],
    }
    parity = {b["id"]: b["reach_parity"] for b in doc["biomes"]}
    if parity != {"verdant": 0, "tidewrack": 1}:
        raise SystemExit(f"biome parity {parity}")
    for b in doc["biomes"]:
        for r in b["rings"]:
            got = [(m["enemy_id"], m["w"], m.get("pack")) for m in r["roster"]]
            if got != want[(b["id"], r["ring"])]:
                raise SystemExit(f"{b['id']} ring {r['ring']} roster {got}")
    print("test_wilds_rings_and_rosters_match_the_doc: ok")


def test_wilds_population_scale_is_f_of_n() -> None:
    reach = _wilds()["reach"]

    def mult(n: int) -> int:
        m = 1
        for row in reach["population_scale"]:
            if n >= row["from_players"]:
                m = row["mult"]
        return m

    for n in range(0, 51):
        if mult(n) != min(4, 1 + n // 8):
            raise SystemExit(f"f({n}) = {mult(n)}, expected {min(4, 1 + n // 8)}")
    pops = [r["population"] for r in _wilds()["biomes"][0]["rings"]]
    totals = {n: sum(pops) * mult(n) for n in (1, 7, 8, 15, 16, 23, 24, 50)}
    if totals != {1: 180, 7: 180, 8: 360, 15: 360, 16: 540, 23: 540, 24: 720, 50: 720}:
        raise SystemExit(f"population totals {totals}")
    if pops[0] * mult(8) != 120:
        raise SystemExit("ring 1 at n = 8 should be 120")
    gate = reach["gate"]
    if (gate["x"], gate["y"], gate["arrival"], gate["spawn_free_radius"]) != (0.0, 120.0, [0.0, 116.0], 15.0):
        raise SystemExit(f"gate {gate}")
    for key, value in (
        ("respawn_ticks", 400), ("surplus_despawn_ticks", 1200), ("idle_close_ticks", 7200),
        ("respawn_min_player_distance", 12.0), ("pack_radius", 2.0), ("min_enemy_spacing", 3.0),
        ("e_per_reach", 20), ("e_max", 1000000), ("radius", 120.0),
    ):
        if reach[key] != value:
            raise SystemExit(f"reach.{key} = {reach[key]}, expected {value}")
    print("test_wilds_population_scale_is_f_of_n: ok")


def _pack_run(edit) -> subprocess.CompletedProcess:
    with tempfile.TemporaryDirectory() as td:
        root = pathlib.Path(td)
        shutil.copytree(REPO / "data", root / "data")
        edit(root / "data")
        return _run_validate(root)


def _edit_json(path: pathlib.Path, fn) -> None:
    doc = json.loads(path.read_text(encoding="utf-8"))
    fn(doc)
    path.write_text(json.dumps(doc), encoding="utf-8")


def _expect_rejected(name: str, edit, needle: str) -> None:
    result = _pack_run(edit)
    log = result.stdout + result.stderr
    if result.returncode == 0:
        raise SystemExit(f"{name}: expected data-validate to reject it, but it passed\n" + log)
    if needle not in log:
        raise SystemExit(f"{name}: data-validate failed but did not mention {needle!r}\n" + log)
    print(f"{name}: ok")


def test_new_class_pack_is_consistent() -> None:
    data = REPO / "data"
    classes = {c["id"]: c for c in json.loads((data / "classes.json").read_text())["classes"]}
    abilities = {a["id"]: a for a in json.loads((data / "abilities.json").read_text())["abilities"]}
    weapons = {w["id"]: w for w in json.loads((data / "weapons.json").read_text())["weapons"]}
    loot = json.loads((data / "loot.json").read_text())
    if loot["class_order"] != ["thornguard", "gleamwright", "driftrunner", "spindlewright", "kilnsworn"]:
        raise SystemExit(f"class_order {loot['class_order']}")
    if loot["weapon_class_weights"] != {"own": 68, "other_each": 8}:
        raise SystemExit(f"weights {loot['weapon_class_weights']}")
    want = {
        "spindlewright": (130, 8, 5.0, 2.0, "spindle_quoit", "hush_ring", 22),
        "kilnsworn": (130, 6, 5.5, 3.0, "cinder_scythe", "slagpool", 28),
    }
    for cid, (hp, ward, stride, tempo, wid, aid, dmg) in want.items():
        c = classes[cid]
        got = (c["base_hp"], c["base_ward"], c["stride"], c["tempo"], c["weapon_id"], c["ability_id"])
        if got != (hp, ward, stride, tempo, wid, aid):
            raise SystemExit(f"{cid}: {got}")
        if (c["focus"], c["focus_regen"]) != (100, 5.0):
            raise SystemExit(f"{cid}: focus {c['focus']} {c['focus_regen']}")
        if weapons[wid]["base_damage"] != dmg or loot["weapons"][cid]["base_damage"] != dmg:
            raise SystemExit(f"{cid}: base_damage")
        if abilities[aid]["class_id"] != cid:
            raise SystemExit(f"{aid}: class_id")
    h, s = abilities["hush_ring"], abilities["slagpool"]
    if (h["focus_cost"], h["cooldown_ticks"], h["bullet_clear_radius_tiles"]) != (50, 200, 3.5):
        raise SystemExit(f"hush_ring {h}")
    got = (s["focus_cost"], s["cooldown_ticks"], s["pool_range_tiles"], s["pool_radius_tiles"],
           s["duration_ticks"], s["slow_mult_normal"], s["slow_mult_elite"])
    if got != (35, 140, 6.0, 2.5, 80, 0.5, 0.75):
        raise SystemExit(f"slagpool {got}")
    q, a = weapons["spindle_quoit"], weapons["cinder_scythe"]
    if {k: v for k, v in q.items() if k not in ("id", "name", "class_id")} != {
        "type": "returning_disc", "base_damage": 22, "speed": 12.0, "out_range": 6.0, "size": "M",
        "pierce": "all", "max_hits_per_leg": 1, "return_catch_radius": 0.5, "max_life_ticks": 40,
    }:
        raise SystemExit(f"quoit {q}")
    if {k: v for k, v in a.items() if k not in ("id", "name", "class_id")} != {
        "type": "arc_sweep", "base_damage": 28, "radius": 2.6, "arc_deg": 100,
        "line_of_sight": True, "swing_visual_ticks": 3,
    }:
        raise SystemExit(f"scythe {a}")
    # damage_x4 = 4 x classBase x g(T), g(T) = 1 + 0.25 T (classes-2.md section 10).
    scaling = json.loads((data / "scaling.json").read_text())
    g_i, g_p = scaling["g_intercept"], scaling["g_per_tier"]
    golden = {(22, 0): 88, (28, 0): 112, (22, 1): 110, (28, 1): 140, (22, 4): 176, (28, 4): 224,
              (22, 100): 2288, (28, 100): 2912, (22, 1000): 22088, (28, 1000): 28112}
    for (base, tier), x4 in golden.items():
        got = round(4 * base * (g_i + g_p * tier))
        if got != x4:
            raise SystemExit(f"damage_x4 base {base} T{tier}: {got} != {x4}")
    print("test_new_class_pack_is_consistent: ok")


def test_new_classes_are_hidden_until_their_behaviour_lands() -> None:
    classes = {c["id"]: c for c in json.loads((REPO / "data" / "classes.json").read_text())["classes"]}
    for cid in ("spindlewright", "kilnsworn"):
        if classes[cid].get("enabled") is not False:
            raise SystemExit(f"{cid} should be gated with enabled: false")
    for cid in ("thornguard", "gleamwright", "driftrunner"):
        if classes[cid].get("enabled", True) is not True:
            raise SystemExit(f"{cid} must stay enabled")
    print("test_new_classes_are_hidden_until_their_behaviour_lands: ok")


def test_new_ability_schema_rejects_missing_effect_fields() -> None:
    for aid, fields in (
        ("hush_ring", ("bullet_clear_radius_tiles",)),
        ("slagpool", ("pool_range_tiles", "pool_radius_tiles", "duration_ticks", "slow_mult_normal", "slow_mult_elite")),
    ):
        for field in fields:
            def edit(d, aid=aid, field=field):
                def fn(doc):
                    for a in doc["abilities"]:
                        if a["id"] == aid:
                            a.pop(field)
                _edit_json(d / "abilities.json", fn)
            _expect_rejected(f"test_ability_schema_rejects_missing_{aid}_{field}", edit, "abilities.schema.json")


def test_weapons_schema_and_checks_reject_bad_rows() -> None:
    def drop(wid, field):
        def edit(d):
            def fn(doc):
                for w in doc["weapons"]:
                    if w["id"] == wid:
                        w.pop(field)
            _edit_json(d / "weapons.json", fn)
        return edit

    for wid, fields in (
        ("spindle_quoit", ("speed", "out_range", "size", "pierce", "max_hits_per_leg", "return_catch_radius", "max_life_ticks", "base_damage")),
        ("cinder_scythe", ("radius", "arc_deg", "line_of_sight", "swing_visual_ticks", "base_damage")),
    ):
        for field in fields:
            _expect_rejected(f"test_weapons_schema_rejects_missing_{wid}_{field}", drop(wid, field), "weapons.schema.json")

    def cross_type(d):
        def fn(doc):
            doc["weapons"][0]["arc_deg"] = 90
        _edit_json(d / "weapons.json", fn)
    _expect_rejected("test_weapons_schema_rejects_a_field_of_the_other_type", cross_type, "weapons.schema.json")

    def bad_type(d):
        def fn(doc):
            doc["weapons"][0]["type"] = "boomerang"
        _edit_json(d / "weapons.json", fn)
    _expect_rejected("test_weapons_schema_rejects_an_unknown_type", bad_type, "weapons.schema.json")

    def damage_differs(d):
        def fn(doc):
            doc["weapons"][1]["base_damage"] = 29
        _edit_json(d / "weapons.json", fn)
    _expect_rejected("test_weapons_check_rejects_damage_that_differs_from_loot", damage_differs, "loot.json weapons.kilnsworn.base_damage")

    def wrong_class(d):
        def fn(doc):
            doc["weapons"][0]["class_id"] = "nobody"
        _edit_json(d / "weapons.json", fn)
    _expect_rejected("test_weapons_check_rejects_an_unknown_class", wrong_class, "unknown class_id")

    def class_uses_other_weapon(d):
        def fn(doc):
            for c in doc["classes"]:
                if c["id"] == "kilnsworn":
                    c["weapon_id"] = "spindle_quoit"
        _edit_json(d / "classes.json", fn)
    _expect_rejected("test_weapons_check_rejects_a_class_that_uses_another_weapon", class_uses_other_weapon, "classes.json gives")


def test_class_enabled_must_be_a_boolean() -> None:
    def edit(d):
        def fn(doc):
            doc["classes"][3]["enabled"] = "no"
        _edit_json(d / "classes.json", fn)
    _expect_rejected("test_class_enabled_must_be_a_boolean", edit, "classes.schema.json")


if __name__ == "__main__":
    test_rejects_tier_row_offset_above_three()
    test_rejects_sealed_relocate_outside_the_dungeon()
    test_weapon_class_weights_pass_on_the_current_pack()
    test_weapon_class_weights_pass_for_a_larger_roster()
    test_weapon_class_weights_reject_when_the_sum_does_not_match_class_count()
    test_new_class_pack_is_consistent()
    test_new_classes_are_hidden_until_their_behaviour_lands()
    test_new_ability_schema_rejects_missing_effect_fields()
    test_weapons_schema_and_checks_reject_bad_rows()
    test_class_enabled_must_be_a_boolean()
    test_wilds_pack_passes()
    test_wilds_rejects_roster_weights_off_100()
    test_wilds_rejects_an_unknown_enemy_id()
    test_wilds_rejects_an_unknown_elite_id()
    test_wilds_rejects_a_lair_outside_its_ring()
    test_wilds_rejects_a_lair_inside_the_gate_free_zone()
    test_wilds_rejects_rings_that_leave_a_gap()
    test_wilds_rejects_a_pending_id_that_already_has_an_enemies_row()
    test_wilds_rejects_a_duplicate_biome_id()
    test_wilds_schema_rejects_additional_properties()
    test_wilds_schema_rejects_a_negative_roster_weight()
    test_wilds_rejects_a_duplicate_elite()
    test_wilds_rejects_a_missing_found_portal_dungeon()
    test_wilds_rejects_an_unknown_found_portal_dungeon()
    test_wilds_schema_rejects_missing_fields()
    test_wilds_lairs_match_the_doc_table()
    test_wilds_rings_and_rosters_match_the_doc()
    test_wilds_population_scale_is_f_of_n()
