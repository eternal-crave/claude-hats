# Shared helpers for Claude Hats. Dot-source this from the scripts in the install folder.
#
# How the pieces fit:
# - Every extra account gets its own Claude data folder (Claude's --user-data-dir), kept OUTSIDE
#   AppData. Claude is a Store (MSIX) app and Windows redirects its AppData writes; renaming files
#   through a folder link inside that redirected area fails, so profiles must live elsewhere.
# - The folders that hold an account's local sessions (Code tab, Cowork, Spaces, side-session notes)
#   are links to the main Claude's own folders. Sessions are filed by account ID inside them, so each
#   Claude shows the sessions of whoever is signed in to it, and an account sees the same sessions in
#   every Claude it signs in to.

$script:CAHome       = Split-Path -Parent $PSScriptRoot
$script:CAConfigPath = Join-Path $CAHome 'accounts.json'
$script:CALogPath    = Join-Path $CAHome 'logs\claude-accounts.log'
$script:CASharedAreas = @('claude-code-sessions', 'local-agent-mode-sessions', 'spaces-present', 'side-session-notes')
$script:CAMergeSkip   = @('skills-plugin')   # caches Claude rebuilds itself; never merged
# Accent colours. Hue only; saturation and lightness match Claude's own orange.
$script:CAColors = [ordered]@{ purple = 268; blue = 215; teal = 180; green = 140; pink = 325; red = 355; gold = 45 }

function Write-CALog([string]$Message) {
    $dir = Split-Path $CALogPath
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    if ((Test-Path $CALogPath) -and (Get-Item $CALogPath).Length -gt 1MB) { Move-Item $CALogPath "$CALogPath.old" -Force }
    Add-Content -Path $CALogPath -Value ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message)
}

# ---------- config ----------

function Get-CAConfig {
    if (-not (Test-Path $CAConfigPath)) { return $null }
    $c = Get-Content $CAConfigPath -Raw | ConvertFrom-Json
    if ($null -eq $c.accounts) { $c | Add-Member accounts @() -Force }
    $c.accounts = @($c.accounts)
    if ("$($c.claude.familyName)" -match '^Claude_[a-z0-9]{13}\z') { $script:CAFamilyName = $c.claude.familyName }
    $c
}

function Save-CAConfig($Config) {
    $Config.accounts = @($Config.accounts)
    $Config | ConvertTo-Json -Depth 6 | Set-Content -Path $CAConfigPath -Encoding UTF8
}

function Get-CAAccount($Config, [string]$Id) {
    @($Config.accounts) | Where-Object { $_.id -eq $Id } | Select-Object -First 1
}

function Resolve-CAPath([string]$Path) {
    if ([string]::IsNullOrEmpty($Path) -or [IO.Path]::IsPathRooted($Path)) { return $Path }
    Join-Path $CAHome $Path
}

