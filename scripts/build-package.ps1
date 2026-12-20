#requires -Version 5.1

<#
.SYNOPSIS
Builds engine\larp.exe and puts the player package together: distro\Scarlett16, the compiled
shader replacements, the licences and the runtimes from their publishers.
.PARAMETER OutDir
Where the package goes. Defaults to target\package\Scarlett16. Its engine\ folder is rebuilt;
cache\, data\, logs\, game-dir.txt and options.ini already there are kept.
.PARAMETER Dev
Builds the debug profile (minutes instead of the release build's fat LTO), for trying a change.
.PARAMETER SkipRuntimes
Leaves out D3D12, DLSS, FSR, XeSS, Streamline, MFG and SDL3 (scripts\get-runtimes.ps1).
.PARAMETER Runtimes
Which runtimes to download (get-runtimes.ps1 -Components); all of its defaults when omitted. A release
leaves out MFG: the unlocker ships no licence that allows passing it on.
.PARAMETER Zip
Also writes target\package\Scarlett16-win64.zip and its SHA-256.
.PARAMETER Version
The version the package says it is: the app's $script:AppVersion and the engine's (F9 panel, log). Defaults to
the app's own; a test release passes its 0.X.Y-test.N here (scripts\release.ps1, docs\releasing.md).
.EXAMPLE
.\scripts\build-package.ps1 -Dev
.EXAMPLE
.\scripts\build-package.ps1 -Zip
#>
[CmdletBinding()]
param(
    [string]$OutDir,
    [switch]$Dev,
    [switch]$SkipRuntimes,
    [string[]]$Runtimes,
    [switch]$Zip,
    [string]$Version
)
$ErrorActionPreference = 'Stop'
$repo = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
if (-not $OutDir) { $OutDir = Join-Path $repo 'target\package\Scarlett16' }
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)

# A package whose game is running cannot have its engine replaced: stop before anything is built or removed,
# so a half-cleaned engine folder is never left behind.
$running = Join-Path $OutDir 'engine\larp.exe'
if (Test-Path -LiteralPath $running) {
    try { [IO.File]::Open($running, 'Open', 'ReadWrite', 'None').Dispose() }
    catch { throw "The package's engine is in use ($running): close the game, then build again." }
}

# --- version ------------------------------------------------------------------
$appScript = Join-Path $repo 'distro\Scarlett16\bin\scarlett16.ps1'
$versionLine = "^\`$script:AppVersion = '([^']+)'"
$appVersion = ([regex]::Match([IO.File]::ReadAllText($appScript), $versionLine, 'Multiline')).Groups[1].Value
if (-not $appVersion) { throw "No `$script:AppVersion line in $appScript" }
if (-not $Version) { $Version = $appVersion }
if ($Version -notmatch '^\d+\.\d+\.\d+(-test\.\d+)?$') { throw "Version $Version is not 0.X.Y or 0.X.Y-test.N (docs\releasing.md)" }

