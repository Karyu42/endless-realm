#!/usr/bin/env python3
"""Checks docs/tech/ledger-schema.sql: integer-only money columns, and that
SQLite itself refuses a negative balance, a wrapped int64 and a float. Also
checks that client/src/economy/ledger_schema.gd embeds the same SQL
(`--write` regenerates it)."""
import re
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sql = (ROOT / "docs/tech/ledger-schema.sql").read_text()
GD = ROOT / "client/src/economy/ledger_schema.gd"
GD_HEAD = (
    "class_name LedgerSchema\n"
    "extends RefCounted\n"
    "## Generated from docs/tech/ledger-schema.sql by\n"
    "## .github/scripts/check-ledger-schema.py --write. Do not edit by hand.\n"
    "\n"
    "const VERSION: int = 1\n"
    'const SQL: String = """'
)
assert '"""' not in sql and "\\" not in sql, "schema must not contain triple quotes or backslashes"
gd_text = GD_HEAD + sql + '"""\n'
if "--write" in sys.argv:
    GD.write_text(gd_text)
    print("wrote", GD.relative_to(ROOT))
elif not GD.exists() or GD.read_text() != gd_text:
    sys.exit("client/src/economy/ledger_schema.gd is out of sync with docs/tech/ledger-schema.sql. "
             "Run: python3 .github/scripts/check-ledger-schema.py --write")
code = re.sub(r"--.*", "", sql)
bad = re.findall(r"\b(REAL|FLOAT|DOUBLE|NUMERIC|DECIMAL)\b", code, re.I)
if bad:
    sys.exit("float-like column types in ledger schema: %s" % sorted(set(bad)))
db = sqlite3.connect(":memory:")
db.execute("PRAGMA foreign_keys = ON")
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
# Modes are a closed set, and an entry must carry its transaction's mode.
TX = "INSERT INTO ledger_tx (tx_id, kind, mode, tick, utc, idempotency_key, payload) VALUES (?, 'TEST', ?, 0, 0, ?, 'p')"
db.execute(TX, ("t1", "STANDARD", "k1"))
db.execute("INSERT INTO ledger_entries VALUES ('t1', 'STANDARD', 0, 'W|p|STANDARD|GLINT', 'GLINT', 1)")
for stmt, why in (
    ("INSERT INTO ledger_tx (tx_id, kind, mode, tick, utc, idempotency_key, payload) VALUES ('t2', 'TEST', 'FOO', 0, 0, 'k2', 'p')", "an unknown tx mode"),
    ("INSERT INTO ledger_entries VALUES ('t1', 'HARDCORE', 1, 'W|p|HARDCORE|GLINT', 'GLINT', 1)", "an entry in another mode than its tx"),
    ("INSERT INTO items VALUES ('j', 'p', 'FOO', 'weapon', 'b', 0, 0, 0, 'LIVE')", "an unknown item mode"),
):
    try:
        db.execute(stmt)
    except sqlite3.IntegrityError:
        continue
    sys.exit("schema accepted %s" % why)
print("ledger schema ok")
