# Sends claude:// links (sign-in callbacks, "open in Claude" links) to the right Claude account.
# - No Claude open      -> your main Claude (normal Windows behaviour).
# - One Claude open     -> that one. This is what makes browser sign-in work for extra accounts.
# - Several open        -> a small window asks which one.
# install.ps1 registers it; pick "Claude Account Router" for CLAUDE links in Settings > Default apps.
#
# Security: links come from any website or app, so the link is the only input this script takes.
# It has no other parameters a crafted link could add, it refuses extra arguments and links with
# characters a real claude:// link never contains, and it always hands the link to Claude after "--"
# so it can't be read as a Claude/Chromium option. Only one chooser window can be open at a time.
param([string]$Url)
. (Join-Path $PSScriptRoot 'lib\Common.ps1')
. (Join-Path $PSScriptRoot 'lib\Chooser.ps1')

function Get-SafeLink {
    # For the log and the chooser: the link's first two parts only, e.g. "login/callback". Never the
    # rest of the path or the query string, where sign-in links carry one-time codes.
    try {
        $u = [uri]$Url
        $first = @($u.AbsolutePath.Trim('/') -split '/')[0]
        $s = ($u.Host + $(if ($first) { '/' + $first })) -replace '[^A-Za-z0-9._/-]', ''
        if ($s) { $s } else { 'claude link' }
    } catch { 'claude link' }
}

function Write-RouterLog([string]$Message) { Write-CALog ('router  {0}  {1}' -f (Get-SafeLink), $Message) }

if ($args.Count) { $Url = ''; Write-CALog 'router  ignored: unexpected extra arguments (malformed or crafted link)'; exit 1 }
if (-not (Test-CAClaudeUrl $Url)) { $Url = ''; Write-CALog 'router  ignored: not a valid claude: link'; exit 1 }

$cfg = Get-CAConfig
$alias = if ($cfg -and $cfg.claude.alias -and (Test-Path $cfg.claude.alias)) { $cfg.claude.alias } else { (Get-CAClaudeApp).Alias }

$open = @(Get-CAChoices $cfg)
if ($open.Count -gt 1) {
    $gate = New-Object Threading.Mutex($false, 'Local\ClaudeAccounts.Chooser')
    if (-not (Enter-CAMutex $gate 0)) { Write-RouterLog 'ignored: the chooser is already open for another link'; exit 0 }
    try { $target = Show-CAChooser $open (Get-SafeLink) } finally { $gate.ReleaseMutex() }
} elseif ($open.Count -eq 1) { $target = $open[0].key }
else { $target = 'main' }

if (-not $target) { Write-RouterLog 'cancelled'; exit 0 }
$acct = if ($target -ne 'main') { Get-CAAccount $cfg $target }
if (-not $acct) {
    Start-Process $alias -ArgumentList '--', (ConvertTo-CAArg $Url)
    Write-RouterLog "sent to $(if ($cfg.main.name) { $cfg.main.name } else { 'main Claude' })"
} else {
    Write-RouterLog "sent to $($acct.name)"
    # Launches or forwards to that account, and stays as its window tagger if none is running.
    & (Join-Path $PSScriptRoot 'launch.ps1') -Account $acct.id -Url $Url
}