# --- engine -------------------------------------------------------------------
$commit = (& git -C $repo rev-parse --short=12 HEAD).Trim()
$dirty = (& git -C $repo status --porcelain --untracked-files=no)
$buildId = "$commit-$(Get-Date -Format 'yyyyMMddHHmmss')" + $(if ($dirty) { '-dirty' } else { '' })
# A release build targets x86-64-v3 (AVX2), as the published builds do; the explicit --target keeps
# those flags in their own target folder, apart from plain `cargo build` outputs.
$triple = 'x86_64-pc-windows-msvc'
$profileArgs = if ($Dev) { @() } else { @('--release', '--target', $triple) }
$env:SCARLETT16_BUILD_ID = $buildId
$env:SCARLETT16_VERSION = $Version
$oldFlags = $env:RUSTFLAGS
$oldEncoded = $env:CARGO_ENCODED_RUSTFLAGS
$oldCFlags = ${env:CFLAGS_x86_64_pc_windows_msvc}
# A published build carries no path of the PC that built it (its user name, its folders): the source tree and
# Cargo's home become short names in panic locations, the C sources' __FILE__ strings lose the tree's prefix,
# and the exe names its PDB by file name only. Checked on the built exe below.
$cargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
if (-not $Dev) {
    # Encoded flags (0x1F between them) keep a path with spaces in one piece.
    $env:CARGO_ENCODED_RUSTFLAGS = @('-C', 'target-cpu=x86-64-v3', "--remap-path-prefix=$repo=scarlett16",
        "--remap-path-prefix=$cargoHome=cargo", '-C', 'link-arg=/PDBALTPATH:%_PDB%') -join [char]0x1F
    Remove-Item Env:RUSTFLAGS -ErrorAction SilentlyContinue
    # The cc crate splits CFLAGS at spaces, so a tree path with one cannot be passed (the check below then fails).
    if ($repo -notmatch '\s') { ${env:CFLAGS_x86_64_pc_windows_msvc} = "/d1trimfile:$repo\" }
}
try {
    Push-Location -LiteralPath $repo
    # Windows PowerShell turns a native program's redirected stderr (cargo's progress) into errors.
    $ErrorActionPreference = 'Continue'
    & cargo build --locked -p larp --bin larp @profileArgs
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -ne 0) { throw "cargo build failed ($LASTEXITCODE)" }
} finally {
    Pop-Location
    Remove-Item Env:SCARLETT16_BUILD_ID -ErrorAction SilentlyContinue
    Remove-Item Env:SCARLETT16_VERSION -ErrorAction SilentlyContinue
    $env:RUSTFLAGS = $oldFlags
    $env:CARGO_ENCODED_RUSTFLAGS = $oldEncoded
    ${env:CFLAGS_x86_64_pc_windows_msvc} = $oldCFlags
}
$exe = if ($Dev) { Join-Path $repo 'target\debug\larp.exe' } else { Join-Path $repo "target\$triple\release\larp.exe" }
$marker = "SCARLETT16-BUILD-ID:$buildId;"
if (-not ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($exe)).Contains($marker))) {
    throw "$exe does not carry ${marker} (a stale build was found)"
}
if (-not $Dev) {
    $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($exe))
    foreach ($path in @($repo, $cargoHome, $env:USERPROFILE)) {
        if ($text.IndexOf($path, [StringComparison]::OrdinalIgnoreCase) -ge 0) { throw "$exe holds the build PC's path $path" }
    }
}
$shaders = Join-Path $repo 'target\shader-replace'
if (-not (Test-Path -LiteralPath $shaders)) { throw "No compiled shader replacements in $shaders (apps\larp\build.rs makes them)" }

# --- package ------------------------------------------------------------------
New-Item -ItemType Directory -Force $OutDir | Out-Null
$keep = @('cache', 'data', 'logs', 'game-dir.txt', 'options.ini')
$distro = Join-Path $repo 'distro\Scarlett16'
# What a run of the package from the repository's own folder leaves there is never copied.
foreach ($item in Get-ChildItem -LiteralPath $distro -Force | Where-Object { $_.Name -notin @('cache', 'logs', 'engine') }) {
    $target = Join-Path $OutDir $item.Name
    if ((Test-Path -LiteralPath $target) -and $keep -contains $item.Name) {
        if ($item.PSIsContainer) {
            # data\: add the presets that are missing, never overwrite the player's settings or saves.
            foreach ($file in Get-ChildItem -LiteralPath $item.FullName -Recurse -File) {
                $dest = Join-Path $target $file.FullName.Substring($item.FullName.Length + 1)
                if (-not (Test-Path -LiteralPath $dest)) {
                    New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null
                    Copy-Item -LiteralPath $file.FullName -Destination $dest
                }
            }
        }
        continue
    }
    Copy-Item -LiteralPath $item.FullName -Destination $OutDir -Recurse -Force
}
# defaults\: options.ini and the F10 presets as shipped. The app copies from it what the player does not have
# yet (Install-Defaults), so neither the zip nor an update overwrites the player's own.
$defaults = Join-Path $OutDir 'defaults'
Remove-Item -LiteralPath $defaults -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $defaults | Out-Null
Copy-Item -LiteralPath (Join-Path $distro 'options.ini') -Destination $defaults
Copy-Item -LiteralPath (Join-Path $distro 'data') -Destination $defaults -Recurse
Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination (Join-Path $OutDir 'LICENSE.txt') -Force
# A version other than the app's own (a test release) is written into the package's copy of the app only.
if ($Version -ne $appVersion) {
    $packaged = Join-Path $OutDir 'bin\scarlett16.ps1'
    $text = [IO.File]::ReadAllText($packaged)
    $text = [regex]::Replace($text, $versionLine, "`$`$script:AppVersion = '$Version'", 'Multiline')
    [IO.File]::WriteAllText($packaged, $text, (New-Object Text.UTF8Encoding($true)))
}
Copy-Item -LiteralPath (Join-Path $repo 'NOTICE') -Destination (Join-Path $OutDir 'NOTICE.txt') -Force
# The app (launcher\): Scarlett16.exe in the package, and the same program as Scarlett16-Setup.exe beside
# the zip, where it installs the release of its own version. Its crate version must be the release's.
$appDir = Join-Path $repo 'launcher'
$appToml = [IO.File]::ReadAllText((Join-Path $appDir 'src-tauri\Cargo.toml'))
if (-not $Dev -and $appToml -notmatch "(?m)^version = `"$([regex]::Escape($Version))`"") { throw "launcher\src-tauri\Cargo.toml must say version = `"$Version`"" }
Push-Location -LiteralPath $appDir
try {
    $ErrorActionPreference = 'Continue'
    if (-not (Test-Path -LiteralPath 'node_modules')) { & npm ci --no-audit --no-fund }
    # No path of this PC in the app either: the same short names as the engine's.
    $env:CARGO_ENCODED_RUSTFLAGS = @("--remap-path-prefix=$repo=scarlett16", "--remap-path-prefix=$cargoHome=cargo", '-C', 'link-arg=/PDBALTPATH:%_PDB%') -join [char]0x1F
    & npx tauri build --no-bundle
    $env:CARGO_ENCODED_RUSTFLAGS = $oldEncoded
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -ne 0) { throw "the app build failed ($LASTEXITCODE)" }
} finally {
    Pop-Location
}
$appExe = Join-Path $appDir 'src-tauri\target\release\scarlett16-app.exe'
$appText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($appExe))
foreach ($path in @($repo, $cargoHome, $env:USERPROFILE)) {
    if (-not $Dev -and $appText.IndexOf($path, [StringComparison]::OrdinalIgnoreCase) -ge 0) { throw "$appExe holds the build PC's path $path" }
}
Copy-Item -LiteralPath $appExe -Destination (Join-Path $OutDir 'Scarlett16.exe') -Force
Copy-Item -LiteralPath $appExe -Destination (Join-Path (Split-Path -Parent $OutDir) 'Scarlett16-Setup.exe') -Force

