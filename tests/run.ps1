<#
    run.ps1 - Run all AltStable unit tests.

    Lua tests are plain Lua 5.1 scripts that load addon files against
    tests/wow_stubs.lua, built on WowTestKit (#284) at the commit and client
    build tests/kit.pin names. This puts that commit in
    %LOCALAPPDATA%\WowTestKit\<sha> (tests/kit.ps1) and hands the Lua tests to
    the kit's runner, which syntax-checks the TOCs' files first. WoW uses Lua
    5.1, so the tests do too — not the newer Lua that may be first on PATH.

    Lua, plus test_*.py for the cutout converter. This runner was Lua-only
    because AltTracker's Python tests pulled in deferred tooling; these use the
    standard library only and skip themselves if the converter's own
    dependencies (numpy, Pillow) are absent.

    Usage:
        pwsh tests/run.ps1
        pwsh tests/run.ps1 -Lua "C:\path\to\lua5.1.exe"
        pwsh tests/run.ps1 -KitDev     # the ..\WowTestKit working copy, not the pin
#>

param(
    [string]$Lua = "C:\Program Files (x86)\Lua\5.1\lua.exe",
    [switch]$KitDev
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $Lua)) {
    Write-Error "Lua 5.1 interpreter not found at: $Lua  (pass -Lua <path>)"
    exit 1
}

