# Runbook

Operational notes for working on AltStable against a live WoW: Forever client. The *why* of
design decisions lives in `AGENTS.md` and `docs/forever-api-notes.md`; this is the *how*.

Paths below assume the default install:
`C:\Program Files (x86)\World of Warcraft\_forever_`. It is the live client (from 2026-11-04) and
the only deploy target: the beta and its `_classic_beta_` are over. It is also the owner's own
play install, with CurseForge's copy of AltStable in it, so a dev deploy can always be undone
(see [Back to the published version](#back-to-the-published-version)). Each script takes its own
override, and they are not the same flag:

| Script | Override |
|---|---|
| `Tools/deploy.ps1`, `Tools/deploy-probe.ps1`, `Tools/restore-release.ps1` | `-AddOnsPath "<...>\Interface\AddOns"` |
| `C:\Projects\WoW\References\Tools\ForeverAPIDump\Convert-Dump.ps1` (shared) | `-WtfAccountPath "<...>\WTF\Account"`, and `-OutDir` for where the artifact lands |
| `tests/run.ps1` | `-Lua "<path to lua5.1.exe>"` (no client involved) |

---

## The loop

```
pwsh tests/run.ps1          # 937 checks, ~2s, no client needed
pwsh Tools/deploy.ps1       # copy to the client (three addon folders)
```
then in game:
```
/console scriptErrors 1     # errors are OFF by default on this client - turn them on FIRST
/reload
/alts                       # open the sheet
```

`scriptErrors 1` matters more here than on retail: without it a Lua error is silent, the scan
stops half-way, and the symptom you see is missing data rather than a stack trace. Through 69977
CVars were memory-only and it had to be set again after every restart; whether 70009 fixed CVar
**persistence** along with SavedVariables has **not** been measured, so assume it did not until
someone checks. (#25 is a different question and no longer supports this one: the camera CVars
turned out to be read correctly within a session - see the correction in
`docs/forever-api-notes.md`. Nothing there says anything about surviving a restart.)

Better still, install **BugGrabber + BugSack**: they catch the error with its locals, which is how
the secret-value bug was diagnosed (the character record in the log showed `stat_str=<secret
number>`, which named the cause outright).

### Character portraits: when a re-capture is needed

`pwsh Tools/RenderCutout/Update-Cutouts.ps1` converts staged captures, recovers
what it can, and rebuilds the manifest. It deletes the screenshots it consumed,
so anything it cannot work out from a sidecar is gone for good and the only
remedy is `/alts portrait` on that character again. Three cases it reports:

- **"sidecar predates unit normalisation"** - the cutout was filed before
  heights were recorded as a fraction of screen height. Usually recovered
  automatically from the capture store's `screenH`; if the store no longer has
  that character's capture, re-capture.
- **"cutout is full-screen height"** - the matte caught the whole window rather
  than the character, normally because a tooltip or another frame was on screen.
  Re-capture. The converter refuses these now, but any already filed are
  excluded from the manifest: heights are *relative*, so one bogus entry draws
  every other character at half size.
- **"no screenshots for <name>"** - the pair was already converted, or was taken
  on another machine. Harmless if that character already has a cutout.

A character with no measured height still appears; it is drawn at the common
height, which is what every portrait did before heights existed. Only the
gnome-beside-a-tauren proportions are lost.

### Forgetting a character

`/alts forget <name>` removes a character that no longer exists. Deleting the
record is the easy half: a peer still holds it and re-sends it on the next
sync, so forgetting also writes a **tombstone** that drops the record whenever
a peer offers it back.

- **Per account, and not on the wire.** Each account forgets independently.
  Account A deciding a character is gone is not evidence for account B, which
  may still be playing it — and it needs no protocol change.
- **Tombstones do not expire by age.** They were going to, and that was wrong:
  a dead character's `lastUpdate` is frozen, so it never passes a delta's filter
  and rides only *full* replies. In the ordinary login-delta steady state the
  stamp never moves, the tombstone would drop on day 31, and the next full sync
  — a `/alts cleanup`, a scope change, or the Warband plugin resetting
  watermarks at login — would bring the character straight back. The list is
  bounded by **count** instead (200, oldest evicted), which is what "do not grow
  without bound" actually needed.
- **Not the character you are playing.** The next scan would rewrite the record
  seconds later.
- `/alts unforget <name>` undoes it. Dropping the tombstone is not enough on
  its own — every peer's watermark is already past the dead record, so it would
  never be offered again — so unforgetting also **resets the watermarks**, and
  the next reply from each peer is a full one.
- `/alts forgotten` lists them. Forgetting also drops the character's hidden and
  favourite entries, since the record will not be coming back to need them.

Options → **Old characters** (#259) forgets in bulk: every character whose
`lastUpdate` is older than N days (90 by default), ticked, each forgotten the
ordinary way after one confirmation. `lastUpdate` is stamped by every complete
login scan and only by the client playing the character, so it is "last seen
played" on every account that synced it. Only the rows on screen are ever
forgotten, so a long list pages eight at a time (Next / First), and an untick
holds across pages. One forgotten while only idle
comes back on its next login (`CameBackSince`).

Hiding (#21) is a different thing and still the right one for "I do not want to
look at my bank alt": the record stays and keeps syncing.

### Someone asked for your database

Since #61 the sync request handler does not answer strangers. An unknown
character whispering a request gets **nothing**, and you get a prompt - Allow,
Not now, Never - and a line naming them:

```
Stranger is asking for your character database. Nothing has been sent.
/alts allow Stranger to share with them from now on,
/alts deny Stranger to refuse them for good.
```

- `/alts allow <name>` — share from now on, and answer the request they just
  sent if it is still fresh (5 minutes).
- `/alts deny <name>` — refuse for good. They are never told; you are never
  asked again.
- `/alts auth` — what is stored, and who is waiting on you.
- `/alts forget-peer <name>` — drop the stored answer and be asked again.

**The prompt.** Each asker is prompted once per session, one at a time, never
in combat (it waits for combat to end). **Escape is "Not now"**: it refuses
nobody, and the request stays in Options → *Requests and answers* until it
expires. Allow serves them and asks them back, so their characters come too.

**Options → Requests and answers** lists every stored answer and every waiting
request, with a button to change each and one to forget it.

**Data coming in is gated too.** A stream is taken only from a peer you allowed
(or whitelisted), or one you asked yourself in the last ten minutes - a login
request, `/alts sync <name>`. Anything else is dropped with one line per peer:
`<name> sent character data you did not ask for - nothing was taken`. A stream
that started in time finishes however long it takes.

**`/alts sync <name>` is consent for that exchange.** Their answer, and their
own request back, are accepted for ten minutes without a prompt; nothing is
stored. It refuses a peer set to never, and says so.

**It asks first, and pushes only if the ask got through.** A whisper to someone
offline - or on the **other faction**, since addon messages do not cross
factions - comes back from the server as `No player named 'X' is currently
playing.`, and pushing the database meant one of those per chunk. Now the one
request goes first; if the server answers that, nothing is pushed and one line
says so, naming the faction when the database knows theirs ("X is Alliance and
you are Horde"). The server's own copies of that line are hidden for a few
seconds after our addon traffic to that character - including after an
automatic request to an offline peer at login.

**An answer is always a whisper to the character that asked.** A request
arriving on the guild channel used to be answered on the guild channel, so
approving one peer broadcast the database to every member. Nothing is sent to a
room. (`BroadcastDB` is a separate, deliberate act.)

**An answer is by name.** On Forever the realms are its rulesets (PvE, PvP, RP, RP-PvP,
Hardcore) over one region, and character names are unique across the region, so
`Trusted-OtherRealm` and `Trusted` are the same character: one answer covers
every form, and holds whichever ruleset you are playing. Case is folded too,
because WoW whisper targets are case-insensitive. The reply still goes to the
name exactly as it arrived, realm and all.

**Never means nothing new.** A refused peer gets no new request, push, reply or
retry. A reply already handed to the send queue before you refused them is not
recalled - it finishes.

**Your whitelist counts as consent.** Peers you listed there are served without
a prompt, because you already named them as your own — so an existing setup sees
no new prompts. An explicit `deny` still beats the whitelist.

The notice repeats at most once a minute per peer, because a client that retries
on every login must not turn one unanswered question into a wall of chat.

### Your other accounts (Battle.net)

Since #58, two of your WoW accounts on the **same Battle.net account** find each
other and sync with no whitelist and nothing typed - **any ruleset, any
faction**. Log in on both; within a few seconds each finds the other and
syncs. Since #603 that is quiet: the line below goes to the sync log, which
`/alts synclog` prints, and to chat only with Options -> "Show sync activity in
chat" ticked.

```
Found your other account: Karvel Test (Alliance, Classic Beta PvP2) - syncing.
```

- `/alts auth` lists them as "your account (Battle.net)".
- They are trusted like a whitelist entry, so no prompt - but `/alts deny <name>`
  still refuses that character for good.
- Only your own Battle.net account counts: a Battle.net friend's game data is
  ignored, and friends keep the whisper path and the #61 prompt.
- Off: Options -> "Sync with your other accounts through Battle.net".
- **Live sync (#603), off unless ticked:** Options -> "Keep your online accounts
  in step during play", on each account. A change on one (gold, a level, bags)
  reaches the other within a minute or two instead of at its next login. The
  changed side sends a one-line notice (`CHG8`, library only, ignored by an
  older AltStable) once its changes have been quiet for 30 s (2 minutes at
  most); the other side pulls a delta, ordered by the library's stream ids.
  Opening the sheet or a gold tooltip also asks an account not heard from for
  5 minutes. Nothing new goes in combat. `/alts synclog` shows what it did.

Both accounts must be online at the same time, as with any sync. The client can
leave an account's Battle.net presence blank (measured, after a `/reload` and
even a relog); AltStable then recognises your account by elimination and the
two say hello to tell each other who is on. That needs Battle.net to have been
up for about a minute. `/alts bnet` shows what each side sees and why an
account was or was not kept. A Battle.net
message that cannot be delivered (the other account logged off) says so once
for a `/alts sync` you typed.

### What deploy does

- If the installed `AltStable` is a release (its `.toc` version is not `dev-*`), it and the plugin
  folders are first copied to `Interface\AddOns-release\AltStable\`, beside `AddOns` where the
  client does not look. A dev copy over a dev copy leaves that alone, and so does a release it has
  already kept. An interrupted deploy leaves the release's version in the TOC over a half-dev
  tree, and the retry must not keep that. So it always holds the last release that was installed.
- `AltStable/` gets the core addon (`robocopy /E`, additive), minus `Tools/`, `tests/`, `docs/`,
  `.git`, `.claude`, `.vscode`, `Plugins/`.
- Each folder under `Plugins/` becomes its own top-level addon folder named after its `.toc`:
  `AltStableWarband`, `AltStableInstances`. WoW only discovers top-level folders.
- `@project-version@` is substituted with `dev-<sha>` in every **deployed** `.toc`. Never commit a
  literal version over that keyword; it has been done by hand twice on sibling projects.

Deploy is a file copy. There is no build step, and nothing in the repo changes.

### Back to the published version

```
pwsh Tools/restore-release.ps1              # put back the release deploy.ps1 kept
pwsh Tools/restore-release.ps1 -Tag latest  # nothing kept: fetch the release zip from GitHub (gh)
```

It mirrors the kept folders back over the dev copies, byte for byte, so the CurseForge app sees
its own install again. It removes dev-only plugin folders the release does not have, and runs
`deploy-probe.ps1 -Remove`. It says whether `/reload` is enough. It isn't when a TOC's file list
differs from the dev copy's, because the client reads that list only at start.

---

## Where the client keeps things

```
_forever_\WTF\Account\<id>\SavedVariables\AltStable.lua            account-wide
_forever_\WTF\Account\<id>\<Realm>\<Character>\SavedVariables\...  per-character
_forever_\WTF\SavedVariables\                                      machine scope (Blizzard only)
_forever_\Screenshots\                                             /alts portrait's screenshot pairs
_forever_\Logs\                                                    client logs
```

`<id>` looks like `50284074#12`. Two accounts on one machine are two `<id>` folders, which is what
makes local two-account sync testing possible.

**Files are only written on a clean logout or `/reload`.** Killing the client loses the session.

---

## Persistence (#23, fixed in 1.60.1.70009)

SavedVariables load. Both scopes an addon uses — account-wide and per-character — came back on the
first launch of 70009, reading files written by 69977. `AltStableConfig` (account number,
whitelist, hidden characters) and `AltStableDB` (every alt) now survive a restart, which is the
addon's whole point.

Through 69977 they did not: the client wrote them correctly and never read them back. That shaped
a lot of this repo's history, and two habits from it are worth keeping:

1. **`/reload` still proves nothing about persistence.** The process stays alive, so values
   survive in memory whether or not the disk was touched. Every false "it persists" result on this
   project came from a reload. A persistence claim needs a **full client exit**, a relaunch, and
   the value **observed inside the relaunched client**. Finding it in the file on disk only proves
   the client wrote it — which it always did.
2. **Re-check it after every client update**, with the probe, the same way. It is one launch, and
   a regression here would be invisible in the code.

`SavedVariablesMachine` still does not load. It is Blizzard-only scope, AltStable does not use it,
and the probe reports it only for completeness.

To check persistence on a new build:

```
pwsh Tools/deploy-probe.ps1     # deploys ForeverProbe (the host), then AltStableProbe, through ForeverProbe's `deploy.ps1 -Module` (it stamps the TOC and lints the probe's globals)
```

**The probe goes in on demand only.** This is the live client and the owner's play install. Deploy
it for the question at hand, then take it out again with `pwsh Tools/deploy-probe.ps1 -Remove`. That
removes AltStableProbe, plus the ForeverProbe host when no other project's probe still depends on
it, and a ForeverAPIDump folder an older run of it installed. The saved logs in `WTF\` stay.

The probe is a ForeverProbe module (#240): its lines go to the `/fp` console and to
`AltStableProbeDB.log`, never to chat. It keeps a counter in each store and checks at
`PLAYER_LOGIN` what it found there. Healthy is **silent**. A store that did not load gets a line
in the console, `SavedVariables (account) did not load - first ever run, or #23 has come back`
(or `SavedVariablesPerCharacter ...`), and broken looks like that line with the counter stuck at 1
launch after launch. `/fp as savedvariables` shows the counts.

**The procedure is the point, not the line:**

1. log in (this writes the file on logout),
2. **exit the client completely**,
3. relaunch and log in again,
4. run `/fp as savedvariables`. A counter that rises after a `/reload` proves nothing — the
   process stayed alive, so the in-memory table was never re-read.

The section prints that caveat itself, because three separate tests on this project concluded a
store persisted when it had not.

---

## When the client updates

The build number is in the launcher under the Play button. Two cases, by the shared rule (the root
`C:\Projects\WoW\CLAUDE.md`, "Forever API reference and new client builds", #541):

- **A new build with the same Interface** (the fourth value of `GetBuildInfo()`; the 22 builds from
  69977 to 71139 were all 16001) **is a diff, done centrally.** The root session dumps, converts and
  diffs it with the shared `forever-api-dump` skill. This repo gets an issue only when it uses a name
  the diff removed or changed, and then only that name is verified. No `/run` line, nothing bumped,
  and `tests\kit.pin` moves only when verifying that name needs the build's kit data.
- **Except the recipe data, at every build.** `Tools/RecipeData/RecipeData.lua` is generated
  from thirteen client tables (DB2, from wago.tools), and the API diff holds none of their rows: on
  70938 the diff found nothing we use while SpellReagents gave five Tailoring recipes one more
  cloth. So at a new build, same Interface or not, with `<build>` the full version
  (`1.60.1.71139`; `wago.py builds` lists them):
  ```
  python C:\Projects\WoW\References\Tools\Wago\wago.py get SkillLineAbility TradeSkillCategory SpellReagents SpellCooldowns SpellCategories ItemSparse SkillLine ItemEffect ItemXItemEffect SpellCastingRequirements SpellFocusObject SpellTotems TotemCategory --build <build>
  python -I Tools\RecipeData\gen-recipes.py --check --client-build <build>
  ```
  The first saves the thirteen tables at that build (ItemSparse and SkillLine since #632: the skill
  a recipe is learned at; ItemEffect and ItemXItemEffect since #634: which item teaches it;
  SpellCastingRequirements, SpellFocusObject, SpellTotems and TotemCategory since #642: the station
  and tools a recipe needs). Its exit code doesn't say whether it got them
  (a table wago.tools hasn't published yet is `missing` or `error` in its JSON, still with exit 0), so the build
  is named again in the second: `--client-build` uses that build's tables, and stops with an
  error naming any it lacks, instead of falling back to the previous build's. If it stops,
  wait and run both again. The check is offline (the Wowhead pages come from the shared Wowhead
  tool's store) and writes nothing, and it logs the build it read (`client tables <build>: ...`)
  and the date each page was saved. **It stops on a crafting spell the client has and the pages
  don't** (#664): the error names the spell IDs. Look each up on Wowhead. A real Forever recipe
  means the pages are out of date: save them again (below). A Classic recipe that never shipped
  goes into `NEVER_SHIPPED` in the generator. **It stops too on a recipe whose source Wowhead no longer gives** (#666): check it on Wowhead, and if the old source still holds, add it to `SOURCE_KEEP`. Exit 0 means no recipe changed and there
  is nothing to do. Exit 1 lists the recipes added, removed or changed, and then a PR regenerates
  the file (the same command without `--check`) and records it in `docs/forever-api-notes.md`.
  **The addon doesn't read that file** (#697): the Professions plugin reads LibForeverRecipes-1.0,
  built from the TSV below, and `Tools/RecipeData/RecipeData.lua` is the run's committed record.
  `tests/test_recipelib.lua` compares the pinned library with it, field by field, so the PR that
  regenerates it fails until LibForeverRecipes releases a revision built from the new TSV and the
  PR bumps the pin (`.pkgmeta`'s `Plugins/Professions/Libs/LibForeverRecipes-1.0` tag) to it.
  The generator also writes `Plugins/Professions/RecipeNames.lua` (station and tool names), which
  ships. **Then hand the new TSV off.** Regenerating also writes the shared
  `C:\Projects\WoW\References\Forever\recipes\forever-recipes-<date>.md/.tsv`, and the TSV has a
  reader: LibForeverRecipes (`Spotnick2/LibForeverRecipes`, its `Tools\gen.py`), whose data
  stays on the old TSV until it is told (#611). A run whose recipe rows are unchanged keeps the
  old date and writes the same file name: when only the columns change (#719), write the TSV to
  a staging folder (`--out` and `--reference` there) and publish it under its new date. Run the root `wow-propagate` skill with
  `-Data forever-recipes-<date>.tsv`: it files the `[upstream]` issue there. Until it knows that
  reader (wow-dev-tools#114), file the issue by hand:
  ```
  gh issue create -R Spotnick2/LibForeverRecipes --title "[upstream] New forever-recipes-<date>.tsv"
  ```
  Its body names the new TSV's path and the recipes the `--check` run listed as added, removed or
  changed. If an issue for that build is already open there, comment on it with the TSV's name
  instead. The same goes for any other run that writes a TSV whose rows changed (a
  refresh of the Wowhead pages, outside a client update).
  **Refreshing the Wowhead pages** (#664). The generator reads the 22 listing pages from the shared
  Wowhead tool's store and never fetches them: the tool never requests an HTML page. To refresh
  them, save each one from a browser (the URLs are `BASE` plus each path in `PROFESSIONS`,
  `RECIPE_ITEM_SLUGS` and `FAVOR_URL`; the owner can let Claude in Chrome save them), run
  `python -I C:\Projects\WoW\References\Tools\Wowhead\wowhead.py ingest <folder>` on them, then
  run the generator. They were saved on 2026-09-29, then on 2026-12-10.
  The shared new-build routine runs this step for the repos that generate data from client tables
  (wow-dev-tools#100); until it does, run it here when a build comes out.
- **An Interface bump** (a new `## Interface:` for the TOCs) **is the full re-check**, below, even
  when the diff is empty.

Nothing records or announces the build it was checked on: no login warning, no build in
SavedVariables to compare against (`svLoadCheck.build` is a diagnostic stamp). `/alts status`
shows the running client's build for bug reports.

At an Interface bump, steps 1 and 2 are the shared `forever-api-dump` skill
(`C:\Projects\WoW\.claude\skills\forever-api-dump\SKILL.md`). Its tooling lives in
`C:\Projects\WoW\References\Tools\ForeverAPIDump\` and runs from here by full path:

1. **Regenerate the dump.** `pwsh C:\Projects\WoW\References\Tools\ForeverAPIDump\deploy.ps1`,
   then in game `/reload`, `/apidump`, `/reload`, then
   `pwsh C:\Projects\WoW\References\Tools\ForeverAPIDump\Convert-Dump.ps1`. It writes
   `C:\Projects\WoW\References\Forever\api\forever-api-<version>.<build>.md` and says so when the
   build changed. Take the addon out again with that `deploy.ps1 -Remove`.
2. **Diff the documented surfaces** against the previous file -
   `pwsh C:\Projects\WoW\References\Tools\ForeverAPIDump\Compare-Dumps.ps1` does it: documented functions, events, enums
   and structures, widget methods, namespace functions. Ignore the global-functions and
   namespace-candidates sections — those pick up whatever addons were loaded when the dump ran.
3. **Re-measure the behaviours**, because the dump proves shape, not behaviour:
   ```
   /run print(GetMaxPlayerLevel(), UnitXPMax("player"), GetXPExhaustion(), Enum.BagIndex.Keyring, C_Reputation.GetNumFactions(), type(TooltipDataProcessor))
   ```
   Expected on 71139: `60`, a positive number, a number while rested (`nil` when not), `-1`,
   your faction count, `table`. This expectation stays tied to the build it was measured on: when
   step 3 is run again, at the next Interface bump, the sentence names that build.
4. **Record it:** the TOCs' `## Interface:`, the test stub's `GetBuildInfo`, `tests\kit.pin`, and a
   `## Build` section in `docs/forever-api-notes.md` with what was compared. Old dump files are
   kept, not deleted — deleting is a human call.

Persistence is no longer re-checked every build: #23 was fixed in 70009 and held on 70124 and
70170 (owner, 2026-10-01). If saved data ever looks lost, the probe check above still applies -
judge it by the game process's start time, never by a `/reload`.

---

## Testing sync between two accounts

Both accounts run on this machine, from the same AddOns folder, so both always have the same
version.

1. Log in account 1, `/alts account 1`, `/alts whitelist <the other character>`.
2. Log in account 2 (a second client), `/alts account 2`, whitelist account 1's character.
3. `/alts sync <name>` from either side, or just `/alts`, which pings whitelisted peers.

Since 70009 steps 1 and 2 are a one-off: the account number and the whitelist come back on their
own.

There is **no `add` keyword**: `/alts whitelist <name>` adds, and anything typed after
`whitelist` becomes the name verbatim — `/alts whitelist add Karvel` whitelists a peer called
"add Karvel". Bare `/alts whitelist` lists, `remove <name>` drops. Names go in as typed: a Forever
character is two words ("Karvel Eldwyn"), and a cross-realm peer keeps its `-Realm` suffix.

What `/alts sync <name>` actually does, in both directions: it sends **our** database to that peer
in full, then three seconds later asks for theirs **from our watermark for them** — a delta, not a
full pull. So it is the way to force a complete *outbound* transfer. To force a full *inbound* one,
the watermark has to go: `/alts cleanup` resets every peer watermark (it wipes the local database,
so the next reply has to be complete), and a peer that sends no clock is reset to 0 automatically.

---

## Slash commands

| Command | What it does |
|---|---|
| `/alts` | Open the sheet and ping whitelisted peers (throttled) |
| `/alts help` | The player commands. An unknown word prints them too, rather than opening the sheet (#175) |
| `/alts status` | Version, client build and locale, counts, cutouts folder, sync protocol; one line to copy into a bug report |
| `/alts sync` | Ping every whitelisted peer, ignoring the throttle |
| `/alts sync <name>` | Send our database to that peer in full, then request a delta back |
| `/alts synclog` | The sync's last 50 routine lines, with their time (#603). They reach chat only with Options -> "Show sync activity in chat" |
| `/alts whitelist` | List the whitelisted peers |
| `/alts whitelist <name>` | Add one — no `add` keyword; the rest of the line is the name |
| `/alts whitelist remove <name>` | Drop one |
| `/alts forget <name>` | Remove a character that no longer exists, for good |
| `/alts unforget <name>` | Undo that — it returns on the next sync |
| `/alts forgotten` | What has been forgotten on this account |
| `/alts stale [days]` | Characters not played in that long (default 90, or the Options age). Read-only |
| `/alts favourite <name>` | Pin to the top of the Roster grid (the scene shows camps, #152) |
| `/alts unfavourite <name>` | Unpin |
| `/alts favourite` | List them |
| `/alts tooltip ignore <item>` | Item tooltips get no character counts for it (shift-click the item, or its ID), #403 |
| `/alts tooltip unignore <item>` | Counts again |
| `/alts tooltip` | List the items left out |
| `/alts auth` | Who may ask us for the database, and who is waiting |
| `/alts allow <name>` | Share with them from now on, and answer their pending request |
| `/alts deny <name>` | Refuse for good, both directions — they are never told |
| `/alts forget-peer <name>` | Drop the stored answer (a whitelisted peer falls back to the whitelist) |
| `/alts account <n>` | This account's number, shown in the sheet |
| `/alts export` | TSV of every character, for the spreadsheet |
| `/alts cleanup` | Wipe every character but this one, then re-pull in full |
| `/alts config` | Options panel |
| `/alts portrait [preview \| facing <deg> \| cancel \| glow on\|off]` | Capture this character for the Roster lineup |
| `/fp as`, `/fp as all`, `/fp as bank`, `/fp as whisper <name>` | The dev probe, a ForeverProbe module (needs `deploy-probe.ps1`; its lines are in the `/fp` console) |
| `/apidump` | Dump the client's API surface to SavedVariables |

---

## Releasing

CurseForge builds releases from the tag webhook, reading `.pkgmeta`. The same tag also runs
`package-check.yml`, which publishes the zip CI built and checked twice more: its `release` job
makes a **GitHub Release** (#209) with `release.json` (what WowUp reads) and that tag's
`CHANGELOG.md` section as the notes, a pre-release when the tag has `alpha` or `beta` in it; its
`wago` job uploads it to **Wago Addons** (`aNeraj62`, from the packaged TOC's `X-Wago-ID`) as
`stable`, `beta` or `alpha`. Both fail, rather than publishing, if there is no `## vX.Y.Z` heading
for the tag (an alpha falls back to its `## vX.Y.Z` section). `wago` also fails when Wago doesn't
list the TOC's patch (`16001` → `1.60.1`) for Forever yet. To publish a tag again where one target
failed: fix the cause, delete any half-made GitHub Release, then **Actions → Package check → Run
workflow** from `main` with the tag and `publish` (`both`, `github` or `wago`). That run builds the
tag's tree, notes included, so a fixed changelog heading needs a new tag. Tags older than v0.11.0
fail `check`, and tags older than v0.15.0 have no `X-Wago-ID` and fail `wago`. The shared guide is
`C:\Projects\WoW\References\Docs\RELEASING.md`.

1. Update `CHANGELOG.md` — it is the release notes. The tag's section must be headed exactly
   `## vX.Y.Z` (the tag name). Then **regenerate the What's new window's notes**:
   `lua Tools\releases.lua` writes `Releases.lua` from it (#511), and `test_whatsnew` fails while
   the two disagree. The window shows the summary paragraph and the New / Changed / Fixed
   sections, so write them for players.
2. `git tag -a vX.Y.Z -m "..."` and `git push origin vX.Y.Z`, with a version that has not been
   used before (`git tag -l` lists them).
3. The tag name sets the release type: a bare `vX.Y.Z` publishes as a **release**, `-beta` as a
   beta. Releases are bare from v0.10.0 on (2026-10-04): the addon went public then, and the
   owner set v0.10.0-beta to Release on CurseForge. Players on the default "release" channel only
   get release-type files, so a `-beta` tag now reaches almost nobody.
4. **Check the published zip by hand.** CI dry-runs the BigWigs packager; CurseForge runs its own,
   so the file players download is not the file CI inspected.

What to look for in the zip (re-verified on `v0.2.0-beta`):

- **five** sibling folders: `AltStable`, `AltStableWarband`, `AltStableInstances`,
  `AltStableRoster`, `AltStableProfessions` — Professions ships from v0.4.0-beta
  (four before it; the Roster made it four in v0.2.0-beta);
- `AltStableProfessions` carries `RecipeNames.lua` and `Libs/LibForeverRecipes-1.0` (#697), not
  just its `.toc` and code, and no `RecipeData.lua`;
- the tag's version in **every** `.toc`, not the raw `@project-version@` keyword;
- no `Tools/`, `tests/`, `docs/`, `.github/` or agent files;
- the libraries, the icons and the raid art present;
- **`AltStable/Libs/LibGlass-1.0/`** with its XML, `LibGlass.lua`, `LibStub/`,
  `LICENSE` and **27 `Media/*.tga`** at r4 (#184; 15 at r1, the disc textures in
  r2, the thin rims in r3). A missing texture is silent in
  game: `SetTexture` stores the path, the texture draws nothing, and the window
  comes up with no body and no rim rather than with an error. CI asserts the
  dry-run zip holds exactly the pinned commit's files; the published zip is the
  only place to check the real packager fetched it.
- **`AltStable/Libs/LibShowcase-1.0/`** with its XML, `LibShowcase.lua` and `LICENSE`
  (#199), and **`AltStable/Libs/LibAccountSync-1.0/`** with its XML,
  `LibAccountSync.lua`, `LibStub/`, `ChatThrottleLib/` and `LICENSE` (#198). Neither
  carries `tests/`, `docs/`, `Tools/` or agent files: CurseForge's packager ignores an
  external's own ignore list, so ours repeats it.

**And read the release notes back as a player.** `Tools/` is excluded, so
anything registered in there - `/fp as icon`, `/fp as`, `/apidump` - does not
exist in what people download. Notes that name one, or UI that points at one,
are telling players to type something the client answers with "Type /help"
(found this way on v0.2.0-beta, after the tag was pushed).

Known difference between the packagers: CurseForge leaves an empty `AltStable/Plugins/` entry where
BigWigs deletes it. The client ignores it.

If the webhook does not fire, the project's GitHub link was not saved. Re-link and push a **new**
tag rather than reusing the failed one — CurseForge builds per tag, and tags are cheap.

---

## Character portraits (the Roster lineup)

An offline character cannot be textured on this client — only geometry and
weapons come back (see `docs/forever-api-notes.md`). So the lineup is drawn from
pictures taken earlier, of the **live** character, by this machine. No armory is
involved and none is needed.

```
in game:   /alts portrait    (or the camera button in the sheet's title bar)
           -> "Reload now?"  Reload          (the record only reaches disk on a reload)
outside:   pwsh Tools/RenderCutout/Update-Cutouts.ps1
           pwsh Tools/RenderCutout/Update-Cutouts.ps1 -Watch     # and forget about it
```

What the addon records and what the converter writes back is specified in
`docs/PORTRAIT-CONTRACT.md` — read it before changing either side.

**How it works.** The addon (`Capture.lua`) poses the live character on a flat
stage and takes **two** screenshots of the identical frozen pose, one on black
and one on white. From that pair the converter recovers exact alpha — `α = 1 −
(white − black)` — which a chroma key cannot do: hair and blended edges come out
right with no colour fringing. It then trims to content, supersamples down (the
client emits **no partial alpha**, so edges are aliased until they are
resampled), pads to a power of two, and writes the manifest.

**Automatic portraits (opt-in, #124).** With "Offer a new portrait when your look
changes" ticked (Options, Presentation) or `/alts portrait auto on`, a changed look
or a missing portrait brings up a toast above the chat window: "New portrait in
5 minutes" (whole minutes, then seconds for the last one, as Blizzard's counts). Click it to take the portrait now, or close it to skip that look (it asks
again when the look changes). Like Blizzard's world-refresh toast, it shrinks to one
line after a few seconds (hover for the full text), and the icon to its left puts
the box away and brings it back while the countdown carries on. Alt+drag (the icon or
the box) moves it and the spot is kept; Alt+right-click on the icon puts it back above
the chat. The cooldown toast (`Toasts.lua`) shares that spot: moving either moves both. When the countdown ends, the capture waits for two
clear seconds in a row: not in combat, dead, a dungeon or moving, the interface
showing and nobody typing. An automatic capture does not offer the reload; the
record is written at the next reload or logout. `AutoCapture.lua` decides when;
`Capture.lua` still takes the picture.

**Where things end up.**

```
WTF\Account\<id>\SavedVariables\AltStable.lua          AltStablePortraits, the capture records
Screenshots\WoWScrnShot_*.tga                       staged pairs, deleted once converted
Tools\RenderCutout\out\<character>.tga              the build output (gitignored)
Interface\AddOns\AltStableCutouts\Cutouts\*.tga     what the game loads
Interface\AddOns\AltStableCutouts\CutoutManifest.lua
```

Captures taken before #89 live in the probe's `AltStableProbe.lua`; the
converter still reads those too.

`AltStableCutouts` is a **generated addon folder**, not part of the repo. It has
to be separate: a Lua file dropped into `AltStable/` is never loaded unless the
`.toc` lists it — and a generated file cannot be listed — and `deploy.ps1` would
overwrite it on the next deploy anyway. Delete the whole folder to start over.

### Things that will catch you

- **The converter says the client has not written its records.** The screenshots
  hit the disk at once; the record of whose they are only on a reload or logout.
  Press Reload on the prompt the capture offers, or `/reload`.
- **A new portrait shows "0 of N" after `/reload`.** The client only discovers a
  new ADDON FOLDER at startup. The first time `AltStableCutouts` is created you
  need a full exit and relaunch; after that `/reload` is enough, because only the
  files inside it change.
- **A cutout comes out nearly square.** Something other than the character was on
  screen and got matted in — a tooltip draws above the stage. The converter says
  so; re-capture that one.
- **Screenshots must be TGA.** The capture switches the CVar and restores it, and
  refuses to shoot if the switch does not take: JPEG makes the matte read
  compression noise as coverage.
- **Nothing is deleted that was not matched** to a capture the addon recorded, so
  screenshots taken by hand are never touched. The flip side: an unpaired shot
  lingers, and has to go by hand.
- **Not in combat, a dungeon, while dead or moving.** The capture refuses and
  says why; combat, death or Alt+Z mid-capture abandons it and removes its
  records.

### The commands

| Command | What it does |
|---|---|
| `/alts portrait` | Capture now (the title-bar button does the same) |
| `/alts portrait preview` | Show the stage without shooting, to judge the framing; click to close |
| `/alts portrait facing <deg>` | Turn the character, -45 to 45; 0 faces you straight on (the default since v0.7; also Options > Presentation > Portrait angle) |
| `/alts portrait cancel` | Stop a capture in flight |
| `/alts portrait glow on\|off` | Whether the capture button glows when a new portrait is due (#128; on by default) |

Automatic capture — noticing a changed look at login and offering a countdown —
lived in the development probe and is not part of the shipped capture yet; it is
a follow-up issue ([#124](https://github.com/Spotnick2/AltStable/issues/124)). An independent watchdog restores the interface after 12
seconds whatever happens, because the capture hides it.

---

## Errors you will actually see

**`attempt to perform arithmetic on a secret number value`** — a unit API returned a value this
client will not let an addon inspect. Never read one directly; go through
`AltStable.API.PlainNumber` / `PlainSum`. Measured returning secrets: `UnitStat`, `UnitArmor`,
`UnitAttackPower`, `UnitHealthMax`, `GetMoney`, on a PvP realm. The flag is **not** sticky — the
same call returned a plain number later, so "it worked when I tested" proves nothing.

**`AddOn 'AltStable' tried to call the protected function ...`** — read the stack before believing
the name. The addon named is the one that *tainted* the path, not necessarily the one that called
the function. Two such reports on this project were other addons' bugs; one arrived through a
shared `LibStub` global, where whichever addon loads it first owns the taint. AltStable's own UI
guards every resize and move with `InCombatLockdown()`.

**A scan that stops half-way** (professions missing, reputations empty) — an error aborted
`ScanCharacter`. With `scriptErrors 1` on, the stack names the line. Everything written after that
line is simply absent, so "the reputations are empty" usually means "something above them threw".

**A sync that stalls** — after 45 seconds the addon says so, and after 120 seconds it sweeps the
buffer. A peer on another protocol version now reports "outdated/newer addon version" instead;
if you see a stall with no reason, the stream really was lost.

---

## Cleaning up

- **`/alts cleanup`** keeps only the current character and re-pulls the rest in full. Plugins clear
  their own stores with it, but only the **loaded** ones: a plugin switched off keeps its records,
  which re-attach when the re-pull brings the characters back, and its stale-reject can then refuse a
  peer's clean copy. To repair a plugin's data, switch it on first, then run the cleanup.
- **Plugin records of a character the core has no record of** (an older or lost `AltStable.lua` next
  to intact plugin files) are kept, invisible, and come back with the character on the next sync
  (#418). Only a forget or a cleanup deletes them.
- **Deleting SavedVariables by hand:** close the client first (it rewrites them on exit), then
  delete `WTF\Account\<id>\SavedVariables\AltStable*.lua`. Back them up if there is any chance the
  contents matter — they contain real character names and realms.
- **Removing the dev tools** from the client: `pwsh Tools/deploy-probe.ps1 -Remove` (it keeps
  `ForeverProbe` while another project's probe uses it). They are never packaged. (`AltStableDevConfig`, retired
  2026-10-01, seeded a whitelist from code while #23 kept settings from loading; with #23 fixed it
  only fought the player's own settings - delete its folder if an old install still has one.)
