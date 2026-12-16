# Downloads Intel XeSS 3.0.2 (upscaler and frame generation) from Intel's own GitHub to engine\xess,
# checking the SHA-256 of the zip and of each file. / Pobiera Intel XeSS 3.0.2 i sprawdza SHA-256.
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $here 'engine\xess'
$url = 'https://github.com/intel/xess/releases/download/v3.0.2/XeSS_SDK_3.0.2.zip'
$zipSha = '88b8a373f30e33f3558a77a93e634f11b8132fc3047ea1a8edeead32b8471990'
$files = [ordered]@{
    'libxess.dll'    = @('bin/libxess.dll',    '251659dd84a3e84de67c886a4186e01f3eca49b00641906fe38bb6b807e5d5b7')
    'libxess_fg.dll' = @('bin/libxess_fg.dll', 'ec5e0c65e075570c6ede72618bb666d0be0c2e10b2ea9762c0fe8cb8e375ab27')
    'libxell.dll'    = @('bin/libxell.dll',    'd2030dcd694fda8f2ec7e044b13e6db8f0b56d4ba9113a5efad334e3f3ded8c7')
    'LICENSE.txt'    = @('LICENSE.txt',        '784be42c39a4a4d03cf85d88e15e59d75828fca773ce45b8dbfffbd7eaf208df')
}
function Get-Sha($path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant() }

$ok = $true
foreach ($n in $files.Keys) {
    $p = Join-Path $dest $n
    if (-not (Test-Path $p) -or (Get-Sha $p) -ne $files[$n][1]) { $ok = $false }
}
if ($ok) { Write-Host 'XeSS 3.0.2 jest już zainstalowany i sprawdzony w engine\xess. / XeSS 3.0.2 is already installed and checked in engine\xess.'; exit 0 }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('scarlett16-xess-' + [guid]::NewGuid())
New-Item -ItemType Directory -Force $tmp | Out-Null
try {
    $zip = Join-Path $tmp 'xess.zip'
    Write-Host "Pobieram XeSS 3.0.2 od Intela / Downloading XeSS 3.0.2 from Intel (github.com/intel/xess)..."
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    if ((Get-Sha $zip) -ne $zipSha) { throw 'pobrany plik się nie zgadza (inny SHA-256), nic nie zainstalowano / the download does not match (SHA-256), nothing installed' }
    Write-Host 'Pobieranie sprawdzone, rozpakowuję... / Download checked, extracting...'
    $out = Join-Path $tmp 'x'
    & "$env:SystemRoot\System32\tar.exe" -xf $zip -C (New-Item -ItemType Directory -Force $out).FullName
    if ($LASTEXITCODE -ne 0) { throw 'nie udało się rozpakować zipa / could not extract the zip' }
    foreach ($n in $files.Keys) {
        $src = Get-ChildItem -LiteralPath $out -Recurse -File | Where-Object { $_.FullName.Replace('\','/').EndsWith('/' + $files[$n][0]) } | Select-Object -First 1
        if (-not $src) { throw "w zipie nie ma / the zip has no $($files[$n][0])" }
        if ((Get-Sha $src.FullName) -ne $files[$n][1]) { throw "$n się nie zgadza / does not match (SHA-256)" }
    }
    New-Item -ItemType Directory -Force $dest | Out-Null
    foreach ($n in $files.Keys) {
        $src = Get-ChildItem -LiteralPath $out -Recurse -File | Where-Object { $_.FullName.Replace('\','/').EndsWith('/' + $files[$n][0]) } | Select-Object -First 1
        Copy-Item -LiteralPath $src.FullName -Destination (Join-Path $dest $n) -Force
    }
    Write-Host 'Gotowe: XeSS 3.0.2 w engine\xess. W grze wybierz XeSS w menu F10. / Done: pick XeSS in the F10 menu.'
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
