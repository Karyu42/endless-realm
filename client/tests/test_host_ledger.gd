extends GutTest
## S1 / S2 / S3: gear prices, the minimal ledger, single-step and batch
## tier-up as one atomic transaction, Hearth-only actions, equipped items.

const P: String = "profile-a"
const M: String = HostLedger.MODE_STANDARD


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _ledger() -> HostLedger:
	var l := HostLedger.new(_catalog())
	l.open_wallet(P, M)
	l.set_character_level(P, 1)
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
	assert_true(st.replay_of(HostLedger.idem_key(P, M, "req1")).is_empty())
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
	l.set_character_level(P, 50)
	var buy: Dictionary = l.vendor_buy(P, M, "v1", "weapon", "thorn", 8, "vb1")
	assert_true(buy["ok"])
	assert_eq(buy["glint"], 120)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 1013 - 120)
	assert_eq(l.persistent.items["v1"]["owner"], P)
	assert_eq(l.vendor_buy(P, M, "v2", "weapon", "thorn", 9, "vb2")["error"], "VENDOR_TIER")
	assert_eq(l.vendor_buy(P, M, "v3", "weapon", "thorn", 0, "vb3")["ok"], true)
	l.persistent.set_wallet_frozen(P, M, false)
	l.set_character_level("nobody", 1)
	var poor: Dictionary = l.vendor_buy("nobody", M, "v4", "weapon", "thorn", 0, "vb4")
	assert_false(poor["ok"])
	assert_false(l.persistent.items.has("v4"), "no item without payment")
	assert_eq(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "vb5")["error"], "DUPLICATE_ITEM")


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


func test_batch_cost_goldens_and_k_boundaries() -> void:
	var pr := GearPrices.new(_catalog().gear_tiers)
	assert_eq(pr.batch_max(), 1000)
	var ten: Dictionary = pr.batch_cost(0, 10)
	assert_true(ten["ok"])
	assert_eq(ten["dust"], 475)
	assert_eq(ten["glint"], 2375)
	assert_eq(ten["new_tier"], 10)
	var mid: Dictionary = pr.batch_cost(990, 10)
	assert_true(mid["ok"])
	assert_eq(mid["dust"], 49975)
	assert_eq(mid["glint"], 249875)
	assert_eq(mid["new_tier"], 1000)
	# Matches the sum of the ten individual steps, not a closed form.
	var dust: int = 0
	var glint: int = 0
	for t in range(991, 1001):
		dust += pr.tier_up_dust(t)
		glint += pr.tier_up_glint(t)
	assert_eq(dust, 49975)
	assert_eq(glint, 249875)
	assert_eq(pr.batch_cost(0, 0)["error"], "INVALID_STEPS")
	assert_eq(pr.batch_cost(0, -1)["error"], "INVALID_STEPS")
	assert_eq(pr.batch_cost(0, 1001)["error"], "INVALID_STEPS")
	assert_eq(pr.batch_cost(0, 9223372036854775807)["error"], "INVALID_STEPS")
	assert_eq(pr.batch_cost(pr.t_max(), 1)["error"], "TIER_MAX")
	assert_eq(pr.batch_cost(pr.t_max() - 5, 6)["error"], "TIER_MAX")
	assert_true(pr.batch_cost(pr.t_max() - 5, 5)["ok"])
	assert_eq(pr.batch_cost(-1, 1)["error"], "INVALID_ITEM")


func test_batch_tier_up_is_one_atomic_transaction() -> void:
	var l := _ledger()
	_fund(l, 475, 2375)
	l.register_item("b1", P, M, "weapon", "thorn", 0)
	var writes: int = l.persistent.write_count
	var txs: int = l.persistent.txs.size()
	var r: Dictionary = l.tier_up_batch(P, M, "b1", 10, "batch10")
	assert_true(r["ok"])
	assert_eq(r["new_tier"], 10)
	assert_eq(r["dust"], 475)
	assert_eq(r["glint"], 2375)
	assert_eq(r["k"], 10)
	assert_eq(l.persistent.items["b1"]["tier"], 10)
	assert_eq(l.balance(P, M, HostLedger.DUST), 0)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 0)
	assert_eq(l.persistent.write_count, writes + 1)
	assert_eq(l.persistent.txs.size(), txs + 1)
	# Replay is the same transaction; a different k is a conflict.
	var again: Dictionary = l.tier_up_batch(P, M, "b1", 10, "batch10")
	assert_true(again["replayed"])
	assert_eq(again["tx_id"], r["tx_id"])
	assert_eq(l.persistent.items["b1"]["tier"], 10)
	assert_eq(l.tier_up_batch(P, M, "b1", 9, "batch10")["error"], "IDEMPOTENCY_CONFLICT")
	# Goldens from mid-climb, still one write.
	_fund(l, 49975, 249875)
	l.register_item("b2", P, M, "armor", "ward", 990)
	assert_true(l.tier_up_batch(P, M, "b2", 10, "b990")["ok"])
	assert_eq(l.persistent.items["b2"]["tier"], 1000)
	assert_eq(l.balance(P, M, HostLedger.DUST), 0)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 0)


