extends GutTest
## GDScript codec vs the Go golden bytes in
## server/internal/protocol/v1/wire_compat_test.go: renamed messages/fields
## and uint64 ids above 2^32.

const PB := preload("res://src/net/proto/protocol_v1_pb.gd")

const BIG_ID: int = (1 << 32) + 7
const GOLDEN_WELCOME := "0801108780808010180c2001300338c801"
const GOLDEN_ERROR := "3a0a0804120666756c6c2121"
const GOLDEN_SNAP := "1a0c080512080887808080101004"
const GOLDEN_INPUT := "120f080915000080bf2801308780808010"
const GOLDEN_SNAP_BAGS := "1a2008051204080210041a16088780808010150000c03f1d00001040200228013028"


func test_welcome_instance_and_uint64_player_id_match_go() -> void:
	var w = PB.Welcome.new()
	w.set_protocol_version(1)
	w.set_player_id(BIG_ID)
	w.set_tick_hz(12)
	w.set_instance_seed(1)
	w.set_instance(3)
	w.set_m100(200)
	assert_eq(w.to_bytes().hex_encode(), GOLDEN_WELCOME, "encodes like Go")
	var d = PB.Welcome.new()
	assert_eq(d.from_bytes(GOLDEN_WELCOME.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_eq(d.get_player_id(), BIG_ID)
	assert_eq(d.get_instance(), 3)
	assert_eq(d.get_m100(), 200)


func test_error_reply_round_trip_matches_go() -> void:
	var m = PB.ServerMessage.new()
	var e = m.new_error()
	e.set_code(PB.ErrorCode.INSTANCE_FULL)
	e.set_reason("full!!")
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_ERROR, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_ERROR.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.has_error())
	assert_true(d.get_error() is PB.ErrorReply, "message is ErrorReply")
	assert_eq(d.get_error().get_code(), PB.ErrorCode.INSTANCE_FULL)
	assert_eq(d.get_error().get_reason(), "full!!")


func test_snapshot_player_id_above_uint32_matches_go() -> void:
	var m = PB.ServerMessage.new()
	var s = m.new_snapshot()
	s.set_tick(5)
	var p = s.add_players()
	p.set_id(BIG_ID)
	p.set_applied_seq(4)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_SNAP, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_SNAP.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_eq(d.get_snapshot().get_players()[0].get_id(), BIG_ID)


func test_input_interact_target_above_uint32_matches_go() -> void:
	var m = PB.ClientMessage.new()
	var f = m.new_input()
	f.set_seq(9)
	f.set_move_x(-1.0)
	f.set_fire_held(true)
	f.set_interact_target_id(BIG_ID)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_INPUT, "encodes like Go")
	var d = PB.ClientMessage.new()
	assert_eq(d.from_bytes(GOLDEN_INPUT.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_eq(d.get_input().get_interact_target_id(), BIG_ID)
	assert_eq(d.get_input().get_seq(), 9)


func test_unset_interact_target_decodes_as_zero() -> void:
	var m = PB.ClientMessage.new()
	m.new_input().set_seq(1)
	var d = PB.ClientMessage.new()
	assert_eq(d.from_bytes(m.to_bytes()), PB.PB_ERR.NO_ERRORS)
	assert_eq(d.get_input().get_interact_target_id(), 0)


func test_snapshot_loot_bags_match_go() -> void:
	var m = PB.ServerMessage.new()
	var s = m.new_snapshot()
	s.set_tick(5)
	var p = s.add_players()
	p.set_id(2)
	p.set_applied_seq(4)
	var b = s.add_bags()
	b.set_id(BIG_ID)
	b.set_x(1.5)
	b.set_y(2.25)
	b.set_owner_player_id(2)
	b.set_t_star(1)
	b.set_spawn_tick(40)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_SNAP_BAGS, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_SNAP_BAGS.hex_decode()), PB.PB_ERR.NO_ERRORS)
	var bags = d.get_snapshot().get_bags()
	assert_eq(bags.size(), 1)
	assert_eq(bags[0].get_id(), BIG_ID)
	assert_almost_eq(bags[0].get_x(), 1.5, 1e-6)
	assert_almost_eq(bags[0].get_y(), 2.25, 1e-6)
	assert_eq(bags[0].get_owner_player_id(), 2)
	assert_eq(bags[0].get_t_star(), 1)
	assert_eq(bags[0].get_spawn_tick(), 40)
	# Old snapshot bytes decode with no bags.
	var o = PB.ServerMessage.new()
	assert_eq(o.from_bytes(GOLDEN_SNAP.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_eq(o.get_snapshot().get_bags().size(), 0)


const GOLDEN_TIER_UP := "42080a0269311003182a"
const GOLDEN_SALVAGE := "4a060a0269311007"
const GOLDEN_SELL := "52060a0273321008"
const GOLDEN_VENDOR_BUY := "5a0b0a076f666665722d611009"
const GOLDEN_LEDGER_EQUIPPED := "4204082a1007"
const GOLDEN_LEDGER_OK := "420408011001"
const GOLDEN_LEDGER_NOT_HEARTH := "420408021008"


func test_tier_up_round_trip_matches_go() -> void:
	var m = PB.ClientMessage.new()
	var t = m.new_tier_up()
	t.set_item_uid("i1")
	t.set_steps(3)
	t.set_request_id(42)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_TIER_UP, "encodes like Go")
	var d = PB.ClientMessage.new()
	assert_eq(d.from_bytes(GOLDEN_TIER_UP.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.has_tier_up())
	assert_eq(d.get_tier_up().get_item_uid(), "i1")
	assert_eq(d.get_tier_up().get_steps(), 3)
	assert_eq(d.get_tier_up().get_request_id(), 42)


func test_salvage_sell_and_vendor_buy_field_numbers_match_go() -> void:
	var salvage = PB.ClientMessage.new()
	var sv = salvage.new_salvage()
	sv.set_item_uid("i1")
	sv.set_request_id(7)
	assert_eq(salvage.to_bytes().hex_encode(), GOLDEN_SALVAGE)
	var sell = PB.ClientMessage.new()
	var se = sell.new_sell()
	se.set_item_uid("s2")
	se.set_request_id(8)
	assert_eq(sell.to_bytes().hex_encode(), GOLDEN_SELL)
	var buy = PB.ClientMessage.new()
	var vb = buy.new_vendor_buy()
	vb.set_offer_id("offer-a")
	vb.set_request_id(9)
	assert_eq(buy.to_bytes().hex_encode(), GOLDEN_VENDOR_BUY)


func test_ledger_result_round_trip_matches_go() -> void:
	var m = PB.ServerMessage.new()
	var r = m.new_ledger_result()
	r.set_request_id(42)
	r.set_code(PB.LedgerCode.LEDGER_ITEM_EQUIPPED)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_LEDGER_EQUIPPED, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_LEDGER_EQUIPPED.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.has_ledger_result())
	assert_eq(d.get_ledger_result().get_request_id(), 42)
	assert_eq(d.get_ledger_result().get_code(), PB.LedgerCode.LEDGER_ITEM_EQUIPPED)
	var ok = PB.ServerMessage.new()
	ok.new_ledger_result().set_request_id(1)
	ok.get_ledger_result().set_code(PB.LedgerCode.LEDGER_OK)
	assert_eq(ok.to_bytes().hex_encode(), GOLDEN_LEDGER_OK)
	var denied = PB.ServerMessage.new()
	denied.new_ledger_result().set_request_id(2)
	denied.get_ledger_result().set_code(PB.LedgerCode.LEDGER_COMMAND_NOT_ALLOWED)
	assert_eq(denied.to_bytes().hex_encode(), GOLDEN_LEDGER_NOT_HEARTH)

const GOLDEN_LIST_BOARD_PORTALS := "6200"
const GOLDEN_OPEN_BOARD_PORTAL := "6a140a10686f6c6c6f776d6572655f7661756c741064"
const GOLDEN_BOARD_PORTAL_LIST := "4a390a120a10686f6c6c6f776d6572655f7661756c74122308071210686f6c6c6f776d6572655f7661756c741864200a280a3004380150e0125803"
const GOLDEN_OPEN_BOARD_PORTAL_OK := "521608071210686f6c6c6f776d6572655f7661756c741864"


func test_list_board_portals_round_trip_matches_go() -> void:
	var m = PB.ClientMessage.new()
	m.new_list_board_portals()
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_LIST_BOARD_PORTALS, "encodes like Go")
	var d = PB.ClientMessage.new()
	assert_eq(d.from_bytes(GOLDEN_LIST_BOARD_PORTALS.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.has_list_board_portals())


func test_open_board_portal_round_trip_matches_go() -> void:
	var m = PB.ClientMessage.new()
	var req = m.new_open_board_portal()
	req.set_dungeon_id("hollowmere_vault")
	req.set_m100(100)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_OPEN_BOARD_PORTAL, "encodes like Go")
	var d = PB.ClientMessage.new()
	assert_eq(d.from_bytes(GOLDEN_OPEN_BOARD_PORTAL.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.has_open_board_portal())
	assert_eq(d.get_open_board_portal().get_dungeon_id(), "hollowmere_vault")
	assert_eq(d.get_open_board_portal().get_m100(), 100)


func test_board_portal_list_round_trip_matches_go() -> void:
	var m = PB.ServerMessage.new()
	var listing = m.new_board_portal_list()
	listing.add_dungeons().set_dungeon_id("hollowmere_vault")
	var entry = listing.add_portals()
	entry.set_portal_id(7)
	entry.set_dungeon_id("hollowmere_vault")
	entry.set_m100(100)
	entry.set_base_level(10)
	entry.set_content_level(10)
	entry.set_capacity(4)
	entry.set_admitted_count(1)
	entry.set_expire_tick(2400)
	entry.set_instance(3)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_BOARD_PORTAL_LIST, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_BOARD_PORTAL_LIST.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.has_board_portal_list())
	var got = d.get_board_portal_list()
	assert_eq(got.get_dungeons()[0].get_dungeon_id(), "hollowmere_vault")
	var e = got.get_portals()[0]
	assert_eq(e.get_portal_id(), 7)
	assert_eq(e.get_dungeon_id(), "hollowmere_vault")
	assert_eq(e.get_m100(), 100)
	assert_eq(e.get_base_level(), 10)
	assert_eq(e.get_content_level(), 10)
	assert_eq(e.get_capacity(), 4)
	assert_eq(e.get_admitted_count(), 1)
	assert_false(e.get_found())
	assert_eq(e.get_expire_tick(), 2400)
	assert_eq(e.get_instance(), 3)
	assert_eq(got.get_m100_min(), 0, "old listing leaves the range unset")
	assert_eq(got.get_m100_max(), 0)


