# Endless Realm: Onboarding and the first 10 minutes (v0.1)

Status: draft for review · Owner: Game Design · Audience: Gameplay Engineer, Server Engineer, QA · Depends on: [`vision.md`](vision.md) §1, §2, §3.4, §5, §6, §7; [`content-v0.1.md`](content-v0.1.md) §1, §1.5, §2.1, §2.4, §2.5; [`gear-tiers.md`](gear-tiers.md) §3

This is the first-session flow for a new character in a **hosted lobby**. It teaches the core loop once (vision §1): the Hearth, the first overworld band, a dungeon entrance and the portal multiplier, without adding combat, economy or death rules. Where this file and `vision.md` disagree, `vision.md` wins. All prompt text is original. Numbers are starting values Design can tune after playtests (vision §10).

The first overworld band is Reach 0, ring 1 in `overworld.md` (E 1–5, the outermost ring, the same roster as content §2.1 ring 1). This file does not restate that band's name and roster.

**Scope.** The flow runs in hosted lobbies, including a listen-host's own first character. It does not run in offline solo until solo play has a Hearth (vision §7.1). It is per character, not per account: a second character sees the hints until that character completes or skips them.

---

## 1. Starting state

A new character is created before the first spawn (name, mode, class). Mode is Standard or Hardcore and is fixed for life (vision §7). Class is bound to the character and can be changed later only in the Hearth (content §1). The class list is every class in the data pack, not a hard-coded set of three.

| Field | Value |
|---|---|
| Level, XP | `Lp = 1`, 0 XP (0 tenths) |
| Banked Glint, Echo Dust, Riftstone | 0, 0, 0 |
| Pending wallets | empty |
| Equipped | T0 weapon of the chosen class (content §1 starter), T0 armor, T0 charm |
| Inventory | empty |
| Sigils, stash items, Sparks | none |

The three starting items are ordinary T0 gear: same stats as any other T0 drop or vendor item, tradeable under vision §8, not unique and not bound beyond normal item ownership. They are granted in the same ledger transaction that creates the character, already equipped, and already **banked** (they were never pending).

**Economy impact.** This is not a currency grant. A T0 item sells for `10 × g(0)` = 10 Glint and is bought from the vendor for `40 × g(0)` = 40 Glint, so the kit is 30 Glint of sell value and 120 Glint of vendor replacement, at every level because `g(0)` is 1. That is well under one Vault Sigil (150 Glint at L1) and well under a T0→T1 tier-up (25 Dust and 125 Glint). Echo Dust stays 0, so the first tier-up still requires salvage or a later farm. The vendor still sells only up to `max(0, T*(Lp) − 2)` (vision §5, gear-tiers §3): at L1 that is T0 only, so the grant does not skip a vendor lock. Everyone gets the same kit. There is no cosmetic requirement and no paid item on this path (`stack.md` decision 6; vision §5).

**Why all three slots.** The TTK / TTD band in gear-tiers §6.3 assumes on-level gear in every slot. A weapon-only start would put the first band outside that band. Empty armor and charm slots are not a teaching tool worth that.

**Why 0 currency.** The first death fee is `min(floor(20 × m(Lp)), banked Glint)` (vision §7.2). With an empty bank the fee is 0, and the death prompt says so. That teaches banking: only Glint already carried into the Hearth can be taken. A starter Glint grant is rejected because it would pay a first death before the player has earned anything, and it would be a silent income bump in Band A, which is already sink-heavy (gear-tiers §7).

**First-join state.** The first spawn this host session is a fresh Hearth join: full max HP, 100 Focus, ability cooldown 0 (content §1, vision §7.1).

---

## 2. How hints work

