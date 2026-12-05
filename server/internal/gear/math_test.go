package gear

import "testing"

func TestMatchingESaturates(t *testing.T) {
	if got := MatchingE(0); got != 1 {
		t.Errorf("MatchingE(0) = %d, want 1", got)
	}
	if got := MatchingE(-7); got != 1 {
		t.Errorf("MatchingE(-7) = %d, want 1", got)
	}
	if got := MatchingE(1); got != 5 {
		t.Errorf("MatchingE(1) = %d, want 5", got)
	}
	if got := MatchingE(1000); got != 5000 {
		t.Errorf("MatchingE(1000) = %d, want 5000", got)
	}

	// Largest tier whose 5×T product still fits in int64.
	fit := Int64Max / 5
	if got := MatchingE(fit); got != 5*fit {
		t.Errorf("MatchingE(%d) = %d, want %d", fit, got, 5*fit)
	}
	// One step past that, and MaxInt itself, must saturate instead of wrapping.
	if got := MatchingE(fit + 1); got != Int64Max {
		t.Errorf("MatchingE(%d) = %d, want Int64Max", fit+1, got)
	}
	if got := MatchingE(Int64Max); got != Int64Max {
		t.Errorf("MatchingE(Int64Max) = %d, want Int64Max", got)
	}
}

func TestBandForIntoTierUnsortedPack(t *testing.T) {
	s := &Scaling{Bands: []Band{
		{ID: "deep", FromTier: 40, DustPct: 110, GlintPct: 110},
		{ID: "foundation", FromTier: 0, DustPct: 100, GlintPct: 100},
		{ID: "climb", FromTier: 15, DustPct: 105, GlintPct: 105},
	}}
	// Without a sort, BandForIntoTier would stop at "deep" and miss climb
	// and foundation. sortBands is what loadGearTiers runs on the pack.
	sortBands(s.Bands)

	cases := []struct {
		into int64
		id   string
		ok   bool
	}{
		{into: -1, ok: false},
		{into: 0, id: "foundation", ok: true},
		{into: 14, id: "foundation", ok: true},
		{into: 15, id: "climb", ok: true},
		{into: 39, id: "climb", ok: true},
		{into: 40, id: "deep", ok: true},
		{into: 1000, id: "deep", ok: true},
	}
	for _, c := range cases {
		b, ok := s.BandForIntoTier(c.into)
		if ok != c.ok || (ok && b.ID != c.id) {
			t.Errorf("BandForIntoTier(%d) = (%s, %v), want (%s, %v)", c.into, b.ID, ok, c.id, c.ok)
		}
	}
}

func TestPackedBandsAreSorted(t *testing.T) {
	cat, err := LoadPacked(repoRoot(t))
	if err != nil {
		t.Fatal(err)
	}
	bands := cat.Scaling.Bands
	if len(bands) == 0 {
		t.Fatal("packed gear_tiers has no bands")
	}
	for i := 1; i < len(bands); i++ {
		if bands[i].FromTier < bands[i-1].FromTier {
			t.Fatalf("packed bands not sorted at %d: %s from_tier %d after %s from_tier %d",
				i, bands[i].ID, bands[i].FromTier, bands[i-1].ID, bands[i-1].FromTier)
		}
	}
}
