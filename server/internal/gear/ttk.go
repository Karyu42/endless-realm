package gear

// §6.3 Gleamwright / Gloomlantern harness constants (gear-tiers.md).
const (
	TTKClassID              = "gleamwright"
	TTKRefBaseHP      int64 = 260
	TTKRefBaseWard    int64 = 10
	TTKRefProjectile  int64 = 18
	PlayerShotsPerSec       = 2.5
	PlayerHitRate           = 0.8
	EnemyHitsPerSec         = 1.0
)

// MatchingE is max(1, 5 T) for the official §6.3 row.
// The 5×T product saturates at Int64Max so a huge tier cannot wrap.
func MatchingE(tier int64) int64 {
	if tier < 0 {
		tier = 0
	}
	e := SatMul(5, tier)
	if e < 1 {
		return 1
	}
	return e
}

// TTKRow is one official §6.3 row: Gleamwright vs the Gloomlantern Sentinel
// at E = max(1, 5 T), T_eff = T, D = 1, no charm.
type TTKRow struct {
	Tier         int64
	ContentLevel int64
	TEff         int64
	EnemyHP      int64
	PlayerHit    int64
	PlayerHP     int64
	EnemyHit     int64
}

func (c *Catalog) WeaponBase(classID string) int64 {
	return c.Weapons[classID]
}

func (c *Catalog) TTKRow(tier int64) TTKRow {
	s := &c.Scaling
	t := tier
	if t < 0 {
		t = 0
	}
	e := MatchingE(t)
	tEff := s.TEff(t, e)
	w := 5 * tEff
	if w < 1 {
		w = 1
	}
	mW := s.M100OfLevel(w)
	mE := s.M100OfLevel(e)
	weaponH := s.WeaponDamageHundredths(c.WeaponBase(TTKClassID), tEff)
	enemyWardH := TTKRefBaseWard * mW
	playerHit := finalHit(weaponH, mW, enemyWardH)
	armorHP := s.ScaledStat(c.ArmorHPCoef, t)
	armorWard := s.ScaledStat(c.ArmorWardCoef, t)
	playerHP := s.ScaledHP(c.GleamwrightHP, e, armorHP)
	playerWardH := c.GleamwrightWard*mE + armorWard*100
	enemyRawH := TTKRefProjectile * mE
	enemyHit := finalHit(enemyRawH, mE, playerWardH)
	enemyHP := s.EncounterHP(TTKRefBaseHP, e, 1, "normal")
	return TTKRow{
		Tier:         t,
		ContentLevel: e,
		TEff:         tEff,
		EnemyHP:      enemyHP,
		PlayerHit:    playerHit,
		PlayerHP:     playerHP,
		EnemyHit:     enemyHit,
	}
}

// finalHit is vision §3.2: one half-up, minimum 1. Intermediates stay unrounded.
func finalHit(rawHundredths, attackerM100, defenderWardH int64) int64 {
	if attackerM100 <= 0 {
		return 1
	}
	numer := SatMul(rawHundredths, attackerM100)
	denom := SatAdd(SatMul(100, attackerM100), max64(defenderWardH, 0))
	if denom <= 0 {
		return 1
	}
	h := DivHalfUp(numer, denom)
	if h < 1 {
		return 1
	}
	return h
}
