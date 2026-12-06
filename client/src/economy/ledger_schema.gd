class_name LedgerSchema
extends RefCounted
## Generated from docs/tech/ledger-schema.sql by
## .github/scripts/check-ledger-schema.py --write. Do not edit by hand.

const VERSION: int = 1
const SQL: String = """-- Host ledger schema (one SQLite file per lobby). STRICT tables: every
-- amount, tier and balance is a 64-bit INTEGER. No REAL, FLOAT or NUMERIC
-- columns, and amounts are never stored as JSON numbers.
-- One ledger transaction = one BEGIN IMMEDIATE ... COMMIT.
-- The host drives this file through the godot-sqlite GDExtension (vendored
-- under client/addons/godot-sqlite): SqliteLedgerStore.apply() is one SQL
-- transaction.
-- PRAGMA user_version = 1 marks this schema; a file with another version is
-- refused. client/src/economy/ledger_schema.gd carries a copy of this file
-- that check-ledger-schema.py keeps identical.

CREATE TABLE wallets (
  profile_id TEXT NOT NULL,
  mode       TEXT NOT NULL CHECK (mode IN ('STANDARD', 'HARDCORE')),
  frozen     INTEGER NOT NULL DEFAULT 0 CHECK (frozen IN (0, 1)),
  version    INTEGER NOT NULL DEFAULT 0 CHECK (version >= 0),
  PRIMARY KEY (profile_id, mode)
) STRICT;

CREATE TABLE wallet_balances (
  profile_id TEXT NOT NULL,
  mode       TEXT NOT NULL,
  currency   TEXT NOT NULL CHECK (currency IN ('GLINT', 'ECHO_DUST', 'RIFTSTONE')),
  balance    INTEGER NOT NULL DEFAULT 0 CHECK (balance >= 0),
  PRIMARY KEY (profile_id, mode, currency),
  FOREIGN KEY (profile_id, mode) REFERENCES wallets (profile_id, mode)
) STRICT;

CREATE TABLE ledger_tx (
  tx_id           TEXT PRIMARY KEY,
  kind            TEXT NOT NULL,
  mode            TEXT NOT NULL CHECK (mode IN ('STANDARD', 'HARDCORE')),
  tick            INTEGER NOT NULL,
  utc             INTEGER NOT NULL,
  -- One key space per wallet (profile, mode) across command types;
  -- see docs/tech/ledger.md.
  -- An opaque key built by the host (HostLedger.idem_key). The database only
  -- compares it for equality, so changing the key format needs a migration.
  idempotency_key TEXT NOT NULL UNIQUE,
  payload         TEXT NOT NULL,
  reason          TEXT NOT NULL DEFAULT '',
  -- The stored result of the command, replayed for a repeated request.
  -- Integers are written as tagged strings (i:123), never as JSON numbers.
  result          TEXT NOT NULL DEFAULT '',
  UNIQUE (tx_id, mode)
) STRICT;

-- account_key: 'W|profile|mode|currency', 'F|mode|currency' (faucet) or
-- 'S|mode|currency' (sink). Entries of one tx sum to zero per currency
-- (checked by the writer before COMMIT). Every entry carries its
-- transaction's mode, enforced by the composite key below.
CREATE TABLE ledger_entries (
  tx_id       TEXT NOT NULL,
  mode        TEXT NOT NULL,
  seq         INTEGER NOT NULL,
  account_key TEXT NOT NULL,
  currency    TEXT NOT NULL,
  amount      INTEGER NOT NULL CHECK (amount BETWEEN -288230376151711744 AND 288230376151711744),
  PRIMARY KEY (tx_id, seq),
  FOREIGN KEY (tx_id, mode) REFERENCES ledger_tx (tx_id, mode)
) STRICT;

CREATE TABLE items (
  item_uid TEXT PRIMARY KEY,
  owner    TEXT NOT NULL,
  mode     TEXT NOT NULL CHECK (mode IN ('STANDARD', 'HARDCORE')),
  slot     TEXT NOT NULL,
  base_id  TEXT NOT NULL,
  tier     INTEGER NOT NULL CHECK (tier BETWEEN 0 AND 250000),
  frozen   INTEGER NOT NULL DEFAULT 0 CHECK (frozen IN (0, 1)),
  equipped INTEGER NOT NULL DEFAULT 0 CHECK (equipped IN (0, 1)),
  state    TEXT NOT NULL DEFAULT 'LIVE' CHECK (state IN ('LIVE', 'DESTROYED'))
) STRICT;
"""
