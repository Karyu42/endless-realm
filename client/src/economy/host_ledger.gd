class_name HostLedger
extends RefCounted
## Minimal host ledger (ledger-design.md §2, §3): per-(profile, mode) wallets,
## double-entry transactions, and the gear flows that use them: tier-up,
## salvage, sell and vendor purchase. Amounts are whole int64 units.
##
## Two stores: `persistent` (the host's SQLite-backed ledger) and `session`
## (session-only wallets for remote players before #50: in memory, never
## written to the persistent store, discarded with the session).

const OK: int = LedgerStore.OK
const NOT_OWNER: int = 101
const INVALID_REQUEST: int = 102
const TIER_MAX: int = 103
const IDEMPOTENCY_CONFLICT: int = 104
const VENDOR_TIER: int = 105
const INVALID_ITEM: int = 106
const INVALID_STEPS: int = 107
const COMMAND_NOT_ALLOWED: int = 108
const ITEM_EQUIPPED: int = 109
const MODE_STANDARD: String = LedgerStore.MODE_STANDARD
const MODE_HARDCORE: String = LedgerStore.MODE_HARDCORE
const GLINT: String = "GLINT"
const DUST: String = "ECHO_DUST"
const MAX_REQUEST_ID_LEN: int = 64
## New-character grant (onboarding SE-1): T0 weapon, armor and charm, equipped.
const STARTER_KIT_KIND: String = "ONBOARD_GRANT"
## The one idempotency id per (profile, mode): a retry or a rejoin repeats it.
const STARTER_KIT_REQUEST_ID: String = "starter-kit"
const STARTER_KIT_PAYLOAD: String = "starter_kit"
const STARTER_KIT_TIER: int = 0
const STARTER_KIT_SLOTS: Array[String] = ["weapon", "armor", "charm"]

var persistent: LedgerStore = LedgerStore.new()
var session: LedgerStore = LedgerStore.new()
var prices: GearPrices
var scaling: SimScaling
## Item ids for the starter kit come from the loot data (weapon per class,
## armor, charm), never from a request.
var loot: LootTables
## Host tick stamped on transactions.
var tick: int = 0
## Character levels the host reads from its own sim, profile -> Lp. Only the
## host writes this (set_character_level); no request field reaches it.
var _character_levels: Dictionary = {}


func _init(catalog: DataCatalog) -> void:
	prices = GearPrices.new(catalog.gear_tiers)
	scaling = catalog.scaling
	loot = catalog.loot
	session.persistent = false
	persistent.t_max = prices.t_max()
	session.t_max = prices.t_max()


static func code_name(code: int) -> String:
	match code:
		LedgerStore.OK: return "OK"
		LedgerStore.INVALID: return "INVALID_REQUEST"
		LedgerStore.UNBALANCED: return "UNBALANCED"
		LedgerStore.NO_WALLET: return "NO_WALLET"
		LedgerStore.FROZEN: return "FROZEN"
		LedgerStore.INSUFFICIENT_FUNDS: return "INSUFFICIENT_FUNDS"
		LedgerStore.WALLET_FULL: return "WALLET_FULL"
		LedgerStore.UNKNOWN_ITEM: return "UNKNOWN_ITEM"
		LedgerStore.ITEM_CHANGED: return "ITEM_CHANGED"
		LedgerStore.DUPLICATE_ITEM: return "DUPLICATE_ITEM"
		LedgerStore.TIER_RANGE: return "INVALID_ITEM"
		LedgerStore.FAULT: return "FAULT"
		NOT_OWNER: return "NOT_OWNER"
		INVALID_REQUEST: return "INVALID_REQUEST"
		TIER_MAX: return "TIER_MAX"
		IDEMPOTENCY_CONFLICT: return "IDEMPOTENCY_CONFLICT"
		VENDOR_TIER: return "VENDOR_TIER"
		INVALID_ITEM: return "INVALID_ITEM"
		INVALID_STEPS: return "INVALID_STEPS"
		COMMAND_NOT_ALLOWED: return "COMMAND_NOT_ALLOWED"
		ITEM_EQUIPPED: return "ITEM_EQUIPPED"
	return "UNKNOWN"


