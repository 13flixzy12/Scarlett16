#requires -Version 5.1

<#
.SYNOPSIS
Makes a Scarlett16 release or test release by the rules in docs\releasing.md: checks the number against the
changelog, sets the version, builds and checks both zips, tags the commit and (with -Publish) publishes it.
.DESCRIPTION
A test release (0.X.Y-test.N) is built from the current commit with the number written into the package only;
nothing is committed, and it is published as a GitHub pre-release, which the app's Update never offers.
A release (0.X.Y) turns the changelog's "## Unreleased" heading into "## 0.X.Y - <date>", sets
$script:AppVersion in distro\Scarlett16\bin\scarlett16.ps1, commits both as "Version 0.X.Y", then builds from that
commit. Its README Performance table needs a row for it, or -Unmeasured.
Without -Publish everything stays on this PC: a local commit (a release), a local tag, the zips in
target\package and the release notes beside them. Running it again with -Publish reuses them (checked
against the tag's commit, also when commits came after it) and only pushes and publishes.
Tracked files changed in the working tree (a local options.ini) are stashed while the package is built, so
the zip has the committed defaults, and put back afterwards.
.PARAMETER Version
0.X.Y for a release, 0.X.Y-test.N for a test release.
.PARAMETER Summary
What the release brings, for its commit message: "Version 0.X.Y: <Summary>". A release only.
.PARAMETER NotesFile
Release notes to publish instead of the ones made from the changelog's Unreleased section.
.PARAMETER Unmeasured
Allows a release without its row in the README Performance table; its notes should say it was not measured.
.PARAMETER Publish
Pushes main and the tag and creates the GitHub release with both zips and their SHA-256 files.
.PARAMETER DryRun
Runs the checks and writes the notes; commits, builds and tags nothing.
.EXAMPLE
.\scripts\release.ps1 -Version 0.3.0-test.1
.EXAMPLE
.\scripts\release.ps1 -Version 0.3.0 -Summary 'faster texture streaming, version on F9' -Publish
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$Summary,
    [string]$NotesFile,
    [switch]$Unmeasured,
    [switch]$Publish,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$repo = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
$utf8 = New-Object Text.UTF8Encoding($false)
$repoName = '13flixzy12/Scarlett16'
# MFG is left out: its unlocker ships no licence that allows passing it on.
$releaseRuntimes = @('D3D12', 'DLSS', 'Streamline', 'FSR', 'XeSS', 'SDL3')

# Windows PowerShell can turn a native program's stderr (git's progress) into errors: the exit code decides.
# Its output is read as UTF-8 whatever the console's code page (options.ini has Polish text).
function Invoke-Git {
    $ErrorActionPreference = 'Continue'
    $enc = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
        $out = & git -C $repo @args
    } finally { [Console]::OutputEncoding = $enc }
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed ($LASTEXITCODE)" }
    $out
}

# A version's place in the order, as the app's Get-VersionKey: 0.3.0-test.1 < 0.3.0-test.2 < 0.3.0.
function Get-Key([string]$V) {
    if ($V -notmatch '^v?(\d+)\.(\d+)\.(\d+)(?:-test\.(\d+))?$') { return $null }
    [pscustomobject]@{
        Core = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
        Test = $(if ($Matches[4]) { [int]$Matches[4] } else { [int]::MaxValue })
        Text = ($V -replace '^v', '')
    }
}
function Compare-Key($A, $B) {
    if ($A.Core -ne $B.Core) { return $A.Core.CompareTo($B.Core) }
    $A.Test.CompareTo($B.Test)
}

# --- the number ---------------------------------------------------------------
$key = Get-Key $Version
if (-not $key) { throw "Version $Version is not 0.X.Y or 0.X.Y-test.N (docs\releasing.md)" }
$test = $key.Test -ne [int]::MaxValue
$tag = "v$Version"
if ($Summary -and $test) { throw '-Summary is for a release: a test release makes no commit.' }

