---
title: Guild Gatekeeper — slice 1 status and slice 2 plan
relevance: Pick-up doc for continuing Guild Gatekeeper coding — what slice 1 built and verified in-game, the dev workflow (live-client junction, reload vs restart, lint tool), hard-won WoW Forever pitfalls, and the ordered slice 2 backlog with design notes and APIs to verify.
tags: [guild-gatekeeper, wow, forever, addon, slice-2, handoff, plan]
created: 2026-11-11
author: Sam
---

# Guild Gatekeeper — slice 1 status and slice 2 plan

Read with [guild-gatekeeper-spec.md](guild-gatekeeper-spec.md), the design of record. This doc covers what has actually been built and what comes next.

## ▶ Verify first next session (remind Ric!)

Ric asked to be reminded to check these before anything else:
1. ✅ (Ric, 2026-11-12) **Status line clears when selecting another member.** Promote/demote someone, then click a different member: the "Promoted/Demoted X…" line under the buttons should disappear. Reselecting during an in-flight change keeps the status (by design). Fixed 2026-11-11 in `Secure.Arm`, not yet seen in-game.
2. ✅ (Ric, Forever, 2026-11-13: no taint, no taint.log written; "Locked (combat)" overlay shown) **T14:** hover and click Promote/Demote in combat (training dummy) with `/console taintLog 1`. These are now EUI-skinned.
3. ✅ (Ric, 2026-11-13: drag, Esc, greyed Hide details/resize all as expected) Open GG in combat, then close it with Esc and drag it.

Seen working in Ric's 2026-11-11 screenshots: grey/white sidebar labels, offline zone in the list, red Delete label, skinned Promote/Demote.

## Slice 1: done and verified in-game (Ric, 2026-11-11)

| Area | State |
|---|---|
| Roster | C_Club scan, secret-value safe; search; online filter; sort online → rank → last seen → name; class colors; last-known zone for offline members |
| Professions | Other members: **names only**. The roster's `professionNRank` is *not* skill on Forever (always 1). Self: real `rank/maxRank` via `GetProfessions` + `GetProfessionInfo` (refreshes on `SKILL_LINES_CHANGED`) |
| Detail panel | Rank, zone, status, professions, notes (officer note only if `C_GuildInfo.CanViewOfficerNote()`), Whisper |
| Promote/Demote | Secure macro buttons (`/gpromote Name`, `LeftButtonUp` + `useOnKeyDown=false`). **Confirmed by the `CHAT_MSG_SYSTEM` line** (pattern built from `ERR_GUILD_PROMOTE_SSS`/`ERR_GUILD_DEMOTE_SSS`), with a 60 s roster override so a stale roster can't re-arm the old rank. Buttons stay locked until confirmed or roster refresh (15 s ceiling). Audit entries go to `GuildGatekeeperDB.guilds[clubId].audit` (no UI yet) |
| Ranks | Add, delete (empty only, confirm popup, red label), Up/Down (`GuildControlGetAllowedShifts` only for i > 1 and > 2 ranks). Rename/permissions open Blizzard's panel (`GuildControlUI_Show()`); GG enters **compact mode** (580 px, sidebar hidden) and docks beside it, then restores width and position on the panel's `OnHide` (deferred if in combat) |
| Window | `ButtonFrameTemplate`, 1150×540, **left sidebar** (`SECTIONS` table in `UI.lua`), remembers last section (`GuildGatekeeperCharDB.section`), Esc closes, drag saves position (not while docked) |
| EllesmereUI | Skinned via `EllesmereUI.RegisterSkin` (Shell, insets, buttons, edit box, checkbox, scroll bar). Secure buttons are also skinned, **out of combat only** (spec §7) |

**Still to test in-game:**
- **T14:** hover and click Promote/Demote in combat with `/console taintLog 1` (secure-button skin).
- Open GG in combat, then close it with Esc and drag it. Brann expects this to be allowed (a parent of secure buttons); it hasn't been verified.
- T8, T9, T10, T10b from the spec §9 are needed for slice 2 (spec, inspect, comms).

## UI round, 2026-11-13 (all verified in-game by Ric on retail; themes on and off)