func store_for(use_session: bool) -> LedgerStore:
	return session if use_session else persistent


## Swaps in a backing store for the persistent ledger (SqliteLedgerStore). The
## in-memory store stays the default and is what the tests use.
func use_persistent(store: LedgerStore) -> void:
	persistent = store
	persistent.t_max = prices.t_max()


## False when a store failed or could not be opened. The host refuses every
## ledger command then; nothing is retried or reset behind its back.
func available() -> bool:
	return persistent.available and session.available


func close() -> void:
	if persistent.has_method("close"):
		persistent.call("close")


## True when the profile id and mode are acceptable (STANDARD or HARDCORE only).
static func valid_scope(profile: String, mode: String) -> bool:
	return LedgerStore.valid_profile(profile) and LedgerStore.valid_mode(mode)


func open_wallet(profile: String, mode: String, use_session: bool = false) -> bool:
	if not store_for(use_session).available or not valid_scope(profile, mode):
		return false
	store_for(use_session).ensure_wallet(profile, mode)
	return true


func balance(profile: String, mode: String, currency: String, use_session: bool = false) -> int:
	if not valid_scope(profile, mode):
		return 0
	return store_for(use_session).wallet_balance(profile, mode, currency)


## Host-only: record the character's level from the host's own sim. vendor_buy
## reads it; a request never supplies a level.
func set_character_level(profile: String, level: int) -> void:
	if not LedgerStore.valid_profile(profile):
		return
	_character_levels[profile] = maxi(1, Int64Math.cap_level(level))


func character_level(profile: String) -> int:
	return int(_character_levels.get(profile, 0))


## Faucet -> wallet. Stand-in for banking until pending accounts exist.
func grant(profile: String, mode: String, currency: String, amount: int, request_id: String, use_session: bool = false) -> Dictionary:
	if not store_for(use_session).available:
		return _fail(LedgerStore.FAULT)
	if amount <= 0 or not _valid_request(request_id) or not valid_scope(profile, mode):
		return _fail(INVALID_REQUEST)
	var entries: Array = [_entry("F", "", mode, currency, -amount), _entry("W", profile, mode, currency, amount)]
	return _run("BANK", profile, mode, request_id, "grant|%s|%d" % [currency, amount], entries, [], {}, use_session)


## Adds an item row owned by a wallet's profile (no currency moves).
func register_item(uid: String, profile: String, mode: String, slot: String, base_id: String, tier: int, use_session: bool = false, equipped: bool = false) -> int:
	if not store_for(use_session).available:
		return LedgerStore.FAULT
	if not valid_scope(profile, mode):
		return LedgerStore.INVALID
	var st: LedgerStore = store_for(use_session)
	var item: Dictionary = {"item_uid": uid, "owner": profile, "mode": mode, "slot": slot, "base_id": base_id, "tier": tier, "equipped": equipped}
	return st.apply({"kind": "ITEM_ADD", "mode": mode, "tick": tick, "idem_key": "add:%s" % uid, "payload": uid, "entries": [], "item_ops": [{"op": "create", "item": item}]})


func set_item_equipped(uid: String, equipped: bool, use_session: bool = false) -> void:
	store_for(use_session).set_item_equipped(uid, equipped)



func _valid_request(request_id: String) -> bool:
	return request_id != "" and request_id.length() <= MAX_REQUEST_ID_LEN


## One id space per (profile, mode) in a given store, across every command
## type. Reusing an id with a different command or payload is a conflict.
func _idem_key(profile: String, mode: String, request_id: String) -> String:
	return idem_key(profile, mode, request_id)


## Each field is length-prefixed, so no two different (profile, mode,
## request id) triples can produce the same key whatever characters the
## fields contain.
static func idem_key(profile: String, mode: String, request_id: String) -> String:
	return "%d:%s|%d:%s|%d:%s" % [profile.length(), profile, mode.length(), mode, request_id.length(), request_id]


