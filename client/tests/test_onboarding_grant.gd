extends GutTest
## Onboarding SE-1: the new-character grant. One all-or-nothing ledger
## transaction: the three T0 items equipped, a 0 wallet, once per character.

const M: String = HostLedger.MODE_STANDARD
const H: String = HostLedger.MODE_HARDCORE
const P: String = "player-7"
const SLOTS: Array = ["weapon", "armor", "charm"]
const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _ledger() -> HostLedger:
	return HostLedger.new(DataCatalog.load_default())


func _new_host() -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.instance_seed = 5
	host.emitter_count = 0
	assert_eq(host.start(), OK)
	return host


func _owned(st: LedgerStore, profile: String) -> Array:
	var out: Array = []
	for uid in st.items.keys():
		if String(st.items[uid]["owner"]) == profile:
			out.append(uid)
	out.sort()
	return out


func _balances(l: HostLedger, profile: String, mode: String, use_session: bool = false) -> Array:
	return [l.balance(profile, mode, HostLedger.GLINT, use_session),
			l.balance(profile, mode, HostLedger.DUST, use_session),
			l.balance(profile, mode, "RIFTSTONE", use_session)]


func test_grant_creates_three_equipped_t0_items_and_a_zero_wallet() -> void:
	var l := _ledger()
	assert_true(l.open_wallet(P, M))
	var r: Dictionary = l.grant_starter_kit(P, M, "thornguard")
	assert_true(r["ok"], str(r))
	assert_false(r["replayed"])
	var st: LedgerStore = l.persistent
	assert_eq(_owned(st, P).size(), 3)
	var by_slot: Dictionary = {}
	for uid in _owned(st, P):
		var it: Dictionary = st.items[uid]
		by_slot[String(it["slot"])] = it
		assert_eq(int(it["tier"]), 0, "T0")
		assert_true(bool(it["equipped"]), "equipped: %s" % uid)
		assert_eq(String(it["state"]), "LIVE")
		assert_eq(String(it["mode"]), M)
		assert_false(bool(it["frozen"]))
	assert_eq(by_slot.keys().size(), 3)
	for s in SLOTS:
		assert_true(by_slot.has(s), "slot %s" % s)
	assert_eq(_balances(l, P, M), [0, 0, 0], "wallet is 0 Glint / Dust / Riftstone")
	assert_eq(_balances(l, P, H), [0, 0, 0])
	assert_eq(st.write_count, 1, "one transaction")
	assert_eq(st.txs.size(), 1)
	assert_eq(String(st.txs[0]["kind"]), "ONBOARD_GRANT")
	assert_eq((st.txs[0]["entries"] as Array).size(), 0, "no currency moves")
	# The record is stored under the length-prefixed key, not "profile:mode:id".
	var key: String = HostLedger.idem_key(P, M, HostLedger.STARTER_KIT_REQUEST_ID)
	assert_false(st.replay_of(key).is_empty())
	assert_true(st.replay_of("%s:%s:%s" % [P, M, HostLedger.STARTER_KIT_REQUEST_ID]).is_empty())


func test_item_ids_come_from_the_data_for_every_class() -> void:
	var cat := DataCatalog.load_default()
	var l := HostLedger.new(cat)
	var n: int = 0
	for cid in cat.loot.weapons.keys():
		n += 1
		var profile: String = "p-%s" % cid
		l.open_wallet(profile, M)
		assert_true(l.grant_starter_kit(profile, M, String(cid))["ok"], cid)
		var weapon: Dictionary = l.persistent.items[HostLedger.starter_item_uid(profile, M, "weapon")]
		assert_eq(String(weapon["base_id"]), String((cat.loot.weapons[cid] as Dictionary)["id"]))
		assert_eq(String(l.persistent.items[HostLedger.starter_item_uid(profile, M, "armor")]["base_id"]), cat.loot.armor_id)
		assert_eq(String(l.persistent.items[HostLedger.starter_item_uid(profile, M, "charm")]["base_id"]), cat.loot.charm_id)
	assert_gt(n, 0)
	assert_ne(cat.loot.armor_id, "")
	assert_ne(cat.loot.charm_id, "")


