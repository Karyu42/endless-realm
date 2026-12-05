# Endless Realm: Tallow Warden first-playtest tuning checklist (v0.1)

Status: draft for review · Owner: Game Design · Audience: Gameplay Engineer, Server Engineer, QA, Karyu · Depends on: [`content-v0.1.md`](content-v0.1.md) §1.4, §3.3–§3.4, §5 (data JSON) and [`vision.md`](vision.md) §3.5, §6.1, §10

This is one session's worth of measuring and tuning for the Tallow Warden. It adds no rules. Every target comes from the content spec unless a row says **proposed**. A proposed target is a starting point that the first session sets as a baseline, and Design may change it afterwards (vision §10, tuning ownership). Numbers in the spec win over this file if they ever disagree.

## 1. Session setup

- **Content:** the official Hollowmere Vault at `E = 10`, `M = 1.00` (found portal, so no deposit). Players have on-level gear (`T = T*(10)`) and `Lp ≥ 10`. The practice vault is not used (it is `E = 1`).
- **Dev-only host flag `--playtest-vault`:** not yet implemented in v0.1 code. Off by default, never in release exports, and it cannot be enabled from a client. It opens the official 6-room Hollowmere Vault at `E = 10`, `M100 = 100`, without a portal or Sigil. Rooms 4–6 (Censer Gallery, Wax Chapel, Warden's Sanctum) arrive with PR #120. Until that PR lands, the packed layout is still 3 rooms (Antechamber, Drip Hall, Wick Kennels), and this flag uses the existing layout. It gives testers a preset of `Lp = 10` and `T*(10)` gear in every slot. The preset is session-only: no ledger writes, banking, trades or persistence.
- **`--warden-log`:** debug builds only, off by default, writes to host stdout only and is never sent to clients. It cannot be enabled from a client. It includes the full playtest §2 fight fields and identifies players only by slot and class, with no player ids, names, tokens, lobby ids or IPs.
- **Official packed layout (PR #120):** rooms run west to east, joined by 3-tile corridors. Spawns use themed stands. The Warden and the exit sit at the sanctum centre (109.5, 10.5). Four 2×2 pillars sit off the door lane, at (104, 2), (115, 2), (104, 17) and (115, 17).
- **v0.1 AI:** only `chase_hover`, `rooted` and `boss` are used. There is no orbit or lunge AI in v0.1.
  - Cinderwisp: `chase_hover` 4, with `wisp_spiral` every 80 ticks and its first shot at tick 80.
  - Gloomlantern: `chase_hover` 5, with aggro 10.
  - Wickhound: `chase_hover` 0, with `wick_burst` on death.
- **Runs** (a run is one seal-to-end attempt of room 6):

| Group | `n_peak` | Players | Attempts | Required? |
|---|---|---|---|---|
| Solo | 1 | one per class (Thornguard, Gleamwright, Driftrunner) | 3 each (9 runs) | yes |
| Small party | 2–4 | one run at 2, one at 4 (mixed classes) | 2 each (4 runs) | yes |
| Full party | 8 | mixed classes, or bots if people are short | 2 runs | if possible |

- **`n` rule:** everyone is in the arena before the first hit, so the seal and `n_peak` are fixed for the whole run (content §3.4, vision §6.1 rule 6a). A run that gets a late joiner or a mid-run `n_peak` change is voided and redone.
- **Tester order:** attempt 1 is for learning and is logged but excluded from the "clear rate" rows. Pass/fail uses attempts 2 and up unless a row says otherwise.
- **One change at a time.** After any data change, re-run at least 3 solo runs and 1 run at `n = 4` before the next change (section 4).
- **Time axis:** all times below are host sim ticks at 20 Hz (`SimConstants.TICK_HZ`), converted to seconds (÷ 20). Never use wall-clock time.
- **Anti-cheat:** nothing in this file needs or sets any anti-cheat value.

## 2. Log lines

At the time of writing, `origin/main` has no boss-fight telemetry (only host start-up lines such as `HOST_READY`). The lines below are the **minimal set** the checklist needs. Until they exist, run the session with a stopwatch and a screen recording and record the results by hand (the template in section 6 still applies).

**Format:** one line per event on the host's log (stdout), `WARDEN_<EVENT> key=value ...`, tick-stamped. `--warden-log` is debug builds only, off by default, writes to host stdout only and is never sent to clients. It cannot be enabled from a client. It includes the full field set in this section and identifies players only by **slot** (`s0`, `s1`, ...) and class, with no player ids, names, tokens, lobby ids or IPs.

| Line | Fields | Emitted when | Feeds |
|---|---|---|---|
| `WARDEN_FIGHT_START` | `tick`, `E`, `M100`, `n_peak`, `max_hp`, `slots` (slot:class list) | the seal tick | all |
| `WARDEN_PHASE` | `tick`, `phase` (`p1`,`t1`,`p2`,`t2`,`p3`), `boss_hp`, `max_hp`, `living` | each phase entry | 3.1, 3.8 |
| `WARDEN_BOSS_DMG` | `tick`, `phase`, `slot`, `dealt` | once per 20 ticks per slot with `dealt > 0` (summed) | 3.1, 3.8 |
| `WARDEN_HIT` | `tick`, `phase`, `slot`, `pattern` (pattern id), `damage_key`, `dmg` (after mitigation), `hp_after`, `dist_boss` (tiles), `ring_serial` (gap rings only) | each time a player takes enemy damage. A pool's tick counts as one hit with `pattern=warden_pools`. Contact damage uses `pattern=contact` | 3.2, 3.3, 3.4, 3.5 |
| `WARDEN_DEATH` | `tick`, `phase`, `slot`, `class`, `pattern`, `damage_key`, `dist_boss` | a player's hp reaches 0 (the pattern of the killing hit) | 3.3 |
| `WARDEN_POOL` | `tick`, `slot` (the targeted player), `event` (`placed`, `active`, `expired`), `first_hit_tick` (on `expired`, or `none`) | pool lifecycle | 3.5 |
| `WARDEN_GAPRING` | `tick`, `ring_serial`, `gap_start` | each gap ring | 3.4 |
| `WARDEN_TARGET` | `tick`, `pattern`, `slot`, `living` | each aimed pick (drip, spiral, lunge fan, pools) | 3.9 |
| `WARDEN_ADD` | `tick`, `event` (`spawn`, `death`), `add_index` (0–3), `max_hp` | add lifecycle | 3.6 |
| `WARDEN_ENRAGE` | `tick` | the tick `after_ticks` is reached | 3.7 |
| `WARDEN_FIGHT_END` | `tick`, `outcome` (`clear`, `wipe`, `collapse`), `seal_tick` | boss death, boss reset or instance collapse | all |

Everything else (phase length, damage per phase, transition share) is derived from these lines by a script or a spreadsheet. The Server Engineer owns the log sink and the flag. The Gameplay Engineer owns the sim-side events (hits, patterns, pools, adds).

## 3. Checklist items

Each item gives the metric, how it is measured, the target, the knob (an exact data field), the allowed range, and the order slot in section 4. "Allowed range" is the most a first-playtest change may move a knob from its spec value without a Design sign-off. Moving past it is a design change.

Fight-time targets by `n` (spec: content §1.4 and vision §3.5 table; the bands are the spec's solo band, 94–111 s of total fight time including the fixed 5 s of transitions, scaled by `s/n`):

| `n_peak` | Ideal total fight (vision §3.5 table) | Pass band, total (seal to death) | Pass band, damage time (total − 5 s) |
|---|---|---|---|
| 1 | 100 s | 94–111 s | 89–106 s (spec) |
| 2 | 88 s | 83–98 s | 78–93 s |
| 4 | 81 s | 76–90 s | 71–85 s |
| 8 | 78 s | 73–87 s | 68–82 s |

The bands for `n ≥ 2` are this doc's reading of the spec (the solo band's −6% / +11% around the ideal). They are proposed, and the solo row is the only spec band.

### 3.1 Phase durations and damage time

- **Metric:** (a) damage time = total fight ticks minus transition ticks (`t1` 40 + `t2` 60 = 100 ticks = 5 s). (b) Time spent in each of `p1`, `p2`, `p3`.
- **Measure:** `WARDEN_FIGHT_START`, `WARDEN_PHASE`, `WARDEN_FIGHT_END`. Phase length is the gap between consecutive `WARDEN_PHASE` ticks. Use only clears. For wipes, record the phase reached.
- **Target:** damage time per the table above (spec 89–106 s solo). Each of `p1`, `p2`, `p3` is **28–38% of damage time**. The thresholds are 66% and 33% of scaled max HP, so a roughly even split is expected, but a phase with lower DPS uptime (for example `p3`, where the boss is anchored and bullets are dense) will run long.
- **Knob (order 1):** `enemies.json` → `tallow_warden.base.hp` (spec 5500). This moves all three phases together.
- **Range:** 4400–6600 (±20%). Retune `base.hp` only when every class's damage time stays within 10% of that class's own Warden solo target in `classes-2.md` §7.2 (Thornguard 88.6 s, Gleamwright 104.9 s, Driftrunner 90.4 s, Spindlewright 101.7 s, Kilnsworn 101.3 s). A class that is off by more than 10% of its own target goes to Design (class DPS, content §1.4 and `classes-2.md`), not to `base.hp`.
- **Phase-split knob (order 2):** `phases[p1].hp_above` (0.66) and `phases[p2].hp_above` (0.33). Only touch them if the split is outside 28–38% after `base.hp` is right. Range ±0.05. Keep `p1.hp_above > p2.hp_above`.

### 3.2 Damage taken per phase

- **Metric:** mean damage taken per player in each phase as a share of that player's max HP (sum of `WARDEN_HIT.dmg`, grouped by `phase` and `slot`, divided by max HP), with transitions grouped separately.
- **Measure:** `WARDEN_HIT` joined to the player's max HP by slot (a `max_hp` per slot in `WARDEN_FIGHT_START` is enough: add `slots=s0:thornguard:<maxhp>,...`).
- **Target (proposed, to be fixed by this session's baseline):** the damage ramps up through the fight, and the table gives the ranges for a competent tester on attempt 2 or later, solo.

| Phase | Mean damage taken, % of max HP |
|---|---|
| `p1` | 10–30 |
| `t1` | ≤ 5 |
| `p2` | 20–50 |
| `t2` | ≤ 5 |
| `p3` | 25–60 |

  The ordering `p1 < p2 ≤ p3` must hold. Per-player values at `n ≥ 2` should be no higher than solo (damage is not scaled by `n`, vision §3.5, so the same patterns spread over more players should hit each one less or the same).
- **Knobs (order 3):** `enemies.json` → `tallow_warden.base.damage`: `p1_ring` 22, `p1_drip` 28, `p2_spiral` 20, `p2_lunge` 30, `p2_pool` 15, `p3_spiral` 22, `p3_ring` 26. Change the key of the pattern that causes most of the damage in the offending phase (use 3.3).
- **Range:** ±20% of the spec value per key, **cumulative ±30%**. Patterns, speeds and counts are not tuned in this session.

### 3.3 Deaths and their causes by pattern id

- **Metric:** deaths per run, by phase and by `pattern` (killing hit). Also the share of all deaths and all damage that each pattern id causes.
- **Measure:** `WARDEN_DEATH` (killing pattern) and `WARDEN_HIT` (damage share per `pattern`). Needs at least 5 deaths per group to read. If there are fewer, the group passes on the phase rule only.
- **Target:**
  - No single pattern id causes more than **40%** of the deaths, and none causes more than **40%** of damage taken in its phase (proposed).
  - At most **10%** of deaths happen in `p1` (the opening phase must teach, not kill).
  - Deaths from `contact` are at most **10%** of all deaths (contact damage is 40, so players should be able to avoid the boss body).
  - Solo clear rate on attempts 2 and up, per class, is in 3.10.
- **Knob (order 3, with 3.2):** the `base.damage` key of the pattern that fails the share rule.
- **Range:** as 3.2. If one pattern still fails after −30%, escalate to Design with the log lines.

### 3.4 Gap-ring safe-lane readability (`p3`)

- **Metric:** hits from `warden_gapring` per gap ring per living player, and the distance from the boss when the hit happened. Also the number of players killed by it.
- **Measure:** `WARDEN_GAPRING` (ring serial and gap start) and `WARDEN_HIT` filtered on `pattern=warden_gapring` with `ring_serial` and `dist_boss`. Add a one-line tester note per run: "could I see the gap before the ring reached me? yes / sometimes / no".
- **Target (proposed):**
  - At least **85%** of ring/player pairs take no damage from the ring, at `dist_boss ≥ 4` tiles.
  - Hits at `dist_boss < 3` tiles are expected (the lane is narrow close to the boss, because it spans only 60° of the circle) and are not counted against this row.
  - The tester note is "yes" or "sometimes" for at least 2 of every 3 runs.
  - No more than 1 ring in a run is the sole killing hit while the twin spirals are also active (counted from `WARDEN_DEATH.pattern`).
- **Knobs (order 5, only if the row fails):**

| Field | Spec | Allowed range | Effect |
|---|---|---|---|
| `patterns.json` → `warden_gapring.skip.consecutive` | 4 | 3–6 | wider safe lane. This is the first knob to try |
| `enemies.json` → `tallow_warden.phases[p3].loops` entry `warden_gapring`, `every_ticks` | 60 | 50–80 | time between rings. Enrage still multiplies it by 0.8 |
| `patterns.json` → `warden_gapring.speed` | 6.0 | 5.0–7.0 | slower is easier to read. `range` stays 12, so lifetime follows |
| `damage_key` → `p3_ring` | 26 | see 3.2 | last resort |

### 3.5 Pool telegraph fairness (`p2`)

- **Metric:** (a) the share of pools whose target takes damage in the **first pool tick after the pool becomes active** while the player was moving away from the moment of placement. (b) damage taken per pool per target. (c) the share of pools that overlap a second living player.
- **Measure:** `WARDEN_POOL` (`placed`, `active`, `expired` with `first_hit_tick`) and `WARDEN_HIT` with `pattern=warden_pools`. Tester note per run: "did the telegraph give enough time? yes / no".
- **Target (proposed):**
  - **(a)** at most **20%** of the pools hit their own target in the first pool tick (the 1.0 s telegraph is enough to walk out of a radius-1.5 circle).
  - **(b)** mean damage per pool per target ≤ **30** (two pool ticks of 15).
  - **(c)** at most **25%** of pools overlap another player at `n ≥ 4`.
  - Slow (−30% Stride) never traps a player in a pool for more than 2 pool ticks in more than 10% of pools.
- **Knobs (order 4, `patterns.json` → `warden_pools`):**

| Field | Spec | Allowed range | Note |
|---|---|---|---|
| `telegraph_ticks` | 20 | 16–30 | first knob if (a) fails |
| `radius` | 1.5 | 1.2–1.8 | smaller makes (a) and (c) easier |
| `duration_ticks` | 80 | 60–100 | |
| `max_targets` | 3 | 2–4 | `n = 1` still gets 1 pool |
| `damage_key` → `p2_pool` | 15 | see 3.2 | |
| `slow_pct` | 30 | 20–40 | debuff, not a stat change (content §3.4) |

### 3.6 Add kill time (`t1` adds)

- **Metric:** time from the end of `t1` until all 4 Waxen Acolytes are dead, and the share of player damage spent on adds instead of the boss.
- **Measure:** `WARDEN_ADD` (`spawn` and `death`) and `WARDEN_BOSS_DMG` against the boss. The share of damage on adds is derived from `WARDEN_FIGHT_START` and total damage. If that is not logged, record it by observation only.
- **Target:**
  - Add kill time per add, at their scaled HP: **1.3–4.8 s** (the vault trash band, content §1.4), measured solo.
  - All 4 dead within **25 s** of `t1` ending at `n = 1`, and **20 s** at `n ≥ 2` (proposed).
  - Adds are never the reason a phase gets longer than the 28–38% band in 3.1. Killing them is optional for the boss HP, so a party that ignores them takes their fire for the rest of the fight. A run where all 4 adds are alive at the end of `p2` is noted as a "no-kill" and its `p2` damage is read separately.
- **Knobs (order 6):**
  - `enemies.json` → `tallow_warden.phases[t1].on_enter[0].count` (4). Range 2–6.
  - `enemies.json` → `waxen_acolyte.base.hp` (150). Range ±20%.
  - `enemies.json` → `waxen_acolyte.base.damage` (their projectile 18). Range ±20%.

### 3.7 Soft-enrage reach rate

- **Metric:** the share of runs in which the seal-based timer reaches tick 4,800 (240 s) before the boss dies, by `n`.
- **Measure:** `WARDEN_ENRAGE` and `WARDEN_FIGHT_END` (compare `tick − seal_tick`).
- **Target:** enrage is a back-stop, not part of a normal fight. Reached in at most **10%** of solo runs and **5%** of runs at `n ≥ 2` (proposed), counting wipes. A clear that takes longer than 4,800 ticks is a fail for 3.1 as well.
- **Knobs (order 7, last):** `enemies.json` → `tallow_warden.phases[p3].enrage.after_ticks` (4800, range 3600–6000) and `enrage.interval_mult` (0.8, range 0.7–0.9). If the rate is high, fix 3.1 and 3.2 first and leave these alone.

### 3.8 Fraction of the fight spent in transitions

- **Metric:** transition ticks ÷ total fight ticks, and the share of that time in which the boss is not damageable but players are still taking damage from bullets in flight.
- **Measure:** `WARDEN_PHASE` ticks. Damage during transitions is `WARDEN_HIT` with `phase=t1` or `t2`.
- **Target:** the spec's 5 s is fixed (100 ticks). That is **4.5–5.3%** of a solo fight and up to **6.8%** at `n = 8` (5 ÷ 73). Pass if it is **≤ 8%** at every `n`. Transition damage is in 3.2 (≤ 5% of max HP per transition).
- **Knobs (order 8):** `phases[t1].ticks` (40, range 30–60) and `phases[t2].ticks` (60, range 40–80). Changing them changes the fixed "5 s" in the content spec, so a change here needs a one-line content-spec edit.

### 3.9 Targeting fairness

- **Metric:** for each aimed pattern (`warden_drip`, `warden_spiral`, `warden_lunge_fan`, `warden_pools`), each living player's share of picks, and the longest run of picks that went to the same player.
- **Measure:** `WARDEN_TARGET` with `living`.
- **Target (the spec rule):** the same player is never picked more than 2 times in a row when someone else is available. This is a hard pass/fail, with 0 violations allowed. The share of picks per player at `living = m` (over a run, only for `m` constant during the sample) stays within **1/m ± 0.10** for `m ≥ 4`, and between **35% and 65%** for `m = 2`. The share check is **proposed** and only run if there are at least 30 picks.
- **Knob (order 9):** none in the data JSON. `target_rule` is `living_in_arena`. A run-length violation is a bug in the host's target pick and goes to the Gameplay Engineer. A share failure with 0 run-length violations is read as sampling noise unless it repeats across runs.

### 3.10 Solo viability

- **Metric:** the clear rate and damage time per class at `n = 1`, on attempts 2 and up, with a Standard (one life) character.
- **Measure:** `WARDEN_FIGHT_END.outcome`, per slot class.
- **Target (proposed):**
  - At least **50%** of attempts 2 and up clear, for each class, among testers who are comfortable with the game.
  - Damage time per class is within 10% of that class's own Warden solo target in `classes-2.md` §7.2 (Thornguard 88.6 s, Gleamwright 104.9 s, Driftrunner 90.4 s, Spindlewright 101.7 s, Kilnsworn 101.3 s).
  - No class needs the enrage window (3.7) to win.
  - Thornguard has to stand inside 2–3 tiles of a boss with a 1.2-tile radius, and contact damage is 40. If Thornguard's clear rate is more than 25 points below the others, report it to Design as a class balance item, not as a Warden knob.
- **Knobs:** none of its own. Use the knobs in 3.1–3.3 in the order in section 4, and re-check this row last.

## 4. Order of adjustment

Do these in order. Don't skip ahead, and don't change two knobs at once.

| Step | Item | Knob | Re-run before the next step |
|---|---|---|---|
| 0 | Logs and setup | — | 1 solo run to check every line appears |
| 1 | 3.1 damage time | `base.hp` | 3 solo, 1 at `n = 4` |
| 2 | 3.1 phase split | `hp_above` of `p1` and `p2` | same |
| 3 | 3.2 and 3.3 damage and deaths | `base.damage.*` | 3 solo, 1 at `n = 4` |
| 4 | 3.5 pools | `warden_pools.*` | 3 solo |
| 5 | 3.4 gap ring | `phases[p3]` `every_ticks` for `warden_gapring`; `warden_gapring.skip` / `speed` | 3 solo |
| 6 | 3.6 adds | `count`, `waxen_acolyte.*` | 2 solo, 1 at `n = 4` |
| 7 | 3.7 enrage | `enrage.*` | only if the rate fails |
| 8 | 3.8 transitions | `phases[t1].ticks`, `phases[t2].ticks` | 1 solo |
| 9 | 3.9 targeting | a bug report, not a knob | n/a |
| 10 | 3.10 solo viability | re-check, no knob | full solo set |

**Rules for the whole session**
- Move each knob in steps of **10%** of its spec value (or the nearest whole tick or integer) and re-measure.
- Every change is recorded in the results template's change log, with the field, old value, new value and the run IDs that justified it.
- Changed data goes into a normal PR with a short reason, and the content spec's numbers are updated in the same PR (`content-v0.1.md` §3.3–§3.4, §5). Tune the data first, then the doc.
- The "ideal" table in vision §3.5 and the 8-player numbers in the content spec stay valid only while `base.hp` is unchanged. A `base.hp` change needs the vision §3.5 table row for the Warden updated.
- Stop tuning when every row passes, or after 3 change rounds. Anything left goes to Design as an open item.

## 5. Pass/fail summary

| # | Item | Pass when | Solo | `n` 2–4 | `n` 8 |
|---|---|---|---|---|---|
| 3.1 | Damage time | in the band above, and each phase 28–38% of it | ☐ | ☐ | ☐ |
| 3.2 | Damage per phase | within the proposed ranges, `p1 < p2 ≤ p3` | ☐ | ☐ | ☐ |
| 3.3 | Deaths by pattern | no pattern > 40% of deaths, ≤ 10% of deaths in `p1` | ☐ | ☐ | ☐ |
| 3.4 | Gap-ring readability | ≥ 85% of ring/player pairs unhit at ≥ 4 tiles, tester note OK | n/a | ☐ | ☐ |
| 3.5 | Pool fairness | (a) ≤ 20%, (b) ≤ 30 dmg, (c) ≤ 25% | ☐ | ☐ | ☐ |
| 3.6 | Add kill time | ≤ 25 s solo, ≤ 20 s at `n ≥ 2` | ☐ | ☐ | ☐ |
| 3.7 | Enrage reach rate | ≤ 10% solo, ≤ 5% at `n ≥ 2` | ☐ | ☐ | ☐ |
| 3.8 | Transition share | ≤ 8% at every `n` | ☐ | ☐ | ☐ |
| 3.9 | Targeting | 0 violations of the 2-in-a-row rule | ☐ | ☐ | ☐ |
| 3.10 | Solo viability | ≥ 50% clear per class on attempts 2+ | ☐ | n/a | n/a |

The first playtest **passes** when every applicable box is checked. If it can only run solo and at `n = 4`, the `n = 8` column is marked "not run" and the session passes on the others, with the 8-player pass left open.

## 6. Results template

Copy this block into the playtest issue or the PR that applies the tuning. One "Run log" row per run.

```
Playtest: Tallow Warden  |  Date (Vienna time):  |  Build (commit SHA):  |  Data pack hash/commit:
Host: listen server / headless  |  Testers (slot:class):  |  Log lines enabled: yes / no (hand-recorded)

Run log
| Run ID | n_peak | Classes | Attempt # | Outcome | Seal-to-end s | Damage time s | p1 s | p2 s | p3 s | Deaths (slot:phase:pattern) | Enrage reached |
|--------|--------|---------|-----------|---------|---------------|---------------|------|------|------|-----------------------------|----------------|

Per-item results
| Item | n=1 | n=2–4 | n=8 | Target | Pass? | Notes |
|------|-----|-------|-----|--------|-------|-------|
| 3.1 Damage time (s) | | | | 89–106 solo | | |
| 3.1 Phase split (% of damage time) | | | | 28–38 each | | |
| 3.2 Damage taken p1 / t1 / p2 / t2 / p3 (% max HP) | | | | see 3.2 | | |
| 3.3 Top killing pattern (share of deaths) | | | | ≤ 40% | | |
| 3.3 Deaths in p1 (share) | | | | ≤ 10% | | |
| 3.4 Gap-ring pairs unhit at ≥ 4 tiles (%) | | | | ≥ 85% | | |
| 3.4 Tester note (yes / sometimes / no) | | | | | | |
| 3.5 Pool (a) hits in first tick (%) | | | | ≤ 20% | | |
| 3.5 Pool (b) mean damage per pool | | | | ≤ 30 | | |
| 3.5 Pool (c) overlap with another player (%) | | | | ≤ 25% | | |
| 3.6 Add kill time, all 4 (s) | | | | ≤ 25 / ≤ 20 | | |
| 3.7 Enrage reach rate (%) | | | | ≤ 10 / ≤ 5 | | |
| 3.8 Transition share (%) | | | | ≤ 8% | | |
| 3.9 Max same-target streak | | | | ≤ 2 | | |
| 3.10 Clear rate per class, attempts 2+ | | | | ≥ 50% | | |

Change log
| # | Field (file → path) | Old | New | Reason (item, run IDs) | Re-run result |
|---|---------------------|-----|-----|------------------------|---------------|

Open items for Design:
Verdict: PASS / FAIL / PARTIAL (not run: )
```