- One hint is visible at a time. It is a non-blocking banner: the world does not pause, and movement, fire, abilities and interact all work.
- Prompt copy lives in `data/onboarding.json` under each beat id, with a desktop string and an Android string where the controls differ (content §1.5). Design owns the strings.
- A hint stays up until its completion condition, a skip, or a later beat replacing it.
- A replaced beat stays `shown`. When the replacing hint ends, the oldest still-`shown` beat is re-offered, or marked complete with no prompt if its completion condition already happened.
- **Skip:** every hint has a dismiss control. A persistent "Hide hints" control in settings skips every remaining beat for that character. Completion and skip are both terminal for that beat; a completed or skipped beat never shows again on that character.
- **Already done.** If the completion condition is true when the trigger would fire (for example the player already crossed the Gate), the beat is marked complete with no prompt.
- Beats 1–6 are offered in order, but they are never hard gates. The Gate, the practice-yard door, the vendor, the stash and the portal board stay usable from the first spawn.
- Beats 7–12 are event-triggered and may arrive out of clock order (a death or a loot drop can happen before a level-up).
- Input glyphs follow the active device (content §1.5). The strings below are the desktop wording; the Android variants swap in the twin-stick and on-screen buttons.

---

## 3. Minute-by-minute beats

The clock is a target for a first-time Standard player who reads the hints, not a lock. Times are host sim time from the first Hearth spawn tick, in seconds.

### Beat 1 — First spawn in the Hearth (0:00–0:20)

- **Trigger:** the character's first Hearth spawn tick this life.
- **Prompt:** `This is the Hearth. You're safe here — nothing can harm you.`
- **Complete:** 4 s have elapsed, or the player has moved at least 2 tiles.
- **Skip:** dismiss, or "Hide hints".
- **Notes:** the Hearth is a safe hub: no enemies, no damage from any source, no PvP (vision §7.1). Fire and abilities still spend Focus and cooldown, and they deal no damage. A short look at the vendor, the stash, the portal board, the practice-yard door and the Gate is enough; no interact is required yet.

### Beat 2 — Class pick (before spawn, shown again at 0:20 if needed)

- **Trigger:** character-creation UI, before the first spawn. If the character enters the Hearth with no class (should not happen), the Hearth class-change interactable is required before they can leave through the Gate.
- **Prompt (creation):** `Choose a class. You can change it later in the Hearth.`
- **Prompt (if they use the Hearth class-change for the first time):** `A class change here keeps your level. Health is capped to the new class maximum.`
- **Complete:** a class is committed on the character. The Hearth reminder completes on a successful class-change interact, or on skip.
- **Skip:** the creation step cannot be skipped (a character needs a class). The Hearth reminder can be dismissed.
- **Notes:** class lock and the Hearth change rules are content §1. This beat does not change them. Hardcore is offered at creation with: `Standard lets you return to the Hearth if you fall. Hardcore is permanent. Pick Standard for your first character if you're new.` Hardcore is never blocked.

### Beat 3 — Movement (0:20–0:45)

- **Trigger:** beat 1 is complete or skipped.
- **Prompt:** `Move with WASD. Walk a short way across the Hearth.`
- **Android:** `Use the left stick to move. Walk a short way across the Hearth.`
- **Complete:** cumulative actual movement of ≥ 6 tiles since the spawn tick (the same "actual movement" sense as vision §6.1 rule 7: input into a wall does not count).
- **Skip:** dismiss, or already moved ≥ 6 tiles.

### Beat 4 — Aim and fire (0:45–1:15)

- **Trigger:** beat 3 is complete or skipped.
- **Prompt:** `Aim with the mouse. Hold the left button to fire. Shots in the Hearth deal no damage.`
- **Android:** `Aim with the right stick. Hold it to fire. Shots in the Hearth deal no damage.`
- **Complete:** the sim accepts ≥ 3 volleys from this character in the Hearth (`fire_held` and `now ≥ next_ready`, content §1).
- **Skip:** dismiss.

### Beat 5 — Ability (1:15–1:45)

- **Trigger:** beat 4 is complete or skipped.
- **Prompt:** `Press Space or the right button to use your ability. It spends Focus, even here.`
- **Android:** `Press the ability button to use your ability. It spends Focus, even here.`
- **Complete:** the sim accepts one ability cast (Focus spent and the effect applied). A blocked press does not count (content §1, vision §6.1 rule 7).
- **Skip:** dismiss.
- **Notes:** Thorn Ward and Kindle Pulse may have no visible combat effect in the Hearth (full HP, no incoming damage). Acceptance of the cast is enough. Slipstep still blinks.

