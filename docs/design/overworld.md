# Endless Realm: Overworld Progression (v0.1 content add-on)

Status: draft for review · Owner: Game Design · Audience: Gameplay Engineer, Server Engineer, QA · Depends on: [`vision.md`](vision.md), [`content-v0.1.md`](content-v0.1.md), [`dungeon-2.md`](dungeon-2.md), [`gear-tiers.md`](gear-tiers.md)

The Wilds stop at level 20 today (content §2.1). Gear-tiers §6.2 assumes a place to farm **at your own level**, at every level up to 5,000. This file adds that place without adding a single band by hand. It also adds the elites that feed both dungeons, and the rules for population, respawn and the Hearth gate.

`vision.md` stays the source of truth for every formula. This doc only adds the **Reach** idea, a few enemies and the layout rules, and it cites the rules it uses. All names are original. All numbers are starting values that Design can tune after playtests (vision §10). Units are as in content §0.1 (tiles, tiles/s, ticks at 20 Hz, degrees).

**Reach 0** keeps the geometry, existing rosters, level formula and golden values of today's Wilds. It also gains population scaling `f(n)`, the Briarhorn Stag and the Gravelamp Sexton, a 15-tile gate-free zone, and the surplus despawn rule. Every formula (vision §3, §4, §6), the portal rules, the gate cooldown and the banking rules stay as written.

---

## 1. Reaches: how the levels go on forever

A **Reach** is one copy of the four-ring Wilds map at a higher level. Reach `k` (`k ≥ 0`) has the same geometry as Reach 0, and every enemy in it is `20 × k` levels higher:

```
e(r)    = clamp(20 − floor(r / 6), 1, 20)          (content §2.1, unchanged)
E(k, r) = min(20 × k + e(r), E_MAX)                (E_MAX = 1,000,000, gear-tiers §5)
reach_of(E) = (E − 1) div 20
```

Everything else follows from `E` by the rules that already exist: `HP = baseHP × m(E)`, `T* = floor(E / 5)`, `killXP(E)`, `ceil(m(E))` Glint, and the normal row's tier offsets (vision §3, §4.2, §5). **No table in this file has a row per level.** Nothing needs a new band to reach T1000: `E = 5,000` is Reach 249, ring 4 (`r < 6`), and `T* = 1000`.

| Reach k | E range | T* range | Enemy HP × m(E) (lo–hi) | Normal-row tiers over the reach | Matron max HP at the top E (n = 1) |
|---|---|---|---|---|---|
| 0 | 1–20 | T0–T4 | ×1.00–×1.95 | T0–T6 | 2,730 |
| 1 | 21–40 | T4–T8 | ×2.00–×2.95 | T3–T10 | 4,130 |
| 2 | 41–60 | T8–T12 | ×3.00–×3.95 | T7–T14 | 5,530 |
| 10 | 201–220 | T40–T44 | ×11.00–×11.95 | T39–T46 | 16,730 |
| 49 | 981–1,000 | T196–T200 | ×50.00–×50.95 | T195–T202 | 71,330 |
| 249 | 4,981–5,000 | T996–T1,000 | ×250.00–×250.95 | T995–T1,002 | 351,330 |
| 49,999 | 999,981–1,000,000 | T199,996–T200,000 | ×50,000.00–×50,000.95 | T199,995–T200,002 | 70,001,330 |

(The last row is `E_MAX`. `k` never exceeds 49,999. The Matron column is `baseHP 1400 × m(E)`, rounded as in content §0.3.)

**Why this works with the existing rules**
- **Level sync doesn't apply in the Wilds** (`Le = Lp`, vision §3.2a), so a player is only ever as strong as their level and gear. Moving to a higher Reach is a choice, and the join rule in §5 makes it safe.
- **Over-level farming dies on its own.** The XP penalty is `clamp(1 − 0.05 × (Le − E), 0.1, 1)` (vision §3.4). A player at `Lp = 20k + 10` meets this in their own Reach:

| Ring | Lp − E | XP multiplier (highest-E to lowest-E enemy of the ring) |
|---|---|---|
| 1 | 5 to 9 | 0.75 to 0.55 |
| 2 | 0 to 4 | 1.00 to 0.80 |
| 3 | -5 to -1 | 1.00 to 1.00 |
| 4 | -10 to -6 | 1.00 to 1.00 |

  Ring 1 of your own Reach pays 55–75%, ring 2 pays 80–100%, rings 3 and 4 are on-level or above, and the Reach below pays at most 50%. Players move outward because that is where the XP is.
- **Under-level shortcuts are capped.** XP counts `E` only up to `Le + 10` (vision §3.4), so a low-level player in a high Reach can't jump levels.
- **Opened portals line up with Reaches.** An opened portal has `E = (B × M100 + 50) div 100` with `B = max(base level, Lp)` (vision §6). For a level-110 opener:

| M | Portal E | Reach of that E | T* |
|---|---|---|---|
| 0.50 | 55 | 2 | T11 |
| 0.75 | 83 | 4 | T16 |
| 1.00 | 110 | 5 | T22 |
| 1.25 | 138 | 6 | T27 |
| 1.50 | 165 | 8 | T33 |

  So M 1.00 is the opener's own Reach, M 0.50 is a farm for friends three Reaches down, and M 1.50 reaches three Reaches up.

## 2. Bands (rings) inside a Reach

Each Reach is a circle of **radius 120 tiles** (the ship size, content §2.1). The four rings are the bands. They keep the radii and levels of content §2.1.

