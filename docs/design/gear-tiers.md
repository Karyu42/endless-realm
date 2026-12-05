# Endless Realm: Gear Tiers, T0 to T250,000 (v0.1 extension)

Status: draft for review · Owner: Game Design · Audience: Gameplay Engineer, Server Engineer, QA · Depends on: [`vision.md`](vision.md) §3–§6, [`content-v0.1.md`](content-v0.1.md) §4–§5

`vision.md` stays the source of truth. This doc **adds no new gear formula**. It writes the existing ones in closed form and integer math, shows them working from T0 to T1000 and beyond, fills in the rules vision leaves open (tier-up success, batch tier-up, integer limits), and splits the work into issues. Where it proposes a change, it is listed in §1 and tagged **Proposed**. All numbers are starting values for tuning. Every number in the tables was produced and checked by a script (`g100`, costs, drop rows, the time-to-kill test). All names are original.

## 1. What this doc keeps, clarifies and proposes

**Kept exactly (no change):** `g(T) = 1 + 0.25 T`; `m(L)`; `T* = floor(E / 5)`; `T_eff = min(T, T*(E) + 3)`; `W = max(1, 5 × T_eff)`; mitigation with `attackerLevel`; the drop rows (normal 25/65/9/1, boss 0/50/40/10); `E` and `M100`; extra boss rolls; tier-up `20 g(T+1)` Dust + `100 g(T+1)` Glint; salvage `5 g(T)`; vendor `40 g(T)`. Every existing table value (content §4.4, vision §3.2 golden) still matches.

| # | Kind | What |
|---|---|---|
| P1 | Clarify | **Rounding of derived values.** Salvage Dust, sell Glint, vendor price, armor HP, charm values: round half-up to a whole number, in integer hundredths (§3). Vision and content give half-up for armor and Dust only. Selling (`10 g(T)`) gets the same rule. Weapon damage stays exact: it is never rounded, only the final hit is (vision §3.2). |
| P2 | Clarify | **Player max HP is a whole number:** `MaxHP = (classBaseHP × m100(Le) + 50) div 100 + gear HP`. Vision §3.2 doesn't say how to round the class part. |
| P3 | **Decided (Dec 5, 2026)** | **Engine limits, not game caps:** `E_MAX = 1,000,000`, `T_MAX = 250,000`. No player will reach them; they don't conflict with "no level cap". Reaching `E_MAX` takes about 3.6×10¹⁰ on-level kills, which is about 2,300 years at 2 s a kill. They exist so every integer in the game stays inside 64 bits (§5). Content level is `min(E, E_MAX)`, level-ups stop at `E_MAX`, and tier-ups stop at `T_MAX`. |
| P4 | **Proposed** | **Batch tier-up:** one transaction raises an item by `k` tiers, `1 ≤ k ≤ 1000`. Without it, T1000 means 1000 separate confirmations. |
| P5 | **Proposed** | **A new drop row `boss_deep`** (§4.3) that new dungeons can use. The Sunken Orrery's Orrery Regent uses it (`dungeon-2.md`). |
| P6 | **Proposed** | **New file `data/gear_tiers.json`** (and its schema) for the numbers that have no data home today: limits, tier-up costs, salvage, sell, vendor, and band names (§8). |
| P7 | Clarify | **Where and how a tier-up happens:** at the Hearth, with the error codes in §3.2. Vision names the cost but not the place. |

There is **no ability or ring slot** in v0.1: the gear slots are weapon, armor and charm (vision §4.1), and abilities have no tier. Ability numbers already follow `m` (Kindle Pulse heals 25% of max HP, Thorn Ward cuts 50%, Slipstep is fixed), so they stay flat against levels with no gear step. **Rule for any future slot:** every stat line is `coef × g(T)` (or flat and capped like Stride and Tempo). That alone keeps §6's ratio flat, with no other balance work.

## 2. Stat formulas per slot, closed form

Let `g100(T) = 100 + 25 T` (an integer; `g = g100 / 100`). It is exact for every `T ≥ 0`. In a fight every line below uses `T_eff` (vision §4.1) instead of `T`.

| Slot | Line | Exact formula | Integer form | Rounding |
|---|---|---|---|---|
| Weapon | Damage per projectile (Thornguard / Gleamwright / Driftrunner) | `12 g`, `30 g`, `14 g` = `12 + 3T`, `30 + 7.5T`, `14 + 3.5T` | `base × g100 / 100` | **None.** A multiple of 0.5, exact in float64. Only the final hit rounds (vision §3.2) |
| Armor | +HP | `30 g = 30 + 7.5T` | `(30 × g100 + 50) div 100` | half-up |
| Armor | +Ward | `4 g = 4 + T` | `(4 × g100 + 50) div 100` (always exact) | half-up |
| Charm | +HP line | `20 g = 20 + 5T` | `(20 × g100 + 50) div 100` (always exact) | half-up |
| Charm | +Ward line | `3 g = 3 + 0.75T` | `(3 × g100 + 50) div 100` | half-up |
| Charm | +Focus regen, +Stride, +Tempo | flat `+1/s`, and 2–10% | none | These **do not scale with T.** The +10% cap (D6) is unchanged |

