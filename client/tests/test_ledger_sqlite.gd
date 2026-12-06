extends GutTest
## The SQLite ledger store (SqliteLedgerStore): foreign keys on every
## connection, atomic writes, restart round trip, fail-closed opens and
## two-instance exclusion. The in-memory LedgerStore stays the store the other
## ledger tests use.

const P: String = "profile-sql"
const M: String = HostLedger.MODE_STANDARD

var _dir: String = ""
var _open: Array = []  # stores and raw connections to close in after_each
var _children: Array[int] = []


func before_each() -> void:
	_dir = ProjectSettings.globalize_path("user://ledger_sqlite_tests/%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)


func after_each() -> void:
	for pid in _children:
		OS.kill(pid)
	_children.clear()
	for s in _open:
		if s is SqliteLedgerStore:
			s.close()
		elif s != null:
			s.close_db()
	_open.clear()
	for f in DirAccess.get_files_at(_dir):
		DirAccess.remove_absolute(_dir.path_join(f))
	DirAccess.remove_absolute(_dir)


# ---------------------------------------------------------------- helpers

func _db() -> String:
	return _dir.path_join("ledger.db")


func _open_store(path: String, create: bool = false) -> SqliteLedgerStore:
	var s := SqliteLedgerStore.open(path, create)
	_open.append(s)
	return s


func _ledger_on(store: SqliteLedgerStore) -> HostLedger:
	var l := HostLedger.new(DataCatalog.load_default())
	l.use_persistent(store)
	l.open_wallet(P, M)
	l.set_character_level(P, 1)
	return l


## A raw connection that does not take the lock (for tampering with a closed
## file and for reading a file the host does not hold).
func _raw(path: String) -> Variant:
	var db: Variant = ClassDB.instantiate("SQLite")
	db.verbosity_level = 0
	db.default_extension = ""
	db.path = path
	assert_true(db.open_db(), "raw open")
	_open.append(db)
	return db


func _scalar(db: Variant, sql: String) -> int:
	assert_true(db.query(sql), sql)
	var rows: Array = db.query_result
	return int((rows[0] as Dictionary).values()[0])


## The godot-sqlite extension reports a failed statement as an engine error,
## which GUT would count as a failure. Tests that expect failed statements
## mark them as handled here.
func _expect_sql_errors(at_least: int = 1) -> void:
	var n: int = 0
	for e in get_errors():
		if e.is_engine_error() and e.contains_text("SQL error"):
			e.handled = true
			n += 1
	assert_gte(n, at_least, "the failed statements were reported")


func _activity(l: HostLedger) -> void:
	assert_true(l.grant(P, M, HostLedger.DUST, 5000, "g-dust")["ok"])
	assert_true(l.grant(P, M, HostLedger.GLINT, 1 << 58, "g-glint")["ok"], "large int64 amounts are stored")
	assert_eq(l.register_item("i1", P, M, "weapon", "thorn", 0), LedgerStore.OK)
	assert_eq(l.register_item("i2", P, M, "weapon", "thorn", 2), LedgerStore.OK)
	assert_eq(l.register_item("i3", P, M, "weapon", "thorn", 1), LedgerStore.OK)
	assert_true(l.tier_up(P, M, "i1", "t-1")["ok"])
	assert_true(l.tier_up_batch(P, M, "i1", 2, "t-2")["ok"])
	l.set_item_equipped("i3", true)
	assert_true(l.salvage(P, M, "i2", "s-1")["ok"])
	assert_true(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "vb-1")["ok"])
	assert_true(l.sell(P, M, "v1", "sell-1")["ok"])


func _snapshot(s: LedgerStore) -> Dictionary:
	return {
		"balances": s.balances.duplicate(true),
		"items": s.items.duplicate(true),
		"wallets": s.wallets.duplicate(true),
		"idem": s.idem.duplicate(true),
		"write_count": s.write_count,
		"next_tx": s._next_tx,
	}