| Band (ring) | Name (Verdant / Tidewrack) | r (tiles) | Level offset `e` | E in Reach k | Area (tiles²) | Live population | Tiles² per enemy | Mean spacing (tiles) |
|---|---|---|---|---|---|---|---|---|
| 1 | Saltreach Verge / Brinewash Verge | `90 ≤ r < 120` (r = 120 included) | 1–5 | `20k + 1` to `20k + 5` | 19,792 | 60 | 330 | 18.2 |
| 2 | Fernmoor / Sluice Moor | `60 ≤ r < 90` | 6–10 | `20k + 6` to `20k + 10` | 14,137 | 50 | 283 | 16.8 |
| 3 | Ashen Glade / Lamplit Shoals | `30 ≤ r < 60` | 11–15 | `20k + 11` to `20k + 15` | 8,482 | 40 | 212 | 14.6 |
| 4 | Hollow Heart / Drowned Heart | `0 ≤ r < 30` | 16–20 | `20k + 16` to `20k + 20` | 2,827 | 30 | 94 | 9.7 |

Rings are half-open intervals, except that `r = 120` belongs to ring 1, as in content §2.1. Biomes (§3) change the roster, never the geometry.

### 2.1 Placement
- **Normal enemies** spawn at a random walkable point in their ring, using the instance's PCG32. A spawn point must be at least **12 tiles** from every living player (content §2.1) and **3 tiles** from any living enemy that is not in its pack. A pack spawns as one group: each member within **2 tiles** of the pack's anchor point, which follows the rule above.
- **Gate-free zone:** nothing spawns within **15 tiles** of the Hearth gate (§5), so the arrival point is never a spawn camp.
- **Level on spawn:** an enemy's level is fixed when it spawns, from its spawn point (content §2.1). The Reach index is part of the formula above.
- **Elites** don't use random points. They spawn at **fixed lairs** given as `(r, angle)` in the data, with `angle` 0° = +X, clockwise (+Y is down; the gate is at 90°). A lair's level is `E(k, r)`. The elite table in §4 lists them.
- **Leash and de-aggro** are as in content §2.1 and §2.3: 16 tiles from spawn or into another ring.

### 2.2 Respawn and density
- **Respawn:** a dead normal enemy is replaced **20 s** after its death (400 ticks), by the placement rule above. This is content §2.1, unchanged.
- **Population is a target, not a count of spawns.** Each ring keeps `population × f(n)` live enemies, where `n` is the number of players currently in that Reach and `f(n) = min(4, 1 + floor(n / 8))`. The target is checked every tick and respawns fill it. Enemies above the target (when players leave) aren't removed while they are in combat. They despawn after **60 s** (1,200 ticks) with no player within 30 tiles.
- **Why scale population:** one Reach holds up to the lobby's player cap. A fixed 180 enemies would be thin for a full lobby, and the 12-tile rule would leave respawns waiting on crowded ground.

| Players in the Reach | f(n) | Normal enemies alive (rings 1–4 total) |
|---|---|---|
| 1–7 | ×1 | 180 |
| 8–15 | ×2 | 360 |
| 16–23 | ×3 | 540 |
| 24–50 | ×4 | 720 |

- **Elites do not scale with players.** Their number and respawn time are fixed (§4), so a bigger lobby doesn't make more portals. Group HP scaling (`n_peak`, vision §3.5) is unchanged and applies to every Reach.
- **Elite timers are deadlines.** Each elite's respawn is kept as a host-session deadline tick that starts when the **5 s loot window ends**: death tick + 100 + respawn ticks. It holds while a Reach sleeps (§5.2). The clock does not start at the moment of death (§4.2).

## 3. Rosters

A Reach uses one of two **biomes**, chosen by parity: **even `k` is Verdant, odd `k` is Tidewrack**. Verdant is the Wilds as they are today. Tidewrack reuses the Sunken Orrery's trash (dungeon-2 §2.1) and adds two new enemies, so the Orrery's teaching enemies are also what a player meets outward. Enemy stats don't change with the Reach: `E` does that (vision §3.2). The tables show base stats.

Both biomes share the same four ring boundaries and the same **elite lairs** (§4), because elites are the portal supply and the supply must not depend on parity.

### 3.1 Verdant (even Reaches)
Unchanged from content §2.1–§2.3. The values below are copied from the content §2.2 table. Damage values are the projectile numbers there. The Matron is in §4.

**Ring 1: Saltreach Verge** (`90 ≤ r < 120`, population 60)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Burrmite | 60 (packs of 3) | 60 | 0 | 8 | 10 | 3.5 | 0.35 | chase_hover, hover 3, `burr_spit` |
| Driftcap Spore | 40 | 90 | 2 | 0 | 12 | 0 (static) | 0.50 | rooted, `spore_ring` |

**Ring 2: Fernmoor** (`60 ≤ r < 90`, population 50)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Mossback Boar | 50 | 180 | 6 | 25 | 15 | 2.5 (10 charging) | 0.55 | keeps 5–7 tiles, charge, `boar_burst` |
| Reedling Slinger | 50 (packs of 2) | 100 | 3 | 6 | 14 | 3.0 | 0.40 | kites at 6 tiles, `reed_volley` |

**Ring 3: Ashen Glade** (`30 ≤ r < 60`, population 40)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Cinderwisp | 55 (packs of 2) | 110 | 4 | 10 | 10 | 5.0 | 0.35 | orbits at 4, `wisp_spiral` |
| Gloomlantern Sentinel | 45 | 260 | 10 | 15 | 18 ring / 20 fan | 1.2 | 0.60 | approach to 5, `lantern_ring` / `lantern_fan` |

**Ring 4: Hollow Heart** (`0 ≤ r < 30`, population 30)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Thornwing Harrier | 70 | 160 | 8 | 20 | 16 | 4.0 (12 diving) | 0.45 | circles at 6, dives, `harrier_quills` |
| Gloomlantern Sentinel | 30 | 260 | 10 | 15 | 18 ring / 20 fan | 1.2 | 0.60 | approach to 5, `lantern_ring` / `lantern_fan` |

