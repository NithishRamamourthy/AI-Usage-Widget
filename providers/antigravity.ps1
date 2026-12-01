# ---------------------------------------------------- provider: antigravity ----
# Reads live Antigravity conversations from ~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl
# capturing the exact active model, live streaming status, subagents, and 24h token counts.

Register-UsageProvider @{
    id        = 'antigravity'
    short     = 'AG'
    title     = 'ANTIGRAVITY'
    pillColor = '#FFA78BFA'
    collect   = {
        $now = Get-Date
        $cooldown = [double]$script:Cfg.activeCooldownMinutes
        $brainDir = [System.IO.Path]::Combine($env:USERPROFILE, '.gemini', 'antigravity', 'brain')
        $procs = @(Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue)

        $latestModel = ''
        $recentWrite = $false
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
                $ageMin = ($now - $tFiles[0].LastWriteTime).TotalMinutes
                if ($ageMin -le $cooldown) { $recentWrite = $true }

                foreach ($tf in $tFiles) {
                    if (($now - $tf.LastWriteTime).TotalMinutes -le 30) { $activeConvs++ }
                    if (($now - $tf.LastWriteTime).TotalSeconds -le 25) { $busyCount++ }
                }

                # Inspect latest active transcript for live model & current context window
                foreach ($line in (Read-FileTailLines $tFiles[0].FullName 65536)) {
                    if ($line -match '"model"\s*:\s*"([^"]+)"') { $latestModel = $Matches[1] }
                    if ($line -match '"input_tokens"\s*:\s*(\d+)') {
                        $inTok = [int64]$Matches[1]
                        $crTok = $(if ($line -match '"cache_read_tokens"\s*:\s*(\d+)') { [int64]$Matches[1] } else { 0 })
                        if (($inTok + $crTok) -gt 0) { $latestCtx = $inTok + $crTok }
                    }
                }

                # Sum 5h weighted load & 24h tokens across transcripts updated in last 24h
                [int64]$eff5h = 0
                $win5hCutoff = $now.AddHours(-5)
                foreach ($tf in @($tFiles | Where-Object { $_.LastWriteTime -ge $dayCutoff } | Select-Object -First 10)) {
                    $st = Get-CachedJsonlStats $tf
                    $tokToday     += $st.tokens
                    $stepsToday   += $st.turns
                    $subagentRuns += $st.subs
                    if ($tf.LastWriteTime -ge $win5hCutoff) { $eff5h += $st.effTokens }
                }
            }
        }

        $isActive = ($procs.Count -gt 0) -or $recentWrite
        $appCfg = Get-AppCfg 'antigravity'
        $tokTarget = [math]::Max(200000, [int64]$appCfg.dailyTokenTarget)
        $pct = [int][math]::Min(99, [math]::Round(($eff5h * 100.0) / $tokTarget))
        $ctxPct = [int][math]::Min(100, [math]::Round(($latestCtx * 100.0) / 1000000.0))
        $subPct = [int][math]::Min(100, $subagentRuns * 10)

        $badge = Format-ModelShortName $(if ($latestModel) { $latestModel } else { 'GEMINI 4' })

        return @{
            id          = 'antigravity'
            short       = 'AG'
            title       = 'ANTIGRAVITY'
            active      = $isActive
            busy        = $busyCount
            waiting     = 0
            modelBadge  = $badge
            # Antigravity exposes no quota on disk: this is local 5h tokens vs. your own
            # dailyTokenTarget, so it is shown with '~' and never triggers limit alerts
            isEstimate  = $true
            pct         = $pct
            displayNum  = "~$pct"
            displayUnit = '%'
            mainColor   = '#FFA78BFA'
            pillColor   = '#FFE0E7FF'
            resetLine   = "Estimate: $(Format-CompactTokens $eff5h) of $(Format-CompactTokens $tokTarget) target tokens (5h)"
            row1Lbl     = 'ACTIVE CONTEXT · 1M'
            row1Val     = "$(Format-CompactTokens $latestCtx) / 1.0M"
            row1Pct     = $ctxPct
            row1Color   = '#FF818CF8'
            row2Lbl     = "$badge · 24H"
            row2Val     = "$stepsToday steps · $subagentRuns subagents"
            row2Pct     = [math]::Max($subPct, [math]::Min(100, $stepsToday))
            row2Color   = '#FFF472B6'
            sessionsTxt = "$([math]::Max(1, $activeConvs)) convs" + $(if ($busyCount) { " · $busyCount streaming" } else { ' · open' })
            statusTxt   = "Estimate from local logs (not a plan limit)" + $(if ($latestModel) { " · $latestModel" } else { '' })
            dayLine1    = "$stepsToday model steps · $(Format-CompactTokens $tokToday) tokens (24h)"
            dayLine2    = "Current context: $(Format-CompactTokens $latestCtx) · $subagentRuns subagent calls"
            sparkColors = @()
        }
    }
}