func test_grant_is_idempotent_per_character() -> void:
	var l := _ledger()
	l.open_wallet(P, M)
	assert_true(l.grant_starter_kit(P, M, "thornguard")["ok"])
	var st: LedgerStore = l.persistent
	var before: Dictionary = st.items.duplicate(true)
	var writes: int = st.write_count
	for i in range(3):
		var again: Dictionary = l.grant_starter_kit(P, M, "thornguard")
		assert_true(again["ok"])
		assert_true(again["replayed"], "a retry replays the stored result")
	# A different class on a later call never adds a second kit.
	var other: Dictionary = l.grant_starter_kit(P, M, "gleamwright")
	assert_true(other["ok"] and other["replayed"])
	assert_eq(st.write_count, writes)
	assert_eq(st.items, before)
	assert_eq(_owned(st, P).size(), 3)
	assert_true(l.has_starter_kit(P, M))


func test_a_failed_grant_grants_nothing_and_can_be_retried() -> void:
	var l := _ledger()
	l.open_wallet(P, M)
	var st: LedgerStore = l.persistent
	st.fault_hook = func(_stage: String) -> bool: return true
	var r: Dictionary = l.grant_starter_kit(P, M, "thornguard")
	assert_false(r["ok"])
	assert_eq(r["error"], "FAULT")
	assert_eq(st.items.size(), 0, "no item rows")
	assert_eq(st.write_count, 0)
	assert_eq(st.txs.size(), 0)
	assert_eq(_balances(l, P, M), [0, 0, 0])
	assert_false(l.has_starter_kit(P, M), "no idempotency record is left")
	st.fault_hook = Callable()
	var ok: Dictionary = l.grant_starter_kit(P, M, "thornguard")
	assert_true(ok["ok"])
	assert_false(ok["replayed"], "the retry after a failure grants")
	assert_eq(_owned(st, P).size(), 3)


func test_an_unknown_class_or_missing_data_grants_nothing() -> void:
	var l := _ledger()
	l.open_wallet(P, M)
	for bad in ["", "nobody", "THORNGUARD", "x".repeat(200), "thorn|guard"]:
		var r: Dictionary = l.grant_starter_kit(P, M, bad)
		assert_false(r["ok"], "class '%s'" % bad)
		assert_eq(r["error"], "INVALID_ITEM")
	assert_eq(l.persistent.items.size(), 0)
	assert_eq(l.persistent.write_count, 0)
	# Missing armor data: no partial kit.
	var broken := _ledger()
	broken.open_wallet(P, M)
	broken.loot.armor_id = ""
	assert_false(broken.grant_starter_kit(P, M, "thornguard")["ok"])
	assert_eq(broken.persistent.items.size(), 0)
	broken.loot.armor_id = "wardweave"
	broken.loot.charm_id = ""
	assert_false(broken.grant_starter_kit(P, M, "thornguard")["ok"])
	assert_eq(broken.persistent.items.size(), 0)
	var no_loot := _ledger()
	no_loot.loot = null
	assert_false(no_loot.grant_starter_kit(P, M, "thornguard")["ok"])


func test_mode_checks_apply_standard_and_hardcore_only() -> void:
	var l := _ledger()
	for bad in ["FOO", "", "standard", "Standard"]:
		var r: Dictionary = l.grant_starter_kit(P, bad, "thornguard")
		assert_false(r["ok"], "mode '%s'" % bad)
		assert_eq(r["error"], "INVALID_REQUEST")
	assert_false(l.grant_starter_kit("", M, "thornguard")["ok"], "empty profile")
	assert_false(l.grant_starter_kit("a|b", M, "thornguard")["ok"], "separator in profile")
	assert_false(l.grant_starter_kit("x".repeat(65), M, "thornguard")["ok"], "profile too long")
	assert_eq(l.persistent.items.size(), 0)
	assert_true(l.grant_starter_kit(P, H, "thornguard")["ok"], "Hardcore is a valid mode")
	var st: LedgerStore = l.persistent
	for uid in _owned(st, P):
		assert_eq(String(st.items[uid]["mode"]), H)
	# Modes do not share a kit: a Standard character of the same profile still gets its own.
	assert_true(l.grant_starter_kit(P, M, "thornguard")["ok"])
	assert_eq(_owned(st, P).size(), 6, "three per mode")
	assert_eq(_balances(l, P, H), [0, 0, 0])


