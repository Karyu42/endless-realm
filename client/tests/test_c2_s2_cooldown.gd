extends GutTest
## C2-S2: snapshots, evicted-token starts, and class-change arrivals use
## each ability's data-defined cooldown (ability_cooldown_max). A carried
## class that is not enabled falls back to the default class.

const EXPECTED := {
	"thornguard": 160,
	"gleamwright": 120,
	"driftrunner": 60,
	"spindlewright": 200,
	"kilnsworn": 140,
}
const NEW_CLASSES := ["spindlewright", "kilnsworn"]

var _host: LobbyHost


func after_each() -> void:
	if _host != null:
		_host.stop()
		_host = null


func _new_host(in_wilds: bool = true) -> LobbyHost:
	var host := LobbyHost.new(SimConfig.new())
	host.port = 0
	host.join_in_wilds = in_wilds
	return host


func _new_sim(catalog: DataCatalog = null) -> LocalSim:
	var cat := catalog if catalog != null else DataCatalog.load_default()
	return LocalSim.new(SimConfig.new(), 5.0, 5.0, cat)


func _enable_new_classes(cat: DataCatalog) -> void:
	for id in NEW_CLASSES:
		var def: ClassDef = cat.class_def(id)
		assert_not_null(def, id)
		def.enabled = true


func _end_lingers() -> void:
	for i in range(LobbyHost.LINGER_TICKS + 1):
		_host.run_tick()


func _func_body(src: String, name: String) -> String:
	var start := src.find("func %s" % name)
	assert_ne(start, -1, "missing func %s" % name)
	var nxt := src.find("\nfunc ", start + 1)
	if nxt < 0:
		return src.substr(start)
	return src.substr(start, nxt - start)


func _seated_sim(id: int) -> LocalSim:
	var p := _host._find_player(id)
	assert_not_null(p)
	assert_not_null(p.instance)
	return p.instance.sim


func _seated_sid(id: int) -> int:
	return _host._find_player(id).sim_id


# --- data-defined table ----------------------------------------------------

func test_ability_cooldown_max_matches_the_data_pack() -> void:
	var sim := _new_sim()
	for id in EXPECTED:
		assert_eq(sim.ability_cooldown_max_for(id), EXPECTED[id], id)
		assert_eq(DataCatalog.load_default().ability(DataCatalog.load_default().class_def(id).ability_id).cooldown_ticks, EXPECTED[id], id)


func test_ability_cooldown_max_follows_a_changed_data_value() -> void:
	# Mutation: a hardcoded table would ignore a packed cooldown change.
	var cat := DataCatalog.load_default()
	_enable_new_classes(cat)
	cat.ability("hush_ring").cooldown_ticks = 333
	cat.ability("slagpool").cooldown_ticks = 111
	var sim := _new_sim(cat)
	assert_eq(sim.ability_cooldown_max_for("spindlewright"), 333)
	assert_eq(sim.ability_cooldown_max_for("kilnsworn"), 111)
	var pid: int = sim.alloc_player_id()
	assert_true(sim.add_player(pid, "thornguard"))
	sim.step()
	sim.configure_zone(LocalSim.ZONE_HEARTH)
	assert_true(sim.apply_class_change_arrival(pid, "spindlewright"))
	assert_eq(sim.world_view(pid).ability_cooldown_max, 333)
	assert_eq(sim.ability_cooldown_ticks(pid), 333)


func test_snapshot_and_restore_use_the_data_defined_cooldown() -> void:
	var src := FileAccess.get_file_as_string("res://src/session/local_sim.gd")
	assert_false(src.is_empty())
	var helper := _func_body(src, "ability_cooldown_max_for")
	assert_true(helper.contains("cooldown_ticks"), "ability_cooldown_max_for must read the data pack")
	var view := _func_body(src, "world_view")
	# world_view may be huge; search the file for the assignment instead.
	assert_true(src.contains("ability_cooldown_max = ast.ability_def.cooldown_ticks") \
			or src.contains("ability_cooldown_max = ability_cooldown_max_for"),
			"the snapshot must use the data-defined cooldown")
	var restore := FileAccess.get_file_as_string("res://src/net/host/lobby_host.gd")
	assert_true(_func_body(restore, "_restore_ability").contains("ability_cooldown_max"),
			"an evicted-token start must use ability_cooldown_max")


# --- snapshot / evicted-token / class-change starts ------------------------

func test_snapshot_reports_the_new_class_cooldowns() -> void:
	_host = _new_host()
	_enable_new_classes(_host.catalog)
	_host.add_local_player()
	_host.run_tick()
	for id in NEW_CLASSES:
		var pid := _host.add_local_player(id)
		assert_gt(pid, 0, id)
		_host.run_tick()
		var sim := _seated_sim(pid)
		var sid := _seated_sid(pid)
		var view := sim.world_view(sid)
		assert_eq(sim.get_player(sid).class_id, id, id)
		assert_eq(view.ability_cooldown_max, EXPECTED[id], id)
		assert_eq(sim.ability_cooldown_ticks(sid), 0, "%s ready first join" % id)
		assert_almost_eq(sim.focus(sid), float(sim.focus_max(sid)), 1e-6, id)


