extends Node2D
## Practice yard: placeholder primitive-shape art, interpolation, and input.

const ARENA_TILES: float = 32.0
const PLAYER_COLOR := Color(0.91, 0.76, 0.48)
const FLASH_COLOR := Color(1.0, 0.55, 0.45)
const ENEMY_COLOR := Color(0.78, 0.42, 0.38)
const DRIFTCAP_COLOR := Color(0.42, 0.62, 0.36)
const SHOT_COLOR := Color(0.48, 0.82, 0.78)
const PATTERN_COLOR := Color(0.92, 0.62, 0.28)
const SPORE_COLOR := Color(0.45, 0.82, 0.52)
const BAG_BROWN := Color(0.55, 0.38, 0.22)
const BAG_TEAL := Color(0.28, 0.72, 0.70)
const BAG_GOLD := Color(0.92, 0.74, 0.28)
const SHOT_OUTLINE := Color(0.06, 0.08, 0.10, 0.95)
const PATTERN_OUTLINE := Color(0.18, 0.08, 0.04, 0.95)
const DAMAGE_COLOR := Color(0.95, 0.35, 0.28)
const HEAL_COLOR := Color(0.45, 0.85, 0.55)
const PORTAL_COLOR := Color(0.42, 0.78, 0.95)
const PORTAL_CORE := Color(0.08, 0.16, 0.28)
const EXIT_COLOR := Color(0.95, 0.78, 0.38)
const PLACEHOLDER_COLOR := Color(0.72, 0.58, 0.28)
const WARDEN_COLOR := Color(0.93, 0.84, 0.62)
const WARDEN_MELT := Color(0.95, 0.55, 0.22)
const WARDEN_LAST := Color(0.96, 0.95, 0.90)
const ACOLYTE_COLOR := Color(0.72, 0.62, 0.42)
const HAZARD_TELEGRAPH := Color(0.95, 0.72, 0.22, 0.28)
const HAZARD_ACTIVE := Color(0.92, 0.48, 0.12, 0.40)
const SEAL_COLOR := Color(0.98, 0.78, 0.32, 0.95)
const SEAL_GLOW := Color(0.95, 0.50, 0.12, 0.40)
const SEAL_CUE_TEXT := "the doors are sealed"
const SEAL_CUE_SEC := 2.0
const HEARTH_LANDMARK_COLORS := {
	"vendor": Color(0.95, 0.78, 0.38),
	"stash": Color(0.55, 0.78, 0.95),
	"portal_board": Color(0.70, 0.62, 0.95),
	"practice_door": Color(0.62, 0.90, 0.62),
}
const CRYPT_FLOOR := Color(0.11, 0.09, 0.08)
const CRYPT_DARK := Color(0.16, 0.12, 0.10)

var _sticks: VirtualSticks
var _player: Polygon2D
var _telegraphs: TelegraphLayer
var _shots: Node2D
var _patterns: Node2D
var _enemies: Node2D
var _camera: Camera2D
var _hint: Label
var _seal_cue: Label
var _seal_cue_left: float = 0.0
var _saw_sealed: bool = false
var _zone: Label
var _class_hint: Label
var _class_picker: ItemList
var _class_picker_ready: bool = false
var _hp: Label
var _level: Label
var _xp: Label
var _xp_bar: ProgressBar
var _inv: Label
var _gear: RichTextLabel
var _gear_ui: GearUiSettings
var _hearth_layout: HearthLayout
var _board_panel: BoardPanel
var _board_btn: Button
var _gear_hud: GearHudFormat
var _ledger_actions: GearLedgerActions
var _ledger_bound: LobbyClient = null
var _gear_inspect_slot: int = 0
var _gear_ring: GearHoldRing
var _gear_slots: VBoxContainer
var _gear_slot_btns: Array[Button] = []
var _gear_buttons: HBoxContainer
var _gear_sell_btn: Button
var _gear_salvage_btn: Button
var _bags: Node2D
var _bag_views: Dictionary = {}
var _bag_free: Array[Polygon2D] = []
var _portals: Node2D
var _portal_views: Dictionary = {}
var _portal_free: Array[Polygon2D] = []
var _loot_btn: Button
var _prompt: Label
var _lobby_ui: LobbyUiSettings
var _instance_list: ItemList
var _instances_seq: int = -1
var _ability: Label
var _floats: Node2D
var _last_player_hp: int = -1
var _last_enemy_hp: Dictionary = {}
var _shot_views: Dictionary = {} # projectile id -> Polygon2D
var _pattern_views: Dictionary = {}
var _enemy_views: Dictionary = {}
var _shot_free: Array[Polygon2D] = []
var _pattern_free: Array[Polygon2D] = []
var _enemy_free: Array[Polygon2D] = []
var _hint_touch: bool = false
var _float_pool: DamageNumberPool = DamageNumberPool.new()
var _float_labels: Array[Label] = []
var _float_tick: int = -1
var _hitstop_left: float = 0.0
var _freeze_player: Vector2 = Vector2.ZERO
var _freeze_on: bool = false
var _knock_age: float = 0.0
var _knock_dir: Vector2 = Vector2.ZERO
var _knock_active: bool = false
var _aim_smoothed: float = 0.0
var _aim_ready: bool = false
var _last_player_hp_for_heal: int = -1