### Beat 6 — First Gate crossing (1:45–2:30)

- **Trigger:** beat 5 is complete or skipped, and the character is still in the Hearth; or the character comes within 4 tiles of the Gate after first having been more than 4 tiles from its center. The Gate is at (8, 2) in `data/hearth.json`. The Hearth arrival point (8, 4) is inside that radius, so the approach is not armed at spawn.
- **Prompt:** `The Gate leads to the Wilds. Walk through when you're ready.`
- **On a refused touch during the 5 s cooldown:** `The Gate won't let you through for a few seconds.`
- **On the first successful crossing into the Wilds:** `The Gate stays closed to you for 5 seconds. There is no lock in combat — you can leave a fight through it.`
- **Complete:** the character's position enters the Wilds through the Gate.
- **Skip:** dismiss (the cooldown line still shows on a refused touch, even if the pre-cross hint was skipped).
- **Notes:** the cooldown is 100 ticks, per character, both directions, and it survives logout (content §2.1). A refused touch does nothing. This beat does not add a combat lock. A player who walks straight to the Gate never sees the approach line, but still gets the first-crossing line.

### Beat 7 — First overworld kills and level-ups (2:30–6:00)

- **Trigger:** the character is in the first overworld band (Reach 0, ring 1 in `overworld.md`) and is living.
- **Prompt:** `Enemies here are near your level. Dodge their shots, then fire back.`
- **On the first kill credited to this character:** `First kill. You earned Glint and XP. Glint stays pending until you return to the Hearth.`
- **On the first level-up (and any later first-session level-up uses the same form):** `You reached level {level}. Your health and power grew. There is no level cap.` `{level}` is the new `Lp`.
- **Complete:** at least one credited kill, and (separately) the level-up line completes after it has been shown for 6 s or is dismissed, not when `Lp` rises. If another level-up happens while this line is up or queued, `{level}` is updated in place. The line is not re-offered after it is complete or skipped. The kill line and the level-up line are two completions under one beat.
- **Skip:** each line can be dismissed on its own.
- **Notes:** L1 → L2 takes 12 on-level kills and 120 XP (vision §3.4). XP is never pending and is kept through death. An E=1 kill grants 10.0 XP and 1 Glint. The first band is the intended first-fight place; the practice yard (content §2.4) is an optional quieter alternative and uses the same E=1 rewards, but it does not replace this beat. A kill in the practice yard still completes the "first kill" line if it happens first; the band prompt itself only triggers in the first overworld band.

### Beat 8 — First loot and equip (on first drop, expected 3:00–8:00)

- **Trigger:** a personal loot bag for this character first becomes eligible to pick up (vision §4.2).
- **Prompt:** `A drop. Walk over and press E to pick it up, then equip it from your bag.`
- **Android:** `A drop. Walk over and tap to pick it up, then equip it from your bag.`
- **On first equip of a pending item:** `Equipped. It stays pending until you walk back into the Hearth.`
- **Complete:** the item is in inventory or equipped. The follow-up line completes on a successful equip, or is skipped if the pickup was already an auto-replace the player confirms. If the session produces no drop, this beat is **not presented** and is not a fail (normal-kill item chance is 4%).
- **Skip:** dismiss.
- **Notes:** equipping a pending item is allowed; the item stays pending (vision §7.1). Tombstoning on death still applies to pending equipped items.

### Beat 9 — First death and its fee (event-triggered, not required in 10 minutes)

