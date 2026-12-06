package protocolv1_test

import (
	"encoding/hex"
	"testing"

	"google.golang.org/protobuf/encoding/protowire"
	"google.golang.org/protobuf/proto"

	protocolv1 "github.com/Karyu42/endless-realm/server/internal/protocol/v1"
)

// Golden encodings shared with client/tests/test_proto_wire.gd. Field
// numbers did not change in the renames, and uint32 -> uint64 widening keeps
// the same varint bytes, so these also match what the pre-rename schema emitted
// for the same values.
const (
	bigID = uint64(1)<<32 + 7 // 4294967303, above uint32

	goldenWelcomeHex = "0801108780808010180c2001300338c801" // version 1, player bigID, 12 Hz, seed 1, instance 3, m100 200
	goldenErrorHex   = "3a0a0804120666756c6c2121"           // ServerMessage{error: ErrorReply{INSTANCE_FULL, "full!!"}}
	goldenSnapHex    = "1a0c080512080887808080101004"       // ServerMessage{snapshot: {tick 5, players [{bigID, 4}]}}
	goldenInputHex   = "120f080915000080bf2801308780808010" // ClientMessage{input: {seq 9, move_x -1, fire, target bigID}}
	goldenAbilityHex = "120408033801"                       // ClientMessage{input: {seq 3, ability_pressed}}
	// ServerMessage{snapshot: {tick 5, players [{2, 4}], bags [{bigID, 1.5, 2.25, owner 2, t_star 1, spawn 40}]}}
	goldenSnapBagsHex = "1a2008051204080210041a16088780808010150000c03f1d00001040200228013028"
)

func roundTrip[T proto.Message](t *testing.T, in T, out T) []byte {
	t.Helper()
	b, err := proto.Marshal(in)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	if err := proto.Unmarshal(b, out); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if !proto.Equal(in, out) {
		t.Fatalf("round trip changed the message:\n in %v\nout %v", in, out)
	}
	return b
}

func TestWelcomeRoundTripRenamedInstanceAndUint64PlayerID(t *testing.T) {
	in := &protocolv1.Welcome{ProtocolVersion: 1, PlayerId: bigID, TickHz: 12, InstanceSeed: 1, Instance: 3, M100: 200}
	b := roundTrip(t, in, &protocolv1.Welcome{})
	if got := hex.EncodeToString(b); got != goldenWelcomeHex {
		t.Fatalf("welcome bytes %s, want %s", got, goldenWelcomeHex)
	}
}

func TestErrorReplyRoundTripKeepsFieldSeven(t *testing.T) {
	in := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_Error{
		Error: &protocolv1.ErrorReply{Code: protocolv1.ErrorCode_INSTANCE_FULL, Reason: "full!!"},
	}}
	out := &protocolv1.ServerMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenErrorHex {
		t.Fatalf("error bytes %s, want %s", got, goldenErrorHex)
	}
	if out.GetError().GetCode() != protocolv1.ErrorCode_INSTANCE_FULL {
		t.Fatalf("code %v", out.GetError().GetCode())
	}
}

func TestSnapshotPlayerIDAboveUint32(t *testing.T) {
	in := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_Snapshot{Snapshot: &protocolv1.Snapshot{
		Tick: 5, Players: []*protocolv1.PlayerStub{{Id: bigID, AppliedSeq: 4}},
	}}}
	out := &protocolv1.ServerMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenSnapHex {
		t.Fatalf("snapshot bytes %s, want %s", got, goldenSnapHex)
	}
	if out.GetSnapshot().GetPlayers()[0].GetId() != bigID {
		t.Fatalf("id %d, want %d", out.GetSnapshot().GetPlayers()[0].GetId(), bigID)
	}
}

func TestInputFrameInteractTargetAboveUint32(t *testing.T) {
	in := &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_Input{Input: &protocolv1.InputFrame{
		Seq: 9, MoveX: -1, FireHeld: true, InteractTargetId: bigID,
	}}}
	out := &protocolv1.ClientMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenInputHex {
		t.Fatalf("input bytes %s, want %s", got, goldenInputHex)
	}
	if out.GetInput().GetInteractTargetId() != bigID {
		t.Fatalf("interact_target_id %d", out.GetInput().GetInteractTargetId())
	}
}

