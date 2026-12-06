# Ledger storage backend

`SqliteLedgerStore` (`client/src/economy/sqlite_ledger_store.gd`) extends
`LedgerStore`. It keeps the same in-memory view and writes every `apply` to one
SQLite file through the vendored godot-sqlite GDExtension (see
`client/addons/godot-sqlite/VENDORED.md`). `LedgerStore` stays in memory and is
what the other tests use.

Run a host on a file with `--ledger-db PATH` (add `--ledger-db-create` to build
a new file when PATH does not exist). Without the flag the host keeps the
in-memory ledger.

## Guarantees

- **Foreign keys on.** Every connection the store opens runs
  `PRAGMA foreign_keys = ON` and reads the value back. A connection where it is
  off is not used.
- **Atomic writes.** One ledger transaction is one `BEGIN IMMEDIATE` ...
  `COMMIT`, with `synchronous = FULL`, so SQLite syncs the journal and the
  database file at commit. The in-memory view only changes after the COMMIT
  succeeded. A failed write is rolled back, the caller gets `FAULT`, and the
  same request id can be retried. If a ROLLBACK or COMMIT itself fails, the
  store stops (see below) because durability is unknown.
- **Atomic creation.** A new file is built as `PATH.new`, closed, and renamed to
  `PATH`, so `PATH` is either absent or complete. A leftover `PATH.new` is never
  used as the ledger. GDScript cannot fsync a directory, so the rename itself
  relies on the file system; if the host dies before the rename, the next
  `--ledger-db-create` start rebuilds the file.
- **Fail closed.** If the file is missing (without `--ledger-db-create`), empty,
  not a database, truncated, locked, of another `user_version`, of another
  schema, fails `quick_check` or `foreign_key_check`, or has balances that do
  not equal their entries, the store is unavailable. The host keeps running and
  answers every ledger command with `LEDGER_FAULT`. Nothing is repaired, reset
  or recreated, and `--ledger-db-create` does not overwrite an existing file.
  The reason is in `open_error` (no ledger data), and the host prints
  `HOST_WARNING ledger database unavailable: ...` on stderr.
- **Two instances.** The store holds SQLite's exclusive lock
  (`locking_mode = EXCLUSIVE`) for as long as it is open. A second host on the
  same file does not start: `LobbyHost.start()` returns `ERR_ALREADY_IN_USE`
  and `host_main` exits with code 2. The lock ends with the process, also when
  it is killed. After a crash, SQLite rolls back the unfinished transaction
  from its journal on the next open.
- **Integers.** Amounts, balances and tiers are 64-bit `INTEGER` columns. Stored
  command results are flat and written as tagged strings (`i:123`), so no
  number passes through a float.

## Scope of this change

Client ledger commands still run against the per-session wallets until the
verified-profile work in #50. The persistent file is opened, locked and checked
at host start, and an unavailable file refuses client ledger commands.
`HostLedger.use_persistent` swaps the persistent store for code that writes to
it.

## Idempotency keys

`ledger_tx.idempotency_key` is opaque `UNIQUE TEXT`: the host builds it
(`HostLedger.idem_key`) and the database only tests it for equality. A change
to the key format therefore changes how stored rows match later requests, and
needs a migration of the existing rows together with a schema version bump.

## Schema version

`ledger-schema.sql` is the source. `client/src/economy/ledger_schema.gd` is a
generated copy that the host uses to create files; `check-ledger-schema.py`
fails if the two differ (`--write` regenerates the copy). The file's
`PRAGMA user_version` is `LedgerSchema.VERSION`. A schema change raises the
version and needs a migration; the host does not migrate on its own.
