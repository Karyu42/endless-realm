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


def test_weapon_class_weights_pass_for_five_classes() -> None:
    with tempfile.TemporaryDirectory() as td:
        root = pathlib.Path(td)
        shutil.copytree(REPO / "data", root / "data")
        _mutate_pack(root, extra_class_ids=("class_d", "class_e"), own=68, other_each=8)
        result = _run_validate(root)
        log = result.stdout + result.stderr
        if result.returncode != 0:
            raise SystemExit(
                "expected own 68 and other_each 8 to pass with five classes\n" + log
            )
        print("test_weapon_class_weights_pass_for_five_classes: ok")


def test_weapon_class_weights_reject_when_the_sum_does_not_match_class_count() -> None:
    cases = [
        {
            "name": "68/8 with three classes",
            "extra": (),
            "own": 68,
            "other_each": 8,
            "n": 3,
            "total": 84,
        },
        {
            "name": "70/15 with five classes",
            "extra": ("class_d", "class_e"),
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


def _wilds_pack(mutate) -> subprocess.CompletedProcess:
    with tempfile.TemporaryDirectory() as td:
        root = pathlib.Path(td)
        shutil.copytree(REPO / "data", root / "data")
        path = root / "data" / "wilds.json"
        doc = json.loads(path.read_text(encoding="utf-8"))
        mutate(doc)
        path.write_text(json.dumps(doc), encoding="utf-8")
        return _run_validate(root)


def _expect_wilds_rejected(name: str, mutate, needle: str) -> None:
    result = _wilds_pack(mutate)
    log = result.stdout + result.stderr
    if result.returncode == 0:
        raise SystemExit(f"{name}: expected data-validate to reject it, but it passed\n" + log)
    if needle not in log:
        raise SystemExit(f"{name}: data-validate failed but did not mention {needle!r}:\n" + log)
    print(f"{name}: ok")


def _wilds() -> dict:
    return json.loads((REPO / "data" / "wilds.json").read_text(encoding="utf-8"))


def test_wilds_pack_passes() -> None:
    result = _wilds_pack(lambda doc: None)
    if result.returncode != 0:
        raise SystemExit("the shipped wilds.json should pass data-validate:\n" + result.stdout + result.stderr)
    print("test_wilds_pack_passes: ok")


def test_wilds_rejects_roster_weights_off_100() -> None:
    def mutate(doc):
        doc["biomes"][1]["rings"][3]["roster"][0]["w"] = 41
    _expect_wilds_rejected("test_wilds_rejects_roster_weights_off_100", mutate, "sum to 101")


def test_wilds_rejects_an_unknown_enemy_id() -> None:
    def mutate(doc):
        doc["biomes"][0]["rings"][1]["roster"][0]["enemy_id"] = "no_such_enemy"
    _expect_wilds_rejected("test_wilds_rejects_an_unknown_enemy_id", mutate, "'no_such_enemy'")


def test_wilds_rejects_an_unknown_elite_id() -> None:
    def mutate(doc):
        doc["elites"][0]["enemy_id"] = "no_such_elite"
    _expect_wilds_rejected("test_wilds_rejects_an_unknown_elite_id", mutate, "'no_such_elite'")


def test_wilds_rejects_a_lair_outside_its_ring() -> None:
    def mutate(doc):
        doc["elites"][1]["lairs"][0]["r"] = 61.0  # Sexton is ring 3 (30 to 60)
    _expect_wilds_rejected("test_wilds_rejects_a_lair_outside_its_ring", mutate, "outside ring 3")


def test_wilds_rejects_a_lair_inside_the_gate_free_zone() -> None:
    def mutate(doc):
        doc["elites"][0]["ring"] = 1
        doc["elites"][0]["lairs"][0] = {"r": 110.0, "angle_deg": 90}  # 10 tiles from the gate
    _expect_wilds_rejected("test_wilds_rejects_a_lair_inside_the_gate_free_zone", mutate, "of the gate")


def test_wilds_rejects_rings_that_leave_a_gap() -> None:
    def mutate(doc):
        doc["biomes"][0]["rings"][2]["r_max"] = 55.0
    _expect_wilds_rejected("test_wilds_rejects_rings_that_leave_a_gap", mutate, "must meet")


def test_wilds_schema_rejects_missing_fields() -> None:
    for field in ("reach", "biomes", "elites"):
        def mutate(doc, field=field):
            doc.pop(field)
        _expect_wilds_rejected(f"test_wilds_schema_rejects_missing_{field}", mutate, "wilds.schema.json")
    for field in ("respawn_ticks", "pack_radius", "population_scale"):
        def mutate(doc, field=field):
            doc["reach"].pop(field)
        _expect_wilds_rejected(f"test_wilds_schema_rejects_missing_reach_{field}", mutate, "wilds.schema.json")
    for field in ("alive", "lairs", "announce", "respawn_ticks"):
        def mutate(doc, field=field):
            doc["elites"][0].pop(field)
        _expect_wilds_rejected(f"test_wilds_schema_rejects_missing_elite_{field}", mutate, "wilds.schema.json")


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


if __name__ == "__main__":
    test_rejects_tier_row_offset_above_three()
    test_rejects_sealed_relocate_outside_the_dungeon()
    test_weapon_class_weights_pass_on_the_current_pack()
    test_weapon_class_weights_pass_for_five_classes()
    test_weapon_class_weights_reject_when_the_sum_does_not_match_class_count()
    test_wilds_pack_passes()
    test_wilds_rejects_roster_weights_off_100()
    test_wilds_rejects_an_unknown_enemy_id()
    test_wilds_rejects_an_unknown_elite_id()
    test_wilds_rejects_a_lair_outside_its_ring()
    test_wilds_rejects_a_lair_inside_the_gate_free_zone()
    test_wilds_rejects_rings_that_leave_a_gap()
    test_wilds_schema_rejects_missing_fields()
    test_wilds_lairs_match_the_doc_table()
    test_wilds_rings_and_rosters_match_the_doc()
    test_wilds_population_scale_is_f_of_n()