// An old peer that still encodes player_id / id as uint32 produces bytes the
// new uint64 schema decodes to the same value.
func TestUint32EncodedIDsDecodeUnchanged(t *testing.T) {
	var old []byte
	old = protowire.AppendTag(old, 1, protowire.VarintType) // id
	old = protowire.AppendVarint(old, uint64(uint32(0xFFFFFFFF)))
	old = protowire.AppendTag(old, 2, protowire.VarintType) // applied_seq
	old = protowire.AppendVarint(old, 3)
	var p protocolv1.PlayerStub
	if err := proto.Unmarshal(old, &p); err != nil {
		t.Fatal(err)
	}
	if p.GetId() != 0xFFFFFFFF || p.GetAppliedSeq() != 3 {
		t.Fatalf("decoded %v", &p)
	}
	b, _ := proto.Marshal(&protocolv1.PlayerStub{Id: 0xFFFFFFFF, AppliedSeq: 3})
	if hex.EncodeToString(b) != hex.EncodeToString(old) {
		t.Fatalf("uint64 encoding %x differs from uint32 encoding %x", b, old)
	}
}

func TestInputFrameAbilityPressedGolden(t *testing.T) {
	in := &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_Input{Input: &protocolv1.InputFrame{
		Seq: 3, AbilityPressed: true,
	}}}
	out := &protocolv1.ClientMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenAbilityHex {
		t.Fatalf("input bytes %s, want %s", got, goldenAbilityHex)
	}
	if !out.GetInput().GetAbilityPressed() || out.GetInput().GetSeq() != 3 {
		t.Fatalf("ability_pressed not round-tripped: %v", out.GetInput())
	}
	// Unset decodes as false (older clients).
	var old protocolv1.InputFrame
	if err := proto.Unmarshal([]byte{0x08, 0x03}, &old); err != nil || old.GetAbilityPressed() {
		t.Fatalf("unset ability_pressed should decode false (err %v)", err)
	}
}

func TestSnapshotLootBagsGolden(t *testing.T) {
	in := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_Snapshot{Snapshot: &protocolv1.Snapshot{
		Tick:    5,
		Players: []*protocolv1.PlayerStub{{Id: 2, AppliedSeq: 4}},
		Bags: []*protocolv1.LootBag{{
			Id: bigID, X: 1.5, Y: 2.25, OwnerPlayerId: 2, TStar: 1, SpawnTick: 40,
		}},
	}}}
	out := &protocolv1.ServerMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenSnapBagsHex {
		t.Fatalf("snapshot bytes %s, want %s", got, goldenSnapBagsHex)
	}
	bags := out.GetSnapshot().GetBags()
	if len(bags) != 1 || bags[0].GetId() != bigID || bags[0].GetX() != 1.5 || bags[0].GetY() != 2.25 ||
		bags[0].GetOwnerPlayerId() != 2 || bags[0].GetTStar() != 1 ||
		bags[0].GetSpawnTick() != 40 {
		t.Fatalf("bags not round-tripped: %v", bags)
	}
	// A snapshot without bags keeps its old bytes (additive field).
	var old protocolv1.ServerMessage
	raw, _ := hex.DecodeString(goldenSnapHex)
	if err := proto.Unmarshal(raw, &old); err != nil || len(old.GetSnapshot().GetBags()) != 0 {
		t.Fatalf("old snapshot should decode with no bags (err %v)", err)
	}
}

const (
	goldenTierUpHex         = "42080a0269311003182a"       // ClientMessage{tier_up: {item_uid "i1", steps 3, request_id 42}}
	goldenSalvageHex        = "4a060a0269311007"           // ClientMessage{salvage: {item_uid "i1", request_id 7}}
	goldenSellHex           = "52060a0273321008"           // ClientMessage{sell: {item_uid "s2", request_id 8}}
	goldenVendorBuyHex      = "5a0b0a076f666665722d611009" // ClientMessage{vendor_buy: {offer_id "offer-a", request_id 9}}
	goldenLedgerEquippedHex = "4204082a1007"               // ServerMessage{ledger_result: {request_id 42, ITEM_EQUIPPED}}
	goldenLedgerOKHex       = "420408011001"               // ServerMessage{ledger_result: {request_id 1, OK}}
	goldenLedgerHearthHex   = "420408021008"               // ServerMessage{ledger_result: {request_id 2, COMMAND_NOT_ALLOWED}}
)

