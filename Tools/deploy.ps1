<#
    deploy.ps1 - Copy GlassActionBars (and optionally GABProbe) into the Forever AddOns folder.

    The repo keeps "## Version: @project-version@" for the packager; the deployed
    copy gets "dev". The repo copy is never modified.

    The glass material is the embedded LibGlass-1.0. The packager fetches it
    into Libs\LibGlass-1.0 (.pkgmeta externals); for a dev copy this script
    hands that job to the LibGlass checkout's own deploy.ps1, which checks the
    checkout, copies only the shipped files and prints its commit. (GlassChat's
    deploy, trimmed.)

    Which checkout (#137): LibGlass at its .pkgmeta pin, what the release ships.
    The shared Use-LibAt.ps1 -Pin -KeepSet makes a clean cached copy at the pin
    and prints its commit; with -PassThru it sets nothing in the session. A set
    $env:LIBGLASS wins, so Use-LibAt.ps1 -Lib LibGlass -PR <n> -Deploy deploys
    that pull request. If the pin can't be resolved, nothing is deployed.
    -SiblingLibs skips the pin, to try local library work: $env:LIBGLASS, else
    ..\LibGlass, on whatever branch it is.

    GABProbe goes through the ForeverProbe checkout's own deploy.ps1 -Module
    ($env:FOREVERPROBE, else ..\ForeverProbe; #131): it checks and lints the
    module, deploys the host first, stamps the copied TOC with ## X-FP-Commit
    and removes files the module no longer lists. A refusal copies nothing.

    Usage:
        pwsh Tools/deploy.ps1               # GlassActionBars
        pwsh Tools/deploy.ps1 -SiblingLibs  # ...with ..\LibGlass as it is
        pwsh Tools/deploy.ps1 -Probe        # ...and GABProbe
        pwsh Tools/deploy.ps1 -ProbeOnly    # just GABProbe
        pwsh Tools/deploy.ps1 -AddOnsPath "D:\...\_forever_\Interface\AddOns"
#>

param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns",
    [switch]$Probe,
    [switch]$ProbeOnly,
    [switch]$SiblingLibs
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path $AddOnsPath)) { Write-Error "AddOns path not found: $AddOnsPath"; exit 1 }
# One canonical form (absolute, backslashes): the stale-file sweep compares
# paths as strings, and a relative one would delete the files just copied.
$AddOnsPath = (Resolve-Path -LiteralPath $AddOnsPath).ProviderPath

. (Join-Path $PSScriptRoot "LibGlassPin.ps1")

# LibGlass at its pin, or the deploy stops here: never a silent sibling.
function Get-LibGlass {
    if ($SiblingLibs) {
        if ($env:LIBGLASS) { return $env:LIBGLASS }
        return Join-Path (Split-Path -Parent $RepoRoot) "LibGlass"
    }
    $useLibAt = "C:\Projects\WoW\References\Tools\Use-LibAt.ps1"
    Write-Host "LibGlass at its .pkgmeta pin (-SiblingLibs for ..\LibGlass):" -ForegroundColor Cyan
    $libs = $null
    try {
        $global:LASTEXITCODE = 0
        $libs = & $useLibAt -Repo $RepoRoot -Pin -KeepSet -PassThru |
            Where-Object { $_ -is [Collections.IDictionary] } | Select-Object -Last 1
        if ($LASTEXITCODE -ne 0) { $libs = $null }
    } catch {
        Write-Host $_.Exception.Message -ForegroundColor Red
    }
    if (-not ($libs -and $libs["LIBGLASS"])) {
        Write-Error "LibGlass's pin could not be resolved by $useLibAt; nothing was deployed (-SiblingLibs deploys ..\LibGlass)"
        exit 1
    }
    return $libs["LIBGLASS"]
}