- **Retail support:** TOC `16001, 120105`; both clients junctioned to the repo folder.
- **Roster:** Columns menu (Lvl, Rank, Zone, Last seen, Professions, Spec, iLvl, Public note, Officer note); sortable headers (click / click again / right-click = default; alts stay under mains); draggable column order (Name fixed); Name column frozen with sideways scrolling.
- **Scroll bars:** vertical = Blizzard `MinimalScrollBar` (as in Guild & Communities); horizontal = `GuildGatekeeperHorizontalScrollBar` (Widgets.xml/.lua: the Minimal art rotated 90 degrees via 8-value SetTexCoord). The sideways bar updates from the list inset's own OnSizeChanged width (reading widths back mid-resize was stale and made it flicker). With EllesmereUI, a skin touch-up turns EUI's vertical thumb line sideways.
- **Window:** resizable via a custom grip that sizes from the pointer position every frame (StartSizing lost overshoot and fought SetClampedToScreen); min 1010x540; Settings > "Reset window size and position" and `/gg reset`. Hide/Show details toggle (out of combat only).
- **Permissions in the detail panel:** Officer note, the Change rank block (Secure.SetShown), and the alt buttons are hidden when the player lacks the permission.
- **Look:** modern ButtonFrame kept (Ric chose not to match the old rank-panel dialog); sidebar in an inset like Guild & Communities' left column; guild header with the Achievements guild tabard (AchievementGuildTabardTemplate coords), the guild name, and member/online counts. Settings > "Use the EllesmereUI theme" (reload prompt).
- **Lint:** `tools/check-lua.js` also flags unknown escape sequences (single-backslash texture paths).

## Code map (`GuildGatekeeper/`)

| File | Role |
|---|---|
| `Core.lua` | Namespace, event dispatcher `ns.On`, SavedVariables init, `ns.IsSecret`/`ns.Safe`, `ns.GuildData()` (per-guild table keyed by club ID), `/gg` |
| `Roster.lua` | Scan + coalescing (0.5 s), throttled `C_GuildInfo.GuildRoster()` (15 s), filters, overrides, cache |
| `Ranks.lua` | Rank list/actions, Blizzard panel + docking |
| `Secure.lua` | Promote/Demote buttons, arming, confirmation, audit, combat overlay |
| `UI.lua` | Window, sidebar + guild header, Roster/Ranks/Settings pages, columns/sorting/sideways scroll, resize, compact mode, EUI skin queue |
| `Widgets.lua` / `Widgets.xml` | Horizontal Minimal-style scroll bar template (rotated Blizzard art) |

Load order (TOC) matters: Core → Roster → Alts → Comms → Ranks → Secure → Widgets.lua → Widgets.xml → UI.

## Dev workflow

- **Live clients:** `World of Warcraft\_forever_\Interface\AddOns\GuildGatekeeper` and `World of Warcraft\_retail_\Interface\AddOns\GuildGatekeeper` are both **junctions** to `<repo>/GuildGatekeeper`, so edits are live in both with no copy step. Retail (12.1.5, Interface 120105) added 2026-11-13; its UI source is `Gethe/wow-ui-source` branch `live`. Retail names can carry `-Realm`; Comms matches exact `Name-Realm` first. Ric wants every change deployed automatically.
- **Reload vs restart:** `/reload` is enough for everything, including new files, textures, and `.toc` changes (verified by Ric on both clients, 2026-11-27). Only editing saved-variable files needs WoW closed.
- **Lint before every handoff:** `cd tools && npm install && node check-lua.js`. It reports parse errors plus the globals each file uses; scan them for typos or locals used above their declaration (this caught real bugs twice).
- **Errors:** Ric has `/console scriptErrors 1`. Window build runs in `xpcall` and forwards errors to `geterrorhandler()`, so failures pop up instead of failing silently.
- **Verify every API** against `Ketho/wow-ui-source-forever` (branch `forever`; game type `camelot` = `Camelot/` overrides on `Mainline/`). Forever is the 12.1 engine with vanilla content.
- **Shell gotcha:** editing Lua via bash heredocs mangles `\n` and `\001`. Write edit scripts to a file first, or use the Edit tool.

## Pitfalls already paid for (don't repeat)

