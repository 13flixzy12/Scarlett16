# Scarlett16 – the player's terminal app: first setup, menu, settings, tools, and the game itself.
# Scarlett16 – aplikacja w terminalu: pierwsza konfiguracja, menu, ustawienia, narzędzia i sama gra.
#
#   scarlett16.cmd                 the menu (the first start opens the setup)
#   scarlett16.cmd -Play           straight into the game; -Intro plays the opening
#   (-Light, the light mode up to 0.1.0, is still taken and plays the normal way: on a card without
#   ray queries it left the sun's and the lamps' ray-traced light unmade, white specks where they shine)
#   configure.cmd                 the setup again
param([switch]$Setup, [switch]$Play, [switch]$Light, [switch]$Intro, [switch]$Spawned, [string]$UpdateFrom)
$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
$here = Split-Path -Parent $bin
$engine = Join-Path $here 'engine'
$exe = Join-Path $engine 'larp.exe'
$ini = Join-Path $here 'options.ini'
$gameFile = Join-Path $here 'game-dir.txt'
$minDriver = [version]'610.88'   # the driver this package was tested on
. (Join-Path $bin 'ui.ps1')

# --- options.ini ------------------------------------------------------------------------
$script:Defaults = [ordered]@{
    launcher_language = 'en'
    game_language     = 'en-US'
    frame_rate        = '60'
    stream_budget     = 'auto'
    pipeline_workers  = 'auto'
    console           = 'series-s'
    own_window        = 'yes'
    check_updates     = 'yes'
    ray_tracing       = 'auto'
}
# A LARP_... line is an engine variable for the game (Invoke-Game), set after the app's own: variables from the
# shell never reach the game, as Invoke-Game clears them.
function Read-Options {
    $opt = @{}
    $engineEnv = [ordered]@{}
    foreach ($k in $script:Defaults.Keys) { $opt[$k] = $script:Defaults[$k] }
    if (Test-Path -LiteralPath $ini) {
        foreach ($line in [IO.File]::ReadAllLines($ini)) {
            $t = ($line -replace '[;#].*$', '').Trim()
            if (-not $t) { continue }
            $k, $v = $t -split '=', 2 | ForEach-Object { $_.Trim() }
            if ($null -eq $v -or -not $k) { continue }
            if ($k -match '^LARP_[A-Za-z0-9_]+$') { $engineEnv[$k.ToUpperInvariant()] = $v; continue }
            $k = $k.ToLowerInvariant()
            if ($opt.ContainsKey($k)) { $opt[$k] = $v }
        }
    }
    $script:EngineEnv = $engineEnv
    $script:Opt = $opt
    $l = $opt['launcher_language'].ToLowerInvariant()
    if ($l -eq 'auto') { $l = if ((Get-Culture).TwoLetterISOLanguageName -eq 'pl') { 'pl' } else { 'en' } }
    $script:Lang = if ($l -eq 'pl') { 'pl' } else { 'en' }
}
# Changes one key in place, keeping the comments; a missing key is added at the end.
function Set-Option([string]$Key, [string]$Value) {
    $lines = New-Object Collections.Generic.List[string]
    if (Test-Path -LiteralPath $ini) { $lines.AddRange([IO.File]::ReadAllLines($ini)) }
    $done = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match ('^\s*' + [regex]::Escape($Key) + '\s*=')) { $lines[$i] = "$Key = $Value"; $done = $true; break }
    }
    if (-not $done) { $lines.Add("$Key = $Value") }
    [IO.File]::WriteAllText($ini, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    Read-Options
}
function T([string]$En, [string]$Pl) { if ($script:Lang -eq 'pl') { $Pl } else { $En } }

# --- machine and game -------------------------------------------------------------------
function Get-Hardware {
    if ($script:HwCache) { return $script:HwCache }
    $hw = [ordered]@{ Gpu = '?'; Nvidia = $false; VramGb = $null; Driver = $null; Cpu = '?'; Threads = [Environment]::ProcessorCount; RamGb = $null; CommitGb = $null }
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $hw.RamGb = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $hw.CommitGb = [math]::Round($os.TotalVirtualMemorySize / 1MB)
        $hw.Cpu = ((Get-CimInstance Win32_Processor | Select-Object -First 1).Name -replace '\s+', ' ').Trim()
        $gpu = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA|GeForce|Radeon|AMD|Arc' } | Select-Object -First 1
        if ($gpu) {
            $hw.Gpu = $gpu.Name.Trim()
            if ($gpu.Name -match 'NVIDIA|GeForce') {
                $hw.Nvidia = $true
                # 32.0.16.1088 -> 610.88
                $d = ($gpu.DriverVersion -replace '\.', '')
                if ($d.Length -ge 5) { $d = $d.Substring($d.Length - 5); $hw.Driver = [version]($d.Substring(0, 3) + '.' + $d.Substring(3)) }
            }
            # Win32_VideoController caps VRAM at 4 GB; the driver's registry key has the real size.
            $class = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
            foreach ($key in Get-ChildItem $class -ErrorAction SilentlyContinue) {
                $proc = Get-ItemProperty $key.PSPath -ErrorAction SilentlyContinue
                if ($proc -and $proc.DriverDesc -eq $gpu.Name -and $proc.'HardwareInformation.qwMemorySize') {
                    $hw.VramGb = [math]::Round([double]$proc.'HardwareInformation.qwMemorySize' / 1GB, 1)
                }
            }
        }
    } catch { }
    $script:HwCache = $hw
    $hw
}

# The ray tracing the game runs with: 'hardware' on an RTX card (RT cores, the engine's own path, as LarpCity
# and VODKA run it), 'software' elsewhere (GTX 16: the walks are emulated, with the light fixes below).
# options.ini ray_tracing = auto, hardware or software.
function Get-RtMode($Hw) {
    $v = "$($script:Opt['ray_tracing'])".Trim().ToLowerInvariant()
    if ($v -in 'hardware', 'software') { return $v }
    if ($Hw.Gpu -match '\bRTX\b') { 'hardware' } else { 'software' }
}

# On hardware ray tracing, once: the RTX game settings (presets\rtx\settings.ini) replace the shipped GTX
# ones, only while the player's settings.ini is still exactly the shipped file: DLSS and DLSS frame generation on
# every RTX card (RTX 20/30 make it through the MFG Unlocker or the DLSS INT8 package). True when it wrote them.
function Install-RtxSettings($Hw) {
    $mine = Get-GameSettingsPath
    $shipped = Join-Path $here "defaults\data\$($script:TitleId)\settings.ini"
    $rtx = Join-Path $here 'presets\rtx\settings.ini'
    if (-not ((Test-Path -LiteralPath $mine) -and (Test-Path -LiteralPath $shipped) -and (Test-Path -LiteralPath $rtx))) { return $false }
    $norm = { param($f) ([IO.File]::ReadAllText($f) -replace "`r", '').Trim() }
    if ((& $norm $mine) -ne (& $norm $shipped)) { return $false }
    $text = [IO.File]::ReadAllText($rtx)
    [IO.File]::WriteAllText($mine, $text, (New-Object Text.UTF8Encoding($false)))
    $true
}

function Get-GameDir {
    if (-not (Test-Path -LiteralPath $gameFile)) { return $null }
    $dir = ([IO.File]::ReadAllLines($gameFile) | Select-Object -First 1)
    if ($dir) { $dir.Trim().TrimStart([char]0xFEFF) } else { $null }
}
function Test-GameDir([string]$Dir) { $Dir -and (Test-Path -LiteralPath (Join-Path $Dir 'game_scarlett_master.exe')) }

# The engine's own archive check (`larp check-archives`): exit 0 all good, 79 damaged.
# -Deep: every file of the game is also sampled for the zeros a stopped copy leaves (seconds on an SSD).
function Invoke-ArchiveCheck([string]$Dir, [switch]$Deep) {
    $found = New-Object Collections.ArrayList
    if (-not (Test-Path -LiteralPath $exe)) { return @{ Code = -1; Found = @(); Count = 0; Deep = [bool]$Deep } }
    $ErrorActionPreference = 'Continue'
    $lines = if ($Deep) { & $exe check-archives $Dir --deep 2>$null } else { & $exe check-archives $Dir 2>$null }
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $files = $null; $gb = $null
    foreach ($line in $lines) {
        if ($line -match '^archive\s+(.+?): (.+)$') { [void]$found.Add(@{ Path = $Matches[1]; Why = $Matches[2] }) }
        elseif ($line -match '^archives\s+deep check: (\d+) files, ([\d.]+) GB') { $files = [int]$Matches[1]; $gb = [double]$Matches[2] }
    }
    $count = @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Filter '*.rpf' -ErrorAction SilentlyContinue).Count
    @{ Code = $code; Found = $found.ToArray(); Count = $count; Deep = [bool]$Deep; Files = $files; Gb = $gb }
}

# The check as card rows and messages.
function Get-ArchiveReport($Result) {
    $rows = New-Object Collections.ArrayList
    $msgs = New-Object Collections.ArrayList
    if ($Result.Code -eq -1) {
        [void]$msgs.Add(@{ State = 'warn'; Text = (T 'The engine (engine\larp.exe) is missing: the archives were not checked.' 'Brak silnika (engine\larp.exe): archiwa nie zostały sprawdzone.') })
    } elseif ($Result.Code -eq 0 -and $Result.Found.Count -eq 0) {
        [void]$rows.Add(@{ Label = (T 'Archives' 'Archiwa'); Value = "$($Result.Count) .rpf"; State = 'ok'; Meter = 1.0 })
        if ($Result.Deep -and $null -ne $Result.Files) {
            [void]$rows.Add(@{ Label = (T 'All files' 'Wszystkie pliki'); Value = "$($Result.Files)  $([char]0x00B7)  $($Result.Gb.ToString('0.0', [Globalization.CultureInfo]::InvariantCulture)) GB"; State = 'ok'; Meter = 1.0 })
            [void]$msgs.Add(@{ State = 'ok'; Text = (T 'Every game file was sampled: none has the zeros an interrupted copy leaves.' 'Każdy plik gry sprawdzony próbkami: żaden nie ma zer, które zostawia przerwane kopiowanie.') })
        } else {
            [void]$msgs.Add(@{ State = 'ok'; Text = (T 'Every game archive starts as it should.' 'Każde archiwum gry zaczyna się tak, jak powinno.') })
        }
    } else {
        foreach ($f in $Result.Found) {
            $size = try { '{0:N1} GB' -f ((Get-Item -LiteralPath $f.Path).Length / 1GB) } catch { '' }
            # The engine's wording, shortened for a card row.
            $why = switch -Wildcard ($f.Why) {
                'header is all zeros*' { T 'zero-filled' 'wyzerowany' }
                'all zeros*' { T 'zero-filled' 'wyzerowany' }
                'zeros from *' { if ($f.Why -match 'zeros from ([\d.]+ [GM]B)') { (T 'zeros from ' 'zera od ') + $Matches[1] } else { T 'zeros at the end' 'zera na końcu' } }
                'shorter than*' { T 'truncated' 'ucięty' }
                'cannot be read*' { T 'unreadable' 'nieczytelny' }
                'no RPF signature*' { T 'no signature' 'bez podpisu' }
                default { $f.Why }
            }
            [void]$rows.Add(@{ Label = (Split-Path -Leaf $f.Path); Value = "$why  $([char]0x00B7)  $size"; State = $(if ($Result.Code -eq 79) { 'err' } else { 'warn' }) })
        }
        if ($Result.Code -eq 79) {
            [void]$msgs.Add(@{ State = 'err'; Text = (T 'Copy these files again from your own source: with them the game stops while it boots (0x80000003), or loses ground, props or sound.' 'Skopiuj te pliki jeszcze raz ze swojego źródła: z nimi gra zatrzyma się przy starcie (0x80000003) albo zgubi teren, obiekty lub dźwięk.') })
        }
    }
    @{ Rows = $rows.ToArray(); Messages = $msgs.ToArray() }
}

