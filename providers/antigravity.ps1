# ---------------------------------------------------- provider: antigravity ----
# Real quotas come from the Antigravity CLI: `agy -p /usage` (run in the background every
# antigravityUsageIntervalSeconds) prints one tab-separated line per model group and window:
#   Gemini Models           Weekly Limit Remaining      65%   2026-12-04T04:02:59Z
#   Gemini Models           Five Hour Limit Remaining   91%   2026-12-01T08:50:11Z
#   Claude and GPT models   Weekly Limit Remaining      50%   2026-12-07T23:07:03Z
#   Claude and GPT models   Five Hour Limit Remaining    0%   2026-12-01T04:07:03Z
# Live model, context size and activity come from
# ~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl.

$script:AgState = @{
    exe       = $null
    probeProc = $null
    probeFile = [System.IO.Path]::Combine($env:TEMP, "aiw-antigravity-usage-$PID.txt")
    errFile   = [System.IO.Path]::Combine($env:TEMP, "aiw-antigravity-usage-$PID.err")
    logFile   = [System.IO.Path]::Combine($env:TEMP, "aiw-antigravity-cli-$PID.log")   # keeps agy from adding a log file per run
    probeAt   = [datetime]::MinValue
    quota     = $null      # last successful parse
    lastError = ''
}
try { $script:AgState.exe = (Get-Command agy -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source } catch {}

# -> @{ groups = [ordered]@{ '<group>' = @{ name; fiveUsed; fiveReset; weekUsed; weekReset } }; at }
function ConvertFrom-AgyUsageText([string]$raw) {
    if (-not $raw) { return $null }
    $groups = [ordered]@{}
    $rx = '(?im)^\s*(.+?)\t+(Weekly|Five Hour) Limit Remaining\t+(\d+)%(?:\t+(\S+))?'
    foreach ($m in [regex]::Matches($raw, $rx)) {
        $name = $m.Groups[1].Value.Trim()
        if (-not $groups.Contains($name)) { $groups[$name] = @{ name = $name; fiveUsed = $null; fiveReset = $null; weekUsed = $null; weekReset = $null } }
        $used  = 100 - [int]$m.Groups[3].Value
        $reset = $null
        if ($m.Groups[4].Success) { try { $reset = [DateTimeOffset]::Parse($m.Groups[4].Value, [System.Globalization.CultureInfo]::InvariantCulture).LocalDateTime } catch {} }
        if ($m.Groups[2].Value -eq 'Weekly') { $groups[$name].weekUsed = $used; $groups[$name].weekReset = $reset }
        else                                 { $groups[$name].fiveUsed = $used; $groups[$name].fiveReset = $reset }
    }
    if ($groups.Count -eq 0) { return $null }
    return @{ groups = $groups; at = (Get-Date) }
}

# Used % of one window, treating a window whose reset time has passed as fresh (0%)
function Get-AgWindowUsed($used, $reset) {
    if ($null -eq $used) { return $null }
    if ($reset -and $reset -lt (Get-Date)) { return 0 }
    return $used
}

function Step-AntigravityUsageProbe {
    $st = $script:AgState
    if (-not $st.exe) { $st.lastError = 'Antigravity CLI (agy) not found on PATH'; return }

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
        $parsed = ConvertFrom-AgyUsageText $raw
        if ($parsed) { $st.quota = $parsed; $st.lastError = '' }
        else {
            $err = ''
            try { if (Test-Path $st.errFile) { $err = [System.IO.File]::ReadAllText($st.errFile, [System.Text.Encoding]::UTF8) } } catch {}
            $first = @(("$raw`n$err") -split '\r?\n' | Where-Object { $_.Trim() })[0]
            $st.lastError = $(if ($first) { $first.Trim() } else { '/usage returned nothing' })
        }
    }

    $interval = [math]::Max(30, [int]$script:Cfg.antigravityUsageIntervalSeconds)
    if (((Get-Date) - $st.probeAt).TotalSeconds -lt $interval) { return }
    $st.probeAt = Get-Date
    try {
        $st.probeProc = Start-Process -FilePath $st.exe `
            -ArgumentList '-p', '/usage', '--output-format', 'text', '--print-timeout', '45s', '--log-file', "`"$($st.logFile)`"" `
            -WorkingDirectory $env:TEMP -RedirectStandardOutput $st.probeFile -RedirectStandardError $st.errFile `
            -WindowStyle Hidden -PassThru
    } catch {
        $st.probeProc = $null
        $st.lastError = "could not start agy: $($_.Exception.Message)"
    }
}

Register-UsageProvider @{
    id        = 'antigravity'
    short     = 'AG'
    title     = 'ANTIGRAVITY'
    pillColor = '#FFA78BFA'
    collect   = {
        Step-AntigravityUsageProbe
        $st = $script:AgState

        $now = Get-Date
        $brainDir = [System.IO.Path]::Combine($env:USERPROFILE, '.gemini', 'antigravity', 'brain')
        # The IDE, or an interactive agy session (not our own /usage probe)
        $probeId = $(if ($st.probeProc) { $st.probeProc.Id } else { -1 })
        $procs = @(Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue)
        $cliProcs = @(Get-Process -Name 'agy' -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $probeId })

        $latestModel = ''
        $busyCount = 0
        $activeConvs = 0
        $subagentRuns = 0
        [int64]$tokToday = 0
        [int64]$eff5h    = 0
        [int64]$latestCtx = 0
        $stepsToday = 0
        $dayCutoff = $now.AddHours(-24)

        if (Test-Path $brainDir) {
            $tFiles = @()
            foreach ($conv in @(Get-ChildItem $brainDir -Directory -ErrorAction SilentlyContinue)) {
                $tf = [System.IO.Path]::Combine($conv.FullName, '.system_generated', 'logs', 'transcript.jsonl')
                if (Test-Path $tf) { $tFiles += (Get-Item $tf -ErrorAction SilentlyContinue) }
            }
            $tFiles = @($tFiles | Where-Object { $_ } | Sort-Object LastWriteTime -Descending)

            if ($tFiles.Count -gt 0) {
                foreach ($tf in $tFiles) {
                    if (($now - $tf.LastWriteTime).TotalMinutes -le 30) { $activeConvs++ }
                    if (($now - $tf.LastWriteTime).TotalSeconds -le 25) { $busyCount++ }
                }

                # Latest transcript: live model & current context window
                foreach ($line in (Read-FileTailLines $tFiles[0].FullName 65536)) {
                    if ($line -match '"model"\s*:\s*"([^"]+)"') { $latestModel = $Matches[1] }
                    if ($line -match '"input_tokens"\s*:\s*(\d+)') {
                        $inTok = [int64]$Matches[1]
                        $crTok = $(if ($line -match '"cache_read_tokens"\s*:\s*(\d+)') { [int64]$Matches[1] } else { 0 })
                        if (($inTok + $crTok) -gt 0) { $latestCtx = $inTok + $crTok }
                    }
                }

                $win5hCutoff = $now.AddHours(-5)
                foreach ($tf in @($tFiles | Where-Object { $_.LastWriteTime -ge $dayCutoff } | Select-Object -First 10)) {
                    $stats = Get-CachedJsonlStats $tf
                    $tokToday     += $stats.tokens
                    $stepsToday   += $stats.turns
                    $subagentRuns += $stats.subs
                    if ($tf.LastWriteTime -ge $win5hCutoff) { $eff5h += $stats.effTokens }
                }
            }
        }

        # Active only while the IDE or an agy session runs, so it leaves the pill on exit
        $isActive = ($procs.Count -gt 0) -or ($cliProcs.Count -gt 0)
        $appCfg = Get-AppCfg 'antigravity'
        $ctxPct = [int][math]::Min(100, [math]::Round(($latestCtx * 100.0) / 1000000.0))
        $badge  = Format-ModelShortName $(if ($latestModel) { $latestModel } else { 'GEMINI 4' })
        $sessTxt = (Lf '{0} convs' ([math]::Max(1, $activeConvs))) + $(if ($busyCount) { Lf ' · {0} streaming' $busyCount } elseif ($cliProcs.Count) { ' · CLI' } else { L ' · open' })
        $day1 = Lf '{0} model steps · {1} tokens (24h)' $stepsToday (Format-CompactTokens $tokToday)
        $day2 = Lf 'Context: {0} / 1.0M · {1} subagent calls' (Format-CompactTokens $latestCtx) $subagentRuns

        $q = $st.quota
        if ($q) {
            # ---- Real quotas from agy /usage. Headline = the group of the model you're using.
            $groups = @($q.groups.Values)
            $isClaudeGpt = $latestModel -match '(?i)claude|gpt|o\d'
            $mine = @($groups | Where-Object { if ($isClaudeGpt) { $_.name -match '(?i)claude|gpt' } else { $_.name -match '(?i)gemini' } })[0]
            if (-not $mine) { $mine = $groups[0] }
            $other = @($groups | Where-Object { $_.name -ne $mine.name })[0]
            $short = { param($g) if ($g.name -match '(?i)gemini') { 'GEMINI' } elseif ($g.name -match '(?i)claude|gpt') { 'CLAUDE+GPT' } else { $g.name.ToUpper() } }

            $five = Get-AgWindowUsed $mine.fiveUsed $mine.fiveReset
            $week = Get-AgWindowUsed $mine.weekUsed $mine.weekReset
            $heroWeek = ($appCfg.mainMetric -eq 'week') -and ($null -ne $week)
            $pct  = $(if ($heroWeek) { $week } elseif ($null -ne $five) { $five } else { [int]$week })
            $pct2 = $(if ($heroWeek) { $five } else { $week })
            $heroReset = $(if ($heroWeek) { $mine.weekReset } else { $mine.fiveReset })
            $resetIn = { param($dt) if ($dt -and $dt -gt (Get-Date)) { Lf 'resets in {0}' (Format-ResetSpan $dt) } elseif ($dt) { L 'has reset' } else { '' } }

            $resetTxt = $(if ($heroWeek) { Lf '{0} weekly limit {1}' (& $short $mine) (& $resetIn $heroReset) } else { Lf '{0} 5h limit {1}' (& $short $mine) (& $resetIn $heroReset) })
            if ($heroWeek) { $r1Lbl = "$(& $short $mine) · 5H"; $r1Pct = [int]$five; $r1Val = "$five% · $(& $resetIn $mine.fiveReset)" }
            else           { $r1Lbl = "$(& $short $mine) · WEEK"; $r1Pct = [int]$week; $r1Val = "$week% · $(& $resetIn $mine.weekReset)" }
            if ($other) {
                $o5 = Get-AgWindowUsed $other.fiveUsed $other.fiveReset
                $ow = Get-AgWindowUsed $other.weekUsed $other.weekReset
                $r2Lbl = "$(& $short $other) · 5H / WEEK"; $r2Pct = [int]$o5
                $r2Val = "$o5% / $ow%" + $(if ($o5 -ge 100 -and $other.fiveReset -gt $now) { Lf ' · back in {0}' (Format-ResetSpan $other.fiveReset) } else { '' })
            } else {
                $r2Lbl = L 'ACTIVE CONTEXT · 1M'; $r2Pct = $ctxPct; $r2Val = "$(Format-CompactTokens $latestCtx) / 1.0M"
            }
            $ageS = [int]($now - $q.at).TotalSeconds
            $ageTxt = $(if ($ageS -lt 90) { Lf '{0}s ago' $ageS } else { Lf '{0}m ago' ([int]($ageS / 60)) })
            $statusTxt = $(if ($st.lastError) { Lf 'agy /usage stale ({0}): {1}' $ageTxt $st.lastError } else { Lf 'Plan quotas via agy /usage · {0}' $ageTxt })
            $isEstimate = $false
            $displayNum = "$pct"
        } else {
            # ---- No quota yet (first seconds after launch, or agy missing / logged out)
            $tokTarget = [math]::Max(200000, [int64]$appCfg.dailyTokenTarget)
            $pct = [int][math]::Min(99, [math]::Round(($eff5h * 100.0) / $tokTarget))
            $pct2 = $null; $heroReset = $null
            $resetTxt = $(if ($st.lastError) { Lf 'Real quota unavailable: {0}' $st.lastError } else { L 'Fetching real quota from agy /usage...' })
            $r1Lbl = L 'ACTIVE CONTEXT · 1M'; $r1Pct = $ctxPct; $r1Val = "$(Format-CompactTokens $latestCtx) / 1.0M"
            $r2Lbl = "$badge · 24H"; $r2Pct = [int][math]::Min(100, $stepsToday); $r2Val = Lf '{0} steps · {1} subagents' $stepsToday $subagentRuns
            $statusTxt = L 'Estimate from local logs (not a plan limit)'
            $isEstimate = $true
            $displayNum = "~$pct"
        }

        return @{
            id          = 'antigravity'
            short       = 'AG'
            title       = 'ANTIGRAVITY'
            active      = $isActive
            busy        = $busyCount
            waiting     = 0
            modelBadge  = $badge
            isEstimate  = $isEstimate
            pct         = $pct
            pct5h       = $(if ($q -and $null -ne $five) { $five } else { $null })   # the pill always shows this
            pctWeek     = $(if ($q) { $week } else { $null })                         # added on the pill if pillShowWeekly
            pct2        = $pct2
            resetAt     = $heroReset
            displayNum  = $displayNum
            displayUnit = '%'
            mainColor   = '#FFA78BFA'
            pillColor   = '#FFE0E7FF'
            resetLine   = $resetTxt
            row1Lbl     = $r1Lbl
            row1Val     = $r1Val
            row1Pct     = $r1Pct
            row1Color   = '#FF818CF8'
            row2Lbl     = $r2Lbl
            row2Val     = $r2Val
            row2Pct     = $r2Pct
            row2Color   = '#FFF472B6'
            sessionsTxt = $sessTxt
            statusTxt   = $statusTxt
            dayLine1    = $day1
            dayLine2    = $day2
            sparkColors = @()
        }
    }
}
