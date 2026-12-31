# AltStable — Alt Tracker (Altoholic Alternative)

![AltStable, the alt tracker for WoW Forever: four alts sitting around a campfire under the full moon at Karazhan, beside a panel of trade goods](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/hero.jpg)

**For World of Warcraft: Forever.**

Looking for an Altoholic alternative for WoW Forever? AltStable brings your characters' gear,
inventory, professions and progression together in one window, so you can check what your alts
have without logging into each of them.

*AltStable is free and always will be. If you'd like to support its development, it has a [Patreon](https://www.patreon.com/spotnick).*

Everything below works with the addon on its own. Character portraits for the Armory are an
optional extra that needs the free [AltStable Companion](#optional-character-portraits-and-the-companion)
app.

![The Account Summary: one row per character with its class, level, spec, item level, rested XP, gold, bag space, hearthstone and when it was last online, grouped by faction and ruleset, with the totals along the bottom and the tabs down the side](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/sheet.jpg)

*The sheet: every character at a glance, with total levels, average item level and total gold
along the bottom. (Names blurred in all screenshots.)*

## What AltStable helps you do

What you see for another character is what AltStable **recorded** the last time you played it
(or the last time it synced). Only the character you are on is live. Seeing an item on an alt
doesn't move it anywhere, and whether you can pass it on still depends on the game's own rules.

### Which alt has my materials?

The **Warband Bank** tab lays out every item in all your characters' bags, banks, mailboxes and
auctions like a warband bank, with tabs you can arrange yourself. Show one tab at a time, or three side by side.
Hover an item to see who holds how many, split between bags, bank, mail and auctions. You can show everyone on your
current ruleset or a chosen one, of your faction, the other or both, or only the character you are on;
the hover then lists only those characters.
Both filters are kept between sessions, and a reset button puts them back. Shift-click an item
to link it in chat, as in your bags, Ctrl-click it for the dressing room, or right-click it to send
or copy it (see [Find an item](#where-is-that-item-and-who-can-make-it)). An item with a random
suffix ("of Healing") is its own slot, with its own stats and link, once the character that holds
it has opened its bags, bank or mailbox with this version. Mail on its way to an alt shows as the
plain item until that alt opens its mailbox, and an enchanted item shows without its enchant.

![The Warband Bank tab's Combined view: Trade Goods, Consumables and Equipment side by side, gathered from every character's bags and banks, with the tooltip-count option, the ruleset and faction menus and the tab list down the side](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/warband-combined.jpg)

*The Warband Bank tab, Combined view: everyone's trade goods, consumables and equipment in one place.
Hover any item to see who holds it.*

Item tooltips everywhere in the game (your bags, merchants, links) show the same counts: the
total, then who holds how many. It's on unless Bagnon, Baganator or Altoholic is installed, since
they show their own counts. **Show who has this item and how many**, in **Options** > **General** >
**Item tooltips**, turns it on or off either way.

**Options, General, Item tooltips** decides how they look, with a live preview beside it:
- **Tooltip layout:** *One list*, everyone together. *Separate groups*, the default: the characters
  that match the one you're on, then the others, each group with its own count. *Summarize other
  characters*: the matching ones by name, and the rest as one line ("+39 on Horde characters").
- **Match my current character by** Faction and/or Ruleset. With both ticked, a character must
  match both. With neither, everyone is together. The layout and these boxes shape the recipe
  lines on tooltips too.
- **Sort characters** by name or by count.
- **Only while Shift is held:** the counts show only while you hold Shift.

To keep an item's tooltip as it is, like the Hearthstone every character carries, type
`/alts tooltip ignore <item>` (shift-click the item). `/alts tooltip unignore <item>` brings it back.

Bags are read as you play. A bank is only readable while it's open, so its count is from your
last visit, and the tooltip warns when that is more than a week old. A mailbox works the same way:
its items are from that character's last visit to a mailbox, and a mailbox shows 100 mails at a
time, so the tooltip says when some weren't read yet. Mail you send or return to one of your own
characters counts for it right away, until it next opens its mailbox. Unticking **Track mailbox items**
(Options, General) leaves mail out. Equipped gear appears on the sheet
rather than in these counts.

**Auctions** count too, with the auctioneer icon: what each character has on the auction house, read
when it opens the auction house and again after a post or a cancel. A character's auctions show once
it has opened the auction house with this version. A sold item leaves the count as soon as the game
reports the sale; a stack, which can sell in parts, at the next visit to the auction house. Any
other auction counts until its time is up, then not at all, since it may have sold: the next
mailbox visit shows what came back. A cancelled piece of
gear AltStable had already read counts as in the mail right away (with **Track mailbox items** on);
other cancels show once the mailbox is read. Find an item lists them as "on the auction house".

**A tab for one place:** right-click a tab to configure it, and **Where** limits it to bags, bank,
mail or auctions. A tab with every category and only Mail ticked shows what's waiting in your alts'
mailboxes. It counts only those copies, and copies no tab covers go to **Other**. All four are ticked
unless you change them.

### AltStable beside the game's own windows

The bank, the character window, the profession window and the Legacy window each get a tab with
AltStable's icon, under their own side tabs. Click it, and AltStable slides out beside that window
like a drawer, on the matching tab:
- the **bank** opens the **Warband Bank** (it needs the Warband module);
- the **character window** opens the **Account Summary**;
- the **profession window** opens **Skills**;
- the **Legacy window** opens **Legacy Challenges** (it needs the Legacy Challenges module).

Click the tab again, or AltStable's ×, and the drawer slides back in. Closing the window closes it
too. A drawer you left out comes back the next time you open that window, on each character. In a
drawer, the sidebar shows its icons only.

- **One drawer at a time:** clicking another window's tab moves it there.
- **Two of these windows open at once** (the game puts the second one where the drawer is): no
  drawer. Either tab opens AltStable as a normal window, which doesn't count as leaving the drawer
  out. When the other window closes, a drawer you had left out on the one still open comes back, if
  there's room beside it.
- **No room beside the window** (a small screen or a large UI scale): the tab opens AltStable as a
  normal window instead.
- **Chonky Character Sheet**, which widens the character window: the tab and the drawer go by the
  window's edge as you see it, and the drawer follows it when Chonky's options change it.
- A bag addon that replaces the bank window (Bagnon, Baganator) hides the bank's tab with it.
- A UI that lays out a window's tabs its own way (EllesmereUI's tabs along the bottom of the
  character window) keeps its layout. AltStable's tab then sits on its own at the window's right
  edge.

**Options, General, Game windows** has a box for each window's tab.

Opened on its own, AltStable sits among the game's windows like one of them: click a merchant,
profession, bag or auction house window and it comes to the front, click AltStable and it does. The
character window stays above it, as it does above a merchant.

### Where is that item, and who can make it?

The magnifier in the title bar (or `/alts search [words]`) opens **Find an item**. Type at least two
letters of an item's name: each result shows its total and who holds it, and its hover says where
("5 in bags, 3 in the bank"). Worn gear counts too. With the Recipe Book module on, a result also
lists who knows a recipe for it, and a recipe's name finds its item: "transmute" finds Arcanite
Bar. An item nobody holds says "None recorded", then who can craft it.

Filter by quality, slot, armour or weapon type, a required-level range or one character, and sort
by total, name, quality, item level or where the item is. A filter alone is a search: "Slot: Chest"
with levels 20 to 24 lists the chest items that need level 20 to 24, of any armour type (add a
Type to narrow it). The filters are kept until you reload or log out.

**Enter** opens the Warband Bank tab (it needs the Warband module) on the first character with the
item in its bags, bank or mail, with the item lit. **Back to previous view** there returns to the
Warband view you had before; it stays in that tab. An item that's only worn, or only craftable,
keeps the search open and says who wears it or can craft it.

**Shift+Enter** or a Shift-click puts its link in your chat box. While the camera presentation hides
the game UI, it opens a line with the link selected instead, to copy with Ctrl+C. A
**right-click** opens a menu: link it in chat, send it to your guild, party or raid, whisper it to
your target or to a name you type, or copy it. The search counts the characters the sheet shows, so
hidden and forgotten ones are left out.

The same clicks work on every item AltStable shows: the Warband Bank, the gear on the sheet and on
the Armory's paper doll, a recipe's item in the Recipe Book, and the next Legacy reward. Ctrl-click
opens the dressing room. Their hover ends with a grey reminder: "Shift-click: link. Right-click:
send or copy."

### Who knows this recipe?

The **Recipe Book** tab shows which character knows which recipe, the skill it needs and where
it comes from (trainer, vendor, quest or drop). Pick a profession in the strip at the top; the tab
opens on the one you last picked. On the left, **your characters** with that profession, each with
their skill and how many recipes they know: click one to see the list through their eyes, and
**All characters** to go back (on a narrower window they're a menu beside the filters). Click a
column's heading to sort the list by it, and again to reverse it.

Filter for the recipes you know, the ones an alt is
**Missing**, or the ones **Unknown to all** the characters shown; the tab opens on the filter you
last picked. Hover a filter for what it lists. **Filters** holds two more: **Not from a trainer**
and **Bought with Merchant's Favor**. A recipe nobody shown is recorded as knowing says
**No known owner recorded** while an alt's profession isn't scanned yet or a character isn't shown
(hidden, or on another ruleset), and its tooltip says which. Recipes the
profession quartermasters sell for Merchant's Favor show their price, and the Merchant's Favor
filter lists them: with an alt picked and **Missing**, the ones that alt hasn't learned yet, whatever
Favor it has.

The skill shown is the lowest way to learn the recipe, from the game's own data. When two recipe
items teach it, or an item and a trainer, it's the lower of the two, so one item's tooltip can ask
more. A recipe only a trainer teaches shows an estimate, as the game's data doesn't say.

![The Recipe Book tab for Cooking: the eight cooks on the left, the recipes with their skill, source and how many know them in the middle, and Charred Wolf Meat open on the right with its materials and each cook's status](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/professions.jpg)

*The Recipe Book tab: your cooks, their recipes, and the one you clicked, with who can make it.*

Recipe items in the game (at a vendor, in the auction house) can also show who already knows
them, who has the skill to learn them and whose skill is too low, one character per line with its
skill. Crafted items show who can make them, under **Can craft**. **Options, General, Item
tooltips** turns these lines on or off, and lays
them out one per line or side by side, with a preview. They follow the **Tooltip layout** and
**Match my current character by** choices above them: with **Faction** ticked, characters of the
other faction get their own group, or only a count. **Show who can craft an item on its
tooltip**, under it, turns off the Can craft lines alone.

Click a recipe for its details in a pane on the right: what the recipe does (when the game
describes it, as for an enchant), what it makes and how many a craft gives, the skill thresholds,
the **station** it's made at and the **tools** it needs, and the selected character's skill with
whether it still gives skill-ups. **Materials** shows have / need for that character, or for
everyone with **All characters**; short of a craft, it says what's missing and how many your other
characters could mail. Below, who knows it, who has the skill to learn it (a specialization,
reputation or quest it also asks for isn't checked) and whose skill is too low, each crafter marked
**has all**, **needs mail** or **short**, from their recorded bags and banks. Hovering a recipe shows its station and
tools too. Forever adds stations of its
own: the Sewing Machine, Spinning Wheel, Iron Oven, Anarchist's Workbench and Fermenter. **Show a
recipe's station, tools and description in the Recipe Book**, in Options > General, turns them
off.

![The Recipe Book tab for Enchanting with the Craftable filter: Enchant Bracer - Inferior Stamina open on the right, with its description, its tool, the Mote of Magic it needs and each enchanter's status](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/professions-enchanting.jpg)

*Craftable: the recipes your enchanters can make with what they hold or can be mailed.*

### Which recipes do my alts still want?

Star a recipe for an alt in the Recipe Book tab, and the **Wishlist** filter lists what it wants.
The recipe item's tooltip then says who wants it, until that alt learns it. Stars sync to your
other accounts, and each alt's stars are set on the account it's played on.

### Do my characters already have the reagents?

Hover a recipe in the Recipe Book tab to see its reagents and how many your alts hold in their
bags and banks. For each alt who knows it, you see whether it has them or what it's short of. The
**Craftable** filter lists the recipes an alt knows and has the reagents for. It counts the alt's
own reagents and every other alt's, except an alt known to be of the other faction or on another
ruleset, since mail can't reach it. An alt whose faction or ruleset AltStable hasn't recorded still
counts.

When you open a profession window, any recipe whose reagents there differ from AltStable's own list
takes the window's, so a game patch that changes a recipe shows right away.

### When are my profession cooldowns ready?

The **Skills** tab's **Cooldowns** view has a column per cooldown (the transmutes, Iron to Gold,
Mithril to Truesilver, Mooncloth, the Leatherworking Salt Shaker) and a row per character with
Alchemy, Tailoring or Leatherworking. A cell says **Available** or counts down live, to the second
in the last hour. A character without the cooldown shows where it stands: **Known** (its cooldown
not read yet), **Learnable**, **Needs 275** when its skill is too low, or **Not scanned**. Hover it
for the skill needed and where each recipe is learned. The tab's top bar counts what's available,
and **Columns** chooses which cooldowns show. This takes the Recipe Book module (on by default);
without it, the view lists only the profession cooldowns your characters have recorded.

**Dedicated Study**, the Professions Legacy talent, has its own column once one of your characters
has taken it, with its 23-hour countdown. It doesn't need the Recipe Book, and there's no window to
open: it's read when the character logs in and whenever its cooldown changes.

A toast above the chat says when a cooldown comes up, on any of your characters: while you play (after the
fight, in combat, or once the game's interface is back if it's hidden), and at login for the ones that came up while you were away. Alt+drag moves it and
Alt+right-click puts it back; the new-portrait toast shares its place. **Options, Notifications**
chooses the professions it covers (Dedicated Study's goes with the notifications as a whole) and its
size, with **Show a sample** to place it. **Remind me**, off by default, also shows it up to an hour
before a cooldown is ready. A profession cooldown is read when the character opens its profession window, or
carries the Salt Shaker.

### Which characters are saved to a raid, and when do they reset?

The **Instances** tab opens on **Raid Lockouts**, or on the view you used last. It shows who is saved to which raid, how many bosses each has killed, and when
each lockout resets. Hover a cell for the boss-by-boss detail, or a raid's name for its bosses,
with each boss's portrait when AltStable can match the bosses to the raid's known ones. The boss
names are learned from a save one of your characters held on this PC, so until then a synced
character's save shows only its count. It lists your level-60
characters, plus anyone else who holds a lockout: up to 40, those with a lockout first (past 40,
the footer reads "45 eligible, 40 shown"). Up to 12 show side by side, fewer when the screen has
less room, and the rest of the 40 scroll sideways.

**Dungeons this hour**, along the bottom of Raid Lockouts, counts your dungeon runs toward the game's
limit of 5 new ones an hour, all dungeons together. At 5, it says when the next one opens. Hover it
for each run, who made it and when it stops counting, an hour after you left it. Resetting a dungeon,
or leaving your group outside it, makes the next time in a new run; running back to your body doesn't.
Zul'Gurub and the Ruins of Ahn'Qiraj count like dungeons, other raids don't. When the game turns you
away with "You have entered too many instances recently", a line under it in the chat says when you
should be able to enter. The game gives no count, so this is an estimate, from this account's
characters on this PC, and when in doubt it counts one more rather than one less.

The tab's **Performance** view has each character's **Warcraft Logs** scores per raid,
in their percentile colours. Click a raid for its bosses, each with its portrait, or a score for that character's boss
table; the menus choose the role (Automatic, Damage, Healing, Tank) and the metric (Best, Median,
All Star Points). The rankings come from [AltStable Companion](#optional-character-portraits-and-the-companion)
1.6.0 or later, which fetches them with your own free Warcraft Logs API client
([how to set it up](https://github.com/Spotnick2/AltStableCompanion/blob/v1.6.0/README.md#warcraft-logs-optional)):
AltStable itself makes no web request. The Companion's first fetch adds a small addon,
AltStableLogs, so quit the game and start it again once: a `/reload` doesn't load a new addon.
Until then, the view says it has no data yet.

![The Raid Lockouts view: Barrow Deeps, Hyjal Summit and Onyxia's Lair, a character saved to Barrow Deeps at 4/8, and its tooltip listing each boss as killed or not with the time to the reset](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/raids.jpg)

*Raid Lockouts: hover a save for its bosses, killed or not, and the time until it resets.*

### Which dungeon bosses still pay my alts today?

Many dungeon bosses give each character a **Tarnished Undermine Real** once a day. **Daily Reals**, in
the **Instances** tab, shows what's left: 12 dungeons and wings, 83 bosses, with a column for each
character of level 50 or above (and any lower one that took a Real today), and a countdown to the
daily reset.

- **Each cell** is what's left out of the dungeon's total: green when it's all there, amber when it's
  partly done, grey when it's done. A dash means the character's level is too low to enter.
- **Click a dungeon** to list its bosses and what each still pays. Its name stays in view while you
  scroll through them, and **Collapse all** closes every one.
- **Entrance map** swaps the dungeon's picture for a map of where to head, with a pin and its
  coordinates. For Blackrock's dungeons, the pin is the way into the mountain. Hover the map for
  directions, where there are any to add. **Hide preview** leaves the room to the rows.
- **The menu** above the list keeps one continent, the dungeons with Reals left, or those in progress,
  for the character selected.
- **"?" means AltStable can't be sure**, and hovering it says why. Usually that character hasn't logged
  in with this version yet, or was played without it since.
- **A Real counts as taken when you loot it.** A boss that gave you none still shows as available, since
  the game hasn't marked it as done.

A character's Reals are read while you play it. After the daily reset, what AltStable knew about it
shows as available again, without logging in. If its last reading can't be trusted, because you
played it with Instances off, it shows "?" until you log in on it. Characters synced from another account need this version there too.

![The Daily Reals view: the art of Dire Maul North with its Reals left, and below it the dungeons with each character's count, Dire Maul East open on its five bosses](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/instances-reals.jpg)

*Daily Reals: each dungeon's count per character, and its bosses when you click it.*

### How far along are my Legacy Challenges?

The **Legacy Challenges** tab shows Forever's Legacy Challenges for your whole Battle.net account: their
progress is shared by every character on it, so any of them shows the same.

- **Classes** and **Tradeskills**: each class's level 25, 45 and 60 challenges with your highest
  alt of that class, and the 150, 225 and 300 challenges of the six crafts that have them
  (Alchemy, Blacksmithing, Enchanting, Engineering, Leatherworking and Tailoring) with your best
  skill and who has it.
- **Dungeons, Raids, PvP and Adventure**: each challenge's progress. Click one to list its parts,
  the missing ones first.
- **Legacy Points** along the bottom: your total, a bar coloured by reward, and the next reward
  with the points still to go.

![The Legacy Challenges tab: a Classes grid and a Tradeskills grid with each tier's progress, the Dungeons and Raids challenges with their parts, and the Legacy Points bar along the bottom](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/legacy.jpg)

*The Legacy Challenges tab: the challenges, the alt closest to each one, and the points along the bottom.*

Star the challenges you're after (click a grid cell, or the star on a row), and the **Bucket
List** view lists them with the character closest to each, a progress bar and what's left ("Gain
4 levels", "Finish Shadowfang Keep"). Earned ones stay at the bottom until you remove them:
right-click a row and pick Remove. **This character** narrows the class and profession goals to the
character you're playing, with its own level and skill; the dungeon, raid and other account-wide
goals stay. The stars stay on the WoW account you set them on.

Class progress comes from the alts AltStable knows, your other accounts' included once they've
synced. Explorer counts each character's own exploration, for the characters played on this WoW
account.

### How many quests are left in each zone?

The **Loremaster** tab counts each character's quests zone by zone: what it has done out of all it
can ever do there, for its faction, race and class, at any level.

- **One row per zone,** grouped by continent, then Dungeons, Raids, Battlegrounds, Class,
  Professions and Other, and **one column per character.** A cell reads "27/30", gold once
  complete. The filter shows one group, and the search box finds a zone.
- **Class quests** have their own row, each character's own class. Along the bottom: the selected
  character's total, and its class quests with how many are at or below its level, the done ones
  included (click them to jump to the row).
- **Click a row** for its card and its map. The map zooms in from the continent to the zone. A
  dungeon or raid shows its entrance zone with the entrance pinned, and a white pin shows where you
  stand when you're in the zone shown.
- **Hover a cell, or click View quests,** for the quests themselves: still to do (greyed above the
  character's level), done, and missed.
- **Raids that aren't open on Forever yet don't count:** Molten Core, Blackwing Lair, Zul'Gurub,
  both Ahn'Qiraj raids and Naxxramas have no row until an update brings their quests once they
  open.
- **Raid attunements** show under their raid: Onyxia's Lair's quest chain for your faction
  (Blackwing Lair's, Molten Core's and Naxxramas's come back with their raids). The card says "Attunement 3/16" or "Attuned",
  and the hover and View quests list the steps in order: done ones green, the next one gold. A step
  counted under another zone names it ("counted under Lower Blackrock Spire"). A raid with no quest counted for a character shows its steps
  done, dimmed, such as "0/15". The steps stay counted once, under their own zones.
- **Blackrock Spire is two rows,** Lower and Upper. Upper's shows Seal of Ascension, its key, the
  same way; the seal's quests count in Lower, where they're done.
- **A row shows when a character shown has quests there,** or a raid attunement it can do. A group's header says how many rows
  aren't listed, such as "Dungeons · 2 not listed"; hover it for their names. The Deadmines, for
  one, has no quest for a Horde character.

![The Loremaster tab: the map of Orgrimmar, a card with 11 of 62 quests done, and the zones of Kalimdor with each character's progress](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/loremaster.jpg)

*The Loremaster tab: a zone on the map, its card for one character, and every character's progress by zone.*

Zone, dungeon, raid, battleground and profession quests count, breadcrumbs included. Repeatable
quests, holiday quests and quests not in the game don't. A quest a character can no longer take
(it picked the other quest of a choice, or outlevelled it) leaves its total, so 100% is always
within reach. The counts are taken at login and after every quest turned in or level gained, so a
character shows up once it has logged in with this version. The quest lists show for the characters
played on this WoW account; a character on another account shows its counts once it has synced.

### How much gold, rested XP and progression does each character have?

The **sheet** has one row per character: level, spec, item level and gear in every slot,
professions, Merchant's Favor, reputations (Vanilla's and Forever's own factions), guild, gold,
rested XP, time played and when it was last played. **Columns**, at the top of the window, chooses
which columns each sheet tab shows; the character's name always shows. Sort by any column, and group the rows by ruleset, by faction or both (**Group**, in
Options); hover a ruleset's header to see its servers. Since 2026-11-20 the game no longer tells
addons a character's server, so the ruleset comes from the game's rules, and a character first
seen since then has no server to show. Rested XP keeps counting up while you're
away, worked out from where the character logged out, up to the cap of 1.5 levels, and faster and
higher with the Well Rested Legacy talent, by its rank.

**Filter**, beside Columns, lists only the characters you're after: by level range, by class, with
mail, with mail expiring soon, fully rested, or with unspent Legacy points. Level ranges and classes
add up; each quick filter narrows the list further. The title bar says what's on, with a cross to
clear it, and the totals along the bottom are those of the characters shown. It applies to the
sheet's own tabs, not to the Armory, the Recipe Book and the other plugin tabs, and it stays on until
you clear it.

Playing on one ruleset only? **Show only this ruleset's characters**, in **Options** > **Character
list**, takes the characters on other rulesets out of every view, the item tooltip counts and the
totals, until you untick it. Nothing is forgotten, and sync carries on. **Show hidden** doesn't
bring them back, since they aren't hidden.

The **Spec** column names the talent tree with the most points, when one tree leads. A tie, no
points spent, or talents not read yet (log in with the Armory on) show a dash. Hover it for the
points in each tree, as last recorded. The **Played** column shows each character's time played, with the total
along the bottom. Hover a reputation for its progress within the standing, such as "Honored
1234 / 12000".

The **Bags** column shows each character's free and total bag slots, to see who needs a bigger
bag. Hover it for that character's bags, its bank (each bag there with its size, the empty bag
slots and the ones not bought yet, as of its last bank visit) and the spare bags it carries or keeps
in the bank or the mail.

The **Hearthstone** column shows the inn each character is bound to.

The **BiS** column, in Gear Progression, counts the slots where a character wears its best-in-slot
item, "3/16", and a green check marks each of those items in its slot. Hover the count for the
slots still to get and their items. Hover a slot for what the guide calls the item worn there
(Near BiS, Pre-raid BiS, in the budget set...) and the slot's BiS item. The lists come from
[Wowhead](https://www.wowhead.com/forever)'s Forever class guides (Phase 1): a guide's raid BiS
set, and for six guides a pre-raid set too (Feral cat, Restoration druid, Arcane, Fire and Frost
mage, Shadow priest). A character on one of those counts against the pre-raid set until it wears a
raid piece, one in the raid set and not in the pre-raid set (a trinket both share doesn't count). A raid set counts from level 60, a pre-raid set from about 56 or 57; below that
the column shows a dim dash. Each character's talents pick its list, the tree with the most points,
once AltStable has read them (log in on it with the Armory on). A Feral druid with points in Thick
Hide gets the bear tank list, any other the cat list (also when its talents can't be read for
Thick Hide). Talents not read yet, or two trees tied, show a dash. To choose a list yourself, or
another one, or the raid or pre-raid set, right-click the name: **Best-in-slot list...** (kept on
this computer).

The **Durability** column shows each character's most worn item, "83%", orange below 50 % and red
below 25 %; hover it for every slot below 100 %. Two more columns are off until you tick them in
**Columns**: **Location**, where the character was last ("The Drag, Orgrimmar"), and **Guild
Rank**, sorted in the guild's own rank order. Hover a name for its lowest durability and where it
was left, or the guild for the rank. These are read when the character logs in and as you play, so
a character not played since installing this version shows a dash.

Three more are off until you tick them:
- **World Buffs**: the world buffs each character holds, with the time left. For a
  character you aren't playing it's an estimate: going by the game's data, a world buff should pause
  while its character is logged out, so that time isn't counted. Sort by it to see who has the most. **Options** > **General** > **World
  Buffs** picks which ones show: Rallying Cry of the Dragonslayer, Warchief's Blessing and Might of
  Stormwind to start with, and Spirit of Zandalar, Songflower Serenade, the Dire Maul buffs and
  Sayge's Dark Fortune if you tick them. A character shows a dash until you play it with this version.
- **Mail**: how many mails with items or gold each character has waiting, as of its last mailbox
  visit. Yellow when one expires within 7 days, red when one will be deleted rather than returned.
  Hover it for when, and the gold in them.
- **Flight Paths**: how many flight points the character knows, out of those its faction can use
  (its own and the neutral ones). Hover it for every one, the Eastern Kingdoms beside Kalimdor,
  north to south: known in green, missing in red. The game only says which ones a character knows
  while it talks to a flight master, one continent at a time. So a character shows a dash until it
  opens a flight master's map, and a continent it hasn't opened one on yet is grey in the hover.

The **Skills** tab has every profession and secondary skill. **Lockpicking** and **Comprehension**
appear once one of your characters has them, so Lockpicking needs a rogue.

The **Reputations** tab has a column per faction. To read the factions' full names instead,
**Columns** > **One row per faction** turns it around: a row per faction, and a column per
character by first name. Click a character's header to sort by its standing, or right-click it for
the character's menu. The choice is kept on this computer.

Hover the gold in the game's bag window to see the total across your characters and how much
each one holds, richest first. (Bagnon and Baganator replace that window and have their own.)
The total counts the gold in the mail too, on a line of its own, **In the mail**: what your characters
sent each other, from the moment it's sent, and what was in each mailbox at its last visit, until it
expires. So mailing gold to an alt changes nothing but the postage. The **Gold** column shows what
each character carries. Under the total, how much it went up or down **this session**, **today** and **this week** (since
the weekly reset), green for a gain and red for a loss. Below them, a chart of the total at the end
of each day for the last 30 days, with the lowest and highest totals under it. Hold **Shift** for
the last year, a point a week. Nothing shows until AltStable has a history to compare with; the
30-day chart needs two days of it, and the year chart two weeks. If the game doesn't say when the week reset, the week line
covers the last 7 days. The history stays on this computer; it isn't synced. Hovering the gold
total at the bottom of AltStable's window shows the same tooltip.

**Options** > **General** > **Gold** > **Show how your gold moves** turns the changes and the chart
off. The history is still kept, so turning them back on loses nothing.

Gold can't move between rulesets. **Options** > **General** > **Gold** > **Count only this
ruleset's gold** makes the gold tooltip, its changes and chart, and the LibDataBroker total below
count only the characters on the ruleset you're playing; the others show as one line. The total
at the bottom of AltStable's window stays account-wide.

With **Titan Panel** or another LibDataBroker display, add AltStable to it: it shows the same
total, and on hover the per-character list and the changes. Left-click opens AltStable,
right-click its Options.
The same entry is in the minimap's **AddOn Compartment**. **Options** > **General** > **Broker
tooltip** > **Show rested XP in the broker tooltip**, off by default, adds each visible character below the
level cap with its rested XP, the most rested first.

![The sheet's gear view: the item level of every equipped slot for each character, coloured by quality, with the BiS count and a check on a best-in-slot trinket](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/sheet-gear.jpg)

*Gear: the item level in every slot, for every character, and how many slots wear their best-in-slot item.*

![The sheet's skill view: each character's level in every profession and secondary skill](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/sheet-skills.jpg)

*The Skills tab's Skill Levels view: every profession and secondary skill, for every character.*

![The sheet's reputation view: each character's standing with Vanilla and Forever factions](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/sheet-reputations.jpg)

*Reputations, including Forever's own factions.*

Right-click a character to invite it to your group (an alt logged in on your other account), hide
it, mark it a favourite, forget it, or see its **Appearance**
(face, hair, skin and the rest, recorded when it sits in a barber's chair). At login, AltStable
also warns you about mail that's about to expire on any alt, as of its last mailbox visit. A red
section comes first: for each alt, when its next mail the game will delete (items and gold with it)
rather than return is due.

### Can I see characters from my other WoW accounts?

Yes. Your other WoW accounts on the same Battle.net account find each other and sync
automatically, and you can add other people's characters by name. See
[Multiple accounts and sync](#multiple-accounts-and-sync).

## Coming from Altoholic?

AltStable covers the everyday alt-tracking jobs: what each character carries in its bags and
bank, who knows which recipe, raid lockouts, gold, rested XP, gear, professions and reputations,
across your characters and accounts. It's an independent addon, not affiliated with Altoholic,
and it doesn't try to match every Altoholic feature.

- **No import.** AltStable can't read Altoholic's or DataStore's saved data. It builds its own
  record as you play, starting from scratch.
- **What to visit once per character:** log in, open the bank and the mailbox, and open each
  profession window; the auction house too, for a character with auctions. See
  [Quick start](#quick-start).
- **Not recorded:** currencies other than Merchant's Favor, and what sold or expired on the auction
  house (its mail shows it once read).
- **Running both:** AltStable's item tooltip counts start off when Altoholic is installed, so its
  counts don't appear twice.

## Quick start

1. **Install** AltStable from [CurseForge](https://www.curseforge.com/wow/addons/altstable),
   either with the CurseForge app or by unzipping it into the `Interface\AddOns` folder inside
   your Forever game folder. The download contains seven folders (`AltStable` and its six tabs);
   keep all of them. Then start the game, or restart it if it was running.
2. **Open it** by typing `/alts` or clicking the minimap button.
3. **Log in on each character once.** AltStable can only read the character you are playing. It
   records it at login and keeps it up to date while you play. A character you haven't logged
   into since installing isn't there yet.
4. **Open your bank and a mailbox once** on each character for the Warband Bank tab. The game only
   lets an addon read them while they're open. Bags are read without asking. A character with
   auctions opens the auction house once too, for them to count.
5. **Open each profession window once** for the Recipe Book tab to know its recipes. Until then,
   the profession shows as "not scanned".

Raid lockouts come from the game's saved-instance list, which is read at login. Where something
is missing, the tab says what to open.

The **sidebar** groups the tabs in two: **Core** (Account Summary, Gear Progression, Skills,
Reputations) and **Plugins** (the other six). Click a group's name to close or open it. A closed
group shows how many tabs it hides (hover it for the list), and the tab you're on always stays in
view. The title bar's **Collapse sidebar** button shrinks the sidebar to its icons: there an open
group's icons sit together in one panel, and a closed group is a folder of the icons it hides. The sidebar's buttons shrink on a short window, so the window can be about 460 tall with
both groups open, and less with one closed. Prefer one plain list? Untick **Group sidebar tabs** in
**Options** > **Appearance**.

**Resize the window** by the grip in its bottom-right corner. Each tab keeps its own size, on this
computer; double-click the grip to give the open tab its own size back. Instances and Options
keep the size they're laid out for. When a tab changes the window's size, the window keeps its
top-left corner, so the sidebar stays under the pointer. **Options** > **General** > **Reset to
Default** centres the window and gives every tab its own size back. **Scale**, in **Options** >
**Appearance**, makes everything bigger or smaller.

**Backing**, in **Options** > **Appearance**, sets how much of the scene shows through the tables,
from 50% to 100% (95% by default): lower for more glass, higher over bright places. When AltStable
opens, the camera turns to your character and the game's interface steps aside (**Camera &
Animation**, same page). The world's floating names (players, guilds, pets, NPCs) hide meanwhile
too, and come back as they were when it closes; untick **Hide names in the world** to keep them.

After an update, the first login opens a **What's new** window with that version's changes, once
things are quiet: a few seconds after the loading screen, and never in combat. It remembers the
last version you saw, so an update that skips versions shows each one since, newest first (up to
the last ten releases; the first update with the window, 1.22.0, shows only its own). Closing it
keeps it shut until the next update. **Never show What's new** turns it off for good, **Options** >
**General** > **What's new** brings it back, and `/alts whatsnew` (or that page's button) opens it
whenever you like.

## Multiple accounts and sync

Sync swaps the recorded characters between copies of AltStable. Both sides need AltStable
installed and need to be **online at the same time**.

- **Your other WoW accounts on the same Battle.net account** find each other and sync
  automatically, across factions and rulesets. There's nothing to set up. Options has an off
  switch.
- **Two accounts online at once can stay in step** while you play: mail gold from one to the
  other, level up or loot, and the other usually sees it within a minute or two instead of at its
  next login. Tick **Options** > **Accounts & sync** > **Keep your online accounts in step during
  play** on each account. It's off by default and needs Battle.net sync. It waits while either
  character is in combat. Gold sent by mail stays in your total on the way, and shows on
  the receiving character once it's collected, when both accounts run version 1.30.0 or later.
- **Another account or player** can be added with `/alts whitelist <name>`. This goes by
  whisper, so it only works between characters on the **same faction and ruleset**.
- **Nobody gets your characters without asking.** Someone you haven't allowed gets a prompt on
  your side (Allow, Not now, Never), and Options lists every answer so you can change it.
- **Your settings can follow you** between your own accounts: the look, the sheet options,
  alerts, and hidden, favourite and forgotten characters. Off by default; tick it in Options on
  each account.

`/alts sync` syncs straight away, with everyone or with one character, and says in chat when it's
done. The sync's routine lines (an account found, a request, data received) stay out of chat:
`/alts synclog` lists the last 50 with their times, and **Options** > **Accounts & sync** > **Show
sync activity in chat** brings them back. Questions for you always show.

## Optional: character portraits and the Companion

The **Armory** tab shows your characters as character cards, or standing together around a
campfire in **camps** of four (up to 50 camps), each with its own backdrop. Click a character for its paper
doll, stats and talents. **View** opens its talents in the game's own talent frame, read-only,
as they were when it was last played. Its **Legacy** group shows the Legacy talents it chose:
the points in each tree, and the talents on hover. **View** beside it opens the three trees,
read-only. Each character needs one login with this version to be read.

![The Armory's character cards: one full-length portrait per character with its level, and a plain card with the class icon for characters without a portrait yet](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/roster-cards.jpg)

*Character cards. A character without a portrait gets a plain card with its class icon and how to capture one (`/alts portrait`).*

When none of the cards shown has a portrait, they're compact: a short class plate and the name,
and the card view opens at a normal width, only as tall as its rows. A portrait on any card shown
brings back the full-height cards and the larger window. The scene is its own view and always uses
the larger window.

![A character opened from the Armory: its portrait in the middle, each equipped item's name in its quality's colour beside its slot with a gold ! where an enchant is missing, and its gold, talents, Legacy points, health, mana, attributes and combat stats on the right](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/roster-character.jpg)

*Click a character for its paper doll and stats. The Audit tab beside Character lists its enchants.*

A gold star on a slot's corner marks a best-in-slot item, by the same list as the sheet's BiS column;
hover the slot for the list's name.

A worn-down slot's border on the paper doll turns orange below 50 % durability and red below 25 %.
With room, the paper doll spreads out as on Blizzard's Armory: each item's name in its quality colour
beside its slot, its enchant in green under it, the trinkets in the right column and the weapons below.
On a narrower window it closes back to the icons alone. A gold **!** beside a slot means it takes an enchant and has none, Forever's necklace and off-hand
enchants included; the **Audit** tab counts them, "Audit (6)", and puts a green check beside each enchanted
slot. Hover a slot to see its enchant. The Audit tab sums it up as "Enchantments 7 / 9" with a bar, then
lists the slots under **Missing enchants**, **Can't check** (an item the game hasn't loaded or can't
read) and **Enchanted**, each with its item; hover or click a row as you would the slot. The marks start
at the level cap; to see them on levelling characters, lower **Enchants** in Options. On the Character
tab, rested XP shows in blue and Legacy points left to spend in gold.

![A camp in the Armory: four characters around a campfire at Karazhan under a full moon, from portraits made by AltStable Companion, with the camp list beside it and the sidebar collapsed](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/roster.jpg)

*Armory portraits from your own captures, made by the free AltStable Companion.*

There are three separate pieces here, and only the first is required:

| Piece | What it is | Do you need it? |
|---|---|---|
| **AltStable** (this addon) | Tracks and compares your characters in the game, including the Armory | Yes. It's complete on its own |
| **[AltStable Companion](https://github.com/Spotnick2/AltStableCompanion/releases)** | A free Windows app that turns your portrait captures into the Armory's character portraits | Only for portraits in the Armory, and the Instances tab's Warcraft Logs rankings (1.6.0 or later) |
| **Enhanced portraits** | A setting in the Companion that asks the Codex CLI on your PC for a nicer picture of each portrait | No. It's off by default and uses your ChatGPT account's usage |

The Companion makes ordinary portraits without any AI. Enhanced portraits are the only part that
uses one.

![Another camp, in Ashenvale by moonlight, drawn with the optional enhanced portraits](https://raw.githubusercontent.com/Spotnick2/AltStable/main/docs/images/roster-enhanced.jpg)

*Another camp, with the optional enhanced portraits (Codex CLI, uses your ChatGPT account's usage).*

### Your first portrait

Clicking the Armory's hint in the game shows the Companion's link. Not using it? Untick **Show
AltStable Companion features** in **Options** > **Characters**, and AltStable stops mentioning it:
the spyglass button, the hints and automatic captures go, and so does the Performance view until
it has rankings. Portraits you already have stay. On a Mac, where the Companion doesn't run, that's
how AltStable starts, unless the game has loaded the Companion's files.

1. Install and start **AltStable Companion** on your PC, and press **Start watching**.
2. In the game, on the character you want, type `/alts portrait` (or press the spyglass
   button on AltStable's title bar). The interface hides for about three seconds while
   two screenshots are taken.
3. Accept the **reload** that AltStable offers. The capture only reaches the Companion
   on a reload or a logout.
4. The Companion makes the portrait within seconds.
5. Type `/reload` to see it. **If you haven't restarted the game since the Companion added its
   `AltStableCutouts` folder, quit the game completely and start it again instead, once:** WoW
   only finds new addon folders when it starts. Companion 1.6.1 and later add the folder at
   their first check, older versions with your first portrait.

Once the game has loaded the Companion's folder, the spyglass button glows when the character you
are on has no portrait yet, or its gear has changed since the last one.

A portrait is the character exactly as the game draws it when you capture. With the client's
SD (classic) character models switched on, your portraits will most likely come out in SD too.
Switch HD models back on before `/alts portrait` if you want HD portraits.

## With Glass UI

With **Glass UI** installed, AltStable wears the Glass suite's look: its Pearl glass, its
tint and its accent. Turn that off for AltStable on Glass UI's page ("Use Glass UI
appearance") to get your own skin back; AltStable keeps it saved meanwhile. A change made
in Glass UI shows in AltStable after a `/reload`. Options (Appearance) shows the look in use
and opens Glass UI.

## Updating

Update through CurseForge as usual. Your characters, camps and portraits are kept: they
live in the game's saved data and in the Companion's `AltStableCutouts` folder, neither of
which an update touches.

Updating while the game is running? Type `/reload` (or restart) afterwards: until then a
window can show bright green where the glass should be.

The Companion has its own **Check for updates** under **Help → About**.

## Commands

| Command | What it does |
|---|---|
| `/alts` | Open the window |
| `/alts help` | List the commands |
| `/alts search` [words] | Find an item on every character (also `/alts find`) |
| `/alts status` | Versions and counts, as one line to copy into a bug report |
| `/alts portrait` | Capture this character for the Armory |
| `/alts sync` [name] | Sync now, with everyone or one character |
| `/alts synclog` | The sync's recent activity, with times |
| `/alts whitelist` [remove] [name] | Who you sync with |
| `/alts auth`, `/alts allow` / `deny` &lt;name&gt; | Who may ask for your data |
| `/alts favourite` / `unfavourite` &lt;name&gt; | Pin a character to the top |
| `/alts forget` / `unforget` &lt;name&gt;, `/alts forgotten` | Remove a character that no longer exists (or bring it back), and list the forgotten |
| `/alts stale` [days] | Characters nobody has played in that long; forget them from Options, Old characters |
| `/alts account` &lt;n&gt; | This account's number in the sheet |
| `/alts tooltip` [ignore / unignore &lt;item&gt;] | Items whose tooltips get no counts (shift-click the item) |
| `/alts export` | Every character as a spreadsheet: press Ctrl+C, then paste into cell A1 of a Google Sheet |
| `/alts whatsnew` | What changed in the latest versions |
| `/alts config` | Options (also a right-click on the minimap button) |

## Reporting a problem

Open an issue on [GitHub](https://github.com/Spotnick2/AltStable/issues) and include:

- the line from **`/alts status`**, which opens ready to copy and has no character names
  in it;
- what you did, what you expected, and what happened instead;
- for a portrait problem, the Companion's diagnostics too: **Help → Save diagnostics…** in the
  Companion writes one text file to your Downloads folder to attach. It holds no account folder names
  and nothing is sent anywhere. Companion 0.1.0-beta.2 and earlier don't have it yet; attach
  the log from **Help → Open log** instead.

Lua errors are hidden by default on this client. If something seems broken, type
`/console scriptErrors 1` and do it again; the error text is the most useful thing you
can send.

## Licence

AltStable's own code is MIT — see
[LICENSE](https://github.com/Spotnick2/AltStable/blob/main/LICENSE).

The libraries under `Libs/` are **not** covered by it. Each is redistributed
under its own terms and stays the work of its authors: LibStub (public domain),
LibDeflate (zlib), LibGlass-1.0, LibShowcase-1.0, LibAccountSync-1.0, LibMailbox-1.0 and LibTaxiTime-1.0 (MIT,
fetched at build time), CallbackHandler-1.0 (BSD), and ChatThrottleLib (no stated licence —
embedded by convention). LibDataBroker-1.1 (tekkub) publishes no licence text and its CurseForge page says "All Rights
Reserved"; it is embedded unmodified, as that page asks of addons that hard-embed it. The same notes travel in `LICENSE`, which ships
inside the addon; this file does not.

The **Loremaster** plugin (`Plugins/Loremaster`, the `AltStableLoremaster` folder) is the exception:
it is **GPL-3.0-or-later**, because its quest table is derived from
[QuestieDB](https://github.com/Questie/QuestieDB) and [Questie](https://github.com/Questie/Questie)
(GPLv3). Its `LICENSE.md` and `NOTICE.md` ship with it.

---

*For addon authors: what other addons can read from AltStable is in
[`docs/PUBLIC-API.md`](https://github.com/Spotnick2/AltStable/blob/main/docs/PUBLIC-API.md).
For developers: how it's built, tested and released is in
[`AGENTS.md`](https://github.com/Spotnick2/AltStable/blob/main/AGENTS.md) and
[`docs/`](https://github.com/Spotnick2/AltStable/tree/main/docs).*
