# ---------------------------------------------------------- provider: codex ----
# Tracks OpenAI Codex CLI sessions (~/.codex/sessions/**/*.jsonl) and active `codex`
# CLI processes (explicitly ignoring codex-windows-sandbox-service!).

Register-UsageProvider @{
    id        = 'codex'
    short     = 'CX'
    title     = 'CODEX USAGE'
    pillColor = '#FF34D399'
    collect   = {
        $now = Get-Date
        $cooldown = [double]$script:Cfg.activeCooldownMinutes
        $codexDir = [System.IO.Path]::Combine($env:USERPROFILE, '.codex')
        $sessDir  = [System.IO.Path]::Combine($codexDir, 'sessions')

        # Strictly check exact 'codex' CLI process (ignores codex-windows-sandbox-service!)
        $procs = @(Get-Process -Name 'codex' -ErrorAction SilentlyContinue)

        $latestModel = ''
        $recentWrite = $false
        $busy = 0
        $primaryPct = $null
        $secondaryPct = $null
        $resetDt = $null
        $weekResetDt = $null
        [int64]$tokToday = 0
        $sessToday = 0
        $dayCutoff = $now.AddHours(-24)

        if (Test-Path $sessDir) {
            $files = @(Get-ChildItem $sessDir -Filter *.jsonl -Recurse -File -ErrorAction SilentlyContinue |
                       Sort-Object LastWriteTime -Descending)
            if ($files.Count -gt 0) {
                $ageSec = ($now - $files[0].LastWriteTime).TotalSeconds
                if (($ageSec / 60.0) -le $cooldown) { $recentWrite = $true }
                if ($ageSec -le 20) { $busy = 1 }

                foreach ($line in (Read-FileTailLines $files[0].FullName 65536)) {
                    if ($line -match '"model"\s*:\s*"([^"]+)"') { $latestModel = $Matches[1] }
                    # "rate_limits":{"primary":{"used_percent":12.0,...,"resets_at":1764...|"resets_in_seconds":900},
                    #                "secondary":{...weekly...}}  (latest line wins)
                    if ($line.Contains('rate_limits')) {
                        foreach ($win in 'primary', 'secondary') {
                            $mw = [regex]::Match($line, '"' + $win + '"\s*:\s*\{([^}]*)\}')
                            if (-not $mw.Success) { continue }
                            $body = $mw.Groups[1].Value
                            $up = [regex]::Match($body, '"used_percent"\s*:\s*([\d.]+)')
                            if (-not $up.Success) { continue }
                            $p = [int][math]::Round([double]$up.Groups[1].Value)
                            $rd = $null
                            $ra = [regex]::Match($body, '"resets_at"\s*:\s*(\d{10})')
                            $ri = [regex]::Match($body, '"resets_in_seconds"\s*:\s*(\d+)')
                            if ($ra.Success)     { $rd = [DateTimeOffset]::FromUnixTimeSeconds([int64]$ra.Groups[1].Value).LocalDateTime }
                            elseif ($ri.Success) { $rd = $files[0].LastWriteTime.AddSeconds([int64]$ri.Groups[1].Value) }   # relative to when it was logged
                            if ($win -eq 'primary') { $primaryPct = $p; $resetDt = $rd } else { $secondaryPct = $p; $weekResetDt = $rd }
                        }
                    }
                }

                $todayFiles = @($files | Where-Object { $_.LastWriteTime -ge $dayCutoff })
                $sessToday = $todayFiles.Count
                foreach ($tf in @($todayFiles | Select-Object -First 10)) {
                    $st = Get-CachedJsonlStats $tf
                    $tokToday += $st.tokens
                }
            }
        }

        # Active only while a Codex process runs (CLI or the IDE extension's codex.exe),
        # so it leaves the pill as soon as you exit instead of after the cooldown
        $isActive = ($procs.Count -gt 0)
        $appCfg = Get-AppCfg 'codex'
        $tokTarget = [math]::Max(100000, [int64]$appCfg.dailyTokenTarget)
        $tokPct = [int][math]::Min(100, [math]::Round(($tokToday * 100.0) / $tokTarget))

        # Real limits come from the CLI's own rate_limits log lines; without them it's a token estimate
        $isEstimate = ($null -eq $primaryPct)
        $pct = $(if (-not $isEstimate) { $primaryPct } else { 0 })
        $badge = Format-ModelShortName $(if ($latestModel) { $latestModel } else { 'GPT-CODEX' })
        $resetTxt = $(if ($isEstimate) { L 'No limits yet: shown after Codex replies once' }
                      elseif ($resetDt -and $resetDt -gt $now) { Lf '5h limit resets in {0}' (Format-ResetSpan $resetDt) }
                      elseif ($resetDt) { L '5h limit has reset (waiting for next Codex run)' }
                      else { L '5h limit' })
        if ($null -ne $secondaryPct) {
            $r1Lbl = L 'WEEK · CODEX'; $r1Pct = $secondaryPct
            $r1Val = "$secondaryPct%" + $(if ($weekResetDt -and $weekResetDt -gt $now) { ' · ' + (Lf 'resets in {0}' (Format-ResetSpan $weekResetDt)) } else { '' })
        } else {
            $r1Lbl = L 'SESSIONS (24H)'; $r1Pct = [int][math]::Min(100, $sessToday * 10); $r1Val = Lf '{0} sessions' $sessToday
        }

        return @{
            id          = 'codex'
            short       = 'CX'
            title       = 'CODEX USAGE'
            active      = $isActive
            busy        = $busy
            waiting     = 0
            modelBadge  = $badge
            isEstimate  = $isEstimate
            pct         = $pct
            pct5h       = $primaryPct     # the pill always shows this ($null until Codex logs limits)
            pctWeek     = $secondaryPct   # added on the pill if pillShowWeekly
            pct2        = $secondaryPct
            resetAt     = $resetDt
            # Codex has no command that reports limits outside a session, so without logged
            # rate limits there is nothing real to show (a token-vs-target guess would mislead)
            displayNum  = $(if ($isEstimate) { '--' } else { "$pct" })
            displayUnit = $(if ($isEstimate) { '' } else { '%' })
            mainColor   = '#FF34D399'
            pillColor   = '#FF34D399'
            resetLine   = $resetTxt
            row1Lbl     = $r1Lbl
            row1Val     = $r1Val
            row1Pct     = $r1Pct
            row1Color   = '#FF2DD4BF'
            row2Lbl     = Lf '{0} · 24H TOKENS' $badge
            row2Val     = "$(Format-CompactTokens $tokToday) tok"
            row2Pct     = $tokPct
            row2Color   = '#FF38BDF8'
            sessionsTxt = $(if ($procs.Count -gt 0) { Lf '{0} CLI running' $procs.Count } elseif ($recentWrite) { L 'Recent CLI session' } else { L 'Idle' })
            statusTxt   = $(if ($isEstimate) { L 'Waiting for Codex to log its limits' } else { L 'Plan limits from Codex CLI logs' })
            statusPage  = 'https://status.openai.com'   # service status line (same Statuspage API as Claude's)
            dayLine1    = Lf '{0} sessions · {1} tokens (24h)' $sessToday (Format-CompactTokens $tokToday)
            dayLine2    = Lf 'Model: {0}' $(if ($latestModel) { $latestModel } else { 'gpt-codex' })
            sparkColors = @()
        }
    }
}
