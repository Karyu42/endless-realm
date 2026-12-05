# Endless Realm: Second Dungeon, the Sunken Orrery (v0.1 content add-on)

Status: draft for review · Owner: Game Design · Audience: Gameplay Engineer, Server Engineer, QA · Depends on: [`vision.md`](vision.md), [`content-v0.1.md`](content-v0.1.md)

This is a content add-on. It adds a second dungeon, **the Sunken Orrery**, with its own boss, **the Orrery Regent**, a new Wilds elite that drops its portal, and the Sigil that opens it. `vision.md` stays the source of truth for every formula, and `content-v0.1.md` for conventions, units and the data schema. If either disagrees with this file, they win and this file gets a fix. This file doesn't restate their rules. It cites them (for example "vision §3.5") and adds only numbers and the few new mechanics.

All names, art and text are original. All numbers are starting values that Design can tune after playtests (vision §10).

Units are as in content §0.1: tiles, tiles/s, ticks at `TICK_HZ` 20, degrees (0° = +X, +Y down, positive = clockwise on screen), PCG32 with the instance seed. Every bullet still flies straight at constant speed.

---

## 1. Why this dungeon and why E 20

The Hollowmere Vault has base level 10. A portal's content level is `E = max(1, (B × M100 + 50) div 100)`, with `B = max(dungeon base level, opener's real level)` (vision §6).

The progression math that sets the Orrery's base level:
- **The Wilds top out at level 20** (content §2.1, ring 4). A player who clears the Wilds is about level 20. Their on-level tier is `T* = floor(20 / 5) = T4`.
- **The Warden stops fitting around level 15.** Inside a portal `Le = min(Lp, E + 5)` (vision §3.2a), so a level-20 player in an E 10 vault is synced down to 15. Both its gear row (boss `T2–T4` at M 1.00) and its XP (`killXP(10) = 14.5` per normal kill, over-level penalty `5%` per level above 10) lag behind the Wilds.
- **Base level 20 is the first value that is a step up, not a repeat.** At M 1.00 and `B = 20`: `E = 20`, `m = 1.95`, `T* = 4`, boss row `T4–T6`. That is the top of what the Wilds can drop (a ring-4 normal kill is `T2–T6`), so the boss row is a reliable source of the Wilds' best tiers, not a leap past them. A base level of 15 would only be `T* = 3`, the same as the Warden at M 1.50, so it adds nothing. A base level above 20 would send players into content the Wilds haven't prepared them for.
- **Join floor and sync** (vision §6.1 rules 2–3) at `E = 20`: players below level 10 can't enter (the "you are under-level" confirm dialog for `Lp < E − 10` never shows at E 20, because it triggers at the same level as the floor), and a player above level 25 is synced down to 25.

The Orrery therefore has a **floor of E 20 at any M ≥ 1.00**. Its portal label shows `E` and `M` as before (rule 1). At M 0.50 and `B = 20` it is `E = 10`, the same numbers as the Warden at M 1.00 but with harder patterns, which is intentional for friends' runs (vision §6).

**Theme.** A drowned observatory: brass rings, tilted lenses and a flooded floor. The Regent is a tall figure of linked rings who moves light around. Its patterns are about **where the danger will be**, not about filling space: sweeping beams, walls with a moving gap, delayed mirror shots, a tether and a floor that floods in cells. None of them is a ring, spiral, fan or pool of the Warden (§5.1 compares them).

## 2. Layout, rooms and rules

Base level 20. B, E and M are as in vision §6. Player cap, lifetimes, re-entry, the room-clear rule and the boss-arena seal are exactly as in the Hollowmere Vault (vision §6.1, content §3.1). **Nothing in rules 1–11 changes.**

```
[1 Drydock Landing] → [2 Lens Gallery] → [3 Gear Vault] → [4 Flooded Stacks] → [5 Chart Room] → [6 Orrery Chamber (boss)]
      12×12              20×12              16×16             22×14                18×18              27×27, no pillars