func _counts(s: SqliteLedgerStore) -> Array:
	var out: Array = []
	for t in ["ledger_tx", "ledger_entries", "wallet_balances", "wallets", "items"]:
		out.append(int(s.query_for_test("SELECT COUNT(*) AS n FROM %s" % t)[0]["n"]))
	return out


func _gone(pid: int) -> bool:
	if OS.is_process_running(pid):
		return false
	_children.erase(pid)  # reaped: asking again would be an error
	return true


## OS.kill waits for the process, so it is reaped when this returns.
func _kill(pid: int) -> void:
	OS.kill(pid)
	_children.erase(pid)


func _wait_for(pred: Callable, msec: int = 40000) -> bool:
	var until: int = Time.get_ticks_msec() + msec
	while Time.get_ticks_msec() < until:
		if pred.call():
			return true
		OS.delay_msec(20)
	return false


func _spawn_child(mode: String, path: String) -> int:
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"-s", "res://tests/support/ledger_db_child.gd", "--", mode, path])
	var pid: int = OS.create_process(OS.get_executable_path(), args)
	assert_gt(pid, 0, "child started")
	_children.append(pid)
	return pid


func _sha(path: String) -> String:
	return FileAccess.get_sha256(path)


func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _created_db_bytes() -> PackedByteArray:
	var s := _open_store(_dir.path_join("seed.db"), true)
	var l := _ledger_on(s)
	_activity(l)
	s.close()
	return FileAccess.get_file_as_bytes(_dir.path_join("seed.db"))


# ---------------------------------------------------------------- backend

func test_the_extension_is_loaded_and_the_schema_copy_has_statements() -> void:
	assert_true(SqliteLedgerStore.backend_present(), "godot-sqlite is vendored under addons/godot-sqlite")
	assert_gte(SqliteLedgerStore.schema_statements().size(), 5, "one statement per table")


# ---------------------------------------------------------------- foreign keys

func test_foreign_keys_are_on_for_every_connection() -> void:
	var s := _open_store(_db(), true)
	assert_true(s.available, s.open_error)
	assert_eq(int(s.query_for_test("PRAGMA foreign_keys")[0]["foreign_keys"]), 1, "the store's own connection")
	var locked: Dictionary = SqliteLedgerStore.connect_checked(_dir.path_join("a.db"), true)
	assert_not_null(locked["db"])
	_open.append(locked["db"])
	assert_eq(_scalar(locked["db"], "PRAGMA foreign_keys"), 1, "a locking connection")
	var plain: Dictionary = SqliteLedgerStore.connect_checked(_dir.path_join("b.db"), false)
	assert_not_null(plain["db"])
	_open.append(plain["db"])
	assert_eq(_scalar(plain["db"], "PRAGMA foreign_keys"), 1, "a non-locking connection")


func test_a_foreign_key_violation_is_refused() -> void:
	var s := _open_store(_db(), true)
	var before: Array = _counts(s)
	var rows: Array = s.query_for_test("INSERT INTO ledger_entries (tx_id, mode, seq, account_key, currency, amount) VALUES ('no-such-tx', 'STANDARD', 0, 'W|x|STANDARD|GLINT', 'GLINT', 1)")
	assert_eq(rows, [])
	_expect_sql_errors()
	assert_eq(_counts(s), before, "no orphan row")


func test_a_file_with_an_orphan_row_is_refused() -> void:
	var s := _open_store(_db(), true)
	s.close()
	var raw: Variant = _raw(_db())
	assert_true(raw.query("PRAGMA foreign_keys = OFF"))
	assert_true(raw.query("INSERT INTO ledger_entries (tx_id, mode, seq, account_key, currency, amount) VALUES ('no-such-tx', 'STANDARD', 0, 'W|x|STANDARD|GLINT', 'GLINT', 1)"))
	raw.close_db()
	var again := _open_store(_db())
	assert_false(again.available, "an orphan entry is damage")
	assert_ne(again.open_failure, SqliteLedgerStore.Fail.NONE)


# ---------------------------------------------------------------- round trip

