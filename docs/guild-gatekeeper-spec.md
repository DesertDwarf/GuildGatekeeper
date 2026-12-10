---
title: Guild Gatekeeper — v1 design spec
relevance: Design spec for the Guild Gatekeeper addon on WoW Forever covering the v1 feature cut, UI wireframes, the secure promote/demote button, data collection (C_Club roster, inspect, addon comms), SavedVariables layout, the EllesmereUI theme, and the pre-coding /run test plan.
tags: [guild-gatekeeper, wow, forever, addon, spec, guild-ranks, secure-button, savedvariables, ellesmereui]
created: 2026-11-11
status: v0.3 — Brann review applied; all must-have in-game tests passed (2026-11-11); awaiting Ric's approval
author: Sam
---

# Guild Gatekeeper — v1 design spec

Builds on the project brief (Clairvoyance workspace: `.clairvoyance/Docs/project-brief.md`, not in git). Ric's in-game results from 2026-11-11 are treated as ground truth. **No code until Ric approves this spec.**

**Legend:** ✅ tested in-game by Ric · 📄 confirmed in Forever UI source, not tested in-game · ❓ untested and unconfirmed, so it goes on the test list (§9)

**Source checked:** `Ketho/wow-ui-source-forever`, branch `forever`, sparse clone on 2026-11-11. Forever's game type is `camelot`, and its TOCs load `[Game]` = `Camelot/` overrides on top of `[Family]` = `Mainline/`. EllesmereUI's client gate describes Forever as "the 12.1 engine with vanilla content". So **Midnight-era restrictions apply** (secret values, `HasRestrictions`, chat-messaging lockdown), even though the content is vanilla.

> **Lesson from Ric's tests:** `C_GuildInfo.Promote` is *not* flagged `HasRestrictions` in the generated docs, yet it was blocked from `/run`. The doc flags are a hint, not a verdict. Anything that writes guild state stays ❓ until it has been tested.

---

## 1. Feature list and v1 cut

| # | Feature | v1 | Notes |
|---|---|---|---|
| F1 | Searchable, sortable roster (name, rank, level, class, zone, last online, notes, professions) | ✅ v1 | `C_Club` member info (§4.1) |
| F2 | Filters: online only, rank, class, mains only, "has addon" | ✅ v1 | Client-side |
| F3 | Member detail panel (roster fields, alts, spec, item level, gear, data freshness) | ✅ v1 | |
| F4 | Main-to-alt linking (local, account-wide) | ✅ v1 | §5 |
| F5 | Promote/demote buttons (one click = one step) | ✅ v1 | Secure macro button (§3) |
| F6 | "Set rank to X" helper: shows the steps remaining; the button stays armed until the target is reached | ✅ v1 | Still one click per step, so no bulk |
| F7 | Rank editor: add, delete (empty ranks only), move up/down; **rename hands off to Blizzard's rank settings** | ✅ v1 | Add/delete/up ✅, down ✅ (T3). `GuildControlSaveRank` is **blocked** from addon code ✅❌ (T1) |
| F8 | Addon comms: members running Guild Gatekeeper share their own spec, item level, gear, professions, and main | ✅ v1 | §4.3 |
| F9 | Opportunistic inspect (target or group member, out of combat) | ✅ v1 | §4.2. Spec via inspect ❓ (T9) |
| F10 | EllesmereUI skin when EUI is installed | ✅ v1 | §7. Cheap through EUI's public API |
| F11 | Local audit log of rank changes made through Guild Gatekeeper | ✅ v1 | Small. Useful for officers |
| F12 | Rank permission flags editor | ⏭ v2, likely ❌ | Probably blocked like `GuildControlSaveRank` (T2 would confirm). v1 shows the flags read-only, plus an "Open Blizzard rank settings" button |
| F13 | Write alt links into public/officer notes | ⏭ v2 | Depends on T5 (`C_GuildInfo.SetNote` is `HasRestrictions`) |
| F14 | Share alt links between officers over comms | ⏭ v2 | Needs a trust model (who may assert links) |
| F15 | Import alt links from existing note conventions ("Alt of X") | ⏭ v2 | Parser only, read-only. Easy follow-on |
| F16 | Bulk promote/demote | ❌ never | Each step requires a hardware click on a secure button |
| F17 | Invite/kick | ❌ out of scope | Same taint class as promote. Blizzard UI covers it |

---

## 2. UI layout

One movable window (`GuildGatekeeperFrame`) with three tabs. Open it with `/gg`, `/guildgatekeeper`, or the minimap/addon-compartment button. Rows are pooled, recycled frames inside a `ScrollBox` (`CreateScrollBoxListLinearView`). Both are in the Mainline family, which Camelot inherits (📄). The window is not secure; only the two promote/demote buttons are (§3).

### 2.1 Roster tab (list + detail)