### 3.2 Tidewrack (odd Reaches)
Existing rows come from dungeon-2 §2.1 and are owned by that doc's data. The Brine Skitter and the Undertow Hulk are new.

**Ring 1: Brinewash Verge** (`90 ≤ r < 120`, population 60)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Brine Skitter | 60 (packs of 4) | 50 | 0 | 8 | 9 | 4.0 | 0.3 | chase_hover, hover 2.5, `skitter_spit` |
| Lumen Eel | 40 | 80 | 2 | 20 | 12 (wake) | 5.5 (11 dashing) | 0.35 | dart + `eel_wake` |

**Ring 2: Sluice Moor** (`60 ≤ r < 90`, population 50)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Mirror Cantor | 50 | 150 | 6 | 10 | 20 | 2.0 | 0.45 | chase_hover, hover 7, `cantor_echo` |
| Gearclaw Crab | 50 | 200 | 14 | 24 | 18 | 3.0 | 0.50 | chase_hover, hover 4, `crab_clack` |

**Ring 3: Lamplit Shoals** (`30 ≤ r < 60`, population 40)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Spyglass Sentry | 50 | 240 | 10 | 0 | 22 (beam) | 0 (static) | 0.55 | rooted, `sentry_beam` |
| Undertow Hulk | 50 | 240 | 12 | 30 | 22 | 1.0 | 0.65 | chase_hover, hover 4, `hulk_surge` |

**Ring 4: Drowned Heart** (`0 ≤ r < 30`, population 30)

| Enemy | Spawn weight | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|---|
| Gearclaw Crab | 40 | 200 | 14 | 24 | 18 | 3.0 | 0.50 | chase_hover, hover 4, `crab_clack` |
| Mirror Cantor | 30 | 150 | 6 | 10 | 20 | 2.0 | 0.45 | chase_hover, hover 7, `cantor_echo` |
| Undertow Hulk | 30 | 240 | 12 | 30 | 22 | 1.0 | 0.65 | chase_hover, hover 4, `hulk_surge` |

**Brine Skitter** (a quick, flat crab that skitters in packs of 4)
- AI: wanders at 1.5 tiles/s. On aggro it closes to 2.5 tiles and strafes, switching direction every 1.5 s. Aggro radius 8.
- `skitter_spit`: 1 aimed bullet, speed 6.5, range 5.5, size S, 9 damage, every 1.4 s.

