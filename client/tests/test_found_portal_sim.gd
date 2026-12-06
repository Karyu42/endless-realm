extends GutTest
## LocalSim found-portal drop math and the offline enter path (SE-4).


const VAULT := "hollowmere_vault"


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _sim() -> LocalSim:
	var sim := LocalSim.new(SimConfig.new(), 16.0, 16.0, _catalog())
	sim.set_bounds(0.0, 0.0, 32.0, 32.0)
	sim.set_world_seed(1)
	sim.set_lobby_settings(LobbySettings.new())
	return sim


func _pid(sim: LocalSim) -> int:
	var ids := sim.player_ids()
	assert_gt(ids.size(), 0)
	return ids[0]


func test_found_portal_base_is_max_of_dungeon_and_elite_level() -> void:
	var sim := _sim()
	var e := EnemyState.new()
	e.id = 7
	e.x = 10.0
	e.y = 12.0
	e.content_level = 25
	var src := {
		"found_portal_chance": 1.0,
		"found_portal_dungeon": VAULT,
	}
	sim._maybe_drop_found_portal(e, src, 1)
	var dropped: PortalSnapshot = null
	for p in sim.portals():
		if p.found and p.dungeon_id == VAULT:
			dropped = p
			break
	assert_not_null(dropped)
	assert_eq(dropped.base_level, 25, "B is the elite level when it is above the dungeon base")
	assert_eq(dropped.content_level, 25)
	assert_eq(dropped.m100, 100)

	var sim_low := _sim()
	e.content_level = 8
	sim_low._maybe_drop_found_portal(e, src, 1)
	var low: PortalSnapshot = null
	for p in sim_low.portals():
		if p.found and p.dungeon_id == VAULT:
			low = p
			break
	assert_not_null(low)
	assert_eq(low.base_level, 10, "B is the dungeon base when the elite is lower")
	assert_eq(low.content_level, 10)


func test_found_portal_enter_has_no_opener() -> void:
	var sim := _sim()
	var portal := PortalSnapshot.new()
	portal.id = 99
	portal.x = 16.0
	portal.y = 16.0
	portal.radius = 0.75
	portal.kind = PortalSnapshot.KIND_ENTER
	portal.dungeon_id = VAULT
	portal.m100 = 100
	portal.base_level = 10
	portal.content_level = 10
	portal.found = true
	sim.add_portal(portal)
	var pid := _pid(sim)
	sim.set_player_class_for(pid, "thornguard")
	var p := sim.get_player(pid)
	p.x = portal.x
	p.y = portal.y
	p.prev_x = p.x
	p.prev_y = p.y
	p.level = 20
	sim.apply_input(pid, InputIntent.from_raw(1, 0.0, 0.0, 0.0, false, true, 0, portal.id))
	sim.step()
	var transfers := sim.take_pending_transfers()
	assert_eq(transfers.size(), 1, "the found entrance queues an enter")
	assert_eq(transfers[0].kind, PortalTransfer.KIND_ENTER)
	assert_eq(transfers[0].opener_id, 0, "a found portal has no opener")
	assert_eq(transfers[0].opener_lp, 0)
	assert_eq(transfers[0].dungeon_id, VAULT)
	assert_eq(transfers[0].base_level, 10)