- **Trigger:** this character's first Standard death (vision §7.2), including a death during linger or while disconnected. A practice-vault death is **not** this beat (content §2.5, no fee, entry state restored).
- **Prompt, fee > 0:** `You fell. You'll return to the Hearth in 3 seconds. A fee of {fee} Glint was taken from your banked wallet.`
- **Prompt, fee = 0:** `You fell. You'll return to the Hearth in 3 seconds. You had no banked Glint, so the fee was 0. Only Glint you've carried into the Hearth can be taken.`
- **Hardcore (Fallen), if this is the character's first death:** `This character is Fallen. Banked stash and wallets remain. A Standard character can try again.`
- **Complete:** the Standard respawn arrives in the Hearth at `death_tick + 60` (or at once, if the reconnect is already past that tick). Hardcore completes when the Fallen memorial is shown.
- **Skip:** the banner can be dismissed; the death screen and the 3 s timer cannot.
- **Notes:** the fee is `min(floor(20 × m(Lp)), banked Glint)`, in whole Glint, taken once at the death event from the **banked** wallet, never from pending (vision §7.2). Pending items and pending currency are lost. Banked equipped T0 starters are kept. Level and XP are kept. Respawn is automatic, no button, full HP, full Focus, cooldowns ready. This flow never forces a death.

### Beat 10 — First return and banking (after the first Wilds or yard trip, target 6:00–7:30)

- **Trigger:** the character next enters the Hearth while holding any pending item or pending currency, or after beat 9's respawn if they had nothing pending.
- **Prompt, pending was banked:** `Back in the Hearth. Your pending Glint and gear are now banked.`
- **Prompt, after a fee-paying death with nothing left to bank:** `You're back. Banked gear is still yours. Pending drops from that trip are gone.`
- **Complete:** the banking event has run (vision §7.1), or the respawn banking no-op has run, and 3 s have elapsed.
- **Skip:** dismiss.
- **Notes:** the first return also has to respect the 5 s Gate cooldown if they walk back through the Gate. The refused-touch line from beat 6 covers that.

### Beat 11 — First portal and dungeon entry (7:00–10:00)

- **Trigger:** the character first comes within 4 tiles of the practice-yard door, a found-portal entrance, or an opened-portal entrance they are eligible to use; or they first enter the practice yard.
- **Prompt (practice-yard door, the guaranteed first entrance):** `This door leads to a practice yard, and from there into a practice Hollowmere Vault. Nothing you gain inside the vault is kept.`
- **Prompt (a live official portal the character can enter):** `A dungeon portal. Step through to enter. The label shows its level and multiplier.`
- **Prompt (a portal they cannot enter, join floor, vision §6.1 rule 2):** `This portal is too high for your level right now. Hunt in the first band a while longer, or use the practice door.`
- **Complete:** the character enters any dungeon instance (the practice vault counts) or the practice yard. Entering the yard alone completes the beat; the vault door inside the yard can show the practice-vault line once, and is skipped if they already entered the vault.
- **Skip:** dismiss.
- **Notes:** a brand-new character cannot be expected to open or find an official Hollowmere Vault in 10 minutes. A Vault Sigil costs 150 Glint at L1 (about 150 E=1 kills). A found Vault portal drops from the ring-4 Matron (E 16–20, join floor `Lp ≥ 8`) and, in `overworld.md`, from the ring-2 Briarhorn Stag (E 10, join floor `Lp ≥ 5`). The Stag's mean time to a first portal is about 16 min, so it is still outside this beat. The practice vault (content §2.5) is the guaranteed first dungeon: E = 1, M = 1.00, no deposit, no collapse, and a death there is not a Standard respawn. Official portals stay available the moment the character meets the join floor and a portal exists.

### Beat 12 — The portal multiplier (on first portal-board interact, or after beat 11)

- **Trigger:** the character first comes within interact range of the Hearth portal board (content §1.5), or beat 11 completes, whichever is first. If both fire together, this follows beat 11.
- **Prompt:** `The player who opens a portal sets its multiplier, M. A found portal is always M 1.00. Higher M means stronger enemies and better rewards. Patterns do not change.`
- **On first inspect of the M picker (only if they have a Sigil and are opening):** `M is set in steps of 0.05, from 0.50 to 1.50. At M 1.00 the Hollowmere Vault is level 10. At M 1.50 it is level 15.`
- **Complete:** the first prompt has been shown for 6 s, or the player closes the board, or they finish opening or listing a portal.
- **Skip:** dismiss.
- **Notes:** M rules, the `M100` wire check, the Sigil and the Riftstone deposit are vision §6. This beat explains them; it does not change them. A new character is not expected to buy a Sigil in the first 10 minutes. The board also lists live portals, with public capacity and admitted count.

