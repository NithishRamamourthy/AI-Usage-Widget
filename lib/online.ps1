# ---------------------------------------------------------------- online ----
# Ported from clawd-usage-winwidget (MIT, see THIRD_PARTY_NOTICES.md) and adapted to the
# multi-app widget:
#   - remote sessions:   sessions on other machines (remoteSessions in config.json)
#   - service status:    Statuspage summary.json for each app that has one
#                        (status.claude.com for Claude, status.openai.com for Codex)
#   - account:           `claude auth status` -> plan and email
#   - Claude Code:       local `claude --version` vs the latest release, plus what's new
#   - widget updates:    the latest GitHub release of this widget (updateRepo); a click
#                        downloads its AIUsageWidget-Setup.exe and runs it silently
# Everything runs in the background (WebClient tasks, child processes) and is collected
# on the refresh tick, so the window never waits on the network. The smoke test runs
# offline: no network fetches, no account probe.

[System.Net.ServicePointManager]::SecurityProtocol =
    [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12

$script:OnlineEnabled = -not $env:AIW_SMOKE

function New-WidgetWebClient {
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [System.Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', 'AI-Usage-Widget')   # GitHub's API turns away requests without one
    $wc.Headers.Add('Cache-Control', 'no-cache')
    return $wc
}

# One background download per key: collects a finished one (through $parse), drops one
# hung for a minute, starts a new one every $everySec. Returns the last parsed result.
$script:NetFetch = @{}
function Step-NetFetch([string]$key, [string]$url, [double]$everySec, [scriptblock]$parse) {
    $r = $script:NetFetch[$key]
    if (-not $r) { $r = @{ task = $null; try = [datetime]::MinValue; at = [datetime]::MinValue; data = $null }; $script:NetFetch[$key] = $r }
    $now = Get-Date
    if ($r.task -and $r.task.IsCompleted) {
        if ($r.task.Status -eq 'RanToCompletion') {
            try { $d = & $parse ([string]$r.task.Result); if ($null -ne $d) { $r.data = $d; $r.at = $now } } catch {}
        }
        $r.task = $null
    } elseif ($r.task -and ($now - $r.try).TotalSeconds -gt 60) {
        $r.task = $null
    }
    if ($script:OnlineEnabled -and -not $r.task -and ($now - $r.try).TotalSeconds -ge $everySec) {
        $r.try = $now
        try { $r.task = (New-WidgetWebClient).DownloadStringTaskAsync($url) } catch { $r.task = $null }
    }
    return $r.data
}

# ---------------------------------------------------------- remote sessions ----
# Each source (URL or file path) returns { generatedAt, host, sessions = [ <session json> ] },
# already filtered to live sessions; a failed, hung or stale (>2 min) source adds nothing.
$RemoteStaleSeconds = 120

function ConvertTo-RemoteSessions([string]$text) {
    $j = $text | ConvertFrom-Json
    if ($j.generatedAt) {
        $age = ([datetimeoffset]::UtcNow - [datetimeoffset]::Parse([string]$j.generatedAt, [System.Globalization.CultureInfo]::InvariantCulture)).TotalSeconds
        if ($age -gt $RemoteStaleSeconds) { return ,@() }
    }
    $hostName = [string]$j.host
    $items = $(if ($null -ne $j.sessions) { $j.sessions } else { $j })
    $list = @()
    foreach ($s in @($items)) {
        if (-not $s -or $s -is [string]) { continue }
        $name = [string]$s.name
        if (-not $name -and $s.cwd) { $name = Split-Path -Leaf ([string]$s.cwd) }
        if (-not $name -and $s.sessionId) { $name = ([string]$s.sessionId).Substring(0, [math]::Min(8, ([string]$s.sessionId).Length)) }
        $list += @{ name = $name; cwd = [string]$s.cwd; busy = ($s.status -eq 'busy'); waiting = ($s.status -eq 'waiting')
                    waitingFor = [string]$s.waitingFor; sessionId = [string]$s.sessionId; host = $hostName }
    }
    return ,$list
}

# Remote sessions from all sources that answered recently, minus ones already seen locally
function Get-RemoteSessions($local) {
    $sources = @($script:Cfg.remoteSessions | Where-Object { $_ } | ForEach-Object { [string]$_ })
    if (-not $sources.Count) { return ,@() }
    $out = @()
    foreach ($src in $sources) {
        $uri = $(if ($src -match '^[a-z][a-z0-9+.-]+://') { $src }
                 else { (New-Object Uri ([System.IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($src)))).AbsoluteUri })
        # WebClient reads file:// too, so files go the same way (and work in the smoke test)
        $wasOnline = $script:OnlineEnabled
        if ($uri -like 'file:*') { $script:OnlineEnabled = $true }
        $list = Step-NetFetch "remote|$src" $uri ([math]::Max(3, [double]$script:Cfg.refreshSeconds - 1)) { param($t) ConvertTo-RemoteSessions $t }
        $script:OnlineEnabled = $wasOnline
        $r = $script:NetFetch["remote|$src"]
        if ($list -and ((Get-Date) - $r.at).TotalSeconds -le $RemoteStaleSeconds) { $out += $list }
    }
    $ids = @($local | ForEach-Object { $_.sessionId } | Where-Object { $_ })
    return ,@($out | Where-Object { -not $_.sessionId -or $ids -notcontains $_.sessionId })
}

# Hover text for the SESSIONS line: > working, ? waiting (for what), o idle, plus folder/host
function Format-SessionList($list) {
    $lines = @()
    foreach ($s in @($list | Sort-Object { if ($_.waiting) { 0 } elseif ($_.busy) { 1 } else { 2 } }, { $_.name })) {
        $mark = $(if ($s.waiting) { '?' } elseif ($s.busy) { [string][char]0x25B6 } else { [string][char]0x25CB })
        $line = "$mark  $($s.name)"
        if ($s.waiting -and $s.waitingFor) { $line += '  (' + (Lf 'waiting: {0}' $s.waitingFor) + ')' }
        $where = @()
        if ($s.cwd)  { $where += $s.cwd }
        if ($s.host) { $where += "@ $($s.host)" }
        if ($where.Count) { $line += "`n     " + ($where -join '  ') }
        $lines += $line
    }
    if (-not $lines.Count) { return (L 'No Claude Code sessions running') }
    return ("$([char]0x25B6) $(L 'working')   ?  $(L 'waiting for you')   $([char]0x25CB) $(L 'idle')`n`n" + ($lines -join "`n"))
}

# ----------------------------------------------------------- service status ----
function ConvertFrom-StatusSummary([string]$json) {
    $j = $json | ConvertFrom-Json
    $broken = @()
    foreach ($c in @($j.components)) {
        if ($c.group -or $c.status -eq 'operational') { continue }
        $broken += @{ name = ([string]$c.name -replace '\s*\(.*\)\s*$', ''); state = [string]$c.status }   # "Claude API (api...)" -> "Claude API"
    }
    return @{
        indicator   = [string]$j.status.indicator      # none / minor / major / critical / maintenance
        description = [string]$j.status.description
        incidents   = @($j.incidents | ForEach-Object { [string]$_.name })
        broken      = $broken
    }
}

function Get-ServiceStatus([string]$page) {
    if (-not $page -or -not $script:Cfg.showStatus) { return $null }
    return Step-NetFetch "status|$page" "$page/api/v2/summary.json" ([math]::Max(30, [double]$script:Cfg.statusIntervalSeconds)) { param($t) ConvertFrom-StatusSummary $t }
}

# @{ text; color; tip } for the card's service line
function Format-ServiceStatus($st, [string]$page) {
    if (-not $st) { return @{ text = (L 'Checking service status...'); color = '#FF71717A'; tip = $page } }
    $col = switch ($st.indicator) { 'none' { '#FF4ADE80' } 'minor' { '#FFFBBF24' } 'maintenance' { '#FF60A5FA' } default { '#FFF87171' } }
    $text = $(if ($st.indicator -eq 'none') { $st.description }
              elseif ($st.incidents.Count) { $st.incidents[0] }
              elseif ($st.broken.Count) { Lf 'Degraded: {0}' (($st.broken | ForEach-Object { $_.name }) -join ', ') }
              else { $st.description })
    $tip = @($st.description)
    foreach ($i in $st.incidents) { $tip += "• $i" }
    foreach ($b in $st.broken) { $tip += "$($b.name): $($b.state -replace '_', ' ')" }
    $tip += ''; $tip += (Lf 'Click to open {0}' $page)
    return @{ text = $text; color = $col; tip = ($tip -join "`n") }
}

# ------------------------------------------------------------------ account ----
$script:AccountState = @{ proc = $null; file = [System.IO.Path]::Combine($env:TEMP, "aiw-claude-auth-$PID.txt"); try = [datetime]::MinValue; data = $null }
$PlanNames = @{ max = 'Max'; pro = 'Pro'; team = 'Team'; enterprise = 'Enterprise'; free = 'Free' }

function ConvertFrom-AuthStatus([string]$json) {
    $j = $json | ConvertFrom-Json
    $plan = [string]$j.subscriptionType
    if ($PlanNames.ContainsKey($plan)) { $plan = $PlanNames[$plan] }
    elseif (-not $plan -and $j.authMethod -and $j.authMethod -ne 'claude.ai') { $plan = 'API' }
    return @{ loggedIn = [bool]$j.loggedIn; plan = $plan; email = [string]$j.email }
}

function Step-AccountProbe {
    $st = $script:AccountState
    $exe = $script:ClaudeState.exe
    if (-not $exe -or -not $script:Cfg.showAccount -or $env:AIW_SMOKE) { return }
    if ($st.proc) {
        if (-not $st.proc.HasExited) { return }
        $st.proc = $null
        try { $st.data = ConvertFrom-AuthStatus ([System.IO.File]::ReadAllText($st.file, [System.Text.Encoding]::UTF8)) } catch {}
    }
    if (((Get-Date) - $st.try).TotalSeconds -lt [math]::Max(60, [double]$script:Cfg.accountIntervalSeconds)) { return }
    $st.try = Get-Date
    try {
        $st.proc = Start-Process -FilePath $exe -ArgumentList 'auth', 'status' -WorkingDirectory $env:TEMP `
            -RedirectStandardOutput $st.file -WindowStyle Hidden -PassThru
    } catch { $st.proc = $null }
}

# ------------------------------------------------------- Claude Code version ----
$script:ClaudeVer = @{ proc = $null; file = [System.IO.Path]::Combine($env:TEMP, "aiw-claude-ver-$PID.txt"); try = [datetime]::MinValue; local = $null; updateProc = $null }
$ClaudeChangelogUrl  = 'https://raw.githubusercontent.com/anthropics/claude-code/main/CHANGELOG.md'
$ClaudeChangelogPage = 'https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md'

function Get-ClaudeUpdateChannel {
    try {
        $dir = $(if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { [System.IO.Path]::Combine($env:USERPROFILE, '.claude') })
        $s = [System.IO.File]::ReadAllText([System.IO.Path]::Combine($dir, 'settings.json'), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($s.autoUpdatesChannel -in @('stable', 'latest')) { return [string]$s.autoUpdatesChannel }
    } catch {}
    return 'latest'
}

function Step-ClaudeVersion {
    $v = $script:ClaudeVer
    $exe = $script:ClaudeState.exe
    if (-not $exe -or $env:AIW_SMOKE) { return }
    if ($v.proc) {
        if (-not $v.proc.HasExited) { return }
        $v.proc = $null
        try {
            $m = [regex]::Match([System.IO.File]::ReadAllText($v.file), '(\d+\.\d+\.\d+)')
            if ($m.Success) { $v.local = $m.Groups[1].Value }
        } catch {}
    }
    # Re-read every 10 minutes: Claude Code updates itself
    if (((Get-Date) - $v.try).TotalMinutes -lt 10) { return }
    $v.try = Get-Date
    try {
        $v.proc = Start-Process -FilePath $exe -ArgumentList '--version' -WorkingDirectory $env:TEMP `
            -RedirectStandardOutput $v.file -WindowStyle Hidden -PassThru
    } catch { $v.proc = $null }
}

function Get-ClaudeLatestVersion {
    return Step-NetFetch 'claude-latest' "https://downloads.claude.ai/claude-code-releases/$(Get-ClaudeUpdateChannel)" `
        ([math]::Max(300, [double]$script:Cfg.versionIntervalSeconds)) { param($t) $m = [regex]::Match($t, '^\s*(\d+\.\d+\.\d+)'); if ($m.Success) { $m.Groups[1].Value } }
}

function Test-NewerVersion([string]$latest, [string]$current) {
    if (-not $latest -or -not $current) { return $false }
    try { return ([version]$latest -gt [version]$current) } catch { return $false }
}

# Changelog entries for versions after $from up to $to (the official CHANGELOG.md)
function Get-ChangelogItems([string]$text, [string]$from, [string]$to) {
    $items = @()
    foreach ($chunk in ($text -split '(?m)^## ')) {
        $m = [regex]::Match($chunk, '^(\d+\.\d+\.\d+)')
        if (-not $m.Success) { continue }
        $ver = [version]$m.Groups[1].Value
        if ($ver -le [version]$from -or $ver -gt [version]$to) { continue }
        foreach ($line in ($chunk -split '\r?\n')) {
            if ($line -match '^\s*[-*]\s+(.+)$') { $items += ($Matches[1] -replace '`', '') }
        }
    }
    return ,$items
}