func test_evicted_token_start_uses_the_new_class_cooldowns() -> void:
	for id in NEW_CLASSES:
		_host = _new_host()
		_enable_new_classes(_host.catalog)
		_host.add_local_player()
		var b := _host.add_local_player()
		_host.run_tick()
		var token := _host.remove_local_player(b)
		_end_lingers()
		for i in range(LobbyHost.MAX_ABILITY_STASH):
			var other := _host.add_local_player()
			_host.run_tick()
			_host.sim.get_player(other).hp = 0
			_host.remove_local_player(other)
			_host.run_tick()
		var back := _host.add_local_player(id, token)
		assert_gt(back, 0, id)
		assert_ne(back, b, id)
		_host.run_tick()
		var sim := _seated_sim(back)
		var sid := _seated_sid(back)
		var body := sim.get_player(sid)
		assert_eq(body.class_id, id, id)
		assert_eq(body.hp, sim._current_max_hp(body), "%s full HP" % id)
		assert_eq(sim.world_view(sid).ability_cooldown_max, EXPECTED[id], id)
		assert_eq(sim.ability_cooldown_ticks(sid), EXPECTED[id], "%s full cooldown" % id)
		assert_almost_eq(sim.focus(sid), 0.0, 1e-6, "%s 0 Focus" % id)
		_host.stop()
		_host = null


func test_class_change_start_uses_the_new_class_cooldowns() -> void:
	_host = _new_host(false)
	_enable_new_classes(_host.catalog)
	var a := _host.add_local_player()
	_host.run_tick()
	var p := _host._find_player(a)
	assert_true(p.instance.is_hearth())
	var sim: LocalSim = _host.hearth.sim
	var sid := p.sim_id
	sim.get_player(sid).hp = 80
	sim.set_focus(sid, 20.0)
	sim.set_ability_cooldown_ticks(sid, 7)
	for id in NEW_CLASSES:
		assert_true(sim.apply_class_change_arrival(sid, id), id)
		assert_eq(sim.get_player(sid).class_id, id, id)
		assert_eq(sim.get_player(sid).hp, 80, "HP is kept")
		assert_eq(sim.world_view(sid).ability_cooldown_max, EXPECTED[id], id)
		assert_eq(sim.ability_cooldown_ticks(sid), EXPECTED[id], id)
		assert_almost_eq(sim.focus(sid), 0.0, 1e-6, id)

# --- carried class that is not enabled -------------------------------------

func test_carried_hidden_class_falls_back_to_the_default() -> void:
	var cat := DataCatalog.load_default()
	assert_false(cat.class_is_enabled("spindlewright"))
	var sim := _new_sim(cat)
	sim.configure_zone(LocalSim.ZONE_HEARTH)
	var pid: int = sim.alloc_player_id()
	sim.place_player(pid, 4.0, 4.0)
	assert_eq(sim.get_player(pid).class_id, "")
	var carry := PlayerCarry.new()
	carry.player_id = pid
	carry.class_id = "spindlewright"
	carry.hp = 50
	var ast := PlayerAbilityState.new()
	ast.ability_def = cat.ability("hush_ring")
	ast.class_def = cat.class_def("spindlewright")
	ast.focus = 3.0
	ast.cooldown_ticks = 200
	carry.ability = ast
	sim.apply_carried_player(carry, 4.0, 4.0)
	var body := sim.get_player(pid)
	assert_eq(body.class_id, LobbyHost.DEFAULT_CLASS_ID, "falls back to the default")
	assert_ne(body.class_id, "", "does not leave an empty class")
	assert_ne(body.class_id, "spindlewright")
	var st := sim.ability_state(pid)
	assert_eq(st.ability_def.id if st.ability_def != null else "", "thorn_ward")
	assert_eq(sim.world_view(pid).ability_cooldown_max, EXPECTED[LobbyHost.DEFAULT_CLASS_ID])


func test_carried_enabled_class_is_kept() -> void:
	var cat := DataCatalog.load_default()
	var sim := _new_sim(cat)
	var pid: int = sim.alloc_player_id()
	assert_true(sim.add_player(pid, "thornguard"))
	sim.step()
	var carry := PlayerCarry.from_sim(sim.get_player(pid), sim.ability_state(pid))
	sim.remove_player(pid)
	sim.place_player(pid, 3.0, 3.0)
	carry.player_id = pid
	carry.class_id = "gleamwright"
	carry.ability = null
	sim.apply_carried_player(carry, 3.0, 3.0)
	assert_eq(sim.get_player(pid).class_id, "gleamwright")