func test_open_board_portal_ok_round_trip_matches_go() -> void:
	var m = PB.ServerMessage.new()
	var ok = m.new_open_board_portal_ok()
	ok.set_portal_id(7)
	ok.set_dungeon_id("hollowmere_vault")
	ok.set_m100(100)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_OPEN_BOARD_PORTAL_OK, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_OPEN_BOARD_PORTAL_OK.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.has_open_board_portal_ok())
	assert_eq(d.get_open_board_portal_ok().get_portal_id(), 7)
	assert_eq(d.get_open_board_portal_ok().get_dungeon_id(), "hollowmere_vault")
	assert_eq(d.get_open_board_portal_ok().get_m100(), 100)

const GOLDEN_SNAP_OWN_POSITION := "1a140805120408021004520a0d000000411500008040"
const GOLDEN_BOARD_PORTAL_LIST_RANGE := "4a3d0a120a10686f6c6c6f776d6572655f7661756c74122308071210686f6c6c6f776d6572655f7661756c741864200a280a3004380150e012580318502078"


func test_snapshot_own_position_round_trip_matches_go() -> void:
	var m = PB.ServerMessage.new()
	var s = m.new_snapshot()
	s.set_tick(5)
	var p = s.add_players()
	p.set_id(2)
	p.set_applied_seq(4)
	var pos = s.new_own_position()
	pos.set_x(8.0)
	pos.set_y(4.0)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_SNAP_OWN_POSITION, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_SNAP_OWN_POSITION.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_true(d.get_snapshot().has_own_position())
	assert_almost_eq(d.get_snapshot().get_own_position().get_x(), 8.0, 1e-6)
	assert_almost_eq(d.get_snapshot().get_own_position().get_y(), 4.0, 1e-6)
	var o = PB.ServerMessage.new()
	assert_eq(o.from_bytes(GOLDEN_SNAP.hex_decode()), PB.PB_ERR.NO_ERRORS)
	assert_false(o.get_snapshot().has_own_position(), "old snapshot leaves own_position unset")


func test_board_portal_list_m100_range_round_trip_matches_go() -> void:
	var m = PB.ServerMessage.new()
	var listing = m.new_board_portal_list()
	listing.add_dungeons().set_dungeon_id("hollowmere_vault")
	var entry = listing.add_portals()
	entry.set_portal_id(7)
	entry.set_dungeon_id("hollowmere_vault")
	entry.set_m100(100)
	entry.set_base_level(10)
	entry.set_content_level(10)
	entry.set_capacity(4)
	entry.set_admitted_count(1)
	entry.set_expire_tick(2400)
	entry.set_instance(3)
	listing.set_m100_min(80)
	listing.set_m100_max(120)
	assert_eq(m.to_bytes().hex_encode(), GOLDEN_BOARD_PORTAL_LIST_RANGE, "encodes like Go")
	var d = PB.ServerMessage.new()
	assert_eq(d.from_bytes(GOLDEN_BOARD_PORTAL_LIST_RANGE.hex_decode()), PB.PB_ERR.NO_ERRORS)
	var got = d.get_board_portal_list()
	assert_eq(got.get_m100_min(), 80)
	assert_eq(got.get_m100_max(), 120)
