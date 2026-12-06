# Host ledger (v0.1)

The in-memory `LedgerStore` in `client/src/economy/` is the current host ledger.
The SQLite schema in `ledger-schema.sql` is the same contract; the godot-sqlite
backend is not wired up yet.

Client request ids are one id space per player session (one profile and mode
in a given store) across every ledger command type. Reusing an id with a
different command or a different payload is `IDEMPOTENCY_CONFLICT`. A repeat
of the same command and payload returns the stored result and changes nothing,
provided the command is still allowed in the player's current zone.

Idempotency keys length-prefix each field (profile, mode, request id), so a key identifies exactly one triple.
