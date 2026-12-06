class_name SqliteLedgerStore
extends LedgerStore
## The persistent ledger store: LedgerStore's in-memory view backed by one
## SQLite file (docs/tech/ledger-schema.sql) through the vendored godot-sqlite
## GDExtension.
##
## - Every `apply` is one BEGIN IMMEDIATE ... COMMIT. The view only changes
##   after the COMMIT succeeded.
## - Every connection this class opens has foreign keys on (verified, not
##   assumed).
## - The file is held under SQLite's exclusive locking mode for the whole
##   session, so a second host on the same file is refused.
## - It fails closed: a file that is missing, empty, unreadable, locked,
##   corrupt or of another schema version is never repaired or reset. The
##   store comes back with `available == false` and `open_error` set, and
##   refuses every change. A new file is only created when the caller asks
##   for it, built beside the target and renamed into place.

enum Fail { NONE, UNSUPPORTED, MISSING, LOCKED, CORRUPT, SCHEMA, IO }

## Kind and text of the reason the store is unavailable. Never contains
## ledger data.
var open_failure: int = Fail.NONE
var open_error: String = ""
var path: String = ""
## Test hook: return true from persist_fault_hook.call("mid_transaction") to
## abort after the rows are written and before COMMIT.
var persist_fault_hook: Callable = Callable()

var _db: Variant = null


static func backend_present() -> bool:
	return ClassDB.class_exists("SQLite")


## The only way this class opens SQLite. Returns {"db": connection or null,
## "kind": Fail, "error": text}. Foreign keys are switched on and read back;
## with `lock` the connection takes SQLite's exclusive lock and keeps it.
static func connect_checked(db_path: String, lock: bool = true) -> Dictionary:
	if not backend_present():
		return {"db": null, "kind": Fail.UNSUPPORTED, "error": "the sqlite extension is not loaded"}
	var db: Variant = ClassDB.instantiate("SQLite")
	db.verbosity_level = 0
	db.default_extension = ""
	db.foreign_keys = true
	db.path = db_path
	if not db.open_db():
		return {"db": null, "kind": Fail.IO, "error": "cannot open the database file"}
	var steps: Array[String] = ["PRAGMA busy_timeout = 0"]
	if lock:
		steps.append_array(["PRAGMA locking_mode = EXCLUSIVE", "BEGIN EXCLUSIVE", "COMMIT"])
	steps.append_array(["PRAGMA synchronous = FULL", "PRAGMA foreign_keys = ON"])
	var fail: Dictionary = {}
	for step in steps:
		if not db.query(step):
			fail = _classify(String(db.error_message))
			break
	if fail.is_empty() and (not db.query("PRAGMA foreign_keys") or _first_int(db) != 1):
		fail = {"kind": Fail.IO, "error": "foreign keys could not be enabled"}
	if not fail.is_empty():
		db.close_db()
		fail["db"] = null
		return fail
	return {"db": db, "kind": Fail.NONE, "error": ""}


## Opens `db_path`. A missing file is only created when `create` is true.
## Always returns a store; check `available`.
static func open(db_path: String, create: bool = false) -> SqliteLedgerStore:
	var s := SqliteLedgerStore.new()
	s._open(db_path, create)
	return s


func close() -> void:
	if _db != null:
		if not bool(_db.get_autocommit()):
			_db.query("ROLLBACK")
		_db.close_db()
		_db = null
	available = false


## Test hook: runs one statement on the store's own connection.
func query_for_test(sql: String, bindings: Array = []) -> Array:
	if _db == null:
		return []
	var ok: bool = _db.query_with_bindings(sql, bindings) if bindings.size() > 0 else _db.query(sql)
	return (_db.query_result as Array).duplicate(true) if ok else []


# ---------------------------------------------------------------- open

func _fail_open(kind: int, text: String) -> void:
	available = false
	open_failure = kind
	open_error = text
	if _db != null:
		_db.close_db()
		_db = null