Player totals (vision §3.2, P2): `MaxHP = (classBaseHP × m100(Le) + 50) div 100 + armor HP + charm HP`, and `Ward = classBaseWard × m(Le) + armor Ward + charm Ward`. Ward is not rounded, because it only ever feeds a division.

Why the ratio stays flat: every damage and HP line grows as `g(T)`, every enemy line as `m(E)`, and `g(T*) ≈ m(E)` (`g(T) − m(5T) = 0.05` for every `T ≥ 1`). Ward divides by `m(attackerLevel)`, so it normalizes the same way (vision §3.2).

| T | g(T) | Thornguard dmg | Gleamwright dmg | Driftrunner dmg | Armor HP | Armor Ward | Charm HP | Charm Ward |
|---|---|---|---|---|---|---|---|---|
| 0 | 1 | 12 | 30 | 14 | 30 | 4 | 20 | 3 |
| 1 | 1.25 | 15 | 37.5 | 17.5 | 38 | 5 | 25 | 4 |
| 2 | 1.5 | 18 | 45 | 21 | 45 | 6 | 30 | 5 |
| 3 | 1.75 | 21 | 52.5 | 24.5 | 53 | 7 | 35 | 5 |
| 4 | 2 | 24 | 60 | 28 | 60 | 8 | 40 | 6 |
| 5 | 2.25 | 27 | 67.5 | 31.5 | 68 | 9 | 45 | 7 |
| 6 | 2.5 | 30 | 75 | 35 | 75 | 10 | 50 | 8 |
| 7 | 2.75 | 33 | 82.5 | 38.5 | 83 | 11 | 55 | 8 |
| 8 | 3 | 36 | 90 | 42 | 90 | 12 | 60 | 9 |
| 9 | 3.25 | 39 | 97.5 | 45.5 | 98 | 13 | 65 | 10 |
| 10 | 3.5 | 42 | 105 | 49 | 105 | 14 | 70 | 11 |
| 25 | 7.25 | 87 | 217.5 | 101.5 | 218 | 29 | 145 | 22 |
| 50 | 13.5 | 162 | 405 | 189 | 405 | 54 | 270 | 41 |
| 100 | 26 | 312 | 780 | 364 | 780 | 104 | 520 | 78 |
| 1000 | 251 | 3012 | 7530 | 3514 | 7,530 | 1,004 | 5,020 | 753 |

Weapon damage is shown to one decimal. Armor and charm values are whole numbers.

## 3. Tier-up, salvage, sell and vendor

All of these go through the ledger (vision §5, §8.2). All amounts are `int64`.

### 3.1 Costs (closed form)

Step **into** tier `T'` (so from `T' − 1`), with `T' ≥ 1`:

```
glint(T') = (glint_coef × g100(T') × glint_pct + 5000) div 10000      defaults: 100 × g100 × 100 → exactly  g100(T') = 100 + 25 T'
dust(T')  = (dust_coef  × g100(T') × dust_pct  + 5000) div 10000      defaults:  20 × g100 × 100 → exactly  g100(T') / 5 = 20 + 5 T'
```

`glint_pct` and `dust_pct` are per-band tuning hooks (§7). They are **100** everywhere, and every golden value assumes that. At the defaults the costs need no rounding at all.

Cumulative from T0 to `T` (closed form, valid at the defaults): `Glint = 100 T + 25 T (T + 1) / 2` and `Dust = 20 T + 5 T (T + 1) / 2`. For a batch of `k` steps from tier `T`: `Glint = k (100 + 25 T) + 25 k (k + 1) / 2` and `Dust = k (20 + 5 T) + 5 k (k + 1) / 2`. With any `pct ≠ 100` the server sums the per-step costs instead, rounding each step.

Other prices, each rounded half-up in hundredths (P1):
- **Salvage:** `Dust = (5 × g100 + 50) div 100`.
- **Sell:** `Glint = (10 × g100 + 50) div 100`.
- **Vendor:** `Glint = 40 g = 40 + 10 T`, sold up to tier `max(0, T*(Lp) − 2)` (vision §5), so T0 is always for sale.

**Ledger invariant (property test):** for every `T ≥ 1`, the sell Glint is below the vendor price and below the tier-up Glint into `T`, and the salvage Dust is below the tier-up Dust into `T`.

### 3.2 Success rules

