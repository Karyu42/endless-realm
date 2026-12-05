extends GutTest
## LobbyHost routing for a second packed dungeon (the Sunken Orrery,
## dungeon-2.md SE-1): instances, entrances and lifetimes are keyed by the
## portal's dungeon id, B comes from each dungeon's base_level, the instance
## list names the dungeon, and the practice door stays Hollowmere only.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const ORRERY := "sunken_orrery"
const VAULT := "hollowmere_vault"

var _host: LobbyHost
var _rejections: Array = []


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null
	_rejections = []


func _new_host(max_players: int = 4) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.join_in_wilds = true
	var s := LobbySettings.new()
	s.max_players = max_players
	assert_eq(host.apply_settings(s), OK)
	host.portal_rejected.connect(func(id: int, code: int, reason: String) -> void:
		_rejections.append([id, code, reason]))
	return host


## A normal (expiring) entrance in the Wilds for `dungeon_id`, with B from
## that dungeon's packed base level or the opener's real level, whichever is
## higher (vision §6), and E from the packed scaling.
func _entrance(dungeon_id: String, m100: int = 100, opener_lp: int = 1, dx: float = 0.0) -> PortalSnapshot:
	var def: DungeonDef = _host.catalog.dungeon(dungeon_id)
	var sc := _host.sim.scaling()
	var p := PortalSnapshot.new()
	p.id = _host.sim._alloc_id()
	p.x = 20.0 + dx
	p.y = 20.0
	p.radius = 0.75
	p.kind = PortalSnapshot.KIND_ENTER
	p.dungeon_id = def.id
	p.dungeon_name = def.name
	p.m100 = m100
	p.base_level = sc.instance_base_level(def.base_level, opener_lp)
	p.content_level = sc.portal_content_level(p.base_level, m100)
	p.grants_persistent = def.grants_persistent
	_host.sim.add_portal(p)
	_host._sync_portal_records()
	return p


func _player_at(portal: PortalSnapshot, level: int = 25) -> int:
	var id := _host.add_local_player()
	_host.run_tick()
	_host.sim.place_player(id, portal.x + 0.5, portal.y)
	_host.sim.get_player(id).level = level
	return id


func _enter(id: int, portal: PortalSnapshot, seq: int = 1) -> void:
	_host.submit_local_input(id, InputIntent.from_raw(seq, 0.0, 0.0, 0.0, false, true, 0, portal.id))
	_host.run_tick()


func _instance_of(id: int) -> LobbyHost.HostInstance:
	return _host._find_player(id).instance


func _list_for(id: int) -> Array:
	var msg = PB.ServerMessage.new()
	msg.from_bytes(_host._encode_instance_list(_host._find_player(id)))
	return msg.get_instance_list().get_instances()


# --- data -------------------------------------------------------------------

func test_second_dungeon_is_packed_and_not_practice() -> void:
	_host = _new_host()
	var def: DungeonDef = _host.catalog.dungeon(ORRERY)
	assert_not_null(def, "sunken_orrery loads from the data pack")
	assert_eq(def.base_level, 20)
	assert_true(def.grants_persistent)
	assert_true(def.practice_yard_portal.is_empty(), "no practice door for the second dungeon")
	assert_eq(def.missing_pack_ids().size(), 0)
	assert_eq(def.arrival_point(), Vector2(6.0, 14.0))
	assert_eq(_host.catalog.dungeon(VAULT).base_level, 10, "the Vault keeps its own base level")


func test_practice_door_is_hollowmere_only() -> void:
	_host = _new_host()
	assert_eq(_host.sim.spawn_practice_portal(ORRERY), 0, "no practice entrance for the Orrery")
	# An Orrery entrance placed on the Vault's practice door spot and numbers
	# does not inherit the practice policy.
	var src: Dictionary = _host.catalog.dungeon(VAULT).practice_yard_portal
	var p := PortalSnapshot.new()
	p.id = _host.sim._alloc_id()
	p.x = float(src["x"])
	p.y = float(src["y"])
	p.kind = PortalSnapshot.KIND_ENTER
	p.dungeon_id = ORRERY
	p.m100 = int(src["m100"])
	p.base_level = int(src["practice_base_level"])
	assert_false(bool(_host._portal_policy(p).get("persistent", false)))
	assert_false(bool(_host._portal_policy(p).get("reset_when_empty", false)))
	assert_true(bool(_host._portal_policy(p).get("grants_persistent", false)))


# --- B and E per dungeon ----------------------------------------------------

func test_base_level_and_content_level_come_from_each_dungeon() -> void:
	_host = _new_host()
	var vault := _entrance(VAULT, 100, 1, 0.0)
	var orrery := _entrance(ORRERY, 100, 1, 3.0)
	assert_eq([vault.base_level, vault.content_level], [10, 10])
	assert_eq([orrery.base_level, orrery.content_level], [20, 20])
	assert_eq(_entrance(ORRERY, 50, 1, 6.0).content_level, 10, "E = 10 at M 0.50")
	assert_eq(_entrance(ORRERY, 150, 1, 9.0).content_level, 30, "E = 30 at M 1.50")
	assert_eq(_entrance(ORRERY, 100, 25, 12.0).base_level, 25, "B is the opener's real level above the base")