**Undertow Hulk** (a barnacled giant that wades slowly)
- AI: walks at 1.0 tile/s and hovers 4 tiles from the target. Aggro radius 8.
- `hulk_surge`: a ring of 10 bullets (36° apart), rotated +18° on each new ring (this pattern's own volley count), speed 4.5, range 8, size M, 22 damage, every 2.5 s.

**Time-to-kill check** (the content §1.4 method: a solo player with on-level gear, hit rates 60/80/70%, per-hit half-up rounding), over `E ∈ {1, 3, 5, 6, 10, 11, 15, 16, 20, 100, 1000, 5000}`:

| Enemy | Solo TTK range (all three classes, all levels) | Target (content §1.4) |
|---|---|---|
| Brine Skitter | 0.7–0.9 s | 1–5 s |
| Undertow Hulk | 3.6–4.9 s | 1–5 s |
| Briarhorn Stag | 20.0–28.5 s | 20–30 s |
| Gravelamp Sexton | 21.6–29.5 s | 20–30 s |

The TTK stays inside its target at every level, so a Reach feels the same at E 20 and at E 5,000 (vision §4.1).

## 4. Elites and portal drops

Portal chance is set **per elite** (vision §6). Every elite is `rank: elite`, uses the `normal` tier row for its own item drop (content §4.2), and **every row that drops a portal names its dungeon in `found_portal_dungeon`. There is no default** (content §4.2). There is no world boss in v0.1, so the overworld uses no `boss` row.

| Elite | baseHP | Ward | Contact | Projectile | Move | Radius | AI and patterns |
|---|---|---|---|---|---|---|---|
| Briarhorn Stag | 1400 | 10 | 28 | 20 / 22 | 1.8 | 0.8 | chase_hover, hover 5, `stag_antlers` / `stag_hoofbeat` |
| Gravelamp Sexton | 1450 | 12 | 30 | 16 / 22 | 1.4 | 0.85 | chase_hover, hover 5, `sexton_embers` / `sexton_toll` |
| Mirebell Matron | 1400 | 15 | 30 | 16 spiral / 22 fan | 1.5 | 0.90 | slow chase, `matron_tolling` / `matron_peal` |
| Glasswater Seer | 1500 | 16 | 30 | 20 sweep / 22 echo | 1.5 | 0.90 | sequence, `seer_sweep` / `seer_echo_fan` |
All four use the elite XP rule (×5) and the Glint rule `ceil(m(E))` (vision §3.4, §5). The Stag and the Sexton are new. The Matron's and the Seer's numbers are in content §2.2 and dungeon-2 §6.1.

**Briarhorn Stag** (a broad-antlered stag with briar in its crown): ring 2, 3 lairs at `(r, angle)` = (62, 30°), (75, 150°) and (88, 270°), levels `e` = 10, 8 and 6. Two are alive at a time, at 2 of the 3 lairs. A hunter runs the sequence `stag_antlers` (a fan of 5 bullets, 60° spread, aimed, speed 7, range 9, size M, 20 damage) every 1.8 s, with `stag_hoofbeat` (a ring of 12, rotated +15° each time this pattern fires, on its own volley count, not the shared antlers-and-hoofbeat count, speed 5, range 9, size M, 22 damage) in place of every third fan. Announcement: "Antlers rattle in the Fernmoor."

**Gravelamp Sexton** (a gravedigger who carries a lit lamp on a pole): ring 3, 2 lairs at (36, 210°) and (54, 330°), levels `e` = 14 and 11. Two alive. `sexton_embers` (a 2-arm spiral, 1 bullet per arm every 0.2 s for 3.0 s, aim locked at the first emit, then +20° per emit from that angle, speed 4, range 8, size S, 16 damage) alternates with `sexton_toll` (a ring of 10, rotated +18° each time this pattern fires, on its own volley count, speed 5, range 9, size M, 22 damage). Announcement: "A lamp is lit in the Ashen Glade."

**Mirebell Matron** (existing, content §2.1–§2.3): ring 4, 4 lairs at `(r, angle)` = (5, 200°), (10, 290°), (21, 80°) and (28, 350°), levels `e` = 20, 19, 17 and 16. Two are alive at a time, at 2 of the 4 lairs. Stats and patterns stay as in content §2.2–§2.3. Announcement: "The Matron's bells ring in the Hollow Heart."

**Glasswater Seer** (existing, dungeon-2 §6.1): ring 4, 3 lairs at (5, 20°), (15, 140°) and (25, 260°), levels `e` = 20, 18 and 16. One alive. Stats and patterns stay as in dungeon-2 §6.1. Announcement: "The Seer's lamps gutter in the Hollow Heart."

**Elite rows**

| Elite | Ring | Respawn | Alive | Portal chance | Dungeon | Lairs |
|---|---|---|---|---|---|---|
| Briarhorn Stag | 2 | 3 min (3,600 ticks) | 2 | 10% | `hollowmere_vault` | 3 (above) |
| Gravelamp Sexton | 3 | 4 min (4,800 ticks) | 2 | 6% | `sunken_orrery` | 2 (above) |
| Mirebell Matron | 4 | 4 min (4,800 ticks) | 2 | 10% | `hollowmere_vault` | 4: (5, 200°), (10, 290°), (21, 80°), (28, 350°) |
| Glasswater Seer | 4 | 5 min (6,000 ticks) | 1 | 15% | `sunken_orrery` | 3: (5, 20°), (15, 140°), (25, 260°) |

### 4.1 The level of the portal
A found portal has M = 1.00, no deposit and no opener. Its base level is `B = max(dungeon base level, elite level)` (vision §6), so `E = B`. In Reach 0 a low-level elite lifts to the dungeon's base level (10 for the Vault, 20 for the Orrery), and from Reach 1 on the portal always matches the Reach, with no further rules:

| Elite | Dungeon | E of its portal, Reach 0 | Reach 1 | Reach 249 |
|---|---|---|---|---|
| Briarhorn Stag | `hollowmere_vault` | 10 | 26–30 | 4,986–4,990 |
| Gravelamp Sexton | `sunken_orrery` | 20 | 31–34 | 4,991–4,994 |
| Mirebell Matron | `hollowmere_vault` | 16–20 | 36–40 | 4,996–5,000 |
| Glasswater Seer | `sunken_orrery` | 20 | 36–40 | 4,996–5,000 |

The Reach 0 numbers are the same as today for the Matron (E 16–20) and the Seer (E 20). The Stag gives the first Vault portal at E 10 to a player in ring 2, and the Sexton gives the Orrery at E 20 to a player in ring 3. The join floor (vision §6.1 rule 2) still applies: a level-11 player can enter the E-20 Orrery (`Lp ≥ 10`).

### 4.2 Time to the first portal
The model (a script, `fixed seed 1`, 60,000 runs each; the results are means):
- The hunter works one ring, or both rings 4 elites together. A hunter reaches the fresh Reach with every elite alive.
- **Solo:** 20 s to walk to the next available elite, 25 s to kill it (the content §1.4 elite target) plus 5 s to loot. If none is up, the hunter waits at the nearest one.
- **Party of 8:** 30 s to walk (regrouping). Elite HP is ×5.2 at 8 players (vision §3.5) against about ×6 damage (8 players at 75% efficiency), so a kill takes `25 × 5.2 / 6 = 21.7` s plus 5 s to loot.
- Every kill rolls the portal chance once. The first success ends the run. The world rate is `alive × 3,600 / (respawn + 25) × chance` per hour, if every elite is killed the moment it spawns.
- **Respawn clock:** it starts when the 5 s loot window ends (100 ticks after death). The means in the table use this.

| Elite row | Ring | Tier row | Dungeon | Chance | Supply | World rate, portals/h | Solo: mean min / done by 30 min | Party of 8: mean min / done by 30 min |
|---|---|---|---|---|---|---|---|---|
| Briarhorn Stag | 2 | `normal` | `hollowmere_vault` | 10% | 2 alive, 3 min respawn | 3.51 (one per 17.1 min) | 16.1 / 85% | 16.1 / 85% |
| Gravelamp Sexton | 3 | `normal` | `sunken_orrery` | 6% | 2 alive, 4 min respawn | 1.63 (one per 36.8 min) | 35.5 / 58% | 35.2 / 58% |
| Mirebell Matron | 4 | `normal` | `hollowmere_vault` | 10% | 2 alive, 4 min respawn | 2.72 (one per 22.1 min) | 20.4 / 77% | 20.3 / 77% |
| Glasswater Seer | 4 | `normal` | `sunken_orrery` | 15% | 1 alive, 5 min respawn | 1.66 (one per 36.1 min) | 32.0 / 62% | 31.8 / 62% |
| Matron + Seer (a ring 4 hunter works both) | 4 | `normal` | both | | | | 12.7 / 90% | 12.9 / 90% |

How to read it:
- **Portals are limited by respawn timers, not by kill speed.** A party of 8 finds its first portal at the same time as a solo player, within a fraction of a minute. That is intended: it means a bigger lobby doesn't make more portals (vision §6, and it keeps the economy flat). **Each portal serves the whole party**, so supply per player is 8× better in a party.
- A **ring 2 hunter** gets the first Vault portal in about 16 min. A ring 4 hunter working both elites gets one in about 13 min.
- The **Orrery is scarcer** than the Vault, on purpose. Seer vs Matron is about **1.6×** (exact **1.57×**, from the solo means 32.0 / 20.4 min; dungeon-2 §6.2 is this comparison). Stag vs Sexton is about **2.2×** (exact **2.20×**, from the solo means 35.5 / 16.1 min).
- The Vault's world supply in Reach 0 is two sources. A player in ring 2 and one in ring 4 hunt different elites, so they don't compete.

### 4.3 Loot rows
No new tier row is needed. The `normal` row (T*−1, T*, T*+1, T*+2 at 25/65/9/1) applies at every `E` (gear-tiers §4.1). All elites use it and all normal enemies use `wilds_normal`. The `boss` and `boss_deep` rows stay dungeon-only. Weights, slot weights and the 4% item chance are unchanged (content §4.2).

## 5. The Hearth, the Gate and the Reach Board

**One gate, one board.** The Hearth keeps its single two-way gate (content §2.1). It now leads to the **character's selected Reach**.
- **The board.** A **Reach Board** stands in the Hearth, next to the portal board. It is a sixth Hearth landmark kind, `reach_board`, at (4.5, 11.0), radius 1.2, label "Reach Board". The `data/hearth.json` row and the schema entry are added by S-OW2 and G-OW3; this file does not edit those files. A character picks a Reach `k` from it. The pick is stored per character and changes **only in the Hearth**, like the class (content §1). The default is `k = (Lp − 1) div 20`, the Reach that contains the character's level.
- **Who can pick what:** the portal join rule (vision §6.1 rule 2) with `E = 20k + 1`, the lowest E of that Reach. Players with `Lp < 0.5 × E` can't pick it, and players with `Lp < E − 10` get the confirm dialog. Anyone can pick a lower Reach. Hardcore characters use the hardcore Reach instances (vision §7.3).
- **The gate in a Reach.** Every Reach has the gate on its south edge at `(0, 120)` (angle 90°). A character arrives **4 tiles inside**, at `(0, 116)`. Crossing back puts them in the Hearth, which is a banking event (vision §7.1). **The 5 s gate cooldown** is per character across all crossings, whatever the Reach (content §2.1). Enemies can't follow through the gate.
- **Moving between Reaches** goes through the Hearth and the board. There is no door between two Reaches.
- **Dungeon portals** (opened or found) are unchanged. A portal's exit goes to the Hearth, as today.

### 5.1 Deaths and lingers
A death or a disconnect in a Reach follows the existing rules: a Standard death respawns in the Hearth (vision §7.2) and a link loss lingers 5 s in the Reach, then the character is placed in the Hearth (vision §7.3). The Reach selection is kept.

### 5.2 Instances and sleep
- **Reach 0** is created with the lobby and lives as long as it does (as the Wilds do today).
- **Reach `k ≥ 1`** is created when a character first crosses into it. It **sleeps** 6 min (7,200 ticks) after the last character leaves: the simulation stops and the population is dropped, and it is rebuilt full on the next entry. Elite deadlines (§2.2) are kept and applied on wake.
- Each Reach and mode (Standard or Hardcore) is a separate instance. The lobby's player cap applies per lobby, not per Reach.

## 6. Data (JSON)
These blocks follow the schemas in content §5. They are validated against today's `patterns`, `enemies` and `loot` schemas by merging them into copies of those files. `wilds.json` is a **new file and needs a new schema** (claim G-OW2).

`patterns.json` (new rows)
```json
{
 "patterns": [
  {
   "id": "skitter_spit",
   "type": "fan",
   "count": 1,
   "spread_deg": 0,
   "aim": "aimed",
   "speed": 6.5,
   "range": 5.5,
   "size": "S",
   "damage_key": "spit",
   "trigger": "timer"
  },
  {
   "id": "hulk_surge",
   "type": "ring",
   "count": 10,
   "aim": "fixed",
   "start_angle_deg": 0,
   "rotate_per_fire_deg": 18,
   "speed": 4.5,
   "range": 8.0,
   "size": "M",
   "damage_key": "surge",
   "trigger": "timer"
  },
  {
   "id": "stag_antlers",
   "type": "fan",
   "count": 5,
   "spread_deg": 60,
   "aim": "aimed",
   "speed": 7.0,
   "range": 9.0,
   "size": "M",
   "damage_key": "antlers",
   "trigger": "timer"
  },
  {
   "id": "stag_hoofbeat",
   "type": "ring",
   "count": 12,
   "aim": "fixed",
   "start_angle_deg": 0,
   "rotate_per_fire_deg": 15,
   "speed": 5.0,
   "range": 9.0,
   "size": "M",
   "damage_key": "hoofbeat",
   "trigger": "timer"
  },
  {
   "id": "sexton_embers",
   "type": "spiral",
   "arms": 2,
   "emit_interval_ticks": 4,
   "rotate_per_emit_deg": 20,
   "duration_ticks": 60,
   "aim": "aimed",
   "start_angle_deg": 0,
   "speed": 4.0,
   "range": 8.0,
   "size": "S",
   "damage_key": "embers",
   "trigger": "timer"
  },
  {
   "id": "sexton_toll",
   "type": "ring",
   "count": 10,
   "aim": "fixed",
   "start_angle_deg": 0,
   "rotate_per_fire_deg": 18,
   "speed": 5.0,
   "range": 9.0,
   "size": "M",
   "damage_key": "toll",
   "trigger": "timer"
  }
 ]
}
```

`enemies.json` (new rows)
```json
{
 "enemies": [
  {
   "id": "brine_skitter",
   "name": "Brine Skitter",
   "rank": "normal",
   "base": {
    "hp": 50,
    "ward": 0,
    "contact": 8,
    "damage": {
     "spit": 9
    }
   },
   "move_speed": 4.0,
   "radius": 0.3,
   "aggro_radius": 8.0,
   "deaggro_radius": 12.0,
   "leash": 16.0,
   "ai": {
    "type": "chase_hover",
    "pattern": "skitter_spit",
    "fire_interval_ticks": 28
   },
   "hover_radius": 2.5,
   "strafe_switch_ticks": 30,
   "wander_speed": 1.5
  },
  {
   "id": "undertow_hulk",
   "name": "Undertow Hulk",
   "rank": "normal",
   "base": {
    "hp": 240,
    "ward": 12,
    "contact": 30,
    "damage": {
     "surge": 22
    }
   },
   "move_speed": 1.0,
   "radius": 0.65,
   "aggro_radius": 8.0,
   "deaggro_radius": 12.0,
   "leash": 16.0,
   "ai": {
    "type": "chase_hover",
    "pattern": "hulk_surge",
    "fire_interval_ticks": 50
   },
   "hover_radius": 4.0,
   "strafe_switch_ticks": 60
  },
  {
   "id": "briarhorn_stag",
   "name": "Briarhorn Stag",
   "rank": "elite",
   "base": {
    "hp": 1400,
    "ward": 10,
    "contact": 28,
    "damage": {
     "antlers": 20,
     "hoofbeat": 22
    }
   },
   "move_speed": 1.8,
   "radius": 0.8,
   "aggro_radius": 12.0,
   "deaggro_radius": 20.0,
   "leash": 16.0,
   "ai": {
    "type": "chase_hover",
    "pattern": "stag_antlers",
    "alt_pattern": "stag_hoofbeat",
    "alt_every_cycles": 3,
    "fire_interval_ticks": 36
   },
   "hover_radius": 5.0,
   "strafe_switch_ticks": 40
  },
  {
   "id": "gravelamp_sexton",
   "name": "Gravelamp Sexton",
   "rank": "elite",
   "base": {
    "hp": 1450,
    "ward": 12,
    "contact": 30,
    "damage": {
     "embers": 16,
     "toll": 22
    }
   },
   "move_speed": 1.4,
   "radius": 0.85,
   "aggro_radius": 12.0,
   "deaggro_radius": 20.0,
   "leash": 16.0,
   "ai": {
    "type": "chase_hover",
    "pattern": "sexton_embers",
    "alt_pattern": "sexton_toll",
    "alt_every_cycles": 2,
    "fire_interval_ticks": 50
   },
   "hover_radius": 5.0,
   "strafe_switch_ticks": 40
  }
 ]
}
```

`loot.json` (new `tables`; `matron` stays as it is, and the Seer's row `glasswater_seer` is dungeon-2's)
```json
{
 "tables": {
  "briarhorn_stag": {
   "item_chance": 0.04,
   "rolls": 1,
   "row": "normal",
   "found_portal_chance": 0.1,
   "found_portal_dungeon": "hollowmere_vault"
  },
  "gravelamp_sexton": {
   "item_chance": 0.04,
   "rolls": 1,
   "row": "normal",
   "found_portal_chance": 0.06,
   "found_portal_dungeon": "sunken_orrery"
  }
 }
}
```

`data/wilds.json` (new file; the Matron and the Seer are listed here so the whole elite set is in one place)
```json
{
 "reach": {
  "e_per_reach": 20,
  "e_max": 1000000,
  "gate": {
   "x": 0.0,
   "y": 120.0,
   "arrival": [
    0.0,
    116.0
   ],
   "spawn_free_radius": 15.0
  },
  "radius": 120.0,
  "idle_close_ticks": 7200,
  "join_floor": {
   "numer": 1,
   "denom": 2
  },
  "population_scale": [
   {
    "from_players": 0,
    "mult": 1
   },
   {
    "from_players": 8,
    "mult": 2
   },
   {
    "from_players": 16,
    "mult": 3
   },
   {
    "from_players": 24,
    "mult": 4
   }
  ],
  "surplus_despawn_ticks": 1200,
  "respawn_ticks": 400,
  "respawn_min_player_distance": 12.0,
  "pack_radius": 2.0,
  "min_enemy_spacing": 3.0
 },
 "biomes": [
  {
   "id": "verdant",
   "reach_parity": 0,
   "rings": [
    {
     "ring": 1,
     "name": "Saltreach Verge",
     "r_min": 90.0,
     "r_max": 120.0,
     "population": 60,
     "roster": [
      {
       "enemy_id": "burrmite",
       "w": 60,
       "pack": 3
      },
      {
       "enemy_id": "driftcap_spore",
       "w": 40
      }
     ]
    },
    {
     "ring": 2,
     "name": "Fernmoor",
     "r_min": 60.0,
     "r_max": 90.0,
     "population": 50,
     "roster": [
      {
       "enemy_id": "mossback_boar",
       "w": 50
      },
      {
       "enemy_id": "reedling_slinger",
       "w": 50,
       "pack": 2
      }
     ]
    },
    {
     "ring": 3,
     "name": "Ashen Glade",
     "r_min": 30.0,
     "r_max": 60.0,
     "population": 40,
     "roster": [
      {
       "enemy_id": "cinderwisp",
       "w": 55,
       "pack": 2
      },
      {
       "enemy_id": "gloomlantern_sentinel",
       "w": 45
      }
     ]
    },
    {
     "ring": 4,
     "name": "Hollow Heart",
     "r_min": 0.0,
     "r_max": 30.0,
     "population": 30,
     "roster": [
      {
       "enemy_id": "thornwing_harrier",
       "w": 70
      },
      {
       "enemy_id": "gloomlantern_sentinel",
       "w": 30
      }
     ]
    }
   ]
  },
  {
   "id": "tidewrack",
   "reach_parity": 1,
   "rings": [
    {
     "ring": 1,
     "name": "Brinewash Verge",
     "r_min": 90.0,
     "r_max": 120.0,
     "population": 60,
     "roster": [
      {
       "enemy_id": "brine_skitter",
       "w": 60,
       "pack": 4
      },
      {
       "enemy_id": "lumen_eel",
       "w": 40
      }
     ]
    },
    {
     "ring": 2,
     "name": "Sluice Moor",
     "r_min": 60.0,
     "r_max": 90.0,
     "population": 50,
     "roster": [
      {
       "enemy_id": "mirror_cantor",
       "w": 50
      },
      {
       "enemy_id": "gearclaw_crab",
       "w": 50
      }
     ]
    },
    {
     "ring": 3,
     "name": "Lamplit Shoals",
     "r_min": 30.0,
     "r_max": 60.0,
     "population": 40,
     "roster": [
      {
       "enemy_id": "spyglass_sentry",
       "w": 50
      },
      {
       "enemy_id": "undertow_hulk",
       "w": 50
      }
     ]
    },
    {
     "ring": 4,
     "name": "Drowned Heart",
     "r_min": 0.0,
     "r_max": 30.0,
     "population": 30,
     "roster": [
      {
       "enemy_id": "gearclaw_crab",
       "w": 40
      },
      {
       "enemy_id": "mirror_cantor",
       "w": 30
      },
      {
       "enemy_id": "undertow_hulk",
       "w": 30
      }
     ]
    }
   ]
  }
 ],
 "elites": [
  {
   "enemy_id": "briarhorn_stag",
   "ring": 2,
   "alive": 2,
   "respawn_ticks": 3600,
   "lairs": [
    {
     "r": 62.0,
     "angle_deg": 30
    },
    {
     "r": 75.0,
     "angle_deg": 150
    },
    {
     "r": 88.0,
     "angle_deg": 270
    }
   ],
   "announce": "Antlers rattle in the Fernmoor."
  },
  {
   "enemy_id": "gravelamp_sexton",
   "ring": 3,
   "alive": 2,
   "respawn_ticks": 4800,
   "lairs": [
    {
     "r": 36.0,
     "angle_deg": 210
    },
    {
     "r": 54.0,
     "angle_deg": 330
    }
   ],
   "announce": "A lamp is lit in the Ashen Glade."
  },
  {
   "enemy_id": "mirebell_matron",
   "ring": 4,
   "alive": 2,
   "respawn_ticks": 4800,
   "lairs": [
    {
     "r": 5.0,
     "angle_deg": 200
    },
    {
     "r": 10.0,
     "angle_deg": 290
    },
    {
     "r": 21.0,
     "angle_deg": 80
    },
    {
     "r": 28.0,
     "angle_deg": 350
    }
   ],
   "announce": "The Matron's bells ring in the Hollow Heart."
  },
  {
   "enemy_id": "glasswater_seer",
   "ring": 4,
   "alive": 1,
   "respawn_ticks": 6000,
   "lairs": [
    {
     "r": 5.0,
     "angle_deg": 20
    },
    {
     "r": 15.0,
     "angle_deg": 140
    },
    {
     "r": 25.0,
     "angle_deg": 260
    }
   ],
   "announce": "The Seer's lamps gutter in the Hollow Heart."
  }
 ]
}
```

## 7. Acceptance tests (golden values)
**Levels and Reaches**
1. `E(k, r)`: `E(0, 0) = 20`; `E(0, 89.9) = 6`; `E(0, 90) = 5`; `E(1, 119.9) = 21`; `E(1, 0) = 40`; `E(249, 0) = 5,000`, `T* = 1000`; `E(49,999, 0) = 1,000,000`; and a request for `k = 50,000` is clamped to `E_MAX`.
2. `reach_of`: 1 → 0, 20 → 0, 21 → 1, 100 → 4, 5,000 → 249, 1,000,000 → 49,999.
3. Opened portal for a level-110 opener: M 0.50 → E 55 (Reach 2), 0.75 → E 83 (Reach 4), 1.00 → E 110 (Reach 5), 1.25 → E 138 (Reach 6), 1.50 → E 165 (Reach 8).
4. Reach Board: `Lp = 11` can pick Reach 1 (`E_lo = 21`, `2 × 11 ≥ 21`); `Lp = 10` can't (`2 × 10 < 21`) and is refused (the error name is the SE's choice); `Lp = 25` picking Reach 2 (`E_lo = 41`) gets the confirm dialog (`25 < 41 − 10`). The default for `Lp = 1, 20, 21, 5,000` is Reach 0, 0, 1, 249.

