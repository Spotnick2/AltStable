# Forever API contracts — measured, not guessed

Probe runs 2026-09-20 on build **1.60.1.69913**, against two low-level characters on the
"Classic Beta PvE" realm. Character names and GUIDs below are placeholders; the values are as
measured. Produced by `Tools/AltStableProbe` (a ForeverProbe module since #240: the
`/asprobe`, `/asmodel`, `/asprof`, `/asscene` and `/asicon` named below are now `/fp as <section>`,
`model`, `recipes`, `scene` and `icon`).

Everything below is an observed return value. Where it contradicts an assumption in the migration
plan, that's called out.

---

## How to check whether an API survived

Read this before concluding that anything below is "gone". Three separate wrong conclusions in one
evening came from probing the wrong surface, two of which shipped - one as code, one as a deferred
issue.

**A name can live in four different places.** `type(Name)` only ever asks about one of them:

| where | example | probe |
|---|---|---|
| a global | `GetCVar` | `type(GetCVar)` |
| a `C_*` namespace | `C_CVar.GetCVarInfo` | `type(C_CVar) == "table" and type(C_CVar.GetCVarInfo)` |
| a widget method | `model:TryOn(...)` | create the widget, then `type(widget.TryOn)` |
| an internal event system | `GameEvent.UnregisterInternalEvent` | `type(GameEvent)` and the member |

A global check returning `nil` for a widget method reads exactly like a deleted API, on a client
where the feature works perfectly.

**And a present function can still be read wrongly.** Getting the name right is not the end of it:

- **Return shape.** `GetFramesRegisteredForEvent` returns varargs. Bound as one value it yields the
  first *frame*, which is a table, so a `type()` check passes while `#` is 0 - "nobody registered",
  silently, forever. Collect with `{ ... }` and `select("#", ...)` when the shape is not certain.
