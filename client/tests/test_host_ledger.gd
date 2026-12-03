extends GutTest
## S1 / S2: gear prices in integer units, the minimal ledger, single-step
## tier-up as one atomic transaction, idempotency, session-only wallets.

const P: String = "profile-a"
const M: String = HostLedger.MODE_STANDARD


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _ledger() -> HostLedger:
	var l := HostLedger.new(_catalog())
	l.open_wallet(P, M)
	return l


func _fund(l: HostLedger, dust: int, glint: int, use_session: bool = false) -> void:
	if dust > 0:
		assert_true(l.grant(P, M, HostLedger.DUST, dust, "fd%d" % dust, use_session)["ok"])
	if glint > 0:
		assert_true(l.grant(P, M, HostLedger.GLINT, glint, "fg%d" % glint, use_session)["ok"])


func test_price_goldens() -> void:
	var pr := GearPrices.new(_catalog().gear_tiers)
	assert_eq([pr.salvage_dust(0), pr.salvage_dust(2), pr.salvage_dust(5), pr.salvage_dust(1000)], [5, 8, 11, 1255])
	assert_eq([pr.sell_glint(1), pr.sell_glint(1000)], [13, 2510])
	assert_eq(pr.vendor_glint(1000), 10040)
	assert_eq([pr.tier_up_dust(1), pr.tier_up_glint(1)], [25, 125])
	assert_eq([pr.tier_up_dust(20), pr.tier_up_glint(20)], [120, 600])
	assert_eq([pr.tier_up_dust(1000), pr.tier_up_glint(1000)], [5020, 25100])
	# content §4.4 salvage T0-T5 and tier-up T1-T5.
	var salv: Array = []
	for t in range(6):
		salv.append(pr.salvage_dust(t))
	assert_eq(salv, [5, 6, 8, 9, 10, 11])
	var tu: Array = []
	for t in range(1, 6):
		tu.append("%d/%d" % [pr.tier_up_dust(t), pr.tier_up_glint(t)])
	assert_eq(tu, ["25/125", "30/150", "35/175", "40/200", "45/225"])


func test_price_boundaries_and_refusals() -> void:
	var pr := GearPrices.new(_catalog().gear_tiers)
	var tm: int = pr.t_max()
	assert_eq(tm, 250000)
	assert_eq(pr.tier_up_glint(tm), 6250100)
	assert_eq(pr.tier_up_dust(tm), 1250020)
	assert_eq(pr.salvage_dust(tm), 312505, "(5 x 6250100 + 50) div 100, half-up")
	assert_eq(pr.vendor_glint(tm), 2500040)
	assert_eq(pr.tier_up_glint(tm + 1), -1)
	assert_eq(pr.sell_glint(-1), -1)
	assert_eq(pr.tier_up_glint(0), -1, "a step into T0 does not exist")
	assert_eq(pr.salvage_dust(9223372036854775807), -1)


func test_cumulative_cost_and_invariants() -> void:
	var pr := GearPrices.new(_catalog().gear_tiers)
	var dust: int = 0
	var glint: int = 0
	for t in range(1, 2001):
		dust += pr.tier_up_dust(t)
		glint += pr.tier_up_glint(t)
		assert_eq(glint, 100 * t + 25 * t * (t + 1) / 2)
		assert_eq(dust, 20 * t + 5 * t * (t + 1) / 2)
		assert_lt(pr.sell_glint(t), pr.vendor_glint(t))
		assert_lt(pr.sell_glint(t), pr.tier_up_glint(t))
		assert_lt(pr.salvage_dust(t), pr.tier_up_dust(t))
	# Whole climb to T_MAX in int64.
	var total: int = 0
	for t in range(1, pr.t_max() + 1):
		total += pr.tier_up_glint(t)
	assert_eq(total, 781278125000)


