class_name LobbyHost
extends RefCounted
## Godot-hosted lobby server (stack decision 2b), first cut for the 50-player
## load test. TCPServer + WebSocketPeer speaking proto/v1 through the
## godobuf codec. No MultiplayerAPI / RPCs.
##
## All players share ONE LocalSim (`sim`). Each tick the host feeds every
## player's newest accepted input with sim.apply_input(id, intent), at most
## once per player, then calls sim.step() once. Joins and leaves go through
## sim.add_player / sim.remove_player and take effect at the next step.
## Enemy bullets in the load test come from HostStandinBulletField, a
## labeled stand-in used only when emitter_count > 0 (set by --emitters). A
## normal lobby runs with emitter_count = 0.
##
## Lobby API for the UI (see client/README.md): apply_settings()/settings()
## with LobbySettings, a local player on the same input path as remote ones
## (add_local_player / submit_local_input), world_view() + ticked, and
## import_character() checked against the import flags.
##
## Tick is deadline-based: tick n is due at start + n * period. At most
## MAX_CATCH_UP overdue ticks run back to back; the rest are dropped and
## counted in skipped_ticks. Deadlines and connection timeouts read `clock`
## (a Callable returning microseconds), which tests replace with a fake.
## The sim never reads it.
##
## Connection limits (each a named constant below): a per-connection budget of
## incoming messages per tick, disconnect on sustained excess, a rate limit on
## Error replies, a pre-handshake timeout, and a cap on open connections.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")
const LT := preload("res://src/net/host/loadtest_state_pb.gd")

const MAX_CATCH_UP: int = 5
const PERIOD_USEC: int = 50000  # 1e6 / SimConstants.TICK_HZ
## Stand-in hp pool for HostStandinBulletField hits (load test only).
const START_HP: int = 100
## Class for remote players until the host-lobby protocol carries one, and
## for a join that omits a class. Must exist in the packed class data; the
## host fails closed if it does not.
## TODO(host-lobby protocol PR): take the class from the joining client.
const DEFAULT_CLASS_ID := "thornguard"
## Hosted join state (docs/design/content-v0.1.md §1, phase 1). Applies to
## players the host verifies itself (the listen-host and local players):
## - first join this host session: ready (full Focus, cooldown 0);
## - rejoin with a snapshot: the saved cooldown minus the host ticks elapsed
##   (floor 0) and the saved Focus plus normal regen over them (capped);
## - a rejoin key with no snapshot (already used, dropped, or not issued by
##   this host): conservative, the ability on full cooldown and 0 Focus.
## A local player who leaves before entering the sim leaves no snapshot
## (conservative rejoin), except the listen-host player on the built-in
## player 1: it is in the sim before the first step, so a leave then
## snapshots its ready first-join state and the rejoin is ready.
## Remote joins always start conservative until the handshake verifies an
## identity. Snapshots live as long as this host, at most this many (oldest
## dropped), and stop() clears them.
const MAX_ABILITY_STASH: int = 256
const CONSERVATIVE := {"conservative": true}
const _LOCAL_KEY_PREFIX := "local:"
## Each instance's sim allocates entity ids from its own block, so ids
## stay unique across instances (instance k starts at k * INSTANCE_ID_BLOCK).
const INSTANCE_ID_BLOCK: int = 1 << 40
const EMITTER_RADIUS: float = 0.6
## Matches the Go server's instance.DefaultInstanceID (the smoke instance).
const DEFAULT_INSTANCE_ID: int = 1

## Lobby player cap, same range and default as the Go harness (ER_MAX_PLAYERS).
const MIN_MAX_PLAYERS: int = 1
const MAX_MAX_PLAYERS: int = 50
const DEFAULT_MAX_PLAYERS: int = 50
## Upper bound for the load-test-only override (--loadtest-unsafe-max-players).
const LOADTEST_UNSAFE_MAX_PLAYERS_LIMIT: int = 1000
## Extra connection slots above max_players for handshakes and spectators.
const CONNECTION_SLACK: int = 8
## Incoming messages decoded per connection per tick; the rest are dropped
## without decoding. A well-behaved client sends one InputFrame per tick.
const MAX_MESSAGES_PER_TICK: int = 4
## Close a connection that exceeds the budget this many ticks in a row.
const MAX_OVER_BUDGET_TICKS: int = 20
## Close a connection that has this many messages queued at once.
const MAX_QUEUED_MESSAGES: int = 256
## Error replies per connection per ERROR_WINDOW_TICKS (one second).
const MAX_ERROR_REPLIES_PER_WINDOW: int = 3
const ERROR_WINDOW_TICKS: int = 20
## A connection that has not sent Hello within this long is closed.
const HANDSHAKE_TIMEOUT_USEC: int = 5_000_000

## Stub character blob header for import_character(): magic, format
## version, flags. TODO: real character format + signature.
const IMPORT_MAGIC := "ERC"
const IMPORT_FORMAT_VERSION: int = 1
const IMPORT_FLAG_PLAYED_OFFLINE: int = 1

signal settings_changed(s: LobbySettings)
## Emitted at the end of every host tick, after the sim step and sends.
signal ticked(tick: int)
## A portal entry the host refused (code is a proto ErrorCode).
signal portal_rejected(player_id: int, code: int, reason: String)
## vision §7.2: a death event, raised once per body when it reaches 0 HP,
## wherever it is (including while lingering). The respawn fee and the
## pending-loot steps belong here, at the death itself, never at respawn,
## reconnect or rejoin. `persistent` is false for practice instances.
## TODO(§7.2 steps 1-3): needs a banked wallet and ledger (see _on_death_event).
signal death_event(player_id: int, instance_index: int, persistent: bool)
## vision §7.1: every actual entry into the Hearth zone, whatever the path,
## raised once after the body is placed there. One banking transaction
## belongs here. TODO(§7.1): needs a banked wallet and ledger.
signal hearth_entered(player_id: int)
## A Wilds elite has respawned. The packed announce text is for the Hearth.
signal wilds_announced(text: String)


class HostConn:
	extends RefCounted
	var ws: WebSocketPeer
	var player: HostPlayer = null
	var opened_at_usec: int = 0
	var close_pending: bool = false
	var over_budget_ticks: int = 0
	var error_window_start: int = 0
	var errors_in_window: int = 0
	var last_instance_list_tick: int = -1000
	var last_board_list_tick: int = -1000
	## Last tick a ChangeClass from this peer was considered.
	var last_change_class_tick: int = -1000


## One world the host runs: the overworld (index 0) or a portal dungeon.
## Each has its own LocalSim, ticked once per host tick.
class HostInstance:
	extends RefCounted
	enum Kind { WILDS, HEARTH, DUNGEON }
	var kind: Kind = Kind.WILDS
	## Stable lobby id -> sim id mapping for the public Hearth instance.
	var sim_ids: Dictionary = {}
	var index: int = 0
	var sim: LocalSim
	var dungeon_id: String = ""
	## "<source instance index>:<portal id>" for a dungeon, "" for the overworld.
	var portal_key: String = ""
	var seed: int = 0
	var m100: int = 100
	var grants_persistent: bool = false
	## The transfer this instance was created from (seed, M, B, E, opener),
	## so a reset rebuilds the same slice.
	var created_from: PortalTransfer = null
	var arrival_x: float = 0.0
	var arrival_y: float = 0.0
	## Distinct players this instance may admit, locked at creation (vision §6 rule 5).
	var capacity: int = 0
	var admitted: Dictionary = {}  # lobby player id -> true
	## Host tick the instance was created on (vision §6.1 rule 8 collapse).
	var created_tick: int = 0
	func is_overworld() -> bool:
		return kind == Kind.WILDS
	func is_hearth() -> bool:
		return kind == Kind.HEARTH
	func is_dungeon() -> bool:
		return kind == Kind.DUNGEON


## Admission history outlives the running sim. A closed entrance id never
## creates a replacement instance while its source portal still exists.
class PortalRecord:
	extends RefCounted
	var source: HostInstance
	var portal_id: int
	var instance_id: int = 0
	var instance: HostInstance
	var admitted: Dictionary = {}  # lobby player id -> true. Standard doors keep every admission; persistent doors drop a player who has left the lobby.
	var sim_ids: Dictionary = {}  # lobby player id -> id inside this instance
	## Opener ids as they were in the source world, and in the lobby.
	var opener_source_id: int = 0
	var opener_lobby_id: int = 0
	var opener_lp: int = 0
	## Opened at the Hearth board (not a world, practice or found entrance).
	var is_board: bool = false
	## Board floor slot while the entrance is in the Hearth; -1 otherwise.
	var board_slot: int = -1
	var capacity: int
	var created_tick: int
	var empty_since_tick: int = -1
	var cleared: bool = false
	var closed: bool = false
	## Persistent entrance: no admission expiry, one instance for the life
	## of the host (never closed or replaced), capacity counts occupants.
	var persistent: bool = false
	var grants_persistent: bool = false
	var reset_when_empty: bool = false
	## A Wilds drop, not opened at the board. Never has an opener.
	var found: bool = false


class HostPlayer:
	extends RefCounted
	## Lobby-wide player id (Welcome.player_id); the overworld sim uses it too.
	var id: int = 0
	## Instance this player is in, and their id inside that instance's sim.
	var instance: HostInstance = null
	var sim_id: int = 0
	var loadtest_spread: bool = false
	var progression_entries: Array[Dictionary] = []
	var restore_progression: Dictionary = {}
	## HP of the body this rejoin continues (-1 = none kept).
	var restore_hp: int = -1
	## Steps to finish right after the step that seats this player in the
	## Hearth: {"hp": int} (cap to max; a respawn asks for full), {"class_id":
	## String} (the class-change arrival), {"hearth_entry": true}.
	var arrival: Dictionary = {}
	## Apply the session-only playtest kit after the step that seats this player.
	var apply_playtest_preset: bool = false
	## Class a rejoin asked for while the old body still lingered where the
	## class is locked: applied by the Hearth arrival when the linger ends.
	var pending_class_id: String = ""
	## Tick of the death event already raised for the current body (-1 alive).
	var death_event_tick: int = -1
	## Absolute host-session tick; preserved across every disconnect path.
	var respawn_tick: int = -1
	var seq: int = 0
	## Last seq handed to LocalSim.apply_input. rule 7 activity tracks
	## received input frames: is_new_frame is true only when seq advanced
	## since the last step.
	var fed_seq: int = 0
	var move_x: float = 0.0
	var move_y: float = 0.0
	var aim: float = 0.0
	var fire_held: bool = false
	## Interact presses received since the last tick: [seq, target_id] pairs,
	## in arrival order. Bounded by the per-tick message budget.
	var interacts: Array[PackedInt64Array] = []
	## One-shot ability press from an accepted frame since the last tick.
	## Cleared after the tick it is applied in.
	var ability_pressed: bool = false
	## Interact target accepted by the validator this tick, handed to the
	## shared sim as InputIntent.interact_target_id (0 = none).
	var interact_forward: int = 0
	## Stand-in hp (HostStandinBulletField hits only; the sim keeps real hp).
	var hp: int = START_HP
	var join_tick: int = 0
	var x: float = 0.0
	var y: float = 0.0
	var aim_applied: float = 0.0
	## Hosted on this machine, no socket (add_local_player).
	var is_local: bool = false
	var character: Variant = null
	## Class handed to the shared sim at join.
	var class_id: String = ""
	## True once a sim step has run with this player in it.
	var in_sim: bool = false
	## vision §7.3 disconnect linger: >= 0 while the body stays in its
	## instance after the player left (no input; it can still be hit and
	## die). The seat and id stay held until then.
	var linger_until_tick: int = -1
	## Rejoin key saved at the leave ("" = none), for the linger's end.
	var linger_identity: String = ""
	## First tick the Hearth gate pair accepts this character again.
	var gate_ready_tick: int = 0
	## First tick this character may open another board portal (vision §6.1 rule 10).
	var open_portal_ready_tick: int = 0
	func is_lingering() -> bool:
		return linger_until_tick >= 0
	## Ability state to apply right after the step that adds this player:
	## {"cooldown": int, "focus": float} for a matched identity, CONSERVATIVE
	## otherwise; {} once applied.
	var restore_ability: Dictionary = {}
	var imported_character := PackedByteArray()
	## No sim body and no world position until the Standard respawn tick:
	## a collapse during the wait, or a rejoin before the deadline.
	var unplaced: bool = false
	var unplaced_carry: PlayerCarry = null
	var unplaced_max_hp: int = 0
	func is_unplaced() -> bool:
		return unplaced


# Config
var port: int = 0
var bind_address: String = "127.0.0.1"
var instance_seed: int = 1
var multiplier_m100: int = 100
var arena_size: float = 48.0
## Stand-in enemy emitters for the load test. 0 in a normal lobby.
var emitter_count: int = 0
## Record stats only while at least this many players are connected (0 = any).
var expect_clients: int = 0
## Players allowed at once. Backed by settings().max_players; prefer
## apply_settings(). Lowering it never kicks anyone, it only blocks new joins.
var max_players: int:
	get:
		return _unsafe_max_players if _unsafe_max_players > 0 else _settings.max_players
	set(v):
		# Same validation and settings_changed as apply_settings(); an invalid
		# value is refused and the current cap is kept.
		var s := _settings.duplicate_settings()
		s.max_players = v
		if apply_settings(s) != OK:
			push_warning("LobbyHost.max_players refused: %s" % ", ".join(s.validate()))
## Microsecond clock for deadlines and timeouts. Tests inject a fake.
var clock: Callable = Time.get_ticks_usec
## Validates interact presses (range, once per seq, known/allowed target).
var interact_validator := HostInteractValidator.new()
## Called as on_interact.call(player_id, target_id) for each accepted
## interact press, before the sim step. The default hands the target to the
## shared sim, which picks the bag up into that player's inventory.
var on_interact: Callable = Callable()
## The overworld's shared LocalSim (instances[0].sim).
var sim: LocalSim
## Every running instance; [0] is the overworld. Dungeon instances are
## created by portal transfers and torn down when empty.
var instances: Array[HostInstance] = []
## Load test only: spread joining remote players over this many dungeon
## instances (0 or 1 = everyone stays in the overworld).
var loadtest_instances: int = 0
## Load test only: open the practice door plus N normal overworld entrances.
var loadtest_entrances: int = 0
## Load test only: admit each remote player to a distinct subset of them.
var loadtest_distinct_admitted: bool = false
## Dev and test option, never set in a real lobby: fresh joins land in the
## Wilds instead of the Hearth (vision §7.1), so load rows and the Wilds and
## instance test suites start there. Rejoin routing is unchanged by it.
var join_in_wilds: bool = false
## Dev-only official Hollowmere Vault at E=10, M100=100 (CLI: --playtest-vault).
## Off by default; refused in a release export. Testers join the pre-opened
## vault with a session-only Lp and on-level gear kit; no ledger, bank or
## trade writes.
var playtest_vault: bool = false
## Bank or ledger writes of the playtest kit. Stays 0: the kit is session-only.
var playtest_bank_writes: int = 0
var _playtest_instance: HostInstance = null
const PLAYTEST_DUNGEON_ID := "hollowmere_vault"
const PLAYTEST_M100 := 100
const PLAYTEST_LP := 10
## Dev-only host Warden fight log (CLI: --warden-log). Off by default and
## refused in a release export. Uses the sim API (set_warden_log /
## notify_warden_collapse). Stdout only; never sent to clients; no client
## message can turn it on.
var warden_log: bool = false
## Tests replace this to capture log lines. Empty means print() to stdout.
var warden_log_sink: Callable = Callable()
## Dev-only onboarding log (CLI: --onboard-log, onboarding.md §4). Off by
## default and refused in a release export, like warden_log. Host stdout
## only; never sent to clients; no client message can turn it on. Players are
## written as slot=s<N> and class only.
var onboard_log: bool = false
## Tests replace this to capture onboarding lines. Empty means print().
var onboard_log_sink: Callable = Callable()
var _onboard: OnboardLog = OnboardLog.new()
## Tests replace this to exercise the release-export gate. Empty means
## OS.is_debug_build(). Shared by --playtest-vault, --warden-log and --onboard-log.
var is_debug_build: Callable = Callable()
var _loadtest_admitted: Dictionary = {}  # lobby player id -> true
const LINGER_TICKS: int = 5 * SimConstants.TICK_HZ
const EMPTY_INSTANCE_CLOSE_TICKS: int = 60 * SimConstants.TICK_HZ
const ENTRANCE_LIFETIME_TICKS: int = 120 * SimConstants.TICK_HZ
var _portal_records: Dictionary = {}  # source instance / entrance -> PortalRecord
var _next_instance_index: int = 1
var hearth: HostInstance
var _wilds_gate_id: int = 0
var _hearth_gate_id: int = 0
const GATE_RADIUS := 1.0
const HEARTH_SIZE := 16.0
const HEARTH_GATE := Vector2(8.0, 2.0)
const HEARTH_ARRIVAL := Vector2(8.0, 4.0)
## Asked-for HP on a Standard respawn; the sim caps it at the body's max.
const FULL_HP := 1 << 30
## vision §7.2 step 4: a connected Standard character respawns automatically
## after a 3 s death screen (no button), counted from its death event.
const RESPAWN_DELAY_TICKS: int = 3 * SimConstants.TICK_HZ
## vision §6.1 rule 8: an instance lasts at most 30 min, then collapses and
## everyone inside is moved to the Hearth.
const INSTANCE_MAX_LIFETIME_TICKS: int = 30 * 60 * SimConstants.TICK_HZ
var death_events: int = 0
var hearth_entries: int = 0
## Latest Wilds elite announcement (empty until one fires).
var last_wilds_announcement: String = ""
var respawns: int = 0
var collapses: int = 0
## After any crossing, either gate refuses that character for this long.
const GATE_COOLDOWN_TICKS: int = 5 * SimConstants.TICK_HZ
## vision §6.1 rule 10: after a character opens a portal, they wait this
## long before opening another, in any dungeon.
const OPEN_PORTAL_COOLDOWN_TICKS: int = 60 * SimConstants.TICK_HZ
## The portal board in the Hearth (matches data/hearth.json's portal_board).
const HEARTH_BOARD := Vector2(8.0, 11.0)
## Landmark footprints entrances keep clear of: gate, vendor, stash, board, practice door.
const HEARTH_KEEP_CLEAR: Array = [
	[Vector2(8.0, 2.0), 1.0], [Vector2(3.5, 7.0), 1.0], [Vector2(12.5, 7.0), 1.0],
	[Vector2(8.0, 11.0), 1.2], [Vector2(13.0, 12.5), 1.2]]
const BOARD_ENTRANCE_RADIUS := 0.75
## Floor slots for board entrances sit on a 1.5-tile grid.
const BOARD_SLOT_SPACING := 1.5
var _board_slots: Array[Vector2] = []
var _instance_by_portal: Dictionary = {}  # portal_key -> HostInstance
var portal_rejections: int = 0
var catalog: DataCatalog
## Starter-kit grants applied, and grants refused (nothing was granted).
var starter_kits_granted: int = 0
var starter_kit_failures: int = 0
## Session ledger until #50 (no persistent writes for unverified remotes).
var ledger: HostLedger
## offer_id -> {slot, base_id, tier} for VendorBuy. Filled by the host, not the client.
var vendor_offers: Dictionary = {}
## identity key -> {"id", "cooldown", "focus"} for players who left (bounded
## FIFO). Keys are host-verified identities, never raw player ids.
var _ability_stash: Dictionary = {}
var _ability_stash_order: Array[String] = []
## Host-session Standard respawn deadlines, keyed by the same identity as
## the rejoin store. A dropped rejoin snapshot does not drop these.
var _pending_respawns: Dictionary = {}
## Insertion order of _pending_respawns, so ready records can be pruned
## when the store would otherwise grow without bound.
var _pending_respawn_order: Array[String] = []
## Test hook: the next Hearth seat is refused once, then this is cleared.
var refuse_next_hearth_seat: bool = false
## Overworld player ids this host issued that are still in use: a player in
## the lobby or a rejoin snapshot. Only these are ever re-added. Bounded by
## the lobby plus MAX_ABILITY_STASH; pruned on leave, eviction and stop().
var _issued_player_ids: Dictionary = {}
var _builtin_taken: bool = false

# State
var tick: int = 0
var skipped_ticks: int = 0
var late_ticks: int = 0
var players: Array[HostPlayer] = []
var bullets: HostStandinBulletField
var enemy_hits: int = 0
var player_deaths: int = 0
var peak_players: int = 0
var peak_players_per_instance: Array = []
var last_snapshot_bytes: int = 0
var last_full_bytes: int = 0
# Connection-limit counters
var refused_connections: int = 0
var dropped_messages: int = 0
var budget_disconnects: int = 0
var handshake_timeouts: int = 0
var suppressed_errors: int = 0
## Ability presses handed to the sim (one per accepted pressed seq per tick).
var ability_presses: int = 0

var _settings := LobbySettings.new()
var _unsafe_max_players: int = 0
var _tcp := TCPServer.new()
var _conns: Array[HostConn] = []
var _config: SimConfig
var _start_usec: int = 0
var _n: int = 0  # index of the next due tick