func test_batch_k_boundaries_and_fault_atomicity() -> void:
	var l := _ledger()
	_fund(l, 100000, 100000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	var writes: int = l.persistent.write_count
	assert_eq(l.tier_up_batch(P, M, "i1", 0, "k0")["error"], "INVALID_STEPS")
	assert_eq(l.tier_up_batch(P, M, "i1", -8, "kn")["error"], "INVALID_STEPS")
	assert_eq(l.tier_up_batch(P, M, "i1", 1001, "kbig")["error"], "INVALID_STEPS")
	assert_eq(l.tier_up_batch(P, M, "i1", 1 << 62, "khuge")["error"], "INVALID_STEPS")
	l.register_item("top", P, M, "weapon", "thorn", l.prices.t_max() - 1)
	writes = l.persistent.write_count
	assert_eq(l.tier_up_batch(P, M, "top", 2, "over")["error"], "TIER_MAX")
	assert_eq(l.persistent.items["i1"]["tier"], 0)
	assert_eq(l.persistent.items["top"]["tier"], l.prices.t_max() - 1)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 100000)
	assert_eq(l.persistent.write_count, writes)
	# A refused k is not recorded, so the same id can succeed later.
	assert_true(l.tier_up_batch(P, M, "i1", 2, "k0")["ok"])
	assert_eq(l.persistent.items["i1"]["tier"], 2)
	# Fault before commit rolls the whole batch back.
	l.register_item("i2", P, M, "weapon", "thorn", 0)
	var dust: int = l.balance(P, M, HostLedger.DUST)
	var glint: int = l.balance(P, M, HostLedger.GLINT)
	var st: LedgerStore = l.persistent
	st.fault_hook = func(_stage: String) -> bool: return true
	writes = st.write_count
	var faulted: Dictionary = l.tier_up_batch(P, M, "i2", 10, "fault10")
	assert_eq(faulted["error"], "FAULT")
	assert_eq(st.items["i2"]["tier"], 0)
	assert_eq(l.balance(P, M, HostLedger.DUST), dust)
	assert_eq(l.balance(P, M, HostLedger.GLINT), glint)
	assert_eq(st.write_count, writes)
	assert_true(st.replay_of(HostLedger.idem_key(P, M, "fault10")).is_empty())
	st.fault_hook = Callable()
	assert_true(l.tier_up_batch(P, M, "i2", 10, "fault10")["ok"])
	assert_eq(st.items["i2"]["tier"], 10)


func test_hearth_only_actions_are_refused_outside_the_hearth() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	l.register_item("i2", P, M, "armor", "ward", 1)
	l.register_item("i3", P, M, "charm", "ember_charm", 1)
	var writes: int = l.persistent.write_count
	assert_eq(l.tier_up(P, M, "i1", "h1", false, false)["error"], "COMMAND_NOT_ALLOWED")
	assert_eq(l.tier_up_batch(P, M, "i1", 3, "h2", false, false)["error"], "COMMAND_NOT_ALLOWED")
	assert_eq(l.salvage(P, M, "i2", "h3", false, false)["error"], "COMMAND_NOT_ALLOWED")
	assert_eq(l.sell(P, M, "i3", "h4", false, false)["error"], "COMMAND_NOT_ALLOWED")
	assert_eq(l.vendor_buy(P, M, "v9", "weapon", "thorn", 0, "h5", false, false)["error"], "COMMAND_NOT_ALLOWED")
	assert_eq(l.persistent.items["i1"]["tier"], 0)
	assert_eq(l.persistent.items["i2"]["state"], "LIVE")
	assert_eq(l.persistent.items["i3"]["state"], "LIVE")
	assert_false(l.persistent.items.has("v9"))
	assert_eq(l.balance(P, M, HostLedger.DUST), 1000)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 1000)
	assert_eq(l.persistent.write_count, writes)
	# Same request ids succeed once the player is in the Hearth.
	assert_true(l.tier_up(P, M, "i1", "h1")["ok"])
	assert_true(l.salvage(P, M, "i2", "h3")["ok"])
	assert_true(l.sell(P, M, "i3", "h4")["ok"])
	assert_true(l.vendor_buy(P, M, "v9", "weapon", "thorn", 0, "h5")["ok"])