func _ready() -> void:
	# First child: telegraphs sit on the floor, under bullets and enemies.
	_telegraphs = TelegraphLayer.new()
	_telegraphs.name = "Telegraphs"
	add_child(_telegraphs)
	_shots = Node2D.new()
	_shots.name = "Shots"
	add_child(_shots)
	_patterns = Node2D.new()
	_patterns.name = "PatternShots"
	add_child(_patterns)
	_enemies = Node2D.new()
	_enemies.name = "Enemies"
	add_child(_enemies)
	_bags = Node2D.new()
	_bags.name = "LootBags"
	add_child(_bags)
	_portals = Node2D.new()
	_portals.name = "Portals"
	add_child(_portals)
	_player = Polygon2D.new()
	_player.name = "Player"
	_player.polygon = PackedVector2Array([
		Vector2(12, 0), Vector2(-8, 8), Vector2(-5, 0), Vector2(-8, -8),
	])
	_player.color = PLAYER_COLOR
	add_child(_player)
	_camera = Camera2D.new()
	_camera.name = "Camera"
	_camera.zoom = Vector2(1.6, 1.6)
	add_child(_camera)
	_camera.make_current()
	_sticks = VirtualSticks.new()
	_sticks.name = "VirtualSticks"
	add_child(_sticks)
	process_physics_priority = -20
	set_physics_process(true)
	var feel: FeelSettings = GameSession.feel()
	if feel != null:
		_sticks.set_feel(feel)
		_float_pool.configure(feel.floater_pool_size)
		_ensure_float_labels(feel)
	_hint = Label.new()
	_hint.name = "Hint"
	_hint.add_theme_font_size_override("font_size", 16)
	_hint.add_theme_color_override("font_color", Color(0.82, 0.9, 0.88))
	_zone = Label.new()
	_zone.name = "Zone"
	_zone.add_theme_font_size_override("font_size", 16)
	_zone.add_theme_color_override("font_color", Color(0.82, 0.9, 0.88))
	_zone.visible = false
	_class_hint = Label.new()
	_class_hint.name = "ClassHint"
	_class_hint.add_theme_font_size_override("font_size", 14)
	_class_hint.add_theme_color_override("font_color", Color(0.82, 0.9, 0.88))
	_class_hint.visible = false
	_class_picker = ItemList.new()
	_class_picker.name = "ClassPicker"
	_class_picker.visible = false
	_class_picker.custom_minimum_size = Vector2(0, 72)
	_class_picker.item_selected.connect(_on_class_picked)
	_hp = Label.new()
	_hp.name = "HP"
	_hp.add_theme_font_size_override("font_size", 16)
	_hp.add_theme_color_override("font_color", Color(0.91, 0.76, 0.48))
	_level = Label.new()
	_level.name = "Level"
	_level.add_theme_font_size_override("font_size", 16)
	_level.add_theme_color_override("font_color", Color(0.91, 0.76, 0.48))
	_xp = Label.new()
	_xp.name = "XP"
	_xp.add_theme_font_size_override("font_size", 14)
	_xp.add_theme_color_override("font_color", Color(0.82, 0.9, 0.88))
	_xp_bar = ProgressBar.new()
	_xp_bar.name = "XPBar"
	_xp_bar.min_value = 0.0
	_xp_bar.max_value = 1.0
	_xp_bar.value = 0.0
	_xp_bar.show_percentage = false
	_xp_bar.custom_minimum_size = Vector2(220, 8)
	_inv = Label.new()
	_inv.name = "Inventory"
	_inv.add_theme_font_size_override("font_size", 14)
	_inv.add_theme_color_override("font_color", Color(0.82, 0.9, 0.88))
	_gear = RichTextLabel.new()
	_gear.name = "GearInspect"
	_gear.bbcode_enabled = true
	_gear.fit_content = true
	_gear.scroll_active = false
	_gear.add_theme_font_size_override("normal_font_size", 13)
	_gear.add_theme_color_override("default_color", Color(0.82, 0.9, 0.88))
	_gear.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gear.visible = false
	_gear.meta_clicked.connect(_on_gear_meta_clicked)
	_gear_ring = GearHoldRing.new()
	_gear_ring.name = "GearHoldRing"
	_ability = Label.new()
	_ability.name = "Ability"
	_ability.add_theme_font_size_override("font_size", 14)
	_ability.add_theme_color_override("font_color", Color(0.82, 0.9, 0.88))
	_prompt = Label.new()
	_prompt.name = "InteractPrompt"
	_prompt.add_theme_font_size_override("font_size", 18)
	_prompt.add_theme_color_override("font_color", Color(0.85, 0.95, 0.98))
	_lobby_ui = LobbyUiSettings.load_default()
	_gear_ui = GearUiSettings.load_default()
	if GameSession.catalog != null and _gear_ui != null and _gear_ui.is_valid():
		_gear_hud = GearHudFormat.new(GameSession.catalog, _gear_ui)
	if _gear_ui != null and _gear_ui.is_valid():
		_ledger_actions = GearLedgerActions.new(_gear_ui, null, false)
	_apply_prompt_wrap()
	_loot_btn = Button.new()
	_loot_btn.name = "LootButton"
	_loot_btn.text = "Loot"
	_loot_btn.visible = false
	_loot_btn.pressed.connect(_on_loot_pressed)
	_seal_cue = Label.new()
	_seal_cue.name = "SealCue"
	_seal_cue.text = SEAL_CUE_TEXT
	_seal_cue.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_seal_cue.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_seal_cue.add_theme_font_size_override("font_size", 28)
	_seal_cue.add_theme_color_override("font_color", Color(0.99, 0.90, 0.62))
	_seal_cue.add_theme_color_override("font_outline_color", Color(0.12, 0.06, 0.02, 0.95))
	_seal_cue.add_theme_constant_override("outline_size", 8)
	_seal_cue.visible = false
	_seal_cue.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_floats = Node2D.new()
	_floats.name = "Floaters"
	add_child(_floats)
	var layer := CanvasLayer.new()
	layer.layer = 5
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 12)
	var vbox := VBoxContainer.new()
	vbox.add_child(_hint)
	vbox.add_child(_zone)
	vbox.add_child(_class_hint)
	vbox.add_child(_class_picker)
	vbox.add_child(_hp)
	vbox.add_child(_level)
	vbox.add_child(_xp)
	vbox.add_child(_xp_bar)
	vbox.add_child(_inv)
	_build_gear_slot_buttons(vbox)
	vbox.add_child(_gear)
	vbox.add_child(_gear_ring)
	_build_gear_buttons(vbox)
	vbox.add_child(_ability)
	vbox.add_child(_prompt)
	vbox.add_child(_loot_btn)
	_instance_list = ItemList.new()
	_instance_list.name = "InstanceList"
	_instance_list.visible = false
	_instance_list.custom_minimum_size = Vector2(0, 72)
	vbox.add_child(_instance_list)
	margin.add_child(vbox)
	layer.add_child(margin)
	add_child(layer)
	var cue_layer := CanvasLayer.new()
	cue_layer.layer = 7
	var cue_root := CenterContainer.new()
	cue_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cue_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_seal_cue.custom_minimum_size = Vector2(0, 80)
	# Sit the cue in the upper third so it doesn't cover the Warden.
	var cue_pad := MarginContainer.new()
	cue_pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cue_pad.add_theme_constant_override("margin_bottom", 280)
	cue_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cue_root.add_child(_seal_cue)
	cue_pad.add_child(cue_root)
	cue_layer.add_child(cue_pad)
	add_child(cue_layer)
	var host_panel: Control = preload("res://src/render/host_lobby_panel.tscn").instantiate() as Control
	host_panel.name = "HostLobbyPanel"
	var host_layer := CanvasLayer.new()
	host_layer.layer = 6
	host_layer.add_child(host_panel)
	add_child(host_layer)
	_setup_board()
	if not GameSession.join_refused.is_connected(_on_hello_join_refused):
		GameSession.join_refused.connect(_on_hello_join_refused)
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_on_viewport_size_changed):
		vp.size_changed.connect(_on_viewport_size_changed)
	if GameSession.join_error_text != "" and (
		GameSession.lobby_client == null or GameSession.lobby_client.player_id == 0
	):
		_return_to_lobby_on_join_refuse()
	_refresh_hint()
	queue_redraw()


func _in_crypt() -> bool:
	var snap := GameSession.curr_snapshot
	if snap == null:
		return false
	for portal in snap.portals:
		if portal.kind == PortalSnapshot.KIND_EXIT or portal.kind == PortalSnapshot.KIND_PLACEHOLDER:
			return true
	return false


func _arena_tiles() -> int:
	var tiles: int = int(ARENA_TILES)
	var snap := GameSession.curr_snapshot
	if snap == null:
		return tiles
	var max_c: float = float(tiles)
	max_c = maxf(max_c, snap.player_x + 2.0)
	max_c = maxf(max_c, snap.player_y + 2.0)
	for e in snap.enemies:
		max_c = maxf(max_c, e.x + 2.0)
		max_c = maxf(max_c, e.y + 2.0)
	for portal in snap.portals:
		max_c = maxf(max_c, portal.x + 2.0)
		max_c = maxf(max_c, portal.y + 2.0)
	return int(ceil(max_c))


func _draw() -> void:
	var tiles := _arena_tiles()
	var px := SimConstants.TILE_PX
	var size := float(tiles) * px
	var crypt := _in_crypt()
	var floor_c := CRYPT_FLOOR if crypt else Color(0.09, 0.13, 0.16)
	var dark := CRYPT_DARK if crypt else Color(0.13, 0.18, 0.22)
	var edge := Color(0.78, 0.58, 0.28, 0.55) if crypt else Color(0.48, 0.82, 0.78, 0.55)
	draw_rect(Rect2(0.0, 0.0, size, size), floor_c)
	for y in range(tiles):
		for x in range(tiles):
			if (x + y) % 2 == 0:
				draw_rect(Rect2(float(x) * px, float(y) * px, px, px), dark)
	draw_rect(Rect2(0.0, 0.0, size, size), edge, false, 2.0)
	_draw_hearth_landmarks()
	_draw_seal()
	_draw_hazards()


func _physics_process(delta: float) -> void:
	var feel: FeelSettings = GameSession.feel()
	if feel != null:
		_sticks.set_feel(feel)
	_sample_input(delta)


func _process(delta: float) -> void:
	_tick_hit_feel(delta)
	_tick_seal_cue(delta)
	_update_player_view()
	_update_enemy_views()
	_update_shot_views()
	_update_pattern_views()
	_telegraphs.sync(GameSession.curr_snapshot)
	_update_bag_views()
	_update_portal_views()
	_update_hud()
	_update_board()
	queue_redraw()
	_update_combat_floaters()
	_sync_float_labels(delta)
	if _hint_touch != _sticks.using_touch:
		_refresh_hint()


func _refresh_hint() -> void:
	_hint_touch = _sticks.using_touch
	if _hint_touch:
		_hint.text = "Left stick moves · right stick aims and fires · ability above the right stick · interact appears beside it when something is in range · a Burrmite, a Driftcap Spore, and a Hollowmere portal share the yard · beat the Tallow Warden to open the vault exit"
	else:
		_hint.text = "WASD or left stick to move · mouse or right stick to aim · hold left click or RT to fire · Space, right-click or LB for ability · E or Y to loot or enter · 1–8 equip · a Burrmite, a Driftcap Spore, and a Hollowmere portal share the yard · beat the Tallow Warden to open the vault exit"


