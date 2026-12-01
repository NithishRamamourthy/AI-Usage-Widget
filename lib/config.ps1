# ---------------------------------------------------------------- config ----
# Loads and saves config.json with hot-reload support when edited on disk.

$DefaultAppConfigs = [ordered]@{
    claude      = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'session'; dailyTokenTarget = 12000000 }
    codex       = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'session'; dailyTokenTarget = 8000000 }
    antigravity = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'session'; dailyTokenTarget = 35000000 }
    openchamber = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'budget';  dailyBudgetUsd = 15.0; dailyTokenTarget = 12000000 }
}

$DefaultConfig = [ordered]@{
    refreshSeconds             = 8
    claudeUsageIntervalSeconds = 90
    antigravityUsageIntervalSeconds = 120   # how often `agy -p /usage` refreshes Antigravity's real quotas
    activeCooldownMinutes      = 10
    idleBehavior               = 'dot'   # 'dot' = tiny AI Idle pill, 'hide' = hide pill until an app is active
    showPill                   = $true
    pillStyle                  = 'terrarium' # 'terrarium' (#5), 'mascot-bars' (#1), 'rings' (#3), 'capsules' (#4)
    pillOnAutoHide             = 'follow' # auto-hide taskbar: 'follow' = hide/show with it, 'float' = always visible by the tray
    hideFlyoutOnOutsideClick   = $true   # clicking anywhere outside the widget hides the card
    pillShowWeekly             = $false  # pill: $false = 5-hour usage only, $true = 5-hour + weekly (e.g. "42%·79%")
    mascotsRestWhenIdle        = $true   # mascots stand still while no app is working on a task
    accent                     = $null   # your own accent colour (#RRGGBB) for the cards' weekly bar; empty = theme's
    trayResetClock             = $false  # tray tooltip: reset as clock time (resets 14:50) instead of a countdown
    showMascot                 = $true   # card: the pet
    showSky                    = $true   # card: the sky behind the pet
    showSessions               = $true   # card: the sessions line
    showStats                  = $true   # card details: the 24h / 7d stats
    # ---- Clawd's panel (from clawd-usage-winwidget; same keys) ----
    language                   = 'en'    # UI language: en, ru, fr, pt-BR, es
    showAdvisor                = $true   # tips about the computer: disk space, autostart, unused apps (local, read-only)
    advisorIntervalMinutes     = 30
    advisorDiskGB              = 10
    advisorJunkGB              = 5
    advisorUnusedDays          = 90
    advisorUptimeDays          = 7
    advisorMemPercent          = 40
    showChat                   = $true   # chat with Clawd in the panel (uses your plan's limits)
    chatModel                  = 'sonnet'
    chatTimeoutSeconds         = 300
    chatCompact                = $true   # short replies and quick checks; off = a full agent, no time limit
    chatAutoRun                = $false  # run Clawd's scripts without the Run click (AUTO in the panel)
    chatBypass                 = $false  # Full access: the chat in bypassPermissions mode
    quickModel                 = 'haiku' # small jobs: unclear reminder times, recurring tasks
    showReminders              = $true
    showTasks                  = $true
    showActions                = $true
    showLists                  = $true
    tasksMaxPercent            = 80      # tasks wait while the session or the week is at this % or more
    jobsNoAdmin                = $true
    clawdHome                  = $null   # Clawd's folder; empty = %USERPROFILE%\Clawd
    clawdSession               = $false  # keep Clawd's own Claude Code session running there (Remote Control)
    clawdSessionName           = 'ai-usage-widget'
    clawdSessionAdmin          = $false
    clawdSessionHidden         = $true
    skyMode                    = 'real'  # an app's sky 'auto': 'real' = time of day + live weather, 'app' = the app's own sky
    weatherIntervalSeconds     = 900     # how often to fetch the weather (Open-Meteo, met.no fallback)
    weatherLat                 = $null   # coordinates for the weather; empty = rough location by IP (ipwho.is)
    weatherLon                 = $null
    showHistory                = $true   # card details: 7-day chart of 5h/weekly % and (Claude) top projects
    showStatus                 = $true   # card: service status line (status.claude.com, status.openai.com)
    statusIntervalSeconds      = 120
    showAccount                = $true   # Claude card footer: plan and email from `claude auth status`
    accountIntervalSeconds     = 600
    versionIntervalSeconds     = 3600    # how often to look for Claude Code and widget updates
    checkWidgetUpdates         = $true   # look for new releases of this widget (updateRepo on GitHub)
    updateRepo                 = 'NithishRamamourthy/AI-Usage-Widget'
    remoteSessions             = @()     # sessions on other machines: URLs or file paths (see README)
    petOrder                   = 'cycle' # petting plays: 'cycle' = every animation in order, 'random' = random (never the same twice in a row)
    notifyOnLimits             = $true   # Windows notification when a real limit crosses warnPercent / critPercent
    showFlyoutOnStart          = $true
    expanded                   = $false
    scale                      = 1.15
    pillScale                  = 1.0
    opacity                    = 0.98
    topmost                    = $true
    warnPercent                = 65
    critPercent                = 85
    theme                      = 'auto'  # auto, classic, oled, midnight, mocha, forest, cyberpunk, space, ocean
    pillLeft                   = $null
    pillTop                    = $null
    flyoutLeft                 = $null
    flyoutTop                  = $null
    apps                       = $DefaultAppConfigs
}