func TestTierUpRoundTripKeepsFieldEight(t *testing.T) {
	in := &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_TierUp{TierUp: &protocolv1.TierUp{ItemUid: "i1", Steps: 3, RequestId: 42}}}
	out := &protocolv1.ClientMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenTierUpHex {
		t.Fatalf("tier_up bytes %s, want %s", got, goldenTierUpHex)
	}
	if out.GetTierUp().GetItemUid() != "i1" || out.GetTierUp().GetSteps() != 3 || out.GetTierUp().GetRequestId() != 42 {
		t.Fatalf("tier_up %+v", out.GetTierUp())
	}
}

func TestSalvageSellVendorBuyFieldNumbers(t *testing.T) {
	cases := []struct {
		name string
		in   *protocolv1.ClientMessage
		want string
	}{
		{"salvage", &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_Salvage{Salvage: &protocolv1.Salvage{ItemUid: "i1", RequestId: 7}}}, goldenSalvageHex},
		{"sell", &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_Sell{Sell: &protocolv1.Sell{ItemUid: "s2", RequestId: 8}}}, goldenSellHex},
		{"vendor_buy", &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_VendorBuy{VendorBuy: &protocolv1.VendorBuy{OfferId: "offer-a", RequestId: 9}}}, goldenVendorBuyHex},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			out := &protocolv1.ClientMessage{}
			b := roundTrip(t, tc.in, out)
			if got := hex.EncodeToString(b); got != tc.want {
				t.Fatalf("%s bytes %s, want %s", tc.name, got, tc.want)
			}
		})
	}
}

func TestLedgerResultRoundTripKeepsFieldEight(t *testing.T) {
	in := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_LedgerResult{LedgerResult: &protocolv1.LedgerResult{RequestId: 42, Code: protocolv1.LedgerCode_LEDGER_ITEM_EQUIPPED}}}
	out := &protocolv1.ServerMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenLedgerEquippedHex {
		t.Fatalf("ledger_result bytes %s, want %s", got, goldenLedgerEquippedHex)
	}
	if out.GetLedgerResult().GetRequestId() != 42 || out.GetLedgerResult().GetCode() != protocolv1.LedgerCode_LEDGER_ITEM_EQUIPPED {
		t.Fatalf("ledger_result %+v", out.GetLedgerResult())
	}
	ok := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_LedgerResult{LedgerResult: &protocolv1.LedgerResult{RequestId: 1, Code: protocolv1.LedgerCode_LEDGER_OK}}}
	if hex.EncodeToString(roundTrip(t, ok, &protocolv1.ServerMessage{})) != goldenLedgerOKHex {
		t.Fatalf("ok golden")
	}
	denied := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_LedgerResult{LedgerResult: &protocolv1.LedgerResult{RequestId: 2, Code: protocolv1.LedgerCode_LEDGER_COMMAND_NOT_ALLOWED}}}
	if hex.EncodeToString(roundTrip(t, denied, &protocolv1.ServerMessage{})) != goldenLedgerHearthHex {
		t.Fatalf("command_not_allowed golden")
	}
}

