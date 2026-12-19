<#
    deploy.ps1 — Deploy AltStable to the WoW: Forever AddOns folder.

    Usage:
        pwsh Tools/deploy.ps1
        pwsh Tools/deploy.ps1 -AddOnsPath "D:\Games\WoW\_forever_\Interface\AddOns"

    The live client's _forever_ is the only target (the beta and its
    _classic_beta_ are over; live opens 2026-11-04). What it overwrites there
    is normally CurseForge's release:
    a release copy is kept first, in Interface\AddOns-release\AltStable where
    the client does not look, and Tools/restore-release.ps1 puts it back.

    Plugins fan out into sibling top-level folders: WoW only discovers addons
    as top-level folders under Interface\AddOns, so Plugins\Warband deploys to
    AddOns\AltStableWarband rather than inside AltStable.

    The glass material is the embedded LibGlass-1.0 (#184), the camera
    showcase the embedded LibShowcase-1.0, and the own-account sync the
    embedded LibAccountSync-1.0 (#198). The packager fetches them into
    Libs\ (.pkgmeta externals); for a dev copy this script hands that job to
    each checkout's own deploy.ps1, FIRST, which checks the checkout and may
    refuse.

    Which checkouts (#622): by default, each library at its .pkgmeta pin, a
    clean cached copy made by the shared Use-LibAt.ps1 (wow-dev-tools#131),
    never the sibling checkout, which another session may have left on any
    branch. A $env:LIBGLASS (etc.) already set wins: Use-LibAt's
    -Lib LibGlass -PR <n> -Deploy, or a path set on purpose. If a pin can't be
    resolved (no network for one not cached yet), nothing is deployed.
    -SiblingLibs is the old way, for local library work: $env:LIBGLASS, else
    ..\LibGlass, and the same for LibShowcase, LibAccountSync, LibMailbox and
    LibTaxiTime.
#>

param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns",
    # A test version (#511): "v1.22.0" makes the What's new window open as the
    # release would, once per test version, without writing whatsNewSeen
    # ("## X-Dev: 1": it marks whatsNewTest instead).
    [string]$Version = "",
    # The libraries from $env:LIB* or the sibling checkouts, not the pins (#622).
    [switch]$SiblingLibs,
    # The shared tool that resolves the pins. Another path only to test the
    # deploy against another copy of it (or one that fails).
    [string]$LibAt = "C:\Projects\WoW\References\Tools\Use-LibAt.ps1"
)

$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path $AddOnsPath)) {
    throw "AddOns path not found: $AddOnsPath"
}

$dest = Join-Path $AddOnsPath "AltStable"

$pkgmeta = Get-Content -LiteralPath (Join-Path $RepoRoot ".pkgmeta")
# From a worktree kept elsewhere, the checkouts beside the main one (#477).
. (Join-Path $PSScriptRoot "Checkouts.ps1")
# The libraries at their .pkgmeta pins (#622), before any library path is
# read. -PassThru sets no variable, so a second deploy in the same shell
# resolves its own pins; -KeepSet leaves a caller's $env:LIB* as it is. A
# failure stops the deploy: never a silent fall back to the siblings.
$pinned = $null
if (-not $SiblingLibs) {
    if (-not (Test-Path -LiteralPath $LibAt)) { throw "Use-LibAt.ps1 not found at $LibAt (deploy -SiblingLibs for the sibling checkouts)" }
    Write-Host "Libraries at their .pkgmeta pins (-SiblingLibs for the sibling checkouts):" -ForegroundColor DarkGray
    $global:LASTEXITCODE = 0
    try { $pinned = & $LibAt -Repo $RepoRoot -Pin -KeepSet -PassThru }
    catch { throw "the .pkgmeta pins could not be resolved, nothing was deployed: $($_.Exception.Message)" }
    if ($LASTEXITCODE -ne 0 -or -not ($pinned -is [System.Collections.IDictionary])) {
        throw "the .pkgmeta pins could not be resolved (Use-LibAt.ps1 exit $LASTEXITCODE), nothing was deployed"
    }
}
function Get-LibPath([string]$envName) {
    if ($pinned) {
        $p = $pinned[$envName]
        if (-not $p) { throw "Use-LibAt.ps1 gave no copy for `$env:$envName, nothing was deployed" }
        return $p
    }
    [Environment]::GetEnvironmentVariable($envName)
}
$libs = @(@{ Name = "LibGlass"; Major = "LibGlass-1.0"; EnvName = "LIBGLASS" },
          @{ Name = "LibShowcase"; Major = "LibShowcase-1.0"; EnvName = "LIBSHOWCASE" },
          @{ Name = "LibAccountSync"; Major = "LibAccountSync-1.0"; EnvName = "LIBACCOUNTSYNC" },
          @{ Name = "LibMailbox"; Major = "LibMailbox-1.0"; EnvName = "LIBMAILBOX" },
          @{ Name = "LibTaxiTime"; Major = "LibTaxiTime-1.0"; EnvName = "LIBTAXITIME" })
foreach ($lib in $libs) { $lib.Env = Get-LibPath $lib.EnvName }

# LibForeverRecipes-1.0 (#697) has no deploy.ps1 of its own: what its XML
# loads, the XML and LICENSE, and nothing else, go into the Professions
# plugin's Libs\LibForeverRecipes-1.0 (emptied first), as ParsePartout's
# deploy does. Every file is checked here, before anything is copied, so a
# missing checkout or file leaves the installed addon as it was.
$recipesRoot = Get-CheckoutRoot -RepoRoot $RepoRoot -Name "LibForeverRecipes" `
    -EnvValue (Get-LibPath "LIBFOREVERRECIPES") -Marker "LibForeverRecipes-1.0.xml"
$recipesXml = Join-Path $recipesRoot "LibForeverRecipes-1.0.xml"
if (-not (Test-Path -LiteralPath $recipesXml -PathType Leaf)) {
    throw "LibForeverRecipes checkout not found at $recipesRoot (clone github.com/Spotnick2/LibForeverRecipes there, or set `$env:LIBFOREVERRECIPES); nothing was deployed"
}
$recipesText = (Get-Content -LiteralPath $recipesXml -Raw) -replace '(?s)<!--.*?-->', ''
$recipesScripts = @([regex]::Matches($recipesText, '<Script\s+file="([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
if ($recipesScripts.Count -eq 0) { throw "LibForeverRecipes-1.0.xml at $recipesRoot loads no script; nothing was deployed" }
$recipesFiles = @("LibForeverRecipes-1.0.xml", "LICENSE") + $recipesScripts
foreach ($f in $recipesFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $recipesRoot $f) -PathType Leaf)) {
        throw "LibForeverRecipes at $recipesRoot is missing $f; nothing was deployed"
    }
}
foreach ($lib in $libs) {
    $lib.Root = Get-CheckoutRoot -RepoRoot $RepoRoot -Name $lib.Name -EnvValue $lib.Env -Marker "$($lib.Major).xml"
    if (-not (Test-Path -LiteralPath (Join-Path $lib.Root "Tools\deploy.ps1"))) {
        throw "$($lib.Name) checkout not found at $($lib.Root) (clone github.com/Spotnick2/$($lib.Name) there, or set `$env:$($lib.EnvName))"
    }

    # The commit or tag .pkgmeta pins is what the packager will ship. A checkout
    # elsewhere is legitimate (trying a library change before a pin bump), but an
    # in-game check then tests something the release won't carry: say so. Each
    # library's own external block, not the first pin in the file.
    $pin = $null; $inBlock = $false
    foreach ($line in $pkgmeta) {
        if ($line -match '^  (\S+):\s*$') { $inBlock = ($Matches[1] -eq "Libs/$($lib.Major)"); continue }
        if ($line -match '^\S') { $inBlock = $false }
        if ($inBlock -and $line -match '^\s+(commit|tag):\s*(\S+)\s*$') { $pin = $Matches[2]; break }
    }
    if ($pin) {
        $want = $null; $head = $null; $dirty = $null
        try {
            $want = (git -C $lib.Root rev-parse --verify --quiet "$pin^{commit}" 2>$null)
            $head = (git -C $lib.Root rev-parse HEAD 2>$null)
            $dirty = (git -C $lib.Root status --porcelain 2>$null)
        } catch { }
        if (-not $want -or $want -ne $head -or $dirty) {
            Write-Host "  WARNING: the $($lib.Name) checkout is not at the .pkgmeta pin ($pin)$(if ($dirty) { ', or has uncommitted changes' }):" -ForegroundColor Yellow
            Write-Host "  this deploy tests a library the release won't ship." -ForegroundColor Yellow
        }
    }
}

