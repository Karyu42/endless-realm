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


if __name__ == "__main__":
    test_rejects_tier_row_offset_above_three()
    test_rejects_sealed_relocate_outside_the_dungeon()
    test_weapon_class_weights_pass_on_the_current_pack()
    test_weapon_class_weights_pass_for_five_classes()
    test_weapon_class_weights_reject_when_the_sum_does_not_match_class_count()