const (
	goldenListBoardPortalsHex  = "6200"                                                                                                                   // ClientMessage{list_board_portals: {}}
	goldenOpenBoardPortalHex   = "6a140a10686f6c6c6f776d6572655f7661756c741064"                                                                           // ClientMessage{open_board_portal: {dungeon_id "hollowmere_vault", m100 100}}
	goldenBoardPortalListHex   = "4a390a120a10686f6c6c6f776d6572655f7661756c74122308071210686f6c6c6f776d6572655f7661756c741864200a280a3004380150e0125803" // ServerMessage{board_portal_list: one dungeon choice and one entrance}
	goldenOpenBoardPortalOkHex = "521608071210686f6c6c6f776d6572655f7661756c741864"                                                                       // ServerMessage{open_board_portal_ok: {portal_id 7, dungeon_id "hollowmere_vault", m100 100}}
	// ServerMessage{snapshot: {tick 5, players [{2, 4}], own_position {x 8, y 4}}}
	goldenSnapOwnPositionHex = "1a140805120408021004520a0d000000411500008040"
	// Same listing as goldenBoardPortalListHex, plus m100_min 80 and m100_max 120.
	goldenBoardPortalListRangeHex = "4a3d0a120a10686f6c6c6f776d6572655f7661756c74122308071210686f6c6c6f776d6572655f7661756c741864200a280a3004380150e012580318502078"
)

func TestBoardPortalMessagesRoundTrip(t *testing.T) {
	list := &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_ListBoardPortals{ListBoardPortals: &protocolv1.ListBoardPortals{}}}
	if got := hex.EncodeToString(roundTrip(t, list, &protocolv1.ClientMessage{})); got != goldenListBoardPortalsHex {
		t.Fatalf("list_board_portals bytes %s, want %s", got, goldenListBoardPortalsHex)
	}
	open := &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_OpenBoardPortal{OpenBoardPortal: &protocolv1.OpenBoardPortal{DungeonId: "hollowmere_vault", M100: 100}}}
	outOpen := &protocolv1.ClientMessage{}
	if got := hex.EncodeToString(roundTrip(t, open, outOpen)); got != goldenOpenBoardPortalHex {
		t.Fatalf("open_board_portal bytes %s, want %s", got, goldenOpenBoardPortalHex)
	}
	if outOpen.GetOpenBoardPortal().GetDungeonId() != "hollowmere_vault" || outOpen.GetOpenBoardPortal().GetM100() != 100 {
		t.Fatalf("open_board_portal %+v", outOpen.GetOpenBoardPortal())
	}
	listing := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_BoardPortalList{BoardPortalList: &protocolv1.BoardPortalList{
		Dungeons: []*protocolv1.BoardPortalChoice{{DungeonId: "hollowmere_vault"}},
		Portals: []*protocolv1.BoardPortalEntry{{
			PortalId: 7, DungeonId: "hollowmere_vault", M100: 100,
			BaseLevel: 10, ContentLevel: 10, Capacity: 4, AdmittedCount: 1,
			ExpireTick: 2400, Instance: 3,
		}},
	}}}
	outList := &protocolv1.ServerMessage{}
	if got := hex.EncodeToString(roundTrip(t, listing, outList)); got != goldenBoardPortalListHex {
		t.Fatalf("board_portal_list bytes %s, want %s", got, goldenBoardPortalListHex)
	}
	gotListing := outList.GetBoardPortalList()
	if len(gotListing.GetDungeons()) != 1 || gotListing.GetDungeons()[0].GetDungeonId() != "hollowmere_vault" {
		t.Fatalf("dungeons %+v", gotListing.GetDungeons())
	}
	entry := gotListing.GetPortals()[0]
	if entry.GetPortalId() != 7 || entry.GetDungeonId() != "hollowmere_vault" || entry.GetM100() != 100 ||
		entry.GetBaseLevel() != 10 || entry.GetContentLevel() != 10 || entry.GetCapacity() != 4 ||
		entry.GetAdmittedCount() != 1 || entry.GetFound() || entry.GetExpireTick() != 2400 || entry.GetInstance() != 3 {
		t.Fatalf("entry %+v", entry)
	}
	ok := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_OpenBoardPortalOk{OpenBoardPortalOk: &protocolv1.OpenBoardPortalOk{PortalId: 7, DungeonId: "hollowmere_vault", M100: 100}}}
	outOK := &protocolv1.ServerMessage{}
	if got := hex.EncodeToString(roundTrip(t, ok, outOK)); got != goldenOpenBoardPortalOkHex {
		t.Fatalf("open_board_portal_ok bytes %s, want %s", got, goldenOpenBoardPortalOkHex)
	}
	if outOK.GetOpenBoardPortalOk().GetPortalId() != 7 || outOK.GetOpenBoardPortalOk().GetDungeonId() != "hollowmere_vault" || outOK.GetOpenBoardPortalOk().GetM100() != 100 {
		t.Fatalf("open_board_portal_ok %+v", outOK.GetOpenBoardPortalOk())
	}
	if gotListing.GetM100Min() != 0 || gotListing.GetM100Max() != 0 {
		t.Fatalf("old board_portal_list should leave m100 range unset: %+v", gotListing)
	}
}

