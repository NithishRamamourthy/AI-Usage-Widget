# --------------------------------------------------------- provider: claude ----
# Real plan usage comes from `claude -p /usage` (run in the background every
# claudeUsageIntervalSeconds; it uses the CLI's existing login and spends no tokens):
#   Current session: 79% used · resets Dec 1, 2:49pm (Australia/Sydney)
#   Current week (all models): 78% used · resets Dec 2, 12:59am (Australia/Sydney)
#   Last 24h · 413 requests · 2 sessions
# Local ~/.claude/sessions/*.json and ~/.claude/projects/**/*.jsonl supply the live
# model, busy/waiting state and 24h activity, plus an estimate until /usage answers.

$script:ClaudeState = @{
    exe       = $null
    probeProc = $null
    probeFile = [System.IO.Path]::Combine($env:TEMP, "aiw-claude-usage-$PID.txt")
    errFile   = [System.IO.Path]::Combine($env:TEMP, "aiw-claude-usage-$PID.err")
    probeAt   = [datetime]::MinValue
    usage     = $null      # last successful parse
    lastError = ''
    lastRise  = $null      # when the session % last went up (usage from any client)
    lastCodeSeen = $null   # when a Claude Code process was last seen running
}
try { $script:ClaudeState.exe = (Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source } catch {}

# "Dec 1, 2:49pm (Australia/Sydney)" / "2:49pm" -> local DateTime (or $null).
# The bracketed zone is ignored: /usage prints times in this machine's zone.
function ConvertFrom-ClaudeResetText([string]$txt) {
    if (-not $txt) { return $null }
    $now = Get-Date
    $m = [regex]::Match($txt, '(?i)(?:([A-Za-z]{3})[a-z]*\s+(\d{1,2}),?\s*(?:at\s+)?)?(\d{1,2})(?::(\d{2}))?\s*([ap]m)')
    if (-not $m.Success) { return $null }
    try {
        $hour = [int]$m.Groups[3].Value % 12
        if ($m.Groups[5].Value -ieq 'pm') { $hour += 12 }
        $min = $(if ($m.Groups[4].Success) { [int]$m.Groups[4].Value } else { 0 })
        if ($m.Groups[1].Success) {
            $month = [datetime]::ParseExact($m.Groups[1].Value.Substring(0, 3), 'MMM', [System.Globalization.CultureInfo]::InvariantCulture).Month
            $dt = New-Object DateTime $now.Year, $month, ([int]$m.Groups[2].Value), $hour, $min, 0
            if ($dt -lt $now.AddDays(-30)) { $dt = $dt.AddYears(1) }   # Dec -> Jan rollover
        } else {
            $dt = $now.Date.AddHours($hour).AddMinutes($min)
            if ($dt -lt $now.AddMinutes(-1)) { $dt = $dt.AddDays(1) }
        }
        return $dt
    } catch { return $null }
}

function ConvertFrom-ClaudeUsageText([string]$raw) {
    if (-not $raw) { return $null }
    $u = @{ session = $null; sessionReset = $null; week = $null; weekReset = $null
            models = @(); req24 = $null; sess24 = $null; req7 = $null; sess7 = $null; at = (Get-Date) }
    $limit = '(?im)^\s*Current {0}:\s*(\d+)%(?:[^\r\n]*?resets\s+([^\r\n(]+))?'
    $m = [regex]::Match($raw, ($limit -f 'session'))
    if ($m.Success) { $u.session = [int]$m.Groups[1].Value; $u.sessionReset = ConvertFrom-ClaudeResetText $m.Groups[2].Value }
    $m = [regex]::Match($raw, ($limit -f 'week \(all models\)'))
    if ($m.Success) { $u.week = [int]$m.Groups[1].Value; $u.weekReset = ConvertFrom-ClaudeResetText $m.Groups[2].Value }
    foreach ($mm in [regex]::Matches($raw, ($limit -f 'week \(((?!all models)[^)]+)\)'))) {
        # Group 1 is the model name here; the percent and reset shift by one
        $u.models += @{ name = $mm.Groups[1].Value.Trim(); pct = [int]$mm.Groups[2].Value; reset = ConvertFrom-ClaudeResetText $mm.Groups[3].Value }
    }
    $m = [regex]::Match($raw, '(?im)^\s*Last 24h\D*(\d+)\s+requests?\D*(\d+)\s+sessions?')
    if ($m.Success) { $u.req24 = [int]$m.Groups[1].Value; $u.sess24 = [int]$m.Groups[2].Value }
    $m = [regex]::Match($raw, '(?im)^\s*Last 7d\D*(\d+)\s+requests?\D*(\d+)\s+sessions?')
    if ($m.Success) { $u.req7 = [int]$m.Groups[1].Value; $u.sess7 = [int]$m.Groups[2].Value }
    if ($null -eq $u.session -and $null -eq $u.week) { return $null }
    return $u
}

# Collect a finished probe's output, and start a new one when the interval has passed
function Step-ClaudeUsageProbe {
    $st = $script:ClaudeState
    if (-not $st.exe) { $st.lastError = 'claude CLI not found on PATH'; return }

    if ($st.probeProc) {
        if (-not $st.probeProc.HasExited) {
            if (((Get-Date) - $st.probeAt).TotalSeconds -gt 60) {
                try { Stop-Process -Id $st.probeProc.Id -Force -ErrorAction SilentlyContinue } catch {}
                $st.probeProc = $null
                $st.lastError = '/usage timed out'
            }
            return
        }
        $st.probeProc = $null
        $raw = ''
        try { if (Test-Path $st.probeFile) { $raw = [System.IO.File]::ReadAllText($st.probeFile, [System.Text.Encoding]::UTF8) } } catch {}
        $parsed = ConvertFrom-ClaudeUsageText $raw
        if ($parsed) {
            if ($st.usage -and $null -ne $parsed.session -and $null -ne $st.usage.session -and $parsed.session -gt $st.usage.session) {
                $st.lastRise = Get-Date
            }
            $st.usage = $parsed
            $st.lastError = ''
        } else {
            $err = ''
            try { if (Test-Path $st.errFile) { $err = [System.IO.File]::ReadAllText($st.errFile, [System.Text.Encoding]::UTF8) } } catch {}
            $first = @(("$raw`n$err") -split '\r?\n' | Where-Object { $_.Trim() })[0]
            $st.lastError = $(if ($first) { $first.Trim() } else { '/usage returned nothing' })
        }
    }

    $interval = [math]::Max(30, [int]$script:Cfg.claudeUsageIntervalSeconds)
    if (((Get-Date) - $st.probeAt).TotalSeconds -lt $interval) { return }
    $st.probeAt = Get-Date
    try {
        $st.probeProc = Start-Process -FilePath $st.exe `
            -ArgumentList '-p', '/usage', '--output-format', 'text', '--no-session-persistence' `
            -WorkingDirectory $env:TEMP -RedirectStandardOutput $st.probeFile -RedirectStandardError $st.errFile `
            -WindowStyle Hidden -PassThru
    } catch {
        $st.probeProc = $null
        $st.lastError = "could not start claude: $($_.Exception.Message)"
    }
}

Register-UsageProvider @{
    id        = 'claude'
    short     = 'CL'
    title     = 'CLAUDE USAGE'
    pillColor = '#FFD77757'
    collect   = {
        Step-ClaudeUsageProbe
        $st = $script:ClaudeState

        $now = Get-Date
        $cooldown = [double]$script:Cfg.activeCooldownMinutes
        $claudeDir = $(if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { [System.IO.Path]::Combine($env:USERPROFILE, '.claude') })
        $sessDir = [System.IO.Path]::Combine($claudeDir, 'sessions')
        $projDir = [System.IO.Path]::Combine($claudeDir, 'projects')

        # 1. Live Claude Code sessions: sessions\<pid>.json, kept by Claude Code itself.
        # A file can outlive its process (or its pid be reused), so the process must be alive
        # and be the same one (procStart = its start FILETIME), as clawd-usage-winwidget does.
        $liveSess = @()
        $ownPids = @(@($st.probeProc, $script:AccountState.proc) | Where-Object { $_ } | ForEach-Object { $_.Id })
        if (Test-Path $sessDir) {
            foreach ($f in @(Get-ChildItem $sessDir -Filter *.json -File -ErrorAction SilentlyContinue)) {
                try {
                    $j = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                    if (-not $j.pid -or $ownPids -contains $j.pid) { continue }
                    $p = Get-Process -Id $j.pid -ErrorAction SilentlyContinue
                    if (-not $p) { continue }
                    try {
                        if ($j.procStart -and [math]::Abs($p.StartTime.ToFileTimeUtc() - [int64]$j.procStart) -gt 50000000) { continue }
                    } catch {}
                    $name = [string]$j.name
                    if (-not $name -and $j.cwd) { $name = Split-Path -Leaf ([string]$j.cwd) }
                    $liveSess += @{ busy = ($j.status -eq 'busy'); waiting = ($j.status -eq 'waiting'); name = $name
                                    cwd = [string]$j.cwd; waitingFor = [string]$j.waitingFor; sessionId = [string]$j.sessionId; host = ''
                                    kind = [string]$j.kind; pid = [int]$j.pid; started = $p.StartTime }
                } catch {}
            }
        }
        # ...plus sessions published by other machines (remoteSessions in config.json)
        $liveSess += @(Get-RemoteSessions $liveSess)

        # Claude Code processes only. Excluded: our own /usage probe, and the Claude Desktop app
        # itself (\WindowsApps\Claude_* or \AnthropicClaude\app-*), which is open all day without
        # being used. Claude Code sessions that Desktop starts run a separate claude.exe and count.
        $probeId = $(if ($st.probeProc) { $st.probeProc.Id } else { -1 })
        $claudeProcs = @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue | Where-Object {
            $_.Id -ne $probeId -and $_.Path -and $_.Path -notmatch '(?i)\\WindowsApps\\Claude_|\\AnthropicClaude\\app-'
        })

        # 2. Scan recent .jsonl files for the live model + local 24h activity (+ fallback estimate)
        $latestModel = ''
        $recentWrite = $false
        [int64]$eff5h    = 0
        [int64]$tokToday = 0
        $turnsToday = 0
        $win5hCutoff = $now.AddHours(-5)
        $dayCutoff   = $now.AddHours(-24)

        if (Test-Path $projDir) {
            $jsonls = @(Get-ChildItem $projDir -Filter *.jsonl -Recurse -File -ErrorAction SilentlyContinue |
                        Sort-Object LastWriteTime -Descending)
            if ($jsonls.Count -gt 0) {
                if (($now - $jsonls[0].LastWriteTime).TotalMinutes -le $cooldown) { $recentWrite = $true }
                foreach ($line in (Read-FileTailLines $jsonls[0].FullName 65536)) {
                    if ($line -match '"model"\s*:\s*"([^"]+)"') {
                        $mName = $Matches[1]
                        if ($mName -notmatch '^<') { $latestModel = $mName }
                    }
                }
                foreach ($jf in @($jsonls | Where-Object { $_.LastWriteTime -ge $dayCutoff } | Select-Object -First 12)) {
                    $stats = Get-CachedJsonlStats $jf
                    $tokToday   += $stats.tokens
                    $turnsToday += $stats.turns
                    if ($jf.LastWriteTime -ge $win5hCutoff) { $eff5h += $stats.effTokens }
                }
            }
        }

        # Chat in the Claude app or on the web leaves no local process, but it does move /usage.
        # Only count a rise Claude Code can't explain: one seen more than a probe interval after
        # Claude Code last ran (its final messages still show up in the next probe after you exit).
        if ($liveSess.Count -gt 0 -or $claudeProcs.Count -gt 0) { $st.lastCodeSeen = $now }
        $probeGap = [math]::Max(30, [int]$script:Cfg.claudeUsageIntervalSeconds) + 30
        $usageRising = $st.lastRise -and (($now - $st.lastRise).TotalMinutes -le $cooldown) -and
                       (-not $st.lastCodeSeen -or ($st.lastRise - $st.lastCodeSeen).TotalSeconds -gt $probeGap)
        # Running Claude Code, or usage still rising (Claude app / web chat leaves no process here).
        # Recent log writes no longer count, so Claude leaves the pill as soon as you exit.
        $isActive  = ($liveSess.Count -gt 0) -or ($claudeProcs.Count -gt 0) -or $usageRising
        $busyCount = @($liveSess | Where-Object { $_.busy }).Count
        $waitCount = @($liveSess | Where-Object { $_.waiting }).Count
        $appCfg = Get-AppCfg 'claude'
        $badge  = Format-ModelShortName $(if ($latestModel) { $latestModel } else { 'CLAUDE' })

        $sessSummary = $(if ($liveSess.Count -gt 0) {
            (Lf '{0} CLI' $liveSess.Count) + $(if ($busyCount) { Lf ' · {0} working' $busyCount } elseif ($waitCount) { Lf ' · {0} waiting' $waitCount } else { L ' · idle' })
        } elseif ($claudeProcs.Count -gt 0) {
            Lf 'Claude Code running ({0})' $claudeProcs.Count
        } elseif ($usageRising) {
            L 'Usage rising (Claude app / web)'
        } else {
            L 'No active sessions'
        })

        $u = $st.usage
        if ($u) {
            # ---- Real plan usage from /usage ----
            $sessPct = $(if ($null -ne $u.session) { $u.session } else { 0 })
            $weekPct = $(if ($null -ne $u.week)    { $u.week }    else { 0 })
            $heroWeek = ($appCfg.mainMetric -eq 'week') -and ($null -ne $u.week)
            $pct = $(if ($heroWeek) { $weekPct } else { $sessPct })

            $sessResetTxt = $(if ($u.sessionReset) { (Lf 'resets in {0}' (Format-ResetSpan $u.sessionReset)) + " ($($u.sessionReset.ToString('ddd h:mmtt', (Get-LangCulture)).ToLower()))" } elseif ($sessPct -eq 0) { L 'not started' } else { '' })
            $weekResetTxt = $(if ($u.weekReset) { Lf 'resets in {0}' (Format-ResetSpan $u.weekReset) } else { '' })
            $resetTxt = $(if ($heroWeek) { Lf 'Week {0}' $weekResetTxt } else { Lf 'Session {0}' $sessResetTxt })

            # Second row: the other limit; third: a per-model weekly limit if the plan has one
            if ($heroWeek) { $r1Lbl = L 'CURRENT SESSION'; $r1Pct = $sessPct; $r1Val = "$sessPct% · $sessResetTxt" }
            else           { $r1Lbl = L 'WEEK · ALL MODELS'; $r1Pct = $weekPct; $r1Val = "$weekPct% · $weekResetTxt" }
            if ($u.models.Count -gt 0) {
                $mw = $u.models[0]
                $r2Lbl = Lf 'WEEK · {0}' $mw.name.ToUpper(); $r2Pct = $mw.pct
                $r2Val = "$($mw.pct)%" + $(if ($mw.reset) { ' · ' + (Lf 'resets in {0}' (Format-ResetSpan $mw.reset)) } else { '' })
            } else {
                $r2Lbl = L '24H ACTIVITY (THIS PC)'
                $r2Pct = [int][math]::Min(100, [math]::Round(($turnsToday * 100.0) / 250.0))
                $r2Val = Lf '{0} turns · {1} tok' $turnsToday (Format-CompactTokens $tokToday)
            }

            $ageS = [int]($now - $u.at).TotalSeconds
            $ageTxt = $(if ($ageS -lt 90) { Lf '{0}s ago' $ageS } else { Lf '{0}m ago' ([int]($ageS / 60)) })
            $statusTxt = $(if ($st.lastError) { Lf '/usage stale ({0}): {1}' $ageTxt $st.lastError } else { Lf 'Plan usage via /usage · {0}' $ageTxt })
            $day1 = $(if ($null -ne $u.req24) { Lf '24h: {0} requests · {1} sessions' $u.req24 $u.sess24 } else { Lf '{0} turns · {1} tokens (24h)' $turnsToday (Format-CompactTokens $tokToday) })
            $day2 = $(if ($null -ne $u.req7)  { Lf '7d: {0} requests · {1} sessions' $u.req7 $u.sess7 }  else { Lf 'Latest model: {0}' $(if ($latestModel) { $latestModel } else { 'auto' }) })
            $displayNum = "$pct"
        } else {
            # ---- No /usage yet (first seconds after launch, or CLI unavailable): local estimate ----
            $target5h = [math]::Max(150000, [int64]$appCfg.dailyTokenTarget)
            $pct = [int][math]::Min(99, [math]::Round(($eff5h * 100.0) / $target5h))
            $resetTxt = $(if ($st.lastError) { Lf 'Real usage unavailable: {0}' $st.lastError } else { L 'Fetching real usage from claude /usage...' })
            $r1Lbl = L '24H ACTIVITY (THIS PC)'
            $r1Pct = [int][math]::Min(100, [math]::Round(($turnsToday * 100.0) / 250.0))
            $r1Val = Lf '{0} turns · {1} tok' $turnsToday (Format-CompactTokens $tokToday)
            $r2Lbl = L 'LOCAL 5H ESTIMATE'; $r2Pct = $pct
            $r2Val = Lf '{0} weighted tok' (Format-CompactTokens $eff5h)
            $statusTxt = L 'Estimate from local logs (not your plan limit)'
            $day1 = Lf '{0} turns · {1} tokens (24h)' $turnsToday (Format-CompactTokens $tokToday)
            $day2 = Lf 'Latest model: {0}' $(if ($latestModel) { $latestModel } else { 'auto' })
            $displayNum = "~$pct"
        }

        return @{
            id          = 'claude'
            short       = 'CL'
            title       = 'CLAUDE USAGE'
            active      = $isActive
            busy        = $busyCount
            waiting     = $waitCount
            modelBadge  = $badge
            isEstimate  = ($null -eq $u)
            pct         = $pct
            pct5h       = $(if ($u -and $null -ne $u.session) { $u.session } else { $null })   # the pill always shows this
            pctWeek     = $(if ($u) { $u.week } else { $null })                                  # added on the pill if pillShowWeekly
            # The other plan limit (week when the headline is session, and vice versa), for the pill
            pct2        = $(if (-not $u) { $null } elseif ($appCfg.mainMetric -eq 'week' -and $null -ne $u.week) { $u.session } else { $u.week })
            resetAt     = $(if (-not $u) { $null } elseif ($appCfg.mainMetric -eq 'week' -and $null -ne $u.week) { $u.weekReset } else { $u.sessionReset })
            displayNum  = $displayNum
            displayUnit = '%'
            mainColor   = '#FF4ADE80'
            pillColor   = '#FFD77757'
            resetLine   = $resetTxt
            row1Lbl     = $r1Lbl
            row1Val     = $r1Val
            row1Pct     = $r1Pct
            row1Color   = '#FF60A5FA'
            row2Lbl     = $r2Lbl
            row2Val     = $r2Val
            row2Pct     = $r2Pct
            row2Color   = '#FFA78BFA'
            sessionsTxt = $sessSummary
            sessionsList = @($liveSess)   # hover list on the card's SESSIONS line
            statusPage  = 'https://status.claude.com'
            statusTxt   = $statusTxt
            dayLine1    = $day1
            dayLine2    = $day2
            sparkColors = @()
        }
    }
}