1. Secure buttons need `useOnKeyDown=false`; addon buttons otherwise act on the down phase.
2. **Protected frames can't anchor to regions** (font strings, textures). Anchor them to a Frame at fixed offsets.
3. `GuildControlGetAllowedShifts(1)` errors with "invalid rank order". Never query the GM rank.
4. The server roster lags by up to about 60 s; `C_GuildInfo.GuildRoster()` requests are throttled server-side. Confirm actions from `CHAT_MSG_SYSTEM`, not the roster.
5. `GuildControlSaveRank` (rename) and `C_GuildInfo.Promote` are blocked for addons. API doc flags don't predict this; only in-game tests do.
6. Blizzard's rank panel is a managed UI panel (`area = "left"`). Move GG, never the panel.
7. Lua locals must be declared above first use, or the use silently becomes a global.

## Slice 2 backlog (agreed order)

### 1. Alt linking (spec F4, §5)
**Built and verified in-game by Ric 2026-11-12** (`Alts.lua`, roster grouping in `Roster.Filter`, UI in `UI.lua`; offline logic tests in `tools/test-alts.lua`, 21 checks). Detail panel: "Main & alts" text + Link alt… / Set as main / Unlink; link dialog with search; roster indents alts under mains, `+N` alt count, "Mains only" filter; Ranks page: GM "Alt linking" rank dropdown with rename/removal warning. Non-GM clients fall back to `CanGuildPromote()` until the GM's choice is shared over comms.
- **UI:** an "Alts" block in the detail panel (it fills the empty gap) with "Link alt…" and "Set as main". The link dialog is a search list of guild members (wireframe in spec §2.3). In the roster, alts are indented under their main, with a "Mains only" filter.
- **Data:** `GuildGatekeeperDB.guilds[clubId].links[altGUID] = { main = mainGUID, src = "officer", ts }`, one level only (linking to an alt re-points to its main). Search matches the main's name for alts.
- **Permission (decided by Ric, 2026-11-11):** the GM picks the **lowest rank allowed to link alts**; that rank and every rank above it may link. Example: picking "Officer" also allows "Pastor" and "Guild Master".
  - Store as a rank **order**, not a name (rank names can change). Re-validate after `GUILD_RANKS_UPDATE`: if the GM reorders or deletes ranks, the threshold must follow the intended rank. Store `{ order, nameAtSave }`, and if the name at that order changed, show a warning in Settings.
  - The setting only matters to *other* players' clients once links are shared (F14). It has to reach them from the GM: broadcast it over GG comms (GM-signed by sender rank order 1, verified on receipt via the roster) and cache it per guild. In v1, links are local, so it gates only the link UI on each client.
  - Enforced client-side (receivers drop links from senders below the threshold). It's a convenience rule, not security.
- v2 options: write links into notes (blocked unless T5 passes), import "Alt of X" notes (F15).

### 2. Addon comms (F8, spec §4.3)
**Built 2026-11-12, awaiting multi-player test** (`Comms.lua`; offline tests `tools/test-comms.lua`, 23 checks). Protocol and trust rules are documented at the top of `Comms.lua`. Shares spec, item level (only if `GetAverageItemLevel` exists; unverified on Forever), and profession levels. Alt links (with tombstones in `g.unlinked`) and the GM's threshold sync to all GG users regardless of the share setting. First-load Yes/No prompt (Esc = No) and a Settings section. `/gg comms` prints counters for testers. Not yet: gear item IDs, declared main, the "has addon" filter.
Untested in-game: whisper targets with two-word names; behavior in instances (T10b).
- 2026-11-12 night, Ric's `/gg comms`: `sharing ON · sent 3 · received 3 · dropped 0 · last result 0 · GG users seen 1`. Sends succeed on Forever (result 0 = Success). **But Ric was the only GG user:** GG had been receiving its own GUILD echo, because the name-based self check failed for his two-word name. Fixed in alpha.2: self is identified by the roster entry (`isSelf`/GUID), never whispered, never counted (regression test in test-comms.lua).
- **Next session, ask Ric:** ✅ alone-check confirmed (sent 1 · received 0 · seen 0, 2026-11-12). With a volunteer, ask: whether their professions show levels; whether whispered replies reached them (two-word names); alt-link sync between two linkers; whether item level appears; and the call to keep alt links syncing even for players who answered No.
- Prefix `GGuard`, GUILD channel, self-report only: spec, item level, item IDs, profession **skill levels** (fixes the names-only limitation), declared main.
- Check `Enum.SendAddonMessageResult` by name; re-queue on throttle or lockdown; secret-guard `CHAT_MSG_ADDON`.
- Run T10/T10b first. Show source + age ("reported 2026-11-12") in the UI.

