# --------------------------------------------------- provider: openchamber ----
# Tracks OpenChamber ADE & OpenCode sessions via:
#   1. Live instance PIDs in ~/.config/openchamber/run/instances/<pid>
#   2. Read-only Node.js sqlite query against ~/.local/share/opencode/opencode.db
#      (session_v2 + session_message: exact model, multi-run models, cost USD, tokens, diffs!)

$script:OCState = @{
    nodeExe   = $null
    probeProc = $null
    probeFile = [System.IO.Path]::Combine($env:TEMP, "aiw-openchamber-$PID.json")
    errFile   = [System.IO.Path]::Combine($env:TEMP, "aiw-openchamber-$PID.err")
    scriptPath = [System.IO.Path]::Combine($env:TEMP, "aiw-oc-query.js")
    probeAt   = [datetime]::MinValue
    data      = $null
}
try { $script:OCState.nodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source } catch {}

if ($script:OCState.nodeExe) {
    $jsQuery = @'
const { DatabaseSync } = require('node:sqlite');
const path = require('node:path'), os = require('node:os'), fs = require('node:fs');
const dbPath = path.join(os.homedir(), '.local/share/opencode/opencode.db');
if (!fs.existsSync(dbPath)) { console.log('{}'); process.exit(0); }
const db = new DatabaseSync(dbPath, { readOnly: true });
const nowMs = Date.now();
const dayCutoff = nowMs - 86400 * 1000;
const recentCutoff = nowMs - 15 * 60 * 1000;

const sessions = db.prepare(`
  SELECT cost, tokens_input, tokens_output, tokens_cache_read, summary_diffs, model, time_updated, time_busy, time_idle
  FROM session_v2
  WHERE time_updated >= ?
  ORDER BY time_updated DESC
`).all(dayCutoff);

let costToday = 0, tokToday = 0, diffsToday = 0, busyCount = 0;
for (const s of sessions) {
  costToday += Number(s.cost || 0);
  tokToday += Number(s.tokens_input || 0) + Number(s.tokens_output || 0) + Number(s.tokens_cache_read || 0);
  diffsToday += Number(s.summary_diffs || 0);
  if (s.time_busy && (!s.time_idle || s.time_busy > s.time_idle) && (nowMs - Number(s.time_updated || 0)) < 120000) {
    busyCount++;
  }
}

const msgs = db.prepare(`
  SELECT data, time_created FROM session_message
  WHERE type = 'assistant'
  ORDER BY time_created DESC LIMIT 15
`).all();

let latestModel = '';
const recentModels = new Set();
for (const m of msgs) {
  try {
    const d = JSON.parse(m.data);
    const mid = (d.model && d.model.id) ? d.model.id : (typeof d.model === 'string' ? d.model : '');
    if (mid) {
      if (!latestModel) latestModel = mid;
      if ((nowMs - Number(m.time_created || 0)) <= recentCutoff) recentModels.add(mid);
    }
  } catch {}
}
db.close();
console.log(JSON.stringify({
  sessionsToday: sessions.length,
  costToday,
  tokToday,
  diffsToday,
  busyCount,
  latestModel,
  recentModels: Array.from(recentModels)
}));
'@
    try { [System.IO.File]::WriteAllText($script:OCState.scriptPath, $jsQuery, [System.Text.Encoding]::UTF8) } catch {}
}

function Step-OpenChamberProbe([bool]$shouldRun) {
    $st = $script:OCState
    if ($st.probeProc -and $st.probeProc.HasExited) {
        $st.probeProc = $null
        if (Test-Path $st.probeFile) {
            try {
                $raw = [System.IO.File]::ReadAllText($st.probeFile, [System.Text.Encoding]::UTF8).Trim()
                if ($raw.StartsWith('{')) { $st.data = $raw | ConvertFrom-Json }
            } catch {}
        }
    }
    if (-not $shouldRun -or -not $st.nodeExe -or -not (Test-Path $st.scriptPath)) { return }
    if ($st.probeProc -and -not $st.probeProc.HasExited) { return }
    if (((Get-Date) - $st.probeAt).TotalSeconds -ge 6) {
        $st.probeAt = Get-Date
        try {
            $st.probeProc = Start-Process -FilePath $st.nodeExe `
                -ArgumentList '--no-warnings', "`"$($st.scriptPath)`"" `
                -RedirectStandardOutput $st.probeFile -RedirectStandardError $st.errFile -WindowStyle Hidden -PassThru
        } catch { $st.probeProc = $null }
    }
}

