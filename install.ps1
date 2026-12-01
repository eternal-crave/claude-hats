<#
.SYNOPSIS
  Adds another Claude Desktop account to this PC, with its own window, Start menu entry and
  taskbar button. Each account sees its own sessions in whichever Claude it is signed in to.

.DESCRIPTION
  Double-click Install.cmd and answer the questions, or run this script with parameters.
  Running it again with the same name repairs that account (shortcuts, icon, shared folders).

.PARAMETER Name        Name of the new account, e.g. Work. Shown on its shortcut and taskbar button.
.PARAMETER Color       purple, blue, teal, green, pink, red, gold, or a hue from 0 to 359.
.PARAMETER MainName    What to call the account in your normal Claude, e.g. Personal.
.PARAMETER ImportFrom  An existing Claude data folder (one you started with --user-data-dir) to move
                       into this account: its sign-in and settings are copied, its sessions shared.
.PARAMETER AppId       Advanced: keep the taskbar ID of an existing pin.
.EXAMPLE
  .\install.ps1 -Name Work -Color purple
#>
[CmdletBinding()]
param(
    [string]$Name,
    [string]$Color,
    [string]$MainName,
    [string]$ImportFrom,
    [string]$AppId,
    [switch]$NoDesktopShortcut,
    [switch]$Launch,
    [switch]$NoRouter,     # testing: leave the claude:// link router registration alone
    [string]$InstallDir,   # testing: install somewhere other than %USERPROFILE%\ClaudeAccounts
    [string]$OutputFile    # internal: set when the installer re-runs itself outside Claude's sandbox
)
$ErrorActionPreference = 'Stop'
$installDir = if ($InstallDir) { [IO.Path]::GetFullPath($InstallDir) } else { Join-Path $env:USERPROFILE 'ClaudeAccounts' }
$sourceDir = $PSScriptRoot
. (Join-Path $sourceDir 'lib\Common.ps1')
# Work on the install folder, wherever this copy of the script was started from.
$script:CAHome = $installDir
$script:CAConfigPath = Join-Path $installDir 'accounts.json'
$script:CALogPath = Join-Path $installDir 'logs\claude-accounts.log'

function Say([string]$Text) { Write-Host $Text; if ($OutputFile) { Add-Content -Path $OutputFile -Value $Text } }
function Stop-Install([string]$Text) { Say "ERROR: $Text"; if ($OutputFile) { Add-Content $OutputFile 'EXIT 1' }; exit 1 }
trap { Stop-Install "$_" }

$app = Get-CAClaudeApp
if (-not $app) { Stop-Install 'Claude Desktop is not installed. Get it from https://claude.ai/download first.' }

# ---------- leave Claude's sandbox if needed ----------
if (-not $OutputFile -and (Test-CAInsideClaude $app.FamilyName)) {
    if (-not $Name) { Stop-Install 'This is running inside Claude. Pass -Name (and -Color), or double-click Install.cmd instead.' }
    New-Item -ItemType Directory -Force (Join-Path $installDir 'logs') | Out-Null
    $out = Join-Path $installDir ('logs\install-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date))
    $argText = foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) { if ($kv.Value.IsPresent) { "-$($kv.Key)" } }
        else { "-$($kv.Key) " + (ConvertTo-CAArg ([string]$kv.Value)) }
    }
    # Through a headless console: where Windows Terminal is the default terminal, a plain
    # powershell.exe would get a visible Terminal window that -WindowStyle Hidden can't hide.
    $cmd = (ConvertTo-CAArg (Join-Path $env:WINDIR 'System32\conhost.exe')) + ' --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File ' + (ConvertTo-CAArg $PSCommandPath) +
        ' ' + ($argText -join ' ') + ' -OutputFile ' + (ConvertTo-CAArg $out)
    $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd; CurrentDirectory = $sourceDir }
    if ($r.ReturnValue -ne 0) { Stop-Install "Couldn't start the installer outside Claude (code $($r.ReturnValue))." }
    Write-Host 'Claude runs scripts in a sandbox, so the installer is running outside it...'
    while (Get-Process -Id $r.ProcessId -ErrorAction SilentlyContinue) { Start-Sleep -Milliseconds 500 }
    $text = @(if (Test-Path $out) { Get-Content $out } else { 'The installer gave no output.' })
    $text | Where-Object { $_ -notmatch '^EXIT \d' } | ForEach-Object { Write-Host $_ }
    exit $(if ($text -contains 'EXIT 0') { 0 } else { 1 })
}