# Stats (only for recorded ticks)
var st_total := PackedInt64Array()
var st_net_in := PackedInt64Array()
var st_sim := PackedInt64Array()
var st_encode := PackedInt64Array()
var st_send := PackedInt64Array()
var st_bullets := PackedInt32Array()
var st_snapshot_bytes_sum: int = 0
## Bytes actually sent per viewer (shared body plus that viewer's fields).
var st_viewer_bytes_sum: int = 0
var st_viewer_packets: int = 0
var st_viewer_bytes_max: int = 0
var _tick_viewer_bytes: int = 0
var _tick_viewer_bytes_max: int = 0
var st_full_bytes_sum: int = 0
var st_packets_sent: int = 0
var st_first_usec: int = -1
var st_last_usec: int = -1
var st_skipped_at_start: int = -1
var st_skipped_at_end: int = 0
var st_inputs: int = 0
var _inputs_this_tick: int = 0


func _init(config: SimConfig = null) -> void:
	_config = config if config != null else SimConfig.new()
	catalog = DataCatalog.load_default()
	ledger = HostLedger.new(catalog)
	sim = LocalSim.new(_config, 0.0, 0.0, catalog)
	sim.drop_roll_seed = _new_drop_roll_seed()
	# LocalSim starts with a solo player 1; the host owns the roster, so
	# drop it at the first step unless a host player 1 joins first.
	sim.remove_player(1)
	var ow := HostInstance.new()
	ow.index = 0
	ow.sim = sim
	ow.grants_persistent = true  # the overworld keeps what players earn
	instances.append(ow)
	_configure_sim()
	_create_hearth()
	interact_validator.resolver = _resolve_bag
	on_interact = _forward_interact
	# Replaced in start(); lets a not-yet-listening host tick local players.
	bullets = HostStandinBulletField.new(instance_seed, 0, arena_size, arena_size)


func _configure_sim() -> void:
	sim.set_bounds(0.0, 0.0, arena_size, arena_size)
	sim.set_world_seed(instance_seed)
	sim.set_lobby_settings(_settings)
	if not sim.wilds_announced.is_connected(_on_wilds_announced):
		sim.wilds_announced.connect(_on_wilds_announced)
	# Ids just below the Wilds gate, so they never collide with player ids.
	sim.configure_wilds_elites(INSTANCE_ID_BLOCK - 2)
	if _wilds_gate_id != 0:
		var gate := sim.portal_by_id(_wilds_gate_id)
		gate.x = arena_size * 0.5
		gate.y = arena_size - GATE_RADIUS


## Host-side seed for drop rolls. Not sent to clients. Stable for the life of this host.
func _new_drop_roll_seed() -> int:
	var raw := Crypto.new().generate_random_bytes(8)
	if raw.size() < 8:
		return 1
	var n: int = raw.decode_s64(0)
	return n if n != 0 else 1


## A permanent safe zone, separate from both the Wilds and dungeon slices.
## No combat content is configured here. Every arrival of vision §7.1 lands
## here: fresh joins and rejoins (_seat_in_hearth), class-change arrivals,
## dungeon exit portals, collapse (rule 8), practice deaths and resets, and
## the Standard respawn of a connected character (_respawn_dead).
func _create_hearth() -> void:
	hearth = HostInstance.new()
	hearth.kind = HostInstance.Kind.HEARTH
	hearth.index = _next_instance_index
	_next_instance_index += 1
	hearth.grants_persistent = true
	hearth.sim = LocalSim.new(_config, HEARTH_ARRIVAL.x, HEARTH_ARRIVAL.y, catalog)
	hearth.sim.remove_player(1)
	var floor_ok := hearth.sim.set_id_floor(hearth.index * INSTANCE_ID_BLOCK)
	assert(floor_ok, "the Hearth id block fits the entity id range")
	hearth.sim.configure_zone(LocalSim.ZONE_HEARTH)
	hearth.sim.set_bounds(0.0, 0.0, HEARTH_SIZE, HEARTH_SIZE)
	hearth.sim.set_lobby_settings(_settings)
	# The Wilds gate id is taken from the top of the overworld id block so it
	# never shifts the shared allocator that issues lobby player ids.
	_wilds_gate_id = _add_zone_gate(sim, Vector2(arena_size * 0.5, arena_size - GATE_RADIUS), INSTANCE_ID_BLOCK - 1)
	_hearth_gate_id = _add_zone_gate(hearth.sim, HEARTH_GATE, hearth.sim.alloc_player_id())


## Dungeons and the Wilds stay in `instances` (index order, teardown and
## load-test spread); the permanent Hearth is stepped and listed with them.
func _all_instances() -> Array[HostInstance]:
	var out: Array[HostInstance] = instances.duplicate()
	if hearth != null:
		out.append(hearth)
	return out


static func _add_zone_gate(psim: LocalSim, at: Vector2, id: int) -> int:
	var gate := PortalSnapshot.new()
	gate.id = id
	gate.x = at.x
	gate.y = at.y
	gate.radius = GATE_RADIUS
	# Reuse the public EXIT shape; host routing distinguishes this exact
	# portal id and source instance. No protocol or dungeon admission change.
	gate.kind = PortalSnapshot.KIND_EXIT
	gate.persistent = true
	gate.grants_persistent = true
	psim.add_portal(gate)
	return gate.id


## Test hook: places a connected, non-lingering player in the Hearth.
func place_in_hearth_for_test(player_id: int) -> bool:
	var p := _find_player(player_id)
	return p != null and not p.is_lingering() and _enter_hearth(p)


## True when the player is in the Hearth and within accept range of the board.
func _at_portal_board(p: HostPlayer) -> bool:
	if p == null or p.is_lingering() or p.instance != hearth:
		return false
	var body := hearth.sim.get_player(p.sim_id)
	var sc := hearth.sim.scaling()
	if body == null or sc == null:
		return false
	return sc.in_accept_range(SimConstants.interact_distance(body.x, body.y, HEARTH_BOARD.x, HEARTH_BOARD.y))


func _board_command_refusal(p: HostPlayer) -> Array:
	if p == null or p.is_lingering() or p.instance != hearth:
		return [PB.ErrorCode.COMMAND_NOT_ALLOWED, "the portal board is only in the Hearth"]
	if not _at_portal_board(p):
		return [PB.ErrorCode.COMMAND_NOT_ALLOWED, "you are not close enough to the portal board"]
	return [0, ""]


## Opens a dungeon entrance from the Hearth board (vision §6.1 rule 10).
## The reserved OpenPortal command stays refused. Sigil payment is a later claim.
## Returns [ErrorCode or 0, reason, portal_id].
func open_board_portal(player_id: int, dungeon_id: String, m100: int = 100) -> Array:
	var p := _find_player(player_id)
	var place := _board_command_refusal(p)
	if int(place[0]) != 0:
		if p != null:
			_reject_portal(p, int(place[0]), String(place[1]))
		return [place[0], place[1], 0]
	var def: DungeonDef = catalog.dungeon(dungeon_id) if catalog != null else null
	if def == null:
		_reject_portal(p, PB.ErrorCode.INSTANCE_NOT_FOUND, "dungeon is not available")
		return [PB.ErrorCode.INSTANCE_NOT_FOUND, "dungeon is not available", 0]
	if not is_m100_allowed(m100) or not hearth.sim.m100_allowed(m100):
		_reject_portal(p, PB.ErrorCode.MULTIPLIER_NOT_ALLOWED, "portal multiplier is not allowed in this lobby")
		return [PB.ErrorCode.MULTIPLIER_NOT_ALLOWED, "portal multiplier is not allowed in this lobby", 0]
	var limit := _open_portal_limit_refusal(p)
	if int(limit[0]) != 0:
		_reject_portal(p, int(limit[0]), String(limit[1]))
		return [limit[0], limit[1], 0]
	var sc := hearth.sim.scaling()
	if sc == null:
		_reject_portal(p, PB.ErrorCode.INSTANCE_NOT_FOUND, "portal entrance is unavailable")
		return [PB.ErrorCode.INSTANCE_NOT_FOUND, "portal entrance is unavailable", 0]
	var slot := _free_board_slot()
	if slot < 0:
		_reject_portal(p, PB.ErrorCode.INSTANCE_FULL, "the portal board is full")
		return [PB.ErrorCode.INSTANCE_FULL, "the portal board is full", 0]
	var body := hearth.sim.get_player(p.sim_id)
	var opener_lp: int = body.level if body != null else 1
	var portal := PortalSnapshot.new()
	portal.id = hearth.sim._alloc_id()
	var at := _board_slot_position(slot)
	portal.x = at.x
	portal.y = at.y
	portal.radius = 0.75
	portal.kind = PortalSnapshot.KIND_ENTER
	portal.dungeon_id = def.id
	portal.dungeon_name = def.name
	portal.m100 = m100
	portal.base_level = sc.instance_base_level(def.base_level, opener_lp)
	portal.content_level = sc.portal_content_level(portal.base_level, m100)
	portal.persistent = false
	portal.grants_persistent = def.grants_persistent
	hearth.sim.add_portal(portal)
	_sync_portal_records()
	var record := _record_for(hearth, portal.id)
	record.is_board = true
	record.board_slot = slot
	record.opener_source_id = p.sim_id
	record.opener_lobby_id = p.id
	record.opener_lp = opener_lp
	p.open_portal_ready_tick = tick + OPEN_PORTAL_COOLDOWN_TICKS
	return [0, "", portal.id]


func _board_slot_count() -> int:
	return _board_slot_table().size()


func _board_slot_position(slot: int) -> Vector2:
	return _board_slot_table()[slot]


## Grid cells on the Hearth floor clear of every landmark, nearest the board first.
func _board_slot_table() -> Array[Vector2]:
	if not _board_slots.is_empty():
		return _board_slots
	var cells: Array[Vector2] = []
	for j in range(5):
		for i in range(9):
			var at := Vector2(2.0 + BOARD_SLOT_SPACING * float(i), 9.0 + BOARD_SLOT_SPACING * float(j))
			if at.y > HEARTH_SIZE - 1.0:
				continue
			var clear := true
			for row in HEARTH_KEEP_CLEAR:
				if at.distance_to(row[0]) < float(row[1]) + BOARD_ENTRANCE_RADIUS + 0.05:
					clear = false
					break
			if clear:
				cells.append(at)
	cells.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		var da := a.distance_to(HEARTH_BOARD)
		var db := b.distance_to(HEARTH_BOARD)
		return da < db if not is_equal_approx(da, db) else (a.y < b.y if a.y != b.y else a.x < b.x))
	_board_slots = cells
	return _board_slots


## Lowest slot not held by an entrance still in the Hearth, or -1 when full.
## An entrance holds its slot until its portal is removed from the Hearth.
func _free_board_slot() -> int:
	var used := {}
	for record in _portal_records.values():
		var rec: PortalRecord = record
		if rec.is_board and rec.board_slot >= 0:
			used[rec.board_slot] = true
	for slot in range(_board_slot_count()):
		if not used.has(slot):
			return slot
	return -1


## Removes board entrances that nobody can use any more: past the entrance
## lifetime with no live instance behind them. A live instance keeps its entrance
## (re-entry) until it closes. Bounded by the live board entrances.
func _prune_board_portals() -> void:
	if hearth == null:
		return
	var drop: Array = []
	for key in _portal_records.keys():
		var rec: PortalRecord = _portal_records[key]
		if not rec.is_board or rec.board_slot < 0:
			continue
		if tick < rec.created_tick + _entrance_lifetime_ticks(rec):
			continue
		if rec.instance != null and not rec.closed:
			continue
		drop.append(key)
	for key in drop:
		var rec: PortalRecord = _portal_records[key]
		hearth.sim.remove_portal(rec.portal_id)
		rec.board_slot = -1
		if rec.instance == null:
			_portal_records.erase(key)


## Drop expired found entrances that no longer have a live instance, so they
## leave the overworld and the open-portal list.
func _prune_found_portals() -> void:
	var drop: Array = []
	for key in _portal_records.keys():
		var rec: PortalRecord = _portal_records[key]
		if not rec.found or rec.instance != null:
			continue
		if tick < rec.created_tick + _entrance_lifetime_ticks(rec):
			continue
		drop.append(key)
	for key in drop:
		var rec: PortalRecord = _portal_records[key]
		if rec.source != null and rec.source.sim != null:
			rec.source.sim.remove_portal(rec.portal_id)
		_portal_records.erase(key)


## vision §6.1 rule 10: one still-open board portal per player, plus the
## shared cooldown. Found and practice entrances have no opener and do not count.
func _open_portal_limit_refusal(p: HostPlayer) -> Array:
	if _has_open_board_portal(p.id):
		return [PB.ErrorCode.OPEN_PORTAL_LIMIT, "you already have a portal open"]
	if tick < p.open_portal_ready_tick:
		return [PB.ErrorCode.OPEN_PORTAL_LIMIT, "you cannot open another portal yet"]
	return [0, ""]


func _has_open_board_portal(player_id: int) -> bool:
	for record in _portal_records.values():
		var rec: PortalRecord = record
		if not rec.is_board or rec.opener_lobby_id != player_id:
			continue
		if rec.persistent or rec.closed:
			continue
		if tick >= rec.created_tick + _entrance_lifetime_ticks(rec):
			continue
		return true
	return false


func _live_board_portal_count() -> int:
	var n := 0
	for record in _portal_records.values():
		var rec: PortalRecord = record
		if not rec.is_board or rec.closed or rec.persistent:
			continue
		if tick >= rec.created_tick + _entrance_lifetime_ticks(rec):
			continue
		n += 1
	return n


func _on_list_board_portals(c: HostConn) -> void:
	if tick - c.last_board_list_tick < SimConstants.TICK_HZ / 2:
		return
	c.last_board_list_tick = tick
	var p: HostPlayer = c.player
	var place := _board_command_refusal(p)
	if int(place[0]) != 0:
		_send_error(c, int(place[0]), String(place[1]))
		return
	c.ws.put_packet(_encode_board_portal_list())


func _on_open_board_portal(c: HostConn, dungeon_id: String, m100: int) -> void:
	var p: HostPlayer = c.player
	var result: Array = open_board_portal(p.id if p != null else 0, dungeon_id, m100)
	if int(result[0]) != 0:
		return
	var out = PB.ServerMessage.new()
	var ok = out.new_open_board_portal_ok()
	ok.set_portal_id(int(result[2]))
	ok.set_dungeon_id(dungeon_id)
	ok.set_m100(m100)
	c.ws.put_packet(out.to_bytes())


func _encode_board_portal_list() -> PackedByteArray:
	var msg = PB.ServerMessage.new()
	var listing = msg.new_board_portal_list()
	listing.set_m100_min(_settings.m100_min)
	listing.set_m100_max(_settings.m100_max)
	if catalog != null:
		var ids: Array = catalog.dungeons.keys()
		ids.sort()
		for did in ids:
			var choice = listing.add_dungeons()
			choice.set_dungeon_id(String(did))
	for value in _portal_records.values():
		var rec: PortalRecord = value
		# A board entrance stays in the list while it holds a floor slot,
		# including after its lifetime if a live instance still uses it.
		# Closed entrances stay listed while they still hold a floor slot.
		if not rec.is_board or rec.board_slot < 0 or rec.persistent:
			continue
		var portal: PortalSnapshot = rec.source.sim.portal_by_id(rec.portal_id) if rec.source != null and rec.source.sim != null else null
		if portal == null:
			continue
		var entry = listing.add_portals()
		entry.set_portal_id(portal.id)
		entry.set_dungeon_id(portal.dungeon_id)
		entry.set_m100(portal.m100)
		entry.set_base_level(portal.base_level)
		entry.set_content_level(portal.content_level)
		entry.set_capacity(rec.capacity)
		entry.set_admitted_count(_admitted_count(rec))
		entry.set_closed(_entrance_closed(rec))
		entry.set_found(rec.found)
		entry.set_expire_tick(rec.created_tick + _entrance_lifetime_ticks(rec))
		if rec.instance != null:
			entry.set_instance(rec.instance.index)
	return msg.to_bytes()


## Moves a body into the Hearth, carrying the character. `respawn` is the
## Standard respawn (vision §7.2 step 4: full HP); `class_id` applies the
## class-change arrival there. Raises the Hearth entry once on success.
func _enter_hearth(p: HostPlayer, respawn: bool = false, class_id: String = "") -> bool:
	if p.is_unplaced() or p.instance == null:
		return _arrive_unplaced_in_hearth(p, class_id)
	if p.instance == hearth:
		if not respawn:
			return false
		var body := hearth.sim.get_player(p.sim_id)
		if body == null:
			return false
		body.hp = 1  # placement caps the requested full HP to the current max
		_finish_arrival(p, {"hp": FULL_HP, "class_id": class_id, "hearth_entry": true})
		p.respawn_tick = -1
		return true
	if not hearth.sim_ids.has(p.id):
		hearth.sim_ids[p.id] = hearth.sim.alloc_player_id()
	if not _move_player(p, hearth, int(hearth.sim_ids[p.id]), HEARTH_ARRIVAL.x, HEARTH_ARRIVAL.y,
			false, respawn):
		return false
	_finish_arrival(p, {"hp": FULL_HP if respawn else -1, "class_id": class_id, "hearth_entry": true})
	if respawn:
		p.respawn_tick = -1
	return true


## Completes a Hearth arrival on a body that is already in the Hearth sim:
## HP (capped at max, never reviving), the class-change arrival, then the
## entry event. Order matters: the class change caps the restored HP.
func _finish_arrival(p: HostPlayer, steps: Dictionary) -> void:
	var hs: LocalSim = p.instance.sim
	var body := hs.get_player(p.sim_id)
	if body == null:
		return
	var hp := int(steps.get("hp", -1))
	if hp == 0:
		body.hp = 0  # a rejoin is still in its original death wait
	if hp > 0 and body.hp > 0:
		hs.place_player(p.sim_id, body.x, body.y, hp)
	var cls := String(steps.get("class_id", ""))
	if cls != "" and cls != body.class_id:
		hs.apply_class_change_arrival(p.sim_id, cls)
		if hp >= FULL_HP and body.hp > 0:
			hs.place_player(p.sim_id, body.x, body.y, FULL_HP)  # respawn: the new class's max
	if hp >= FULL_HP and body.hp > 0:
		# A Standard respawn also arrives with full Focus and its ability ready.
		hs.set_focus(p.sim_id, float(hs.focus_max(p.sim_id)))
		hs.set_ability_cooldown_ticks(p.sim_id, 0)
	p.class_id = body.class_id
	_sync_position(p, hs, p.sim_id)
	if steps.get("hearth_entry", false) and p.instance == hearth:
		_on_hearth_entry(p)


## vision §7.1 banking event. Idempotent by design: a later ledger call
## must bank pending assets in one transaction and be a no-op when nothing
## is pending (for example right after a Standard respawn).
## Missing today: a banked wallet per mode (Glint, Echo Dust, Riftstone),
## a pending Echo Dust field, ledger accounts and transactions, the mode.
## Present: ItemState.pending, pending_glint and pending_riftstone.
func _on_hearth_entry(p: HostPlayer) -> void:
	hearth_entries += 1
	# The playtest kit is session-only: it is never banked and never
	# written to a ledger (playtest_bank_writes stays 0).
	hearth_entered.emit(p.id)


func _on_wilds_announced(text: String) -> void:
	last_wilds_announcement = text
	wilds_announced.emit(text)


## vision §7.2 steps 1-3, at the death event. Nothing is taken yet: the fee
## (20 x m(Lp) Glint from the banked wallet, floored at the balance) needs a
## banked wallet and ledger, and the pending steps (tombstone pending items,
## pending currency to the sink) belong in the same transaction. A rejoin or
## respawn after this never takes a second fee.
func _on_death_event(p: HostPlayer) -> void:
	if p.instance.grants_persistent:
		p.respawn_tick = p.death_event_tick + RESPAWN_DELAY_TICKS
	death_events += 1
	if p.instance.grants_persistent and _onboard.enabled():
		# `fee` is what the host actually took. No fee is taken yet (see the
		# TODO above), so it is 0; the fee work passes the real amount here.
		var profile: String = _ledger_profile(p)
		_onboard.death(tick, p.id, 0,
				ledger.balance(profile, HostLedger.MODE_STANDARD, HostLedger.GLINT, true) if ledger != null else 0,
				_player_lp(p))
	death_event.emit(p.id, p.instance.index, p.instance.grants_persistent)


func _is_zone_gate(source: HostInstance, portal_id: int) -> bool:
	return (source.is_overworld() and portal_id == _wilds_gate_id) \
			or (source == hearth and portal_id == _hearth_gate_id)


func _walk_zone_gates() -> void:
	for p in players:
		if p.is_lingering() or not p.in_sim:
			continue
		var gate_id := _wilds_gate_id if p.instance.is_overworld() else _hearth_gate_id
		if not _is_zone_gate(p.instance, gate_id):
			continue
		var gate := p.instance.sim.portal_by_id(gate_id)
		var sp := p.instance.sim.get_player(p.sim_id)
		if gate == null or sp == null or sp.hp <= 0:
			continue
		if Vector2(sp.x, sp.y).distance_to(Vector2(gate.x, gate.y)) <= gate.radius:
			_cross_zone_gate(p)


