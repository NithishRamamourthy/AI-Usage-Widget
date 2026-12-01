# ---------------------------------------------------------------- config ----
# Loads and saves config.json with hot-reload support when edited on disk.

$DefaultAppConfigs = [ordered]@{
    claude      = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'session'; dailyTokenTarget = 12000000 }
    codex       = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'session'; dailyTokenTarget = 8000000 }
    antigravity = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'tokens';  dailyTokenTarget = 35000000 }
    openchamber = [ordered]@{ enabled = $true; skin = 'classic'; scene = 'auto'; mainMetric = 'budget';  dailyBudgetUsd = 15.0; dailyTokenTarget = 12000000 }
}

$DefaultConfig = [ordered]@{
    refreshSeconds             = 8
    claudeUsageIntervalSeconds = 90
    activeCooldownMinutes      = 10
    idleBehavior               = 'dot'   # 'dot' = tiny AI Idle pill, 'hide' = hide pill until an app is active
    showPill                   = $true
    pillOnAutoHide             = 'follow' # auto-hide taskbar: 'follow' = hide/show with it, 'float' = always visible by the tray
    hideFlyoutOnOutsideClick   = $true   # clicking anywhere outside the widget hides the card
    pillShowSecondLimit        = $true   # pill shows both limits when known, e.g. "CL 83·79%" (session·week)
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
        if ($f.Name -notmatch '^aiw-(?:claude-usage|openchamber)-(\d+)\.(?:txt|err|json)$') { continue }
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
    if ($span.TotalMinutes -le 0) { return 'resetting soon' }
    if ($span.TotalDays -ge 1) {
        return ('{0}d {1}h' -f [int][math]::Floor($span.TotalDays), $span.Hours)
    }
    if ($span.TotalHours -ge 1) {
        return ('{0}h {1}m' -f [int][math]::Floor($span.TotalHours), $span.Minutes)
    }
    return ('{0}m' -f [math]::Max(1, [int][math]::Ceiling($span.TotalMinutes)))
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

# Cached fast regex token scanner for .jsonl files (skips unchanged files in 0ms)
# Computes both raw tokens and weighted effective tokens (input + 5*output + 0.06*cache_read)
$script:JsonlStatsCache = @{}
function Get-CachedJsonlStats([System.IO.FileInfo]$file, [int]$maxBytes = 2097152) {
    $key = $file.FullName
    $ticks = $file.LastWriteTimeUtc.Ticks
    if ($script:JsonlStatsCache.ContainsKey($key) -and $script:JsonlStatsCache[$key].ticks -eq $ticks) {
        return $script:JsonlStatsCache[$key]
    }
    [int64]$rawTokens = 0
    [double]$effTokens = 0.0
    $turns = 0
    $subs  = 0
    $rxOut = [regex]'"output_tokens"\s*:\s*(\d+)'
    $rxIn  = [regex]'"input_tokens"\s*:\s*(\d+)'
    $rxCr1 = [regex]'"cache_read_input_tokens"\s*:\s*(\d+)'
    $rxCr2 = [regex]'"cache_read_tokens"\s*:\s*(\d+)'
    $rxTot = [regex]'"total_tokens"\s*:\s*(\d+)'
    [int64]$maxTot = 0
    try {
        $fs = [System.IO.FileStream]::new($key, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            if ($fs.Length -gt $maxBytes) { [void]$fs.Seek(-$maxBytes, [System.IO.SeekOrigin]::End) }
            $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8)
            while ($null -ne ($line = $sr.ReadLine())) {
                if ($line.Contains('output_tokens')) {
                    $mOut = $rxOut.Match($line)
                    if ($mOut.Success) {
                        $turns++
                        $outV = [int64]$mOut.Groups[1].Value
                        $inV  = 0; $crV = 0
                        $mIn = $rxIn.Match($line);  if ($mIn.Success)  { $inV = [int64]$mIn.Groups[1].Value }
                        $mC1 = $rxCr1.Match($line); if ($mC1.Success)  { $crV += [int64]$mC1.Groups[1].Value }
                        $mC2 = $rxCr2.Match($line); if ($mC2.Success)  { $crV += [int64]$mC2.Groups[1].Value }
                        $rawTokens += ($outV + $inV + $crV)
                        $effTokens += ($inV + 5.0 * $outV + 0.05 * $crV)
                    }
                } elseif ($line.Contains('total_tokens')) {
                    $mT = $rxTot.Match($line)
                    if ($mT.Success) {
                        $v = [int64]$mT.Groups[1].Value
                        if ($v -gt $maxTot) { $maxTot = $v }
                    }
                }
                if ($line.Contains('invoke_subagent')) { $subs++ }
            }
        } finally { $fs.Close() }
    } catch {}
    if ($maxTot -gt $rawTokens) {
        $rawTokens = $maxTot
        $effTokens = $maxTot * 0.25
    }
    $entry = @{ ticks = $ticks; tokens = $rawTokens; effTokens = [int64]$effTokens; turns = $turns; subs = $subs }
    $script:JsonlStatsCache[$key] = $entry
    return $entry
}

$script:Cfg = Load-Config
