# godot-sqlite (vendored subset)

The ledger's SQLite backend (`SqliteLedgerStore`) uses the godot-sqlite
GDExtension. This directory holds a subset of its release so that CI and a
fresh clone can run headless with no download step.

| | |
|---|---|
| Project | https://github.com/2shady4u/godot-sqlite |
| Version | v4.9 (SQLite 3.51.0, Godot 4.7 or newer) |
| Release asset | https://github.com/2shady4u/godot-sqlite/releases/download/v4.9/addons.zip |
| Asset sha256 | `95e91b72fe32984a84edaf6357a78753661f37a170cb362f5b948e0ede7c2cb0` |
| License | MIT (`LICENSE.md`) |

Vendored files (taken unchanged from `addons/godot-sqlite/` in the asset,
except `gdsqlite.gdextension`):

| File | sha256 |
|---|---|
| `bin/libgdsqlite.linux.template_debug.x86_64.so` | `a2fa1dddab744135a3ce0f16da6a84d41ec981ffc85560ecb3abf54d9ad4c393` |
| `bin/libgdsqlite.linux.template_release.x86_64.so` | `6bc7d4f045ba1903c08931a4f8f39be6a5424d37971d3f3a068f618846fc21ec` |
| `LICENSE.md` | `24f129f1d5ce9913b4408e09bb74f50259dd10bb8b4b49478ff5a0d2c977fa60` |

`gdsqlite.gdextension` lists only the two Linux x86_64 libraries. The upstream
file also lists Windows, macOS, Android, iOS and web builds that are not
vendored here.

## Scope

- The host and the tests run on Linux x86_64 (CI, the box, servers). That is
  the only platform vendored.
- The game client does not use the extension. The export presets exclude
  `addons/godot-sqlite/*`, so no export carries it.
- On any other platform the extension is not loaded, `SqliteLedgerStore` opens
  as unavailable ("the sqlite extension is not loaded"), and a host started
  with `--ledger-db` refuses ledger commands. The SQLite tests need the
  extension.
- To run them on another platform, run `tools/ledger/fetch-godot-sqlite.sh`.
  It downloads the pinned asset, checks its sha256 and unpacks every
  platform's libraries and the upstream `gdsqlite.gdextension` beside the
  vendored files. Do not commit that output.

## Updating

Change `GODOT_SQLITE_VERSION` and `GODOT_SQLITE_SHA256` in `tools/versions.env`,
run the fetch script, copy the Linux x86_64 libraries and `LICENSE.md` over the
vendored ones, update the table above, and rerun the ledger tests.