func _open(db_path: String, create: bool) -> void:
	available = false
	path = db_path
	t_max = SimScaling.T_MAX
	if not backend_present():
		_fail_open(Fail.UNSUPPORTED, "the sqlite extension is not loaded")
		return
	if db_path == "":
		_fail_open(Fail.MISSING, "no database path")
		return
	if not FileAccess.file_exists(db_path):
		if not create:
			_fail_open(Fail.MISSING, "the database file does not exist")
			return
		var made: Dictionary = _create_file(db_path)
		if int(made["kind"]) != Fail.NONE:
			_fail_open(int(made["kind"]), String(made["error"]))
			return
	else:
		var probe := FileAccess.open(db_path, FileAccess.READ)
		if probe == null:
			_fail_open(Fail.IO, "the database file cannot be read")
			return
		var empty: bool = probe.get_length() == 0
		probe.close()
		if empty:
			# A file this code created always carries the schema; an empty
			# one is damage, and is not silently turned into a new ledger.
			_fail_open(Fail.CORRUPT, "the database file is empty")
			return
	var conn: Dictionary = connect_checked(db_path, true)
	if conn["db"] == null:
		_fail_open(int(conn["kind"]), String(conn["error"]))
		return
	_db = conn["db"]
	var problem: String = _verify()
	if problem != "":
		_fail_open(Fail.SCHEMA if problem.begins_with("schema") else Fail.CORRUPT, problem)
		return
	problem = _load()
	if problem != "":
		_fail_open(Fail.CORRUPT, problem)
		return
	available = true
	open_failure = Fail.NONE
	open_error = ""


## Builds a new file beside the target and renames it into place, so the
## target either does not exist or is complete.
func _create_file(db_path: String) -> Dictionary:
	var tmp: String = db_path + ".new"
	if FileAccess.file_exists(tmp):
		# A leftover from an interrupted creation: only reuse the name when no
		# other host holds it.
		var old: Dictionary = connect_checked(tmp, true)
		if int(old["kind"]) == Fail.LOCKED:
			return {"kind": Fail.LOCKED, "error": "the database is in use by another host"}
		if old["db"] != null:
			old["db"].close_db()
		DirAccess.remove_absolute(tmp)
	DirAccess.remove_absolute(tmp + "-journal")
	var conn: Dictionary = connect_checked(tmp, true)
	if conn["db"] == null:
		return {"kind": int(conn["kind"]), "error": String(conn["error"])}
	var db: Variant = conn["db"]
	var ok: bool = db.query("BEGIN IMMEDIATE")
	for stmt in schema_statements():
		ok = ok and db.query(stmt)
	ok = ok and db.query("PRAGMA user_version = %d" % LedgerSchema.VERSION) and db.query("COMMIT")
	db.close_db()
	if not ok:
		DirAccess.remove_absolute(tmp)
		return {"kind": Fail.IO, "error": "the new database could not be built"}
	if FileAccess.file_exists(db_path):
		DirAccess.remove_absolute(tmp)
		return {"kind": Fail.LOCKED, "error": "the database was created by another host"}
	if DirAccess.rename_absolute(tmp, db_path) != OK:
		DirAccess.remove_absolute(tmp)
		return {"kind": Fail.IO, "error": "the new database could not be moved into place"}
	return {"kind": Fail.NONE, "error": ""}


## The schema file's statements, comments removed.
static func schema_statements() -> Array[String]:
	var lines: PackedStringArray = []
	for line in LedgerSchema.SQL.split("\n"):
		var cut: int = line.find("--")
		lines.append(line if cut < 0 else line.substr(0, cut))
	var out: Array[String] = []
	for stmt in "\n".join(lines).split(";"):
		var s: String = stmt.strip_edges()
		if s != "":
			out.append(s)
	return out