$script:LastConfigWrite = [datetime]::MinValue

# ------------------------------------------------------------------ logging ----
# One place that writes widget-error.log, so it can't grow forever. The smoke test
# points AIW_LOG_FILE at its own file so it never touches (or deletes) the real log.
$script:LogPath = $(if ($env:AIW_LOG_FILE) { $env:AIW_LOG_FILE } else { [System.IO.Path]::Combine($script:Root, 'widget-error.log') })
$LogMaxBytes = 256KB
$LogKeepLines = 500

function Write-WidgetLog([string]$kind, [string]$message) {
    try {
        $line = "$(Get-Date -Format s)`t${kind}: $message"
        [System.IO.File]::AppendAllText($script:LogPath, $line + [Environment]::NewLine, [System.Text.Encoding]::UTF8)
        if ((New-Object System.IO.FileInfo $script:LogPath).Length -gt $LogMaxBytes) {
            $lines = [System.IO.File]::ReadAllLines($script:LogPath, [System.Text.Encoding]::UTF8)
            $keep  = $lines[[math]::Max(0, $lines.Count - $LogKeepLines)..($lines.Count - 1)]
            [System.IO.File]::WriteAllLines($script:LogPath, $keep, [System.Text.Encoding]::UTF8)
        }
    } catch {}
}

# ------------------------------------------------------------ temp cleanup ----
# Probe output files carry the widget's PID; only a normal Exit deletes them, so crashes
# and forced restarts leave them behind. Remove any whose process is no longer running.
function Clear-StaleTempFiles {
    $tmp = $env:TEMP
    foreach ($f in @(Get-ChildItem $tmp -File -Filter 'aiw-*' -ErrorAction SilentlyContinue)) {
        if ($f.Name -notmatch '^aiw-(?:claude-usage|claude-auth|claude-ver|antigravity-usage|antigravity-cli|openchamber)-(\d+)\.(?:txt|err|json|log)$') { continue }
        $ownerPid = [int]$Matches[1]
        if ($ownerPid -eq $PID -or (Get-Process -Id $ownerPid -ErrorAction SilentlyContinue)) { continue }
        try { $f.Delete() } catch {}
    }
    # Smoke-test screenshot folders (tools\smoke.ps1): keep a day's worth for inspection
    foreach ($d in @(Get-ChildItem $tmp -Directory -Filter 'aiw-smoke-*' -ErrorAction SilentlyContinue)) {
        if ($d.Name -notmatch '^aiw-smoke-(\d+)$' -or $d.LastWriteTime -gt (Get-Date).AddDays(-1)) { continue }
        if (Get-Process -Id ([int]$Matches[1]) -ErrorAction SilentlyContinue) { continue }
        try { $d.Delete($true) } catch {}
    }
}

function Load-Config {
    $cfg = [ordered]@{}
    foreach ($k in $DefaultConfig.Keys) {
        if ($k -eq 'apps') {
            $appsMap = [ordered]@{}
            foreach ($ak in $DefaultAppConfigs.Keys) {
                $sub = [ordered]@{}
                foreach ($sk in $DefaultAppConfigs[$ak].Keys) { $sub[$sk] = $DefaultAppConfigs[$ak][$sk] }
                $appsMap[$ak] = $sub
            }
            $cfg['apps'] = $appsMap
        } else {
            $cfg[$k] = $DefaultConfig[$k]
        }
    }

    if (Test-Path $script:ConfigPath) {
        try {
            $item = Get-Item $script:ConfigPath -ErrorAction Stop
            $script:LastConfigWrite = $item.LastWriteTimeUtc
            $text = [System.IO.File]::ReadAllText($script:ConfigPath, [System.Text.Encoding]::UTF8)
            try { $raw = $text | ConvertFrom-Json -ErrorAction Stop }
            catch {
                # Keep the unreadable file instead of letting the next save overwrite it with defaults
                $bad = "$($script:ConfigPath).bad-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                try { [System.IO.File]::Copy($script:ConfigPath, $bad, $true) } catch {}
                Write-WidgetLog 'config' "config.json is not valid JSON ($($_.Exception.Message)); using defaults, original kept as $([System.IO.Path]::GetFileName($bad))"
                return $cfg
            }
            foreach ($p in $raw.PSObject.Properties) {
                if ($p.Name -eq 'apps' -and $null -ne $p.Value) {
                    foreach ($ap in $p.Value.PSObject.Properties) {
                        if (-not $cfg['apps'].Contains($ap.Name)) {
                            $cfg['apps'][$ap.Name] = [ordered]@{}
                        }
                        foreach ($sp in $ap.Value.PSObject.Properties) {
                            $cfg['apps'][$ap.Name][$sp.Name] = $sp.Value
                        }
                    }
                } elseif ($cfg.Contains($p.Name)) {
                    $cfg[$p.Name] = $p.Value
                }
            }
        } catch {}
    }
    return $cfg
}