### 3. Settings (EUI plugin)
**Built 2026-11-14; verified in-game by Ric 2026-11-14 on Forever and retail** (section shows, no update popup, every toggle mirrors the other page both ways, EUI search finds "Show the guild crest in the sidebar") (`EUIOptions.lua`). Ric chose "both places": GG's own Settings page stays; with EUI installed, EUI's options sidebar also gets a "Guild Gatekeeper" section (module "Settings", page "General") with the same options (sharing, EUI theme, crest, reset window, open GG). Both read/write `ns.db.settings`; each side refreshes the other (`EUIOptions.Refresh` → `EllesmereUI:RefreshPage()` fast path; `onPageCacheRestore`). The theme toggle in EUI's window uses `EllesmereUI:ShowConfirmPopup{reload = true}` because Blizzard's StaticPopup would open behind EUI's DIALOG-strata panel. To check: section appears with no "needs an update" popup; toggles mirror GG's page both ways; EUI global search finds "crest".
- With EUI installed, `EllesmereUI.RegisterPlugin("GuildGatekeeper", …)` puts the settings pages inside EUI's options window (see `PLUGINS_API.md` in the EllesmereUI repo). Without EUI, use a GG "Settings" sidebar section.
- **Data sharing (decided by Ric, 2026-11-11):** ask on first load with a popup ("Share your character's spec, gear, and profession levels with guildmates who run Guild Gatekeeper?" Yes/No). **Esc, close, or No = off.** The answer is saved to `GuildGatekeeperDB.settings.shareData` (account-wide, `nil` = not asked yet) and can be changed in Settings. No comms are sent until the answer is Yes.
- GM-only setting: "Lowest rank allowed to link alts" (dropdown of current ranks; see item 1).
- Other candidate settings: auto-inspect group, purge-after days, group alts.

### 4. Audit log view
**Built 2026-11-13; verified in-game by Ric 2026-11-14 on Forever and retail** (late-name fix d109365: early reads returned empty names and were archived as 'someone', then duplicated; now one-to-one matching with name fill-in plus cleanup inside the server window; counts dropped 193→133 Forever, 172→101 retail) (`AuditLog.lua`, Audit log section in `UI.lua`, `tools/test-audit.lua` 12 checks). Shows Blizzard's guild event log (invite/join/promote/demote/remove/quit by anyone; QueryGuildEventLog/GetNumGuildEvents/GetGuildEventInfo, the same calls as Blizzard's Guild Log), archived into `guilds[clubId].eventLog` at hour precision with ±1 h de-duplication, plus GG's own records (alt link/unlink/set main, rank add/delete/move, alt-linking rank). Search + category filter (All / Rank changes / Joins & leaves / Alt links). The older `audit` table (GG promote/demote clicks) is still written but no longer shown; the server log covers those.
- New sidebar section listing `audit` entries (ISO date, 24-hour time, who, target, from → to), newest first. The data is already being recorded.

### 5. Inspect (F9, spec §4.2)
- Run T9 first. Forever's inspect frame has no talent tab, so spec may only come from comms.
- **T9 run by Ric 2026-11-14.** Forever (Durin): `GetInspectSpecialization` = 1486, which `GetSpecializationInfoByID` names "Paladin" (DAMAGER), the same as the class name: a one-per-class placeholder, so it's ignored. Item level (`C_PaperDollInfo.GetInspectItemLevel`) = 20 and gear links work. Retail: 66 = Protection, item level 329.
- **In-game 2026-11-15:** targeted inspect, own spec/item level (Forever talent-tree spec), and key bindings (Bindings.xml, own "Guild Gatekeeper" category) verified by Ric on both clients. **Still to test: retail party auto-inspect** (no guildmate available to group with on 2026-11-15; remind Ric later).
- **Built 2026-11-14** (`Inspect.lua`, `tools/test-inspect.lua` 19 checks). Inspects guild members the player targets, or party/raid members, out of combat, never while Blizzard's Inspect window is open; one request every 2.5 s, each member at most every 30 min, a 60 s back-off when a request goes unanswered, and a 30 s re-check while grouped (for members who were out of range). Stores `members[guid].inspected` = spec (retail), item level, item IDs by slot, time. Also uses INSPECT_READY from other inspects (Blizzard's window, other addons) for target/mouseover/focus. Spec and iLvl columns show the newest of shared and inspected values; the detail field "Spec & item level" shows both lines with dates. Setting "Inspect guildmates I target or group with" (default on) on both settings pages.