function Invoke-NvidiaFix {
    try {
        $proc = Start-Process -FilePath $exe -ArgumentList 'nvprofile' -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        switch ($proc.ExitCode) {
            0 { @{ State = 'ok'; Text = (T 'NVIDIA shader heap set for larp.exe.' 'Heap shaderów NVIDIA ustawiony dla larp.exe.') } }
            3 { @{ State = 'info'; Text = (T 'Not an NVIDIA card: nothing to do.' 'To nie jest karta NVIDIA: nic do zrobienia.') } }
            2 { @{ State = 'err'; Text = (T 'It needs administrator rights.' 'Potrzebne są uprawnienia administratora.') } }
            default { @{ State = 'err'; Text = ((T 'It did not work (code ' 'Nie udało się (kod ') + "$($proc.ExitCode)).") } }
        }
    } catch {
        @{ State = 'warn'; Text = (T 'Skipped: the administrator prompt was cancelled.' 'Pominięto: okno administratora zostało anulowane.') }
    }
}

function Get-HardwareRows($Hw) {
    $rows = New-Object Collections.ArrayList
    $gpuState = if ($Hw.Gpu -match 'GTX 10\d\d|GTX 9\d\d') { 'err' } elseif ($Hw.Nvidia) { 'ok' } else { 'warn' }
    [void]$rows.Add(@{ Label = 'GPU'; Value = ($Hw.Gpu -replace '^NVIDIA ', ''); State = $gpuState })
    if ($Hw.VramGb) { [void]$rows.Add(@{ Label = 'VRAM'; Value = "$($Hw.VramGb) GB"; State = $(if ($Hw.VramGb -ge 6) { 'ok' } else { 'warn' }); Meter = ($Hw.VramGb / 12.0) }) }
    if ($Hw.Driver) { [void]$rows.Add(@{ Label = (T 'Driver' 'Sterownik'); Value = "$($Hw.Driver)" + $(if ($Hw.Driver -lt $minDriver) { (T "  < $minDriver" "  < $minDriver") } else { '' }); State = $(if ($Hw.Driver -lt $minDriver) { 'warn' } else { 'ok' }) }) }
    [void]$rows.Add(@{ Label = 'CPU'; Value = "$($Hw.Cpu -replace ' Processor$', '' -replace '\d+-Core', '')  ($($Hw.Threads)T)" })
    if ($Hw.RamGb) { [void]$rows.Add(@{ Label = 'RAM'; Value = "$($Hw.RamGb) GB"; State = $(if ($Hw.RamGb -ge 15) { 'ok' } else { 'warn' }); Meter = ($Hw.RamGb / 32.0) }) }
    if ($Hw.CommitGb) { [void]$rows.Add(@{ Label = (T 'RAM + page file' 'RAM + pagefile'); Value = "$($Hw.CommitGb) GB"; State = $(if ($Hw.CommitGb -ge 32) { 'ok' } else { 'err' }); Meter = ($Hw.CommitGb / 40.0) }) }
    , $rows.ToArray()
}

# --- Windows Terminal profile -----------------------------------------------------------
# Windows Terminal keeps a margin (padding) and a scrollbar around the text that a program
# inside cannot remove. Scarlett16 adds a profile of its own as a settings fragment (a file
# Terminal reads beside settings.json, which stays untouched): no padding, no scrollbar,
# the app's colours, font and icon. scarlett16.cmd then opens the app in that profile.
$script:WtGuid = '{c3a51e27-9d64-4f0b-8e2a-51b6d7f04c19}'
$script:WtFragment = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\Scarlett16'

function Get-WindowsTerminal {
    $cmd = Get-Command wt.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $cmd.Source } else { $null }
}

# A 256 px icon: the logo's S in white blocks on a violet-to-scarlet tile.
function New-ProfileIcon([string]$Path) {
    Add-Type -AssemblyName System.Drawing
    $size = 256
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $tile = New-Object System.Drawing.Drawing2D.GraphicsPath
    $r = 56
    $tile.AddArc(0, 0, $r, $r, 180, 90); $tile.AddArc($size - $r - 1, 0, $r, $r, 270, 90)
    $tile.AddArc($size - $r - 1, $size - $r - 1, $r, $r, 0, 90); $tile.AddArc(0, $size - $r - 1, $r, $r, 90, 90); $tile.CloseFigure()
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point(0, 0)), (New-Object System.Drawing.Point($size, $size)), [System.Drawing.Color]::FromArgb(122, 44, 245), [System.Drawing.Color]::FromArgb(255, 59, 47))
    $g.FillPath($brush, $tile)
    $glyph = @('#####', '#    ', '#####', '    #', '#####')
    $cell = 30; $ox = 56; $oy = 52
    $shadow = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(90, 18, 4, 12))
    for ($y = 0; $y -lt 5; $y++) { for ($x = 0; $x -lt 5; $x++) { if ($glyph[$y][$x] -eq '#') { $g.FillRectangle($shadow, $ox + $x * $cell + 8, $oy + $y * $cell + 8, $cell, $cell) } } }
    for ($y = 0; $y -lt 5; $y++) { for ($x = 0; $x -lt 5; $x++) { if ($glyph[$y][$x] -eq '#') { $g.FillRectangle([System.Drawing.Brushes]::White, $ox + $x * $cell, $oy + $y * $cell, $cell, $cell) } } }
    $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}

# Writes the fragment when it is missing or out of date (the package moved); $true when it changed.
function Install-TerminalProfile {
    $icon = Join-Path $here 'cache\scarlett16-icon.png'
    if (-not (Test-Path -LiteralPath $icon)) {
        New-Item -ItemType Directory -Force (Split-Path -Parent $icon) | Out-Null
        try { New-ProfileIcon $icon } catch { $icon = $null }
    }
    $profile_ = [ordered]@{
        guid                     = $script:WtGuid
        name                     = 'Scarlett16'
        commandline              = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$bin\scarlett16.ps1`""
        startingDirectory        = $here
        tabTitle                 = 'Scarlett16'
        suppressApplicationTitle = $true
        padding                  = '0'
        scrollbarState           = 'hidden'
        background               = '#0B0310'
        foreground               = '#F6E8F0'
        cursorColor              = '#FF3B2F'
        font                     = [ordered]@{ face = 'Cascadia Mono'; size = 11 }
        bellStyle                = 'none'
        closeOnExit              = 'always'
        historySize              = 0
    }
    if ($icon) { $profile_.icon = $icon }
    $json = ([ordered]@{ profiles = @($profile_) } | ConvertTo-Json -Depth 5)
    $file = Join-Path $script:WtFragment 'scarlett16.json'
    if ((Test-Path -LiteralPath $file) -and ([IO.File]::ReadAllText($file) -eq $json)) { return $false }
    New-Item -ItemType Directory -Force $script:WtFragment | Out-Null
    [IO.File]::WriteAllText($file, $json, (New-Object Text.UTF8Encoding($false)))
    # A running Terminal reads fragments when its settings load; a touch of settings.json (its time only,
    # never its content) makes it load them now.
    foreach ($settings in @(
            (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
            (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'),
            (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json'))) {
        if (Test-Path -LiteralPath $settings) { try { (Get-Item -LiteralPath $settings).LastWriteTime = Get-Date } catch { } }
    }
    $true
}

function Remove-TerminalProfile {
    if (Test-Path -LiteralPath $script:WtFragment) { Remove-Item -LiteralPath $script:WtFragment -Recurse -Force }
}

# Opens this app in its own Terminal window; $true when it did (this window can close).
function Start-InOwnWindow {
    if ($Spawned -or $script:Opt['own_window'] -match '^(no|off|false|0)$') { return $false }
    if ($env:WT_PROFILE_ID -eq $script:WtGuid) { return $false }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    $wt = Get-WindowsTerminal
    if (-not $wt) { return $false }
    try {
        if (Install-TerminalProfile) { Start-Sleep -Milliseconds 900 }
        $pass = @()
        if ($Setup) { $pass += '-Setup' }
        if ($Play -or $Light) { $pass += '-Play' }
        if ($Intro) { $pass += '-Intro' }
        if ($UpdateFrom) { $pass += @('-UpdateFrom', "`"$UpdateFrom`"") }
        $args_ = @('-w', 'new', '--size', '120,34', '-p', '"Scarlett16"', '-d', "`"$here`"", '--title', 'Scarlett16',
            'powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$bin\scarlett16.ps1`"", '-Spawned') + $pass
        Start-Process -FilePath $wt -ArgumentList $args_ | Out-Null
        $true
    } catch { $false }
}

# --- first setup ------------------------------------------------------------------------
function Get-StepLabels { @((T 'Language' 'Język'), (T 'Game' 'Gra'), (T 'Folder' 'Folder'), (T 'This PC' 'Komputer')) }
function Get-Stepper([int]$Step) {
    $script:StepNow = $Step
    { param($cv, $L, $y) Draw-Stepper $cv $y (Get-StepLabels) $script:StepNow; $y + 3 }
}