# Write to a temp file first, then swap it in, so a crash mid-write can't leave a
# truncated config.json (which would silently reset every setting on next launch).
function Save-Config($cfg) {
    $tmp = "$($script:ConfigPath).tmp"
    try {
        $json = [PSCustomObject]$cfg | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText($tmp, $json, [System.Text.Encoding]::UTF8)
        if ([System.IO.File]::Exists($script:ConfigPath)) {
            [System.IO.File]::Replace($tmp, $script:ConfigPath, [NullString]::Value)
        } else {
            [System.IO.File]::Move($tmp, $script:ConfigPath)
        }
        $script:LastConfigWrite = (Get-Item $script:ConfigPath).LastWriteTimeUtc
    } catch {
        Write-WidgetLog 'config' "could not save config.json: $($_.Exception.Message)"
        try { if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) } } catch {}
    }
}

function Test-ConfigChanged {
    if (-not (Test-Path $script:ConfigPath)) { return $false }
    try {
        $w = (Get-Item $script:ConfigPath).LastWriteTimeUtc
        if ($w -gt $script:LastConfigWrite.AddMilliseconds(200)) {
            $script:Cfg = Load-Config
            return $true
        }
    } catch {}
    return $false
}

function Get-AppCfg([string]$appId) {
    if ($script:Cfg.apps -and $script:Cfg.apps.Contains($appId)) {
        return $script:Cfg.apps[$appId]
    }
    return [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'session'; dailyTokenTarget = 1500000 }
}

function Format-CompactTokens([int64]$n) {
    if ($n -ge 1000000) { return ('{0:0.0}M' -f ($n / 1000000.0)) }
    if ($n -ge 1000)    { return ('{0:0}k' -f ($n / 1000.0)) }
    return "$n"
}

function Format-ResetSpan($dt) {
    if ($null -eq $dt) { return '' }
    $span = $dt - (Get-Date)
    if ($span.TotalMinutes -le 0) { return (L 'resetting soon') }
    if ($span.TotalDays -ge 1) {
        return ((L '{0}d {1}h') -f [int][math]::Floor($span.TotalDays), $span.Hours)
    }
    if ($span.TotalHours -ge 1) {
        return ((L '{0}h {1}m') -f [int][math]::Floor($span.TotalHours), $span.Minutes)
    }
    return ((L '{0}m') -f [math]::Max(1, [int][math]::Ceiling($span.TotalMinutes)))
}

# Ultra-fast shared-read tail reader (seeks to end of large .jsonl files in <1ms)
function Read-FileTailLines([string]$path, [int]$maxBytes = 65536) {
    try {
        $fs = [System.IO.FileStream]::new($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            if ($fs.Length -gt $maxBytes) {
                [void]$fs.Seek(-$maxBytes, [System.IO.SeekOrigin]::End)
            }
            $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8)
            $txt = $sr.ReadToEnd()
            return @($txt -split '\r?\n' | Where-Object { $_ })
        } finally {
            $fs.Close()
        }
    } catch { return @() }
}

# Incremental regex token scanner for .jsonl session logs.
# Each file's running totals and read offset are cached, so a refresh reads only the bytes
# appended since last time (a few KB) instead of re-reading up to 2 MB of the live log every
# 8 seconds, which churned tens of MB of throwaway strings and bloated the process.
# Computes raw tokens and weighted effective tokens (input + 5*output + 0.05*cache_read).
$script:JsonlStatsCache = @{}
$JsonlRx = @{
    out = [regex]'"output_tokens"\s*:\s*(\d+)'
    in  = [regex]'"input_tokens"\s*:\s*(\d+)'
    cr1 = [regex]'"cache_read_input_tokens"\s*:\s*(\d+)'
    cr2 = [regex]'"cache_read_tokens"\s*:\s*(\d+)'
    tot = [regex]'"total_tokens"\s*:\s*(\d+)'
}