- **Struct vs tuple.** The skills and reputation ports (#4). A positionally-destructured struct
  records nothing and raises no error.
- **Written is not read.** A round-trip through the store proves only that the store works.
  `SavedVariablesMachine` is the clean example: it accepts everything written to it and reports
  "first ever run" on every load, even on 70009 where the other two scopes were fixed.

  > **CORRECTED, 2026-09-25.** This bullet used to cite `test_cameraOverShoulder` as a CVar the
  > camera "ignores entirely", and that was its only example. It does not ignore it. The write
  > lands and the camera honours it - and then `CameraKeepCharacterCentered` re-centres the
  > character and undoes it. Applied-then-cancelled, not ignored (#25, and the camera section
  > below, which carries the same banner). The observable was identical, which is exactly why the
  > conclusion deserved a second probe rather than trust.

**The three that cost us:**

| API | probed as | read as | actually |
|---|---|---|---|
| `GetFramesRegisteredForEvent` | one return value | empty list | varargs |
| `GetCVarInfo` | global | deleted | moved to `C_CVar` |
| `TryOn` | global | absent | a `DressUpModel` widget method |

**A negative result deserves a second probe.** "It is missing" is a conclusion with consequences -
a rewrite, a deferral, a feature dropped. Before accepting one, check the other surfaces, and
check how a *working* client would answer the same probe. If the probe would print the same thing
on a healthy client, it has told you nothing.

Reference implementations settle it faster than reasoning does. Narcissus 1.8.6 (Retail, Interface
120100) answered both the `TryOn` and the `CameraZoomIn(0)` questions in about a minute of grep,
without being installed.

**A request to the server can cost a disconnect.** A `type()` probe and a local read are free.
A call that asks the *server* for something (most `Request*`, and the `Fetch*` that wait for
an event) is different: a Retail feature that Forever's server doesn't implement can drop the
connection instead of being ignored.

- Measured on 1.60.1.70338, 2026-10-12: `C_Housing.RequestPlayerCharacterList()` **disconnected
  the client** immediately.
- It was tried in the hope of listing an account's characters, so deleted ones could be found
  automatically. That hope is **inferred, not measured**: the 70338 dump declares only
  `PLAYER_CHARACTER_LIST_UPDATED -> characterInfos:table, ownerListIndex:number`. The element shape
  (`HouseOwnerCharacterInfo { playerGUID, characterName, ... }`) comes from Retail's UI source, and
  the disconnect came before any data, so neither its contents nor its scope were seen on Forever.
- Don't call it again. As a **precaution, not a second measurement**, don't call its neighbours
  either: `C_CurrencyInfo.RequestCurrencyDataForAccountCharacters` is the same shape, a Retail
  account-wide request for a feature that isn't here, and was never tried.
- Before probing a server request for a feature Forever doesn't ship, tell whoever runs it that it
  may disconnect them.

---

## Client

```
GetBuildInfo()  ->  "1.60.1", "69913", "Sep 17 2026", 16001, "", " "
WOW_PROJECT_ID  ->  1  (== WOW_PROJECT_MAINLINE)
```

`## Interface: 16001` confirmed from the client itself.

**Level cap: use `GetMaxPlayerLevel()` — it returns `60`. `MAX_PLAYER_LEVEL` is `nil`.**
Every hardcoded `70` in the port becomes `GetMaxPlayerLevel()`, not a literal `60`.

`GetAverageItemLevel()` returns **three** values (total, equipped, pvp), and they are
**fractional** — Second returned `0.3125, 0.3125, 0.3125`. Anything formatting item level must
round; Classic's values were effectively integral.

---

## SavedVariables are WRITTEN but never READ BACK — *history, builds 69913 and 69977*

> **Fixed in 1.60.1.70009.** Both stores load again; see the 70009 section below for the
> measurement. Everything under this heading describes the two builds before it and is kept
> because the reasoning — and the way it was originally got wrong — is the useful part. Do not
> plan around it, and do not follow its re-test instruction: a `/reload` cannot answer this
> question. The procedure is a full client exit, in `docs/RUNBOOK.md`.

**Blocking client bug, confirmed on build 69913.** This reverses what the porting guide originally
claimed, and the earlier reasoning is worth recording because it was a plausible mistake.

Measured with a load counter in `Tools/AltStableProbe`: read `AltStableProbeDB.loadCount` at
`PLAYER_LOGIN`, report it, then increment.

```
session 1  ->  "first ever run (no loadCount in the table)"    ... writes loadCount = 1
/reload
session 2  ->  "first ever run (no loadCount in the table)"    <- read back as NIL
```

The file on disk at that moment:

```lua
AltStableProbeDB = {
  ["lastLoadStamp"] = "2026-09-20 20:13:22",
  ["loadCount"] = 1,
}
```

The write side is perfect. The client never executes the SavedVariables file on load.

**Why this was missed.** The original check diffed a third-party addon's SV file against its `.bak`
and found 232 identical key/value pairs. That proves the addon is deterministic, not that the data
round-tripped — an addon writing its full default table every session produces two identical files
either way. The settings cited as "non-default" were never verified as such.

**Why it stayed hidden in this addon specifically.** `AltStableDB` looks like it persists, because
`ScanCharacter` rewrites the current character on every login. Only `AltStableConfig` exposed it —
the whitelist and account number are set once and never regenerated, so they appeared to "vanish".
Anything that rebuilds its state on login will mask this.

Re-test when saved data looks lost (no longer per build: fixed in 70009, held since) — and with a **full client exit and relaunch**, never the two reloads
this section originally prescribed. A reload keeps the process alive, so the in-memory table is
handed back untouched and a broken client reads as a working one; that is how the bug survived
being "checked" more than once. 70009 was measured the right way.

---

## Rendering a character who is not logged in — measured, 1.60.1.70009

The short version: **you can render an offline character's body, and you cannot texture it.**
Every path that produces a textured character needs a live unit token.

Measured with `Tools/AltStableProbe` (`/asmodel`, `/asscene`) on 70009, rendering saved data from
one character while logged in as another — a test that only became possible once #23 was fixed.

| What | Result |
|---|---|
| `DressUpModel:SetUnit("player")` | **Fully textured**, and with `SetAutoDress(true)` wearing the character's own gear. The live character is perfect. |
| `DressUpModel:SetDisplayInfo(savedDisplayID)` | Correct **geometry** — right race, right gender, distinct per character (different `GetModelFileID`) — and **no texture at all**: a white body. |
| `DressUpModel:TryOn(link)` on that model | Every call succeeds (11/11), and **weapons render in full colour**. Armour appears as untextured geometry. |
| `ModelSceneActor:SetPlayerModelFromGlues(1..4)` | **`false`** for every index. The character-select cache is not reachable in-game. |
| `ModelSceneActor:SetModelByCreatureDisplayID(id, useActivePlayerCustomizations=true)` | `true` — but the flag composites the **active player**, so it can only ever be you. |
| `SetUseTransmogSkin(true)` / `SetUseTransmogChoices(true)` | Blackens the face. Not the missing ingredient; their own bug. |

### Why

Skin, face, hair and armour are baked into **one composite texture** built from a character's
customization choices. A display ID does not carry those choices, so the client builds the mesh
and has nothing to paint it with. Weapons are separate models carrying their own textures, which
is why they come out perfect on an otherwise white body — that contrast is what localises the
failure, and it is worth reproducing before concluding anything about "models not working".

`GetDisplayInfo()` returns **0** after `SetUnit`, confirming the unit path does not go through a
display ID at all.

### What this means for an alt-tracker UI

- The **currently played** character can be rendered live and looks perfect.
- Any **other** character can be rendered as an untextured figure, optionally holding its real
  weapons, or not at all.
- An exact offline likeness needs pre-rendered images. On TBC that came from scraping the
  Battle.net armory; Forever has no armory, so the only source is an in-game screenshot converted
  to TGA by hand and shipped with the addon.

This is the same wall the TBC-era port hit. The difference is that it is now measured rather than
assumed, and the boundary is precise: geometry yes, weapons yes, composite no.

---

## Identity — surnames are real, and WHERE they live changed in 70009

> **This section was measured on 69913/69977 and the shapes below changed in 1.60.1.70009.**
> `AGENTS.md` names this file as the arbiter when a stub shape is in question, so read the 70009
> block first — `tests/wow_stubs.lua` models the new shapes, and they contradict the old ones.

### On 1.60.1.70009 (measured in game, `/run` on Kalden Selwyn)

```
UnitName("player")          ->  "Kalden", "Selwyn"     -- TWO returns now
UnitNameUnmodified("player")->  "Kalden", "Selwyn"
UnitFullName("player")      ->  "Kalden", "Selwyn"     -- second return is the SURNAME, not the realm
GetUnitName("player", true) ->  "Kalden Selwyn"        -- joined, one string
UnitPVPName("player")       ->  "Kalden Selwyn"        -- joined, one string
```

The surname moved out of the first return and into the second — the slot documented as
`unitServer`. Code that read only the first return silently began storing half a name: see #56,
where the scan stored `"Kalden Selwyn"` on 69977 and `"Kalden"` on 70009 from the same line. This
is also what the build's new `C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator` is about.

Consequences worth carrying into any addon:

- **Read names through one adapter.** Ours is `AltStable.API.PlayerFullName()` (`Compat.lua`),
  which joins both shapes so a record written on either build reads the same. It is **player-only
  on purpose**: for any other unit that second return really is a realm, and gluing a realm on
  with a space invents a character.
- **`UnitFullName` no longer yields the realm.** Use `GetRealmName()` / `GetNormalizedRealmName()`.
- **A name comparison is now a version check in disguise.** Anything asserting a stored name still
  equals a freshly read one will fire across the 69977/70009 boundary — for us it was the sync
  rule that refuses a record whose name changed, which rejected each character's own updates.

### On 1.60.1.69913 and .69977 (history)

```
UnitName("player")          ->  "Example Surname",  nil
UnitFullName("player")      ->  "Example Surname",  "ClassicBetaPvE"
UnitNameUnmodified("player")->  "Example Surname",  nil
GetUnitName("player", true) ->  "Example Surname"
UnitGUID("player")          ->  "Player-1234-0000AAAA"
GetRealmName()              ->  "Classic Beta PvE"
GetNormalizedRealmName()    ->  "ClassicBetaPvE"
C_PlayerInfo.ShouldDisplaySurname()  ->  true
```

**The realm is hidden since the 2026-11-20 server hotfix (on purpose; not a client build).**
`GetRealmName()` returns `""` and `GetRealmID()` returns `0`. Seen live on Karvel's record that
evening (#408), and confirmed by addon authors in WoWUIDev's #forever that day, who describe it
as a deliberate change shipped with GUID-related changes. GUIDs still carry the realm id for
now. The ruleset comes from the game's rules instead (#412):
`C_GameRules.IsGameRuleActive(Enum.GameRule.HardcoreRuleset / RPRuleset / PvPRuleset)`.
`C_GameRules.IsGameRuleActive` is in the dump. **`Enum.GameRule`'s names are not**: the dump lists
no GameRule enumeration, and the names are WoWUIDev's, so `AltStable.LiveRuleset` checks each one
exists. Still to measure: whether the rules read correctly at the first scan after login.

Findings that matter (all still true on 70009 — only where the surname *lives* changed):

1. **The surname is part of the name string, separated by a SPACE** — `"Example Surname"`, not
   `Example-Surname`. The hyphenated form only appears in WTF folder names on disk.
2. **`GetPlayerInfoByGUID` returns the FIRST NAME ONLY** at position 6:
   ```
   GetPlayerInfoByGUID(guid) -> "Paladin","PALADIN","Undead","Scourge",3,"Example","",1
   ```
   So the two identity sources disagree. Anything displaying names from a GUID silently drops the
   surname.
3. **`C_PlayerInfo.GetName` takes a PlayerLocation, not a unit token** — `GetName("player")` errors.
   Another false friend.

Confirmed on a second character:
```
UnitName("player")        ->  "Second Surname"
UnitGUID("player")        ->  "Player-1234-0000BBBB"
GetPlayerInfoByGUID(guid) ->  ..., [6]="Second", [7]="", ...
```
Same realm ID (`1234`) for both characters, and the same split: full name with surname from
`UnitName`, first name only from `GetPlayerInfoByGUID`.

### UnitName on OTHER units splits the surname into the second return

Measured from a party member:

```
UnitName("player")   ->  "Karvel Eldwyn",  nil        full name, nothing in slot 2
UnitName("party1")   ->  "Zorwen",         "Morwenna" first name, SURNAME in slot 2
UnitFullName("party1") -> "Zorwen",        "Morwenna"
```

Slot 2 is classically the **realm**. Here it carries the surname — and the
party member is on the same realm ("Classic Beta PvE"), so this is not a realm
value at all. The idiom

```lua
local name, realm = UnitName(unit)
if realm and realm ~= "" then name = name .. "-" .. realm end
```

therefore produces `"Zorwen-Morwenna"`, which reads as a realm-qualified name
and will be mangled by anything that later strips a realm by splitting on `-`.

Our code is unaffected — every `UnitName` call site is `"player"` — but any new
code reading another unit's name must not assume slot 2 is a realm.

### New race: Skyborne

Forever adds a playable race the Classic clients do not have:

```
GetPlayerInfoByGUID(guid)            ->  ..., [3]="Windshaper Skyborne", [4]="Skyborne", ...
C_PlayerInfo.GetPlayerCharacterData() ->  { fileName="Skyborne",
                                            name="Windshaper Skyborne",
                                            createScreenIconAtlas="raceicon-skyborne-female" }
```

**One race key, two faction-dependent display names.** "High Order Skyborne"
and "Windshaper Skyborne" both report `fileName = "Skyborne"`, so no
key-to-name table can render them correctly — the localized name has to be
captured per character at scan time.

The atlas slug is the lowercased key (`raceicon-skyborne-female`), which holds
for every race measured. `Scourge -> undead` remains the only exception, so the
icon is better derived than looked up: an allowlist returns `""` for anything
it has not heard of, which is how a new race silently renders nothing.

### What this means for sync

Better than feared. `PeerShort()` splits on `-` to strip the realm, and a Forever name contains a
space rather than a hyphen — so `"Example Surname"` passes through intact and `"Example Surname-Realm"`
still splits correctly. **The existing realm-stripping logic is not broken by surnames.**

**But 70009 broke the other side of that comparison.** The sender on `CHAT_MSG_ADDON` is still the
whole joined name (`Receiving data from Kalden Selwyn`, live) — while `UnitName("player")` read
naively is now only the first half, so the self-echo check stopped matching and a client processed
its own broadcasts. Our own name has to come from the adapter, not from `UnitName` directly.

Still **unverified**: what `sender` contains for a *cross-realm* whisper. And note that
`Core.lua:1343` strips any realm suffix and `Core.lua:1363` then uses that stripped value as the
reply target — correct for the self-echo comparison, wrong as a routing address. See
`docs/SYNC-DISCOVERY.md`.

The residual risk is narrower than the plan assumed: two characters can share a *first* name, but
the full name including surname still looks unique. Names are keys only for peer watermarks and
whitelist matching, and those use the full string.

### RESOLVED — cross-account whisper test, two accounts online

```
sender side:    whisper PING -> "Example Surname"          sent
                RECV prefix=ASPROBE channel=WHISPER
                     sender="Example Surname"  text="PONG|Example Surname"

receiver side:  RECV prefix=ASPROBE channel=WHISPER
                     sender="Second Surname"   text="PING|Second Surname"
                replied PONG to sender string exactly as received
```

Three answers, all favourable:

1. **A whisper target containing a space routes.**
   `C_ChatInfo.SendAddonMessage(prefix, msg, "WHISPER", "Example Surname")` was delivered.
2. **`CHAT_MSG_ADDON` `sender` is the FULL name including the surname, space-separated, with no
   realm suffix** (same-realm): `sender="Second Surname"`. Not the first name, not hyphenated.
3. **The round trip works** — replying to the `sender` string verbatim also routed, so the string
   the event hands you is directly usable as a whisper target.

**`SendAddonMessage` returns a result code, not a boolean** (API docs, 70009):
`Enum.SendAddonMessageResult` - `0 Success`, `3 AddonMessageThrottle` (the server's per-prefix
throttle refused it), `8 ChannelThrottle`, `12 TargetOffline`, and nine more. A throttled message
is **not sent**. ChatThrottleLib v24 ignored the return and counted it as sent, so a sync chunk
could vanish and surface as "chunks missing" and a resync; v32 (bundled since the CTL upgrade PR)
retries throttled queues every 0.35 s - `tests/test_ctl.lua` runs the real library against it.
**Unmeasured:** whether `TargetOffline` comes back *synchronously* for an offline or
other-faction whisper target (it would replace parsing "No player named"), or only the async
system message does. Addon whispers do not cross factions (measured, 70124).

The global `SendChatMessage` exists only as a deprecated alias (`Blizzard_DeprecatedChatInfo`);
`C_ChatInfo.SendChatMessage` is the real one. WoW's `xpcall` passes extra arguments through, unlike
stock Lua 5.1 - the test stubs model that.

**The sync design survives unmodified.** `PeerShort()` splits on `-` to strip a realm; the sender
string contains a space and no hyphen, so it passes through intact, and the resulting watermark /
whitelist key is the *full* name — which is unique even when two characters share a first name.
No redesign needed.

Cross-realm (`"Name Surname-RealmName"`) is untested, but `PeerShort` would strip the suffix
correctly by inspection.

### But two-word names DO break the slash parser

`Core.lua:1845`:
```lua
local cmd, target = args:match("^(%S+)%s+(%S+)$")
if not cmd then cmd = args:match("^(%S+)$") end
```
`(%S+)` captures a single whitespace-free token, and the pattern is anchored at both ends. So
`/alts sync Second Surname` is three tokens, matches **neither** pattern, leaves `cmd = ""` and the
command **silently does nothing**. Same for `/alts whitelist <name>`.

Fix: capture the rest of the line and trim —
```lua
local cmd, target = args:match("^(%S+)%s+(.+)$")
```
Every place that accepts a character name from user input needs the same treatment.

---

## Skills — a STRUCT, not a tuple

**This contradicts the plan.** The plan said to verify tuple positions 1/2/4/7. There is no tuple:

```
C_SkillInfo.GetNumSkillLines()  ->  15
C_SkillInfo.GetSkillLineInfo(2) ->  {
    name="Holy", isHeader=false, rank=1, maxRank=1, skillID=594,
    skillLineCategoryID=7, parentSkillLineID=0, description="",
    modifier=0, minLevel=0, isCollapsed=false, isAbandonable=false,
    costType=0, rankCost=0, stepCost=0, tempPoints=0
}
```

`Scanner.lua:578` —
`local skillName, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)` — must become struct
field access. A same-name alias would have yielded **empty professions with no error**, exactly the
failure the probe existed to catch.

The list includes headers (`isHeader=true`) interleaved with entries, same as Classic. Languages
carry `rank=300, maxRank=300`.

**Weapon/defense `maxRank` scales with level** (5 x level): at level 1 it was `5`, at level 3 `15`.
So a profession/skill column must read `maxRank` per row rather than assuming a cap — and the
TBC-era hardcoded `375` in `RowRenderer.lua:1053,1064` is wrong twice over (Vanilla caps at 300,
and skill maxima are dynamic).

**Every profession is listed TWICE** (measured 1.60.1.70205, owner, three characters, #177): a base
line and a 29xx line under the same name, in either order, both with the same `rank` and `maxRank`.
The ranks stay equal past the first tier too: Skinning 393 and 2947 were both `82 150`. Leatherworking
is 165/2945.

```
6 Enchanting 333 3 75      7 Enchanting 2940 3 75
8 Tailoring 2948 32 75     9 Tailoring 197 32 75      (the 29xx line first here)
Cooking 185/2939, First Aid 129/2942, Fishing 356/2943, Herbalism 182/2944
Comprehension 3012 7 45    (a Forever skill, not a profession)
```

The base IDs are the Professions plugin's `LINES` (171, 164, 333, …). Matching by NAME counted each
profession twice, so `prof1`/`prof2` held one profession and lost the other. It also matches nothing on
a non-English client. `ScanSkills` keys on the base `skillID`. Riding (762) was not measured, because no
character had it.

---

## Professions

```
GetProfessions()  ->  nil × 7        (character has no professions)
C_TradeSkillUI.GetAllProfessionTradeSkillLines()
   ->  {164, 165, 171, 182, 186, 197, 202, 333, 393, 2933, 2934, 2937, 2938,
        2940, 2941, 2944, 2945, 2946, 2947, 2948}
```

The low IDs are the familiar Vanilla skill lines (164 Blacksmithing, 165 Leatherworking,
171 Alchemy, 182 Herbalism, 186 Mining, 197 Tailoring, 202 Engineering, 333 Enchanting,
393 Skinning). The `29xx` block is Retail-era.

### Measured with professions — 1.60.1.70124, 2026-09-29 (`/asprof`, `Tools/AltStableProbe/Professions.lua`)

Two characters: Tailoring 60 / Enchanting 75 / First Aid / Fishing / Cooking, and Leatherworking 33
/ Skinning 82 / First Aid / Fishing / Cooking. Snapshots taken one second after each trade-skill
event; the raw log is `AltStableProbeDB.prof` / `.profEvents`.

- **`GetProfessions()` works** on a character that has some: spellbook indices, and
  `GetProfessionInfo(i)` returns the base skill line in position 7 (197, 333, 129, 356, 185, 165,
  393). The earlier `nil × 7` was a character with none.
- **`GetAllProfessionTradeSkillLines()` is NOT the character's professions.** It returns the same
  20 lines (including two `Test Profession [DNT]`) on both characters, every one at `0/0`. Never
  read ownership from it.
- **Nothing is readable with the window closed.** `GetAllRecipeIDs()` returns an empty table and
  `GetBaseProfessionInfo()` a zeroed struct (`professionID = 0`) until a profession window opens.
- **After closing, the last source is RETAINED.** One second after `TRADE_SKILL_CLOSE` the recipe
  list and `GetBaseProfessionInfo()` still describe the profession just closed. A scan must be
  bounded by SHOW … CLOSE; a read after CLOSE would file the old list under whatever is asked.
- **Recipe IDs are spell IDs, and they are Wowhead's.** 2149 Handstitched Leather Boots, 2881 Light
  Leather, 2538 Charred Wolf Meat; `GetProfessionInfoByRecipeID(2329)` answers "Alchemy" on a
  character without Alchemy.
- **`GetProfessionInfoByRecipeID` names the CHILD line.** For 2329 it returns `professionID = 2937`
  with `parentProfessionID = 171`. `GetBaseProfessionInfo()` in an open window returns the base
  line (165, 185, 393). Resolve a recipe to its profession through `parentProfessionID`.
- **`GetAllRecipeIDs()` includes unlearned recipes**, and far more than Vanilla had: 592 for
  Leatherworking (12 learned), 132 for Cooking (7), 3 for Skinning (1). `GetFilteredRecipeIDs()`
  follows the window's filters (12 / 7 / 1 here, i.e. learned-only) and is not a completeness
  source. `GetRecipeInfo` returned no nil for any of the 727 IDs.
- **`GetRecipeInfo` fields**: `recipeID, name, learned, icon, hyperlink` (the product),
  `categoryID, skillLineAbilityID, relativeDifficulty, maxTrivialLevel, numSkillUps, craftable,
  disabled, favorite, isEnchantingRecipe, isGatheringRecipe, isDummyRecipe, isRecraft,
  isSalvageRecipe, supportsQualities, itemLevel, canSkillUp, firstCraft, hasSingleItemOutput,
  alwaysUsesLowestQuality, canCreateMultiple, supportsCraftingStats`.
- **Gathering professions have recipes on Forever.** Skinning: *Camp Chair* (1229517). Cooking:
  *Basic Campfire* (1229737), *Iron Oven* (1263067, unlearned). New Forever camp crafting.
- `GetRecipeSourceText(1263067)` returned nil.
- **Event order on opening a window**, all within about 60 ms: `TRADE_SKILL_SHOW`,
  `DATA_SOURCE_CHANGING`, `LIST_UPDATE`, `DATA_SOURCE_CHANGED`, `LIST_UPDATE` ×2. The list is
  complete by the time the snapshot one second later runs. Switching to another profession
  repeats the whole sequence. `TRADE_SKILL_CLOSE` fires **twice** per close, and also fired without a SHOW
  on the first character. Suspected cause, not yet measured: Forever has a **Professions overview
  window** (hammer icon, one tab per profession down its right edge, every profession with a
  "Camping" category - even Fishing and First Aid), and opening or closing that overview is not a
  trade-skill window of its own.
- `TRADE_SKILL_DETAILS_UPDATE`, `NEW_RECIPE_LEARNED` and `SKILL_LINES_CHANGED` registered without
  error. `SKILL_LINES_CHANGED` fired at each login.

Not yet measured: `NEW_RECIPE_LEARNED` (no recipe was learned while the probe listened),
`GetRecipeCooldown` (no cooldown recipe known).

### A recipe's reagents from the window: `GetRecipeSchematic` (1.60.1.70959, 2026-11-17, #348)

With the Alchemy window open, for Elixir of Lion's Strength (2329, learned), printing each
`reagentSlotSchematics` slot's `reagentType, quantityRequired, required, #reagents, reagents[1].itemID`:

```
/run local s=C_TradeSkillUI.GetRecipeSchematic(2329,false) for _,r in ipairs(s.reagentSlotSchematics) do local g=r.reagents[1] print(r.reagentType,r.quantityRequired,r.required,#r.reagents,g and g.itemID) end
1 1 true 1 2449
1 1 true 1 765
1 1 true 1 3371
```

The Retail struct, filled for a Classic-style recipe: one slot per reagent, each Basic
(`Enum.CraftingReagentType` 1), required, one item, and the count in `quantityRequired`. It matches
`RecipeData.lua` (`2449,1,765,1,3371,1`, from `SpellReagents`). The Professions plugin reads it for
learned recipes while the window is open, and keeps the window's amounts where they differ.

Not measured: the call with the window closed, for an unlearned recipe, and a recipe with optional
or alternative reagents. The plugin doesn't need the first two, and the reader leaves out
anything that isn't a required Basic slot with one item.

---

## Talents: one trait tree per class, with the classic trees as groups (measured, 1.60.1.70938, #273)

Measured 2026-11-13 with `/fp steps as talents` (`Tools/AltStableProbe/Talents.lua`) on a level 10
druid and a level 25 mage. The legacy talent-tab API (`GetNumTalentTabs`, `GetTalentTabInfo`) is gone.
Blizzard's own frame (`Blizzard_PlayerSpells/Camelot/ClassTalents`) reads the talents through
`C_Traits`, and so can we:

- **One tree per class.** Each class has a single spec ID (1482 mage, 1484 druid, ... 1491 warrior),
  and `PlayerUtil.GetCurrentSpecID()` returns it. `C_ClassTalents.GetTraitTreeForSpec(specID)` gives
  the class's tree (druid 1089, mage 1112).
- **The three classic trees are node groups.** `C_Traits.GetGroupDisplayInfoByTreeID(treeID)` returns
  three `{ groupID, displayName, icon, orderIndex, skillLineID, treeID }`, in display order
  ("Balance", "Feral Combat", "Restoration"; "Arcane", "Fire", "Frost").
- **Points per tree.** `C_Traits.GetGroupCurrencyInfo(configID, groupIDs)` gives each tree's points as
  `currencyInfos[1].spent`. **A tree with no points spent has no entry, so read a missing entry as 0.**
  The values matched the talent frame (owner, by eye).
- **Dual spec is two configs.** `C_SpecializationInfo.GetCombatConfigIDForSpecGroup(1 | 2)`. Both
  characters had one spec group (`GetNumSpecGroups()` 1), so the second group is unmeasured.
- **Every node is readable.** `C_Traits.GetTreeNodes(treeID)` lists 52 (druid) or 53 (mage) nodes, all
  visible. `GetNodeInfo(configID, nodeID)` gives `posX`/`posY`, `ranksPurchased`, `maxRanks` and
  `visibleEdges`. A node's `groupIDs` holds more groups than its tree (the mage's ranks spread over
  four group IDs), so add up a tree's points from the group currency, not from the nodes.
- **A whole build is one short string.** `C_Traits.GenerateImportString(configID)` returned 36
  characters (druid, 1 point) and 39 (mage, 16 points). `C_Traits.GetLoadoutSerializationVersion()`
  is 2.
- **Blizzard's frame shows a stored build, any class.** Called from addon code out of combat,
  `PlayerSpellsUtil.InspectLoadout(specID .. ":" .. level .. ":" .. importString)` opens the talent
  frame as "Linked Talents (Druid Druid)", read-only, with that build's trees and points. It worked
  for the druid's own build, and for the druid's build viewed from the mage. Nothing was blocked
  (`ADDON_ACTION_BLOCKED` / `FORBIDDEN` never fired), and the player's own frame (N) was normal
  afterwards. This is the path a talent-build chat link takes.
- **Readable at login.** At `PLAYER_LOGIN` (and entering the world, +2 s, +10 s) the active config and
  its points were already there. `PLAYER_TALENT_UPDATE`, `TRAIT_TREE_CHANGED` and
  `TRAIT_CONFIG_LIST_UPDATED` fire before `PLAYER_LOGIN`.
- **Not measured:** the events when a point is spent or the spec group changes (the step was skipped),
  and a second spec group.

## Merchant's Favor: currency 3402, read as a struct (measured, 1.60.1.70938, #270)

Measured 2026-11-13 with `/dump C_CurrencyInfo.GetCurrencyInfo(3402)` (the ID from Wowhead's search,
"Merchant's Favor", type currency) on a character holding none. One table, Retail's shape:
`name = "Merchant's Favor"`, `currencyID = 3402`, `quantity = 0`, `iconFileID = 135725`, `quality = 2`,
`isAccountWide = false` (each character has its own), `discovered = false`, `maxQuantity = 0`,
`canEarnPerWeek = false`. The description names the Durotar Supply and Logistics and the Azeroth
Commerce Authority. A nonzero `quantity` and the update event are unmeasured; AltStable reads it at
the scan and on `CURRENCY_DISPLAY_UPDATE` (with the currency ID, or nil for a full refresh).

## Build 1.60.1.69977 (2026-09-22) — API unchanged, #23 still broken (fixed two builds later, in 70009)

The client bumped from 69913 (built Sep 17) to 69977 (built Sep 22). The dump was regenerated
(`forever-api-1.60.1.69977.md`) and compared section by section against 69913:

**No change to the documented API.** Documented functions, documented events, enums and
structures, widget methods and namespace functions are byte-identical sets. The only differences
in the artifact are other addons' globals picked up by the `_G` walk (whatever was loaded when the
dump ran), which is why those two sections are not comparable between runs.

Re-measured in game on 69977, all unchanged:

```
GetMaxPlayerLevel()            -> 60
UnitXPMax("player")            -> 14400      (positive below the cap)
GetXPExhaustion()              -> 2020       (a number while rested; nil when not)
Enum.BagIndex.Keyring          -> -1
C_Reputation.GetNumFactions()  -> 9
type(TooltipDataProcessor)     -> "table"
```

**SavedVariables still do not load (#23).** The probe on a fresh launch: account-wide table
arrived NO, per-character NO, launches recorded before this one 0 — after previous sessions had
written the file. So the blocker survives this build; nothing an addon writes is read back.

---

## Build 1.60.1.70009 (2026-09-24) — **SavedVariables load. #23 is fixed.**

The blocker that shaped every testing assumption in this repo is gone. First login on the new
build, with the previous session's files untouched on disk:

```
[probe] SavedVariables (account) LOADED - previous loadCount=1
[probe] SavedVariablesPerCharacter LOADED - previous loadCount=1
[probe] SavedVariablesMachine first ever run - not loaded
[probe] account #2 / per-character #2 / machine #1
[AltStable dev] kept 2 saved sync peer(s) for Morvellan - the whitelist loaded from disk
```

A real test, not a `/reload`: the client was **shut down for the patch** and relaunched, and the
files on disk were written at 10:56 that morning by build 69977. Both scopes an addon actually
uses — `SavedVariables` and `SavedVariablesPerCharacter` — came back, and the whitelist inside
`AltStableConfig` was live in the session.

`SavedVariablesMachine` still reports "first ever run". It is Blizzard-only scope and AltStable
does not use it; the probe watches it for completeness. Not worth chasing.

What this unblocks: cross-session data (the whole point of the addon), `accountNumber` and the
whitelist staying set, delta sync against a watermark that survives, and every deferred item that
was waiting on "we cannot verify this until data persists".

### API diff, 69977 → 70009

Nothing AltStable uses changed. Widget methods are identical (7530). The rest:

**Namespace functions 5401 → 5417 (+18 / −2)** — the artifact's own counts. Three of those lines
are `Constants`, `Enum` and `MathUtil` placeholders ("no function members"), present in both
builds, so a script that counts only `Namespace.Member` lines sees 5398 → 5414 and the same delta.
All eighteen, since a partial list is how a "nothing to see here" becomes wrong later:

- `C_Flyout.FlyoutHasSpell` / `GetFlyoutID` / `GetFlyoutInfo` / `GetFlyoutSlotInfo` /
  `GetFlyoutTexture` / `GetNumFlyouts`
- `C_SocialRestrictions.AcknowledgeAgeVerificationRestriction` / `IsAgeVerificationRestricted` /
  `IsAgeVerificationRestrictedMinor`
- `C_GameRules.GetForeverExperiencePreset` / `SetForeverExperiencePreset` — these **replace**
  `SelectClassicExperiencePreset` / `SelectModernExperiencePreset`, the only two removals
- `C_Trainer.GetCategorizeTrainerUI` / `SetCategorizeTrainerUI`,
  `C_UnitAuras.GetRefreshCarryOverDuration`, `C_BattleNet.SetBlocked`,
  `C_FriendList.GetWhoRaceFilters`, `C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator`,
  `GameEvent.HandleAlertAgeVerificationRestricted`

**Enums and structures 792 → 797.** Five new: `Enumeration ForeverExperiencePreset`,
`Structure FlyoutInfo`, `Structure FlyoutSlotInfo`, `Structure SendWhoFilters`,
`Structure WhoFilter`. Three gained a field in place, which a name-only diff misses entirely:
`FrameTutorialAccount` (+`Reserved1`), `VoiceChatStatusCode`
(+`PlayerVoiceChatAgeVerificationRestricted`), `EditModeLayoutInfo`
(+`optional interfaceStyle:InputDeviceInterfaceType`).

**Events 1802 → 1805**: `ALERT_AGE_VERIFICATION_RESTRICTED`, `GLOBAL_REGION_MOUSE_DOWN`,
`GLOBAL_REGION_MOUSE_UP`. `LFG_LIST_SHOW_SEARCH` also gained a `showAllLevelRanges:bool` payload
field — same trap as the structures, so diff the section BODIES, not just the names.

The 22 `C_LocaleContext.*` entries now document as bare globals (`CompareStrings`, `FormatDate`,
`ToLower`, …). A documentation reshuffle, not a removal — nothing here calls them. Two other
apparent newcomers are the same effect: `C_AdventureMap`'s member set is byte-identical between
the builds, and `C_PvP.GetArenaOpponentSpec` existed on 69977 as a global. Both merely entered the
*documented* section.

`C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator` is the one to remember: Forever surnames are
this project's recurring edge (whitelist entries are two words, `strsplit` on names, peer keys), so
there is now a client function for the separator instead of guessing at it.

Re-measured in game on 70009, all unchanged:

```
GetMaxPlayerLevel()            -> 60
UnitXPMax("player")            -> 5400       (positive below the cap)
GetXPExhaustion()              -> 764        (a number while rested; nil when not)
Enum.BagIndex.Keyring          -> -1
C_Reputation.GetNumFactions()  -> 5
type(TooltipDataProcessor)     -> "table"
```

**Still unverified on this build:** whether CVars persist (they did not through 69977 — see the
camera CVars, #25) and whether secret values behave the same on a PvP realm. Neither was
re-measured here.

---

## Builds 1.60.1.70058 (2026-09-25) and 70124 (2026-09-29) — API unchanged, persistence holds

Both were dumped (`forever-api-1.60.1.70058.md`, `forever-api-1.60.1.70124.md`) and compared with
`Compare-Dumps.ps1` (now shared, in `C:\Projects\WoW\References\Tools\ForeverAPIDump\`):

```
70009 -> 70058   documented functions, events, tables, widget methods, namespace functions: no change
70058 -> 70124   no change in any of the five (6596 / 1805 / 797 / 7530 / 5417)
```

The `_G`-walk sections moved only by other addons' globals (Attune, Priestly, RaidProbe,
RXPGuides), as on every previous build.

**Behaviour**, the RUNBOOK step-3 line: `60 19400 6966 -1 7 table` on 70058 and
`60 16000 16540 -1 9 table` on 70124 (a different character), all as expected.

**Persistence on 70124**, checked from disk and from the process rather than from chat:
`WowB.exe` started at 22:13:46. The old process last wrote AltStableProbe's account store at 22:13:42
with `loadCount = 333`. The first login of the new process (22:14:18) wrote 334, so it read 333 back
after a genuine full exit. The per-character store (Kalden-Selwyn) was at 51 in the new process,
where an unloaded store would restart at 1.

The 70058 persistence attempt did not count: both of its "relaunches" were `/reload`s, four seconds
between the write and the next load. Tell them apart by the game process's start time
(`Get-Process WowB`), with the timestamps only as a hint - never by a counter going up. A `[Probe] … launch #1` line is **PriestlyProbe**, another project's
probe, and says nothing about AltStable.

`MEASURED_ON_BUILD` went from 70009 straight to 70124. 70058 was measured but never bumped to.

---

## Build 1.60.1.70170 (2026-10-01) — four small API changes, none we use; persistence holds

Dumped (`forever-api-1.60.1.70170.md`) and compared with `Compare-Dumps.ps1` against 70124:

```
Documented functions  +3 -1   + C_Spell.GetItemCooldown(itemID) -> SpellCooldownInfo
                              + UnitUsesAmmo(unit) -> bool
                              ~ C_PlayerInfo.GetName -> name is no longer optional
Documented events     +1      + PLAYER_PVP_FLAG_CHANGED -> isPvpFlagged
Documented tables     no change (797)
Widget methods        no change (7530)
Namespace functions   +1 -1   + C_Spell.GetItemCooldown, - GameEvent.HandleShardTransferImminentEvent
```

Nothing AltStable calls is among them (`C_PlayerInfo.GetName` appears only in the probe).

**Behaviour**, the RUNBOOK step-3 line: `60 19400 13684 -1 7 table`, all as expected.

**Persistence on 70170**, from disk and the process: `WowB.exe` started at 20:24:55, after the
client update. AltStableProbe's account `loadCount` went 413 (`.bak`) -> 414 within that process; a
store not read back at its first login would have restarted at 1. AltStable's own config came back
too (`rosterPets = true`).

## Build 1.60.1.70205 (2026-10-03) — API unchanged

Dumped (`forever-api-1.60.1.70205.md`, client built Oct 2 2026) and compared with
`Compare-Dumps.ps1` against 70170:

```
Documented functions - no change (6598)
Documented events - no change (1806)
Documented tables - no change (797)
Widget methods - no change (7530)
Namespace functions - no change (5417)
Documented surface identical.
```

The `_G`-walk sections moved only by other addons' globals (+1 -6 global functions, +229 -137
namespace candidates), as on every build.

**Behaviour**, the RUNBOOK step-3 line: `60 16000 24000 -1 9 table`, all as expected.

**Persistence** was not re-run: it is no longer a per-build step (#23 fixed in 70009, held on 70124
and 70170), and nothing looked lost on 70205. The v0.7.0-beta work was tested in game on this build,
across full client restarts.

## Build 1.60.1.70235 (2026-10-05) — API unchanged

Dumped (`forever-api-1.60.1.70235.md`, client built Oct 5 2026) and compared with
`Compare-Dumps.ps1` against 70205:

```
Documented functions - no change (6598)
Documented events - no change (1806)
Documented tables - no change (797)
Widget methods - no change (7530)
Namespace functions - no change (5417)
Documented surface identical.
```

The `_G`-walk sections moved only by other addons' globals (+10 -1 global functions, +140 -72
namespace candidates), as on every build. Nothing the embedded libraries rely on moved either:
LibShowcase's StaticPopup/SetUIVisibility/camera CVars and prompt events, LibAccountSync's
Battle.net game-data calls and LibGlass's texture API are all in the identical documented surface,
so their "measured on 70205" findings carry over.

**Behaviour**, the RUNBOOK step-3 line: `60 400 226 -1 5 table`, all as expected (a low-level
character: a small XP bar and few factions met).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost on 70235.

---

## Build 1.60.1.70245 (2026-10-06) — API unchanged

Dumped (`forever-api-1.60.1.70245.md`, client built Oct 5 2026, like 70235) and compared with
`Compare-Dumps.ps1` against 70235:

```
Documented functions - no change (6598)
Documented events - no change (1806)
Documented tables - no change (797)
Widget methods - no change (7530)
Namespace functions - no change (5417)
Documented surface identical.
```

Global functions did not move at all (6146); namespace candidates moved +29 -11, other addons'
globals as on every build. The embedded libraries' findings carry over, as on 70235.

**Behaviour**, the RUNBOOK step-3 line: `60 400 nil -1 5 table`, all as expected (`nil`: the
character was not rested).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

---

## Build 1.60.1.70291 (2026-10-08) — voice chat / Discord retyped, none we use

Dumped (`forever-api-1.60.1.70291.md`, client built Oct 7 2026) and compared with
`Compare-Dumps.ps1` against 70245:

```
Documented functions - +25 -19   C_VoiceChat.* ids number -> VoiceChatID; C_Discord DiscordID ->
                                 DiscordMemberOpaqueID; + C_Discord.IsVoiceEnabled,
                                 + C_VoiceChat.Get/Set/RestoreActiveVoiceProvider,
                                 ~ C_VoiceChat.Login(optional channelType);
                                 + GetGlancingBlowChance / GetGlancingBlowPenalty
Documented events - +25 -21      VOICE_CHAT_* payload ids number -> VoiceChatID;
                                 + VOICE_CHAT_ACTIVE_VOICE_PROVIDER_CHANGED, _DISCORD_SETTINGS_UPDATED,
                                   _VOICE_PROVIDER_CHANGED, _VOICE_PROVIDERS_AVAILABLE_CHANGED
Documented tables - +6 -5        + Enum VoiceProviderID { Legacy, Discord }; VoiceChatChannel /
                                 VoiceChatMember ids retyped; LfgEntryData / LfgListingCreateData /
                                 LfgSearchResultData gain voiceMode
Widget methods - no change (7530)
Namespace functions - +4 -0      the four new functions above
```

Nothing AltStable, its stubs or its embedded libraries call is among them (no `.lua` hit for
`C_VoiceChat`, `C_Discord`, `VOICE_CHAT`, the LFG structures or `GetGlancingBlow*`). The `_G`-walk
sections moved by other addons' globals as usual (+169 -8 global functions, +458 -263 namespace
candidates).

**Behaviour**, the RUNBOOK step-3 line: `60 8800 2340 -1 5 table`, all as expected.

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

---

## Build 1.60.1.70334 (2026-10-09) — API unchanged

Dumped (`forever-api-1.60.1.70334.md`, client built Oct 9 2026) and compared with
`Compare-Dumps.ps1` against 70291:

```
Documented functions - no change (6604)
Documented events - no change (1810)
Documented tables - no change (798)
Widget methods - no change (7530)
Namespace functions - no change (5421)
Global functions - +1 -155 (walks _G: addon noise, not listed)
Namespace candidates - +67 -328 (walks _G: addon noise, not listed)

Documented surface identical.
```

**Behaviour**, the RUNBOOK step-3 line: `60 400 104 -1 9 table`, all as expected.

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

---

## Build 1.60.1.70338 (2026-10-10) — API unchanged

Dumped (`forever-api-1.60.1.70338.md`, client built Oct 9 2026) and compared with
`Compare-Dumps.ps1` against 70334:

```
Documented functions - no change (6604)
Documented events - no change (1810)
Documented tables - no change (798)
Widget methods - no change (7530)
Namespace functions - no change (5421)
Global functions - +35 -0 (walks _G: addon noise, not listed)
Namespace candidates - +247 -66 (walks _G: addon noise, not listed)

Documented surface identical.
```

**Behaviour**, the RUNBOOK step-3 line: `60 10100 2370 -1 5 table`, all as expected.

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

---

## Build 1.60.1.70374 (2026-10-13) — API unchanged

Dumped (`forever-api-1.60.1.70374.md`, client built Oct 12 2026) and compared with
`Compare-Dumps.ps1` against 70338:

```
Documented functions - no change (6604)
Documented events - no change (1810)
Documented tables - no change (798)
Widget methods - no change (7530)
Namespace functions - no change (5421)
Global functions - +7 -35 (walks _G: addon noise, not listed)
Namespace candidates - +262 -33 (walks _G: addon noise, not listed)

Documented surface identical.
```

**Behaviour**, the RUNBOOK step-3 line: `60 2800 16 -1 8 table`, all as expected.

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

---

## Build 1.60.1.70450 (2026-10-16) — mail, SD/HD and level-up retyped, none we use

**1.60.1.70425** (client built Oct 14 2026) came between: dumped by another project's session
(`forever-api-1.60.1.70425.md`) but never measured here, so this compares across it.

Dumped (`forever-api-1.60.1.70450.md`, client built Oct 15 2026) and compared with
`Compare-Dumps.ps1` against 70374, the last build measured here:

```
Documented functions - +16 -3    - C_GamepadTargeting.HasReticleHoverTarget;
                                 C_SecureTransfer.GetMailInfo -> GetMailSendInfo / GetMailReceiveInfo,
                                   + TakeMailMoney, ShouldShowTradeRMTWarning;
                                 ~ C_GameRules.SetSDHDToggleValue(setToSD, + usageLocation);
                                 + C_AuctionHouse.GetItemKeySampleLink,
                                   C_BattleNet.AreRealIDFriendsEnabled / GetFriendLevelFromInviteText,
                                   C_ExternalEventURL.CanShow, C_Tutorial.SendTutorialStartButtonTelem,
                                   GetCreditsDisplayInfo, GetCursorCenterPosition, IsCursorVisible,
                                   GetOffhandHitModifier, GetPetCritChance, GetPetDodgeChance
Documented events - +6 -2        EXTERNAL_EVENT_LAUNCH_URL_FAILED -> _RESULT (result:bool);
                                 PLAYER_LEVEL_UP gains a trailing spiritDelta;
                                 + EXTERNAL_EVENT_URL_CHANGED, MAIL_OPEN_ALL_CANCELED,
                                   SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY, SHARD_TRANSFER_CANCELLED
Documented tables - +6 -3        MailInfo -> MailSendInfo / MailReceiveInfo; GroupBuffItem gains
                                 displaySpellID; PVPScoreInfo gains gender;
                                 + Enum SdToggleUsageLocationUI, Structure CreditsDisplayInfo
Widget methods - no change (7530)
Namespace functions - +5 -1      the new namespace functions above; - HasReticleHoverTarget
Global functions - +17 -9 (walks _G: addon noise, not listed)
Namespace candidates - +363 -559 (walks _G: addon noise, not listed)
```

Nothing AltStable, its stubs or its embedded libraries call is among them (no `.lua` hit for any
changed name). `PLAYER_LEVEL_UP` is registered only by the probe's events check, and its new
argument comes last, so no earlier position moves.

**Behaviour**, the RUNBOOK step-3 line: `60 16000 10744 -1 5 table`, all as expected.

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

## Build 1.60.1.70790 (2026-11-05) — experience preset split, title icons gain subIcon, none we use

**1.60.1.70532** (client built Oct 20 2026) came between: dumped (`forever-api-1.60.1.70532.md`)
but never measured here, so this compares across it.

Dumped (`forever-api-1.60.1.70790.md`, client built Nov 3 2026) and compared with
`Compare-Dumps.ps1` against 70450, the last build measured here:

```
Documented functions - +8 -4     C_GameRules.SetForeverExperiencePreset -> ...PreLogin / ...PostLogin;
                                 ~ C_Texture.GetTitleIconTexture / IsTitleIconTextureReady /
                                   SetTitleIconTexture (+ optional subIcon);
                                 + C_ActionBar.IsHighestSpellRank, C_BattleNet.GetDefaultTitleWhisperTarget,
                                   C_PetInfo.IsPetOrderMoveToPending
Documented events - +2 -0        + PET_ORDER_MOVE_TO_PENDING_CHANGED, SETTINGS_HEADER_TEXT_UPDATE
Documented tables - +3 -3        ForeverExperiencePreset: Modern -> Enhanced;
                                 SubscriptionInterstitialType gains SubscriptionPeriod;
                                 BNetGameAccountInfo gains a trailing optional subIcon
Widget methods - no change (7530)
Namespace functions - +8 -1      the new functions above, C_Seasons.GetActiveSeason / HasActiveSeason
                                 (new since 70450, undocumented),
                                 ChatFrameUtil.GetCharacterWhisperTargetIfTitleFriend;
                                 - SetForeverExperiencePreset
Global functions - +52 -103 (walks _G: addon noise, not listed)
Namespace candidates - +1291 -472 (walks _G: addon noise, not listed)
```

Nothing AltStable, its stubs or its embedded libraries call is among them (no `.lua` hit for any
changed name). `BNetGameAccountInfo` is what `C_BattleNet.GetGameAccountInfoByID` / `ByGUID`
return, and its new field is an optional addition, so no reader of the existing fields changes.

**Behaviour**, the RUNBOOK step-3 line: `60 10100 72 -1 7 table`, all as expected.

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

## Build 1.60.1.70862 (2026-11-07) — API unchanged

Dumped (`forever-api-1.60.1.70862.md`, client built Nov 6 2026) and compared with
`Compare-Dumps.ps1` against 70790:

```
Documented functions - no change (6621)
Documented events - no change (1816)
Documented tables - no change (801)
Widget methods - no change (7530)
Namespace functions - no change (5432)
Global functions - no change (6117) (walks _G: addon noise, not listed)
Namespace candidates - +95 -48 (walks _G: addon noise, not listed)

Documented surface identical.
```

**Behaviour**, the RUNBOOK step-3 line: `60 17700 nil -1 13 table`, all as expected (`nil`: not
rested).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

## Build 1.60.1.70888 (2026-11-10) — party invite gains isCrossShard, none we use

Dumped (`forever-api-1.60.1.70888.md`, client built Nov 9 2026) and compared with
`Compare-Dumps.ps1` against 70862:

```
Documented functions - no change (6621)
Documented events - +1 -1        ~ PARTY_INVITE_REQUEST gains isCrossShard:bool after
                                   isNativeRealm (the later payload values shift one place)
Documented tables - no change (801)
Widget methods - no change (7530)
Namespace functions - no change (5432)
Global functions - +160 -1 (walks _G: addon noise, not listed)
Namespace candidates - +123 -22 (walks _G: addon noise, not listed)
```

Past the addon names, the `_G` walk adds `GetPartyInviteString` and drops
`ShouldShowBattlePetIcon`. Nothing AltStable, its stubs or its embedded libraries use is among
them (no `.lua` hit under `C:\Projects\WoW` for any of the three names).

**Behaviour**, the RUNBOOK step-3 line: `60 400 80 -1 5 table`, all as expected (a level-1
character, rested).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

## Build 1.60.1.70938 (2026-11-12) — HasNoReagentCost, transmog slot state gains an option, none we use

Dumped (`forever-api-1.60.1.70938.md`, client built Nov 12 2026) and compared with
`Compare-Dumps.ps1` against 70888:

```
Documented functions - +3 -2     + C_TradeSkillUI.HasNoReagentCost(recipeID) -> hasNoReagentCost
                                   ~ C_TransmogOutfitInfo.Get/SetSecondarySlotState gain
                                     option:TransmogOutfitSlotOption after slot
Documented events - no change (1816)
Documented tables - no change (801)
Widget methods - no change (7530)
Namespace functions - +1 -0      + C_TradeSkillUI.HasNoReagentCost
Global functions - +31 -0 (walks _G: addon noise, not listed)
Namespace candidates - +226 -79 (walks _G: addon noise, not listed)
```

Nothing AltStable, its stubs or its embedded libraries use is among them (no `.lua` hit under
`C:\Projects\WoW` for the three names outside Blizzard's own UI code). The `_G` walk's one new
name past the addon prefixes, `GetMinimapShape`, is another addon's (it defines it), not the
client's.

**Behaviour**, the RUNBOOK step-3 line: `60 5400 102 -1 8 table`, all as expected (rested).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

**Client tables.** SkillLineAbility, TradeSkillCategory and SpellReagents are saved at 70938
(`References\Forever\db`). Against 70888, TradeSkillCategory is unchanged and SkillLineAbility
changes only its trivial ranks (`TrivialSkillLineRankHigh` on 26 rows, `Low` on one), which the
recipe generator doesn't read.

The generator uses the newest build that has all three tables, and SpellReagents had only been
saved at 70532, so `RecipeData.lua` had been built from 70532's tables all along (the 70888
check above compared the wrong pair). Against 70532, two things the generator reads changed:
- Enchant Gloves - Holy Power (1213622) and Arcane Power (1213626) moved from Season of
  Discovery to Glove Enchants (by 70862), so they are recipes now;
- five Tailoring recipes take one more cloth (3758, 6688, 6693, 6695, 12079; SpellReagents).

`RecipeData.lua` is regenerated at 70938 from those and the cached Wowhead pages (nothing
fetched). From here, the tables are got again at every build and checked with
`gen-recipes.py --check --client-build <build>` (`docs/RUNBOOK.md`, "When the client updates"):
the API diff can't see them, as this build showed (#541, wow-dev-tools#100). First run at
1.60.1.71139 (2026-11-27): 2211 recipes, 0 added, 0 removed, 0 changed.

## Build 1.60.1.70959 (2026-11-17) — C_Mail.IsCODEnabled, none we use

Dumped (`forever-api-1.60.1.70959.md`, client built Nov 13 2026) and compared with
`Compare-Dumps.ps1` against 70938:

```
Documented functions - +1 -0     + C_Mail.IsCODEnabled() -> isCODEnabled:bool
Documented events - no change (1816)
Documented tables - no change (801)
Widget methods - no change (7530)
Namespace functions - +1 -0      + C_Mail.IsCODEnabled
Global functions - +8 -0 (walks _G: addon noise, not listed)
Namespace candidates - +52 -658 (walks _G: addon noise, not listed)
```

AltStable, its stubs and its embedded libraries (LibMailbox included) don't call it: no `C_Mail`
use at all outside Blizzard's own code.

**Behaviour**, the RUNBOOK step-3 line: `60 400 600 -1 5 table`, all as expected (a level-1
character, rested).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

**Client tables.** SkillLineAbility, TradeSkillCategory and SpellReagents are saved at 70959 and
are byte-identical to 70938's. `gen-recipes.py --check` against them: 2211 recipes, 0 added,
0 removed, 0 changed.

## Build 1.60.1.71037 (2026-11-20) — C_BattleNet.IsGameAccountOnSameRealm, none we use

Dumped (`forever-api-1.60.1.71037.md`, client built Nov 18 2026) and compared with
`Compare-Dumps.ps1` against 70959:

```
Documented functions - +1 -0     + C_BattleNet.IsGameAccountOnSameRealm(id:number) -> isOnSameRealm:bool
Documented events - no change (1816)
Documented tables - +1 -1        BNetGameAccountInfo gains hasRealmInfo:bool (after realmID); nothing else changes
Widget methods - no change (7530)
Namespace functions - +1 -0      + C_BattleNet.IsGameAccountOnSameRealm
Global functions - +12 -0 (walks _G: addon noise, not listed)
Namespace candidates - +705 -38 (walks _G: addon noise, not listed)
```

AltStable doesn't call `IsGameAccountOnSameRealm` or read `BNetGameAccountInfo` outside the
probe (`Tools\AltStableProbe\BNet.lua`, `Online.lua`, where a new field changes nothing). Both
additions look like the client side of the realm being hidden. The server hotfix of the same week
(2026-11-20, see "The realm is hidden" under the surname findings) made `GetRealmName()` return `""`
and `GetRealmID()` return `0`. The ruleset now comes from `C_GameRules` (#412).

**Behaviour**, the RUNBOOK step-3 line: `60 7600 10644 -1 5 table`, all as expected (a rested
character).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

**Test kit.** `tests\kit.pin` stays at build 70959: WowTestKit's 71037 data is in
Spotnick2/WowTestKit#102, not merged yet. Its lists differ from 70959's only by
`C_BattleNet.IsGameAccountOnSameRealm`, which AltStable doesn't call.

## Build 1.60.1.71091 (2026-11-25) — documented surface identical, nothing to adapt

Dumped (`forever-api-1.60.1.71091.md`, client built Nov 20 2026) and compared with
`Compare-Dumps.ps1` against 71037:

```
Documented functions - no change (6624)
Documented events - no change (1816)
Documented tables - no change (801)
Widget methods - no change (7530)
Namespace functions - no change (5435)
Global functions - +4 -25 (walks _G: addon noise, not listed)
Namespace candidates - +104 -781 (walks _G: addon noise, not listed)

Documented surface identical.
```

**Behaviour**, the RUNBOOK step-3 line: `60 80800 3910 -1 17 table`, all as expected (a rested
character).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

**Also measured on 71091** (#485's transmog probe, 2026-11-25): `ShowingHelm()` and
`ShowingCloak()` return false even with the helm and cloak drawn. The details are on #485.

**Test kit.** `tests\kit.pin` stays at build 70959: WowTestKit's 71091 data was still being made
when this was bumped. The documented lists are the same as 71037's.

## Build 1.60.1.71139 (2026-11-25) — documented surface identical, nothing to adapt

Dumped (`forever-api-1.60.1.71139.md`, client built Nov 24 2026) and compared with
`Compare-Dumps.ps1` against 71091:

```
Documented functions - no change (6624)
Documented events - no change (1816)
Documented tables - no change (801)
Widget methods - no change (7530)
Namespace functions - no change (5435)
Global functions - +28 -0 (walks _G: addon noise, not listed)
Namespace candidates - +73 -107 (walks _G: addon noise, not listed)

Documented surface identical.
```

**Behaviour**, the RUNBOOK step-3 line: `60 400 600 -1 5 table`, all as expected (a new, rested
character: 400 XP to its next level, 5 factions met).

**Persistence** was not re-run: it is no longer a per-build step, and nothing looked lost.

**Test kit.** `tests\kit.pin` stays at build 70959, for the same reason as 71091: the documented
lists are unchanged.

**Also measured on 71139: the helm and cloak as drawn** (`/fp steps as drawn`, #485, results on
the issue). `ShowingHelm()` / `ShowingCloak()` still say hidden for everything. What works:

- A `DressUpModel` on the player gives, per slot, `GetItemTransmogInfo(slot).appearanceID`: the
  **source** the slot is drawn with. The equipped item's own source when untouched, the applied
  one when transmogged.
- `C_TransmogCollection.GetSourceInfo(source).isHideVisual` is true for the hidden helm (source
  77344, item 134110 "Hidden Helm") and the hidden cloak (77345, item 134111 "Hidden Cloak").
  `IsAppearanceHiddenVisual(visualID)` says **false** for both: don't use it.
- The model must be **shown**: on screen or 1x1 at alpha 0 both read, one never shown reads
  nothing. A new model reads nothing at 0 s and everything at 0.1 s; a reused one at once.
- Applying a transmog fires `VIEWED_TRANSMOG_OUTFIT_SLOT_SAVE_SUCCESS`, then
  `UNIT_INVENTORY_CHANGED player` and `UNIT_MODEL_CHANGED player`; `TRANSMOGRIFY_OPEN` /
  `TRANSMOGRIFY_CLOSE` fire too. `TRANSMOGRIFY_SUCCESS` and `TRANSMOGRIFY_UPDATE` never did.
- The portrait stage (Capture.lua, both transmog options off) draws a hidden helm and cloak
  hidden: seen in `/alts portrait preview` with both hidden.

`Drawn.lua` reads it that way, on one 1x1 alpha-0 model on WorldFrame for the session.

**Saved outfits (71139, #497).**
- `C_TransmogOutfitInfo.GetActiveOutfitID()` reads away from the transmogrifier. The owner's
  `/run` gave outfit 2, with 2 saved outfits, and `GetOutfitSituationsEnabled()` = true.
- The transmogrifier's **Situations** tab switches into an outfit by Locations, Movement, Weather
  and Time of Day. "If multiple outfits are equally valid, one will be chosen randomly" (the
  window's own text).
- So the drawn look can change without the player doing anything. `TRANSMOG_DISPLAYED_OUTFIT_CHANGED`
  (in the dump) is read as such a switch. Whether it fires on a situational switch is not
  measured yet.
- Each slot's per-outfit choice is Unassigned, Show Equipped Gear, a hidden appearance or an item.
  The model reading gives the result of any of them.

## Build 1.60.1.71309 (2026-12-05) — documented surface identical, four recipes' reagents changed

Dumped (`forever-api-1.60.1.71309.md`, client built Dec 4 2026, Interface still 16001) and compared
with `Compare-Dumps.ps1` against 71139:

```
Documented functions - no change (6624)
Documented events - no change (1816)
Documented tables - no change (801)
Widget methods - no change (7530)
Namespace functions - no change (5435)
Global functions - +35 -47 (walks _G: addon noise, not listed)
Namespace candidates - +1941 -263 (walks _G: addon noise, not listed)

Documented surface identical.
```

**Client tables** (#612). The five recipe tables are saved at 71309 (`References\Forever\db`).
`gen-recipes.py --check --client-build 1.60.1.71309` found `2211 recipes: 0 added, 0 removed,
4 changed`, all in SpellReagents:

| Spell | Recipe | 71139 | 71309 |
|---|---|---|---|
| 1266893 | Engineering: SAF-T Tabs | 2570 ×1, 249409 ×1 | **2589** ×1, 249409 ×1 |
| 1266906 | Engineering: SAF-T Copper Bomb | 2840, 4359, 4357 ×2, 2570, 260784 ×2 | 2840, 4359, 4357 ×2, **2589**, 260784 ×2 |
| 1270633 | Cooking: Skywall Souffle | 6889 ×2, 10284 ×1 | 6889 **×1**, **2678** ×1 |
| 1270635 | Cooking: Pincer Bites | 2675 ×1, 10284 ×1 | 2675 ×1, **2678** ×1 |

2570 is Linen Cloak, 2589 Linen Cloth, 10284 Simple Flour and 2678 Mild Spices: the two
Engineering recipes look like a data fix (Linen Cloth was meant). All four were already among the
9 where the cached Wowhead pages disagree and the client's reagents are kept, and they still are.
`RecipeData.lua` is regenerated at 71309 (nothing fetched); the check then gives `0 changed`. The
new shared reference is `forever-recipes-2026-12-05.md/.tsv`, handed off to LibForeverRecipes
(LibForeverRecipes#1, the RUNBOOK step from #611).

**The skill a recipe is learned at is the client's, not Wowhead's** (#632, a CurseForge report,
measured on 71309's tables). Wowhead's spell field `learnedat` is Classic's number. Forever lowered
many recipes, and the recipe item says so: ItemSparse `RequiredSkillRank` on *Pattern: Runecloth
Bag* (14468) is 215, as Wowhead's own item tooltip shows, while spell 18405's `learnedat` is 260.
Of 1,588 recipe items, 1,095 asked for less than `learnedat`, 16 for more, and 477 the same.
First Aid's newer manuals name the sub-line 2942 (parent 129) as their skill.
SkillLineAbility's `TrivialSkillLineRankLow`/`High` are the yellow and grey thresholds: on the
1,770 recipes where Wowhead's colours agreed with them, green was their midpoint rounded down every
time, and no recipe was learned above its yellow. `MinSkillLineRank` is 1 on every recipe, so it
says nothing, and a trainer recipe's requirement isn't in the client's tables at all. The
generator now takes `learn` from the recipe items and the colours from SkillLineAbility, and caps
an itemless recipe's `learnedat` at the client's yellow (142 recipes, e.g. Coarse Sharpening
Stone: 65 on Wowhead, grey at 55 in the client). `RecipeData.lua` regenerated: 1,481 of 2,211
rows changed, 27 recipes that had no known requirement now have their item's.

**Which item teaches a recipe is in the client too** (Codex review of #634, same tables).
ItemXItemEffect joins an item to its ItemEffect rows. A recipe item has a use effect
(TriggerType 0, spell 402265) and a learn effect (TriggerType 6) whose `SpellID` is the recipe:
*Pattern: Guardian Belt* (4298) teaches 3775. 3,329 items have a learn effect, none has two,
and 2,738 of them are recipe items (class 9). Of the 1,617 links the generator had made by name,
1,615 agreed; the two Spiritcaller patterns (274003, 276545) were swapped. Linking by the client
first settled the 51 recipe items whose name two recipes share (most with a Season of Discovery
namesake, as Guardian Belt's 439112): 36 recipes gained their item and 2 a second one, and
the item's rank (Guardian Belt: 165 to 145). One link showed a trainer recipe taught by an item that asks more:
*Formula: Imbue Cloak - Protection* (6345) asks Enchanting 90 for Enchant Cloak - Minor
Protection (7771), which a trainer teaches at 70. So an item lowers a trainer recipe's `learn`
and never raises it.

**The Wowhead pages go stale; the client's list catches it** (#664, 71346's tables, the pages
saved again on 2026-12-10). The generator's copies of Wowhead's 21 listing pages were from
2026-09-29, so a recipe Forever added since never reached the data: *Enchant Boots - Speed*
(1328948, in SkillLineAbility since 70790) and *Centaur Hoofwarmers* (1294289). Saved again
(through the owner's browser: the shared Wowhead tool never requests an HTML page) and read from
that tool's store, they gave `2185 recipes: 2 added, 28 removed, 695 changed` against main:
- **Added:** the two above.
- **Removed:** 27 unreleased recipes, the "Adaptive" armour sets and three engineering devices
  (1252979-1253006), and *Disorienting Smog Potion* (1251750). Each lacks one side of the join
  that makes a crafting spell (Codex review of #665): the 27 have SkillLineAbility rows but no
  SpellReagents, and 1251750 has SpellReagents (row 36478) but no SkillLineAbility row. Wowhead
  dropped them too. That is what the client's tables say, not proof of what the live game
  offers: the next bullet is why.
- **Kept although the pages dropped them:** five Season of Discovery recipes filed outside its
  category (Phoenix Bindings 428424, Invoker's Cord 435841 and Mantle 435848, Dense Runecloth
  Bandage 470349, Smelt Obsidian-Infused Thorium Bar 1213638). Characters on Forever know
  Invoker's Cord and Mantle (Battle.net's known_recipes, Parse Partout's guild pack, review of
  #665), so a recipe missing from Wowhead's pages is not proof that it never shipped. The
  generator's `KEEP` holds their old records, and the client's tables fill in the rest: the rows
  are main's, plus the smelting plan (234278) the client says teaches 1213638.
- **Changed:** Wowhead's own fields: sources on about 300 recipes that had none, and 279
  recipes' `learn` (254 lower, 25 higher; still capped at the client's yellow), so their
  colours too; 39 recipe items newly linked, 1213638's plan among them. The reagents are the
  client's, as before; Wowhead's now differ on 191 of them, logged and ignored.
- **Starter recipes are learned at the client's rank** (Codex review of #665). The new pages
  gave Charred Wolf Meat and Roasted Boar Meat `learnedat` 45, Linen Bandage 30, Simple Linen
  Pants 40, while a new cook or tailor makes them at 1. SkillLineAbility says so: its
  `AcquireMethod` 1 rows (63 on 71346) are recipes a character learns by itself at
  `MinSkillLineRank`. The generator now uses that rank (or a recipe item's, if lower), and the
  orange runs from it up to the client's yellow. 28 recipes, all at 1: 19 back to main's 1,
  Charred Wolf Meat and Roasted Boar Meat from main's 0, and seven that main had at Wowhead's number (Smelt Copper 25, Disenchant 20, and
  Forever's starters Minor Arcane Elixir, Elixir of Minor Force, Copper Rod, Dust to Motes and
  Novice's Practice Wand, 10).

Every crafting spell the client has with reagents (SkillLineAbility on a profession's line,
SpellReagents) is now one of three: a recipe on the pages, a Season of Discovery recipe, or one
of the 29 the generator names in `NEVER_SHIPPED` (Classic's Stormcloth set, Ironforge Chain, Goblin
Radio, Onyxia Scale Breastplate..., and a TBC bandage). Any other stops
the run, so a new Forever recipe shows up at the build that adds it, not when someone next
saves the pages.

**Wowhead dropped 20 recipes' sources, which the refresh missed** (#666, found by Codex's
review of LibForeverRecipes r6). The 2026-09-29 pages gave them "drop" (code 2): raid and
dungeon plans (Dark Iron Shoulders, Core Marksman Rifle, Titanic Leggings...), Winter Veil's
gift recipes (Edge of Winter, Snowmaster 9000...) and others. The 2026-12-10 pages give no
source at all: not on the spell listing, not on the recipe-item listing, and not in the item's
own XML (`wowhead.py get item <id> --kind xml`, checked on three, 2026-12-10). Wowhead not
knowing a source is not a change in the game, so the generator's `SOURCE_KEEP` gives those 20
their last known one, and a run now stops on any recipe that had a source in the committed
file and has none from the pages. An entry Wowhead gives a source for again stops it too.

**Test kit.** `tests\kit.pin` stays where it is: the documented lists are unchanged.

## The live install (from 2026-11-04) — persistence holds, own-account sync works

`_forever_` was installed new at launch: nothing in its `WTF` came from the beta. Read from disk
on 2026-11-10, with the client closed (no `WowB` process: the last session ended in a full exit
and its write), #275's two first-login questions:

- **SavedVariables load back on the new install.** One account's `AltStable.lua` (written
  2026-11-10 22:02) holds 13 character records whose `lastUpdate` runs from 2026-11-04 (launch
  day) to 2026-11-10, across many sessions. The other account's oldest record is 2026-11-07, so
  it can't have synced the launch-day ones back: they were read from disk after full exits.
- **Own-account sync works on live.** The two accounts' files share 11 characters (11 and 13 in
  all), `bnetSync` is on and the `accountSync` store exists in both. Nothing carried over from the
  beta, so the question of a beta-saved region failing closed (`docs/SYNC-DISCOVERY.md`) never
  arises on this install.

The client tables the recipe generator reads, SkillLineAbility and TradeSkillCategory, are saved
at 70888 too (`References\Forever\db`). Both are row for row the same as the previous saved
build (70862 and 70532), so `RecipeData.lua` needs no regeneration.

---

## Secret values — some unit numbers cannot be read, only passed along

Hit live on 1.60.1.69977, on a **PvP realm**, mid-scan:

```
AltStable/Scanner.lua:596: attempt to perform arithmetic on a secret number value
                           (execution tainted by 'AltStable')
```

This client carries Retail's **secret values**. A secret is a value an addon may receive, hold and
hand back to the client, but must not inspect: arithmetic, comparison, `tostring` and concatenation
all throw. The error is not a nil-check failure and no `or 0` guard helps — the value is there, it
just cannot be touched.

Measured: `UnitStat`, `UnitArmor`, `UnitAttackPower`, `UnitHealthMax` and `GetMoney` all returned
secrets for the **player's own character** on that realm, while `UnitXPMax`, `UnitXP`,
`GetXPExhaustion`, `UnitLevel` and `UnitDefenseSkill` returned plain numbers in the same scan. So it
is per-API (and evidently per-realm-type), not a blanket switch: assume any unit number can be
secret and check the ones you do maths on.

**Strings too, chat text included** (seen on 1.60.1.70790, an owner's error report): a
`CHAT_MSG_SYSTEM` message arrived as a secret string, both to the event handler and to a chat
filter. `type()` on it says `"string"`, so a `type(text) ~= "string"` guard lets it through, and
the first method call throws: `attempt to index local 'text' (a secret string value, while
execution tainted by 'AltStable')`. Ask `issecretvalue` before any `:match`/`:find` on event text.
What makes a system message secret was not measured. (The fallback below, for a build *without*
`issecretvalue`, still treats every string as plain; it is not what runs on current builds.)

The client's own predicate:

```lua
issecretvalue(v)        -- true for a secret value          [FrameScript]
issecrettable(t)        -- true if a table holds any
hasanysecretvalues(...)
scrubsecretvalues(...)  -- strips them out of a value list
canaccesssecrets()
```
`C_Secrets.*` holds the policy queries (`ShouldAurasBeSecret`, `ShouldUnitHealthMaxBeSecret`, …) —
useful for asking *whether* a category is secret, but `issecretvalue` is the value test.

What this costs an addon that stores and syncs numbers:

- **Arithmetic aborts the whole function.** The scan above died half-way, leaving the character
  record without professions, reputations or lockouts. One unguarded sum takes everything after it.
- **A stored secret is worse than a missing one.** It survives in the table (the error log shows
  `stat_str=<secret number>`), and then every later reader — a sort, a total, a `tostring` on the
  sync wire — throws in turn, far from the cause.
- **`nil`, not `0`.** A secret stat is *unknown*. Writing 0 renders as a real zero and, in AltStable,
  syncs that lie to every other account.

The shape that works: one adapter, and every unit read goes through it.

```lua
function API.IsSecretValue(v)
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        if ok then return secret and true or false end
    end
    -- Fallback for a build without the predicate. Strings and booleans FIRST:
    -- "Thrall" + 0 throws, and calling that secret drops every name and id from
    -- anything that filters on it. Numbers are probed rather than trusted,
    -- because what type() reports for a secret number is unmeasured.
    local t = type(v)
    if t == "string" or t == "boolean" then return false end
    local ok = pcall(function() return v + 0 end)
    return not ok
end

function API.PlainNumber(v)   -- a number you can store, compare and serialize, or nil
    if v == nil or API.IsSecretValue(v) then return nil end
    local ok, n = pcall(tonumber, v)
    return ok and n or nil
end
```

The two mistakes in that fallback are both ones this project actually made. The
string case dropped `guid`, `name` and `class` from every synced record on a
build without the predicate, which turned sync into a silent no-op; and trusting
`type(v) == "number"` would report the one case the fallback exists for as safe.

A third, further out: **a value that becomes unreadable has to propagate.** A
field stored as nil is simply absent from the wire, so a peer merging "only the
keys present" keeps the last number it saw and goes on displaying it as current.
Clear the fields an accepted snapshot owns before applying it.

**Still unmeasured: what `type()` reports for a secret.** A run on the character that produced the
error returned `number false` for
`local _, s = UnitStat("player", 1) print(type(s), issecretvalue(s))` - so `issecretvalue` is
callable and answers, but that read was NOT secret at the time, and the question stands. Until a
secret is caught in the act, the adapter probes numbers with arithmetic instead of trusting
`type()`: if a secret number reports as `"number"`, trusting the type would wave through the one
case the check exists for.

That run also shows the flag is not sticky - the same API on the same character returned a plain
number later. Whatever turns it on (realm type, group state, something else) can turn it off, so
"it worked when I tested" proves nothing here.

Two details that are easy to miss:

- **Comparisons throw too.** A "largest of" loop (`if sp > best`) is as fatal as a sum, and it hides
  behind a short-circuit on the first iteration.
- **A sum of parts is all-or-nothing.** `UnitAttackPower` returns base, positive and negative; if one
  is secret, the total is unknown, not smaller.

And for tests: a stub secret must NOT be a table, or any `type(v) == "table"` filter skips it and the
guard that matters never runs. Lua 5.1 cannot create userdata from script; a coroutine is a workable
stand-in, since arithmetic and comparison on one throw by themselves.

## Reputation — also a struct, and ByID reaches beyond the visible list

```
C_Reputation.GetNumFactions()  ->  5
C_Reputation.GetFactionDataByIndex(3) -> {
    name="Orgrimmar", factionID=76, reaction=4, currentStanding=2000,
    currentReactionThreshold=0, nextReactionThreshold=3000,
    isHeader=false, isCollapsed=false, isWatched=false, atWarWith=false, ...
}
```

Standing is `reaction` (4 = Neutral, 5 = Friendly). Again a struct, so the plan's "standing is
return 3" concern is moot — but so is any same-name alias.

**The important result: `GetFactionDataByID` returns factions that are not in the visible list.**
`GetNumFactions()` was 5, yet Argent Dawn (529), Cenarion Circle (609) and Thorium Brotherhood (59)
all returned full data. This **validates Codex's recommendation** to key reputations off a static
faction-ID map instead of walking the indexed UI list — no collapsed-header blind spots, and no
English-name matching.

`GetFactionDataByID(72)` (Stormwind) → `nil` on a Horde character, as expected.
`GetFactionDataByID(270)` (Zandalar Tribe) → `nil` — that content may simply not be in yet. Re-check
before building the faction map.

**ByID does not mean "met" (1.60.1.69913, both sides).** A fresh level-1 Alliance character's list
held only the Alliance header (469, `isHeader`, reaction 5) and the four capitals, yet ByID returned
every Forever faction on its side at a starting standing — Kirin Tor and Darkspear Raiders read 1
(Hated), Barkskin Burrow 2. Showing ByID results would fill the sheet with red cells for factions
nobody has seen. AltStable counts a faction as met only when it appears in the (fully expanded) list.

Kalden (Horde, level 14): Horde header (67, reaction 5), Darkspear Trolls, Orgrimmar, Thunder Bluff,
Undercity, then an **`Other` header with `factionID` 0** holding Nightclaw Druids (2758) and
Windshapers (2778). `0` is truthy in Lua — test IDs with `> 0`.

Forever-only faction IDs, confirmed by name on this build:

| ID | Faction | Side (nil from the other) |
|---:|---|---|
| 2719 | Cenarion Scouts | both |
| 2740 | Kirin Tor | both |
| 2747 | Barkskin Burrow | both |
| 2758 | Nightclaw Druids | both |
| 2765 | Guardians of Hyjal | both |
| 2778 | Windshapers | Horde |
| 2779 | High Order | Alliance |
| 2782 | Bolder'ok Clan | Horde |
| 2787 | Earthen Ring | Horde |
| 2798 | Darkspear Raiders | both (Hated for Alliance) |
| 2799 | Theramore Expeditionary Force | both (Hated for Horde) |
| 2819 | The Watchers | both |
| 2826 | Brotherhood of the Horse | Alliance |
| 2827 | Powderfuse | both |
| 2586 | Azeroth Commerce Authority | Alliance |
| 2587 | Durotar Supply and Logistics | Horde |

---

## Items

```
C_Item.GetItemInfo(6948) -> 18 returns, classic layout:
  "Hearthstone", "[Hearthstone]", 1, 1, 0, "Miscellaneous", "Junk", 1,
  "INVTYPE_NON_EQUIP_IGNORE", 134414, 0, 15, 0, 1, 0, nil, false, ""

C_Item.GetItemInfoInstant(6948) -> 6948, "Miscellaneous", "Junk",
                                   "INVTYPE_NON_EQUIP_IGNORE", 134414, 15, 0
```

Both keep the Classic return order, so these two **are** safe direct aliases.

**Confirmed false friend:**
```
C_Item.GetItemIconByID(6948) ->  134414          OK
C_Item.GetItemIcon(6948)     ->  ERROR: bad argument #1 (Usage: C_Item.GetItemIcon(itemLocation))
```
The plan's fix was right, and is now proven rather than inferred.

**Cache miss returns NO values at all** — not `nil`:
```
C_Item.GetItemInfo(21877)  ->  (no returns)
```
The adapter must preserve that. `select(n, ...)` is safe; `{...}` yields an empty table.

**The two runs proved this is per-client-cache, not per-item.** The identical call returned full
data on one character and nothing on the other:

| Call | Character A | Character B |
|---|---|---|
| `C_Item.GetItemInfo(19019)` | 18 returns | **(no returns)** |
| `C_Item.GetItemQualityByID(19019)` | `5` | **`nil`** |
| `C_Item.GetItemStats("item:19019")` | full table | **(no returns)** |

One character's client happened to have Thunderfury cached; the other's did not. So **any item lookup can
come back empty at any time**, and a gear scan that runs before the cache warms will silently
record nothing. `Scanner.lua`'s existing `PendingGearSlots` retry driven by
`GET_ITEM_INFO_RECEIVED` is therefore load-bearing, not belt-and-braces — keep it, and make sure
the unguarded call sites (`Scanner.lua:655`, `Core.lua:1639`) go through it.

### Item levels confirm the colour-gradient bug

```
Thunderfury (19019): quality=5 (epic), itemLevel=80, reqLevel=60
```

`RowRenderer.lua:517-522` breakpoints are `ILVL_POOR=60, ILVL_COMMON=80, ILVL_UNCOMMON=100,
ILVL_RARE=115, ILVL_EPIC=125`. **A Vanilla legendary at ilvl 80 lands on the grey→white boundary.**
Every Vanilla raid epic would render as junk. Codex flagged this from the code; the probe confirms
the numbers. Colour by `quality`, not by item level.

`IlvlCeiling()` (`RowRenderer.lua:515`) also reads from `AltStable.GetBisTier()`, which does not
exist once BiS is dropped — so this code path must be replaced, not just re-tuned.

---

## Containers — bag `-1` is the KEYRING, not the bank

**This is a real bug the plan would have shipped.**

```
bag -1   slots=32   name="Keyring"
bag  0   slots=20   name="Backpack"
NUM_BAG_SLOTS = 4        NUM_BANKGENERIC_SLOTS = nil     NUM_BANKBAGSLOTS = nil
```

`AltStableWarband.lua:29-31` has:
```lua
local BAG_IDS   = { 0, 1, 2, 3, 4, -2 }        -- -2 assumed to be the keyring
local BANK_IDS  = { -1, 5, 6, 7, 8, 9, 10, 11 } -- -1 assumed to be the main bank
local MAIN_BANK = -1
```
On Forever, **-1 is the keyring**. Warband would scan the keyring as the main bank, and `-2`
(its assumed keyring) does not report slots at all. Both constants are wrong.

`GetContainerItemInfo` returns a **struct** — Warband's existing dual-shape `ReadSlot` at `:79`
already handles this, which is why that plugin was the safe one to port first:
```
{ itemID=4604, itemName="Forest Mushroom Cap", hyperlink="[…]", stackCount=4,
  quality=1, iconFileID=134534, isBound=false, isLocked=false, hasLoot=false, … }
```

### Bank — RESOLVED, and the container IDs all moved

`Enum.BagIndex` is the authoritative map, and Forever uses the modern Retail bank-tab layout:

```
Keyring          = -1        <- was -2 on Classic
Characterbanktab = -2        <- bank-type pseudo-ids, not readable containers
Accountbanktab   = -3
Backpack         =  0
Bag_1 .. Bag_4   =  1 .. 4
ReagentBag       =  5
CharacterBankTab_1 .. _9 =  6 .. 14
AccountBankTab_1   .. _9 = 15 .. 23
```

**Every one of Classic's bank constants is wrong here.** `MAIN_BANK = -1` is the *keyring*, and
`BANK_IDS = { -1, 5..11 }` mixes the keyring, the carried reagent bag, and six bank tabs.

The good news: **bank tabs are ordinary containers.** No special API needed to read them —

```
bag 6   slots=48   name="Bank"
C_Container.GetContainerNumSlots(6)      ->  48
C_Container.GetContainerItemInfo(6, 1)   ->  { itemID=3282, itemName="Battle Chain Pants", ... }
```

Tabs are purchased individually, so the set is **dynamic** and must be queried, not hardcoded:

```
C_Bank.FetchNumPurchasedBankTabs(Enum.BankType.Character)  ->  1
C_Bank.FetchPurchasedBankTabIDs(Enum.BankType.Character)   ->  { 6 }
C_Bank.FetchMaxNumBankTabs(Enum.BankType.Character)        ->  9
C_Bank.FetchPurchasedBankTabData(Enum.BankType.Character)
   ->  { { ID=6, bankType=0, name="Tab 1", icon=134400, depositFlags=0 } }
```

(The 8 padlocked "Bag Slots" in the bank UI are the 8 *unpurchased* tabs — 9 max minus 1 owned.
Next one costs 1000 copper.)

### A purchased "tab" is a bank BAG SLOT, and an empty one has 0 slots (#439, 71037)

The client loads the Camelot bank frame (`Blizzard_UIPanels_Game/Camelot/BankFrame.lua`, the TOC's
`[Game]\BankFrame.lua [AllowLoadGameType camelot]`), not the Vanilla one. Tab 6 is the 48-slot main
bank; every further purchase is a **bag slot**: the frame's bag buttons are `bagSlotID` 2.. on
`ItemLocation:CreateFromBagAndSlot(Enum.BagIndex.Characterbanktab, bagSlotID)`, and slot n is container
`CharacterBankTab_1 + n - 1` (slot 2 is container 7). Measured on Corbent (one slot bought):

```
FetchPurchasedBankTabIDs(Character)  ->  { 6, 7 }
GetContainerNumSlots(6)              ->  48
GetContainerNumSlots(7)              ->  0     with no bag in the slot (legitimate, not "not loaded")
                                     ->  6     once a 6-slot bag is put in it (the grid grows 48 -> 54)
```

A reader that took any 0 for "not loaded yet" never read this bank again (#439). Compat's
`API.BankContainerSlots` tells them apart with `C_Item.DoesItemExist` on that item location.
`API.BankBagItem` reads the bag itself with `C_Item.GetItemID` on the same location (#758; seen
in game 2026-12-27: two bank bags, 12 and 10 slots, by name). Players see "Bag Slots", never "tabs": don't write "tabs" in the UI.

### A bank move's events, and the close (probe `/fp steps as bankclose`, #419, 71037)

Five trials (part of a stack + Escape, a deposit + the close button, a withdrawal + walking away, a
drag + Escape, a 3 s wait + Escape), each checked against the next visit's settled read:

- The move's bank-tab `BAG_UPDATE`, `PLAYERBANKSLOTS_CHANGED` and `BAG_UPDATE_DELAYED` arrive in the
  **same frame**. The carried bag's `BAG_UPDATE` comes in that frame or the next batch.
- **Inside `BANKFRAME_CLOSED` the bank still reads right**; one frame later (`C_Timer.After(0)`) every
  tab reports 0 slots. Nothing bank-related arrives after the close.
- The close comes with `PLAYER_INTERACTION_MANAGER_FRAME_HIDE` (67, then 0) in the same frame.
- Human closes were 1.7-6.3 s after the server's update: a close under 1 s was not reproduced.

So Warband reads the bank (with the bags) on `BAG_UPDATE_DELAYED` while it is open, and once more
inside `BANKFRAME_CLOSED`, never after.

### Account bank: exists in the API, not enabled — exclude it

```
Enum.BankType                                 ->  { Character=0, Guild=1, Account=2 }
C_Bank.CanViewBank(Character=0)               ->  true
C_Bank.CanViewBank(Guild=1)                   ->  false
C_Bank.CanViewBank(Account=2)                 ->  false
C_Bank.FetchViewableBankTypes()               ->  { 0 }          (Character only)
C_Bank.FetchNumPurchasedBankTabs(Account=2)   ->  0
C_Bank.FetchMaxNumBankTabs(Account=2)         ->  9              <- but the capacity is defined
```

So there is no account-wide bank *today*, but the client is plumbed for one (tab cost 100, with a
purchase prompt reading "storage that is shared with all members in your Account").

**This is the trap Codex flagged.** If account tabs (ids 15–23) are ever enabled and get folded
into each character's bank map, the same shared items are counted once per alt and every cross-alt
total inflates. Warband must filter by `bankType`, taking only `Enum.BankType.Character`, rather
than sweeping a numeric range.

### What Warband needs

```lua
-- carried
BAG_IDS = { 0, 1, 2, 3, 4, 5 }          -- backpack, 4 bags, reagent bag (-1 keyring if wanted)

-- bank: query, never hardcode
C_Bank.FetchPurchasedBankTabIDs(Enum.BankType.Character)   -- currently { 6 }
```
`MAIN_BANK` as a concept goes away — there is no single main bank container, just tab 1.
`AltStableWarband.lua:182`, which classifies bags 5–11 as bank bags, is wrong in both directions:
5 is a carried reagent bag, and the bank starts at 6.

---

## Tooltips — the predicted load-blocker is real

```
GameTooltip:HookScript("OnTooltipSetItem", fn)
   ->  ERROR: bad argument #2 (Usage: self:HookScript(scriptTypeName, script [, bindingType]))

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, fn)  ->  installed
GameTooltip:SetHyperlink("item:6948")                                   ->  ok
   fired:  OnTooltipSetItem = false        TooltipDataProcessor = true
```

The script type doesn't exist, so **`HookScript` itself throws** — it isn't merely a hook that never
fires. `AltStableWarband.lua:434` calls exactly this inside `EnsureTooltipHook()`, reached during
bootstrap, so it would **abort Warband's plugin registration**. Confirmed, as predicted.

Fix: `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, …)`. `C_TooltipInfo` is
also present and `C_TooltipInfo.GetHyperlink("item:6948")` returns structured tooltip data.

**The enchant is a typed line (measured, 1.60.1.70291, `/asprobe enchant`, #94).**
`C_TooltipInfo.GetInventoryItem("player", slot)` returns `{ dataInstanceID, guid, id, lines, type,
… }`. The permanent enchant is its own line type,
`Enum.TooltipDataLineType.ItemEnchantmentPermanent` (15), with `leftText = "Enchanted: Stamina +2"`
(green) and `enchantID = 41`, which matches the enchant field of the item link. A green "Equip:" line
is type 0 (`None`), so you can tell them apart by type, not by colour. Other types seen: 22 `ItemName`,
20 `ItemBinding`, 21 `EquipSlot`, 43 `UsageRequirement`, 11 `SellPrice`; armour, stats and
durability lines are all 0. `GemSocketEnchantment` (30) exists in the enum and was not seen.

---

## Events — 2 of 23 rejected

Rejected (throw on `RegisterEvent`):
- `PLAYERBANKBAGSLOTS_CHANGED`
- `TRADE_SKILL_UPDATE`

Accepted, including all of Core.lua's: `PLAYER_LOGIN`, `CHAT_MSG_ADDON`,
`PLAYER_EQUIPMENT_CHANGED`, `GET_ITEM_INFO_RECEIVED`, `PLAYER_MONEY`, `PLAYER_UPDATE_RESTING`,
`PLAYER_XP_UPDATE`, `UPDATE_INSTANCE_INFO`, `MAIL_INBOX_UPDATE`, `CHAT_MSG_SYSTEM`, `BAG_UPDATE`,
`BAG_UPDATE_DELAYED`, `BANKFRAME_OPENED`, `BANKFRAME_CLOSED`, `PLAYERBANKSLOTS_CHANGED`,
`SKILL_LINES_CHANGED`, `UPDATE_FACTION`, `PLAYER_LEVEL_UP`, `TRADE_SKILL_SHOW`,
`TRADE_SKILL_LIST_UPDATE`, `TRADE_SKILL_DATA_SOURCE_CHANGED`.

### `GetFramesRegisteredForEvent` returns VARARGS — read from the API reference, not probed

The one entry on this page that is **not** a probe measurement. It is here because the wrong read
is silent and it shipped twice; item 5 under "Still to measure" is the probe line that settles it.

```
GetFramesRegisteredForEvent(event)  ->  frame1, frame2, ...        (varargs)
                                   NOT  { frame1, frame2, ... }    (a table)
```

Why the wrong read costs a whole feature rather than throwing:

```lua
local ok, frames = pcall(GetFramesRegisteredForEvent, ev)
if ok and type(frames) == "table" then    -- passes: `frames` is the FIRST FRAME
    for _, f in ipairs(frames) do         -- never runs: a frame has no array part
```

A frame **is** a Lua table, so `type()` says "table". It has no array part, so `#frames` is `0`,
the loop body never executes, and the caller concludes that nobody is registered for the event.
No error, no stack trace, and any "how many did I find?" counter reads back a confident zero.

Two consecutive attempts at the experimental-CVar popup suppression in `SheetUI.lua` shipped that
way before a review caught it (#24). Use `AltStable.API.FramesRegisteredForEvent(event)`, which
collects the varargs into a real list. `tests/wow_stubs.lua` models the vararg return, so a
table-shaped stub cannot let this ship a third time.

**Confirmed live 2026-09-20.** `AltStable.SuppressExperimentalCVarPopup()` returns the number of
frames it successfully unregistered, and on this client it returns `1` where every table-shaped
read returned `0`. That count only increments after `f:UnregisterEvent(ev)` succeeds, so a `1`
means the first returned value was itself a frame — a *table of* frames has no `UnregisterEvent`
and would have scored `0`. Varargs confirmed.

---

---

## CVars — the namespace moved halfway, and one conclusion here was wrong

> **CORRECTED, 2026-09-25 (build 1.60.1.70009).** Everything below about `GetCVarInfo` moving to
> `C_CVar` stands. The conclusion that the camera **ignores** `test_cameraOverShoulder` does not:
> the camera honours it, and `CameraKeepCharacterCentered` then re-centres the character and
> cancels the effect. Clear that CVar (and `CameraReduceUnexpectedMovement`) and the offset works -
> that is what #25 ships. Read the "writable is not read", "not shims" and "Narcissus" paragraphs
> below as a record of how a *cancelled* effect looked identical to an ignored one, not as current
> guidance. The one claim below that is **not** retracted is the `test_cameraDynamicPitch`
> measurement: nothing has re-tested it (see the note on it).

Measured 2026-09-20 on 1.60.1.69913, chasing #25.

```
GetCVar("test_cameraOverShoulder")        ->  "0.000000"     -- global, still works
SetCVar("test_cameraOverShoulder", 12)    ->  writes; GetCVar reads back 12
GetCVarInfo("test_cameraOverShoulder")    ->  ERROR: attempt to call a nil value

C_CVar.GetCVarInfo("test_cameraOverShoulder")
    ->  "0.000000", "0.000000", false, false, false, false, false
        value, default, storedServerAccount, storedServerCharacter,
        lockedFromUser, secure, readonly
```

`GetCVar` and `SetCVar` survive as bare globals. `GetCVarInfo` does **not** — it lives in `C_CVar`.
Assume nothing about the rest of the family; check each one before use.

**Writable is not the same as read — *retracted*.** `test_cameraOverShoulder` reports unlocked,
non-readonly and non-secure, accepts a write, and reads the value straight back — and appeared to
move the camera not at all, at `2.043` or at `12`. That appearance was `CameraKeepCharacterCentered`
cancelling it, not the camera declining to read it; the "same write-but-never-read shape as #23"
analogy drawn here was wrong in kind, not just in degree.

One observation from this paragraph is **unresolved**: the value also reverted to `0` on its own,
on 69913, without the confirmation popup's "Disable" ever being clicked. That has not been
re-measured on 70009, and the #25 fix would hide it if it still happens — `SheetUI` re-writes the
CVar on every Enter, so a revert between presentations is invisible. If the offset ever stops
working mid-session, look here first.

**The surviving globals are not shims.** Since `GetCVarInfo` moved to `C_CVar`, the obvious theory
is that `GetCVar`/`SetCVar` survive as compatibility wrappers over a shadow store that the engine
never reads. They do not: `SetCVar(name, 12)` then reading both ways returns `12, 12`. The value is
consistent everywhere. *(This paragraph's conclusion stands — the store is real and shared. Its
closing line, "the camera simply does not consult it", is the retracted claim: it does.)*

**`test_cameraDynamicPitch` — measured inert, and *not* re-tested.** Set to `1` and confirmed, it
changed nothing on 69913: no tilt while moving, where a working one is unmistakable. The heading
here used to read "it is the whole family, not one CVar", and that generalisation is withdrawn -
the shoulder offset turned out to work. But the reverse generalisation is not established either.
Nothing in #25 touches pitch: `CENTRING_CVARS` in `SheetUI.lua` lists only the two centring CVars,
no test exercises pitch, and nobody has re-run this on 70009. Treat it as an open measurement.
`CameraKeepCharacterCentered` is the obvious first thing to clear before concluding anything.

**And it is inert even when driven exactly as Narcissus drives it.** Narcissus 1.8.6 (Retail,
Interface 120100) still uses this CVar through the plain global `SetCVar`, with two steps we were
missing:

```lua
-- Narcissus/API/Camera.lua:198 - the engine does not recompute the offset
-- until the camera is nudged
CameraZoomIn(0);            --Incur shoulder update

-- Narcissus/API/Camera.lua:600 - the popup is an INTERNAL event in 12.1.0,
-- not a frame-registered one
GameEvent.UnregisterInternalEvent("EXPERIMENTAL_CVAR_CONFIRMATION_NEEDED")
```

Both applied together, and the character still did not move — because `CameraKeepCharacterCentered`
was still set. Narcissus was being copied faithfully and the missing step was not in Narcissus at
all. Both of its steps are still required and both are in the shipped fix; they were simply not
sufficient on their own.

**~~Treat it as a beta bug~~ — withdrawn.** This was read as a client bug and reported to Blizzard
on 2026-09-20 against 1.60.1.69913. It is not a client bug: the CVar works, and a second setting
was undoing it. Nothing needs re-testing on each build, and nothing needs waiting for. See #25 for
the fix.

The `GameEvent` finding stands on its own merit: it is the correct way to suppress that popup on a
Mainline client, and it works here, where walking the frames registered for the event does not -
even though the frame walk reports success.

---

## Pets — a creature renders textured offline (measured, 1.60.1.70124, #75)

`Tools/AltStableProbe/Pets.lua` (`/asprobe pet`), on a hunter and a warlock:

- **A creature display id renders fully textured from the saved number alone**, nobody logged in.
  Its texture is baked into the model, unlike a player's composite (see below).
- **Pet GUIDs** are `Pet-0-<server>-<instance>-<zone>-<npc>-<tail>` for both classes. A hunter
  pet's npc is the generic **165189** for every beast; a demon's is real (voidwalker 1860).
- **A hunter pet's look is in the stable**: `C_StableInfo.GetStablePetInfo(slot)` (slots 1-5,
  readable anywhere, not only at a stable master) gives `displayID`, `creatureID`, `petNumber`.
  `SetCreature(creatureID)` is **not** equivalent: it picks a random skin of that creature (a blue
  cat came out red).
- **Which slot is out**: the GUID tail's **last six hex digits are the petNumber**
  (`...1E2A26` = 1976870), and `C_Spell.IsCurrentSpell(Call Pet N)` (883, 83242-83245) is true for
  the summoned slot. **Not the name**: two pets can share one. `tonumber` of the whole tail
  saturates at 4294967295 here.
- **A demon's display**: `PlayerModel:SetCreature(npc)` then `GetDisplayInfo()` answers at once
  (1860 -> 1132). `GetDisplayInfo()` after `SetUnit("pet")` reads **0**: useless.
- **Framing**: `PlayerModel`'s camera is per model (a bear came out head-only, `RefreshCamera` on
  load does not fix it). The stable's ModelScene preset **718 has no `"pet"` actor** on Forever.
  A plain `ModelScene` + `CreateActor()` + `SetModelByCreatureDisplayID` frames every pet the same
  way once the actor is scaled from its box.
- **`GetActiveBoundingBox()` returns SIX NUMBERS** (minX, minY, minZ, maxX, maxY, maxZ), not the
  two `Vector3D` the Retail docs describe. Boxes are **not in world scale**: a night elf female
  measured 2.09, a gnome 1.53, the cat 1.72 (in game it is half the elf). Use them to frame, not
  to size.

## Model widgets — present, including TryOn

```
CreateFrame("DressUpModel", nil, UIParent)  ->  created; TryOn, SetUnit, Undress all functions
CreateFrame("PlayerModel",  nil, UIParent)  ->  created; SetUnit, SetCamera present
```

`TryOn` is a widget method, never a global - `type(TryOn)` is `nil` here and on live Retail alike,
which is how the Roster plugin (#15) came to be deferred on an API blocker that did not exist. The
model panel is viable on this client; what remains in #15 is content, not API.

---

## Draw order inside one layer — sublevel first, then creation order

`CreateTexture` takes **four** arguments and the third is the TEMPLATE, not the sublevel:

```lua
frame:CreateTexture(name, drawLayer, templateName, subLevel)
```

Which matters because dropping the template slot silently shifts the sublevel into it and the
texture ends up with none. Between two textures the client resolves who is in front in this order:

1. draw layer (`BACKGROUND` < `BORDER` < `ARTWORK` < `OVERLAY` < `HIGHLIGHT`)
2. **sublevel** within that layer
3. **creation order** — later wins

So two textures in the same layer with no sublevel are ordered by which line of code ran first.
This bit us twice in the same commit: an inset with a border drawn after it is not a border, it is
a **lid** — the edge covers the whole inset and the result reads as one flat rectangle. Same for a
quality border created after the icon it frames. Both look like a subtlety problem and are not.

`SetDrawLayer(layer[, sublevel])` **resets the sublevel to 0** when the second argument is
omitted, rather than leaving the previous one in place — so a later `SetDrawLayer` undoes a
sublevel set at creation.

There is **no `GetColorTexture`**, and `GetVertexColor` is a different thing: it returns the vertex
tint, which `SetColorTexture` does not touch. A solid colour is write-only as far as the API is
concerned, so a test suite has to record it at the stub.

---

## Two conflicting anchors beat an explicit SetHeight

Anchoring `TOPLEFT` and `RIGHT` to the same y is a request for a height of zero: `TOPLEFT` pins the
top there and `RIGHT` pins the vertical centre there. The widget vanishes, and a `SetHeight` after
it does not rescue it. For a wrapping FontString that needs a left and a right edge, both points
have to be on the same horizontal — `TOPLEFT` + `TOPRIGHT`.

---

## UIPanelButtonTemplate overrules SetTextColor when disabled

A disabled `UIPanelButtonTemplate` button swaps in its **disabled font object**, which reapplies
that object's colour and discards a `SetTextColor` set on the current font string. So "the active
tab is the disabled one, tinted with the accent colour" loses its tint and reads as *unavailable*
rather than *you are here*. State a button owns has to be a texture the addon creates, not a colour
the template is entitled to reset.

---

## GetItemInfoInstant needs no cache — derive, do not store

`GetItemInfoInstant(itemID)` takes a bare id and answers from the client's own item table, so it
resolves on the first call with no `GET_ITEM_INFO_RECEIVED` round trip. Its fourth return is the
**locale-independent** `equipLoc` token (`INVTYPE_SHIELD`, `INVTYPE_HOLDABLE`,
`INVTYPE_WEAPONOFFHAND`); `itemSubType`, two positions earlier, is the **localised display string**
and must never be compared against.

The porting consequence is about SavedVariables and sync, not about items: a field derived from an
id you already store is a field you should not store. We had `gearloc_<slot>` for seventeen slots
per character, which then had to be excluded from the wire for size — which meant every
peer-synced character could never answer the one question it existed for. Deriving it fixed the
remote case and removed seventeen keys and two sync-boundary special cases at once.

An id the client has genuinely never seen still returns nothing, and that resolves later as
`GET_ITEM_INFO_RECEIVED` — so "cannot tell" should queue a retry rather than stand as a verdict.

---

## Frame geometry — the minimap is 198, not 140

```
Minimap:GetWidth(), Minimap:GetHeight()  ->  197.99984741211, 197.99998474121
```

Classic's minimap is 140 across, so addons that hardcode a radius of ~80 to sit "just outside the
ring" land their buttons 29px INSIDE it here - the ring is at 109. Measure the frame; it is a child
coordinate space, so no scale conversion is involved. Fixed for our own button in #26.

---

## GetCritChance and GetHitModifier both work — MEASURED

```
GetCritChance()    ->  1.66      level 18 gnome warlock
GetHitModifier()   ->  0         a character with no +hit gear
```

Both MEASURED on 1.60.1.70009. Both therefore have build-verified producers and are scanned;
neither is on `RETIRED_FIELDS` any more.

`GetHitModifier` was the doubtful one, and it was measured twice — first with a two-state probe
that happened to be conclusive, then with the four-state one below, which agreed:

```
/run print(GetHitModifier and GetHitModifier() or "ABSENT")
0

/run local f=GetHitModifier if not f then ... end
RETURNED 0
```

The second reading is the one that settles it, because it is the one that *could* have said
something else. Four outcomes matter and they lead to four different decisions:

| printed | meaning | what you do |
|---|---|---|
| `ABSENT` | the global does not exist | drop the feature, or find its replacement |
| `THREW ...` | it exists and errors when called this way | wrong arguments, or wrong API - see `C_Item.GetItemIcon` |
| `RETURNED nil` | it exists and answers nothing useful | do not persist it |
| `RETURNED 0` | it exists and answers | persist it; decide separately whether to DISPLAY a zero |

> **Do not use `print(f and f() or "ABSENT")`.** It reads well and it cannot tell two of those cases
> apart: `nil or "ABSENT"` is `"ABSENT"`, so a function that exists and returns nil reports as
> missing. `GetProfessions` on this client returns `nil x7` and would print `ABSENT` under it. That
> is the exact misdiagnosis this section exists to correct, and the line above was briefly
> prescribed here as the recipe for avoiding it.
>
> It was the first thing run for `GetHitModifier`, and its answer did stand — `0` can only come
> from a call that returned `0`, because both failure cases print `ABSENT`. A truthy answer is
> conclusive under the bad probe; that is the only thing it is good for, and it is luck rather than
> method: the same line would have reported `ABSENT` for a function that exists.

```
/run local f=GetHitModifier if not f then print("ABSENT") else local ok,v=pcall(f) print(ok and "RETURNED "..tostring(v) or "THREW "..tostring(v)) end
```

ONE `/run`, deliberately: a `local` does not survive between chunks, so splitting it over two lines
leaves `f` nil on the second and the probe reports `ABSENT` for everything. 150 characters with the
slash command, inside the edit box's 255 limit.

**VERIFIED IN GAME on 1.60.1.70009**, not merely reasoned about: pasted into the chat box as one
line, it printed `RETURNED 0`. So the length, the quoting, the `pcall` on a bare global and the
single-chunk `local` all work on this client, and the four branches were checked against all four
outcomes locally first. Copy it as-is.

Before this, "the Combat row did not render in game" was being read as evidence the function was
gone. It was evidence of a zero. Two rounds of comments in this repo asserted it was "a pre-WoD
global removed when hit rating was" — it is in the dump at line 4912 with a full signature, and it
runs.

**What is still unobserved is a NONZERO reading.** It reports the hit percent your GEAR adds, so
zero is the correct answer for a character with none, and no character with +hit has been measured.
That is handled in the display rather than by withholding the field: the Roster's row has no
`allowZero`, so it appears only for a character that actually has some. And the row is labelled
**"Bonus Hit"**, not "Hit Chance" — "Hit Chance 0%" would be telling the player they always miss,
which is the label being wrong rather than the number.

The general rule, which cuts both ways: presence in the dump says nothing about behaviour, and
absence of a rendered row says nothing about presence. For a value you intend to PERSIST, get one
live reading that separates all four cases above before you write a producer for it — and check that
the probe you wrote can actually express them, which the first one here could not.

---

## Other stats

```
UnitDefenseSkill("player")  ->  1, 0           (base, modifier — same contract as UnitDefense)
UnitStat("player", 1)       ->  24, 24, 0, 0
UnitAttackPower("player")   ->  31, 0, 0
GetXPExhaustion()           ->  nil            (not rested)
UnitXPMax("player")         ->  400
```

---

## Still to measure

1. ~~Bank~~ — **answered**, see above.
2. **Saved instances — shape to confirm at launch.** `GetNumSavedInstances()` was 0 and a raid lockout
   isn't obtainable on the beta, so `GetSavedInstanceEncounterInfo` ordering can't be confirmed.

   Consequence is limited to one feature, not the whole plugin. `GetSavedInstanceInfo` returns
   `encounterProgress` and `numEncounters` directly, so the **lockout grid and "X/Y bosses" progress
   need no ordering assumption**. Only a *named* per-boss kill list would: `ScanSavedInstances` in
   `Core.lua` encodes kills as a positional bitmask by encounter index, and reading it back as names
   means mapping those indices onto a static boss list. If Forever's ordering differs, that renders
   confidently wrong names.

   **The ordering question is now designed away** (#17, 2026-10-10). No static list is ever read
   against a killmask (the achievements' lists in `RAIDS.listed` feed only the raid name's
   tooltip). Instead `ScanSavedInstances` keeps each boss's name from the same
   `GetSavedInstanceEncounterInfo(i, e)` row as its kill flag (Retail shape assumed: `bossName,
   fileDataID, isKilled`; a row not shaped that way teaches no names), in
   `AltStableConfig.raidEncounters["<name>@<difficulty>"]`, account-wide and not synced. Every
   later scan re-checks the list: any boss found at another index marks the raid `unstable` for
   good (even alongside a rename), while a rename in place or bosses added at the end replace the
   list. Bosses dropped at the end keep the longer list beside the new one (`longest`, #745), so
   a save with the secret boss and one without are both named, whichever was scanned last. A cell names its bosses only when the mask's kills add up to the lockout's
   progress, so an absent mask at 3/8 is "not known", not "nobody killed". The tooltip names bosses only from a stable list as long as the lockout's
   boss count, otherwise "X/Y".

   **Measured 2026-12-30** (1.60.1.71619, `/fp as instances`, three raids). `GetSavedInstanceInfo`
   returns 14 values: `name` (localized, seen by a koKR player), lockout id, `reset`, `difficulty`,
   `locked`, `extended`, idMostSig, `isRaid`, `maxPlayers`, `difficultyName`, `numEncounters`,
   `encounterProgress`, extendDisabled, **`mapID`**: 249 Onyxia's Lair, 2981 Hyjal Summit, 3052 The
   Barrow Deeps. `ScanSavedInstances` stores known raids under their English name by that ID (#781).
   A save past its reset stays listed with `reset` 0 and `locked` false.
   `GetSavedInstanceEncounterInfo` returns `bossName, nil, isKilled, false`, the shape assumed. The launch raids are Barrow Deeps (8 bosses, achievement 62035), Hyjal
   Summit (13, 62034) and Onyxia's Lair (1, 684); the achievements' criteria order is not the
   encounter order and is not used.
3. ~~**Professions** — re-run on a character that has some.~~ — **answered** on 70124, see
   "Measured with professions" under Professions above.
4. **Gear slot 18** (ranged/relic) — needs a character with something equipped there.
5. ~~**`GetFramesRegisteredForEvent`'s return shape**~~ — **answered live**, see above. The
   unregister count came back `1` where a table read scored `0`, which can only happen if the
   first return value is a frame. A probe line would still be tidier than inference if one is
   ever added.
6. **Does the camera subsystem read *any* `test_*` CVar on this client?** — **partly answered.**
   `test_cameraOverShoulder`: **yes**, it is read and honoured (below). `test_cameraDynamicPitch`:
   **unknown** — measured inert on 69913, never re-measured, and the thing that explained the
   shoulder offset was never ruled out for pitch. This item stays open until someone clears
   `CameraKeepCharacterCentered` and tries pitch again.

   > **CORRECTED, 2026-09-25 (build 1.60.1.70009).** This item used to read "answered, and the
   > answer is no", struck through as closed. It was neither. `CameraKeepCharacterCentered`
   > re-centres the character regardless of the shoulder offset, so the offset was being applied
   > and then immediately cancelled. Set that CVar to 0, as DialogueUI 1.0.5-f does (it comments
   > the line "11.0.2 Fix"), and the offset visibly shifts the character. Confirmed in game on
   > 70009.
   >
   > Set `CameraKeepCharacterCentered` and `CameraReduceUnexpectedMovement` to 0 alongside
   > `test_cameraOverShoulder`, and restore all three afterwards. Neither of those two is a `test_`
   > CVar, so neither needs the experimental-confirmation suppression the offset write requires.
   >
   > *Provenance, inferred not measured:* DialogueUI's "11.0.2 Fix" comment is the only evidence
   > for when `CameraKeepCharacterCentered` arrived upstream. Nothing here pins this client's
   > Mainline base to a particular release — the `.toc` says `Interface: 16001` and the nearest
   > comparison in this file is against a 12.1.0 addon. What is *measured* is that the CVar exists
   > on 70009, reads non-nil, and does what the fix depends on; the version story is a guess and
   > the fix does not rest on it.
   >
   > The lesson is not about CVars. "The client ignores this" and "the client obeys this and a
   > second setting undoes it" produce the SAME observable, and only one of them is a dead end.
   > A working addon doing the same thing was the cheapest way to tell them apart.
7. **A NONZERO `GetHitModifier`.** The function works — measured twice, `0` and `RETURNED 0`, the
   second under a probe that could have said otherwise — but it returns
   the hit percent your GEAR adds, and the character measured had none, so no nonzero reading has
   ever been seen on this client. Nothing incorrect is displayed either way: the Roster's Bonus Hit
   row has no `allowZero` and hides at zero. If you equip something with +hit and the row stays
   away, that is the case to report.

## What is under the cursor: GetMouseFoci, and it is a list

`GetMouseFocus` is **gone**. It was removed in 11.0 and this client is
Mainline-derived, so the call every older addon uses is simply absent — one more
false friend, and a silent one, because `GetMouseFocus()` on a nil global is a
"attempt to call a nil value" at the moment a player hovers something rather
than at load.

```
GetMouseFoci() -> region:table      [Input]      -- 1.60.1.70009 dump, line 5029
```

Plural, and it returns a **list**: more than one frame can be under the pointer,
and the one you want is often not the first. Read it as a list.

**Telling a list from a tuple needs care.** A widget IS a table with no array
part, so `type(foci) ~= "table"` cannot distinguish "a list of frames" from "one
frame, returned as the first of several values". Ask the first value whether it
answers `GetObjectType` — a frame does, a list does not. Guessing wrong here
reports "nothing under the cursor" while the thing is plainly hovered, which
sends you looking in the wrong place entirely.

`Tools/AltStableProbe/WhatIcon.lua` (`/fp as icon`) is the working example.
## A file id cannot be validated; a path can

Measured 2026-09-26 on 1.60.1.70009:

```
/run local t=UIParent:CreateTexture() t:SetTexture(999999999)
     print(t:GetTexture(), t:GetTextureFileID())
999999999   999999999
```

A **file id is stored, not resolved**. A nonsense one is echoed straight back by
both `GetTexture` and `GetTextureFileID`, so nothing you can ask a texture will
tell you the art is missing — the only symptom is that it draws nothing.

**A path is believed to be different — NOT MEASURED.** The plausible story is
that the client resolves a path to a file id and can fail to, making
`not tex:GetTexture()` after `SetTexture(path)` a real check. Nothing here has
tested it. To settle it:

```
/run local t=UIParent:CreateTexture() t:SetTexture("Interface\Nope\Nope")
     print(t:GetTexture(), t:GetTextureFileID())
```

Two reasons to doubt it rather than assume:

- `Plugins/Instances/AltStableInstances.lua`'s `LoadTexture` is cited as proof
  that paths are checkable, but it is only ever called on **addon** TGAs — and
  this repo already recorded, at `Plugins/Roster/AltStableRoster.lua`, that the
  client has **no FileDataID for an addon's own files**. So the one exemplar may
  be vacuous for the only paths it is used on. Delete a
  `Media\Raids\scene-raid-*.tga` and see whether `LoadTexture` still returns
  true.
- `GetFileIDFromPath` is a different function with a different caller
  (`API.TextureExists` in `Compat.lua`), and it has that same addon-file caveat:
  it returns nil for art the addon ships, so guarding on it **rejects real
  textures**. Roster removed exactly such a guard for that reason. Do not reach
  for it on the strength of this note.

**The trap, which is the measured part.** "Set it and check whether it took"
reads as prudent and, for a file id, can never fire. A fallback behind that
check is worse than none, because it claims the case is handled: a build that
renames the id gives a blank frame, no error, and a green suite saying
otherwise.

**What to do instead when there is no path.** Draw the fallback rather than
deciding it: put the known-good art on a lower layer and the file id over it.
An id that does not resolve draws nothing, so the layer beneath shows through —
no check, no branch, nothing to be wrong about. `SheetUI.lua`'s
`ApplyRosterIcon` is the worked example.

**With one condition: the top texture has to be opaque.** The measurement above
says a *missing* id draws nothing; it says nothing about how much of the frame a
*valid* one covers. Transparent pixels in the upper art reveal the backup at all
times, which trades a hypothetical future defect for a visible present one — so
look at it before shipping the pair. Checked for the Who-tab icon on 2026-09-26:
opaque, no bleed-through.

Finding the file-id half took a reviewer to doubt the check and one line in game
to settle it. The stub had been written to the same assumption as the code, so
the suite agreed with the mistake — and then the first correction asserted the
PATH half just as confidently, with no measurement behind it either. Hence the
caveat above rather than a second confident claim.

## A model frame auto-frames, so a render tells you nothing about size

Measured 2026-09-26 on 1.60.1.70009, building the Roster's scene view (#15).

`DressUpModel:SetUnit("player")` fits the model to the frame. That is the useful
behaviour almost everywhere and the wrong one here: it means the rendered image
is the same size for every race, so a screenshot of the stage carries **no
information about how tall the character is**.

Nine characters captured on one stage, as a fraction of screen height:

```
karvel-morvellan   0.609      karvel-kolbrand    0.641
morvellan-redwater 0.614      karvel-kaswynne    0.643
karvel-dorwick     0.635      karvel-marrowind   0.649
karvel-sandover    0.635      karvel-selwyn      0.649
karvel-merrowind   0.640
```

A 6.6% spread, across a set including a gnome and several elves - races that
differ by roughly 40%. The 0.609 is the gnome; it is not meaningfully shorter
than anyone else.

**The trap is that a plausible wrong explanation fits.** The cutout pipeline
supersamples every image to a common height, so "the resampling flattened it"
looks like the answer, and recovering the pre-resample size looks like the fix.
It is not, and it does not: the flattening happened in the model frame, before
the screenshot. Two rounds of work went into recovering a number that was never
there.

**What to use instead.** `UnitRace()`'s fileName and `UnitSex()` are recorded per
character already, and a race-to-height table is exact, needs no capture, and
cannot drift with resolution or UI scale. To measure it from a render instead,
the stage has to stop auto-framing - a fixed camera distance and position via
`SetCamDistanceScale` / `SetPosition`, identical for every capture - and every
existing cutout has to be retaken against it.


---

## A menu of our own, and why MenuUtil went unused — UNMEASURED

`MenuUtil` is present on this client (32 functions), and it is the modern Retail
route. `AltStable`'s character menu (`CharacterMenu.lua`, #69) does not use it.

**What is actually known:** that the table exists and how many functions it has.
Nothing here has called `MenuUtil.CreateContextMenu` on this client. The decision
is a judgement, not a measurement, and it should be read as one. To settle the
first half of it:

```
/run MenuUtil.CreateContextMenu(UIParent, function(_, root) root:CreateButton("hi") end)
```

**The judgement.** Two of the reasons are about this client and one is about this
addon:

- *Present is not behaves.* That has been wrong repeatedly on this port, and a
  menu is not something Lua can interrogate the way it can a return value — you
  find out by looking at the screen.
- *The showcase problem is not hypothetical.* While the sheet is open the addon
  hides the game UI with `SetUIVisibility(false)`, and **no strata makes the
  child of a hidden parent draw**. The cure is to reparent out from under
  `UIParent` (`AltStable.LiftAboveHiddenUI`), which needs a handle to the frame.
  A menu built by somebody else does not reliably hand one over. This already bit
  the hide confirmation once, where a `StaticPopup` is likewise a child of
  `UIParent`. (Since #199 AltStable shows no `StaticPopup` at all. **MEASURED
  1.60.1.70205** by LibShowcase: showing one from addon code, or reparenting,
  raising or hooking one, taints the shared dialog pool, and the player's Quit
  then fails with `ADDON_ACTION_FORBIDDEN ... ForceQuit()`. Our prompts are our
  own frames, in `Prompt.lua`.)
- *The addon has its own dark theme*, so a Blizzard-styled menu over it is the
  inconsistent choice rather than the consistent one.

**What hand-rolling costs**, listed because it is the honest price and because
each item is a real bug somebody will otherwise rediscover:

| Concern | What goes wrong | What was done |
|---|---|---|
| Dismissal | nothing closes the menu, or the catcher eats the menu's own clicks | full-screen catcher as a **sibling below** the panel under one root; the panel takes the mouse itself so its padding does not fall through |
| Escape | `UISpecialFrames` closes the **sheet** instead — the sheet is registered too and comes first, and only one frame closes per Escape | the menu handles `OnKeyDown` itself and propagates every other key, or it is a menu you cannot walk away from |
| Cursor | `GetCursorPosition()` is in **physical pixels**, an anchor offset is in the frame's own units | divide by `GetEffectiveScale()`, then clamp to the screen |
| Lifetime | the menu outlives the window that raised it | the sheet's `OnHide` closes it — otherwise a full-screen click-catcher stays over the game, eating every click |
| Ordering | the action runs while the menu is still up, and the catcher swallows the first click at the confirmation it just raised | close first, then dispatch |

**Reparenting is idempotent now.** `_TakeOut` in `SheetUI.lua` previously saved
the frame's strata and scale on every lift, so lifting twice saved the *lifted*
values and the restore afterwards left the frame permanently at
`FULLSCREEN_DIALOG`. The two callers that existed each guarded at their own end,
which put the trap one careless caller away. The flag lives on the frame now.

### `SetPropagateKeyboardInput` in combat — UNMEASURED

Mainline's API documentation marks this method **restricted**, and Forever's own
`DialogueUI` guards it with `not InCombatLockdown()`. The build-matched dump
proves the method *exists* on 1.60.1.70009; it says nothing about whether
calling it in combat throws here.

That matters for anything that grabs the keyboard, because the grab and the
release are the same mechanism: `EnableKeyboard(true)` routes **every** key to
your frame, and `SetPropagateKeyboardInput(true)` is how each one is handed back.
If the release is unavailable, a frame that grabbed the keyboard swallows the
movement keys with no way to let go.

`CharacterMenu.lua` is written to be correct under either answer rather than
betting on one:

- the keyboard is taken **out of combat only** — not grabbing it costs Escape,
  which the sheet's own `UISpecialFrames` entry still answers; grabbing it and
  failing costs walking;
- **propagation is reset to true when the menu opens.** It is frame state that
  outlives the menu, and the last key of the previous opening is usually Escape,
  which set it to *false*. Inheriting that is how the first key of the next
  opening gets eaten;
- **the keyboard is released on `PLAYER_REGEN_DISABLED`.** The guard above only
  sees combat that was already running when the menu opened; this is the menu
  that was already open when the pull started;
- **and released again if the propagation call ever fails.** A `pcall` on its
  own preserves the handler and leaves the frame keyboard-enabled with its last
  propagation state — which swallows the key just as completely as an error
  would. Releasing the keyboard is the only thing that actually restores
  movement, because it stops the keys arriving at the frame at all;
- Escape closes the menu whether or not the propagation call took.

**The trap here is worth stating on its own**, because catching the exception
looks like handling it: *surviving is not working*. The first version of this
guard `pcall`ed the call and tested that pressing W did not throw. It did not
throw, and W still did not reach the game. The reachable sequence is open →
Escape → open again → enter combat → press W.

**To settle it**, with the character in combat:

```
/run local f=CreateFrame("Frame") f:EnableKeyboard(true)
     print(pcall(f.SetPropagateKeyboardInput, f, true))
```

`false` plus an `ADDON_ACTION_BLOCKED`-shaped message means the restriction is
live on this client and the guards above are load-bearing rather than cautious.

### `C_PlayerInfo.GetDisplayID()` does NOT change when you die — MEASURED

```
/run print(C_PlayerInfo.GetDisplayID(), UnitIsDeadOrGhost("player"))
56658   false        -- alive
56658   true         -- a ghost, mid corpse run
```

Same character, same session, 1.60.1.70009. **The display id is identical in
both states.** A ghost is a different *model* on screen and the same display id
to the API.

**This disproves a theory that was briefly in the code.** The portrait
pipeline's look fingerprint (`LookFingerprint` in the probe's `Render.lua`, removed
in #89 when capture moved into the addon without auto-capture — see git history) includes the display id, and a live corpse run produced three
captures in as many minutes, each announced as "gear changed since your last
portrait" on a character that had picked nothing up. Two events per death is the
shape a value flipping and flipping back produces, the gear half could not
explain it because equipment stays equipped while dead — so the display id was
blamed, and a substitution was written to keep the "ghost display" out of the
fingerprint.

There is no ghost display. The substitution was removed; it guarded against
something that does not happen.

**The symptom is real and the cause is still unknown.** It is one of the
nineteen equipment slots, since that is all the fingerprint has left.
`LookFingerprint` now reports *which field* changed rather than only that
something did, so the next occurrence names the slot instead of prompting
another round of reasoning.

**The lesson is the one this file already carries twice.** The theory was
plausible, fitted every observed fact, and was wrong. It had been written down
as "REASONED, NOT MEASURED" with the `/run` that would settle it — and settling
it took one line and thirty seconds. Cheap to check, expensive to assume; check
first next time.

Separately: `UnitIsDeadOrGhost("player")` does what it says, covering both
face-down and ghost, and the capture guards that use it stand on their own
merits — a portrait of a wisp is not a portrait, and hiding the interface for
three seconds during a corpse run is its own bad idea. Those are not affected by
any of the above.

---

## `## SavedVariablesMachine` is never written — MEASURED

`AltStableProbe.toc` declares all three scopes:

```
## SavedVariables: AltStableProbeDB
## SavedVariablesPerCharacter: AltStableProbeCharDB
## SavedVariablesMachine: AltStableProbeMachineDB
```

The first two round-trip since 1.60.1.70009 (#23). The third produces **no file
anywhere under `WTF`** — checked with a recursive search of the whole tree, not
just the expected folder. The in-game symptom is the probe's own
`SV never loaded` line naming `machine` thirty seconds after login, every login.

This is the distinction that line exists to force: *not loaded* covers both "the
client wrote a file and did not read it back" and "the client never wrote a file
at all", and **nothing in Lua can tell them apart** — the global is nil either
way. Only the disk can, and here it says the second.

So machine scope is simply unsupported on this client. Do not store anything in
it, and do not read a nil `AltStableProbeMachineDB` as a bug.

The probe no longer watches machine scope at all, and no longer reports the two
that work. A status line saying "still fine" at every login is one nobody reads,
which is how the day it says something else gets missed — so the login report is
silent while the stores load and loud when they do not, and the counts moved to
`/fp as savedvariables` where somebody investigating persistence will look for
them.

## Translucent surfaces: what an addon can and cannot do about legibility

There is **no blur**. An addon has no shader access and no API that hands it the
rendered scene, so anything translucent shows the world through it *sharp* — and
moving, because the world moves and the frame does not. This is a fixed property
of the client, not a thing to tune around.

Two consequences worth writing down, because both were discovered the expensive
way while glassing this addon:

**A translucent reading surface fails while the camera moves, not while it is
still.** A screenshot of small text over a 0.86-alpha panel looks fine. The same
panel with the camera turning behind it does not, because 14% of a moving scene
reaches the glyphs. Judge any body alpha during movement or do not judge it.
`SetShadowOffset(1, -1)` sharpens letter edges and does nothing about this — it
is for text over a surface that is *already* readable, not a fix for one that is
not.

**Overlay alpha is not additive, and the step shrinks as the surface brightens.**
A white overlay at `s` over a composited surface at `C` lands at:

```
C + s * (1 - C)
```

So the same overlay that lifts a 0.05 surface by 0.033 lifts a 0.20 surface by
only 0.028. Replacing absolute row colours with overlays therefore preserves the
old spacing only over a dark, *consistent* surface. Over a translucent one the
contrast varies with whatever is behind the window, which is a second reason a
reading surface wants to be opaque.

## GameTooltip is shared state, and the risk is the restore

`GameTooltip` is one frame the client reuses for everything: our rows, a quest
giver, another addon's item counts. Two consequences for anything that restyles
it.

**It changes hands without hiding.** `SetOwner` can be called on a tooltip that
is already visible, so an `OnShow` hook alone never sees the moment it stops
being yours. Post-hook `SetOwner` as well — `hooksecurefunc(GameTooltip,
"SetOwner", ...)`, the table-method form — and route both to one idempotent
reconcile that asks "is this ours right now" rather than tracking transitions.

**Hiding the stock border is a debt.** If it is suppressed while your material
is up, every failure to restore leaves the game's own tooltips and every other
addon's borderless until a `/reload`. Record the restore *before* the change
that needs it, restore the value you found rather than an assumed `1`, and only
if it is still the value you set — another addon that has moved it since has an
opinion more recent than yours.

The border lives in `GameTooltip.NineSlice` on an 11.x client. **Unverified on
Forever**, so check for it **before building anything**, not at the point of
hiding it: guarding only the hide gives an unrecognised client the worst of both
— your material drawn over a stock border that is still fully there. Require it
to be *readable* as well as writable, because an alpha you cannot read is one
you cannot give back.

Check the **type**, not the truthiness. A frame that answers every unknown field
with something callable — which is what a chaining test harness does, and the
same shape as "a function in the dump is not a working function" — makes
`if tt.NineSlice then` true for a tooltip that has no border container at all,
and the next index errors on a frame every addon shares. Comparison tooltips (`ShoppingTooltip1/2`)
are separate frames and are not covered by anything done to `GameTooltip`.

Related, and already recorded above: `GameTooltip:HookScript("OnTooltipSetItem",
...)` is gone here — `TooltipDataProcessor.AddTooltipPostCall` is the
replacement. `OnShow`/`OnHide` are ordinary frame scripts and still work.

## UIPanelScrollFrameTemplate works here, measured

The probe avoids it on purpose — "that template still exists on Mainline but its
scrollbar internals changed in 10.1, and this is the one piece of UI that has to
work on an unfamiliar client" — and that caution was never tested against the
addon, which uses it in three places: the Options panel, the export window and
`AltStableBodyScroll`, the main table.

**Measured on 1.60.1.70009 with `scriptErrors` on**: opening the sheet, switching
sections and scrolling the table produces no error from any of them. So the
template is fine for this usage and the probe's caution does not need porting.

What prompted the check is worth keeping too: another addon was erroring in
`Blizzard_SharedXML/SecureScrollTemplates.lua:76`, inside
`ScrollFrame_OnScrollRangeChanged` — a handler our own scroll frames also run.
Somebody else's error is a reasonable prompt to check your own use of the same
template; it is not evidence that yours is broken.

## A character's look is readable only in the barber's chair — MEASURED

`C_BarberShop.GetAvailableCustomizations()` returns nothing away from a barber (owner's `/dump`,
1.60.1.70450: "empty result"), and no other call carries the customization choices. The whole
finding, with what was ruled out, is in the canonical porting guide ("Reading a character's
customization choices"). `Appearance.lua` builds on it: the look is recorded when the chair
opens and when a change is paid for, as one synced string field, `look` (its header has the
format).

Seen in game on 1.60.1.70450 (night elf, the Appearance panel): option names are all filled
(Skin Color, Hair Style, Eyesight, Feathers...). Choice names are filled for styles ("Shy",
"Winged", "Hoops", "Both") and empty for Face and most colours, which carry a swatch instead;
Hair Color 9 is named "New 30", a placeholder in the client's own data. So number + name-or-swatch,
as the barber shows them, is the right display.

## Who is in game on our other account: ask, don't look — MEASURED

Measured on 1.60.1.70938 (`/fp steps as online`, `Tools/AltStableProbe/Online.lua`, two accounts
under one Battle.net account, both Horde, the sheet open on one; Last Online, #337/#338):

- **LibAccountSync's peer list is routing, not presence.** For an account Battle.net shows blank,
  the library keeps the last binding while that account is online at all (`GameFor`, learned
  branch). Taking "online" from it read a character Online after it logged off to another one.
- **The library's sender lags a character switch.** A message from the new character arrived
  attributed to the old one 13 s after the switch. Who is playing comes from the message itself:
  `HERE8|?|<guid>` / `HERE8|!|<guid>` / `BYE8|<guid>` name their character.
- **A bye sent at `PLAYER_LOGOUT` arrives on a `/reload` and is lost on a logout to the character
  list.** Three tries: two /reloads delivered within 1 s, one logout never arrived (the library
  had taken it). The 50 s silence ends a character that left without one.
- **Discovery is one-sided.** The account that stayed in game never found the other in Battle.net's
  game accounts (it is learned only when it speaks), while the other saw it at once. After a
  /reload, nothing passed for a minute: the other side still had us as known and never spoke
  first. So a bye also drops the sender's handshake, and the next ping asks it afresh.
- Answers came back within 1 s of each question.

## Bag space: free slots, bag families, the bank's tabs — UNMEASURED (#346)

The Bags column reads, all in the 1.60.1.70938 dump and none yet confirmed in game:
`C_Container.GetContainerNumFreeSlots(bag)` (free slots, and the bag's family: 0 for a bag that
takes anything), `C_Container.ContainerIDToInventoryID(bag)` with `GetInventoryItemID` (which bag
sits in a slot; Retail numbers bag 1 as inventory slot 31, never assumed here), and
`C_Bank.FetchMaxNumBankTabs(Enum.BankType.Character)` (9 expected, as the bank UI's padlocks say).
Read on `BAG_UPDATE_DELAYED`, and for the bank on `BANKFRAME_OPENED` (again a second later),
`BANK_TABS_CHANGED` and every bag update while it is open. To confirm: the free count follows
looting, a bag swap shows, a quiver or soul bag reports a nonzero family, the bank's tabs read on
opening, and whether Forever has reagent bags at all.

## Well Rested: a talent that raises the rested cap — UNMEASURED (#352)

The Legacy talent **Well Rested** is spell 1225478: "Your rested experience accumulates $s1% faster
and your rested experience cap is increased by $s2%." In `SpellEffect` (70862) its three effects
(auras 386, 4 and 656) all carry 20; Wowhead's tooltip (2026-11-15) reads 20% and 20%. The scan
records it with `IsPlayerSpell(1225478)` (in the dump's `_G` walk, undocumented). The Rested XP
column then takes the cap as 180% (150 x 1.2) and the rate as 1.2 times the base; a stored value
above 150% also counts as the talent. To confirm: the full value on a character with the talent
(180%, or 170% if the 20% is added), that `IsPlayerSpell` is true for it, and whether a Legacy
talent is per character or account-wide.

**Update (#526, 2026-11-26):**
- **A Legacy talent is per character** (#500): each character has its own Generic trait config.
- **Well Rested has five ranks** (node 110301, `maxRanks = 5`). GlassPanel's probe (its #81, 70374)
  measured the build-up at 5/5: 6.000% of a level per 8 h at an inn, Vanilla's 5% × 1.20, online and
  across a logout. Ranks 1-4 aren't measured. AltStable takes 4% a rank, the 5/5 text spread
  evenly, as GlassPanel does: 156% and 1.04× the rate at 1/5.
- **The rank comes from the alt's Legacy talents** (`legacyTalents`, #500). Without a reading, the
  scan's `wellRested` flag counts as 5/5. That flag is `IsPlayerSpell(1225478)`, true at any rank.
- **The 150% cap is seen in the data.** Alts stop at exactly 1.5 levels' XP: 19,350 of 12,900
  (level 14), 24,000 of 16,000 (16), 11,400 of 7,600 (10), 600 of 400 (1).
- **`GetXPExhaustion` can report more than the cap.** It returned 221% (19,472 of 8,800, level 11),
  203% (level 14) and 158% (level 21) on alts without the spell. The cause isn't measured.
  AltStable holds every value at the cap, the played character's live one too, and no longer
  takes a value over 150% for the talent.
- **The excess isn't real.** On their next logins (2026-11-26, 12:05-12:08) the same three alts read
  exactly 150%: 13,200 / 8,800, 19,350 / 12,900 and 37,800 / 25,200. Their XP bars were unchanged
  (11%, 48%, 42%), so no XP was earned. Rested XP only drains as XP is earned, yet the pool fell back
  to the cap. The over-cap reads came from quick logins (three alts in two minutes on 2026-11-25), and
  the cap held again on the next one. So the cap is shown, not the reported excess.

## Legacy Challenges: one state per Battle.net account — MEASURED (#373)

Measured on 1.60.1.70959, 2026-11-19, with `/fp steps as legacy` (`Tools/AltStableProbe/Legacy.lua`):
four characters on two WoW accounts of **one Battle.net account** (a hunter 21 and a priest 30 on
one, realm 1; a mage 30 and a druid 14 on the other, realm 7; all Normal realms).

- **The list.** `GetCategoryList()` has 29 categories. Walking them with
  `GetCategoryNumAchievements(cat, true)` and `GetAchievementInfo(cat, i)`, and keeping the
  achievements with `C_Traits.GetTraitCurrencyForAchievement(4225, id) > 0`, gives exactly **65
  challenges, all from ID set A** (61499-62054, 684, 62382, 63340-63342; flag 0x8000000). Set B
  (63969-64033) resolves by ID (valid, named, readable) but is worth 0 points here and is never
  listed: the listed set is the pool. (Set B is presumably Hardcore; no Hardcore character yet.)
  Categories: classes 15577-15585 (parent 15568), crafts 15587-15592 (parent 15586), PvP
  "Ranks" 15597, "Reputations" 15598 and "Season Journey" 15620 (parent 15595), and top-level
  "Dungeons" 15593, "Raids" 15594, "Adventure" 15596. `GetCategoryNumAchievements` with and
  without `includeAll` gave the same counts.
- **Credit is Battle.net-account-wide, not WoW-account-wide.** All four characters, on both WoW
  accounts, read the same 4 challenges `completed`, with the same dates: Novice Mage (earned on
  the second account's mage), Novice Priest (the first account's priest), Journeyman Enchanter,
  Novice Spelunker. Blizzard's window showed "Legacy Points 4 / 65" on both accounts.
- **`wasEarnedByMe` (13th return) is true on every character** for every completed challenge, and
  `earnedBy` (14th) is an empty string. Neither says who earned it: there is no per-character
  credit to show.
- **Criteria are Battle.net-account-wide too.** Every list read the same on all four characters
  (Novice Spelunker 6/6, Experienced Spelunker 2/10, Conqueror lists 0/13 and 0/8), though a druid
  of 14 has not done Gnomeregan. Checked criterion by criterion from the saved readings: all 145
  values (each criterion's done flag, quantity and requirement by `criteriaID`, and each
  challenge's completion) matched across the four characters. The probe's first comparison only
  counted done rows; it compares by `criteriaID` and quantity since (review of #380). A **craft** challenge has one criterion (type 7, asset = the
  skill line, flags 1, `quantityString` "48 / 150") whose quantity is the **account's best skill
  in that craft**: Alchemy 48, Blacksmithing 78, Engineering 89, Leatherworking 60, Tailoring 114
  on every character, the highest values AltStable holds across the alts of both accounts. A
  **BG reputation** challenge has one criterion (type 243, asset = faction ID, req 42000).
  **Field of Honor** has one (type 27, a quest). **Class**, **PvP rank**, **Valthalak** and
  **Lair** challenges have no criteria at all. A dungeon criterion is type 0 (creature, asset =
  NPC ID), 165 (encounter, Stratholme: Live) or 78 ("Ragefire Chasm or Hall of Thanes", asset 0).
  Every criterion has a non-zero `criteriaID` (10th return); 13 returns.
- **Explorer is the per-character exception.** Its one criterion (type 8) is Explore Azeroth,
  62053, whose criteria are Explore Eastern Kingdoms (62353, 23 parts) and Explore Kalimdor (62355,
  20 parts). Those counts differed between characters (0/23 vs 1/23, 0/20 vs 1/20).
- **Points.** `C_MajorFactions.GetCurrentRenownLevel(2802)` = 4 = the count of completed
  challenges, and `GetMaxAvailableTraitCurrency(4225, false)` = 65 (with `true`: 16, the
  per-character spending cap). Renown track (`GetRenownLevels(2802)`: 4 levels): 15 item 276236
  (Replica Ironforge Air Rifle; its name was nil until the item cached), 25 item 277714 Spectral
  Bear Cub, 40 item 277717 Spectral Bear Tabard, 55 item 277718 Reins of the Spectral Bear.
  `GetMajorFactionData(2802)` names it "Legacy Track", `maxLevel` 90.
- **Readiness.** At **`PLAYER_LOGIN`** (t = 0), on a warm start, before
  `RECEIVED_ACHIEVEMENT_LIST` (~2 s) and without Blizzard's Legacy UI loaded, the timeline read the
  list (65, all set A), the **count** completed (4) and renown (4), the same as at +10 s. It kept
  counts, not each challenge's flag, so it shows the count matched, not which four. The cold start (full exit) was checked at +10 s only, and so were
  the **criteria**: the timeline's samples at login, +1 and +3 s did not read them, so whether
  criteria are readable before `RECEIVED_ACHIEVEMENT_LIST` is not measured (the probe's timeline
  samples them since). The plugin keeps the last good criteria and re-reads on the achievement
  events, so it does not depend on the answer. Typing in the Legacy window's search box
  (`ACHIEVEMENT_SEARCH_UPDATED`) changed nothing the category calls return.
- **Not measured:** Hardcore (set B, and whether a Hardcore earn counts for Normal); a live earn
  (when renown and `ACHIEVEMENT_EARNED` arrive); a second Battle.net account.

## Legacy talents: one Generic config, per character — MEASURED (1.60.1.71139, #500)

Measured with `/fp steps as legacytree` (probe branch `probe/500-legacytree`) on three characters of
levels 1, 3 and 14, on 2026-11-26. The results are on #500.

- **The config:** one trait config of type `Generic` (3) holds the Legacy trees.
  - `C_Traits.GetConfigIDByTreeID(1118)` and `GetConfigIDByTreeID(1187)` both give it, and it's the
    only `GetConfigsByType(3)` entry. Each character has its own config ID.
  - `GetConfigInfo` gives `type = 3`, `name = ""` and `treeIDs = {1118, 1187, 1188, 1189}`, where 1118
    is an empty parent.
  - It's readable at `PLAYER_LOGIN` itself (0.0 s), at level 1 already: the trees are open from level 1.
- **The trees:** 1187, 1188 and 1189 have 9 nodes each.
  - Positions are on a 900-unit grid (x 2400-5100, y 850-3550). Arrows are `visibleEdges[].targetNode`.
  - The layout is the same on every character: node IDs, positions, types, entries and edges were
    compared on two characters.
  - Node `type`: 0 is one talent. 1 is tiered, with one entry per rank ("Talented", node 110298, has 5
    entries of spell 1225474). There's no choice node yet.
  - Two nodes per tree (1135xx) use spell 1317256, which `GetSpellName` calls "Unknown"; the game
    draws them as "?".
- **Points:** the 4225 row of `GetTreeCurrencyInfo(config, tree, false)` gives:
  - `spentInTree`, that tree's points;
  - `spent`, the total of all three trees;
  - `quantity`, the free points, shared by the trees;
  - `maxQuantity`, what the account has to spend so far: 4 on the account measured, while
    `C_Traits.GetMaxAvailableTraitCurrency(4225, true)` gave 16 and `(…, false)` gave 65.
    It equals `spent + quantity` (0 + 4, 3 + 1). The API marks `maxQuantity` optional, so
    AltStable falls back to that sum, and reads nothing without either.
- **Ranks:** `activeRank`, `currentRank` and `ranksPurchased` agree, and each tree's sum equals its
  `spentInTree`.
  - `activeEntry.entryID` is set on every node, even at rank 0.
  - `activeEntry.rank` is the entry's own rank, which Blizzard's tooltip passes to `GetTraitEntry`
    (`Blizzard_TalentDisplay.lua`). On a tiered node, with one entry per rank, it may differ from
    the node's rank; that wasn't measured, since no tiered node had a rank on the characters read.
  - Each node answers `GetNodeInfo` with its own `ID`.
- **Staged changes:** a talent picked without Apply makes `ConfigHasStagedChanges` true. `spentInTree`
  and the ranks then **include the staged pick**.
  - `excludeStagedChanges = true` reads the staged tree right but gives **-1** for the others, so it
    can't be relied on.
  - Read only while nothing is staged, checked before and after.
- **Events:** picking or undoing fires `TRAIT_NODE_CHANGED` and `TRAIT_TREE_CURRENCY_INFO_UPDATED`.
  Apply fires `TRAIT_CONFIG_UPDATED <config>`.
- **Tooltip:** `C_TooltipInfo.GetTraitEntry(entryID, rank)` returns the talent's tooltip, 3 lines, with
  an empty first line. `GameTooltip:SetTraitEntry` is its tooltip method (`TooltipDataHandler`).
- **Blizzard's Legacy window has no inspect mode:** `LegacyTreeTraitPanelMixin:SelectTree` always shows
  the current character's config. So AltStable draws an alt's trees itself (`Plugins/Roster/LegacyView.lua`).
- **Not measured:** a reset to zero, and a choice node (none exist yet).

## Completed quests: per character, ready at login — MEASURED (#374)

`/fp steps as quests` (`Tools/AltStableProbe/Quests.lua`), build 1.60.1.70959, 2026-11-19, two
characters of one WoW account (Drawena: Skyborne mage, Alliance, level 3; Draveka: Orc mage,
Horde, level 30).

- **`C_QuestLog.GetAllCompletedQuestIDs()`** returns a plain array of quest IDs (Draveka 344,
  IDs 2-99582; Drawena 4), already complete at **`PLAYER_LOGIN`** (t = 0) and the same at
  entering the world, +1, +3 and +10 s. Cost: about **3 ms** for 344 IDs.
- **Per character.** The quest only Drawena had done (92481) reads `false` for
  `IsQuestFlaggedCompleted` on Draveka and `true` for `IsQuestFlaggedCompletedOnAccount`. So the
  completed list is the character's, and the `OnAccount` variant is account-wide (870, done on
  the Horde character, read `true` for it on the Alliance one).
- **Shared quests are real ones.** Draveka's list also holds 92460, 92461 and 93552, three Zephras
  Isle starter quests: he did them himself, in a group (the owner, 2026-11-19), not by account
  credit. No sign of account-wide quest credit in the completed list.
- **`QUEST_TURNED_IN` comes first:** inside the handler, the quest is **not yet** in
  `GetAllCompletedQuestIDs()` and `IsQuestFlaggedCompleted` is `false`; 0.5 s later both are
  true. Re-read after a short delay, never inside the handler.
- **Titles are not cached.** `C_QuestLog.GetTitleForQuestID` returned a title for only 53 of IDs
  1-100000 (431 ms for the scan), and none of the sample quests (done or not). A quest list needs
  its own names. No `Request*` call was made.
- **Races:** `UnitRace` gives Skyborne as race **95** ("High Order Skyborne", Alliance). The
  client also knows **96** "Windshaper Skyborne", so bits 32 and 33 of a race mask are Forever's,
  as in QuestieDB's masks. `C_CreatureInfo.GetRaceInfo` lists races up to 96, Retail's included.
- **Zone names:** `C_Map.GetMapInfo` names 51 zone maps (type 3) in 1400-1470 and 2400-2800,
  localized: the 47 Classic ones plus Mount Hyjal 2482, Zephras Isle 2521 (parent 947), Riverglades
  2548 (parent 1415), Shen'dralas 2652 (parent 1414), and a second Zephras Isle 2665 (parent 0). No
  dungeon maps (type 4) in those ranges.

## The daily Real flags (#771): known from data, partly MEASURED

Each boss's Tarnished Undermine Real (currency 3469) sets a **hidden quest flag** on the character,
read with `C_QuestLog.IsQuestFlaggedCompleted(id)` and cleared by the daily reset. Gathered
2026-12-29, client tables at 1.60.1.71619.

- **The IDs** are in `Tools/AltStableProbe/Reals.lua`: 83 bosses. The source is
  [AllTheThings](https://github.com/ATTWoWAddon/AllTheThings) (MIT), whose players reported them
  one by one: 79 bosses individually, and 100486-100489 for Shaper's Terrace's four crystal bosses
  (Cinder, Snowtalon, Bolt, Vitrix) without saying which is which.
- **All 83 are in the client's `QuestV2` table**, which holds IDs only. Wowhead has none of the
  ones we asked for.
- **A second, independent check** covers 50 of them. In `SpellEffect`, effect 16 of a
  "Boss Kill Tracking [DNT]" spell sets each flag in 83937-83998, and within a dungeon those spells
  are numbered in the **alphabetical order of the boss names**. It holds for the 12 Blackrock Spire,
  11 Dire Maul, 13 Scholomance and 14 Stratholme bosses. Blackrock Depths doesn't follow it, and the
  961xx and 1004xx flags have no such spell.
- **83967 is a flag with no known Real.** By both orders it is Tsu'zee, Dire Maul West's rare. 83935
  and 83936 exist too, with no spell: unknown.
- **Set by the loot, not the kill** (reported to AllTheThings): with Vectus and Marduk both killed and
  only Vectus looted, only his flag was set.
- **Measured 2026-12-29 with `/fp as reals`** (1.60.1.71619), one level-60 character, 11 bosses killed in
  Sunken Temple, Blackmaw Hold and Shaper's Terrace:
  - **The loot sets the flag, not the kill.** For 9 of 9 clean cases nothing changed at the kill or with
    the loot window open, and the flag was there 0.5 s after the Real (the first look).
  - **The crystal bosses:** Bolt 100486, Cinder 100487, Snowtalon 100488, Vitrix 100489.
  - **A kill can end with no Real.** Morphaz (3586, with Hazzas) was looted empty and 96188 stayed clear,
    so the pair still reads as available. Players say those dragons don't always drop loot. Whether
    Hazzas's corpse was looted, or held the Real, isn't known.
  - Four Reals gained at once outside any dungeon set 96075, 96076, 96087 and 96088, which aren't boss
    flags of ours. Their source isn't known.
- **The daily reset clears them** (measured 2026-12-30): the 10 flags that character set on the 29th were
  all clear at its first login after the next reset. The minute they clear wasn't seen.

## A zone's map art is bare parchment without its overlays (#771, 1.60.1.71619)

- `C_Map.GetMapArtLayerTextures(uiMapID, 1)` gives only the base tiles. Seen in game on Searing
  Gorge (1427), 2026-12-29: parchment and a few mountain lines, no road or name.
- The world map adds the explored areas from `C_MapExplorationInfo.GetExploredMapTextures`, which
  returns only what the **character** has explored.
- The whole set is in the client's tables: `UiMapXMapArt` (the zone's art), `WorldMapOverlay` (each
  piece's size and offset) and `WorldMapOverlayTile` (its 256-pixel files). The last file of a row
  or a column is cut to the next power of two, as `MapExplorationDataProvider.lua` lays them.

## A frame over a nested ScrollFrame hides its children, whatever their level (#777)

Seen in game 2026-12-29. An opaque frame, sibling of a `ScrollFrame`, hid cells inside that scroll
frame whose frame level was higher than its own. Rows outside the scroll frame, raised the same way,
did show over it. So the scroll frame's children seem to be drawn as one group. Put a backing in the
same scroll child as what it goes behind. Tests that compare frame levels can't see this.

At a scroll frame's edge the client also cuts **text a pixel later than textures** (4K, same day), so
a backing inside the scroll frame can't hide it: a row that should be out of sight has to have its
words hidden.

## Guild, zone, durability, mail at expiry, XP lock — MEASURED (1.60.1.71139, #508 #395 #515 #517 #516)

Measured with `/fp steps as synced` (probe branch `probe/synced-fields`) on 2026-11-28, on a guilded
level-21 character in Orgrimmar and Ragefire Chasm, and a guildless level-10 one in Dun Morogh. It
answers what the synced-fields plan (#508) needed to know.

- **Guild: membership first, the details a moment later.**
  - On the guilded character, the events that fire before `PLAYER_LOGIN` read `IsInGuild() == false`
    first. That was the only `false` seen on it.
  - Then `IsInGuild() == true` with `GetGuildInfo("player")` still `nil, nil, 0`. This happens **after**
    `PLAYER_LOGIN` too: a `GUILD_RANKS_UPDATE` about 1.2 and 1.5 s into the two guilded logins (Codex
    review of #572). The next `PLAYER_GUILD_UPDATE` brought `"Parse Partout", "Member", 5`.
  - The samples scheduled at +0 s (a `C_Timer.After(0)`, which ran after those events), +1, +2, +5
    and +10 s had the name and rank, as did every later event.
  - The guildless character read `IsInGuild() == false` with `nil, nil, 0` throughout.
  - **The rank index is 0, not nil, without a guild**, and 0 is also the guild master's index. Read it
    only with a guild name.
  - So after `PLAYER_LOGIN`, `IsInGuild()` tells "not in a guild" from "in one", but the name and rank
    can still be missing: **in a guild with no name yet, keep what is stored.** The pre-login window is
    ignored altogether. Nothing was sampled synchronously inside the `PLAYER_LOGIN` handler.
  - `PLAYER_GUILD_UPDATE` with `GUILD_RANKS_UPDATE_ACTIVE_PLAYER` also fired on zone changes, with no
    guild change. A promotion wasn't measured.
- **Zone: nothing at login +2 s.**
  - At +2 s, `GetRealZoneText()` returned **nil**, and `GetZoneText()`, `GetSubZoneText()` and
    `GetMinimapZoneText()` returned `""`. `C_Map.GetBestMapForUnit` already had a map: 1414 (Kalimdor),
    1415 (Eastern Kingdoms).
  - `ZONE_CHANGED_NEW_AREA` a second later brought the zone: "Orgrimmar" / "Valley of Strength";
    "Dun Morogh" / "Thunderbrew Distillery".
  - City subzones came with `ZONE_CHANGED_INDOORS` ("The Drag", "Cleft of Shadow").
  - In a city's center the subzone **is** the zone: "Orgrimmar" / "Orgrimmar".
  - **Inside an instance** (Ragefire Chasm): real zone, zone and minimap all name the instance, the
    subzone is `""`, the map is nil, and `IsInInstance()` gives `true, "party"`.
  - The open world between named areas wasn't measured.
- **Durability: readable in combat, never secret.**
  - `GetInventoryItemDurability(slot)` gave `current, max` for armour and weapons, the same in
    combat as out of it. One wrist went from 21/25 to 20/25 in a fight.
  - **Rings and the cloak answered nil, nil**: no durability.
  - `UPDATE_INVENTORY_DURABILITY` fires **dozens of times a minute** in a city with nothing
    changing. A reader has to compare before writing.
- **Mail at expiry: `InboxItemCanDelete`.**
  - Two player mails: `false` (returned on expiry).
  - Two returned mails: `true` (deleted), though their `canReply` still read `true`. The header's
    flags alone would call a returned mail a player's.
  - The owner confirmed the mail frame's buttons match: Return for a player's mail, Delete for the
    other kind.
  - No Auction House mail was in the inbox. Blizzard's MailFrame.lua uses the same call to choose
    between `TIME_UNTIL_DELETED` and `TIME_UNTIL_RETURNED`.
- **XP lock: none.** `IsXPUserDisabled()` was `false` on both characters, and Wowhead Forever lists
  neither XP-lock NPC (Behsten, Slahtz). #516 was closed on this.

## Flight points: known only at a flight master — MEASURED (1.60.1.71309, #601)

Probe `/fp steps as taxi` (branch `probe/601-taxi`, 2 revisions), on an Alliance level-11 night elf
at Rut'theran (taxi map 1464).

- **Away from a flight master**, `C_TaxiMap.GetTaxiNodesForMap(uiMapID)` answers on Kalimdor
  (**1414**) and the Eastern Kingdoms (**1415**): 74 nodes, both factions' and the neutral ones,
  each with its `faction`. **`isUndiscovered` is false on every one**, Gadgetzan and Everlook
  included, so it can't say what a character knows. The world map draws every point.
- **At a flight master**, `C_TaxiMap.GetAllTaxiNodes(GetTaxiMapID())` lists the faction's whole
  continent (19 nodes): the one here **Current**, the ones with a route from here **Reachable**,
  the rest **Unreachable** (17, which Blizzard's flight map hides, `FM_FlightPathDataProvider.lua`).
  `TaxiNodeGetType` per slot says **DISTANT** for the Unreachable ones, not Classic's NONE. No call
  tells a node known with no route from here apart from one not discovered.
- **So known is read at each flight master and kept** (a point is learned at its own flight master,
  where it reads Current). `TAXI_NODE_STATUS_CHANGED` didn't fire in either run (nothing learned).
- **The real nodes:** the client lists exactly the `TaxiNodes` rows on continents 0 and 1 with a
  faction bit in `Flags` (`& 1` Alliance, `& 2` Horde, both neutral), plus three `zzOLD...`
  leftovers: 71 real ones. LibTaxiTime r3's `Nodes()` is that list (LibTaxiTime#8).
- **No zone levels in the client tables:** every zone's `ContentTuningID` is 0 in `UiMap` and
  `AreaTable` (71309). `C_Map.GetMapLevels` is not measured.

## Own auctions: read while the Auction House is open — MEASURED (1.60.1.71309, #505)

Probe `/fp steps as ah` (branch `probe/auctions-guildbank-505-512`), two runs on 2026-12-08: a
stackable (cloth) and a piece of gear posted at the shortest duration, then cancelled. The auction
house is Retail's (`C_AuctionHouse`), one per ruleset and faction (GlassHouse's
`docs/FOREVER-PROBE.md`).

- **Nothing arrives at the open.** 5 s after `AUCTION_HOUSE_SHOW` (with the interaction manager's
  Auctioneer SHOW in the same frame), `GetNumOwnedAuctions()` is 0 and
  `HasFullOwnedAuctionResults()` false, with no `OWNED_AUCTIONS_UPDATED`. The list comes when
  something sends `QueryOwnedAuctions`: Blizzard's Auctions tab does. Auctionator, TradeSkillMaster
  and an alt manager send it on Forever too, so it is a safe request when the window opens.
- **Not between another addon's posts (#679, CurseForge report on v1.25.0).** TradeSkillMaster
  hooks every `C_AuctionHouse` request (`LibTSMWoW/Source/API/AuctionHouseWrapper.lua`, 4.15.14).
  A request it didn't send cancels each of its pending calls, and its next call waits until every
  call is idle. So a `QueryOwnedAuctions` sent 0.5 s after each `AUCTION_HOUSE_AUCTION_CREATED`
  made its posts fail and retry. The query after posts now waits for 10 s with no request from
  anyone, as seen through our own secure hooks on the request functions, and for
  `IsThrottledMessageSystemReady()`. It is dropped once a complete list holds every ID the posts'
  `AUCTION_HOUSE_AUCTION_CREATED` events named. While only Blizzard's window has used the auction
  house that visit (the hooks read the caller's folder from `debugstack()`), the wait is 0.5 s as
  before, so a player who posts and leaves is still counted. Which folder the stack shows for
  Blizzard's sell frame is unmeasured: an unreadable stack counts as an addon, so the 10 s wait.
- **Each query answers with `OWNED_AUCTIONS_UPDATED` twice,** 0.1-0.2 s apart, both complete
  (`HasFullOwnedAuctionResults()` true). After a cancel, Blizzard's window queries again by itself
  (two more events). **After a post it does not:** in both runs no `OWNED_AUCTIONS_UPDATED` came
  between the posts and the owner clicking the Auctions tab (7-11 s and 81 s later). `GetOwnedAuctions()` and `GetNumOwnedAuctions()` /
  `GetOwnedAuctionInfo(i)` agree row for row. No field was secret.
- **An `OwnedAuctionInfo`:** `auctionID`, `status` 0 (Active), `quantity`, `itemKey.itemID`,
  `timeLeftSeconds` (exact; `timeLeft` band nil), `bidAmount` nil, `buyoutAmount`, `bidder` nil.
  **Stackable trade goods are commodities:** no `itemLink`, and `buyoutAmount` is the **unit**
  price (3 cloth at 522 each read `buyout=522`). Gear has its link, and `buyoutAmount` is the
  whole auction's.
- **The rows go with the window:** at `AUCTION_HOUSE_CLOSED` the list reads empty (0, not full).
  Read it while open.
- **The shortest duration (index 1) is 2 hours** (`timeLeftSeconds` 7190 just after posting).
- **Posting:** Blizzard's sell frames call `PostCommodity(itemLocation, duration, quantity,
  unitPrice)` or `PostItem(itemLocation, duration, quantity, bid, buyout)`, which a
  `hooksecurefunc` post-hook sees with the item readable. `AUCTION_HOUSE_AUCTION_CREATED(auctionID)`
  follows 0.3-0.5 s later, with the ID the owned list shows. No warning was raised, so the
  `ConfirmPost*` path is unmeasured.
- **Cancelling:** a post-hook on `CancelAuction(auctionID)` sees the ID. Then, in one frame,
  `AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION(1 = AuctionRemoved, "", id)` and
  `AUCTION_CANCELED(id)`. **For gear, `id` is the auction's ID; for a commodity it was `114` both
  times,** not the ID. The next owned list (the window's own re-query) is the reliable answer.
- **A sale sends `AUCTION_CANCELED` too (#741).** `AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION(4 =
  AuctionSold, item name, id)`, then `AUCTION_CANCELED(id)` as the very next event: 23 of 23 sales
  the probe recorded by 2026-12-21, with the auction house open or closed. `id` is the auction's
  real ID, for commodities as well. One auction can be sold twice, 3 s apart: a stack sells in
  parts. So `AUCTION_CANCELED` alone never means a cancel: look at the notification before it.
- A won auction (`2`) sends the same pair. `AUCTION_CANCELED(0)` also comes with no notification.
- **Not seen yet:** an expiry (`AuctionExpired` 5).

## The guild bank: the window opens, no tab to read yet — PARTLY MEASURED (1.60.1.71309, #512)

The AltStableProbe's passive recorder, one visit on 2026-12-08, in a guild whose bank shows "You do
not have permission to view any Guild Bank tabs" (no tab bought, or none this rank may view; the
window doesn't say which). The guild's money showed in the window.

- **The window is Blizzard's `GuildBankFrame`,** opened through the interaction manager
  (`PLAYER_INTERACTION_MANAGER_FRAME_SHOW` / `_HIDE` with `Enum.PlayerInteractionType.GuildBanker`).
  **`GUILDBANKFRAME_OPENED` did not fire** (registered without error). Watch the interaction manager.
- `GUILDBANKBAGSLOTS_CHANGED` fired 0.26 s after the open. `GetNumGuildBankTabs()` read 0 throughout,
  and `GetCurrentGuildBankTab()` 1.
- **Unmeasured until a tab can be viewed:** the tab info, the 98 slots, secrets, and whether
  `QueryGuildBankTab` fills a tab the window isn't showing (`/fp steps as gbank`).

## Raid bosses: creature displays and portraits — MEASURED (1.60.1.71542, #739)

`/fp steps as bosses`, one run on 2026-12-21, from a starting zone: the 34 creatures of the 23 raid
fights, each asked three times.

- **`SetPortraitTextureFromCreatureDisplayID(texture, displayID)` draws every one of them** as a
  round head portrait on black, for creatures the character has never met. It still reads at 20 px.
  Blizzard's Encounter Journal draws its bosses with the same call.
- **`PlayerModel:SetCreature(npcID)` then `GetDisplayInfo()` gave one display per creature,** the same
  each time. All 22 that Wowhead's NPC pages also show agree.
- **Ask more than once.** 30 of the 34 answered two times out of three: one ask stayed at 0 for the
  3 s it was polled, and setting the creature again got the answer. Which ask failed wasn't
  recorded; the first, before the creature is loaded, is the likely one.
- **`ClearModel()` does not reset `GetDisplayInfo()`:** it still gave the last creature's display
  0.5 s later, all 71 times. Use a new model per creature, or the next one reports the one before it.

**A lockout's boss order is `DungeonEncounter.OrderIndex`** (71542, #743). `GetSavedInstanceEncounterInfo`
gives a name in the client's language and no encounter ID, but two real saves (The Barrow Deeps@243,
Hyjal Summit@242) list their bosses exactly in that column's order, so a position gives the encounter.
**Umbrinoth (3488), the ninth Barrow Deeps boss, is the only row in the table with flag 64**, and a
7/8 save lists the other eight without him. Whether he's listed once found is not measured; his
`OrderIndex` (9000) would put him last.

The display IDs in use are `P.BOSS_DISPLAY` in `Plugins/Instances/Performance.lua`. The others, for a
fight with several bosses: Vaelorian 136165, Astraea 142976, Stormwraith 140324, Elder Sendariel
136168, Baelin Ashleaf 136171, Mave Whisperwind 136170, Darlissa 2834, and the creatures named "The
Wild King" 139553 (NPC 256409), 139559 (256411), 139561 (256412), 139660 (256466).

## World buffs (WorldBuffs.lua)

- **The IDs that land** (GlassPearls' saved log on two accounts, 2026-12-27, build 71619, the same
  `C_UnitAuras.GetPlayerAuraBySpellID` read): 22888 Rallying Cry of the Dragonslayer and 16609
  Warchief's Blessing. Not the 3553xx or 1304xxx copies in the spell table.
- **Might of Stormwind:** 460939 has the same shape as 16609 in SpellMisc and SpellEffect (460940 and
  1304678 are its copies). **Not seen landing yet.**
- **Logged out:** SpellMisc `Attributes_4` lacks `0x4` (the aura expires offline) for all of them, as
  for ordinary buffs, and Deserter (26013) has it. So their time should stop while logged out.
  **Not measured yet:** log out with one, wait, log in, compare.

## Dungeon copies: no ID tells them apart (1.60.1.71619, #502)

Measured by the owner on 2026-12-28 in Ragefire Chasm, alone.

- **A cast GUID's fields 3 and 5 differ from cast to cast.** `Cast-3-<server>-<map>-<zoneUID>-<spell>-<n>`:
  five casts in the dungeon gave five values of each. Two visits to one copy, its mobs still dead, gave
  `126897` and `1162680`. Only the map (field 4) and the spell hold. Creature GUIDs changed the same way
  with the 2026-11-20 hotfix (the porting guide), and are secret in instances.
- **So whether a dungeon is a new copy has to be inferred** (`Plugins/Instances/Hourly.lua`): a reset
  message, or the group left outside the dungeon, which gives a fresh one with no message (the owner).
- **The limit is 5 an hour for all dungeons together, per account** (the hotfix notes of 2026-11-20, and
  the owner). Seen on 2026-12-28, one character, Ragefire Chasm only: after five copies that were surely
  distinct (four resets) within an hour, the next was refused, by `TRANSFER_ABORT_TOO_MANY_INSTANCES` as a
  yellow system message in the chat and nowhere else. A run entered as a group's leader and one after
  disbanding outside came in between, and seem not to have cost a place of their own.
- **The hour runs from leaving, not from entering.** Same test: the first copy was entered before 12:06:08 and
  last left at 12:11:18. Still refused at 13:06:10, 13:08 and 13:09, let in at 13:13.