1. **A tier-up always succeeds.** There is no failure chance, no downgrade, no item loss and no pity counter. The only way it fails is a refused request, and a refused request takes nothing.
2. **One atomic transaction:** debit Dust and Glint, raise `tier` by `k`, write the ledger entries. The `item_uid` stays the same, and no other item field changes, including any trade hold.
3. **Idempotent** per client request id (vision §8.2): sending it again changes nothing.
4. **Where:** in the Hearth, on an item the character's account owns. Tier-up, salvage and sell are Hearth-only in v0.1.
5. **Refused with an error and no change:** item not owned (`NOT_OWNER`), item or wallet frozen (vision §8.2, `FROZEN`), not enough Dust or Glint (`INSUFFICIENT_FUNDS`), `tier + k > T_MAX` (`TIER_MAX`), or `k` outside 1–1000 (`INVALID_STEPS`). Selling or salvaging an equipped item is rejected with `ITEM_EQUIPPED`; the item must be unequipped first. Tier-up of an equipped item is allowed.
6. **Charms:** the line and any Stride or Tempo roll stay as they are. Only the scaled value is recomputed. A charm re-roll still costs a flat 2 Riftstone at any tier (vision §5).
7. **No other tier ceiling.** Gear above `T*(E) + 3` adds no power against enemies of level E (vision §4.1, D7), so the client shows "no extra power at your current level" next to such a step. The step is still allowed, because the gear is useful in deeper content.


### 3.3 Vendor stock, place and equipped items

- The vendor sells tiers up to `max(0, T*(Lp) − 2)`, so T0 is always for sale.
- Tier-up, salvage and sell are Hearth-only in v0.1.
- Selling or salvaging an equipped item is rejected with `ITEM_EQUIPPED`; the item must be unequipped first.
- Tier-up of an equipped item is allowed.

## 4. Drops by content level and multiplier

### 4.1 The rule, unchanged

`E = max(1, (B × M100 + 50) div 100)`, then `E = min(E, E_MAX)`; `T* = floor(E / 5)`; each drop rolls an offset from its row; `T = clamp(T* + offset, 0, T_MAX)`. Weights are integers summing to 100. Offsets below zero merge into T0, so for `E < 5` the normal row is T0 90%, T1 9%, T2 1%. Everything is relative to `T*`, so the same two rows work at every level, and nothing needs a new row to reach T1000.

| E | T* | Normal row: tier → weight | Boss row: tier → weight |
|---|---|---|---|
| 1 | T0 | T0 90%, T1 9%, T2 1% | T0 50%, T1 40%, T2 10% |
| 4 | T0 | T0 90%, T1 9%, T2 1% | T0 50%, T1 40%, T2 10% |
| 5 | T1 | T0 25%, T1 65%, T2 9%, T3 1% | T1 50%, T2 40%, T3 10% |
| 10 | T2 | T1 25%, T2 65%, T3 9%, T4 1% | T2 50%, T3 40%, T4 10% |
| 20 | T4 | T3 25%, T4 65%, T5 9%, T6 1% | T4 50%, T5 40%, T6 10% |
| 50 | T10 | T9 25%, T10 65%, T11 9%, T12 1% | T10 50%, T11 40%, T12 10% |
| 100 | T20 | T19 25%, T20 65%, T21 9%, T22 1% | T20 50%, T21 40%, T22 10% |
| 250 | T50 | T49 25%, T50 65%, T51 9%, T52 1% | T50 50%, T51 40%, T52 10% |
| 500 | T100 | T99 25%, T100 65%, T101 9%, T102 1% | T100 50%, T101 40%, T102 10% |
| 1,000 | T200 | T199 25%, T200 65%, T201 9%, T202 1% | T200 50%, T201 40%, T202 10% |
| 5,000 | T1000 | T999 25%, T1000 65%, T1001 9%, T1002 1% | T1000 50%, T1001 40%, T1002 10% |
| 1,000,000 | T200000 | T199999 25%, T200000 65%, T200001 9%, T200002 1% | T200000 50%, T200001 40%, T200002 10% |

(The `E = 1,000,000` row is `T* = 200,000`, the deepest a player can go given the limits in §5. `T_MAX` leaves room for the +3 above it.)

### 4.2 Opener level and multiplier (vision §6)

`B` is the opener's real level (or the dungeon base, whichever is higher). The opener's multiplier changes the tier through `E` only, plus the extra boss rolls `floor((M100 − 100) / 25)`.

| Opener level B | M | E | T* | Boss item rolls | Normal row tiers | Boss row tiers |
|---|---|---|---|---|---|---|
| 10 | 0.50 | 5 | T1 | 2 | T0–T3 | T1–T3 |
| 10 | 1.00 | 10 | T2 | 2 | T1–T4 | T2–T4 |
| 10 | 1.25 | 13 | T2 | 3 | T1–T4 | T2–T4 |
| 10 | 1.50 | 15 | T3 | 4 | T2–T5 | T3–T5 |
| 100 | 0.50 | 50 | T10 | 2 | T9–T12 | T10–T12 |
| 100 | 1.00 | 100 | T20 | 2 | T19–T22 | T20–T22 |
| 100 | 1.25 | 125 | T25 | 3 | T24–T27 | T25–T27 |
| 100 | 1.50 | 150 | T30 | 4 | T29–T32 | T30–T32 |
| 1000 | 0.50 | 500 | T100 | 2 | T99–T102 | T100–T102 |
| 1000 | 1.00 | 1000 | T200 | 2 | T199–T202 | T200–T202 |
| 1000 | 1.25 | 1250 | T250 | 3 | T249–T252 | T250–T252 |
| 1000 | 1.50 | 1500 | T300 | 4 | T299–T302 | T300–T302 |

### 4.3 Expected drops (rows and rates unchanged)