function Get-CachedJsonlStats([System.IO.FileInfo]$file, [int]$maxBytes = 2097152) {
    $key   = $file.FullName
    $ticks = $file.LastWriteTimeUtc.Ticks
    $len   = $file.Length
    $e = $script:JsonlStatsCache[$key]
    if ($e -and $e.ticks -eq $ticks -and $e.length -eq $len) { return $e }

    if (-not $e -or $len -lt $e.offset) {
        # New file, or rewritten/truncated: start over, reading at most the last $maxBytes
        $start = [math]::Max(0, $len - $maxBytes)
        $e = @{ offset = [int64]$start; skipPartial = ($start -gt 0); raw = [int64]0; eff = 0.0; maxTot = [int64]0
                turns = 0; subs = 0; ticks = 0; length = 0; tokens = [int64]0; effTokens = [int64]0 }
    }

    try {
        $fs = [System.IO.FileStream]::new($key, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $n = [int]([math]::Min([int64]([int]::MaxValue), $fs.Length - $e.offset))
            if ($n -gt 0) {
                [void]$fs.Seek($e.offset, [System.IO.SeekOrigin]::Begin)
                $buf = New-Object byte[] $n
                $got = 0
                while ($got -lt $n) { $r = $fs.Read($buf, $got, $n - $got); if ($r -le 0) { break }; $got += $r }
                # Only complete lines; a half-written last line is read next time
                $lastNl = [Array]::LastIndexOf($buf, [byte]10, $got - 1)
                if ($lastNl -ge 0) {
                    $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $lastNl + 1)
                    $e.offset += $lastNl + 1
                    $lines = $text.Split([char]10)
                    $first = $(if ($e.skipPartial) { 1 } else { 0 })   # started mid-file: first line is partial
                    $e.skipPartial = $false
                    for ($i = $first; $i -lt $lines.Length; $i++) {
                        $line = $lines[$i]
                        if ($line.Contains('output_tokens')) {
                            $mOut = $JsonlRx.out.Match($line)
                            if ($mOut.Success) {
                                $e.turns++
                                $outV = [int64]$mOut.Groups[1].Value
                                $inV = 0; $crV = 0
                                $m = $JsonlRx.in.Match($line);  if ($m.Success) { $inV  = [int64]$m.Groups[1].Value }
                                $m = $JsonlRx.cr1.Match($line); if ($m.Success) { $crV += [int64]$m.Groups[1].Value }
                                $m = $JsonlRx.cr2.Match($line); if ($m.Success) { $crV += [int64]$m.Groups[1].Value }
                                $e.raw += ($outV + $inV + $crV)
                                $e.eff += ($inV + 5.0 * $outV + 0.05 * $crV)
                            }
                        } elseif ($line.Contains('total_tokens')) {
                            $mT = $JsonlRx.tot.Match($line)
                            if ($mT.Success) { $v = [int64]$mT.Groups[1].Value; if ($v -gt $e.maxTot) { $e.maxTot = $v } }
                        }
                        if ($line.Contains('invoke_subagent')) { $e.subs++ }
                    }
                }
            }
        } finally { $fs.Close() }
    } catch {}

    if ($e.maxTot -gt $e.raw) { $e.tokens = $e.maxTot; $e.effTokens = [int64]($e.maxTot * 0.25) }
    else                      { $e.tokens = $e.raw;    $e.effTokens = [int64]$e.eff }
    $e.ticks = $ticks; $e.length = $len
    $script:JsonlStatsCache[$key] = $e
    return $e
}

# Drop cached totals for log files that no longer exist (deleted / rotated sessions)
function Clear-JsonlStatsCache {
    foreach ($k in @($script:JsonlStatsCache.Keys)) {
        if (-not [System.IO.File]::Exists($k)) { $script:JsonlStatsCache.Remove($k) }
    }
}

# --------------------------------------------------------------- memory ----
# .NET keeps memory it grew into after a burst of work instead of handing it back to Windows.
# Every few minutes: a compacting collection, then release the pages the widget isn't using.
Add-Type -Namespace Win32 -Name Mem -MemberDefinition @'
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    public static extern bool SetProcessWorkingSetSize(System.IntPtr proc, System.IntPtr min, System.IntPtr max);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    public static extern System.IntPtr GetCurrentProcess();
'@
function Optimize-WidgetMemory {
    try {
        Clear-JsonlStatsCache
        [System.Runtime.GCSettings]::LargeObjectHeapCompactionMode = [System.Runtime.GCLargeObjectHeapCompactionMode]::CompactOnce
        [GC]::Collect(2, [GCCollectionMode]::Forced, $true, $true)
        [GC]::WaitForPendingFinalizers()
        [void][Win32.Mem]::SetProcessWorkingSetSize([Win32.Mem]::GetCurrentProcess(), [IntPtr]::new(-1), [IntPtr]::new(-1))
    } catch {}
}

$script:Cfg = Load-Config
