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

# Before a fresh start, check the session folders are still linked to the shared ones (this also
# repairs them if a Claude update replaced them). Never while this account's Claude is open, and
# never at the same time as uninstall.ps1 works on the account (they share this lock).
if (-not $NoLaunch -and -not (Get-CAAccountPid $acct)) {
    $lock = New-Object Threading.Mutex($false, "Local\ClaudeAccounts.Setup.$($acct.id)")
    if (Enter-CAMutex $lock 15000) {
        try {
            $cfg = Get-CAConfig   # it may have been uninstalled while we waited
            if (-not ($cfg -and (Get-CAAccount $cfg $acct.id))) { Write-CALog "launch: account '$Account' was removed"; exit 1 }
            $store = Get-CAMainStore $cfg.claude.familyName
            foreach ($c in (Connect-CASharedStore $acct.dataDir $store (Join-Path $CAHome "backups\$($acct.id)"))) { Write-CALog "$($acct.name): $c" }
        } catch {
            Write-CALog "$($acct.name): could not link the shared session folders: $_"
        } finally { $lock.ReleaseMutex() }
    }
}

if (-not $NoLaunch) {
    $launchArgs = @('--user-data-dir=' + (ConvertTo-CAArg $acct.dataDir))
    if ($Url) { $launchArgs += '--', (ConvertTo-CAArg $Url) }
    Start-Process -FilePath $alias -ArgumentList $launchArgs
}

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

$claudePid = Wait-CAAccount 30
while ($claudePid) {
    # Hold on to the process itself, so a new process that reuses the number isn't mistaken for it.
    $proc = Get-Process -Id $claudePid -ErrorAction SilentlyContinue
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
    # Closed. If it comes straight back (an update restart), keep going.
    $claudePid = Wait-CAAccount 20
}
