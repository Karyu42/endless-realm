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


if __name__ == "__main__":
    test_rejects_tier_row_offset_above_three()
    test_rejects_sealed_relocate_outside_the_dungeon()