func _sample_input(delta: float) -> void:
	if _sticks.using_touch:
		GameSession.move_x = _sticks.move_x
		GameSession.move_y = _sticks.move_y
		GameSession.aim = _sticks.aim
		GameSession.fire_held = _sticks.fire_held
		if _sticks.consume_ability_pressed():
			GameSession.ability_pressed = true
		if _sticks.consume_interact_pressed():
			_board_interact()
			GameSession.clear_portal_error()
			GameSession.interact_pressed = true
			GameSession.interact_target_id = _nearest_prompt_interactable_id()
		return
	GameSession.move_x = Input.get_axis("move_left", "move_right")
	GameSession.move_y = Input.get_axis("move_up", "move_down")
	GameSession.fire_held = Input.is_action_pressed("fire")
	if Input.is_action_just_pressed("ability"):
		GameSession.ability_pressed = true
	if Input.is_action_just_pressed("interact"):
		_board_interact()
		GameSession.clear_portal_error()
		GameSession.interact_pressed = true
		GameSession.interact_target_id = _nearest_prompt_interactable_id()
	for i in range(1, 9):
		if Input.is_action_just_pressed("inventory_%d" % i):
			GameSession.inventory_slot = i
			_gear_inspect_slot = i
	_poll_ledger_keys()
	var feel: FeelSettings = GameSession.feel()
	var dead: float = feel.gamepad_aim_deadzone if feel != null else 0.0
	var look := Input.get_vector("aim_left", "aim_right", "aim_up", "aim_down", dead)
	if look.length() > 0.0:
		var target: float = atan2(look.y, look.x)
		if not _aim_ready:
			_aim_smoothed = target
			_aim_ready = true
		var half: float = feel.gamepad_aim_halflife_seconds if feel != null else 0.0
		_aim_smoothed = StickMath.smooth_angle(_aim_smoothed, target, delta, half)
		GameSession.aim = _aim_smoothed
	else:
		var player_px := GameSession.interpolated_player_pixels()
		var mouse := get_global_mouse_position()
		GameSession.aim = atan2(mouse.y - player_px.y, mouse.x - player_px.x)
		_aim_smoothed = GameSession.aim
		_aim_ready = true


func _update_player_view() -> void:
	var pos := GameSession.interpolated_player_pixels()
	if _freeze_on:
		pos = _freeze_player
	pos += _player_knock_offset()
	_player.position = pos
	_player.rotation = GameSession.interpolated_aim()
	var snap := GameSession.curr_snapshot
	var feel: FeelSettings = GameSession.feel()
	if snap.player_flash_ticks > 0 and feel != null and ZoneHudFormat.shows_player_taken_feedback(snap):
		_player.color = feel.player_flash_color
	else:
		_player.color = PLAYER_COLOR
	_hp.text = "HP %d / %d" % [snap.player_hp, snap.player_max_hp]
	_camera.position = _player.position


func _diamond(radius_px: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(radius_px, 0.0), Vector2(0.0, radius_px),
		Vector2(-radius_px, 0.0), Vector2(0.0, -radius_px),
	])


func _enemy_shape(radius_px: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(radius_px * 1.15, 0.0), Vector2(0.0, radius_px * 0.85),
		Vector2(-radius_px * 0.7, radius_px * 0.7),
		Vector2(-radius_px * 0.7, -radius_px * 0.7), Vector2(0.0, -radius_px * 0.85),
	])


func _circle_shape(radius_px: float, sides: int = 10) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in range(sides):
		var a: float = TAU * float(i) / float(sides)
		pts.append(Vector2(cos(a) * radius_px, sin(a) * radius_px))
	return pts


func _warden_shape(radius_px: float) -> PackedVector2Array:
	# Stacked candle silhouette, taller than trash enemies.
	return PackedVector2Array([
		Vector2(0.0, -radius_px * 1.25),
		Vector2(radius_px * 0.28, -radius_px * 0.85),
		Vector2(radius_px * 0.55, -radius_px * 0.15),
		Vector2(radius_px * 0.7, radius_px * 0.85),
		Vector2(0.0, radius_px * 1.05),
		Vector2(-radius_px * 0.7, radius_px * 0.85),
		Vector2(-radius_px * 0.55, -radius_px * 0.15),
		Vector2(-radius_px * 0.28, -radius_px * 0.85),
	])


func _cap_shape(radius_px: float) -> PackedVector2Array:
	# Wide mushroom cap, distinct from the Burrmite silhouette.
	return PackedVector2Array([
		Vector2(radius_px * 1.15, 0.15 * radius_px),
		Vector2(radius_px * 0.85, 0.55 * radius_px),
		Vector2(0.0, 0.45 * radius_px),
		Vector2(-radius_px * 0.85, 0.55 * radius_px),
		Vector2(-radius_px * 1.15, 0.15 * radius_px),
		Vector2(-radius_px * 0.7, -0.45 * radius_px),
		Vector2(0.0, -0.70 * radius_px),
		Vector2(radius_px * 0.7, -0.45 * radius_px),
	])


func _acquire_view(
	parent: Node2D,
	pool: Dictionary,
	free: Array[Polygon2D],
	id: int,
	color: Color,
	radius_px: float,
	kind: String
) -> Polygon2D:
	if pool.has(id):
		return pool[id]
	# Reuse a recycled view only when radius, kind and color match, so a
	# brown bag cannot inherit a gold bag's color. Color is also written
	# on reuse so a mismatch can never show the previous tint.
	for i in range(free.size() - 1, -1, -1):
		var cand: Polygon2D = free[i]
		if float(cand.get_meta("r", -1.0)) == radius_px \
				and String(cand.get_meta("kind", "")) == kind \
				and cand.get_meta("color", Color(0, 0, 0, 0)) == color:
			free.remove_at(i)
			cand.color = color
			cand.visible = true
			pool[id] = cand
			_ensure_shot_outline(cand, parent, radius_px)
			return cand
	var view := Polygon2D.new()
	view.color = color
	if kind == "enemy":
		view.polygon = _enemy_shape(radius_px)
	elif kind == "warden":
		view.polygon = _warden_shape(radius_px)
	elif kind == "driftcap":
		view.polygon = _cap_shape(radius_px)
	elif kind == "spore":
		view.polygon = _circle_shape(radius_px)
	else:
		view.polygon = _diamond(radius_px)
	view.set_meta("r", radius_px)
	view.set_meta("kind", kind)
	view.set_meta("color", color)
	parent.add_child(view)
	pool[id] = view
	_ensure_shot_outline(view, parent, radius_px)
	return view


func _release_unused(pool: Dictionary, free: Array[Polygon2D], live: Dictionary) -> void:
	for id in pool.keys():
		if not live.has(id):
			var view: Polygon2D = pool[id]
			view.visible = false
			free.append(view)
			pool.erase(id)


func _update_shot_views() -> void:
	var time := GameSession.render_time_ticks()
	var live: Dictionary = {}
	for shot in GameSession.curr_snapshot.projectiles:
		var elapsed: float = time - float(shot.spawn_tick)
		if elapsed < 0.0 or elapsed >= float(shot.lifetime_ticks):
			continue
		if shot.distance_at_time(time) >= shot.range_tiles:
			continue
		live[shot.id] = shot
	_release_unused(_shot_views, _shot_free, live)
	for id in live.keys():
		var shot: SimProjectile = live[id]
		var r: float = shot.radius_tiles * SimConstants.TILE_PX
		var view := _acquire_view(_shots, _shot_views, _shot_free, id, SHOT_COLOR, r, "diamond")
		view.position = shot.pixel_position_at_time(time)


func _update_pattern_views() -> void:
	var time := GameSession.render_time_ticks()
	var live: Dictionary = {}
	for b in GameSession.curr_snapshot.pattern_bullets:
		var elapsed: float = time - float(b.spawn_tick)
		if elapsed < 0.0 or elapsed >= float(b.lifetime_ticks):
			continue
		if b.speed * elapsed * SimConstants.TICK_DT >= b.range_tiles:
			continue
		live[b.id] = b
	_release_unused(_pattern_views, _pattern_free, live)
	for id in live.keys():
		var b: PatternBullet = live[id]
		var r: float = b.radius_tiles * SimConstants.TILE_PX
		var is_spore: bool = b.pattern_id == "spore_ring"
		var color: Color = SPORE_COLOR if is_spore else PATTERN_COLOR
		var kind: String = "spore" if is_spore else "diamond"
		var view := _acquire_view(_patterns, _pattern_views, _pattern_free, id, color, r, kind)
		view.position = b.pixel_position_at_time(time)


