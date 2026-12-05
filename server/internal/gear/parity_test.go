package gear

import (
	"path/filepath"
	"runtime"
	"testing"
)

const (
	casesPath         = "fixtures/gear/cases.json"
	goldenPath        = "fixtures/gear/golden.json"
	pinnedCaseCount   = 82
	pinnedGoldenCount = 39
)

func repoRoot(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("runtime.Caller failed")
	}
	return filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", ".."))
}

type casesFile struct {
	Version int            `json:"version"`
	Limits  map[string]any `json:"limits"`
	Cases   []caseRow      `json:"cases"`
}

type caseRow struct {
	ID     string         `json:"id"`
	Fn     string         `json:"fn"`
	In     map[string]any `json:"in"`
	Expect map[string]any `json:"expect"`
}

func loadParity(t *testing.T) (*Catalog, casesFile, map[string]any) {
	t.Helper()
	root := repoRoot(t)
	cat, err := LoadPacked(root)
	if err != nil {
		t.Fatal(err)
	}
	var cases casesFile
	if err := DecodeFile(filepath.Join(root, casesPath), &cases); err != nil {
		t.Fatal(err)
	}
	if cases.Version != 1 {
		t.Fatalf("cases.json version %d, want 1", cases.Version)
	}
	if len(cases.Cases) != pinnedCaseCount {
		t.Fatalf("cases.json has %d cases, pin is %d; update the pin when adding fixtures", len(cases.Cases), pinnedCaseCount)
	}
	eMax, err := Int64(cases.Limits["e_max"])
	if err != nil {
		t.Fatalf("cases.limits.e_max: %v", err)
	}
	tMax, err := Int64(cases.Limits["t_max"])
	if err != nil {
		t.Fatalf("cases.limits.t_max: %v", err)
	}
	batch, err := Int64(cases.Limits["tier_up_batch_max"])
	if err != nil {
		t.Fatalf("cases.limits.tier_up_batch_max: %v", err)
	}
	if eMax != cat.Scaling.EMax || tMax != cat.Scaling.TMax || batch != cat.Scaling.BatchMax {
		t.Fatalf("cases.limits {%d,%d,%d} != packed {%d,%d,%d}",
			eMax, tMax, batch, cat.Scaling.EMax, cat.Scaling.TMax, cat.Scaling.BatchMax)
	}
	var golden map[string]any
	if err := DecodeFile(filepath.Join(root, goldenPath), &golden); err != nil {
		t.Fatal(err)
	}
	if len(golden) != pinnedGoldenCount {
		t.Fatalf("golden.json has %d entries, pin is %d; update the pin when adding fixtures", len(golden), pinnedGoldenCount)
	}
	return cat, cases, golden
}

func TestGearParityCases(t *testing.T) {
	cat, cases, _ := loadParity(t)
	seen := map[string]bool{}
	for _, c := range cases.Cases {
		if c.ID == "" {
			t.Fatal("case missing id")
		}
		if seen[c.ID] {
			t.Fatalf("duplicate case id %s", c.ID)
		}
		seen[c.ID] = true
		got, err := compute(cat, c.Fn, c.In)
		if err != nil {
			t.Fatalf("%s: %v", c.ID, err)
		}
		for key, want := range c.Expect {
			have, ok := got[key]
			if !ok {
				t.Errorf("%s: missing result field %s", c.ID, key)
				continue
			}
			if key == "refused" || key == "text" {
				ws, okW := want.(string)
				hs, okH := have.(string)
				if !okW || !okH || ws != hs {
					t.Errorf("%s.%s = %v, want %v", c.ID, key, have, want)
				}
				continue
			}
			wantN, err := Int64(want)
			if err != nil {
				t.Errorf("%s.%s: parse expect: %v", c.ID, key, err)
				continue
			}
			gotN, okN := have.(int64)
			if !okN {
				t.Errorf("%s.%s: got %T, want int64", c.ID, key, have)
				continue
			}
			if gotN != wantN {
				t.Errorf("%s.%s = %d, want %d", c.ID, key, gotN, wantN)
			}
		}
	}
	if t.Failed() {
		t.Fatalf("gear parity failed; ran %d cases", len(cases.Cases))
	}
	t.Logf("gear parity: %d cases ok", len(cases.Cases))
}

func TestGearParityGolden(t *testing.T) {
	cat, cases, golden := loadParity(t)
	byID := map[string]caseRow{}
	for _, c := range cases.Cases {
		byID[c.ID] = c
	}
	for key, want := range golden {
		row, ok := byID[key]
		if !ok {
			t.Errorf("golden.json %s has no cases.json row", key)
			continue
		}
		got, err := compute(cat, row.Fn, row.In)
		if err != nil {
			t.Errorf("golden %s: %v", key, err)
			continue
		}
		if s, ok := want.(string); ok && containsSlash(s) {
			if got["text"] != s {
				t.Errorf("golden %s text = %v, want %s", key, got["text"], s)
			}
			continue
		}
		wantN, err := Int64(want)
		if err != nil {
			t.Errorf("golden %s: parse: %v", key, err)
			continue
		}
		var gotN int64
		switch {
		case key == "cum.max":
			gotN, _ = got["glint"].(int64)
		case len(key) >= 2 && key[:2] == "w." && row.Fn == "weapon_damage_x2":
			gotN, _ = got["value"].(int64)
		case len(key) >= 4 && key[:4] == "hit.":
			gotN, _ = got["player_hit"].(int64)
		case len(key) >= 4 && key[:4] == "inc.":
			gotN, _ = got["enemy_hit"].(int64)
		default:
			if v, ok := got["value"].(int64); ok {
				gotN = v
			} else {
				gotN, _ = got["glint"].(int64)
			}
		}
		if gotN != wantN {
			t.Errorf("golden %s = %d, want %d", key, gotN, wantN)
		}
	}
	if t.Failed() {
		return
	}
	t.Logf("gear parity goldens: %d ok", len(golden))
}