function Show-Setup {
    $describe = { param($cv, $x, $y, $w, $h, $item) [void](Draw-Messages $cv $x $y $w @(@{ State = 'info'; Text = $item.Desc })) }

    # 1. Messages
    $pick = Read-UiMenu -Title 'Language  /  Język' -Above (Get-Stepper 0) -SideTitle (T 'Setup' 'Konfiguracja') -Side $describe -Selected $(if ($script:Lang -eq 'pl') { 1 } else { 0 }) -Items @(
        @{ Label = 'English'; Hint = 'EN'; Desc = 'Menus, hints and messages in English. You can change it later in Settings.' },
        @{ Label = 'Polski'; Hint = 'PL'; Desc = 'Menu, podpowiedzi i komunikaty po polsku. Zmienisz to później w Ustawieniach.' }
    )
    if ($pick -eq '__quit__') { return $false }
    if ($pick -ge 0) { Set-Option 'launcher_language' @('en', 'pl')[$pick] }

    # 2. The game's language
    $langs = @('en-US', 'pl-PL', 'system')
    $current = [array]::IndexOf($langs, $script:Opt['game_language'])
    $pick = Read-UiMenu -Title (T 'Game language' 'Język gry') -Above (Get-Stepper 1) -SideTitle (T 'Setup' 'Konfiguracja') -Side $describe -Selected ([math]::Max(0, $current)) -Items @(
        @{ Label = 'English'; Hint = 'en-US'; Desc = (T 'Voices, subtitles and menus of the game in English.' 'Głosy, napisy i menu gry po angielsku.') },
        @{ Label = 'Polski'; Hint = 'pl-PL'; Desc = (T 'Subtitles and menus of the game in Polish, where the game has them.' 'Napisy i menu gry po polsku, tam gdzie gra je ma.') },
        @{ Label = (T 'Same as Windows' 'Jak w Windows'); Hint = 'system'; Desc = (T 'The game follows the language of Windows.' 'Gra bierze język z Windows.') }
    )
    if ($pick -eq '__quit__') { return $false }
    if ($pick -ge 0) { Set-Option 'game_language' $langs[$pick] }

    # 3. The game's folder
    $old = Get-GameDir
    $problem = $null
    while ($true) {
        $hints = @(
            (T 'The folder with game_scarlett_master.exe and the .rpf archives.' 'Folder z game_scarlett_master.exe i plikami .rpf.'),
            (T 'Drag it here from Explorer, or paste it with Ctrl+V.' 'Przeciągnij go tu z Eksploratora albo wklej Ctrl+V.')
        )
        if (Test-GameDir $old) { $hints += (T 'Enter keeps the one shown.' 'Enter zostawia pokazany.') }
        $dir = Read-UiText -Title (T 'Game folder' 'Folder gry') -Prompt (T 'Where is the game?' 'Gdzie jest gra?') -Hints $hints -Default $(if (Test-GameDir $old) { $old } else { '' }) -Above (Get-Stepper 2) -Problem $problem
        if ($dir -eq '__quit__') { return $false }
        if ($null -eq $dir) { break }
        if (Test-GameDir $dir) {
            $dir = (Resolve-Path -LiteralPath $dir).Path
            [IO.File]::WriteAllText($gameFile, $dir, (New-Object Text.UTF8Encoding($false)))
            $report = Get-ArchiveReport (Invoke-ArchiveCheck $dir -Deep)
            $rows = @(@{ Label = (T 'Folder' 'Folder'); Value = $dir; State = 'ok' }) + @($report.Rows)
            Show-UiInfo -Title (T 'Game files' 'Pliki gry') -Rows $rows -Messages $report.Messages -Prompt (T 'next step' 'dalej') -Above (Get-Stepper 2)
            break
        }
        $problem = (T 'No game_scarlett_master.exe in: ' 'Brak game_scarlett_master.exe w: ') + $dir
    }

    # 4. This machine
    $hw = Get-Hardware
    $msgs = New-Object Collections.ArrayList
    if ($hw.CommitGb -and $hw.CommitGb -lt 32) { [void]$msgs.Add(@{ State = 'err'; Text = (T 'The game needs RAM + page file of 32 GB or more (40 recommended): System > About > Advanced system settings > Performance > Virtual memory.' 'Gra potrzebuje RAM + pliku wymiany 32 GB lub więcej (zalecane 40): System > Informacje > Zaawansowane ustawienia systemu > Wydajność > Pamięć wirtualna.') }) }
    if ($hw.Driver -and $hw.Driver -lt $minDriver) { [void]$msgs.Add(@{ State = 'warn'; Text = (T "Your NVIDIA driver is older than the tested $minDriver; update it if the game misbehaves." "Twój sterownik NVIDIA jest starszy niż testowany $minDriver; zaktualizuj go, jeśli gra sprawia problemy.") }) }
    if ($msgs.Count -eq 0) { [void]$msgs.Add(@{ State = 'ok'; Text = (T 'This PC is ready for the game.' 'Ten komputer jest gotowy na grę.') }) }
    Show-UiInfo -Title (T 'This PC' 'Ten komputer') -Rows (Get-HardwareRows $hw) -Messages $msgs.ToArray() -Prompt (T 'next' 'dalej') -Above (Get-Stepper 3)
    if ($hw.Nvidia -and (-not $hw.VramGb -or $hw.VramGb -le 10.5)) {
        $pick = Read-UiMenu -Title (T 'NVIDIA shader heap' 'Heap shaderów NVIDIA') -Above (Get-Stepper 3) -SideTitle (T 'Why' 'Dlaczego') -Side $describe -Items @(
            @{ Label = (T 'Apply the fix now' 'Zastosuj poprawkę teraz'); Hint = (T 'administrator' 'administrator'); Desc = (T 'Cards with 6-10 GB need a bigger NVIDIA shader heap, or the game can stop with 0x887A0005. Windows asks for administrator rights once.' 'Karty 6-10 GB potrzebują większego heapu shaderów NVIDIA, inaczej gra może paść z 0x887A0005. Windows raz zapyta o uprawnienia administratora.') },
            @{ Label = (T 'Skip' 'Pomiń'); Hint = (T 'later in Tools' 'później w Narzędziach'); Desc = (T 'The Tools menu has the same fix.' 'To samo jest w menu Narzędzia.') }
        )
        if ($pick -eq 0) { Show-UiInfo -Title (T 'NVIDIA shader heap' 'Heap shaderów NVIDIA') -Messages @(Invoke-NvidiaFix) -Above (Get-Stepper 3) }
    }
    $script:StepNow = 4
    Show-UiInfo -Title (T 'Ready' 'Gotowe') -Messages @(
        @{ State = 'ok'; Text = (T 'Setup done.' 'Konfiguracja gotowa.') },
        @{ State = 'hint'; Text = (T 'The first game start compiles the pipelines for your card, once: a counter shows at the top of the game window and input waits until it is done.' 'Pierwszy start gry raz skompiluje pipeline''y pod Twoją kartę: licznik jest u góry okna gry, a sterowanie czeka, aż skończy.') }
    ) -Prompt (T 'open the menu' 'otwórz menu') -Above { param($cv, $L, $y) Draw-Stepper $cv $y (Get-StepLabels) 4; $y + 3 }
    $true
}

# --- settings ---------------------------------------------------------------------------
function Get-Next([string[]]$Values, [string]$Current) {
    $i = [array]::IndexOf($Values, $Current)
    $Values[($i + 1) % $Values.Count]
}
function Show-Settings {
    $sel = 0
    $describe = { param($cv, $x, $y, $w, $h, $item) [void](Draw-Messages $cv $x $y $w @(@{ State = 'info'; Text = $item.Desc }, @{ State = 'hint'; Text = (T 'Enter changes it; saved to options.ini at once.' 'Enter zmienia; zapis do options.ini od razu.') })) }
    while ($true) {
        $o = $script:Opt
        $items = @(
            @{ Label = (T 'Message language' 'Język komunikatów'); Hint = $(if ($script:Lang -eq 'pl') { 'Polski' } else { 'English' }); Desc = (T 'The language of this app.' 'Język tej aplikacji.') },
            @{ Label = (T 'Game language' 'Język gry'); Hint = $o['game_language']; Desc = (T 'en-US, pl-PL, or system to follow Windows.' 'en-US, pl-PL albo system, czyli jak Windows.') },
            @{ Label = (T 'Streaming budget' 'Budżet streamingu'); Hint = $(if ($o['stream_budget'] -match '^\d+$') { "$($o['stream_budget']) MB" } else { $o['stream_budget'] }); Desc = (T 'Memory for streamed textures and geometry. auto = 1700 MB on cards up to 6 GB, the game''s own on bigger ones.' 'Pamięć na streamowane tekstury i geometrię. auto = 1700 MB na kartach do 6 GB, jak w grze na większych.') },
            @{ Label = (T 'Check for updates' 'Sprawdzaj aktualizacje'); Hint = $(if ($o['check_updates'] -match '^(no|off|false|0)$') { T 'no' 'nie' } else { T 'yes' 'tak' }); Desc = (T 'At every start the app asks GitHub in the background whether a newer version is out, then asks whether to update now or later. It downloads nothing by itself.' 'Przy każdym starcie aplikacja pyta w tle GitHuba, czy jest nowsza wersja, i pyta, czy aktualizować teraz, czy później. Sama niczego nie pobiera.') },
            @{ Label = (T 'Compile workers' 'Wątki kompilacji'); Hint = $o['pipeline_workers']; Desc = (T 'Threads compiling pipelines while you play. auto = 8 with 16 GB of RAM, 12 with more.' 'Wątki kompilujące pipeline''y w trakcie gry. auto = 8 przy 16 GB RAM, 12 przy większej.') },
            @{ Label = (T 'Back' 'Wstecz'); Hint = ''; Desc = (T 'Back to the menu.' 'Powrót do menu.') }
        )
        $sel = Read-UiMenu -Title (T 'Settings' 'Ustawienia') -Items $items -Selected $sel -Side $describe -SideTitle (T 'About' 'Opis')
        switch ($sel) {
            0 { Set-Option 'launcher_language' $(if ($script:Lang -eq 'pl') { 'en' } else { 'pl' }) }
            1 { Set-Option 'game_language' (Get-Next @('en-US', 'pl-PL', 'system') $o['game_language']) }
            2 { Set-Option 'stream_budget' (Get-Next @('auto', 'default', '1200', '1700', '2200') $o['stream_budget']) }
            3 { Set-Option 'check_updates' $(if ($o['check_updates'] -match '^(no|off|false|0)$') { 'yes' } else { 'no' }) }
            4 { Set-Option 'pipeline_workers' (Get-Next @('auto', '4', '6', '8', '12') $o['pipeline_workers']) }
            default { return }
        }
    }
}

# --- game settings ----------------------------------------------------------------------
# The game's own settings file, the one its F10 menu writes. Kept as its lines, like the engine
# does (crates/larp-hle/src/settings/file.rs): a changed key replaces its last line, a new one goes
# at the end of its section, a missing section at the end of the file.
$script:TitleId = '7952987A'
function Get-GameSettingsPath { Join-Path $here "data\$($script:TitleId)\settings.ini" }
function Get-IniEntry([string]$Line) {
    $t = $Line.Trim()
    if (-not $t -or $t.StartsWith(';') -or $t.StartsWith('#') -or $t.StartsWith('[')) { return $null }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { return $null }
    @{ Key = $t.Substring(0, $i).Trim().ToLowerInvariant(); Value = (($t.Substring($i + 1) -split '[;#]', 2)[0]).Trim() }
}
function Read-GameSettings {
    $s = @{}
    $path = Get-GameSettingsPath
    if (Test-Path -LiteralPath $path) {
        foreach ($line in [IO.File]::ReadAllLines($path)) { $e = Get-IniEntry $line; if ($e) { $s[$e.Key] = $e.Value } }
    }
    $s
}
function Set-GameSetting([string]$Key, [string]$Value, [string]$Section) {
    $path = Get-GameSettingsPath
    $text = if (Test-Path -LiteralPath $path) { [IO.File]::ReadAllText($path) } else { '' }
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = New-Object Collections.Generic.List[string]
    if ($text) { $lines.AddRange([string[]]($text.TrimStart([char]0xFEFF) -split "`r?`n")) }
    while ($lines.Count -and -not $lines[$lines.Count - 1]) { $lines.RemoveAt($lines.Count - 1) }
    $line = "$Key = $Value"
    $at = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { $e = Get-IniEntry $lines[$i]; if ($e -and $e.Key -eq $Key) { $at = $i } }
    if ($at -ge 0) { $lines[$at] = $line }
    else {
        $start = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq "[$Section]") { $start = $i; break } }
        if ($start -lt 0) { $lines.Add(''); $lines.Add("[$Section]"); $lines.Add($line) }
        else {
            $end = $lines.Count
            for ($i = $start + 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim().StartsWith('[')) { $end = $i; break } }
            $after = $start
            for ($i = $end - 1; $i -gt $start; $i--) { if (Get-IniEntry $lines[$i]) { $after = $i; break } }
            $lines.Insert($after + 1, $line)
        }
    }
    New-Item -ItemType Directory -Force (Split-Path -Parent $path) | Out-Null
    [IO.File]::WriteAllText($path, (($lines -join $nl) + $nl), (New-Object Text.UTF8Encoding($false)))
}