func test_equipped_item_cannot_be_sold_or_salvaged_but_can_tier_up() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("eq1", P, M, "weapon", "thorn", 0)
	l.set_item_equipped("eq1", true)
	var writes: int = l.persistent.write_count
	assert_eq(l.salvage(P, M, "eq1", "e1")["error"], "ITEM_EQUIPPED")
	assert_eq(l.sell(P, M, "eq1", "e2")["error"], "ITEM_EQUIPPED")
	assert_eq(l.persistent.items["eq1"]["state"], "LIVE")
	assert_eq(l.persistent.items["eq1"]["tier"], 0)
	assert_eq(l.balance(P, M, HostLedger.DUST), 1000)
	assert_eq(l.balance(P, M, HostLedger.GLINT), 1000)
	assert_eq(l.persistent.write_count, writes)
	# Tier-up of an equipped item is allowed and leaves it equipped.
	var up: Dictionary = l.tier_up(P, M, "eq1", "e3")
	assert_true(up["ok"])
	assert_eq(l.persistent.items["eq1"]["tier"], 1)
	assert_true(l.persistent.items["eq1"]["equipped"])
	var batch: Dictionary = l.tier_up_batch(P, M, "eq1", 2, "e4")
	assert_true(batch["ok"])
	assert_eq(l.persistent.items["eq1"]["tier"], 3)
	assert_true(l.persistent.items["eq1"]["equipped"])
	# After unequipping, the earlier salvage id is free to succeed.
	l.set_item_equipped("eq1", false)
	assert_true(l.salvage(P, M, "eq1", "e1")["ok"])
	assert_eq(l.persistent.items["eq1"]["state"], "DESTROYED")
	assert_false(l.persistent.items["eq1"]["equipped"] or false)


func test_request_ids_share_one_space_across_commands() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	l.register_item("i2", P, M, "armor", "ward", 1)
	assert_true(l.tier_up(P, M, "i1", "shared")["ok"])
	var writes: int = l.persistent.write_count
	# The same id on a different command, or the same command with a
	# different payload, is a conflict and changes nothing.
	assert_eq(l.salvage(P, M, "i2", "shared")["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.sell(P, M, "i2", "shared")["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "shared")["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.grant(P, M, HostLedger.GLINT, 5, "shared")["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.tier_up(P, M, "i2", "shared")["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.persistent.items["i1"]["tier"], 1)
	assert_eq(l.persistent.items["i2"]["state"], "LIVE")
	assert_false(l.persistent.items.has("v1"))
	assert_eq(l.balance(P, M, HostLedger.GLINT), 1000 - 125)
	assert_eq(l.persistent.write_count, writes)
	# A fresh id still runs.
	assert_true(l.salvage(P, M, "i2", "other")["ok"])


func test_repeated_request_is_still_gated_by_zone() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	l.register_item("i2", P, M, "armor", "ward", 1)
	assert_true(l.tier_up(P, M, "i1", "r1")["ok"])
	assert_true(l.salvage(P, M, "i2", "r2")["ok"])
	assert_true(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "r3")["ok"])
	var writes: int = l.persistent.write_count
	var dust: int = l.balance(P, M, HostLedger.DUST)
	var glint: int = l.balance(P, M, HostLedger.GLINT)
	# A repeat of an accepted request is still refused when the command
	# is not allowed in the current zone, and it does not return the
	# earlier success.
	for result in [
		l.tier_up(P, M, "i1", "r1", false, false),
		l.salvage(P, M, "i2", "r2", false, false),
		l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "r3", false, false),
	]:
		assert_eq(result["error"], "COMMAND_NOT_ALLOWED")
		assert_eq(result["replayed"], false)
	assert_eq(l.persistent.items["i1"]["tier"], 1)
	assert_eq(l.persistent.items["i2"]["state"], "DESTROYED")
	assert_true(l.persistent.items.has("v1"))
	assert_eq(l.balance(P, M, HostLedger.DUST), dust)
	assert_eq(l.balance(P, M, HostLedger.GLINT), glint)
	assert_eq(l.persistent.write_count, writes)
	# The same requests still replay once the zone allows the command again.
	assert_true(l.tier_up(P, M, "i1", "r1")["replayed"])
	assert_true(l.salvage(P, M, "i2", "r2")["replayed"])
	assert_true(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "r3")["replayed"])