- Normal row mean offset is **−0.14 tiers**, boss row **+0.60**, `boss_deep` **+0.90** (0.35 + 2×0.20 + 3×0.05). The average drop sits just under `T*` for normal kills and above it for bosses.
- Item chance is 4% per normal kill (about one item per 25 kills, so about one per 50 s solo at 2 s a kill). **A `T*+2` item from a normal kill takes 2,500 kills on average** (1%, any slot), or about 8,900 for a specific own-class weapon (×1/0.4×1/0.7).
- A boss gives 2 to 4 items (M 1.00–1.50). Each is `T*+2` with 10%, so a run gives 0.2 to 0.4 of them.
- **Proposed new row for new dungeons, `boss_deep`:** `T*+0` 40, `T*+1` 35, `T*+2` 20, `T*+3` 5. `T*+3` is the most that fights at full strength (D7), so no row goes past it. It lives in `data/gear_tiers.json` (§8.1); loot tables reference it by name.

## 5. Integer widths, rounding and limits

- **Every intermediate in gear, economy and drop math is `int64`.** No `int32` intermediates, and no floats in costs, prices or wallets. GDScript integers are already 64-bit; the host's persistence layer must use 64-bit columns too.
- **Stored fields:** `tier` is `int32` (max `T_MAX` = 250,000), sent as `uint32`. Wallet balances, ledger amounts and cumulative costs are `int64`.
- **Why not `int32`:** `g100(T_MAX)` is 6,250,100 and `30 × g100` is under 2×10⁸, but the cumulative tier-up Glint to `T_MAX` is **781,278,125,000** (about 7.8×10¹¹). `int32` fails for that sum at `T` ≈ 13,000 (T1000 is 12,612,500, which still fits). A batch of 1000 steps near `T_MAX` costs about 6.3×10⁹ Glint. Scaled enemy HP overflows `int32` far earlier: the Tallow Warden at n = 50 is already above 2³¹ once E ≥ 17 (vision §3.5, `5,500 × m100 × 2,221`), so the §3.5 integer math must be `int64`.
- **Float64 is exact** for every gear stat here: weapon damage is a multiple of 0.5 and stays under 2×10⁷ (`T_MAX`: `30 × 62,501 = 1,875,030`), and the largest integer in float64 math, about 10¹⁴, is far below 2⁵³ (about 9×10¹⁵).
- **Why `E_MAX = 1,000,000`:** `int64` XP in tenths (vision §3.4) stays below 2⁶³ up to a level of about 4.9 million. `E_MAX` keeps about a 5× margin in level, and total XP at `E_MAX` is about 1.15×10¹⁷ tenths. This is a guard against overflow, not a level cap in the design sense: the host refuses level-ups past it and tells the player "You've reached the end of the numbers."
- **Rounding conventions used (all existing):** half-up integer math `(n × 2 + d) div (2 d)`; one rounding at the end of a hit (vision §3.2); no rounding in between. Rows and costs are exact at the defaults.

## 6. Worked tables: the system far past the first few tiers

Rows: T0–T10, then T25, T50, T100 and T1000. "Matching E" is the lowest level where that tier is on-level: `E = max(1, 5 T)`. Everything uses the formulas above and nothing else.

### 6.1 Stats per tier

| T | g(T) | Thornguard dmg | Gleamwright dmg | Driftrunner dmg | Armor HP | Armor Ward | Charm HP | Charm Ward |
|---|---|---|---|---|---|---|---|---|
| 0 | 1 | 12 | 30 | 14 | 30 | 4 | 20 | 3 |
| 1 | 1.25 | 15 | 37.5 | 17.5 | 38 | 5 | 25 | 4 |
| 2 | 1.5 | 18 | 45 | 21 | 45 | 6 | 30 | 5 |
| 3 | 1.75 | 21 | 52.5 | 24.5 | 53 | 7 | 35 | 5 |
| 4 | 2 | 24 | 60 | 28 | 60 | 8 | 40 | 6 |
| 5 | 2.25 | 27 | 67.5 | 31.5 | 68 | 9 | 45 | 7 |
| 6 | 2.5 | 30 | 75 | 35 | 75 | 10 | 50 | 8 |
| 7 | 2.75 | 33 | 82.5 | 38.5 | 83 | 11 | 55 | 8 |
| 8 | 3 | 36 | 90 | 42 | 90 | 12 | 60 | 9 |
| 9 | 3.25 | 39 | 97.5 | 45.5 | 98 | 13 | 65 | 10 |
| 10 | 3.5 | 42 | 105 | 49 | 105 | 14 | 70 | 11 |
| 25 | 7.25 | 87 | 217.5 | 101.5 | 218 | 29 | 145 | 22 |
| 50 | 13.5 | 162 | 405 | 189 | 405 | 54 | 270 | 41 |
| 100 | 26 | 312 | 780 | 364 | 780 | 104 | 520 | 78 |
| 1000 | 251 | 3012 | 7530 | 3514 | 7,530 | 1,004 | 5,020 | 753 |

### 6.2 Cost to reach, and farm time at the matching level

