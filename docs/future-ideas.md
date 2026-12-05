# Guild Gatekeeper: future ideas

Parked 2026-11-16 to come back to after tester sync results (Ric is recruiting
testers for 0.3.0-alpha.1 first). Not prioritized beyond the note at the end.

## Ric's priorities (added 2026-11-16, in this order)

These come before the numbered ideas below.

A. **[Built 2026-11-21]** **Version number in the window**, at the bottom of the sidebar (`ns.version`
   from the TOC). Small.
B. **[Built 2026-11-29, 0.4.0-beta.2]** **Guild Master picks which ranks get GG's higher-level permissions.**
   Built as "Officer ranks" (the alt-link rank, renamed) plus GM checkboxes making
   the Audit log and Inactive page officers-only (`Alts.OfficersOnly`, comms P1).
   Blizzard-gated actions (promote, remove, invite, officer notes) stay Blizzard's.
   Original note:
   Generalize the alt-linking rank (Ranks page dropdown, synced as T1, GM-only)
   into a permissions setting: "this rank and higher" can do officer-level
   things in GG. First decide which features sit behind it (alt linking
   today; maybe audit log, bank, inactivity report, invite/remove buttons).
C. **[Built 2026-11-21, needs in-game test]** **Invite button.** Opens an invite prompt (name box), then invites.
   Inviting from addon code is likely blocked like promote was, so plan on
   the proven secure path: a SecureActionButtonTemplate macro button running
   `/ginvite <name>` (set out of combat), same as Promote/Demote
   (`Secure.lua`). Test first whether Blizzard's own invite popup works
   when GG opens it.
D. **[Built 2026-11-21, needs in-game test; Inactivity report part waits for idea 8]** **Remove button** for a selected member (secure `/gremove <name>`; `/gkick`
   is the same command), with a confirmation that names the player, and an
   audit entry. Also on the Inactivity report page (idea 8). Only shown to
   players whose rank can remove members.

E. **Guild history / founding page (optional section).** Some guilds won't
   care; RP guilds would love it. Shows the guild's founding: date, founders
   (charter signers), and a story. XP Fellowship's version: founded
   **2026-11-04**, with Ric's charter screenshot
   (`assets/history/xp-fellowship/charter-2026-11-04.png`, signers listed in
   the README there).
   To figure out when we get here: how a GM puts in their own guild's
   history. Findings so far:
   - Addons can only show images shipped inside the addon folder (BLP/TGA),
     loaded at startup; they can't fetch or receive images. So a custom
     picture per guild would ship with GG (fine for XP Fellowship) or come
     from a small companion addon the GM installs.
   - Text (date, founders, story) can be written by the GM in GG and synced
     to GG users over comms, like the alt-linking rank.
   - GG could record a charter automatically: while a GM views their filled
     charter, the petition APIs list the guild name and every signer. Too
     late for XP Fellowship, but useful for new guilds.

F. **[Built 2026-11-24, alpha.4]** **Getting started / first-run guide** (Ric, 2026-11-18, from kayDANGER's
   "Mains only did nothing"). Most installs will be a Guild Master trying GG
   alone; features like Mains only, sharing, and the GG column mean nothing
   until alts are linked or other members install it. A short first-run panel
   (or a "Getting started" sidebar entry) explaining what fills in when, and
   empty states that say why (the "(no alts linked yet)" hint is a start).
G. **[Skipped 2026-11-30, Ric]** **Text size separate from window size** (kayDANGER). 0.3.0-alpha.2 adds a
   Window size setting that scales everything; a font-only option would need
   GG's own font objects.

H. **[Built 2026-11-24, needs in-game test]** **Charts page** (Ric): one
   bar per class, spec, or profession (Show dropdown), count and percent,
   live with the roster; its own Online only, Mains only, and Max level
   toggles (max level = highest level anyone in the guild has reached).
   Clicking a bar opens the roster with the same members (class filter,
   search for spec/profession, the chart's toggles; the roster's Filter
   menu gained "Max level only" for this).

I. **[Built 2026-11-26, 0.4.0-beta.1]** **Roles** (Ric): Tank / Healer / DPS
   from the game's spec data (retail), else class (Hunter, Mage, Rogue,
   Warlock are always DPS) or English spec/tree names (`Stats.Role`).
   Roles chart, Specs chart grouped by role with totals, roster Filter >
   Role (multi-select), optional Role column. Forever's Feral Combat
   counts as DPS.

J. **[Built 2026-11-26, 0.4.0-beta.1]** **Group invites** (Ric): "Invite to
   group" in the details and a roster right-click menu (Invite, Whisper,
   "Invite everyone shown who's online"). Batches send 4, convert to a raid
   on the first accept, then fill to 40 (`Group.lua`, `tools/test-group.lua`).

## From Guild Manager (Ric's favorite addon; `GuildManager-0.9.1.zip`)

Ideas only; GG builds its own versions. Its raid log, attendance and soft
reserves are left out on purpose: they're its core and Ric already uses it.

1. **[Built 2026-11-29, 0.4.0-beta.2; comms G1]** **Shared gear.** GG users share equipped items over comms, so gear shows
   without inspect range. Extends the stored inspect gear (`members[guid].inspected.items`).
2. **Character-sheet gear view.** Items laid out like the character sheet,
   per-item item level, missing enchants flagged. Fuller version of the
   gear tooltip on "Spec & item level".
3. **[Built 2026-12-04, needs in-game test; Professions page]** **Crafters directory.** Who has each profession and at what level, and
   which professions nobody covers. Recipe search and "crafted by" item
   tooltips would need recipe lists shared too (large).
4. **Talents view for Forever.** Points per talent tree for GG users who share
   (Forever has no specs; see `Inspect.SelfSpec` / `TreeSpec`).
5. **Recruiting message.** Post the guild's recruiting text to a chosen
   channel in one click.

## GG's own (officer focus)

6. **[Built 2026-11-24, alpha.4]** **Guildmate tooltips.** Hovering a guildmate shows rank and "Alt of X".
7. **[Built 2026-11-29, 0.4.0-beta.2; shown before the message, not after the name]** **Main names in guild chat.** e.g. `[Alty] (Desertdwarf Beast): hi`.
8. **[Built 2026-11-24, alpha.4; with Remove…]** **Inactivity report.** Members offline more than N days, by rank, with
   alts counted under their main.
9. **[Built 2026-12-04, needs in-game test; Management page]** **Promotion suggestions.** GM-defined rules ("Member after 14 days and
   level 20"); GG lists who qualifies; promoting stays one secure click each.
10. **Bank sharing between officers.** Officers see the bank copy without
    visiting (large data over comms; needs batching).
11. **[Built 2026-11-29, 0.4.0-beta.2]** **Roster export.** Copy-paste text box for Discord or spreadsheets.

## Suggested first picks

6 (tooltips), 8 (inactivity report), and 1 (shared gear): closest to GG's
purpose, and 6 and 8 don't depend on other testers.