func test_kill_glint_is_integer_ceil() -> void:
	var cat := _catalog()
	var loot: LootTables = cat.loot
	for e in range(1, 3001):
		var want: int = (100 + 5 * (e - 1) + 99) / 100
		assert_eq(loot.glint_for_kill(e, "normal", cat.scaling), want, "E=%d" % e)
		assert_eq(loot.glint_for_kill(e, "boss", cat.scaling), want * 30)
	assert_eq(loot.glint_for_kill(SimScaling.E_MAX, "boss", cat.scaling), ((5000095 + 99) / 100) * 30)


func test_tier_up_debits_and_conserves() -> void:
	var l := _ledger()
	_fund(l, 1000, 5000)
	l.register_item("i1", P, M, "armor", "ward", 0)
	var r: Dictionary = l.tier_up(P, M, "i1", "req1")
	assert_true(r["ok"])
	assert_eq(r["new_tier"], 1)
	assert_eq(l.balance(P, M, HostLedger.DUST), 1000 - 25)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 5000 - 125)
	# Double entry: the sink holds exactly what the wallet lost.
	assert_eq(l.persistent.balances["S|STANDARD|GLINT"], 125)
	assert_eq(l.persistent.balances["S|STANDARD|ECHO_DUST"], 25)
	var last: Dictionary = l.persistent.txs.back()
	var sums: Dictionary = {}
	for e in last["entries"]:
		sums[e["currency"]] = int(sums.get(e["currency"], 0)) + int(e["amount"])
	assert_eq(sums, {"ECHO_DUST": 0, "GLINT": 0})


func test_insufficient_funds_changes_nothing() -> void:
	var l := _ledger()
	_fund(l, 24, 125)  # one Dust short for T0 -> T1
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	var writes: int = l.persistent.write_count
	var r: Dictionary = l.tier_up(P, M, "i1", "req1")
	assert_false(r["ok"])
	assert_eq(r["error"], "INSUFFICIENT_FUNDS")
	assert_eq(l.persistent.items["i1"]["tier"], 0)
	assert_eq(l.balance(P, M, HostLedger.DUST), 24)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 125, "no partial Glint debit")
	assert_eq(l.persistent.write_count, writes)
	# A refused request is not recorded, so the same id works once funded.
	_fund(l, 1, 0)
	assert_true(l.tier_up(P, M, "i1", "req1")["ok"])


func test_exact_funds_succeed_one_short_of_either_currency_fails() -> void:
	var l := _ledger()
	_fund(l, 25, 124)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	assert_eq(l.tier_up(P, M, "i1", "a")["error"], "INSUFFICIENT_FUNDS")
	_fund(l, 0, 1)
	var r: Dictionary = l.tier_up(P, M, "i1", "a")
	assert_true(r["ok"])
	assert_eq(l.balance(P, M, HostLedger.DUST), 0)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 0)


func test_t_max_refusal_and_last_step() -> void:
	var l := _ledger()
	var pr: GearPrices = l.prices
	l.register_item("top", P, M, "weapon", "thorn", pr.t_max())
	l.register_item("last", P, M, "weapon", "thorn", pr.t_max() - 1)
	_fund(l, 1250020, 6250100)
	var writes: int = l.persistent.write_count
	var r: Dictionary = l.tier_up(P, M, "top", "x1")
	assert_eq(r["error"], "TIER_MAX")
	assert_eq(l.persistent.write_count, writes)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 6250100)
	var ok: Dictionary = l.tier_up(P, M, "last", "x2")
	assert_true(ok["ok"])
	assert_eq(ok["new_tier"], 250000)
	assert_eq(ok["glint"], 6250100)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 0)
	assert_eq(l.tier_up(P, M, "last", "x3")["error"], "TIER_MAX")
	# A stored tier outside the range is refused, not wrapped.
	assert_eq(l.register_item("bad", P, M, "weapon", "thorn", 250001), LedgerStore.TIER_RANGE)
	assert_eq(l.register_item("neg", P, M, "weapon", "thorn", -1), LedgerStore.TIER_RANGE)