func test_a_frozen_wallet_gets_no_kit() -> void:
	var l := _ledger()
	l.open_wallet(P, M)
	l.persistent.set_wallet_frozen(P, M, true)
	var r: Dictionary = l.grant_starter_kit(P, M, "thornguard")
	assert_false(r["ok"])
	assert_eq(r["error"], "FROZEN")
	assert_eq(l.persistent.items.size(), 0)


func test_session_and_persistent_stores_stay_separate() -> void:
	var l := _ledger()
	assert_true(l.grant_starter_kit(P, M, "thornguard", true)["ok"])
	assert_eq(l.session.items.size(), 3)
	assert_eq(l.persistent.items.size(), 0)
	assert_eq(l.persistent.write_count, 0)
	assert_true(l.has_starter_kit(P, M, true))
	assert_false(l.has_starter_kit(P, M, false))


func test_starter_items_are_ordinary_t0_gear() -> void:
	# Equipped starter gear can be tiered up and sold only after unequip rules
	# of the ledger: the equipped flag blocks selling, like any equipped item.
	var l := _ledger()
	l.open_wallet(P, M)
	l.set_character_level(P, 1)
	l.grant_starter_kit(P, M, "thornguard")
	var uid: String = HostLedger.starter_item_uid(P, M, "weapon")
	assert_eq(l.sell(P, M, uid, "s1")["error"], "ITEM_EQUIPPED")
	assert_eq(l.persistent.items[uid]["state"], "LIVE")


# --- host wiring ---


func test_a_new_host_character_gets_the_kit_once() -> void:
	_host = _new_host()
	var id: int = _host.add_local_player("gleamwright")
	_host.run_tick()
	var profile: String = "player-%d" % id
	var st: LedgerStore = _host.ledger.session
	assert_eq(_owned(st, profile).size(), 3)
	var weapon: Dictionary = st.items[HostLedger.starter_item_uid(profile, M, "weapon")]
	assert_eq(String(weapon["base_id"]), "lumen_rod", "the class weapon, from data")
	for uid in _owned(st, profile):
		assert_true(bool(st.items[uid]["equipped"]))
		assert_eq(int(st.items[uid]["tier"]), 0)
	assert_eq(_balances(_host.ledger, profile, M, true), [0, 0, 0])
	assert_eq(_host.ledger.character_level(profile), 1, "Lp = 1")
	assert_eq(_host.starter_kits_granted, 1)
	assert_eq(_host.starter_kit_failures, 0)
	assert_eq(_host.ledger.persistent.write_count, 0, "session ledger only until #50")
	assert_eq(_host.ledger.persistent.items.size(), 0)


func test_a_rejoin_does_not_grant_again() -> void:
	_host = _new_host()
	var id: int = _host.add_local_player("thornguard")
	_host.run_tick()
	var st: LedgerStore = _host.ledger.session
	var writes: int = st.write_count
	var profile: String = "player-%d" % id
	var token: String = _host.remove_local_player(id)
	assert_ne(token, "")
	_host.run_tick()
	# Rejoin asking for another class: the kit does not change or repeat.
	var id2: int = _host.add_local_player("driftrunner", token)
	_host.run_tick()
	assert_eq(id2, id, "same character id on a token rejoin")
	assert_eq(st.write_count, writes, "no second grant transaction")
	assert_eq(_owned(st, profile).size(), 3)
	assert_eq(String(st.items[HostLedger.starter_item_uid(profile, M, "weapon")]["base_id"]), "bramble_scattergun")
	assert_eq(_host.starter_kits_granted, 1)
	# Calling the host path again is also a no-op.
	_host._ensure_ledger_wallet(_host._find_player(id))
	assert_eq(st.write_count, writes)