## A repeat of an applied request returns the stored result and changes
## nothing, but only when the command is still allowed. The same id for a
## different command or payload is refused.
func _replay(st: LedgerStore, profile: String, mode: String, request_id: String, payload: String, in_hearth: bool) -> Dictionary:
	var rec: Dictionary = st.replay_of(_idem_key(profile, mode, request_id))
	if rec.is_empty():
		return {}
	if String(rec["payload"]) != payload:
		return _fail(IDEMPOTENCY_CONFLICT)
	if not in_hearth:
		return _fail(COMMAND_NOT_ALLOWED)
	var res: Dictionary = (rec["result"] as Dictionary).duplicate(true)
	res["replayed"] = true
	return res


func _fail(code: int) -> Dictionary:
	return {"ok": false, "code": code, "error": code_name(code), "replayed": false}


func _run(kind: String, profile: String, mode: String, request_id: String, payload: String, entries: Array, ops: Array, result: Dictionary, use_session: bool) -> Dictionary:
	var st: LedgerStore = store_for(use_session)
	var existing: Dictionary = st.replay_of(_idem_key(profile, mode, request_id))
	if not existing.is_empty():
		if String(existing["payload"]) != payload:
			return _fail(IDEMPOTENCY_CONFLICT)
		var replayed: Dictionary = (existing["result"] as Dictionary).duplicate(true)
		replayed["ok"] = true
		replayed["replayed"] = true
		return replayed
	# Wallets are created only on an explicit open_wallet.
	var code: int = st.apply({
		"kind": kind, "mode": mode, "tick": tick,
		"idem_key": _idem_key(profile, mode, request_id),
		"payload": payload, "entries": entries, "item_ops": ops, "result": result,
	})
	if code != LedgerStore.OK:
		return _fail(code)
	var rec: Dictionary = st.replay_of(_idem_key(profile, mode, request_id))
	var res: Dictionary = (rec["result"] as Dictionary).duplicate(true)
	res["ok"] = true
	res["replayed"] = false
	return res


## The starter kit for a class as [{slot, base_id}] in slot order, read from
## the loot data. Empty when the class or any of the three ids is missing:
## the grant then refuses rather than hand out a partial kit.
func starter_kit_items(class_id: String) -> Array:
	if loot == null:
		return []
	var w: Variant = loot.weapons.get(class_id, null)
	if not (w is Dictionary):
		return []
	var weapon_id: String = String((w as Dictionary).get("id", ""))
	var ids: Array[String] = [weapon_id, loot.armor_id, loot.charm_id]
	var out: Array = []
	for i in range(STARTER_KIT_SLOTS.size()):
		if ids[i] == "":
			return []
		out.append({"slot": STARTER_KIT_SLOTS[i], "base_id": ids[i]})
	return out


## Item uid of one starter-kit slot. Fixed per (profile, mode, slot), so a
## second grant could never create a second copy even without the idempotency
## record.
static func starter_item_uid(profile: String, mode: String, slot: String) -> String:
	return "starter-%s-%s-%s" % [profile, mode.to_lower(), slot]


func has_starter_kit(profile: String, mode: String, use_session: bool = false) -> bool:
	if not valid_scope(profile, mode):
		return false
	return not store_for(use_session).replay_of(_idem_key(profile, mode, STARTER_KIT_REQUEST_ID)).is_empty()


## New-character grant: the three T0 items, already equipped and banked, in
## one all-or-nothing transaction. No currency moves, so the wallet stays at
## 0 Glint, Echo Dust and Riftstone. Idempotent per (profile, mode): a repeat
## returns the stored result with replayed = true and changes nothing, even
## if the class passed differs (the kit is not re-granted on a class change).
func grant_starter_kit(profile: String, mode: String, class_id: String, use_session: bool = false) -> Dictionary:
	if not valid_scope(profile, mode):
		return _fail(INVALID_REQUEST)
	var st: LedgerStore = store_for(use_session)
	var replay: Dictionary = _replay(st, profile, mode, STARTER_KIT_REQUEST_ID, STARTER_KIT_PAYLOAD, true)
	if not replay.is_empty():
		return replay
	var kit: Array = starter_kit_items(class_id)
	if kit.is_empty():
		return _fail(INVALID_ITEM)
	var ops: Array = []
	var uids: Array = []
	for entry in kit:
		var uid: String = starter_item_uid(profile, mode, String(entry["slot"]))
		uids.append(uid)
		ops.append({"op": "create", "item": {
			"item_uid": uid, "owner": profile, "mode": mode, "slot": String(entry["slot"]),
			"base_id": String(entry["base_id"]), "tier": STARTER_KIT_TIER, "equipped": true}})
	# The wallet row exists before the transaction; it holds no balance.
	st.ensure_wallet(profile, mode)
	if bool(st.wallets[LedgerStore.wallet_id(profile, mode)]["frozen"]):
		return _fail(LedgerStore.FROZEN)
	var result: Dictionary = {"ok": true, "item_uids": uids}
	return _run(STARTER_KIT_KIND, profile, mode, STARTER_KIT_REQUEST_ID, STARTER_KIT_PAYLOAD, [], ops, result, use_session)


