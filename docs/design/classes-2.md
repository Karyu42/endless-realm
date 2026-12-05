# Endless Realm: Two New Classes, the Spindlewright and the Kilnsworn (v0.2)

Status: draft for review · Owner: Game Design · Audience: Gameplay Engineer, Server Engineer, QA · Depends on: [`vision.md`](vision.md) §2–§4, [`content-v0.1.md`](content-v0.1.md) §1, [`gear-tiers.md`](gear-tiers.md), [`dungeon-2.md`](dungeon-2.md)

This doc specifies the **Spindlewright** and the **Kilnsworn**, which are now also listed with the original three in vision §2. It adds **no formula**. Both classes use the existing stat bands, the tick-based fire cadence (content §1), `weapon damage = classBase × g(T)` (vision §4.1), and the vision §3.2 mitigation. Every number below was produced by a script that re-computes the exact integer math, and the script also checks the ratio and boss-time bands. All names and text are original.

## 1. Rules for any new class (the bands this doc holds to)

The three v0.1 classes set bands that vision implies but never states in one place. These are the rules the new classes obey, and the rules the next class will too:

| Rule | Value |
|---|---|
| Base HP | 120–200 (× `m(Le)`) |
| Base Ward | 4–12 (× `m(Le)`) |
| Stride | 4.5–6.0 tiles/s. Fixed. Gear adds at most +10% in total (D6) |
| Tempo | 2.0–3.5 volleys/s. Fixed. Gear adds at most +10% in total (D6) |
| Focus | 100 max, 5/s regen |
| Fire cadence | Content §1 "fire on press": `next_ready` in float64 seconds, `cd = 1 / (Tempo × (1 + tempoBonus))`, one volley per ready tick. No catch-up |
| Weapon damage | `classBase × g(T)`, `classBase` a whole number, no rounding until the final hit (vision §3.2) |
| Ability | Costs Focus, has a cooldown in whole ticks, and **does not scale with gear.** Its numbers are fixed, a share of max HP, or follow `m` |
| Balance check | For non-tank classes, the gear-tiers §6.3 test (TTK / TTD against the reference enemy) stays in **0.43–0.47** at T0–T10, 25, 50, 100 and 1000. Solo damage time is **89–106 s** for the Warden (content §1.4) and **103–122 s** for the Orrery Regent (dungeon-2 §4.2). Tank classes sit lower by design (the Thornguard is 0.254–0.274) |

**P1 (clarification only):** these bands and the five-class table are now in vision §2. Nothing here changes an existing class.

## 2. The five classes at a glance

| Class | Role | Weapon | Ability (Focus, cooldown) | Base HP | Base Ward | Stride | Tempo |
|---|---|---|---|---|---|---|---|
| Thornguard | Close-range tank | Bramble Scattergun | Thorn Ward (40, 160 ticks) | 200 | 12 | 4.5 | 2.0 |
| Gleamwright | Mid-range support | Lumen Rod | Kindle Pulse (60, 120 ticks) | 140 | 6 | 5.0 | 2.5 |
| Driftrunner | Long-range skirmisher | Gale Sling | Slipstep (30, 60 ticks) | 120 | 4 | 6.0 | 3.5 |
| **Spindlewright** | Mid-range controller | Spindle Quoit | Hush Ring (50, 200 ticks) | 130 | 8 | 5.0 | 2.0 |
| **Kilnsworn** | Close-range brawler | Cinder Scythe | Slagpool (35, 140 ticks) | 130 | 6 | 5.5 | 3.0 |

All five have 100 Focus with 5/s regen. The new classes are in bold in the table above. Both new weapons are **not** a spread, a single long bolt or a fast sling, and both abilities are **not** a damage cut, a heal or a dash.

- **Spindlewright**, a mid-range controller. Its weapon returns, so every throw hits twice, and its ability clears incoming bullets around it.
- **Kilnsworn**, a close-range brawler. Its weapon is a short arc that hits everything in front of it, and its ability slows the enemies standing in a pool.

## 3. Spindlewright (mid-range controller)