func _update_enemy_views() -> void:
	var prev := GameSession.prev_snapshot
	var curr := GameSession.curr_snapshot
	var alpha := GameSession.alpha
	var prev_by_id: Dictionary = {}
	for e in prev.enemies:
		prev_by_id[e.id] = e
	var live: Dictionary = {}
	for e in curr.enemies:
		live[e.id] = e
	_release_unused(_enemy_views, _enemy_free, live)
	for id in live.keys():
		var e: EnemySnapshot = live[id]
		var r: float = e.radius * SimConstants.TILE_PX
		var is_cap: bool = e.def_id == "driftcap_spore"
		var is_warden: bool = e.def_id == "tallow_warden"
		var is_acolyte: bool = e.def_id == "waxen_acolyte"
		var color: Color = ENEMY_COLOR
		var kind: String = "enemy"
		if is_cap:
			color = DRIFTCAP_COLOR
			kind = "driftcap"
		elif is_warden:
			color = _warden_color(e)
			kind = "warden"
		elif is_acolyte:
			color = ACOLYTE_COLOR
		var view := _acquire_view(_enemies, _enemy_views, _enemy_free, id, color, r, kind)
		var x: float = e.x
		var y: float = e.y
		if prev_by_id.has(id):
			var p: EnemySnapshot = prev_by_id[id]
			x = lerpf(p.x, e.x, alpha)
			y = lerpf(p.y, e.y, alpha)
		view.position = Vector2(x * SimConstants.TILE_PX, y * SimConstants.TILE_PX)
		# Rooted Driftcaps and the Warden's candle body do not spin with aim.
		if not is_cap and not is_warden:
			view.rotation = e.aim
		var feel: FeelSettings = GameSession.feel()
		if e.flash_ticks > 0 and feel != null:
			view.color = feel.enemy_flash_color
		else:
			view.color = color
		view.position += _knock_for_target(e.id)

## Hearth portal board. The board is a Hearth landmark, not a snapshot
## portal, so the arena owns its prompt and panel. The host decides every
## rule (zone, range, the one-portal limit, the cooldown); the panel only asks.
func _setup_board() -> void:
	_board_panel = BoardPanel.new()
	var layer := CanvasLayer.new()
	layer.layer = 9
	var anchor := Control.new()
	anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(anchor)
	anchor.add_child(_board_panel)
	add_child(layer)
	_board_panel.setup(GameSession.board, _lobby_ui)
	_board_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	_board_panel.visible = false
	_board_panel.refresh_requested.connect(_on_board_refresh)
	_board_panel.open_requested.connect(_on_board_open)
	# A joined client has no position in its snapshot yet, so it cannot be
	# told it is near the board: a button opens the panel and the host checks
	# the range. A position-known viewer (solo, listen host) gets the E prompt.
	_board_btn = Button.new()
	_board_btn.name = "BoardButton"
	_board_btn.text = _lobby_ui.text("board_open_prompt") if _lobby_ui.is_valid() else ""
	_board_btn.visible = false
	_board_btn.pressed.connect(_on_board_button)
	_instance_list.get_parent().add_child(_board_btn)


func _board_position_known(snap: WorldSnapshot) -> bool:
	return snap != null and snap.player_max_hp > 0


func _board_distance(snap: WorldSnapshot) -> float:
	if not _in_hearth(snap) or not _board_position_known(snap):
		return INF
	if _hearth_layout == null:
		_hearth_layout = HearthLayout.load_default()
	if not _hearth_layout.is_valid():
		return INF
	var board: Dictionary = _hearth_layout.landmark("portal_board")
	if board.is_empty():
		return INF
	var at: Vector2 = board["pos"]
	return SimConstants.interact_distance(snap.player_x, snap.player_y, at.x, at.y)


func _board_in_prompt_range() -> bool:
	if GameSession.catalog == null or GameSession.catalog.scaling == null:
		return false
	var d: float = _board_distance(GameSession.curr_snapshot)
	return GameSession.catalog.scaling.in_prompt_range(d)


func _board_in_accept_range() -> bool:
	if GameSession.catalog == null or GameSession.catalog.scaling == null:
		return false
	var d: float = _board_distance(GameSession.curr_snapshot)
	return GameSession.catalog.scaling.in_accept_range(d)


## Interact opens the board when it is in prompt range and nothing nearer
## (a drop or a portal) takes the press.
func _board_interact() -> void:
	if _board_panel == null or _board_panel.is_open():
		return
	if _board_in_prompt_range() and _nearest_prompt_interactable_id() == 0:
		_board_panel.open_panel()


func _on_board_button() -> void:
	if _board_panel != null and not _board_panel.is_open():
		_board_panel.open_panel()


func _on_board_refresh() -> void:
	if GameSession.board_available():
		GameSession.request_board_list()


func _on_board_open() -> void:
	if GameSession.board_available():
		GameSession.request_open_board_portal()


func _update_board() -> void:
	if _board_panel == null:
		return
	var snap := GameSession.curr_snapshot
	var in_hearth: bool = _in_hearth(snap)
	var known: bool = _board_position_known(snap)
	_board_btn.visible = in_hearth and not known and not _board_panel.is_open()
	if _board_panel.is_open():
		# Leave the Hearth, or walk out of the host's range, and it closes.
		if not in_hearth or (known and not _board_in_accept_range()):
			_board_panel.close_panel()
			return
		_board_panel.sync(GameSession.board_available())


func _on_loot_pressed() -> void:
	_board_interact()
	GameSession.clear_portal_error()
	GameSession.interact_pressed = true
	GameSession.interact_target_id = _nearest_prompt_interactable_id()


func _on_viewport_size_changed() -> void:
	_apply_prompt_wrap()


func _apply_prompt_wrap() -> void:
	if _prompt == null or _lobby_ui == null or not _lobby_ui.is_valid():
		return
	_lobby_ui.apply_message_label(_prompt, get_viewport_rect().size.x)


func _on_hello_join_refused(_text: String) -> void:
	_return_to_lobby_on_join_refuse()


func _return_to_lobby_on_join_refuse() -> void:
	get_tree().change_scene_to_file("res://src/render/lobby_browser.tscn")


func _prompt_range() -> float:
	if GameSession.catalog != null and GameSession.catalog.scaling != null:
		return GameSession.catalog.scaling.interact_prompt_range_tiles
	return 0.0


func _nearest_prompt_interactable_id() -> int:
	var snap := GameSession.curr_snapshot
	if snap == null or GameSession.catalog == null or GameSession.catalog.scaling == null:
		return 0
	var best_id: int = 0
	var best_d: float = _prompt_range()
	for bag in snap.ground_drops:
		var d: float = SimConstants.interact_distance(snap.player_x, snap.player_y, bag.x, bag.y)
		if GameSession.catalog.scaling.in_prompt_range(d) and d <= best_d:
			best_d = d
			best_id = bag.id
	for portal in snap.portals:
		if not portal.is_interactable() or not portal.appears_open():
			continue
		var d: float = SimConstants.interact_distance(snap.player_x, snap.player_y, portal.x, portal.y)
		if GameSession.catalog.scaling.in_prompt_range(d) and d <= best_d:
			best_d = d
			best_id = portal.id
	return best_id


func _nearest_portal() -> PortalSnapshot:
	var snap := GameSession.curr_snapshot
	if snap == null:
		return null
	var id: int = _nearest_prompt_interactable_id()
	for portal in snap.portals:
		if portal.id == id and portal.is_interactable():
			return portal
	return null


func _nearest_portal_for_prompt() -> PortalSnapshot:
	var snap := GameSession.curr_snapshot
	if snap == null:
		return null
	var best: PortalSnapshot = null
	var best_d: float = INF
	for portal in snap.portals:
		if not portal.is_interactable():
			continue
		var d: float = SimConstants.interact_distance(snap.player_x, snap.player_y, portal.x, portal.y)
		if GameSession.catalog.scaling.in_prompt_range(d) and d < best_d:
			best_d = d
			best = portal
	return best


func _bag_in_range() -> bool:
	return _nearest_prompt_interactable_id() != 0


