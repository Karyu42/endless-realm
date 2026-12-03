// Package gear is the overflow-safe int64 server-side reference for the
// packed SimScaling and GearTiers gear math (gear-tiers.md).
package gear

import "strconv"

const (
	Int64Max      int64 = 1<<63 - 1
	Int64Min      int64 = -1 << 63
	TEffAboveStar int64 = 3
)

// SatMul is the product of two non-negative ints, clamped at Int64Max.
// Negatives yield 0, matching GearTiers.sat_mul.
func SatMul(a, b int64) int64 {
	if a <= 0 || b <= 0 {
		return 0
	}
	if a > Int64Max/b {
		return Int64Max
	}
	return a * b
}

// SatAdd is the sum of two non-negative ints, clamped at Int64Max.
// Negatives are treated as 0, matching GearTiers.sat_add.
func SatAdd(a, b int64) int64 {
	if a < 0 {
		a = 0
	}
	if b < 0 {
		b = 0
	}
	if a > Int64Max-b {
		return Int64Max
	}
	return a + b
}

// DivHalfUp is remainder-based half-away-from-zero division for denom > 0
// (gear-tiers.md §5 / SimScaling.div_half_up). A non-positive denom returns 0.
func DivHalfUp(numer, denom int64) int64 {
	if denom <= 0 {
		return 0
	}
	if numer < 0 {
		if numer < -Int64Max {
			// |INT64_MIN| = INT64_MAX + 1, which does not fit in int64.
			q := Int64Max / denom
			r := Int64Max % denom
			r++
			if r == denom {
				if q >= Int64Max {
					return Int64Min
				}
				q++
				r = 0
			}
			if r >= denom-r {
				if q >= Int64Max {
					return Int64Min
				}
				q++
			}
			return -q
		}
		return -DivHalfUp(-numer, denom)
	}
	q := numer / denom
	r := numer % denom
	if r >= denom-r && q < Int64Max {
		q++
	}
	return q
}

// Scaling holds packed SimScaling / GearTiers coefficients and limits.
type Scaling struct {
	EMax            int64
	TMax            int64
	BatchMax        int64
	G100Intercept   int64
	G100PerTier     int64
	SalvageDustCoef int64
	SellGlintCoef   int64
	VendorGlintCoef int64
	TierUpDustCoef  int64
	TierUpGlintCoef int64
	Bands           []Band
	M100Intercept   int64
	M100PerLevel    int64
	GroupNMax       int64
	GroupKink       int64
	GroupNormalK    int64
	GroupNormalT    int64
	GroupBossK      int64
	GroupBossT      int64
	TypeMultNormal  int64
	TypeMultElite   int64
	TypeMultBoss    int64
}

// Band is one packed tier-up cost band.
type Band struct {
	ID       string
	FromTier int64
	DustPct  int64
	GlintPct int64
}

func (s *Scaling) CapLevel(level int64) int64 {
	if s.EMax > 0 && level > s.EMax {
		return s.EMax
	}
	return level
}

func (s *Scaling) CapTier(tier int64) int64 {
	if s.TMax > 0 && tier > s.TMax {
		return s.TMax
	}
	return tier
}

// G100 is intercept + per_tier × T with T in [0, t_max].
func (s *Scaling) G100(tier int64) int64 {
	t := s.CapTier(tier)
	if t < 0 {
		t = 0
	}
	return SatAdd(s.G100Intercept, SatMul(s.G100PerTier, t))
}

func (s *Scaling) TStar(contentLevel int64) int64 {
	e := s.CapLevel(contentLevel)
	if e <= 0 {
		return 0
	}
	return s.CapTier(e / 5)
}

// TEff is min(T, T*(E) + 3) with T in [0, t_max] and E capped at e_max.
func (s *Scaling) TEff(tier, contentLevel int64) int64 {
	t := s.CapTier(tier)
	if t < 0 {
		t = 0
	}
	cap := s.TStar(contentLevel) + TEffAboveStar
	if t < cap {
		return t
	}
	return cap
}

func (s *Scaling) ScaledStat(coef, tier int64) int64 {
	return DivHalfUp(SatMul(coef, s.G100(tier)), 100)
}

func (s *Scaling) WeaponDamageHundredths(base, tier int64) int64 {
	return SatMul(base, s.G100(tier))
}

// WeaponDamageX2 is twice the projectile damage, computed as prod/50 so
// 2 × (base × g100) is never formed.
func (s *Scaling) WeaponDamageX2(base, tier int64) int64 {
	return SatMul(base, s.G100(tier)) / 50
}

func (s *Scaling) HalfUpCoef(coef, tier int64) int64 {
	if coef < 0 {
		coef = 0
	}
	return DivHalfUp(SatMul(coef, s.G100(tier)), 100)
}