func test_a_host_failure_grants_nothing_and_is_counted() -> void:
	_host = _new_host()
	_host.ledger.session.fault_hook = func(_stage: String) -> bool: return true
	var id: int = _host.add_local_player("thornguard")
	_host.run_tick()
	var profile: String = "player-%d" % id
	assert_eq(_owned(_host.ledger.session, profile).size(), 0)
	assert_eq(_host.starter_kits_granted, 0)
	assert_eq(_host.starter_kit_failures, 1)
	assert_eq(_balances(_host.ledger, profile, M, true), [0, 0, 0])
	# The next ensure after the fault clears grants once.
	_host.ledger.session.fault_hook = Callable()
	_host._ensure_ledger_wallet(_host._find_player(id))
	assert_eq(_owned(_host.ledger.session, profile).size(), 3)
	assert_eq(_host.starter_kits_granted, 1)


func test_each_new_character_gets_its_own_kit() -> void:
	_host = _new_host()
	var a: int = _host.add_local_player("thornguard")
	var b: int = _host.add_local_player("driftrunner")
	_host.run_tick()
	var st: LedgerStore = _host.ledger.session
	assert_ne(a, b)
	assert_eq(_owned(st, "player-%d" % a).size(), 3)
	assert_eq(_owned(st, "player-%d" % b).size(), 3)
	assert_eq(st.items.size(), 6)
	assert_eq(_host.starter_kits_granted, 2)


func test_playtest_vault_testers_get_no_ledger_rows() -> void:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.playtest_vault = true
	host.is_debug_build = func() -> bool: return true
	assert_eq(host.start(), OK)
	_host = host
	host.add_local_player("thornguard")
	host.run_tick()
	assert_eq(host.ledger.session.items.size(), 0)
	assert_eq(host.ledger.session.write_count, 0)
	assert_eq(host.starter_kits_granted, 0)


func test_a_remote_hello_creates_a_character_with_the_kit() -> void:
	_host = _new_host()
	var ws := WebSocketPeer.new()
	assert_eq(ws.connect_to_url("ws://127.0.0.1:%d/ws" % _host.port), OK)
	var hello = PB.ClientMessage.new()
	hello.new_hello().set_protocol_version(SimConstants.PROTOCOL_VERSION)
	var sent: bool = false
	var pid: int = -1
	for i in range(500):
		_host.run_tick()
		ws.poll()
		if not sent and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			ws.put_packet(hello.to_bytes())
			sent = true
		while ws.get_available_packet_count() > 0:
			var m = PB.ServerMessage.new()
			if m.from_bytes(ws.get_packet()) == PB.PB_ERR.NO_ERRORS and m.has_welcome():
				pid = int(m.get_welcome().get_player_id())
		if pid >= 0:
			break
		OS.delay_msec(10)
	assert_gt(pid, 0, "welcome arrives")
	var profile: String = "player-%d" % pid
	assert_eq(_owned(_host.ledger.session, profile).size(), 3)
	assert_eq(_balances(_host.ledger, profile, M, true), [0, 0, 0])
	assert_eq(_host.starter_kits_granted, 1)
	ws.close()


func test_a_refused_join_grants_no_starter_kit() -> void:
	# The grant is only called after add_local_player / _try_remote_join
	# get a seated player. A later refused join (p == null) must take nothing.
	# A first-join invalid class falls back to the default (see #172), so
	# this seats a valid player first, then tries the refused cases.
	_host = _new_host()
	var first: int = _host.add_local_player("thornguard")
	_host.run_tick()
	assert_gt(first, 0)
	assert_eq(_host.starter_kits_granted, 1)
	var writes: int = _host.ledger.session.write_count
	var items: int = _host.ledger.session.items.size()
	for bad in ["nobody", "spindlewright", "kilnsworn"]:
		assert_eq(_host.add_local_player(bad), -1, "refused: %s" % bad)
		assert_null(_host._add_player(bad), "p == null for %s" % bad)
	_host.run_tick()
	assert_eq(_host.starter_kits_granted, 1, "no further grant")
	assert_eq(_host.starter_kit_failures, 0)
	assert_eq(_host.ledger.session.items.size(), items)
	assert_eq(_host.ledger.session.write_count, writes)
	assert_eq(_owned(_host.ledger.session, "player-%d" % first).size(), 3)
