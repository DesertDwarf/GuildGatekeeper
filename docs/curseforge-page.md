# CurseForge project page: text to paste

Written 2026-11-26 for the first public beta (0.4.0-beta.1); approved 2026-11-29. Update the
"What's new" and "Known limits" parts with each upload.

---

## Name

Guild Gatekeeper

## Summary (one line, shown in listings)

Guild management for members and officers: a fuller roster with alts, charts, professions, promotion suggestions and an inactivity report, a lasting audit log, and a guild bank copy you can read anywhere. Beta test.

## Form settings (2026-11-26)

- Class: Addons. Allow Comments: on. Unlisted: off (Ric wants it findable).
- Main category: Guild. Additional: Tooltip, Bags & Inventory (guild bank copy), Professions.
- Game versions on upload: match the TOC (retail 120105 = 12.1.5, Forever 16001 = 1.60.1).
- License: MIT. File release type: Beta (Alpha-only projects aren't in the CurseForge app).
- File display name: `Guild Gatekeeper <version>`, e.g. `Guild Gatekeeper 0.4.0-beta.5`.

## Description

(Also in `curseforge-description.md` on its own, for copying.)

**BETA TEST BUILD.** Guild Gatekeeper is still being built and tested. Expect rough edges.

**Found a bug?** Type `/gg bug` in game (or Settings > "Report a bug…"). It gathers your version, client, and any recent Guild Gatekeeper errors; copy that into a report on the [issue tracker](https://github.com/DesertDwarf/GuildGatekeeper-issues/issues), or into a comment here, with what you clicked and what happened. Ideas are welcome there too.

Guild Gatekeeper is a guild management window for World of Warcraft. It works for every member of a guild, and gives officers and Guild Masters extra tools.

It works without anyone else in the guild installing it. Guildmates who also run it share a little more with each other (see "Sharing" below).

### Roster

- Search by name, rank, zone, notes, professions, class, spec, or main.
- Online only, Mains only, and a Filter menu: roles, ranks, classes, max level, and who runs Guild Gatekeeper.
- Choose and reorder columns; click a header to sort.
- Member details: status, professions, spec and item level, notes, and main and alts.
- Promote and Demote (one click, one rank), Invite, and Remove, for ranks that are allowed to. Invites open Blizzard's own invite box, because Blizzard only allows invites from its own window.

### Alts and mains

- Officers link alts to mains. The links stay in sync between officers who run Guild Gatekeeper.
- The Guild Master picks which ranks count as officers in Guild Gatekeeper: officers link alts and see the Management page, and the Audit log can be made officers-only.
- Every player can declare their own main. Officers see it as a hint next to that player's alts.

### Roles

- Every member is counted as Tank, Healer, or DPS from their class and spec.
- Filter the roster by one or more roles, for example to find online healers when building a group or raid.

### Group invites

- Invite a member to your party or raid from their details, or by right-clicking them on the roster.
- Invite everyone the roster shows who's online in one go. Past a party's 5, the group becomes a raid as soon as someone accepts, and the rest are invited (up to 40).

### Charts

- Members per class, role, spec, or profession, with Online only, Mains only, and Max level.
- The Specs chart groups specs under Tank, Healer, and DPS, with totals for each.
- Click a bar to see those members on the roster.

### Professions

- Every profession with how many guildmates have it, including the ones nobody in the guild has.
- Pick one to see who has it, with skill levels for guildmates who share. Online only finds someone who can craft right now; whisper them from there.

### Management (officers)

- **Promotions:** the Guild Master sets guidelines per rank (days in the guild, level, how recently online), and members who meet them are listed with a Promote button. They're only suggestions: Guild Gatekeeper never promotes anyone by itself.
- **Inactive:** players whose characters have all been away 14 to 180 days, each main with its alts. Filter by rank; Remove is right there for ranks that can remove.

### Ranks

- Every rank with member and online counts.
- The Guild Master can add, move, and delete ranks.

### Audit log

- Joins, leaves, promotions, demotions, and alt-link changes.
- Kept after Blizzard's own guild log forgets them.

### Guild bank

- Visit the bank once, and Guild Gatekeeper keeps a copy of what you can see there: contents, gold, and the bank log.
- Look it up anywhere, with search and item tooltips.

### Tooltips

- Hover a guildmate in the world to see their rank, whether it's a main or an alt, and their spec and item level when known.

### Sharing (optional)

Guildmates who run Guild Gatekeeper can share their spec, item level, gear, and profession levels with each other, so officers see them without inspecting. Each player chooses whether to share; Guild Gatekeeper asks once.

### Getting around

- `/gg` opens or closes the window; `/gg settings` opens Settings.
- Minimap button, the retail addons menu, and key bindings (Options > Keybindings > Guild Gatekeeper).
- Works with EllesmereUI's theme if you use it, and has a Getting started page for new users.

### Known limits in this beta

- WoW Forever has no specs: your own "spec" is the talent tree with the most points. Feral druids count as DPS there.
- A member's spec, and so the role of hybrid classes, is only known if they run Guild Gatekeeper and share, or you've inspected them.
- Notes are edited in Blizzard's guild window (Blizzard blocks addons from editing them); "Edit notes…" opens it.
- Renaming ranks and changing rank permissions (such as who can edit officer notes) open Blizzard's rank panel; Blizzard blocks addons from changing them.
- WoW doesn't tell addons when someone joined, so "days in the guild" counts from the join in the Audit log, or else from the day Guild Gatekeeper first saw the member.
- The bank copy is only as fresh as your last bank visit, and isn't shared between players.

## Changelog for each upload

Paste that version's section from `CHANGELOG.md` (repo root) into the
Changelog field, with the editor set to Markdown.