| Stat | Value |
|---|---|
| Base HP / Ward | 130 / 8 (× `m(Le)`) |
| Stride | 5.0 tiles/s |
| Tempo | 2.0 volleys/s (cd 0.5 s, 10 ticks) |
| Hit radius | 0.30 |

### 3.1 Spindle Quoit (T0 weapon)

A spinning disc that flies out and comes back. Both legs hit.

- **Shape and count:** 1 disc per volley, aimed (spread 0°). Size M (hit radius 0.25). Damage `22 × g(T)` per hit, so `22 + 5.5 T`.
- **Outbound:** speed 12 tiles/s (0.6 tiles per tick), range 6.0 tiles (**10 ticks**). It turns around early when it touches a wall or a closed door.
- **Return:** from the turn, the disc flies back at 12 tiles/s toward the thrower's **current** position, re-aimed every tick. It is removed when it is within **0.5 tiles** of the thrower, or **40 ticks** after the throw, whichever comes first. A thrower standing still catches it on tick 20 after the throw.
- **Hits:** it pierces every enemy (no cap). Each enemy is hit **at most once per leg**, so at most 2 hits per throw. Both legs do full damage, and each hit is mitigated and rounded on its own (vision §3.2). It does not hit allies or bullets.
- **In flight:** at most 5 discs per player at any time (40 ticks of life ÷ the shortest cadence of 9.1 ticks at +10% Tempo, rounded up). A disc in flight never blocks the next throw. A disc is removed if its thrower dies or leaves the world.
- **Hit-rate model for the numbers below:** 70% of legs connect against one target, so **1.4 hits per throw**. That is 2.8 hits/s at Tempo 2.0. Standing in a crowd or a pack, up to every enemy on the line is hit twice.

### 3.2 Ability: Hush Ring · 50 Focus · 200 ticks (10 s) cooldown

An instant ring of quiet. It deletes enemy bullets close to the caster.

- On the cast tick, every enemy **bullet** whose center is within **3.5 tiles** of the caster's center (distance² ≤ 12.25, both edges inclusive) is removed. A bullet that would have spawned **children** later dies with its parent and spawns none.
- It runs in the ability step of the tick, **before** enemy patterns spawn and bullets move on that tick. A bullet spawned later in the same tick is not removed.
- **It does not remove:** beams, walls, tethers, hazards and pools, contact damage, or an echo that has not been emitted yet (dungeon-2 §4.3). An echo bullet that was already emitted is a bullet and is removed.
- No cast lock, no invulnerability, and the caster keeps firing and moving.
- **Focus and cooldown** work as in vision §2. The cast counts as an accepted cast for the activity check (vision §6.1 rule 7) once Focus and the cooldown allow it, whether or not any bullet was in range.
- It does **not** count toward boss eligibility rule (b), "an ability that affected an ally" (vision §6.1), in v0.1.
- In the Hearth it spends Focus and cooldown and does nothing else, like every ability there.
- **Evicted-token start (content §1):** `ability_cooldown_max` for Hush Ring is **200 ticks**.

## 4. Kilnsworn (close-range brawler)

| Stat | Value |
|---|---|
| Base HP / Ward | 130 / 6 (× `m(Le)`) |
| Stride | 5.5 tiles/s |
| Tempo | 3.0 volleys/s (cd 1/3 s, 6.67 ticks) |
| Hit radius | 0.30 |

### 4.1 Cinder Scythe (T0 weapon)

A short, heavy arc swing. It hits the moment it fires, so nothing has to travel.

- **Shape and count:** 1 swing per volley, a sector centered on the aim: **radius 2.6 tiles, 100° total (±50° from aim)**. Damage `28 × g(T)` per enemy hit, so `28 + 7 T`.
- **Hit rule (instant, on the fire tick, after movement):** an enemy is hit when its center distance `d` satisfies `d ≤ 2.6 + enemyRadius` (compared as distance², inclusive) **and** the angle between the aim and the direction to its center is at most `50° + asin(min(1, enemyRadius / d))`, so any part of a big enemy inside the sector counts. At `d = 0` it is a hit.
- **Line of sight:** the segment from the caster's center to the enemy's center must not cross a wall or a closed door.
- **Hits:** every enemy in the sector, no cap, each once per swing. It does not hit bullets or allies. The swing's arc animation lasts 3 ticks and is client-only.
- **Hit-rate model for the numbers below:** 75% of swings connect against one target, so **2.25 hits/s** at Tempo 3.0. Against a pack of 3, a swing can hit all three.