## Crosses the gate pair, unless this character crossed it less than
## GATE_COOLDOWN_TICKS ago (either direction). A refusal leaves the player
## where they are.
func _cross_zone_gate(p: HostPlayer) -> void:
	if tick < p.gate_ready_tick:
		return
	var from := p.instance
	if p.instance == hearth:
		# Arrive clear of the walk-through trigger, so it cannot bounce.
		_move_player(p, instances[0], p.id, arena_size * 0.5, arena_size - 3.0 * GATE_RADIUS)
	elif p.instance.is_overworld():
		_enter_hearth(p)
	if p.instance != from:
		p.gate_ready_tick = tick + GATE_COOLDOWN_TICKS


## The Hearth does no damage to players from any source (and v0.1 has no
## PvP anywhere). Fire and abilities are still allowed there and still spend
## Focus and cooldown; only HP lost during a Hearth step is put back, never
## more than the body had before the step.
func _hearth_hp_before_step() -> Dictionary:
	var before: Dictionary = {}
	for id in hearth.sim.player_ids():
		var sp := hearth.sim.get_player(id)
		if sp != null:
			before[id] = [sp.hp, sp.flash_ticks]
	return before


## Puts back HP lost during the Hearth step and the hurt flash the hit set
## (as if no hit landed: the pre-step flash, one tick further along). HP is
## set directly, so a body the step took to 0 is restored without a
## placement and its interpolation state is left alone.
func _undo_hearth_damage(before: Dictionary) -> void:
	for id in before:
		var sp := hearth.sim.get_player(int(id))
		var was: Array = before[id]
		if sp != null and sp.hp < int(was[0]):
			sp.hp = int(was[0])
			sp.flash_ticks = maxi(0, int(was[1]) - 1)


func start() -> Error:
	if _settings.join_code == "":
		_settings.join_code = LobbySettings.generate_join_code()
	bullets = HostStandinBulletField.new(instance_seed, emitter_count, arena_size, arena_size)
	_configure_sim()
	for i in range(loadtest_instances - 1):
		_create_loadtest_instance(i)
	if loadtest_entrances > 0:
		_open_loadtest_entrances()
	if playtest_vault:
		var vault_err := _open_playtest_vault()
		if vault_err != OK:
			return vault_err
	if warden_log:
		if not _debug_build():
			return ERR_UNAVAILABLE
		_enable_warden_log()
	if onboard_log:
		if not _debug_build():
			return ERR_UNAVAILABLE
		_onboard.set_enabled(true, _onboard_log_write)
	var err := _tcp.listen(port, bind_address)
	if err != OK:
		return err
	port = _tcp.get_local_port()
	_start_usec = clock.call()
	_n = 1
	return OK


func _debug_build() -> bool:
	if is_debug_build.is_valid():
		return bool(is_debug_build.call())
	return OS.is_debug_build()


func _enable_warden_log() -> void:
	for inst in _all_instances():
		_bind_warden_log(inst.sim)


func _bind_warden_log(psim: LocalSim) -> void:
	if psim == null or not warden_log or not _debug_build() or not psim.has_method("set_warden_log"):
		return
	psim.set_warden_log(true, _warden_log_write)


func _onboard_log_write(line: String) -> void:
	if onboard_log_sink.is_valid():
		onboard_log_sink.call(line)
	else:
		print(line)


func _warden_log_write(line: String) -> void:
	if warden_log_sink.is_valid():
		warden_log_sink.call(line)
	else:
		print(line)


## Opens the official Hollowmere Vault at E=10, M100=100 with no portal or
## Sigil. Refused in a release export. Idempotent if already open.
func _open_playtest_vault() -> Error:
	if not _debug_build():
		return ERR_UNAVAILABLE
	if _playtest_instance != null:
		return OK
	if catalog == null:
		return ERR_UNCONFIGURED
	var def: DungeonDef = catalog.dungeon(PLAYTEST_DUNGEON_ID)
	if def == null:
		return ERR_UNCONFIGURED
	var xfer := PortalTransfer.new()
	xfer.dungeon_id = PLAYTEST_DUNGEON_ID
	xfer.seed = instance_seed
	xfer.m100 = PLAYTEST_M100
	xfer.opener_lp = PLAYTEST_LP
	xfer.base_level = catalog.scaling.instance_base_level(def.base_level, PLAYTEST_LP)
	xfer.content_level = catalog.scaling.portal_content_level(xfer.base_level, xfer.m100)
	xfer.grants_persistent = def.grants_persistent
	var at: Vector2 = def.arrival_point()
	xfer.arrival_x = at.x
	xfer.arrival_y = at.y
	var inst := _create_dungeon_instance(xfer, def.grants_persistent)
	if inst == null:
		return ERR_CANT_CREATE
	inst.portal_key = "playtest-vault"
	_instance_by_portal[inst.portal_key] = inst
	_playtest_instance = inst
	return OK


func _seat_in_playtest_vault(p: HostPlayer, character: Variant, class_id: String, identity: String) -> HostPlayer:
	var dest := _playtest_instance
	if dest == null:
		return null
	if not dest.sim_ids.has(p.id):
		dest.sim_ids[p.id] = dest.sim.alloc_player_id()
	var sid: int = int(dest.sim_ids[p.id])
	var rec := _sim_character(character, dest.arrival_x, dest.arrival_y)
	rec["class_id"] = class_id
	rec["x"] = dest.arrival_x
	rec["y"] = dest.arrival_y
	rec.erase("hp")
	if dest.sim.add_player(sid, rec) == false:
		dest.sim_ids.erase(p.id)
		_rollback_seat(p, false)
		return null
	dest.admitted[p.id] = true
	_ability_stash.erase(identity)
	_ability_stash_order.erase(identity)
	p.instance = dest
	p.sim_id = sid
	p.character = character
	p.class_id = class_id
	p.x = dest.arrival_x
	p.y = dest.arrival_y
	p.apply_playtest_preset = true
	p.join_tick = tick
	players.append(p)
	return p


func _apply_playtest_preset(p: HostPlayer) -> void:
	if p == null or p.instance == null:
		return
	var psim: LocalSim = p.instance.sim
	var body := psim.get_player(p.sim_id)
	if body == null:
		return
	var carry := PlayerCarry.from_sim(body, psim.ability_state(p.sim_id))
	carry.level = PLAYTEST_LP
	carry.xp_tenths = 0
	carry.pending_glint = 0
	carry.pending_riftstone = 0
	carry.inventory = _make_playtest_inventory(p.sim_id, body.class_id, _playtest_content_level())
	psim.apply_carried_progression(carry)
	# Fill to the new max after the level and gear change; this is not a persist.
	psim.place_player(p.sim_id, body.x, body.y, FULL_HP)
	p.class_id = body.class_id


func _playtest_content_level() -> int:
	if _playtest_instance != null and _playtest_instance.created_from != null:
		return _playtest_instance.created_from.content_level
	if catalog == null:
		return PLAYTEST_LP
	return catalog.scaling.portal_content_level(
			catalog.scaling.instance_base_level(_playtest_dungeon_base(), PLAYTEST_LP), PLAYTEST_M100)


func _playtest_dungeon_base() -> int:
	if catalog == null:
		return PLAYTEST_LP
	var def: DungeonDef = catalog.dungeon(PLAYTEST_DUNGEON_ID)
	return def.base_level if def != null else PLAYTEST_LP


func _make_playtest_inventory(owner_id: int, class_id: String, content_level: int) -> PlayerInventory:
	var inv := PlayerInventory.new(catalog.loot.inventory_slots if catalog != null and catalog.loot != null else 8)
	var tier: int = catalog.scaling.t_star(content_level) if catalog != null else 0
	for slot in [ItemState.SLOT_WEAPON, ItemState.SLOT_ARMOR, ItemState.SLOT_CHARM]:
		inv.set_equipped(slot, _make_playtest_item(slot, class_id, owner_id, tier, content_level))
	return inv


## Session-only kit item. The drop id is not a persistence id and is never
## written to a ledger or banked.
func _make_playtest_item(slot: String, class_id: String, owner_id: int, tier: int, content_level: int) -> ItemState:
	var item := ItemState.new()
	item.drop_id = "playtest:%d:%s" % [owner_id, slot]
	item.slot = slot
	item.tier = tier
	item.content_level = content_level
	item.owner_player_id = owner_id
	item.pending = false
	item.location = ItemState.LOC_EQUIPPED
	item.state = ItemState.STATE_LIVE
	var loot: LootTables = catalog.loot if catalog != null else null
	if slot == ItemState.SLOT_WEAPON:
		var cid := class_id if class_id != "" else DEFAULT_CLASS_ID
		var w: Variant = loot.weapons.get(cid, {}) if loot != null else {}
		if w is Dictionary and not w.is_empty():
			item.base_id = String(w.get("id", cid))
			item.display_base = String(w.get("name", item.base_id))
		else:
			item.base_id = cid
			item.display_base = cid
	elif slot == ItemState.SLOT_ARMOR:
		item.base_id = loot.armor_id if loot != null else "wardweave"
		item.display_base = loot.armor_name if loot != null and loot.armor_name != "" else item.base_id
	else:
		item.base_id = loot.charm_id if loot != null else "ember_charm"
		item.display_base = loot.charm_name if loot != null and loot.charm_name != "" else item.base_id
		item.charm_line = "hp"
		item.charm_pct = 0
	return item


func stop() -> void:
	for c in _conns:
		c.ws.close()
	_conns.clear()
	for p in players:
		if p.instance != null:
			p.instance.sim.remove_player(p.sim_id)
	players.clear()
	instances.resize(1)
	_instance_by_portal.clear()
	_portal_records.clear()
	_playtest_instance = null
	# The lobby is closing: saved ability states do not outlive it.
	_ability_stash.clear()
	_issued_player_ids.clear()
	_ability_stash_order.clear()
	_pending_respawns.clear()
	_pending_respawn_order.clear()
	_onboard.set_enabled(false)
	_tcp.stop()


## Validates and applies lobby settings. An empty join_code keeps the current
## code (or generates one). Lowering max_players never kicks anyone; the M
## range applies to portals opened afterwards; the import flags apply to
## future imports. Emits settings_changed with a copy.
func apply_settings(s: LobbySettings) -> Error:
	if s == null or not s.validate().is_empty():
		return ERR_INVALID_PARAMETER
	var next := s.duplicate_settings()
	if next.join_code == "":
		next.join_code = _settings.join_code if _settings.join_code != "" else LobbySettings.generate_join_code()
	_settings = next
	for inst in _all_instances():
		inst.sim.set_lobby_settings(_settings)
	settings_changed.emit(_settings.duplicate_settings())
	return OK


## A copy of the current settings, including the generated join code.
func settings() -> LobbySettings:
	if _settings.join_code == "":
		_settings.join_code = LobbySettings.generate_join_code()
	return _settings.duplicate_settings()


## Load-test-only cap above MAX_MAX_PLAYERS; bypasses LobbySettings.
func set_loadtest_unsafe_max_players(n: int) -> void:
	_unsafe_max_players = n


## True if a portal at this multiplier is allowed by the lobby's M range.
## TODO(protocol PR): the Godot host has no OpenPortal handling yet; when it
## does, reject out-of-range m100 there with ErrorCode.MULTIPLIER_NOT_ALLOWED.
func is_m100_allowed(m100: int) -> bool:
	return _settings.allows_m100(m100)


## Adds a player hosted on this machine (listen server). Counts toward
## max_players. Returns the player id, or -1 if the lobby is full or the
## join is refused (an unknown or empty class, except the built-in player 1
## takeover, which uses the default).
## `character` is passed to the shared sim: null (DEFAULT_CLASS_ID), a class
## id String, or a Dictionary {class_id, x?, y?, hp?}.
## No `rejoin_token` is a first join and starts ready. The token
## remove_local_player() returned gives the player their id back with the
## state they left with, adjusted for the host time since (see
## MAX_ABILITY_STASH). Any other token (already used, dropped, or not issued
## here) starts conservative.
func add_local_player(character: Variant = null, rejoin_token: String = "") -> int:
	# A rejoin that resumes its own lingering body reuses that seat.
	if players.size() >= max_players and (rejoin_token == "" \
			or _lingering_for_identity(_LOCAL_KEY_PREFIX + rejoin_token) == null):
		return -1
	# Local players are verified by the host itself: no token is a first join
	# (ready); a token is a rejoin and only its snapshot can restore state.
	var p: HostPlayer
	if rejoin_token == "":
		p = _add_player(character, "", true)
	else:
		p = _add_player(character, _LOCAL_KEY_PREFIX + rejoin_token)
	if p == null:
		return -1
	p.is_local = true
	_ensure_ledger_wallet(p)
	return p.id


## Queues a local player's input for the next tick. Same rules as a remote
## InputFrame (applied once per seq, interacts go through the validator), but
## no socket and no message budget.
func submit_local_input(player_id: int, intent: InputIntent) -> void:
	var p := _find_player(player_id)
	if p == null or not p.is_local or p.is_lingering() or intent == null:
		return
	_queue_input(p, intent.seq, intent.move_x, intent.move_y, intent.aim, intent.fire_held,
			intent.interact_target_id, intent.ability_pressed)


## Removes a local player. Returns a host-issued rejoin token (random, single
## use) for add_local_player(), or "" if the player is unknown.
func remove_local_player(player_id: int) -> String:
	var p := _find_player(player_id)
	if p == null or not p.is_local or p.is_lingering():
		return ""
	var token := Crypto.new().generate_random_bytes(16).hex_encode()
	_leave(p, _LOCAL_KEY_PREFIX + token)
	return token


## Read-only view for one player after the last tick: the shared sim's
## world_view(player_id), copied field by field, so it carries everyone in
## `players` but only this player's own bags, inventory and HUD state. Adds
## the stand-in bullets when the load test runs them. Null if the player is
## unknown or not in the sim yet (joins apply at the next step).
func world_view(player_id: int) -> WorldSnapshot:
	var p := _find_player(player_id)
	if p != null and p.is_unplaced():
		return _unplaced_world_view(p)
	if p == null or not p.in_sim or p.instance == null or p.instance.sim.get_player(p.sim_id) == null:
		return null
	var v := copy_snapshot(p.instance.sim.world_view(p.sim_id))
	# LocalSim scopes this already; explicitly retain only this viewer's
	# current-instance live bags, never bags from a previous world.
	var own: Array[GroundDrop] = []
	for bag in v.ground_drops:
		if bag.item != null and bag.item.state == ItemState.STATE_LIVE and bag.item.owner_player_id == p.sim_id:
			own.append(bag)
	v.ground_drops = own
	v.player_id = p.id
	if not p.instance.is_overworld():
		return v  # stand-in bullets are an overworld load-test aid
	if bullets != null and bullets.b_count > 0:
		# Stand-in hits are host-side; show host hp and the stand-in bullets
		# in the sim's time base.
		v.player_hp = p.hp
		v.player_max_hp = START_HP
		var offset: int = tick - v.tick
		for i in range(bullets.b_count):
			var b := PatternBullet.new()
			b.id = -(i + 1)
			b.spawn_tick = bullets.b_spawn[i] - offset
			b.origin_x = bullets.b_ox[i]
			b.origin_y = bullets.b_oy[i]
			b.angle_rad = atan2(bullets.b_vy[i], bullets.b_vx[i])
			b.speed = Vector2(bullets.b_vx[i], bullets.b_vy[i]).length() / SimConstants.TICK_DT
			b.lifetime_ticks = bullets.lifetime_ticks
			b.radius_tiles = bullets.bullet_radius
			v.pattern_bullets.append(b)
	return v


## Copies every script variable of a WorldSnapshot. Arrays are duplicated
## (shallow), so fields added to WorldSnapshot later come along unchanged.
static func copy_snapshot(src: WorldSnapshot) -> WorldSnapshot:
	var dst := WorldSnapshot.new()
	for prop in src.get_property_list():
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var name: StringName = prop["name"]
		var val: Variant = src.get(name)
		if val is Array:
			val = (val as Array).duplicate()
		dst.set(name, val)
	return dst


## Checks an imported character against the lobby's import flags. Called only
## when a player imports, never at Hello. Returns an ImportResult constant.
## Blob format and signature are a stub for now:
## "ERC" + version byte (1) + flags byte (bit 0 = played offline) + payload.
## Fails closed: a blob whose signature has not been verified is rejected
## with REJECTED_BAD_SIGNATURE, after the flag and format checks. Today that is
## every blob, because verification is not implemented yet.
## TODO(host-lobby protocol PR): real character format and signature check.
func import_character(blob: PackedByteArray, player_id: int) -> int:
	var p := _find_player(player_id)
	if p == null:
		return ImportResult.REJECTED_UNKNOWN_PLAYER
	if not _settings.imports_allowed:
		return ImportResult.REJECTED_IMPORTS_OFF
	var n: int = IMPORT_MAGIC.length()
	if blob.size() < n + 2 or blob.slice(0, n).get_string_from_ascii() != IMPORT_MAGIC:
		return ImportResult.REJECTED_BAD_FORMAT
	if blob[n] != IMPORT_FORMAT_VERSION:
		return ImportResult.REJECTED_UNSUPPORTED_VERSION
	if blob[n + 1] & IMPORT_FLAG_PLAYED_OFFLINE != 0 and not _settings.offline_allowed:
		return ImportResult.REJECTED_OFFLINE_OFF
	if not _signature_verified(blob):
		return ImportResult.REJECTED_BAD_SIGNATURE
	if not p.imported_character.is_empty():
		return ImportResult.REJECTED_ALREADY_EXISTS
	p.imported_character = blob
	return ImportResult.IMPORT_RESULT_OK


## True only when the blob's signature has actually been verified.
## TODO(host-lobby protocol PR): implement. Until then nothing verifies, so
## import_character never returns IMPORT_RESULT_OK.
func _signature_verified(_blob: PackedByteArray) -> bool:
	return false


## Builds a blob in the stub import format (for tests and the lobby UI).
static func make_stub_import_blob(played_offline: bool, payload := PackedByteArray(),
		version: int = IMPORT_FORMAT_VERSION) -> PackedByteArray:
	var out := IMPORT_MAGIC.to_ascii_buffer()
	out.append(version)
	out.append(IMPORT_FLAG_PLAYED_OFFLINE if played_offline else 0)
	out.append_array(payload)
	return out


func _find_player(player_id: int) -> HostPlayer:
	for p in players:
		if p.id == player_id:
			return p
	return null


func connection_count() -> int:
	return _conns.size()


func max_connections() -> int:
	return max_players + CONNECTION_SLACK


## Parses a --max-players / ER_MAX_PLAYERS value. Returns the value, or -1 if
## it is not an integer in [MIN_MAX_PLAYERS, MAX_MAX_PLAYERS]. Never clamps.
static func parse_max_players(value: String) -> int:
	var v := value.strip_edges()
	if not v.is_valid_int():
		return -1
	var n := v.to_int()
	if n < MIN_MAX_PLAYERS or n > MAX_MAX_PLAYERS:
		return -1
	return n


## Parses the load-test-only override. Returns -1 if invalid.
static func parse_loadtest_unsafe_max_players(value: String) -> int:
	var v := value.strip_edges()
	if not v.is_valid_int():
		return -1
	var n := v.to_int()
	if n < MIN_MAX_PLAYERS or n > LOADTEST_UNSAFE_MAX_PLAYERS_LIMIT:
		return -1
	return n


func next_deadline_usec() -> int:
	return _start_usec + _n * PERIOD_USEC


## Runs every due tick (bounded catch-up). Call this from the main loop.
func service() -> void:
	var now: int = clock.call()
	var steps: int = 0
	while now >= next_deadline_usec() and steps < MAX_CATCH_UP:
		var due := next_deadline_usec()
		run_tick()
		if now - due > PERIOD_USEC:
			late_ticks += 1
		_n += 1
		steps += 1
		now = clock.call()
	if now >= next_deadline_usec():
		var overdue: int = int((now - next_deadline_usec()) / PERIOD_USEC) + 1
		skipped_ticks += overdue
		_n += overdue


## One full host tick: network in, sim, encode, send. Public for tests.
func run_tick() -> void:
	var t0 := Time.get_ticks_usec()
	_net_in()
	var t1 := Time.get_ticks_usec()
	tick += 1
	if ledger != null:
		ledger.tick = tick
	var new_shots: Array[PackedFloat64Array] = _step_sim()
	var t2 := Time.get_ticks_usec()
	var shared := _encode_shared_snapshots()
	var snap_bytes: PackedByteArray = shared[instances[0]][1]
	var full_bytes := _encode_full(new_shots)
	var t3 := Time.get_ticks_usec()
	var sent := _send(shared)
	var t4 := Time.get_ticks_usec()
	last_snapshot_bytes = snap_bytes.size()
	last_full_bytes = full_bytes.size()
	peak_players = maxi(peak_players, players.size())
	var record := players.size() > 0 and players.size() >= expect_clients
	if record:
		if players.size() == peak_players and _n % 20 == 0:
			peak_players_per_instance = _players_per_instance()
		if st_first_usec < 0:
			st_first_usec = t0
			st_skipped_at_start = skipped_ticks
		st_last_usec = t4
		st_skipped_at_end = skipped_ticks
		st_total.append(t4 - t0)
		st_net_in.append(t1 - t0)
		st_sim.append(t2 - t1)
		st_encode.append(t3 - t2)
		st_send.append(t4 - t3)
		st_bullets.append(bullets.live_bullets())
		st_snapshot_bytes_sum += snap_bytes.size()
		st_viewer_bytes_sum += _tick_viewer_bytes
		st_viewer_packets += sent
		st_viewer_bytes_max = maxi(st_viewer_bytes_max, _tick_viewer_bytes_max)
		st_full_bytes_sum += full_bytes.size()
		st_packets_sent += sent
		st_inputs += _inputs_this_tick
	_inputs_this_tick = 0
	ticked.emit(tick)