func test_fault_before_commit_leaves_no_partial_state() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	var st: LedgerStore = l.persistent
	st.fault_hook = func(_stage: String) -> bool: return true
	var writes: int = st.write_count
	var r: Dictionary = l.tier_up(P, M, "i1", "req1")
	assert_eq(r["error"], "FAULT")
	assert_eq(st.items["i1"]["tier"], 0)
	assert_eq(l.balance(P, M, HostLedger.DUST), 1000)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 1000)
	assert_false(st.balances.has("S|STANDARD|GLINT"), "no sink entry either")
	assert_eq(st.write_count, writes)
	assert_true(st.replay_of("TIER_UP:%s:%s:req1" % [P, M]).is_empty())
	st.fault_hook = Callable()
	assert_true(l.tier_up(P, M, "i1", "req1")["ok"])


func test_double_submit_is_idempotent() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	var first: Dictionary = l.tier_up(P, M, "i1", "same")
	var writes: int = l.persistent.write_count
	var again: Dictionary = l.tier_up(P, M, "i1", "same")
	assert_true(again["ok"])
	assert_true(again["replayed"])
	assert_eq(again["tx_id"], first["tx_id"])
	assert_eq(again["new_tier"], 1)
	assert_eq(l.persistent.items["i1"]["tier"], 1, "one step, not two")
	assert_eq(l.balance(P, M, HostLedger.GLINT), 1000 - 125)
	assert_eq(l.persistent.write_count, writes)
	# The same id for a different item is refused, not replayed.
	l.register_item("i2", P, M, "weapon", "thorn", 0)
	assert_eq(l.tier_up(P, M, "i2", "same")["error"], "IDEMPOTENCY_CONFLICT")
	# A new id is a real second step.
	assert_true(l.tier_up(P, M, "i1", "other")["ok"])
	assert_eq(l.persistent.items["i1"]["tier"], 2)


func test_ownership_mode_and_frozen_refusals() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	l.open_wallet("other", M)
	assert_eq(l.tier_up("other", M, "i1", "r1")["error"], "NOT_OWNER")
	assert_eq(l.tier_up("other", M, "nope", "r2")["error"], "NOT_OWNER", "unknown looks the same")
	assert_eq(l.tier_up(P, HostLedger.MODE_HARDCORE, "i1", "r3")["error"], "NOT_OWNER")
	l.persistent.set_item_frozen("i1", true)
	assert_eq(l.tier_up(P, M, "i1", "r4")["error"], "FROZEN")
	l.persistent.set_item_frozen("i1", false)
	l.persistent.set_wallet_frozen(P, M, true)
	assert_eq(l.tier_up(P, M, "i1", "r5")["error"], "FROZEN")
	assert_eq(l.persistent.items["i1"]["tier"], 0)
	assert_eq(l.tier_up(P, M, "i1", "")["error"], "INVALID_REQUEST")
	assert_eq(l.tier_up(P, M, "i1", "x".repeat(65))["error"], "INVALID_REQUEST")


func test_wallet_overflow_is_refused_not_wrapped() -> void:
	var l := _ledger()
	var big: int = 1 << 58
	for i in range(31):
		assert_true(l.grant(P, M, HostLedger.GLINT, big, "g%d" % i)["ok"])
	var before: int = l.balance(P, M, HostLedger.GLINT)
	assert_eq(before, 31 * big)
	var writes: int = l.persistent.write_count
	var over: Dictionary = l.grant(P, M, HostLedger.GLINT, big, "g31")
	assert_eq(over["error"], "WALLET_FULL")
	assert_eq(l.balance(P, M, HostLedger.GLINT), before)
	assert_eq(l.persistent.write_count, writes)
	# An amount above the per-entry bound is refused up front.
	assert_eq(l.grant(P, M, HostLedger.GLINT, big + 1, "huge")["error"], "INVALID_REQUEST")
	assert_eq(l.grant(P, M, HostLedger.GLINT, -5, "neg")["error"], "INVALID_REQUEST")
	assert_eq(l.grant(P, M, HostLedger.GLINT, 0, "zero")["error"], "INVALID_REQUEST")