func _update_hud() -> void:
	var snap := GameSession.curr_snapshot
	var zone_text: String = ZoneHudFormat.zone_label(snap, _lobby_ui)
	_zone.text = zone_text
	_zone.visible = zone_text != ""
	var class_text: String = ZoneHudFormat.class_change_hint(snap, _lobby_ui)
	_class_hint.text = class_text
	_class_hint.visible = class_text != ""
	_refresh_class_picker(snap)
	_hp.text = "HP %d / %d" % [snap.player_hp, snap.player_max_hp]
	_level.text = "Lv %d" % snap.player_level
	var need: int = snap.xp_to_next_tenths
	var have: int = snap.xp_tenths
	var frac: float = 0.0
	if need > 0:
		frac = clampf(float(have) / float(need), 0.0, 1.0)
	_xp.text = "XP %.1f / %.1f" % [float(have) / 10.0, float(need) / 10.0]
	_xp_bar.value = frac
	var parts: PackedStringArray = PackedStringArray()
	for i in range(snap.inventory.size()):
		var it: ItemState = snap.inventory[i]
		if it != null:
			parts.append("%d:%s" % [i + 1, it.display_name()])
		else:
			parts.append("%d:—" % [i + 1])
	var eq: String = "eq:"
	if snap.equipped_weapon != null:
		eq += " " + snap.equipped_weapon.display_name()
	if snap.equipped_armor != null:
		eq += " " + snap.equipped_armor.display_name()
	if snap.equipped_charm != null:
		eq += " " + snap.equipped_charm.display_name()
	_inv.text = " ".join(parts) + "  " + eq
	if snap.pending_glint > 0:
		_inv.text += "  Glint %s (pending)" % GearFormat.format_amount(snap.pending_glint, _gear_ui)
	_update_gear_inspect(snap)
	var focus_show: int = int(snap.player_focus)
	var ability_name: String = snap.ability_name if snap.ability_name != "" else "Ability"
	# Remaining cooldown can exceed the current ability's max after a class
	# change; the display fraction is clamped to 1.
	var _cd_frac: float = snap.ability_cooldown_frac()
	if snap.ability_cooldown_ticks > 0:
		var secs: float = float(snap.ability_cooldown_ticks) * SimConstants.TICK_DT
		_ability.text = "%s  %.1fs  Focus %d / %d" % [ability_name, secs, focus_show, snap.player_focus_max]
		_ability.set_meta("cooldown_frac", _cd_frac)
	else:
		_ability.text = "%s  Ready  Focus %d / %d" % [ability_name, focus_show, snap.player_focus_max]
	var portal := _nearest_portal_for_prompt()
	var err_text: String = GameSession.portal_error_text
	if portal != null:
		var m_label: String = "×%.2f" % (float(portal.m100) / 100.0)
		if portal.kind == PortalSnapshot.KIND_ENTER:
			if portal.appears_full() and _lobby_ui != null and _lobby_ui.is_valid():
				_prompt.text = _lobby_ui.text("portal_full")
			elif not portal.appears_open() and _lobby_ui != null and _lobby_ui.is_valid():
				_prompt.text = _lobby_ui.text("portal_closed")
			else:
				_prompt.text = "E to enter %s  ·  E%d  %s" % [portal.dungeon_name, portal.content_level, m_label]
			_loot_btn.text = "Enter"
		else:
			var gate_text: String = ZoneHudFormat.gate_prompt(snap, portal, _lobby_ui)
			if gate_text != "":
				_prompt.text = gate_text
				_loot_btn.text = "Enter"
			else:
				_prompt.text = "E to leave %s" % portal.dungeon_name
				_loot_btn.text = "Leave"
		if err_text != "":
			_prompt.text = err_text + "  ·  " + _prompt.text
		_prompt.visible = true
	elif err_text != "":
		_prompt.text = err_text
		_prompt.visible = true
		_loot_btn.text = "Loot"
	elif _board_in_prompt_range() and _board_panel != null and not _board_panel.is_open() and _lobby_ui.is_valid():
		_prompt.text = _lobby_ui.text("board_prompt")
		_prompt.visible = true
		_loot_btn.text = "Loot"
	else:
		_prompt.text = ""
		_prompt.visible = false
		_loot_btn.text = "Loot"
	_loot_btn.visible = false
	_sticks.interact_available = _sticks.using_touch and (_bag_in_range() or _board_in_prompt_range())
	_refresh_instance_list()


func _refresh_class_picker(snap: WorldSnapshot) -> void:
	if _class_picker == null:
		return
	var enabled: bool = ClassChangeClient.picker_enabled(snap)
	_class_picker.visible = enabled
	if not enabled:
		return
	if not _class_picker_ready:
		_fill_class_picker()
	# Keep the current class highlighted without sending.
	var current: String = GameSession.class_change.current_class(
		snap.player_class_id if snap != null else ""
	)
	if current != "":
		for i in range(_class_picker.item_count):
			if String(_class_picker.get_item_metadata(i)) == current:
				_class_picker.set_block_signals(true)
				_class_picker.select(i)
				_class_picker.set_block_signals(false)
				break


func _fill_class_picker() -> void:
	_class_picker.clear()
	if GameSession.catalog == null:
		return
	for id in GameSession.catalog.pickable_class_ids():
		var def: ClassDef = GameSession.catalog.class_def(String(id))
		if def == null:
			continue
		var label: String = def.display_name if def.display_name != "" else def.id
		var idx: int = _class_picker.add_item(label)
		_class_picker.set_item_metadata(idx, def.id)
	_class_picker_ready = _class_picker.item_count > 0


func _on_class_picked(index: int) -> void:
	if _class_picker == null or index < 0 or index >= _class_picker.item_count:
		return
	var class_id: String = String(_class_picker.get_item_metadata(index))
	var snap := GameSession.curr_snapshot
	if not ClassChangeClient.picker_enabled(snap):
		return
	var now_sec: float = Time.get_ticks_msec() / 1000.0
	var snap_class: String = snap.player_class_id if snap != null else ""
	if not GameSession.class_change.should_send(class_id, snap_class, now_sec, GameSession._now_tick()):
		return
	GameSession.request_change_class(class_id)


func _refresh_instance_list() -> void:
	if _instance_list == null:
		return
	var client: LobbyClient = GameSession.lobby_client
	var seq: int = client.instances_seq if client != null else -1
	if seq == _instances_seq:
		return
	_instances_seq = seq
	_instance_list.clear()
	if client == null or client.instances.is_empty() or _lobby_ui == null or not _lobby_ui.is_valid():
		_instance_list.visible = false
		return
	for info in client.instances:
		if info is Dictionary:
			_instance_list.add_item(InstanceRowFormat.format(info, _lobby_ui))
	_instance_list.visible = _instance_list.item_count > 0


func _selected_gear_item(snap: WorldSnapshot) -> ItemState:
	if snap != null and _gear_inspect_slot >= 1 and _gear_inspect_slot <= snap.inventory.size():
		return snap.inventory[_gear_inspect_slot - 1]
	return null


func _update_gear_inspect(snap: WorldSnapshot) -> void:
	if _gear == null:
		return
	_bind_ledger_client()
	if _ledger_actions != null:
		_ledger_actions.poll_timeout()
	if _gear_hud == null and GameSession.catalog != null and _gear_ui != null and _gear_ui.is_valid():
		_gear_hud = GearHudFormat.new(GameSession.catalog, _gear_ui)
	if _ledger_actions == null and _gear_ui != null and _gear_ui.is_valid():
		_ledger_actions = GearLedgerActions.new(_gear_ui, null, false)
	var item: ItemState = _selected_gear_item(snap)
	var uid: String = item.drop_id if item != null else ""
	if _ledger_actions != null:
		_ledger_actions.confirm.note_selection(uid)
	if item == null or _gear_hud == null:
		_gear.text = ""
		_gear.visible = false
		_update_gear_confirm_views(null, snap)
		_update_gear_slot_buttons(snap)
		return
	var equipped: ItemState = _equipped_for_slot(snap, item.slot)
	var status: String = ""
	var ready: bool = false
	if _ledger_actions != null:
		status = _ledger_actions.hold_prompt(uid)
		if status == "":
			status = _ledger_actions.status_for(uid)
		ready = _ledger_actions.can_send()
	var touch: bool = _sticks != null and _sticks.using_touch
	var text: String = _gear_hud.inspect_panel(
		item, equipped, _gear_content_level(snap), snap.player_level, _in_hearth(snap),
		ready, "", status, true, touch,
	)
	_gear.text = text
	_gear.visible = text != ""
	_update_gear_confirm_views(item, snap)
	_update_gear_slot_buttons(snap)