func _net_in() -> void:
	var now: int = clock.call()
	while _tcp.is_connection_available():
		var stream := _tcp.take_connection()
		if stream == null:
			break
		if _conns.size() >= max_connections():
			refused_connections += 1
			stream.disconnect_from_host()
			continue
		var c := HostConn.new()
		c.ws = WebSocketPeer.new()
		c.ws.outbound_buffer_size = 1 << 18
		c.opened_at_usec = now
		if c.ws.accept_stream(stream) == OK:
			_conns.append(c)
	var keep: Array[HostConn] = []
	for c in _conns:
		if c.close_pending:
			c.close_pending = false
			c.ws.close(1000, "closed by host")
		c.ws.poll()
		var state := c.ws.get_ready_state()
		if state == WebSocketPeer.STATE_CLOSED:
			_drop_player(c)
			continue
		if c.player == null and not c.close_pending and state != WebSocketPeer.STATE_CLOSING \
				and now - c.opened_at_usec > HANDSHAKE_TIMEOUT_USEC:
			handshake_timeouts += 1
			c.ws.close(1008, "handshake timeout")
		elif state == WebSocketPeer.STATE_OPEN:
			_read_budgeted(c)
		keep.append(c)
	_conns = keep


## Decodes at most MAX_MESSAGES_PER_TICK messages; drops the rest undecoded.
func _read_budgeted(c: HostConn) -> void:
	var queued: int = c.ws.get_available_packet_count()
	if queued > MAX_QUEUED_MESSAGES:
		_close_for_budget(c)
		return
	var handled: int = 0
	while c.ws.get_available_packet_count() > 0 and c.ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		var data := c.ws.get_packet()
		if handled >= MAX_MESSAGES_PER_TICK:
			dropped_messages += 1
			continue
		handled += 1
		_on_packet(c, data)
	if queued > MAX_MESSAGES_PER_TICK:
		c.over_budget_ticks += 1
		if c.over_budget_ticks >= MAX_OVER_BUDGET_TICKS:
			_close_for_budget(c)
	else:
		c.over_budget_ticks = 0


func _close_for_budget(c: HostConn) -> void:
	budget_disconnects += 1
	c.ws.close(1008, "message rate limit")
	_drop_player(c)


## Sends an Error unless this connection used up its Error replies for the
## current window. Returns true if it was sent.
func _send_error(c: HostConn, code: int, reason: String) -> bool:
	# The window opens at the first Error and lasts ERROR_WINDOW_TICKS.
	if c.errors_in_window == 0 or tick - c.error_window_start >= ERROR_WINDOW_TICKS:
		c.error_window_start = tick
		c.errors_in_window = 0
	if c.errors_in_window >= MAX_ERROR_REPLIES_PER_WINDOW:
		suppressed_errors += 1
		return false
	c.errors_in_window += 1
	var out = PB.ServerMessage.new()
	var e = out.new_error()
	e.set_code(code)
	e.set_reason(reason)
	c.ws.put_packet(out.to_bytes())
	return true


func register_vendor_offer(offer_id: String, slot: String, base_id: String, tier: int) -> void:
	if offer_id == "":
		return
	vendor_offers[offer_id] = {"slot": slot, "base_id": base_id, "tier": tier}


func _ledger_profile(p: HostPlayer) -> String:
	return "player-%d" % p.id


func _ensure_ledger_wallet(p: HostPlayer) -> void:
	if ledger == null or p == null:
		return
	ledger.open_wallet(_ledger_profile(p), HostLedger.MODE_STANDARD, true)
	ledger.set_character_level(_ledger_profile(p), _player_lp(p))
	_grant_starter_kit(p)


## Onboarding SE-1: a new character gets the T0 weapon, armor and charm,
## equipped, in one ledger transaction. Idempotent per profile, so a rejoin, a
## resumed linger or a repeat call never grants again. The playtest-vault
## testers have a session-only kit instead and get no ledger rows.
## Today a character is a host-session player id and the ledger is the session
## store; when characters persist (#50) the same call moves to character
## creation and the profile becomes the character id.
func _grant_starter_kit(p: HostPlayer) -> void:
	if ledger == null or p == null or playtest_vault:
		return
	var class_id: String = p.class_id if p.class_id != "" else p.pending_class_id
	var result: Dictionary = ledger.grant_starter_kit(
			_ledger_profile(p), HostLedger.MODE_STANDARD, class_id, true)
	if not bool(result.get("ok", false)):
		starter_kit_failures += 1
		return
	if bool(result.get("replayed", false)):
		_onboard.start(tick, p.id, class_id, "standard", false)
	else:
		starter_kits_granted += 1
		_onboard.start(tick, p.id, class_id, "standard", true)


func _player_in_hearth(p: HostPlayer) -> bool:
	return p != null and p.instance != null and p.instance.is_hearth()


func _player_lp(p: HostPlayer) -> int:
	if p == null or p.instance == null or p.instance.sim == null:
		return 1
	var body: Variant = p.instance.sim.get_player(p.sim_id)
	if body == null:
		return 1
	return maxi(int(body.level), 1)


func _request_key(request_id: int) -> String:
	# GDScript ints are signed; proto request_id is uint64. The decimal
	# form is the idempotency key, including a negative bit-pattern for
	# values at or above 2^63.
	return str(request_id)


func _ledger_proto_code(result: Dictionary) -> int:
	if bool(result.get("ok", false)):
		return PB.LedgerCode.LEDGER_OK
	match String(result.get("error", "")):
		"NOT_OWNER", "UNKNOWN_ITEM", "ITEM_CHANGED":
			return PB.LedgerCode.LEDGER_NOT_OWNER
		"FROZEN":
			return PB.LedgerCode.LEDGER_FROZEN
		"INSUFFICIENT_FUNDS":
			return PB.LedgerCode.LEDGER_INSUFFICIENT_FUNDS
		"TIER_MAX":
			return PB.LedgerCode.LEDGER_TIER_MAX
		"INVALID_STEPS":
			return PB.LedgerCode.LEDGER_INVALID_STEPS
		"ITEM_EQUIPPED":
			return PB.LedgerCode.LEDGER_ITEM_EQUIPPED
		"COMMAND_NOT_ALLOWED":
			return PB.LedgerCode.LEDGER_COMMAND_NOT_ALLOWED
		"INVALID_REQUEST", "NO_WALLET", "UNBALANCED", "UNKNOWN":
			return PB.LedgerCode.LEDGER_INVALID_REQUEST
		"INVALID_ITEM":
			return PB.LedgerCode.LEDGER_INVALID_ITEM
		"VENDOR_TIER":
			return PB.LedgerCode.LEDGER_VENDOR_TIER
		"IDEMPOTENCY_CONFLICT":
			return PB.LedgerCode.LEDGER_IDEMPOTENCY_CONFLICT
		"WALLET_FULL":
			return PB.LedgerCode.LEDGER_WALLET_FULL
		"FAULT":
			return PB.LedgerCode.LEDGER_FAULT
		"DUPLICATE_ITEM":
			return PB.LedgerCode.LEDGER_DUPLICATE_ITEM
	return PB.LedgerCode.LEDGER_INVALID_REQUEST


func _send_ledger_result(c: HostConn, request_id: int, code: int) -> void:
	var out = PB.ServerMessage.new()
	var r = out.new_ledger_result()
	r.set_request_id(request_id)
	r.set_code(code)
	c.ws.put_packet(out.to_bytes())


## in_hearth comes only from the player's current instance, never from the message.
func _on_ledger_command(c: HostConn, msg) -> void:
	var p: HostPlayer = c.player
	if p == null or p.is_lingering() or ledger == null:
		return
	var request_id: int = 0
	if msg.has_tier_up():
		request_id = int(msg.get_tier_up().get_request_id())
	elif msg.has_salvage():
		request_id = int(msg.get_salvage().get_request_id())
	elif msg.has_sell():
		request_id = int(msg.get_sell().get_request_id())
	elif msg.has_vendor_buy():
		request_id = int(msg.get_vendor_buy().get_request_id())
	if request_id == 0:
		_send_ledger_result(c, request_id, PB.LedgerCode.LEDGER_INVALID_REQUEST)
		return
	_ensure_ledger_wallet(p)
	var profile: String = _ledger_profile(p)
	var in_hearth: bool = _player_in_hearth(p)
	var key: String = _request_key(request_id)
	var result: Dictionary = {}
	if msg.has_tier_up():
		var cmd = msg.get_tier_up()
		result = ledger.tier_up_batch(profile, HostLedger.MODE_STANDARD, String(cmd.get_item_uid()), int(cmd.get_steps()), key, true, in_hearth)
	elif msg.has_salvage():
		result = ledger.salvage(profile, HostLedger.MODE_STANDARD, String(msg.get_salvage().get_item_uid()), key, true, in_hearth)
	elif msg.has_sell():
		result = ledger.sell(profile, HostLedger.MODE_STANDARD, String(msg.get_sell().get_item_uid()), key, true, in_hearth)
	else:
		var buy = msg.get_vendor_buy()
		var offer_id: String = String(buy.get_offer_id())
		if not vendor_offers.has(offer_id):
			_send_ledger_result(c, request_id, PB.LedgerCode.LEDGER_INVALID_ITEM)
			return
		var offer: Dictionary = vendor_offers[offer_id]
		var new_uid: String = "v-%s-%s" % [profile, key]
		result = ledger.vendor_buy(profile, HostLedger.MODE_STANDARD, new_uid, String(offer["slot"]), String(offer["base_id"]), int(offer["tier"]), key, true, in_hearth)
	_send_ledger_result(c, request_id, _ledger_proto_code(result))


func _on_packet(c: HostConn, data: PackedByteArray) -> void:
	var msg = PB.ClientMessage.new()
	if msg.from_bytes(data) != PB.PB_ERR.NO_ERRORS:
		c.ws.close(1003, "bad message")
		_drop_player(c)
		return
	if c.close_pending:
		return
	if msg.has_hello():
		if c.player != null:
			return
		var v: int = msg.get_hello().get_protocol_version()
		if v != SimConstants.PROTOCOL_VERSION:
			var rej = PB.ServerMessage.new()
			var r = rej.new_reject()
			r.set_server_protocol_version(SimConstants.PROTOCOL_VERSION)
			r.set_client_protocol_version(v)
			r.set_reason("unsupported protocol_version")
			c.ws.put_packet(rej.to_bytes())
			# Close a tick later: closing right away can drop the queued Reject.
			c.close_pending = true
			return
		if players.size() >= max_players:
			# The Error always goes out: this connection closes right after.
			c.errors_in_window = 0
			_send_error(c, PB.ErrorCode.INSTANCE_FULL, "lobby is full")
			c.close_pending = true
			return
		c.player = _try_remote_join(c)
		if c.player == null:
			return
		var out = PB.ServerMessage.new()
		var w = out.new_welcome()
		w.set_protocol_version(SimConstants.PROTOCOL_VERSION)
		w.set_player_id(c.player.id)
		w.set_tick_hz(SimConstants.TICK_HZ)
		w.set_instance_seed(instance_seed)
		w.set_multiplier(float(multiplier_m100) / 100.0)
		w.set_instance(DEFAULT_INSTANCE_ID)
		w.set_m100(multiplier_m100)
		c.ws.put_packet(out.to_bytes())
	elif msg.has_input():
		if c.player == null:
			return
		var f = msg.get_input()
		_queue_input(c.player, f.get_seq(), f.get_move_x(), f.get_move_y(), f.get_aim(),
				f.get_fire_held(), f.get_interact_target_id(), f.get_ability_pressed())
	elif c.player != null and msg.has_list_instances():
		# Listings are read-only and bounded to one per half-second per peer.
		if tick - c.last_instance_list_tick >= SimConstants.TICK_HZ / 2:
			c.last_instance_list_tick = tick
			c.ws.put_packet(_encode_instance_list(c.player))
	elif c.player != null and msg.has_list_board_portals():
		_on_list_board_portals(c)
	elif c.player != null and msg.has_open_board_portal():
		var req = msg.get_open_board_portal()
		_on_open_board_portal(c, String(req.get_dungeon_id()), int(req.get_m100()))
	elif c.player != null and msg.has_change_class():
		_on_change_class(c, String(msg.get_change_class().get_class_id()))
	elif c.player != null and (msg.has_tier_up() or msg.has_salvage() \
			or msg.has_sell() or msg.has_vendor_buy()):
		_on_ledger_command(c, msg)
	elif c.player != null and (msg.has_open_portal() or msg.has_join_instance() \
			or msg.has_leave_instance()):
		# vision §6.1 rule 11: entry only at an entrance portal, JoinInstance
		# by id stays disabled, and the reserved OpenPortal command stays refused.
		_send_error(c, PB.ErrorCode.COMMAND_NOT_ALLOWED, "command is not allowed")


## ChangeClass from a connected peer. At most one consideration per half-
## second; later messages in that window are ignored (no reply). A class
## the current zone does not allow is COMMAND_NOT_ALLOWED. A same-class
## request is a no-op. A change uses the same arrival path as a Hearth
## class-change arrival, then the host class record follows the sim.
func _on_change_class(c: HostConn, class_id: String) -> void:
	if tick - c.last_change_class_tick < SimConstants.TICK_HZ / 2:
		return
	c.last_change_class_tick = tick
	var p: HostPlayer = c.player
	if p == null or p.is_lingering() or not p.in_sim:
		_send_error(c, PB.ErrorCode.COMMAND_NOT_ALLOWED, "command is not allowed")
		return
	var sim: LocalSim = p.instance.sim
	if not sim.class_change_allowed(p.sim_id, class_id):
		_send_error(c, PB.ErrorCode.COMMAND_NOT_ALLOWED, "command is not allowed")
		return
	if class_id == p.class_id:
		return
	if not sim.apply_class_change_arrival(p.sim_id, class_id):
		_send_error(c, PB.ErrorCode.COMMAND_NOT_ALLOWED, "command is not allowed")
		return
	var body := sim.get_player(p.sim_id)
	if body != null:
		p.class_id = body.class_id


## Shared by remote InputFrames and submit_local_input: applied once per seq,
## interact presses queued for the validator on the next tick.
func _queue_input(p: HostPlayer, seq: int, mx: float, my: float, aim: float, fire: bool, target: int,
		ability: bool = false) -> void:
	if not Seq.seq_is_next(seq, p.seq):
		return  # stale or duplicate, including across the uint32 wrap
	p.seq = seq
	p.move_x = _finite_or_zero(mx)
	p.move_y = _finite_or_zero(my)
	p.aim = _finite_or_zero(aim)
	p.fire_held = fire
	if target != 0:
		# Each press is evaluated, even if later frames arrive in the same tick.
		p.interacts.append(PackedInt64Array([seq, target]))
	if ability:
		# Not resent by clients; a later frame in the same tick keeps it.
		p.ability_pressed = true
	_inputs_this_tick += 1


static func _finite_or_zero(v: float) -> float:
	return v if is_finite(v) else 0.0


## `identity` is a host-verified key ("" = none) whose snapshot, if stored,
## is restored. Without one the player starts ready only if `ready_if_new`
## (a host-verified first join), otherwise conservative.
## TODO(handshake PR, #50): Hello carries no verifiable identity yet, so
## remote joins pass "" and always start conservative. The remote key must be
## an identity the host has verified in the handshake, never an id or
## character the client merely claims.
func _add_player(character: Variant = null, identity: String = "", ready_if_new: bool = false) -> HostPlayer:
	var p := HostPlayer.new()
	p.restore_ability = {} if ready_if_new else CONSERVATIVE
	var takes_builtin := false
	# Ids come from the sim's one entity allocator, so a player id never
	# collides with an enemy, projectile or bag (or a sim-only player such
	# as LocalSim.place_ally, which never counts toward max_players).
	var saved: Dictionary = _ability_stash.get(identity, {}) if identity != "" else {}
	# The class stays with the character on every rejoin: no class change
	# while the body is lingering or held for a rejoin, since the Wilds lock
	# the class like a dungeon and only the Hearth is town.
	var locked_class := _locked_class_for(identity, saved)
	if locked_class != "" and not _catalog_has_class(locked_class):
		# A stored class that is not enabled is not applied. A rejoin
		# with no valid request falls back to the default; a lingering
		# body changes to that fallback on Hearth arrival.
		var lingering := _lingering_for_identity(identity)
		if lingering != null:
			var requested: Variant = _requested_class_id(character)
			if requested != null and String(requested) != "" and not _catalog_has_class(String(requested)):
				return null
			var fallback := _default_class_id()
			if requested != null and String(requested) != "" and _catalog_has_class(String(requested)):
				fallback = String(requested)
			if fallback == "":
				return null
			return _hold_class_change(lingering, identity, _with_class(character, fallback), fallback)
		locked_class = ""
	# A different class is applied only on arrival in the Hearth (the only
	# town): after the linger if the body still lingers, else right away.
	var arrival_class := ""
	if locked_class != "":
		var requested_class: Variant = _requested_class_id(character)
		if requested_class == null or String(requested_class) == "":
			character = _with_class(character, locked_class)
		elif String(requested_class) != locked_class:
			if not _catalog_has_class(String(requested_class)):
				return null
			var lingering := _lingering_for_identity(identity)
			if lingering != null:
				return _hold_class_change(lingering, identity, character, String(requested_class))
			if int(saved.get("hp", -1)) > 0:
				# A living body arrives as itself, then changes class.
				arrival_class = String(requested_class)
				character = _with_class(character, locked_class)
	var resumed := _resume_lingering(identity, character)
	if resumed != null:
		return resumed
	var saved_unusable: bool = not saved.is_empty() and (
			not _stash_id_issued_here(saved) or _find_player(int(saved["id"])) != null)
	var saved_usable: bool = not saved.is_empty() and not saved_unusable
	# vision §7.1 / §7.3: a rejoin whose body has left the world arrives in
	# the Hearth: living with its own state, dead as a Standard respawn.
	var saved_hp: int = int(saved.get("hp", -1)) if saved_usable else -1
	var to_hearth: bool = saved_usable and saved_hp >= 0 and (
			sim.get_player(int(saved["id"])) == null or sim.get_player(int(saved["id"])).hp <= 0)
	if not to_hearth and (arrival_class != "" or (saved_hp == 0 and locked_class != ""
			and _requested_class_id(character) != null and String(_requested_class_id(character)) != locked_class)):
		return null  # a class change never applies outside the Hearth
	# Class is checked before any id is issued or a seat is appended, and
	# before a snapshot is consumed.
	takes_builtin = not saved_usable and _sim_has_builtin_player()
	var class_id := _resolve_join_class(character, takes_builtin)
	if class_id == "":
		return null
	if saved_unusable:
		# Drop an unusable snapshot only once this join is going ahead.
		_ability_stash.erase(identity)
		_ability_stash_order.erase(identity)
		for id in _issued_player_ids.keys():
			_prune_issued_id(int(id))
		saved = {}  # no usable saved id: a fresh id, conservative
	if saved_usable:
		# Leave the snapshot in place until the sim accepts the seat.
		p.id = int(saved["id"])
		p.restore_progression = saved.get("progression", {})
		p.restore_hp = int(saved.get("hp", -1))
		p.restore_ability = {"cooldown": int(saved["cooldown"]), "focus": float(saved["focus"]),
				"left_tick": int(saved["left_tick"])}
		# The gate cooldown belongs to the character: an absolute deadline
		# tick, so time offline counts toward it.
		p.gate_ready_tick = int(saved.get("gate_ready_tick", 0))
		p.open_portal_ready_tick = int(saved.get("open_portal_ready_tick", 0))
		p.death_event_tick = int(saved.get("death_event_tick", -1))
		p.respawn_tick = int(saved.get("respawn_tick", -1))
	elif takes_builtin:
		p.id = 1  # reuse LocalSim's built-in player 1 before the first step
		_builtin_taken = true
	else:
		p.id = sim.alloc_player_id()
	_issued_player_ids[p.id] = true
	if not saved_usable:
		var had_pending := identity != "" and _pending_respawns.has(identity)
		var pending_seat := _seat_pending_respawn(p, character, class_id, identity, arrival_class)
		if pending_seat != null:
			return pending_seat
		if had_pending:
			# A refused pending seat must not fall through to a fresh join.
			_rollback_seat(p, takes_builtin)
			return null
	if to_hearth:
		return _seat_in_hearth(p, character, class_id, saved, identity, arrival_class)
	# vision §7.1: a join with no body in the Wilds to continue (a fresh
	# join, or a rejoin whose body never reached the sim) lands in the Hearth.
	# A body still in the Wilds (a cancelled leave) stays where it is.
	# --playtest-vault seats a fresh join in the pre-opened official vault
	# instead, with no portal or Sigil.
	if (playtest_vault and _playtest_instance != null and not saved_usable
			and (takes_builtin or sim.get_player(p.id) == null)):
		if takes_builtin:
			sim.remove_player(1)
		var seated_vault := _seat_in_playtest_vault(p, character, class_id, identity)
		if seated_vault == null and takes_builtin:
			_builtin_taken = false
		return seated_vault
	if not join_in_wilds and (takes_builtin or sim.get_player(p.id) == null):
		if takes_builtin:
			sim.remove_player(1)  # the built-in placeholder never enters play
		var seated := _seat_in_hearth(p, character, class_id, {}, identity, "")
		if seated == null and takes_builtin:
			_builtin_taken = false
		return seated
	p.instance = instances[0]  # load-test joins and cancelled leaves stay in the Wilds
	p.sim_id = p.id
	# Spread spawns over the arena deterministically by id.
	var a: float = float(p.id) * 2.399963
	var r: float = arena_size * 0.35 * sqrt(float(p.id % 50) / 50.0)
	var rec := _sim_character(character, arena_size * 0.5 + cos(a) * r, arena_size * 0.5 + sin(a) * r)
	rec["class_id"] = class_id
	if p.restore_hp > 0:
		# A rejoin never comes back with more HP than the body left with.
		rec["hp"] = p.restore_hp
	p.character = character
	p.class_id = class_id
	p.x = float(rec["x"])
	p.y = float(rec["y"])
	var existing := sim.get_player(p.id)
	if existing != null:
		# Still in the sim (built-in player 1, or a leave not yet stepped):
		# place_player keeps them and cancels the pending removal. HP is set
		# only for a new spawn (the built-in player taken over at first
		# join); a player who never left the sim keeps the sim's HP.
		var new_spawn := takes_builtin
		# place_player is void today; call() still lets us honour a later
		# bool return without a parse error on the current signature.
		var placed: Variant = sim.call("place_player", p.id, p.x, p.y,
				int(rec["hp"]) if new_spawn and rec.has("hp") else -1)
		if placed == false or sim.get_player(p.id) == null:
			_rollback_seat(p, takes_builtin)
			return null
		_sync_position(p, sim, p.id)
		if new_spawn:
			sim.set_player_class_for(p.id, p.class_id)
		else:
			# A body still in the sim keeps its class, HP and ability state
			# (the class was locked above, before any seat was taken).
			p.class_id = existing.class_id
		_restore_ability(p)
	else:
		if sim.add_player(p.id, rec) == false:
			_rollback_seat(p, takes_builtin)
			return null
	# The host's class record always follows the sim's body.
	var joined := sim.get_player(p.id)
	if joined != null:
		p.class_id = joined.class_id
	if saved_usable:
		_ability_stash.erase(identity)
		_ability_stash_order.erase(identity)
	p.join_tick = tick
	players.append(p)
	return p