$branch = (Invoke-Git rev-parse --abbrev-ref HEAD).Trim()
if ($branch -ne 'main') { throw "Releases are made from main, not $branch." }
if (Invoke-Git diff --cached --name-only) { throw 'Something is staged: commit it or unstage it first.' }

# The releases are the tags on GitHub (origin): a local tag that was never pushed does not count.
$remoteTags = @(Invoke-Git ls-remote --tags origin | ForEach-Object { ($_ -split '\s+')[1] -replace '^refs/tags/', '' } | Where-Object { $_ -notmatch '\^\{\}$' })
$tags = @($remoteTags | ForEach-Object { Get-Key $_ } | Where-Object { $_ })
$finals = @($tags | Where-Object { $_.Test -eq [int]::MaxValue } | Sort-Object Core)
$last = if ($finals.Count) { $finals[-1] } else { $null }
$head = (Invoke-Git rev-parse HEAD).Trim()
$existing = @(Invoke-Git tag --list $tag)
$resume = $false
if ($existing.Count) {
    $at = (Invoke-Git rev-list -n 1 $tag).Trim()
    if (-not $Publish) { throw "Tag $tag already exists (on $($at.Substring(0, 8)))." }
    # Published as built: the zips are checked against the tag's commit, even when commits came after it.
    $head = $at
    $resume = $true
} else {
    $newest = @($tags | Sort-Object Core, Test)
    if ($newest.Count -and (Compare-Key $key $newest[-1]) -le 0) { throw "$Version is not newer than $($newest[-1].Text)." }
    if ($remoteTags -contains $tag) { throw "Tag $tag already exists on GitHub." }
}

