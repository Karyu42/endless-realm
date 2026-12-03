extends GutTest
## Hearth HUD copy: zone label, gate prompt, class-change hint, and no
## taken-damage feedback in town.


func _catalog() -> DataCatalog:
	return DataCatalog.load_default()


func _ui() -> LobbyUiSettings:
	var ui := LobbyUiSettings.load_default()
	assert_true(ui.is_valid())
	return ui


func _new_sim() -> LocalSim:
	return LocalSim.new(SimConfig.new(), 5.0, 5.0, _catalog())


func _hearth() -> LocalSim:
	var sim := _new_sim()
	sim.configure_zone(LocalSim.ZONE_HEARTH)
	return sim


func _dungeon() -> LocalSim:
	var sim := _new_sim()
	var def: DungeonDef = _catalog().dungeon("hollowmere_vault")
	assert_not_null(def)
	sim.set_lobby_settings(LobbySettings.new())
	sim.configure_dungeon(def, 42, 100, 1, 1, 1, 1, def.grants_persistent)
	return sim


func _gate(id: int = 9) -> PortalSnapshot:
	var gate := PortalSnapshot.new()
	gate.id = id
	gate.kind = PortalSnapshot.KIND_EXIT
	gate.persistent = true
	gate.dungeon_id = ""
	return gate


func test_world_view_marks_the_hearth_as_town() -> void:
	var snap := _hearth().world_view(1)
	assert_eq(snap.zone_id, LocalSim.ZONE_HEARTH)
	assert_true(snap.is_town)
	assert_true(snap.zone_known)
	assert_eq(snap.dungeon_id, "")
	var copy := snap.duplicate_snapshot()
	assert_eq(copy.zone_id, LocalSim.ZONE_HEARTH)
	assert_true(copy.is_town)
	assert_true(copy.zone_known)


func test_world_view_default_and_dungeon_are_not_town() -> void:
	var wilds := _new_sim().world_view(1)
	assert_eq(wilds.zone_id, "")
	assert_false(wilds.is_town)
	assert_true(wilds.zone_known)
	var dungeon := _dungeon().world_view(1)
	assert_false(dungeon.is_town)
	assert_true(dungeon.zone_known)
	assert_eq(dungeon.dungeon_id, "hollowmere_vault")
	assert_false(dungeon.dungeon_name.is_empty())


func test_zone_label_marks_the_hearth_as_safe() -> void:
	var ui := _ui()
	var snap := _hearth().world_view(1)
	assert_eq(ZoneHudFormat.zone_label(snap, ui), ui.text("zone_hearth_safe"))
	assert_true(ZoneHudFormat.zone_label(snap, ui).contains("Hearth"))
	assert_true(ZoneHudFormat.zone_label(snap, ui).contains("Safe"))


func test_zone_label_is_the_wilds_when_a_gate_is_present() -> void:
	var ui := _ui()
	var snap := _new_sim().world_view(1)
	assert_eq(ZoneHudFormat.zone_label(snap, ui), "", "solo yard has no zone label")
	snap.portals.append(_gate())
	assert_eq(ZoneHudFormat.zone_label(snap, ui), ui.text("zone_wilds"))


func test_zone_label_uses_the_dungeon_name() -> void:
	var ui := _ui()
	var snap := _dungeon().world_view(1)
	assert_eq(ZoneHudFormat.zone_label(snap, ui), snap.dungeon_name)


func test_gate_prompt_depends_on_the_current_zone() -> void:
	var ui := _ui()
	var gate := _gate()
	var hearth := _hearth().world_view(1)
	assert_eq(ZoneHudFormat.gate_prompt(hearth, gate, ui), ui.text("gate_to_wilds"))
	var wilds := _new_sim().world_view(1)
	assert_eq(ZoneHudFormat.gate_prompt(wilds, gate, ui), ui.text("gate_to_hearth"))
	var exit := PortalSnapshot.new()
	exit.kind = PortalSnapshot.KIND_EXIT
	exit.persistent = true
	exit.dungeon_id = "hollowmere_vault"
	exit.dungeon_name = "Hollowmere Vault"
	assert_eq(ZoneHudFormat.gate_prompt(wilds, exit, ui), "", "a dungeon exit is not a zone gate")
	var door := PortalSnapshot.new()
	door.kind = PortalSnapshot.KIND_ENTER
	door.persistent = true
	door.dungeon_id = "hollowmere_vault"
	assert_eq(ZoneHudFormat.gate_prompt(wilds, door, ui), "", "a practice door is not a zone gate")
	assert_false(exit.is_zone_gate())
	assert_false(door.is_zone_gate())
	assert_true(gate.is_zone_gate())


func test_class_change_hint_is_only_in_town() -> void:
	var ui := _ui()
	assert_eq(ZoneHudFormat.class_change_hint(_hearth().world_view(1), ui), ui.text("class_change_hint"))
	assert_eq(ZoneHudFormat.class_change_hint(_new_sim().world_view(1), ui), "")
	assert_eq(ZoneHudFormat.class_change_hint(_dungeon().world_view(1), ui), "")


func test_taken_damage_feedback_is_off_in_the_hearth() -> void:
	assert_false(ZoneHudFormat.shows_player_taken_feedback(_hearth().world_view(1)))
	assert_true(ZoneHudFormat.shows_player_taken_feedback(_new_sim().world_view(1)))
	assert_true(ZoneHudFormat.shows_player_taken_feedback(_dungeon().world_view(1)))

func test_unknown_snapshot_does_not_infer_the_wilds() -> void:
	var ui := _ui()
	var snap := WorldSnapshot.new()
	assert_false(snap.zone_known)
	snap.portals.append(_gate())
	assert_eq(ZoneHudFormat.zone_label(snap, ui), "", "a gate does not imply the Wilds")
	assert_eq(ZoneHudFormat.gate_prompt(snap, snap.portals[0], ui), ui.text("gate_neutral"))
	assert_eq(ZoneHudFormat.class_change_hint(snap, ui), "")
	assert_true(ZoneHudFormat.shows_player_taken_feedback(snap), "unknown is not treated as town")


func test_decoded_snapshot_without_zone_fields_stays_unknown() -> void:
	const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
	var proto = PB.Snapshot.new()
	proto.set_tick(10)
	var st = proto.add_portals()
	st.set_id(7)
	st.set_x(8.0)
	st.set_y(2.0)
	st.set_radius(1.0)
	st.set_kind(PB.PortalKind.EXIT)
	st.set_persistent(true)
	st.set_grants_persistent(true)
	var snap := WorldSnapshot.new()
	SnapshotDecode.fill_world(snap, proto, _catalog())
	assert_false(snap.zone_known)
	assert_eq(snap.zone_id, "")
	assert_false(snap.is_town)
	assert_eq(snap.gate_ready_tick, 0)
	assert_eq(snap.portals.size(), 1)
	assert_true(snap.portals[0].is_zone_gate())
	var ui := _ui()
	assert_eq(ZoneHudFormat.zone_label(snap, ui), "", "a decoded Hearth gate is not the Wilds")
	assert_eq(ZoneHudFormat.gate_prompt(snap, snap.portals[0], ui), ui.text("gate_neutral"))
	assert_ne(ZoneHudFormat.gate_prompt(snap, snap.portals[0], ui), ui.text("gate_to_hearth"))
	assert_eq(ZoneHudFormat.class_change_hint(snap, ui), "")
