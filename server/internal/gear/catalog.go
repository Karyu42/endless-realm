package gear

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"sort"
)

// Catalog is the packed SimScaling, GearTiers, loot coefficients, and the
// Gleamwright numbers used by the §6.3 TTK row.
type Catalog struct {
	Scaling         Scaling
	Weapons         map[string]int64 // class_id -> base_damage
	ArmorHPCoef     int64
	ArmorWardCoef   int64
	CharmHPCoef     int64
	CharmWardCoef   int64
	GleamwrightHP   int64
	GleamwrightWard int64
}

// LoadPacked reads data/gear_tiers.json, data/loot.json, data/scaling.json,
// and data/classes.json from repoRoot by explicit path.
func LoadPacked(repoRoot string) (*Catalog, error) {
	c := &Catalog{Weapons: map[string]int64{}}
	if err := loadGearTiers(filepath.Join(repoRoot, "data", "gear_tiers.json"), &c.Scaling); err != nil {
		return nil, err
	}
	if err := loadLoot(filepath.Join(repoRoot, "data", "loot.json"), c); err != nil {
		return nil, err
	}
	if err := loadScaling(filepath.Join(repoRoot, "data", "scaling.json"), &c.Scaling); err != nil {
		return nil, err
	}
	if err := loadClasses(filepath.Join(repoRoot, "data", "classes.json"), c); err != nil {
		return nil, err
	}
	return c, nil
}

func loadGearTiers(path string, s *Scaling) error {
	var doc struct {
		Limits map[string]any `json:"limits"`
		G100   map[string]any `json:"g100"`
		TierUp struct {
			DustCoef  any              `json:"dust_coef"`
			GlintCoef any              `json:"glint_coef"`
			Bands     []map[string]any `json:"bands"`
		} `json:"tier_up"`
		Salvage map[string]any `json:"salvage"`
		Sell    map[string]any `json:"sell"`
		Vendor  map[string]any `json:"vendor"`
	}
	if err := DecodeFile(path, &doc); err != nil {
		return err
	}
	var err error
	if s.EMax, err = Int64(doc.Limits["e_max"]); err != nil {
		return fmt.Errorf("%s limits.e_max: %w", path, err)
	}
	if s.TMax, err = Int64(doc.Limits["t_max"]); err != nil {
		return fmt.Errorf("%s limits.t_max: %w", path, err)
	}
	if s.BatchMax, err = Int64(doc.Limits["tier_up_batch_max"]); err != nil {
		return fmt.Errorf("%s limits.tier_up_batch_max: %w", path, err)
	}
	if s.G100Intercept, err = Int64(doc.G100["intercept"]); err != nil {
		return fmt.Errorf("%s g100.intercept: %w", path, err)
	}
	if s.G100PerTier, err = Int64(doc.G100["per_tier"]); err != nil {
		return fmt.Errorf("%s g100.per_tier: %w", path, err)
	}
	if s.TierUpDustCoef, err = Int64(doc.TierUp.DustCoef); err != nil {
		return fmt.Errorf("%s tier_up.dust_coef: %w", path, err)
	}
	if s.TierUpGlintCoef, err = Int64(doc.TierUp.GlintCoef); err != nil {
		return fmt.Errorf("%s tier_up.glint_coef: %w", path, err)
	}
	for i, raw := range doc.TierUp.Bands {
		b := Band{}
		if id, ok := raw["id"].(string); ok {
			b.ID = id
		}
		if b.FromTier, err = Int64(raw["from_tier"]); err != nil {
			return fmt.Errorf("%s tier_up.bands[%d].from_tier: %w", path, i, err)
		}
		if b.DustPct, err = Int64(raw["dust_pct"]); err != nil {
			return fmt.Errorf("%s tier_up.bands[%d].dust_pct: %w", path, i, err)
		}
		if b.GlintPct, err = Int64(raw["glint_pct"]); err != nil {
			return fmt.Errorf("%s tier_up.bands[%d].glint_pct: %w", path, i, err)
		}
		s.Bands = append(s.Bands, b)
	}
	sortBands(s.Bands)
	if s.SalvageDustCoef, err = Int64(doc.Salvage["dust_coef"]); err != nil {
		return fmt.Errorf("%s salvage.dust_coef: %w", path, err)
	}
	if s.SellGlintCoef, err = Int64(doc.Sell["glint_coef"]); err != nil {
		return fmt.Errorf("%s sell.glint_coef: %w", path, err)
	}
	if s.VendorGlintCoef, err = Int64(doc.Vendor["glint_coef"]); err != nil {
		return fmt.Errorf("%s vendor.glint_coef: %w", path, err)
	}
	return nil
}