# ---------- questions ----------
$cfg = Get-CAConfig
if (-not $Name) {
    Say ''
    Say 'Claude Hats: add another Claude account to this PC'
    Say ''
    if (-not $cfg -and -not $MainName) {
        $MainName = (Read-Host 'What should your normal Claude be called? [Personal]').Trim()
        if (-not $MainName) { $MainName = 'Personal' }
    }
    while (-not $Name) { $Name = (Read-Host 'Name for the new Claude account, e.g. Work').Trim() }
    if (-not $Color) { $Color = (Read-Host ('Colour (' + ($CAColors.Keys -join ', ') + ') [first unused]')).Trim() }
}
$Name = $Name.Trim()
# The name ends up in file names (shortcuts) and on screen: keep it to plain characters.
if ($Name -notmatch '^[\p{L}\p{N}][\p{L}\p{N} _.-]{0,29}$' -or $Name -match '[. ]$') {
    Stop-Install 'Use up to 30 letters, digits, spaces, dots, dashes or underscores, starting with a letter or digit.'
}
$id = ConvertTo-CAId $Name
if ($id -eq 'main') { Stop-Install "'main' is reserved for your normal Claude. Pick another name." }

$used = @(@($cfg.accounts) | Where-Object { $_ -and $_.id -ne $id } | ForEach-Object { [int]$_.hue })
if (-not $Color) { $Color = @($CAColors.Keys | Where-Object { $used -notcontains $CAColors[$_] })[0]; if (-not $Color) { $Color = 'purple' } }
$hue = if ($CAColors.Contains($Color.ToLowerInvariant())) { $CAColors[$Color.ToLowerInvariant()] }
       elseif ($Color -match '^\d{1,3}$' -and [int]$Color -lt 360) { [int]$Color }
       else { Stop-Install "Unknown colour '$Color'. Use $($CAColors.Keys -join ', ') or a hue from 0 to 359." }

# ---------- program files ----------
New-Item -ItemType Directory -Force (Join-Path $installDir 'lib'), (Join-Path $installDir 'icons'), (Join-Path $installDir 'logs') | Out-Null
if (-not (Test-CASamePath $sourceDir $installDir)) {
    foreach ($f in 'launch.ps1', 'router.ps1', 'install.ps1', 'uninstall.ps1', 'Install.cmd', 'Uninstall.cmd', 'README.md') {
        Copy-Item (Join-Path $sourceDir $f) $installDir -Force
    }
    Copy-Item (Join-Path $sourceDir 'lib\*') (Join-Path $installDir 'lib') -Force
}
@(Get-ChildItem $installDir -File) + @(Get-ChildItem (Join-Path $installDir 'lib') -File) | Unblock-File   # downloaded copies are marked "from the internet"

# ---------- config ----------
if (-not $cfg) {
    $cfg = [pscustomobject]@{
        version  = 1
        claude   = $null
        main     = [pscustomobject]@{ name = 'Personal'; accent = '#DB704C'; icon = 'icons\main.ico'; image = 'icons\main.png' }
        accounts = @()
    }
}
$cfg.claude = [pscustomobject]@{ familyName = $app.FamilyName; alias = $app.Alias }
if ($MainName) { $cfg.main.name = $MainName.Trim() }

$existing = Get-CAAccount $cfg $id
$acct = [pscustomobject]@{
    id      = $id
    name    = $Name
    hue     = $hue
    accent  = Get-CAAccent $hue
    dataDir = if ($existing) { $existing.dataDir } else { Join-Path $installDir "profiles\Claude-$id" }
    appId   = if ($AppId) { $AppId } elseif ($existing) { $existing.appId } else { "ClaudeAccounts.$id" }
    icon    = "icons\$id.ico"
    image   = "icons\$id.png"
}
Say ''
Say "Setting up Claude ($Name)..."

