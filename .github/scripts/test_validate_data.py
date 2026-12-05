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