## Fill ring (desktop hold) and the Sell / Salvage buttons (touch).
func _update_gear_confirm_views(item: ItemState, snap: WorldSnapshot) -> void:
	if _gear_ring != null:
		var p: float = 0.0
		if _ledger_actions != null and item != null and _ledger_actions.confirm.hold_uid() == item.drop_id:
			p = _ledger_actions.confirm.hold_progress(Time.get_ticks_msec())
		_gear_ring.progress = p
	if _gear_buttons == null:
		return
	var show: bool = item != null and _ledger_actions != null and _sticks != null and _sticks.using_touch \
		and _gear_ui != null and _gear_ui.is_valid() and _in_hearth(snap)
	_gear_buttons.visible = show
	if not show:
		return
	var uid: String = item.drop_id
	_gear_sell_btn.visible = _gear_ui.command_ready(LedgerWire.CMD_SELL)
	_gear_salvage_btn.visible = _gear_ui.command_ready(LedgerWire.CMD_SALVAGE)
	_gear_sell_btn.text = _ledger_actions.button_label(GearConfirm.ACTION_SELL, uid)
	_gear_salvage_btn.text = _ledger_actions.button_label(GearConfirm.ACTION_SALVAGE, uid)


## Android inventory slots: at least touch_min_dp square, touch_gap_dp apart,
## two rows of four so they fit a narrow screen. A tap selects the inspected
## item; it does not equip.
func _build_gear_slot_buttons(parent: Control) -> void:
	_gear_slots = VBoxContainer.new()
	_gear_slots.name = "GearSlotButtons"
	_gear_slots.visible = false
	var gap: int = _touch_gap_px()
	var min_px: float = _touch_min_px()
	_gear_slots.add_theme_constant_override("separation", gap)
	_gear_slot_btns.clear()
	var row: HBoxContainer = null
	for i in range(1, 9):
		if i == 1 or i == 5:
			row = HBoxContainer.new()
			row.name = "GearSlotRow%d" % (1 if i == 1 else 2)
			row.add_theme_constant_override("separation", gap)
			_gear_slots.add_child(row)
		var b := Button.new()
		b.name = "GearSlot%d" % i
		b.text = str(i)
		b.custom_minimum_size = Vector2(min_px, min_px)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_on_gear_slot_pressed.bind(i))
		_gear_slot_btns.append(b)
		row.add_child(b)
	parent.add_child(_gear_slots)


func _on_gear_slot_pressed(slot: int) -> void:
	_gear_inspect_slot = slot
	_update_gear_inspect(GameSession.curr_snapshot)


func _update_gear_slot_buttons(snap: WorldSnapshot) -> void:
	if _gear_slots == null:
		return
	var touch: bool = _sticks != null and _sticks.using_touch
	_gear_slots.visible = touch
	if not touch:
		return
	for i in range(_gear_slot_btns.size()):
		var b: Button = _gear_slot_btns[i]
		var slot: int = i + 1
		var filled: bool = snap != null and i < snap.inventory.size() and snap.inventory[i] != null
		b.text = str(slot)
		if slot == _gear_inspect_slot:
			b.modulate = Color(1.15, 1.1, 0.7)
		elif filled:
			b.modulate = Color.WHITE
		else:
			b.modulate = Color(0.75, 0.75, 0.75)


## Android Sell and Salvage buttons: at least touch_min_dp square, touch_gap_dp
## apart, below the panel and away from the stick cluster. First tap arms,
## second tap inside the window confirms (GearConfirm).
func _build_gear_buttons(parent: Control) -> void:
	_gear_buttons = HBoxContainer.new()
	_gear_buttons.name = "GearConfirmButtons"
	_gear_buttons.visible = false
	_gear_buttons.add_theme_constant_override("separation", _touch_gap_px())
	var min_px: float = _touch_min_px()
	_gear_sell_btn = _make_confirm_button("GearSellButton", GearConfirm.ACTION_SELL, min_px)
	_gear_salvage_btn = _make_confirm_button("GearSalvageButton", GearConfirm.ACTION_SALVAGE, min_px)
	_gear_buttons.add_child(_gear_sell_btn)
	_gear_buttons.add_child(_gear_salvage_btn)
	parent.add_child(_gear_buttons)


func _make_confirm_button(node_name: String, action: String, min_px: float) -> Button:
	var b := Button.new()
	b.name = node_name
	b.custom_minimum_size = Vector2(min_px, min_px)
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(_on_gear_confirm_button.bind(action))
	return b


## dp -> pixels: 1 dp is 1 px at 160 dpi.
func _dp_scale() -> float:
	return maxf(1.0, float(DisplayServer.screen_get_dpi()) / 160.0)


func _touch_min_px() -> float:
	var min_dp: int = _gear_ui.touch_min_dp if _gear_ui != null else 48
	return ceil(float(min_dp) * _dp_scale())


func _touch_gap_px() -> int:
	var gap_dp: int = _gear_ui.touch_gap_dp if _gear_ui != null else 8
	return int(ceil(float(gap_dp) * _dp_scale()))


func _on_gear_confirm_button(action: String) -> void:
	if _ledger_actions == null:
		return
	var snap: WorldSnapshot = GameSession.curr_snapshot
	var item: ItemState = _selected_gear_item(snap)
	if item == null:
		return
	_ledger_actions.tap(action, item, snap)
	_update_gear_inspect(snap)


func _bind_ledger_client() -> void:
	var lc: LobbyClient = GameSession.lobby_client
	var ready: bool = lc != null and lc.player_id != 0 and lc.connected
	if lc != _ledger_bound:
		if _ledger_bound != null and _ledger_bound.ledger_result_received.is_connected(_on_ledger_result):
			_ledger_bound.ledger_result_received.disconnect(_on_ledger_result)
		_ledger_bound = lc
		if lc != null and not lc.ledger_result_received.is_connected(_on_ledger_result):
			lc.ledger_result_received.connect(_on_ledger_result)
	if _ledger_actions == null and _gear_ui != null and _gear_ui.is_valid():
		_ledger_actions = GearLedgerActions.new(_gear_ui, null, false)
	if _ledger_actions != null:
		_ledger_actions.bind(lc.ledger if lc != null else null, ready)


func _on_ledger_result(request_id: int, code: int, command: String, message: String) -> void:
	if _ledger_actions == null:
		return
	if _ledger_actions.handle_result(request_id, code, command, message):
		_update_gear_inspect(GameSession.curr_snapshot)


## Tier-up keys fire on a press. Sell (X) and Salvage (C) are hold-to-confirm:
## a single press does nothing; GearLedgerActions.hold_step sends the request
## only after the packed hold time on the same selected item.
func _poll_ledger_keys() -> void:
	if _gear_ui == null or not _gear_ui.is_valid() or _ledger_actions == null:
		return
	var snap: WorldSnapshot = GameSession.curr_snapshot
	var item: ItemState = _selected_gear_item(snap) if _gear_inspect_slot >= 1 else null
	var sell_action: String = _gear_ui.input_action(LedgerWire.CMD_SELL)
	var salvage_action: String = _gear_ui.input_action(LedgerWire.CMD_SALVAGE)
	var sell_down: bool = sell_action != "" and Input.is_action_pressed(sell_action)
	var salvage_down: bool = salvage_action != "" and Input.is_action_pressed(salvage_action)
	_ledger_actions.hold_step(sell_down, salvage_down, item, snap)
	if _gear_inspect_slot < 1:
		return
	for name in ["tier_up", "tier_up_batch"]:
		var action: String = _gear_ui.input_action(name)
		if action == "" or not Input.is_action_just_pressed(action):
			continue
		var action_id: String = name
		if name == LedgerWire.CMD_TIER_UP:
			action_id = "tier_up:1"
		_activate_gear_action(action_id)
		return


func _on_gear_meta_clicked(meta: Variant) -> void:
	_activate_gear_action(str(meta))


func _activate_gear_action(action_id: String) -> void:
	if action_id == "" or _ledger_actions == null:
		return
	var snap: WorldSnapshot = GameSession.curr_snapshot
	var item: ItemState = _selected_gear_item(snap)
	if item == null:
		return
	_ledger_actions.activate(action_id, item, snap)
	_update_gear_inspect(snap)