function ConvertTo-CAId([string]$Name) {
    $id = ($Name.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    if (-not $id) { throw "Can't make an ID from the name '$Name'. Use letters or digits." }
    $id
}

function Get-CAAccent([double]$Hue) {
    # HSL(hue, 66.5%, 57.8%) -> #RRGGBB (the saturation/lightness of Claude's orange #DB704C)
    $s = 0.665; $l = 0.578
    $q = if ($l -lt 0.5) { $l * (1 + $s) } else { $l + $s - $l * $s }; $p = 2 * $l - $q; $h = $Hue / 360
    $f = { param($t) if ($t -lt 0) { $t += 1 }; if ($t -gt 1) { $t -= 1 }
        if ($t -lt 1 / 6) { $p + ($q - $p) * 6 * $t } elseif ($t -lt 0.5) { $q } elseif ($t -lt 2 / 3) { $p + ($q - $p) * (2 / 3 - $t) * 6 } else { $p } }
    '#{0:X2}{1:X2}{2:X2}' -f [int][math]::Round((& $f ($h + 1 / 3)) * 255), [int][math]::Round((& $f $h) * 255), [int][math]::Round((& $f ($h - 1 / 3)) * 255)
}

# ---------- Claude itself ----------

function Get-CAClaudePackage {
    Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue |
        Where-Object { $_.PackageFamilyName -like 'Claude_*' -and $_.Publisher -like '*O="Anthropic, PBC"*' } |
        Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
}

function Get-CAClaudeApp {
    $pkg = Get-CAClaudePackage
    if (-not $pkg) { return $null }
    $manifest = Get-Content (Join-Path $pkg.InstallLocation 'AppxManifest.xml') -Raw
    $alias = [regex]::Matches($manifest, 'Alias="([^"]+)"') | ForEach-Object { $_.Groups[1].Value } |
        Where-Object { $_ -match '^claude(-desktop)?\.exe$' } | Select-Object -First 1
    if (-not $alias) { $alias = 'claude-desktop.exe' }
    $logo = [regex]::Match($manifest, 'Square44x44Logo="([^"]+)"').Groups[1].Value
    [pscustomobject]@{
        FamilyName = $pkg.PackageFamilyName
        Version    = $pkg.Version
        Install    = $pkg.InstallLocation
        Alias      = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\$alias"
        LogoBase   = if ($logo) { Join-Path $pkg.InstallLocation ($logo -replace '\.png$', '') } else { $null }
    }
}

# The main Claude's data folder, as a real path on disk (never the redirected AppData view).
function Get-CAMainStore([string]$FamilyName) {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA ('Claude-Data\' + $FamilyName.ToLowerInvariant())),
        (Join-Path $env:LOCALAPPDATA "Packages\$FamilyName\LocalCache\Roaming\Claude")
    )
    foreach ($c in $candidates) { if (Test-Path (Join-Path $c 'claude-code-sessions')) { return $c } }
    $any = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Claude-Data') -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName 'claude-code-sessions') } | Select-Object -First 1
    if ($any) { return $any.FullName }
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    $null
}

# True when this PowerShell runs inside Claude's sandbox (for example started by Claude Code from
# the Claude app). Writes to AppData and HKCU land in Claude's private copy there, so the installer
# re-runs itself outside first.
function Test-CAInsideClaude([string]$FamilyName) {
    $name = 'claude-accounts-probe-' + [guid]::NewGuid().ToString('N')
    $probe = Join-Path $env:APPDATA $name
    $redirected = Join-Path $env:LOCALAPPDATA "Packages\$FamilyName\LocalCache\Roaming\$name"
    try {
        Set-Content -Path $probe -Value 'x'
        Test-Path -LiteralPath $redirected
    } finally {
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $redirected -Force -ErrorAction SilentlyContinue
    }
}

# ---------- running Claudes ----------

# The options part of a command line: everything before a lone "--". What follows "--" is a link
# that came from outside, so it must never be read as an option.
function Get-CASwitchText([string]$CommandLine) {
    if (-not $CommandLine) { return '' }
    $quoted = $false
    for ($i = 0; $i -lt $CommandLine.Length - 1; $i++) {
        $ch = $CommandLine[$i]
        if ($ch -eq '"') { $quoted = -not $quoted; continue }
        if ($quoted -or $ch -ne '-' -or $CommandLine[$i + 1] -ne '-') { continue }
        $before = $i -eq 0 -or [char]::IsWhiteSpace($CommandLine[$i - 1])
        $after = $i + 2 -ge $CommandLine.Length -or [char]::IsWhiteSpace($CommandLine[$i + 2])
        if ($before -and $after) { return $CommandLine.Substring(0, $i) }
    }
    $CommandLine
}

function Get-CADataDirArg([string]$CommandLine) {
    if ((Get-CASwitchText $CommandLine) -match '--user-data-dir=(?:"([^"]+)"|(\S+))') { if ($Matches[1]) { $Matches[1] } else { $Matches[2] } }
}

function Test-CASamePath([string]$A, [string]$B) {
    if (-not $A -or -not $B) { return $false }
    try { [IO.Path]::GetFullPath($A).TrimEnd('\') -ieq [IO.Path]::GetFullPath($B).TrimEnd('\') } catch { $false }
}

# True when $Path is $Parent or inside it.
function Test-CAPathWithin([string]$Path, [string]$Parent) {
    if (-not $Path -or -not $Parent) { return $false }
    try {
        $p = [IO.Path]::GetFullPath($Path).TrimEnd('\') + '\'
        $p.StartsWith([IO.Path]::GetFullPath($Parent).TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
    } catch { $false }
}

# Main processes of the Claude app (not its helpers, and not Claude Code, which is also claude.exe).
function Get-CAClaudeProcesses {
    $publisher = if ($script:CAFamilyName) { [regex]::Escape($script:CAFamilyName.Split('_')[1]) } else { '[a-z0-9]{13}' }
    $exe = '\\WindowsApps\\Claude_[^\\]+__' + $publisher + '\\app\\Claude\.exe\z'
    @(Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" | Where-Object {
        $_.ExecutablePath -match $exe -and (Get-CASwitchText $_.CommandLine) -notmatch '--type='
    } | Sort-Object CreationDate)
}

function Get-CAMainPid {
    Get-CAClaudeProcesses | Where-Object { -not (Get-CADataDirArg $_.CommandLine) } | Select-Object -First 1 -ExpandProperty ProcessId
}

function Get-CAAccountPid($Account) {
    Get-CAClaudeProcesses | Where-Object { Test-CASamePath (Get-CADataDirArg $_.CommandLine) $Account.dataDir } |
        Select-Object -First 1 -ExpandProperty ProcessId
}

# ---------- shared session folders ----------

function Get-CALinkTarget([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType -eq 'Junction') { @($item.Target)[0] }
}

# Copies a folder's files into another without losing anything.
# - A file that exists on both sides keeps the newer copy; the older target copy it replaces is
#   saved to $BackupDir\overwritten first.
# - A session the source deleted (deleted_<id> marker) is not copied back, and the target's older
#   copy of it is moved to $BackupDir\retired.
# Without $BackupDir, existing target files are never replaced or moved.
function Merge-CAFolder([string]$Source, [string]$Target, [string]$BackupDir) {
    $r = [ordered]@{ copied = 0; updated = 0; kept = 0; retired = 0; failed = 0 }
    if (-not (Test-Path -LiteralPath $Source)) { return [pscustomobject]$r }
    $srcRoot = '\\?\' + (Resolve-Path -LiteralPath $Source).ProviderPath.TrimEnd('\')
    $dstRoot = '\\?\' + [IO.Path]::GetFullPath($Target).TrimEnd('\')
    $bakRoot = if ($BackupDir) { '\\?\' + [IO.Path]::GetFullPath($BackupDir).TrimEnd('\') }
    foreach ($f in [IO.Directory]::EnumerateFiles($srcRoot, '*', [IO.SearchOption]::AllDirectories)) {
        $rel = $f.Substring($srcRoot.Length + 1)
        if ($CAMergeSkip -contains $rel.Split('\')[0]) { continue }
        $dst = $dstRoot + '\' + $rel
        $dir = [IO.Path]::GetDirectoryName($dst)
        $name = [IO.Path]::GetFileName($f)
        if ($name -match '^local_(.+)\.json$' -and [IO.File]::Exists($dir + '\deleted_' + $Matches[1])) { $r.kept++; continue }
        $exists = [IO.File]::Exists($dst)
        if ($exists -and (-not $bakRoot -or [IO.File]::GetLastWriteTimeUtc($dst) -ge [IO.File]::GetLastWriteTimeUtc($f))) { $r.kept++; continue }
        try {
            [void][IO.Directory]::CreateDirectory($dir)
            if ($exists) {
                $old = $bakRoot + '\overwritten\' + $rel
                if ([IO.File]::Exists($old)) { $old += '.' + [DateTime]::UtcNow.Ticks }
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($old))
                [IO.File]::Copy($dst, $old, $false)
            }
            [IO.File]::Copy($f, $dst, $true)
            if ($exists) { $r.updated++ } else { $r.copied++ }
        } catch { $r.failed++; continue }
        if ($bakRoot -and $name -match '^deleted_(.+)$') {
            $live = $dir + '\local_' + $Matches[1] + '.json'
            if ([IO.File]::Exists($live) -and [IO.File]::GetLastWriteTimeUtc($live) -le [IO.File]::GetLastWriteTimeUtc($f)) {
                $bak = $bakRoot + '\retired\' + [IO.Path]::Combine([IO.Path]::GetDirectoryName($rel), 'local_' + $Matches[1] + '.json')
                try {
                    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($bak))
                    if ([IO.File]::Exists($bak)) { $bak += '.' + [DateTime]::UtcNow.Ticks }
                    [IO.File]::Move($live, $bak)
                    $r.retired++
                } catch { $r.failed++ }
            }
        }
    }
    [pscustomobject]$r
}

# Makes each shared folder in an account's data folder a link to the main Claude's folder.
# Safe to run on every launch: links that are already right are left alone, a real folder is merged
# into the shared one and then kept as a backup, and a link that points somewhere old is re-pointed.
# Only call it while that account's Claude is closed.
function Connect-CASharedStore([string]$DataDir, [string]$Store, [string]$BackupRoot) {
    if (-not $Store -or -not (Test-Path $Store)) { throw "Main Claude data folder not found ($Store)." }
    if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Force $DataDir | Out-Null }
    $changes = @()
    foreach ($area in $CASharedAreas) {
        $link = Join-Path $DataDir $area
        $target = Join-Path $Store $area
        if (-not (Test-Path -LiteralPath $target)) { New-Item -ItemType Directory -Force $target | Out-Null }
        $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
        if ($item -and $item.LinkType -eq 'Junction') {
            if (Test-CASamePath (Get-CALinkTarget $link) $target) { continue }
            [IO.Directory]::Delete($link, $false)          # removes the link only, never what it points to
            $changes += "$area re-linked"
        } elseif ($item) {
            $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
            $bak = Join-Path $BackupRoot "$area-$stamp"
            $m = Merge-CAFolder $link $target $bak
            if ($m.failed) { throw "$area : $($m.failed) file(s) could not be copied into the shared folder; nothing was moved." }
            New-Item -ItemType Directory -Force (Split-Path $bak) | Out-Null
            Move-Item -LiteralPath $link -Destination $bak
            $changes += "$area merged (new $($m.copied), updated $($m.updated), kept $($m.kept), retired $($m.retired)); old folder kept in $bak"
        } else {
            $changes += "$area linked"
        }
        New-Item -ItemType Junction -Path $link -Target $target | Out-Null
    }
    $changes
}

# Removes the links (never their contents) so a data folder can be deleted safely.
function Disconnect-CASharedStore([string]$DataDir) {
    foreach ($area in $CASharedAreas) {
        $link = Join-Path $DataDir $area
        if (Get-CALinkTarget $link) { [IO.Directory]::Delete($link, $false) }
    }
    foreach ($area in $CASharedAreas) { if (Get-CALinkTarget (Join-Path $DataDir $area)) { return $false } }
    $true
}

# True for a plausible claude: link: only characters a URL may contain (no quotes, spaces or control
# characters), and a sane length. Links reach us from websites, so anything else is refused.
function Test-CAClaudeUrl([string]$Url) {
    $Url -and $Url.Length -le 4096 -and $Url -cmatch '^(?i:claude):[A-Za-z0-9\-._~:/?#\[\]@!$&''()*+,;=%]*\z'
}

# True if a folder contains any link (junction/symlink) at any depth. Never descends into links.
function Test-CAHasReparsePoint([string]$Dir) {
    $stack = New-Object System.Collections.Stack
    $stack.Push('\\?\' + [IO.Path]::GetFullPath($Dir).TrimEnd('\'))
    while ($stack.Count) {
        foreach ($sub in [IO.Directory]::EnumerateDirectories($stack.Pop())) {
            if ([IO.File]::GetAttributes($sub) -band [IO.FileAttributes]::ReparsePoint) { return $true }
            $stack.Push($sub)
        }
    }
    $false
}

# Deletes a folder and everything in it, but never follows a link: a junction or symlink inside it
# is removed as a link, and whatever it points to is left alone.
function Remove-CADirectory([string]$Dir) {
    $root = '\\?\' + [IO.Path]::GetFullPath($Dir).TrimEnd('\')
    if (-not [IO.Directory]::Exists($root)) { return }
    $link = [IO.FileAttributes]::ReparsePoint
    if ([IO.File]::GetAttributes($root) -band $link) { [IO.Directory]::Delete($root, $false); return }
    $dirs = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Stack
    $stack.Push($root)
    while ($stack.Count) {
        $d = $stack.Pop(); $dirs.Add($d)
        foreach ($sub in [IO.Directory]::GetDirectories($d)) {
            if ([IO.File]::GetAttributes($sub) -band $link) { [IO.Directory]::Delete($sub, $false) } else { $stack.Push($sub) }
        }
        foreach ($f in [IO.Directory]::GetFiles($d)) { [IO.File]::SetAttributes($f, [IO.FileAttributes]::Normal); [IO.File]::Delete($f) }
    }
    for ($i = $dirs.Count - 1; $i -ge 0; $i--) { [IO.Directory]::Delete($dirs[$i], $false) }
}

# Waits for a named lock. A lock whose owner crashed passes to the caller.
function Enter-CAMutex([Threading.Mutex]$Mutex, [int]$Timeout) {
    try { $Mutex.WaitOne($Timeout) } catch [Threading.AbandonedMutexException] { $true }
}

# Quote one argument for a Windows command line.
function ConvertTo-CAArg([string]$Value) { '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' }
