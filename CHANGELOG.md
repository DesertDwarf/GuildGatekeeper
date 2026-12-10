# Changelog

Each version's section is what goes in CurseForge's Changelog field (Markdown)
when uploading that version.
Start each bullet with the feature's name and a colon ("Promotions: ..."); the
in-game What's new window shows that name in gold.

## 0.4.0-beta.7 (2026-12-10)

- Recipes: the Professions page shows how many recipes each crafter knows, and "Find a recipe…" lists who can make something.
- Key crafts: officers list the guild's important crafts, with the classes they're good for; everyone sees who can make each one.
- Raid planner: Management > Raids plans 10, 20, or 40-player groups by drag and drop, with role counts and warnings. Save plans, share them with officers, and invite everyone online.
- Bank sharing: after a bank visit, officers share the gold and the tabs their rank can see with officers of the same rank or higher.
- History: a new page for the guild's founding date, founders, and story, written by the Guild Master.

## 0.4.0-beta.6 (2026-12-09)

- Gamepad fix: GG's dropdowns, menus, and popups no longer cause "ADDON FORBIDDEN" errors with WoW Forever's Gamepad UI on.

## 0.4.0-beta.5 (2026-12-08)

- Guild Guardian carry-over: if the old GuildGuardian addon is still installed and enabled, Guild Gatekeeper brings over its settings, alt links, audit log, and bank copy once at login (never overwriting anything newer), then says you can delete the old folder.
- Level history: each roster scan records guildmates' level-ups (the history behind the new Levels page), and the Audit log gets "Name reached level 60" (or the retail cap) under a new Levels filter when a scan sees someone ding the cap. History starts when GG first sees someone, so nobody gets a fake "reached max level" on day one.
- Class bar: on every member page (Roster, Charts, Professions, Management), click class icons to show only those classes, several at once, "All" to clear. It's one shared filter: pick Mage on the Roster and the Charts, Professions, and Promotions show mages too, and the Roster's Filter > Class menu is the same setting. Beside it, "Active in the last 14 days" hides members who haven't been online for two weeks (not on the Inactive tab, which asks the opposite).
- Chosen roles: pick your planned role (Tank, Healer, DPS, or Automatic) per character in Settings, and officers can set anyone's role from the roster's right-click menu (Set role). An officer's choice wins over the player's, which wins over the automatic guess from spec. The member details say which one is in effect, for example "Role: Healer (set by Olive)". Shared with guildmates who run Guild Gatekeeper; officers' choices also cover members who don't.
- Ranks page: each rank shows whether it can see and edit officer notes ("Officer notes: view & edit / view / hidden"), read from the game. Changing it still happens in Blizzard's rank panel ("Rename / permissions…"), since addons can't.
- Getting started can be hidden: once every step is done, "Hide this page…" (after a confirmation) removes it from the sidebar and the minimap menu. Settings > "Show the Getting started page" brings it back.
- New version notice: when guildmates run a newer Guild Gatekeeper than you, you get one line in chat per session, and Settings shows "Update available". It needs an officer or two guildmates on the same newer version, so one person can't fake it. You can turn it off in Settings. Addons can't check the internet, so it only knows once someone in the guild has updated.
- "What's new": the first time you run a new version, a window lists the changes since the version you had before. Reopen it any time with `/gg new` or Settings > What's new…. A brand-new install doesn't show it.
- Member details can pop out: Settings > Window > "Member details: Beside the window" puts the details panel in its own frame on the window's right edge, so the roster list gets the full width. It moves, resizes, and scales with the window. Hide details (or its close button) still hides it. Not during combat.
- Leveling tab (Levels page): everyone within 10 levels of the cap (50–59 on Forever), highest first, with their last level-up and levels gained in the last 7 days. It uses the class bar, "Active in the last 14 days", and "Mains only". Level-ups count from when Guild Gatekeeper started recording them on your computer.
- Charts tab (Levels page): headline numbers (members at the cap, within 10 of it, average main level, who reached the cap this week and in the last 30 days), the level spread in bands of 10, and how many members were at the cap each day for the last 90 days. History comes from your own computer's roster scans, so it starts the day you install this version.
- Gear window: "Gear…" in a member's details (or clicking their "Spec & item level") shows their equipped items laid out like the character sheet, with item levels (where known), the average item level, and when it was shared or inspected. Hover an item for its tooltip; shift-click links it in chat. It follows your roster selection while open. On retail, inspected gear also shows missing enchants (shared gear lists items only, so its enchants show as unknown).
- Talents (Forever): guildmates who share now also send their points per talent tree. Their details show them next to the spec ("Holy · 31 / 20 / 0"), hovering "Spec & item level" names the trees, and Columns adds an optional "Talents" column you can sort by. Hidden on retail, which has specs.
- Recruiting message: a new Recruiting tab on the Management page holds the guild's recruiting text (up to 255 characters), the same for every officer who runs Guild Gatekeeper. The Guild Master writes it and can let officers change it. Pick a channel and click Post to send it; you're asked first if you posted there in the last 10 minutes. "Put in chat box" opens it in the chat box to adjust before sending.
- Ranks docked beside Blizzard's rank panel: the window is a little wider so every rank's Delete button fits, and the logo badge steps aside so it no longer covers the first line.

