<#
.SYNOPSIS
  For contributors: draws the "Open in which Claude?" window with every set-up account to a PNG,
  so its design can be checked without opening a claude:// link.

.EXAMPLE
  .\tools\preview-chooser.ps1 -Out chooser-dark.png -Theme dark
#>
param(
    [Parameter(Mandatory = $true)] [string]$Out,
    [ValidateSet('auto', 'light', 'dark')] [string]$Theme = 'auto',
    [string]$InstallDir   # where accounts.json lives; defaults to this copy, then %USERPROFILE%\ClaudeAccounts
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\Common.ps1')
. (Join-Path $PSScriptRoot '..\lib\Chooser.ps1')

if (-not $InstallDir -and -not (Test-Path $CAConfigPath)) { $InstallDir = Join-Path $env:USERPROFILE 'ClaudeAccounts' }
if ($InstallDir) {
    $script:CAHome = [IO.Path]::GetFullPath($InstallDir)
    $script:CAConfigPath = Join-Path $CAHome 'accounts.json'
}
$cfg = Get-CAConfig
if (-not $cfg) { throw "No accounts.json in $CAHome. Run install.ps1 first, or pass -InstallDir." }

$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
Show-CAChooser (Get-CAChoices $cfg -All) 'login/callback' -Theme $Theme -RenderTo $path | Out-Null
Write-Host "Saved $path"
