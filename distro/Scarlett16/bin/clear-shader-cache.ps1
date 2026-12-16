# Frees disk space by deleting the video driver's shader caches (NVIDIA DXCache/GLCache, AMD, Windows).
# Close the game first; the driver rebuilds them when it needs them.
# Zwalnia miejsce, kasując cache shaderów sterownika. Najpierw zamknij grę.
$ErrorActionPreference = 'Continue'
if (Get-Process -Name larp -ErrorAction SilentlyContinue) {
    Write-Warning 'Close the game first. / Najpierw zamknij grę.'; exit 1
}
$dirs = @(
    (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache'),
    (Join-Path $env:LOCALAPPDATA 'NVIDIA\GLCache'),
    (Join-Path $env:LOCALAPPDATA 'D3DSCache'),
    (Join-Path $env:LOCALAPPDATA 'AMD\DxCache'),
    (Join-Path $env:LOCALAPPDATA 'AMD\DxcCache')
)
$total = 0
foreach ($d in $dirs) {
    if (-not (Test-Path $d)) { continue }
    $size = (Get-ChildItem -LiteralPath $d -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    $total += [long]$size
    Write-Host ("{0}: {1:N0} MB" -f $d, ($size / 1MB))
}
Write-Host ("Freed / zwolniono: {0:N1} GB (files in use stay until a restart / pliki w użyciu zostają do restartu)." -f ($total / 1GB))