## A rejoin's Hearth arrival (living after the linger, or a respawn of a
## character that died). The body is added to the Hearth sim; its saved
## progression, HP, Focus and cooldown (adjusted only for the time since)
## are restored after the step that adds it, then the class-change arrival
## and the Hearth entry follow (_finish_arrival).
## A rejoin still inside the death wait is not seated here: it has no world
## position until the original deadline (_seat_unplaced_waiting).
func _seat_in_hearth(p: HostPlayer, character: Variant, class_id: String, saved: Dictionary,
		identity: String, arrival_class: String) -> HostPlayer:
	var dead := int(saved.get("hp", -1)) == 0
	if dead and p.respawn_tick > tick:
		return _seat_unplaced_waiting(p, character, class_id, saved, identity, arrival_class)
	if refuse_next_hearth_seat:
		refuse_next_hearth_seat = false
		_rollback_seat(p, false)
		return null
	if not hearth.sim_ids.has(p.id):
		hearth.sim_ids[p.id] = hearth.sim.alloc_player_id()
	var sid: int = int(hearth.sim_ids[p.id])
	var rec := _sim_character(character, HEARTH_ARRIVAL.x, HEARTH_ARRIVAL.y)
	rec["class_id"] = class_id
	rec["x"] = HEARTH_ARRIVAL.x
	rec["y"] = HEARTH_ARRIVAL.y
	rec.erase("hp")  # set after the progression restore, which can raise max
	if hearth.sim.add_player(sid, rec) == false:
		hearth.sim_ids.erase(p.id)
		_rollback_seat(p, false)
		return null
	if dead and class_id != String(saved.get("class_id", class_id)):
		p.restore_ability = CONSERVATIVE  # the old class's cooldown does not carry
	p.arrival = {"hp": FULL_HP if dead or saved.get("respawn_ready", false) else p.restore_hp,
			"class_id": arrival_class, "hearth_entry": true}
	p.respawn_tick = -1
	p.restore_hp = -1
	p.instance = hearth
	p.sim_id = sid
	p.character = character
	p.class_id = class_id
	p.x = HEARTH_ARRIVAL.x
	p.y = HEARTH_ARRIVAL.y
	_ability_stash.erase(identity)
	_ability_stash_order.erase(identity)
	_forget_pending_respawn(identity)
	p.join_tick = tick
	players.append(p)
	return p


## A rejoin asking for another class while its body still lingers in the
## Wilds or a dungeon (where class_change_allowed is false): the seat and
## body stay as they are, still lingering, and the class applies on the
## Hearth arrival when the linger resolves (_class_change_arrival).
func _hold_class_change(p: HostPlayer, identity: String, character: Variant, class_id: String) -> HostPlayer:
	if p.instance.sim.get_player(p.sim_id) == null:
		return null
	_ability_stash.erase(identity)
	_ability_stash_order.erase(identity)
	p.pending_class_id = class_id
	p.linger_identity = ""  # nothing else can resume this body now
	p.seq = 0
	p.fed_seq = 0
	p.character = character
	return p


## Remote Hello path: seat the player, or send JOIN_REFUSED and close.
## `character` is unused by today's Hello (no class field yet) and is for
## tests and a later protocol that carries one.
func _try_remote_join(c: HostConn, character: Variant = null) -> HostPlayer:
	var p := _add_player(character)
	if p == null:
		# The Error always goes out: this connection closes right after.
		c.errors_in_window = 0
		_send_error(c, PB.ErrorCode.JOIN_REFUSED, "class is not valid")
		c.close_pending = true
		return null
	_ensure_ledger_wallet(p)
	return p


## The class id the join asked for, or null if none was given (use default).
func _requested_class_id(character: Variant) -> Variant:
	if character is String:
		return String(character)
	if character is Dictionary:
		var d: Dictionary = character
		if d.has("class_id"):
			return String(d["class_id"])
		if d.has("class"):
			return String(d["class"])
	return null


func _catalog_has_class(class_id: String) -> bool:
	# The class must exist and be enabled. A missing enabled flag counts
	# as enabled; only an explicit false refuses.
	return class_id != "" and catalog != null and catalog.class_is_enabled(class_id)


func _default_class_id() -> String:
	if _catalog_has_class(DEFAULT_CLASS_ID):
		return DEFAULT_CLASS_ID
	push_error("LobbyHost: default class '%s' is not in the catalog" % DEFAULT_CLASS_ID)
	return ""


## A valid class id for this join, or "" to refuse. The built-in player 1
## takeover falls back to the default when none or an invalid class is given.
func _resolve_join_class(character: Variant, fallback_to_default: bool) -> String:
	var requested: Variant = _requested_class_id(character)
	if requested == null or String(requested) == "":
		return _default_class_id()
	var class_id := String(requested)
	if _catalog_has_class(class_id):
		return class_id
	if fallback_to_default:
		return _default_class_id()
	return ""


## Drop a seat that never made it into the lobby, and forget its issued id.
func _rollback_seat(p: HostPlayer, takes_builtin: bool) -> void:
	if takes_builtin:
		_builtin_taken = false
	if p != null and p.id != 0:
		# Keeps the id issued if a snapshot still names it.
		_prune_issued_id(p.id)


## LocalSim spawns a solo player 1; it stays in the sim (pending removal)
## until the first step unless a host player takes it over.
func _sim_has_builtin_player() -> bool:
	return not _builtin_taken and sim.tick() == 0 and sim.get_player(1) != null


## Removes a host player from the lobby. With a host-verified identity,
## saves their ability state under it for a later rejoin. A living body
## first lingers where it is, in the Wilds or a dungeon (vision §7.3); it leaves the sim
## when the linger ends (_end_linger) unless the same identity rejoins first.
func _leave(p: HostPlayer, identity: String = "") -> void:
	interact_validator.forget_player(p.id)
	if p.is_unplaced() or p.instance == null:
		_leave_unplaced(p, identity)
		return
	var leaving := p.instance.sim.get_player(p.sim_id)
	var leaving_hp := _effective_hp(p, leaving)
	# A leave can arrive between the lethal sim change and death observation.
	if leaving != null and leaving_hp <= 0 and p.death_event_tick < 0 and p.arrival.is_empty():
		p.death_event_tick = tick
		_on_death_event(p)
	# vision §7.3: a logout inside the Hearth is instant (no linger).
	var lingers: bool = leaving != null and leaving_hp > 0 and p.instance != hearth
	if identity != "":
		var isim: LocalSim = p.instance.sim
		var sid: int = p.sim_id
		var saved: Dictionary = p.restore_ability
		if saved.is_empty() and isim.get_player(sid) != null:
			saved = {"cooldown": isim.ability_cooldown_ticks(sid), "focus": isim.focus(sid), "left_tick": tick}
		elif saved.has("conservative") and isim.get_player(sid) != null:
			# Left before the conservative start was applied: keep it that way.
			saved = {"cooldown": isim.world_view(sid).ability_cooldown_max, "focus": 0.0, "left_tick": tick}
		if saved.has("cooldown"):
			# A pending restore that was never applied keeps its own left_tick.
			# Progression is filled in when the body leaves the sim.
			_stash_ability(identity, {"id": p.id, "cooldown": saved["cooldown"], "focus": saved["focus"],
					"left_tick": saved["left_tick"], "progression": {}, "class_id": p.class_id,
					"hp": maxi(0, leaving_hp) if leaving != null else -1,
					"gate_ready_tick": p.gate_ready_tick, "death_event_tick": p.death_event_tick,
					"respawn_tick": p.respawn_tick,
					"open_portal_ready_tick": p.open_portal_ready_tick,
					"respawn_ready": bool(p.arrival.get("hp", -1) == FULL_HP)})
	if lingers:
		p.linger_until_tick = tick + LINGER_TICKS
		p.linger_identity = identity
		p.move_x = 0.0
		p.move_y = 0.0
		p.fire_held = false
		p.ability_pressed = false
		p.interacts = []
		p.interact_forward = 0
		return
	p.linger_identity = identity
	_end_linger(p)


## HP a leave saves. A seat whose Hearth arrival has not been finished yet
## is read as that arrival will leave it, never as the placeholder body.
func _effective_hp(p: HostPlayer, body: SimPlayerState, hp: int = -2147483648) -> int:
	if body == null:
		return -1
	var current := body.hp if hp == -2147483648 else hp
	if p.arrival.is_empty() or not p.arrival.has("hp"):
		return current
	var asked := int(p.arrival["hp"])
	if asked == 0:
		return 0
	if asked > 0 and asked < FULL_HP:
		return mini(current, asked)
	return current


## Takes the body out of its sim and the player out of the lobby: the end
## of a linger, or a leave with nothing to linger. Restores practice entry
## progression into the saved rejoin state (never onto a live body).
func _end_linger(p: HostPlayer) -> void:
	if p.pending_class_id != "" and _class_change_arrival(p):
		return
	var leaving := p.instance.sim.get_player(p.sim_id)
	# The whole character is saved for the Hearth arrival of a later rejoin
	# (practice entries restore their entry state first).
	if leaving != null and p.linger_identity != "":
		var carry := PlayerCarry.from_sim(leaving, p.instance.sim.ability_state(p.sim_id))
		_restore_entry_progression(p, carry)
		var saved: Dictionary = _ability_stash.get(p.linger_identity, {})
		if int(saved.get("id", 0)) == p.id:
			saved["progression"] = _progression_fields(carry)
			# HP after any damage taken while lingering, read after the
			# practice entry state is restored (a practice death leaves with
			# its entry HP, never as a respawn).
			saved["hp"] = maxi(0, _effective_hp(p, leaving, carry.hp))
			saved["death_event_tick"] = p.death_event_tick
			saved["respawn_tick"] = p.respawn_tick
			if not p.instance.grants_persistent:
				saved["respawn_tick"] = -1
	# Persistent entrances admit by occupancy, so per-player entries of
	# players who left the lobby are dropped to keep them bounded.
	for record: PortalRecord in _portal_records.values():
		if record.persistent:
			record.admitted.erase(p.id)
			record.sim_ids.erase(p.id)
	p.linger_until_tick = -1
	p.linger_identity = ""
	p.instance.sim.remove_player(p.sim_id)
	hearth.sim_ids.erase(p.id)
	players.erase(p)
	_prune_issued_id(p.id)


## content-v0.1 §1 class lock: the linger has resolved for a player who
## rejoined asking for another class. A survivor arrives in the Hearth with
## its own HP, Focus and cooldown, then gets the class-change arrival; a body
## that died there respawns in the Hearth at full HP in the new class.
## False if there is no body to carry (the player then leaves as usual).
func _class_change_arrival(p: HostPlayer) -> bool:
	var cls: String = p.pending_class_id
	p.pending_class_id = ""
	var body := p.instance.sim.get_player(p.sim_id)
	if body == null:
		return false
	p.linger_until_tick = -1
	p.linger_identity = ""
	# Only a death outside practice is a Standard respawn; a practice
	# death leaves with its entry state (_move_player restores it).
	var waiting := body.hp <= 0 and p.instance.grants_persistent and p.respawn_tick > tick
	if waiting:
		return _move_waiting_to_hearth(p, cls)
	return _enter_hearth(p, body.hp <= 0 and p.instance.grants_persistent, cls)


## Ends lingers that ran out, or whose body died or is gone (a dead body
## does not hold the instance; vision §7.3, content §2.5).
func _step_lingering() -> void:
	for p in players.duplicate():
		if not p.is_lingering():
			continue
		var body: SimPlayerState = p.instance.sim.get_player(p.sim_id)
		if body == null or body.hp <= 0 or tick >= p.linger_until_tick:
			_end_linger(p)


## The lingering player this host-verified identity left, if any.
func _lingering_for_identity(identity: String) -> HostPlayer:
	if identity == "":
		return null
	var saved: Dictionary = _ability_stash.get(identity, {})
	if saved.is_empty() or not _stash_id_issued_here(saved):
		return null
	var p := _find_player(int(saved["id"]))
	if p == null or not p.is_lingering() or p.linger_identity != identity:
		return null
	return p


## A rejoin within the linger cancels the leave: the same body, still in
## its instance, with its boss contribution, activity stamp, HP and
## ability state untouched (vision §6.1 rule 7). Only for the same class;
## anything else is not a resume.
## The class a rejoin by this identity is held to, or "" when nothing of
## the character is lingering or held for a rejoin.
func _locked_class_for(identity: String, saved: Dictionary) -> String:
	if identity == "":
		return ""
	var lingering := _lingering_for_identity(identity)
	if lingering != null:
		return lingering.class_id
	return String(saved.get("class_id", ""))


## `character` with its class set to `class_id` (for a join that named none).
static func _with_class(character: Variant, class_id: String) -> Variant:
	if character is Dictionary:
		var d: Dictionary = (character as Dictionary).duplicate()
		d["class_id"] = class_id
		return d
	return class_id


func _resume_lingering(identity: String, character: Variant) -> HostPlayer:
	var p := _lingering_for_identity(identity)
	if p == null:
		return null
	var requested: Variant = _requested_class_id(character)
	if requested != null and String(requested) != p.class_id:
		return null
	if p.instance.sim.get_player(p.sim_id) == null:
		return null
	_ability_stash.erase(identity)
	_ability_stash_order.erase(identity)
	p.linger_until_tick = -1
	p.linger_identity = ""
	# A new client numbers its input frames from the start again.
	p.seq = 0
	p.fed_seq = 0
	p.character = character
	return p


func _stash_ability(key: String, saved: Dictionary) -> void:
	saved["sim"] = sim.get_instance_id()  # the sim that issued saved["id"]
	var replaced: Dictionary = _ability_stash.get(key, {})
	if _ability_stash.has(key):
		_ability_stash_order.erase(key)
	_ability_stash[key] = saved
	_ability_stash_order.append(key)
	if not replaced.is_empty():
		_prune_issued_id(int(replaced.get("id", 0)))
	_remember_pending_respawn(key, saved)
	while _ability_stash_order.size() > MAX_ABILITY_STASH:
		var evicted: Dictionary = _ability_stash.get(_ability_stash_order[0], {})
		_ability_stash.erase(_ability_stash_order.pop_front())
		_prune_issued_id(int(evicted.get("id", 0)))


## Remembers a Standard respawn deadline under this identity. The rejoin
## store may drop a snapshot; this record is kept for the host session.
func _remember_pending_respawn(identity: String, saved: Dictionary) -> void:
	if identity == "":
		return
	var deadline := int(saved.get("respawn_tick", -1))
	var ready := bool(saved.get("respawn_ready", false))
	if deadline < 0 and not ready:
		return
	if _pending_respawns.has(identity):
		_pending_respawn_order.erase(identity)
	_pending_respawns[identity] = {
		"respawn_tick": deadline,
		"death_event_tick": int(saved.get("death_event_tick", -1)),
		"respawn_ready": ready,
		"class_id": String(saved.get("class_id", "")),
		"open_portal_ready_tick": int(saved.get("open_portal_ready_tick", 0)),
	}
	_pending_respawn_order.append(identity)
	_prune_ready_pending_respawns()


func _mark_pending_respawn_ready(identity: String) -> void:
	if identity == "" or not _pending_respawns.has(identity):
		return
	var rec: Dictionary = _pending_respawns[identity]
	rec["respawn_tick"] = -1
	rec["respawn_ready"] = true
	_prune_ready_pending_respawns()


## Drops the host-session record once a rejoin of this identity is seated,
## so the deadline lives only on the player and is not counted again.
func _forget_pending_respawn(identity: String) -> void:
	if identity != "":
		_pending_respawns.erase(identity)
		_pending_respawn_order.erase(identity)


## Drops the oldest ready records if they exceed the rejoin-store cap.
## Waiting deadlines are not evicted.
func _prune_ready_pending_respawns() -> void:
	var ready: Array[String] = []
	for key in _pending_respawn_order:
		var rec: Dictionary = _pending_respawns.get(key, {})
		if bool(rec.get("respawn_ready", false)):
			ready.append(key)
	var overflow := ready.size() - MAX_ABILITY_STASH
	if overflow <= 0:
		return
	for i in range(overflow):
		_forget_pending_respawn(ready[i])


## A rejoin whose snapshot was dropped but whose Standard respawn is still
## pending (or already ready) waits out the original deadline with no world
## position, or arrives in the Hearth at once if the deadline has passed.
func _seat_pending_respawn(p: HostPlayer, character: Variant, class_id: String, identity: String,
		arrival_class: String) -> HostPlayer:
	if identity == "" or not _pending_respawns.has(identity):
		return null
	var pending: Dictionary = _pending_respawns[identity]
	p.death_event_tick = int(pending.get("death_event_tick", -1))
	p.respawn_tick = int(pending.get("respawn_tick", -1))
	p.open_portal_ready_tick = int(pending.get("open_portal_ready_tick", 0))
	var ready := bool(pending.get("respawn_ready", false)) \
			or (p.respawn_tick >= 0 and p.respawn_tick <= tick)
	var pending_class := String(pending.get("class_id", ""))
	if pending_class != "" and _catalog_has_class(pending_class) and (
			_requested_class_id(character) == null or String(_requested_class_id(character)) == ""):
		class_id = pending_class
	var saved := {"hp": 0, "respawn_ready": ready, "class_id": class_id}
	if ready:
		p.respawn_tick = -1
	# The pending record is dropped only if the seat succeeds.
	return _seat_in_hearth(p, character, class_id, saved, identity, arrival_class)


## Logout of a connected character with no sim body. No linger; the deadline
## stays with the identity for a later rejoin.
func _leave_unplaced(p: HostPlayer, identity: String) -> void:
	if identity != "":
		var cooldown := 0
		var focus := 0.0
		var progression := {}
		if p.unplaced_carry != null:
			if p.unplaced_carry.ability != null:
				cooldown = p.unplaced_carry.ability.cooldown_ticks
				focus = p.unplaced_carry.ability.focus
			progression = _progression_fields(p.unplaced_carry)
		_stash_ability(identity, {"id": p.id, "cooldown": cooldown, "focus": focus,
				"left_tick": tick, "progression": progression, "class_id": p.class_id,
				"hp": 0, "gate_ready_tick": p.gate_ready_tick,
				"death_event_tick": p.death_event_tick, "respawn_tick": p.respawn_tick,
				"open_portal_ready_tick": p.open_portal_ready_tick,
				"respawn_ready": false})
	for record: PortalRecord in _portal_records.values():
		if record.persistent:
			record.admitted.erase(p.id)
			record.sim_ids.erase(p.id)
	p.unplaced = false
	p.unplaced_carry = null
	hearth.sim_ids.erase(p.id)
	players.erase(p)
	_prune_issued_id(p.id)


