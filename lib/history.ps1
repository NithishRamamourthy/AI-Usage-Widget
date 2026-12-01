# --------------------------------------------------------------- history ----
# Ported from clawd-usage-winwidget (MIT, see THIRD_PARTY_NOTICES.md), per app:
# the details show how each app's 5-hour and weekly percentages went over the last
# 7 days (Claude, Antigravity, Codex - whichever report real limits), and for Claude
# which projects spent the most. Every real reading is a sample in usage-history.json.
# Projects come from Claude Code's transcripts: tokens weighted by the model's price,
# so the shares roughly follow what eats the limits (an estimate, not an official
# figure). Hover the chart for the moment under the cursor and that hour's busiest
# project. The project scan runs in a background runspace and reads only new bytes.

# Test runs (smoke mode) keep their own history, so they never touch yours
$script:HistPath = $(if ($env:AIW_SMOKE) { [System.IO.Path]::Combine($env:TEMP, "aiw-history-$PID.json") }
                     else { [System.IO.Path]::Combine($script:Root, 'usage-history.json') })
$HistKeepDays    = 8
$HistStepMinutes = 5      # an unchanged value is sampled at most this often
$HistGapMinutes  = 20     # a longer pause between samples (widget was off): the line breaks
$HistChartHeight = 44.0
$ProjScanMinutes = 15
$script:Hist     = @{}    # appId -> ArrayList of @(unix minute, 5h %, week %); -1 = no value
$script:HistJob  = $null
$script:HistKey  = $null
$script:ProjTry  = [datetime]::MinValue
$script:ProjAt   = $null
$script:ProjCache = @{}
$script:Proj     = $null  # @{ total = @{ name = weight }; hours = @{ hour = @{ name = weight } }; paths = @{ name = cwd } }
$HistColors = @{ session = '#FF4ADE80'; area = '#264ADE80'; week = '#FF60A5FA' }

function Get-UnixMinute([datetime]$t) { return [int][math]::Floor(([DateTimeOffset]$t).ToUnixTimeSeconds() / 60) }
function ConvertFrom-UnixMinute([int]$m) { return [DateTimeOffset]::FromUnixTimeSeconds([int64]$m * 60).LocalDateTime }
function Format-Coord([double]$v) { return $v.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture) }   # path data needs a dot

function Get-HistSamples([string]$appId) {
    if (-not $script:Hist.ContainsKey($appId)) { $script:Hist[$appId] = New-Object System.Collections.ArrayList }
    return ,$script:Hist[$appId]
}