# Keep the installed release before anything of ours lands on it (the libraries
# below already write into its Libs\). Only a release: a dev copy over a dev
# copy leaves the kept one alone, so restore-release.ps1 always has the last
# published version. The plugin folders go with it, named as deployed below.
#
# Nor is a release kept twice. The TOC only says dev-<sha> once the deploy has
# finished, so after an interrupted one it still names the release over a
# half-dev tree: keeping that again would replace the clean copy with it. So
# the kept copy is replaced only when the installed version is a different one
# (CurseForge updated it). VERSION is written last, so a copy without it was
# itself interrupted, and is taken again from a tree nothing had touched yet.
# A deployed copy says "## X-Dev: 1" (deploy.ps1), whatever its version: one
# deployed with -Version v1.22.0 (#511) is still a dev copy, never a release.
function Get-TocVersion([string]$toc) {
    if (-not (Test-Path -LiteralPath $toc)) { return $null }
    $m = Select-String -LiteralPath $toc -Pattern '^## Version:\s*(\S+)' | Select-Object -First 1
    if (-not $m) { return $null }
    $v = $m.Matches[0].Groups[1].Value
    if ($v -notlike "dev*" -and (Select-String -LiteralPath $toc -Pattern '^## X-Dev:\s*1' -Quiet)) { return "dev ($v)" }
    $v
}
$installed = Get-TocVersion (Join-Path $dest "AltStable.toc")
$snapshot = Join-Path (Split-Path -Parent $AddOnsPath) "AddOns-release\AltStable"
$keptFile = Join-Path $snapshot "VERSION"
$kept = if (Test-Path -LiteralPath $keptFile) { (Get-Content -LiteralPath $keptFile | Select-Object -First 1) } else { $null }
if ($installed -and $installed -notlike "dev*" -and $installed -ne $kept) {
    $names = @("AltStable") + @(Get-ChildItem (Join-Path $RepoRoot "Plugins") -Filter *.toc -Recurse -Depth 1 |
        ForEach-Object { $_.BaseName })
    if (Test-Path -LiteralPath $snapshot) { Remove-Item -LiteralPath $snapshot -Recurse -Force }
    foreach ($name in $names) {
        $from = Join-Path $AddOnsPath $name
        if (-not (Test-Path -LiteralPath $from)) { continue }
        robocopy $from (Join-Path $snapshot $name) /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "keeping the installed $name failed (robocopy $LASTEXITCODE); nothing was deployed" }
    }
    Set-Content -LiteralPath $keptFile $installed
    Write-Host "Kept the installed $installed in $snapshot (Tools/restore-release.ps1 puts it back)" -ForegroundColor DarkGray
}