# --- the changelog --------------------------------------------------------------
$changelogPath = Join-Path $repo 'CHANGELOG.md'
$changelog = [IO.File]::ReadAllText($changelogPath)
$section = $null
if (-not $resume -or $test) {
    $m = [regex]::Match($changelog, '(?ms)^## Unreleased[ \t]*\r?\n(.*?)(?=^## |\z)')
    if (-not $m.Success -or -not $m.Groups[1].Value.Trim()) { throw 'CHANGELOG.md has no "## Unreleased" section with entries.' }
    $section = $m.Groups[1].Value.Trim()
} else {
    # A release resumed: its section already carries its number.
    $m = [regex]::Match($changelog, "(?ms)^## $([regex]::Escape($Version)) .*?\r?\n(.*?)(?=^## |\z)")
    if (-not $m.Success) { throw "CHANGELOG.md has no section for $Version." }
    $section = $m.Groups[1].Value.Trim()
}
# The number follows what changed: anything but changes and fixes (a new feature or setting), and any FULL cache
# change, takes a new 0.X; changes and fixes alone may stay in the 0.X (docs\releasing.md).
$kinds = @([regex]::Matches($section, '(?m)^### (\w+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
$needsMinor = ($kinds | Where-Object { $_ -notin 'Fixed', 'Changed' }) -or ($section -match 'Cache: FULL')
if ($last -and -not $resume) {
    $sameMinor = $key.Core.Major -eq $last.Core.Major -and $key.Core.Minor -eq $last.Core.Minor
    if ($needsMinor -and $sameMinor) {
        $why = if ($section -match 'Cache: FULL') { 'a Cache: FULL change' } else { "sections $($kinds -join ', ')" }
        throw "The changes since $($last.Text) have ${why}: the number is $($key.Core.Major).$($key.Core.Minor + 1).0, not $($key.Core) (docs\releasing.md)."
    }
    if (-not $needsMinor -and -not $sameMinor) { Write-Warning "Only changes and fixes since $($last.Text): $($last.Core.Major).$($last.Core.Minor).$($last.Core.Build + 1) would do." }
}
if (-not $test -and -not $Unmeasured) {
    $readme = [IO.File]::ReadAllText((Join-Path $repo 'README.md'))
    if ($readme -notmatch "(?m)^\| $([regex]::Escape($Version)) \|") {
        throw "README.md's Performance table has no row for ${Version}: measure it first (docs\releasing.md) or pass -Unmeasured."
    }
}

# --- the notes ------------------------------------------------------------------
$packageDir = Join-Path $repo 'target\package'
New-Item -ItemType Directory -Force $packageDir | Out-Null
$notes = Join-Path $packageDir "release-notes-$Version.md"
if ($NotesFile) {
    Copy-Item -LiteralPath (Resolve-Path -LiteralPath $NotesFile).Path -Destination $notes -Force
} elseif (-not ($resume -and (Test-Path -LiteralPath $notes))) {
    $lines = New-Object Collections.Generic.List[string]
    if ($test) {
        $lines.Add("**Test release.** Update in the app does not offer it: download $([char]0x60)Scarlett16-win64.zip$([char]0x60) below by hand. When the release $($key.Core) is out, Update offers it.")
        $lines.Add('')
        $lines.Add("**Wydanie testowe.** Aktualizacja w aplikacji go nie proponuje: pobierz $([char]0x60)Scarlett16-win64.zip$([char]0x60) poniżej ręcznie. Gdy wyjdzie wydanie $($key.Core), Aktualizacja je zaproponuje.")
        $lines.Add('')
    }
    $lines.Add($section)
    $lines.Add('')
    $lines.Add('**Install:** `Scarlett16-win64.zip`. **Update by hand:** `Scarlett16-update-win64.zip` (only the program). Each has its SHA-256 beside it.')
    [IO.File]::WriteAllText($notes, (($lines -join "`n") + "`n"), $utf8)
}
Write-Host "Version $Version ($(if ($test) { 'test release' } else { 'release' })), after $(if ($last) { $last.Text } else { 'none' }). Notes: $notes"
if ($DryRun) { Write-Host 'Dry run: nothing committed, built or tagged.'; return }

# --- version, build, check --------------------------------------------------------
$zip = Join-Path $packageDir 'Scarlett16-win64.zip'
$updateZip = Join-Path $packageDir 'Scarlett16-update-win64.zip'
if (-not $resume) {
    if (-not $test) {
        $appScript = Join-Path $repo 'distro\Scarlett16\bin\scarlett16.ps1'
        $text = [IO.File]::ReadAllText($appScript)
        $set = [regex]::Replace($text, "(?m)^\`$script:AppVersion = '[^']+'", "`$`$script:AppVersion = '$Version'")
        if ($set -eq $text) { throw "No `$script:AppVersion line to set in $appScript" }
        [IO.File]::WriteAllText($appScript, $set, (New-Object Text.UTF8Encoding($true)))
        $dated = [regex]::Replace($changelog, '(?m)^## Unreleased[ \t]*$', "## $Version $([char]0x2014) $(Get-Date -Format 'yyyy-MM-dd')")
        [IO.File]::WriteAllText($changelogPath, $dated, $utf8)
        Invoke-Git add -- 'distro/Scarlett16/bin/scarlett16.ps1' 'CHANGELOG.md' | Out-Null
        $subject = if ($Summary) { "Version ${Version}: $Summary" } else { "Version $Version" }
        Invoke-Git commit --quiet -m $subject -m 'Cache: NONE.' | Out-Null
        $head = (Invoke-Git rev-parse HEAD).Trim()
        Write-Host "Committed $($head.Substring(0, 8)) $subject"
    }

    # The package is built from the committed files: local changes wait in a stash.
    $local = @(Invoke-Git status --porcelain --untracked-files=no)
    $stashed = $false
    if ($local.Count) {
        Invoke-Git stash push --quiet -m "release.ps1 $Version`: local changes" | Out-Null
        $stashed = $true
        Write-Host "Stashed while building: $(($local | ForEach-Object { $_.Substring(3) }) -join ', ')"
    }
    try {
        & (Join-Path $PSScriptRoot 'build-package.ps1') -Zip -Runtimes $releaseRuntimes -Version $Version
    } finally {
        if ($stashed) { Invoke-Git stash pop --quiet | Out-Null; Write-Host 'Local changes put back.' }
    }
}

# Both zips: the program at this commit and this number, nothing of this PC's.
Add-Type -AssemblyName System.IO.Compression.FileSystem
# Windows PowerShell's Compress-Archive stores names with backslashes: compared with forward ones.
function Read-Entry($Archive, [string]$Name) {
    $e = @($Archive.Entries | Where-Object { ($_.FullName -replace '\\', '/') -eq $Name })[0]
    if (-not $e) { return $null }
    $r = New-Object IO.StreamReader($e.Open())
    try { $r.ReadToEnd() } finally { $r.Dispose() }
}
$defaults = (Invoke-Git show "${head}:distro/Scarlett16/options.ini") -join "`n"
foreach ($path in @($zip, $updateZip)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing $path" }
    $want = (((Get-Content -LiteralPath "$path.sha256" -TotalCount 1) -split '\s+')[0]).ToUpperInvariant()
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash -ne $want) { throw "$path does not match its .sha256" }
    $a = [IO.Compression.ZipFile]::OpenRead($path)
    try {
        $names = @($a.Entries | ForEach-Object { $_.FullName -replace '\\', '/' })
        foreach ($need in 'Scarlett16/scarlett16.cmd', 'Scarlett16/bin/scarlett16.ps1', 'Scarlett16/engine/larp.exe', 'Scarlett16/defaults/options.ini', 'Scarlett16/BUILD.txt', 'Scarlett16/NOTICE.txt') {
            if ($names -notcontains $need) { throw "$path lacks $need" }
        }
        $private = @($names | Where-Object { $_ -match '^Scarlett16/(cache|data|logs)/|^Scarlett16/(game-dir\.txt|options\.ini)$|^Scarlett16/engine/mfg/' })
        if ($private.Count) { throw "$path holds $($private[0])" }
        if ((Read-Entry $a 'Scarlett16/bin/scarlett16.ps1') -notmatch "(?m)^\`$script:AppVersion = '$([regex]::Escape($Version))'") { throw "$path's app is not $Version" }
        $build = Read-Entry $a 'Scarlett16/BUILD.txt'
        if ($build -notmatch "(?m)^Version: $([regex]::Escape($Version))\s*$") { throw "$path's BUILD.txt is not $Version" }
        if ($build -notmatch "commit $($head.Substring(0, 12))" -or $build -match '-dirty') { throw "$path was not built from a clean $($head.Substring(0, 12))" }
        if (((Read-Entry $a 'Scarlett16/defaults/options.ini') -replace "`r", '').Trim() -ne ($defaults -replace "`r", '').Trim()) { throw "$path's defaults\options.ini is not the committed one" }
        if ($path -eq $updateZip -and ($names | Where-Object { $_ -match '^Scarlett16/engine/(D3D12|dlss|fsr|xess|streamline)/' })) { throw "$path carries runtimes" }
    } finally { $a.Dispose() }
}
Write-Host 'Zips checked: version, commit, defaults, nothing private.'

if (-not $resume) {
    Invoke-Git tag $tag $head | Out-Null
    Write-Host "Tagged $tag on $($head.Substring(0, 8)) (local)."
}
if (-not $Publish) {
    Write-Host "Nothing published. To publish: .\scripts\release.ps1 -Version $Version -Publish"
    return
}

# --- publish ------------------------------------------------------------------------
Invoke-Git push origin main $tag
$assets = @($zip, "$zip.sha256", $updateZip, "$updateZip.sha256")
$ghArgs = @('release', 'create', $tag) + $assets + @('-R', $repoName, '--title', "Scarlett16 $Version", '--notes-file', $notes, '--verify-tag')
$ghArgs += $(if ($test) { '--prerelease' } else { '--latest' })
& gh @ghArgs
if ($LASTEXITCODE -ne 0) { throw "gh release create failed ($LASTEXITCODE)" }
Write-Host "Published $tag$(if ($test) { ' as a pre-release' })."