## Single-step tier-up. Equipped items are allowed. Hearth-only for v0.1.
func tier_up(profile: String, mode: String, item_uid: String, request_id: String, use_session: bool = false, in_hearth: bool = true) -> Dictionary:
	return tier_up_batch(profile, mode, item_uid, 1, request_id, use_session, in_hearth)


## k steps in one transaction. k is checked before any cost or tier+k math.
func tier_up_batch(profile: String, mode: String, item_uid: String, k: int, request_id: String, use_session: bool = false, in_hearth: bool = true) -> Dictionary:
	if not store_for(use_session).available:
		return _fail(LedgerStore.FAULT)
	if not _valid_request(request_id) or not valid_scope(profile, mode):
		return _fail(INVALID_REQUEST)
	var st: LedgerStore = store_for(use_session)
	var payload: String = "tier_up|%s|%d" % [item_uid, k]
	var replay: Dictionary = _replay(st, profile, mode, request_id, payload, in_hearth)
	if not replay.is_empty():
		return replay
	if not in_hearth:
		return _fail(COMMAND_NOT_ALLOWED)
	# k is checked before the item is read, and before any tier+k or cost.
	if k < 1 or k > prices.batch_max():
		return _fail(INVALID_STEPS)
	var item: Dictionary = _owned_item(st, profile, mode, item_uid)
	if item.is_empty():
		return _fail(NOT_OWNER)
	if bool(item["frozen"]):
		return _fail(LedgerStore.FROZEN)
	var tier: int = int(item["tier"])
	var cost: Dictionary = prices.batch_cost(tier, k)
	if not bool(cost["ok"]):
		return _fail(_error_code(String(cost["error"])))
	var dust: int = int(cost["dust"])
	var glint: int = int(cost["glint"])
	var into: int = int(cost["new_tier"])
	var entries: Array = [
		_entry("W", profile, mode, DUST, -dust), _entry("S", "", mode, DUST, dust),
		_entry("W", profile, mode, GLINT, -glint), _entry("S", "", mode, GLINT, glint),
	]
	var ops: Array = [{"op": "set_tier", "uid": item_uid, "expect_tier": tier, "tier": into}]
	var result: Dictionary = {"ok": true, "new_tier": into, "dust": dust, "glint": glint, "k": k}
	return _run("TIER_UP", profile, mode, request_id, payload, entries, ops, result, use_session)


## Item destroyed, Dust paid by the faucet.
func salvage(profile: String, mode: String, item_uid: String, request_id: String, use_session: bool = false, in_hearth: bool = true) -> Dictionary:
	return _liquidate("SALVAGE", DUST, profile, mode, item_uid, request_id, use_session, in_hearth)


## Item destroyed, Glint paid by the faucet.
func sell(profile: String, mode: String, item_uid: String, request_id: String, use_session: bool = false, in_hearth: bool = true) -> Dictionary:
	return _liquidate("SELL", GLINT, profile, mode, item_uid, request_id, use_session, in_hearth)


const VENDOR_SLOTS: Array[String] = ["weapon", "armor", "charm"]