# The libraries first: a refusal must leave the deployed addon as it was (a new
# TOC naming a library that never arrived loads nothing at all).
foreach ($lib in $libs) {
    & pwsh -NoProfile -File (Join-Path $lib.Root "Tools\deploy.ps1") -Addon AltStable -AddOnsPath $AddOnsPath
    if ($LASTEXITCODE -ne 0) { throw "$($lib.Name) deploy refused; AltStable was not touched" }
}
$recipesTo = Join-Path $AddOnsPath "AltStableProfessions\Libs\LibForeverRecipes-1.0"
if (Test-Path -LiteralPath $recipesTo) { Remove-Item -LiteralPath $recipesTo -Recurse -Force }
foreach ($f in $recipesFiles) {
    $out = Join-Path $recipesTo $f
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
    Copy-Item -LiteralPath (Join-Path $recipesRoot $f) -Destination $out -Force
}
$recipesHead = (git -C $recipesRoot rev-parse --short HEAD 2>$null)
Write-Host "  AltStableProfessions\Libs\LibForeverRecipes-1.0 ($($recipesScripts.Count) scripts, $recipesHead)" -ForegroundColor DarkGray

Write-Host "Deploying AltStable ..." -ForegroundColor Cyan

# /E copies without purging, so unrelated files already sitting in the target
# (zips, stray captures) are left alone. robocopy exit codes 0-7 are success.
$excludeDirs = @(
    (Join-Path $RepoRoot "Tools"),
    (Join-Path $RepoRoot "tests"),
    (Join-Path $RepoRoot "docs"),
    # Every dot-entry, by name: .git, .github, .claude, .vscode, .idea - and the
    # ones nobody listed. A worktree's .git is a FILE, and tool scratch folders
    # (.playwright-mcp, .skill-staging) appear and vanish; listing them one by
    # one is how all three ended up in the deployed folder.
    ".*",
    # Mirror .gitignore: these are local-only and have no business in the
    # deployed tree. dist/ in particular can be tens of MB and makes it
    # misleading to diagnose what the client actually loaded.
    (Join-Path $RepoRoot ".claude"),
    (Join-Path $RepoRoot ".vscode"),
    # Scene REFERENCE screenshots: ~79 MB of source material the client never
    # reads. Excluded like dist/ and for the same reason - a deployed tree that
    # carries the sources makes it harder to see what the game actually loaded.
    # (The PNG masters beside them are already covered by the *.png file rule.)
    # Backslashes, matching every other entry. A review flagged the forward-
    # slash form as silently matching nothing; that did NOT reproduce here -
    # robocopy excluded the directory either way, splatted exactly as below.
    # Kept in the native separator regardless: this is the only multi-segment
    # entry in the list, so it is the only one where the question can arise.
    (Join-Path $RepoRoot "Media\Scene\References"),
    (Join-Path $RepoRoot ".idea"),
    (Join-Path $RepoRoot "dist"),
    (Join-Path $RepoRoot "__pycache__"),
    # Plugins are separate addons; they are deployed below, not nested here.
    (Join-Path $RepoRoot "Plugins")
)
# Every library deployed above, from $libs: a stray local copy (Libs\ is
# gitignored for them) must not overwrite the pinned files (Codex review of
# #626: only three of the five were listed).
$excludeDirs += @($libs | ForEach-Object { Join-Path $RepoRoot "Libs\$($_.Major)" })
# *.png is source art only - WoW loads TGA/BLP, never PNG.
$excludeFiles = @("*.log", "*.zip", "*.md", "*.png", ".*")