```

Rooms are joined by 3-tile-wide corridors, hand-authored like the Vault. Room activation, `n_peak` for rooms and the boss arena, the 12-tile range and resets are as in vision §3.5 and content §3.1. Doors never lock in rooms 1–5. Room 6's door opens once rooms 2–5 are all cleared, and the exit portal and loot bags spawn at the center of room 6 when the boss dies (bags expire after 60 s, vision §8.2).

| Room | Enemies | Notes |
|---|---|---|
| 1 Drydock Landing | none | Safe room for gathering the party. The portal arrival point is here. |
| 2 Lens Gallery | 3 Mirror Cantor, 4 Lumen Eel | First sight of **echo shots** (the boss's mirror mechanic) |
| 3 Gear Vault | 4 Gearclaw Crab, 2 Spyglass Sentry | First sight of **telegraphed beams** |
| 4 Flooded Stacks | 6 Lumen Eel, 2 Mirror Cantor | Tests movement, long room |
| 5 Chart Room | 3 Gearclaw Crab, 2 Spyglass Sentry, 2 Mirror Cantor, 4 Lumen Eel | Peak trash fight |
| 6 Orrery Chamber | the Orrery Regent | §4 |

That is 32 trash enemies (the Vault has 29). Rooms 2 and 3 teach the beam and the echo before the boss mixes them.

**Arena.** The Orrery Chamber is **27 × 27 tiles** with no pillars (the Warden's Sanctum is 21 × 21 with 4 pillars). Arena-local coordinates `(0, 0)` to `(27, 27)` start at the arena's top-left corner. The center is `(13.5, 13.5)`. Walls and the tide grid (§4.4) depend on those numbers. The bigger arena also answers the "gets crowded past about 16 players" note in vision §3.5.

**Collapse and rule 11: no differences.** The 30 min collapse, the seal, the lingers, re-entry and rule 11 apply as written. The Orrery has **no practice door** and no persistent instance, so content §2.5 doesn't apply to it. Its enemy table, pattern table and portal data are all `data/` rows, and nothing in host routing is special-cased.

### 2.1 Enemy stats
They spawn at the instance's E and use the normal-enemy scaling of vision §3.5. Every enemy follows `HP = baseHP × m(E)`, `Damage = baseDmg × m(E)`, `Ward = baseWard × m(E)`, in the same integer rounding as content §0.3. XP, Glint and loot are as in content §2.2 and §4.2. The TTK column uses the content §1.4 rule: a solo player with on-level gear (`T = T*(20) = 4`, `W = 20`), `D = 1`, hit rates 60/80/70%, computed per hit with half-up rounding.

| Enemy | baseHP | baseWard | Contact | Projectile | Move | Radius | HP at E 20 (n = 1 / 8) | Solo TTK at E 20 (Thornguard / Gleamwright / Driftrunner) |
|---|---|---|---|---|---|---|---|---|
| Gearclaw Crab | 200 | 14 | 24 | 18 | 3.0 | 0.50 | 390 / 2,028 | 3.1 / 3.7 / 3.2 s |
| Lumen Eel | 80 | 2 | 20 | 12 (wake) | 5.5 (11 dashing) | 0.35 | 156 / 811 | 1.1 / 1.3 / 1.2 s |
| Spyglass Sentry | 240 | 10 | 0 | 22 (beam) | 0 (static) | 0.55 | 468 / 2,434 | 3.5 / 4.3 / 3.8 s |
| Mirror Cantor | 150 | 6 | 10 | 20 | 2.0 | 0.45 | 293 / 1,521 | 2.1 / 2.6 / 2.3 s |
| **Glasswater Seer** (elite, Wilds, §6) | 1500 | 16 | 30 | 20 sweep / 22 echo | 1.5 | 0.90 | at E 20: 2,925 | 23.2 / 28.1 / 24.9 s |

All normal enemies are inside the 1–5 s target and the Seer is inside the 20–30 s elite target (content §1.4). Contact damage hits at most once per 0.5 s per enemy–player pair.

**Gearclaw Crab** (a crab with a clockwork claw)
- AI: hovers 4 tiles from its target and strafes, switching direction every 2 s. Aggro radius 8.
- `crab_clack`: a fan of 3 bullets, 30° total spread, aimed, speed 8, range 8, size M, 18 damage. Every 1.8 s.

**Lumen Eel** (a long glowing eel swimming through the flooded floor)
- AI: keeps 4–6 tiles away, then darts. Aggro radius 8.
- Dart: a 0.5 s telegraph (a lane on the floor), then it dashes 11 tiles/s for 0.5 s (10 ticks) toward the target's position at the end of the telegraph. The dash runs the full 10 ticks and can overshoot that position; a wall collision stops it early. Contact damage applies during the dash. Then it wanders for 2.0 s.
- `eel_wake`: during the dash, every 0.1 s (5 times), 2 bullets go out backward at +150° and −150° from its heading. Speed 3, range 3.5, size S, 12 damage. That leaves a short trail of bullets behind the eel. The wake keeps emitting on that schedule even if the dash stops early at a wall.

**Spyglass Sentry** (a brass spyglass on a pedestal)
- AI: never moves. It wakes when a player is within 10 tiles.
- `sentry_beam`: a telegraphed beam (§3.1). A 1.0 s telegraph with a thin line on the floor, then a 0.5 s beam, 10 tiles long and 0.5 wide, aimed at the target's position when the telegraph starts, with no sweep. 22 damage per hit, and a player can be hit at most once per 0.5 s. Then a 1.5 s pause (60 ticks fire-to-fire, matching `fire_interval_ticks` 60 in §9).

**Mirror Cantor** (a robed singer with a mirror for a face)
- AI: hovers 7 tiles away and side-steps 2 tiles every 3 s. Aggro radius 8.
- `cantor_echo`: 1 aimed bullet, speed 9, range 10, size M, 20 damage. One second later an **echo** of the same shot appears from the mirror point of the room (§3.2): the same bullet, from the opposite side of the room, flying the opposite way. Every 2.5 s.

## 3. New pattern types

The patterns in content §5 stay as they are. Five additions cover everything in this file, and every one reuses the rules there: straight bullets at constant speed, `lifetime_ticks = ceil(range / speed × 20)`, hit radii (S 0.15, M 0.25, L 0.40), the player radius 0.30, and "aimed" meaning aimed at the target's position on the spawn tick, with no lead. The golden fixtures for each (content §5, `fixtures-parity`) are in §8.

### 3.1 `beam` (a telegraphed sweeping line)
A beam is **not a bullet**. It is a line from the source that damages everything it touches while it is active, and it has a telegraph first.

| Field | Meaning |
|---|---|
| `beams` | Number of beams, spaced `360 / beams` degrees apart |
| `aim` | `aimed`: beam 0 starts at the angle from the source to the target on the spawn tick. `fixed`: `start_angle_deg` |
| `sweep_deg`, `sweep_ticks` | How far each beam turns (clockwise is positive) and in how many ticks. `sweep_deg 0` is a fixed line |
| `alternate_dir` | If true, odd-numbered beams sweep in the opposite direction |
| `telegraph_ticks` | A first phase with no damage. The client shows the swept wedge (the sector from the start angle to the end angle) and a faint line |
| `length`, `width` | Length in tiles from the source, and full width in tiles |
| `tick_interval_ticks` | A given beam can hit a given target at most once per this many ticks. The first hit is allowed at once |
| `damage_key` | As in content §5 |

- **Timeline.** Spawn tick `s`: the telegraph runs on ticks `s … s + telegraph_ticks − 1`. The beam is active on ticks `a + k` for `k = 0 … sweep_ticks − 1`, where `a = s + telegraph_ticks`.
- **Angle.** The angle of beam `i` on active tick `k` is `θ_i(k) = θ0 + i × 360/beams + dir_i × sweep_deg × k / sweep_ticks`, with `dir_i = +1`, or `−1` for odd `i` when `alternate_dir` is true. `θ0` is fixed on the spawn tick and never re-aimed.
- **Origin.** The beam's origin is the source's position **on each tick**. It follows a moving source.
- **Hit test.** A target is hit when the distance from its center to the segment (origin to origin + `length` along `θ_i(k)`) is at most `width / 2 + 0.30`, and the beam is off its per-target interval. Walls don't stop a beam, and it doesn't pierce anything else: it is a hit-test only.
- **Cancel.** A beam ends early if its source dies, resets, or starts a transition (§4).

At 1.8° per tick (the Regent's P1 sweep), a beam moves at 6.3 tiles/s at 10 tiles from the source. That is faster than any class's Stride, so **the wedge, not outrunning it, is the answer**: the telegraph shows which part of the arena will be crossed, and a player outside the wedge is safe. It slows to 3.8 tiles/s at 6 tiles and to 1.9 tiles/s at 3 tiles, so players near the Regent can also walk with it.

### 3.2 `echo` (a delayed mirrored copy of a shot)
`echo` wraps a `child` pattern (inline, as `burst` does). The child fires normally at its spawn tick. Then it fires again, **once**, at each echo origin, `delay_ticks` later. The child's `trigger` is optional and defaults to `timer`.
- **What is copied:** the angles, resolved at the original spawn tick. An aimed child is aimed once. Echoes never re-aim and never echo again. Speed, range, size and damage are those of the child.
- **`mode: mirror_point`:** one echo, from the point reflection of the source's spawn position through the **center** (the center of the room's rectangle, the arena center in room 6, or the lair point for a Wilds enemy). Every angle is rotated by 180°. In short: the same shot, from the opposite side, flying the opposite way, so it crosses the middle of the room.
- **`mode: points`:** one echo from each of `points` (offsets from the arena center), with the **same** absolute angles as the original. Four parallel copies of one fan.
- **Cancel:** pending echoes are cancelled if the source dies or resets, or starts a transition (§4). Bullets already in flight continue (content §3.4).

### 3.3 `wall` (a line of bullets with a moving gap)
A straight row of bullets that all fly the same way, with a gap to walk through.

| Field | Meaning |
|---|---|
| `from_cycle` | The side each wall comes from, indexed by wall number `k` (`k mod len`): `north` flies +Y (90°) from the top edge, `west` flies +X (0°) from the left edge |
| `spacing` | Distance between bullet centers on the row |
| `gap_width`, `gap_min`, `gap_max`, `gap_step`, `gap_shift_max` | The gap, in tiles along the row (see below) |
| `telegraph_ticks` | A first phase with no bullets. The client lights up the gap on the edge it will come from |
| `one_hit_per_target` | A given wall emission damages a given target once. Its other bullets pass through that target |

- **Row.** Bullets are placed at `0.25 + spacing × i` along the row (arena-local), `i = 0 … 53`, which is 54 bullets across the 27-tile arena. A north wall has them at `y = 0.25` with `x = 0.25 + 0.5 i`, and a west wall at `x = 0.25` with `y = 0.25 + 0.5 i`.
- **Gap.** The gap center `c` is one of `gap_min + gap_step × r`, with `r` a PCG32 roll from 0 to 46 (`c = 2.0 … 25.0`). Bullets with `|position − c| < gap_width / 2` are not emitted. With `gap_width 3.0` that is always exactly 6 bullets, so every wall has 48 bullets.
- **Gap shift.** The gap can't jump far from the last wall **of the same side** (the same `k mod 2`). If `|c − c_prev| > gap_shift_max (8.0)`, then `c = c_prev ± 8.0`, toward the rolled value. The first wall of a fight has no limit.
- **Timeline.** Spawn tick `s`: telegraph on `s … s + 19`, bullets emitted on tick `s + telegraph_ticks`. The wall number `k` counts from 0 at the start of P2 and resets with the boss.
- Speed 3, range 27.5 (lifetime `ceil(27.5 / 3 × 20) = 184` ticks), size M. Walls come every 3 s, so 9 tiles apart, with about 3 in flight.

Why the 8-tile shift limit: the next wall of the same side comes 6 s later, and the slowest class (Thornguard, 4.5 tiles/s) walks 27 tiles in that time, so a shift is never the problem. The cross walls (the other side) are the real test. In a design check (a time-stepped reachability search, 4.5 tiles/s, 0.55 tiles of clearance from every bullet, start anywhere), a hit-free path existed on every seed. The safe area never fell below 133 tiles² of the 729 (test 21).

### 3.4 `hazard`, shape `cell` (flooded grid cells)
This is the existing `hazard` (content §5) with a new shape. `shape: "cell"` and `placement: "grid_cells"` place the hazard on whole cells of a `grid` (columns × rows), each `cell_size` tiles square, laid over the arena from its top-left corner. Cell `i = 3 × row + col`, so `4` is the center, `1, 3, 5, 7` are the **edge** cells and `0, 2, 6, 8` are the **corner** cells. The telegraph, `duration_ticks` and `tick_interval_ticks` work as in content §0.3 (the duration does not include the telegraph). A player whose **center** is inside a flooded cell on an active tick `0, t, 2t …` takes damage and has `slow_pct` less Stride. An interior edge between two cells belongs to the higher-index cell. The far arena edges are inclusive. The player's center decides which cell they occupy. The hazard's damage source is `ENEMY`.

**Choosing the cells.** On each spawn, build the eligible list: the 8 outer cells in ascending index order, minus any cell in `exclude_cells` and (with `no_repeat_prev`) minus the cells of the previous wave. Draw `cells_per_wave` cells one at a time, each with a PCG32 `bounded(len(list))` roll over the current list, removing the drawn cell. A PCG32 `bounded(n)` roll is `uint32() % n`, the same rule as the other patterns. Reject (and redraw from the same list) an edge cell if `max_edge_cells` edge cells are already chosen. This always ends: for any previous wave the eligible list holds enough cells to finish, and the center is never flooded. The `no_repeat_prev` memory resets on a transition and on a fight reset or death. Waves still roll when no players are alive (`grid_cells` placement).

### 3.5 `tether` (a link between two players)
At each spawn, the host forms `pairs` distinct pairs from unused living players in the arena, if at least `min_living` (2) are alive. With fewer than 2, nothing happens (a solo run has no tether). Each pick uses a PCG32 `bounded(n)` roll, which is `uint32() % n`, over the eligible living players sorted by entity id. The previous pair is unordered: `{A, B}` is the same pair as `{B, A}`.

For each new pair, it picks the first player with a roll over the unused living players, then the second with a roll over the rest. With 3 or more living players, if the first pick was in the previous pair, the second roll leaves out that player's previous partner. It is one roll and no retry. A used player is not eligible for a later pair on the same spawn.

- The tether lasts `duration_ticks` and ends early if either player dies, leaves the arena, or the boss transitions.
- Previous-pair memory survives a natural expiry and an early end from a death or a player leaving. It clears on a transition cancel, a fight reset or a boss death.
- **Damage.** The first hit comes on the first tick the pair is more than `max_length` (9.0) tiles apart, center to center (strictly greater: 9.0 deals none, more than 9.0 hits). After that, the pair takes at most one hit per `tick_interval_ticks`, counted from the last hit. Both players are hurt on the same tick, in ascending entity-id order. A third player standing on the line is not hit. The damage source is `ENEMY`. Within `max_length` tiles, nothing happens. There is no damage from the line itself and no slow.
- A tether is an unconditional co-op check: players must stay close for 8 s at a time, in the middle of dodging.

---

## 4. Boss: the Orrery Regent
A tall figure of linked brass rings that floats above the floor. Its crown is a lens that changes color with each phase (blue, amber, white).

### 4.1 Stats
| Stat | Value |
|---|---|
| baseHP | 6000 (E 20 solo: 11,700 · 8 players: 73,125 · 16: 108,693 · 50: 259,857; rounding as in content §0.3) |
| baseWard | 24 |
| Contact damage | 45 |
| Projectile damage | P1: beam 20, echo fan 26 · P2: wall 24, tether 12, echo fan 26 · P3: tide 14, eclipse beam 22, lens fan 28 |
| Move | P1: orbits the arena center at radius 5.0 at 1.5 tiles/s · P2, P3: anchored at the center |
| Radius | 1.40 |
| XP | `killXP × 50` = 975.0 at E 20 (vision §3.4) |
| Glint | `ceil(m(E)) × 30` = 60 at E 20 (vision §5) |

**Targeting** is the Warden's rule (content §3.3): aimed attacks pick a random living player in the arena with PCG32, never the same player more than twice in a row when someone else is available.

**HP golden values (acceptance tests, `maxHP = (6000 × 195 × s100(n) + 5000) div 10000`).**

| n (peak) | s100(n) | Orrery Regent max HP (E 20) | 66% threshold | 33% threshold |
|---|---|---|---|---|
| 1 | 100 | **11,700** | 7,722 | 3,861 |
| 8 | 625 | **73,125** | 48,263 | 24,131 |
| 16 | 929 | **108,693** | | |
| 50 | 2,221 | **259,857** | | |

Thresholds are `(maxHP × 66 + 50) div 100` and `(maxHP × 33 + 50) div 100`, as in content §0.3. A mid-fight rise from `n_peak` 8 to 9 at 60% HP: max HP 73,125 → 77,571, current 43,875 → 46,543.

### 4.2 Damage-time target
The Regent's solo target is **103–122 s of damage time plus 7 s of transitions**, about 17% longer than the Warden's 89–106 s plus 5 s (content §1.4). Why longer: this fight asks players to spend time on positioning (wedges, gaps, cells, a tether), so a fixed share of their shots miss or go unfired, and the lens fan and walls are fair only if players are not racing the clock. The longer fight also gives all 3 phases and their combos time to appear before a boss that dies in 90 s. The enrage timer is set from this (§4.3, soft enrage).

How it is computed, with the content §1.4 method: on-level gear at E 20 is `T = 4`, `W = 20`, `m(W) = m(E)`, so the boss's Ward is `24` after normalizing and the factor is `100 / 124`. Per-hit damage is rounded half-up, then multiplied by the hit rate.

| Class | Hit damage at T4 | After Ward (rounded) | Shots/s × hit rate | DPS | Solo time for 11,700 HP |
|---|---|---|---|---|---|
| Thornguard | 24 per pellet | 19 | 5 × 2.0 × 0.60 | 114.0 | **102.6 s** |
| Gleamwright | 60 | 48 | 1 × 2.5 × 0.80 | 96.0 | **121.9 s** |
| Driftrunner | 28 per bolt | 23 | 2 × 3.5 × 0.70 | 112.7 | **103.8 s** |

The same script gives 88.6, 104.9 and 90.4 s for the Warden at E 10 (T2, `7,975` HP, Ward 20), matching content §1.4's 89–106 s. At 8 players the Regent has ×6.25 HP against about ×8 DPS, so the fight is about 80–95 s. Large crowds follow the vision §3.5 curve.

### 4.3 Phases
Thresholds are fractions of the scaled max HP and transitions work as in content §3.4: the boss takes no damage during one, the first tick at or below the threshold starts it, and phase changes latch. **At the start of a transition** (and on boss death or reset), all beams, walls, pending echoes, tide cells and tethers are removed, and bullets already in flight (including echo bullets already emitted) continue. Removing walls and pending echoes is what lets a transition be a safe breath.

**Phase 1, "Refraction" (100% to 66%).** The boss orbits the center, starting at the east point `(18.5, 13.5)` (arena-local) and moving clockwise.
- `regent_sweep`: two beams 180° apart. Beam 0 is aimed at the target at the spawn tick and sweeps clockwise 90° in 2.5 s. Beam 1 sweeps counter-clockwise 90°. A 1.5 s telegraph first. Length 16, width 0.8, 20 damage per hit, one hit per target per 0.5 s. Starts every 6.0 s: it is on for ticks 30–79 of each 120-tick loop.
- `regent_echo_fan`: a fan of 3 bullets, 24° spread, aimed, speed 7, range 16, size M, 26 damage. Every 2.0 s, offset 1.0 s from the beam loop. 1.5 s later an **echo** of the fan comes from the mirror point (the point reflection through the arena center, 180° rotated), so shots arrive from the far side of the arena.

**Transition at 66%, "Refocus"** (3.0 s, 60 ticks): the boss can't be damaged, its crown turns amber, and it moves to the center at 2.5 tiles/s. There are no adds.

**Phase 2, "Parallax" (66% to 33%)**: the boss is anchored at the center. A 12 s loop (240 ticks).
- `regent_walls`: a wall every 3.0 s (60 ticks). Walls alternate between coming from the north edge and the west edge. Each has a 3-tile gap, a 1.0 s telegraph at the edge, speed 3 and 24 damage, as in §3.3.
- `regent_tether`: at the start of each loop, 2 random living players are linked for 8.0 s (160 ticks), then there are 4.0 s with no tether. Max length 9.0 tiles, 12 damage to both every 0.5 s while stretched.
- `regent_echo_fan_p2`: the same echo fan as P1, every 3.0 s (offset 1.5 s). It keeps the mirrored threat in view while the walls run.

**Transition at 33%, "Occlusion"** (4.0 s, 80 ticks): the boss can't be damaged, its crown turns white. It stays at the center.

**Phase 3, "Eclipse" (33% to 0%)**: the boss is anchored at the center. A 8.0 s loop (160 ticks).
- `regent_tide`: a wave of 3 flooded cells every 8.0 s. A 1.5 s telegraph (cells shimmer), then 4.5 s active, then 2.0 s of calm. 14 damage every 0.5 s to a player standing in a flooded cell, and −25% Stride (a debuff, so the D6 cap doesn't apply). The center cell never floods, and at most 2 of the 3 are edge cells. A wave never reuses cells from the previous one (§3.4).
- `regent_eclipse`: three beams 120° apart, aimed with beam 0 at the target at the spawn tick, sweeping 60° clockwise in 2.0 s, with a 2.0 s telegraph. Length 16, width 0.8, 22 damage. It starts 2.0 s after each tide wave begins, so it overlaps the tide's active time.
- `regent_lens_fan`: a fan of 3 bullets, 30° spread, aimed, speed 7, range 16, size M, 28 damage. Every 2.5 s (offset 1.25 s). 2.0 s later, **four copies** with the same angles fire from lens points at `(±11, ±11)` from the arena center, so parallel lanes follow the original shot.
- **Soft enrage:** the timer starts on the seal tick (vision §6.1 rule 6a), counts every tick, transitions included, and resets with the boss. From tick **6,000** (300 s), every `every_ticks` and `offset_ticks` in P3 is ×0.80, `floor(x × 4 / 5)`, so the tide loop becomes 128 ticks. If the boss isn't in P3 yet it applies when P3 begins. The telegraph and active times don't change, so waves can never overlap (30 + 90 = 120 < 128). It depends on time only, not on M (vision §6).

**Death:** loot (§7), XP, Glint and Riftstone go to every eligible player (vision §6.1). The deposit is refunded to the opener even if absent (vision §6). The exit portal spawns, and tide cells, walls, beams, tethers and all live bullets are cleared.

## 5. How the fight plays
### 5.1 Distinct from the Warden's
| Warden (content §3.4) | Regent |
|---|---|
| Rings, 3 spirals, fans of aimed bullets, a ring with a gap | **No ring, no spiral.** It has an aimed fan, but only as the thing that is echoed |
| Wax pools under players (static circles) | **Flooded grid cells** at fixed floor positions, announced 1.5 s ahead and not placed under players |
| The danger is bullets you read as they leave the boss | The danger is **space and timing**: beams cross a wedge, walls cross the arena and the floor floods in cells |
| Summoned adds | No adds. The trash rooms carry the teaching |
| The boss chases to the center and fires from there | The boss **orbits** in P1, so the beams and echoes change origin |
| No dependency between players | **Tether** forces two players to move together |

### 5.2 Teaching and difficulty order
- **Rooms 2–3** show one echo shot (Mirror Cantor) and one telegraphed beam (Spyglass Sentry) before the boss.
- **P1** has beams and echoes. **P2** adds walls and the tether and drops beams so the two new threats don't stack. **P3** brings back beams (3, slower) with the tide and the lens fan. It is the busiest phase, and the beams start 2.0 s after each tide wave so the telegraphs never overlap in the same 0.5 s.
- A player that dies and re-enters (rule 9) comes back to the arena door and can't enter while it is sealed, as in the Warden fight.

### 5.3 Damage per hit (mitigation)
Each hit uses the vision §3.2 formula with `attackerLevel = E`, so these base numbers behave like the Warden's (22–30) and scale with `m(E)`. The largest one-hit base is 28 (the lens fan) and the smallest is 12 (tether). Walls deal at most one bullet's damage per wall (`one_hit_per_target`), so touching a wall costs 24, not the sum of 2–3 bullets.

---

## 6. How you get in
There are two ways in, as for the Warden (content §3.5). Vision §5–§6 and content §3.5 name both dungeons and a Sigil per dungeon.

### 6.1 Found portal: the Glasswater Seer (Wilds, free, M = 1.00)
A new elite lives in ring 4 (the Hollow Heart, E 16–20), next to the Mirebell Matron.

| | |
|---|---|
| Alive at a time | 1, at one of **3 fixed lairs** (`r` = 5, 15, 25 tiles from the center, so E 20, 18, 16) |
| Respawn | **5 min** (6,000 ticks) after it dies, at a random one of the 3 lairs. The server announces it in the Hearth: "The Seer's lamps gutter in the Hollow Heart." |
| Portal | **15%** on death, at the place it died. It is an Orrery portal, M = 1.00, no deposit and no opener. `B = max(20, Seer's level) = 20`, so **`E = 20`** every time. A found portal follows vision §6.1 rule 8 lifetimes; the join floor and player cap are as in vision §6.1. There is no announcement when the portal drops; only the Seer's respawn is announced in the Hearth (the line above). |
| Loot | the normal-enemy rules (4%, Normal row, vision §4.2) and Glint rule (vision §5). XP is the vision §3.4 elite ×5 (97.5 at E 20) |
| Stats and AI | §2.1 and below |

**Glasswater Seer** (a stooped figure with a lantern that holds a drowned star)
- AI: keeps 5–7 tiles from the target and drifts at 1.5 tiles/s. Aggro radius 12 and `deaggro_radius` 20. It doesn't leash while any eligible player is within 20 tiles (like the Matron). Until beam (GE-2) and echo (GE-1) merge, a stub Seer on `chase_hover` is allowed. The GE then swaps in `seer_sweep` and `seer_echo_fan`.
- A fixed sequence on repeat (13 s): wait 2.0 s → `seer_sweep` (a 1.5 s telegraph, then a beam of 12 tiles and width 0.7 that sweeps 120° in 3.0 s, 20 damage) → wait 5.0 s → `seer_echo_fan` → wait 2.5 s → `seer_echo_fan` → wait 3.5 s. The first `fire` is 2.0 s after aggro.
- `seer_echo_fan`: 5 bullets, 50° spread, aimed, speed 7.5, range 11, size M, 22 damage. 1.5 s later, an echo from the mirror point through the Seer's lair point.
- AI `fire` steps don't block (content §2.3). The `wait` steps already include the beam time.

**Teaching role.** The Seer teaches both of the Regent's tools (a beam and an echo), so players meet them in the Wilds before a portal exists.

### 6.2 Time per portal compared with the Warden
The Warden's portal supply is two Mirebell Matrons, with a 10% portal chance, respawning 4 min after death. The Orrery's is one Seer with a 15% chance and a 5 min respawn. Rates assume the elite is killed at once, which is the best case (a busy lobby).

| | Warden | Orrery |
|---|---|---|
| Elites alive | 2 (Matron) | 1 (Seer) |
| Cycle per elite | 240 s respawn + 25 s kill = 265 s | 300 s respawn + 25 s kill = 325 s |
| Kills per min per world | `2 × 60 / 265` = 0.453 | `60 / 325` = 0.185 |
| Portal chance | 10% | 15% |
| **Found portals per world** | **0.0453 / min, one per 22.1 min** (content §3.5 says about 20 min) | **0.0277 / min, one per 36.1 min** |
| Found portals per world per hour | 2.7 | 1.7 |
| Average solo run | about 9 min (content §3.2: 8–10) | about 10.5 min (below) |

So the Orrery's free portal is about **1.6× rarer** than the Warden's (exact **1.63×**, 36.1 / 22.1 min), and a run is about 17% longer (10.5 vs 9 min). That is intended: its boss row is higher, and the Hearth Sigil (below) is the dependable path.

**Run length (solo, on-level).** Trash 32 kills at about 10 s per kill (kill time of 1–4 s plus movement and dodging, the same ratio as the Warden's 29 kills in about 5 min) is about 5.5 min. The boss is each class's own Regent solo target in `classes-2.md` §7.2 (Thornguard 102.6 s, Gleamwright 121.9 s, Driftrunner 103.8 s, Spindlewright 119.4 s, Kilnsworn 115.6 s), plus 7 s of transitions plus about 10 s of approach and seal, which is about 2.2 min. Entry and exit take about 1 min in total, so **about 9.5–11.5 min** and a mid-point of 10.5. The Warden's is 8–10.

**Sigil income check (L20 player, on-level).** A run pays `ceil(m(20)) = 2` Glint per kill, so `32 × 2 + 60 = 124` Glint in the Orrery against `29 × 2 + 60 = 118` in the Warden's vault. That is 11.8 Glint/min against 13.1 Glint/min. **Sigil price:** see §6.3. The two Sigils cost 341 against 293 Glint at level 20, which is about 29 min and 22 min of on-level runs.

`overworld.md` adds two more found-portal elites: the Briarhorn Stag (Vault, 10%) and the Gravelamp Sexton (Orrery, 6%). The Seer/Matron comparison above stays about 1.6× (exact 1.57× from the overworld solo means 32.0 / 20.4 min). Stag vs Sexton is about 2.2× (exact 2.20× from 35.5 / 16.1 min). The Stag's Vault portal is E 10 (join floor `Lp ≥ 5`), below the Matron's E 16–20 (`Lp ≥ 8`).

### 6.3 Opened portal and its own Sigil
- **Own Sigil.** Each dungeon has its own Sigil (content §3.5, vision §5–§6). The **Orrery Sigil** opens the Sunken Orrery; a Vault Sigil cannot. It follows every Sigil rule (vision §5, §6, content §0.3, §3.5): bought from the Hearth vendor, **bound to the buyer**, not tradeable, stacks to 10 per slot, consumed at the portal board, `CONSUMED` tombstone if the buyer is Fallen or deleted, and restored by a hardcore incident revert.
- **Price:** `175 × m(Lp)` Glint, computed as `(175 × (100 + 5 × (Lp − 1)) + 50) div 100`, at the buyer's real level (L1 → 175, L20 → 341, L50 → 604, L100 → 1,041). The Vault Sigil is 150, so the Orrery Sigil is 17% dearer, in line with its 17% longer run and its higher tier row. Both prices are `price_coef × m(Lp)` in `scaling.json`.
- **Opening:** at the Hearth portal board, the opener picks the dungeon (the board now lists two), consumes the matching Sigil, picks M and pays the Riftstone deposit if M > 1. Everything is taken in one transaction with the instance's creation (vision §6). The deposit, refund and forfeit rules are unchanged. The board uses client list and open messages. Joining an instance by id (proto `JoinInstance`) stays disabled (vision §6.1 rule 11). The board's position is in `data/hearth.json` at (8, 11).
- **Base level:** `B = max(20, opener's real Lp)`. A level-10 opener gets `E = 20` at M 1.00.
- **Rate limits** (rule 10) count across both dungeons: one open portal per player, and one 60 s cooldown that starts when any portal opens.
- **Sources:** Sigils come only from the Hearth vendor. Nothing drops them (the v0.1 rule, content §3.5).

---

## 7. Loot, XP, Glint and Riftstone
Everything follows vision §4.2, §5 and §6 and content §4. This section only fills in the Orrery's tables and shows the numbers. **Tier rows and the gear base types are not changed here.** The separate gear-tiers doc (`docs/design/gear-tiers.md`) owns tier content, and this file uses only the `T*` formula and rows from the vision.

| Source | Item chance | Items | Tier row (vision §4.2) | Other drops |
|---|---|---|---|---|
| Orrery normal enemy | 4% | 1 | Normal | none |
| Glasswater Seer (elite) | 4% | 1 | Normal | Found Orrery portal 15% |
| Orrery Regent (boss) | 100% | 2 + extra rolls (vision §6) | Boss | Riftstone (below) |
| Boss phase effects | 0% | none | none | none |

Slot weights, weapon-class weights, the charm table and the tier roll are as in content §4.1–§4.3.

**Tiers at the Orrery** (opened by a level-20 player at each M, `T* = floor(E / 5)`):

| M | E | T* | Boss item rolls | Normal row range | Boss row range | Boss XP at E (per eligible player) |
|---|---|---|---|---|---|---|
| 0.50 | 10 | T2 | 2 | T1–T4 | T2–T5 | 725.0 |
| 1.00 | 20 | T4 | 2 | T3–T6 | T4–T7 | 975.0 |
| 1.25 | 25 | T5 | 3 | T4–T7 | T5–T8 | 1,100.0 |
| 1.50 | 30 | T6 | 4 | T5–T8 | T6–T9 | 1,225.0 |

The Warden at M 1.00 and `B = 10` uses the `boss` row and gives `T2–T4`. The Regent uses the `boss_deep` row (`T*+0` 40, `T*+1` 35, `T*+2` 20, `T*+3` 5; mean offset +0.90), so boss item tiers are `T*` to `T*+3`. At M 1.00 that is `T4–T7`. Boss XP is `killXP(E) × 50`.

**Glint:** `ceil(m(E))` per non-boss kill, `× 30` for the boss. At E 20 that is 2 and 60.

**Riftstone:** the Regent pays `(4 × M100² + 5000) div 10000` per eligible player and the deposit is `(5 × M100² + 9999) div 10000`, exactly as the Warden's table in content §4.4. Nothing else drops Riftstone. **No separate currency is needed:** the formulas already scale with M, and the Orrery's higher base level raises its rewards through `E`.

**XP check (solo, on-level).** A level-20 player gets `32 × 19.5 + 975.0 = 1,599.0` XP in a run, about 152 XP/min. The Wilds ring 4 at about 10 kills/min gives 195 XP/min, so the dungeon pays about 78% of grinding in XP. The Warden is about 88% (127 against 145 XP/min). Dungeon runs are a gear source, not a leveling source, and that is intended (vision §3.4). If playtests want XP parity, the lever is a normal-kill count in the rooms, not the formula.

---

## 8. Acceptance tests (golden values)
All values use exact integer math (content §0.3).

**HP and scaling**
1. Orrery Regent max HP at E 20: n = 1 → **11,700**, n = 8 → **73,125**, n = 16 → **108,693**, n = 50 → **259,857**.
2. Thresholds at n = 1: 66% → 7,722 and 33% → 3,861. At n = 8: 48,263 and 24,131.
3. The mid-fight rise: at E 20, n 8 → 9 with the boss at 60% (43,875): max 73,125 → 77,571 and current → 46,543.
4. The Regent at M 1.50 with a level-20 opener (`E = 30`): n = 1 → 14,700, n = 8 → 91,875, n = 16 → 136,563, n = 50 → 326,487.
5. A Gearclaw Crab at E 20: n = 1 → 390, n = 8 → 2,028, n = 9 → 2,145, n = 50 → 6,942. A Lumen Eel: 156 / 811 / 858 / 2,777. A Spyglass Sentry: 468 / 2,434 / 2,574 / 8,330. A Mirror Cantor: 293 / 1,521 / 1,609 / 5,207.
6. A Glasswater Seer at E 16 → 2,625, E 18 → 2,775, E 20 → 2,925 (n = 1).
7. Damage after Ward: a level-20 Thornguard with a T4 Bramble Scattergun hits the Regent's Ward 24 for 19 per pellet. A Gleamwright with a T4 Lumen Rod does 48, and a Driftrunner with a T4 Gale Sling does 23 per bolt.

**Rewards**
8. Regent kill at E 20 credits exactly 975.0 XP (on-level) and 60 Glint. M 1.00 pays 4 Riftstone per eligible player (net +4 with no deposit). M 1.50 pays 9 with a 12 deposit refunded, and 4 boss rolls.
9. Orrery Sigil price: L1 → 175, L10 → 254, L20 → 341, L50 → 604, L100 → 1,041. The Vault Sigil is unchanged (150, 218, 293, 518, 893).
10. A Vault Sigil can't open an Orrery portal and an Orrery Sigil can't open a Vault portal. `INVALID_SIGIL` is rejected before anything is taken.
11. A found Seer portal has `E = 20` and `M100 = 100` for a Seer level 16, 18 or 20, with no deposit and no opener.

**Patterns (golden fixtures, both Go and GDScript)**
12. **Beam.** The Regent at `(18.5, 13.5)` aims at a target at `(8.5, 13.5)` on the spawn tick: `θ0 = 180°`. Beam 0 on active tick `k` is at `180 + 1.8k` degrees (clockwise) and beam 1 at `0 − 1.8k`. Active ticks 0 and 49: beam 0 at 180.0° and 268.2°. The beam is silent for the 30 telegraph ticks. A target 5 tiles out on the line at tick `k` is hit once, and not again for 10 ticks.
13. **Wall.** Gap center `c = 10.0` removes exactly the bullets at x = 8.75, 9.25, 9.75, 10.25, 10.75, 11.25 and emits 48. `c = 2.0` removes x = 0.75 … 3.25 (6 bullets) and keeps 0.25. Gap shift: previous `c = 5.0` and a rolled `c = 20.0` give 13.0. A rolled value of 8.0 stays 8.0. Roll `r = 0` is `c = 2.0` and `r = 46` is `c = 25.0`.
14. **Wall lifetime and rate.** Wall bullets live 184 ticks, and wall `k` spawns at tick `60k` of P2, with bullets emitted on tick `60k + 20`. A player touched by 3 bullets of one wall takes 24 once (scaled).
15. **Echo, mirror point.** A source at `(18.5, 13.5)` with the arena center `(13.5, 13.5)` fires a fan with angles `a, a+12, a−12`. 30 ticks later bullets appear at `(8.5, 13.5)` with angles `a+180, a+192, a+168`, and no further echo follows. At a Cantor in a room the same rule holds with the room center and a 20-tick delay.
16. **Echo, points.** A fan at tick `t` gives 4 more fans at `t + 40`, from `(2.5, 2.5)`, `(24.5, 2.5)`, `(2.5, 24.5)` and `(24.5, 24.5)` (arena-local), with the same absolute angles. A transition at tick `t + 20` cancels all 4.
17. **Tide.** The center cell is never chosen. Across 10,000 seeds no wave has more than 2 edge cells, none has a cell of the previous wave, and every wave has exactly 3 cells. The same seed gives the same cells on Go and GDScript.
18. **Tether.** With 1 living player no tether spawns. With 2, they are linked. At a distance of 9.0 the pair takes no damage, at 9.01 both take 12 (scaled) at once, and again 10 ticks later and no sooner.
19. **Enrage.** At tick 5,999 after the seal the tide loop is 160. At 6,000 it is 128. If P3 starts at tick 7,000 it is 128 from the first tick. P1 and P2 intervals never change.
20. **Transition clears.** At the start of t1 and t2 and on boss death: beams, walls, pending echoes, tide cells and tethers are gone, and bullets already in flight continue (except on death, which clears all).

**Behavior**
21. **Wall solvability.** A reachability search (time step 0.05 s, 4.5 tiles/s, 0.55 tiles of clearance from every wall bullet, starting anywhere in the arena) on walls generated by the §3.3 rule never ends with an empty safe set. Design run: 12 seeds × 40 walls, smallest safe area 133 tiles² of 729. QA reproduces it as a Go test with a margin of at least 100 tiles². This guards the gap-shift rule.
22. **Beam wedge.** A target standing outside the telegraphed wedge is never hit by that sweep, for any seed.
23. **Collapse, seal, rule 11 and re-entry** behave exactly as in the Vault (a copy of the Vault's host tests runs against the Orrery's data file).
24. **Data.** `make data-validate` passes with the new rows, every pattern reference resolves and every `damage_key` resolves on every enemy that uses its pattern.

---

## 9. Data (JSON)
These blocks follow the schema in content §5 and use the same field names as the Warden's. Rows marked new need the **new pattern types and fields** in §3, which the patterns schema adds with the Claims in §11. The dungeon block validates against `data/schema/dungeons.schema.json` as it is today.

`data/dungeons/sunken_orrery.json`
```json
{
  "id": "sunken_orrery", "name": "the Sunken Orrery", "base_level": 20, "grants_persistent": true,
  "rooms": [
    {"id": "drydock_landing", "name": "Drydock Landing", "origin": [0.0, 8.0], "size": [12.0, 12.0], "arrival": [6.0, 14.0]},
    {"id": "lens_gallery", "name": "Lens Gallery", "origin": [15.0, 8.0], "size": [20.0, 12.0], "spawns": [{"enemy_id": "mirror_cantor", "x": 20.0, "y": 10.0}, {"enemy_id": "mirror_cantor", "x": 25.0, "y": 18.0}, {"enemy_id": "mirror_cantor", "x": 31.0, "y": 11.0}, {"enemy_id": "lumen_eel", "x": 19.0, "y": 17.0}, {"enemy_id": "lumen_eel", "x": 24.0, "y": 11.0}, {"enemy_id": "lumen_eel", "x": 28.0, "y": 17.0}, {"enemy_id": "lumen_eel", "x": 32.0, "y": 15.0}]},
    {"id": "gear_vault", "name": "Gear Vault", "origin": [38.0, 6.0], "size": [16.0, 16.0], "spawns": [{"enemy_id": "gearclaw_crab", "x": 42.0, "y": 10.0}, {"enemy_id": "gearclaw_crab", "x": 50.0, "y": 10.0}, {"enemy_id": "gearclaw_crab", "x": 42.0, "y": 18.0}, {"enemy_id": "gearclaw_crab", "x": 50.0, "y": 18.0}, {"enemy_id": "spyglass_sentry", "x": 46.0, "y": 8.0}, {"enemy_id": "spyglass_sentry", "x": 46.0, "y": 20.0}]},
    {"id": "flooded_stacks", "name": "Flooded Stacks", "origin": [57.0, 7.0], "size": [22.0, 14.0], "spawns": [{"enemy_id": "lumen_eel", "x": 61.0, "y": 10.0}, {"enemy_id": "lumen_eel", "x": 61.0, "y": 18.0}, {"enemy_id": "lumen_eel", "x": 68.0, "y": 9.0}, {"enemy_id": "lumen_eel", "x": 68.0, "y": 19.0}, {"enemy_id": "lumen_eel", "x": 75.0, "y": 12.0}, {"enemy_id": "lumen_eel", "x": 75.0, "y": 16.0}, {"enemy_id": "mirror_cantor", "x": 65.0, "y": 14.0}, {"enemy_id": "mirror_cantor", "x": 73.0, "y": 14.0}]},
    {"id": "chart_room", "name": "Chart Room", "origin": [82.0, 5.0], "size": [18.0, 18.0], "spawns": [{"enemy_id": "gearclaw_crab", "x": 86.0, "y": 9.0}, {"enemy_id": "gearclaw_crab", "x": 91.0, "y": 19.0}, {"enemy_id": "gearclaw_crab", "x": 96.0, "y": 10.0}, {"enemy_id": "spyglass_sentry", "x": 84.0, "y": 14.0}, {"enemy_id": "spyglass_sentry", "x": 98.0, "y": 14.0}, {"enemy_id": "mirror_cantor", "x": 90.0, "y": 8.0}, {"enemy_id": "mirror_cantor", "x": 92.0, "y": 20.0}, {"enemy_id": "lumen_eel", "x": 88.0, "y": 14.0}, {"enemy_id": "lumen_eel", "x": 93.0, "y": 14.0}, {"enemy_id": "lumen_eel", "x": 95.0, "y": 17.0}, {"enemy_id": "lumen_eel", "x": 86.0, "y": 18.0}]},
    {"id": "orrery_chamber", "name": "Orrery Chamber", "origin": [103.0, 0.5], "size": [27.0, 27.0], "exit_portal": {"x": 116.5, "y": 14.0, "radius": 0.75}, "spawns": [{"enemy_id": "orrery_regent", "x": 116.5, "y": 14.0}]}
  ],
  "corridors": [
    {"origin": [12.0, 12.5], "size": [3.0, 3.0]},
    {"origin": [35.0, 12.5], "size": [3.0, 3.0]},
    {"origin": [54.0, 12.5], "size": [3.0, 3.0]},
    {"origin": [79.0, 12.5], "size": [3.0, 3.0]},
    {"origin": [100.0, 12.5], "size": [3.0, 3.0]}
  ]
}
```

`patterns.json` (new rows)
```json
{ "patterns": [
  {"id": "crab_clack", "type": "fan", "count": 3, "spread_deg": 30, "aim": "aimed", "speed": 8.0, "range": 8.0, "size": "M", "damage_key": "clack", "trigger": "timer"},
  {"id": "eel_wake", "type": "line_drop", "emit_interval_ticks": 2, "emits": 5, "angles_rel_heading_deg": [150, -150], "aim": "heading", "speed": 3.0, "range": 3.5, "size": "S", "damage_key": "wake", "trigger": "ai_step"},
  {"id": "cantor_echo", "type": "echo", "delay_ticks": 20, "mode": "mirror_point", "trigger": "timer", "child": {"type": "fan", "count": 1, "spread_deg": 0, "aim": "aimed", "speed": 9.0, "range": 10.0, "size": "M", "damage_key": "bolt"}},
  {"id": "sentry_beam", "type": "beam", "beams": 1, "aim": "aimed", "sweep_deg": 0, "sweep_ticks": 10, "telegraph_ticks": 20, "length": 10.0, "width": 0.5, "tick_interval_ticks": 10, "damage_key": "beam", "trigger": "timer"},
  {"id": "seer_sweep", "type": "beam", "beams": 1, "aim": "aimed", "sweep_deg": 120, "sweep_ticks": 60, "telegraph_ticks": 30, "length": 12.0, "width": 0.7, "tick_interval_ticks": 10, "damage_key": "sweep", "trigger": "ai_step"},
  {"id": "seer_echo_fan", "type": "echo", "delay_ticks": 30, "mode": "mirror_point", "trigger": "ai_step", "child": {"type": "fan", "count": 5, "spread_deg": 50, "aim": "aimed", "speed": 7.5, "range": 11.0, "size": "M", "damage_key": "echo"}},
  {"id": "regent_sweep", "type": "beam", "beams": 2, "aim": "aimed", "alternate_dir": true, "sweep_deg": 90, "sweep_ticks": 50, "telegraph_ticks": 30, "length": 16.0, "width": 0.8, "tick_interval_ticks": 10, "damage_key": "p1_beam", "trigger": "timer"},
  {"id": "regent_echo_fan", "type": "echo", "delay_ticks": 30, "mode": "mirror_point", "trigger": "timer", "child": {"type": "fan", "count": 3, "spread_deg": 24, "aim": "aimed", "speed": 7.0, "range": 16.0, "size": "M", "damage_key": "p1_echo"}},
  {"id": "regent_walls", "type": "wall", "from_cycle": ["north", "west"], "spacing": 0.5, "gap_width": 3.0, "gap_min": 2.0, "gap_max": 25.0, "gap_step": 0.5, "gap_shift_max": 8.0, "telegraph_ticks": 20, "speed": 3.0, "range": 27.5, "size": "M", "one_hit_per_target": true, "damage_key": "p2_wall", "trigger": "timer"},
  {"id": "regent_tether", "type": "tether", "pairs": 1, "max_length": 9.0, "duration_ticks": 160, "tick_interval_ticks": 10, "min_living": 2, "damage_key": "p2_tether", "trigger": "timer"},
  {"id": "regent_echo_fan_p2", "type": "echo", "delay_ticks": 30, "mode": "mirror_point", "trigger": "timer", "child": {"type": "fan", "count": 3, "spread_deg": 24, "aim": "aimed", "speed": 7.0, "range": 16.0, "size": "M", "damage_key": "p2_echo"}},
  {"id": "regent_tide", "type": "hazard", "shape": "cell", "grid": [3, 3], "cell_size": 9.0, "placement": "grid_cells", "cells_per_wave": 3, "exclude_cells": [4], "max_edge_cells": 2, "no_repeat_prev": true, "telegraph_ticks": 30, "duration_ticks": 90, "tick_interval_ticks": 10, "damage_key": "p3_tide", "slow_pct": 25, "trigger": "timer"},
  {"id": "regent_eclipse", "type": "beam", "beams": 3, "aim": "aimed", "sweep_deg": 60, "sweep_ticks": 40, "telegraph_ticks": 40, "length": 16.0, "width": 0.8, "tick_interval_ticks": 10, "damage_key": "p3_beam", "trigger": "timer"},
  {"id": "regent_lens_fan", "type": "echo", "delay_ticks": 40, "mode": "points", "points": [[-11, -11], [11, -11], [-11, 11], [11, 11]], "trigger": "timer", "child": {"type": "fan", "count": 3, "spread_deg": 30, "aim": "aimed", "speed": 7.0, "range": 16.0, "size": "M", "damage_key": "p3_lens"}}
] }
```

`enemies.json` (new rows, with the trash, the elite and the boss). The Seer uses the Matron's leash rule from content §2.3, not `no_leash`: it doesn't leash while any eligible player is within 20 tiles, otherwise `leash` 16; `deaggro_radius` is 20.
```json
{ "enemies": [
  {"id": "gearclaw_crab", "name": "Gearclaw Crab", "rank": "normal", "base": {"hp": 200, "ward": 14, "contact": 24, "damage": {"clack": 18}}, "move_speed": 3.0, "radius": 0.5, "aggro_radius": 8, "deaggro_radius": 12, "leash": 16, "ai": {"type": "chase_hover", "pattern": "crab_clack", "fire_interval_ticks": 36}, "hover_radius": 4.0, "strafe_switch_ticks": 40},
  {"id": "lumen_eel", "name": "Lumen Eel", "rank": "normal", "base": {"hp": 80, "ward": 2, "contact": 20, "damage": {"wake": 12}}, "move_speed": 5.5, "radius": 0.35, "aggro_radius": 8, "deaggro_radius": 12, "leash": 16, "ai": {"type": "sequence", "steps": [{"action": "keep_range", "min": 4, "max": 6, "until": "ready"}, {"action": "telegraph", "ticks": 10, "fx": "lane"}, {"action": "dash", "speed": 11, "ticks": 10, "target": "locked_pos", "contact": true}, {"action": "fire", "pattern": "eel_wake"}, {"action": "wander", "ticks": 40}]}},
  {"id": "spyglass_sentry", "name": "Spyglass Sentry", "rank": "normal", "base": {"hp": 240, "ward": 10, "contact": 0, "damage": {"beam": 22}}, "move_speed": 0, "radius": 0.55, "aggro_radius": 10, "deaggro_radius": 14, "leash": 16, "ai": {"type": "rooted", "pattern": "sentry_beam", "fire_interval_ticks": 60}},
  {"id": "mirror_cantor", "name": "Mirror Cantor", "rank": "normal", "base": {"hp": 150, "ward": 6, "contact": 10, "damage": {"bolt": 20}}, "move_speed": 2.0, "radius": 0.45, "aggro_radius": 8, "deaggro_radius": 12, "leash": 16, "ai": {"type": "chase_hover", "pattern": "cantor_echo", "fire_interval_ticks": 50, "sidestep_tiles": 2, "sidestep_interval_ticks": 60}, "hover_radius": 7.0, "strafe_switch_ticks": 40},
  {"id": "glasswater_seer", "name": "Glasswater Seer", "rank": "elite", "base": {"hp": 1500, "ward": 16, "contact": 30, "damage": {"sweep": 20, "echo": 22}}, "move_speed": 1.5, "radius": 0.9, "aggro_radius": 12, "deaggro_radius": 20, "leash": 16, "ai": {"type": "sequence", "steps": [{"action": "keep_range", "min": 5, "max": 7, "until": "never"}, {"action": "wait", "ticks": 40}, {"action": "fire", "pattern": "seer_sweep"}, {"action": "wait", "ticks": 100}, {"action": "fire", "pattern": "seer_echo_fan"}, {"action": "wait", "ticks": 50}, {"action": "fire", "pattern": "seer_echo_fan"}, {"action": "wait", "ticks": 70}]}},
  {"id": "orrery_regent", "name": "the Orrery Regent", "rank": "boss", "party_scaling": "boss", "target_rule": "living_in_arena", "base": {"hp": 6000, "ward": 24, "contact": 45, "damage": {"p1_beam": 20, "p1_echo": 26, "p2_wall": 24, "p2_tether": 12, "p2_echo": 26, "p3_tide": 14, "p3_beam": 22, "p3_lens": 28}}, "move_speed": 1.5, "radius": 1.4, "aggro_radius": 18.0, "deaggro_radius": 26.0, "no_leash": true, "ai": {"type": "boss"}, "phases": [
    {"id": "p1", "hp_above": 0.66, "move_speed": 1.5, "move": "orbit_center", "orbit_radius": 5.0, "orbit_start_deg": 0, "orbit_dir": "cw", "loops": [{"pattern": "regent_sweep", "every_ticks": 120, "offset_ticks": 0}, {"pattern": "regent_echo_fan", "every_ticks": 40, "offset_ticks": 20}]},
    {"id": "t1", "transition": true, "ticks": 60, "invulnerable": true, "move_to": "center", "move_speed": 2.5, "cancel": ["beams", "walls", "echoes", "hazards", "tethers"]},
    {"id": "p2", "hp_above": 0.33, "loop_ticks": 240, "move_speed": 0, "move": "anchor_center", "loops": [{"pattern": "regent_walls", "every_ticks": 60, "offset_ticks": 0}, {"pattern": "regent_tether", "every_ticks": 240, "offset_ticks": 0}, {"pattern": "regent_echo_fan_p2", "every_ticks": 60, "offset_ticks": 30}]},
    {"id": "t2", "transition": true, "ticks": 80, "invulnerable": true, "move_to": "center", "move_speed": 2.5, "cancel": ["beams", "walls", "echoes", "hazards", "tethers"]},
    {"id": "p3", "hp_above": 0.0, "move_speed": 0, "move": "anchor_center", "enrage": {"timer_start": "seal", "after_ticks": 6000, "interval_mult": 0.8}, "loops": [{"pattern": "regent_tide", "every_ticks": 160, "offset_ticks": 0}, {"pattern": "regent_eclipse", "every_ticks": 160, "offset_ticks": 40}, {"pattern": "regent_lens_fan", "every_ticks": 50, "offset_ticks": 25}]}
  ]}
] }
```

`loot.json` (new `tables`). `found_portal_dungeon` is required on every loot table row that drops a portal (`found_portal_chance` > 0), with no default. The Seer row is `"sunken_orrery"`; the existing Matron row is `"hollowmere_vault"` (content §4.2, §5). `validate-data` rejects a portal-dropping row that leaves the field out, or that names a dungeon file that does not exist.

```json
{
  "tables": {
    "orrery_normal": {
      "item_chance": 0.04,
      "rolls": 1,
      "row": "normal"
    },
    "glasswater_seer": {
      "item_chance": 0.04,
      "rolls": 1,
      "row": "normal",
      "found_portal_chance": 0.15,
      "found_portal_dungeon": "sunken_orrery"
    },
    "orrery_regent": {
      "item_chance": 1.0,
      "rolls": 2,
      "row": "boss_deep",
      "m_extra_step": 25,
      "riftstone": {
        "yield_coef": 4,
        "deposit_coef": 5
      }
    }
  }
}
```

`scaling.json` (new key) and `wilds.json` (new elite)
```json
{
  "sigils": {
    "hollowmere_vault": {
      "price_coef": 150
    },
    "sunken_orrery": {
      "price_coef": 175
    }
  }
}
```
```json
{
  "elites": [
    {
      "enemy_id": "glasswater_seer",
      "ring": 4,
      "alive": 1,
      "respawn_ticks": 6000,
      "lairs": [
        {
          "r": 5,
          "angle_deg": 20
        },
        {
          "r": 15,
          "angle_deg": 140
        },
        {
          "r": 25,
          "angle_deg": 260
        }
      ],
      "announce": "The Seer's lamps gutter in the Hollow Heart."
    }
  ]
}
```

---

## 10. Integration with the vision and content docs
This file is a new document because other PRs are editing `vision.md` and `content-v0.1.md`. The wording below is now in those files (two dungeons, per-dungeon Sigils and prices, per-elite found portals, and the new pattern types including the `cell` hazard shape). Still to land in content:
- content §2.1 and §2.2: the Seer's lairs and stat row. Content §4.2: the Orrery's loot tables (the Regent uses the `boss_deep` row in this file's §7 and §9).

## 11. Claims
Small, independently mergeable issues. Each lists its own acceptance tests from §8. Nothing in this section needs a change to vision rules.

**Gameplay Engineer (sim, patterns, AI)**
- **GE-1 · `echo` pattern.** The pattern type, with both modes, the cancel rules and the schema entry, plus fixtures in Go and GDScript. Tests 15, 16. Also the Cantor and Seer data.
- **GE-2 · `beam` pattern.** The pattern type: the segment-and-radius hit test, the per-target interval, the telegraph and the cancel rules, plus fixtures. Tests 12, 22. Also the Sentry data. (The Seer's beam uses it too.)
- **GE-3 · `wall` pattern.** The row, the gap roll and shift, `one_hit_per_target`, plus fixtures. Tests 13, 14, 21.
- **GE-4 · `hazard` shape `cell`.** Grid placement and the cell-choice rule (the no-repeat and edge limits). Test 17.
- **GE-5 · `tether` mechanic.** Picking, damage, ending rules and the solo case. Test 18.
- **GE-6 · Trash enemies.** Crab, Eel, Sentry, Cantor, Seer: stats, AI types and `damage_key`s from §9. The trash needs a minimal `sequence` AI and `line_drop` (the Eel), not only the existing `chase_hover` and `rooted` AI. Test 5, 6.
- **GE-7 · Regent boss.** `orbit_center` movement, phases, loops, transitions with the `cancel` list, enrage in P3 and the HP golden values. Tests 1–4, 7, 19, 20.
- **GE-8 · Client telegraphs.** The wedge, the line, the gap markers on the edge, the shimmering cells, the tether line and the lens points. They need to read from ticks, not from timers.

**Server Engineer (host routing, drops, ledger)**
- **SE-1 · Second dungeon in routing.** Load `sunken_orrery.json`, key instances, entrances and lifetimes by dungeon id, with `B` from each dungeon's `base_level`. Add the dungeon choice to the portal board and `ListInstances`. Copy the Vault's host tests for rules 1–11 against the new file (test 23). The practice vault stays Hollowmere only.
- **SE-2 · Orrery Sigil.** The item, the vendor price from `scaling.json`, binding, `CONSUMED` tombstone, incident revert and ledger rows. A wrong-Sigil rejection. Tests 9, 10.
- **SE-3 · Portal board and rate limits.** One open portal per player and one 60 s cooldown across both dungeons.
- **SE-4 · Seer in the Wilds.** Lairs, one alive at a time, the 5 min respawn, the Hearth announcement and the 15% found-portal roll, with `dungeon_id` on the portal record. Test 11.
- **SE-5 · Loot tables.** `orrery_normal`, `glasswater_seer` and `orrery_regent` in `loot.json`, the extra-boss-roll rule, Riftstone yield and deposit, and the refund. Test 8.
- **SE-6 · Data validation.** Extend `validate-data.py` so a pattern's `type` must be one of the table, `found_portal_dungeon` is required on every portal-dropping row with no default and must name a dungeon file, and each dungeon's enemy ids resolve.

**Design (this PR's follow-ups).** The integration edits in §10 in a later docs PR, and the tuning checklist for the first playtest of both bosses.