Model (the vision §3.4 rate): **2 s per on-level kill**, 4% item chance, normal row. Glint comes from kills only (`ceil(m(E))` each). Every drop is salvaged for Dust, at the row's expected salvage value. Time is `max(Glint kills, Dust kills) × 2 s`. This is a **lower bound** for a climb from T0, because the whole climb is assumed to earn at the target's matching E, where income is highest.

| T | Step into T: Dust / Glint | Cumulative from T0: Dust / Glint | Salvage Dust | Matching E | On-level kills per step | Cumulative farm time at matching E |
|---|---|---|---|---|---|---|
| 0 | – | – | 5 | 1 | – | – |
| 1 | 25 / 125 | 25 / 125 | 6 | 5 | 105 | 3 min |
| 2 | 30 / 150 | 55 / 275 | 8 | 10 | 99 | 6 min |
| 3 | 35 / 175 | 90 / 450 | 9 | 15 | 99 | 8 min |
| 4 | 40 / 200 | 130 / 650 | 10 | 20 | 101 | 11 min |
| 5 | 45 / 225 | 175 / 875 | 11 | 25 | 103 | 13 min |
| 6 | 50 / 250 | 225 / 1,125 | 13 | 30 | 99 | 15 min |
| 7 | 55 / 275 | 280 / 1,400 | 14 | 35 | 99 | 17 min |
| 8 | 60 / 300 | 340 / 1,700 | 15 | 40 | 101 | 19 min |
| 9 | 65 / 325 | 405 / 2,025 | 16 | 45 | 102 | 21 min |
| 10 | 70 / 350 | 475 / 2,375 | 18 | 50 | 99 | 22 min |
| 25 | 145 / 725 | 2,125 / 10,625 | 36 | 125 | 101 | 49 min |
| 50 | 270 / 1,350 | 7,375 / 36,875 | 68 | 250 | 100 | 1.5 h |
| 100 | 520 / 2,600 | 27,250 / 136,250 | 130 | 500 | 100 | 2.9 h |
| 1000 | 5,020 / 25,100 | 2,522,500 / 12,612,500 | 1,255 | 5,000 | 100 | 27.9 h |

- **A tier-up step costs about 100 on-level kills at every tier** (99–105 kills, table above). Glint (`g` per step against about `g` per kill) and Dust (about 4 salvages against 0.04 items a kill) both land at about 100, so both currencies are used up together. A step takes about 3 min 20 s of on-level farming at any T.
- The climb itself grows linearly with T (about 100 kills per tier), while leveling to the matching E grows faster than linearly (kills per level grow as `L^0.75`):

| T | Matching E | Kills to reach level E | Kills for cumulative tier-ups | Gear share |
|---|---|---|---|---|
| 5 | 25 | 548 | 399 | 72.8% |
| 10 | 50 | 1,545 | 674 | 43.6% |
| 100 | 500 | 65,305 | 5,246 | 8.0% |
| 1000 | 5,000 | 3,447,130 | 50,254 | 1.5% |

  Gear is never the long pole at depth. At T1000 it is about 1.5% of the work needed to get the level that makes it matter.
- **Top-up cost (the practical case):** drops already arrive at about `T*`, so the usual spend is the 1–3 steps from `T*` to `T*+3`, the most that adds power (D7). That is 100 to 300 on-level kills at any depth.

### 6.3 Time-to-kill against time-to-die

Test setup (reproduce exactly): a Gleamwright at level `Lp = Le = E` with weapon and armor at tier `T` (no charm), at `E = max(1, 5 T)`, so `T_eff = T` and `D = 1`. The target is a reference enemy with the Gloomlantern Sentinel's numbers (baseHP 260, baseWard 10, projectile 18, content §2.2) at level `E`. The player fires 2.5 shots/s at an 80% hit rate (content §1.4). The enemy lands 1 hit per second. Each hit is rounded half-up with a minimum of 1 (vision §3.2). TTK is `enemy HP / (2.5 × 0.8 × player hit)`. TTD is `player max HP / enemy hit`.

| T | E | Enemy HP | Player hit | TTK (s) | Player max HP | Enemy hit on player | TTD (s) | TTK / TTD |
|---|---|---|---|---|---|---|---|---|
| 0 | 1 | 260 | 27 | 4.81 | 170 | 16 | 10.62 | 0.453 |
| 1 | 5 | 312 | 34 | 4.59 | 206 | 20 | 10.30 | 0.445 |
| 2 | 10 | 377 | 41 | 4.60 | 248 | 24 | 10.33 | 0.445 |
| 3 | 15 | 442 | 48 | 4.60 | 291 | 28 | 10.39 | 0.443 |
| 4 | 20 | 507 | 55 | 4.61 | 333 | 32 | 10.41 | 0.443 |
| 5 | 25 | 572 | 61 | 4.69 | 376 | 36 | 10.44 | 0.449 |
| 6 | 30 | 637 | 68 | 4.68 | 418 | 40 | 10.45 | 0.448 |
| 7 | 35 | 702 | 75 | 4.68 | 461 | 44 | 10.48 | 0.447 |
| 8 | 40 | 767 | 82 | 4.68 | 503 | 48 | 10.48 | 0.446 |
| 9 | 45 | 832 | 89 | 4.67 | 546 | 52 | 10.50 | 0.445 |
| 10 | 50 | 897 | 95 | 4.72 | 588 | 56 | 10.50 | 0.450 |
| 25 | 125 | 1,872 | 198 | 4.73 | 1,226 | 118 | 10.39 | 0.455 |
| 50 | 250 | 3,497 | 368 | 4.75 | 2,288 | 220 | 10.40 | 0.457 |
| 100 | 500 | 6,747 | 709 | 4.76 | 4,413 | 425 | 10.38 | 0.458 |
| 1000 | 5,000 | 65,247 | 6,845 | 4.77 | 42,663 | 4,106 | 10.39 | 0.459 |