### Optional, not on the clock

These never block a pass, and each shows at most once per character.

| Trigger | Prompt |
|---|---|
| First vendor interact | `The vendor sells gear up to two tiers below your on-level tier. At level 1, that is T0.` |
| First stash interact | `The stash is shared by this account in this lobby. Pages 1 and 2 are free.` |
| First time Focus falls below 20% in the Wilds or a dungeon | `Focus is back. Your ability uses it, and it refills on its own.` |

---

## 4. Target times and playtest metrics

**Intended path (Standard, hosted, hints on, first band then practice vault):** beats 1–6 in the Hearth and at the Gate, a first-band hunt through the first level-up, a return or a death, then the practice door and the multiplier line, all inside 10 minutes of host sim time from the first spawn tick.

| Milestone | Target (median) | Pass band (p90) |
|---|---|---|
| Beats 1–5 complete or skipped (Hearth teaching) | ≤ 2 min | ≤ 3 min 30 s |
| First Gate crossing (beat 6) | ≤ 2 min 30 s | ≤ 4 min |
| First credited kill | ≤ 4 min | ≤ 6 min |
| First level-up (L2) | ≤ 6 min | ≤ 9 min |
| First Hearth return or first Standard respawn | ≤ 8 min | ≤ 10 min |
| Enter the practice yard or any dungeon (beat 11) | ≤ 9 min | ≤ 10 min |
| Beat 12 shown or skipped | ≤ 10 min | ≤ 10 min |
| Leave the first session still playing, or after a clean Hearth return | — | — |

L2 is 12 on-level kills (vision §3.4). At the content §1.4 1–5 s normal-enemy time, plus walking, that is about 1–2 minutes of combat, which fits the 6 min median with teaching around it.

**Session pass (QA, Standard new-character cohort, hints on or skipped, n ≥ 8 testers or 8 bot-assisted runs with a human on the hints):**

| # | Metric | Pass |
|---|---|---|
| M1 | Share who finish beats 1–6 (complete or skip) and record a first kill, within 10 min | ≥ 80% |
| M2 | Share who reach L2 within 10 min | ≥ 70% |
| M3 | Share who enter the practice yard or any dungeon within 10 min | ≥ 60% |
| M4 | Share who see or skip beat 12 within 10 min | ≥ 80% |
| M5 | Share who quit before the first Gate crossing | ≤ 20% |
| M6 | Of sessions that produced a loot bag, share who pick it up | ≥ 90% |
| M7 | Of first Standard deaths in the session, share whose fee equals `min(floor(20 × m(Lp)), banked Glint)` | 100% |
| M8 | No tester takes damage in the Hearth; no tester is offered a paid or cosmetic gate | 100% |

Loot (beat 8) and death (beat 9) are **not** session-fail conditions: a 4% drop chance can produce no bag, and a careful player may not die. Hardcore characters are logged and excluded from M1–M5; M7 does not apply to them.

**How to measure.** Until dedicated lines exist, QA times the path by hand from a recording and the on-screen banners. The preferred host log follows the Warden log rule: debug builds only, off by default, writes to host stdout only and is never sent to clients. It cannot be enabled from a client. Players are identified only by slot and class, with no player ids, names, tokens, lobby ids or IPs. One line per event:

- `ONBOARD_START tick=... slot=s0 character_is_new=1 class=... mode=standard|hardcore`
- `ONBOARD_BEAT tick=... slot=s0 beat=... event=shown|complete|skip|already_done`
- `ONBOARD_MILESTONE tick=... slot=s0 kind=kill|level|loot_pickup|equip|gate_cross|bank|death|dungeon_enter detail=...`
- `ONBOARD_DEATH tick=... slot=s0 fee=... banked_before=... lp=...` (Standard only; `fee` must match the §7.2 formula)
- `ONBOARD_END tick=... slot=s0 reason=quit|still_in|session_cap`