func test_state_survives_a_restart() -> void:
	var s := _open_store(_db(), true)
	var l := _ledger_on(s)
	_activity(l)
	var before: Dictionary = _snapshot(s)
	var frozen_profile: String = "frozen-one"
	s.ensure_wallet(frozen_profile, M)
	s.set_wallet_frozen(frozen_profile, M, true)
	s.set_item_frozen("i3", true)
	before = _snapshot(s)
	s.close()
	assert_false(s.available, "a closed store is not available")
	var s2 := _open_store(_db())
	assert_true(s2.available, s2.open_error)
	assert_eq(_snapshot(s2), before, "balances, items, wallets, idempotency records and counters")
	assert_true(s2.wallets["%s|%s" % [frozen_profile, M]]["frozen"])
	assert_true(s2.items["i3"]["equipped"])
	assert_true(s2.items["i3"]["frozen"])
	var l2 := _ledger_on(s2)
	var replay: Dictionary = l2.tier_up(P, M, "i1", "t-1")
	assert_true(replay["ok"])
	assert_true(replay["replayed"], "the same request id replays after a restart")
	var key: String = "W|%s|%s|GLINT" % [P, M]
	assert_eq(l2.balance(P, M, HostLedger.GLINT), int(before["balances"][key]), "balance is exact int64")


func test_stored_rows_are_double_entry_and_balanced() -> void:
	var s := _open_store(_db(), true)
	var l := _ledger_on(s)
	_activity(l)
	var unbalanced: Array = s.query_for_test("SELECT tx_id, currency, SUM(amount) AS d FROM ledger_entries GROUP BY tx_id, mode, currency HAVING SUM(amount) != 0")
	assert_eq(unbalanced, [], "every transaction sums to zero per currency")
	var drift: Array = s.query_for_test("SELECT b.profile_id FROM wallet_balances b WHERE b.balance != (SELECT COALESCE(SUM(e.amount), 0) FROM ledger_entries e WHERE e.account_key = 'W|' || b.profile_id || '|' || b.mode || '|' || b.currency)")
	assert_eq(drift, [], "wallet balances equal the sum of their entries")


func test_the_replayed_result_is_the_stored_one() -> void:
	var s := _open_store(_db(), true)
	var l := _ledger_on(s)
	assert_true(l.grant(P, M, HostLedger.DUST, 500, "g1")["ok"])
	var wins: Dictionary = l.grant(P, M, HostLedger.DUST, 500, "g1")
	assert_true(wins["replayed"])
	assert_eq(l.balance(P, M, HostLedger.DUST), 500, "a replay never writes twice")
	assert_eq(_counts(s)[0], 1, "one stored transaction")


# ---------------------------------------------------------------- atomic writes

func test_a_failed_write_changes_nothing_and_the_store_keeps_working() -> void:
	var s := _open_store(_db(), true)
	var l := _ledger_on(s)
	assert_true(l.grant(P, M, HostLedger.DUST, 100, "ok-1")["ok"])
	var before_rows: Array = _counts(s)
	var before: Dictionary = _snapshot(s)
	s.persist_fault_hook = func(_w: String) -> bool: return true
	var res: Dictionary = l.grant(P, M, HostLedger.DUST, 50, "fail-1")
	assert_false(res["ok"], "the write is refused")
	assert_eq(res["code"], LedgerStore.FAULT)
	assert_eq(_snapshot(s), before, "the in-memory view is untouched")
	assert_eq(_counts(s), before_rows, "no row of the failed transaction was kept")
	assert_true(s.available, "an aborted transaction is rolled back, the store stays up")
	s.persist_fault_hook = Callable()
	assert_true(l.grant(P, M, HostLedger.DUST, 50, "fail-1")["ok"], "the same request can be retried")
	assert_eq(l.balance(P, M, HostLedger.DUST), 150)