**Stats** (`HP = (baseHP × m100(E) × s100(n) + 5000) div 10000`, normal-enemy curve)

| Enemy | E 6, n = 1 | E 21, n = 1 | E 100, n = 8 | E 5,000, n = 1 |
|---|---|---|---|---|
| Brine Skitter | 63 | 100 | 1,547 | 12,548 |
| Undertow Hulk | 300 | 480 | 7,426 | 60,228 |
| Briarhorn Stag | 1,750 | 2,800 | 43,316 | 351,330 |
| Gravelamp Sexton | 1,813 | 2,900 | 44,863 | 363,878 |

5. Every enemy in `wilds.json` resolves to an `enemies.json` id, every pattern and `damage_key` resolves (content §5), and each ring's roster weights sum to 100.
6. Each lair is inside its ring, at least 15 tiles from the gate, and its `E(0, r)` matches the table in §4.

**Population and respawn**
7. With 7 players in a Reach, 180 normal enemies are alive across the 4 rings (60, 50, 40, 30). With 8 → 360, 16 → 540, 24 and more → 720. Ring 1 at `n = 8` has 120.
8. A normal enemy that dies at tick `t` is replaced at tick `t + 400`, at a point at least 12 tiles from every living player, 3 tiles from other enemies and 15 from the gate. A pack of 4 spawns within 2 tiles of its anchor.
9. After a drop from `n = 24` to `n = 1`, engaged enemies above the target stay, and unengaged ones despawn 1,200 ticks after the last player was within 30 tiles.
10. An elite killed at tick `t` is back at `t + 100 + respawn_ticks` (the 5 s loot window, then the respawn clock), also if the Reach slept in between. Elites don't change with `n`.

