class_name LedgerStore
extends RefCounted
## Reference ledger store: balances, item rows, the double-entry log and
## idempotency records. One `apply` is one all-or-nothing transaction: every
## check runs against staged copies and the store is only touched at the
## final commit step. SqliteLedgerStore (docs/tech/ledger-schema.sql) extends
## this class: it keeps the same in-memory view and writes each `apply`
## through `_persist` as one BEGIN IMMEDIATE transaction before the view
## changes. This in-memory store stays the one the tests use.
## All amounts are int64; there is no float anywhere in this file.

const OK: int = 0
const INVALID: int = 1
const UNBALANCED: int = 2
const NO_WALLET: int = 3
const FROZEN: int = 4
const INSUFFICIENT_FUNDS: int = 5
const WALLET_FULL: int = 6
const UNKNOWN_ITEM: int = 7
const ITEM_CHANGED: int = 8
const DUPLICATE_ITEM: int = 9
const TIER_RANGE: int = 10
const FAULT: int = 11

const MODE_STANDARD: String = "STANDARD"
const MODE_HARDCORE: String = "HARDCORE"
const MAX_ID_LEN: int = 64
const MAX_ENTRIES: int = 16
const MAX_ITEM_OPS: int = 4
## Per-entry bound so a sum of MAX_ENTRIES entries can never wrap.
const ENTRY_LIMIT: int = 1 << 58

## true for the host's persistent ledger; false for session-only wallets.
var persistent: bool = true
var t_max: int = SimScaling.T_MAX
## Number of committed transactions (the "write" count).
var write_count: int = 0
var balances: Dictionary = {}  # account key -> int
var wallets: Dictionary = {}  # "profile|mode" -> {frozen: bool, version: int}
var items: Dictionary = {}  # item_uid -> {owner, mode, slot, base_id, tier, frozen, state}
var txs: Array[Dictionary] = []
var idem: Dictionary = {}  # idempotency key -> {payload, result}
## false once the backing storage failed or could not be opened. An
## unavailable store refuses every change and the host refuses ledger commands.
var available: bool = true
## Test hook: return true from fault_hook.call("before_commit") to abort.
var fault_hook: Callable = Callable()
var _next_tx: int = 1


static func valid_mode(mode: String) -> bool:
	return mode == MODE_STANDARD or mode == MODE_HARDCORE


## Profile ids key accounts as "kind|profile|mode|currency", so they must be
## non-empty, bounded and free of the separator.
static func valid_profile(profile: String) -> bool:
	return profile != "" and profile.length() <= MAX_ID_LEN and not profile.contains("|")


static func wallet_id(profile: String, mode: String) -> String:
	return "%s|%s" % [profile, mode]


static func account_key(e: Dictionary) -> String:
	var kind: String = String(e["kind"])
	if kind == "W":
		return "W|%s|%s|%s" % [e["profile"], e["mode"], e["currency"]]
	return "%s|%s|%s" % [kind, e["mode"], e["currency"]]


func ensure_wallet(profile: String, mode: String) -> void:
	if not available or not valid_mode(mode) or not valid_profile(profile):
		return
	var wid: String = wallet_id(profile, mode)
	if not wallets.has(wid):
		if not _persist_wallet(profile, mode, false):
			return
		wallets[wid] = {"frozen": false, "version": 0}


func set_wallet_frozen(profile: String, mode: String, frozen: bool) -> void:
	ensure_wallet(profile, mode)
	var wid: String = wallet_id(profile, mode)
	if wallets.has(wid) and _persist_wallet(profile, mode, frozen):
		wallets[wid]["frozen"] = frozen


func set_item_frozen(uid: String, frozen: bool) -> void:
	if items.has(uid) and _persist_item_flag(uid, "frozen", frozen):
		items[uid]["frozen"] = frozen


func set_item_equipped(uid: String, equipped: bool) -> void:
	if items.has(uid) and _persist_item_flag(uid, "equipped", equipped):
		items[uid]["equipped"] = equipped


## Storage hooks. The in-memory store has nothing to write; a backing store
## returns false (and marks itself unavailable if its state is unknown) when
## the write did not happen, and the view is then left unchanged.
func _persist_wallet(_profile: String, _mode: String, _frozen: bool) -> bool:
	return true


func _persist_item_flag(_uid: String, _flag: String, _value: bool) -> bool:
	return true


## Writes one staged transaction. Called after every check passed and before
## the in-memory view changes; returns OK or FAULT. `staged` maps account key
## -> new balance, `staged_items` item uid -> new row, `touched` is the set of
## wallet ids whose version rises.
func _persist(_tx: Dictionary, _tx_id: String, _entries: Array, _staged: Dictionary, _staged_items: Dictionary, _touched: Dictionary, _result: Dictionary) -> int:
	return OK


func balance_of(e: Dictionary) -> int:
	return int(balances.get(account_key(e), 0))


func wallet_balance(profile: String, mode: String, currency: String) -> int:
	return int(balances.get("W|%s|%s|%s" % [profile, mode, currency], 0))


func replay_of(key: String) -> Dictionary:
	return idem.get(key, {})