func TestBoardPortalListM100RangeRoundTrip(t *testing.T) {
	listing := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_BoardPortalList{BoardPortalList: &protocolv1.BoardPortalList{
		Dungeons: []*protocolv1.BoardPortalChoice{{DungeonId: "hollowmere_vault"}},
		Portals: []*protocolv1.BoardPortalEntry{{
			PortalId: 7, DungeonId: "hollowmere_vault", M100: 100,
			BaseLevel: 10, ContentLevel: 10, Capacity: 4, AdmittedCount: 1,
			ExpireTick: 2400, Instance: 3,
		}},
		M100Min: 80, M100Max: 120,
	}}}
	out := &protocolv1.ServerMessage{}
	if got := hex.EncodeToString(roundTrip(t, listing, out)); got != goldenBoardPortalListRangeHex {
		t.Fatalf("board_portal_list range bytes %s, want %s", got, goldenBoardPortalListRangeHex)
	}
	got := out.GetBoardPortalList()
	if got.GetM100Min() != 80 || got.GetM100Max() != 120 {
		t.Fatalf("m100 range %d-%d", got.GetM100Min(), got.GetM100Max())
	}
}

func TestSnapshotOwnPositionRoundTrip(t *testing.T) {
	in := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_Snapshot{Snapshot: &protocolv1.Snapshot{
		Tick: 5, Players: []*protocolv1.PlayerStub{{Id: 2, AppliedSeq: 4}},
		OwnPosition: &protocolv1.OwnPosition{X: 8, Y: 4},
	}}}
	out := &protocolv1.ServerMessage{}
	if got := hex.EncodeToString(roundTrip(t, in, out)); got != goldenSnapOwnPositionHex {
		t.Fatalf("snapshot own_position bytes %s, want %s", got, goldenSnapOwnPositionHex)
	}
	pos := out.GetSnapshot().GetOwnPosition()
	if pos == nil || pos.GetX() != 8 || pos.GetY() != 4 {
		t.Fatalf("own_position %+v", pos)
	}
	var old protocolv1.ServerMessage
	raw, _ := hex.DecodeString(goldenSnapHex)
	if err := proto.Unmarshal(raw, &old); err != nil {
		t.Fatalf("old snapshot: %v", err)
	}
	if old.GetSnapshot().GetOwnPosition() != nil {
		t.Fatalf("old snapshot should leave own_position unset: %+v", old.GetSnapshot())
	}
}

func TestChangeClassRoundTrip(t *testing.T) {
	in := &protocolv1.ClientMessage{Payload: &protocolv1.ClientMessage_ChangeClass{
		ChangeClass: &protocolv1.ChangeClass{ClassId: "thornguard"},
	}}
	out := &protocolv1.ClientMessage{}
	roundTrip(t, in, out)
	if out.GetChangeClass().GetClassId() != "thornguard" {
		t.Fatalf("class_id %q", out.GetChangeClass().GetClassId())
	}
}