## Empty string when the file is the expected ledger, else the reason.
func _verify() -> String:
	if not _db.query("PRAGMA user_version"):
		return "the database file is unreadable"
	if _first_int(_db) != LedgerSchema.VERSION:
		return "schema version is not %d" % LedgerSchema.VERSION
	var mine: Array = _schema_rows(_db)
	var ref: Dictionary = connect_checked(":memory:", false)
	if ref["db"] == null:
		return "the schema could not be checked"
	var rdb: Variant = ref["db"]
	var built: bool = true
	for stmt in schema_statements():
		built = built and rdb.query(stmt)
	var want: Array = _schema_rows(rdb) if built else []
	rdb.close_db()
	if not built or want != mine:
		return "schema does not match the expected ledger schema"
	if not _db.query("PRAGMA quick_check"):
		return "the database file is damaged"
	var qc: Array = _db.query_result
	if qc.size() != 1 or String(qc[0].values()[0]) != "ok":
		return "the database file is damaged"
	if not _db.query("PRAGMA foreign_key_check") or (_db.query_result as Array).size() > 0:
		return "foreign key check failed"
	return ""


static func _schema_rows(db: Variant) -> Array:
	if not db.query("SELECT type, name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite%' ORDER BY name"):
		return []
	var rows: Array = []
	for r in (db.query_result as Array):
		rows.append([String(r["type"]), String(r["name"]), String(r["sql"])])
	return rows


static func _first_int(db: Variant) -> int:
	var rows: Array = db.query_result
	if rows.is_empty():
		return -1
	return int((rows[0] as Dictionary).values()[0])


static func _is_busy(msg: String) -> bool:
	var m: String = msg.to_lower()
	return m.contains("locked") or m.contains("busy")


## Maps a SQLite error text to a failure kind and a message that holds no
## ledger data.
static func _classify(msg: String) -> Dictionary:
	if _is_busy(msg):
		return {"kind": Fail.LOCKED, "error": "the database is in use by another host"}
	var m: String = msg.to_lower()
	if m.contains("not a database") or m.contains("malformed") or m.contains("corrupt") or m.contains("disk image"):
		return {"kind": Fail.CORRUPT, "error": "the database file is damaged"}
	return {"kind": Fail.IO, "error": "the database could not be used"}


## Reads the whole ledger into the in-memory view and cross-checks it.
## Returns "" or the reason it cannot be trusted.
func _load() -> String:
	var wrows: Variant = _rows("SELECT profile_id, mode, frozen, version FROM wallets")
	if wrows == null:
		return "wallets could not be read"
	for r in wrows:
		if not valid_profile(String(r["profile_id"])) or not valid_mode(String(r["mode"])):
			return "a wallet row is invalid"
		wallets[wallet_id(String(r["profile_id"]), String(r["mode"]))] = {"frozen": int(r["frozen"]) == 1, "version": int(r["version"])}
	var sums: Variant = _rows("SELECT account_key, SUM(amount) AS total FROM ledger_entries GROUP BY account_key")
	if sums == null:
		return "ledger entries could not be summed"
	for r in sums:
		balances[String(r["account_key"])] = int(r["total"])
	var unbalanced: Variant = _rows("SELECT tx_id FROM ledger_entries GROUP BY tx_id, currency HAVING SUM(amount) <> 0 LIMIT 1")
	if unbalanced == null or (unbalanced as Array).size() > 0:
		return "a ledger transaction does not balance"
	var stored: Variant = _rows("SELECT profile_id, mode, currency, balance FROM wallet_balances")
	if stored == null:
		return "wallet balances could not be read"
	var seen: Dictionary = {}
	for r in stored:
		var key: String = "W|%s|%s|%s" % [r["profile_id"], r["mode"], r["currency"]]
		seen[key] = true
		if int(balances.get(key, 0)) != int(r["balance"]):
			return "a wallet balance does not match its entries"
	for key in balances.keys():
		if String(key).begins_with("W|") and int(balances[key]) != 0 and not seen.has(key):
			return "a wallet balance is missing"
	var irows: Variant = _rows("SELECT item_uid, owner, mode, slot, base_id, tier, frozen, equipped, state FROM items")
	if irows == null:
		return "items could not be read"
	for r in irows:
		items[String(r["item_uid"])] = {
			"item_uid": String(r["item_uid"]), "owner": String(r["owner"]), "mode": String(r["mode"]),
			"slot": String(r["slot"]), "base_id": String(r["base_id"]), "tier": int(r["tier"]),
			"frozen": int(r["frozen"]) == 1, "equipped": int(r["equipped"]) == 1, "state": String(r["state"]),
		}
	var entries_by_tx: Dictionary = {}
	var erows: Variant = _rows("SELECT tx_id, mode, account_key, currency, amount FROM ledger_entries ORDER BY tx_id, seq")
	if erows == null:
		return "ledger entries could not be read"
	for r in erows:
		var parts: PackedStringArray = String(r["account_key"]).split("|")
		var entry: Dictionary = {"mode": String(r["mode"]), "currency": String(r["currency"]), "amount": int(r["amount"])}
		if parts.size() == 4 and parts[0] == "W":
			entry["kind"] = "W"
			entry["profile"] = parts[1]
		elif parts.size() == 3 and (parts[0] == "F" or parts[0] == "S"):
			entry["kind"] = parts[0]
			entry["profile"] = ""
		else:
			return "a ledger entry has an invalid account"
		if not entries_by_tx.has(String(r["tx_id"])):
			entries_by_tx[String(r["tx_id"])] = []
		(entries_by_tx[String(r["tx_id"])] as Array).append(entry)
	var trows: Variant = _rows("SELECT tx_id, kind, mode, tick, idempotency_key, payload, result FROM ledger_tx ORDER BY rowid")
	if trows == null:
		return "ledger transactions could not be read"
	var highest: int = 0
	for r in trows:
		var tx_id: String = String(r["tx_id"])
		if not tx_id.begins_with("tx-") or not tx_id.substr(3).is_valid_int():
			return "a transaction id is invalid"
		highest = maxi(highest, int(tx_id.substr(3)))
		var decoded: Variant = decode_result(String(r["result"]))
		if decoded == null:
			return "a stored result is invalid"
		var res: Dictionary = decoded
		res["tx_id"] = tx_id
		txs.append({
			"tx_id": tx_id, "kind": String(r["kind"]), "mode": String(r["mode"]), "tick": int(r["tick"]),
			"idem_key": String(r["idempotency_key"]), "entries": entries_by_tx.get(tx_id, []),
		})
		idem[String(r["idempotency_key"])] = {"payload": String(r["payload"]), "result": res}
	_next_tx = highest + 1
	write_count = txs.size()
	return ""