# What each choice reads as; a value with no name here shows as it is.
function Get-ChoiceName([string]$Key, [string]$Value) {
    if (-not $Value) { return (T 'game''s own' 'jak w grze') }
    switch ($Key) {
        'console' { if ($Value -eq 'series-x') { return 'Xbox Series X' } else { return 'Xbox Series S' } }
        { $_ -in 'upscaler', 'frame_generator' } { $n = @{ off = (T 'game''s TAAU' 'TAAU gry'); fsr = 'AMD FSR'; xess = 'Intel XeSS'; dlss = 'NVIDIA DLSS' }[$Value]; if ($n) { return $n } }
        'frame_rate' { return "$Value fps" }
        { $_ -in 'frame_generation', 'upscaler_sharpening', 'motion_blur' } { if ($Value -eq 'off') { return (T 'off' 'wył.') } elseif ($Value -eq 'on') { return (T 'on' 'wł.') } }
        'display_mode' { if ($Value -eq 'windowed') { return (T 'window' 'okno') } else { return (T 'borderless' 'bez ramki') } }
    }
    $Value
}
# The render size an upscaler mode gives at an output size (the engine rounds it a little).
function Get-RenderSize([string]$Resolution, [string]$Mode) {
    $scale = @{ 'native' = 1.0; 'ultra quality' = 0.77; 'quality' = (2.0 / 3.0); 'balanced' = 0.58; 'performance' = 0.5; 'ultra performance' = (1.0 / 3.0) }[$Mode]
    if (-not $scale -or $Resolution -notmatch '^(\d+)x(\d+)$') { return $null }
    "$([int]([int]$Matches[1] * $scale))x$([int]([int]$Matches[2] * $scale))"
}

function Show-GameSettings {
    $sel = 0
    $side = {
        param($cv, $x, $y, $w, $h, $item)
        $msgs = @(@{ State = 'info'; Text = $item.Desc })
        foreach ($m in @($item.Warn)) { if ($m) { $msgs += @{ State = 'warn'; Text = $m } } }
        if ($item.Key) { $msgs += @{ State = 'hint'; Text = $item.Where } }
        [void](Draw-Messages $cv $x $y $w $msgs ($y + $h - 1))
    }
    $inGame = T 'Enter changes it; written to the game''s settings.ini, the same as F10 in the game. Takes effect at the next start.' 'Enter zmienia; zapis do settings.ini gry, tak samo jak F10 w grze. Działa od następnego uruchomienia.'
    $inOptions = T 'Enter changes it; written to options.ini. Takes effect at the next start.' 'Enter zmienia; zapis do options.ini. Działa od następnego uruchomienia.'
    while ($true) {
        $o = $script:Opt
        $g = Read-GameSettings
        $res = if ($g['resolution']) { $g['resolution'] } else { '1920x1080' }
        $render = Get-RenderSize $res $g['upscaler_mode']
        $up = $g['upscaler']
        $fg = $g['frame_generation']
        $fgOn = $fg -and $fg -ne 'off'
        $defs = @(
            @{ Key = 'console'; File = 'options'; Values = @('series-s', 'series-x'); Value = $o['console']
               Label = (T 'Console profile' 'Profil konsoli')
               Desc = (T 'The console the game sees: its device type and memory. Series S is the one tested on 6 GB cards; Series X gives the game a bigger console''s memory and was not tested on them.' 'Konsola, którą widzi gra: typ urządzenia i pamięć. Series S jest sprawdzony na kartach 6 GB; Series X daje grze pamięć większej konsoli i nie był na nich testowany.') },
            @{ Key = 'resolution'; Default = '1920x1080'; File = 'game'; Section = 'picture'; Values = @('1280x720', '1280x800', '1664x936', '1680x1050', '1920x1080', '1920x1200', '2560x1440', '2560x1600', '3840x2160', '3840x2400'); Value = $g['resolution']
               Label = (T 'Resolution' 'Rozdzielczość')
               Desc = (T 'The size the game outputs: its window and the picture the upscaler makes. The game renders at a part of it (the upscaler mode).' 'Rozmiar, który gra wyświetla: okno i obraz z upscalera. Gra renderuje część tego (tryb skalowania).') },
            @{ Key = 'upscaler'; Default = 'off'; File = 'game'; Section = 'picture'; Values = @('off', 'fsr', 'xess', 'dlss'); Value = $up
               Label = (T 'Upscaler' 'Skalowanie obrazu')
               Desc = (T 'What makes the output picture from the smaller render: the game''s TAAU, AMD FSR or Intel XeSS (both run on GTX 16), or NVIDIA DLSS (RTX cards only).' 'Co robi obraz wyjściowy z mniejszego renderu: TAAU gry, AMD FSR albo Intel XeSS (oba działają na GTX 16), albo NVIDIA DLSS (tylko karty RTX).')
               Warn = $(if ($up -eq 'dlss') { T 'DLSS needs an RTX card: on GTX 16 the game falls back to its own upscaler.' 'DLSS wymaga karty RTX: na GTX 16 gra wraca do własnego skalowania.' }) },
            @{ Key = 'upscaler_mode'; Default = 'quality'; File = 'game'; Section = 'picture'; Values = @('native', 'ultra quality', 'quality', 'balanced', 'performance', 'ultra performance'); Value = $g['upscaler_mode']
               Label = (T 'Upscaler mode' 'Tryb skalowania')
               Desc = ((T 'How much of the output size the game renders: native is all of it, performance half of each side, ultra performance a third.' 'Jaką część rozmiaru wyjściowego gra renderuje: native całość, performance połowę każdego boku, ultra performance jedną trzecią.') + $(if ($render) { (T ' Now: ' ' Teraz: ') + "$render $([char]0x2192) $res." }))
               Warn = $(if (-not $up -or $up -eq 'off') { T 'With the game''s TAAU the mode is not used: pick FSR or XeSS.' 'Przy TAAU gry tryb nie jest używany: wybierz FSR albo XeSS.' }) },
            @{ Key = 'frame_generation'; Default = 'off'; File = 'game'; Section = 'picture'; Values = @('off', '2x', '3x', '4x'); Value = $fg
               Label = (T 'Frame generation' 'Generowanie klatek')
               Desc = (T 'Pictures made between the game''s frames: 2x doubles what you see. It needs FSR, XeSS or DLSS upscaling. On GTX 16: FSR or XeSS, 2x.' 'Obrazy dorabiane między klatkami gry: 2x podwaja to, co widzisz. Wymaga skalowania FSR, XeSS albo DLSS. Na GTX 16: FSR albo XeSS, 2x.')
               Warn = @($(if ($fgOn -and (-not $up -or $up -eq 'off')) { T 'Frame generation needs FSR, XeSS or DLSS upscaling.' 'Generowanie klatek wymaga skalowania FSR, XeSS albo DLSS.' }), $(if ($fg -in '3x', '4x') { T '3x and 4x need DLSS on RTX 50 or XeSS on Intel Arc; other cards make 2x.' '3x i 4x wymagają DLSS na RTX 50 albo XeSS na Intel Arc; inne karty robią 2x.' })) },
            @{ Key = 'frame_generator'; Default = 'fsr'; File = 'game'; Section = 'picture'; Values = @('fsr', 'xess', 'dlss'); Value = $g['frame_generator']
               Label = (T 'Frame generator' 'Generator klatek')
               Desc = (T 'What makes the pictures between frames: AMD FSR (2x on any card), Intel XeSS (2x on NVIDIA and AMD) or NVIDIA DLSS (RTX 40/50).' 'Co dorabia obrazy między klatkami: AMD FSR (2x na każdej karcie), Intel XeSS (2x na NVIDIA i AMD) albo NVIDIA DLSS (RTX 40/50).')
               Warn = $(if ($g['frame_generator'] -eq 'dlss') { T 'DLSS frame generation needs an RTX 40 or 50 card.' 'Generowanie DLSS wymaga karty RTX 40 albo 50.' }) },
            @{ Key = 'frame_rate'; File = 'options'; Values = @('20', '30', '40', '60'); Value = $o['frame_rate']
               Label = (T 'Frame rate cap' 'Limit klatek')
               Desc = (T 'Frames a second the game aims for (before frame generation). The game''s own is 30; a GTX 16 card holds 30 more steadily.' 'Klatki na sekundę, do których dąży gra (przed generowaniem klatek). Sama gra ma 30; karta GTX 16 trzyma 30 stabilniej.') },
            @{ Key = 'upscaler_sharpening'; Default = 'off'; File = 'game'; Section = 'picture'; Values = @('off', '0.2', '0.4', '0.6', '0.8', '1'); Value = $g['upscaler_sharpening']
               Label = (T 'Sharpening' 'Wyostrzanie')
               Desc = (T 'Sharpening of the upscaled picture, from off to 1. With the game''s TAAU there is none.' 'Wyostrzanie obrazu po skalowaniu, od wył. do 1. Przy TAAU gry go nie ma.') },
            @{ Key = 'texture_upgrades_a_frame'; Default = '5'; File = 'game'; Section = 'untested'; Values = @('1', '2', '5', '10', '20', '40'); Value = $g['texture_upgrades_a_frame']
               Label = (T 'Texture upgrades a frame' 'Ulepszenia tekstur na klatkę')
               Desc = (T 'Sharper texture levels the game loads a frame at most. The game''s own is 5; more fills a 6 GB card sooner.' 'Ile ostrzejszych poziomów tekstur gra ładuje najwyżej na klatkę. Sama gra ma 5; więcej szybciej zapełnia kartę 6 GB.') },
            @{ Key = 'motion_blur'; Default = 'on'; File = 'game'; Section = 'picture'; Values = @('off', 'on'); Value = $g['motion_blur']
               Label = (T 'Motion blur' 'Rozmycie ruchu')
               Desc = (T 'The game''s motion blur.' 'Rozmycie ruchu gry.') },
            @{ Key = 'display_mode'; Default = 'borderless'; File = 'game'; Section = 'picture'; Values = @('borderless', 'windowed'); Value = $g['display_mode']
               Label = (T 'Window' 'Okno')
               Desc = (T 'Borderless fills the monitor; window is a movable window with a frame. Alt+Enter switches while playing.' 'Bez ramki wypełnia monitor; okno to zwykłe okno z ramką. Alt+Enter przełącza w trakcie gry.') }
        )
        $items = @()
        foreach ($d in $defs) {
            $items += @{ Key = $d.Key; Label = $d.Label; Hint = (Get-ChoiceName $d.Key $d.Value); Desc = $d.Desc; Warn = $d.Warn; Where = $(if ($d.File -eq 'game') { $inGame } else { $inOptions }) }
        }
        $items += @{ Label = (T 'Back' 'Wstecz'); Hint = ''; Desc = (T 'Back to the menu. The game''s F10 menu has every other option.' 'Powrót do menu. Pozostałe opcje są w menu F10 w grze.') }
        $sel = Read-UiMenu -Title (T 'Game settings' 'Ustawienia gry') -Items $items -Selected $sel -Side $side -SideTitle (T 'About' 'Opis')
        if ($sel -lt 0 -or $sel -ge $defs.Count) { return }
        $d = $defs[$sel]
        # A key the file does not have yet steps on from the game's own value.
        $next = Get-Next $d.Values $(if ($d.Value) { $d.Value } else { $d.Default })
        if ($d.File -eq 'game') { Set-GameSetting $d.Key $next $d.Section } else { Set-Option $d.Key $next }
    }
}

# --- tools ------------------------------------------------------------------------------
# A helper script's own lines, shown in a card.
function Invoke-Captured([string]$Script, [string]$Title) {
    $lines = @()
    try { $lines = @(& $Script *>&1 | ForEach-Object { "$_" } | Where-Object { $_.Trim() }) }
    catch { $lines += $_.Exception.Message }
    $msgs = @($lines | ForEach-Object { @{ State = 'info'; Text = $_ } })
    if (-not $msgs.Count) { $msgs = @(@{ State = 'ok'; Text = (T 'Done.' 'Gotowe.') }) }
    Show-UiInfo -Title $Title -Messages $msgs
}