### 6. Smaller items (2026-11-15)
- **Rank/class filters** (Filter button, per character) and **"runs Guild Gatekeeper"** (GG column with version, filter, detail line): verified by Ric on Forever. Fixed an empty-roster regression (local used above its declaration); `check-lua.js` now fails on that (EARLY).
- **Minimap button + retail addon compartment** (`Minimap.lua`): verified on retail with and without EUI; hides via Hide()/Show() so EUI's button panel collapses. **Still to check on Forever:** minimap button, and the grayed-out "Use the EllesmereUI theme" option when EUI is disabled.
- **Declared main** (`Declared.lua`, M1 message): built, awaiting in-game check.
- **Gear view**: hovering "Spec & item level" in the detail panel lists equipped items by slot (inspected items for others, live for yourself), quality-colored with icons; names load on demand. Built, awaiting in-game check. Each character speaks only for itself (M1 sets only the sender's record), so nobody can make claims about others' characters. The picker lists the account's characters GG has seen log in (`guilds[clubId].myChars`). Detail panel shows "Says: alt of X" / "Named as main by A, B" under the officer links.

### 7. Bank section (2026-11-15)
**Verified in-game by Ric 2026-11-15** on Forever (gold only; no tabs) and retail (238 items, logs; bank window unaffected). Bank opening is detected via PLAYER_INTERACTION_MANAGER_FRAME_SHOW (GuildBanker); GUILDBANKFRAME_OPENED never fired. (`Bank.lua`, Bank page in `UI.lua`, `tools/test-bank.lua` 16 checks). Forever has a guild bank (`C_GuildBank.IsGuildBankEnabled()` = true; Ric's guild has gold but no tabs yet). The game only answers bank questions at the bank, so on GUILDBANKFRAME_OPENED GG asks for each viewable tab, its log, and the gold log one at a time (waits for GUILDBANKBAGSLOTS_CHANGED / GUILDBANKLOG_UPDATE, 3 s timeout) and saves `guilds[clubId].bank` (money, tabs with items aggregated by link, archived log with the audit log's one-to-one hour matching). Page: search, Contents/Log, tab filter, All/Items/Gold, gold with saved time; item tooltips on hover, shift-click links. Not yet: sharing bank copies between GG users.

### Next (2026-11-16)
- 2026-11-18: **0.3.0-alpha.2** (secret-GUID fix + kayDANGER's feedback, checked by Ric) going to testers (`.release/GuildGatekeeper-0.3.0-alpha.2.zip`) to verify GG-to-GG sync: GG column, shared spec/item level/professions, alt-link sync, declared mains, party auto-inspect. Work through their results first.
- 2026-11-21 to 11-24: **0.3.0-alpha.3** (not zipped yet): version label, Invite… (secure clicks on Blizzard's Invite Member button; `/ginvite` from a macro and `C_GuildInfo.Invite` are both blocked), Remove… (secure `/gremove`), Charts page (classes/specs/professions, max level, click a bar for the roster), Ranks page online counts and GM-only edit buttons. **Verified in-game by Ric 2026-11-24:** all of these (retail and Forever charts, both themes; Invite with the guild window closed and open; Remove hidden at low rank), plus retail party auto-inspect (~2 s after grouping) and declared mains with two characters (including Mains only). Sol (retail) offered to test GG-to-GG.
- kayDANGER (retail, alpha.2) reported 2026-11-22: no errors or problems since that update.
- 2026-11-24: `.release/GuildGatekeeper-0.3.0-alpha.3.zip` built for private distribution (Sol and others).
- Forever verified by Ric 2026-11-24: minimap button (show, left/right click, drag) and the grayed EUI option. Version label moved to two lines (clipped in Blizzard's font; fix is after the alpha.3 zip).
- Then pick from **`docs/future-ideas.md`** (11 parked ideas).

### Later
- Bank section (Ric mentioned a Guild Bank tab).
- Minimap/addon-compartment button.
- Rank and class filters on the roster.
- Sidebar scrolling once there are more entries than fit.

## Open questions for Ric (carry forward)

- ~~Spec §10 Q1/Q2~~ answered 2026-11-11 (see items 1 and 3 above).
- Bank tab scope: view contents, logs, or withdrawal limits?