### 4.2 Ability: Slagpool · 35 Focus · 140 ticks (7 s) cooldown

A pool of molten slag that slows the enemies standing in it. It does no damage.

- **Placement:** the pool's center is `caster + aim × min(6.0, free distance)`, where free distance runs to the first wall or closed door along the aim. Radius **2.5 tiles** (distance² ≤ 6.25, inclusive).
- **Duration:** placed on the cast tick, active on the next **80 ticks** (4 s).
- **Effect:** each tick, an enemy whose center is inside the pool has its movement speed multiplied by **0.5** if it is a normal enemy, and by **0.75** if it is an elite. The multiplier applies to every movement it has: walking, a charge or a dive. Bosses are **not** slowed. Boss adds are normal enemies and are slowed.
- **Not affected:** bullets, attack timers, patterns, contact damage and players, including the caster's allies.
- **Stacking:** a caster has **one** pool. A recast spends Focus again and replaces the old one. Pools from different casters don't stack: an enemy takes the **lowest** multiplier that applies.
- **Removed** when the caster dies or leaves the world, when the instance closes, or when the encounter it is in resets.
- Counts as an accepted cast for the activity check (vision §6.1 rule 7). It does **not** count toward boss eligibility rule (b). In the Hearth it spends Focus and cooldown and does nothing else.
- **Evicted-token start:** `ability_cooldown_max` for Slagpool is **140 ticks**.

## 5. Fire cadence (tick-based, content §1 rule)

Computed with the content §1 algorithm (float64 `next_ready`, continuous hold from a press on tick 0). The three existing goldens in content §1 reproduce exactly (Driftrunner 0, 6, 12, 18, 23, 29).

| Weapon | Tempo | Volley ticks (hold from tick 0) |
|---|---|---|
| Spindle Quoit | 2.0 | 0, 10, 20, 30, 40, 50, 60, 70 … |
| Spindle Quoit, +10% Tempo | 2.2 | 0, 10, 19, 28, 37, 46, 55, 64 … |
| Cinder Scythe | 3.0 | 0, 7, 14, 20, 27, 34, 40, 47, 54, 60 … |
| Cinder Scythe, +10% Tempo | 3.3 | 0, 7, 13, 19, 25, 31, 37, 43 … |

## 6. Weapon damage by tier

`22 × g(T)` and `28 × g(T)`, exact (multiples of 0.5, so exact in float64). Only the final hit is rounded (vision §3.2). Armor, charm, tier-up and drops are as in `gear-tiers.md`, with no change.

| T | g(T) | Quoit damage per hit | Scythe damage per swing |
|---|---|---|---|
| 0 | 1 | 22 | 28 |
| 1 | 1.25 | 27.5 | 35 |
| 2 | 1.5 | 33 | 42 |
| 3 | 1.75 | 38.5 | 49 |
| 4 | 2 | 44 | 56 |
| 5 | 2.25 | 49.5 | 63 |
| 10 | 3.5 | 77 | 98 |
| 25 | 7.25 | 159.5 | 203 |
| 50 | 13.5 | 297 | 378 |
| 100 | 26 | 572 | 728 |
| 1000 | 251 | 5522 | 7028 |

## 7. Balance

### 7.1 Time-to-kill against time-to-die

The setup is the `gear-tiers.md` §6.3 test, with the class swapped in: level `Lp = Le = E`, weapon and armor at tier `T`, no charm, `E = max(1, 5 T)`, `D = 1`. The reference enemy is a Gloomlantern Sentinel's numbers (baseHP 260, baseWard 10, projectile 18) at level `E`, landing 1 hit per second. Each hit is rounded half-up with a minimum of 1. TTK is `enemy HP / (Tempo × hits per volley × player hit)` and TTD is `player max HP / enemy hit`. The hit-rate models are in §3.1 and §4.1 (the existing classes use content §1.4: Thornguard 60% of 5 pellets, Gleamwright 80%, Driftrunner 70% of 2 bolts).