**Result:** TTK / TTD stays in the official band **0.43–0.47** from T0 to T1000. The table's 0.443 at T4 is 0.44292 before rounding. The ratio drifts up by about 0.01 over the whole range, from rounding and the 0.05 gap between `g` and `m`. A tier is as meaningful at T1000 as at T4. Across a tier band (E = 5T to 5T+4), `g(T)/m(E)` runs from 1.04 down to 0.89 at T1 and stays within 1% of 1 from T100 on. So the deeper the tier, the less the position inside the band matters.

## 7. Sink and source balance per tier band

Every price and income here scales with `g` or `m`, so **in kills the prices are the same at any depth**. A tier-up step is about 100 kills of Glint, a Vault Sigil is 150 kills (`150 m(Lp)`), a respawn fee about 20 kills, and a vendor item is 40 kills. What changes with depth is **how many kills a level takes**: `10 + 2 L^0.75`. So the balance moves along levels, not along gear.

Metric: the cost of keeping all three slots one tier higher (3 steps into `T*+1`) per 5 levels, as a share of the currency earned while leveling those 5 levels with every drop salvaged (Dust) or Glint from kills only. A ratio above 1 means the sink is bigger than the income. At 1.00 it uses it all.

| Band | Tiers T* (levels E) | Kills per level | Tier-up demand ÷ income (Glint) | Dust | Reading |
|---|---|---|---|---|---|
| A Foundation | T0–T14 (E 1–74) | 12–60 | 6.25 → 0.94 | 6.10 → 1.04 | Scarce: sinks exceed income at the start, then reach parity. Drops carry progress; tier-ups are top-ups. |
| B Climb | T15–T39 (E 75–199) | 61–116 | 0.98 → 0.52 | 1.03 → 0.53 | Near parity falling to half. Healthy: a player can keep up and still save. |
| C Deep | T40–T199 (E 200–999) | 116–365 | 0.53 → 0.16 | 0.53 → 0.16 | Sinks cost a half, falling to a sixth, of income. Surplus starts to build. |
| D Far | T200–T999 (E 1,000–4,999) | 366–1,199 | 0.16 → 0.05 | 0.16 → 0.05 | Sinks cost 5–17% of income. Glint and Dust pile up unless new sinks exist. |
| E Endless | T1000–T∞ (E 5,000–∞) | 1,199–63,256 | 0.05 → <0.01 | 0.05 → <0.01 | Sinks cost under 5% of income and fall toward zero. Needs the Later sinks (rarity, affix re-rolls). |

Reading for the first playtests:
- **Band A (T0–T14)** is sink-heavy by design. It is where tier-ups matter, and where players choose between salvaging for Dust and selling for Glint (sell gives a further +40% Glint per kill if nothing is salvaged).
- **Bands B–C** are the healthy range.
- **Bands D–E** build a Glint and Dust surplus. This is expected in v0.1, because Glint and Dust only come from kills and salvage. The levers are, in order: (1) raise `glint_pct` and `dust_pct` for the band (data only, §8, no code change); (2) the Later sinks (rarity and affix re-rolls, named sets) that cost `coef × g(T)`; (3) never a flat Glint sink, which would be trivial at depth.
- **Watch in playtests:** banked Glint and Dust per active hour per band, and the share of players at `T > T*+3`.

## 8. Data

### 8.1 `data/gear_tiers.json` (new; schema `data/schema/gear_tiers.schema.json`, per content §5 lookup rules)

```json
{
  "limits": { "e_max": 1000000, "t_max": 250000, "tier_up_batch_max": 1000 },
  "g100": { "intercept": 100, "per_tier": 25 },
  "tier_up": {
    "dust_coef": 20,
    "glint_coef": 100,
    "bands": [
      { "id": "foundation", "from_tier": 0,    "dust_pct": 100, "glint_pct": 100 },
      { "id": "climb",      "from_tier": 15,   "dust_pct": 100, "glint_pct": 100 },
      { "id": "deep",       "from_tier": 40,   "dust_pct": 100, "glint_pct": 100 },
      { "id": "far",        "from_tier": 200,  "dust_pct": 100, "glint_pct": 100 },
      { "id": "endless",    "from_tier": 1000, "dust_pct": 100, "glint_pct": 100 }
    ]
  },
  "salvage": { "dust_coef": 5 },
  "sell": { "glint_coef": 10 },
  "vendor": { "glint_coef": 40, "max_tier_offset": -2 },
  "tier_rows": {
    "boss_deep": [
      { "offset": 0, "w": 40 },
      { "offset": 1, "w": 35 },
      { "offset": 2, "w": 20 },
      { "offset": 3, "w": 5 }
    ]
  }
}
```