$engine = Join-Path $OutDir 'engine'
$runtimeDirs = @('D3D12', 'dlss', 'dlss-int8', 'fsr', 'xess', 'streamline', 'mfg')
if (Test-Path -LiteralPath $engine) {
    # Rebuilt each time; downloaded runtimes stay unless they are downloaded again.
    Get-ChildItem -LiteralPath $engine -Force | Where-Object { $runtimeDirs -notcontains $_.Name -and $_.Name -notin @('SDL3.dll', 'SDL3-LICENSE.txt', 'bindings.ini') } |
        Remove-Item -Recurse -Force
}
New-Item -ItemType Directory -Force $engine, (Join-Path $engine 'licenses') | Out-Null
Copy-Item -LiteralPath $exe -Destination (Join-Path $engine 'larp.exe')
Copy-Item -LiteralPath $shaders -Destination (Join-Path $engine 'shader-replace') -Recurse
$licences = @{
    'D3D12MA-LICENSE.txt'         = 'crates\larp-gpu\d3d12ma\LICENSE.txt'
    'D3D12MA-NOTICES.txt'         = 'crates\larp-gpu\d3d12ma\NOTICES.txt'
    'VI-Ultrawide-CREDITS.txt'    = 'crates\larp-ultrawide\CREDITS.txt'
    'libdeflate-LICENSE.txt'      = 'third-party\libdeflate-1.27\COPYING'
    'opus-LICENSE.txt'            = 'third-party\opus-1.5.2\COPYING'
}
foreach ($name in $licences.Keys) {
    $source = Join-Path $repo $licences[$name]
    if (Test-Path -LiteralPath $source) { Copy-Item -LiteralPath $source -Destination (Join-Path $engine "licenses\$name") -Force }
    else { Write-Warning "licence file missing: $($licences[$name])" }
}
if (-not $SkipRuntimes) {
    if ($Runtimes) { & (Join-Path $PSScriptRoot 'get-runtimes.ps1') -Destination $engine -Components $Runtimes }
    else { & (Join-Path $PSScriptRoot 'get-runtimes.ps1') -Destination $engine }
}
Set-Content -LiteralPath (Join-Path $OutDir 'BUILD.txt') -Encoding ASCII -Value @(
    "Scarlett16 $buildId",
    "Version: $Version",
    "Source: https://github.com/13flixzy12/Scarlett16 (commit $commit)",
    "engine\larp.exe SHA-256: $((Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $engine 'larp.exe')).Hash)"
)
Write-Host "Package: $OutDir ($Version, $buildId)"