**Required points, all five classes (ratio):**

| Class | T0 | T4 | T100 | T1000 | Range over T0–T10, 25, 50, 100, 1000 |
|---|---|---|---|---|---|
| Thornguard | 0.274 | 0.256 | 0.267 | 0.268 | 0.254–0.274 |
| Gleamwright | 0.453 | 0.443 | 0.458 | 0.459 | 0.443–0.459 |
| Driftrunner | 0.463 | 0.450 | 0.462 | 0.463 | 0.437–0.463 |
| Spindlewright | 0.464 | 0.447 | 0.465 | 0.466 | 0.437–0.466 |
| Kilnsworn | 0.462 | 0.450 | 0.463 | 0.464 | 0.446–0.464 |

Both new classes stay inside **0.43–0.47** at T0, T4, T100 and T1000, and over every row below. The Thornguard is a tank and sits below the band on purpose.

**Spindlewright, every row:**

| T | Matching E | Enemy HP | Player hit | Hits/s | TTK (s) | Player max HP | Enemy hit on player | TTD (s) | TTK / TTD |
|---|---|---|---|---|---|---|---|---|---|
| 0 | 1 | 260 | 20 | 2.8 | 4.64 | 160 | 16 | 10.00 | 0.464 |
| 1 | 5 | 312 | 25 | 2.8 | 4.46 | 194 | 19 | 10.21 | 0.437 |
| 2 | 10 | 377 | 30 | 2.8 | 4.49 | 234 | 23 | 10.17 | 0.441 |
| 3 | 15 | 442 | 35 | 2.8 | 4.51 | 274 | 27 | 10.15 | 0.444 |
| 4 | 20 | 507 | 40 | 2.8 | 4.53 | 314 | 31 | 10.13 | 0.447 |
| 5 | 25 | 572 | 45 | 2.8 | 4.54 | 354 | 35 | 10.11 | 0.449 |
| 6 | 30 | 637 | 50 | 2.8 | 4.55 | 394 | 39 | 10.10 | 0.450 |
| 7 | 35 | 702 | 55 | 2.8 | 4.56 | 434 | 43 | 10.09 | 0.452 |
| 8 | 40 | 767 | 60 | 2.8 | 4.57 | 474 | 47 | 10.09 | 0.453 |
| 9 | 45 | 832 | 65 | 2.8 | 4.57 | 514 | 51 | 10.08 | 0.454 |
| 10 | 50 | 897 | 70 | 2.8 | 4.58 | 554 | 55 | 10.07 | 0.454 |
| 25 | 125 | 1,872 | 145 | 2.8 | 4.61 | 1,154 | 116 | 9.95 | 0.463 |
| 50 | 250 | 3,497 | 270 | 2.8 | 4.63 | 2,154 | 216 | 9.97 | 0.464 |
| 100 | 500 | 6,747 | 520 | 2.8 | 4.63 | 4,154 | 417 | 9.96 | 0.465 |
| 1000 | 5,000 | 65,247 | 5,020 | 2.8 | 4.64 | 40,154 | 4,033 | 9.96 | 0.466 |

**Kilnsworn, every row:**