QA records median and p90 from `ONBOARD_START` to each milestone, plus the M1–M8 shares. No anti-cheat value is logged or set here.

---

## 5. Rules this flow must not break

- Hearth: no enemies, no damage to players, no PvP. Fire and abilities are allowed and deal no damage (vision §7.1).
- Gate: 5 s (100 ticks) per character, both directions, no in-combat lock (content §2.1).
- Standard death: fee `min(floor(20 × m(Lp)), banked Glint)` at the death event; automatic respawn at `death_tick + 60` in the Hearth at full HP, full Focus, cooldowns ready (vision §7.2). Practice-vault deaths stay on the content §2.5 path.
- Vendor: sells tiers up to `max(0, T*(Lp) − 2)` (vision §5).
- No pay-to-win, no Prism, no cosmetic requirement on this path.
- Class lock and join state stay as in content §1.
- Pending / banked and the one-arrival banking event stay as in vision §7.1.

---

## 6. Claims

Small, independently mergeable issues. Labels: **GE** = Gameplay Engineer (sim, client, prompts). **SE** = Server Engineer (character grant, ledger, persistence). **QA** = playtest measurement.

| ID | Owner | Scope | Depends on |
|---|---|---|---|
| GE-1 | GE | **Hint presenter.** Non-blocking banner, one hint at a time, desktop and Android strings, dismiss and "Hide hints", beat order and already-done checks from §2–§3. Copy is read from `data/onboarding.json`. | none |
| GE-2 | GE | **Beat triggers and completions** in the sim and client: movement tiles, accepted volleys, accepted ability casts, Gate crossing and refused-touch, first-band presence, first kill and level-up, loot bag and equip, practice-door and portal range, portal-board interact, vendor and stash first interact. No hard gates on the Gate or doors. | GE-1 |
| GE-3 | GE | **Starting kit presentation** and class-creation UI (name, mode, class, the Hardcore warning in beat 2). The character already has the T0 weapon, armor and charm equipped on the first spawn. | SE-1 |
| GE-4 | GE | **Death and banking banners** (beat 9 and 10): 3 s death screen, fee amount, the fee=0 wording, the Fallen wording, the "pending is now banked" line. Values come from the host; the client does not recompute the fee. | GE-1, SE-2 |
| GE-5 | GE | **Hearth landmarks** used by the flow: the practice-yard door is in the Hearth; the Gate, vendor, stash and portal board are clearly visible from the spawn point. Layout stays client-owned (content §2.4). | none |
| SE-1 | SE | **New-character grant.** On character create, in one ledger transaction: empty wallets, the three T0 items equipped and banked, `Lp = 1`, 0 XP. Idempotent if retried. No Glint, Dust, Riftstone or Sigil is granted. | none |
| SE-2 | SE | **Onboarding persistence.** Per-character record of each beat's state (`unseen`, `shown`, `complete`, `skipped`) and the "Hide hints" flag, in the host save, restored on rejoin. | none |
| SE-3 | SE | **Debug onboarding log** (`ONBOARD_*` lines in §4), off by default, debug builds only, host stdout only, never sent to clients, slot and class only, no account or character ids in the line. Includes `ONBOARD_DEATH` with the fee the host actually took. | SE-2 |
| QA-1 | QA | **First-10-minutes playtest** against M1–M8 and the median / p90 table in §4, Standard cohort, hosted lobby, `E = 1` first band. Record skip rates and any beat that consistently overruns. | GE-1, GE-2, SE-1, SE-3 |

Suggested order: SE-1 and GE-5 first (a new character can already spawn and walk the path), then GE-1 and SE-2, then GE-2 and GE-4, then SE-3, then QA-1. GE-3 can ship with SE-1.