# Run from the repo root so tests can `dofile('tests/wow_stubs.lua')` and
# `loadfile('Core.lua')` with paths relative to the project.
$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot
try {
    # The tests load the embedded libraries from checkouts: LibGlass-1.0 (#184)
    # from $env:LIBGLASS, else ..\LibGlass (tests/libglass.lua), and
    # LibShowcase-1.0 from $env:LIBSHOWCASE, else ..\LibShowcase
    # (tests/libshowcase.lua), and LibAccountSync-1.0 from
    # $env:LIBACCOUNTSYNC, else ..\LibAccountSync (tests/libaccountsync.lua), and
    # LibMailbox-1.0 from $env:LIBMAILBOX, else ..\LibMailbox (tests/libmailbox.lua), and
    # LibTaxiTime-1.0 from $env:LIBTAXITIME, else ..\LibTaxiTime (tests/libtaxitime.lua), and
    # LibForeverRecipes-1.0 from $env:LIBFOREVERRECIPES, else ..\LibForeverRecipes
    # (tests/libforeverrecipes.lua; its external is the Professions plugin's, #697).
    # They take them as they are; CI loads the
    # .pkgmeta pins. Running against something else is fine (a library change
    # before a pin bump) but must not pass for a check of what ships.
    # From a worktree kept elsewhere, the checkouts beside the main one (#477);
    # exported, so the Lua loaders find the same ones.
    . (Join-Path $RepoRoot "Tools\Checkouts.ps1")
    $pkgmeta = Get-Content ".pkgmeta"
    foreach ($lib in @(@{ Name = "LibGlass"; Major = "LibGlass-1.0"; Env = $env:LIBGLASS },
                       @{ Name = "LibShowcase"; Major = "LibShowcase-1.0"; Env = $env:LIBSHOWCASE },
                       @{ Name = "LibAccountSync"; Major = "LibAccountSync-1.0"; Env = $env:LIBACCOUNTSYNC },
                       @{ Name = "LibMailbox"; Major = "LibMailbox-1.0"; Env = $env:LIBMAILBOX },
                       @{ Name = "LibTaxiTime"; Major = "LibTaxiTime-1.0"; Env = $env:LIBTAXITIME },
                       @{ Name = "LibForeverRecipes"; Major = "LibForeverRecipes-1.0"; Env = $env:LIBFOREVERRECIPES
                          Path = "Plugins/Professions/Libs/LibForeverRecipes-1.0" })) {
        $marker = "$($lib.Major).xml"
        $root = Get-CheckoutRoot -RepoRoot $RepoRoot -Name $lib.Name -EnvValue $lib.Env -Marker $marker
        if (-not $lib.Env -and (Test-Path -LiteralPath (Join-Path $root $marker))) {
            Set-Item -Path ("env:" + $lib.Name.ToUpper()) -Value $root
        }
        # This library's own external block: its pin, not the first in the file.
        $pin = $null; $inBlock = $false
        $key = if ($lib.Path) { $lib.Path } else { "Libs/$($lib.Major)" }
        foreach ($line in $pkgmeta) {
            if ($line -match '^  (\S+):\s*$') { $inBlock = ($Matches[1] -eq $key); continue }
            if ($line -match '^\S') { $inBlock = $false }
            if ($inBlock -and $line -match '^\s+(commit|tag):\s*(\S+)\s*$') { $pin = $Matches[2]; break }
        }
        if (-not $pin -or -not (Test-Path -LiteralPath $root)) { continue }
        $want = git -C $root rev-parse --verify --quiet "$pin^{commit}" 2>$null
        $head = git -C $root rev-parse HEAD 2>$null
        $dirty = git -C $root status --porcelain 2>$null
        if (-not $want -or $want -ne $head -or $dirty) {
            Write-Host "WARNING: $($lib.Name) at $root is not the .pkgmeta pin ($pin)$(if ($dirty) { ', or has uncommitted changes' }); CI tests the pin" -ForegroundColor Yellow
        } else {
            Write-Host "$($lib.Name): $root at the pin ($pin)" -ForegroundColor DarkGray
        }
    }

    $failed = 0
    # The Lua tests: WowTestKit's runner, against the pinned kit (or -KitDev).
    . (Join-Path $PSScriptRoot "kit.ps1")
    $kit = Get-WowTestKit -RepoRoot $RepoRoot -KitDev:$KitDev
    $plugins = Get-ChildItem "Plugins" -Recurse -Filter "*.lua" | ForEach-Object {
        [IO.Path]::GetRelativePath($RepoRoot, $_.FullName)
    }
    & (Join-Path $kit "scripts\run.ps1") -RepoRoot $RepoRoot -Toc "AltStable.toc" -Extra $plugins -Lua $Lua
    if ($LASTEXITCODE -ne 0) { $failed++ }
    Write-Host ""
    # The manifest writer's enhanced-texture attachment rule
    # (PORTRAIT-CONTRACT.md section 3). Pure PowerShell on temp files: no
    # Python, no client.
    Write-Host "── Update-Cutouts.ps1 -SelfTest ──────────────" -ForegroundColor Cyan
    # An install path on a drive that does not exist: the script must not need
    # one to self-test (the Linux CI runner has no C:, and that broke it once).
    & pwsh -NoProfile -File (Join-Path $RepoRoot "Tools/RenderCutout/Update-Cutouts.ps1") -SelfTest -AddOnsPath "Q:\no-such-install\AddOns"
    if ($LASTEXITCODE -ne 0) { $failed++ }
    Write-Host ""

    # Same reasoning as the tests' own Pillow check: the Python suites cover an
    # optional local tool, so a machine without Python should skip them, not
    # fail the addon's tests. This runner was Lua-only until now and nobody
    # needed Python to run it.
    $py = Get-Command python -ErrorAction SilentlyContinue
    if (-not $py) {
        Write-Host "── test_*.py ── SKIPPED: python is not on PATH" -ForegroundColor DarkYellow
        Write-Host ""
    } else {
        Get-ChildItem (Join-Path $PSScriptRoot "test_*.py") | Sort-Object Name | ForEach-Object {
            Write-Host "── $($_.Name) ──────────────────────────────" -ForegroundColor Cyan
            & $py.Source $_.FullName
            if ($LASTEXITCODE -ne 0) { $failed++ }
            Write-Host ""
        }
    }

    if ($failed -gt 0) {
        Write-Host "$failed test file(s) FAILED" -ForegroundColor Red
        exit 1
    }
    Write-Host "All test files passed." -ForegroundColor Green
}
finally {
    Pop-Location
}