function Show-Tools {
    $sel = 0
    $describe = { param($cv, $x, $y, $w, $h, $item) [void](Draw-Messages $cv $x $y $w @(@{ State = 'info'; Text = $item.Desc })) }
    while ($true) {
        $sel = Read-UiMenu -Title (T 'Tools' 'Narzędzia') -Selected $sel -Side $describe -SideTitle (T 'About' 'Opis') -Items @(
            @{ Label = (T 'NVIDIA shader heap fix' 'Poprawka heapu NVIDIA'); Hint = 'admin'; Desc = (T 'Raises the NVIDIA shader heap for larp.exe; prevents the 0x887A0005 crash on 6-10 GB cards. Asks for administrator rights.' 'Zwiększa heap shaderów NVIDIA dla larp.exe; zapobiega crashowi 0x887A0005 na kartach 6-10 GB. Pyta o administratora.') },
            @{ Label = (T 'Clear shader cache' 'Wyczyść cache shaderów'); Hint = '50+ GB'; Desc = (T 'Deletes the video driver''s shader caches, which can pass 50 GB. Close the game first; the driver rebuilds them.' 'Kasuje cache shaderów sterownika, który potrafi przekroczyć 50 GB. Najpierw zamknij grę; sterownik je odbuduje.') },
            @{ Label = (T 'Download Intel XeSS' 'Pobierz Intel XeSS'); Hint = '3.0.2'; Desc = (T 'Downloads XeSS 3.0.2 from Intel''s GitHub into engine\xess and checks every file''s SHA-256.' 'Pobiera XeSS 3.0.2 z GitHuba Intela do engine\xess i sprawdza SHA-256 każdego pliku.') },
            @{ Label = (T 'Open the logs folder' 'Otwórz folder z logami'); Hint = 'logs\old'; Desc = (T 'One log per run. Attach the newest one and data\7952987A\crashes.log to a bug report.' 'Jeden log na uruchomienie. Do zgłoszenia dołącz najnowszy i data\7952987A\crashes.log.') },
            @{ Label = (T 'Edit options.ini' 'Edytuj options.ini'); Hint = 'Notepad'; Desc = (T 'Every option with its explanation, in Notepad.' 'Wszystkie opcje z opisami, w Notatniku.') },
            @{ Label = (T 'Terminal profile' 'Profil Terminala'); Hint = $(if (Test-Path -LiteralPath $script:WtFragment) { T 'installed' 'zainstalowany' } else { T 'not installed' 'brak' }); Desc = (T 'The Windows Terminal profile Scarlett16 opens in: no margin, no scrollbar. Enter removes it (own_window = no in options.ini keeps the app in the window you start it from) or puts it back.' 'Profil Windows Terminal, w którym otwiera się Scarlett16: bez marginesu i paska przewijania. Enter go usuwa (own_window = no w options.ini zostawia aplikację w oknie, z którego ją uruchamiasz) albo przywraca.') },
            @{ Label = (T 'Back' 'Wstecz'); Hint = ''; Desc = (T 'Back to the menu.' 'Powrót do menu.') }
        )
        switch ($sel) {
            0 { Show-UiInfo -Title (T 'NVIDIA shader heap' 'Heap shaderów NVIDIA') -Messages @(Invoke-NvidiaFix) }
            1 { Invoke-Captured (Join-Path $bin 'clear-shader-cache.ps1') (T 'Shader cache' 'Cache shaderów') }
            2 { Invoke-Captured (Join-Path $bin 'download-xess.ps1') 'Intel XeSS' }
            3 { $logs = Join-Path $here 'logs\old'; New-Item -ItemType Directory -Force $logs | Out-Null; Invoke-Item -LiteralPath $logs }
            4 { Start-Process notepad.exe -ArgumentList "`"$ini`"" -Wait; Read-Options }
            5 {
                if (Test-Path -LiteralPath $script:WtFragment) {
                    Remove-TerminalProfile
                    Set-Option 'own_window' 'no'
                    Show-UiInfo -Title (T 'Terminal profile' 'Profil Terminala') -Messages @(@{ State = 'ok'; Text = (T 'Removed. Scarlett16 now stays in the window you start it from.' 'Usunięty. Scarlett16 zostaje teraz w oknie, z którego je uruchamiasz.') })
                } else {
                    Set-Option 'own_window' 'yes'
                    $added = if (Get-WindowsTerminal) { [void](Install-TerminalProfile); $true } else { $false }
                    Show-UiInfo -Title (T 'Terminal profile' 'Profil Terminala') -Messages @($(if ($added) { @{ State = 'ok'; Text = (T 'Added. The next start opens in it.' 'Dodany. Następny start otworzy się w nim.') } } else { @{ State = 'warn'; Text = (T 'Windows Terminal (wt.exe) was not found.' 'Nie znaleziono Windows Terminal (wt.exe).') } }))
                }
            }
            default { return }
        }
    }
}

# --- the game ---------------------------------------------------------------------------
function Read-Shared([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    for ($i = 0; $i -lt 20; $i++) {   # up to 10 s of retries
        try {
            $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
            try { return (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
        } catch { Start-Sleep -Milliseconds 500 }
    }
    return $null
}

function Get-ExitReport([int]$Code, [string]$Saved) {
    $hex = '0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes($Code), 0)
    $rows = @(@{ Label = (T 'Exit code' 'Kod wyjścia'); Value = "$Code  ($hex)"; State = $(if ($Code -eq 0) { 'ok' } else { 'err' }) })
    $msgs = New-Object Collections.ArrayList
    switch ($hex) {
        '0x00000000' { [void]$msgs.Add(@{ State = 'ok'; Text = (T 'The game closed normally.' 'Gra zamknięta normalnie.') }) }
        '0x0000004F' {
            [void]$msgs.Add(@{ State = 'err'; Text = (T 'Damaged game archives: the game was not started.' 'Uszkodzone archiwa gry: gra nie została uruchomiona.') })
            $dir = Get-GameDir
            if ($dir) { $r = Get-ArchiveReport (Invoke-ArchiveCheck $dir); $rows += @($r.Rows); foreach ($m in $r.Messages) { [void]$msgs.Add($m) } }
        }
        '0x80000003' {
            [void]$msgs.Add(@{ State = 'err'; Text = (T 'The game stopped on an internal assert.' 'Gra zatrzymała się na wewnętrznym asercie.') })
            $off = $null
            try { $off = ([regex]::Matches((Get-Content (Join-Path $env:LARP_DATA_DIR '7952987A\crashes.log') -Raw), 'unhandled exception 0x80000003 at \S+\+(0x[0-9a-f]+)') | Select-Object -Last 1).Groups[1].Value } catch { }
            if ($off) { $rows += @{ Label = (T 'Crash offset' 'Offset crasha'); Value = $off; State = 'err' } }
            if ($off -in @('0x1ce6e13', '0x29defb1')) { [void]$msgs.Add(@{ State = 'info'; Text = (T 'A zero-filled or truncated .rpf: Check game files names it.' 'Wyzerowany albo ucięty .rpf: Sprawdź pliki gry wskaże który.') }) }
            elseif ($off -in @('0x2237178', '0x2237320')) { [void]$msgs.Add(@{ State = 'info'; Text = (T 'appdata0.rpf could not be mounted: missing, renamed, or the exe is not next to the .rpf files.' 'Gra nie zamontowała appdata0.rpf: brak, zła nazwa albo exe w innym folderze niż .rpf.') }) }
            else { [void]$msgs.Add(@{ State = 'info'; Text = (T 'Look the offset up in docs/troubleshooting-and-crashes.md at github.com/13flixzy12/Scarlett16.' 'Sprawdź offset w docs/troubleshooting-and-crashes.md na github.com/13flixzy12/Scarlett16.') }) }
        }
        '0x887A0005' { [void]$msgs.Add(@{ State = 'err'; Text = (T 'GPU device removed: use Tools > NVIDIA shader heap fix.' 'Utrata urządzenia GPU: użyj Narzędzia > Poprawka heapu NVIDIA.') }) }
        '0x0000004E' { [void]$msgs.Add(@{ State = 'err'; Text = (T 'Unsupported card: the game needs GTX 16xx / RTX and up.' 'Karta bez wsparcia: gra wymaga GTX 16xx / RTX wzwyż.') }) }
        default { [void]$msgs.Add(@{ State = 'warn'; Text = (T 'The game closed with an error; the log below has the details.' 'Gra zamknęła się z błędem; szczegóły są w logu poniżej.') }) }
    }
    if ($Saved) { [void]$msgs.Add(@{ State = 'hint'; Text = ((T 'Log: ' 'Log: ') + $Saved) }) }
    @{ Rows = $rows; Messages = $msgs.ToArray() }
}

function Invoke-Game([switch]$Intro) {
    $gameDir = Get-GameDir
    if (-not (Test-Path -LiteralPath $exe)) { Show-UiInfo -Title (T 'Play' 'Graj') -Messages @(@{ State = 'err'; Text = ((T 'Engine not found: ' 'Nie ma silnika: ') + $exe) }); return 1 }
    if (-not (Test-GameDir $gameDir)) { Show-UiInfo -Title (T 'Play' 'Graj') -Messages @(@{ State = 'err'; Text = (T 'No game folder yet: run the setup first.' 'Nie ma jeszcze folderu gry: najpierw konfiguracja.') }); return 1 }
    $hw = Get-Hardware
    $o = $script:Opt

    # "auto" values, picked for this machine.
    $budget = $o['stream_budget'].ToLowerInvariant()
    if ($budget -eq 'auto') { $budget = if ($hw.VramGb -and $hw.VramGb -le 6.5) { '1700' } else { 'default' } }   # 1700 MB: tested on 6 GB cards
    $workers = $o['pipeline_workers'].ToLowerInvariant()
    if ($workers -eq 'auto') {
        # 12 workers filled 16 GB of RAM in testing; never more than CPU threads - 2.
        $w = if ($hw.RamGb -and $hw.RamGb -gt 17) { 12 } else { 8 }
        $workers = [string][math]::Min($w, [math]::Max(2, $hw.Threads - 2))
    }

    # Engine environment
    Get-ChildItem env:LARP_* | ForEach-Object { Remove-Item "env:$($_.Name)" }
    $env:LARP_GAME_DIR = $gameDir
    $env:LARP_CACHE_DIR = Join-Path $here 'cache'
    $env:LARP_DATA_DIR = Join-Path $here 'data'
    $env:LARP_FRAME_RATE = $o['frame_rate']
    if ($o['game_language'] -and $o['game_language'].ToLowerInvariant() -ne 'system') { $env:LARP_GAME_LANGUAGE = $o['game_language'] }
    # Upscaler runtimes (without them FSR does not load and the game runs without an upscaler)
    $env:LARP_DLSS_PATH = Join-Path $engine 'dlss'
    $env:LARP_FSR_PATH = Join-Path $engine 'fsr'
    $env:LARP_XESS_PATH = Join-Path $engine 'xess'
    $env:LARP_STREAMLINE_DIR = Join-Path $engine 'streamline'
    $env:LARP_SHADER_REPLACE = Join-Path $engine 'shader-replace'
    # RTX cards run the engine's own hardware ray tracing and need none of the software path's fixes; the
    # detail distance keeps the game's own.
    $rt = Get-RtMode $hw
    $mode = if ($rt -eq 'hardware') { T 'hardware ray tracing' 'sprzętowy ray tracing' } else { T 'software ray tracing' 'programowy ray tracing' }
    $rtxSettings = ($rt -eq 'hardware') -and (Install-RtxSettings $hw)
    if ($rt -eq 'software') {
        # Software ray tracing (GTX 16 has no RT cores): a correct picture, no black/white patches.
        $env:LARP_SOFT_RT = '1'
        $env:LARP_SOFT_RT_MISS = '1'
        # The primary light gather writes "no surface" where its rays miss, not the sky: no white grain on windows and
        # furniture, no haze indoors.
        $env:LARP_SOFT_RT_PRIMARY_GATHER_NEUTRAL = '1'
        # Light without RT (crate::ambient, crate::mirror, crate::rtproxy): the indirect light, the fog cap and the
        # mirrors follow the frame by themselves (their defaults); the sun's shadow rays march the voxel grid of the
        # scene, so the sun and its haze stop at walls.
        $env:LARP_SOFT_RT_VOXELS = '1'
        # Reflections: rays that find nothing get the light around (no black or stale tiles on floors, counters and
        # car paint, no sky indoors).
        $env:LARP_AMBIENT_SPECULAR = '1'
        $env:LARP_AMBIENT_SPECULAR_FILL = '1'
        # No green or rainbow outline on plants near water (stale probe colours scrubbed).
        $env:LARP_AMBIENT_CHROMA_SCRUB = '1'
        # Detail distance that follows the frame rate (15-19 fps target, between 0.6 and 0.8)
        $env:LARP_DYN_LOD = '15,19,0.6,0.8'
    } else {
        # The MFG Unlocker: DLSS frame generation on RTX 20/30, up to 4x on RTX 40/50. Downloaded from its author's
        # GitHub the first time (bin\download-mfg.ps1, SHA-256 checked); without it the game starts all the same.
        $mfgUnlocker = Join-Path $engine 'mfg\MFGUnlocker.dll'
        if (-not (Test-Path -LiteralPath $mfgUnlocker)) {
            try { & (Join-Path $bin 'download-mfg.ps1') | Out-Host } catch { Write-Host (T "MFG-Unlocker not downloaded: $($_.Exception.Message)" "MFG-Unlocker nie pobrany: $($_.Exception.Message)") }
        }
        if (Test-Path -LiteralPath $mfgUnlocker) { $env:LARP_MFG_UNLOCKER = $mfgUnlocker }
    }
    # Streaming: crowds keep the game's own budget; kept texture levels 64 MB
    $env:LARP_STREAM_KEEP_SMALL = '128'
    $env:LARP_KEPT_MIPS_MB = '64'
    $env:LARP_PIPELINE_WORKERS = $workers
    $env:LARP_COMPILE_RAM_LOW_MB = '1024'
    # Disk read cache capped at 20 GB
    $env:LARP_DSTORAGE_CACHE_GB = '20'
    # The player's own engine variables from options.ini, over the values above.
    $own = @(foreach ($k in $script:EngineEnv.Keys) { Set-Item -LiteralPath "env:$k" -Value $script:EngineEnv[$k]; "$k=$($script:EngineEnv[$k])" })

    $logs = Join-Path $here 'logs'
    $old = Join-Path $logs 'old'
    New-Item -ItemType Directory -Force $env:LARP_CACHE_DIR, $env:LARP_DATA_DIR, $logs, $old | Out-Null
    $log = Join-Path $logs 'play.log'
    $errLog = Join-Path $logs 'play-err.log'
    # The engine's live figures for the game screen (frame rate, load, memory, pipelines), twice a second.
    $liveStats = Join-Path $logs 'live.txt'
    Remove-Item -LiteralPath $liveStats -ErrorAction SilentlyContinue
    $env:LARP_LIVE_STATS = $liveStats
    $title = Join-Path $gameDir 'game_scarlett_master.exe'
    $console = if ($o['console'].ToLowerInvariant() -eq 'series-x') { 'series-x' } else { 'series-s' }
    $args_ = @('run', "`"$title`"", '--execute', '--console', $console)
    if ($budget -ne 'default') { $args_ += @('--stream-budget', $budget) }
    $args_ += '--'
    if (-not $Intro) { $args_ += '-skipToIIS' }

    $rows = @(
        @{ Label = (T 'Mode' 'Tryb'); Value = $mode; State = 'info' },
        @{ Label = 'RT'; Value = $(if ($rt -eq 'hardware') { T 'hardware (RTX)' 'sprzętowy (RTX)' } else { T 'software (GTX)' 'programowy (GTX)' }) },
        @{ Label = (T 'Console' 'Konsola'); Value = (Get-ChoiceName 'console' $console) },
        @{ Label = 'FPS'; Value = "$($o['frame_rate'])" },
        @{ Label = (T 'Streaming' 'Streaming'); Value = $(if ($budget -eq 'default') { T 'the game''s own' 'jak w grze' } else { "$budget MB" }) },
        @{ Label = (T 'Workers' 'Wątki'); Value = $workers },
        @{ Label = (T 'Language' 'Język'); Value = $o['game_language'] }
    )
    if ($own.Count) { $rows += @{ Label = 'options.ini'; Value = ($own -join ' '); State = 'warn' } }
    Push-Location -LiteralPath $engine
    try {
        $proc = Start-Process -FilePath $exe -ArgumentList $args_ -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError $errLog
        $null = $proc.Handle
        try { $proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::AboveNormal } catch { }
        $summary = "$mode  $([char]0x00B7)  $($o['frame_rate']) fps cap  $([char]0x00B7)  $(if ($budget -eq 'default') { T 'game''s streaming' 'streaming gry' } else { "$budget MB" })  $([char]0x00B7)  $workers $(T 'workers' 'wątków')"
        Wait-UiProcess $proc (T 'Game running' 'Gra działa') $rows (T 'First start: the pipelines compile (counter in the game window).' 'Pierwszy start: kompilacja pipeline''ów (licznik w oknie gry).') -Live @{ Stats = $liveStats; Logs = @($log, $errLog); Summary = $summary }
        $proc.WaitForExit()
        $code = $proc.ExitCode
    } finally {
        Pop-Location
    }

    # Nothing is appended to play.log after the run: right after the game closes the file can stay
    # held for a moment (antivirus, a crash report finishing). Both logs are only read, with
    # retries, and merged into a new file in logs\old; a log problem never stops the app.
    $saved = $null
    try {
        $outText = Read-Shared $log
        $errText = Read-Shared $errLog
        if ($null -ne $errText) { $errText = $errText -replace "\x1b\[[0-9;]*m", '' }
        $saved = Join-Path $old ("play-full-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
        $head = if ($own.Count) { "options.ini engine variables: $($own -join ' ')`r`n" } else { '' }
        [IO.File]::WriteAllText($saved, ($head + [string]$outText + "`r`n===== stderr =====`r`n" + [string]$errText), (New-Object Text.UTF8Encoding($false)))
        if ($null -ne $errText) { Remove-Item -LiteralPath $errLog -ErrorAction SilentlyContinue }
    } catch { }
    # Remembered for the menu's "last run" line.
    try { [IO.File]::WriteAllText((Join-Path $logs 'last-run.txt'), "$((Get-Date).ToString('o'))|$code|full") } catch { }
    $report = Get-ExitReport $code $saved
    # Reads of the game's data that failed as invalid data (0x8007000d): damaged files, which only the
    # deep check finds; the game itself keeps running without them.
    $badReads = 0
    try { $badReads = ([regex]::Matches([string]$errText, 'dstorage: request failed.*hr=0x8007000d')).Count } catch { }
    if ($badReads -ge 10) {
        $report.Messages = @($report.Messages) + @(@{ State = 'warn'; Text = ((T 'The game could not read some of its data ' 'Gra nie mogła odczytać części danych ') + "($badReads" + (T ' times): run Check game files.' ' razy): uruchom Sprawdź pliki gry.')) })
    }
    Show-UiInfo -Title (T 'Game closed' 'Gra zamknięta') -Rows $report.Rows -Messages $report.Messages -Prompt (T 'back to the menu' 'powrót do menu')
    $code
}

# --- main menu --------------------------------------------------------------------------
function Get-StatusRows {
    $dir = Get-GameDir
    $hw = Get-Hardware
    $rows = @(@{ Label = (T 'Game folder' 'Folder gry'); Value = $(if (Test-GameDir $dir) { $dir } else { T 'not set' 'nie ustawiony' }); State = $(if (Test-GameDir $dir) { 'ok' } else { 'err' }) })
    # Parentheses: the function hands back one array, which the pipeline must enumerate.
    $rows += @((Get-HardwareRows $hw) | Where-Object { $_.Label -ne 'CPU' })
    $rows += @{ Label = (T 'Languages' 'Języki'); Value = "$($script:Lang.ToUpperInvariant())  /  $($script:Opt['game_language'])" }
    $rows
}

function Show-Menu {
    $sel = 0
    if (-not $script:UpdateStarted) { Start-UpdateCheck }
    while ($true) {
        # A script variable, not a closure: closures lose this script's functions.
        $script:MenuStatus = @(Get-StatusRows)
        $side = {
            param($cv, $x, $y, $w, $h, $item)
            $yy = Draw-InfoRows $cv $x $y $w $script:MenuStatus
            $yy++
            for ($i = 0; $i -lt $w; $i++) { $cv.Put($x + $i, $yy, [char]0x2500, $P.Faint, -1, $false) }
            [void](Draw-Messages $cv $x ($yy + 2) $w @(@{ State = 'info'; Text = $item.Desc }) ($y + $h - 1))
        }
        $script:LastRun = $null
        $lastFile = Join-Path $here 'logs\last-run.txt'
        if (Test-Path -LiteralPath $lastFile) {
            $parts = ([IO.File]::ReadAllText($lastFile)).Trim() -split '\|'
            if ($parts.Count -ge 3) { $script:LastRun = @{ When = [datetime]::Parse($parts[0]); Code = [int]$parts[1]; Mode = $parts[2] } }
        }
        $footer = {
            param($cv, $x, $y, $w)
            for ($i = 0; $i -lt $w; $i++) { $cv.Put($x + $i, $y - 1, [char]0x2500, $P.Faint, -1, $false) }
            $new = Get-UpdateNotice
            if ($new) {
                $text = (T " New version ${new}: pick Update " " Nowa wersja ${new}: wybierz Aktualizacja ")
                [void]$cv.Text($x + 2, $y - 1, $text, $P.Warn, -1, $true)
            }
            $run = $script:LastRun
            if (-not $run) { [void]$cv.Text($x, $y, (T 'No game run yet.' 'Gra jeszcze nie była uruchamiana.'), $P.Dim, -1, $false); return }
            $when = if ($run.When.Date -eq (Get-Date).Date) { (T 'today ' 'dziś ') + $run.When.ToString('HH:mm') } else { $run.When.ToString('yyyy-MM-dd HH:mm') }
            $xx = $cv.Text($x, $y, (T 'Last run  ' 'Ostatnio  '), $P.Dim, -1, $false)
            $xx = $cv.Text($xx, $y, "$when  $([char]0x00B7)  $(if ($run.Mode -eq 'light') { T 'light' 'lekki' } else { T 'full RT' 'pełny RT' })", $P.Text, -1, $false)
            $label = if ($run.Code -eq 0) { 'OK' } elseif ($run.Code -eq 79) { T 'FILES' 'PLIKI' } else { T "EXIT $($run.Code)" "KOD $($run.Code)" }
            Draw-Pill $cv ($x + $w - $label.Length - 2) $y $label $(if ($run.Code -eq 0) { 'ok' } else { 'err' })
        }
        $sel = Read-UiMenu -Title 'Menu' -Selected $sel -Side $side -SideTitle 'Status' -Footer $footer -Items @(
            @{ Label = (T 'Play' 'Graj'); Hint = (T 'full RT' 'pełny RT'); Desc = (T 'Starts the game: hardware ray tracing and DLSS on RTX cards; on GTX 16 software ray tracing, the right picture without black and white patches.' 'Uruchamia grę: na kartach RTX sprzętowy ray tracing i DLSS, na GTX 16 programowy ray tracing, z poprawnym obrazem bez czarno-białych plam.') },
            @{ Label = (T 'Game settings' 'Ustawienia gry'); Hint = "$(if ($script:Opt['console'] -eq 'series-x') { 'Series X' } else { 'Series S' }) $([char]0x00B7) $($script:Opt['frame_rate']) fps"; Desc = (T 'Console profile, resolution, upscaler, frame generation, frame rate cap and more, without starting the game.' 'Profil konsoli, rozdzielczość, skalowanie obrazu, generowanie klatek, limit klatek i więcej, bez uruchamiania gry.') },
            @{ Label = (T 'Settings' 'Ustawienia'); Hint = $(if ($script:Lang -eq 'pl') { 'PL' } else { 'EN' }); Desc = (T 'Languages, streaming budget and compile workers.' 'Języki, budżet streamingu i wątki kompilacji.') },
            @{ Label = (T 'Check game files' 'Sprawdź pliki gry'); Hint = (T 'all files' 'wszystkie'); Desc = (T 'Checks every .rpf header and samples every game file for the zeros an interrupted copy leaves (seconds on an SSD, minutes on a hard disk).' 'Sprawdza nagłówek każdego .rpf i próbkuje każdy plik gry w poszukiwaniu zer, które zostawia przerwane kopiowanie (sekundy na SSD, minuty na dysku HDD).') },
            @{ Label = (T 'Update' 'Aktualizacja'); Hint = $(if (Get-UpdateNotice) { (T 'new ' 'nowa ') + (Get-UpdateNotice) } else { "v$($script:AppVersion)" }); Desc = (T 'Checks GitHub for a newer Scarlett16 and installs it. Only the program files change: the shader cache, settings, saves, logs and game folder stay.' 'Sprawdza na GitHubie, czy jest nowszy Scarlett16, i go instaluje. Zmieniają się tylko pliki programu: cache shaderów, ustawienia, zapisy, logi i folder gry zostają.') },
            @{ Label = (T 'Tools' 'Narzędzia'); Hint = 'NVIDIA · XeSS'; Desc = (T 'NVIDIA shader heap fix, the driver''s shader cache, Intel XeSS, logs and options.ini.' 'Poprawka heapu NVIDIA, cache shaderów sterownika, Intel XeSS, logi i options.ini.') },
            @{ Label = (T 'Setup again' 'Konfiguracja'); Hint = ''; Desc = (T 'Languages, the game folder and this PC, step by step.' 'Języki, folder gry i ten komputer, krok po kroku.') },
            @{ Label = (T 'Exit' 'Wyjście'); Hint = 'ESC'; Desc = (T 'Closes Scarlett16.' 'Zamyka Scarlett16.') }
        )
        switch ($sel) {
            0 { [void](Invoke-Game) }
            1 { Show-GameSettings }
            2 { Show-Settings }
            3 {
                $dir = Get-GameDir
                if (Test-GameDir $dir) {
                    $r = Get-ArchiveReport (Invoke-ArchiveCheck $dir -Deep)
                    Show-UiInfo -Title (T 'Game files' 'Pliki gry') -Rows (@(@{ Label = (T 'Folder' 'Folder'); Value = $dir; State = 'ok' }) + @($r.Rows)) -Messages $r.Messages
                } else {
                    Show-UiInfo -Title (T 'Game files' 'Pliki gry') -Messages @(@{ State = 'err'; Text = (T 'No game folder yet: run the setup first.' 'Nie ma jeszcze folderu gry: najpierw konfiguracja.') })
                }
            }
            4 { Show-Update; if ($script:Restart) { return } }
            5 { Show-Tools }
            6 { [void](Show-Setup) }
            default { return }
        }
    }
}

# --- updates ----------------------------------------------------------------------------
# A new version is the release zip from GitHub, checked against its SHA-256. Only the program's own files
# change: the shader and pipeline caches (cache\), the game's settings and saves (data\), the logs,
# game-dir.txt and options.ini are never in the zip and stay as they are. A key or preset a new version adds
# comes from its defaults\ folder, for what the player does not have yet (Install-Defaults).
$script:AppVersion = '0.5.0'
$script:Repo = '13flixzy12/Scarlett16'
$script:ZipName = 'Scarlett16-win64.zip'
$script:Kept = @('cache', 'data', 'logs', 'game-dir.txt', 'options.ini')

# Copies what defaults\ has and the package lacks (options.ini, the F10 presets); never overwrites.
function Install-Defaults {
    $def = Join-Path $here 'defaults'
    if (-not (Test-Path -LiteralPath $def)) { return }
    foreach ($f in Get-ChildItem -LiteralPath $def -Recurse -File) {
        $dest = Join-Path $here $f.FullName.Substring($def.Length + 1)
        if (Test-Path -LiteralPath $dest) { continue }
        New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null
        Copy-Item -LiteralPath $f.FullName -Destination $dest
    }
}

# A version's place in the order: 0.3.0-test.2 comes after 0.3.0-test.1 and before 0.3.0 (docs/releasing.md).
# $null for a version that is neither form.
function Get-VersionKey([string]$Version) {
    if ($Version -notmatch '^v?(\d+\.\d+\.\d+)(?:-test\.(\d+))?$') { return $null }
    $test = if ($Matches[2]) { [int]$Matches[2] } else { [int]::MaxValue }
    [pscustomobject]@{ Core = [version]$Matches[1]; Test = $test }
}

# True when the version named is newer than this one. The check asks GitHub for its latest release, which is
# never a test release, so a test version reaches only the players who download it themselves.
function Test-Newer([string]$Version) {
    $a = Get-VersionKey $Version
    $b = Get-VersionKey $script:AppVersion
    if (-not $a -or -not $b) { return $false }
    ($a.Core -gt $b.Core) -or ($a.Core -eq $b.Core -and $a.Test -gt $b.Test)
}

# Makes $Target's files those of $Source: each copied over, and a file of $Target that $Source does not have
# removed (a shader replacement a new version dropped must not stay in use).
function Sync-Folder([string]$Source, [string]$Target) {
    New-Item -ItemType Directory -Force $Target | Out-Null
    $want = @{}
    foreach ($f in Get-ChildItem -LiteralPath $Source -Recurse -File) {
        $rel = $f.FullName.Substring($Source.Length + 1)
        $want[$rel.ToLowerInvariant()] = $true
        $dest = Join-Path $Target $rel
        New-Item -ItemType Directory -Force (Split-Path -Parent $dest) | Out-Null
        Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
    }
    foreach ($f in Get-ChildItem -LiteralPath $Target -Recurse -File) {
        if (-not $want.ContainsKey($f.FullName.Substring($Target.Length + 1).ToLowerInvariant())) { Remove-Item -LiteralPath $f.FullName -Force }
    }
}

# Puts the package in $Zip in place of this one's program files. Returns the version it installed.
function Install-Update([string]$Zip) {
    $exe_ = Join-Path $here 'engine\larp.exe'
    if (Test-Path -LiteralPath $exe_) {
        try { [IO.File]::Open($exe_, 'Open', 'ReadWrite', 'None').Close() }
        catch { throw (T 'The game is running: close it, then update.' 'Gra działa: zamknij ją, potem aktualizuj.') }
    }
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('scarlett16-update-' + [guid]::NewGuid())
    try {
        Expand-Archive -LiteralPath $Zip -DestinationPath $stage
        $root = @(Get-ChildItem -LiteralPath $stage -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'scarlett16.cmd') })[0]
        if (-not $root -or -not (Test-Path -LiteralPath (Join-Path $root.FullName 'bin\scarlett16.ps1')) -or -not (Test-Path -LiteralPath (Join-Path $root.FullName 'engine\larp.exe'))) {
            throw (T 'The zip is not a Scarlett16 package.' 'Ten zip to nie paczka Scarlett16.')
        }
        $version = '?'
        $script_ = [IO.File]::ReadAllText((Join-Path $root.FullName 'bin\scarlett16.ps1'))
        if ($script_ -match "\`$script:(?:App)?Version = '([0-9.]+(?:-test\.[0-9]+)?)'") { $version = $Matches[1] }
        foreach ($item in Get-ChildItem -LiteralPath $root.FullName -Force) {
            if ($script:Kept -contains $item.Name) { continue }
            $target = Join-Path $here $item.Name
            if (-not $item.PSIsContainer) { Copy-Item -LiteralPath $item.FullName -Destination $target -Force; continue }
            if ($item.Name -ne 'engine') { Sync-Folder $item.FullName $target; continue }
            # engine\: its folders as the new version has them; a runtime it does not ship (mfg\, fetched on
            # request) and bindings.ini stay.
            New-Item -ItemType Directory -Force $target | Out-Null
            foreach ($e in Get-ChildItem -LiteralPath $item.FullName -Force) {
                if ($e.PSIsContainer) { Sync-Folder $e.FullName (Join-Path $target $e.Name) }
                else { Copy-Item -LiteralPath $e.FullName -Destination (Join-Path $target $e.Name) -Force }
            }
        }
        Install-Defaults
        $version
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# The check at the start: the newest release's tag, asked in a background job at every start; the menu says
# when it is newer than this version. cache\update-check.txt keeps the last answer for a start with no network.
function Start-UpdateCheck {
    $script:UpdateStarted = $true
    $script:UpdateLatest = $null
    $script:UpdateJob = $null
    if ($script:Opt['check_updates'] -match '^(no|off|false|0)$') { return }
    $file = Join-Path $here 'cache\update-check.txt'
    if (Test-Path -LiteralPath $file) {
        $parts = ([IO.File]::ReadAllText($file)).Trim() -split '\|'
        if ($parts.Count -ge 2) { $script:UpdateLatest = $parts[1] }
    }
    try {
        $script:UpdateJob = Start-Job -ArgumentList $script:Repo -ScriptBlock {
            param($Repo)
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            [string](Invoke-RestMethod -UseBasicParsing -TimeoutSec 15 -Uri "https://api.github.com/repos/$Repo/releases/latest" `
                    -Headers @{ 'User-Agent' = 'Scarlett16-updater'; Accept = 'application/vnd.github+json' }).tag_name
        }
    } catch { }
}
# The newer version the check found, or $null; takes the job's answer once it is in.
function Get-UpdateNotice {
    $job = $script:UpdateJob
    if ($job -and $job.State -notin 'NotStarted', 'Running') {
        $script:UpdateJob = $null
        $tag = $null
        try { $tag = [string](Receive-Job -Job $job -ErrorAction Stop | Select-Object -Last 1) } catch { }
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        if ($tag) {
            $script:UpdateLatest = $tag -replace '^v', ''
            try {
                New-Item -ItemType Directory -Force (Join-Path $here 'cache') | Out-Null
                [IO.File]::WriteAllText((Join-Path $here 'cache\update-check.txt'), "$((Get-Date).ToString('o'))|$($script:UpdateLatest)")
            } catch { }
        }
    }
    if ($script:UpdateLatest -and (Test-Newer $script:UpdateLatest)) { $script:UpdateLatest } else { $null }
}

# At the start, before the menu: when the check finds a newer version (from GitHub within a moment, or the
# last answer when there is no network), a window asks whether to update now. Later goes on to the menu and asks again next start.
function Show-UpdatePrompt {
    $t = [Diagnostics.Stopwatch]::StartNew()
    while ($script:UpdateJob -and $t.ElapsedMilliseconds -lt 2500) { [void](Get-UpdateNotice); Start-Sleep -Milliseconds 100 }
    $new = Get-UpdateNotice
    if (-not $new) { return }
    $pick = Read-UiMenu -Title (T 'Update available' 'Dostępna aktualizacja') -Items @(
        @{ Label = (T "Update to $new now" "Aktualizuj teraz do $new"); Hint = "$($script:AppVersion) $([char]0x2192) $new"; Desc = (T 'Downloads it, checks its SHA-256 and replaces the program files; then the app starts again. Your shader cache, settings, saves, logs and game folder stay.' 'Pobiera ją, sprawdza SHA-256 i podmienia pliki programu, a potem aplikacja uruchamia się ponownie. Cache shaderów, ustawienia, zapisy, logi i folder gry zostają.') },
        @{ Label = (T 'Later' 'Później'); Hint = 'ESC'; Desc = (T 'Goes on to the menu. This window comes back at the next start; Update in the menu installs it any time.' 'Przechodzi do menu. To okno wróci przy następnym starcie; Aktualizacja w menu zainstaluje ją w każdej chwili.') }
    ) -Side { param($cv, $x, $y, $w, $h, $item) [void](Draw-Messages $cv $x $y $w @(@{ State = 'info'; Text = $item.Desc }, @{ State = 'hint'; Text = "https://github.com/$($script:Repo)/releases" }) ($y + $h - 1)) } -SideTitle (T 'About' 'Opis')
    if ($pick -eq 0) { Show-Update -Confirmed }
}

# The menu's update: asks GitHub for the newest release, downloads it with a progress bar, checks it and
# installs it; then the app starts again. -UpdateFrom <zip> installs a zip already on disk.
function Show-Update([string]$From, [switch]$Confirmed) {
    $title = T 'Update' 'Aktualizacja'
    $zip = $From
    if (-not $zip) {
        $latest = $null
        try {
            $job = Start-Job -ArgumentList $script:Repo, $script:ZipName -ScriptBlock {
                param($Repo, $Name)
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                try {
                    $r = Invoke-RestMethod -UseBasicParsing -TimeoutSec 20 -Uri "https://api.github.com/repos/$Repo/releases/latest" `
                        -Headers @{ 'User-Agent' = 'Scarlett16-updater'; Accept = 'application/vnd.github+json' }
                } catch {
                    # GitHub's latest release is never a test release: while there are only those, it answers 404.
                    $resp = $_.Exception.Response
                    if ($resp -and [int]$resp.StatusCode -eq 404) { return [pscustomobject]@{ NoRelease = $true } }
                    throw
                }
                $zip = @($r.assets | Where-Object { $_.name -eq $Name })[0]
                $sha = @($r.assets | Where-Object { $_.name -eq "$Name.sha256" })[0]
                [pscustomobject]@{ Tag = [string]$r.tag_name; ZipUrl = $zip.browser_download_url; Size = [long]$zip.size; ShaUrl = $sha.browser_download_url }
            }
            $latest = Wait-UiJob $job $title (T 'Asking GitHub for the newest version...' 'Sprawdzam na GitHubie najnowszą wersję...')
        } catch {
            Show-UiInfo -Title $title -Messages @(@{ State = 'err'; Text = (T 'GitHub did not answer: ' 'GitHub nie odpowiedział: ') + $_.Exception.Message }, @{ State = 'hint'; Text = "https://github.com/$($script:Repo)/releases" })
            return
        }
        if ($latest.NoRelease) {
            Show-UiInfo -Title $title -Rows @(@{ Label = (T 'This version' 'Ta wersja'); Value = $script:AppVersion; State = 'ok' }) -Messages @(
                @{ State = 'info'; Text = (T 'There is no release on GitHub yet, only test versions. Update installs releases; a test version is downloaded from the releases page.' 'Na GitHubie nie ma jeszcze wydania, są tylko wersje testowe. Aktualizacja instaluje wydania; wersję testową pobiera się ze strony wydań.') },
                @{ State = 'hint'; Text = "https://github.com/$($script:Repo)/releases" })
            return
        }
        $version = ([string]$latest.Tag) -replace '^v', ''
        if (-not (Test-Newer $version)) {
            $msgs = @(@{ State = 'ok'; Text = (T 'You have the newest version.' 'Masz najnowszą wersję.') })
            if ($script:AppVersion -match '-test\.') { $msgs += @{ State = 'info'; Text = (T 'This is a test version: Update offers the release that follows it.' 'To wersja testowa: Aktualizacja zaproponuje wydanie, które po niej przyjdzie.') } }
            Show-UiInfo -Title $title -Rows @(@{ Label = (T 'This version' 'Ta wersja'); Value = $script:AppVersion; State = 'ok' }, @{ Label = (T 'Newest' 'Najnowsza'); Value = $version }) -Messages $msgs
            return
        }
        if (-not $latest.ZipUrl -or -not $latest.ShaUrl) {
            Show-UiInfo -Title $title -Messages @(@{ State = 'err'; Text = (T "Version $version has no $($script:ZipName) with its SHA-256." "Wersja $version nie ma pliku $($script:ZipName) z SHA-256.") })
            return
        }
        $pick = if ($Confirmed) { 0 } else { Read-UiMenu -Title $title -Items @(
            @{ Label = (T "Update to $version" "Aktualizuj do $version"); Hint = "$([math]::Round($latest.Size / 1MB)) MB"; Desc = (T 'Downloads it, checks its SHA-256 and replaces the program files. Your shader cache, settings, saves, logs and game folder stay.' 'Pobiera ją, sprawdza SHA-256 i podmienia pliki programu. Cache shaderów, ustawienia, zapisy, logi i folder gry zostają.') },
            @{ Label = (T 'Not now' 'Nie teraz'); Hint = ''; Desc = (T 'Back to the menu.' 'Powrót do menu.') }
        ) -Side { param($cv, $x, $y, $w, $h, $item) [void](Draw-Messages $cv $x $y $w @(@{ State = 'info'; Text = $item.Desc }, @{ State = 'hint'; Text = "https://github.com/$($script:Repo)/releases/tag/$($latest.Tag)" }) ($y + $h - 1)) } -SideTitle (T 'About' 'Opis')
        }
        if ($pick -ne 0) { return }
        $zip = Join-Path ([IO.Path]::GetTempPath()) ("Scarlett16-$version.zip")
        Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue
        try {
            $job = Start-Job -ArgumentList $latest.ZipUrl, $zip -ScriptBlock {
                param($Url, $Path)
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                $wc = New-Object Net.WebClient
                $wc.Headers.Add('User-Agent', 'Scarlett16-updater')
                $wc.DownloadFile($Url, $Path)
            }
            $size = [double]$latest.Size
            [void](Wait-UiJob $job $title ((T 'Downloading ' 'Pobieram ') + $version + '...') { if ((Test-Path -LiteralPath $zip) -and $size -gt 0) { (Get-Item -LiteralPath $zip).Length / $size } else { 0 } }.GetNewClosure())
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $want = (((New-Object Net.WebClient).DownloadString($latest.ShaUrl)).Trim() -split '\s+')[0].ToUpperInvariant()
            $have = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToUpperInvariant()
            if ($want -ne $have) { throw (T "The download's SHA-256 does not match the release's: nothing was changed." 'SHA-256 pobranego pliku nie zgadza się z wydaniem: nic nie zmieniono.') }
        } catch {
            Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue
            Show-UiInfo -Title $title -Messages @(@{ State = 'err'; Text = $_.Exception.Message })
            return
        }
    }
    try {
        $installed = Install-Update $zip
        if ($installed -eq '?' -and $version) { $installed = $version }
    } catch {
        Show-UiInfo -Title $title -Messages @(@{ State = 'err'; Text = $_.Exception.Message }, @{ State = 'hint'; Text = (T 'Nothing of yours was touched: cache, data, logs and options.ini stay.' 'Twoje rzeczy są nietknięte: cache, data, logi i options.ini zostały.') })
        return
    } finally {
        if (-not $From) { Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue }
    }
    Show-UiInfo -Title $title -Rows @(@{ Label = (T 'Installed' 'Zainstalowano'); Value = $installed; State = 'ok' }) -Messages @(@{ State = 'ok'; Text = (T 'Updated. Your shader cache, settings and saves stayed. The app starts again now.' 'Zaktualizowano. Cache shaderów, ustawienia i zapisy zostały. Aplikacja uruchomi się teraz ponownie.') }) -Prompt (T 'restart' 'uruchom ponownie')
    $script:Restart = $true
    Remove-Item -LiteralPath (Join-Path $here 'cache\update-check.txt') -ErrorAction SilentlyContinue
}

# --- start ------------------------------------------------------------------------------
Install-Defaults
Read-Options
$build = Join-Path $here 'BUILD.txt'
$script:Version = $script:AppVersion
if (Test-Path -LiteralPath $build) {
    $commit = (((Get-Content -LiteralPath $build -TotalCount 1) -replace '^Scarlett16\s+', '') -split '-')[0]
    if ($commit.Length -ge 7) { $script:Version += " $([char]0x00B7) " + $commit.Substring(0, 7) }
}
$exitCode = 0
if (Start-InOwnWindow) { exit 0 }
try {
    # Asked while the screen starts; the answer comes at the menu (or in the window below).
    if (-not $UpdateFrom -and -not ($Play -or $Light)) { Start-UpdateCheck }
    Initialize-Ui (Join-Path $here 'cache')
    $go = $true
    if ($UpdateFrom) { Show-Update -From $UpdateFrom; $go = $false }
    elseif ($Setup -or -not (Test-GameDir (Get-GameDir))) { $go = Show-Setup }
    if ($go) {
        if ($Play -or $Light) { $exitCode = Invoke-Game -Intro:$Intro }
        else {
            Show-UpdatePrompt
            if (-not $script:Restart) { Show-Menu }
        }
    }
} catch {
    $err = $_
    try {
        Show-UiInfo -Title (T 'Something went wrong' 'Coś poszło nie tak') -Messages @(
            @{ State = 'err'; Text = $err.Exception.Message },
            @{ State = 'hint'; Text = "$($err.InvocationInfo.ScriptName):$($err.InvocationInfo.ScriptLineNumber)" }
        ) -Prompt (T 'close' 'zamknij')
    } catch {
        Close-Ui
        Write-Host $err.Exception.Message -ForegroundColor Red
        Write-Host "$($err.InvocationInfo.ScriptName):$($err.InvocationInfo.ScriptLineNumber)"
    }
    $exitCode = 1
} finally {
    Close-Ui
    if ($script:UpdateJob) { Remove-Job -Job $script:UpdateJob -Force -ErrorAction SilentlyContinue }
}
# After an update: the new version's app, in a window of its own.
if ($script:Restart) { Start-Process -FilePath (Join-Path $here 'scarlett16.cmd') -WorkingDirectory $here }
exit $exitCode