func _equipped_for_slot(snap: WorldSnapshot, slot: String) -> ItemState:
	if snap == null:
		return null
	match slot:
		ItemState.SLOT_WEAPON:
			return snap.equipped_weapon
		ItemState.SLOT_ARMOR:
			return snap.equipped_armor
		ItemState.SLOT_CHARM:
			return snap.equipped_charm
	return null


func _gear_content_level(snap: WorldSnapshot) -> int:
	if snap == null:
		return 1
	if snap.dungeon_id != "" or (snap.zone_known and snap.zone_id != "" and snap.zone_id != "wilds" and snap.zone_id != LocalSim.ZONE_HEARTH):
		for enemy in snap.enemies:
			if enemy != null and enemy.content_level > 0:
				return enemy.content_level
	return maxi(snap.player_level, 1)


func _in_hearth(snap: WorldSnapshot) -> bool:
	if snap == null or not snap.zone_known:
		return false
	return snap.is_town or snap.zone_id == LocalSim.ZONE_HEARTH


func _bag_color(kind: String) -> Color:
	if _gear_ui != null and _gear_ui.is_valid():
		var packed: Color = _gear_ui.bag_color(kind)
		if packed.a > 0.0:
			return packed
	match kind:
		"teal":
			return BAG_TEAL
		"gold":
			return BAG_GOLD
		_:
			return BAG_BROWN


func _update_bag_views() -> void:
	var snap := GameSession.curr_snapshot
	var live: Dictionary = {}
	for bag in snap.ground_drops:
		live[bag.id] = bag
	_release_unused(_bag_views, _bag_free, live)
	for id in live.keys():
		var bag: GroundDrop = live[id]
		var kind: String = "brown"
		if bag.item != null:
			kind = bag.item.bag_color_kind(bag.t_star)
		var view := _acquire_view(_bags, _bag_views, _bag_free, id, _bag_color(kind), 6.0, "diamond")
		view.position = Vector2(bag.x * SimConstants.TILE_PX, bag.y * SimConstants.TILE_PX)



func _ring_shape(radius_px: float, sides: int = 10) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in range(sides):
		var a: float = TAU * float(i) / float(sides)
		pts.append(Vector2(cos(a), sin(a)) * radius_px)
	return pts


func _candle_shape(radius_px: float) -> PackedVector2Array:
	var r: float = radius_px
	return PackedVector2Array([
		Vector2(0.0, -r * 1.6),
		Vector2(r * 0.55, -r * 0.2),
		Vector2(r * 0.35, r * 1.1),
		Vector2(-r * 0.35, r * 1.1),
		Vector2(-r * 0.55, -r * 0.2),
	])


func _update_portal_views() -> void:
	var snap := GameSession.curr_snapshot
	var live: Dictionary = {}
	if snap != null:
		for portal in snap.portals:
			live[portal.id] = portal
	_release_unused(_portal_views, _portal_free, live)
	var spin: float = Time.get_ticks_msec() * 0.0015
	for id in live.keys():
		var portal: PortalSnapshot = live[id]
		var r: float = maxf(portal.radius, 0.4) * SimConstants.TILE_PX
		var kind: String = portal.kind
		var color: Color = PORTAL_COLOR
		if kind == PortalSnapshot.KIND_EXIT:
			color = EXIT_COLOR
		elif kind == PortalSnapshot.KIND_PLACEHOLDER:
			color = PLACEHOLDER_COLOR
		elif kind == PortalSnapshot.KIND_ENTER and not portal.appears_open():
			color = Color(color.r, color.g, color.b, 0.4)
		var view := _acquire_view(_portals, _portal_views, _portal_free, id, color, r, kind)
		view.position = Vector2(portal.x * SimConstants.TILE_PX, portal.y * SimConstants.TILE_PX)
		if kind == PortalSnapshot.KIND_PLACEHOLDER:
			view.polygon = _candle_shape(r)
			view.rotation = 0.0
		else:
			view.polygon = _ring_shape(r)
			view.rotation = spin if kind == PortalSnapshot.KIND_ENTER else -spin
			var core: Polygon2D = view.get_node_or_null("Core")
			if core == null:
				core = Polygon2D.new()
				core.name = "Core"
				view.add_child(core)
			core.color = PORTAL_CORE
			core.polygon = _ring_shape(r * 0.45)