function Get-ClaudeChanges([string]$from, [string]$to) {
    # Only fetched while an update is waiting
    $text = Step-NetFetch 'claude-changelog' $ClaudeChangelogUrl 3600 { param($t) $t }
    if (-not $text) { return $null }
    return Get-ChangelogItems $text $from $to
}

# Runs `claude update` in a visible window, so you see how it went
function Start-ClaudeUpdate {
    $v = $script:ClaudeVer
    if (-not $script:ClaudeState.exe -or ($v.updateProc -and -not $v.updateProc.HasExited)) { return }
    $v.updateProc = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "`"`"$($script:ClaudeState.exe)`" update & pause`"" -PassThru
    $v.try = [datetime]::MinValue   # read the version again afterwards
}

# ----------------------------------------------------------- widget updates ----
$UpdateStatePath = [System.IO.Path]::Combine($script:Root, 'update-state.json')
$script:WidgetUpd = @{ dl = $null; dlFile = $null; failed = $null }

function ConvertFrom-ReleaseJson([string]$json) {
    $j = $json | ConvertFrom-Json
    $m = [regex]::Match([string]$j.tag_name, '(\d+\.\d+\.\d+)')
    if (-not $m.Success) { return $null }
    $notes = @()
    $body = [string]$j.body -replace '!\[[^\]]*\]\([^)]*\)', '' -replace '<img[^>]*>', ''
    foreach ($line in ($body -split '\r?\n')) {
        if ($line -match '^\s*[-*]\s+(.+)$') { $notes += ('• ' + ($Matches[1] -replace '\*\*', '' -replace '`', '')) }
    }
    $setup = @($j.assets | Where-Object { $_.name -like '*Setup*.exe' })[0]
    return @{ ver = $m.Groups[1].Value; url = [string]$j.html_url; notes = $notes
              setupUrl = $(if ($setup) { [string]$setup.browser_download_url } else { $null }) }
}