func TestSnapshotZoneTownAndGateReadyRoundTrip(t *testing.T) {
	in := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_Snapshot{Snapshot: &protocolv1.Snapshot{
		Tick: 5, ZoneId: "hearth", IsTown: true, GateReadyTick: 40,
		Players: []*protocolv1.PlayerStub{{Id: 2, AppliedSeq: 4}},
	}}}
	out := &protocolv1.ServerMessage{}
	roundTrip(t, in, out)
	got := out.GetSnapshot()
	if got.GetZoneId() != "hearth" || !got.GetIsTown() || got.GetGateReadyTick() != 40 {
		t.Fatalf("zone fields not round-tripped: %+v", got)
	}
	// An older snapshot without these fields still decodes (additive).
	var old protocolv1.ServerMessage
	raw, _ := hex.DecodeString(goldenSnapHex)
	if err := proto.Unmarshal(raw, &old); err != nil {
		t.Fatalf("old snapshot: %v", err)
	}
	if old.GetSnapshot().GetZoneId() != "" || old.GetSnapshot().GetIsTown() || old.GetSnapshot().GetGateReadyTick() != 0 {
		t.Fatalf("old snapshot should leave new fields unset: %+v", old.GetSnapshot())
	}
}

func TestInstanceInfoDisplayNameRoundTrip(t *testing.T) {
	in := &protocolv1.InstanceInfo{Instance: 2, DisplayName: "The Hearth"}
	out := &protocolv1.InstanceInfo{}
	roundTrip(t, in, out)
	if out.GetDisplayName() != "The Hearth" || out.GetInstance() != 2 {
		t.Fatalf("display_name not round-tripped: %+v", out)
	}
	var old protocolv1.InstanceInfo
	b, _ := proto.Marshal(&protocolv1.InstanceInfo{Instance: 2, M100: 100})
	if err := proto.Unmarshal(b, &old); err != nil || old.GetDisplayName() != "" {
		t.Fatalf("unset display_name should decode empty (err %v, name %q)", err, old.GetDisplayName())
	}
}

// Snapshot.telegraphs (field 9), shared with client/tests/test_proto_wire.gd.
// One golden per kind, then all five in one snapshot (tick 5). Every float is
// exactly representable as float32.
const (
	goldenTelegraphBeamHex   = "0a2708878080801010091a0c726567656e745f7377656570250000c4412d00004441350000003f3864"
	goldenTelegraphEchoHex   = "12310809120b63616e746f725f6563686f18782210000028410000a2410000f041000020422a0c000000000000c03f000010c0"
	goldenTelegraphWallHex   = "1a27084d10091a0c726567656e745f77616c6c732064287830023d00000841450000803f4d00000040"
	goldenTelegraphCellHex   = "222008051064180a2014280330033d0000904045000020414d000030415203000205"
	goldenTelegraphTetherHex = "2a27080610878080801018032064283c35000010413d0000c03f45000020404d000060405500009040"
	goldenSnapTelegraphsHex  = "1adc0108054a290a2708878080801010091a0c726567656e745f7377656570250000c4412d00004441350000003f38644a3312310809120b63616e746f725f6563686f18782210000028410000a2410000f041000020422a0c000000000000c03f000010c04a291a27084d10091a0c726567656e745f77616c6c732064287830023d00000841450000803f4d000000404a22222008051064180a2014280330033d0000904045000020414d0000304152030002054a292a27080610878080801018032064283c35000010413d0000c03f45000020404d000060405500009040"
)

func telegraphBeam() *protocolv1.Telegraph {
	return &protocolv1.Telegraph{Body: &protocolv1.Telegraph_Beam{Beam: &protocolv1.BeamTelegraph{
		Id: bigID, SourceId: 9, PatternId: "regent_sweep", X: 24.5, Y: 12.25, Theta0: 0.5, SpawnTick: 100,
	}}}
}

func telegraphEcho() *protocolv1.Telegraph {
	return &protocolv1.Telegraph{Body: &protocolv1.Telegraph_Echo{Echo: &protocolv1.EchoTelegraph{
		SourceId: 9, PatternId: "cantor_echo", FireTick: 120,
		Origins: []float32{10.5, 20.25, 30, 40}, Angles: []float32{0, 1.5, -2.25},
	}}}
}

func telegraphWall() *protocolv1.Telegraph {
	return &protocolv1.Telegraph{Body: &protocolv1.Telegraph_Wall{Wall: &protocolv1.WallTelegraph{
		EmissionId: 77, SourceId: 9, PatternId: "regent_walls", SpawnTick: 100, EmitTick: 120,
		Side: protocolv1.TelegraphSide_TELEGRAPH_SIDE_WEST, GapC: 8.5, X: 1, Y: 2,
	}}}
}

