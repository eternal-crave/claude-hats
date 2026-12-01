<#
.SYNOPSIS
  Removes an extra Claude account (or all of them) that install.ps1 added.

.DESCRIPTION
  Removes the account's shortcuts and its links to the shared session folders. Its sessions are
  never touched: they live in your main Claude's folders and stay visible wherever that account
  signs in. With -DeleteData its own data folder (sign-in, settings, caches) is deleted too.
  When the last account goes, the claude:// link router is unregistered as well.

.EXAMPLE
  .\uninstall.ps1 -Account work
.EXAMPLE
  .\uninstall.ps1 -All -DeleteData
#>
[CmdletBinding()]
param(
    [string]$Account,
    [switch]$All,
    [switch]$DeleteData,
    [string]$OutputFile   # internal: set when re-running outside Claude's sandbox
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

function Say([string]$Text) { Write-Host $Text; if ($OutputFile) { Add-Content -Path $OutputFile -Value $Text } }
function Stop-Uninstall([string]$Text) { Say "ERROR: $Text"; if ($OutputFile) { Add-Content $OutputFile 'EXIT 1' }; exit 1 }
trap { Stop-Uninstall "$_" }

$cfg = Get-CAConfig
if (-not $cfg) { Stop-Uninstall "No accounts are set up from this folder ($CAHome)." }
$app = Get-CAClaudeApp
$family = if ($app) { $app.FamilyName } else { $cfg.claude.familyName }

if (-not $OutputFile -and $family -and (Test-CAInsideClaude $family)) {
    if (-not $Account -and -not $All) { Stop-Uninstall 'This is running inside Claude. Pass -Account <id> or -All, or double-click Uninstall.cmd instead.' }
    $out = Join-Path $CAHome ('logs\uninstall-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date))
    $argText = foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) { if ($kv.Value.IsPresent) { "-$($kv.Key)" } }
        else { "-$($kv.Key) " + (ConvertTo-CAArg ([string]$kv.Value)) }
    }
    # Through a headless console, so no Terminal window opens (see install.ps1).
    $cmd = (ConvertTo-CAArg (Join-Path $env:WINDIR 'System32\conhost.exe')) + ' --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File ' + (ConvertTo-CAArg $PSCommandPath) +
        ' ' + ($argText -join ' ') + ' -OutputFile ' + (ConvertTo-CAArg $out)
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; CurrentDirectory = $CAHome }
    if ($r.ReturnValue -ne 0) { Stop-Uninstall "Couldn't start outside Claude (code $($r.ReturnValue))." }
    while (Get-Process -Id $r.ProcessId -ErrorAction SilentlyContinue) { Start-Sleep -Milliseconds 500 }
    $text = @(if (Test-Path $out) { Get-Content $out } else { 'The uninstaller gave no output.' })
    $text | Where-Object { $_ -notmatch '^EXIT \d' } | ForEach-Object { Write-Host $_ }
    exit $(if ($text -contains 'EXIT 0') { 0 } else { 1 })
}

$accounts = @(@($cfg.accounts) | Where-Object { $_ })
if (-not $Account -and -not $All) {
    if (-not $accounts) { $All = $true }
    else {
        Say 'Which account should be removed?'
        for ($i = 0; $i -lt $accounts.Count; $i++) { Say ("  {0}. {1}" -f ($i + 1), $accounts[$i].name) }
        Say '  A. All of them, and the link router'
        $pick = (Read-Host 'Choice').Trim()
        if ($pick -match '^[aA]$') { $All = $true }
        elseif ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $accounts.Count) { $Account = $accounts[[int]$pick - 1].id }
        else { Stop-Uninstall 'Nothing chosen.' }
        $DeleteData = (Read-Host 'Also delete its own data folder (sign-in, settings)? Sessions are kept either way. [y/N]') -match '^[yY]'
    }
}
$targets = if ($All) { $accounts } else { @($accounts | Where-Object { $_.id -eq $Account -or $_.name -eq $Account }) }
if (-not $All -and -not $targets) { Stop-Uninstall "No account called '$Account'." }