func (s *Scaling) BandForIntoTier(intoTier int64) (Band, bool) {
	var found Band
	ok := false
	for _, b := range s.Bands {
		if b.FromTier <= intoTier {
			found = b
			ok = true
			continue
		}
		break
	}
	return found, ok
}

// StepCost is (coef × g100 × pct + 5000) div 10000 for a step into intoTier.
func (s *Scaling) StepCost(intoTier, coef int64, dust bool) int64 {
	if intoTier < 1 {
		return 0
	}
	if coef < 0 {
		coef = 0
	}
	var pct int64
	if b, ok := s.BandForIntoTier(intoTier); ok {
		if dust {
			pct = b.DustPct
		} else {
			pct = b.GlintPct
		}
	}
	if pct < 0 {
		pct = 0
	}
	g := s.G100(intoTier)
	prod := SatMul(SatMul(coef, g), pct)
	if prod > Int64Max-5000 {
		return prod / 10000
	}
	return (prod + 5000) / 10000
}

func (s *Scaling) TierUpStep(intoTier int64) (dust, glint int64, text string) {
	dust = s.StepCost(intoTier, s.TierUpDustCoef, true)
	glint = s.StepCost(intoTier, s.TierUpGlintCoef, false)
	return dust, glint, formatCost(dust, glint)
}

// TierUpRange sums per-step costs from fromTier+1 through fromTier+steps.
// When enforceBatch is true, steps must be in [1, BatchMax] or the result
// is refused as INVALID_STEPS. A step that would pass TMax is TIER_MAX,
// with dust and glint left at 0.
func (s *Scaling) TierUpRange(fromTier, steps int64, enforceBatch bool) (dust, glint int64, text, refused string) {
	text = "0/0"
	if enforceBatch && (steps < 1 || steps > s.BatchMax) {
		return 0, 0, text, "INVALID_STEPS"
	}
	if steps < 1 {
		return 0, 0, text, "INVALID_STEPS"
	}
	if fromTier > s.TMax || addExceeds(fromTier, steps, s.TMax) {
		return 0, 0, text, "TIER_MAX"
	}
	t := fromTier + 1
	ending := fromTier + steps
	for t <= ending {
		dust = SatAdd(dust, s.StepCost(t, s.TierUpDustCoef, true))
		glint = SatAdd(glint, s.StepCost(t, s.TierUpGlintCoef, false))
		t++
	}
	return dust, glint, formatCost(dust, glint), ""
}

// addExceeds reports whether a+b > limit without forming a overflowing sum.
func addExceeds(a, b, limit int64) bool {
	if b >= 0 {
		return a > limit-b
	}
	// b is negative: a+b > limit iff a > limit and the add does not underflow
	// past limit. Not used by packed cases (steps are non-negative).
	if a < 0 && b < Int64Min-a {
		return false
	}
	return a+b > limit
}

func formatCost(dust, glint int64) string {
	return strconv.FormatInt(dust, 10) + "/" + strconv.FormatInt(glint, 10)
}

func (s *Scaling) M100OfLevel(contentLevel int64) int64 {
	e := s.CapLevel(contentLevel)
	steps := e - 1
	if steps >= 0 {
		return SatAdd(s.M100Intercept, SatMul(s.M100PerLevel, steps))
	}
	drop := SatMul(s.M100PerLevel, -steps)
	return s.M100Intercept - drop
}

func (s *Scaling) S100(n int64, kind string) int64 {
	capN := s.GroupNMax
	if capN <= 0 {
		capN = 1
	}
	count := n
	if count < 1 {
		count = 1
	}
	if count > capN {
		count = capN
	}
	k := s.GroupNormalK
	tCoef := s.GroupNormalT
	if kind == "boss" {
		k = s.GroupBossK
		tCoef = s.GroupBossT
	}
	kink := s.GroupKink
	if kink <= 0 {
		kink = 8
	}
	if count <= kink {
		return 100 + k*(count-1)
	}
	return 100 + k*(kink-1) + tCoef*(count-kink)
}

// EncounterHP is (baseHP × m100(E) × s100(n) + 5000) div 10000.
func (s *Scaling) EncounterHP(baseHP, contentLevel, n int64, kind string) int64 {
	prod := SatMul(SatMul(max64(baseHP, 0), s.M100OfLevel(contentLevel)), s.S100(n, kind))
	if prod > Int64Max-5000 {
		return prod / 10000
	}
	return (prod + 5000) / 10000
}

func (s *Scaling) ScaledHP(baseHP, level, gearHP int64) int64 {
	m100 := s.M100OfLevel(level)
	prod := SatMul(max64(baseHP, 0), m100)
	return DivHalfUp(prod, 100) + max64(gearHP, 0)
}

func max64(a, b int64) int64 {
	if a > b {
		return a
	}
	return b
}
