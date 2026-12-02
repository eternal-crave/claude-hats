# Opens one of your extra Claude accounts (optionally handing it a claude:// link) and keeps its
# windows on that account's own taskbar button. The Start menu, desktop and taskbar shortcuts made
# by install.ps1 run this.
#
# The first copy stays running in the background while that Claude is open (the "window tagger");
# later copies just launch or forward and exit.
param(
    [Parameter(Mandatory = $true)] [string]$Account,
    [string]$Url,
    [switch]$NoLaunch   # only start the window tagger for an account that is already open
)
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

$cfg = Get-CAConfig
$acct = if ($cfg) { Get-CAAccount $cfg $Account }
if (-not $acct) { Write-CALog "launch: unknown account '$Account'"; exit 1 }
if ($Url -and -not (Test-CAClaudeUrl $Url)) { Write-CALog "launch: refused a malformed claude: link"; $Url = $null }

$alias = $cfg.claude.alias
if (-not $alias -or -not (Test-Path $alias)) {
    $app = Get-CAClaudeApp
    if (-not $app) { Write-CALog 'launch: Claude Desktop is not installed'; exit 1 }
    $alias = $app.Alias
}

# Opens this account's Claude, handing it $Link if given. True when Claude was started.
# Before a fresh start, check the session folders are still linked to the shared ones (this also
# repairs them if a Claude update replaced them). Never while this account's Claude is open, and
# never at the same time as uninstall.ps1 works on the account (they share this lock).
function Start-CAAccount([string]$Link) {
    if (-not (Get-CAAccountPid $acct)) {
        $lock = New-Object Threading.Mutex($false, "Local\ClaudeAccounts.Setup.$($acct.id)")
        if (Enter-CAMutex $lock 15000) {
            try {
                $fresh = Get-CAConfig   # it may have been uninstalled while we waited
                if (-not ($fresh -and (Get-CAAccount $fresh $acct.id))) { Write-CALog "launch: account '$Account' was removed"; exit 1 }
                $store = Get-CAMainStore $fresh.claude.familyName
                foreach ($c in (Connect-CASharedStore $acct.dataDir $store (Join-Path $CAHome "backups\$($acct.id)"))) { Write-CALog "$($acct.name): $c" }
            } catch {
                Write-CALog "$($acct.name): could not link the shared session folders: $_"
            } finally { $lock.ReleaseMutex() }
        }
    }
    $launchArgs = @('--user-data-dir=' + (ConvertTo-CAArg $acct.dataDir))
    if ($Link) { $launchArgs += '--', (ConvertTo-CAArg $Link) }
    try { Start-Process -FilePath $alias -ArgumentList $launchArgs -ErrorAction Stop; $true }
    catch { Write-CALog "$($acct.name): could not start Claude: $_"; $false }
}

if (-not $NoLaunch) { [void](Start-CAAccount $Url) }

# ---------- window tagger ----------
$tagger = New-Object Threading.Mutex($false, "Local\ClaudeAccounts.Tagger.$($acct.id)")
if (-not (Enter-CAMutex $tagger 0)) { exit 0 }   # one is already running for this account

Add-Type -Path (Join-Path $PSScriptRoot 'lib\WindowTagger.cs')
$icon = Resolve-CAPath $acct.icon
[WindowTagger]::LoadIcons($icon)
$display = "Claude ($($acct.name))"
$relaunch = "$env:WINDIR\System32\conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File " +
    (ConvertTo-CAArg (Join-Path $PSScriptRoot 'launch.ps1')) + " -Account $($acct.id)"

function Wait-CAAccount([int]$Seconds) {
    $until = (Get-Date).AddSeconds($Seconds)
    do {
        $found = Get-CAAccountPid $acct
        if ($found) { return $found }
        Start-Sleep -Milliseconds 400
    } while ((Get-Date) -lt $until)
    $null
}

# The installed Claude version, or nothing while Windows is busy replacing it.
function Get-CAClaudeVersion {
    try { (Get-CAClaudePackage).Version } catch { $null }
}

# True when Claude's own log says Windows closed this Claude in the last few minutes. Claude writes
# "Windows session ending (close-app)" when Windows closes it to install an update; quitting it
# yourself writes nothing like that. Fails safe: if Claude words it differently one day, this is
# false and a closed account simply stays closed, as before.
function Test-CAClosedByWindows {
    $log = Join-Path $acct.dataDir 'logs\main.log'
    $line = $null
    try {
        $line = Get-Content -LiteralPath $log -Tail 20 -ErrorAction Stop |
            Where-Object { $_ -match 'Windows session ending \(close-app' } | Select-Object -Last 1
    } catch { return $false }
    if (-not $line -or "$line" -notmatch '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)') { return $false }
    $at = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
    ((Get-Date) - $at).TotalMinutes -lt 5
}

# After Windows closed this account's Claude: once the update is installed (the version changed),
# open the account again. Windows reopens only the main Claude after an update, because it doesn't
# know about --user-data-dir. Returns the account's new process ID, or nothing.
function Restore-CAAfterUpdate([string]$OldVersion, [int]$Seconds = 120) {
    $until = (Get-Date).AddSeconds($Seconds)
    do {
        $found = Wait-CAAccount 2   # it came back by itself after all
        if ($found) { return $found }
        $installed = Get-CAClaudeVersion
        if ($OldVersion -and $installed -and $installed -ne $OldVersion) {
            Write-CALog "$($acct.name): a Claude update ($OldVersion -> $installed) closed this account; reopening it"
            for ($i = 0; $i -lt 3; $i++) {
                if (Start-CAAccount) { return (Wait-CAAccount 30) }
                Start-Sleep -Seconds 5
            }
            return $null
        }
    } while ((Get-Date) -lt $until)
    Write-CALog "$($acct.name): Windows closed this account's Claude but no Claude update followed; leaving it closed"
    $null
}

$claudePid = Wait-CAAccount 30
while ($claudePid) {
    # Hold on to the process itself, so a new process that reuses the number isn't mistaken for it.
    $proc = Get-Process -Id $claudePid -ErrorAction SilentlyContinue
    $version = Get-CAClaudeVersion   # to recognise an update once this Claude closes
    $seen = New-Object 'System.Collections.Generic.HashSet[long]'
    $tick = 0
    while ($proc -and -not $(try { $proc.HasExited } catch { -not (Get-Process -Id $claudePid -ErrorAction SilentlyContinue) })) {
        foreach ($h in [WindowTagger]::TaskbarWindows([uint32]$claudePid)) {
            $isNew = $seen.Add($h.ToInt64())
            # New windows right away; every ~2 s re-check the rest in case Claude resets them.
            if ($isNew -or ($tick % 8 -eq 0 -and [WindowTagger]::ReadId($h) -ne $acct.appId)) {
                [void][WindowTagger]::Tag($h, $acct.appId, $relaunch, $display, "$icon,0")
            }
        }
        $tick++
        Start-Sleep -Milliseconds 250
    }
    # Closed. If Windows closed it for a Claude update, open it again once the update is in.
    # Otherwise keep going only if it comes straight back.
    $claudePid = if (Test-CAClosedByWindows) { Restore-CAAfterUpdate $version } else { Wait-CAAccount 20 }
}