## tx: {kind, mode, tick, idem_key, payload, result, entries, item_ops}.
## entries: [{kind: "W"|"F"|"S", profile, mode, currency, amount}].
## item_ops: {op: "create", item} | {op: "set_tier", uid, expect_tier, tier}
##           | {op: "destroy", uid, expect_tier}.
func apply(tx: Dictionary) -> int:
	if not available:
		return FAULT
	var entries: Array = tx.get("entries", [])
	var ops: Array = tx.get("item_ops", [])
	if entries.size() > MAX_ENTRIES or ops.size() > MAX_ITEM_OPS:
		return INVALID
	# A transaction lives in exactly one mode. Every entry and every item row
	# it touches must carry that same mode, so no transaction can move value
	# or items between modes, balanced or not.
	var tx_mode: String = String(tx.get("mode", ""))
	if not valid_mode(tx_mode):
		return INVALID
	for e in entries:
		if String(e.get("mode", "")) != tx_mode:
			return INVALID
		var ekind: String = String(e.get("kind", ""))
		if ekind != "W" and ekind != "F" and ekind != "S":
			return INVALID
		if ekind == "W" and not valid_profile(String(e.get("profile", ""))):
			return INVALID
	for op0 in ops:
		if String(op0.get("op", "")) == "create" and String((op0["item"] as Dictionary).get("mode", "")) != tx_mode:
			return INVALID
	var sums: Dictionary = {}
	for e in entries:
		var amt: int = int(e["amount"])
		if amt > ENTRY_LIMIT or amt < -ENTRY_LIMIT:
			return INVALID
		var cur: String = String(e["currency"])
		sums[cur] = int(sums.get(cur, 0)) + amt
	for cur in sums.keys():
		if int(sums[cur]) != 0:
			return UNBALANCED
	# Stage balances.
	var staged: Dictionary = {}
	var touched_wallets: Dictionary = {}
	for e in entries:
		var key: String = account_key(e)
		var have: int = int(staged.get(key, balances.get(key, 0)))
		var amt2: int = int(e["amount"])
		if String(e["kind"]) == "W":
			var wid: String = wallet_id(String(e["profile"]), String(e["mode"]))
			if not wallets.has(wid):
				return NO_WALLET
			if bool(wallets[wid]["frozen"]):
				return FROZEN
			if amt2 < 0 and have < -amt2:
				return INSUFFICIENT_FUNDS
			touched_wallets[wid] = true
		if amt2 > 0 and have > Int64Math.MAX - amt2:
			return WALLET_FULL
		if amt2 < 0 and have < -Int64Math.MAX - amt2:
			return WALLET_FULL
		staged[key] = have + amt2
	# Stage item rows.
	var staged_items: Dictionary = {}
	for op in ops:
		var kind: String = String(op["op"])
		if kind == "create":
			var item: Dictionary = (op["item"] as Dictionary).duplicate(true)
			var uid: String = String(item["item_uid"])
			if items.has(uid) or staged_items.has(uid):
				return DUPLICATE_ITEM
			var t: int = int(item["tier"])
			if t < 0 or t > t_max:
				return TIER_RANGE
			item["frozen"] = false
			item["state"] = "LIVE"
			if not item.has("equipped"):
				item["equipped"] = false
			staged_items[uid] = item
			continue
		var uid2: String = String(op["uid"])
		var row: Dictionary = {}
		if staged_items.has(uid2):
			row = staged_items[uid2]
		elif items.has(uid2):
			row = (items[uid2] as Dictionary).duplicate(true)
		if row.is_empty() or String(row["state"]) != "LIVE":
			return UNKNOWN_ITEM
		if String(row["mode"]) != tx_mode:
			return INVALID
		if bool(row["frozen"]):
			return FROZEN
		if int(row["tier"]) != int(op["expect_tier"]):
			return ITEM_CHANGED
		if kind == "set_tier":
			var nt: int = int(op["tier"])
			if nt < 0 or nt > t_max:
				return TIER_RANGE
			row["tier"] = nt
		elif kind == "destroy":
			row["state"] = "DESTROYED"
		else:
			return INVALID
		staged_items[uid2] = row
	if fault_hook.is_valid() and bool(fault_hook.call("before_commit")):
		return FAULT
	var tx_id: String = "tx-%d" % _next_tx
	var res: Dictionary = (tx.get("result", {}) as Dictionary).duplicate(true)
	res["tx_id"] = tx_id
	# Storage first: if the write fails the view is untouched.
	var persisted: int = _persist(tx, tx_id, entries, staged, staged_items, touched_wallets, res)
	if persisted != OK:
		return persisted
	# Commit: the only place the in-memory view changes.
	for key in staged.keys():
		balances[key] = staged[key]
	for uid3 in staged_items.keys():
		items[uid3] = staged_items[uid3]
	for wid2 in touched_wallets.keys():
		wallets[wid2]["version"] = int(wallets[wid2]["version"]) + 1
	_next_tx += 1
	txs.append({
		"tx_id": tx_id,
		"kind": String(tx.get("kind", "")),
		"mode": String(tx.get("mode", "")),
		"tick": int(tx.get("tick", 0)),
		"idem_key": String(tx.get("idem_key", "")),
		"entries": entries.duplicate(true),
	})
	idem[String(tx["idem_key"])] = {"payload": String(tx.get("payload", "")), "result": res}
	write_count += 1
	return OK