```wireloom
window "Guild Gatekeeper — <XP Church>":
  tabs:
    tab "Roster" active badge="142"
    tab "Ranks"
    tab "Settings"
  row:
    input placeholder="Search name, note, zone, profession…" type=search
    combo "Rank" value="All"
    combo "Class" value="All"
    checkbox "Online" checked label-right
    checkbox "Mains only" label-right
  row:
    col fill:
      panel:
        row:
          text "Name" bold
          spacer
          text "Lvl" bold
          text "Rank" bold
          text "Zone" bold
          text "Last seen" bold
        divider
        row:
          text "Benaiah Savan"
          spacer
          text "60"
          text "Officer"
          text "Ironforge"
          text "online"
        row:
          text "  ↳ Tirzah Savan (alt)" muted
          spacer
          text "42"
          text "Member"
          text "—"
          text "2026-11-09"
        row:
          text "Jael Morrow"
          spacer
          text "38"
          text "Initiate"
          text "Westfall"
          text "online"
    col 320:
      section "Benaiah Savan" badge="addon v1.0":
        kv "Class / spec" "Paladin · Holy (reported)"
        kv "Item level" "58 (inspected 2026-11-10)"
        kv "Professions" "Mining 300 · Blacksmithing 285"
        kv "Rank" "Officer (2 of 8)"
        kv "Public note" "Tank, raids Tue"
        kv "Officer note" "Loot council"
      section "Alts":
        list:
          item "Tirzah Savan (42)"
        row:
          button "Link alt…"
          button "Set as main"
      section "Rank":
        row:
          button "Promote" primary
          button "Demote"
        combo "Target rank" value="Officer"
        text "Target reached" muted
      row:
        button "Inspect"
        button "Gear…"
        button "Whisper"
```

- Search matches on name, both notes (when the officer note is viewable), zone, profession, rank name, and the main's name. That way, searching for a main also finds its alts.
- Alts are indented under their main when "group alts" is on (default). With "Mains only", only mains appear.
- Every derived value shows its **source and age**: *reported* (addon comms), *inspected*, or *roster*.

### 2.2 Ranks tab (rank editor)

```wireloom
window "Guild Gatekeeper — Ranks":
  tabs:
    tab "Roster"
    tab "Ranks" active
    tab "Settings"
  list:
    slot "1 · Guild Master" state=locked:
      text "1 member · can't move or delete" muted
    slot "2 · Officer":
      row:
        text "Officer" bold
        spacer
        button "▲" disabled
        button "▼"
        button "Delete" disabled
      text "3 members · delete needs an empty rank" muted
    slot "3 · Raider" active:
      row:
        text "Raider" bold
        spacer
        button "▲"
        button "▼"
        button "Delete" disabled
      text "11 members" muted
    slot "8 · Initiate":
      row:
        text "Initiate" bold
        spacer
        button "▲"
        button "▼" disabled
        button "Delete" accent=danger
      text "0 members" muted
  footer:
    row:
      button "Add rank" primary
      button "Rename / permissions…"
      spacer
      text "Ranks: 8 / 10" muted
```

Behavior, mirroring `Blizzard_GuildControlUI.lua` (📄):
- **Delete** is enabled only when `GetNumMembersInRank(i) == 0`. This matches Ric's ✅ finding. It is *also* disabled on the last rank when the rank above it has the authenticator flag (`C_GuildInfo.GuildControlGetRankFlags(i-1)[18]`).
- **▲/▼** enabled state comes from `GuildControlGetAllowedShifts(i)`. Disable every arrow after a click until `GUILD_RANKS_UPDATE` fires, as Blizzard does (`GuildControlUI_DisableRankButtons`).
- **Rename: blocked for addons (T1, 2026-11-11).** `GuildControlSetRank(i); GuildControlSaveRank(newName)` (the Blizzard pattern from `Blizzard_GuildControlUI.xml:33–34`) raised *"ForceTaint_Strong has been blocked from an action only available to the Blizzard UI"* when run from `/run`. GG shows each rank name read-only, with a **"Rename in Blizzard UI"** button that opens Blizzard's guild rank settings. `GuildControlUI_Show()` (Blizzard's own bootstrap function) opens just that panel from addon code ✅ T19. To make it feel built in, **GG moves its own window, not Blizzard's**. The rank panel is a managed UI panel (`UIPanelWindows["GuildControlUI"] = { area = "left", … }` 📄 `UIPanelWindows.lua:33`), so Blizzard's panel manager snaps it back to the left slot (T20 ✅ confirmed this). GG therefore leaves the panel where it is and, out of combat, repositions its own window just right of `GuildControlUI:GetRight()`, restoring its saved position when the panel closes (`OnHide` hook via `HookScript`, which is non-tainting). Rename happens in Blizzard's edit box, and GG's list refreshes on `GUILD_RANKS_UPDATE`. GG never touches `UIPanelWindows` or calls `SetPoint` on Blizzard's frame.
- **Add** calls `GuildControlAddRank(name)` ✅. Cap at `MAX_GUILDRANKS` (📄 Blizzard uses it; value to confirm in-game).
- Ranks are only editable when `IsGuildLeader()`. Officers get a read-only view.
- Each edit fires a `GUILD_RANKS_UPDATE`, and the view always re-reads from the API. No optimistic local state.

### 2.3 Link alt dialog

```wireloom
window "Link alt to Benaiah Savan":
  input placeholder="Search guild members…" type=search
  list:
    item "Tirzah Savan · 42 · Paladin"
    item "Tirzah Morrow · 12 · Mage"
  checkbox "Also set note (v2, needs T5)" disabled label-right
  footer:
    button "Cancel"
    button "Link" primary
```

---

## 3. Secure promote/demote design

**Constraint (✅):** `C_GuildInfo.Promote/Demote` is blocked from tainted code. `/gpromote First Last` and `/gdemote First Last` work from chat and macros. They are registered via `SlashCommandUtil.CheckAddSecureSlashCommand` (📄 `SlashCommands.lua:778–792`). The command passes `msg` straight to `C_GuildInfo.Promote(msg)`, which is why quoted names are a silent no-op (✅).