function Get-WidgetRelease {
    if (-not $script:Cfg.checkWidgetUpdates -or -not $script:Cfg.updateRepo) { return $null }
    $rel = Step-NetFetch 'widget-release' "https://api.github.com/repos/$($script:Cfg.updateRepo)/releases/latest" `
        ([math]::Max(600, [double]$script:Cfg.versionIntervalSeconds)) { param($t) ConvertFrom-ReleaseJson $t }
    if ($rel -and (Test-NewerVersion $rel.ver $WidgetVersion)) { Send-WidgetUpdateNotice $rel }
    return $rel
}

# A Windows notification once per new version, even across restarts
function Send-WidgetUpdateNotice($rel) {
    $state = @{}
    try { $j = [System.IO.File]::ReadAllText($UpdateStatePath) | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $state[$p.Name] = $p.Value } } catch {}
    if ($state.notified -eq $rel.ver) { return }
    $state.notified = $rel.ver
    try { ConvertTo-Json $state | Out-File $UpdateStatePath -Encoding utf8 } catch {}
    try { $script:Notify.ShowBalloonTip(8000, (Lf 'AI Usage Widget {0} is out' $rel.ver), (L 'Click the version line in the card''s details to update.'), [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
}

# A git checkout (your dev folder) is updated with git, so it only opens the release page
function Test-WidgetGitCopy { return (Test-Path ([System.IO.Path]::Combine($script:Root, '.git'))) }

# Download the release's setup and run it silently over this folder: it stops this widget,
# replaces the files (your config.json stays) and starts the new version.
function Start-WidgetUpdate($rel) {
    if (-not $rel) { return }
    if ((Test-WidgetGitCopy) -or -not $rel.setupUrl) { Start-Process $rel.url; return }
    $u = $script:WidgetUpd
    if ($u.dl -and -not $u.dl.IsCompleted) { return }
    $u.dlFile = [System.IO.Path]::Combine($env:TEMP, "AIUsageWidget-Setup-$($rel.ver).exe")
    $u.failed = $null
    try { $u.dl = (New-WidgetWebClient).DownloadFileTaskAsync($rel.setupUrl, $u.dlFile) }
    catch { $u.dl = $null; $u.failed = $_.Exception.Message }
}

function Step-WidgetUpdateDownload {
    $u = $script:WidgetUpd
    if (-not $u.dl -or -not $u.dl.IsCompleted) { return }
    $t = $u.dl; $u.dl = $null
    if ($t.Status -ne 'RanToCompletion' -or -not (Test-Path $u.dlFile)) { $u.failed = 'download failed'; return }
    Write-WidgetLog 'update' "running $([System.IO.Path]::GetFileName($u.dlFile)) over $($script:Root)"
    Start-Process -FilePath $u.dlFile -ArgumentList '/silent', "/dir=`"$($script:Root)`""
}

# ---------------------------------------------------------------- per tick ----
# Called on every refresh: collect finished probes, start due ones
function Update-OnlineProbes {
    Step-AccountProbe
    Step-ClaudeVersion
    Step-WidgetUpdateDownload
    foreach ($id in @($script:Snapshots.Keys)) {
        $s = $script:Snapshots[$id]
        if ($s -and $s.statusPage) { [void](Get-ServiceStatus $s.statusPage) }
    }
    [void](Get-ClaudeLatestVersion)
    $latest = $script:NetFetch['claude-latest'].data
    if (Test-NewerVersion $latest $script:ClaudeVer.local) { [void](Get-ClaudeChanges $script:ClaudeVer.local $latest) }
    [void](Get-WidgetRelease)
}
