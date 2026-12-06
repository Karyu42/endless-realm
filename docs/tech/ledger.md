# Host ledger (v0.1)

`LedgerStore` in `client/src/economy/` is the host ledger. It is in memory and is
the store the tests use. `SqliteLedgerStore` keeps the same view backed by one
SQLite file (schema in `ledger-schema.sql`); see [ledger-storage.md](ledger-storage.md).

Client request ids are one id space per player session (one profile and mode
in a given store) across every ledger command type. Reusing an id with a
different command or a different payload is `IDEMPOTENCY_CONFLICT`. A repeat
of the same command and payload returns the stored result and changes nothing,
provided the command is still allowed in the player's current zone.

Idempotency keys length-prefix each field (profile, mode, request id), so a key identifies exactly one triple.