## Rows of a query as an Array, or null if the query failed.
func _rows(sql: String) -> Variant:
	if not _db.query(sql):
		return null
	return (_db.query_result as Array).duplicate(true)


# ---------------------------------------------------------------- results

## Results hold only ints, bools and strings. They are stored as a JSON array
## of [key, tagged value] pairs with ints as "i:123", so no number passes
## through a float.
static func encode_result(d: Dictionary) -> String:
	var pairs: Array = []
	for k in d.keys():
		var v: Variant = d[k]
		match typeof(v):
			TYPE_INT:
				pairs.append([String(k), "i:%d" % int(v)])
			TYPE_BOOL:
				pairs.append([String(k), "b:1" if bool(v) else "b:0"])
			TYPE_STRING, TYPE_STRING_NAME:
				pairs.append([String(k), "s:%s" % String(v)])
			_:
				return ""
	return JSON.stringify(pairs)


## The result dictionary, or null if the text is not a valid encoding.
static func decode_result(text: String) -> Variant:
	if text == "":
		return {}
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	var parsed: Variant = json.data
	if typeof(parsed) != TYPE_ARRAY:
		return null
	var out: Dictionary = {}
	for pair in (parsed as Array):
		if typeof(pair) != TYPE_ARRAY or (pair as Array).size() != 2:
			return null
		var key: String = String(pair[0])
		var tagged: String = String(pair[1])
		if tagged.begins_with("i:") and tagged.substr(2).is_valid_int():
			out[key] = tagged.substr(2).to_int()
		elif tagged == "b:1" or tagged == "b:0":
			out[key] = tagged == "b:1"
		elif tagged.begins_with("s:"):
			out[key] = tagged.substr(2)
		else:
			return null
	return out


# ---------------------------------------------------------------- writes

func _exec(sql: String, bindings: Array = []) -> bool:
	if _db == null:
		return false
	return _db.query_with_bindings(sql, bindings) if bindings.size() > 0 else _db.query(sql)