function Load-History {
    try {
        $raw = [System.IO.File]::ReadAllText($script:HistPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($p in $raw.apps.PSObject.Properties) {
            $list = Get-HistSamples $p.Name
            foreach ($s in @($p.Value)) { [void]$list.Add(@([int]$s[0], [int]$s[1], [int]$s[2])) }
        }
    } catch {}
}

function Save-History {
    try {
        $cut = Get-UnixMinute ((Get-Date).AddDays(-$HistKeepDays))
        $parts = @()
        foreach ($id in @($script:Hist.Keys)) {
            $list = $script:Hist[$id]
            while ($list.Count -and $list[0][0] -lt $cut) { $list.RemoveAt(0) }
            $rows = @($list | ForEach-Object { '[{0},{1},{2}]' -f $_[0], $_[1], $_[2] })
            $parts += '"' + $id + '":[' + ($rows -join ',') + ']'
        }
        $tmp = "$($script:HistPath).tmp"
        [System.IO.File]::WriteAllText($tmp, '{"apps":{' + ($parts -join ',') + '}}')
        if ([System.IO.File]::Exists($script:HistPath)) { [System.IO.File]::Replace($tmp, $script:HistPath, [NullString]::Value) }
        else { [System.IO.File]::Move($tmp, $script:HistPath) }
    } catch {}
}

# One sample per real reading; an unchanged value at most every $HistStepMinutes
function Add-UsageSample([string]$appId, $five, $week, [datetime]$at = (Get-Date)) {
    $s = $(if ($null -ne $five) { [int]$five } else { -1 })
    $w = $(if ($null -ne $week) { [int]$week } else { -1 })
    if ($s -lt 0 -and $w -lt 0) { return $false }
    $now = Get-UnixMinute $at
    $list = Get-HistSamples $appId
    if ($list.Count) {
        $last = $list[$list.Count - 1]
        if ($last[1] -eq $s -and $last[2] -eq $w -and $now - $last[0] -lt $HistStepMinutes) { return $false }
        if ($now -lt $last[0]) { return $false }
    }
    [void]$list.Add(@($now, $s, $w))
    return $true
}

# Called on every refresh: a sample from each app that has real (not estimated) limits
function Update-HistorySamples {
    $changed = $false
    foreach ($id in @($script:Snapshots.Keys)) {
        $sn = $script:Snapshots[$id]
        if (-not $sn -or $sn.isEstimate -or ($null -eq $sn.pct5h -and $null -eq $sn.pctWeek)) { continue }
        if (Add-UsageSample $id $sn.pct5h $sn.pctWeek) { $changed = $true }
    }
    if ($changed) { Save-History }
}

# Tokens of every assistant reply since $since, by project folder and hour. Only what was
# appended since the last scan is read; a reply written as several lines with the same
# message id counts once. (Runs in a background runspace.)
$ProjScan = {
    param($root, $cache, $since)
    $prices = @(@('fable', 10), @('mythos', 10), @('opus-5-5', 4), @('opus', 5),
                @('sonnet-5', 2), @('sonnet', 3), @('haiku-5', 0.1), @('haiku', 1))   # first match wins
    $kinds  = @(@('input_tokens', 1), @('cache_creation_input_tokens', 1.25),
                @('cache_read_input_tokens', 0.1), @('output_tokens', 5))
    $from  = [DateTimeOffset]::FromUnixTimeSeconds([int64]$since * 60).UtcDateTime
    $first = [int][math]::Floor($since / 60)
    $seen  = @{}
    if ([System.IO.Directory]::Exists($root)) {
        foreach ($pd in (New-Object System.IO.DirectoryInfo $root).EnumerateDirectories()) {
            foreach ($f in $pd.EnumerateFiles('*.jsonl', [System.IO.SearchOption]::AllDirectories)) {
                if ($f.LastWriteTimeUtc -lt $from) { continue }
                $seen[$f.FullName] = $true
                $c = $cache[$f.FullName]
                if (-not $c -or $f.Length -lt $c.pos) {
                    $c = @{ pos = [int64]0; ids = @{}; dir = $pd.Name; cwd = $null; w = @{} }
                    $cache[$f.FullName] = $c
                }
                if ($f.Length -eq $c.pos) { continue }
                try {
                    $fs = New-Object System.IO.FileStream($f.FullName, 'Open', 'Read', 'ReadWrite')
                    try {
                        [void]$fs.Seek($c.pos, 'Begin')
                        $text = (New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)).ReadToEnd()
                    } finally { $fs.Dispose() }
                } catch { continue }
                $end = $text.LastIndexOf("`n")          # a line still being written waits for the next scan
                if ($end -lt 0) { continue }
                $text = $text.Substring(0, $end + 1)
                $c.pos += [System.Text.Encoding]::UTF8.GetByteCount($text)
                foreach ($line in $text.Split("`n")) {
                    if (-not $c.cwd) {
                        $x = [regex]::Match($line, '"cwd":"((?:[^"\\]|\\.)*)"')
                        if ($x.Success) { $c.cwd = $x.Groups[1].Value.Replace('\\', '\') }
                    }
                    if ($line.IndexOf('"usage":{"input_tokens"', [StringComparison]::Ordinal) -lt 0) { continue }
                    $id = [regex]::Match($line, '"id":"(msg_[^"]+)"')
                    if ($id.Success) {
                        if ($c.ids.ContainsKey($id.Groups[1].Value)) { continue }
                        $c.ids[$id.Groups[1].Value] = 1
                    }
                    $model = [regex]::Match($line, '"model":"([^"]+)"').Groups[1].Value
                    if ($model -eq '<synthetic>') { continue }
                    $ts = [regex]::Match($line, '"timestamp":"([^"]+)"')
                    if (-not $ts.Success) { continue }
                    try { $at = [DateTimeOffset]::Parse($ts.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture) } catch { continue }
                    $hour = [int][math]::Floor($at.ToUnixTimeSeconds() / 3600)
                    if ($hour -lt $first) { continue }
                    $price = 3
                    foreach ($p in $prices) { if ($model.Contains($p[0])) { $price = $p[1]; break } }
                    $tok = 0.0
                    foreach ($k in $kinds) {
                        $v = [regex]::Match($line, '"' + $k[0] + '":(\d+)')
                        if ($v.Success) { $tok += $k[1] * [double]$v.Groups[1].Value }
                    }
                    $c.w[$hour] = [double]$c.w[$hour] + $price * $tok
                }
            }
        }
    }
    foreach ($k in @($cache.Keys)) { if (-not $seen[$k]) { $cache.Remove($k) } }   # fell out of the week

    $cwds = @{}
    foreach ($c in $cache.Values) { if ($c.cwd -and -not $cwds[$c.dir]) { $cwds[$c.dir] = $c.cwd } }
    $userHome = $env:USERPROFILE.TrimEnd('\')
    $r = @{ total = @{}; hours = @{}; paths = @{} }
    foreach ($c in $cache.Values) {
        $cwd = $cwds[$c.dir]
        if (-not $cwd) { $cwd = $c.dir }
        $name = $(if ($cwd.TrimEnd('\') -eq $userHome) { '~' } else { Split-Path -Leaf $cwd.TrimEnd('\') })
        if (-not $name) { $name = $cwd }
        $r.paths[$name] = $cwd
        foreach ($h in $c.w.Keys) {
            if ($h -lt $first) { continue }
            $r.total[$name] = [double]$r.total[$name] + $c.w[$h]
            if (-not $r.hours[$h]) { $r.hours[$h] = @{} }
            $r.hours[$h][$name] = [double]$r.hours[$h][$name] + $c.w[$h]
        }
    }
    return $r
}

function Start-ProjectScan {
    if ($script:HistJob) { return }
    $script:ProjTry = Get-Date
    $dir = $(if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { [System.IO.Path]::Combine($env:USERPROFILE, '.claude') })
    $ps = [powershell]::Create()
    [void]$ps.AddScript($ProjScan.ToString()).AddArgument([System.IO.Path]::Combine($dir, 'projects')).AddArgument($script:ProjCache).AddArgument((Get-UnixMinute ((Get-Date).AddDays(-7))))
    $script:HistJob = @{ ps = $ps; handle = $ps.BeginInvoke() }
}

function Collect-ProjectScan {
    $job = $script:HistJob
    if (-not $job -or -not $job.handle.IsCompleted) { return }
    $script:HistJob = $null
    try {
        $out = $job.ps.EndInvoke($job.handle)
        if ($job.ps.Streams.Error.Count) { throw $job.ps.Streams.Error[0].Exception }
        $script:Proj = $out[0]; $script:ProjAt = Get-Date; $script:HistKey = $null
    } catch { Write-WidgetLog 'history' $_.Exception.Message }
    finally { $job.ps.Dispose() }
}

function Set-HistLegend([string]$appId) {
    $c = $UI.HistCaption
    $c.Inlines.Clear()
    if (-not (Get-HistSamples $appId).Count) { $c.Text = L 'No readings yet - the chart fills in as the widget runs'; return }
    foreach ($p in @(@('session', '5-hour'), @('week', 'week'))) {
        $mark = New-Object System.Windows.Documents.Run ([string][char]0x2501 + ' ')
        $mark.Foreground = New-WpfBrush $HistColors[$p[0]]
        $c.Inlines.Add($mark)
        $c.Inlines.Add((New-Object System.Windows.Documents.Run ((L $p[1]) + '    ')))
    }
}

function Draw-HistoryChart([string]$appId) {
    $cv = $UI.HistChart
    $cv.Children.Clear()
    $UI.HistDays.Children.Clear()
    $W = $BarMaxWidth; $H = $HistChartHeight
    $t1 = Get-UnixMinute (Get-Date)
    $t0 = $t1 - 7 * 1440
    $script:HistRange = @($t0, $t1, $appId)

    # Midnights, with weekday names under each day
    $day = (ConvertFrom-UnixMinute $t0).Date.AddDays(1)
    $prevX = 0.0
    while ($true) {
        $x = $(if ($day -lt (Get-Date)) { $W * ((Get-UnixMinute $day) - $t0) / ($t1 - $t0) } else { $W })
        $name = $day.AddDays(-1).ToString('ddd', (Get-LangCulture))
        if ($x - $prevX -ge 14) {
            $tb = New-Object System.Windows.Controls.TextBlock
            $tb.Text = $name; $tb.FontFamily = 'Segoe UI'; $tb.FontSize = 8
            $tb.Foreground = New-WpfBrush '#FF52525B'; $tb.Width = $x - $prevX; $tb.TextAlignment = 'Center'
            [System.Windows.Controls.Canvas]::SetLeft($tb, $prevX)
            [void]$UI.HistDays.Children.Add($tb)
        }
        if ($day -ge (Get-Date)) { break }
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = $x; $ln.X2 = $x; $ln.Y1 = 0; $ln.Y2 = $H
        $ln.Stroke = New-WpfBrush '#1AFFFFFF'; $ln.StrokeThickness = 1
        [void]$cv.Children.Add($ln)
        $prevX = $x
        $day = $day.AddDays(1)
    }

    # Runs of samples without gaps; each becomes a figure of its own
    $samples = Get-HistSamples $appId
    foreach ($col in @(@(2, 'week'), @(1, 'session'))) {
        $line = New-Object System.Text.StringBuilder
        $area = New-Object System.Text.StringBuilder
        $run = New-Object System.Collections.ArrayList
        $flush = {
            if ($run.Count -ge 1) {
                $pts = @($run | ForEach-Object { (Format-Coord $_[0]) + ',' + (Format-Coord $_[1]) })
                if ($run.Count -eq 1) { $pts += (Format-Coord ($run[0][0] + 1)) + ',' + (Format-Coord $run[0][1]) }
                [void]$line.Append('M' + ($pts -join ' L') + ' ')
                [void]$area.Append('M' + (Format-Coord $run[0][0]) + ',' + (Format-Coord $H) + ' L' + ($pts -join ' L') +
                                   ' L' + (Format-Coord ($run[$run.Count - 1][0] + $(if ($run.Count -eq 1) { 1 } else { 0 }))) + ',' + (Format-Coord $H) + ' Z ')
            }
        }
        $prevT = $null
        foreach ($s in $samples) {
            if ($s[0] -lt $t0) { continue }
            $v = $s[$col[0]]
            if ($v -lt 0 -or ($null -ne $prevT -and $s[0] - $prevT -gt $HistGapMinutes)) { . $flush; $run.Clear() }
            $prevT = $s[0]
            if ($v -ge 0) { [void]$run.Add(@(($W * ($s[0] - $t0) / ($t1 - $t0)), (1 + ($H - 2) * (1 - [math]::Min(100, $v) / 100.0)))) }
        }
        . $flush
        if (-not $line.Length) { continue }
        if ($col[1] -eq 'session') {
            $fill = New-Object System.Windows.Shapes.Path
            $fill.Data = [System.Windows.Media.Geometry]::Parse($area.ToString())
            $fill.Fill = New-WpfBrush $HistColors.area
            [void]$cv.Children.Add($fill)
        }
        $path = New-Object System.Windows.Shapes.Path
        $path.Data = [System.Windows.Media.Geometry]::Parse($line.ToString())
        $path.Stroke = New-WpfBrush $HistColors[$col[1]]
        $path.StrokeThickness = 1.2
        $path.StrokeLineJoin = 'Round'
        [void]$cv.Children.Add($path)
    }

    $script:HistCursor = New-Object System.Windows.Shapes.Line
    $script:HistCursor.Y1 = 0; $script:HistCursor.Y2 = $H
    $script:HistCursor.Stroke = New-WpfBrush '#66FFFFFF'; $script:HistCursor.StrokeThickness = 1
    $script:HistCursor.Visibility = 'Collapsed'
    [void]$cv.Children.Add($script:HistCursor)
    Set-HistLegend $appId
}

# The point under the mouse: time, both percentages and (Claude) that hour's busiest project
function Show-HistPoint([double]$x) {
    if (-not $script:HistRange) { return }
    $t0 = $script:HistRange[0]; $t1 = $script:HistRange[1]; $appId = $script:HistRange[2]
    $x = [math]::Max(0, [math]::Min($BarMaxWidth, $x))
    $t = [int]($t0 + ($t1 - $t0) * $x / $BarMaxWidth)
    $script:HistCursor.X1 = $x; $script:HistCursor.X2 = $x
    $script:HistCursor.Visibility = 'Visible'
    $a = Get-HistSamples $appId
    $lo = 0; $hi = $a.Count - 1; $hit = $null
    while ($lo -le $hi) {                                           # nearest sample at or before the cursor
        $mid = [int][math]::Floor(($lo + $hi) / 2)
        if ($a[$mid][0] -le $t) { $hit = $a[$mid]; $lo = $mid + 1 } else { $hi = $mid - 1 }
    }
    $parts = @((ConvertFrom-UnixMinute $t).ToString('ddd HH:mm', (Get-LangCulture)))
    if ($hit -and $t - $hit[0] -le $HistGapMinutes) {
        if ($hit[1] -ge 0) { $parts += (Lf '5h {0}%' $hit[1]) }
        if ($hit[2] -ge 0) { $parts += (Lf 'week {0}%' $hit[2]) }
    } else { $parts += (L 'no data') }
    if ($appId -eq 'claude' -and $script:Proj) {
        $byName = $script:Proj.hours[[int][math]::Floor($t / 60)]
        if ($byName -and $byName.Count) { $parts += ($byName.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key }
    }
    $UI.HistCaption.Text = $parts -join '  ·  '
}

function Show-Projects {
    $rows = $UI.ProjRows
    $rows.Children.Clear()
    $p = $script:Proj
    if (-not $p) {
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = 'Counting...'; $tb.FontFamily = 'Segoe UI'; $tb.FontSize = 10
        $tb.Foreground = New-WpfBrush '#FF6B7280'
        [void]$rows.Children.Add($tb)
        return
    }
    $sum = 0.0
    foreach ($v in $p.total.Values) { $sum += $v }
    if ($sum -le 0) { $UI.ProjPanel.Visibility = 'Collapsed'; return }
    foreach ($e in @($p.total.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 4)) {
        $share = 100.0 * $e.Value / $sum
        $g = New-Object System.Windows.Controls.Grid
        $g.Margin = New-Object System.Windows.Thickness 0, 0, 0, 2
        $g.Background = [System.Windows.Media.Brushes]::Transparent
        $g.ToolTip = $p.paths[$e.Key]
        foreach ($w in @('*', '70', '34')) {
            $cd = New-Object System.Windows.Controls.ColumnDefinition
            $cd.Width = $(if ($w -eq '*') { New-Object System.Windows.GridLength(1, 'Star') } else { New-Object System.Windows.GridLength([double]$w) })
            $g.ColumnDefinitions.Add($cd)
        }
        $name = New-Object System.Windows.Controls.TextBlock
        $name.Text = $e.Key; $name.FontFamily = 'Segoe UI'; $name.FontSize = 10
        $name.Foreground = New-WpfBrush '#FFD4D4D8'; $name.TextTrimming = 'CharacterEllipsis'
        $name.Margin = New-Object System.Windows.Thickness 0, 0, 8, 0
        $bg = New-Object System.Windows.Controls.Border
        $bg.Background = New-WpfBrush '#26FFFFFF'; $bg.CornerRadius = New-Object System.Windows.CornerRadius 2; $bg.Height = 4; $bg.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($bg, 1)
        $bar = New-Object System.Windows.Controls.Border
        $bar.Background = New-WpfBrush '#FFD77757'; $bar.CornerRadius = New-Object System.Windows.CornerRadius 2; $bar.HorizontalAlignment = 'Left'
        $bar.Width = [math]::Max(2, 70 * $share / 100)
        $bg.Child = $bar
        $pct = New-Object System.Windows.Controls.TextBlock
        $pct.Text = '{0:0}%' -f $share; $pct.FontFamily = 'Segoe UI'; $pct.FontSize = 10
        $pct.Foreground = New-WpfBrush '#FF8B8B94'; $pct.TextAlignment = 'Right'
        [System.Windows.Controls.Grid]::SetColumn($pct, 2)
        foreach ($el in @($name, $bg, $pct)) { [void]$g.Children.Add($el) }
        [void]$rows.Children.Add($g)
    }
}

# Called from Sync-WidgetUI with the focused app
function Update-History([string]$appId) {
    Collect-ProjectScan
    $hasHist = $script:Hist.ContainsKey($appId) -or $appId -in @('claude', 'antigravity', 'codex')
    if (-not $script:Cfg.showHistory -or -not $hasHist) { $UI.HistPanel.Visibility = 'Collapsed'; $UI.ProjPanel.Visibility = 'Collapsed'; return }
    $UI.HistPanel.Visibility = 'Visible'
    $UI.ProjPanel.Visibility = $(if ($appId -eq 'claude') { 'Visible' } else { 'Collapsed' })
    if ($UI.DetailsPanel.Visibility -ne 'Visible') { return }       # nothing drawn while the details are closed
    if ($appId -eq 'claude' -and ([datetime]::Now - $script:ProjTry).TotalMinutes -ge $ProjScanMinutes) { Start-ProjectScan }
    # Redrawn when there is something new, and every ten minutes as the week slides on
    $n = (Get-HistSamples $appId).Count
    $now = Get-Date
    $key = '{0}|{1}|{2}|{3}|{4}{5}' -f $appId, $n, $(if ($n) { (Get-HistSamples $appId)[$n - 1][0] }), $script:ProjAt, $now.ToString('yyyyMMddHH'), [math]::Floor($now.Minute / 10)
    if ($key -eq $script:HistKey) { return }
    $script:HistKey = $key
    Draw-HistoryChart $appId
    if ($appId -eq 'claude') { Show-Projects }
}

Load-History

if ($UI -and $UI.HistChart) {   # (unit tests load this module without the card)
    $UI.HistChart.add_MouseMove({ param($s, $e) Show-HistPoint $e.GetPosition($UI.HistChart).X })
    $UI.HistChart.add_MouseLeave({
        if ($script:HistCursor) { $script:HistCursor.Visibility = 'Collapsed' }
        if ($script:HistRange) { Set-HistLegend $script:HistRange[2] }
    })
}