**Portals**
11. A found portal has `M100 = 100`, no deposit and no opener. Stag at its lair (62, 30°) in Reach 0 gives `B = max(10, 10) = 10`, `E = 10`. In Reach 1 the same lair gives `E = 30`. Sexton at (36, 210°): Reach 0 → `B = max(20, 14) = 20`, Reach 1 → `E = 34`.
12. Every loot row with `found_portal_chance > 0` has `found_portal_dungeon` set to an existing dungeon. A row without it, or with an unknown id, fails `validate-data` (content §5).
13. The time model of §4.2, run with the stated assumptions and seed, reproduces the table means within ±0.3 min. The tests assert the rates `alive × 3,600 / (respawn + 25) × chance`: Stag 3.51, Sexton 1.63, Matron 2.72 and Seer 1.66 per hour.

**Gate**
14. The gate takes a character to its selected Reach at `(0, 116)`. A second crossing within 100 ticks is refused in either direction. Changing the selected Reach outside the Hearth is refused.

## 8. Integration
This file is new because other PRs edit `vision.md` and `content-v0.1.md`. The later docs PR needs these changes, **none of which changes a formula**:
- vision §1 step 2 now points here (Reaches replace the old "top ring = base level 20 in v0.1" cap; decided in §10). content §2.1 still describes the four rings, which are Reach 0 of that set.
- vision §6 found portals: add the Briarhorn Stag (10%, Vault) and the Gravelamp Sexton (6%, Orrery).
- content §2.1 population note: the `f(n)` rule, and §2.2 for the new enemies.
- content §5 data list: `wilds.json` and its schema.
- content §3.5 / §4.2, dungeon-2 §6.1–§6.2 and onboarding beat 11 previously described the Vault portal as Matron-only at E 16–20 / `Lp ≥ 8`. The Stag adds a Vault portal source at **E 10 / `Lp ≥ 5`**. Those lines are updated in this follow-up. The practice vault stays the guaranteed first dungeon in the first 10 minutes.