func test_a_process_killed_mid_write_leaves_only_committed_transactions() -> void:
	var path: String = _db()
	var s := _open_store(path, true)
	var l := _ledger_on(s)
	l.open_wallet("crash-profile", M)
	assert_true(l.grant("crash-profile", M, HostLedger.DUST, 5, "pre")["ok"])
	var committed: Dictionary = _snapshot(s)
	s.close()
	var pid: int = _spawn_child("crash", path)
	assert_true(_wait_for(func() -> bool: return _gone(pid)), "the child died")
	var s2 := _open_store(path)
	assert_true(s2.available, "recovers from the interrupted write: %s" % s2.open_error)
	assert_eq(_snapshot(s2), committed, "the 777 grant was never committed")
	assert_eq(s2.wallet_balance("crash-profile", M, HostLedger.DUST), 5)


func test_an_unavailable_store_refuses_every_change() -> void:
	var s := _open_store(_dir.path_join("missing.db"))
	assert_false(s.available)
	var l := HostLedger.new(DataCatalog.load_default())
	l.use_persistent(s)
	assert_false(l.available())
	assert_false(l.open_wallet(P, M))
	assert_false(l.grant(P, M, HostLedger.DUST, 5, "x")["ok"])
	assert_eq(l.register_item("i9", P, M, "weapon", "thorn", 0), LedgerStore.FAULT)
	assert_false(l.tier_up(P, M, "i9", "x2")["ok"])
	assert_false(l.salvage(P, M, "i9", "x3")["ok"])
	assert_false(l.sell(P, M, "i9", "x4")["ok"])
	assert_false(l.vendor_buy(P, M, "i9", "weapon", "thorn", 1, "x5")["ok"])
	assert_eq(s.balances, {})
	assert_false(FileAccess.file_exists(_dir.path_join("missing.db")), "refusing never creates the file")


# ---------------------------------------------------------------- fail closed

func test_missing_empty_and_garbage_files_fail_closed_and_are_left_alone() -> void:
	var missing := _open_store(_db())
	assert_false(missing.available)
	assert_eq(missing.open_failure, SqliteLedgerStore.Fail.MISSING)
	assert_false(FileAccess.file_exists(_db()), "no file is created without --ledger-db-create")

	var empty: String = _dir.path_join("empty.db")
	FileAccess.open(empty, FileAccess.WRITE).close()
	var s_empty := _open_store(empty, true)
	assert_false(s_empty.available, "an empty file is not turned into a new ledger, even with create")
	assert_eq(s_empty.open_failure, SqliteLedgerStore.Fail.CORRUPT)
	assert_eq(FileAccess.open(empty, FileAccess.READ).get_length(), 0)

	var garbage: String = _dir.path_join("garbage.db")
	_write_bytes(garbage, ("not a database " + "x".repeat(4000)).to_utf8_buffer())
	var before: String = _sha(garbage)
	var s_garbage := _open_store(garbage, true)
	assert_false(s_garbage.available)
	assert_eq(s_garbage.open_failure, SqliteLedgerStore.Fail.CORRUPT)
	_expect_sql_errors()
	assert_eq(_sha(garbage), before, "the damaged file is not touched")
	assert_eq(s_garbage.balances, {})
	assert_false(FileAccess.file_exists(garbage + ".new"))


func test_truncated_files_fail_closed() -> void:
	var bytes: PackedByteArray = _created_db_bytes()
	assert_gt(bytes.size(), 8192)
	var small: String = _dir.path_join("small.db")
	_write_bytes(small, bytes.slice(0, 1500))
	var s_small := _open_store(small)
	assert_false(s_small.available, "cut inside the first page")
	var page: String = _dir.path_join("page.db")
	_write_bytes(page, bytes.slice(0, bytes.size() - 4096))
	var s_page := _open_store(page)
	assert_false(s_page.available, "cut on a page boundary")
	assert_eq(s_page.open_failure, SqliteLedgerStore.Fail.CORRUPT)
	_expect_sql_errors(0)


func test_a_flipped_page_fails_closed() -> void:
	var bytes: PackedByteArray = _created_db_bytes()
	for off in range(4096 * 2, bytes.size()):
		bytes[off] = 0xAB
	var path: String = _dir.path_join("flipped.db")
	_write_bytes(path, bytes)
	var s := _open_store(path)
	assert_false(s.available, "damaged pages are caught by the integrity check")
	_expect_sql_errors(0)