$roboArgs = @($RepoRoot, $dest, "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/NP",
              "/XD") + $excludeDirs + @("/XF") + $excludeFiles
robocopy @roboArgs | Out-Null
$deployedTocs = @((Join-Path $dest "AltStable.toc"))
if ($LASTEXITCODE -ge 8) {
    throw "robocopy failed (code $LASTEXITCODE)"
}

# /E never purges, so what an older deploy copied stays. A dot-entry at the top
# of a deployed addon folder is never something we ship (.pkgmeta, a worktree's
# .git file, tool scratch folders): remove those, and only those, and say so.
function Remove-DevLeftovers([string]$folder) {
    if (-not (Test-Path $folder)) { return }
    foreach ($item in Get-ChildItem -LiteralPath $folder -Force -Filter ".*") {
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
        Write-Host "  removed leftover $($item.Name) from $(Split-Path $folder -Leaf)" -ForegroundColor DarkYellow
    }
}
Remove-DevLeftovers $dest

# The material's textures ship inside Libs\LibGlass-1.0\Media now (#184); the
# old copy an earlier deploy left is dead weight. /E never purges, so say so.
$staleGlass = Join-Path $dest "Media\Glass"
if (Test-Path -LiteralPath $staleGlass) {
    Remove-Item -LiteralPath $staleGlass -Recurse -Force
    Write-Host "  removed stale Media\Glass (textures now come from LibGlass)" -ForegroundColor DarkYellow
}