func test_entering_creates_an_orrery_instance_with_its_own_data() -> void:
	_host = _new_host()
	var portal := _entrance(ORRERY)
	var a := _player_at(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	assert_true(inst.is_dungeon())
	assert_eq(inst.dungeon_id, ORRERY)
	assert_eq(inst.m100, 100)
	assert_eq(inst.created_from.base_level, 20)
	assert_eq(inst.created_from.content_level, 20)
	assert_eq(inst.arrival_x, 6.0)
	assert_eq(inst.arrival_y, 14.0)
	assert_eq(inst.capacity, 4)
	assert_true(inst.grants_persistent)
	assert_eq(inst.sim.dungeon_id(), ORRERY)


func test_join_floor_uses_the_orrery_content_level() -> void:
	_host = _new_host()
	var portal := _entrance(ORRERY)
	var low := _player_at(portal, 9)
	_enter(low, portal)
	assert_true(_instance_of(low).is_overworld(), "Lp 9 is below the floor at E 20")
	assert_eq(_rejections.size(), 1)
	assert_eq(_rejections[0][1], PB.ErrorCode.JOIN_REFUSED)
	var ok := _player_at(portal, 10)
	_enter(ok, portal, 2)
	assert_true(_instance_of(ok).is_dungeon(), "Lp 10 meets the floor at E 20")


func test_multiplier_window_applies_to_the_orrery() -> void:
	_host = _new_host()
	var portal := _entrance(ORRERY, 150)
	var a := _player_at(portal)
	_enter(a, portal)
	assert_true(_instance_of(a).is_overworld())
	assert_eq(_rejections[0][1], PB.ErrorCode.MULTIPLIER_NOT_ALLOWED)


# --- one host, two dungeons -------------------------------------------------

func test_each_entrance_gets_its_own_instance_keyed_by_dungeon() -> void:
	_host = _new_host()
	var vault := _entrance(VAULT, 100, 1, 0.0)
	var orrery := _entrance(ORRERY, 100, 1, 6.0)
	var a := _player_at(vault, 25)
	var b := _player_at(orrery, 25)
	_enter(a, vault)
	_enter(b, orrery)
	var ia := _instance_of(a)
	var ib := _instance_of(b)
	assert_ne(ia, ib)
	assert_eq(ia.dungeon_id, VAULT)
	assert_eq(ib.dungeon_id, ORRERY)
	var c := _player_at(orrery, 25)
	_enter(c, orrery)
	assert_eq(_instance_of(c), ib, "the same entrance reaches the same instance")
	assert_eq(_host.instances.filter(func(i): return i.is_dungeon()).size(), 2)


func test_capacity_holds_for_the_orrery() -> void:
	_host = _new_host(2)
	var portal := _entrance(ORRERY)
	var a := _player_at(portal)
	_enter(a, portal)
	var inst := _instance_of(a)
	assert_eq(inst.capacity, 2)
	var st := _host.settings()
	st.max_players = 4
	assert_eq(_host.apply_settings(st), OK, "capacity stays locked at creation")
	var b := _player_at(portal)
	_enter(b, portal)
	assert_eq(_instance_of(b), inst)
	var c := _player_at(portal)
	_enter(c, portal)
	assert_true(_instance_of(c).is_overworld(), "full")
	assert_eq(_rejections.back()[1], PB.ErrorCode.INSTANCE_FULL)


func test_entrance_lifetime_holds_for_the_orrery() -> void:
	_host = _new_host()
	var portal := _entrance(ORRERY)
	var a := _player_at(portal)
	_enter(a, portal)
	var rec: LobbyHost.PortalRecord = _host._portal_records.values()[0]
	for i in range(_host._entrance_lifetime_ticks(rec)):
		_host.run_tick()
	var d := _player_at(portal)
	_enter(d, portal, 3)
	assert_true(_instance_of(d).is_overworld(), "a new player cannot enter after the lifetime")
	assert_eq(_rejections.back()[1], PB.ErrorCode.INSTANCE_NOT_FOUND)


func test_instance_list_names_the_dungeon() -> void:
	_host = _new_host()
	var vault := _entrance(VAULT, 100, 1, 0.0)
	var orrery := _entrance(ORRERY, 100, 1, 6.0)
	var a := _player_at(vault, 25)
	var b := _player_at(orrery, 25)
	_enter(a, vault)
	_enter(b, orrery)
	var seen := {}
	for info in _list_for(b):
		if info.get_instance() == _host.instances[0].index:
			assert_eq(info.get_dungeon_id(), "", "the overworld has no dungeon")
		elif info.get_instance() == _instance_of(b).index:
			seen[ORRERY] = info
	assert_true(seen.has(ORRERY), "own instance is listed")
	assert_eq(seen[ORRERY].get_dungeon_id(), ORRERY)
	assert_eq(seen[ORRERY].get_base_level(), 20)
	# The Vault instance is only listed for players admitted to it.
	for info in _list_for(b):
		assert_ne(info.get_instance(), _instance_of(a).index, "not admitted -> not listed")
	var rows := {}
	for info in _list_for(a):
		rows[info.get_instance()] = info.get_dungeon_id()
	assert_eq(rows[_instance_of(a).index], VAULT)
	assert_false(rows.has(_instance_of(b).index))