- `g100` must equal `100 ×` `g_intercept` and `g_per_tier` in `scaling.json`. `data-validate` fails if they disagree.
- `bands[].from_tier` must start at 0 and rise strictly. A step into tier `T'` uses the last band with `from_tier ≤ T'`. Percentages are integers ≥ 1.
- The band names match §7.

### 8.2 `data/loot.json`: tables reference a row by name

`loot.json` keeps the existing `normal` and `boss` rows. A table selects a row with `"row"`, including `"row": "boss_deep"`. The `boss_deep` row itself is in `data/gear_tiers.json` (§8.1), not in `loot.json`. The existing check "each tier row's weights sum to 100" covers rows in both files.

## 9. Golden values (acceptance tests)

Weapon damage is checked as an exact value, or ×2 where it is a half. Costs assume `glint_pct = dust_pct = 100`. The matching combat values come from the §6.3 setup.

| Id | What | Value |
|---|---|---|
| `g100.0` | g100(0) | 100 |
| `g100.1` | g100(1) | 125 |
| `g100.1000` | g100(1000) | 25100 |
| `g100.max` | g100(250000) | 6250100 |
| `w.gleam.1` | Lumen Rod damage x2, T1 (37.5) | 75 |
| `w.gleam.1000` | Lumen Rod damage, T1000 | 7530 |
| `w.thorn.1000` | Bramble Scattergun damage per pellet, T1000 | 3012 |
| `w.drift.1x2` | Gale Sling damage x2, T1 (17.5) | 35 |
| `w.drift.1000` | Gale Sling damage per bolt, T1000 | 3514 |
| `armor.hp.1` | Armor HP T1 (37.5 → 38) | 38 |
| `armor.hp.3` | Armor HP T3 (52.5 → 53) | 53 |
| `armor.ward.3` | Armor Ward T3 | 7 |
| `armor.hp.1000` | Armor HP T1000 | 7530 |
| `armor.ward.1000` | Armor Ward T1000 | 1004 |
| `charm.ward.2` | Charm Ward T2 (4.5 → 5) | 5 |
| `charm.ward.1` | Charm Ward T1 (3.75 → 4) | 4 |
| `charm.hp.1000` | Charm HP T1000 | 5020 |
| `tierup.1` | Tier-up into T1: Dust, Glint | 25/125 |
| `tierup.20` | Tier-up into T20: Dust, Glint | 120/600 |
| `tierup.1000` | Tier-up into T1000: Dust, Glint | 5020/25100 |
| `cum.10` | Cumulative T0→T10: Dust, Glint | 475/2375 |
| `cum.1000` | Cumulative T0→T1000: Dust, Glint | 2522500/12612500 |
| `batch.990x10` | Batch T990→T1000: Dust, Glint | 49975/249875 |
| `cum.max` | Cumulative T0→T250000 Glint | 781278125000 |
| `salv.0` | Salvage Dust T0 | 5 |
| `salv.2` | Salvage Dust T2 | 8 |
| `salv.5` | Salvage Dust T5 | 11 |
| `salv.1000` | Salvage Dust T1000 | 1255 |
| `sell.1` | Sell Glint T1 (12.5 → 13) | 13 |
| `sell.1000` | Sell Glint T1000 | 2510 |
| `vendor.1000` | Vendor price T1000 | 10040 |
| `hit.0` | Gleamwright hit on reference enemy at E=1, T0 | 27 |
| `inc.0` | Reference enemy hit on player, T0 | 16 |
| `hit.10` | Gleamwright hit on reference enemy at E=50, T10 | 95 |
| `inc.10` | Reference enemy hit on player, T10 | 56 |
| `hit.100` | Gleamwright hit on reference enemy at E=500, T100 | 709 |
| `inc.100` | Reference enemy hit on player, T100 | 425 |
| `hit.1000` | Gleamwright hit on reference enemy at E=5000, T1000 | 6845 |
| `inc.1000` | Reference enemy hit on player, T1000 | 4106 |

Also assert:
- The vision §3.2 example is unchanged: T4 Lumen Rod (60), E = 20, enemy `baseWard = 10`, `D = 1` → **55**.
- The content §4.4 tables are reproduced: salvage T0–T5 = 5, 6, 8, 9, 10, 11; tier-up into T1–T5 = 25/125, 30/150, 35/175, 40/200, 45/225; T20 = 120/600.
- `T_eff`: a T`T*+10` item uses `T*+3`. Drops: E = 1 gives T0 90 / T1 9 / T2 1, and E = 5 gives T0 25 / T1 65 / T2 9 / T3 1.
- Cumulative = sum of steps for every `T ≤ 2,000`, and a batch of `k` = `k` single steps, for `k` in 1–1000.
- Limits: a tier-up that would pass `T_MAX` returns `TIER_MAX` and takes nothing. `E` is clamped to `E_MAX`. At `T_MAX` all values are exact and no intermediate leaves `int64`.
- §6.3: TTK / TTD is within 0.43–0.47 at T0–T10, 25, 50, 100, 1000.