func loadLoot(path string, c *Catalog) error {
	var doc struct {
		Armor struct {
			HPCoef   any `json:"hp_coef"`
			WardCoef any `json:"ward_coef"`
		} `json:"armor"`
		CharmLines []map[string]any          `json:"charm_lines"`
		Weapons    map[string]map[string]any `json:"weapons"`
	}
	if err := DecodeFile(path, &doc); err != nil {
		return err
	}
	var err error
	if c.ArmorHPCoef, err = Int64(doc.Armor.HPCoef); err != nil {
		return fmt.Errorf("%s armor.hp_coef: %w", path, err)
	}
	if c.ArmorWardCoef, err = Int64(doc.Armor.WardCoef); err != nil {
		return fmt.Errorf("%s armor.ward_coef: %w", path, err)
	}
	for _, line := range doc.CharmLines {
		id, _ := line["id"].(string)
		switch id {
		case "hp":
			if c.CharmHPCoef, err = Int64(line["coef"]); err != nil {
				return fmt.Errorf("%s charm_lines.hp.coef: %w", path, err)
			}
		case "ward":
			if c.CharmWardCoef, err = Int64(line["coef"]); err != nil {
				return fmt.Errorf("%s charm_lines.ward.coef: %w", path, err)
			}
		}
	}
	for classID, w := range doc.Weapons {
		base, err := Int64(w["base_damage"])
		if err != nil {
			return fmt.Errorf("%s weapons.%s.base_damage: %w", path, classID, err)
		}
		c.Weapons[classID] = base
	}
	return nil
}

func loadScaling(path string, s *Scaling) error {
	var doc struct {
		MIntercept json.Number `json:"m_intercept"`
		MPerLevel  json.Number `json:"m_per_level"`
		GroupHP    struct {
			Kink   any `json:"kink"`
			NMax   any `json:"n_max"`
			Normal struct {
				K any `json:"k"`
				T any `json:"t"`
			} `json:"normal"`
			Boss struct {
				K any `json:"k"`
				T any `json:"t"`
			} `json:"boss"`
		} `json:"group_hp"`
	}
	if err := DecodeFile(path, &doc); err != nil {
		return err
	}
	var err error
	if s.M100Intercept, err = HundredthsRounded(doc.MIntercept); err != nil {
		return fmt.Errorf("%s m_intercept: %w", path, err)
	}
	if s.M100PerLevel, err = HundredthsRounded(doc.MPerLevel); err != nil {
		return fmt.Errorf("%s m_per_level: %w", path, err)
	}
	if s.GroupKink, err = Int64(doc.GroupHP.Kink); err != nil {
		return fmt.Errorf("%s group_hp.kink: %w", path, err)
	}
	if s.GroupNMax, err = Int64(doc.GroupHP.NMax); err != nil {
		return fmt.Errorf("%s group_hp.n_max: %w", path, err)
	}
	if s.GroupNormalK, err = Int64(doc.GroupHP.Normal.K); err != nil {
		return fmt.Errorf("%s group_hp.normal.k: %w", path, err)
	}
	if s.GroupNormalT, err = Int64(doc.GroupHP.Normal.T); err != nil {
		return fmt.Errorf("%s group_hp.normal.t: %w", path, err)
	}
	if s.GroupBossK, err = Int64(doc.GroupHP.Boss.K); err != nil {
		return fmt.Errorf("%s group_hp.boss.k: %w", path, err)
	}
	if s.GroupBossT, err = Int64(doc.GroupHP.Boss.T); err != nil {
		return fmt.Errorf("%s group_hp.boss.t: %w", path, err)
	}
	return nil
}

func loadClasses(path string, c *Catalog) error {
	var doc struct {
		Classes []map[string]any `json:"classes"`
	}
	if err := DecodeFile(path, &doc); err != nil {
		return err
	}
	for _, cl := range doc.Classes {
		id, _ := cl["id"].(string)
		if id != "gleamwright" {
			continue
		}
		var err error
		if c.GleamwrightHP, err = Int64(cl["base_hp"]); err != nil {
			return fmt.Errorf("%s gleamwright.base_hp: %w", path, err)
		}
		if c.GleamwrightWard, err = Int64(cl["base_ward"]); err != nil {
			return fmt.Errorf("%s gleamwright.base_ward: %w", path, err)
		}
		return nil
	}
	return fmt.Errorf("%s: missing gleamwright", path)
}

// sortBands orders bands by from_tier ascending, matching GearTiers.from_json.
// BandForIntoTier walks this order and stops at the first band above into_tier.
func sortBands(bands []Band) {
	sort.SliceStable(bands, func(i, j int) bool {
		return bands[i].FromTier < bands[j].FromTier
	})
}