func telegraphCell() *protocolv1.Telegraph {
	return &protocolv1.Telegraph{Body: &protocolv1.Telegraph_Cell{Cell: &protocolv1.CellTelegraph{
		Id: 5, SpawnTick: 100, TelegraphTicks: 10, DurationTicks: 20, GridCols: 3, GridRows: 3,
		CellSize: 4.5, X: 10, Y: 11, Cells: []uint32{0, 2, 5},
	}}}
}

func telegraphTether() *protocolv1.Telegraph {
	return &protocolv1.Telegraph{Body: &protocolv1.Telegraph_Tether{Tether: &protocolv1.TetherTelegraph{
		Id: 6, AId: bigID, BId: 3, SpawnTick: 100, DurationTicks: 60, MaxLength: 9,
		AX: 1.5, AY: 2.5, BX: 3.5, BY: 4.5,
	}}}
}

func TestTelegraphKindsMatchGoldens(t *testing.T) {
	for _, c := range []struct {
		name string
		in   *protocolv1.Telegraph
		hex  string
	}{
		{"beam", telegraphBeam(), goldenTelegraphBeamHex},
		{"echo", telegraphEcho(), goldenTelegraphEchoHex},
		{"wall", telegraphWall(), goldenTelegraphWallHex},
		{"cell", telegraphCell(), goldenTelegraphCellHex},
		{"tether", telegraphTether(), goldenTelegraphTetherHex},
	} {
		out := &protocolv1.Telegraph{}
		b := roundTrip(t, c.in, out)
		if got := hex.EncodeToString(b); got != c.hex {
			t.Fatalf("%s bytes %s, want %s", c.name, got, c.hex)
		}
	}
}

func TestSnapshotTelegraphsGolden(t *testing.T) {
	in := &protocolv1.ServerMessage{Payload: &protocolv1.ServerMessage_Snapshot{Snapshot: &protocolv1.Snapshot{
		Tick: 5,
		Telegraphs: []*protocolv1.Telegraph{
			telegraphBeam(), telegraphEcho(), telegraphWall(), telegraphCell(), telegraphTether(),
		},
	}}}
	out := &protocolv1.ServerMessage{}
	b := roundTrip(t, in, out)
	if got := hex.EncodeToString(b); got != goldenSnapTelegraphsHex {
		t.Fatalf("snapshot bytes %s, want %s", got, goldenSnapTelegraphsHex)
	}
	list := out.GetSnapshot().GetTelegraphs()
	if len(list) != 5 || list[0].GetBeam().GetId() != bigID || list[1].GetEcho().GetPatternId() != "cantor_echo" ||
		list[2].GetWall().GetSide() != protocolv1.TelegraphSide_TELEGRAPH_SIDE_WEST ||
		len(list[3].GetCell().GetCells()) != 3 || list[4].GetTether().GetAId() != bigID {
		t.Fatalf("telegraphs not round-tripped: %v", list)
	}
	// A snapshot without telegraphs keeps its old bytes (additive field).
	var old protocolv1.ServerMessage
	raw, _ := hex.DecodeString(goldenSnapHex)
	if err := proto.Unmarshal(raw, &old); err != nil || len(old.GetSnapshot().GetTelegraphs()) != 0 {
		t.Fatalf("old snapshot should decode with no telegraphs (err %v)", err)
	}
}

// A body number this build does not know (the held lane kind, or a later one)
// decodes without error and leaves no body set; the telegraph is skipped.
func TestTelegraphUnknownBodyIsSkipped(t *testing.T) {
	var raw []byte
	raw = protowire.AppendTag(raw, 6, protowire.BytesType)
	raw = protowire.AppendBytes(raw, []byte{0x08, 0x01})
	var tg protocolv1.Telegraph
	if err := proto.Unmarshal(raw, &tg); err != nil {
		t.Fatalf("unknown body: %v", err)
	}
	if tg.GetBody() != nil {
		t.Fatalf("unknown body must leave no body, got %v", tg.GetBody())
	}
}