func test_mismatched_repeat_outside_the_hearth_stays_a_conflict() -> void:
	var l := _ledger()
	_fund(l, 1000, 1000)
	l.register_item("i1", P, M, "weapon", "thorn", 0)
	l.register_item("i2", P, M, "armor", "ward", 1)
	assert_true(l.tier_up(P, M, "i1", "m1")["ok"])
	assert_true(l.salvage(P, M, "i2", "m2")["ok"])
	var writes: int = l.persistent.write_count
	# A different payload or command under a used id is a conflict, and the
	# zone rule does not change that answer.
	assert_eq(l.tier_up(P, M, "i2", "m1", false, false)["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.tier_up_batch(P, M, "i1", 2, "m1", false, false)["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.sell(P, M, "i1", "m1", false, false)["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.salvage(P, M, "i1", "m2", false, false)["error"], "IDEMPOTENCY_CONFLICT")
	assert_eq(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "m2", false, false)["error"], "IDEMPOTENCY_CONFLICT")
	# An unused id outside the zone is still just not allowed.
	assert_eq(l.tier_up(P, M, "i1", "fresh", false, false)["error"], "COMMAND_NOT_ALLOWED")
	assert_eq(l.persistent.write_count, writes)


func test_idempotency_keys_are_unambiguous() -> void:
	var l := _ledger()
	# Fields that contain the old separator cannot be made to collide.
	assert_ne(HostLedger.idem_key("p", M, "x:STANDARD:y"), HostLedger.idem_key("p:STANDARD:x", M, "y"))
	assert_ne(HostLedger.idem_key("a:1", M, "b"), HostLedger.idem_key("a", M, "1:b"))
	assert_ne(HostLedger.idem_key("ab", M, "c"), HostLedger.idem_key("a", M, "bc"))
	assert_eq(HostLedger.idem_key("p", M, "r"), HostLedger.idem_key("p", M, "r"))
	var crafted: String = "p:STANDARD:x"
	assert_true(l.open_wallet("p", M))
	assert_true(l.open_wallet(crafted, M))
	assert_true(l.grant("p", M, HostLedger.GLINT, 5, "x:STANDARD:y")["ok"])
	var other: Dictionary = l.grant(crafted, M, HostLedger.GLINT, 7, "y")
	assert_true(other["ok"], "a different profile is never a repeat")
	assert_false(other["replayed"])
	assert_eq(l.balance(crafted, M, HostLedger.GLINT), 7)
	assert_eq(l.balance("p", M, HostLedger.GLINT), 5)


func test_idempotency_keys_tell_modes_apart() -> void:
	var seen: Dictionary = {}
	# Same profile and request id, different mode.
	assert_ne(HostLedger.idem_key("p", "STANDARD", "r"), HostLedger.idem_key("p", "HARDCORE", "r"))
	# The mode field is delimited like the others: moving characters between
	# the mode and the request id changes the key.
	assert_ne(HostLedger.idem_key("p", "a", "b|1:c"), HostLedger.idem_key("p", "a|5:b", "c"))
	assert_ne(HostLedger.idem_key("p", "ab", "c"), HostLedger.idem_key("p", "a", "bc"))
	assert_ne(HostLedger.idem_key("p", "", "ab"), HostLedger.idem_key("p", "a", "b"))
	assert_ne(HostLedger.idem_key("pa", "b", "c"), HostLedger.idem_key("p", "ab", "c"))
	# One pair per field: a key that left any single field without its own
	# length would let one of these pairs through.
	assert_ne(HostLedger.idem_key("x", "a", "1:b|c"), HostLedger.idem_key("x|1:a", "b", "c"))
	assert_ne(HostLedger.idem_key("x", "a|b", "c"), HostLedger.idem_key("x", "a", "b|c"))
	assert_ne(HostLedger.idem_key("x|a", "b", "c"), HostLedger.idem_key("x", "a|b", "c"))
	# Every triple over a small alphabet that includes the separators gets its
	# own key, so no field can be left without its own delimiter.
	var parts: Array[String] = ["", "a", "b", "|", ":", "1", "a|", "1:"]
	var triples: int = 0
	for p in parts:
		for m in parts:
			for r in parts:
				var k: String = HostLedger.idem_key(p, m, r)
				assert_false(seen.has(k), "key collision for [%s] [%s] [%s]" % [p, m, r])
				seen[k] = true
				triples += 1
	assert_eq(seen.size(), triples)


func _store_tx(mode: String, entries: Array, ops: Array = [], key: String = "x1") -> Dictionary:
	return {"kind": "TEST", "mode": mode, "tick": 0, "idem_key": key, "payload": key, "entries": entries, "item_ops": ops}


func _e(kind: String, profile: String, mode: String, amount: int) -> Dictionary:
	return {"kind": kind, "profile": profile, "mode": mode, "currency": HostLedger.GLINT, "amount": amount}


func test_store_keeps_each_transaction_inside_one_mode() -> void:
	var l := _ledger()
	l.open_wallet(P, HostLedger.MODE_HARDCORE)
	l.register_item("hi1", P, HostLedger.MODE_HARDCORE, "weapon", "thorn", 0)
	var st: LedgerStore = l.persistent
	var before: Dictionary = st.balances.duplicate(true)
	var writes: int = st.write_count
	# Balanced entries whose modes differ from each other or from the
	# transaction are refused, whichever way round they are.
	assert_eq(st.apply(_store_tx("STANDARD", [_e("F", "", "STANDARD", -5), _e("W", P, "HARDCORE", 5)])), LedgerStore.INVALID)
	assert_eq(st.apply(_store_tx("HARDCORE", [_e("F", "", "HARDCORE", -5), _e("W", P, "STANDARD", 5)], [], "x2")), LedgerStore.INVALID)
	assert_eq(st.apply(_store_tx("STANDARD", [_e("F", "", "HARDCORE", -5), _e("W", P, "HARDCORE", 5)], [], "x3")), LedgerStore.INVALID)
	# An unknown transaction mode is refused even when every entry agrees.
	assert_eq(st.apply(_store_tx("FOO", [_e("F", "", "FOO", -5), _e("W", P, "FOO", 5)], [], "x4")), LedgerStore.INVALID)
	# An item row can only be created or changed inside its own mode.
	var wrong_mode_item: Dictionary = {"item_uid": "hi2", "owner": P, "mode": "HARDCORE", "slot": "weapon", "base_id": "thorn", "tier": 0}
	assert_eq(st.apply(_store_tx("STANDARD", [], [{"op": "create", "item": wrong_mode_item}], "x5")), LedgerStore.INVALID)
	assert_eq(st.apply(_store_tx("STANDARD", [], [{"op": "set_tier", "uid": "hi1", "expect_tier": 0, "tier": 1}], "x6")), LedgerStore.INVALID)
	assert_eq(st.apply(_store_tx("STANDARD", [], [{"op": "destroy", "uid": "hi1", "expect_tier": 0}], "x7")), LedgerStore.INVALID)
	assert_eq(st.items["hi1"]["state"], "LIVE")
	assert_eq(st.items["hi1"]["tier"], 0)
	assert_eq(st.balances, before)
	assert_eq(st.write_count, writes, "refused transactions write nothing")
	# The same shapes inside one mode still work.
	assert_eq(st.apply(_store_tx("HARDCORE", [_e("F", "", "HARDCORE", -5), _e("W", P, "HARDCORE", 5)], [], "ok1")), LedgerStore.OK)
	assert_eq(st.wallet_balance(P, "HARDCORE", HostLedger.GLINT), 5)
	assert_eq(st.wallet_balance(P, "STANDARD", HostLedger.GLINT), 0)


func test_store_refuses_unknown_entry_kinds_and_unsafe_profile_ids() -> void:
	var l := _ledger()
	var st: LedgerStore = l.persistent
	var bad_kind: Dictionary = {"kind": "Z", "profile": "", "mode": "STANDARD", "currency": HostLedger.GLINT, "amount": 0}
	assert_eq(st.apply(_store_tx("STANDARD", [bad_kind], [], "k1")), LedgerStore.INVALID)
	assert_eq(st.apply(_store_tx("STANDARD", [_e("F", "", "STANDARD", -1), _e("W", "a|b", "STANDARD", 1)], [], "k2")), LedgerStore.INVALID)
	assert_eq(st.apply(_store_tx("STANDARD", [_e("F", "", "STANDARD", -1), _e("W", "", "STANDARD", 1)], [], "k3")), LedgerStore.INVALID)


func test_ledger_accepts_only_the_two_known_modes() -> void:
	var l := _ledger()
	for bad in ["FOO", "", "standard", "STANDARD ", "HARDCORE|STANDARD"]:
		assert_false(l.open_wallet(P, bad), "mode '%s'" % bad)
		assert_false(l.persistent.wallets.has(LedgerStore.wallet_id(P, bad)))
		assert_eq(l.grant(P, bad, HostLedger.GLINT, 5, "bm1")["error"], "INVALID_REQUEST")
		assert_eq(l.register_item("bi", P, bad, "weapon", "thorn", 0), LedgerStore.INVALID)
		assert_eq(l.tier_up(P, bad, "bi", "bm2")["error"], "INVALID_REQUEST")
		assert_eq(l.tier_up_batch(P, bad, "bi", 2, "bm3")["error"], "INVALID_REQUEST")
		assert_eq(l.salvage(P, bad, "bi", "bm4")["error"], "INVALID_REQUEST")
		assert_eq(l.sell(P, bad, "bi", "bm5")["error"], "INVALID_REQUEST")
		assert_eq(l.vendor_buy(P, bad, "bv", "weapon", "thorn", 0, "bm6")["error"], "INVALID_REQUEST")
		assert_eq(l.balance(P, bad, HostLedger.GLINT), 0)
	assert_eq(l.persistent.write_count, 0)
	assert_true(l.open_wallet(P, HostLedger.MODE_HARDCORE))
	assert_true(l.grant(P, HostLedger.MODE_HARDCORE, HostLedger.GLINT, 5, "gm1")["ok"])
	# Profile ids that could collide with the account key separator are refused.
	assert_false(l.open_wallet("a|b", M))
	assert_false(l.open_wallet("", M))
	assert_eq(l.grant("a|b", M, HostLedger.GLINT, 5, "gm2")["error"], "INVALID_REQUEST")


func test_vendor_level_comes_from_the_host_record_only() -> void:
	var l := HostLedger.new(_catalog())
	l.open_wallet(P, M)
	_fund(l, 0, 1000)
	# No level recorded by the host: refused, never assumed.
	assert_eq(l.vendor_buy(P, M, "v1", "weapon", "thorn", 0, "lv1")["error"], "INVALID_REQUEST")
	assert_false(l.persistent.items.has("v1"))
	# The entry point takes no level argument at all.
	for m in l.get_method_list():
		if String(m["name"]) == "vendor_buy":
			for a in m["args"]:
				assert_false(String(a["name"]) in ["lp", "level", "character_level"], "no level parameter")
	# Level 1 allows T0 only; the recorded level, not the request, bounds the offer.
	l.set_character_level(P, 1)
	assert_eq(l.vendor_buy(P, M, "v2", "weapon", "thorn", 8, "lv2")["error"], "VENDOR_TIER")
	assert_true(l.vendor_buy(P, M, "v3", "weapon", "thorn", 0, "lv3")["ok"])
	# The host raising its own record changes the answer; another profile is unaffected.
	l.set_character_level(P, 50)
	assert_true(l.vendor_buy(P, M, "v4", "weapon", "thorn", 8, "lv4")["ok"])
	l.open_wallet("other", M)
	assert_eq(l.character_level("other"), 0)
	assert_eq(l.vendor_buy("other", M, "v5", "weapon", "thorn", 0, "lv5")["error"], "INVALID_REQUEST")
	# Offers outside the known slots are refused.
	assert_eq(l.vendor_buy(P, M, "v6", "ring", "thorn", 0, "lv6")["error"], "INVALID_ITEM")
	# A recorded level is capped like any other level.
	l.set_character_level(P, 9223372036854775807)
	assert_eq(l.character_level(P), SimScaling.E_MAX)
	l.set_character_level(P, -4)
	assert_eq(l.character_level(P), 1)