function Deploy-Addon {
    $LibGlass = Get-LibGlass
    $dest = Join-Path $AddOnsPath "GlassActionBars"
    if (-not (Test-Path -LiteralPath (Join-Path $LibGlass "Tools\deploy.ps1"))) {
        Write-Error "LibGlass checkout not found at $LibGlass (clone github.com/Spotnick2/LibGlass there, or set `$env:LIBGLASS)"
        exit 1
    }
    Write-LibGlassPinStatus $RepoRoot $LibGlass "this deploy tests a library the release won't ship"
    # The library first: its deploy checks the checkout and may refuse, and a
    # refusal must leave the deployed addon as it was.
    & pwsh -NoProfile -File (Join-Path $LibGlass "Tools\deploy.ps1") -Addon GlassActionBars -AddOnsPath $AddOnsPath
    if ($LASTEXITCODE -ne 0) { Write-Error "LibGlass deploy refused; GlassActionBars was not touched"; exit 1 }
    Write-Host "Deploying GlassActionBars -> $dest" -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    # The TOC is the list of what ships (subfolders included, e.g. Core\).
    $lua = @(Get-Content -LiteralPath (Join-Path $RepoRoot "GlassActionBars.toc") | ForEach-Object { $_.Trim() } |
        Where-Object { $_ -notmatch "^#" -and $_ -match "[.]lua$" })
    # Our own textures ship too (Media\*.tga).
    $media = @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot "Media") -Filter *.tga -File -ErrorAction SilentlyContinue |
        ForEach-Object { "Media\" + $_.Name })
    # Bindings.xml: the client reads it from the addon folder (the Utility
    # bar's key bindings); the TOC doesn't list it.
    $files = @("GlassActionBars.toc", "LICENSE", "Bindings.xml") + $lua + $media
    foreach ($f in $files) {
        $src = Join-Path $RepoRoot $f
        $to = Join-Path $dest $f
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
        if ($f -like "*.toc") {
            (Get-Content -LiteralPath $src -Raw) -replace '## Version: @project-version@', '## Version: dev' |
                Set-Content -LiteralPath $to -NoNewline
        } else {
            Copy-Item -LiteralPath $src -Destination $to -Force
        }
        Write-Host "  $f"
    }
    # A Lua file removed from the repo must not linger where the client finds it.
    $keep = $files | ForEach-Object { $_.Replace("/", "\") }
    Get-ChildItem -LiteralPath $dest -File -Recurse | Where-Object { $_.FullName -notlike (Join-Path $dest "Libs\*") } |
        ForEach-Object {
            $rel = $_.FullName.Substring($dest.Length + 1)
            if ($keep -notcontains $rel) {
                Write-Host "  removing stale $rel" -ForegroundColor DarkYellow
                Remove-Item -LiteralPath $_.FullName -Force
            }
        }
}

$ForeverProbe = if ($env:FOREVERPROBE) { $env:FOREVERPROBE } else { Join-Path (Split-Path -Parent $RepoRoot) "ForeverProbe" }

# GABProbe is a ForeverProbe module (ForeverProbe docs/GUIDE.md, section 6).
function Deploy-Probe {
    $hostDeploy = Join-Path $ForeverProbe "Tools\deploy.ps1"
    if (-not (Test-Path -LiteralPath $hostDeploy)) {
        Write-Error "ForeverProbe checkout not found at $ForeverProbe (or set `$env:FOREVERPROBE)"; exit 1
    }
    # A checkout from before ForeverProbe#47 has no -Module: it would deploy
    # only the host and exit 0 (GlassPanel's deploy has the same guard).
    if (-not (Get-Command -Name $hostDeploy).Parameters.ContainsKey("Module")) {
        Write-Error "ForeverProbe at $ForeverProbe has no deploy.ps1 -Module (ForeverProbe#47): update that checkout"; exit 1
    }
    & pwsh -NoProfile -File $hostDeploy -AddOnsPath $AddOnsPath -Module (Join-Path $RepoRoot "Tools\GABProbe")
    if ($LASTEXITCODE -ne 0) { Write-Error "probe deploy refused (GABProbe)"; exit 1 }
}

if (-not $ProbeOnly) { Deploy-Addon }
if ($Probe -or $ProbeOnly) { Deploy-Probe }

Write-Host ""
# A /reload picks up new files, new textures and TOC changes
# (References\Docs\PORTING-TBC-TO-FOREVER.md §5, re-measured 2026-11-16, #94).
Write-Host "Then /reload in game." -ForegroundColor Yellow
Write-Host "In game:  /console scriptErrors 1   then   /gab help   (probe: /fp gab, /fp steps gab campfire)" -ForegroundColor Green