| T | Matching E | Enemy HP | Player hit | Hits/s | TTK (s) | Player max HP | Enemy hit on player | TTD (s) | TTK / TTD |
|---|---|---|---|---|---|---|---|---|---|
| 0 | 1 | 260 | 25 | 2.25 | 4.62 | 160 | 16 | 10.00 | 0.462 |
| 1 | 5 | 312 | 32 | 2.25 | 4.33 | 194 | 20 | 9.70 | 0.447 |
| 2 | 10 | 377 | 38 | 2.25 | 4.41 | 234 | 24 | 9.75 | 0.452 |
| 3 | 15 | 442 | 45 | 2.25 | 4.37 | 274 | 28 | 9.79 | 0.446 |
| 4 | 20 | 507 | 51 | 2.25 | 4.42 | 314 | 32 | 9.81 | 0.450 |
| 5 | 25 | 572 | 57 | 2.25 | 4.46 | 354 | 36 | 9.83 | 0.454 |
| 6 | 30 | 637 | 64 | 2.25 | 4.42 | 394 | 40 | 9.85 | 0.449 |
| 7 | 35 | 702 | 70 | 2.25 | 4.46 | 434 | 44 | 9.86 | 0.452 |
| 8 | 40 | 767 | 76 | 2.25 | 4.49 | 474 | 48 | 9.88 | 0.454 |
| 9 | 45 | 832 | 83 | 2.25 | 4.46 | 514 | 52 | 9.88 | 0.451 |
| 10 | 50 | 897 | 89 | 2.25 | 4.48 | 554 | 56 | 9.89 | 0.453 |
| 25 | 125 | 1,872 | 185 | 2.25 | 4.50 | 1,154 | 118 | 9.78 | 0.460 |
| 50 | 250 | 3,497 | 344 | 2.25 | 4.52 | 2,154 | 220 | 9.79 | 0.461 |
| 100 | 500 | 6,747 | 662 | 2.25 | 4.53 | 4,154 | 425 | 9.77 | 0.463 |
| 1000 | 5,000 | 65,247 | 6,389 | 2.25 | 4.54 | 40,154 | 4,106 | 9.78 | 0.464 |

### 7.2 Solo boss time next to the existing three

The content §1.4 and dungeon-2 §4.2 method: on-level gear (`T = 2` at the Warden's E 10, `T = 4` at the Regent's E 20), so `m(W) = m(E)` and the boss Ward factor is `100 / (100 + baseWard)` (Warden Ward 20, Regent Ward 24). Per-hit damage is rounded half-up, then multiplied by hits per second. Warden HP 7,975 and Regent HP 11,700 at `n = 1`. The existing three reproduce the figures in content §1.4 and dungeon-2 §4.2.

| Class | Warden hit (T2) | Warden DPS | **Warden solo (s)** | Regent hit (T4) | Regent DPS | **Regent solo (s)** |
|---|---|---|---|---|---|---|
| Thornguard | 15 | 90.0 | **88.6** | 19 | 114.0 | **102.6** |
| Gleamwright | 38 | 76.0 | **104.9** | 48 | 96.0 | **121.9** |
| Driftrunner | 18 | 88.2 | **90.4** | 23 | 112.7 | **103.8** |
| Spindlewright | 28 | 78.4 | **101.7** | 35 | 98.0 | **119.4** |
| Kilnsworn | 35 | 78.8 | **101.3** | 45 | 101.2 | **115.6** |

Both new classes land inside the solo bands (Warden 89–106 s, Regent 103–122 s). They sit in the upper half of the band, like the Gleamwright: lower single-target damage than the Thornguard and Driftrunner, paid for by the double hit of the Quoit and the arc that hits a whole pack. **Watch in the first playtests:** the Kilnsworn's 130 base HP and 2.6-tile range (it must stay in the bullets to hit anything). If it dies too often, the first lever is base HP, with damage moving the other way to keep the ratio in band (for example 140 HP and 27 damage still gives 0.434–0.453).

### 7.3 Group and pack play

- **Quoit:** each leg pierces every enemy on the line, so a pack in a corridor takes up to 2 hits each per throw. That makes the Spindlewright the best against lines of enemies, and the worst against a single boss that drifts off the line.
- **Scythe:** every enemy in the sector takes the full hit. A Burrmite pack of 3 inside the arc takes 3× the single-target damage per swing.
- Against one target, both classes are priced to the same band as the existing three (§7.1, §7.2). The extra value is in packs and lines, so a group of eight stays near the vision §3.5 estimate (about ×8 damage against ×6.25 boss HP).

## 8. New engine types

Everything else (movement, input frame, fire-on-press, mitigation, ledger) is unchanged.

