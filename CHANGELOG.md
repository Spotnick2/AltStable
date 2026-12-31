# Changelog

## v1.33.0 - 2026-12-30

**Recipe tooltips** now follow your faction and ruleset options, as the item counts do. **The
Companion's reminders** can be turned off, and the capture button glows only if you use the app. **Raid lockouts** land on the right raid in
every language. Built for client 1.60.1.71619, the live build. v1.33.0 syncs with everything v1.32.0
does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive, and fetch your
characters' Warcraft Logs rankings for the Instances tab's Performance view. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.1** goes with this release: AltStable now recognizes the app by the folder it adds to
the game, and 1.6.1 adds it right away instead of with your first portrait. If you already have
portraits, 1.6.0 works as well.

### New

- **Show AltStable Companion features** ([#779](https://github.com/Spotnick2/AltStable/issues/779)), in
  Options, Characters. Untick it if you don't use the app: the capture button, the Armory's hints,
  automatic captures and an empty Performance view all go. Portraits and rankings you already
  have stay.

### Changed

- **Recipe tooltips follow Faction and Ruleset**
  ([#780](https://github.com/Spotnick2/AltStable/issues/780)). Who knows a recipe, who can learn it and
  who can craft an item now use the same **Match my current character by** boxes and **Tooltip
  layout** as the item counts: your matching characters first, then the others in their own group or
  as a count ("+2 Horde characters"). With neither box ticked, nothing changes. The preview in
  Options, General shows the result.
- **The capture button no longer glows unless you use the Companion**
  ([#779](https://github.com/Spotnick2/AltStable/issues/779)). On Windows the button and the Armory's
  hints are still there until you untick the option above. On a Mac, where the app doesn't run, they
  start hidden, unless the game has loaded the Companion's files.

### Fixed

- **Raids listed under "Other" when the game isn't in English**
  ([#781](https://github.com/Spotnick2/AltStable/issues/781)). A save to Barrow Deeps, Hyjal Summit or
  Onyxia's Lair now shows on its raid's row in every language.

## v1.32.0 - 2026-12-29

**Daily Reals:** see which dungeon bosses still pay each of your alts a Tarnished Undermine Real today,
dungeon by dungeon, with a map of where each one is. The Raids tab is now **Instances**: Raid Lockouts,
Daily Reals and Performance side by side. Built for client 1.60.1.71619, the live build. v1.32.0
syncs with everything v1.31.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive, and fetch your
characters' Warcraft Logs rankings for the Instances tab's Performance view. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.0** is still the current version: nothing in this release needs a newer one.

### New

- **Daily Reals** ([#771](https://github.com/Spotnick2/AltStable/issues/771)). A new view in the
  Instances tab: 12 dungeons and wings down the side, your alts of level 50 and up across the top, and
  how many Reals each has left today. A countdown shows when they all reset.
  - **Click a dungeon** for its bosses, and what each still pays. Green is all there, amber is partly
    done, grey is done. Hover a "?" to see why it isn't known.
  - **The entrance map** shows where to head, with a pin and its coordinates. Dire Maul's three wings and
    Stratholme's service gate have their own. For Blackrock's dungeons it's the way into the mountain,
    and hovering the map tells you where to go from there.
  - **Filters:** by continent, with Reals left, or in progress. **Hide preview** leaves the room to the
    rows.
  - **Log in on each alt once** with this version to see its Reals. After the daily reset, what
    AltStable knew about an alt shows as available again without logging in. If you played it with
    Instances off, it shows "?" until you log in on it. To see another account's characters, update
    both accounts.

### Changed

- **The Raids tab is now Instances.** Raid Lockouts, Daily Reals and Performance are along the top.
  Your settings are kept, and it opens on the view you used last.

## v1.31.0 - 2026-12-28

**World buffs:** a new column shows which characters hold Rallying Cry of the Dragonslayer, Warchief's
Blessing or Might of Stormwind, and how long is left. **Dungeons this hour:** the Raids tab counts the
dungeons you've entered toward the game's hourly limit, and tells you when you can enter another.
**Rested XP** can show in the broker tooltip. Built for client 1.60.1.71619, the live build. v1.31.0
syncs with everything v1.30.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive, and fetch your
characters' Warcraft Logs rankings for the Raids tab's Performance view. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.0** is still the current version: nothing in this release needs a newer one.

### New

- **World Buffs column** ([#764](https://github.com/Spotnick2/AltStable/issues/764)). In the Account
  Summary: an icon for each world buff a character holds, with the time left. It's off until you tick
  it in **Columns**.
  - **For an alt you aren't playing, the time is an estimate:** going by the game's data, a world buff
    should pause while its character is logged out, so the column doesn't count that time. Sort by it
    to find the alt with the most.
  - **Options, General, World Buffs** picks which ones show. The three above are on. Spirit of
    Zandalar, Songflower Serenade, the Dire Maul buffs and Sayge's Dark Fortune are there too.
  - Each character shows a dash until you next play it. To see the buffs of another account's
    characters, update both accounts.
- **Dungeons this hour** ([#502](https://github.com/Spotnick2/AltStable/issues/502)). The game lets you
  into 5 new dungeon runs an hour, all dungeons together.
  - **The count** is along the bottom of Raid Lockouts, once you've entered a dungeon: "3 of 5", and at
    5, when the next one opens. Hover it for each run, who made it and when it stops counting.
  - **When the game turns you away** with "You have entered too many instances recently", a line under
    it in the chat says when you should be able to enter.
  - **It's an estimate**, from this account's characters on this PC. The game gives no count, so when
    in doubt AltStable counts one more rather than one less. A run stops counting an hour after you
    leave it.
- **Rested XP in the broker tooltip** ([#766](https://github.com/Spotnick2/AltStable/issues/766)). Titan
  Panel, other broker displays and the minimap's addon menu can list each visible character below
  the level cap with its rested XP, the most rested first. Off by default: **Options, General, Broker tooltip**.

## v1.30.0 - 2026-12-27

**The cooldown toast** now comes up while you play, above the chat, and you can move it, resize it
and have it remind you ahead of time. **Gold in the mail** counts in your totals, the sheet has a
**Filter**, a Warband tab can show only what's in the mail (or the bags, the bank, the auctions), and
the Bags column lists each alt's bank bags. Built for client 1.60.1.71619, the live build. v1.30.0
syncs with everything v1.29.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive, and fetch your
characters' Warcraft Logs rankings for the Raids tab's Performance view. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.0** is still the current version: nothing in this release needs a newer one.

### New

- **The cooldown toast, during play** ([#627](https://github.com/Spotnick2/AltStable/issues/627),
  [#759](https://github.com/Spotnick2/AltStable/issues/759)). It came up only at login, in the
  middle of the screen.
  - **When:** as soon as a cooldown is ready, on any of your characters. In combat, or with the game's
    interface hidden, it waits until that's over.
  - **Where:** above the chat, like the game's own toasts. Alt+drag moves it, Alt+right-click puts it
    back. The new-portrait toast shares its place.
  - **Options, Notifications:** its size, from 70% to 150%, and **Remind me**, which also shows it up
    to an hour before a cooldown is ready (off by default). **Show a sample** brings one up to place.
- **Filter the sheet** ([#513](https://github.com/Spotnick2/AltStable/issues/513)). A **Filter** button
  beside Columns lists only some characters: by level range, by class, with mail, with mail expiring
  soon, fully rested, or with Legacy points to spend. The totals at the bottom are then those
  characters', and say so ("Total for 4 of 12 chars").
- **Warband tabs by place** ([#749](https://github.com/Spotnick2/AltStable/issues/749)). **Where**, in a
  tab's settings, limits it to bags, bank, mail or auctions: a Mail tab shows what's waiting in your
  alts' mailboxes. Your tabs stay as they are until you change one. Copies no tab covers go to Other.
- **Bank bags** ([#758](https://github.com/Spotnick2/AltStable/issues/758)). Hovering the Bags column
  lists each bag in the bank with its size, the empty bag slots and the ones not bought yet. Each
  character shows them after its next bank visit.
- **Best in slot in the Armory** ([#213](https://github.com/Spotnick2/AltStable/issues/213)). A gold
  star marks each best-in-slot item on a character's paper doll, by the same lists as the BiS column.
  Hover the slot for the list's name.

### Changed

- **Gold in the mail counts** ([#604](https://github.com/Spotnick2/AltStable/issues/604)). Gold mailed
  to one of your own characters left your total until it was collected.
  - **Totals:** the footer, the gold tooltip and the LibDataBroker text include it, and the tooltip
    has a line for it, "In the mail". The Gold column still shows what each character carries.
  - **Changes and chart:** a transfer between your characters is no longer a loss, then a gain.
  - **What counts:** what your characters sent each other, plus the gold seen in each mailbox at its
    last visit, auction money included.
  - **On two accounts:** update both. While one is still on an older version, gold mailed between
    them can leave the total until it's collected.
- **Loremaster's quests** come from QuestieDB 1.1.17 and Questie 12.22.1
  ([#751](https://github.com/Spotnick2/AltStable/issues/751)).
  - **New rows:** Hyjal Summit and The Barrow Deeps under Raids, and Ruins of Lordaeron under
    Dungeons, whose quests counted in Tirisfal Glades.
  - **Orgrimmar can reach 100% again** for the Horde: two old "Betrayed" quests that Forever doesn't
    have are gone.
  - The Timbermaw quests filed under Azshara count in Felwood. Mount Hyjal's raid armor turn-ins and
    both steps of Secret of the Barrow Deeps count, and several chains follow the right order.
  - **Each alt's quest lists show again once that alt logs in**, since they were counted with the old
    data.

### Fixed

- **A running transmute or Mooncloth could show as Available**
  ([#748](https://github.com/Spotnick2/AltStable/issues/748)), and one crafted just before closing the
  profession window wasn't recorded. A cooldown now runs its full time, and is recorded as you craft.
- **Logging in cleared a character's mail count and its expiry warning** until its next mailbox visit
  ([#604](https://github.com/Spotnick2/AltStable/issues/604)).

### For addon authors

- `AltStable.GetTotals()` gives the gold in the mail as `mail`, apart from `money`, which keeps its
  meaning. AltStable's own total is the two together. See
  [docs/PUBLIC-API.md](https://github.com/Spotnick2/AltStable/blob/main/docs/PUBLIC-API.md).

## v1.29.0 - 2026-12-21

**Boss portraits** in the Raids tab: each boss's own face in the Performance view and in the Raid
Lockouts tooltips, drawn by the game itself, as in its Encounter Journal. Loremaster's quests come
from the newest QuestieDB, and raids that aren't open on Forever yet no longer count. Built for
client 1.60.1.71542, the live build. v1.29.0 syncs with everything v1.28.1 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive, and fetch your
characters' Warcraft Logs rankings for the Raids tab's Performance view. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.0** is still the current version: nothing in this release needs a newer one.

### New

- **Boss portraits** ([#739](https://github.com/Spotnick2/AltStable/issues/739),
  [#743](https://github.com/Spotnick2/AltStable/issues/743)).
  - **Performance view:** each of the 23 bosses of Barrow Deeps, Hyjal Summit and Onyxia's Lair
    shows its portrait in an opened raid's rows and in the detail pane, where every boss had the
    same skull. A fight with several bosses shows one of them.
  - **Raid Lockouts:** hovering a character's save lists each boss with its portrait, killed or
    not, and so does hovering a raid's name. The boss list is learned from a save one of your
    characters held on this PC: until then, a synced character's save shows its count without
    the bosses, and a save whose boss count isn't the one known for that raid gets names without
    portraits.

### Changed

- **Loremaster's quests** come from QuestieDB 1.1.15 and Questie 12.21.0
  ([#683](https://github.com/Spotnick2/AltStable/issues/683)).
  - **Raids that aren't open yet don't count:** the rows of Molten Core, Blackwing Lair,
    Zul'Gurub, both Ahn'Qiraj raids and Naxxramas are gone, with 226 quests, most of them those
    raids' class quests and Silithus, Tanaris and Azshara quests of the same patches. Their
    attunement chains come back with them, when an update brings their quests once they open.
  - **Craftsman's Writs** count again, each once it's done.
  - 23 Mount Hyjal quests, the Magram and Gelkis centaurs' and Greater Friend of the Library are
    for both factions. Blackrock Mountain's quests count in Burning Steppes, the Ruins of
    Lordaeron's in Tirisfal Glades, and three given inside Dalaran in City of Dalaran.
  - Quests Forever replaced or doesn't have are left out, and ones now repeatable too.
  - **Each alt's quest lists show again once that alt logs in**, since they were counted with the
    old data.
- **Barrow Deeps' secret boss** ([#745](https://github.com/Spotnick2/AltStable/issues/745)). A
  save lists eight bosses without Umbrinoth. If the game lists him in a save once he's found, the
  characters whose saves have him and those whose saves don't both keep their bosses' names,
  whichever logged in last.

### Fixed

- **With Chonky Character Sheet, the Account Summary tab stood over the character window's stats**
  ([#689](https://github.com/Spotnick2/AltStable/issues/689)), and the drawer came out under them.
  With it, the tab and the drawer now go by the window's edge as you see it:
  the drawer comes out of that edge, as tall as the window, and follows it when Chonky's options
  change it. Other skins that widen the window may still need their own fix. Thanks to the player
  who reported it.
- **A sold auction could show as an item in the mail** until that character's next mailbox visit
  ([#741](https://github.com/Spotnick2/AltStable/issues/741)). The game reports a sale as a cancel
  too. A sold item now leaves the auction house count at once; a stack, which can sell in parts,
  at the next visit to the auction house.
- **Loremaster:** a quest with no title in the data or the game shows as "Quest 96414" instead of
  a blank line.

## v1.28.1 - 2026-12-19

Raid Lockouts on a smaller screen, and a cleaner recipe list. Built for client 1.60.1.71542, the
live build. v1.28.1 syncs with everything v1.28.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive, and fetch your
characters' Warcraft Logs rankings for the Raids tab's Performance view. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.0** is still the current version: nothing in this release needs a newer one.

### Fixed

- **Raid Lockouts on a smaller screen** ([#703](https://github.com/Spotnick2/AltStable/issues/703)).
  With many level-60 characters, the tab asks for a window wider than a small display or a large
  UI scale allows, and the last characters sat past the window's edge, out of reach. The columns
  that fit now show, and the rest scroll sideways on the bar under them, in the Character
  window's drawer too.
- **Basic Campfire was listed twice** in Cooking
  ([#725](https://github.com/Spotnick2/AltStable/issues/725)): an old copy of the spell, which the
  game's profession window never lists, sat beside the one trainers teach. Six more entries that
  aren't recipes left the Recipe Book with it: Disenchant, Find Fish, Herb Gathering, Mining,
  Engineering and Smelt Obsidian-Infused Thorium Bar. The recipe library is now
  LibForeverRecipes r11, without the same seven.

### Changed

- **The release notes' examples** use made-up character names.

## v1.28.0 - 2026-12-19

The **Recipe Book** is rebuilt in three panes: your characters, the recipes, and the open recipe
with its materials and who can make it. The **Armory**'s character page lays out the gear the
way Blizzard's does, with each item's name and enchant beside its slot and an **Audit** tab for
the slots still missing one. Across the window, our own buttons replace the game's red ones,
tooltips open beside what they describe, and nothing is drawn past the window's edge. Built for
client 1.60.1.71542, the live build. v1.28.0 syncs with everything v1.27.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive, and fetch your
characters' Warcraft Logs rankings for the Raids tab's Performance view. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.0** is still the current version: nothing in this release needs a newer one.

### New

- **The Recipe Book in three panes** ([#723](https://github.com/Spotnick2/AltStable/issues/723)).
  - **Your characters** with the profession, on the left: "Your enchanters (4)", each with their
    skill, how many recipes they know and a running cooldown. Click one to see the list through
    their eyes; **All characters** goes back. On a narrower window they're a menu beside the
    filters.
  - **The recipes**, under headings that sort the list: click **Recipe**, **Skill**, **Source**
    or **Known by**, and again to reverse.
  - **The recipe you click**, on the right: what it makes and how many a craft gives, the selected
    character's skill and whether it still gives skill-ups, and the materials, with have / need
    for that character or for everyone. Short of a craft, it says what's missing and how many your
    other characters could mail. Below, who knows it, who has the skill to learn it and whose skill
    is too low, each crafter with "has all", "needs mail" or "short" (from recorded bags, banks and
    what your other characters could mail).
  - **Filters** holds **Not from a trainer** and **Bought with Merchant's Favor**, with a count on
    the button while one is on.
- **The Recipe Book's header** ([#728](https://github.com/Spotnick2/AltStable/issues/728)). The
  profession's name and its recipe count head the characters pane; the professions sit in one strip
  over the list, the selected one in a gold frame, Cooking, First Aid and Fishing after a divider.
  **The profession you pick is remembered**: the tab opens on it next time.
- **The Armory's wide paper doll** ([#534](https://github.com/Spotnick2/AltStable/issues/534)).
  With room, each slot shows its item's name in its quality's colour and its enchant in green, the
  trinkets in the right column and the weapons below, as on Blizzard's Armory. A gold **!** beside a
  slot means it takes an enchant and has none, Forever's necklace and off-hand enchants included.
- **The Armory's Audit tab** ([#534](https://github.com/Spotnick2/AltStable/issues/534)) counts
  what's missing, "Audit (6)", and sums it up as "Enchantments 7 / 9" with a bar, then lists
  **Missing enchants**, **Can't check** and **Enchanted**. **Options** > **Characters** >
  **Enchants** sets the level from which missing enchants are marked (the level cap by default).
- **A character's menu shows itself** ([#702](https://github.com/Spotnick2/AltStable/issues/702)):
  three dots at the end of the name under the mouse. Click them, or right-click the name as before.
- **Find an item** has a scrollbar when there are more results than rows.

### Changed

- **Recipes come from LibForeverRecipes**
  ([#697](https://github.com/Spotnick2/AltStable/issues/697)), a shared recipe library: other
  addons that use it share one copy of the recipes with AltStable instead of loading their own.
- **The Recipe Book's list** ([#534](https://github.com/Spotnick2/AltStable/issues/534)). Known by
  shows one character's name and "+7" for the others, with everyone in the tooltip. **Nobody** is now **Unknown to all**, and each
  filter says on hover what it lists. Recipes that give no more skill-ups are a lighter grey, so a
  max-level character's list no longer looks disabled.
- **Our own buttons** instead of the game's red ones, in Find an item, Export, What's new, Options
  and the Armory ([#702](https://github.com/Spotnick2/AltStable/issues/702),
  [#534](https://github.com/Spotnick2/AltStable/issues/534)).
- **The Armory's stats column** has its sections under headings, with banded rows. Rested XP shows
  in the game's rested blue, and unspent Legacy points in gold.
- **Tooltips open by what they describe**
  ([#702](https://github.com/Spotnick2/AltStable/issues/702)): a character's beside its row, a
  recipe's beside its name. A tooltip also follows the row under a resting mouse when the list
  scrolls or changes.
- **Titles stay readable over a bright scene**, each on a soft dark patch. The **Backing** value
  shows beside its slider all the time.
- **The window put against the right edge of the screen stays there** on every tab
  ([#702](https://github.com/Spotnick2/AltStable/issues/702)).
- **The Warband Bank's toolbar is one row**: Single | Combined, the ruleset and faction menus, and
  the search. **Counts in tooltips** left it: it's **Show who has this item and how many** in
  Options > General > Item tooltips. Warband, Loremaster and Legacy no longer repeat the tab's
  name under the title bar.
- **Reputations**: faction headers without a tabard icon read across ("Thunder Bluff"), not one
  letter per line.
- **Loremaster**: two characters with the same first name read "A. Ashwood" and "A. Brightwater".
  **View quests** keeps the section you're in pinned above the list, scrolls by whole lines and
  has a scrollbar.
- **Raids**: with nobody at level 60 it says so ("None of your 12 tracked characters is level 60
  yet"), and with nobody saved, "No active raid lockouts".
- **Footers and scores say what they count**: "13 chars (5 listed)", the Raids footer's rule on
  hover, and what the Performance view's Best and Median are.
- **The sidebar's tooltips** sit level with their button, and **Rested XP** stays on one line.

### Fixed

- **A tab's first open after a `/reload`** was laid out for the previous tab's window, leaving
  part of it empty until a resize ([#702](https://github.com/Spotnick2/AltStable/issues/702)).
- **Nothing is drawn past the window's edge** while you drag it smaller: the Recipe Book, Warband,
  Loremaster and the Armory used to spill over the world until you let go.
- **The footer's line** showed over the Recipe Book, Warband, Raids and Options, which have no
  footer.
- **Find an item** stayed behind the sheet after Maximize while AltStable presented your character.
- **AltStable's Settings button on Glass UI's page** opened the options under Game Options. It
  closes Game Options first now.

## v1.27.0 - 2026-12-17

**Resize the window** by its corner, with a size kept for each tab, and set how much of the scene
shows through the tables with the new **Backing** slider. A switch shows only the characters on
the ruleset you're playing, and the world's floating names step aside while AltStable presents
your character. Posting with TSM works again with the Warband Bank on, and the Raids tab's
**Performance** view fills with AltStable Companion 1.6.0. Built for client 1.60.1.71427, the live
build. v1.27.0 syncs with everything v1.26.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.6.0** is the current version: it fetches your characters' Warcraft Logs rankings
for the Raids tab's Performance view, with your own free Warcraft Logs API client.

### New

- **Resize the window** ([#222](https://github.com/Spotnick2/AltStable/issues/222)). Drag the grip in the window's bottom-right corner. Each
  tab keeps its own size, on this computer; double-click the grip to give the open tab its own size
  back. Maximize and Restore come back to the size you dragged. Raid Lockouts and Options keep the
  size they're laid out for, and show no grip.
  - **Options** > **General** > **Reset to Default** (it was Reset Position) centres the window and
    gives every tab its own size back.
- **Backing opacity** ([#639](https://github.com/Spotnick2/AltStable/issues/639)). **Options** > **Appearance** > **Backing** sets how much of
  the scene shows through the tables, from 50% to 100% (95% by default). It changes as you drag,
  with no reload. The flat skin has nothing to see through, so there it's greyed out.
- **Show only this ruleset's characters** ([#680](https://github.com/Spotnick2/AltStable/issues/680)). In **Options** > **Character list**:
  characters on another ruleset leave every view, the item tooltip counts and the totals, until you
  untick it. Nothing is forgotten, and sync is unchanged. **Show hidden** doesn't bring them back,
  since they aren't hidden. In the Armory's camps, a seat one of them holds reads "Taken on another
  ruleset".
- **Hide names in the world** while AltStable presents your character. Player, guild, pet and NPC
  names no longer read through the window, and come back as they were when it closes, however it
  closes (Escape, combat, a loading screen, `/reload`). On by default, in **Options** >
  **Appearance** > **Camera & Animation**. Nameplates aren't touched.

### Changed

- **Best in slot: the pre-raid set first** ([#674](https://github.com/Spotnick2/AltStable/issues/674)). For the six guides with a pre-raid
  set (Feral cat, Restoration druid, Arcane, Fire and Frost mage, Shadow priest), a character counts
  against it until it wears a raid piece: one in the raid set and not in the pre-raid set (a
  trinket both sets share doesn't count). Right-click the name, **Best-in-slot list...**, to pick
  the raid or pre-raid set instead.
- **Best in slot from the right level** ([#673](https://github.com/Spotnick2/AltStable/issues/673)). A raid set counts from level 60, a
  pre-raid set from about 56 or 57 (its items' usual level). Below that, the BiS column shows a dim
  dash, and its tooltip says from which level.
- **The window keeps its top-left corner** when a tab changes its size, so the sidebar stays under
  the pointer as you switch tabs ([#534](https://github.com/Spotnick2/AltStable/issues/534)).
- **The Raids tab's Performance view** ([#661](https://github.com/Spotnick2/AltStable/issues/661)) fills with AltStable Companion 1.6.0: each
  alt's Warcraft Logs scores per raid. The Companion's first fetch adds a small addon,
  AltStableLogs: quit the game and start it again once (a `/reload` doesn't load a new addon).
  Until then the view says it has no data yet.

### Fixed

- **Posting with TSM** ([#679](https://github.com/Spotnick2/AltStable/issues/679)). With the Warband Bank on, AltStable asked for your auction
  list right after each post, and that cancelled TSM's own pending requests, so a run of posts
  failed. It now waits until the auction house is quiet. After a post from Blizzard's own window,
  the count still updates within about a second.
- **Send to guild** ([#677](https://github.com/Spotnick2/AltStable/issues/677)). From an item's menu it was blocked when the guild's chat is
  linked to Discord, which needs a key press. It now puts the link in your chat box, set to Guild:
  press Enter to send it.
- **The sort arrow** pointed up for a list sorted highest first. It now points the way the list
  runs ([#534](https://github.com/Spotnick2/AltStable/issues/534)).
- The sidebar toggle's tooltip says **Expand sidebar** or **Collapse sidebar**.

## v1.26.0 - 2026-12-15

**Best in slot** comes to Gear Progression: a BiS column counts how many of each character's
slots wear the item Wowhead's Forever class guide calls best in slot, and a check marks each one.
Coming soon: a **Performance** view in the Raids tab for Warcraft Logs rankings, which fills once
AltStable Companion can fetch them. Recipes follow Blizzard's reagent hotfixes. Built for
client 1.60.1.71427, the live build. v1.26.0 syncs with everything v1.25.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.5.1** is the current version.

### New

- **Best in slot in Gear Progression** ([#16](https://github.com/Spotnick2/AltStable/issues/16)).
  The **BiS** column shows how many slots wear their best-in-slot item, such as 3/16, and a green
  check marks each BiS item in its slot. Hover the count for the slots still to get and their
  items; hover a slot for what the guide calls the item you wear there (Near BiS, Pre-raid BiS, in
  the budget set...) and the slot's BiS item.
  - The list follows each character's talents once AltStable has read them (log in on it with the
    Armory on): the tree with the most points picks the guide. A Feral druid with points in Thick
    Hide uses the bear tank list, any other Feral druid the cat list (also when its talents can't
    be read for Thick Hide). Talents not read yet, or two trees tied, show a dash until you choose
    a list.
  - To use another list, right-click the character's name: **Best-in-slot list...** Your choice is
    kept on this computer.
  - The lists come from [Wowhead](https://www.wowhead.com/forever)'s Forever class guides (Phase
    1, read 2026-12-15). Only a guide's raid BiS set counts as BiS; its pre-raid and budget sets
    show in the hover.
- **Coming soon: Warcraft Logs in the Raids tab** ([#661](https://github.com/Spotnick2/AltStable/issues/661)).
  The tab's title switches between **Lockouts** and **Performance**: each alt's Warcraft Logs
  scores per raid, in their percentile colours. Click a raid for its bosses, or a score for that
  character's boss table. Choose the role (Automatic, Damage, Healing, Tank) and the metric (Best,
  Median, All Star Points). The rankings come from AltStable Companion, which fetches them;
  AltStable makes no web request. The view is in already; it fills once a Companion version with
  that fetch is out, and until then it says it has no data yet.

### Changed

- **Recipes follow Blizzard's hotfixes** ([#668](https://github.com/Spotnick2/AltStable/issues/668)).
  The reagent changes Blizzard made on 2026-12-12 without a new client, 26 Alchemy recipes and 191
  in Tailoring, Leatherworking, Blacksmithing, Enchanting and Engineering, are in the Recipe Book
  and the reagent counts. Six new ritual component recipes are in, and so are Enchant Boots -
  Speed and Centaur Hoofwarmers. 28 recipes that were never in the game are gone. Drop sources and
  learn levels come from fresh Wowhead pages
  ([#664](https://github.com/Spotnick2/AltStable/issues/664),
  [#666](https://github.com/Spotnick2/AltStable/issues/666)).

### Fixed

- **"Script ran too long" while syncing**
  ([#669](https://github.com/Spotnick2/AltStable/issues/669)). Answering your other account's sync
  request could stop with that error on a large roster. Sync now compresses faster, and only takes
  the slower, smaller way when a message would otherwise be too big to send.

## v1.25.0 - 2026-12-08

Your **auctions** count now: wherever AltStable shows who holds an item, it also shows what each
character has on the auction house. The **Armory**'s window fits compact cards, and AltStable's
window no longer stays on top of the game's own windows. Built for client 1.60.1.71309, the live
build. v1.25.0 syncs with everything v1.24.0 does; a character's auctions reach only v1.25.0.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.4.0** is the current version.

### New

- **Each character's auctions** ([#505](https://github.com/Spotnick2/AltStable/issues/505)). What a character has on the auction
  house counts wherever AltStable counts an item: item tooltips (with the auctioneer icon), the
  Warband Bank, Find an item ("2 on the auction house"; Enter opens it in the Warband Bank) and the
  Bags column's hover. Your auctions are read while the auction house is open, again after you post
  or cancel, and sync to your other account like bags and mail.
  - Each character's auctions are known once it has opened the auction house with this version.
  - An auction counts until its time is up, then not at all: it may have sold. The next mailbox
    visit shows what came back.
  - A cancelled piece of gear AltStable had already read counts as in the mail right away, as mail
    you send to an alt does (with **Track mailbox items** on). Other cancels show once the mailbox
    is read.

### Changed

- **The Armory's window fits compact cards** ([#657](https://github.com/Spotnick2/AltStable/issues/657)). With no portrait on the
  cards shown, the window is only as tall as their rows, instead of keeping the height portraits
  need. The scene and cards with portraits keep the taller window. Thanks to the player who asked
  on CurseForge.
- **Other windows can come in front of AltStable** ([#658](https://github.com/Spotnick2/AltStable/issues/658)). Click a merchant,
  profession, bag or auction house window and it comes to the front, as between the game's own
  windows; click AltStable and it does. The character window stays above it, as above a merchant.
  AltStable's own menus and popups still open over it. Thanks to the same player.
- **Loremaster's quests** come from QuestieDB 1.1.11 and Questie 12.18.0
  ([#652](https://github.com/Spotnick2/AltStable/issues/652)). Quests that aren't in the game on Forever are left out (Kum'isha's
  two, Betrayed, Flirting With Darkness), and quests that sat under Other now count in their zone:
  Mount Hyjal, and Forever's dungeons Alcaz Prison, Krol'dok Stronghold, Blackmaw Hold and The
  Drowned City. Class trainer quests in Orgrimmar and Ironforge move to the Class row, and The
  Missing Scholar is for every Alliance race. Each alt's quest lists show again once that alt logs
  in.

### Fixed

- **A running Salt Shaker or Dedicated Study could show as ready after logging in**
  ([#653](https://github.com/Spotnick2/AltStable/issues/653)), and the login message said so. A cooldown the game doesn't report at
  login now keeps its time until it runs out. A time too far ahead to be real (the "50 days" from
  before v1.24.0) is still set right.

## v1.24.0 - 2026-12-08

The **Recipe Book** now says where a recipe is made and with what: the **station** (Anvil, Loom,
Alchemy Lab...), the **tools**, and what the recipe does. The **Armory**'s cards are compact when
you have no portraits, and the Gear tab's icons are the right way up. Built for client
1.60.1.71309, the live build. v1.24.0 syncs with everything v1.23.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.4.0** is the current version.

### New

- **Station, tools and description in the Recipe Book**
  ([#642](https://github.com/Spotnick2/AltStable/issues/642)). Click a recipe and its pane starts
  with what the recipe does (an enchant's or a smelt's text, in your language), then where it's
  made and the tools it needs. Hovering a recipe shows the station and tools too. Forever has its
  own stations besides the Anvil and the Forge: the Sewing Machine, Spinning Wheel, Iron Oven,
  Anarchist's Workbench and Fermenter. Thanks to the guildmate who asked.
  - **Show a recipe's station, tools and description in the Recipe Book**, in Options > General,
    turns them off.

### Changed

- **Compact Armory cards** ([#647](https://github.com/Spotnick2/AltStable/issues/647)). When none
  of the cards shown has a portrait, they're short class plates instead of tall bars stretched to
  the window's height, and the card view opens at a normal width. A portrait on any card shown
  keeps the full-height cards and the wider window, and the scene always uses the wider window.
  Thanks to the player who asked on CurseForge.

### Fixed

- **The Gear tab's column icons were upside down**
  ([#641](https://github.com/Spotnick2/AltStable/issues/641)): the helmet, boots, neck chain and
  bow, in every version so far. Thanks to the player who spotted it on CurseForge.
- **A Salt Shaker or Dedicated Study cooldown could read 50 days**
  ([#644](https://github.com/Spotnick2/AltStable/issues/644)) after the computer was restarted
  while it was running. It reads the real time left again, and a wrong one already saved is set
  right at the next read: Dedicated Study when the character logs in, the Salt Shaker when the
  character is played with the Shaker in its bags. Thanks to the player who reported it on
  CurseForge.

## v1.23.0 - 2026-12-07

A **new sidebar**: the tabs in two groups, **Core** and **Plugins**, each opened or closed with a
click, and a **window that can be much shorter**. Prefer the old list? Untick **"Group sidebar
tabs"** in Options > Appearance. Built for client 1.60.1.71309, the live build. v1.23.0 syncs with
everything v1.22.1 does.

**Updating with the game running?** This version adds a file to the addon, so restart the game
rather than `/reload`.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.4.0** is the current version.

### New

- **The sidebar groups its tabs** ([#633](https://github.com/Spotnick2/AltStable/issues/633)):
  **Core** (Account Summary, Gear Progression, Skills, Reputations) and **Plugins** (the other
  six), each opened or closed with a click on its name. Thanks to the player who asked on
  CurseForge.
  - A closed group shows how many tabs it hides, and hovering it lists them.
  - The tab you're on always stays in view, even in a closed group.
  - In the icons-only sidebar, an open group's icons sit together in one panel, and a closed group
    is a folder of the icons it hides. Hover the folder for the list.
  - Groups open and close with a short animation, and the window grows with them when it needs the
    room.
  - **Prefer the old list?** Untick **"Group sidebar tabs"** in Options > Appearance > Sidebar. It
    comes back as it was, and AltStable remembers your choice.

### Changed

- **The window can be much shorter** ([#633](https://github.com/Spotnick2/AltStable/issues/633)).
  The sidebar's buttons and icons shrink on a short window, so the tabs no longer hold the window
  644 tall: about 460 with both groups open (414 as one list), and about 270 with Plugins closed.

## v1.22.1 - 2026-12-07

Recipe skill levels from the game's own data. Built for client 1.60.1.71309, the live build.
v1.22.1 syncs with everything v1.22.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.4.0** is the current version.

### Fixed

- **Recipe skill levels** ([#632](https://github.com/Spotnick2/AltStable/issues/632)): many
  recipes asked for more skill than their recipe item does. Pattern: Runecloth Bag showed
  Tailoring 260 while the pattern itself asks 215. The levels came from Classic's numbers, and
  Forever lowered many recipes. Thanks to the player who reported it on CurseForge.
  - A recipe item's tooltip judges by the skill that item asks, as the game does.
  - The Recipe Book shows the lowest way to learn a recipe. When two items teach it, or an item
    and a trainer, that's the lower of the two, so it can be below what one item's tooltip asks.
  - A recipe only a trainer teaches still shows an estimate, as the game's data doesn't say. It
    is never above the level where the game already makes the recipe yellow.
  - In all, about 1,250 recipes now need less, 16 need a little more, and 27 that showed no
    requirement now have one.
  - The difficulty colours (orange, yellow, green, grey) are the game's own.
  - "Meets skill" and "Skill too low" follow, in the Recipe Book and in the recipe item tooltips.
- **Recipe items linked to the right recipe**: the two Spiritcaller patterns were swapped, and
  some patterns whose name a Season of Discovery recipe shares (Pattern: Guardian Belt) were
  linked to none.

## v1.22.0 - 2026-12-06

A **What's new** window: after an update, the first login shows what changed. Also a fix for an **error in the gold tooltip's chart**, and the export window
now follows the theme you picked. Built for client 1.60.1.71309, the live build. v1.22.0 syncs
with everything v1.21.0 does.

**Updating with the game running?** This version adds files to the addon, so restart the game
rather than `/reload`.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.4.0** is the current version.

### New

- **What's new after an update** ([#511](https://github.com/Spotnick2/AltStable/issues/511)): the first login after an update opens a
  window with that version's changes. It waits for a quiet moment: a few seconds after the loading
  screen, and never in combat.
  - This time it shows 1.22.0's notes. From now on it remembers the last version you saw, so an
    update that skips versions shows each one since, newest first (up to the last ten releases).
  - Closing it keeps it shut until the next update. **Never show What's new** turns it off for
    good; **Options** > **General** > **What's new** turns it back on, and that page's button or
    `/alts whatsnew` opens it whenever you like.
  - It shows nothing after a fresh install, and follows the theme you picked in Options.

### Changed

- **The export window follows your theme**: with the glass theme, `/alts export` opens on the same
  glass as the item search, no longer on the old gold-bordered dialog.

### Fixed

- **Gold tooltip chart error** ([#623](https://github.com/Spotnick2/AltStable/issues/623)): "attempt to perform arithmetic on a secret
  number value" could come up when the gold tooltip drew its chart after the game's tooltip had
  shown something it protects. The chart no longer errors; when the game won't let it be drawn,
  the tooltip shows the range line without it. Thanks to the player who reported it on CurseForge.

## v1.21.0 - 2026-12-05

Four players' requests: a **Flight Paths** column, how many flight points each character knows,
and a **Mail** column, the mail waiting for each character. The gold total can count **only this
ruleset's gold**, and the "Can craft" lines on item tooltips have **their own setting**. Built for
client 1.60.1.71309, the live build. v1.21.0 syncs with everything v1.20.0 does.

**Updating with the game running?** This version adds files to the addon, so restart the game
rather than `/reload`.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.4.0** is the current version: with the app on two PCs, the one played less
recently no longer writes its older copies over the sheet
([Companion #99](https://github.com/Spotnick2/AltStableCompanion/issues/99)). Update it on both.

### New

- **Flight Paths column** ([#601](https://github.com/Spotnick2/AltStable/issues/601)): on the Account Summary, how many flight points each
  character knows out of those its faction can use, its own and the neutral ones. Hover it for
  every flight point, the Eastern Kingdoms beside Kalimdor, north to south: known in green, missing
  in red. Off until you tick it in **Columns**.
  - The game only says which flight points a character knows while it talks to a flight master,
    one continent at a time. So a character shows a dash until it opens a flight master's map, and
    a continent it hasn't opened one on yet is greyed out in the hover.
  - The list of flight points comes from LibTaxiTime, now part of AltStable.
- **Mail column** ([#617](https://github.com/Spotnick2/AltStable/issues/617)): how many mails with items or gold each character has waiting,
  as of its last mailbox visit. Yellow when one expires within 7 days, red when one will be deleted
  rather than returned, as the login warning says. Hover it for when, and the gold in them. Off
  until you tick it in **Columns**.
- **Count only this ruleset's gold** ([#600](https://github.com/Spotnick2/AltStable/issues/600)): **Options** > **General** > **Gold**. The
  gold tooltip, its changes and chart, and the Titan Panel / LibDataBroker total then count only
  the characters on the ruleset you're playing, since gold can't move between rulesets. The other
  rulesets' characters show as one line. Off by default; the total at the bottom of AltStable's
  window stays account-wide.
- **"Can craft" has its own setting** ([#590](https://github.com/Spotnick2/AltStable/issues/590)): the lines on a crafted item's tooltip,
  naming the alts who can make it, are now called **Can craft** (they were "Crafted by").
  **Options** > **General** > **Item tooltips** > **Show who can craft an item on its tooltip**
  turns them off while keeping the recipe lines. On by default, as before.

### Changed

- **Recipe data at client 1.60.1.71309**: four recipes' reagents changed in this build.

## v1.20.0 - 2026-12-02

**Two accounts online at once stay in step**: a change on one usually reaches the other within a
minute or two, not at its next login. Also **a chart of your gold** over the last 30 days (or the last year)
in the gold tooltip, an option to turn the gold history off, and a fix for **EllesmereUI**'s
character window tabs. Built for client 1.60.1.71139, the live build. v1.20.0 syncs with
everything v1.19.0 does.

A `/reload` is enough after updating with the game running.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.3** is the current version.

### New

- **Keep your online accounts in step** ([#603](https://github.com/Spotnick2/AltStable/issues/603)):
  with two of your accounts online at once, mail gold from one to the other, level up or loot, and
  the other usually sees it within a minute or two. Before, it waited for its next login,
  `/reload` or `/alts sync`.
  - **Options** > **Accounts & sync** > **Keep your online accounts in step during play**. Off
    until you tick it, on each account, and only with Battle.net sync on.
  - It waits while either character is in combat, and catches up once the fight is over.
  - Gold received by mail counts once it's collected from the mailbox.
- **Sync stays out of your chat** ([#603](https://github.com/Spotnick2/AltStable/issues/603)):
  the routine lines (an account found, a request, data received, sync complete) go to a log that
  `/alts synclog` lists, with their times. Questions for you, and the answers to a sync you typed,
  still show in chat. **Options** > **Accounts & sync** > **Show sync activity in chat** brings
  them all back.
- **A chart of your gold** ([#507](https://github.com/Spotnick2/AltStable/issues/507)): the gold
  tooltip adds a line of the total across your characters at the end of each day, for the last 30
  days, with the lowest and highest totals under it. Hold **Shift** for the last year, a point a
  week. It also shows when you hover the gold total at the bottom of AltStable's window. The 30-day
  chart starts once AltStable has two days of history, and the year chart once it has two weeks.
- **Turn the gold history off**: **Options** > **General** > **Gold** > **Show how your gold
  moves** hides the session, today and week lines and the chart. The history is still kept, so
  turning it back on loses nothing.

### Fixed

- **EllesmereUI's character window tabs** ([#607](https://github.com/Spotnick2/AltStable/issues/607)):
  with its tabs along the bottom of the character window, AltStable dragged the whole row to the
  window's top right, even with AltStable's tab turned off. AltStable now leaves a UI's own tab
  layout alone, and moves the game's side tabs only while its drawer is out.
- **Gold earned since a character's last full scan** could be left out of a sync. Any change to
  your gold now counts as a change.

## v1.19.0 - 2026-12-01

**AltStable beside the game's own windows**: a tab on the bank, the character window, the
profession window and the Legacy window slides AltStable out beside it. Also **how your gold moved**
this session, today and this week, **the same item clicks everywhere**, and fixes for the window's
size in the camera presentation and the scale slider. Built for client 1.60.1.71139, the live
build. v1.19.0 syncs with everything v1.18.0 does.

**Updating with the game running?** This version adds files to the addon, so restart the game
rather than `/reload`.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.3** is the current version.

### New

- **AltStable beside the game's windows** ([#446](https://github.com/Spotnick2/AltStable/issues/446),
  [#445](https://github.com/Spotnick2/AltStable/issues/445),
  [#442](https://github.com/Spotnick2/AltStable/issues/442)): a tab with AltStable's icon under
  each window's own side tabs. Click it and AltStable slides out beside the window like a drawer:
  the bank opens the **Warband Bank**, the character window the **Account Summary**, the profession
  window **Skills**, and the Legacy window **Legacy Challenges**. Click again, or AltStable's ×, to
  slide it back in.
  - A drawer you left out comes back with its window, on each character.
  - One at a time: another window's tab moves it there. With two of these windows open at once,
    there's no drawer, since the game puts the second window where it would be. The tab then opens
    AltStable as a normal window, as it does when there's no room beside the window.
  - **Options** > **General** > **Game windows** has a box for each window's tab.
- **How your gold moved** ([#507](https://github.com/Spotnick2/AltStable/issues/507)): the gold
  tooltip (the bags' money, and the LibDataBroker entry) adds **This session**, **Today** and
  **This week** (since the weekly reset) under the total, green for a gain and red for a loss. The
  history starts with this version and stays on this computer.
- **The same item clicks everywhere** ([#584](https://github.com/Spotnick2/AltStable/issues/584)):
  Shift-click links an item in chat, Ctrl-click opens the dressing room, and right-click opens a
  menu to link it, send it to your guild, party or raid, whisper it, or copy it. That now works in
  the Warband Bank, on the sheet's gear and the Armory's paper doll, on a recipe's item in the
  Recipe Book and on the next Legacy reward, as it did in Find an item. Their hover ends with a
  grey reminder.

### Fixed

- **Gear on the sheet** showed an item with a random suffix ("of Healing") as its plain item, and
  without its enchant ([#584](https://github.com/Spotnick2/AltStable/issues/584)).
- **The camera presentation** showed the window larger than with the game UI up, at a WoW UI scale
  under 1 ([#593](https://github.com/Spotnick2/AltStable/issues/593)). AltStable's scale changed in
  Options while presented is now kept when the game UI comes back
  ([#595](https://github.com/Spotnick2/AltStable/issues/595)).
- **The scale slider** in Options could hardly be dragged, since the window resized under it at
  each step. It now applies when you let go.
- **Find an item** could stop with a "C stack overflow" error while it looked up item names.

## v1.18.0 - 2026-11-28

**Durability, location and guild rank for every alt**, and a login warning before the game deletes
an alt's mail. Also **Reputations with one row per faction**, **Lockpicking and Comprehension** on
the Skills tab, and fixes for missing column lines and the camera presentation's toggle. Most of it
came from players' comments on CurseForge. Built for client 1.60.1.71139, the live build. v1.18.0
syncs with everything v1.17.0 does.

**Updating with the game running?** This version adds a file to the addon, so to be safe, restart
the game rather than `/reload`.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.2** is the current version.

### New

- **Durability** in the Account Summary ([#508](https://github.com/Spotnick2/AltStable/issues/508)),
  after Bags: each character's most worn item, "83%", orange below 50 % and red below 25 %. Hover
  it for every slot below 100 %, lowest first. The Armory's paper doll colours a worn slot's border
  the same way.
- **Location** ([#395](https://github.com/Spotnick2/AltStable/issues/395)): where each character
  was last, "The Drag, Orgrimmar". **Guild Rank**
  ([#515](https://github.com/Spotnick2/AltStable/issues/515)): its rank's name, sorted in the
  guild's own order. Both are off by default: tick them in **Columns**. The Guild cell's hover names
  the rank too, and the character name's hover adds its lowest durability and where it was left.
- **Mail the game will delete** ([#517](https://github.com/Spotnick2/AltStable/issues/517)): the
  login warning about expiring mail now starts with a red section: for each character, when its
  next mail the game will delete (items and gold with it), rather than return to its sender, is
  due. It's read at each mailbox visit.
- Each character's durability, location and rank are read the next time it logs in, and sync like
  the rest. Until then its cell shows a dash.
- **Reputations, one row per faction** ([#566](https://github.com/Spotnick2/AltStable/issues/566)):
  in the Reputations tab, **Columns** > **One row per faction** puts the factions down the side,
  whole names, and the characters across the top by first name. Pick it again to switch back; it's
  kept on this computer.
  - Click a character's header to sort the factions by its standing, right-click it for the
    character's menu.
  - The Columns menu hides and brings back factions, and **Show all factions** brings them all
    back.
- **Lockpicking and Comprehension** on the Skills tab
  ([#565](https://github.com/Spotnick2/AltStable/issues/565)), after Riding. Each column appears
  once a character has the skill, so Lockpicking shows only when you have a rogue. Each character's
  rank is read the next time it logs in.

### Changed

- **Loremaster's quest data is updated** ([#552](https://github.com/Spotnick2/AltStable/issues/552))
  to the newest Questie data. Craftsman's Writs are repeatable now, so they no longer count and
  their row is gone. About 50 quests were added, mostly the Ironforge and Orgrimmar versions of
  Ahn'Qiraj-era quests, and a few others removed. **Each alt's quest lists stay hidden until it
  logs in again**, since they were counted with the old data. Its counts still show, and their
  hover says they're from the old data.

### Fixed

- **Some column lines were missing** in the grid tabs, always the same ones, at a lower UI scale
  or on a large screen ([#563](https://github.com/Spotnick2/AltStable/issues/563)). Every line is
  now one pixel wide on the screen, whatever the scale.
- **Unticking World camera presentation** now lets go of the camera at once
  ([#564](https://github.com/Spotnick2/AltStable/issues/564)): the game UI comes back and the camera
  returns to your view, with the window still open. Before, it kept orbiting until the window
  closed.
- **Scrolling a long list down** drew the wrong rows and left the bottom blank, in a grid tab with
  more rows than the window shows.
- **Random-suffix items in the Warband Bank tab** showed as their base item: "Scalping Tomahawk"
  with its damage and no stats, where the bank held "Scalping Tomahawk of Healing"
  ([#578](https://github.com/Spotnick2/AltStable/issues/578)). Each suffix is now its own slot, with
  its own name, tooltip and Shift-click link. A character's items show this way once it has opened
  its bags, bank or mailbox with this version, on its own account or synced from the other one.
  Item counts elsewhere (tooltips, Find an item) still add up every copy of the item.
- **The Warband Bank tab's hover** listed every character, even with the tab filtered to one
  faction or ruleset ([#579](https://github.com/Spotnick2/AltStable/issues/579)). It now lists
  the characters the tab shows, with the count the cell shows.

## v1.17.0 - 2026-11-28

**Find any item on every character**: type part of an item's name and see who holds it, where, and
who can craft it. Also **Shift-click links in the Warband Bank tab** and the **Dedicated Study**
Legacy talent in the Cooldowns view, both asked for by guild members. Built for client
1.60.1.71139, the live build. v1.17.0 syncs with everything v1.16.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.2** is the current version.

### New

- **Find an item on every character** ([#503](https://github.com/Spotnick2/AltStable/issues/503)):
  the magnifier in the title bar, or `/alts search [words]`, opens a search window.
  - Type at least two letters of an item's name. Each result shows its total and who holds it, and
    its hover says where: "5 in bags, 3 in the bank". Worn gear counts too.
  - **Who can craft it:** with the Recipe Book module on, a result also lists the characters who
    know a recipe for it, and a recipe's name finds its item: "transmute" finds Arcanite Bar.
    An item nobody holds says "None recorded", then who can craft it.
  - **Filters and sorting:** quality, slot, armour or weapon type, a required-level range, and one
    character. A filter alone is a search: "Slot: Chest" with levels 20 to 24 finds the chest
    items that need level 20 to 24, of any armour type. Sort by total, name, quality, item level
    or where the item is. The filters are kept until you reload or log out.
  - **Enter** opens the Warband Bank tab (with the Warband module on) on the first character with
    the item in its bags, bank or mail, with the item lit. **Back to previous view** returns to the
    Warband view you had. An item that's only worn or only craftable keeps the search open and
    says who wears it or can craft it.
  - **Shift+Enter** or a Shift-click puts its link in your chat box. While the camera presentation
    hides the game UI, it opens a line with the link selected instead, to copy with Ctrl+C.
    **Right-click** a result for a menu: link it in chat, send it to your guild, party or raid
    (this works with the game UI hidden too), whisper it to your target or to a name you type, or
    copy it.
  - It counts the characters the sheet shows: hidden and forgotten characters are left out, and
    mail follows the same rules as the item tooltips.
- **Shift-click an item in the Warband Bank tab** to link it in chat, as in your bags
  ([#556](https://github.com/Spotnick2/AltStable/issues/556)). Ctrl-click opens the dressing room.
  The grid keeps only each item's ID, so a random-suffix or enchanted item links as its base item.
- **Dedicated Study** in the Cooldowns view
  ([#557](https://github.com/Spotnick2/AltStable/issues/557)): the Professions Legacy talent's
  23-hour cooldown, for every character who has taken it, with the login notification like the
  other cooldowns. It shows even with the Recipe Book module off, and the column appears once one
  of your characters has the talent. A cooldown recorded before a talent reset is ignored.

### Fixed

- **The Salt Shaker's login notification** could fire for a leatherworker under 250, whom the
  Cooldowns view already showed as "Needs 250".

## v1.16.0 - 2026-11-27

**Profession cooldowns at a glance**: the Skills tab has a Cooldowns view with live countdowns,
every cooldown your alts have or could learn. Also **recipe tooltips one character per line**, and
**Blackrock Spire as Lower and Upper** in the Loremaster tab. Most of it came from players' comments
on CurseForge. Built for client 1.60.1.71139, the live build. v1.16.0 syncs with everything v1.15.0
does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.2** is the current version.

### New

- **A Cooldowns view in the Skills tab** ([#543](https://github.com/Spotnick2/AltStable/issues/543),
  [#545](https://github.com/Spotnick2/AltStable/issues/545)). The sidebar's Skill Levels is now
  **Skills**, with two views at the top: **Skill Levels** and **Cooldowns · N available**.
  - With the Recipe Book module on (the default), Cooldowns has a column per cooldown (the
    transmutes, Iron to Gold, Mithril to Truesilver, Mooncloth, the Salt Shaker) and a row per
    character with Alchemy, Tailoring or Leatherworking. Without it, the cooldowns your characters
    have recorded.
  - A cell says **Available** or counts down live, to the second in the last hour. With the Recipe
    Book, a character without the cooldown shows where it stands: **Known** (its cooldown not read
    yet), **Learnable**, **Needs 275** when its skill is too low, **Usable** for the Salt Shaker, or
    **Not scanned**. Its tooltip gives the skill needed and the character's, and where each recipe
    is learned.
  - The Columns menu chooses which cooldowns show. A note at the top says whether the login
    notifications are on; click it to change them.
- **Recipe tooltips, one character per line**
  ([#542](https://github.com/Spotnick2/AltStable/issues/542)): on a recipe item, each group (Known
  by, Meets skill, Skill too low...) lists one character per line with its skill, like the item
  counts above it. The old layout, names side by side, is still a choice.
  - **Options, General, Item tooltips** now has the recipe settings: show them or not (the same
    setting as the Recipe Book tab's box), who wants the recipe, and the layout. The preview shows
    an example recipe.
- **Blackrock Spire as Lower and Upper** in the Loremaster tab
  ([#537](https://github.com/Spotnick2/AltStable/issues/537)): two rows in Dungeons. Upper's row
  shows Seal of Ascension, the key to Upper, the way a raid shows its attunement; the quests stay
  counted in Lower, where they're done. A character counted before this version shows its old count
  in Lower's row, marked "*", until it logs in again.
- **Rows nobody can count are named** in the Loremaster tab
  ([#538](https://github.com/Spotnick2/AltStable/issues/538)): a group's header says how many of
  its rows aren't listed, such as "Dungeons · 2 not listed", and its tooltip names them. A row
  shows only when one of the characters shown has quests counted there, or a raid attunement it can
  do: the Deadmines, for one, has no quest for a Horde character.
- **A Leatherworking box** in Options, Notifications
  ([#540](https://github.com/Spotnick2/AltStable/pull/540)): the Salt Shaker's notification can be
  turned off like the others, and shows Leatherworking's icon.

### Changed

- **The Recipe Book's cooldowns are saved under the same name in every language**, so two of your
  accounts with different client languages see the same cooldown. (A recipe newer than its recipe
  data still goes by the client's own name.) Each alt's next profession scan updates its record;
  until then an older one may show as a separate column.

### Fixed

- **Iron to Gold and Mithril to Truesilver** could make the shared transmute cooldown look busy:
  every transmute was saved under one name. They now have their own, one hour each.
- **The Salt Shaker** was recorded as ready for a leatherworker under 250, who can't use it yet.
- **Options, Modules**: the status beside "Legacy Challenges" ran into its name.

## v1.15.0 - 2026-11-26

**A new look for the window**, the first part of a pass over AltStable's interface: the title bar
and the sidebar, with new icons and tab names. Also
**each alt's Legacy talents**, a **Played** and a **Spec** column, and the choice of the columns on
every sheet tab. Several came from players' comments on CurseForge. Built for client 1.60.1.71139, the
live build. v1.15.0 syncs with everything v1.14.0 does.

### AltStable Companion

The Armory's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.2** is the current version.

### New

- **A new title bar** ([#523](https://github.com/Spotnick2/AltStable/issues/523)): "AltStable",
  then the tab you're on. **Columns** opens the tab's column menu under it, and the sidebar's
  collapse button now sits beside Maximize. The menu is easier to read over the grid.
- **A new sidebar** ([#528](https://github.com/Spotnick2/AltStable/issues/528)): new icons, and
  new names in a new order. Account Summary, **Armory** (was Roster), Gear Progression, **Skill
  Levels** (was Skills), **Recipe Book** (was Professions), **Warband Bank** (was Warband),
  Reputations, **Raid Lockouts** (was Raids), Loremaster, **Legacy Challenges** (was Legacy).
  Options sits apart at the bottom, and the sidebar is only as wide as its names.
- **Choose the columns of each sheet tab**
  ([#378](https://github.com/Spotnick2/AltStable/issues/378)): on Account Summary, Gear
  Progression, Skill Levels and Reputations, the **Columns** button lists the columns the tab can
  show. The character's name always shows. Tick or untick the others, or show them all again;
  each tab keeps its own choice. Options has a **Show all columns** button for every tab at once.
- **A Played column** ([#378](https://github.com/Spotnick2/AltStable/issues/378)): each
  character's time played, read whenever it's logged in, with the total along the bottom.
- **A Spec column** ([#506](https://github.com/Spotnick2/AltStable/issues/506)), on Account
  Summary and Gear Progression: the talent tree with the most points, such as "Frost", when one
  tree leads. A tie, no points spent, or talents not read yet show a dash. The tooltip gives the
  points in each tree, as last recorded.
- **Each alt's Legacy talents** ([#500](https://github.com/Spotnick2/AltStable/issues/500)): a
  character opened in the Armory has a **Legacy** group, with the points spent and each tree's
  points. Hover a tree for its talents. **View** opens the three trees, read-only, as they were
  when the character was last played. Each alt needs one login on this version to be read.
- **Reputation progress** ([#396](https://github.com/Spotnick2/AltStable/issues/396)): a reputation
  cell's tooltip gives the progress within the standing, such as "Honored 1234 / 12000".
- **Item counts only while Shift is held**
  ([#493](https://github.com/Spotnick2/AltStable/issues/493)): an option under the item tooltip
  counts.
- **An entry in the minimap's AddOn Compartment**
  ([#510](https://github.com/Spotnick2/AltStable/issues/510)): left-click opens AltStable,
  right-click its Options, and its tooltip gives your gold.
- **Portraits as the game draws them** ([#485](https://github.com/Spotnick2/AltStable/issues/485),
  [#497](https://github.com/Spotnick2/AltStable/issues/497)): a hidden helm or cloak stays hidden,
  and each slot's look within a saved outfit is passed to AltStable Companion.

### Fixed

- **Rested XP above 150%** ([#526](https://github.com/Spotnick2/AltStable/issues/526)): an alt the
  game briefly reported over the cap showed 221% and was called Well Rested. Rested XP is now held
  at the cap. Well Rested's cap and rate follow its rank in the alt's Legacy talents: 156% at 1/5,
  180% at 5/5.

## v1.14.0 - 2026-11-25

**Raid attunements** in the Loremaster tab, and the Roster's gear hover for your other account's
characters. Both came from a player's comment on CurseForge. Built for client 1.60.1.71091, the live
build. v1.14.0 syncs with everything v1.13.0 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.2** is the current version.

### New

- **Raid attunements in the Loremaster tab**
  ([#487](https://github.com/Spotnick2/AltStable/issues/487)): Onyxia's Lair (Alliance 16 steps,
  Horde 15), Blackwing Lair, Molten Core and Naxxramas show their attunement under the raid. The
  card says "Attunement 3/16" or "Attuned". The cell's hover and View quests open with the steps in
  order: done ones green, the next one gold, a missed one dim red. A step counted under another
  zone names it ("counted under Blackrock Spire"). The raid's row now shows for every character with a chain, and a cell with no quest
  counted shows the steps done, dimmed, such as "0/15". Display only: each quest is still counted
  once, under its own zone, and no count changes. Like the quest lists, it shows for the
  characters played on this WoW account.

### Fixed

- **The Roster's gear hover for your other account's characters**
  ([#486](https://github.com/Spotnick2/AltStable/issues/486)): hovering a slot of a synced
  character showed nothing, or only its enchant. It now shows the item, with its enchant and gems,
  as long as the synced gear still matches it.

## v1.13.0 - 2026-11-24

A small release: **AltStable on Titan Panel** and other LibDataBroker displays. Built for client
1.60.1.71037, the live build. v1.13.0 syncs with everything v1.12.0 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.1** is the current version.

### New

- **Titan Panel and other LibDataBroker displays**
  ([#466](https://github.com/Spotnick2/AltStable/issues/466)): AltStable is a data source named
  AltStable. It shows your characters' total gold, the sheet footer's figure, and updates when it
  changes. Hover it for each character's gold, richest first. Left-click opens or closes AltStable,
  right-click opens its Options. Add it the way your display adds any plugin. The minimap button
  doesn't change.

### Changed

- **The gold tooltip** on the bag window's money shows "?" for the total when no character's gold
  can be read, instead of 0. A real zero still shows as 0.
- AltStable now embeds **LibDataBroker-1.1** and **CallbackHandler-1.0**, the libraries every
  broker display uses.

## v1.12.0 - 2026-11-22

**Invite your other account's alts** from their right-click menu, the **Salt Shaker's** cooldown, a
**faction filter** on the Warband tab, a clearer export window, and a long list of fixes from a full
review of v1.11.0. Built for client 1.60.1.71037, the live build. v1.12.0 syncs with everything
v1.11.0 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
It can also keep your characters in a Google Sheet in your own Google Drive. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.1** is the current version.

### New

- **Invite to group** ([#448](https://github.com/Spotnick2/AltStable/issues/448)): right-click a
  character, on a sheet row or a Roster card, to invite it. That's for an alt logged in on your other
  account. The entry is greyed, with the reason on hover, for the character you're playing, one of
  the other faction, and one of this WoW account, which can't be online while you play.
- **The Salt Shaker's cooldown** ([#460](https://github.com/Spotnick2/AltStable/issues/460)), for
  Leatherworking, is tracked like the other profession cooldowns. It's in the sheet's tooltip and
  the Professions tab, it syncs, and you're told when it's ready.
- **Warband tab: a faction filter** ([#461](https://github.com/Spotnick2/AltStable/issues/461))
  next to the ruleset one: your current faction (the default), both, Alliance or Horde. Both filters
  are kept between sessions, and a reset button puts them back to your current ruleset and faction.

### Changed

- **The export window** ([#470](https://github.com/Spotnick2/AltStable/issues/470)) no longer shows
  the raw spreadsheet text, whose columns drew as boxes. It says how many characters and columns are
  ready: press Ctrl+C, then paste into cell A1 of a Google Sheet, and the columns split by
  themselves. **Select again** selects it again if you clicked away. An info icon beside the close
  button tells you about AltStable Companion's Google Sheet. `/alts export` from a key also shows
  while the game UI is hidden ([#434](https://github.com/Spotnick2/AltStable/issues/434)).
- **Loremaster's quests** come from QuestieDB 1.1.3 and Questie 12.11.1
  ([#472](https://github.com/Spotnick2/AltStable/issues/472)). QuestieDB has 68 more quests and
  corrections to others; how many of them a character can count depends on its faction, race and
  class, as before. The old Khan quests that Forever replaced are no longer counted, and the
  Darkspear Islands brackets count as alternatives: once you've done one, the others drop out. Each
  alt's quest lists show again once that alt logs in.
- **Camps** hold 50 at most ([#427](https://github.com/Spotnick2/AltStable/issues/427)): the +
  button is greyed past that. A longer list from a sync is never cut, so no camp comes back after
  you removed it.
- **Fewer redraws** ([#435](https://github.com/Spotnick2/AltStable/issues/435)): the Warband, Roster
  and Raids tabs redraw once however many characters a sync brings, and not at all while the sheet
  is closed. A tab that changed meanwhile redraws once when you open it.
- **The camera** (LibShowcase r15, [#474](https://github.com/Spotnick2/AltStable/issues/474),
  [#479](https://github.com/Spotnick2/AltStable/issues/479)): closing the sheet's camera showcase no
  longer leaves the camera on a view that stops following your character. A camera an earlier
  version left there is put back once, at a login with a Camera Following Style that follows,
  when it is still on AltStable's saved-view slot (view 5). On "Never
  adjust camera", the close snaps back as before.
- **LibGlass r13** (was r11), the glass material AltStable shares with the other glass addons,
  is what this release was tested with. Nothing changes in AltStable's look.

### Fixed

- **A plugin's data at login** ([#418](https://github.com/Spotnick2/AltStable/issues/418)): a
  wishlist, a talent snapshot or a quest history is no longer deleted when the main save is missing
  that character.
- **A plugin switched off and back on** through the game's AddOns list now gets what your other
  account sent meanwhile ([#449](https://github.com/Spotnick2/AltStable/issues/449)).
- **The bank:**
  - closing it right after a move keeps that move
    ([#419](https://github.com/Spotnick2/AltStable/issues/419));
  - an older bank from a sync no longer replaces a newer one
    ([#420](https://github.com/Spotnick2/AltStable/issues/420));
  - a visit with no change no longer leaves "over a week old"
    ([#432](https://github.com/Spotnick2/AltStable/issues/432));
  - a character with an empty purchased bank bag slot has its bank recorded
    ([#439](https://github.com/Spotnick2/AltStable/issues/439)).
- **Sync:**
  - a slightly older snapshot no longer rolls a character back
    ([#421](https://github.com/Spotnick2/AltStable/issues/421));
  - a change made to an alt you aren't playing, such as a recipe star, reaches your other account
    ([#422](https://github.com/Spotnick2/AltStable/issues/422)).
- **Settings sync:** camps, list order and preference groups agree on both accounts again, even
  when both changed in the same second
  ([#428](https://github.com/Spotnick2/AltStable/issues/428)). Both accounts need v1.12.0 for this.
- **Professions:** "nobody has it" no longer shows while some alts' bags or bank were never read,
  and a crafter who holds some says "nobody else"
  ([#423](https://github.com/Spotnick2/AltStable/issues/423)).
- **The mail alert** keeps warning about an alt whose soonest mail expired while more is waiting
  ([#424](https://github.com/Spotnick2/AltStable/issues/424)).
- **Rested XP and XP %** stay current below the level cap
  ([#425](https://github.com/Spotnick2/AltStable/issues/425)).
- **Level, skills and reputation** update as they change, not only at the next full scan
  ([#426](https://github.com/Spotnick2/AltStable/issues/426)).
- **Loremaster** follows a quest's prerequisites through the whole chain
  ([#429](https://github.com/Spotnick2/AltStable/issues/429)).
- **Legacy:** exploration found while the tab is closed is kept
  ([#430](https://github.com/Spotnick2/AltStable/issues/430)).
- **Raids:** the footer counts every save, including folded rows and rows past the columns shown
  ([#431](https://github.com/Spotnick2/AltStable/issues/431)).
- **Export:** a Skyborne character with no recorded faction gets a blank faction, not "A"
  ([#433](https://github.com/Spotnick2/AltStable/issues/433)).

## v1.11.0 - 2026-11-20

**Item tooltips your way:** one list, the characters that match yours apart from the others, or
the others summed up in one line, with a live preview in Options. And a fix for the realm Forever
stopped telling addons on 2026-11-20. Built for client 1.60.1.71037, the live build, where these
were checked in game. v1.11.0 syncs with everything v1.10.0 does. An older version keeps the
ruleset it receives without using it.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.0** is the current version.

### New

- **Item tooltips, your way** ([#403](https://github.com/Spotnick2/AltStable/issues/403), asked for
  on CurseForge), in Options, General, Item tooltips:
  - **Tooltip layout:** *One list* (everyone together, as before), *Separate groups* (the default:
    the characters that match the one you're on, then the others) or *Summarize other characters*
    (the matching ones by name, the rest as one line: "+39 on Horde characters").
  - **Match my current character by** Faction and/or Ruleset. With both ticked, a character must
    match both. With neither, everyone is together, so tooltips look as before until you tick one.
  - Each group is named by what it shares ("Alliance · PvE", "Other faction · Horde"). Others with
    different reasons are "Other characters", each with its own. The Total is always everyone's.
  - **Sort characters** by name (the default) or by count.
  - **A live preview** beside these settings (below them on a narrow window) shows exactly what
    AltStable adds to a tooltip, with three example characters.
  - Items in the Warband tab use the same layout. When the tooltip's Total isn't the count shown in
    the tab, a grey line says how many the tab shows.
- **Items with no counts:** `/alts tooltip ignore` and the item (shift-click it) leaves that item's
  tooltip alone, like the Hearthstone every character carries. `/alts tooltip unignore` and the
  item brings it back, and `/alts tooltip` lists them. Hovering it in the Warband tab still shows who has it.

### Changed

- **Mailbox tracking** has its own heading in Options.

### Fixed

- **Characters under an "Unknown" ruleset** ([#408](https://github.com/Spotnick2/AltStable/issues/408),
  [#412](https://github.com/Spotnick2/AltStable/issues/412)). Since a server change on 2026-11-20,
  the game no longer tells addons a character's realm. AltStable now reads the ruleset from the
  game's rules at login, keeps it with the character and syncs it, and a character keeps the realm
  it had. The sheet's ruleset groups and badges, the Warband tab's "Current ruleset", the item
  tooltips and the Craftable filter all use it. A character played only between that change and
  this release shows under Unknown until its next login.

### For addon authors

- `AltStable.GetCharacters()` gives each character's `ruleset` and `rulesetName`
  (`PUBLIC_API_FEATURES.ruleset`, [#405](https://github.com/Spotnick2/AltStable/issues/405)). A
  realm the game no longer gives is `nil`, never `""`.

## v1.10.0 - 2026-11-20

A **Loremaster** tab: every character's quest progress, zone by zone, with a map. Built for client
1.60.1.70959, the live build, where the tab was checked in game. v1.10.0 syncs with everything
v1.9.0 does. An older version ignores the quest counts it receives.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.3.0** is the current version. New in it: your characters in a Google Sheet in your
own Google Drive, exported on its own after you play. It's off until you connect it in the
Companion's Settings.

### New

- **A Loremaster tab** ([#374](https://github.com/Spotnick2/AltStable/issues/374)): how many quests
  each character has done in each zone, out of all it can ever do there.
  - **One row per zone,** grouped by continent, then Dungeons, Raids, Battlegrounds, Class,
    Professions and Other; **one column per character.** A cell reads "27/30", gold once complete.
    The filter shows one group; the search box finds a zone.
  - **What counts:** zone, dungeon, raid, battleground and profession quests, breadcrumbs included,
    for the character's faction, race and class, at any level. Repeatable quests, holiday quests and
    quests not in the game don't count. A quest you can no longer take (you picked the other one of
    a choice, or outlevelled it) leaves the total, so 100% is always within reach.
  - **Class quests** ([#372](https://github.com/Spotnick2/AltStable/issues/372)): one row, each
    character's own class. Along the bottom, the selected character's total and its class quests,
    with how many are at or below its level, the done ones included; click them to jump to the row.
  - **Click a row** for its card and its map
    ([#398](https://github.com/Spotnick2/AltStable/issues/398)). The map zooms in from the
    continent to the zone, the world map's sounds included. A dungeon or raid shows its entrance
    zone, the entrance pinned. A white pin shows where you stand when you're in the zone shown.
    **Hide map** folds it away.
  - **Hover a cell, or click View quests,** for the quests themselves: still to do (greyed above
    the character's level), done and missed. They show for the characters played on this WoW
    account. A character on another account shows its counts, synced like the rest.
  - The counts are taken at login and after every quest turned in or level gained.
  - The quest list comes from [QuestieDB](https://github.com/Questie/QuestieDB), so the Loremaster
    plugin is GPL-3.0-or-later. The rest of AltStable stays MIT.

### Changed

- **LibShowcase r10**, the camera library behind the sheet's showcase: a group's pull countdown or a
  battleground's start timer brings the game's UI back like a ready check does, and the camera's
  orbit no longer speeds up or slows down with your camera turn speed.

## v1.9.0 - 2026-11-19

A **Legacy** tab for Forever's Legacy Challenges, and a Hearthstone column on the sheet. Built for
client 1.60.1.70959, the live build. The Legacy tab was checked in game there. v1.9.0 syncs with
everything v1.8.0 does. An older version keeps the inn it receives without showing it.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.5** is the current version.

### New

- **A Legacy tab** ([#373](https://github.com/Spotnick2/AltStable/issues/373)): how far along your
  Legacy Challenges are, and which alt to play for the next one. Their progress is shared by every
  character on your Battle.net account, so every one of them shows the same.
  - **Classes:** each class's level 25, 45 and 60 challenges, with your highest alt of that class
    and its level.
  - **Tradeskills:** the 150, 225 and 300 challenges of the six crafts that have them (Alchemy,
    Blacksmithing, Enchanting, Engineering, Leatherworking and Tailoring), with your best skill
    and the alt who has it.
  - **Dungeons, Raids, PvP and Adventure:** each challenge's progress. Click one to list its parts,
    the missing ones first. Explorer counts each character's own exploration.
  - **The Bucket List:** star the challenges you're after (click a grid cell, or the star on a
    row). The **Bucket List** view then lists them with their best character, a progress bar and
    what's left ("Gain 4 levels", "Finish Shadowfang Keep"). Earned ones stay at the bottom until
    you remove them: right-click a row for **Remove from Bucket List**. **This character** narrows
    the class and profession goals to the character you're playing, with its own level and skill;
    the dungeon, raid and other account-wide goals stay. The stars stay on this WoW account; they
    don't sync.
  - **Legacy Points** along the bottom: your total out of 65, a bar coloured by reward (common,
    uncommon, rare, epic, legendary), and the next reward with the points still to go.
- **A Hearthstone column** on the sheet ([#371](https://github.com/Spotnick2/AltStable/issues/371)):
  the inn each character is bound to. It syncs to your other accounts. **Show the Hearthstone
  column**, in Options, hides it.
- **The Professions tab remembers its filter**
  ([#385](https://github.com/Spotnick2/AltStable/issues/385)): it opens on the one you last picked,
  Known for instance, rather than All.

### Fixed

- **Reagents no longer count on the other faction or another ruleset**
  ([#386](https://github.com/Spotnick2/AltStable/issues/386)). The reagent counts and the
  **Craftable** filter added up every alt, the other faction's included. They now count the
  crafter's own reagents and every other alt's, except an alt known to be of the other faction or
  on another ruleset. An alt whose faction or realm AltStable hasn't recorded still counts. A
  reagent held only out of reach says so ("Birch has 5, other faction"). Whether mail crosses
  rulesets on Forever hasn't been checked.
- **One wide character no longer shrinks a Roster camp**
  ([#376](https://github.com/Spotnick2/AltStable/issues/376)). A Tauren holding a mug out drew the
  whole camp at half size. It now overlaps its neighbour a little instead.

## v1.8.0 - 2026-11-17

A recipe wishlist and a recipe detail pane in the Professions tab. Built for client 1.60.1.70959,
the live build. The stars were checked in game there, but the detail pane hasn't been seen yet.
v1.8.0 syncs with everything v1.7.2 does. An older version ignores the stars it receives.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.5** is the current version.

### New

- **A recipe wishlist** ([#271](https://github.com/Spotnick2/AltStable/issues/271)). Star a recipe
  for an alt in the Professions tab, and the **Wishlist** filter lists what that alt wants (with no
  card picked, what any alt wants). With no card picked, the stars are the character you're
  playing.
  - A recipe item's tooltip (at a vendor, in the auction house) says who wants it, above who knows
    it. **Show who wants a recipe on its tooltip** (Options, General) turns that line off.
  - A star goes away once the alt learns the recipe.
  - Stars sync to your other accounts. Each alt's stars are set on its own account: another
    account's alt shows them, and its card says where to change them.
- **A recipe detail pane** ([#269](https://github.com/Spotnick2/AltStable/issues/269)). Click a
  recipe in the Professions tab and a pane opens beside the list:
  - the crafted item, in its quality colour (shift-click links it), and the level it needs, in red
    if the picked alt is too low;
  - the skill to learn it and the orange, yellow, green and grey thresholds, with where the picked
    alt stands;
  - where it comes from, and the recipe item that teaches it;
  - who wants it, who knows it, who has the skill to learn it, whose skill is too low;
  - its reagents and how many your alts hold.

  Click the recipe again, or the pane's **x**, to close it. A long recipe scrolls with the mouse
  wheel over the pane.
- **The reagents follow the profession window**
  ([#348](https://github.com/Spotnick2/AltStable/issues/348)). When you open a profession window,
  any recipe whose reagents there differ from AltStable's own list takes the window's, so a game
  patch that changes a recipe shows right away. None differ today.

### Fixed

- **Known, Missing and Craftable keep the picked alt during a search**
  ([#363](https://github.com/Spotnick2/AltStable/issues/363)). A search spans every profession, and
  on one the picked alt doesn't have, these filters fell back to every alt. They now stay on the
  picked alt.

## v1.7.2 - 2026-11-17

Sync between your accounts, made more reliable. Built for client 1.60.1.70938, the live build.
v1.7.2 syncs with everything v1.7.1 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.5** is the current version.

### Fixed

- **Last Online after a logout to the character list.** The other account now marks the character
  as gone as soon as you leave, instead of after almost a minute of silence.
- **A character switch can't credit the new character's data to the old one.** Each message is
  now proven to come from the character that sent it, not taken from Battle.net's list, which
  lags a relog.
- Both come from LibAccountSync r8, the library AltStable syncs your accounts with. After a
  `/reload` on one account, sync may wait a few seconds longer before it resumes.

## v1.7.1 - 2026-11-15

Rested XP with the Well Rested talent. Built for client 1.60.1.70938, the live build. The talent
itself hasn't been seen in game yet: the 180% cap below comes from its description. v1.7.1 syncs
with everything v1.7.0 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.5** is the current version.

### Fixed

- **Rested XP counts the Well Rested talent** ([#352](https://github.com/Spotnick2/AltStable/issues/352),
  asked on CurseForge). The Legacy talent fills rested XP 20% faster and raises its cap by 20%.
  AltStable assumed 150% for everyone.
  - A character with it now fills 20% faster while you're away and stops at 180%, and its
    tooltip says "max 180%" and the right time to fill.
  - A character seen above 150% counts as having it, and a higher value seen in game is kept.
  - A character above 150% no longer shows a broken cell (`9aff00180%`) instead of its rested XP.
  - A character shows the talent after its first login with this version.

## v1.7.0 - 2026-11-14

Each character's bag space on the sheet. Built for client 1.60.1.70938, the live build: the Bags
column was checked in game there, but a quiver, a soul bag, a reagent bag and the bank's tab count
haven't been seen yet. v1.7.0 syncs with everything v1.6.0 does. An older version ignores the bag
space it receives.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.5** is the current version.

### New

- **A Bags column on the sheet** ([#346](https://github.com/Spotnick2/AltStable/issues/346),
  asked for on CurseForge). Account Summary shows each character's free and total bag slots,
  orange when a tenth or less is left and red when full, so you can see who needs the next bag.
  - Hover it for the character's bags and their sizes, any empty bag slot, and its bank: how many
    tabs it has bought, how full they are, and when it was last at the bank.
  - A quiver, a soul bag or a reagent bag is listed but not counted: it only holds some items.
  - The spare bags the character carries, keeps in the bank or has in the mail are listed too
    (with the Warband plugin on), including bags your other characters mailed it.
  - It updates as you loot, and the bank as you use it. It syncs between your accounts.
  - **Show the Bags column** (Options, General) turns it off. It's on by default.
  - A character shows its bags after its first login with this version, and its bank after its
    next bank visit.

## v1.6.0 - 2026-11-14

The recipes Merchant's Favor buys, in the Professions tab. Measured on client 1.60.1.70938, the
live build. v1.6.0 syncs with everything v1.5.1 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.3** is the current version.

### New

- **Merchant's Favor recipes in the Professions tab**
  ([#340](https://github.com/Spotnick2/AltStable/pull/340)). The 313 recipes the profession
  quartermasters sell for Merchant's Favor show their price as their source ("90 Favor"), in the
  list and in the recipe's tooltip.
  - A **Favor** filter lists only them. With an alt picked and **Missing**, it shows what that alt
    could buy. How much Favor each alt holds is on the sheet's Skills tab.
  - The prices come from Wowhead's Merchant's Favor page, read on 2026-11-14.

### Changed

- **Forgetting a character also forgets its portrait captures**
  ([#344](https://github.com/Spotnick2/AltStable/pull/344)). AltStable Companion went on showing
  a portrait for a character you had forgotten. Captures of characters forgotten before this
  version are cleared at your next login.
- **LibAccountSync r6**, the library that syncs your accounts through Battle.net
  ([#342](https://github.com/Spotnick2/AltStable/pull/342)). When it is full, a sync from an
  account Battle.net names comes first: one from an account it can't name may be dropped,
  never received in part. Nothing changes in what syncs.

## v1.5.1 - 2026-11-14

A fix to the sheet's **Last Online** column. Measured on client 1.60.1.70938, the live build.
v1.5.1 syncs with everything v1.5.0 does. An older version still syncs, but its characters don't
show as Online on your other account.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.3** is the current version.

### Fixed

- **Last Online tells the truth**
  ([#337](https://github.com/Spotnick2/AltStable/pull/337),
  [#338](https://github.com/Spotnick2/AltStable/pull/338)). It used to show when a character's
  data last changed, so the character you were playing could read "9m ago" and one that had just
  logged off could read "15m ago".
  - The character you're playing always reads **Online**.
  - A character logged in on your other account reads **Online** too. While the sheet is open,
    AltStable asks your other account who it's playing (when the sheet opens, then every 20
    seconds). When that character leaves, it reads the last time it answered: at once after a
    `/reload`, within about a minute after a logout.
  - Logging out records the time, and the next sync carries it to your other account.
  - "Xm ago" keeps counting while the sheet stays open, and sorting by Last Online puts the
    characters online at the top.
  - The row tooltip and the Roster show the same thing.
  - Closing the sheet stops the asking. AltStable still answers your other account when its sheet
    is open, and says when you log out.

## v1.5.0 - 2026-11-13

Every alt's talents in the Roster, and each alt's Merchant's Favor on the sheet. Measured on client
1.60.1.70938, the live build. v1.5.0 syncs with everything v1.4.1 does. An older version ignores
the talents and the Favor it receives.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.3** is the current version.

### New

- **Every alt's talents, in the Roster**
  ([#334](https://github.com/Spotnick2/AltStable/pull/334)). A character's page in the Roster
  has a **Talents** section: its three trees with the points in each, and the other spec's split
  when it has two.
  - **View** opens that character's talents in the game's own talent frame, read-only, as they
    were when it was last played. Closing it brings you back to AltStable, on the same page.
  - Talents are read when you log in and whenever they change, and sync between your accounts.
  - A character shows them after its first login with this version.
- **Each alt's Merchant's Favor**
  ([#335](https://github.com/Spotnick2/AltStable/pull/335)). The Skills tab has a Merchant's
  Favor column after Riding, so you can see which alt can buy the Favor recipe another one needs.
  It updates as you earn or spend it, and syncs between your accounts. A character shows its Favor
  after its first login with this version.

## v1.4.1 - 2026-11-13

Measured on client 1.60.1.70938, the live build. The mail column and the Warband's mail now read
the mailbox the same way Glass Mail does, and the Professions recipes match the new build.
v1.4.1 syncs with everything v1.4.0 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.3** is the current version.

### Changed

- **Mail is read through LibMailbox**, a small library AltStable now shares with Glass Mail, so
  both count your mail the same way
  ([#329](https://github.com/Spotnick2/AltStable/pull/329),
  [#330](https://github.com/Spotnick2/AltStable/pull/330)). The mail column and the Warband's
  mail items show the same numbers as before.

### Fixed

- **A mailbox the game couldn't read in full no longer replaces the last full read.** When the
  game hides part of a mailbox, the mail column and the Warband keep what they showed.
- **Professions:** Enchant Gloves - Holy Power and Arcane Power are listed with the other glove
  enchants, and five Tailoring recipes show the cloth they take on client 1.60.1.70938 (one more
  each) ([#331](https://github.com/Spotnick2/AltStable/pull/331)).

## v1.4.0 - 2026-11-12

Group the sheet by ruleset, by faction or both, and a new Options window: six pages instead of
one long scroll. Measured on client 1.60.1.70888, the live build. v1.4.0 syncs with everything
v1.3.0 does. With settings sync on, the new faction grouping travels with the other sheet
settings; an older client ignores it.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.3** is the current version.

### New

- **Group the sheet by ruleset, by faction, or both**
  ([#317](https://github.com/Spotnick2/AltStable/pull/317),
  [#321](https://github.com/Spotnick2/AltStable/pull/321)). **Group** in Options (General) has
  four choices: None, Ruleset, Faction, and Ruleset & faction.
  - A ruleset group's header says Normal, PvP, RP, RP-PvP or Hardcore, and hovering it names its
    server.
  - Grouped by faction too, the faction comes first: "Alliance · PvP".
  - Without ruleset groups, a Ruleset column shows where each character is.
  - Your current grouping carries over.
- **A new Options window**
  ([#318](https://github.com/Spotnick2/AltStable/pull/318) to
  [#327](https://github.com/Spotnick2/AltStable/pull/327)). Six pages with buttons down the
  left: General, Appearance, Characters, Notifications, Accounts & sync, and Modules. Every
  setting is still there.
  - **Readable:** the pages sit on a solid surface, so the world behind the window no longer
    shows through.
  - **Short labels:** each with a line under it where it helps.
  - **Dependent settings:** a setting that only matters while another is on sits under it, and is
    greyed out while that one is off: the camera's orbit and salute, each profession's toasts, and
    settings sync under Battle.net sync. Its choice is kept.
  - **Following Glass UI:** the Appearance page shows the look in use and a button to open Glass
    UI, in place of AltStable's own look settings.
  - **Modules:** each tab shows whether it is on, off after a `/reload`, or not loaded.

### Fixed

- **The mailbox box in Options showed unticked while mail was being tracked**
  ([#319](https://github.com/Spotnick2/AltStable/pull/319)). Tracking was on all along; only the
  box was wrong. It is now **Track mailbox items** on the General page.

## v1.3.0 - 2026-11-12

Your mailboxes join the Warband: search finds an item waiting in another character's mail, and
item tooltips count it. Item tooltips over AltStable's windows are now solid. Measured on client
1.60.1.70888, the live build. v1.3.0 syncs with everything v1.2.0 does; mail shows only between
v1.3.0 clients, and an older one keeps working without it.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Get it from [AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.3** is the current version. It can take a character's portrait from the Forever
armory's own picture of it, which updates by itself a few hours after you play: your own capture
stays the portrait until the character changes, then the armory's picture takes over once it shows
the change.

### New

- **Mailbox items in the Warband**
  ([#313](https://github.com/Spotnick2/AltStable/pull/313)). What waits in each character's
  mailbox now shows in the Warband tab and its search, and item tooltips count it, e.g.
  `17=4[bag]+6[bank]+7[mail]`. A mailbox can only be read while it's open, so each character's
  mail is from its last visit, and the tooltip says when that is more than a week old, or when the
  mailbox held more than the 50 mails the game shows at a time. Mail you send or return to one of
  your own characters counts for it as soon as the game confirms it, until that character next
  opens its mailbox. The Professions tab's reagent counts leave mail out, since an item in the
  mail can't be crafted with until it's taken. **Include mailbox items in the Warband and item
  counts**, in Options, is on; untick it to leave mail out, and nothing about mail is read or
  synced.

### Fixed

- **Item tooltips over AltStable's windows are solid**
  ([#314](https://github.com/Spotnick2/AltStable/pull/314)). Over the Warband grid, the item icons
  showed through the tooltip's text. The tooltip's glass now has a near-opaque backing, as
  Glass UI gives any window that opens over other UI.

## v1.2.0 - 2026-11-11

Your gold and your items, in the game's own tooltips: hover the gold in your bags for every
character's gold, and item tooltips now show who holds how many without having to switch it on.
Measured on client 1.60.1.70888, the live build. Nothing in the sync changed: v1.2.0 syncs with
everything v1.1.0 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.2.3** is the current version. It can take a character's portrait from the Forever
armory's own picture of it, which updates by itself a few hours after you play: your own capture
stays the portrait until the character changes, then the armory's picture takes over once it shows
the change. v1.2.0 is ready for it: for a character whose portrait comes from the armory,
a gear change no longer asks for a new capture (from level 10, where the armory has the character).

### New

- **Every character's gold when you hover your gold**
  ([#307](https://github.com/Spotnick2/AltStable/pull/307)). Hover the gold in the game's bag
  window: the tooltip shows the total across your characters, then each character's gold, richest
  first. It's the same total as the sheet's footer: hidden characters are left out, and a
  character whose gold can't be read is shown as "?" with a note that the total leaves it out.
  Bagnon and Baganator replace that window and have their own gold tooltip.

### Changed

- **Item tooltips show who holds how many, on by default**
  ([#306](https://github.com/Spotnick2/AltStable/pull/306)). Hover an item anywhere (your bags,
  merchants, links) to see the total and each character's bags and bank. This used to be off
  until ticked in the Warband tab. It's now on, unless Bagnon, Baganator or Altoholic is
  installed, since they show their own counts. If you already ticked or unticked it, your choice
  stays. The checkbox is now in Options too.
- **The rested XP tooltip says what 150% means**
  ([#300](https://github.com/Spotnick2/AltStable/pull/300)). Rested XP is shown as a share of a
  level, and 150% (a level and a half) is the most a character can store. The tooltip now says so,
  and how long the character needs offline to fill it.

## v1.1.0 - 2026-11-10

AltStable now knows the new RP-PvP realms, and the description is rewritten around what it helps
you do, with new screenshots. Measured on client 1.60.1.70888, the live build. Nothing in the sync
changed: v1.1.0 syncs with everything v1.0.1 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.1.0** makes portraits sharp on a large screen: a portrait is now made as tall as
the Roster's Char page draws it on your screen. A portrait made before keeps its old size, so capture a
character again to get the sharp one. If you run an older Companion, **Help → Check for updates**
offers it.

### New

- **RP-PvP realms**
  ([#295](https://github.com/Spotnick2/AltStable/pull/295)). Forever added an RP-PvP ruleset, and
  AltStable read those realms as plain RP. They now have a ruleset of their own: an **RP-PvP**
  badge on the sheet and in the Roster's camp list, their own entry in the Warband tab's ruleset
  menu, and the Warband tab no longer mixes their items with the RP realms' when it shows the
  current ruleset.

### Changed

- **A new description**
  ([#291](https://github.com/Spotnick2/AltStable/pull/291),
  [#293](https://github.com/Spotnick2/AltStable/pull/293)). The README and the CurseForge page now
  start with what AltStable answers (which alt has my materials, who knows this recipe, who is
  saved to which raid), say what to visit on each character, and explain what changes for
  players coming from Altoholic. The Companion and its portraits come after, as the optional
  extra they are. New screenshots of the sheet, gear, reputations, the Warband tab, the Professions
  tab and the Roster.

## v1.0.1 - 2026-11-06

A hotfix for a Lua error on the live client. Measured on client 1.60.1.70790, the live build.
Nothing in the sync changed: v1.0.1 syncs with everything v1.0.0 does.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v1.0.0** is the same app as 0.1.1 with its 1.0 version number. If you run 0.1.1,
**Help → Check for updates** offers it, and nothing you have needs to change.

### Fixed

- **"attempt to index local 'text' (a secret string value ...)"**
  ([#288](https://github.com/Spotnick2/AltStable/pull/288)). The live client can hand addons a
  system chat message they aren't allowed to read, and AltStable tried to read it anyway, raising
  a Lua error at `Core.lua:1715`. AltStable now leaves such messages alone; they show in chat as
  the game sends them.

## v1.0.0 - 2026-11-04

AltStable 1.0, for the launch of WoW: Forever. The Professions tab counts reagents across all
your alts, every character's look is kept from the barber, the recipe list loses recipes Forever
doesn't have, and other addons can now read your alts from AltStable. Measured on client
1.60.1.70450, the last beta build; the live client is newer. The sync carries a few new fields
that older versions ignore, so v1.0.0 still syncs with v0.11.0 to v0.16.0.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v0.1.1** finds WoW Forever in its live folder, `_forever_`. If its Settings still name
the beta's `_classic_beta_`, press **Detect** again or **Browse** to `_forever_`.

### New

- **Reagents across your alts**
  ([#277](https://github.com/Spotnick2/AltStable/pull/277)). Hover a recipe in the Professions tab:
  - each reagent shows how many one craft needs and how many your alts hold in their bags and
    banks, in green when there are enough, with who holds them;
  - each alt who knows the recipe either **has the reagents**, or says what it is short of and
    which alt holds the most, e.g. "needs 1 Silverleaf (Birch has 5)";
  - a bank count older than a week is flagged, since a bank is only read when you visit it.

  The new **Craftable** filter lists the recipes one of your alts knows and has the reagents for
  somewhere in the stable (or the alt you picked, if you picked one). The counts come from the
  **Warband** plugin. With Warband off, a recipe still lists what it needs, and Craftable says it
  needs Warband. Hidden characters are left out of the counts.
- **Each character's look, from the barber**
  ([#265](https://github.com/Spotnick2/AltStable/pull/265)). Forever only shows a character's face,
  hair, skin colour and the rest while you sit in a barber's chair. AltStable now records them
  there, and again when you pay for a change. Right-click a character and choose **Appearance...**
  to see them, with the barber's numbers, names and colours. It stays greyed out until that
  character has visited a barber, and says so. The look syncs to your other accounts.

### Changed

- **Recipes Forever doesn't have are gone**
  ([#274](https://github.com/Spotnick2/AltStable/pull/274)). The recipe list carried 287 Season of
  Discovery recipes that are in the game files but can't be learned on Forever. They made the
  "known" counts look lower than they are, filled **Missing** and **Nobody** with recipes nobody
  can get, and put recipe lines on their items' tooltips. The game files mark them as Season of
  Discovery, and that is what removes them.
- The Professions tab needs a slightly wider window than before (700 instead of 600), so its fifth
  filter fits.

### Fixed

- **Data that was lost at login or on a sync**
  ([#280](https://github.com/Spotnick2/AltStable/pull/280), the audit in `docs/AUDIT.md`). An item
  the game had not loaded yet at login scanned as item level 0, and that 0 synced to your other
  accounts as if it were true; it now keeps the last reading until the game answers. An empty skill
  list at login wiped the professions; it now leaves them. A name or display id the game could not
  give overwrote the stored one. The Warband plugin deleted every character's bags and bank at login
  when the core database was missing or unreadable, so losing `AltStable.lua` took
  `AltStableWarband.lua` with it; it no longer does. And an account that had lost its own Warband
  data blanked the bank snapshots your other accounts still held for its characters until it next
  visited a bank; those are kept now.

### For addon authors

- **More of AltStable for other addons to read**
  ([#282](https://github.com/Spotnick2/AltStable/pull/282),
  [#283](https://github.com/Spotnick2/AltStable/pull/283)), in
  [docs/PUBLIC-API.md](https://github.com/Spotnick2/AltStable/blob/main/docs/PUBLIC-API.md):
  - where each character's record came from: scanned on this account, synced from one of your own
    accounts, or from someone else;
  - a channel for an addon's own data between your own WoW accounts, riding AltStable's sync;
  - each character's worn gear as item strings, with Forever's random suffixes (a bonus ID on
    Forever) and enchants, and a `"GearChanged"` callback.

  `AltStable.PUBLIC_API_FEATURES` says which of these the installed AltStable has.

## v0.16.0

Old characters can be forgotten in bulk, AltStable can wear Glass UI's look, and AltStable Companion
leaves beta with v0.1.0. Measured on client 1.60.1.70450. Nothing changes on the sync wire, so
v0.16.0 syncs with v0.11.0 to v0.15.0. Settings sync needs v0.14.0 or later on both accounts.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
**Companion v0.1.0 is out**, the first that is not a beta. A portrait that enhancing leaves
alone now says why on its row (hidden in an account, below level 4, or a record missing its
race, gender or class), and the Settings page scrolls, so its options can be reached in a small
window.

### New

- **Forget old characters from one list**
  ([#260](https://github.com/Spotnick2/AltStable/pull/260)). A deleted character, or the record a
  transfer leaves behind, used to stay in the sheet and in your gold total until you forgot it by
  name. Options now has an **Old characters** section that lists every character nobody has played
  in a number of days (90 to start; change it in the box). The character you are on is never
  listed.
  - Every row starts ticked. Untick the ones to keep, then press **Forget**. AltStable asks once,
    naming the characters and the gold that leaves your totals.
  - The list shows eight characters at a time; **Next** shows the rest. Only the characters on
    screen are forgotten.
  - With settings sync on, they are forgotten on your other accounts too, and the question says so.
  - Nothing is ever forgotten on its own. A character you log into again comes back, as with
    `/alts forget`.
  - `/alts stale` [days] lists the same characters in chat, without forgetting any.
- **AltStable follows Glass UI**
  ([#262](https://github.com/Spotnick2/AltStable/pull/262)). With Glass UI installed, AltStable
  wears the Glass suite's look: its Pearl glass, its tint and its accent, and it is listed on Glass
  UI's page beside the Glass addons. Untick **Use Glass UI appearance** there for AltStable to get
  your own skin back; AltStable keeps it saved meanwhile. While it follows, the appearance rows in
  AltStable's Options show what Glass UI set, and `/alts skin` points to Glass UI. A change made in
  Glass UI shows in AltStable after a `/reload`. Without Glass UI, nothing changes.

## v0.15.0

A fourth skin, Reflective, and AltStable on Wago Addons. Measured on client 1.60.1.70450. Nothing
changes on the sync wire, so v0.15.0 syncs with v0.11.0 to v0.14.0. Settings sync needs v0.14.0 or
later on both accounts.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
There is no new version since v0.10.0.

### New

- **A Reflective skin** ([#249](https://github.com/Spotnick2/AltStable/pull/249)), beside Clear
  and Smoked: a smoked shell lit from above, with a highlighted rim and title bar, and near-solid
  panes behind the text. It is the most readable of the skins over bright scenery, at the cost of
  most of the see-through glass. Pick it in Options > Skin, or with `/alts skin reflective`, and
  reload. Clear stays the default.
- **AltStable is on Wago Addons** too. Each release now goes to CurseForge, Wago Addons and
  [GitHub](https://github.com/Spotnick2/AltStable/releases), and the GitHub release carries what
  WowUp needs to install it from there.

### Changed

- **An install updated straight from v0.10.0 or older pairs its accounts again**
  ([#236](https://github.com/Spotnick2/AltStable/pull/236)). Its old Battle.net pairing is no
  longer brought over; the accounts find each other again once both are online. From v0.11.0 on,
  nothing changes.

## v0.14.0

A cleaner glass, settings that follow you between your accounts if you want them to, and a sheet
that can drop its realm groups. Measured on client 1.60.1.70374. Characters sync as before, so
v0.14.0 syncs with v0.11.0, v0.12.0 and v0.13.0. Settings sync needs v0.14.0 on both accounts.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
There is no new version since v0.10.0.

### New

- **Clean glass** ([#230](https://github.com/Spotnick2/AltStable/issues/230)), now the default:
  thin rims, no grain, softer shading and a lighter shadow. Clear and Smoked glass keep their own
  colour and opacity. To go back to the glass you had, set **Look** to **Classic** in Options and
  reload.
- **Settings sync between your own accounts**
  ([#229](https://github.com/Spotnick2/AltStable/pull/229)). Off by default: tick **Sync
  settings and forgotten characters with your other accounts** in Options, on each account.
  - It carries the appearance (skin, glass, look, accent, scale), toasts and mail alerts, the
    sheet options, and your hidden and favourite characters.
  - These go as four groups: appearance, alerts, sheet options, and hidden and favourite
    characters. The group changed last replaces that whole group on your other accounts, so
    changing only the accent on one account brings its skin along too.
  - A character you forget on one account is forgotten on the others too, and bringing it back
    works the same way.
  - A changed skin or look still waits for a reload. Chat says so when one arrives.
  - It never touches the sync settings themselves, the window's position, the camera or
    portraits.
- **The sheet without realm groups**
  ([#228](https://github.com/Spotnick2/AltStable/pull/228)). Untick **Group characters by realm**
  in Options to see one list sorted as a whole. A **Ruleset** column (PvE, PvP, RP, HC) after
  Race then shows where each character is.

### Fixed

- **A forgotten character that is still played comes back**
  ([#226](https://github.com/Spotnick2/AltStable/pull/226)). Forgetting a character on one account
  used to refuse it there for good, even while you kept playing it on another account, so it
  never synced again, portrait included. Now, if it has been played since you forgot it, it comes
  back with its next sync, and chat says so. A deleted character stays forgotten.

## v0.13.0

Forever's launch raids in the Raids tab, a key binding, and glass in your class colour. Measured
on client 1.60.1.70338. Nothing changes on the sync wire, so v0.13.0 syncs with v0.11.0 and
v0.12.0.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
There is no new version since v0.10.0.

### New

- **Forever's launch raids in the Raids tab**
  ([#17](https://github.com/Spotnick2/AltStable/issues/17)): Barrow Deeps, Hyjal Summit and
  Onyxia's Lair, each with its own art.
  - The raids show even before any of your characters is level 60.
  - Hover a raid's name to see its bosses.
  - Once a character is saved to a raid, hover their cell to see each boss as **Killed** or
    **Not killed**. AltStable learns the names from the lockout itself. If it cannot be sure, it
    shows the progress ("3/8") alone rather than guess.
  - The Vanilla raids are not in at launch. Their rows come back on their own once a character
    is saved to one.
- **A key binding**: **Key Bindings > AltStable > Open or close AltStable**.
- **Glass in your class colour**: in Options, set **Glass** to **Class colour**. The main window's
  glass takes a darkened shade of the class colour of the character you are on. It applies after a
  reload, and only on the glass skins.

## v0.12.0

Opt-in automatic portraits, and enchants in words on the Roster. Own-account sync now runs only
through LibAccountSync. Measured on client 1.60.1.70334.

**v0.10.0 and older no longer sync with your other Battle.net accounts.** Update every account
to v0.11.0 or later; v0.11.0 and v0.12.0 sync with each other. Whisper sync with whitelisted
characters is unchanged.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show, and a capture is only two screenshots. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
There is no new version since v0.10.0. Every place that takes a portrait now says that it needs the
Companion.

### New

- **A new portrait when your look changes, if you want one**
  ([#124](https://github.com/Spotnick2/AltStable/issues/124)). Off by default: turn on
  **Offer a new portrait when your look changes** in Options, or type `/alts portrait auto on`.
  - When you change a visible piece of gear, a toast appears above the chat:
    "New portrait in 5 minutes". Click it to take the portrait now, or the X to skip that look.
  - After a few seconds it shrinks to one line. The camera button to its left hides it and brings
    it back.
  - When the countdown ends, it waits for a quiet moment before taking the portrait: two seconds
    standing still, out of combat, not typing.
  - Alt+drag the camera button to move the toast. Alt+right-click puts it back.
  - It never offers while you are dead, and it never asks you to reload afterwards.
- **Enchants in words on the Roster**
  ([#94](https://github.com/Spotnick2/AltStable/issues/94)). A character's audit lists each
  enchanted slot with its enchant, such as "Stamina +2". To also see the enchant beside each
  gear slot, turn on **Show enchants beside the gear slots on a Roster character** in Options.
  Enchants sync with your other accounts. Each character shows its enchants once you have logged
  it in on v0.12.0.

### Removed

- **The old Battle.net sync channel**
  ([#206](https://github.com/Spotnick2/AltStable/issues/206)). Since v0.11.0, your accounts sync
  through LibAccountSync, and the old channel only stayed for accounts on v0.10.0 and older.

## v0.11.0

Your own accounts sync through a shared library, the showcase no longer breaks **Quit**, and
AltStable's questions are its own windows. Measured on client 1.60.1.70245. The old sync wire
still runs, so v0.11.0 syncs with v0.10.0, v0.9.0 and v0.8.x.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
There is no new version since v0.10.0: the newest one still finds your game by itself.

### Fixed

- **Quit works after AltStable asks you something**
  ([#199](https://github.com/Spotnick2/AltStable/issues/199)). Copying the
  `/alts status` line, forgetting a character, or a sync request could leave the game unable to
  quit ("AddOn 'AltStable' tried to call the protected function"). Those questions are now
  AltStable's own windows, not the game's shared dialogs.
  - They show above the sheet and the showcase. Escape closes the question, not the sheet.
  - Two at once sit one under the other, never on top.
  - They stay out of `/alts portrait` captures.

### Changed

- **The camera showcase lets the game talk to you**
  ([#199](https://github.com/Spotnick2/AltStable/issues/199)). A party invite, a ready check or
  a loot roll now brings the game's interface back, while the sheet and the camera stay. The
  interface stays up until you close the sheet. Combat, logging out or a loading screen close the
  sheet as well as ending the showcase.
- **Your own other accounts sync through LibAccountSync**
  ([#198](https://github.com/Spotnick2/AltStable/issues/198)), the library AltStable's Battle.net
  sync became. Nothing to set up: two accounts that already synced over Battle.net pick it up by
  themselves, and `/alts bnet` shows which accounts are on it. An account still on an older
  AltStable keeps syncing the old way.

### Under the hood

- AltStable now embeds three shared libraries: **LibGlass** (the glass look), **LibShowcase** (the
  camera showcase) and **LibAccountSync** (your own-account sync). Other addons may carry newer
  copies of them; the newest one installed is the one that runs.

## v0.10.0-beta

The plugin tabs open at their own size, and the window keeps up with your screen. Measured on
client 1.60.1.70205. Nothing changes on the sync wire or in saved data, so v0.10.0 syncs with
v0.8.x and v0.9.0.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
Its newest version finds the game you play AltStable in by itself. It also says how many enhanced
pictures it will make before it sends anything, and saves its diagnostics file to your Downloads
folder.

### Changed

- **Roster, Warband and Professions open at their own size**
  ([#150](https://github.com/Spotnick2/AltStable/issues/150)), whichever tab you came from. They
  used to keep whatever size the previous tab left. Each now glides to its own size, as the
  sheet's tabs already did. A collapsed sidebar still makes the window narrower by its width;
  the tab's own area is the same.
  - Warband's **Single** and **Combined** views each have their own width; switching between
    them resizes the window.
  - Professions now has a minimum size, so its toolbar and recipe list always have room.
  - On a smaller screen or at a larger scale, the window still fits the screen as before.
- **The window follows a change of WoW's UI scale or resolution**, and lays the open tab out
  again for its new size. Before, it kept the size it had until you switched tabs.

## v0.9.0-beta

Getting started without help: the Roster names the app that makes its portraits, `/alts status`
gives a bug report what it needs, and professions are right on every client. Measured on client
1.60.1.70205. Nothing changes on the sync wire or in saved data, so v0.9.0 syncs with v0.8.x.

**Updating while the game is running?** Type `/reload` (or restart) afterwards. Until then a
window can show bright green where the glass should be: the old code is still asking for
textures the update moved.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).
Its newest version adds **Help → Save diagnostics…**, one text file to attach to a bug report.

### New

- **The Roster names AltStable Companion, and links to it**
  ([#176](https://github.com/Spotnick2/AltStable/issues/176)). The hint used to say "the
  converter on the project page". Click it now for the download link, ready to copy. After
  your first capture, it also reminds you that the very first portrait needs the game
  restarted once, because WoW only finds the Companion's new folder at startup.
- **`/alts status`** ([#175](https://github.com/Spotnick2/AltStable/issues/175)): your
  version, client build and language, how many characters and portraits you have, and whether
  the Companion's folder is loaded. It shows one line ready to copy into a bug report, with no
  character names in it.
- **`/alts help`** lists the commands. A word `/alts` doesn't know now says so, instead of
  quietly opening the window and asking every other account for a sync.

### Fixed

- **A character's second profession was lost**
  ([#177](https://github.com/Spotnick2/AltStable/issues/177)). Forever lists every profession
  twice, so both profession slots held the first one, and the spreadsheet export dropped the
  second. Professions are now read by their ID, so they are also right on French, German and
  other non-English clients, where none were found before. The export reads each profession
  on its own, so a character saved by an older version exports correctly straight away.
- **The Roster grid said portraits were missing when they weren't**
  ([#178](https://github.com/Spotnick2/AltStable/issues/178)). It only counted the cards it
  could draw. It now counts everyone, and says "+N more not shown" when the window, or the
  grid's limit of 24, leaves characters out.

### Under the hood

- **The glass look now comes from LibGlass**, a small library shared by the Glass addons and
  included in the download ([#184](https://github.com/Spotnick2/AltStable/issues/184)). Nothing
  changes on screen.

## v0.8.0-beta

Camps in the Roster, like retail's warband camps. Measured on client 1.60.1.70205.

The camps travel with your sync to your own other account. They ride at the end of a sync, where
an older AltStable reads past them, so v0.7.x and v0.8.0 still sync characters with each other.
Both accounts need v0.8.0 to share camps.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).

### New

- **Camps in the Roster** ([#152](https://github.com/Spotnick2/AltStable/issues/152)), like
  retail's warband camps: the scene now shows a **camp**, a named group of up to four characters
  in the order they stand, each with its own backdrop.
  - Your first camp is made for you the first time you open the scene, from your highest-level
    characters (those with a portrait first).
  - Switch camps with the new **< camp name >** arrows at the top of the scene; the backdrop
    arrows now change the shown camp's backdrop.
  - **Click the backdrop's name** for the backdrop picker, like retail's Campsites: every
    backdrop as a thumbnail, six to a page. Pick one and **Apply** it to the camp you're looking
    at, or tick **Apply for all camps**.
  - **The camp list**, beside the scene like retail's: a search box, **+** for a new camp, each
    camp with its four seats, then everyone in no camp. **Drag** a character onto a seat or a
    camp's name to put it there, onto someone in another camp to swap them, or anywhere else in
    the list to take it out; drag the characters in no camp up and down to order them, and a
    camp's name onto another to reorder the camps. Click a camp's
    name to show it, **right-click** it to rename or delete it. The **CAMPS** toggle along the
    bottom tucks the list away.
  - Right-click a character: **Add to** a camp, **Move to** another, **Add to a new camp**, or
    **Remove from** its camp.
  - **Favourites no longer pick who stands at the fire**; they still sort the grid first.
  - **Camps sync between your own accounts** ([#171](https://github.com/Spotnick2/AltStable/issues/171)):
    the camps and the order of the characters in no camp go with every sync to your other
    account found through Battle.net, and the newer one wins. A friend's sync never changes
    your camps. Which camp you're looking at, and whether the list is tucked away, stay per
    account.

## v0.7.1-beta

A one-fix release on top of v0.7.0-beta. Measured on client 1.60.1.70205. Nothing changes on the
sync wire or in saved data.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).

### Fixed

- **The developer message at login could come back after the next client update.** v0.7.0-beta
  meant to show it only on development copies, but the release counted itself as one. It now
  recognises a release correctly.

## v0.7.0-beta

Sorting that makes sense, a window that moves smoothly, and a bigger, tidier sheet. Measured on
client 1.60.1.70205. Nothing changes on the sync wire. The new settings below are this account's
own and are not synced.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).

### New

- **Sorting, reworked** ([#160](https://github.com/Spotnick2/AltStable/issues/160)):
  - **Each tab keeps its own sort.** Sort Summary by Gold, switch to Gear, and Gear has its own;
    come back and Summary is still by Gold.
  - **Remembered across logouts**, with a new option, **Options > "Remember each tab's sort
    order"** (on by default). Turned off, each tab keeps its sort until you log out.
  - **The first click goes the natural way:** names, guilds, classes and races A to Z; numbers
    highest first; Last Online most recent first. Click again to reverse.
  - **Characters with no value sort last**, whichever way you sort: unreadable gold, a faction
    they haven't met, no guild.
  - **Gear slot columns no longer sort.**
- **Clearer column headers:**
  - The column you sort by has a soft accent fill, an accent underline and an **arrow** for the
    direction, on every kind of header, icons included.
  - Hovering a header shows a plain grey highlight, so it never looks sorted.
  - Each header's tooltip says the current order and what the next click does.
  - The Class and Race headers have their own icons instead of the letters C and R, and every
    header icon is the same size.
- **Switching tabs animates** ([#159](https://github.com/Spotnick2/AltStable/issues/159)): the
  window glides to the new tab's size instead of jumping. Tabs that keep the size don't move.
  Turning off the open animation in Options turns this off too.
- **The Roster's menu icon is the AltStable logo.**
- **Portrait angle is a setting** ([#149](https://github.com/Spotnick2/AltStable/issues/149)):
  Options > Presentation > **Portrait angle**, -45 to 45 degrees (the same value
  `/alts portrait facing` sets). The default is now **straight on** (it was 20 degrees). An
  account that already has captures keeps 20, so new captures match the old ones; set 0 there
  to switch.
- **Collapse the menu to icons** ([#150](https://github.com/Spotnick2/AltStable/issues/150)):
  the **»** at the bottom of the left menu shrinks it to its icons (hover one for its name) and
  gives the room to the tab; **«** brings the labels back. Remembered per account.
- **Maximize** ([#150](https://github.com/Spotnick2/AltStable/issues/150)): the new button
  beside close fills the screen, and stays maximized as you switch tabs; click it again to go
  back to the size and place the window had.
- Collapsing and maximizing **animate**: the menu slides and the window grows or shrinks into
  place, in a fifth of a second. Turning off the open animation in Options turns these off too.
- **The grid fills a wider window**: when the window has more room than the columns need
  (maximized, or a collapsed menu), the spare width is shared out across the columns instead of
  leaving empty space beside the table.
- **Options reads better** ([#151](https://github.com/Spotnick2/AltStable/issues/151)): the
  sync peer, request and hidden-character lists take only the room they use (an empty one says
  so in a line), so there are no more large blank gaps; and the note about class colours now
  sits under the **Accent** row it explains instead of at the bottom of the page.

### Fixed

- **No more developer message at login.** After a client update, AltStable told every player to
  "re-run /apidump" and edit its source. That note is for whoever tests the addon, and now only
  shows on a development copy.
- **`/alts config` and right-clicking the minimap button** opened Options half way and raised an
  error. They open it properly now.
- **Sorting by Name** never showed which column was sorted.
- **Rested XP** sorted by the stored value rather than the one shown in the cell.
- **Race** sorted by the game's internal names, so Undead ("Scourge") landed between Orc and
  Tauren. Class and Race now sort by the names their tooltips show.


## v0.6.0-beta

The Warband tab becomes a warband bank, laid out like retail's. Measured on client 1.60.1.70170.
Nothing changes on the sync wire, and no saved data changes shape: the new settings are this
account's own.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).

### New

- **The Warband tab is a warband bank** ([#153](https://github.com/Spotnick2/AltStable/issues/153)),
  laid out like retail's, read-only:
  - **Your own tabs** sort items by category (Equipment, Consumables, Trade Goods, Reagents,
    Recipes, Miscellaneous). Add one with **+**; right-click a tab, or the gear by its title, to
    rename it, pick its icon and choose what it shows. An item in no tab appears under **Other**.
  - **Single** shows one tab, **Combined** three side by side.
  - **Personal Bank** shows the character you're on; **Warband** shows every character, filtered
    by **ruleset** (your current one by default, or All, Normal, PvP, RP, Hardcore). Hidden
    characters are left out, as from the sheet's totals.
  - Tabs are settings on this account; nothing about them is synced, and no item moves.
  - The window grows to fit the tab when you open it, whichever tab you came from.

## v0.5.0-beta

Hunter pets and warlock demons in the Roster's campfire scene. Measured on client 1.60.1.70170.
The sync wire is unchanged; the pet travels as three new fields that a v0.4.x peer stores and passes
on without reading.

### AltStable Companion

The Roster's character portraits come from **AltStable Companion**, a free Windows app that turns
your `/alts portrait` captures into the transparent cutouts the scene draws (and can enhance them).
Without it, the scene has no one to show. Get it from
[AltStable Companion releases](https://github.com/Spotnick2/AltStableCompanion/releases).

### New

- **Pets in the Roster scene** ([#75](https://github.com/Spotnick2/AltStable/issues/75)): a hunter's
  beast or a warlock's demon stands with its owner, as on the retail warband screen. Off by
  default: **Options > Presentation > "Show hunter pets and warlock demons in the Roster scene"**.
  - Drawn live from the pet's saved look, so it needs no portrait capture, and it keeps its idle
    animation (its particle effects, like an imp's fel fire, are left out).
  - A character's pet is the **last one they had out**; summon a different one and the scene
    follows. An alt's pet arrives with sync like the rest of its record.
  - Pets keep their true size against their owners: a cat comes to a night elf's hip, a voidwalker
    towers over a gnome.
  - With pets shown, **four** stand at the fire instead of five, to leave them room. Pets beside the
    fire turn toward it; the outermost stand at the scene's edges, a little further back.
  - New saved fields, flat and synced: `pet_display`, `pet_npc`, `pet_name`.

### Under the hood

- Measured on client **1.60.1.70170**: the login warning about a different build is gone on it.
  The API changes in this build touch nothing AltStable uses.

## v0.4.0-beta

Your accounts sync through Battle.net, sync asks before it shares, a Professions
tab, and portrait capture in the addon. Measured on client 1.60.1.70124. The
sync wire is unchanged, so a peer on v0.3.x still syncs by whisper; syncing
through Battle.net needs both accounts on v0.4.0. New saved data is listed below;
nothing existing changed shape.

- **Your other accounts sync by themselves - any ruleset, any faction.** Two of
  your WoW accounts on the same Battle.net account now find each other through
  Battle.net and sync with no whitelist and nothing to type, including a Horde
  account with an Alliance one and across rulesets, which whispers cannot do.
  "Found your other account: ..." says when it happens; Options has an off
  switch. Once two accounts have met, they keep finding each other even when
  Battle.net is slow to show who is playing on either. Battle.net friends are never included
  ([#58](https://github.com/Spotnick2/AltStable/issues/58)).
- **Sync is sturdier when pieces arrive out of order.** A finishing message that
  overtakes the data no longer loses the sync, a stream completes the moment its
  last piece arrives, and a character seen with and without its realm is one
  peer.
- **Sync no longer loses pieces to the server's message throttle.** The bundled
  ChatThrottleLib is updated from v24 to v32: on this client the server can
  refuse an addon message it considers too fast, and v24 treated the refused
  piece as sent - the other side then reported chunks missing and asked again.
  v32 waits and retries.

- **`/alts sync` to someone unreachable no longer floods the chat.** A
  character offline, or online on the other faction (addon messages do not
  cross factions), used to produce one "No player named..." line per piece of
  the database. Now AltStable asks first, sends nothing more if they cannot be
  reached, and says so once - "X is Alliance and you are Horde" when it knows.
  The server's echo of AltStable's own messages is hidden, including the one a
  login request to an offline peer used to leave.
- **Sync asks before it shares, and before it takes.** Someone you have not
  allowed who asks for your characters gets a prompt on your side - Allow, Not
  now, Never; Escape is Not now - and Options has a *Requests and answers* list
  to change any answer later. Characters sent to you are taken only from people
  you allowed, or asked yourself in the last ten minutes; anything else is
  dropped with one line. `/alts sync <name>` counts as your consent for that
  exchange and refuses anyone set to never. An answer is by name: it covers
  the character whatever realm suffix they arrive with, on every ruleset you
  play ([#61](https://github.com/Spotnick2/AltStable/issues/61)).
- **The Roster can show an enhanced portrait.** When the companion app has
  made one (optional, its own feature), the scene, grid and detail views draw
  it in place of the plain capture; anything malformed falls back to the plain
  portrait. The contract for it is in `docs/PORTRAIT-CONTRACT.md`
  ([AltStableCompanion#17](https://github.com/Spotnick2/AltStableCompanion/issues/17)).
- **The capture button tells you when a portrait is due.** It glows when the
  character you are playing has no portrait yet, or when the gear a portrait
  shows changed since the last capture - not rings, trinkets, the neck or the
  ranged slot, but showing or hiding the helm or cloak does count; its
  tooltip says which. A capture waiting for the converter does not glow. Never
  in combat; `/alts portrait glow off` turns it off. Other addons can ask too:
  `AltStable.GetPortraitStatus()` and a `PortraitStatusChanged` callback
  ([#128](https://github.com/Spotnick2/AltStable/issues/128)).
- **A Professions tab: which alt knows which recipe.** Open a profession's
  window on each alt once, and the tab shows every recipe of that profession
  with who knows it, the skill it needs, and where it comes from (trainer, drop,
  vendor, quest). Filters for known, missing and nobody, a "not from a trainer"
  shopping list, and a search that spans every profession. Click an alt's card
  to see the list through their eyes: their difficulty colours, what they are
  missing. Alts from your other account arrive with sync. It only claims what it
  has seen: an alt whose window was never opened says "not scanned", and
  "nobody knows" becomes "nobody recorded" until every owner has been scanned.
  "Meets the skill requirement" is exactly that - specialisations and
  reputation are not checked. Craft cooldowns now show in the grid's profession
  tooltips. The recipe list comes from Wowhead's Forever database
  ([#14](https://github.com/Spotnick2/AltStable/issues/14)).
- **Recipes on item tooltips.** Hover a recipe item (at a vendor, in the
  auction house, in your bags) to see which alts already know it, which meet the
  skill for it, whose skill is still too low and by how much, and whom it cannot
  speak for yet. Crafted items say who can make them. Switch it off in the
  Professions tab. An item is only linked to a recipe when its name matches
  exactly one recipe of that profession; the few that do not get no line rather
  than a guess ([#14](https://github.com/Spotnick2/AltStable/issues/14)).
- **New saved data: `AltStableProfessionsDB`,** created by the new plugin.
  Nothing existing changed shape.
- **Other addons can read your characters.** A small read-only API -
  `AltStable.GetCharacters()`, `AltStable.GetTotals()`, `AltStable.ToggleSheet()`
  and a `CharactersChanged` callback - so an info bar can show your total gold
  and alts without keeping its own copy of them. First user: GlassPanel. The
  sheet's footer now computes its totals through the same function, so the two
  always agree. Documented in `docs/PUBLIC-API.md`
  ([#123](https://github.com/Spotnick2/AltStable/issues/123)).
- **Portrait capture ships with the addon.** `/alts portrait`, or the camera
  button in the sheet's title bar, takes the two-shot capture the Roster's
  lineup is made from; it used to live in a development tool the download never
  had. It refuses in combat, in a dungeon, while dead or moving, and gives up
  cleanly if you enter combat, die or bring your interface back mid-capture.
  Each of the two shots makes the camera's shutter sound. Afterwards it offers a reload,
  because the record of whose screenshots these are is only saved on a reload
  or logout. `/alts portrait preview` shows the framing first, and
  `/alts portrait facing <degrees>` turns the character. Turning captures into
  portraits happens outside the game, with the free
  [AltStable Companion](https://github.com/Spotnick2/AltStableCompanion/releases)
  app for Windows
  ([#89](https://github.com/Spotnick2/AltStable/issues/89)).
- **New saved data: `AltStablePortraits`.** It holds the capture records and is
  only created the first time you capture. Nothing existing changed shape.
- **A portrait belongs to the character, not the name.** Two characters sharing
  a name no longer show each other's portrait
  ([#89](https://github.com/Spotnick2/AltStable/issues/89)).
- **`/alts update-reference` is gone.** It took one plain screenshot for a
  pipeline that no longer exists, and nothing read it; it now points you at
  `/alts portrait`.
- **The Roster's scene says so when nobody has a portrait.** It used to show an
  empty campfire captioned "showing 0 of 12 - highest level first; favourite the
  ones you want here", which no amount of favouriting could fix. It now says
  there are none yet and how to capture one; the grid still shows characters
  without one as cards ([#89](https://github.com/Spotnick2/AltStable/issues/89)).

## v0.3.1-beta

One tab's colours, and nothing else. Same client build, same data on disk, same
sync — a peer on any v0.2.x or v0.3.x stays compatible.

- **The Raids tab matches the rest under glass.** Its rows, group headers and
  column header were charcoal values chosen before the material existed, so the
  one tab with its own grid was the one that still looked like the old theme.
  They come from the skin now and move with it
  ([#97](https://github.com/Spotnick2/AltStable/issues/97)).

## v0.3.0-beta

Still measured against client build **1.60.1.70009**. Nothing changed on disk
and nothing changed in sync, so a peer on v0.2.x stays compatible with this one.

Mostly about what the window feels like to use: the glass look is now a setting
you can find, it stops at the edge of what is ours, and the world behind the
window stops answering your cursor.

- **The skin is in Options now.** Flat, Clear glass and Smoked glass as a row of
  buttons, with the panel saying when a choice needs a reload and offering one —
  the material is built when the window is, so a choice takes effect on the next
  load. `/alts skin` still works
  ([#108](https://github.com/Spotnick2/AltStable/issues/108)).
- **"Theme" is called "Accent"**, because that is what it is: one highlight
  colour, Gold or your class colour. It never changed a background, a row or a
  border. Your setting is unchanged — only the name is
  ([#108](https://github.com/Spotnick2/AltStable/issues/108)).
- **Our own tooltips wear the glass**, and only ours: the game's tooltips and
  every other addon's are left exactly as they were
  ([#97](https://github.com/Spotnick2/AltStable/issues/97)).
- **The world stops reacting to your cursor through the window.** Moving the
  mouse across the sheet used to keep firing unit tooltips for whatever happened
  to be standing behind it, which in a city is constant. The window takes the
  mouse now, so the world responds where the window is not — and nowhere it is
  ([#74](https://github.com/Spotnick2/AltStable/issues/74)).

## v0.2.1-beta

A text fix, and only a text fix — no behaviour changed. Everything in
v0.2.0-beta below applies.

- **The Roster stopped telling you to type a command you do not have.** Its grid
  hint named `/asrender`, which is registered in a development tool that is not
  part of this download, so on a packaged install the client answered it with
  "Type /help for a list of available commands". The hint now names that command
  only when the tool is installed, and otherwise says where portraits actually
  come from ([#15](https://github.com/Spotnick2/AltStable/issues/15)).
- The v0.2.0-beta notes below described portrait capture as something the addon
  does. It is a separate workflow in the project's repository, and they now say
  so.

## v0.2.0-beta

Measured against client build **1.60.1.70009**, which is also the build that
fixed SavedVariables — see below. A peer on v0.1.0-beta can still sync with this
one, with one exception noted under Sync.

### The Roster — a new tab

- **Your characters as characters, not rows.** The Roster shows each alt as a
  card — class colour, name, level — and as a **portrait** for anyone who has
  one. **Portraits are not something this download can make.** They come from a
  capture tool in the project's repository that takes two shots in game and
  mattes them outside it, and that tool is not packaged here. Installed from
  CurseForge, the card is what you get, and the Roster says so rather than
  naming a command you do not have
  ([#15](https://github.com/Spotnick2/AltStable/issues/15)).
- **Scene mode** stands them together around a campfire, on fourteen backdrops.
  The grid stays the default and both views share one selection, so switching
  never loses your place ([#15](https://github.com/Spotnick2/AltStable/issues/15)).
- **Click a character** for a paper doll: every equipped item, the stats the
  client actually reports for it, and an **enchant audit** that names the slots
  missing an enchant. Back returns you to whichever view you came from
  ([#91](https://github.com/Spotnick2/AltStable/issues/91)).
- **Favourites** pin characters to the top of the sheet, and choose who stands in
  the scene ([#66](https://github.com/Spotnick2/AltStable/issues/66)).

### A new look, and two of them

- **Liquid glass.** The window, the sidebar, the menus and the toasts are a
  translucent material with rounded corners and a lit rim, in **Clear** or
  **Smoked**. Choose one with `/alts skin clear`, `/alts skin smoked` or
  `/alts skin flat`, then `/reload` — the material is built when the window is,
  so it changes on the next load rather than under your feet. **Flat** is still
  there and is unchanged, so this is a preference and not a migration. There is
  no Options control for it yet
  ([#97](https://github.com/Spotnick2/AltStable/issues/97)).
- There is no blur available to an addon, so the world behind the window shows
  through sharp. The **table itself stays opaque** for that reason — glass is for
  the frame, the table is somewhere to read.
- **The window fits your screen now.** It clamps to the display and re-fits when
  you change the UI scale, instead of growing past the bottom edge
  ([#99](https://github.com/Spotnick2/AltStable/issues/99)).

### Living with a lot of alts

- **One right-click menu** on a character, in the sheet and in the Roster:
  favourite, hide, unhide, forget. Hovering a name marks the row, and the mark
  stays put while the menu is open, so there is no doubt which character you are
  about to act on ([#69](https://github.com/Spotnick2/AltStable/issues/69)).
- **Hide a character from the sheet.** It leaves the grid and the footer totals,
  which then say how many were left out. The record keeps syncing — nothing is
  deleted. Restore it under Options → Hidden characters
  ([#21](https://github.com/Spotnick2/AltStable/issues/21)).
- **Forget a character that no longer exists.** Deleting the record was never the
  hard part: a peer still holding it re-sends it within seconds. Forgetting now
  leaves a tombstone, so a deleted character stays gone across sync
  ([#65](https://github.com/Spotnick2/AltStable/issues/65)).
- **Faction is captured at scan time** rather than derived from the race, because
  Forever's two Skyborne races report one race key — so every Skyborne was
  exported as Alliance, silently
  ([#22](https://github.com/Spotnick2/AltStable/issues/22)).

### Sync

- **The request handler answered anyone.** The addon channel prefix ships on
  CurseForge, so a crafted message could ask this addon for every record it held
  — names, realms, guilds, levels, item levels, gold, mail, lockouts,
  reputations — and on a default install it was not limited to one account. The
  handler now requires authorization before it answers. **This is the reason to
  take this build** ([#61](https://github.com/Spotnick2/AltStable/issues/61)).
- **Surnames are back.** Client 1.60.1.70009 moved the surname into `UnitName`'s
  second return, so characters scanned on it were stored under their first name
  alone, and a persisted record then rejected its own updates ("name changed:
  Alder Ashwood -> Alder"). Names are read whole again, and a record missing its
  surname gains one back on the next sync. **Both sides need this build** — a
  peer still on v0.1.0-beta applies the old strict rule and will reject the
  repaired name ([#56](https://github.com/Spotnick2/AltStable/issues/56)).

### Fixes

- **Data survives a restart.** The beta client used to write SavedVariables and
  never read them back; build 1.60.1.70009 fixed that, so characters, settings,
  the sync whitelist and the hidden-character list are all still there next
  launch. Nothing in the addon changed — it had been writing them correctly all
  along ([#23](https://github.com/Spotnick2/AltStable/issues/23)).
- **The account number saves when you click away** from the box, not only when
  you press Enter. It was never persisted, which read as "it doesn't persist"
  ([#64](https://github.com/Spotnick2/AltStable/issues/64)).
- **A corpse run is not a gear change.** Auto-capture stopped announcing three
  portraits in as many minutes on a character that had picked nothing up, and
  Skip is a button rather than a command you have five seconds to find
  ([#86](https://github.com/Spotnick2/AltStable/issues/86)).
- **One line of chat per pull, gone.** The quiet-after-combat wait announced its
  own cancellation on every single mob
  ([#81](https://github.com/Spotnick2/AltStable/issues/81)).
- **The hide confirmation opened behind the sheet**
  ([#68](https://github.com/Spotnick2/AltStable/issues/68)), and the capture
  blackout could not see the window it was standing in front of
  ([#87](https://github.com/Spotnick2/AltStable/issues/87)).
- **Realm group headers** said "(Account: Default)" for everyone. That value never
  existed — it was the fallback for a field nothing ever set. They name the
  accounts their characters actually came from now, and say nothing at all when
  there is only one.
- **Bank storage measured, not estimated**: 52 bytes, against a 30 KB guess
  ([#44](https://github.com/Spotnick2/AltStable/issues/44)).

### Notes

- **Licence.** MIT covers this addon's own code. The bundled libraries keep their
  own licences, which the previous wording implied otherwise
  ([#90](https://github.com/Spotnick2/AltStable/issues/90)).
- The repository also carries development tools — portrait capture, an icon
  identifier, an API probe — that are **not** part of this download. Commands
  like `/asrender` and `/asicon` belong to those, and the addon no longer points
  at them unless they are installed.

## v0.1.0-beta

First packaged build for World of Warcraft: Forever (measured on client
1.60.1.69977, interface 16001). Ported from AltTracker (TBC Classic 2.5.5).

**Known limitation at the time of this release:** the client did not read
SavedVariables back after a restart
([#23](https://github.com/Spotnick2/AltStable/issues/23)), so nothing persisted
between sessions. Fixed by Blizzard in client build 1.60.1.70009, with no change
needed here.

### The sheet

- Characters, gear, professions, reputations, gold, rested XP and raid lockouts,
  in one grid, gathered from every character on the account.
- **Reputations** are the Vanilla set plus Forever's own sixteen factions, keyed
  by faction ID. A faction appears only once some character has actually met it.
- **Gear** is coloured by item quality, and item levels read as whole numbers.
- The level cap, the rested-XP rules and the profession caps all come from the
  client rather than being hard-coded, so they follow content patches.

### Plugins (optional, enable them in Options)

- **Warband** — every item across all your characters' bags and banks in one
  grid, with a per-character breakdown on hover, and optional counts on every
  item tooltip in the game.
- **Raids** — which characters are saved to which raid and when each resets.
  Progress is shown as a count ("7/10"); named boss kills wait until a real
  lockout can confirm the encounter order
  ([#17](https://github.com/Spotnick2/AltStable/issues/17)).

### Sync

- Characters sync between your own accounts over the addon channel, in deltas,
  compressed and chunked under the client's 255-byte message cap.
- Whitelisted names only, and a character removed at the source is removed on
  the other account too.
