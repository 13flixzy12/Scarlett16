#requires -Version 5.1

<#
.SYNOPSIS
Runs the engine's checks and tests without packaging or launching the game.
.EXAMPLE
.\scripts\check.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

function Invoke-Check([string]$Program, [string[]]$Arguments) {
    Write-Host "[$PWD] $Program $($Arguments -join ' ')"
    # Windows PowerShell treats redirected native progress on stderr as errors.
    # Clear the previous status so a process that fails to start cannot pass.
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = $null
    & $Program @Arguments
    if ($null -eq $global:LASTEXITCODE) { throw "Could not run $Program." }
    if ($global:LASTEXITCODE -ne 0) {
        throw "$Program $($Arguments -join ' ') failed with exit code $global:LASTEXITCODE."
    }
}

$repo = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
$cargo = (Get-Command cargo -CommandType Application | Select-Object -First 1).Source
Push-Location -LiteralPath $repo
try {
    Invoke-Check $cargo @('check', '--locked', '--workspace')
    Invoke-Check $cargo @('test', '--locked', '--lib', '-p', 'larp-gpu', '-p', 'larp-shader', '-p', 'larp-hle', '-p', 'larp-game')
    Invoke-Check $cargo @('test', '--locked', '-p', 'larp')
    # The player package's and these scripts must parse in Windows PowerShell 5.1.
    foreach ($script in @(Get-ChildItem -LiteralPath (Join-Path $repo 'distro') -Recurse -Filter '*.ps1') + @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1')) {
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$null, [ref]$errors)
        if ($errors.Count) { throw "$($script.FullName): $($errors[0].Message) (line $($errors[0].Extent.StartLineNumber))" }
    }
} finally {
    Pop-Location
}
Write-Host 'Checks passed.'