| Type | Needed for | Notes |
|---|---|---|
| Player weapon `returning_disc` | Spindle Quoit | Two legs, a turn at 6.0 tiles or at a wall, homing return to the thrower's live position, a per-leg hit set per enemy, a 40-tick lifetime cap |
| Player weapon `arc_sweep` | Cinder Scythe | An instant sector hit on the fire tick with the line-of-sight rule in §4.1 |
| Ability effect `bullet_clear` | Hush Ring | Removes enemy bullets in a radius at the ability step; children die with the parent; beams, walls, tethers, hazards and pending echoes are not touched |
| Ability effect `slow_pool` | Slagpool | A pool entity (one per caster, 80 ticks) and an enemy `speed_mult` that takes the lowest value, for normal and elite ranks only |
| Enemy status `speed_mult` | Slagpool | Applies to walk, charge and dive speed, and to nothing else |
| Data file `weapons.json` | Both weapons | Listed in content §5 but not in `data/` yet. This doc defines its first rows (§9) |

The input frame already has `ability_pressed` and the aim, so **no input change** is needed (Slagpool is aimed with the existing aim, like Slipstep). The three existing classes keep their code paths and can move into `weapons.json` later, as a separate issue.

## 9. Data (JSON)

Existing schema style. All fields are new rows unless marked.

**`data/classes.json`** (two rows appended):

```json
{ "id": "spindlewright", "name": "Spindlewright", "base_hp": 130, "base_ward": 8, "stride": 5.0, "tempo": 2.0, "focus": 100, "focus_regen": 5.0, "weapon_id": "spindle_quoit", "ability_id": "hush_ring" },
{ "id": "kilnsworn", "name": "Kilnsworn", "base_hp": 130, "base_ward": 6, "stride": 5.5, "tempo": 3.0, "focus": 100, "focus_regen": 5.0, "weapon_id": "cinder_scythe", "ability_id": "slagpool" }
```

**`data/abilities.json`** (two rows appended; the schema gets the new optional fields and an `if/then` for each id, as the existing three have):

```json
{ "id": "hush_ring", "name": "Hush Ring", "class_id": "spindlewright", "focus_cost": 50, "cooldown_ticks": 200, "bullet_clear_radius_tiles": 3.5 },
{ "id": "slagpool", "name": "Slagpool", "class_id": "kilnsworn", "focus_cost": 35, "cooldown_ticks": 140,
  "pool_range_tiles": 6.0, "pool_radius_tiles": 2.5, "duration_ticks": 80, "slow_mult_normal": 0.5, "slow_mult_elite": 0.75 }
```

**`data/weapons.json`** (new file; new schema `data/schema/weapons.schema.json`, per the content §5 lookup rule):

```json
{
  "weapons": [
    { "id": "spindle_quoit", "name": "Spindle Quoit", "class_id": "spindlewright", "type": "returning_disc",
      "base_damage": 22, "speed": 12.0, "out_range": 6.0, "size": "M", "pierce": "all", "max_hits_per_leg": 1,
      "return_catch_radius": 0.5, "max_life_ticks": 40 },
    { "id": "cinder_scythe", "name": "Cinder Scythe", "class_id": "kilnsworn", "type": "arc_sweep",
      "base_damage": 28, "radius": 2.6, "arc_deg": 100, "line_of_sight": true, "swing_visual_ticks": 3 }
  ]
}
```

**`data/loot.json`** (changes): `weapons` gets `spindlewright` (`spindle_quoit`, "Spindle Quoit", `base_damage` 22) and `kilnsworn` (`cinder_scythe`, "Cinder Scythe", `base_damage` 28). `class_order` becomes `["thornguard", "gleamwright", "driftrunner", "spindlewright", "kilnsworn"]`.

**Proposed (P2): weapon-class weights.** With five classes, the existing `own 70, other_each 15` (sum `70 + 2 × 15 = 100`) no longer fits. Use `{ "own": 68, "other_each": 8 }`: `68 + 4 × 8 = 100`, so 68% of weapon drops are the looter's class and 8% each for the other four (32% feeds trading, close to today's 30%). The `data-validate` check becomes `own + (N − 1) × other_each = 100`, where `N` is `len(class_order)`. Slot weights, tier rows and everything else are unchanged.

**`data/scaling.json`**: no change.

## 10. Golden values (acceptance tests)