Raw JSON for fixtures (`fixtures/gear/golden.json`):

```json
{
  "g100.0": 100,
  "g100.1": 125,
  "g100.1000": 25100,
  "g100.max": 6250100,
  "w.gleam.1": 75,
  "w.gleam.1000": 7530,
  "w.thorn.1000": 3012,
  "w.drift.1x2": 35,
  "w.drift.1000": 3514,
  "armor.hp.1": 38,
  "armor.hp.3": 53,
  "armor.ward.3": 7,
  "armor.hp.1000": 7530,
  "armor.ward.1000": 1004,
  "charm.ward.2": 5,
  "charm.ward.1": 4,
  "charm.hp.1000": 5020,
  "tierup.1": "25/125",
  "tierup.20": "120/600",
  "tierup.1000": "5020/25100",
  "cum.10": "475/2375",
  "cum.1000": "2522500/12612500",
  "batch.990x10": "49975/249875",
  "cum.max": 781278125000,
  "salv.0": 5,
  "salv.2": 8,
  "salv.5": 11,
  "salv.1000": 1255,
  "sell.1": 13,
  "sell.1000": 2510,
  "vendor.1000": 10040,
  "hit.0": 27,
  "inc.0": 16,
  "hit.10": 95,
  "inc.10": 56,
  "hit.100": 709,
  "inc.100": 425,
  "hit.1000": 6845,
  "inc.1000": 4106
}
```

## 10. Claims

Split into small, independent issues. Each ends with its acceptance test from §9. Labels: **GE** = Gameplay Engineer (stats, sim, client). **SE** = Server Engineer (drops, ledger, transactions).

| # | Owner | Issue | Depends on |
|---|---|---|---|
| G1 | GE | **Gear stat functions** (`g100`, weapon, armor, charm, `T_eff`) in the shared sim, int64 and half-up, exactly §2. Goldens `g100.*`, `w.*`, `armor.*`, `charm.*`. Include the `MaxHP` rounding (P2). | none |
| G2 | GE | **Data + schema:** `data/gear_tiers.json`, `gear_tiers.schema.json`, `boss_deep` row, the `g100` = `scaling.json` check, band checks, `make sync-client-data` copy. | none |
| G3 | GE | **TTK/TTD harness test:** the §6.3 setup as a sim test on `T = 0, 10, 100, 1000`: assert `hit.*` and `inc.*`, and the ratio band 0.43–0.47. | G1 |
| G4 | GE | **Client UI:** show tier with up to 6 digits, the "no extra power at your current level" hint, the tier-up preview (cost for 1 step and for `k` steps), and bag colours relative to `T*` at any depth (content §4.1). | G1 |
| G5 | GE | **Parity fixtures:** `fixtures/gear/golden.json` run against both the Go harness and GDScript (the existing `fixtures-parity` job). | G1, G2 |
| S1 | SE | **Prices and yields:** salvage, sell, vendor in integer hundredths, half-up (P1), through the ledger. Goldens `salv.*`, `sell.*`, `vendor.*`, plus the §3.1 ledger invariant as a property test. | G2 |
| S2 | SE | **Tier-up transaction (single step):** §3.2 rules 1–5, idempotent, atomic, one ledger transaction, errors `NOT_OWNER`, `FROZEN`, `INSUFFICIENT_FUNDS`, `TIER_MAX`. Goldens `tierup.*`, `cum.*`. | G2 |
| S3 | SE | **Batch tier-up** (`k` up to 1000, P4): the same transaction, cost as the sum of per-step costs, `INVALID_STEPS`. Goldens `batch.*`, `cum.max`. | S2 |
| S4 | SE | **Drop roller limits:** `E_MAX` and `T_MAX` clamps, offsets merged into T0, `boss_deep` selectable by table. The §4.1 rows as a distribution test (fixed PCG32 seed). | G2 |
| S5 | SE | **Width audit:** all gear, economy and §3.5 HP math in `int64`; wallet and ledger columns `int64`; a property test at `T_MAX` and `E_MAX` that no value passes 2⁶³ − 1. | none |
| S6 | SE | **Band telemetry:** banked Glint and Dust per active hour by `T*` band, for the §7 playtest watch. Metrics only. | S2 |

Suggested order: G1 and G2 first (everything else reads them), then S1 and S2, then G3 and S4, then the rest.

## 11. Tuning knobs (Design's call, after playtests)

- `glint_pct` and `dust_pct` per band (§7), the first lever if banked currency piles up in bands D–E.
- The `boss_deep` weights (§8.1); the Orrery Regent uses this row (`dungeon-2.md`).
- The reference model's 2 s a kill and the 4% item chance (the farm times in §6.2 scale directly with both).
- The two guard rails `E_MAX` and `T_MAX` only change if the widths in §5 change.