## 9. Claims
| ID | Owner | Scope | Deps |
|---|---|---|---|
| G-OW1 | GE | **Enemies and patterns:** Brine Skitter, Undertow Hulk, Briarhorn Stag, Gravelamp Sexton (§6 JSON), the six patterns, `make data-validate` clean, a golden HP test (§7 table). | none |
| G-OW2 | GE | **`data/wilds.json` and `wilds.schema.json`:** rings, biomes, population, `f(n)`, lairs, elite rows. Checks in tests 5 and 6, and a `client/data/` copy. | G-OW1 |
| G-OW3 | GE | **Client:** Reach label and ring names in the HUD, a Reach Board screen in the Hearth (list of Reaches, the default and the join-floor refusal), biome look for Tidewrack. | S-OW2 |
| G-OW4 | GE | **Tidewrack roster** in the spawn tables, using the Orrery trash from dungeon-2 GE-6. | G-OW2, dungeon-2 GE-6 |
| S-OW1 | SE | **Reach instances:** the `E(k, r)` formula with the `E_MAX` clamp, lazy creation, a 7,200-tick sleep, per mode, Reach 0 persistent. Tests 1, 2. | G-OW2 |
| S-OW2 | SE | **Reach Board and gate target:** the per-character selected Reach (changed only in the Hearth), the default, rule 2 with `E_lo`, the arrival point and the shared 5 s gate cooldown. Tests 3, 4, 14. | S-OW1 |
| S-OW3 | SE | **Spawner:** ring populations with `f(n)`, placement rules (12 / 3 / 15 tiles, packs), the 20 s respawn, the despawn rule, elite lairs and deadline timers, Hearth announcements. Tests 7–10. | S-OW1, G-OW2 |
| S-OW4 | SE | **Portal drops:** a per-enemy loot table key (`loot_table` on an enemy, replacing the single `elite` rank mapping), the two new tables, `B = max(base, elite level)`, the `found_portal_dungeon` check in `validate-data`. Tests 11, 12. | G-OW1, dungeon-2 SE-4 |
| QA-OW1 | QA | **Golden and model tests:** tests 1–14, including the §4.2 time model as a seeded script. | S-OW1..S-OW4 |
| QA-OW2 | QA | **First playtest:** time to first portal for a ring 2 and a ring 4 hunter, solo and in a party, against the §4.2 table; population at 1, 8 and 24 players. | QA-OW1 |

## 10. Decisions

**Reaches replace vision §1 step 2.** Decided by Chief of Staff, Dec 5, 2026. Vision §1 step 2 said the top ring is base level 20 in v0.1. Reaches replace that cap. Reach 0 keeps today's Wilds geometry and existing rosters, and gains the additions listed at the start of §1 (`f(n)`, the Briarhorn Stag and the Gravelamp Sexton, the 15-tile gate-free zone, and the surplus despawn).

**Open design questions (Design's own calls, no direction needed):** the Tidewrack elites could get their own look per biome (art only); the Reach Board could remember the last Reach per mode.