if ($Zip) {
    $zipPath = Join-Path (Split-Path -Parent $OutDir) 'Scarlett16-win64.zip'
    Remove-Item -LiteralPath $zipPath -ErrorAction SilentlyContinue
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('scarlett16-package-' + [guid]::NewGuid())
    try {
        # The zip holds the program, never this machine's caches, saves, logs, game folder or options: what a
        # player sets is never in it, so extracting it over an older version (or the app's update) keeps theirs.
        # options.ini and the presets ride in defaults\, which the app copies from on its first start.
        $copy = Join-Path $stage 'Scarlett16'
        New-Item -ItemType Directory -Force $copy | Out-Null
        Get-ChildItem -LiteralPath $OutDir -Force | Where-Object { $_.Name -notin @('cache', 'logs', 'data', 'game-dir.txt', 'options.ini') } |
            Copy-Item -Destination $copy -Recurse
        # A runtime fetched on request (mfg\, no licence to pass it on) is not in the zip either.
        if ($Runtimes -and $Runtimes -notcontains 'MFG') { Remove-Item -LiteralPath (Join-Path $copy 'engine\mfg') -Recurse -Force -ErrorAction SilentlyContinue }
        Compress-Archive -Path $copy -DestinationPath $zipPath
        # The update zip: the same program without the third-party runtimes an installed copy already has, for a
        # player who updates by hand (copied over their folder). A version that changes a runtime says so in its
        # release; the full zip, and the app's Update, carry them all.
        foreach ($r in 'D3D12', 'dlss', 'dlss-int8', 'fsr', 'xess', 'streamline', 'mfg', 'SDL3.dll', 'sdl3-license.txt', 'SDL3-LICENSE.txt') {
            Remove-Item -LiteralPath (Join-Path $copy "engine\$r") -Recurse -Force -ErrorAction SilentlyContinue
        }
        $updateText = @'
Scarlett16 update / aktualizacja

EN
This zip updates an installed Scarlett16 (0.1.0 or newer). Open it, go into its Scarlett16 folder and copy everything
into your Scarlett16 folder (the one with scarlett16.cmd), replacing the files. It holds only the program: the app,
the engine and the shader replacements. Your shader cache (cache\), the game's settings and saves (data\), logs,
game-dir.txt and options.ini are not in it and stay as they are. The third-party runtimes (D3D12, DLSS, FSR, XeSS,
Streamline, SDL3) are not in it either: your folder already has them. For a new installation download
Scarlett16-win64.zip instead. From 0.2.0 on, Update in the app's menu does this for you.

PL
Ten zip aktualizuje zainstalowany Scarlett16 (0.1.0 lub nowszy). Otwórz go, wejdź do folderu Scarlett16 i skopiuj całą
zawartość do swojego folderu Scarlett16 (tego z scarlett16.cmd), zastępując pliki. Zawiera tylko program: aplikację,
silnik i zamienniki shaderów. Cache shaderów (cache\), ustawienia i zapisy gry (data\), logi, game-dir.txt
i options.ini nie są w nim i zostają bez zmian. Bibliotek zewnętrznych (D3D12, DLSS, FSR, XeSS, Streamline, SDL3) też
w nim nie ma: Twój folder już je ma. Do nowej instalacji pobierz Scarlett16-win64.zip. Od wersji 0.2.0 robi to za
Ciebie Aktualizacja w menu aplikacji.
'@
        [IO.File]::WriteAllText((Join-Path $copy 'UPDATE.txt'), ($updateText -replace "`r?`n", "`r`n"), (New-Object Text.UTF8Encoding($false)))
        $updatePath = Join-Path (Split-Path -Parent $zipPath) 'Scarlett16-update-win64.zip'
        Remove-Item -LiteralPath $updatePath -ErrorAction SilentlyContinue
        Compress-Archive -Path $copy -DestinationPath $updatePath
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $zipPath).Hash
    Set-Content -LiteralPath "$zipPath.sha256" -Encoding ASCII -Value "$hash  Scarlett16-win64.zip"
    Write-Host "Zip: $zipPath`nSHA-256: $hash"
    $uhash = (Get-FileHash -Algorithm SHA256 -LiteralPath $updatePath).Hash
    Set-Content -LiteralPath "$updatePath.sha256" -Encoding ASCII -Value "$uhash  Scarlett16-update-win64.zip"
    Write-Host "Update zip: $updatePath`nSHA-256: $uhash"
}