## Forgets an issued id once no lobby player and no snapshot holds it.
func _prune_issued_id(id: int) -> void:
	if _find_player(id) != null:
		return
	for saved: Dictionary in _ability_stash.values():
		if int(saved.get("id", 0)) == id:
			return
	_issued_player_ids.erase(id)


func issued_player_id_count() -> int:
	return _issued_player_ids.size()


## A rejoin re-adds an old player id only if this host issued it from its
## current overworld sim (alloc_player_id or the built-in player) and still
## holds it in _issued_player_ids. The sim never has to tell returning ids
## from reused ones.
func _stash_id_issued_here(saved: Dictionary) -> bool:
	var id := int(saved.get("id", 0))
	return id > 0 and id < INSTANCE_ID_BLOCK and int(saved.get("sim", 0)) == sim.get_instance_id() \
			and _issued_player_ids.has(id)


## Applies p.restore_ability: a snapshot adjusted for the host ticks since
## it was taken, or CONSERVATIVE (full cooldown for the player's ability,
## 0 Focus). {} (a ready first join) leaves the sim's fresh state.
func _restore_ability(p: HostPlayer) -> void:
	var saved := p.restore_ability
	p.restore_ability = {}
	var isim: LocalSim = p.instance.sim
	var sid: int = p.sim_id
	if not p.restore_progression.is_empty():
		var carry := PlayerCarry.from_sim(isim.get_player(sid), isim.ability_state(sid))
		_apply_progression(carry, p.restore_progression)
		# Progression only: no entry re-seed, stamp or boss-credit reset.
		isim.apply_carried_progression(carry)
		p.restore_progression = {}
	if saved.has("cooldown"):
		var elapsed: int = maxi(0, tick - int(saved["left_tick"]))
		isim.set_ability_cooldown_ticks(sid, maxi(0, int(saved["cooldown"]) - elapsed))
		# Normal regen over the elapsed host time; set_focus caps at max Focus.
		var regen: float = isim.focus_regen_per_s(sid) * float(elapsed) * SimConstants.TICK_DT
		isim.set_focus(sid, float(saved["focus"]) + regen)
	elif saved.has("conservative"):
		isim.set_ability_cooldown_ticks(sid, isim.world_view(sid).ability_cooldown_max)
		isim.set_focus(sid, 0.0)


## Number of saved ability states (bounded by MAX_ABILITY_STASH).
func ability_stash_size() -> int:
	return _ability_stash.size()


## Character record for LocalSim.add_player: class (default for remote and
## null), spawn position unless the caller gave one, optional hp.
static func _sim_character(character: Variant, spawn_x: float, spawn_y: float) -> Dictionary:
	var rec := {"class_id": DEFAULT_CLASS_ID, "x": spawn_x, "y": spawn_y}
	if character is String and String(character) != "":
		rec["class_id"] = String(character)
	elif character is Dictionary:
		var d: Dictionary = character
		for k in d:
			rec[k] = d[k]
		if d.has("class") and not d.has("class_id"):
			rec["class_id"] = String(d["class"])
		rec.erase("class")
	return rec


func _drop_player(c: HostConn) -> void:
	if c.player == null:
		return
	# No verified identity on remote joins yet (see _add_player).
	_leave(c.player)
	c.player = null


## Feeds every player's newest accepted input to the sim of the instance
## they are in (once per player), steps every instance once, applies portal
## transfers, then the stand-in bullets. Returns new player shots as
## [owner, host_spawn_tick, x, y, angle].
func _step_sim() -> Array[PackedFloat64Array]:
	_prune_board_portals()
	_prune_found_portals()
	_sync_portal_records()
	for p in players:
		if p.is_unplaced() or p.instance == null:
			p.interacts = []
			p.ability_pressed = false
			p.interact_forward = 0
			p.fire_held = false
			p.move_x = 0.0
			p.move_y = 0.0
			p.fed_seq = p.seq
			continue  # no body: inputs are accepted but not applied
		var psim: LocalSim = p.instance.sim
		var sp := psim.get_player(p.sim_id)
		if sp == null:
			continue  # joins next step; keep one-shots for then
		if not p.interacts.is_empty():
			_apply_interacts(p, sp)
		var intent := InputIntent.from_raw(p.seq, p.move_x, p.move_y, p.aim, p.fire_held)
		intent.interact_target_id = p.interact_forward
		p.interact_forward = 0
		if p.ability_pressed:
			ability_presses += 1
			intent.ability_pressed = true
			p.ability_pressed = false  # one-shot
		# rule 7 activity tracks received input frames
		psim.apply_input(p.sim_id, intent, p.seq != p.fed_seq)
		p.fed_seq = p.seq
	var stepped: Array[HostInstance] = _all_instances()
	var hearth_hp := _hearth_hp_before_step()
	for inst in stepped:
		inst.sim.step()
	_undo_hearth_damage(hearth_hp)
	var shots: Array[PackedFloat64Array] = []
	for inst in stepped:
		var done: int = inst.sim.tick()
		# Read-only walk of the sim's live shots (load-test projection and
		# stand-in emitter hits); avoids building a full world_view per tick.
		for shot in inst.sim.projectiles():
			if shot.spawn_tick == done - 1:
				shots.append(PackedFloat64Array([float(_lobby_id(inst, shot.owner_id)), float(tick),
						shot.origin_x, shot.origin_y, atan2(shot.dir_y, shot.dir_x)]))
			if inst.is_overworld() and bullets.emitters_x.size() > 0:
				_shot_vs_emitters(shot, done)
	for p in players:
		if p.is_unplaced() or p.instance == null:
			p.in_sim = false
			continue
		var sp := p.instance.sim.get_player(p.sim_id)
		if sp != null:
			p.in_sim = true
			if not p.restore_ability.is_empty():
				# Before any input of theirs is applied (see above).
				_restore_ability(p)
			if not p.arrival.is_empty():
				var steps := p.arrival
				p.arrival = {}
				_finish_arrival(p, steps)
			if p.apply_playtest_preset:
				p.apply_playtest_preset = false
				_apply_playtest_preset(p)
			p.x = sp.x
			p.y = sp.y
			p.aim_applied = sp.aim
			if sp.hp <= 0:
				if p.death_event_tick < 0:
					p.death_event_tick = tick
					_on_death_event(p)
			else:
				p.death_event_tick = -1
	_step_lingering()
	_respawn_dead()
	for inst in stepped:
		if not inst.grants_persistent:
			_enforce_practice_items(inst)
			_route_practice_deaths(inst)
	# Transfers queued during this step: the mover is rostered in the
	# destination now and first steps there next tick (one step per tick).
	for inst in stepped:
		for xfer in inst.sim.take_pending_transfers():
			_route_transfer(inst, xfer)
	if loadtest_instances > 1:
		_spread_loadtest_players()
	if loadtest_distinct_admitted:
		_admit_loadtest_players()
	_walk_zone_gates()
	_collapse_expired_instances()
	_teardown_empty_instances()
	# Stand-in bullets live in the overworld only.
	var ow: Array[HostPlayer] = []
	for p in players:
		if p.instance == instances[0]:
			ow.append(p)
	var n: int = ow.size()
	var px := PackedFloat64Array()
	var py := PackedFloat64Array()
	var hp := PackedInt32Array()
	px.resize(n)
	py.resize(n)
	hp.resize(n)
	for i in range(n):
		px[i] = ow[i].x
		py[i] = ow[i].y
		hp[i] = ow[i].hp
	bullets.step(tick, px, py, _config.player_radius_tiles, hp)
	for i in range(n):
		if hp[i] <= 0:
			player_deaths += 1
			hp[i] = START_HP
		ow[i].hp = hp[i]
	return shots


## Lobby id of the player with `sim_id` in `inst`, or sim_id if none.
func _lobby_id(inst: HostInstance, sim_id: int) -> int:
	if inst.is_overworld():
		return sim_id
	for p in players:
		if p.instance == inst and p.sim_id == sim_id:
			return p.id
	return sim_id


## Runs this tick's interact presses through the validator, using the
## player's position in their instance. Accepted presses go to on_interact.
func _apply_interacts(p: HostPlayer, sp: SimPlayerState) -> void:
	var pending := p.interacts
	p.interacts = []
	for press in pending:
		if interact_validator.validate(p.id, press[0], press[1], sp.x, sp.y) and on_interact.is_valid():
			on_interact.call(p.id, press[1])


## interact_validator.resolver: in the player's instance, a live bag they
## own or a portal they can use now (see _resolve_portal), as {"x", "y"};
## {} for anything else. The validator applies scaling.json's accept range.
func _resolve_bag(target_id: int, player_id: int) -> Dictionary:
	var p := _find_player(player_id)
	if p == null or p.instance == null:
		return {}
	if not p.instance.grants_persistent:
		# Practice instances: no pickups, deposits or hand-offs; only the
		# exit can be used.
		var exit: PortalSnapshot = p.instance.sim.portal_by_id(target_id)
		if exit == null or exit.kind != PortalSnapshot.KIND_EXIT:
			return {}
		return {"x": exit.x, "y": exit.y}
	var bag: GroundDrop = p.instance.sim.bag_by_id(target_id)
	if bag == null:
		return _resolve_portal(p, target_id)
	if bag.item == null or bag.item.state != ItemState.STATE_LIVE \
			or bag.item.owner_player_id != p.sim_id:
		return {}
	return {"x": bag.x, "y": bag.y}


## A live portal in the player's instance they can use: an exit, or an
## entrance whose M the lobby allows, whose join floor they meet and whose
## instance still has room for them (refusals are reported to the player).
func _resolve_portal(p: HostPlayer, target_id: int) -> Dictionary:
	var portal: PortalSnapshot = p.instance.sim.portal_by_id(target_id)
	if portal == null or not portal.is_interactable():
		return {}
	if portal.kind == PortalSnapshot.KIND_ENTER:
		var refusal := _enter_refusal(p, portal)
		if String(refusal[1]) != "":
			_reject_portal(p, int(refusal[0]), String(refusal[1]))
			return {}
	return {"x": portal.x, "y": portal.y}


## [code, reason] for why `p` may not enter `portal` now; reason "" if they may.
func _enter_refusal(p: HostPlayer, portal: PortalSnapshot) -> Array:
	var psim: LocalSim = p.instance.sim
	if not is_m100_allowed(portal.m100) or not psim.m100_allowed(portal.m100):
		return [PB.ErrorCode.MULTIPLIER_NOT_ALLOWED, "portal multiplier is not allowed in this lobby"]
	var sp := psim.get_player(p.sim_id)
	var sc := psim.scaling()
	if sp == null or sc == null:
		# Fails closed: the host cannot check the join requirement.
		return [PB.ErrorCode.INSTANCE_NOT_FOUND, "portal entrance is unavailable"]
	if sc.below_join_floor(sp.level, portal.content_level):
		return [PB.ErrorCode.JOIN_REFUSED, "level is below this portal's join floor"]
	return _record_refusal(_record_for(p.instance, portal.id), p.id)


## Policy is read only from the host's packed practice entrance definition.
## Snapshot flags, transfers and network input cannot choose host policy.
func _portal_policy(portal: PortalSnapshot) -> Dictionary:
	if portal == null or portal.kind != PortalSnapshot.KIND_ENTER or catalog == null:
		return {}
	var def: DungeonDef = catalog.dungeon(portal.dungeon_id)
	if def == null:
		return {}
	if def.practice_yard_portal.is_empty():
		# A dungeon without a practice door: every entrance is an official run.
		return {"grants_persistent": def.grants_persistent}
	var src: Dictionary = def.practice_yard_portal
	if not is_equal_approx(portal.x, float(src["x"])) or not is_equal_approx(portal.y, float(src["y"])) \
			or portal.m100 != int(src["m100"]) or portal.base_level != int(src["practice_base_level"]):
		return {"grants_persistent": def.grants_persistent}
	return src


## Players in `inst` other than `except_id` (lobby id).
func _occupants(inst: HostInstance, except_id: int) -> int:
	var n := 0
	for p in players:
		if p.instance == inst and p.id != except_id:
			n += 1
	return n


## Packed scaling.json lifetime when present; otherwise vision §6.1's 120 s.
func _entrance_lifetime_ticks(record: PortalRecord) -> int:
	var sc := record.source.sim.scaling()
	if sc != null and sc.portal_entrance_lifetime_ticks > 0:
		return sc.portal_entrance_lifetime_ticks
	return ENTRANCE_LIFETIME_TICKS


func _record_for(source: HostInstance, portal_id: int) -> PortalRecord:
	var key := _portal_key(source, portal_id)
	if not _portal_records.has(key):
		var record := PortalRecord.new()
		record.source = source
		record.portal_id = portal_id
		record.capacity = _settings.max_players
		record.created_tick = tick
		var policy := _portal_policy(source.sim.portal_by_id(portal_id))
		record.persistent = bool(policy.get("persistent", false))
		record.grants_persistent = bool(policy.get("grants_persistent", false))
		# Reset is permitted only with host-enforced progression isolation.
		record.reset_when_empty = record.persistent and not record.grants_persistent and bool(policy.get("reset_when_empty", false))
		var portal := source.sim.portal_by_id(portal_id)
		if portal != null:
			record.found = portal.found
		_portal_records[key] = record
	return _portal_records[key]


func _sync_portal_records() -> void:
	for inst in _all_instances():
		for portal in inst.sim.portals():
			if portal.kind == PortalSnapshot.KIND_ENTER:
				_record_for(inst, portal.id)


func _record_refusal(record: PortalRecord, player_id: int) -> Array:
	if record.closed:
		return [PB.ErrorCode.INSTANCE_NOT_FOUND, "portal entrance is closed"]
	if record.persistent:
		if record.instance != null and _occupants(record.instance, player_id) >= record.capacity:
			return [PB.ErrorCode.INSTANCE_FULL, "portal instance is full"]
		return [0, ""]
	if not record.admitted.has(player_id):
		if record.admitted.size() >= record.capacity:
			return [PB.ErrorCode.INSTANCE_FULL, "portal instance is full"]
		if tick - record.created_tick >= _entrance_lifetime_ticks(record):
			return [PB.ErrorCode.INSTANCE_NOT_FOUND, "portal entrance is closed"]
	return [0, ""]


func _portal_key(source: HostInstance, portal_id: int) -> String:
	return "%d:%d" % [source.index, portal_id]


## Tells the player (remote: an Error message) and the host (signal) why a
## portal entry was refused.
func _reject_portal(p: HostPlayer, code: int, reason: String) -> void:
	portal_rejections += 1
	portal_rejected.emit(p.id, code, reason)
	for c in _conns:
		if c.player == p:
			_send_error(c, code, reason)
			return


## Applies one transfer queued by `source`'s sim: enter creates (or joins)
## the portal's dungeon instance; exit returns to the overworld.
func _route_transfer(source: HostInstance, xfer: PortalTransfer) -> void:
	var p: HostPlayer = null
	for q in players:
		if q.instance == source and q.sim_id == xfer.player_id:
			p = q
			break
	if p == null:
		return  # left during the step
	if _is_zone_gate(source, xfer.portal_id):
		# The pair is host-owned and accepts only its real source portal.
		var gate := source.sim.portal_by_id(xfer.portal_id)
		var sp := source.sim.get_player(p.sim_id)
		if not p.is_lingering() and sp != null and sp.hp > 0 and gate != null \
				and source.sim.scaling().in_accept_range(SimConstants.interact_distance(sp.x, sp.y, gate.x, gate.y)):
			_cross_zone_gate(p)
		return
	if source == hearth and xfer.kind != PortalTransfer.KIND_ENTER:
		return  # the Hearth has no exits other than its zone gate
	if xfer.kind == PortalTransfer.KIND_EXIT:
		# content §3: a dungeon exit portal leads to the Hearth (a living
		# arrival: HP, Focus and cooldown as they are). Practice exits restore
		# the entry state on the way out (_move_player).
		_enter_hearth(p)
		return
	if not source.grants_persistent:
		_reject_portal(p, PB.ErrorCode.INSTANCE_NOT_FOUND, "only the practice exit is available here")
		return
	if not is_m100_allowed(xfer.m100) or not source.sim.m100_allowed(xfer.m100):
		_reject_portal(p, PB.ErrorCode.MULTIPLIER_NOT_ALLOWED, "portal multiplier is not allowed in this lobby")
		return
	if source.sim.portal_by_id(xfer.portal_id) == null:
		_reject_portal(p, PB.ErrorCode.INSTANCE_NOT_FOUND, "portal entrance not found")
		return
	var key := _portal_key(source, xfer.portal_id)
	var record := _record_for(source, xfer.portal_id)
	var refusal := _record_refusal(record, p.id)
	if String(refusal[1]) != "":
		_reject_portal(p, int(refusal[0]), String(refusal[1]))
		return
	var dest: HostInstance = record.instance
	if dest != null and record.reset_when_empty and _no_living_player_inside(dest):
		if not _reset_instance(record):
			_reject_portal(p, PB.ErrorCode.INSTANCE_NOT_FOUND, "practice instance unavailable")
			return
	if dest == null:
		# A record with an assigned id is never restarted after closure.
		if record.instance_id != 0:
			_reject_portal(p, PB.ErrorCode.INSTANCE_NOT_FOUND, "portal instance is closed")
			return
		# The opener as they are in the source world (the sim that queued
		# this transfer), never an id from the new instance. An entrance that
		# already has an opener (the Hearth board) keeps it; only an entrance
		# with none takes the first entrant. A found portal has no opener;
		# B and M are already locked on the entrance.
		if record.found:
			xfer.opener_id = 0
			xfer.opener_lp = 0
		else:
			if record.opener_lobby_id == 0:
				record.opener_source_id = p.sim_id
				record.opener_lobby_id = p.id
				record.opener_lp = xfer.opener_lp
			xfer.opener_id = record.opener_source_id
			xfer.opener_lp = record.opener_lp
		dest = _create_dungeon_instance(xfer, record.grants_persistent)
		if dest == null:
			_reject_portal(p, PB.ErrorCode.INSTANCE_NOT_FOUND, "dungeon unavailable or instance id space exhausted")
			return
		dest.portal_key = key
		dest.grants_persistent = record.grants_persistent
		if not dest.grants_persistent:
			dest.sim.set_item_rules(false, false)
		dest.capacity = record.capacity
		dest.admitted = record.admitted
		record.instance = dest
		record.instance_id = dest.index
		_instance_by_portal[key] = dest
	record.admitted[p.id] = true
	record.empty_since_tick = -1
	# Re-entry keeps the player's id in this instance (and their bags there).
	if not record.sim_ids.has(p.id):
		record.sim_ids[p.id] = dest.sim.alloc_player_id()
	_move_player(p, dest, int(record.sim_ids[p.id]), dest.arrival_x, dest.arrival_y)


## A new dungeon instance with its own LocalSim, seed and multiplier (locked
## from the transfer at creation), its own entity id block, and capacity
## locked to the lobby's current max players.
func _create_dungeon_instance(xfer: PortalTransfer, grants_persistent: bool = false) -> HostInstance:
	var def: DungeonDef = catalog.dungeon(xfer.dungeon_id) if catalog != null else null
	if def == null:
		return null
	# Check the quotient before multiplication: no signed overflow can
	# wrap the block start into another instance's entity range.
	if _next_instance_index <= 0 or _next_instance_index >= LocalSim.MAX_ENTITY_ID / INSTANCE_ID_BLOCK:
		return null
	var inst := HostInstance.new()
	inst.kind = HostInstance.Kind.DUNGEON
	inst.index = _next_instance_index
	_next_instance_index += 1
	inst.dungeon_id = xfer.dungeon_id
	inst.seed = xfer.seed
	inst.m100 = xfer.m100
	inst.created_from = xfer
	inst.grants_persistent = grants_persistent
	inst.arrival_x = xfer.arrival_x
	inst.arrival_y = xfer.arrival_y
	inst.capacity = _settings.max_players
	inst.created_tick = tick
	var dsim := _build_dungeon_sim(def, xfer, inst.index * INSTANCE_ID_BLOCK, grants_persistent)
	if dsim == null:
		return null
	inst.sim = dsim
	instances.append(inst)
	return inst


## TODO(persistence): all future save/export code must call this helper,
## not world_view or get_player: practice progression is the entry snapshot.
## No host character save/export path exists yet.
func effective_character(player_id: int) -> PlayerCarry:
	var p := _find_player(player_id)
	if p == null or p.instance == null:
		return null
	var sp := p.instance.sim.get_player(p.sim_id)
	if sp == null:
		return null
	var carry := PlayerCarry.from_sim(sp, p.instance.sim.ability_state(p.sim_id))
	if not p.progression_entries.is_empty():
		_apply_progression(carry, p.progression_entries.back()["fields"])
	else:
		carry.inventory = _copy_inventory(carry.inventory)
	return carry