func test_another_schema_or_version_fails_closed() -> void:
	var seed: PackedByteArray = _created_db_bytes()
	var v2: String = _dir.path_join("v2.db")
	_write_bytes(v2, seed)
	var raw: Variant = _raw(v2)
	assert_true(raw.query("PRAGMA user_version = 2"))
	raw.close_db()
	var s := _open_store(v2)
	assert_false(s.available)
	assert_eq(s.open_failure, SqliteLedgerStore.Fail.SCHEMA)

	var extra: String = _dir.path_join("extra.db")
	_write_bytes(extra, seed)
	var raw2: Variant = _raw(extra)
	assert_true(raw2.query("ALTER TABLE items ADD COLUMN sneaky INTEGER"))
	raw2.close_db()
	var s2 := _open_store(extra)
	assert_false(s2.available, "a changed table is a different schema")
	assert_eq(s2.open_failure, SqliteLedgerStore.Fail.SCHEMA)


func test_an_inconsistent_ledger_fails_closed() -> void:
	var seed: PackedByteArray = _created_db_bytes()
	var path: String = _dir.path_join("drift.db")
	_write_bytes(path, seed)
	var sha_before: String = _sha(path)
	var raw: Variant = _raw(path)
	assert_true(raw.query("UPDATE wallet_balances SET balance = balance + 1 WHERE currency = 'ECHO_DUST'"))
	raw.close_db()
	var s := _open_store(path)
	assert_false(s.available, "a balance that no longer equals its entries is damage")
	assert_eq(s.open_failure, SqliteLedgerStore.Fail.CORRUPT)
	assert_ne(_sha(path), sha_before, "(only the test's own tampering changed the file)")
	var tampered: String = _sha(path)
	var again := _open_store(path)
	assert_false(again.available)
	assert_eq(_sha(path), tampered, "the host never repairs it")


func test_every_failure_leaves_the_host_ledger_refusing() -> void:
	var garbage: String = _dir.path_join("g.db")
	_write_bytes(garbage, ("zzzz" + "y".repeat(5000)).to_utf8_buffer())
	var s := _open_store(garbage)
	var l := HostLedger.new(DataCatalog.load_default())
	l.use_persistent(s)
	assert_false(l.available())
	assert_false(l.grant(P, M, HostLedger.DUST, 1, "n1")["ok"])
	_expect_sql_errors(0)


# ---------------------------------------------------------------- create

func test_create_builds_a_complete_file_and_renames_it_into_place() -> void:
	var s := _open_store(_db(), true)
	assert_true(s.available, s.open_error)
	assert_true(FileAccess.file_exists(_db()))
	assert_false(FileAccess.file_exists(_db() + ".new"), "the build file is gone after the rename")
	assert_eq(int(s.query_for_test("PRAGMA user_version")[0]["user_version"]), LedgerSchema.VERSION)
	assert_eq(String(s.query_for_test("PRAGMA integrity_check")[0]["integrity_check"]), "ok")
	var names: Array = []
	for r in s.query_for_test("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name"):
		names.append(String(r["name"]))
	for want in ["items", "ledger_entries", "ledger_tx", "wallet_balances", "wallets"]:
		assert_true(names.has(want), "table %s" % want)
	assert_eq(s.query_for_test("PRAGMA foreign_key_check"), [])


func test_create_never_resets_an_existing_ledger() -> void:
	var s := _open_store(_db(), true)
	var l := _ledger_on(s)
	assert_true(l.grant(P, M, HostLedger.DUST, 321, "keep")["ok"])
	s.close()
	var s2 := _open_store(_db(), true)
	assert_true(s2.available)
	assert_eq(s2.wallet_balance(P, M, HostLedger.DUST), 321, "create=true on an existing file keeps its data")
	s2.close()
	var garbage: String = _dir.path_join("keepme.db")
	_write_bytes(garbage, ("not sqlite " + "q".repeat(3000)).to_utf8_buffer())
	var before: String = _sha(garbage)
	var s3 := _open_store(garbage, true)
	assert_false(s3.available, "create does not overwrite a damaged file")
	_expect_sql_errors()
	assert_eq(_sha(garbage), before)