func test_salvage_sell_and_vendor_flows() -> void:
	var l := _ledger()
	l.register_item("s1", P, M, "armor", "ward", 5)
	var sv: Dictionary = l.salvage(P, M, "s1", "sv1")
	assert_eq(sv["amount"], 11)
	assert_eq(l.balance(P, M, HostLedger.DUST), 11)
	assert_eq(l.persistent.items["s1"]["state"], "DESTROYED")
	assert_eq(l.persistent.balances["F|STANDARD|ECHO_DUST"], -11)
	assert_eq(l.salvage(P, M, "s1", "sv1")["replayed"], true)
	assert_eq(l.balance(P, M, HostLedger.DUST), 11, "double salvage pays once")
	assert_eq(l.salvage(P, M, "s1", "sv2")["error"], "NOT_OWNER", "already destroyed")
	l.register_item("s2", P, M, "weapon", "thorn", 1)
	assert_eq(l.sell(P, M, "s2", "se1")["amount"], 13)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 13)
	# Vendor: Lp 50 -> T* 10 -> up to T8. Price 40 + 10T.
	_fund(l, 0, 1000)
	var buy: Dictionary = l.vendor_buy(P, M, "v1", "weapon", "thorn", 8, 50, "vb1")
	assert_true(buy["ok"])
	assert_eq(buy["glint"], 120)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 1013 - 120)
	assert_eq(l.persistent.items["v1"]["owner"], P)
	assert_eq(l.vendor_buy(P, M, "v2", "weapon", "thorn", 9, 50, "vb2")["error"], "VENDOR_TIER")
	assert_eq(l.vendor_buy(P, M, "v3", "weapon", "thorn", 0, 1, "vb3")["ok"], true)
	l.persistent.set_wallet_frozen(P, M, false)
	var poor: Dictionary = l.vendor_buy("nobody", M, "v4", "weapon", "thorn", 0, 1, "vb4")
	assert_false(poor["ok"])
	assert_false(l.persistent.items.has("v4"), "no item without payment")
	assert_eq(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, 1, "vb5")["error"], "DUPLICATE_ITEM")


func test_session_wallet_never_writes_the_persistent_ledger() -> void:
	var l := HostLedger.new(_catalog())
	l.open_wallet("conn-7", M, true)
	_fund_session(l)
	l.register_item("si", "conn-7", M, "weapon", "thorn", 0, true)
	var r: Dictionary = l.tier_up("conn-7", M, "si", "r1", true)
	assert_true(r["ok"])
	assert_true(l.salvage("conn-7", M, "si", "r2", true)["ok"])
	assert_eq(l.balance("conn-7", M, HostLedger.DUST, true), 1000 - 25 + 6)
	assert_gt(l.session.write_count, 0)
	assert_false(l.session.persistent)
	assert_eq(l.persistent.write_count, 0)
	assert_true(l.persistent.balances.is_empty())
	assert_true(l.persistent.items.is_empty())
	assert_true(l.persistent.txs.is_empty())
	assert_true(l.persistent.idem.is_empty())
	assert_true(l.persistent.wallets.is_empty())
	# A session profile id is not a persistent wallet.
	assert_eq(l.balance("conn-7", M, HostLedger.DUST, false), 0)
	assert_eq(l.tier_up("conn-7", M, "si", "r3", false)["error"], "NOT_OWNER")


func _fund_session(l: HostLedger) -> void:
	assert_true(l.grant("conn-7", M, HostLedger.DUST, 1000, "gd", true)["ok"])
	assert_true(l.grant("conn-7", M, HostLedger.GLINT, 1000, "gg", true)["ok"])
