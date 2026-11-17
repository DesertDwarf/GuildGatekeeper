# Guild Guardian: future ideas

Parked 2026-11-16 to come back to after tester sync results (Ric is recruiting
testers for 0.3.0-alpha.1 first). Not prioritized beyond the note at the end.

## From Guild Manager (Ric's favorite addon; `GuildManager-0.9.1.zip`)

Ideas only; GG builds its own versions. Its raid log, attendance and soft
reserves are left out on purpose: they're its core and Ric already uses it.

1. **Shared gear.** GG users share equipped items over comms, so gear shows
   without inspect range. Extends the stored inspect gear (`members[guid].inspected.items`).
2. **Character-sheet gear view.** Items laid out like the character sheet,
   per-item item level, missing enchants flagged. Fuller version of the
   gear tooltip on "Spec & item level".
3. **Crafters directory.** Who has each profession and at what level, and
   which professions nobody covers. Recipe search and "crafted by" item
   tooltips would need recipe lists shared too (large).
4. **Talents view for Forever.** Points per talent tree for GG users who share
   (Forever has no specs; see `Inspect.SelfSpec` / `TreeSpec`).
5. **Recruiting message.** Post the guild's recruiting text to a chosen
   channel in one click.

## GG's own (officer focus)

6. **Guildmate tooltips.** Hovering a guildmate shows rank and "Alt of X".
7. **Main names in guild chat.** e.g. `[Alty] (Desertdwarf Beast): hi`.
8. **Inactivity report.** Members offline more than N days, by rank, with
   alts counted under their main.
9. **Promotion suggestions.** GM-defined rules ("Member after 14 days and
   level 20"); GG lists who qualifies; promoting stays one secure click each.
10. **Bank sharing between officers.** Officers see the bank copy without
    visiting (large data over comms; needs batching).
11. **Roster export.** Copy-paste text box for Discord or spreadsheets.

## Suggested first picks

6 (tooltips), 8 (inactivity report), and 1 (shared gear): closest to GG's
purpose, and 6 and 8 don't depend on other testers.