func test_an_interrupted_creation_leaves_no_ledger_and_is_redone() -> void:
	_write_bytes(_db() + ".new", "half written".to_utf8_buffer())
	var without := _open_store(_db())
	assert_false(without.available, "a leftover build file is never used as the ledger")
	assert_false(FileAccess.file_exists(_db()))
	var s := _open_store(_db(), true)
	assert_true(s.available, s.open_error)
	_expect_sql_errors(0)
	assert_false(FileAccess.file_exists(_db() + ".new"))


# ---------------------------------------------------------------- two instances

func test_a_second_open_in_the_same_process_is_refused() -> void:
	var first := _open_store(_db(), true)
	assert_true(first.available)
	var l := _ledger_on(first)
	assert_true(l.grant(P, M, HostLedger.DUST, 9, "held")["ok"])
	var second := _open_store(_db())
	assert_false(second.available)
	assert_eq(second.open_failure, SqliteLedgerStore.Fail.LOCKED)
	_expect_sql_errors()
	var third := _open_store(_db(), true)
	assert_eq(third.open_failure, SqliteLedgerStore.Fail.LOCKED, "create does not get around the lock")
	_expect_sql_errors()
	assert_true(first.available, "the holder is not disturbed")
	assert_true(l.grant(P, M, HostLedger.DUST, 1, "held-2")["ok"])
	first.close()
	var after := _open_store(_db())
	assert_true(after.available, "the lock is released on close: %s" % after.open_error)
	assert_eq(after.wallet_balance(P, M, HostLedger.DUST), 10)


func test_a_second_process_is_refused_and_the_lock_dies_with_its_holder() -> void:
	var path: String = _db()
	var pid: int = _spawn_child("hold", path)
	assert_true(_wait_for(func() -> bool: return FileAccess.file_exists(path + ".ready")), "the holder is up")
	var mine := _open_store(path)
	assert_false(mine.available, "another process holds the ledger")
	assert_eq(mine.open_failure, SqliteLedgerStore.Fail.LOCKED)
	_expect_sql_errors()
	var host_args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"-s", "res://src/net/host/host_main.gd", "--", "--host", "--port", "0", "--run-seconds", "5", "--ledger-db", path])
	var out: Array = []
	assert_eq(OS.execute(OS.get_executable_path(), host_args, out, true), 2, "a second host on the same database exits 2")
	_kill(pid)
	var after := _open_store(path)
	assert_true(after.available, "a killed holder leaves no stale lock: %s" % after.open_error)


# ---------------------------------------------------------------- result encoding

func test_results_round_trip_without_a_float() -> void:
	var d: Dictionary = {"ok": true, "new_tier": 5, "big": (1 << 62) + 1, "neg": -(1 << 62), "name": "a|b:c \"q\" \\ \n é", "none": ""}
	var text: String = SqliteLedgerStore.encode_result(d)
	assert_ne(text, "")
	var back: Variant = SqliteLedgerStore.decode_result(text)
	assert_eq(back, d)
	assert_eq(typeof(back["big"]), TYPE_INT)
	assert_eq(int(back["big"]), (1 << 62) + 1, "no precision lost above 2^53")
	assert_eq(SqliteLedgerStore.encode_result({"f": 1.5}), "", "a float is refused")
	assert_eq(SqliteLedgerStore.encode_result({"n": [1]}), "", "a nested value is refused")
	assert_null(SqliteLedgerStore.decode_result("garbage"))
	assert_null(SqliteLedgerStore.decode_result("[[\"k\", \"i:1.5\"]]"))
	assert_null(SqliteLedgerStore.decode_result("[[\"k\", \"x:1\"]]"))