Add-Type -Path (Join-Path $CAHome 'lib\ShellLink.cs')
$pinDir = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
$profilesRoot = [IO.Path]::GetFullPath((Join-Path $CAHome 'profiles')).TrimEnd('\') + '\'
$removed = @()

foreach ($t in $targets) {
    # Same lock as launch.ps1, so the account can't be started and re-linked halfway through.
    $lock = New-Object Threading.Mutex($false, "Local\ClaudeAccounts.Setup.$($t.id)")
    if (-not (Enter-CAMutex $lock 15000)) { Say "Claude ($($t.name)) is starting right now. Run this again in a moment; skipped."; continue }
    try {
        if (Get-CAAccountPid $t) { Say "Claude ($($t.name)) is open. Close it and run this again; skipped."; continue }

        # Its window tagger, if one is still waiting around.
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
            Where-Object { $_.CommandLine -match 'launch\.ps1' -and $_.CommandLine -match ('-Account\s+"?' + [regex]::Escape($t.id) + '("|\s|$)') } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

        foreach ($dir in [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop')) {
            $l = Join-Path $dir "Claude ($($t.name)).lnk"
            if ((Test-Path $l) -and [ShellLinkAppId]::Get($l) -eq $t.appId) { Remove-Item $l -Force; Say "  removed $l" }
        }
        $pins = @(Get-ChildItem $pinDir -Filter *.lnk -ErrorAction SilentlyContinue | Where-Object { [ShellLinkAppId]::Get($_.FullName) -eq $t.appId })
        foreach ($p in $pins) { Say "  Unpin '$($p.BaseName)' from the taskbar yourself (right-click it > Unpin from taskbar)." }

        $deleteThis = $DeleteData -and (Test-Path $t.dataDir)
        if ($deleteThis) {
            # A session folder that isn't linked (say a Claude update replaced the link) still holds
            # sessions of its own. Move them into the shared store before anything is deleted.
            try {
                $store = Get-CAMainStore $cfg.claude.familyName
                foreach ($c in (Connect-CASharedStore $t.dataDir $store (Join-Path $CAHome "backups\$($t.id)"))) {
                    if ($c -notmatch ' linked$') { Say "  $c"; Write-CALog "$($t.name) (uninstall): $c" }
                }
            } catch {
                Say "  Couldn't move its session folders into the shared store ($_), so its data folder was kept."
                $deleteThis = $false
            }
        }
        if (-not (Disconnect-CASharedStore $t.dataDir)) { Say "  Couldn't remove the shared-folder links in $($t.dataDir); left it alone."; continue }
        if ($deleteThis) {
            $full = [IO.Path]::GetFullPath($t.dataDir)
            if (Test-CAHasReparsePoint $full) {
                # A folder link we didn't make. Leave the folder for the user to check.
                Say "  $full still contains a folder link, so it was not deleted. Check it and delete it yourself."
            } elseif ($full.StartsWith($profilesRoot, 'OrdinalIgnoreCase')) {
                try { Remove-CADirectory $full; Say "  deleted $full" }
                catch { Say "  Some of $full couldn't be deleted (a file in use?): $($_.Exception.Message)" }
            } else {
                Say "  $full is outside $profilesRoot, so it was left for you to delete."
            }
        } elseif (Test-Path $t.dataDir) {
            Say "  kept its data folder: $($t.dataDir)"
        }
        foreach ($ext in 'ico', 'png') { Remove-Item (Join-Path $CAHome "icons\$($t.id).$ext") -Force -ErrorAction SilentlyContinue }
        $removed += $t.id
        # Save before letting go of the lock, so a launch waiting on it sees the account is gone.
        $cfg.accounts = @($accounts | Where-Object { $removed -notcontains $_.id })
        Save-CAConfig $cfg
        Say "Removed Claude ($($t.name)). Its sessions are still in your main Claude's folders."
        Write-CALog "uninstalled account $($t.name) ($($t.id))"
    } finally { $lock.ReleaseMutex() }
}

$cfg.accounts = @($accounts | Where-Object { $removed -notcontains $_.id })
if ($cfg.accounts.Count -eq 0) {
    # Only unregister the router if it is this folder's router.
    $routerKey = 'HKCU:\Software\Classes\ClaudeAccountRouter.URL'
    $registered = (Get-ItemProperty "$routerKey\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
    if ($registered -and $registered.IndexOf((Join-Path $CAHome 'router.ps1'), [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        Remove-Item $routerKey -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item 'HKCU:\Software\ClaudeAccountRouter' -Recurse -Force -ErrorAction SilentlyContinue
        Remove-ItemProperty 'HKCU:\Software\RegisteredApplications' 'ClaudeAccountRouter' -ErrorAction SilentlyContinue
        Add-Type -Namespace CAUninstall -Name Shell -MemberDefinition '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int e, uint f, IntPtr a, IntPtr b);'
        [CAUninstall.Shell]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
        Say 'No accounts left: the claude:// link router is unregistered.'
    }
    Remove-Item $CAConfigPath -Force
    Say 'You can delete this folder now.'
}
if ($OutputFile) { Add-Content $OutputFile 'EXIT 0' }