## A failed ROLLBACK leaves the connection in an unknown state: from then on
## the store is unavailable.
func _rollback() -> void:
	if _db != null and not _exec("ROLLBACK"):
		available = false


func _persist(tx: Dictionary, tx_id: String, entries: Array, staged: Dictionary, staged_items: Dictionary, touched: Dictionary, result: Dictionary) -> int:
	if _db == null:
		available = false
		return FAULT
	var encoded: String = encode_result(result)
	if encoded == "":
		return FAULT
	if not _exec("BEGIN IMMEDIATE"):
		return FAULT
	var ok: bool = _write_tx(tx, tx_id, entries, staged, staged_items, touched, encoded)
	if ok and persist_fault_hook.is_valid() and bool(persist_fault_hook.call("mid_transaction")):
		ok = false
	if not ok:
		_rollback()
		return FAULT
	if not _exec("COMMIT"):
		# Whether the transaction is durable is unknown: stop using the store.
		_rollback()
		available = false
		return FAULT
	return OK


func _write_tx(tx: Dictionary, tx_id: String, entries: Array, staged: Dictionary, staged_items: Dictionary, touched: Dictionary, encoded: String) -> bool:
	var mode: String = String(tx.get("mode", ""))
	if not _exec("INSERT INTO ledger_tx (tx_id, kind, mode, tick, utc, idempotency_key, payload, result) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
			[tx_id, String(tx.get("kind", "")), mode, int(tx.get("tick", 0)), int(Time.get_unix_time_from_system()),
			String(tx["idem_key"]), String(tx.get("payload", "")), encoded]):
		return false
	var seq: int = 0
	var wallet_keys: Dictionary = {}
	for e in entries:
		var key: String = account_key(e)
		if not _exec("INSERT INTO ledger_entries (tx_id, mode, seq, account_key, currency, amount) VALUES (?, ?, ?, ?, ?, ?)",
				[tx_id, String(e["mode"]), seq, key, String(e["currency"]), int(e["amount"])]):
			return false
		seq += 1
		if String(e["kind"]) == "W":
			wallet_keys[key] = e
	for key in wallet_keys.keys():
		var e2: Dictionary = wallet_keys[key]
		if not _exec("INSERT INTO wallet_balances (profile_id, mode, currency, balance) VALUES (?, ?, ?, ?) ON CONFLICT (profile_id, mode, currency) DO UPDATE SET balance = excluded.balance",
				[String(e2["profile"]), String(e2["mode"]), String(e2["currency"]), int(staged[key])]):
			return false
	for wid in touched.keys():
		var parts: PackedStringArray = String(wid).rsplit("|", true, 1)
		if not _exec("UPDATE wallets SET version = version + 1 WHERE profile_id = ? AND mode = ?", [parts[0], parts[1]]):
			return false
	for uid in staged_items.keys():
		var row: Dictionary = staged_items[uid]
		if not _exec("INSERT INTO items (item_uid, owner, mode, slot, base_id, tier, frozen, equipped, state) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (item_uid) DO UPDATE SET tier = excluded.tier, frozen = excluded.frozen, equipped = excluded.equipped, state = excluded.state",
				[String(row["item_uid"]), String(row["owner"]), String(row["mode"]), String(row["slot"]), String(row["base_id"]),
				int(row["tier"]), 1 if bool(row["frozen"]) else 0, 1 if bool(row.get("equipped", false)) else 0, String(row["state"])]):
			return false
	return true


func _persist_wallet(profile: String, mode: String, frozen: bool) -> bool:
	return _exec("INSERT INTO wallets (profile_id, mode, frozen) VALUES (?, ?, ?) ON CONFLICT (profile_id, mode) DO UPDATE SET frozen = excluded.frozen",
			[profile, mode, 1 if frozen else 0])


func _persist_item_flag(uid: String, flag: String, value: bool) -> bool:
	if flag != "frozen" and flag != "equipped":
		return false
	return _exec("UPDATE items SET %s = ? WHERE item_uid = ?" % flag, [1 if value else 0, uid])
