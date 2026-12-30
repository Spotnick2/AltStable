# The portrait contract

What the addon writes when it captures a portrait, and what a converter writes
back for the Roster to draw. The Tools/RenderCutout converter reads it today; the
companion app (#89) will be built against it. **Change a field here and you change what
every converter must parse — bump `version`.**

The pipeline, end to end:

```
in game     /alts portrait (or the sheet's title-bar button)
              -> two screenshots, black then white backdrop, same frozen pose
              -> two records in AltStablePortraits
              -> the player accepts "Reload" (or logs out): the records reach disk
outside     a converter pairs the records with the screenshots, mattes each pair
              -> AltStableCutouts\Cutouts\<file>.tga + CutoutManifest.lua
in game     the Roster reads AltStableCutoutManifest and draws the cutouts
```

An addon can neither write an image nor read the Screenshots folder, which is
why the middle step is outside the game.

The companion can also take a portrait from the picture Blizzard's armory website
renders of a character, with no capture at all (section 4).

---

## 1. The capture records (addon → converter)

**Where.** `<WoW>\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\AltStable.lua`,
one per account. A machine with several accounts has several files, and all of
them write screenshots into the **same** Screenshots folder, so read every
account's file.

**When.** SavedVariables are written on `/reload` and on logout, never between.
The screenshots hit the disk at once; the records only later. The addon offers a
reload after every capture for this reason. A converter that finds screenshots
newer than any record should say "reload in game", not "no capture".

**The table.** A top-level global in that file, alongside `AltStableDB` and
`AltStableConfig` (which are large and unrelated — locate the `AltStablePortraits
= {` assignment at the start of a line before looking for `["renders"]`):

```lua
AltStablePortraits = {
    ["version"] = 1,
    ["facing"] = 20,            -- degrees, -45..45; 0 is straight on (#149).
                                --   Written by every AltStable from v0.7 (a new
                                --   store records it; an older one with captures
                                --   gets the 20 it was shot at). Absent only in a
                                --   store from before v0.7: read it as 20.
    ["renders"] = {
        {
            ["name"] = "Karvel Eldwyn",       -- full name, surname included
            ["guid"] = "Player-4395-0A1B2C3D", -- the identity
            ["race"] = "Scourge",              -- race token
            ["raceLoc"] = "Undead",            -- localised race
            ["class"] = "PRIEST",              -- class token
            ["sex"] = 3,                       -- UnitSex: 2 male, 3 female
            ["level"] = 60,
            ["shot"] = 1,                      -- 1 = black backdrop, 2 = white
            ["stamp"] = "2026-09-29 14:02:11", -- LOCAL time, date("%Y-%m-%d %H:%M:%S")
            ["epoch"] = 1790690531,            -- time(): seconds since 1970, UTC
            ["screenW"] = 3840,                -- GetPhysicalScreenSize: PHYSICAL pixels
            ["screenH"] = 2160,
            ["uiScale"] = 0.7111111283302307,
            ["look"] = "1:0;3:12345;4:0;5:67890;...",  -- optional, see below
        }, -- [1]
        -- ... one record per screenshot, appended in order
    },
}
```

**Absent means "no captures", never "malformed".** All of these are normal and
must be read as an empty store:

- no `AltStable.lua` for that account;
- `AltStablePortraits = nil` — what the client writes for an account that has
  never captured (the table is created on the first capture). **Measured** on
  1.60.1.70009: after a logout on such an account the file ends with exactly
  that line; a declared SavedVariable that is nil is written out, not omitted;
- no `AltStablePortraits` line at all — a file last written by a build that did
  not declare it;
- a table with an empty or missing `renders`.

A reader that finds the `AltStablePortraits =` line but no table after it must
stop there, not keep searching the file for a `["renders"]` key.

A file that stops mid-table (unbalanced braces) is being written right now: retry
shortly, do not treat it as data.

**Version.** `1` is described here. A reader that meets a version it does not know
**refuses the store** with a message ("update the converter"); it does not guess.

**Pairing rules.**

- Pair **within one file**: a shot `1` with the next shot `2` for the same `guid`.
  Never pair across accounts.
- A shot `1` with no following shot `2` is an abandoned capture; ignore it. (The
  addon removes the records of any capture it abandons, but a crash can still
  leave a lone one.)
- Two records with the **same `stamp`** are a collision: both shots landed in one
  second and one screenshot overwrote the other. Unrecoverable; report it and ask
  for a re-capture. The addon spaces its shots 1.1 s apart so this should not
  happen.
- Newest capture per character wins, ordered by **`epoch`**. `stamp` is local time
  and repeats an hour when the clocks go back; do not order by it.
- `renders` is append-only. Older captures stay in it. One exception (#343):
  forgetting a character, here or on another account by the settings sync,
  removes every record with its `guid`, both shots of each pair. Other characters'
  records keep their order. A reader must not treat a capture that vanished as
  an error: the character was forgotten.

**`look`** (optional, since #128) is `slot:itemID` for the slots a portrait shows,
separated by `;` (not `,`), `0` for an empty slot and `h` for a helm or cloak that is
equipped but hidden. It is how the addon tells that the
gear changed since the last capture. **Converters do not read it** and must not require
it: records written before it existed have none. Adding it did not bump `version`, and
a field like it - one no converter needs - never will.

**`drawnLook` and `outfit`** (optional, since #497) say what the portrait actually shows.
- **`drawnLook`** is in the same `slot:value;...` form as `look`, but each slot is the item the
  game **draws**: the transmog's item where the slot is transmogrified, `h` for a hidden
  appearance on any slot, `0` for an empty slot. A slot the addon couldn't read is left out.
- **`outfit`** is the saved transmog outfit that was on (`C_TransmogOutfitInfo.GetActiveOutfitID()`).
- `look` keeps the equipped items, as before, for readers that compare those.
- Forever's saved outfits switch by themselves with location, movement, weather and time of day,
  and at random among several that fit. So a drawn look is only comparable within one outfit:
  in another outfit, there is no verdict about the gear.
- Converters don't read either field. No `version` bump.

**Matching records to screenshots.** The client names each screenshot
`Screenshots\WoWScrnShot_MMDDYY_HHMMSS.tga` in the same local time as `stamp`.

- Match each record's `stamp` to a file within **±4 seconds**, nearest first.
- The two files of a capture must be spaced as its two stamps are, **give or take
  one second**. The stamp is read when the shot is asked for and the file is named
  when it is written, so a second can tick in between for one shot and not the
  other; more than that is somebody else's file.
- **Each file is claimed at most once per pass.** A file wanted by two records is
  ambiguous for both: leave those captures pending and delete nothing. So is a
  stamp whose nearest files **tie** - two files equally near - and then the
  capture wants every file in the tie, not the one that happened to be listed
  first. (A capture's own two shots are about a second apart, so both always sit
  within tolerance of both stamps; that alone is not a tie. Nearest decides.)
  A record counts as wanting its files whatever else is wrong with its capture.
- A screenshot the client failed to write must not be replaced by whatever file
  sits nearby, a hand-taken screenshot included.
- **A converter that keeps screenshots keeps track of them.** The pair a cutout
  was made from stays that cutout's for as long as both exist - also after its
  character has captured again. It must not be matched to another capture whose
  own shots are missing. (The companion app records the two file names in the
  cutout's sidecar, as `shots`.)
- The addon switches `screenshotFormat` to TGA for the capture and refuses to
  capture if it cannot. Measured on this client, WoW writes **RLE-compressed**
  TGA (image type 10), 32-bit, top-left origin, with 0 alpha bits.
- Only files matched to a record may ever be deleted. Anything else in the
  folder belongs to the player.

**The matte.** Per pixel, from the black shot `b` and the white shot `w`:

```
alpha  = clamp(1 - ((w.r-b.r) + (w.g-b.g) + (w.b-b.b)) / 765, 0, 1)
colour = b / alpha            (un-premultiplied; alpha <= 0.02 is fully transparent)
```

Then crop to the non-transparent bounding box. Reject a pair that is more than
90 % opaque (the backdrop did not change: identical shots) or whose figure is 95 %
of the screen height or more (something else was matted in). Reference
implementation: `Tools/RenderCutout/make-cutout.py`.

---

## 2. The cutouts (converter → Roster)

**Where.** A separate, generated addon folder: `Interface\AddOns\AltStableCutouts\`.
It has to be separate: a Lua file dropped into `AltStable\` is never loaded
unless the committed `.toc` lists it, and a deploy would overwrite it.

The client only discovers a **new addon folder** at startup. The first time the
folder is created the player has to quit the game completely and start it again;
after that `/reload` picks up new cutouts.

**`AltStableCutouts.toc`:**

```
## Interface: 16001
## Title: AltStable Cutouts
## Notes: Character portraits captured locally by AltStable. GENERATED by AltStable Companion - delete this folder to start over.
## IconTexture: 8197123
## Dependencies: AltStable
## Author: generated
## Version: 1

CutoutManifest.lua
```

`Interface`, `Dependencies` and the file list are what the client acts on and must be
as above. `Notes` names whichever converter wrote the file (`Update-Cutouts.ps1`
writes its own); `IconTexture` is there because an addon without one shows a red
question mark in the addon list.

**`CutoutManifest.lua`** defines one global:

```lua
AltStableCutoutManifest = {
    ["Player-4395-0A1B2C3D"] = {
        guid = "Player-4395-0A1B2C3D",
        file = [[Interface\AddOns\AltStableCutouts\Cutouts\karvel-eldwyn.tga]],
        w = 146, h = 512,          -- content size in pixels
        texw = 256, texh = 512,    -- the power-of-two canvas it sits in, top-left
        nativeW = 0.08333, nativeH = 0.58333,  -- optional: fraction of screen height
        epoch = 1790740285,        -- optional (#128): the capture it was made from
    },
    -- legacy entries, keyed by name slug (written before entries carried a guid):
    ['karvel-eldwyn'] = { file = [[...]], w = 146, h = 512, texw = 256, texh = 512 },
}
```

**An empty manifest counts** (AltStable#779): the Companion makes the addon at its first
check, before any portrait. The global being there at all, or `AltStableLogsData`
(`docs/LOGS-CONTRACT.md`), is how AltStable knows the player uses the Companion: without
either, the capture button never glows, and a system the Companion has no version for shows
nothing about it.

**Identity is the GUID.** The Roster looks up `manifest[char.guid]` first, then
falls back to `manifest[slug(char.name)]` for entries written before this
contract. A slug-keyed entry that carries a `guid` field is only used for that
GUID. Two characters that share a name never show each other's portrait.

**The slug** (file names, legacy keys): lowercase the name, turn every run of
characters outside `a-z0-9` into `-`, trim `-` from both ends. `"Karvel Eldwyn"`
becomes `karvel-eldwyn`. It must match `Slug()` in
`Plugins/Roster/AltStableRoster.lua` exactly.

**The file name** is the slug, with three exceptions. They only decide what a file
is called: the Roster finds a portrait by its GUID and reads the name from `file`.

| When | The file is named | Example |
|---|---|---|
| Another character's file already has that name (in `Cutouts\` or `Cutouts\Armory\`, section 4) | `<slug>-<last 6 characters of its guid>`, lowercased | `twin-name-bbbbbb.tga` |
| That name is another character's too (a third namesake whose GUID ends in the same six) | `<slug>-<slug of its whole guid>` | `twin-player-3-00bbbbbb.tga` |
| The slug is empty (a name with nothing in `a-z0-9`: Cyrillic, Korean, Chinese) | `<slug of its guid>` | `player-4395-0a1b2c3d.tga` |

A file that holds a character's portrait keeps its name when the character is
captured again.

**What may go into the manifest.** Keys, GUIDs and file names are written between
quotes and long brackets as they are, so a converter writes only ones made of
letters, digits, `-` and `_` (and `.` in a file name). Anything else is left out of
the manifest, not escaped: a TGA named `o'brien.tga` is otherwise a syntax error
that loses every portrait, and a GUID comes from a file anyone can edit. A record
whose `guid` has other characters is not a record.

**The image.** 32-bit uncompressed TGA, content pasted top-left on a canvas whose
sides are powers of two, bottom-left origin (descriptor `0x08`) like the files
already known to load. The Roster reads only `file`, `w`, `h`, `texw`, `texh`;
it computes figure heights from race, not from the image.

**A cutout with no sidecar** (a `.tga` with no `.json` beside it - placed by hand,
or from another tool) is assumed to have its content top-left like ours: its
`w`/`h` are the size of its non-transparent box, and the box's origin is not
recorded. A figure that starts away from the corner is drawn cut off on the right
and bottom. Everything a converter writes starts at `(0, 0)`, so this only bites a
foreign file - give such a file its content top-left, or a sidecar (#131).

An entry counts only when `file` is a non-empty string.

**`epoch`** (optional, since #128) names the **newest capture converted for this
character**: the `epoch` of that capture's **first** shot record. That is the
capture the portrait was made from, unless the entry points at an armory render
(section 4); then `epoch` still names the capture, and an entry for a character
that was never captured has none. The addon compares it with
the newest capture it holds for the character - a newer capture is "waiting for
the converter" until an entry names it, across reloads. Write it whenever the
capture record had one; a converter that wrote the second shot's instead still
reads as converted (the addon compares with `>`), never as waiting forever. An
entry without it is read the old way: only a capture taken in the current
session counts as waiting. Additive: no `version` bump.

---

## 3. Enhanced textures (companion → Roster, optional)

The companion can make a second picture of a character from its portrait
(Spotnick2/AltStableCompanion#17). Everything here is additive: `AltStablePortraits`
stays at `version = 1`, and a reader that knows none of it draws the plain
portrait.

**Files.** `Cutouts\Enhanced\<base>.tga` and `<base>.json` (its sidecar), where
`<base>` is the primary portrait's file name without its folder and `.tga` (an
armory primary `Cutouts\Armory\x.tga` has its enhanced picture at `Enhanced\x.tga`), and
`<guid>.attempts.json` (the companion's own history, one per character), keyed by
the `Player-...` GUID the sidecar carries rather than by `<base>`, because a
character keeps one history across renames and namesake files. A **subfolder**,
because every reader of `Cutouts\` lists it non-recursively: nothing in `Enhanced\` can be
taken for a primary portrait. The companion owns the folder. A file whose primary
is gone is an orphan and stays; nothing else writes, moves or deletes there.

**The sidecar** (`<base>.json`) - the primary sidecar's shape (the companion writes both
with one serializer), plus an `enhancement` object:

| field | type | |
|---|---|---|
| `guid` | string | the character; must equal the primary's |
| `epoch` | number, optional | the primary sidecar's `epoch`, when it had one - provenance only |
| `w`, `h`, `texw`, `texh` | numbers | content size and power-of-two canvas, as for a primary |
| `enhancement.sourceHash` | string | SHA-256, lower-case hex, of the primary TGA's bytes it was made from |
| `enhancement.outputHash` | string | SHA-256, lower-case hex, of this TGA's bytes |
| `enhancement.style`, `.model`, `.effort` | strings | how it was made |
| `enhancement.prompt` | integer | the prompt's version |
| `enhancement.signature` | string | the companion's key for "this combination was attempted" |
| `enhancement.generated` | string | UTC, ISO 8601 |

```json
{ "w": 188, "h": 512, "texw": 256, "texh": 512,
  "guid": "Player-4395-0A1B2C3D", "epoch": 1790740285,
  "enhancement": { "sourceHash": "9f86d0...", "outputHash": "2c26b4...",
                   "style": "wow-like", "model": "gpt-6-astra", "effort": "low",
                   "prompt": 1, "signature": "5e8848...", "generated": "2026-09-30T21:04:11Z" } }
```

**The manifest entry** may carry a whole texture descriptor:

```lua
    ["Player-4395-0A1B2C3D"] = {
        guid = "Player-4395-0A1B2C3D",
        file = [[Interface\AddOns\AltStableCutouts\Cutouts\karvel-eldwyn.tga]],
        w = 146, h = 512, texw = 256, texh = 512,
        enhanced = { file = [[Interface\AddOns\AltStableCutouts\Cutouts\Enhanced\karvel-eldwyn.tga]],
                     w = 188, h = 512, texw = 256, texh = 512 },
    },
```

A whole descriptor, because the Roster uses `w`/`h` for aspect and fitting and
`w/texw`, `h/texh` for UVs, and the enhanced picture's differ from the plain one's.
`nativeW`/`nativeH` stay the capture's; heights come from race and gender as today.

**The attachment rule** - one rule for every manifest writer (the companion,
`Tools/RenderCutout/Update-Cutouts.ps1`). An entry gets `enhanced` when **all** of:

- the primary it resolved to has a known `guid` (from its own sidecar), equal to
  the enhanced sidecar's `guid`;
- the primary file's current SHA-256 equals `enhancement.sourceHash`;
- `Enhanced\<base>.tga` exists and its SHA-256 equals `enhancement.outputHash`;
- the sidecar's `w`, `h`, `texw`, `texh` are positive numbers.

`epoch` is provenance, not a key: an undated primary (made by the Python script)
attaches by hash alone. A **name-only legacy primary** (no guid) never attaches.
Anything else: the plain portrait, and the files are left alone.

**What the Roster does.** It draws `enhanced` when the descriptor is well formed
(a non-empty `file`, four positive numbers) and the plain portrait otherwise -
in the scene, the grid and the detail alike. It does **not** check that the
file loads: a texture cannot be asked whether a file id resolved (measured), and
whether a path can is unmeasured (`docs/forever-api-notes.md`, "A file id cannot
be validated"). The attachment rule is what guarantees the file is there.

**The capability marker.** `Interface\AddOns\AltStableRoster\AltStableRoster.toc`
carries `## X-AltStable-Enhanced: 1`. The companion reads that file and that
line before it spends a generation. It means "support is installed", not "the
plugin is loaded" - the Roster is load-on-demand and may be switched off.

**What the companion also reads** for enhancement and armory renders (section 4),
never for conversion, from the same `AltStable.lua`:

| input | type | missing or malformed |
|---|---|---|
| `AltStableDB[guid].name` | string | not eligible |
| `AltStableDB[guid].class` | string (token, e.g. `"PRIEST"`) | not eligible |
| `AltStableDB[guid].race` | string (file name, e.g. `"Scourge"`) | not eligible |
| `AltStableDB[guid].gender` | string (`"Male"` / `"Female"`) | not eligible |
| `AltStableDB[guid].level` | number | not eligible |
| `AltStableDB[guid].lastUpdate` | number (epoch seconds) | the record counts as oldest |
| `AltStableDB[guid].gearAt` | number (epoch seconds), armory only | `lastUpdate` alone |
| `AltStableDB[guid].gearid_<key>`, `hidehelm`, `hidecloak` | numbers, armory only | the old estimate (section 4) |
| `AltStableDB[guid].lookAt` | number (epoch seconds), armory only | appearance not compared |
| `AltStableDB[guid].gearlook_<key>`, `drawnOutfit`, `drawnLookAt` | numbers, armory only (since #497) | drawn as equipped; drawn look not compared |
| `AltStableDB[guid].gearReadAt` | number (epoch seconds), armory only | `lastUpdate` |
| `AltStableConfig.hiddenCharacters` | table, guid → true | nobody is hidden |

A roster table that is missing or malformed makes characters ineligible for
enhancement and armory renders; it never affects conversion.

**`hidehelm` / `hidecloak` before AltStable #485.** Until then the addon read them from
`ShowingHelm()` / `ShowingCloak()`, which on Forever say hidden for everything, so every record
said `1` and every capture's `look` said `h` for an equipped helm and cloak. Since #485 they come
from what the game draws (a hidden helm or cloak is a transmog appearance there), with a
`drawn` stamp beside them (the values that reading wrote, e.g. `h1c0`) and `drawnAt` (when). The
addon drops flags that don't match the stamp, so an older record reads as absent (shown). Their meaning here is unchanged.

A capture with no `drawnLook` is compared by `look`, and its `h` on the head (1) or back (15)
where the roster has an item isn't compared (#575). The rule turns on that missing field, not on
the capture's date: a record has its `stamp` and `epoch` but no addon version, and an older
release can still write captures after a newer one ships.
- Such a capture is almost always from before #485. Every equipped helm and cloak read as `h`
  then, so that `h` means nothing. #485 and #497 shipped in the same release (v1.15.0).
- A few captures have a real `h` and no `drawnLook`: a dev build between the #485 and #497
  merges (25-26 November), or a capture whose drawn look couldn't be read (no slot readable).
  Nothing tells them apart, so a helm or cloak shown since such a capture goes unseen until
  another change or a new capture. That is the accepted cost.

These still count:
- `h` against `0`: the helm or cloak was taken off, dated by `gearAt`;
- an item against `h`: hidden since, dated by `gearReadAt`;
- every `h` in a `drawnLook`.

Reading it as "shown again" would never settle. That difference is dated by `gearReadAt`, which
moves at every login, so it always lands after the capture: a newer render takes over from a
character who didn't change (measured in the Companion, AltStableCompanion#96). The addon's own
"changed" status compares the same way.

**The drawn look (since #497).**
- **`gearlook_<key>`** (the keys as `gearid_<key>`) is the item the slot is **drawn** as where it
  differs from `gearid_<key>`, `0` for a hidden appearance, and absent for drawn as equipped.
- **`drawnOutfit`** is the saved outfit it was read in. **`drawnLookAt`** is when that look last
  changed, counting a slot drawn as equipped whose item changed. `gearlookSig` and `drawnEff`
  are the addon's own checks, so a reader can ignore them.
- These are written only on a stable reading (login, closing the transmogrifier, a gear change),
  never on an outfit that switched by itself.
- On a client with saved outfits, a look is published with its `drawnOutfit`: a record's first
  look waits until every equipped slot was read, so `gearlook_<key>` never comes without the
  outfit. Only a client that can't name the outfit writes them without one.
- A reader comparing a capture's `drawnLook` with the roster:
  - builds each roster slot as `gearlook_<key>` when present (`0` → `h`), else `gearid_<key>`
    (`0` → empty, with `h` from `hidehelm` / `hidecloak`);
  - compares only when the capture's `outfit` and `drawnOutfit` are equal (or either is absent);
  - dates a difference by `drawnLookAt`.
- A capture with no `drawnLook` is compared by `look`, as before.
- An older reader that compares `look` against `gearid_<key>` is unaffected: `look` still holds
  the equipped items.

**Compatibility.**

| | |
|---|---|
| an old Roster | ignores `enhanced`, draws the plain portrait |
| an old companion | never looks in `Enhanced\` |
| an old companion, or the old script, rebuilds the manifest | writes it **without** `enhanced`; the files stay, and the next enhancement-aware rebuild restores the field |
| two manifest writers at once | unsupported, as before |

---

## 4. Armory renders (companion → Roster, optional)

The companion can take a character's portrait from the picture Blizzard's armory
website renders of it (Spotnick2/AltStableCompanion#63). The player is asked once
whether to use it; it is never on by default. Everything here is additive:
`AltStablePortraits` stays at `version = 1`, and the Roster needs no change,
because it draws `file` whatever folder it names, as it already does for
`Enhanced\`.

**The source** (measured 2026-11-11 on Forever US):

- `https://render.worldofwarcraft.com/forever-us/character/<n % 256>/<n>-main-raw.png`,
  where `<n>` is the GUID's player number (`Player-<realm>-<hex>`, the hex read as
  a number). `main-sd-raw.png` is the same picture with the SD (classic) model.
- A 1600x1200 transparent 8-bit RGBA PNG, the figure about 330x700, always in the same pose.
- It carries `Last-Modified` and `ETag`, and a conditional request answers `304`.
  `403` means no render (yet).
- A render lands about 7 hours after the character was last played. Nobody needs
  to open the armory page for that.
- The armory has characters of level 10 and up. A level-10 character played on
  11 Nov still had no render 9 hours later, so a character that has never been
  rendered may take longer.
- No URL needs an account or a key. The EU route is unmeasured, and the companion
  uses this only when `Config.wtf` says `SET portal "US"`.

**Files.** `Cutouts\Armory\<base>.tga` and `<base>.json`, a subfolder for the same
reason as `Enhanced\`: no reader of `Cutouts\` takes it for a capture. The TGA is
written like a capture's cutout: the render cropped to its non-transparent box
(alpha > 0.02), never upscaled, top-left on a power-of-two canvas. The sidecar:

| field | type | |
|---|---|---|
| `guid` | string | the character |
| `w`, `h`, `texw`, `texh` | numbers | as for a capture |
| `url` | string | the render it was made from (HD or SD) |
| `etag`, `lastModified` | strings | the CDN's, as sent |
| `fetched` | string | UTC, ISO 8601 |
| `tgaHash` | string | SHA-256, lower-case hex, of the TGA's bytes |

There is one armory file per character. A TGA whose SHA-256 differs from its sidecar's
`tgaHash` (a write that was cut short) is not used, and the render is fetched again.

**The base name** is the character's capture file's base when it has one, else its
existing armory base, else a new name by section 2's rules. A name counts as taken
when a sidecar in `Cutouts\` **or** `Cutouts\Armory\` names another GUID. That also
applies when naming a new capture, because `Enhanced\<base>` serves both. So a
character's capture and render share one base, and the first capture of a
character that only had a render takes the render's base.

**Which one the entry names.** A capture is sharper than a render (a render's
figure is about half a capture's height) and may have an enhanced picture, so **a
capture stays the portrait for as long as it still shows the character**. A render
replaces it only when the character changed since the capture, and only once the
render is newer than the capture (amended 2026-11-14, the owner's decision: from
2026-11-11 the render also had to show the latest change, and a character still
being geared changed again before each render landed, so it kept the old capture,
or flipped back to it at each change. Before 2026-11-11, the newer of the two by
date won, which swapped sharp, enhanced captures for renders of the same look).

1. **No converted capture:** the render, when there is one.
2. **Changed since the capture?** Either of these, from the roster (section 3's
   "reads" table, every account's file):
   - **Gear.** The capture record's `look` (section 1) against the worn gear:
     `AltStableDB[guid].gearid_<key>` for each slot in both, with `0` for an empty
     slot and `h` when `hidehelm` / `hidecloak` is `1` and the helm or cloak is
     equipped. The slots are 1 head, 3 shoulder, 5 chest, 6 waist, 7 legs, 8 feet,
     9 wrist, 10 hands, 15 back, 16 main hand, 17 off hand (keys as in
     `AltStable.GEAR_SLOTS`). The shirt (4) and tabard (19) are not in the roster, so
     they are not compared. Compare slot by slot, as the addon does: a slot one side
     lacks is not a change. A capture's `h` on the head or back where the roster has
     an item is not compared. This compare runs only for a capture with no `drawnLook`,
     which is almost always from before #485, when that `h` meant nothing; a helm or
     cloak shown since one of the few with a real `h` goes unseen (section 3,
     "`hidehelm` / `hidecloak` before AltStable #485"). A capture with a
     `drawnLook` is compared by it instead, every `h` included (section 3, "The drawn
     look (since #497)"; AltStableCompanion#95).
   - **Appearance.** `AltStableDB[guid].lookAt` (when the barber appearance last
     changed; recorded only in the barber's chair) is later than the capture's
     `epoch`. The first recording also sets it, so a character whose appearance was
     first recorded after the capture counts as changed: the safe way to be wrong.
3. **Not changed:** the capture.
4. **Changed:** the render, if it is newer than the capture: `Last-Modified` minus 7
   hours is later than the capture's `epoch` (the same comparison as case 5). It need
   not show the latest change: a character still being geared changes again before
   each render lands, and a render newer than the capture is closer to them than the
   capture is, so it stays the portrait through later changes instead of going back
   to the capture at each one. A difference counts as a change only when it is dated
   after the capture's `epoch`, by the time that applies:
   - an item differs: `gearAt` (when the worn items last changed);
   - only a helm or cloak's visibility differs (`h` against its item id):
     `gearReadAt` (`lastUpdate` when it is missing), since `gearAt` moves only with
     the items;
   - appearance: `lookAt`.

   A difference dated at or before the capture's `epoch` is no change: the capture
   read the gear itself. Until a render newer than the capture lands, the capture
   stays.
5. **Cannot tell** (the capture record has no `look`, or the roster has no gear for
   the character): the old estimate. The capture wins when its `epoch` is at least
   the render's `Last-Modified` minus 7 hours.

A new capture shows the character as they are, so it wins again until the next
change. An entry that points at a render:

- keeps the newest converted capture's `epoch` (section 2), or none if the character was never captured;
- has no `nativeW`/`nativeH`, which are a fraction of a screen the render was not shot on.

**Enhanced pictures** follow whichever primary the entry names. Section 3 is
unchanged; `sourceHash` is that primary's hash. With the rule above, a capture's
enhanced picture is dropped only when the character changed, which is when it is
out of date anyway. While a new one waits (the limit below), the plain render is
drawn; that is a normal state, not a problem to warn about. The companion limits how often an
updated render can cost a new enhanced picture (a setting, in hours or days). Its
`<guid>.attempts.json` records gain `source` (`"capture"` or `"armory"`; missing
means a capture) and `confirmed` (the player asked for it; missing means false).

**What the companion reads** for this, besides the section 3 table:
`AltStableDB[guid].level` (renders from 10 up) and `lastUpdate`/`gearAt` (when it
was last played, which decides when to look for a new render), from every account's
file; a character hidden on any account is left out. It also reads `SET portal`
from `WTF\Config.wtf` for the region.

**The capture prompt: `armory`** (optional, boolean, since #301). The addon's
"changed" status compares the newest capture's `look` with what is worn, and asks
for a capture (the button's glow, the auto-capture's toast) when they differ. A
render carries no look, but it shows the new gear on its own a few hours after
play. So the companion writes `armory = true` on the entry of every character
whose portrait it keeps from the armory (renders on, the character eligible),
**whichever file the entry names**, and the addon then never says "changed" for
that character. The addon believes the field only while the character is level 10
or higher, which it reads itself: the armory has no render below that, so a
capture stays the only way to the new look there, and an unreadable level counts
as below. "Missing" and "pending" are unchanged: a character with no entry
yet (no capture, no render) is still asked for one, and a newer capture still
waits for the converter. Anything but `true` counts as absent; an entry without it
asks for a capture after a gear change, as before. Additive: no `version` bump.

**Compatibility.**

| | |
|---|---|
| an old Roster | draws the render like any cutout |
| an old addon (before #301) | ignores `armory`, and asks for a capture after a gear change |
| an old companion | never looks in `Armory\`; it rebuilds the manifest from captures only, and the files stay |
| `Tools/RenderCutout/Update-Cutouts.ps1` rebuilds the manifest | it lists `Cutouts\` only, so an entry that pointed at a render points at the capture again (or disappears for a character never captured) until the companion's next rebuild; not fixed, the script is a fallback |
