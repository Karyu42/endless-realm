#!/usr/bin/env python3
"""Checks docs/tech/ledger-schema.sql: integer-only money columns, and that
SQLite itself refuses a negative balance, a wrapped int64 and a float."""
import re
import sqlite3
import sys
from pathlib import Path

sql = (Path(__file__).resolve().parents[2] / "docs/tech/ledger-schema.sql").read_text()
code = re.sub(r"--.*", "", sql)
bad = re.findall(r"\b(REAL|FLOAT|DOUBLE|NUMERIC|DECIMAL)\b", code, re.I)
if bad:
    sys.exit("float-like column types in ledger schema: %s" % sorted(set(bad)))
db = sqlite3.connect(":memory:")
db.executescript(code)
db.execute("INSERT INTO wallets (profile_id, mode) VALUES ('p', 'STANDARD')")
ins = "INSERT INTO wallet_balances VALUES ('p', 'STANDARD', 'GLINT', ?)"
db.execute(ins, (2**63 - 1,))
db.execute("DELETE FROM wallet_balances")
for value, why in ((-1, "negative balance"), (2**63, "int64 overflow"), (1.5, "float amount")):
    try:
        db.execute(ins, (value,))
    except (sqlite3.IntegrityError, OverflowError, sqlite3.DataError, sqlite3.ProgrammingError):
        continue
    sys.exit("schema accepted a %s" % why)
try:
    db.execute("INSERT INTO items VALUES ('i', 'p', 'STANDARD', 'weapon', 'b', 250001, 0, 0, 'LIVE')")
except sqlite3.IntegrityError:
    pass
else:
    sys.exit("schema accepted a tier above T_MAX")
print("ledger schema ok")