**Design:** two persistent buttons in the detail panel, each a `SecureActionButtonTemplate` with `type="macro"` and `macrotext` set. On click, `SECURE_ACTIONS.macro` runs `C_Macro.RunMacroText(text, button)` (📄 `SecureTemplates.lua:450–461`).

```lua
-- Created eagerly at PLAYER_LOGIN (never lazily on first /gg, which could be in combat).
-- Parent: the detail panel. Anchor the buttons TO the panel; never anchor insecure frames
-- to these buttons, or the panel becomes indirectly protected.
local promote = CreateFrame("Button", "GuildGatekeeperPromoteButton", detail,
    "SecureActionButtonTemplate, UIPanelButtonTemplate")
promote:SetAttribute("type", "macro")
promote:RegisterForClicks("LeftButtonUp")  -- up phase only, left button only
promote:SetAttribute("useOnKeyDown", false) -- REQUIRED: without it, addon buttons act on the DOWN phase (see click note)

-- Called when the selected member changes (out of combat only).
local function ArmRankButtons(member)
    if InCombatLockdown() then return QueueAfterCombat(ArmRankButtons, member) end
    local name = member.name  -- Forever is realmless: roster names have no "-Realm" (T6 ✅); never quote
    if not IsSafeMacroName(name) then return DisarmRankButtons("invalid name") end
    promote:SetAttribute("macrotext", "/gpromote " .. name)
    demote:SetAttribute("macrotext",  "/gdemote "  .. name)
    promote:SetEnabled(CanPromote(member)); demote:SetEnabled(CanDemote(member))
end

promote:SetScript("PostClick", function(self, button, down)
    if down then return end   -- belt-and-braces; only the up phase is registered
    BeginRankChangeWait(selectedMember, "promote")  -- debounce (rule 4)
end)
```

Rules:
1. **One click = one step = one member.** There's no loop and no bulk queue. The "target rank" helper only re-arms the same button and shows "N steps left".
2. **Never quote the name.** Pass `First Last` verbatim. `IsSafeMacroName` rejects names longer than `Constants.ChatFrameConstants.MaxCharacterNameBytes` (the same check Blizzard applies) and names containing newlines, `/`, `|`, or any control character, so a crafted name can't inject a second macro line or an escape sequence. The name only ever comes from roster data, never from notes.
3. **Combat:** `SetAttribute`, `SetPoint`, `SetSize`, `Show`, and `Hide` on the secure buttons are blocked during combat lockdown.
   - On `PLAYER_REGEN_DISABLED`, only show an insecure "Locked (combat)" overlay. Don't touch the buttons themselves; whether `SetEnabled` is allowed on a protected button in combat is ❓ T11c.
   - Selecting another member during combat updates the detail panel, but the overlay stays until `PLAYER_REGEN_ENABLED`. Then `ArmRankButtons` runs for the current selection, so the buttons never fire at a stale name.
   - Showing or hiding the *parent window* in combat is allowed; the protected children follow it.
   - The buttons are never pooled and never live inside a ScrollBox.
4. **Debounce:** `PostClick` (insecure, allowed) ignores `down == true` and then disables both buttons until the new rank is confirmed (rule 6), or for at most 3 s. On timeout, show **"no confirmation — refresh roster"** and re-arm. Never re-arm silently. A double click can't promote twice: the second click lands on a disabled button (✔ by T11b).
5. **Gating (insecure, display only):** `CanGuildPromote()` / `CanGuildDemote()` for the player's own rank, plus `C_GuildInfo.IsGuildRankAssignmentAllowed(guid, targetRankOrder)` (📄 used in `GuildRoster.lua`). Promotions can't go above `myRankOrder + 1`, matching Blizzard's dropdown. The GM (rank order 1) is never a demote target, and nobody can be promoted into rank 1 (T18).
6. **Confirmation:** after a click, call `C_GuildInfo.GuildRoster()` (throttled) and listen for `GUILD_ROSTER_UPDATE`, `CLUB_MEMBER_UPDATED`, and `CHAT_MSG_SYSTEM`. Which of these fires, and how fast, is ❓ T16.
   - Match system messages against the localized globals `ERR_GUILD_PROMOTE_SSS` / `ERR_GUILD_DEMOTE_SSS` and the failure strings, never English text. Guard every chat payload with `issecretvalue` (📄 `FrameScriptDocumentation.lua`) before comparing it.
   - On a confirmed change, write the audit entry (F11). On a mismatch or a failure message, show "no change — check name/permissions".
7. **Alternative to retest (T4):** the Blizzard roster dropdown uses `C_GuildInfo.SetGuildRankOrder(guid, rank)` (📄 `GuildRoster.lua:40`), which could set a rank directly from any secure context. It is `HasRestrictions`, and Ric hasn't tested it, so v1 assumes it's blocked. If T4 shows it works from `/run`, F6 becomes a single call. That's unlikely.
8. **Skin:** the two secure buttons stay **stock** (un-skinned) in v1. See §7 and T14.