## Practice instances: nothing leaves its owner's inventory. Items a
## player did not bring in are removed, brought-in items that left are put
## back, and any copy of them elsewhere in the instance is removed.
func _enforce_practice_items(inst: HostInstance) -> void:
	var owned: Dictionary = {}  # drop_id -> HostPlayer that brought it in
	var originals: Dictionary = {}  # drop_id -> ItemState (entry copy)
	var here: Array[HostPlayer] = []
	for p in players:
		if p.instance != inst or p.progression_entries.is_empty():
			continue
		here.append(p)
		var inv: PlayerInventory = p.progression_entries.back()["fields"].get("inventory")
		if inv == null:
			continue
		for item in inv.live_items():
			if item.drop_id != "":
				owned[item.drop_id] = p
				originals[item.drop_id] = item
	for p in here:
		var sp := inst.sim.get_player(p.sim_id)
		if sp == null or sp.inventory == null:
			continue
		# Each player keeps at most as many copies of an item as they brought
		# in (items without an id are counted the same way): nothing extra.
		var allowed: Dictionary = {}
		var entry_inv: PlayerInventory = p.progression_entries.back()["fields"].get("inventory")
		if entry_inv != null:
			for item in entry_inv.live_items():
				if item.drop_id == "" or owned.get(item.drop_id) == p:
					allowed[item.drop_id] = int(allowed.get(item.drop_id, 0)) + 1
		var inv := sp.inventory
		for slot in ["weapon", "armor", "charm"]:
			var eq: ItemState = inv.equipped_for(slot)
			if eq != null:
				if int(allowed.get(eq.drop_id, 0)) > 0:
					allowed[eq.drop_id] = int(allowed[eq.drop_id]) - 1
				else:
					inv.set_equipped(slot, null)
		for i in range(inv.slots.size()):
			var it: ItemState = inv.slots[i]
			if it == null or _is_equipped(inv, it):
				continue
			if int(allowed.get(it.drop_id, 0)) > 0:
				allowed[it.drop_id] = int(allowed[it.drop_id]) - 1
			else:
				inv.slots[i] = null
	if not inst.sim.ground_drops().is_empty():
		inst.sim.clear_ground_drops()  # no ground piles in a practice instance
	for p in here:
		var sp := inst.sim.get_player(p.sim_id)
		if sp == null or sp.inventory == null:
			continue
		var have := {}
		for it in sp.inventory.live_items():
			have[it.drop_id] = true
		for did in owned:
			if owned[did] == p and not have.has(did):
				sp.inventory.add((originals[did] as ItemState).duplicate_item())


func _is_equipped(inv: PlayerInventory, it: ItemState) -> bool:
	for slot in ["weapon", "armor", "charm"]:
		if inv.equipped_for(slot) == it:
			return true
	return false


## Practice instances: a player who dies leaves for the Hearth with the
## same restore as any other way out (their entry state, never a refill).
func _route_practice_deaths(inst: HostInstance) -> void:
	for p in players.duplicate():
		if p.instance != inst:
			continue
		var sp := inst.sim.get_player(p.sim_id)
		if sp != null and sp.hp <= 0:
			_enter_hearth(p)


## Deep inventory snapshot, preserving equipment/slot references within it.
func _copy_inventory(src: PlayerInventory) -> PlayerInventory:
	if src == null:
		return null
	var dst := PlayerInventory.new(src.slot_count)
	var copies: Dictionary = {}
	for item in src.live_items():
		copies[item] = item.duplicate_item()
	for i in range(src.slots.size()):
		dst.slots[i] = copies.get(src.slots[i])
	for slot in ["weapon", "armor", "charm"]:
		dst.set_equipped(slot, copies.get(src.equipped_for(slot)))
	return dst