## 0.4.0-beta.4 (2026-12-04)

- Professions page: every profession with how many guildmates have it, including the ones nobody in the guild has, and who has the one you pick, with skill levels for guildmates who share. "Online only" finds someone who can craft right now; Whisper (or double-click) to ask them. Forever lists its nine professions; retail adds Inscription and Jewelcrafting.
- Management page: officers only, with two tabs, Promotions (new) and Inactive (moved here from its own page). The Ranks page's "Officers only" setting now covers just the Audit log, since Management is always officers-only.
- Promotions: the Guild Master sets guidelines per rank under "Guidelines…": days in the guild, level, and how recently online. Members who meet them are listed, and Promote moves the selected member up one rank. They're only suggestions: Guild Gatekeeper never promotes anyone by itself, and officers can promote whoever they choose. Guidelines are synced to everyone who runs Guild Gatekeeper. Offline members are dimmed, like the roster.
- Ranks page: "Rename / permissions…" explains that rank permissions, such as who can edit officer notes, are set in Blizzard's rank panel (Blizzard blocks addons from changing them).
- Days in the guild: these come from joins in the Audit log, or else from the day Guild Gatekeeper first saw the member (shown as "21+ days"), since WoW doesn't tell addons when someone joined.

## 0.4.0-beta.3 (2026-11-30)

- Window size shortcut: hold Ctrl and scroll the mouse wheel over the window to make it larger or smaller (the Window size steps, 80% to 150%). The window stays centered on the same spot. Not in combat. "Reset window size and position" (and `/gg reset`) now puts Window size back to 100% too.
- Logo badge: it no longer hides behind the frame's border with Blizzard's default look.

## 0.4.0-beta.2 (2026-11-29)

- New logo: the window badge, minimap button, and AddOns list icon.
- Specs chart: the Tank, Healer, and DPS headings stand out from the specs under them.
- Officer ranks: the Guild Master's "Alt linking" rank on the Ranks page is now "Officer ranks". Officers link alts, and the Guild Master can make the Audit log and the Inactive page officers-only. Synced to everyone who runs Guild Gatekeeper.
- Roster export: "Export the list shown…" in the Columns menu, the right-click menu, or `/gg export`. The list as filtered and sorted, with the columns shown, as a table for Discord or as CSV for a spreadsheet.
- Mains in guild chat: a message from an alt starts with its main's name in gray, for example "[Alty]: (Desertdwarf) hi". Guild and officer chat; on by default, with a setting to turn it off.
- Shared gear: guildmates who share also send their equipped items, so hovering "Spec & item level" in their details lists their gear without inspecting them. Whichever is newer, shared or inspected, is shown.
- Bug reports: `/gg bug` (or Settings > "Report a bug…") gathers your version, client, and recent Guild Gatekeeper errors to paste into a report. Issue tracker: https://github.com/DesertDwarf/GuildGatekeeper-issues/issues

## 0.4.0-beta.1 (2026-11-27)

First public beta.

- New name: Guild Gatekeeper. Testers knew it as Guild Guardian, but another addon already has that name. If you tested the old one, delete its GuildGuardian folder. Its settings and audit history don't carry over; alt links come back from guildmates who run it.
- Group invites: invite one member, or everyone shown who's online (becomes a raid past 5).
- Roles: Tank, Healer, and DPS from class and spec. A Roles chart, specs grouped by role on the Specs chart, a Role filter on the roster, and an optional Role column.
- Inactive page: players away 14 to 180 days, alts under their main, with Remove.
- Guildmate tooltips: rank and main/alt, plus spec and item level when known.
- Getting started page: opens the first time you open Guild Gatekeeper.
- No guild: characters without a guild see a short explanation instead of empty pages.
- Bank: notes tabs that this character's rank can't view.