Hit damage is rounded half-up with a minimum of 1 (vision §3.2). Booleans mean "the hit test returns this". `damage_x4` is the weapon damage times 4 (so quarter-values stay whole numbers).

```json
{
  "cadence.quoit.t2.0": [
    0,
    10,
    20,
    30,
    40,
    50,
    60,
    70
  ],
  "cadence.scythe.t3.0": [
    0,
    7,
    14,
    20,
    27,
    34,
    40,
    47,
    54,
    60
  ],
  "cadence.quoit.t2.2": [
    0,
    10,
    19,
    28,
    37,
    46,
    55,
    64
  ],
  "cadence.scythe.t3.3": [
    0,
    7,
    13,
    19,
    25,
    31,
    37,
    43
  ],
  "quoit.damage_x4.T0": 88,
  "scythe.damage_x4.T0": 112,
  "quoit.damage_x4.T1": 110,
  "scythe.damage_x4.T1": 140,
  "quoit.damage_x4.T4": 176,
  "scythe.damage_x4.T4": 224,
  "quoit.damage_x4.T100": 2288,
  "scythe.damage_x4.T100": 2912,
  "quoit.damage_x4.T1000": 22088,
  "scythe.damage_x4.T1000": 28112,
  "spindlewright.hit.T0": 20,
  "spindlewright.inc.T0": 16,
  "spindlewright.php.T0": 160,
  "spindlewright.hit.T4": 40,
  "spindlewright.inc.T4": 31,
  "spindlewright.php.T4": 314,
  "spindlewright.hit.T100": 520,
  "spindlewright.inc.T100": 417,
  "spindlewright.php.T100": 4154,
  "spindlewright.hit.T1000": 5020,
  "spindlewright.inc.T1000": 4033,
  "spindlewright.php.T1000": 40154,
  "kilnsworn.hit.T0": 25,
  "kilnsworn.inc.T0": 16,
  "kilnsworn.php.T0": 160,
  "kilnsworn.hit.T4": 51,
  "kilnsworn.inc.T4": 32,
  "kilnsworn.php.T4": 314,
  "kilnsworn.hit.T100": 662,
  "kilnsworn.inc.T100": 425,
  "kilnsworn.php.T100": 4154,
  "kilnsworn.hit.T1000": 6389,
  "kilnsworn.inc.T1000": 4106,
  "kilnsworn.php.T1000": 40154,
  "spindlewright.warden_solo_s": 101.7,
  "spindlewright.regent_solo_s": 119.4,
  "kilnsworn.warden_solo_s": 101.3,
  "kilnsworn.regent_solo_s": 115.6,
  "arc.hit.burrmite.d2.95.a0": true,
  "arc.hit.burrmite.d2.96.a0": false,
  "arc.hit.burrmite.d2.00.a60": true,
  "arc.hit.burrmite.d2.00.a61": false,
  "arc.hit.warden.d3.80.a0": true,
  "arc.hit.warden.d3.81.a0": false,
  "quoit.out_ticks": 10,
  "quoit.caught_tick_stationary": 20,
  "quoit.max_life_ticks": 40,
  "hush.cooldown_max": 200,
  "slag.cooldown_max": 140,
  "hush.radius_hit_d3.50": true,
  "hush.radius_hit_d3.51": false,
  "slag.boar_walk": 1.25,
  "slag.boar_charge": 5.0,
  "slag.harrier_dive": 6.0,
  "slag.matron_walk": 1.125,
  "slag.warden_walk_P1": 1.5
}
```

Also assert:
- **Existing three unchanged:** the content §1 cadence goldens, and the Warden and Regent times in §7.2 for the three existing classes (88.6 / 104.9 / 90.4 s and 102.6 / 121.9 / 103.8 s).
- **Ratio band:** `fight()` TTK / TTD is within 0.43–0.47 for both new classes at every row of §7.1.
- **Hush Ring:** a bullet exactly 3.5 tiles away is removed, and one at 3.51 is not. A bullet's children never spawn after it is removed. Beams, walls, tethers, hazards and an unemitted echo are untouched. A cast with no bullet in range still spends Focus and cooldown, and still counts as an accepted cast.
- **Slagpool:** a Mossback Boar walks at 1.25 and charges at 5.0, a Harrier dives at 6.0, the Mirebell Matron walks at 1.125, and the Tallow Warden's phase-1 speed stays 1.5. Two pools overlapping take the lowest multiplier, not the product. A recast leaves one pool.
- **Evicted-token start:** full HP, 0 Focus, and ability cooldown `ability_cooldown_max` = **200** for Hush Ring and **140** for Slagpool (content §1).
- **Quoit:** a disc thrown on tick 0 by a thrower who stands still is out for 10 ticks, caught on tick 20, and never alive past tick 40. It is hit-limited to once per enemy per leg.