**Click note (📄, corrected after T11 failed in-game on 2026-11-11):** `SecureActionButtonTemplate` calls `SecureActionButton_OnClick(self, button, down)` with **no** `isKeyPress`/`isSecureAction` arguments for addon-created buttons (`SecureTemplates.xml:6–8`: *"for now AddOns won't be able to have isKeyPress or isSecureAction set"*). The handler therefore uses the `useOnKeyDown` attribute, falling back to the `ActionButtonUseKeyDown` CVar (on by default), and acts only on the **down** phase. With only `LeftButtonUp` registered and no attribute, the click does nothing, which is exactly what T11 showed. Fix: keep `LeftButtonUp` (so PostClick fires once, after the action: Brann's 🔴 still holds) **and** set `useOnKeyDown=false`. ✅ T11 passed with this setup (2026-11-11).

---

## 4. Data collection

```mermaid
flowchart LR
  R[C_Club guild roster<br/>everyone, always] --> C[(GuildGatekeeperDB cache)]
  I[Inspect<br/>nearby, on demand] --> C
  A[Addon comms GUILD<br/>members running GG] --> C
  C --> UI[Roster + detail<br/>source + age shown]
```

### 4.1 Roster API (everyone, no addon needed)

Primary source: `C_Club.GetGuildClubId()` → `C_Club.GetClubMembers(clubId)` → `C_Club.GetMemberInfo(clubId, memberId)` (📄 `ClubDocumentation.lua`). This is the same path Blizzard's Communities roster uses. `ClubMemberInfo` fields include `guid, name, level, classID, race, zone, guildRank, guildRankOrder, memberNote, officerNote, presence, lastOnline{Year,Month,Day,Hour}, profession1ID/Name/Rank, profession2ID/Name/Rank`.

- **Professions come from the roster** ✅ (T6, 2026-11-11: `Mining 1 · Blacksmithing`). No inspect or comms needed for professions; comms self-report is only a freshness bonus.
- Refresh: call `C_GuildInfo.GuildRoster()` (📄) on open and at most every 15 s. Rebuild on `GUILD_ROSTER_UPDATE` / `CLUB_MEMBER_UPDATED` (📄 events exist).
- **Secret values.** `GetClubMembers`/`GetMemberInfo` are `SecretInChatMessagingLockdown` (📄). A secret value can't be compared, concatenated, used as a table key, or stored, and any of those throws.
  - Skip scans up front while `C_ChatInfo.InChatMessagingLockdown()` (📄 `ChatInfoDocumentation.lua:293`, existence ❓ T15) or `InCombatLockdown()` is true. Feature-detect it (`local f = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown`) rather than assuming it.
  - Lockdown can start **mid-scan**, so guard every field as well: `issecretvalue(v)` (📄) before use. A secret `guid` means skip that member (the GUID is the key). Any other secret field keeps its cached value.
  - **Never write a secret value into GuildGatekeeperDB.**
- **Nil handling.** `GetGuildClubId()` can return nil before clubs initialize (`RequiresClubsInitialized` 📄). `GetMemberInfo` can return nil or a partial table. `lastOnline*` is nil for online members. Nil-guard each field, and retry on `CLUB_STREAMS_LOADED`/`INITIAL_CLUBS_LOADED` (❓ event names) or a short timer.
- **Scan cost.** `CLUB_MEMBER_UPDATED` fires once per member. Coalesce events with a 0.5 s timer, rebuild dirty members only, and for large guilds spread a full rebuild across frames with a per-frame time budget.
- Legacy fallback `GetGuildRosterInfo(i)`: Forever's own Blizzard UI never calls it (📄 grep of the mirror). Keep it **out** of v1 unless T6b shows it works *and* C_Club turns out to be unreliable.
- Key members by **GUID**, not name. Names are display-only and are used to build the macrotext.

### 4.2 Inspect (non-addon members, nearby only)

- Triggers: the user clicks "Inspect" on a member who is the target, in the group, or on mouseover. Also an optional auto-inspect of group members, at most 1 request per 2 s, out of combat, only when `CanInspect(unit)` returns true.
- `NotifyInspect(unit)` → `INSPECT_READY` → `GetInventoryItemLink(unit, slot)` for slots 1–19 (Forever keeps the ranged slot 📄 `Camelot/Blizzard_InspectUI_Overrides.lua`) → `ClearInspectPlayer()`.
- **Spec via inspect:** `C_SpecializationInfo.GetInspectSpecialization` exists in the Mainline inspect code, but Forever's Camelot inspect frame has only Paper Doll and Guild tabs, with no talents. ❓ T9. If it returns 0, inspect yields gear and item level only, and spec comes from comms.
- Item level: compute an average from links via `C_Item.GetDetailedItemLevelInfo` (❓ minor). Cache item IDs, not full links.
- Don't fight other inspect addons or the Blizzard inspect frame. Skip if `InspectFrame` is shown, and drop results whose GUID doesn't match the request.

### 4.3 Addon comms (members running Guild Gatekeeper)

- Prefix `GGuard` (≤16 chars). Register it **once at load** with `C_ChatInfo.RegisterAddonMessagePrefix` (otherwise replies are never received). Send via `C_ChatInfo.SendAddonMessage(prefix, msg, "GUILD")` (📄).
- **Check the `SendAddonMessageResult` return** against `Enum.SendAddonMessageResult.*` names, never raw numbers (📄: `Success`, `AddonMessageThrottle`, `ChannelThrottle`, `AddOnMessageLockdown`, `NotInGuild`, …). On a throttle or lockdown result, re-queue with jittered backoff. Don't drop the message, and treat the failure as non-fatal.
- Each member **self-reports only their own character**: own spec from `C_SpecializationInfo.GetSpecialization()` + `GetSpecializationInfo` (📄, used by EUI's Forever talent module), own equipped item IDs + average item level, own professions, and the main they declared in GG settings.
- Messages (≤255 bytes, versioned, `;`-separated):
  - `H1;<ver>;<dataHash>` — hello, sent on login and on joining the guild, after a random 5–30 s delay (avoids a burst of hellos when everyone logs in at raid time).
  - `S1;<specID>;<ilvl>;<prof1ID>:<rank>;<prof2ID>:<rank>;<mainGUID or ->` — summary.
  - `G1;<slot>=<itemID>,…` — gear, split into chunks under 255 bytes.
  - `Q1;<guid>` — request a full record from one member, sent only when their hash differs from the cache. Targeted via `WHISPER`, not broadcast. WHISPER needs a name, so keep a GUID→name map from the roster, and only send to members who are online (offline whispers fail).
- Throttle: our own token bucket (about 1 message per 0.25 s, burst 10) plus the result-enum check. **No ChatThrottleLib in v1** (Brann: the traffic is tiny, and CTL's value is fairness across many addons). Revisit only if T10b shows dropped sends.
- Lockdown: pause sending in instances during encounters/combat. Messaging lockdown may block or delay comms (❓ T10b). Flush the queue after lockdown ends.
- **Receive path:** in `CHAT_MSG_ADDON`, check `issecretvalue` on prefix, text, and sender before touching them, and drop secret payloads.
- **Trust:** any addon can send on the `GGuard` prefix, so self-reported data is labeled "reported" in the UI and never drives rank actions. Validate every field on receipt (numeric ranges, known slot IDs, GUID format), and drop malformed messages silently.

---

## 5. Main-to-alt linking

- v1 is **local and account-wide**. Links live in `GuildGatekeeperDB.guilds[key].links[altGUID] = mainGUID`. Only one level is allowed: linking to an alt re-points the link to that alt's main.
- Members running GG can declare their own main (F8). A declared link is shown as "self-declared", and an officer link set locally as "officer". If the two conflict, the UI shows both.
- If a linked GUID leaves the guild (it disappears from the roster for more than 7 days), mark the link stale. Don't delete it; give the user a "Clean up" button.
- v2: write links into notes (T5) and share officer links (F14).

---

## 6. SavedVariables layout

```toc
## SavedVariables: GuildGatekeeperDB
## SavedVariablesPerCharacter: GuildGatekeeperCharDB
## OptionalDeps: EllesmereUI
```

```lua
GuildGatekeeperDB = {
  schema = 1,                          -- bump and migrate on change
  settings = { groupAlts = true, autoInspectGroup = false, shareData = true,
               minimap = { hide = false } },
  guilds = {
    ["<guildClubId>"] = {               -- C_Club.GetGuildClubId() (stability ❓ T6); realm/name kept for display + fallback
      realm = "<GetRealmName()>", name = "<guild name>",   -- realm names may contain spaces
      lastScan = 1794457000,
      members = {
        ["Player-xxxx-xxxxxxxx"] = {
          name = "Benaiah Savan", classID = 2, level = 60,
          lastSeen = 1794457000,         -- server time we last saw them in the roster
          spec  = { id = 65, src = "reported", ts = 1794457000 },
          ilvl  = { v = 58,  src = "inspected", ts = 1794450000 },
          gear  = { src = "inspected", ts = 1794450000, [1] = 12345, [2] = 23456 }, -- slot -> itemID
          profs = { src = "roster", ts = 1794457000, { id = 186, rank = 300 }, { id = 164, rank = 285 } },
          addon = { ver = "1.0.0", hash = "a1b2", ts = 1794457000 },
          declaredMain = nil,           -- GUID they self-declared via comms
        },
      },
      links = { ["<altGUID>"] = { main = "<mainGUID>", src = "officer", ts = 1794457000 } },
      audit = {                         -- ring buffer, keep the last 500
        { ts = 1794457000, by = "<actorGUID>", byName = "<display name>", target = "<guid>", from = 3, to = 2, kind = "promote" },
      },
    },
  },
}

GuildGatekeeperCharDB = { schema = 1, window = { point = "CENTER", x = 0, y = 0, w = 860, h = 520 },
                        tab = "roster", myMain = nil }
```

- Timestamps use `GetServerTime()`. The UI shows ISO dates and 24-hour time.
- Key by GUID throughout, including the audit `by`. Store item IDs, not links, to keep the file small.
- Guild key: the guild club ID is a stable opaque ID (📄 `GetGuildClubId`). Whether it stays stable across sessions and guild renames is ❓ (check T6 on two logins). If it doesn't, fall back to `realm/name` with the fields above kept for migration.
- **Never store a secret value** (§4.1). Migrations run on `schema` from day one.
- Purge members who have been absent for more than 90 days (configurable).

---

## 7. EllesmereUI theme on Forever

**Feasible, low cost** (📄 from source, ❓ T12 in-game):
- `EllesmereUI.toc` lists `## Interface: …, 16001`, and the suite ships an `EllesmereUIForeverEssentials` module (`AllowLoadGameType: camelot`). EUI officially targets Forever. Checked at commit `d83ffb7`, 2026-11-10.
- EUI has a **public third-party skinning API** (`SKINNING_API.md`, `EllesmereUIBlizzardSkin_SkinAPI.lua`, `apiVersion = 4`). Usage: `EllesmereUI.RegisterSkin("GuildGatekeeper", function(S) … end)`, with primitives `S.Shell`, `S.Button`, `S.EditBox`, `S.Dropdown`, `S.ScrollBar`, `S.Tab`, `S.Checkbox`, `S.CloseButton`, and `S.SortHeaderBar`. Callbacks are pcall-isolated and idempotent. Keep `S` and apply it to pooled roster rows as they're created.
- Integration is about 40 lines: add `## OptionalDeps: EllesmereUI` and guard with `if EllesmereUI and EllesmereUI.RegisterSkin`. Without EUI, GG uses stock Blizzard templates. **No EUI code or assets are copied**, so there's no licensing question.
- **Secure promote/demote buttons are skinned (changed 2026-11-11, slice 1).** Reviewing EUI's `WSkin.Button` showed it does a one-time setup only: it fades textures and adds a fill, a HIGHLIGHT-layer hover, and a border. It adds no scripts, hooks, or combat-time updates. GG applies it to the secure buttons only out of combat (deferred to `PLAYER_REGEN_ENABLED` otherwise). T14 (hover and click in combat with `taintLog`) is still to be run; if it shows ADDON_ACTION_BLOCKED, pass `secure=true` buttons to nothing (one-line revert in `UI.lua`).

---

## 8. Architecture sketch (for later — not code)

| File | Role |
|---|---|
| `GuildGatekeeper.toc` | `## Interface: 16001, 120107` (one TOC for Forever and retail), SavedVariables, OptionalDeps. AddOns list: `## Category: Guild` (exactly as GuildTome, so they share the header on Forever) and `## IconTexture: Interface\AddOns\GuildGatekeeper\Media\Logo` (the logo, Ric 2026-11-27; was the guild tabard icon). No `## Group`: GG has no sub-modules. TOC changes are picked up by `/reload` on current clients (Ric, 2026-11-27) |
| `Core.lua` | Events, DB init and migration, slash commands |
| `Roster.lua` | C_Club scan, model, search/filter |
| `Ranks.lua` | Rank editor calls (§2.2) |
| `Secure.lua` | Promote/demote buttons, combat queue (§3) |
| `Inspect.lua`, `Comms.lua` | §4.2, §4.3 |
| `UI/*.lua` | Frames, ScrollBox, EUI skin hook |

No Ace3 dependency. Libraries: LibStub only, plus CTL if Brann recommends it.

---

## 9. In-game tests for Ric before coding

**Ground rules**
- Use **two throwaway test ranks** at the bottom (`GGTestA`, `GGTestB`) and a **test alt** in the guild. Never run these on a real rank or member.
- Each cell is one chat line. All lines are under 255 characters. Where a test has ①②, run them in order.
- `<Test Alt>` is a placeholder: type the real name **without the angle brackets and without quotes**, e.g. `Benaiah Savan`.
- `/run` locals don't survive to the next line. Globals do: `GGM` (set by T4 ①) and `GGT` (the frame named in T11 ①) are reused later on purpose.
- Record ✅/❌ and the **exact** error text in the project brief's test table.

| # | Purpose | Command(s) | Pass looks like |
|---|---|---|---|
| T0 | Setup: two test ranks | `/run GuildControlAddRank("GGTestA") GuildControlAddRank("GGTestB")` (✅ API) | Two new bottom ranks |
| T1 | **Rename rank** — ❌ **blocked** (2026-11-11: ForceTaint_Strong on ①; ② still printed `GGTestA`) | ① `/run local n=GuildControlGetNumRanks() GuildControlSetRank(n) GuildControlSaveRank("GGRenamed")` ② `/run print(GuildControlGetRankName(GuildControlGetNumRanks()))` | Done. Rename goes through Blizzard UI (§2.2) |
| T2 | Permission flag write — ❌ **blocked** (2026-12-04, retail: `GuildControlSetRankFlag` alone raised "*** ForceTaint_Strong *** has been blocked from an action only available to the Blizzard UI"; the Lua line still finished ("set ok" printed), so the block is the popup, not a Lua error; save step not needed). Reading works: `C_GuildInfo.GuildControlGetRankFlags(order)` gives flag 2 = `GUILDCONTROL_OPTION2` "Guildchat Speak", 11 = `GUILDCONTROL_OPTION11` "View Officer Note", 12 = `GUILDCONTROL_OPTION12` "Edit Officer Note". Rank permissions stay in Blizzard's rank panel (Ranks page "Rename / permissions…"). Original plan: Permission flag write (v2, but cheap to learn now). Flag 2 = **guild chat speak**, on the **bottom test rank only** | ① `/run GGF=C_GuildInfo.GuildControlGetRankFlags(GuildControlGetNumRanks())[2] print(GGF)` ② `/run GuildControlSetRank(GuildControlGetNumRanks()) GuildControlSetRankFlag(2,not GGF)` ③ repeat ① | ③ prints the opposite of ①. Then run ② again to flip it back |
| T3 | **Shift rank down** ✅ (2026-11-11) (only the two test ranks swap) | `/run GuildControlShiftRankDown(GuildControlGetNumRanks()-1)` | `GGTestA`/`GGTestB` swap. Run it again to restore the order |
| T4 | `SetGuildRankOrder` from addon code | ① `/run local c=C_Club.GetGuildClubId() for _,m in ipairs(C_Club.GetClubMembers(c)) do local i=C_Club.GetMemberInfo(c,m) if i and i.name=="<Test Alt>" then GGM=i end end print(GGM and GGM.guid)` ② `/run C_GuildInfo.SetGuildRankOrder(GGM.guid,GGM.guildRankOrder+1)` | ① prints a GUID. ② expect ❌ ForceTaint. If it works, F6 simplifies |
| T5 | Write a note from addon code — ❌ **blocked** (2026-11-13, Forever: ForceTaint_Strong for public and officer) | `/run C_GuildInfo.SetNote(GGM.guid,"GG test",true)` (after T4 ①) | ✅ unlocks F13 |
| T6 | **C_Club roster fields** ✅ (2026-11-11: professions filled, no realm in names) | `/run local c=C_Club.GetGuildClubId() local i=C_Club.GetMemberInfo(c,C_Club.GetClubMembers(c)[1]) print(c,i.name,i.guildRankOrder,i.zone,i.profession1Name,i.profession1Rank,i.profession2Name)` | Professions not nil = free profession data. Note `c`, and compare it on a second login (guild key stability) |
| T6b | Legacy roster API (low priority) | `/run print(GetGuildRosterInfo(1))` | Only matters if C_Club proves unreliable |
| T7 | **Name format** — ✅ answered by T6 (2026-11-11): names have no `-Realm`; Forever is realmless | — | No realm stripping needed |
| T8 | Own spec | `/run local s=C_SpecializationInfo.GetSpecialization() print(s, C_SpecializationInfo.GetSpecializationInfo(s))` | Spec index + ID + name |
| T9 | Inspect spec/gear | Target a guildie. ① `/run NotifyInspect("target")` ② after 2 s: `/run print(C_SpecializationInfo.GetInspectSpecialization("target"), GetInventoryItemLink("target",1))` | Spec ID ≠ 0 means inspect gives spec |
| T10 | Addon comms | `/run print(C_ChatInfo.RegisterAddonMessagePrefix("GGuardT"), C_ChatInfo.SendAddonMessage("GGuardT","hi","GUILD"))` | Second value is the result enum (0 = `Success`) |
| T10b | Comms in an instance | Repeat T10 inside a dungeon, both in and out of combat | Learn the lockdown result (e.g. 11 = `AddOnMessageLockdown`) |
| T11 | **Secure button prototype** (core v1 mechanism) ✅ (2026-11-11: promote and demote each moved one rank, with `useOnKeyDown=false`) | ① `/run local b=CreateFrame("Button","GGT",UIParent,"SecureActionButtonTemplate,UIPanelButtonTemplate") b:SetSize(140,26) b:SetPoint("CENTER") b:SetText("GG test")` ② `/run GGT:RegisterForClicks("LeftButtonUp") GGT:SetAttribute("type","macro") GGT:SetAttribute("useOnKeyDown",false) GGT:SetAttribute("macrotext","/gpromote <Test Alt>")` — click once. Then repeat ② with `/gdemote` | The test alt moves **exactly one** rank per click |
| T11b | One step per click ✅ (2026-11-11: double-click = 2 steps as predicted; hold = 1 step on release; right-click = nothing) | With T11 armed: double-click quickly, wait, then press and hold the mouse button for 1 s before releasing. Also try a right-click | Double-click moves **two** steps (the prototype has no debounce; GG's debounce prevents this), the hold moves one step on release, and right-click does nothing |
| T11c | Combat behavior | In combat (e.g. a training dummy): ① `/run GGT:SetAttribute("macrotext","/gdemote <Test Alt>")` ② `/run GGT:Disable()` ③ click `GGT` | ① expect ADDON_ACTION_BLOCKED. Record whether ② is blocked and whether ③ still works |
| T12 | EllesmereUI present | With EUI installed: `/run print(EllesmereUI and EllesmereUI.RegisterSkin, EllesmereUI and EllesmereUI.IS_FOREVER)` | `function: … true` |
| T13 | Rank cap | `/run print(MAX_GUILDRANKS, GuildControlGetNumRanks())` | Confirms the cap the UI enforces |
| T14 | EUI skin + combat (only if the secure buttons are ever themed) | `/console taintLog 1`, `/reload`, then with GG skinned: open the window in combat, move it, click Promote. Afterwards check `Logs/taint.log` | No `ADDON_ACTION_BLOCKED` |
| T15 | 12.x helpers exist on Forever | `/run print(issecretvalue, C_ChatInfo.InChatMessagingLockdown, Enum.SendAddonMessageResult)` | Three non-nil values |
| T16 | What confirms a rank change | ① `/run GGE=CreateFrame("Frame") for _,e in ipairs({"GUILD_ROSTER_UPDATE","CLUB_MEMBER_UPDATED","CHAT_MSG_SYSTEM"}) do GGE:RegisterEvent(e) end GGE:SetScript("OnEvent",function(_,e) print(GetTime(),e) end)` ② click `GGT` | Which events fire, and how long after the click |
| T17 | Promote an offline member | Log the test alt out, then click `GGT` | Works or not, and the exact failure message |
| T18 | GM safety | ① from a non-GM officer, if one is available: `/gdemote <Guild Master name>` ② try to `/gpromote` an officer into rank 1 | Both fail safely. Record the messages |
| T19 | Open Blizzard rank settings from addon code ✅ (2026-11-11: opens just the rank panel) | ① `/run GuildControlUI_Show()` ② rename a test rank in that panel by hand | Panel opens and the rename sticks, with no taint popup |
| T20 | Docked rank panel: rename still works after addon code moves the panel — ✅ (2026-11-11): panel snapped back to the left edge (managed panel), but renames in it stuck twice (③ printed each new name) with no taint popup. Design changed to move GG instead | ① `/run GuildControlUI_Show() GuildControlUI:ClearAllPoints() GuildControlUI:SetPoint("LEFT",UIParent,"CENTER",50,0)` ② rename a test rank in that panel by hand, then click elsewhere ③ `/run print(GuildControlGetRankName(GuildControlGetNumRanks()))` | Panel moves; ③ prints the new name; no taint popup |
| T21 | Post to a chat channel from addon code (recruiting message, B2·10) ✅ (2026-12-08, Ric, one client: ① posted; ② blocked as tainted. 2026-12-09: GG's Post button posted on both clients) | `/join ggtest`, then ① `/run local n=GetChannelName("ggtest") SendChatMessage("GG test 1","CHANNEL",nil,n)` ② the same inside `C_Timer.After(1, …)` | ① posts (a click/keypress counts as a hardware event); ② is blocked, so Post must send from the click itself |
| T22 | Blizzard menus and popups under Forever's Gamepad UI ❌ **blocked** (2026-12-09, Ric, taint log): a Blizzard dropdown, context menu or StaticPopup opened or closed from addon code taints the gamepad binding stack (Menu.lua Close/Show → FrameControlsManager → GamepadMainActionBarFrame:UpdateInteractIcons), so the game blocks `SetPreferredGamepadInteractTarget()`. Blizzard's own chat-tab menu was fine with GG loaded. Fixed in Menu.lua (GG's own menus and popups while the Gamepad UI is on); retested ✅ 2026-12-09 | Gamepad UI on, `/console taintLog 1`, open and close a GG dropdown, log out, read `Logs/taint.log` | No "blocked because of taint from GuildGatekeeper" |

**Cleanup**
- `/run GuildControlDelRank(GuildControlGetNumRanks())`, run twice. It only deletes the **last** rank, and only if it's empty, so move the test alt out first.
- `/run GGE:UnregisterAllEvents() GGT:Hide()`, then `/console taintLog 0`.

---

## 10. Open questions for Ric

1. ~~Who can link alts?~~ **Answered 2026-11-11:** the GM picks the lowest rank allowed to link alts; that rank and all ranks above it may link (details in `slice-2-plan.md`).
2. ~~Share data by default?~~ **Answered 2026-11-11:** ask on first load (Yes/No); Esc, close, or No = off; changeable in Settings.
3. Is the audit log (F11) worth keeping in v1, or should it be cut?
4. Any roster columns missing for your guild's workflow (e.g., join date, guild rep, raid attendance)?
5. Do you want main/alt links written into notes eventually (v2), and if so, which note and what format?
6. Can you run the §9 tests before coding starts? Must-haves: **T1, T3, T6, T7, T11, T11b, T16**. The rest refine v1 or v2.
7. With EllesmereUI installed, are you OK with the promote/demote buttons staying stock-styled in v1 (the rest of the window themed)?

## Review log

- 2026-11-11 — Draft v0.1 by Sam. Review requested from Brann (Emery optional).
- 2026-11-11 — Brann's review: **pass-with-changes** (2 🔴, several 🟡). v0.2 applies all of them:
  - 🔴 Register `LeftButtonUp` only, and ignore `down` in PostClick. Confirmed in source (`SecureActionButton_OnClick`).
  - 🔴 Secret-value guards on the roster scan and the comms receive path.
  - 🟡 Build the secure buttons eagerly; the combat-freeze rules are now explicit.
  - 🟡 Confirmation via GuildRoster() + 3 events and localized ERR strings; the timeout now shows a message.
  - 🟡 Secure buttons stay un-skinned in v1.
  - 🟡 No CTL in v1. Enum-name result checks with re-queue.
  - 🟡 Guild key by club ID; audit `by` stored as GUID.
  - 🟡 Tests: lines split under 255 chars, placeholders explained, two test ranks, flag 2 named; added T11b, T11c, T14–T18.
  - Declined: `## LoadOnDemand: 0` (that's already the default).
  - Brann offered a re-review of v0.2.
- 2026-11-11 — Ric's first test run (v0.3):
  - T1 ❌: `GuildControlSaveRank` is blocked (ForceTaint_Strong). Rename now hands off to Blizzard UI; T19 added.
  - T3 ✅. T6 ✅: professions come from the roster, and names have no realm (T7 answered).
  - T11 did nothing. Root cause: the v0.2 click-note misread. Addon buttons don't get `isSecureAction`, so `useOnKeyDown=false` is required with `LeftButtonUp`. Spec code and T11 fixed.
  - Re-run: T11 ✅ promote and demote, one rank each. T19 ✅ `GuildControlUI_Show()` opens the rank panel. Added T20 (docked panel) for an in-addon rename feel.
  - T20: Blizzard's panel manager snaps the rank panel back to the left slot. Docking design flipped: GG positions its own window beside the panel. Renames there stuck twice with no taint (✅).
  - T11b ✅: double-click = two steps (so GG's debounce is required), hold = one step on release, right-click = nothing. **All must-have tests passed.**