# ---------- icons ----------
Add-Type -ReferencedAssemblies System.Drawing -Path (Join-Path $installDir 'lib\IconMaker.cs')
$iconDir = Join-Path $installDir 'icons'
[IconMaker]::Write($app.LogoBase, -1, (Join-Path $iconDir 'main.ico'), (Join-Path $iconDir 'main.png'))
[IconMaker]::Write($app.LogoBase, $hue, (Join-Path $iconDir "$id.ico"), (Join-Path $iconDir "$id.png"))
Say "  icon: $Color"

$store = Get-CAMainStore $app.FamilyName
if (-not $store) { Stop-Install "Couldn't find your main Claude's data folder. Open Claude once, then run this again." }
$running = Get-CAAccountPid $acct

# ---------- import an existing data folder ----------
if ($ImportFrom) {
    if ($running) { Stop-Install "Close Claude ($Name) first." }
    $from = [IO.Path]::GetFullPath($ImportFrom).TrimEnd('\')
    $roaming = [IO.Path]::GetFullPath($env:APPDATA).TrimEnd('\') + '\'
    $cache = Join-Path $env:LOCALAPPDATA "Packages\$($app.FamilyName)\LocalCache\Roaming\"
    $oldPaths = @($from)
    # Claude saw an AppData path; Windows stored it in Claude's LocalCache. Use the real one, rewrite both.
    if ($from.StartsWith($roaming, 'OrdinalIgnoreCase')) {
        $real = $cache + $from.Substring($roaming.Length)
        if (Test-Path $real) { $oldPaths += $real; $from = $real }
    } elseif ($from.StartsWith($cache, 'OrdinalIgnoreCase')) {
        $oldPaths += $roaming + $from.Substring($cache.Length)
    }
    if (-not (Test-Path (Join-Path $from 'Local State'))) { Stop-Install "$ImportFrom doesn't look like a Claude data folder." }
    # Only a separate, stand-alone data folder can be imported: never the main Claude's own folder or
    # a folder this tool already manages, which would merge sessions into themselves.
    $protected = @($store, (Join-Path $env:APPDATA 'Claude'), ($cache + 'Claude'), $acct.dataDir) +
        @(@($cfg.accounts) | Where-Object { $_ } | ForEach-Object { $_.dataDir })
    foreach ($o in $oldPaths) {
        foreach ($p in $protected) {
            if ((Test-CAPathWithin $o $p) -or (Test-CAPathWithin $p $o)) { Stop-Install "$ImportFrom is (or holds) a Claude data folder that is already in use here, so it can't be imported." }
        }
    }
    foreach ($area in $CASharedAreas) {
        $a = Get-Item -LiteralPath (Join-Path $from $area) -Force -ErrorAction SilentlyContinue
        if ($a -and ($a.Attributes -band [IO.FileAttributes]::ReparsePoint)) { Stop-Install "$ImportFrom\$area is a folder link, so this folder is already shared and can't be imported." }
    }
    foreach ($p in Get-CAClaudeProcesses) {
        $d = Get-CADataDirArg $p.CommandLine
        foreach ($o in $oldPaths) { if (Test-CASamePath $d $o) { Stop-Install "Close the Claude that uses $ImportFrom first." } }
    }
    if ((Test-Path $acct.dataDir) -and (Get-ChildItem $acct.dataDir -Force | Select-Object -First 1)) {
        Stop-Install "$($acct.dataDir) already has data, so nothing was imported over it."
    }

    Say "  copying sign-in and settings from $ImportFrom"
    $skip = @('Cache', 'Code Cache', 'GPUCache', 'GrShaderCache', 'DawnGraphiteCache', 'DawnWebGPUCache', 'ShaderCache',
        'GPUPersistentCache', 'Crashpad', 'logs') + $CASharedAreas
    $xd = $skip | ForEach-Object { Join-Path $from $_ }
    robocopy $from $acct.dataDir /E /COPY:DAT /DCOPY:T /R:1 /W:1 /XJ /NFL /NDL /NJH /NJS /NP /XD @xd /XF lockfile | Out-Null
    if ($LASTEXITCODE -ge 8) { Stop-Install "Copying $from failed (robocopy code $LASTEXITCODE)." }

    $bak = Join-Path $installDir ("backups\$id\import-{0:yyyyMMdd-HHmmss}" -f (Get-Date))
    foreach ($area in $CASharedAreas) {
        $m = Merge-CAFolder (Join-Path $from $area) (Join-Path $store $area) (Join-Path $bak $area)
        if ($m.failed) { Stop-Install "$($m.failed) file(s) in $area couldn't be copied into the shared folder." }
        Say ("  {0}: {1} new, {2} updated, {3} already there" -f $area, $m.copied, $m.updated, $m.kept)
    }

    # Sessions remember absolute paths (for example "no folder" sessions' workspaces). Point them here.
    # Only whole folder paths are replaced (followed by "\" or the end of the JSON string), and each
    # file is swapped in whole, so an interrupted run never leaves a half-written session.
    $files = @([IO.Directory]::GetFiles($acct.dataDir, '*.json'))
    foreach ($area in 'claude-code-sessions', 'local-agent-mode-sessions') {
        foreach ($a in Get-ChildItem (Join-Path $from $area) -Directory -ErrorAction SilentlyContinue) {
            $dir = '\\?\' + (Join-Path $store "$area\$($a.Name)")
            if ([IO.Directory]::Exists($dir)) { $files += @([IO.Directory]::EnumerateFiles($dir, '*.json', [IO.SearchOption]::AllDirectories)) }
        }
    }
    $newEsc = $acct.dataDir.Replace('\', '\\').Replace('$', '$$'); $fixed = 0
    $utf8 = New-Object Text.UTF8Encoding($false)
    foreach ($f in $files) {
        $t = [IO.File]::ReadAllText($f); $n = $t
        foreach ($o in $oldPaths) {
            $n = [regex]::Replace($n, [regex]::Escape($o.Replace('\', '\\')) + '(?=\\\\|")', $newEsc, 'IgnoreCase')
        }
        if ($n -ne $t) {
            $tmp = $f + '.claude-hats-tmp'
            try {
                [IO.File]::WriteAllText($tmp, $n, $utf8)
                [IO.File]::Replace($tmp, $f, [NullString]::Value)   # a plain $null would arrive as ""
                $fixed++
            } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
        }
    }
    Say "  updated folder paths in $fixed file(s); the old folder was left as it was"
}

# ---------- shared session folders ----------
if ($running) {
    Say "  Claude ($Name) is open, so its session folders will be linked the next time it starts."
} else {
    $changes = Connect-CASharedStore $acct.dataDir $store (Join-Path $installDir "backups\$id")
    foreach ($c in $changes) { Say "  $c"; Write-CALog "$Name (install): $c" }
    if (-not $changes) { Say '  session folders already shared' }
}

# ---------- shortcuts ----------
Add-Type -Path (Join-Path $installDir 'lib\ShellLink.cs')
$ws = New-Object -ComObject WScript.Shell
$conhost = Join-Path $env:WINDIR 'System32\conhost.exe'
$launchArgs = '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File ' + (ConvertTo-CAArg (Join-Path $installDir 'launch.ps1')) + " -Account $id"
$iconPath = Join-Path $iconDir "$id.ico"
function Set-CAShortcut([string]$Path) {
    $s = $ws.CreateShortcut($Path)
    $s.TargetPath = $conhost; $s.Arguments = $launchArgs; $s.WorkingDirectory = $installDir
    $s.IconLocation = "$iconPath,0"; $s.Description = "Claude Desktop ($Name account)"
    $s.Save()
    [ShellLinkAppId]::Set($Path, $acct.appId)
}
$lnk = "Claude ($Name).lnk"
Set-CAShortcut (Join-Path ([Environment]::GetFolderPath('Programs')) $lnk); Say '  Start menu shortcut'
if (-not $NoDesktopShortcut) { Set-CAShortcut (Join-Path ([Environment]::GetFolderPath('Desktop')) $lnk); Say '  desktop shortcut' }
$pinDir = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
$pins = @(Get-ChildItem $pinDir -Filter *.lnk -ErrorAction SilentlyContinue | Where-Object { [ShellLinkAppId]::Get($_.FullName) -eq $acct.appId })
foreach ($p in $pins) { Set-CAShortcut $p.FullName; Say "  taskbar pin '$($p.BaseName)' updated" }

# ---------- claude:// link router ----------
$routerIsDefault = $true
if (-not $NoRouter) {
$routerCmd = (ConvertTo-CAArg $conhost) + ' --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File ' + (ConvertTo-CAArg (Join-Path $installDir 'router.ps1')) + ' "%1"'
$routerIcon = (Join-Path $iconDir 'main.ico') + ',0'
$p = 'HKCU:\Software\Classes\ClaudeAccountRouter.URL'
foreach ($k in "$p\shell\open\command", "$p\DefaultIcon", "$p\Application") { New-Item $k -Force | Out-Null }
Set-ItemProperty $p '(default)' 'URL:Claude link (account router)'
Set-ItemProperty $p 'URL Protocol' ''
Set-ItemProperty "$p\DefaultIcon" '(default)' $routerIcon
Set-ItemProperty "$p\Application" 'ApplicationName' 'Claude Account Router'
Set-ItemProperty "$p\Application" 'ApplicationIcon' $routerIcon
Set-ItemProperty "$p\shell\open" 'FriendlyAppName' 'Claude Account Router'
Set-ItemProperty "$p\shell\open\command" '(default)' $routerCmd
$c = 'HKCU:\Software\ClaudeAccountRouter\Capabilities'
New-Item "$c\URLAssociations" -Force | Out-Null
Set-ItemProperty $c 'ApplicationName' 'Claude Account Router'
Set-ItemProperty $c 'ApplicationDescription' 'Sends claude:// links to the right Claude account'
Set-ItemProperty $c 'ApplicationIcon' $routerIcon
Set-ItemProperty "$c\URLAssociations" 'claude' 'ClaudeAccountRouter.URL'
if (-not (Test-Path 'HKCU:\Software\RegisteredApplications')) { New-Item 'HKCU:\Software\RegisteredApplications' | Out-Null }
Set-ItemProperty 'HKCU:\Software\RegisteredApplications' 'ClaudeAccountRouter' 'Software\ClaudeAccountRouter\Capabilities'
Add-Type -Namespace CAInstall -Name Shell -MemberDefinition '[DllImport("shell32.dll")] public static extern void SHChangeNotify(int e, uint f, IntPtr a, IntPtr b);'
[CAInstall.Shell]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
# Windows 11 keeps the choice in UserChoiceLatest\ProgId; older builds in UserChoice.
$assoc = 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\claude'
$choices = @(
    (Get-ItemProperty "$assoc\UserChoiceLatest\ProgId" -ErrorAction SilentlyContinue).ProgId,
    (Get-ItemProperty "$assoc\UserChoiceLatest" -ErrorAction SilentlyContinue).ProgId,
    (Get-ItemProperty "$assoc\UserChoice" -ErrorAction SilentlyContinue).ProgId
) | Where-Object { $_ }
$routerIsDefault = @($choices)[0] -eq 'ClaudeAccountRouter.URL'
}

# ---------- save ----------
$cfg.accounts = @(@($cfg.accounts) | Where-Object { $_ -and $_.id -ne $id }) + $acct
Save-CAConfig $cfg
Write-CALog "installed account $Name ($id)"

Say ''
Say "Done. Claude ($Name) is in your Start menu$(if (-not $NoDesktopShortcut) { ' and on your desktop' })."
if ($ImportFrom) { Say '  - It keeps the sign-in it had. Sessions follow the account into whichever Claude it signs in to.' }
else { Say '  - Open it and sign in. Sessions follow the account into whichever Claude it signs in to.' }
if (-not $pins) { Say "  - To pin it: Start menu > right-click 'Claude ($Name)' > Pin to taskbar." }
if (-not $routerIsDefault) {
    Say '  - One-time step so browser sign-in reaches the right Claude: in the Settings page that opens,'
    Say "    choose 'Claude Account Router' for CLAUDE links (Settings > Apps > Default apps)."
    Start-Process 'ms-settings:defaultapps?registeredAppUser=ClaudeAccountRouter'
}
if ($Launch) {
    Start-Process $conhost -ArgumentList $launchArgs -WorkingDirectory $installDir
    Say "  - Opening Claude ($Name)..."
}
if ($OutputFile) { Add-Content $OutputFile 'EXIT 0' }