# Plugins: each folder under Plugins\ becomes its own top-level addon folder,
# named after the .toc inside it (WoW requires folder name == toc name).
$pluginRoot = Join-Path $RepoRoot "Plugins"
if (Test-Path $pluginRoot) {
    foreach ($dir in Get-ChildItem $pluginRoot -Directory) {
        $toc = Get-ChildItem $dir.FullName -Filter *.toc | Select-Object -First 1
        if (-not $toc) {
            Write-Host "  skipping $($dir.Name): no .toc" -ForegroundColor DarkYellow
            continue
        }
        $name = [IO.Path]::GetFileNameWithoutExtension($toc.Name)
        $pluginDest = Join-Path $AddOnsPath $name
        # The Professions plugin's library comes from its pin (above), never
        # from a gitignored copy in the checkout, which would overwrite it
        # (Codex on #721).
        $pluginExclude = @(".*")
        if ($name -eq "AltStableProfessions") {
            $pluginExclude += (Join-Path (Join-Path $dir.FullName "Libs") "LibForeverRecipes-1.0")
        }
        $pluginArgs = @($dir.FullName, $pluginDest, "/E", "/NFL", "/NDL", "/NJH",
                        "/NJS", "/NP", "/XD") + $pluginExclude + @("/XF") + $excludeFiles
        robocopy @pluginArgs | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy failed for $name (code $LASTEXITCODE)" }
        Remove-DevLeftovers $pluginDest
        # /E copies and never removes: the table the plugin shipped before it
        # read LibForeverRecipes (#697) would stay in the folder, unloaded.
        $stale = Join-Path $pluginDest "RecipeData.lua"
        if ($name -eq "AltStableProfessions" -and (Test-Path -LiteralPath $stale)) { Remove-Item -LiteralPath $stale -Force }
        $deployedTocs += (Join-Path $pluginDest $toc.Name)
        Write-Host "  plugin -> $name" -ForegroundColor DarkGray
    }
}

# The packager substitutes @project-version@ at release time. Left as-is, the
# raw token shows in the in-game AddOns list — and worse, editing the repo copy
# to avoid that is how a literal version gets committed over the token, which
# happened twice in Priestly and Apotheca. Substitute in the DEPLOYED copies
# only, and in EVERY deployed .toc: the plugins carry the keyword too, so
# patching just the main one leaves them showing the raw token.
$rev = $null
if (Get-Command git -ErrorAction SilentlyContinue) {
    try { $rev = (git -C $RepoRoot rev-parse --short HEAD 2>$null) } catch { $rev = $null }
}
$label = if ($rev) { "dev-$rev" } else { "dev" }
if ($Version) {
    if ($Version -notmatch '^v?\d+(\.\d+)*(-\w+)?$') {
        Write-Error "-Version must look like v1.22.0 or 1.22.0-beta1 (got '$Version')"; exit 1
    }
    $label = $Version
}
foreach ($toc in $deployedTocs) {
    if (Test-Path $toc) {
        $text = (Get-Content $toc -Raw).Replace('@project-version@', $label)
        # Every deployed copy is a dev build: the What's new window writes
        # nothing from one (WhatsNew.lua).
        $text = $text -replace '(## Version: [^\r\n]*)(\r?\n)', '$1$2## X-Dev: 1$2'
        $text | Set-Content $toc -NoNewline
    }
}
Write-Host "  version -> $label (deployed copies only)" -ForegroundColor DarkGray

Write-Host "Done -> $dest" -ForegroundColor Green
Write-Host ""
Write-Host "In-game:" -ForegroundColor Yellow
Write-Host "  /console scriptErrors 1   (errors are OFF by default on this client)"
Write-Host "  /reload"
Write-Host "  /alts                     open the sheet"
Write-Host ""
Write-Host "Back to the published version: pwsh Tools/restore-release.ps1" -ForegroundColor DarkGray