func TestPackedCoefsMatchCases(t *testing.T) {
	cat, cases, _ := loadParity(t)
	for _, c := range cases.Cases {
		if classID, ok := c.In["class_id"].(string); ok {
			base, err := Int64(c.In["base"])
			if err != nil {
				t.Errorf("%s base: %v", c.ID, err)
				continue
			}
			want, okW := cat.Weapons[classID]
			if !okW {
				t.Errorf("%s unknown class %s", c.ID, classID)
				continue
			}
			if base != want {
				t.Errorf("%s base = %d, packed %d", c.ID, base, want)
			}
		}
		stat, ok := c.In["stat"].(string)
		if !ok {
			continue
		}
		coef, err := Int64(c.In["coef"])
		if err != nil {
			t.Errorf("%s coef: %v", c.ID, err)
			continue
		}
		var packed int64
		switch stat {
		case "armor_hp":
			packed = cat.ArmorHPCoef
		case "armor_ward":
			packed = cat.ArmorWardCoef
		case "charm_hp":
			packed = cat.CharmHPCoef
		case "charm_ward":
			packed = cat.CharmWardCoef
		default:
			t.Errorf("%s: unknown stat %s", c.ID, stat)
			continue
		}
		if coef != packed {
			t.Errorf("%s coef = %d, packed %d", c.ID, coef, packed)
		}
	}
}

func TestUnknownFnFails(t *testing.T) {
	cat, _, _ := loadParity(t)
	_, err := compute(cat, "not_a_fn", map[string]any{})
	if err == nil {
		t.Fatal("unknown fn must fail")
	}
}

func TestVersionMustBe1(t *testing.T) {
	if err := requireVersion(2); err == nil {
		t.Fatal("version 2 must fail")
	}
	if err := requireVersion(1); err != nil {
		t.Fatal(err)
	}
}

func requireVersion(v int) error {
	if v != 1 {
		return errBadVersion(v)
	}
	return nil
}

func containsSlash(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] == '/' {
			return true
		}
	}
	return false
}

func compute(cat *Catalog, fn string, in map[string]any) (map[string]any, error) {
	s := &cat.Scaling
	switch fn {
	case "g100":
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.G100(tier)}, nil
	case "scaled_stat":
		coef, err := Int64(in["coef"])
		if err != nil {
			return nil, err
		}
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.ScaledStat(coef, tier)}, nil
	case "weapon_damage_hundredths":
		base, err := Int64(in["base"])
		if err != nil {
			return nil, err
		}
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		h := s.WeaponDamageHundredths(base, tier)
		return map[string]any{"hundredths": h, "value": h / 100}, nil
	case "weapon_damage_x2":
		base, err := Int64(in["base"])
		if err != nil {
			return nil, err
		}
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.WeaponDamageX2(base, tier)}, nil
	case "t_star":
		e, err := Int64(in["content_level"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.TStar(e)}, nil
	case "t_eff":
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		e, err := Int64(in["content_level"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.TEff(tier, e)}, nil
	case "div_half_up":
		numer, err := Int64(in["numer"])
		if err != nil {
			return nil, err
		}
		denom, err := Int64(in["denom"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": DivHalfUp(numer, denom)}, nil
	case "salvage":
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.HalfUpCoef(s.SalvageDustCoef, tier)}, nil
	case "sell":
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.HalfUpCoef(s.SellGlintCoef, tier)}, nil
	case "vendor":
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		return map[string]any{"value": s.HalfUpCoef(s.VendorGlintCoef, tier)}, nil
	case "tierup_step":
		into, err := Int64(in["into_tier"])
		if err != nil {
			return nil, err
		}
		dust, glint, text := s.TierUpStep(into)
		return map[string]any{"dust": dust, "glint": glint, "text": text, "refused": ""}, nil
	case "tierup_sum":
		from, err := Int64(in["from_tier"])
		if err != nil {
			return nil, err
		}
		steps, err := Int64(in["steps"])
		if err != nil {
			return nil, err
		}
		dust, glint, text, refused := s.TierUpRange(from, steps, false)
		return map[string]any{"dust": dust, "glint": glint, "text": text, "refused": refused}, nil
	case "tierup_batch":
		from, err := Int64(in["from_tier"])
		if err != nil {
			return nil, err
		}
		steps, err := Int64(in["steps"])
		if err != nil {
			return nil, err
		}
		dust, glint, text, refused := s.TierUpRange(from, steps, true)
		return map[string]any{"dust": dust, "glint": glint, "text": text, "refused": refused}, nil
	case "ttk_row":
		tier, err := Int64(in["tier"])
		if err != nil {
			return nil, err
		}
		row := cat.TTKRow(tier)
		return map[string]any{
			"player_hit":    row.PlayerHit,
			"enemy_hit":     row.EnemyHit,
			"content_level": row.ContentLevel,
		}, nil
	default:
		return nil, errUnknownFn(fn)
	}
}
