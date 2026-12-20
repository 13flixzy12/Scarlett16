# Downloads the Universal MFG-Unlocker 1.7.3 (DLSS frame generation on RTX 20/30, up to 4x on RTX 40/50) from its
# author's GitHub (dashdogy/MFG-Unlocker) to engine\mfg, checking the SHA-256 of the zip and of the file.
# The app runs it by itself at the start on an RTX card. / Pobiera MFG-Unlocker 1.7.3 i sprawdza SHA-256.
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $here 'engine\mfg'
$url = 'https://github.com/dashdogy/MFG-Unlocker/releases/download/v1.7.3/MFGUnlocker-v1.7.3.zip'
$zipSha = '004a22747fd00aa0ea906b5d9a6f2f7ef35578631b7f3849da73cba811cd1222'
$name = 'MFGUnlocker.dll'
$fileSha = 'ae31d1d40ad47c017e7a61c94b40ee828475ebc544bf4a84711c70b7fa46db7c'
function Get-Sha($path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant() }

$target = Join-Path $dest $name
if ((Test-Path -LiteralPath $target) -and (Get-Sha $target) -eq $fileSha) { Write-Host 'MFG-Unlocker 1.7.3 jest już w engine\mfg. / MFG-Unlocker 1.7.3 is already in engine\mfg.'; exit 0 }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('scarlett16-mfg-' + [guid]::NewGuid())
New-Item -ItemType Directory -Force $tmp | Out-Null
try {
    $zip = Join-Path $tmp 'mfg.zip'
    Write-Host 'Pobieram MFG-Unlocker 1.7.3 / Downloading MFG-Unlocker 1.7.3 (github.com/dashdogy/MFG-Unlocker)...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    if ((Get-Sha $zip) -ne $zipSha) { throw 'pobrany plik się nie zgadza (inny SHA-256), nic nie zainstalowano / the download does not match (SHA-256), nothing installed' }
    $out = Join-Path $tmp 'x'
    & "$env:SystemRoot\System32\tar.exe" -xf $zip -C (New-Item -ItemType Directory -Force $out).FullName
    if ($LASTEXITCODE -ne 0) { throw 'nie udało się rozpakować zipa / could not extract the zip' }
    $src = Get-ChildItem -LiteralPath $out -Recurse -File | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if (-not $src) { throw "w zipie nie ma / the zip has no $name" }
    if ((Get-Sha $src.FullName) -ne $fileSha) { throw "$name się nie zgadza / does not match (SHA-256)" }
    New-Item -ItemType Directory -Force $dest | Out-Null
    Copy-Item -LiteralPath $src.FullName -Destination $target -Force
    Write-Host 'Gotowe: MFG-Unlocker w engine\mfg. / Done: MFG-Unlocker in engine\mfg.'
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