## Buys a vendor item (new uid and offer chosen by the host) for Glint. The
## level that bounds the offer is the one the host recorded for this profile
## with set_character_level; there is no level argument.
func vendor_buy(profile: String, mode: String, new_uid: String, slot: String, base_id: String, tier: int, request_id: String, use_session: bool = false, in_hearth: bool = true) -> Dictionary:
	if not store_for(use_session).available:
		return _fail(LedgerStore.FAULT)
	if not _valid_request(request_id) or new_uid == "" or not valid_scope(profile, mode):
		return _fail(INVALID_REQUEST)
	if not VENDOR_SLOTS.has(slot) or base_id == "":
		return _fail(INVALID_ITEM)
	var lp: int = character_level(profile)
	if lp < 1:
		# The host never recorded a level for this profile: refuse, never guess.
		return _fail(INVALID_REQUEST)
	var st: LedgerStore = store_for(use_session)
	var payload: String = "vendor|%s|%s|%s|%d" % [new_uid, slot, base_id, tier]
	var replay: Dictionary = _replay(st, profile, mode, request_id, payload, in_hearth)
	if not replay.is_empty():
		return replay
	if not in_hearth:
		return _fail(COMMAND_NOT_ALLOWED)
	if not prices.in_range(tier):
		return _fail(INVALID_ITEM)
	if tier > prices.vendor_max_tier(lp, scaling):
		return _fail(VENDOR_TIER)
	var price: int = prices.vendor_glint(tier)
	var item: Dictionary = {"item_uid": new_uid, "owner": profile, "mode": mode, "slot": slot, "base_id": base_id, "tier": tier}
	var entries: Array = [_entry("W", profile, mode, GLINT, -price), _entry("S", "", mode, GLINT, price)]
	var result: Dictionary = {"ok": true, "glint": price, "tier": tier}
	return _run("VENDOR", profile, mode, request_id, payload, entries, [{"op": "create", "item": item}], result, use_session)


func _liquidate(kind: String, currency: String, profile: String, mode: String, item_uid: String, request_id: String, use_session: bool, in_hearth: bool = true) -> Dictionary:
	if not store_for(use_session).available:
		return _fail(LedgerStore.FAULT)
	if not _valid_request(request_id) or not valid_scope(profile, mode):
		return _fail(INVALID_REQUEST)
	var st: LedgerStore = store_for(use_session)
	var payload: String = "%s|%s" % [kind, item_uid]
	var replay: Dictionary = _replay(st, profile, mode, request_id, payload, in_hearth)
	if not replay.is_empty():
		return replay
	if not in_hearth:
		return _fail(COMMAND_NOT_ALLOWED)
	var item: Dictionary = _owned_item(st, profile, mode, item_uid)
	if item.is_empty():
		return _fail(NOT_OWNER)
	if bool(item.get("equipped", false)):
		return _fail(ITEM_EQUIPPED)
	if bool(item["frozen"]):
		return _fail(LedgerStore.FROZEN)
	var tier: int = int(item["tier"])
	var amount: int = prices.salvage_dust(tier) if kind == "SALVAGE" else prices.sell_glint(tier)
	if amount < 0:
		return _fail(INVALID_ITEM)
	var entries: Array = [_entry("F", "", mode, currency, -amount), _entry("W", profile, mode, currency, amount)]
	var ops: Array = [{"op": "destroy", "uid": item_uid, "expect_tier": tier}]
	var result: Dictionary = {"ok": true, "currency": currency, "amount": amount}
	return _run(kind, profile, mode, request_id, payload, entries, ops, result, use_session)


func _owned_item(st: LedgerStore, profile: String, mode: String, uid: String) -> Dictionary:
	var item: Dictionary = st.items.get(uid, {})
	# Unknown, destroyed, someone else's, or the other mode: one answer.
	if item.is_empty() or String(item["state"]) != "LIVE":
		return {}
	if String(item["owner"]) != profile or String(item["mode"]) != mode:
		return {}
	return item



func _entry(kind: String, profile: String, mode: String, currency: String, amount: int) -> Dictionary:
	return {"kind": kind, "profile": profile, "mode": mode, "currency": currency, "amount": amount}


func _error_code(name: String) -> int:
	match name:
		"INVALID_STEPS":
			return INVALID_STEPS
		"TIER_MAX":
			return TIER_MAX
		"INVALID_ITEM":
			return INVALID_ITEM
		"INSUFFICIENT_FUNDS":
			return LedgerStore.INSUFFICIENT_FUNDS
	return INVALID_REQUEST