## Capture all carried persistent fields, including future currencies or
## vault fields, while excluding identity and transient combat/input state.
func _progression_fields(carry: PlayerCarry) -> Dictionary:
	var fields: Dictionary = {}
	for prop in carry.get_property_list():
		var key: String = prop["name"]
		if prop["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0 or key in ["player_id", "hp", "aim", "ability", "last_interact_seq"]:
			continue
		var value: Variant = carry.get(key)
		if value is PlayerInventory:
			value = _copy_inventory(value)
		elif value is Array or value is Dictionary:
			value = value.duplicate(true)
		fields[key] = value
	return fields


func _apply_progression(carry: PlayerCarry, fields: Dictionary) -> void:
	for key in fields:
		var value: Variant = fields[key]
		carry.set(key, _copy_inventory(value) if value is PlayerInventory else value)


func _restore_entry_progression(p: HostPlayer, carry: PlayerCarry) -> void:
	if not p.progression_entries.is_empty():
		var entry: Dictionary = p.progression_entries.back()
		_apply_progression(carry, entry["fields"])
		if carry.hp <= 0:
			carry.hp = int(entry.get("hp", 1))
		p.progression_entries.pop_back()


func _build_dungeon_sim(def: DungeonDef, xfer: PortalTransfer, id_floor: int, grants_persistent: bool = false) -> LocalSim:
	var dsim := LocalSim.new(_config, xfer.arrival_x, xfer.arrival_y, catalog)
	dsim.remove_player(1)  # the built-in player; gone at the first step
	if not dsim.set_id_floor(id_floor):
		return null
	dsim.set_lobby_settings(_settings)
	if not grants_persistent:
		# Practice instances: no loot bags and no item transfers (§2.5).
		dsim.set_item_rules(false, false)
	# opener_id is the opener's sim id in the SOURCE world, not the
	# destination id allocated later. Preserve that creation provenance.
	dsim.configure_dungeon(def, xfer.seed, xfer.m100, xfer.base_level, xfer.content_level,
			xfer.opener_id, xfer.opener_lp, grants_persistent)
	_bind_warden_log(dsim)
	return dsim


## content §2.5: no living (or lingering) player inside the instance.
func _no_living_player_inside(inst: HostInstance) -> bool:
	# Lingering bodies are still in `players` until their linger ends.
	for p in players:
		if p.instance == inst:
			var sp := inst.sim.get_player(p.sim_id)
			if sp != null and sp.hp > 0:
				return false
	return true


## Rebuilds a reset-when-empty instance in place: same instance id and id
## block, a fresh slice (rooms, boss, exit) from the creation transfer, and
## entity ids that keep counting up. Any remaining (dead) occupants are sent
## to the Hearth with their entry state, never revived inside.
func _reset_instance(record: PortalRecord) -> bool:
	var inst := record.instance
	var def: DungeonDef = catalog.dungeon(inst.dungeon_id) if catalog != null else null
	if def == null or inst.created_from == null:
		return false
	var old := inst.sim
	var floor := old.alloc_player_id() + 1
	if floor >= (inst.index + 1) * INSTANCE_ID_BLOCK:
		return false
	var fresh := _build_dungeon_sim(def, inst.created_from, floor, inst.grants_persistent)
	if fresh == null:
		return false
	for p in players.duplicate():
		if p.instance == inst:
			_enter_hearth(p)
	record.sim_ids.clear()
	inst.sim = fresh
	record.cleared = false
	return true


## Moves `p` into `dest` as `dest_id` at (x, y), carrying class, level,
## inventory, HP and ability state (Focus and cooldown exactly as they are,
## never refreshed). Removal from the old sim takes effect at its next step.
func _move_player(p: HostPlayer, dest: HostInstance, dest_id: int, x: float, y: float,
		issued_now: bool = false, respawn: bool = false) -> bool:
	var src: LocalSim = p.instance.sim
	var from := src.get_player(p.sim_id)
	if from == null or dest == p.instance:
		return false
	if not issued_now and not _dest_id_issued(p, dest, dest_id):
		push_warning("LobbyHost: refusing to place player %d with an id the host did not issue" % p.id)
		return false
	var carry := PlayerCarry.from_sim(from, src.ability_state(p.sim_id))
	_restore_entry_progression(p, carry)
	if not dest.grants_persistent:
		p.progression_entries.append({"instance": dest.index, "fields": _progression_fields(carry), "hp": carry.hp})
		# The practice copy must not mutate the source inventory or entry copy.
		carry.inventory = _copy_inventory(carry.inventory)
	carry.player_id = dest_id
	if respawn:
		carry.hp = FULL_HP  # Standard respawn only; capped at max by the sim
	dest.sim.place_player(dest_id, x, y)
	dest.sim.apply_carried_player(carry, x, y)
	# The source copy is gone at its next step; it holds no items meanwhile.
	if from.inventory != null:
		from.inventory = PlayerInventory.new(from.inventory.slot_count)
	src.remove_player(p.sim_id)
	p.instance = dest
	p.sim_id = dest_id
	p.x = x
	p.y = y
	_sync_position(p, dest.sim, dest_id)
	p.interacts = []
	p.interact_forward = 0
	return true


## The sim may adjust a placement (for example out of a sealed area), so
## the host's copy of the position is read back from the sim right away.
func _sync_position(p: HostPlayer, psim: LocalSim, id: int) -> void:
	var sp := psim.get_player(id)
	if sp != null:
		p.x = sp.x
		p.y = sp.y


## Host-session deadlines advance even with no client/body attached. Removed
## characters are represented by their saved Hearth state, not a second sim body.
## No new death event is raised when that saved state becomes ready.
func _respawn_dead() -> void:
	var counted: Dictionary = {}
	for key in _ability_stash.keys():
		var saved: Dictionary = _ability_stash[key]
		var deadline := int(saved.get("respawn_tick", -1))
		if deadline >= 0 and tick >= deadline and int(saved.get("hp", -1)) == 0:
			saved["hp"] = FULL_HP
			saved["respawn_tick"] = -1
			saved["respawn_ready"] = true
			respawns += 1
			counted[key] = true
			_mark_pending_respawn_ready(String(key))
	for key in _pending_respawns.keys():
		if counted.has(key):
			continue
		var rec: Dictionary = _pending_respawns[key]
		var deadline := int(rec.get("respawn_tick", -1))
		if deadline >= 0 and tick >= deadline and not bool(rec.get("respawn_ready", false)):
			_mark_pending_respawn_ready(String(key))
			respawns += 1
	for p in players.duplicate():
		if p.respawn_tick < 0 or tick < p.respawn_tick:
			continue
		if p.is_unplaced() or p.instance == null:
			var cls: String = p.pending_class_id
			p.pending_class_id = ""
			if cls == "":
				cls = p.class_id
			if _enter_hearth(p, true, cls):
				respawns += 1
			continue
		var body: SimPlayerState = p.instance.sim.get_player(p.sim_id)
		if body == null or body.hp > 0:
			continue
		if _enter_hearth(p, true):
			respawns += 1


## Mid-wait rejoin of a dead character: no position in any sim until the
## original deadline, same as a collapse during the wait. The client keeps
## the death-screen view; a requested class change is applied at respawn.
func _seat_unplaced_waiting(p: HostPlayer, character: Variant, class_id: String, saved: Dictionary,
		identity: String, arrival_class: String) -> HostPlayer:
	p.character = character
	p.class_id = class_id
	p.instance = null
	p.sim_id = 0
	p.in_sim = false
	p.unplaced = true
	p.hp = 0
	p.x = 0.0
	p.y = 0.0
	p.arrival = {}
	p.restore_hp = -1
	if arrival_class != "":
		p.pending_class_id = arrival_class
	p.unplaced_carry = _carry_from_saved(p, class_id, saved)
	# Progression is already on unplaced_carry; drop stale restores so they
	# cannot overwrite the Standard respawn on the next tick.
	p.restore_ability = {}
	p.restore_progression = {}
	var level := p.unplaced_carry.level if p.unplaced_carry != null else 1
	p.unplaced_max_hp = _class_max_hp(class_id, level)
	_ability_stash.erase(identity)
	_ability_stash_order.erase(identity)
	_forget_pending_respawn(identity)
	p.join_tick = tick
	players.append(p)
	return p


## Progression held for a later Standard respawn, from the rejoin snapshot.
func _carry_from_saved(p: HostPlayer, class_id: String, saved: Dictionary) -> PlayerCarry:
	var carry := PlayerCarry.new()
	carry.player_id = p.id
	carry.class_id = class_id
	carry.hp = 0
	var fields: Dictionary = p.restore_progression
	if fields.is_empty() and saved.get("progression") is Dictionary:
		fields = saved["progression"]
	if not fields.is_empty():
		_apply_progression(carry, fields)
		if carry.class_id == "":
			carry.class_id = class_id
	return carry


func _move_waiting_to_hearth(p: HostPlayer, class_id: String = "") -> bool:
	if not hearth.sim_ids.has(p.id):
		hearth.sim_ids[p.id] = hearth.sim.alloc_player_id()
	if not _move_player(p, hearth, int(hearth.sim_ids[p.id]), HEARTH_ARRIVAL.x, HEARTH_ARRIVAL.y):
		return false
	_finish_arrival(p, {"hp": 0, "class_id": class_id})
	return true


## Drops the dead body from every sim at collapse. The character stays in
## the lobby with its original deadline and death-screen state, but has no
## world position and is omitted from every snapshot until respawn.
func _unplace_waiting(p: HostPlayer) -> void:
	if p.instance == null:
		p.unplaced = true
		p.in_sim = false
		return
	var src: LocalSim = p.instance.sim
	var from := src.get_player(p.sim_id)
	if from != null:
		var view := src.world_view(p.sim_id)
		p.unplaced_max_hp = view.player_max_hp if view != null else _class_max_hp(p.class_id)
		var carry := PlayerCarry.from_sim(from, src.ability_state(p.sim_id))
		_restore_entry_progression(p, carry)
		if from.inventory != null:
			from.inventory = PlayerInventory.new(from.inventory.slot_count)
		p.unplaced_carry = carry
		src.remove_player(p.sim_id)
	hearth.sim_ids.erase(p.id)
	p.instance = null
	p.sim_id = 0
	p.in_sim = false
	p.unplaced = true
	p.hp = 0
	p.interacts = []
	p.interact_forward = 0
	p.ability_pressed = false
	p.fire_held = false
	p.move_x = 0.0
	p.move_y = 0.0


## Standard Hearth respawn of a character that had no sim body (collapse
## during the wait). Carried state is restored, then the usual full-ready
## arrival runs.
func _arrive_unplaced_in_hearth(p: HostPlayer, class_id: String = "") -> bool:
	if not hearth.sim_ids.has(p.id):
		hearth.sim_ids[p.id] = hearth.sim.alloc_player_id()
	var dest_id: int = int(hearth.sim_ids[p.id])
	var carry: PlayerCarry = p.unplaced_carry
	p.unplaced_carry = null
	hearth.sim.place_player(dest_id, HEARTH_ARRIVAL.x, HEARTH_ARRIVAL.y)
	if hearth.sim.get_player(dest_id) == null:
		hearth.sim_ids.erase(p.id)
		return false
	if carry != null:
		carry.player_id = dest_id
		carry.hp = FULL_HP
		hearth.sim.apply_carried_player(carry, HEARTH_ARRIVAL.x, HEARTH_ARRIVAL.y)
	p.instance = hearth
	p.sim_id = dest_id
	p.x = HEARTH_ARRIVAL.x
	p.y = HEARTH_ARRIVAL.y
	p.unplaced = false
	p.unplaced_max_hp = 0
	p.in_sim = true
	_finish_arrival(p, {"hp": FULL_HP, "class_id": class_id, "hearth_entry": true})
	p.respawn_tick = -1
	return true


## Class max HP for the death-screen view (level-scaled; gear is omitted
## when there is no sim body to read it from).
func _class_max_hp(class_id: String, level: int = 1, gear_hp: int = 0) -> int:
	var def: ClassDef = catalog.class_def(class_id) if class_id != "" and catalog != null else null
	var base: int = def.base_hp if def != null else START_HP
	return SimScaling.new().scaled_hp(base, level, gear_hp)


## Death-screen view for a connected character with no world position:
## hp 0, the original deadline still on the host, no other players.
func _unplaced_world_view(p: HostPlayer) -> WorldSnapshot:
	var v := WorldSnapshot.new()
	v.tick = tick
	v.player_id = p.id
	v.player_hp = 0
	v.player_max_hp = p.unplaced_max_hp if p.unplaced_max_hp > 0 else START_HP
	v.applied_seq = p.seq
	v.player_x = p.x
	v.player_y = p.y
	return v


func _encode_unplaced_snapshot() -> PackedByteArray:
	var s = PB.Snapshot.new()
	s.set_tick(tick)
	return _wrap_snapshot(s.to_bytes())


## Test hook: ages a dungeon instance so its rule 8 lifetime ends next step.
func expire_instance_for_test(index: int) -> bool:
	for inst in instances:
		if inst.index == index and inst.is_dungeon():
			inst.created_tick = tick - INSTANCE_MAX_LIFETIME_TICKS
			return true
	return false


## vision §6.1 rule 8: a dungeon instance collapses at the end of its
## lifetime. A living character inside arrives in the Hearth at once
## (banked there, §7.1). A dead character still in the Standard wait leaves
## the instance with no position in any sim until the original deadline,
## then receives the Standard Hearth respawn. Inputs are ignored during
## that wait; the client keeps its death-screen state.
## A lingering body's linger ends at once: it leaves the instance with its
## state saved (it can no longer be hit or die), and its rejoin arrives in
## the Hearth as a living arrival, banked once then (§7.1).
## Persistent entrances (the practice door) keep their one instance.
## The playtest vault is opened without a portal record, so the usual
## entrance collapse loop would miss it.
func _collapse_playtest_vault_if_expired() -> void:
	var inst := _playtest_instance
	if inst == null or not inst.is_dungeon():
		return
	if tick - inst.created_tick < INSTANCE_MAX_LIFETIME_TICKS:
		return
	collapses += 1
	for p in players.duplicate():
		if p.instance != inst:
			continue
		if p.is_lingering():
			_end_linger(p)
			continue
		var body: SimPlayerState = inst.sim.get_player(p.sim_id)
		if body == null:
			continue
		if body.hp <= 0 and inst.grants_persistent and p.respawn_tick > tick:
			_unplace_waiting(p)
		else:
			_enter_hearth(p, body.hp <= 0 and inst.grants_persistent)
	if _occupants(inst, -1) > 0:
		return
	instances.erase(inst)
	_instance_by_portal.erase(inst.portal_key)
	_playtest_instance = null


func _collapse_expired_instances() -> void:
	for record: PortalRecord in _portal_records.values():
		var inst := record.instance
		if inst == null or record.persistent or not inst.is_dungeon() \
				or tick - inst.created_tick < INSTANCE_MAX_LIFETIME_TICKS:
			continue
		if inst.sim.has_method("notify_warden_collapse"):
			inst.sim.notify_warden_collapse()
		if not record.closed:
			collapses += 1
		record.closed = true  # close admission before routing occupants
		for p in players.duplicate():
			if p.instance != inst:
				continue
			if p.is_lingering():
				_end_linger(p)
				continue
			var body: SimPlayerState = inst.sim.get_player(p.sim_id)
			if body == null:
				continue
			if body.hp <= 0 and inst.grants_persistent and p.respawn_tick > tick:
				_unplace_waiting(p)  # original death wait continues with no world position
			else:
				_enter_hearth(p, body.hp <= 0 and inst.grants_persistent)
		if _occupants(inst, -1) > 0:
			continue  # retry a failed move next tick
		record.instance = null
		instances.erase(inst)
		_instance_by_portal.erase(inst.portal_key)
	# The playtest vault has no entrance record; it still follows the
	# 30-minute instance lifetime.
	if _playtest_instance != null:
		_collapse_playtest_vault_if_expired()


## Instance lifetime follows vision §6.1: keep progress while empty,
## then retire the entrance and sim together after the empty grace period.
func _teardown_empty_instances() -> void:
	for record: PortalRecord in _portal_records.values():
		var inst := record.instance
		if inst == null:
			continue
		# TODO(#54): read boss_defeated() / dungeon_state() once they exist;
		# cleared is recorded for deposits and later lifetime rules.
		if inst.sim.has_method("boss_defeated"):
			record.cleared = record.cleared or bool(inst.sim.call("boss_defeated"))
		if record.persistent:
			continue  # a persistent entrance keeps its one instance
		var used := false
		for p in players:
			if p.instance == inst:
				used = true
				break
		if used:
			record.empty_since_tick = -1
			continue
		if record.empty_since_tick < 0:
			record.empty_since_tick = tick
		if tick - record.empty_since_tick < EMPTY_INSTANCE_CLOSE_TICKS:
			continue
		record.closed = true
		record.instance = null
		instances.erase(inst)
		_instance_by_portal.erase(inst.portal_key)
	# Records persist even when a sim is retired, while its source entrance
	# remains. Never remove a tombstone simply because its instance is empty.
	for key in _portal_records.keys():
		var record: PortalRecord = _portal_records[key]
		if record.closed and record.instance == null and record.source.sim.portal_by_id(record.portal_id) == null:
			_portal_records.erase(key)


## Load test only: a dungeon instance remote players are spread over.
func _create_loadtest_instance(i: int) -> void:
	var xfer := PortalTransfer.new()
	xfer.dungeon_id = "hollowmere_vault"
	xfer.seed = instance_seed + 1 + i
	xfer.m100 = 100
	xfer.base_level = 1
	xfer.content_level = 1
	var def: DungeonDef = catalog.dungeon(xfer.dungeon_id) if catalog != null else null
	if def != null:
		var at: Vector2 = def.arrival_point()
		xfer.arrival_x = at.x
		xfer.arrival_y = at.y
	var inst := _create_dungeon_instance(xfer, true)
	if inst != null:
		inst.portal_key = "loadtest:%d" % i
		inst.capacity = 1 << 30
		_instance_by_portal[inst.portal_key] = inst


## Load test only: the packed practice door plus `loadtest_entrances` normal
## (expiring) entrances beside it, all in the overworld.
func _open_loadtest_entrances() -> void:
	sim.spawn_practice_portal("hollowmere_vault")
	for i in range(loadtest_entrances):
		var portal := sim.portal_by_id(sim.spawn_practice_portal("hollowmere_vault"))
		if portal == null:
			return
		portal.x += 1.5 * float(i + 1)
		portal.persistent = false
	_sync_portal_records()


## Load test only: worst case for per-viewer snapshot data. Each remote
## player is admitted to the normal entrances picked by the bits of its id,
## so no two players share an admitted set (up to 2^N players).
func _admit_loadtest_players() -> void:
	var entrances: Array = []
	for e in _entrance_records(instances[0]):
		if not (e[1] as PortalRecord).persistent:
			entrances.append(e[1])
	for p in players:
		if p.is_local or not p.in_sim or _loadtest_admitted.has(p.id):
			continue
		_loadtest_admitted[p.id] = true
		for j in range(entrances.size()):
			if p.id & (1 << j):
				(entrances[j] as PortalRecord).admitted[p.id] = true


## Load test only: remote players in the overworld sim are spread by id
## over the overworld and the load-test instances, once each.
func _spread_loadtest_players() -> void:
	var targets: Array[HostInstance] = [instances[0]]
	for i in range(loadtest_instances - 1):
		var inst: HostInstance = _instance_by_portal.get("loadtest:%d" % i)
		if inst != null:
			targets.append(inst)
	for p in players:
		if p.is_local or not p.in_sim or p.instance != instances[0] or p.loadtest_spread:
			continue
		p.loadtest_spread = true
		var dest: HostInstance = targets[p.id % targets.size()]
		if dest != instances[0]:
			_move_player(p, dest, dest.sim.alloc_player_id(), dest.arrival_x, dest.arrival_y, true)


## An id is placed into `dest` only if the host's own records map it to `p`:
## the overworld uses the player's lobby id; a dungeon uses the id its sim
## issued for this player, held in that entrance's record.
func _dest_id_issued(p: HostPlayer, dest: HostInstance, dest_id: int) -> bool:
	for other in players:
		if other != p and other.instance == dest and other.sim_id == dest_id:
			return false
	if dest.is_overworld():
		return dest_id == p.id
	if dest == hearth:
		return int(hearth.sim_ids.get(p.id, 0)) == dest_id
	for record: PortalRecord in _portal_records.values():
		if record.instance == dest and int(record.sim_ids.get(p.id, 0)) == dest_id:
			return true
	return false


## Default on_interact: the sim applies the pickup in this tick's step.
func _forward_interact(player_id: int, target_id: int) -> void:
	var p := _find_player(player_id)
	if p != null:
		p.interact_forward = target_id


func _shot_vs_emitters(shot: SimProjectile, local_tick: int) -> void:
	var pos := shot.position_at_time(float(local_tick))
	var r: float = EMITTER_RADIUS + shot.radius_tiles
	var r2: float = r * r
	for e in range(bullets.emitters_x.size()):
		var dx: float = bullets.emitters_x[e] - pos.x
		var dy: float = bullets.emitters_y[e] - pos.y
		if dx * dx + dy * dy <= r2:
			enemy_hits += 1
			return


func _encode_snapshot() -> PackedByteArray:
	return _encode_snapshot_for([])



## Field 3 (ServerMessage.snapshot), length-delimited.
const SNAPSHOT_FIELD_TAG: int = (3 << 3) | 2


## One viewer's full Snapshot message (default: the overworld, no viewer).
## Same bytes the send path builds: the instance's shared body followed by
## this viewer's own fields.
func _encode_snapshot_for(bags: Array, inst: HostInstance = null, owner_id: int = -1) -> PackedByteArray:
	if inst == null:
		inst = instances[0]
	var body := _shared_snapshot_body(inst)
	body.append_array(_viewer_snapshot_body(inst, bags, owner_id))
	body.append_array(_viewer_telegraph_body(inst, owner_id, _telegraph_records(inst)))
	return _wrap_snapshot(body)


## Viewer-independent Snapshot fields of `inst`: tick, players, portals.
## Encoded once per instance per tick.
func _shared_snapshot_body(inst: HostInstance) -> PackedByteArray:
	var s = PB.Snapshot.new()
	s.set_tick(tick)
	var zone := _snapshot_zone_id(inst)
	if zone != "":
		s.set_zone_id(zone)
	if inst.sim.is_town():
		s.set_is_town(true)
	for p in players:
		if p.instance != inst:
			continue
		var stub = s.add_players()
		stub.set_id(p.id)
		stub.set_applied_seq(p.seq)
	for portal in inst.sim.portals():
		_encode_portal(s.add_portals(), portal, inst)
	return s.to_bytes()


## Live floor telegraphs of `inst`, pre-encoded once per instance per tick
## (see HostTelegraphEncoder). Empty for the common case of none.
func _telegraph_records(inst: HostInstance) -> Array:
	return HostTelegraphEncoder.records(inst.sim, tick,
			func(sim_id: int) -> int: return _lobby_id(inst, sim_id))


## The telegraphs one viewer receives (Snapshot.telegraphs): those within the
## interest range of their position, nearest first, capped. Empty for an
## unknown viewer or a viewer that is not in `inst`.
func _viewer_telegraph_body(inst: HostInstance, owner_id: int, records: Array) -> PackedByteArray:
	if records.is_empty() or owner_id < 0:
		return PackedByteArray()
	var viewer := _find_player(owner_id)
	if viewer == null or viewer.instance != inst or viewer.is_unplaced():
		return PackedByteArray()
	return HostTelegraphEncoder.select(records, viewer.x, viewer.y)


## One viewer's own Snapshot fields: their bags, the entrances they may
## still re-enter, their Hearth-gate deadline, and their own position.
## Empty when there are none. Protobuf merges fields that follow the
## shared body (repeated fields append), so the two concatenate.
func _viewer_snapshot_body(inst: HostInstance, bags: Array, owner_id: int, entrances: Variant = null) -> PackedByteArray:
	var reenter: Array[int] = []
	var gate_ready: int = _viewer_gate_ready_tick(inst, owner_id)
	var body: SimPlayerState = _viewer_own_body(inst, owner_id)
	if owner_id >= 0:
		for e in (entrances if entrances != null else _entrance_records(inst)):
			if _may_reenter(e[1], owner_id):
				reenter.append(e[0])
	if bags.is_empty() and reenter.is_empty() and gate_ready == 0 and body == null:
		return PackedByteArray()  # the common case: nothing of their own
	var s = PB.Snapshot.new()
	var any := false
	if body != null:
		var pos = s.new_own_position()
		pos.set_x(body.x)
		pos.set_y(body.y)
		any = true
	if gate_ready > 0:
		s.set_gate_ready_tick(gate_ready)
		any = true
	for bag in bags:
		if not inst.sim.ground_drops().has(bag):
			continue
		var b = s.add_bags()
		b.set_id((bag as GroundDrop).id)
		b.set_x(bag.x)
		b.set_y(bag.y)
		b.set_owner_player_id(owner_id if owner_id >= 0 else bag.item.owner_player_id)
		b.set_t_star(maxi(bag.t_star, 0))
		b.set_spawn_tick(maxi(bag.spawn_tick, 0))
		any = true
	for id in reenter:
		s.add_admitted_portal_ids(id)
		any = true
	return s.to_bytes() if any else PackedByteArray()


## Snapshot zone_id: LocalSim.zone_id() when set (the Hearth is "hearth");
## otherwise "wilds" for the overworld and the packed dungeon id for a
## dungeon instance.
func _snapshot_zone_id(inst: HostInstance) -> String:
	var zone := inst.sim.zone_id()
	if zone != "":
		return zone
	if inst.is_overworld():
		return "wilds"
	if inst.is_dungeon() and inst.dungeon_id != "":
		return inst.dungeon_id
	return zone


## This viewer's own gate deadline tick, or 0 when they may cross again
## or are not a player in `inst`.
func _viewer_gate_ready_tick(inst: HostInstance, owner_id: int) -> int:
	if owner_id < 0:
		return 0
	var viewer := _find_player(owner_id)
	if viewer == null or viewer.instance != inst:
		return 0
	if tick >= viewer.gate_ready_tick:
		return 0
	return viewer.gate_ready_tick


## This viewer's sim body in `inst`, or null when they have none there
## (no viewer, a different instance, or unplaced).
func _viewer_own_body(inst: HostInstance, owner_id: int) -> SimPlayerState:
	if owner_id < 0 or inst == null or inst.sim == null:
		return null
	var viewer := _find_player(owner_id)
	if viewer == null or viewer.instance != inst or viewer.is_unplaced():
		return null
	return inst.sim.get_player(viewer.sim_id)


## [portal id, record] for each entrance in `inst` the host has a record for.
func _entrance_records(inst: HostInstance) -> Array:
	var out: Array = []
	for portal in inst.sim.portals():
		if portal.kind != PortalSnapshot.KIND_ENTER:
			continue
		var record: PortalRecord = _portal_records.get(_portal_key(inst, portal.id))
		if record != null:
			out.append([portal.id, record])
	return out


static func _wrap_snapshot(body: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray([SNAPSHOT_FIELD_TAG])
	out.append_array(PB.PBPacker.pack_varint(body.size()))
	out.append_array(body)
	return out


## Includes only public metadata of worlds reachable from this player's
## current entrance view, plus their current world and prior admissions.
## Seeds, identities and lobby credentials are never included. Capacity and
## admitted count are public to every viewer of a listed world (vision §6.1
## rule 11); only the live player count is left unset for a dungeon the
## viewer was never admitted to.
## Informational only: admission is always decided at the entrance portal
## (_record_refusal), never from this listing.
func _encode_instance_list(viewer: HostPlayer) -> PackedByteArray:
	var msg = PB.ServerMessage.new()
	var listing = msg.new_instance_list()
	for inst in _all_instances():
		var record: PortalRecord = _portal_records.get(inst.portal_key)
		if inst.is_dungeon() and inst != viewer.instance:
			if record == null or (record.source != viewer.instance and not record.admitted.has(viewer.id)):
				continue
		var info = listing.add_instances()
		info.set_instance(inst.index)
		info.set_m100(inst.m100)
		info.set_is_default(inst.is_overworld())
		info.set_base_level(inst.created_from.base_level if inst.created_from != null else 0)
		info.set_closed(_entrance_closed(record) if record != null else false)
		if inst.is_dungeon():
			info.set_dungeon_id(inst.dungeon_id)
		var admitted: bool = inst.is_overworld() or inst.is_hearth() or inst == viewer.instance \
				or (record != null and record.admitted.has(viewer.id))
		if admitted:
			info.set_player_count(_occupants(inst, -1))
		info.set_capacity(record.capacity if record != null else _settings.max_players)
		info.set_admitted_count(_admitted_count(record) if record != null else _occupants(inst, -1))
		if inst.is_hearth():
			info.set_display_name("The Hearth")
		if record != null and record.found:
			info.set_found(true)
	# Found entrances that nobody has entered yet still belong in the open-portal list.
	for value in _portal_records.values():
		var rec: PortalRecord = value
		if not rec.found or rec.instance != null:
			continue
		var portal: PortalSnapshot = rec.source.sim.portal_by_id(rec.portal_id) if rec.source != null and rec.source.sim != null else null
		if portal == null:
			continue
		var found_info = listing.add_instances()
		found_info.set_m100(portal.m100)
		found_info.set_base_level(portal.base_level)
		found_info.set_closed(_entrance_closed(rec))
		found_info.set_dungeon_id(portal.dungeon_id)
		found_info.set_capacity(rec.capacity)
		found_info.set_admitted_count(_admitted_count(rec))
		found_info.set_found(true)
	return msg.to_bytes()


## Historical unique admissions, the same on every door type.
func _admitted_count(record: PortalRecord) -> int:
	return record.admitted.size()


## Closed for new entry, the same for every viewer.
func _entrance_closed(record: PortalRecord) -> bool:
	return record.closed or (not record.persistent \
			and tick >= record.created_tick + _entrance_lifetime_ticks(record))


## An earlier admission this player may still use (see _record_refusal).
## Persistent entrances are left out on purpose: they admit by current
## occupancy (content §2.5), not by earlier admission, and never expire, so
## a past entry grants nothing extra and `closed` alone is accurate.
func _may_reenter(record: PortalRecord, player_id: int) -> bool:
	return not record.closed and not record.persistent and record.admitted.has(player_id)


func _encode_portal(out, portal: PortalSnapshot, inst: HostInstance) -> void:
	out.set_id(portal.id)
	out.set_x(portal.x)
	out.set_y(portal.y)
	out.set_radius(portal.radius)
	match portal.kind:
		PortalSnapshot.KIND_ENTER: out.set_kind(PB.PortalKind.ENTER)
		PortalSnapshot.KIND_EXIT: out.set_kind(PB.PortalKind.EXIT)
		PortalSnapshot.KIND_PLACEHOLDER: out.set_kind(PB.PortalKind.PLACEHOLDER)
	out.set_dungeon_id(portal.dungeon_id)
	out.set_marker_id(portal.marker_id)
	out.set_m100(portal.m100)
	out.set_base_level(portal.base_level)
	out.set_content_level(portal.content_level)
	out.set_persistent(portal.persistent)
	out.set_grants_persistent(portal.grants_persistent)
	if portal.kind == PortalSnapshot.KIND_ENTER:
		var record: PortalRecord = _portal_records.get(_portal_key(inst, portal.id))
		if record == null:
			# An entrance must have host admission policy before advertising it.
			out.set_closed(true)
			out.set_found(portal.found)
			return
		out.set_capacity(record.capacity)
		out.set_admitted_count(_admitted_count(record))
		out.set_closed(_entrance_closed(record))
		out.set_persistent(record.persistent)
		out.set_grants_persistent(record.grants_persistent)
		if not record.persistent:
			out.set_expire_tick(record.created_tick + _entrance_lifetime_ticks(record))
		out.set_found(record.found or portal.found)


## Live bags in every instance, grouped by owner's lobby id:
## owner_id -> Array[GroundDrop].
func _bags_by_owner() -> Dictionary:
	var out := {}
	for inst in _all_instances():
		for bag in inst.sim.ground_drops():
			if bag.item == null or bag.item.state != ItemState.STATE_LIVE:
				continue
			var owner: int = _lobby_id(inst, bag.item.owner_player_id)
			var viewer := _find_player(owner)
			if viewer == null or viewer.instance != inst or viewer.sim_id != bag.item.owner_player_id:
				continue
			if not out.has(owner):
				out[owner] = []
			out[owner].append(bag)
	return out


## Load-test-only projection of a full snapshot (see loadtest_state.proto).
func _encode_full(new_shots: Array[PackedFloat64Array]) -> PackedByteArray:
	var full = LT.FullSnapshot.new()
	full.set_tick(tick)
	for p in players:
		if p.is_unplaced() or p.instance == null:
			continue
		var ps = full.add_players()
		ps.set_id(p.id)
		ps.set_applied_seq(p.seq)
		ps.set_x(p.x)
		ps.set_y(p.y)
		ps.set_aim(p.aim_applied)
		ps.set_hp(p.hp)
	for ev in bullets.last_spawns:
		var sp = full.add_spawns()
		sp.set_emitter_id(int(ev[0]))
		sp.set_pattern_id(HostStandinBulletField.PATTERN_RING)
		sp.set_seed(int(ev[1]))
		sp.set_spawn_tick(int(ev[2]))
		sp.set_x(ev[3])
		sp.set_y(ev[4])
	for ev in new_shots:
		var sh = full.add_shots()
		sh.set_owner(int(ev[0]))
		sh.set_spawn_tick(int(ev[1]))
		sh.set_x(ev[2])
		sh.set_y(ev[3])
		sh.set_angle(ev[4])
	return full.to_bytes()


## Shared Snapshot of the overworld and of every instance with a viewer:
## instance -> [body, wrapped message, entrance records, telegraph records].
## One encode per instance per tick.
func _encode_shared_snapshots() -> Dictionary:
	var out := {}
	var wanted: Array[HostInstance] = [instances[0]]
	for c in _conns:
		if c.player != null and c.player.instance != null and not wanted.has(c.player.instance):
			wanted.append(c.player.instance)
	for inst in wanted:
		var body := _shared_snapshot_body(inst)
		out[inst] = [body, _wrap_snapshot(body), _entrance_records(inst), _telegraph_records(inst)]
	return out


## Sends each viewer their instance's shared Snapshot; a viewer with own
## fields (bags, re-enterable entrances, their gate deadline) gets them
## appended to that body.
func _send(shared: Dictionary) -> int:
	var sent: int = 0
	_tick_viewer_bytes = 0
	_tick_viewer_bytes_max = 0
	var bags := _bags_by_owner()
	for c in _conns:
		if c.player == null or c.ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			continue
		if c.player.is_unplaced() or c.player.instance == null:
			var out := _encode_unplaced_snapshot()
			if c.ws.put_packet(out) == OK:
				sent += 1
				_tick_viewer_bytes += out.size()
				_tick_viewer_bytes_max = maxi(_tick_viewer_bytes_max, out.size())
			c.ws.poll()
			continue
		var inst: HostInstance = c.player.instance
		if not shared.has(inst):
			var b := _shared_snapshot_body(inst)
			shared[inst] = [b, _wrap_snapshot(b), _entrance_records(inst), _telegraph_records(inst)]
		var pair: Array = shared[inst]
		var out: PackedByteArray = pair[1]
		var own := _viewer_snapshot_body(inst, bags.get(c.player.id, []), c.player.id, pair[2])
		own.append_array(_viewer_telegraph_body(inst, c.player.id, pair[3]))
		if not own.is_empty():
			var body: PackedByteArray = pair[0].duplicate()
			body.append_array(own)
			out = _wrap_snapshot(body)
		if c.ws.put_packet(out) == OK:
			sent += 1
			_tick_viewer_bytes += out.size()
			_tick_viewer_bytes_max = maxi(_tick_viewer_bytes_max, out.size())
		c.ws.poll()  # flush now instead of 50 ms later
	return sent


func _players_per_instance() -> Array:
	var out: Array = []
	for inst in instances:
		var n := 0
		for p in players:
			if p.instance == inst:
				n += 1
		out.append(n)
	return out


## Summary of recorded ticks as a Dictionary (JSON-friendly).
func stats() -> Dictionary:
	var wall_s: float = maxf(float(st_last_usec - st_first_usec) / 1e6, 1e-9)
	var nrec: int = st_total.size()
	var avg_bullets: float = 0.0
	var max_bullets: int = 0
	for b in st_bullets:
		avg_bullets += float(b)
		max_bullets = maxi(max_bullets, b)
	if nrec > 0:
		avg_bullets /= float(nrec)
	var expected_ticks: int = int(wall_s * float(SimConstants.TICK_HZ))
	return {
		"recorded_ticks": nrec,
		"recorded_wall_s": snappedf(wall_s, 0.01),
		"achieved_tick_hz": snappedf(float(nrec) / wall_s, 0.01) if nrec > 1 else 0.0,
		"expected_ticks": expected_ticks,
		"peak_players": peak_players,
		"peak_players_per_instance": peak_players_per_instance,
		"portal_rejections": portal_rejections,
		"tick_us": _pct(st_total),
		"net_in_us": _pct(st_net_in),
		"sim_us": _pct(st_sim),
		"encode_us": _pct(st_encode),
		"send_us": _pct(st_send),
		"skipped_ticks": st_skipped_at_end - maxi(st_skipped_at_start, 0),
		"skipped_ticks_total": skipped_ticks,
		"late_ticks_total": late_ticks,
		"bullets_avg": snappedf(avg_bullets, 0.1),
		"bullets_max": max_bullets,
		"snapshot_bytes_avg": snappedf(float(st_snapshot_bytes_sum) / maxf(nrec, 1), 0.1),
		"snapshot_bytes_per_client_s": snappedf(float(st_snapshot_bytes_sum) / wall_s, 1.0),
		"viewer_snapshot_bytes_avg": snappedf(float(st_viewer_bytes_sum) / maxf(st_viewer_packets, 1), 0.1),
		"viewer_snapshot_bytes_max": st_viewer_bytes_max,
		"full_state_bytes_avg": snappedf(float(st_full_bytes_sum) / maxf(nrec, 1), 0.1),
		"full_state_bytes_per_client_s": snappedf(float(st_full_bytes_sum) / wall_s, 1.0),
		"packets_sent": st_packets_sent,
		"inputs_applied": st_inputs,
		"bullet_hits": bullets.hits_total,
		"enemy_hits": enemy_hits,
		"player_deaths": player_deaths,
		"max_players": max_players,
		"refused_connections": refused_connections,
		"dropped_messages": dropped_messages,
		"budget_disconnects": budget_disconnects,
		"handshake_timeouts": handshake_timeouts,
		"suppressed_errors": suppressed_errors,
		"ability_presses": ability_presses,
	}


static func _pct(a: PackedInt64Array) -> Dictionary:
	if a.is_empty():
		return {"p50": 0, "p95": 0, "p99": 0, "max": 0, "mean": 0}
	var s := a.duplicate()
	s.sort()
	var n: int = s.size()
	var sum: int = 0
	for v in s:
		sum += v
	return {
		"p50": s[int(0.50 * (n - 1))],
		"p95": s[int(0.95 * (n - 1))],
		"p99": s[int(0.99 * (n - 1))],
		"max": s[n - 1],
		"mean": sum / n,
	}