Register-UsageProvider @{
    id        = 'openchamber'
    short     = 'OC'
    title     = 'OPENCHAMBER'
    pillColor = '#FFF59E0B'
    collect   = {
        $now = Get-Date
        $cooldown = [double]$script:Cfg.activeCooldownMinutes
        $instDir = [System.IO.Path]::Combine($env:USERPROFILE, '.config', 'openchamber', 'run', 'instances')
        $dbFile  = [System.IO.Path]::Combine($env:USERPROFILE, '.local', 'share', 'opencode', 'opencode.db')

        # 1. Check live OpenChamber instance PIDs
        $liveInstances = 0
        if (Test-Path $instDir) {
            foreach ($d in @(Get-ChildItem $instDir -Directory -ErrorAction SilentlyContinue)) {
                if ($d.Name -match '^\d+$') {
                    if (Get-Process -Id ([int]$d.Name) -ErrorAction SilentlyContinue) { $liveInstances++ }
                }
            }
        }
        $ocProcs = @(Get-Process -Name 'OpenChamber','opencode' -ErrorAction SilentlyContinue)

        # Active only while OpenChamber/opencode is actually running. (A recent database write
        # used to count too, which kept the app on the pill for 10 minutes after you exited it.)
        $isActive = ($liveInstances -gt 0) -or ($ocProcs.Count -gt 0)
        Step-OpenChamberProbe ($isActive -or ($null -eq $script:OCState.data))

        $d = $script:OCState.data
        $costToday  = $(if ($d -and $null -ne $d.costToday)  { [double]$d.costToday }  else { 0.0 })
        $tokToday   = $(if ($d -and $null -ne $d.tokToday)   { [int64]$d.tokToday }    else { 0 })
        $diffsToday = $(if ($d -and $null -ne $d.diffsToday) { [int]$d.diffsToday }    else { 0 })
        $sessToday  = $(if ($d -and $null -ne $d.sessionsToday) { [int]$d.sessionsToday } else { 0 })
        $busyCount  = $(if ($d -and $null -ne $d.busyCount)  { [int]$d.busyCount }     else { 0 })
        $latestMod  = $(if ($d -and $d.latestModel)          { [string]$d.latestModel } else { 'OPENCODE' })
        $recMods    = @($(if ($d -and $d.recentModels) { $d.recentModels } else { @() }))

        $appCfg = Get-AppCfg 'openchamber'
        $budget = [math]::Max(1.0, [double]$appCfg.dailyBudgetUsd)
        $tokTarget = [math]::Max(200000, [int64]$appCfg.dailyTokenTarget)
        $tokPct = [int][math]::Min(100, [math]::Round(($tokToday * 100.0) / $tokTarget))

        $isEstimate = ($costToday -le 0.005)   # budget mode is real spend; token mode is a guess vs. a target
        if ($costToday -gt 0.005) {
            $pct = [int][math]::Min(100, [math]::Round(($costToday * 100.0) / $budget))
            $dispNum  = ('${0:0.00}' -f $costToday)
            $dispUnit = ('/${0:0}' -f $budget)
            $resetTxt = Lf '{0}% of ${1} daily budget · {2} tok' $pct $budget (Format-CompactTokens $tokToday)
        } else {
            # Free / subscription / local models (cost == $0.00): there is no OpenChamber limit to
            # report, so show the real token count; the bar is against your own dailyTokenTarget
            $pct = $tokPct
            $dispNum  = Format-CompactTokens $tokToday
            $dispUnit = ' tok'
            $resetTxt = Lf '{0} tokens today · {1}% of your {2} daily target' (Format-CompactTokens $tokToday) $pct (Format-CompactTokens $tokTarget)
        }

        $badge = $(if ($recMods.Count -gt 1) { "FUSION · $($recMods.Count)X" } else { Format-ModelShortName $latestMod })

        # Dynamic orbiting spark colors matching active model families!
        $sparks = @()
        $modelsForSparks = $(if ($recMods.Count -gt 0) { $recMods } else { @($latestMod) })
        foreach ($rm in $modelsForSparks) {
            if ($rm -match '(?i)claude|sonnet|opus|haiku') { $sparks += '#FFD77757' }
            elseif ($rm -match '(?i)gpt|o3|o4|codex')      { $sparks += '#FF34D399' }
            elseif ($rm -match '(?i)gemini')               { $sparks += '#FFA78BFA' }
            else                                           { $sparks += '#FF22D3EE' }
        }

        return @{
            id          = 'openchamber'
            short       = 'OC'
            title       = 'OPENCHAMBER'
            active      = $isActive
            busy        = $busyCount
            waiting     = 0
            modelBadge  = $badge
            isEstimate  = $isEstimate
            pct         = $pct
            displayNum  = $dispNum
            displayUnit = $dispUnit
            mainColor   = '#FFFBBF24'
            pillColor   = '#FFF59E0B'
            resetLine   = $resetTxt
            row1Lbl     = Lf '{0} · 24H TOKENS' $badge
            row1Val     = Lf '{0} tok · {1} sessions' (Format-CompactTokens $tokToday) $sessToday
            row1Pct     = $tokPct
            row1Color   = '#FFFB923C'
            row2Lbl     = L 'REVIEW · DIFFS TODAY'
            row2Val     = Lf '{0} file diffs' $diffsToday
            row2Pct     = [int][math]::Min(100, $diffsToday * 5)
            row2Color   = '#FF22D3EE'
            sessionsTxt = $(if ($liveInstances -gt 0) { (Lf '{0} instance' $liveInstances) + ' · ' + $(if ($busyCount) { Lf '{0} working' $busyCount } else { L 'ready' }) } else { Lf '{0} sessions today' $sessToday })
            statusTxt   = Lf 'OpenCode DB live · {0}' $latestMod
            dayLine1    = (Lf '{0} sessions · {1} tok' $sessToday (Format-CompactTokens $tokToday)) + " · `$$('{0:0.00}' -f $costToday)"
            dayLine2    = Lf 'Latest model: {0} · {1} diffs' $latestMod $diffsToday
            sparkColors = $sparks
        }
    }
}