func _padded_polygon(pts: PackedVector2Array, pad: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for pt in pts:
		var n: float = pt.length()
		if n <= 0.0:
			out.append(pt)
		else:
			out.append(pt * ((n + pad) / n))
	return out


func _ensure_shot_outline(view: Polygon2D, parent: Node2D, radius_px: float) -> void:
	if parent != _shots and parent != _patterns:
		return
	var feel: FeelSettings = GameSession.feel()
	if feel == null:
		return
	var is_enemy: bool = parent == _patterns
	var pad: float = feel.enemy_outline_px if is_enemy else feel.player_outline_px
	var col: Color = feel.enemy_outline_color if is_enemy else feel.player_outline_color
	var outline: Polygon2D = view.get_node_or_null("Outline")
	if outline == null:
		outline = Polygon2D.new()
		outline.name = "Outline"
		outline.show_behind_parent = true
		view.add_child(outline)
		view.move_child(outline, 0)
	outline.color = col
	# Grow the live shape so Burrmite diamonds, Driftcap spores, and later
	# Warden pattern shapes all get the same contrast treatment.
	outline.polygon = _padded_polygon(view.polygon, pad)
	var rim: Polygon2D = view.get_node_or_null("Rim")
	if is_enemy and feel.enemy_rim_px > 0.0:
		if rim == null:
			rim = Polygon2D.new()
			rim.name = "Rim"
			rim.show_behind_parent = true
			view.add_child(rim)
			view.move_child(rim, 1)
		rim.color = feel.enemy_rim_color
		rim.polygon = _padded_polygon(view.polygon, feel.enemy_rim_px)
		rim.visible = true
	elif rim != null:
		rim.visible = false
	# radius_px is kept so callers stay unchanged.
	var _r: float = radius_px


func _update_combat_floaters() -> void:
	var curr := GameSession.curr_snapshot
	var feel: FeelSettings = GameSession.feel()
	if curr.tick <= 0:
		_last_player_hp = curr.player_hp
		_last_player_hp_for_heal = curr.player_hp
		_last_enemy_hp.clear()
		_float_tick = curr.tick
		for e in curr.enemies:
			_last_enemy_hp[e.id] = e.hp
		return
	var tick: int = GameSession.last_hit_tick if GameSession.last_hit_tick >= 0 else curr.tick
	if tick <= _float_tick:
		return
	_float_tick = tick
	var stack: float = feel.floater_stack_offset_px if feel != null else 0.0
	var show_taken: bool = ZoneHudFormat.shows_player_taken_feedback(curr)
	if GameSession.last_hits.size() > 0:
		var feel_events: Array = []
		for ev in GameSession.last_hits:
			if ev.kind == HitEvent.KIND_PLAYER_TAKEN and not show_taken:
				continue
			var pos := Vector2(ev.x * SimConstants.TILE_PX, ev.y * SimConstants.TILE_PX)
			if ev.kind == HitEvent.KIND_PLAYER_TAKEN:
				pos = GameSession.interpolated_player_pixels()
			var kind: int = DamageNumberPool.KIND_PLAYER_TAKEN if ev.kind == HitEvent.KIND_PLAYER_TAKEN else DamageNumberPool.KIND_DEALT
			_float_pool.spawn(ev.amount, kind, pos.x, pos.y, stack)
			feel_events.append(ev)
		if not feel_events.is_empty():
			_begin_hit_feel(feel_events)
	else:
		_spawn_from_hp_diff(stack)
	if _last_player_hp_for_heal >= 0 and curr.player_hp > _last_player_hp_for_heal:
		var heal: int = curr.player_hp - _last_player_hp_for_heal
		var p := GameSession.interpolated_player_pixels()
		_float_pool.spawn(heal, DamageNumberPool.KIND_HEAL, p.x, p.y, stack)
	_last_player_hp_for_heal = curr.player_hp
	_last_player_hp = curr.player_hp
	_last_enemy_hp.clear()
	for e in curr.enemies:
		_last_enemy_hp[e.id] = e.hp


func _spawn_from_hp_diff(stack: float) -> void:
	var curr := GameSession.curr_snapshot
	var prev := GameSession.prev_snapshot
	if _last_player_hp >= 0 and curr.player_hp < _last_player_hp and ZoneHudFormat.shows_player_taken_feedback(curr):
		var taken: int = _last_player_hp - curr.player_hp
		var p := GameSession.interpolated_player_pixels()
		_float_pool.spawn(taken, DamageNumberPool.KIND_PLAYER_TAKEN, p.x, p.y, stack)
		var ev := HitEvent.new()
		ev.kind = HitEvent.KIND_PLAYER_TAKEN
		ev.target_id = curr.player_id
		_begin_hit_feel([ev])
	for e in curr.enemies:
		var prev_hp: int = int(_last_enemy_hp.get(e.id, e.hp))
		for p in prev.enemies:
			if p.id == e.id:
				prev_hp = p.hp
				break
		if e.hp < prev_hp:
			var pos := Vector2(e.x * SimConstants.TILE_PX, e.y * SimConstants.TILE_PX)
			_float_pool.spawn(prev_hp - e.hp, DamageNumberPool.KIND_DEALT, pos.x, pos.y, stack)


func _ensure_float_labels(feel: FeelSettings) -> void:
	if _floats == null or feel == null:
		return
	while _float_labels.size() < feel.floater_pool_size:
		var lab := Label.new()
		lab.visible = false
		lab.add_theme_font_size_override("font_size", feel.floater_font_size)
		lab.add_theme_constant_override("outline_size", feel.floater_outline_size)
		lab.add_theme_color_override("font_outline_color", Color(0.05, 0.04, 0.04, 0.9))
		_floats.add_child(lab)
		_float_labels.append(lab)


func _sync_float_labels(dt: float) -> void:
	var feel: FeelSettings = GameSession.feel()
	if feel == null:
		return
	_ensure_float_labels(feel)
	_float_pool.advance(dt, feel.floater_lifetime_seconds, feel.floater_rise_px)
	for i in range(_float_pool.capacity()):
		if i >= _float_labels.size():
			break
		var slot: DamageNumberPool.Slot = _float_pool.slot_at(i)
		var lab: Label = _float_labels[i]
		if slot == null or not slot.active:
			lab.visible = false
			continue
		lab.visible = true
		if slot.kind == DamageNumberPool.KIND_HEAL:
			lab.text = "+%d" % slot.amount
		else:
			lab.text = str(-slot.amount)
		var col: Color = feel.floater_dealt_color
		if slot.kind == DamageNumberPool.KIND_PLAYER_TAKEN:
			col = feel.floater_player_taken_color
		elif slot.kind == DamageNumberPool.KIND_HEAL:
			col = feel.floater_heal_color
		col.a = _float_pool.alpha_of(slot, feel.floater_lifetime_seconds)
		lab.add_theme_color_override("font_color", col)
		lab.position = Vector2(slot.x - 10.0, slot.y - 10.0)


func _warden_color(e: EnemySnapshot) -> Color:
	match e.phase_id:
		"t1", "p2":
			return WARDEN_MELT
		"t2", "p3":
			return WARDEN_LAST
		_:
			return WARDEN_COLOR


func _draw_hearth_landmarks() -> void:
	var snap := GameSession.curr_snapshot
	if snap == null or not _in_hearth(snap):
		return
	if _hearth_layout == null:
		_hearth_layout = HearthLayout.load_default()
	if not _hearth_layout.is_valid():
		return
	var px := SimConstants.TILE_PX
	var font: Font = ThemeDB.fallback_font
	for row in _hearth_layout.landmarks:
		var kind: String = row["kind"]
		var pos: Vector2 = (row["pos"] as Vector2) * px
		var r: float = float(row["radius"]) * px
		var color: Color = HEARTH_LANDMARK_COLORS.get(kind, EXIT_COLOR)
		# The gate is already drawn as a portal ring; the rest are placeholder marks.
		if kind != "gate":
			draw_rect(Rect2(pos - Vector2(r, r), Vector2(r, r) * 2.0), Color(color.r, color.g, color.b, 0.28))
			draw_rect(Rect2(pos - Vector2(r, r), Vector2(r, r) * 2.0), color, false, 2.0)
		var label: String = row["label"]
		var width: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		draw_string(font, pos + Vector2(-width * 0.5, -r - 4.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)


func _draw_seal() -> void:
	var snap := GameSession.curr_snapshot
	if snap == null or not snap.arena_sealed:
		return
	var px := SimConstants.TILE_PX
	for seg in snap.seal_segments:
		var a := Vector2(float(seg.get("x0", 0.0)) * px, float(seg.get("y0", 0.0)) * px)
		var b := Vector2(float(seg.get("x1", 0.0)) * px, float(seg.get("y1", 0.0)) * px)
		# A wide wax glow plus a bright bar so the sealed door reads at a glance.
		draw_line(a, b, SEAL_GLOW, 22.0, true)
		draw_line(a, b, SEAL_COLOR, 7.0, true)
		draw_line(a, b, Color(1.0, 0.95, 0.80, 0.85), 2.0, true)


func _tick_seal_cue(delta: float) -> void:
	var snap := GameSession.curr_snapshot
	var sealed: bool = snap != null and snap.arena_sealed
	if sealed and not _saw_sealed:
		_seal_cue_left = SEAL_CUE_SEC
		if _seal_cue != null:
			_seal_cue.visible = true
	if not sealed:
		_seal_cue_left = 0.0
		if _seal_cue != null:
			_seal_cue.visible = false
	_saw_sealed = sealed
	if _seal_cue_left > 0.0:
		_seal_cue_left = maxf(0.0, _seal_cue_left - delta)
		if _seal_cue_left <= 0.0 and _seal_cue != null:
			_seal_cue.visible = false


func _draw_hazards() -> void:
	if GameSession.curr_snapshot == null:
		return
	var tick: int = GameSession.curr_snapshot.tick
	for h in GameSession.curr_snapshot.hazards:
		if h.shape == "cell":
			# Cell hazards are drawn by the TelegraphLayer, not as pools.
			continue
		var px: float = h.x * SimConstants.TILE_PX
		var py: float = h.y * SimConstants.TILE_PX
		var r: float = h.radius * SimConstants.TILE_PX
		var color: Color = HAZARD_TELEGRAPH if h.is_telegraph(tick) else HAZARD_ACTIVE
		draw_circle(Vector2(px, py), r, color)
		var edge := color
		edge.a = minf(0.85, color.a + 0.35)
		draw_arc(Vector2(px, py), r, 0.0, TAU, 32, edge, 1.5, true)


func _begin_hit_feel(events: Array) -> void:
	var feel: FeelSettings = GameSession.feel()
	if feel == null or events.is_empty():
		return
	_hitstop_left = feel.hitstop_seconds
	_freeze_player = _player.position
	_freeze_on = feel.hitstop_seconds > 0.0
	_knock_age = 0.0
	_knock_active = feel.knockback_px > 0.0
	var taken: bool = false
	for ev in events:
		var hit := ev as HitEvent
		if hit != null and hit.kind == HitEvent.KIND_PLAYER_TAKEN:
			taken = true
			break
	_knock_dir = Vector2(0.0, -1.0) if taken else Vector2(0.0, 1.0)


func _tick_hit_feel(dt: float) -> void:
	if _hitstop_left > 0.0:
		_hitstop_left -= dt
		if _hitstop_left <= 0.0:
			_freeze_on = false
	if _knock_active:
		_knock_age += dt


func _player_knock_offset() -> Vector2:
	var feel: FeelSettings = GameSession.feel()
	if feel == null or not _knock_active or _knock_dir.y > 0.0:
		return Vector2.ZERO
	return _knock_scaled(feel)


func _knock_for_target(_id: int) -> Vector2:
	var feel: FeelSettings = GameSession.feel()
	if feel == null or not _knock_active or _knock_dir.y < 0.0:
		return Vector2.ZERO
	return _knock_scaled(feel)


func _knock_scaled(feel: FeelSettings) -> Vector2:
	var rec: float = feel.knockback_recover_seconds
	if rec <= 0.0:
		_knock_active = false
		return Vector2.ZERO
	var t: float = _knock_age / rec
	if t >= 1.0:
		_knock_active = false
		return Vector2.ZERO
	return _knock_dir * feel.knockback_px * (1.0 - t)