## 11. Claims

Small issues, each ending with its tests from §10. **GE** = Gameplay Engineer, **SE** = Server Engineer, **QA** = QA & Build. IDs are prefixed `C2-` so they don't collide with other docs' claims.

| ID | Owner | Scope | Deps |
|---|---|---|---|
| C2-G1 | GE | **Data and schema:** the two rows in `classes.json` and `abilities.json`, the new ability fields with `if/then` per id, `weapons.json` and `weapons.schema.json`, the `loot.json` weapons and `class_order`, and `make sync-client-data`. Goldens for stats and `damage_x4`. | none |
| C2-G2 | GE | **`returning_disc` weapon** (Spindle Quoit): §3.1 exactly, with the cadence goldens and the quoit goldens. | C2-G1 |
| C2-G3 | GE | **`arc_sweep` weapon** (Cinder Scythe): §4.1 exactly, with the arc hit goldens and the line-of-sight rule. | C2-G1 |
| C2-G4 | GE | **`bullet_clear` ability** (Hush Ring): §3.2, the tick order, the removal list and the accepted-cast rule. | C2-G1 |
| C2-G5 | GE | **`slow_pool` ability and enemy `speed_mult`** (Slagpool): §4.2, the lowest-multiplier rule, the rank rule, and removal cases. | C2-G1 |
| C2-G6 | GE | **Class select and client:** both classes in the Hearth class picker, cast and swing visuals, the pool radius and the Hush Ring radius shown while aiming or ready, HUD cooldown, and the 5-disc cap in the render pool. | C2-G2, C2-G3, C2-G4, C2-G5 |
| C2-G7 | GE | **TTK/TTD harness:** extend the gear-tiers G3 test to all five classes, asserting the §7.1 hits and the 0.43–0.47 band for the new two, and the §7.2 boss times. | C2-G1 |
| C2-S1 | SE | **Weapon-class weights for five classes** (P2): `own 68, other_each 8`, the new `data-validate` sum check, and a distribution test with a fixed PCG32 seed. | C2-G1 |
| C2-S2 | SE | **Join state:** add Hush Ring 200 and Slagpool 140 to the `ability_cooldown_max` table, and cover snapshot, evicted-token and class-change starts for both classes. | C2-G1 |
| C2-S3 | SE | **Host rules:** accept both new class ids on join and class change in the Hearth; the same-class rule for an instance rejoin; both abilities count as accepted casts for the activity check and not for boss eligibility rule (b). | C2-G4, C2-G5 |
| C2-Q1 | QA | **Review and recompute** the §7 tables and §10 goldens, and run the new classes through the Warden playtest checklist (`playtest-warden.md` §3.10): 3 solo runs each. | C2-G7 |
| C2-D1 | Design | **Docs follow-up:** vision §2 table and the "three classes" wording, the bands from §1, and a content §1 pointer for the two new class sections. | this PR |

Suggested order: C2-G1 first (everything reads it), then C2-G2 to C2-G5 in parallel (they don't touch each other) with C2-S1 and C2-S2, then C2-G6, C2-S3, C2-G7, C2-Q1.

## 12. Open questions (direction or money only)

1. **Unlock rule.** Recommend both classes are available at character creation, like the first three, with no unlock gate and no paid unlock (consistent with "no pay-to-win" in vision §1). Vision §2 marks class unlocks as **[Later]**, and nothing here changes that. Needs Karyu's direction only if he wants unlocks earned in play.

Everything else here is a tuning number or a design detail that Design owns (vision §10).
