# ------------------------------------------------------------------- pill ----
# Renders and animates the 4 selectable Taskbar Pill styles:
#   - 'terrarium'   (#5, default): Bounded per-app mini terrariums — each pet stays inside its own lane!
#   - 'mascot-bars' (#1):          Frosted capsule with live mini pixel mascots + stacked dual bars
#   - 'rings'       (#3):          Frosted capsule with concentric dual-limit progress rings
#   - 'capsules'    (#4):          Separate per-app frosted glow capsules (no outer box)

$MiniPx = 1.05
$MiniPy = 1.15
$script:MiniGeoCache = @{}
$script:PillAnim     = @{
    tick    = 0
    walkers = @{}   # appId -> @{ x; dir; blinkAt }
    liveEls = @()   # active per-app UI refs for fast zero-rebuild 75ms stepping
}

function Get-SecondaryLevelHex([object]$pct2, [string]$fallback = '#FF60A5FA') {
    if ($null -eq $pct2) { return $fallback }
    $lvl = Get-LevelHex ([double]$pct2)
    return $(if ($lvl) { $lvl } else { $fallback })
}

# Cached 18x12 mini mascot geometry (0 allocations once warm)
function Get-MiniMascotGeo([string]$appId, [string]$feet, [string]$eyes, [int]$look, [int]$pulsePhase) {
    $key = "$appId|$feet|$eyes|$look|$pulsePhase"
    if ($script:MiniGeoCache.ContainsKey($key)) { return $script:MiniGeoCache[$key] }

    $f = @{ feet = $feet; look = $look; eyes = $eyes; arms = 'down'; flip = $false; off = 0; x = 0; facing = ''; dig = 0 }
    $g = Build-MascotGrid $appId $f ($pulsePhase * 8)

    $bodyG   = New-Object System.Windows.Media.GeometryGroup
    $visorG  = New-Object System.Windows.Media.GeometryGroup
    $eyesG   = New-Object System.Windows.Media.GeometryGroup
    $accentG = New-Object System.Windows.Media.GeometryGroup

    for ($y = 0; $y -lt 12; $y++) {
        $x = 0
        while ($x -lt 18) {
            $c = $g[$x, $y]
            if (-not $c) { $x++; continue }
            $x0 = $x
            while ($x -lt 18 -and $g[$x, $y] -eq $c) { $x++ }
            $rg = [System.Windows.Media.RectangleGeometry]::new(
                [System.Windows.Rect]::new($x0 * $MiniPx, $y * $MiniPy, ($x - $x0) * $MiniPx, $MiniPy))
            switch ($c) {
                1 { $bodyG.Children.Add($rg) }
                2 { $visorG.Children.Add($rg) }
                3 { $eyesG.Children.Add($rg) }
                4 { $accentG.Children.Add($rg) }
            }
        }
    }
    $bodyG.Freeze(); $visorG.Freeze(); $eyesG.Freeze(); $accentG.Freeze()
    $out = @{ body = $bodyG; visor = $visorG; eyes = $eyesG; accent = $accentG }
    $script:MiniGeoCache[$key] = $out
    return $out
}

function New-MiniMascotCanvas([string]$appId) {
    $pal  = $(if ($MascotPalettes.ContainsKey($appId)) { $MascotPalettes[$appId] } else { $MascotPalettes['claude'] })
    $skin = Get-ActiveSkin $appId

    $c = New-Object System.Windows.Controls.Canvas
    $c.Width  = [math]::Ceiling(18 * $MiniPx)
    $c.Height = [math]::Ceiling(11 * $MiniPy)
    $c.IsHitTestVisible = $false

    $pBody   = New-Object System.Windows.Shapes.Path; $pBody.Fill   = New-WpfBrush $(if ($skin.body)   { $skin.body }   else { $pal.body })
    $pVisor  = New-Object System.Windows.Shapes.Path; $pVisor.Fill  = New-WpfBrush $(if ($skin.visor)  { $skin.visor }  else { $pal.visor })
    $pEyes   = New-Object System.Windows.Shapes.Path; $pEyes.Fill   = New-WpfBrush $(if ($skin.eyes)   { $skin.eyes }   else { $pal.eyes })
    $pAccent = New-Object System.Windows.Shapes.Path; $pAccent.Fill = New-WpfBrush $(if ($skin.accent) { $skin.accent } else { $pal.accent })

    $geo = Get-MiniMascotGeo $appId 'both' 'open' 0 0
    $pBody.Data = $geo.body; $pVisor.Data = $geo.visor; $pEyes.Data = $geo.eyes; $pAccent.Data = $geo.accent

    [void]$c.Children.Add($pBody)
    [void]$c.Children.Add($pVisor)
    [void]$c.Children.Add($pEyes)
    [void]$c.Children.Add($pAccent)

    return @{ canvas = $c; body = $pBody; visor = $pVisor; eyes = $pEyes; accent = $pAccent }
}

# Builds a circular arc Geometry centered at ($cx, $cy) starting from 12 o'clock (-90 deg)
function New-RingArcGeo([double]$cx, [double]$cy, [double]$radius, [double]$pct) {
    $clamped = [math]::Max(0.0, [math]::Min(99.9, $pct))
    if ($clamped -le 0.4) { return $null }
    $angleRad = ($clamped / 100.0) * 2.0 * [math]::PI - ([math]::PI / 2.0)
    $startPt  = New-Object System.Windows.Point $cx, ($cy - $radius)
    $endPt    = New-Object System.Windows.Point ($cx + $radius * [math]::Cos($angleRad)), ($cy + $radius * [math]::Sin($angleRad))
    $isLarge  = ($clamped -gt 50.0)

    $fig = New-Object System.Windows.Media.PathFigure
    $fig.StartPoint = $startPt
    $fig.IsClosed   = $false
    $arc = New-Object System.Windows.Media.ArcSegment
    $arc.Point          = $endPt
    $arc.Size           = New-Object System.Windows.Size $radius, $radius
    $arc.SweepDirection = [System.Windows.Media.SweepDirection]::Clockwise
    $arc.IsLargeArc     = $isLarge
    [void]$fig.Segments.Add($arc)

    $pg = New-Object System.Windows.Media.PathGeometry
    [void]$pg.Figures.Add($fig)
    $pg.Freeze()
    return $pg
}

function New-DualRingElement([double]$pct1, [object]$pct2, [string]$col1, [string]$col2, [string]$coreHex) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Width = 24; $g.Height = 24; $g.Margin = '0,0,5,0'
    $g.VerticalAlignment = 'Center'

    # Outer track & progress arc (r = 9.8)
    $tr1 = New-Object System.Windows.Shapes.Ellipse
    $tr1.Width = 21.6; $tr1.Height = 21.6
    $tr1.Stroke = New-WpfBrush '#24FFFFFF'; $tr1.StrokeThickness = 2.1
    [void]$g.Children.Add($tr1)

    $arcGeo1 = New-RingArcGeo 12.0 12.0 9.75 $pct1
    if ($arcGeo1) {
        $p1 = New-Object System.Windows.Shapes.Path
        $p1.Data = $arcGeo1; $p1.Stroke = New-WpfBrush $col1; $p1.StrokeThickness = 2.1
        $p1.StrokeStartLineCap = 'Round'; $p1.StrokeEndLineCap = 'Round'
        [void]$g.Children.Add($p1)
    }

    # Inner track & progress arc (r = 6.5) when secondary limit exists (or subtle echo ring)
    $innerPct = $(if ($null -ne $pct2) { [double]$pct2 } else { $pct1 * 0.5 })
    $tr2 = New-Object System.Windows.Shapes.Ellipse
    $tr2.Width = 14.8; $tr2.Height = 14.8
    $tr2.Stroke = New-WpfBrush '#1AFFFFFF'; $tr2.StrokeThickness = 1.7
    [void]$g.Children.Add($tr2)

    $arcGeo2 = New-RingArcGeo 12.0 12.0 6.55 $innerPct
    if ($arcGeo2 -and $null -ne $pct2) {
        $p2 = New-Object System.Windows.Shapes.Path
        $p2.Data = $arcGeo2; $p2.Stroke = New-WpfBrush $col2; $p2.StrokeThickness = 1.7
        $p2.StrokeStartLineCap = 'Round'; $p2.StrokeEndLineCap = 'Round'
        [void]$g.Children.Add($p2)
    }

    # Center brand core dot
    $core = New-Object System.Windows.Shapes.Ellipse
    $core.Width = 5.2; $core.Height = 5.2; $core.Fill = New-WpfBrush $coreHex
    [void]$g.Children.Add($core)

    return $g
}

function Attach-PillChipClick($chipBorder, [string]$appId) {
    $chipBorder.Tag = $appId
    $chipBorder.Cursor = [System.Windows.Input.Cursors]::Hand
    $chipBorder.add_MouseLeftButtonUp({
        param($sender, $e)
        $aid = [string]$sender.Tag
        $script:PinnedIdleApp = $null
        if ($script:FocusedApp -eq $aid -and $script:FlyoutOpen) {
            Toggle-FlyoutWindow
        } else {
            $script:FocusedApp = $aid
            if (-not $script:FlyoutOpen) { Toggle-FlyoutWindow }
            Sync-WidgetUI
        }
    })
}

function Get-TerrariumGradient([string]$appId, [bool]$isFocused) {
    $lg = New-Object System.Windows.Media.LinearGradientBrush
    $lg.StartPoint = '0,0'; $lg.EndPoint = '0,1'
    $topHex = $(if ($isFocused) { '#26FFFFFF' } else { '#08FFFFFF' })
    $botHex = switch ($appId) {
        'claude'      { '#44304A8C' }
        'codex'       { '#40065F46' }
        'antigravity' { '#484C1D95' }
        'openchamber' { '#4478350F' }
        default       { '#38304A8C' }
    }
    $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop (ConvertTo-WpfColor $topHex), 0.0))
    $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop (ConvertTo-WpfColor $botHex), 1.0))
    $lg.Freeze()
    return $lg
}

function Get-CapsuleGlowBrush([string]$brandHex, [bool]$isFocused) {
    $c = ConvertTo-WpfColor $brandHex
    $lg = New-Object System.Windows.Media.LinearGradientBrush
    $lg.StartPoint = '0,0'; $lg.EndPoint = '0,1'
    $topA = $(if ($isFocused) { 235 } else { 210 })
    $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.Color]::FromArgb($topA, 28, 28, 34)), 0.0))
    $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.Color]::FromArgb(225, [byte](18 + $c.R * 0.16), [byte](18 + $c.G * 0.16), [byte](22 + $c.B * 0.16))), 1.0))
    $lg.Freeze()
    return $lg
}

function Build-TaskbarPill($activeList) {
    $PillUI.PillItems.Children.Clear()
    $script:PillAnim.liveEls = @()
    $style = ([string]$script:Cfg.pillStyle).ToLower()
    if ($style -notin @('terrarium', 'mascot-bars', 'rings', 'capsules')) { $style = 'terrarium' }

    # 0 Active Apps: Idle Dot or Hide
    if ($activeList.Count -eq 0) {
        if ($script:Cfg.idleBehavior -eq 'hide') {
            if ($pillWin.IsVisible) { $pillWin.Hide() }
            return
        }
        if (-not $pillWin.IsVisible -and $script:Cfg.showPill) { $pillWin.Show() }

        $PillUI.PillRoot.Background      = New-WpfBrush '#A8141418'
        $PillUI.PillRoot.BorderBrush     = New-WpfBrush '#26FFFFFF'
        $PillUI.PillRoot.BorderThickness = '1'
        $PillUI.PillRoot.CornerRadius    = '13'
        $PillUI.PillRoot.Padding         = '8,4,8,4'

        $chip = New-Object System.Windows.Controls.Border
        $chip.Background = [System.Windows.Media.Brushes]::Transparent
        $chip.Cursor     = [System.Windows.Input.Cursors]::Hand
        $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'
        $dot = New-Object System.Windows.Shapes.Ellipse
        $dot.Width = 6; $dot.Height = 6; $dot.Fill = New-WpfBrush '#FF71717A'
        $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,0,5,0'
        $lbl = New-Object System.Windows.Controls.TextBlock
        $lbl.Text = L 'AI Idle'; $lbl.FontFamily = 'Segoe UI'; $lbl.FontSize = 10.5; $lbl.FontWeight = 'SemiBold'
        $lbl.Foreground = New-WpfBrush '#FF9CA3AF'; $lbl.VerticalAlignment = 'Center'
        [void]$row.Children.Add($dot); [void]$row.Children.Add($lbl)
        $chip.Child = $row
        $chip.add_MouseLeftButtonUp({ Toggle-FlyoutWindow })
        [void]$PillUI.PillItems.Children.Add($chip)
        Update-PillPosition
        return
    }

    if (-not $pillWin.IsVisible -and $script:Cfg.showPill) { $pillWin.Show() }

    # Style outer PillRoot container per style
    switch ($style) {
        'terrarium' {
            $PillUI.PillRoot.Background      = New-WpfBrush '#B8101016'
            $PillUI.PillRoot.BorderBrush     = New-WpfBrush '#30FFFFFF'
            $PillUI.PillRoot.BorderThickness = '1'
            $PillUI.PillRoot.CornerRadius    = '9'
            $PillUI.PillRoot.Padding         = '3,2,3,2'
        }
        'mascot-bars' {
            $PillUI.PillRoot.Background      = New-WpfBrush '#8C14141A'
            $PillUI.PillRoot.BorderBrush     = New-WpfBrush '#2EFFFFFF'
            $PillUI.PillRoot.BorderThickness = '1'
            $PillUI.PillRoot.CornerRadius    = '15'
            $PillUI.PillRoot.Padding         = '9,3,9,3'
        }
        'rings' {
            $PillUI.PillRoot.Background      = New-WpfBrush '#9C121218'
            $PillUI.PillRoot.BorderBrush     = New-WpfBrush '#2EFFFFFF'
            $PillUI.PillRoot.BorderThickness = '1'
            $PillUI.PillRoot.CornerRadius    = '15'
            $PillUI.PillRoot.Padding         = '8,3,8,3'
        }
        'capsules' {
            # Seamless: no outer box! Each app is its own floating frosted capsule.
            $PillUI.PillRoot.Background      = New-WpfBrush '#00000000'
            $PillUI.PillRoot.BorderBrush     = New-WpfBrush '#00000000'
            $PillUI.PillRoot.BorderThickness = '0'
            $PillUI.PillRoot.CornerRadius    = '0'
            $PillUI.PillRoot.Padding         = '0'
        }
    }


    for ($i = 0; $i -lt $activeList.Count; $i++) {
        $s = $activeList[$i]
        $isFocused = ($s.id -eq $script:FocusedApp) -and $script:FlyoutOpen
        # The pill leads with the 5-hour usage (pct5h), whatever the card's headline is; the weekly
        # one (pctWeek) is added only if pillShowWeekly is on. Apps without a 5h limit
        # (OpenChamber's budget) show their headline number.
        $p5   = $(if ($null -ne $s.pct5h) { [int]$s.pct5h } else { $s.pct })
        $lvl1 = Get-LevelHex $p5
        $col1 = $(if ($lvl1) { $lvl1 } else { $s.mainColor })
        $col2 = Get-SecondaryLevelHex $s.pctWeek '#FF60A5FA'
        $hasSec = [bool]$script:Cfg.pillShowWeekly -and $null -ne $s.pctWeek -and $null -ne $s.pct5h
        $primText = $(if ($null -ne $s.pct5h) { "$p5%" } else { "$($s.displayNum)$(if ($s.displayUnit -eq '%') { '%' } else { '' })" })
        $tip = "$($s.title) · $($s.modelBadge) · $primText" + $(if ($hasSec) { ' · ' + (Lf 'week {0}%' $s.pctWeek) } else { '' })

        # Ensure walker state exists per app
        if (-not $script:PillAnim.walkers.ContainsKey($s.id)) {
            $script:PillAnim.walkers[$s.id] = @{ x = 8.0 + ($i * 9 % 20); dir = $(if ($i % 2 -eq 0) { 1 } else { -1 }); blinkAt = 20 + $i * 11 }
        }

        if ($style -eq 'terrarium') {
            # ---- STYLE #5: BOUNDED PER-APP MINI TERRARIUM ----
            # Strict per-app lane with ClipToBounds="True": Clawd NEVER enters AG's lane!
            if ($i -gt 0) {
                $wall = New-Object System.Windows.Controls.Border
                $wall.Width = 1; $wall.Height = 22; $wall.Background = New-WpfBrush '#28FFFFFF'
                $wall.Margin = '2,0,2,0'; $wall.VerticalAlignment = 'Center'
                [void]$PillUI.PillItems.Children.Add($wall)
            }

            $laneW = $(if ($hasSec) { 102.0 } else { 88.0 })
            $laneH = 27.0
            $roamMax = 28.0   # mascot roams strictly inside [3 .. 28] on the left side of its own lane!

            $chip = New-Object System.Windows.Controls.Border
            $chip.Width        = $laneW
            $chip.Height       = $laneH
            $chip.CornerRadius = 6
            $chip.Background   = Get-TerrariumGradient $s.id $isFocused
            $chip.BorderBrush  = New-WpfBrush $(if ($isFocused) { '#48FFFFFF' } else { '#14FFFFFF' })
            $chip.BorderThickness = '1'
            $chip.ClipToBounds = $true
            $chip.ToolTip      = $tip
            Attach-PillChipClick $chip $s.id

            $stage = New-Object System.Windows.Controls.Canvas
            $stage.Width = $laneW; $stage.Height = $laneH; $stage.ClipToBounds = $true

            # 3 tiny ambient sky stars inside this app's terrarium
            for ($st = 0; $st -lt 3; $st++) {
                $star = New-Object System.Windows.Shapes.Rectangle
                $star.Width = 1.3; $star.Height = 1.3
                $star.Fill = New-WpfBrush '#55F8FAFC'
                [System.Windows.Controls.Canvas]::SetLeft($star, (6 + $st * 17))
                [System.Windows.Controls.Canvas]::SetTop($star, (3 + ($st * 5) % 9))
                [void]$stage.Children.Add($star)
            }

            # Mini Mascot inside its bounded home
            $mini = New-MiniMascotCanvas $s.id
            $wState = $script:PillAnim.walkers[$s.id]
            if ($wState.x -gt $roamMax) { $wState.x = $roamMax }
            [System.Windows.Controls.Canvas]::SetLeft($mini.canvas, [math]::Round($wState.x, 1))   # same rounding as Step-TaskbarPill, so a rebuild never nudges it
            [System.Windows.Controls.Canvas]::SetTop($mini.canvas, 11.0)
            [void]$stage.Children.Add($mini.canvas)

            # Right-side crisp readout inside the lane (never overlapped by mascot)
            $txtStack = New-Object System.Windows.Controls.StackPanel
            $txtStack.Orientation = 'Horizontal'
            $t1 = New-Object System.Windows.Controls.TextBlock
            $t1.Text = $primText; $t1.FontFamily = 'Segoe UI'; $t1.FontSize = 11; $t1.FontWeight = 'SemiBold'
            $t1.Foreground = New-WpfBrush $col1
            [void]$txtStack.Children.Add($t1)
            if ($hasSec) {
                $t2 = New-Object System.Windows.Controls.TextBlock
                $t2.Text = "·$($s.pctWeek)%"; $t2.FontFamily = 'Segoe UI'; $t2.FontSize = 9.5; $t2.FontWeight = 'SemiBold'
                $t2.Foreground = New-WpfBrush $col2; $t2.VerticalAlignment = 'Bottom'; $t2.Margin = '1,0,0,0.5'
                [void]$txtStack.Children.Add($t2)
            }
            [System.Windows.Controls.Canvas]::SetRight($txtStack, 6.0)
            [System.Windows.Controls.Canvas]::SetTop($txtStack, 5.0)
            [void]$stage.Children.Add($txtStack)

            # Bottom 2px progress strip (split into 5h | 7d if secondary limit exists!)
            $barTotalW = $laneW - 8.0
            if ($hasSec) {
                $halfW = ($barTotalW - 2.0) / 2.0
                $b1Bg = New-Object System.Windows.Shapes.Rectangle; $b1Bg.Width = $halfW; $b1Bg.Height = 2; $b1Bg.Fill = New-WpfBrush '#24FFFFFF'
                [System.Windows.Controls.Canvas]::SetLeft($b1Bg, 3.0); [System.Windows.Controls.Canvas]::SetBottom($b1Bg, 2.0)
                $b1Fg = New-Object System.Windows.Shapes.Rectangle; $b1Fg.Width = [math]::Max(0.0, [math]::Min($halfW, $halfW * ($p5 / 100.0))); $b1Fg.Height = 2; $b1Fg.Fill = New-WpfBrush $col1
                [System.Windows.Controls.Canvas]::SetLeft($b1Fg, 3.0); [System.Windows.Controls.Canvas]::SetBottom($b1Fg, 2.0)

                $b2Bg = New-Object System.Windows.Shapes.Rectangle; $b2Bg.Width = $halfW; $b2Bg.Height = 2; $b2Bg.Fill = New-WpfBrush '#24FFFFFF'
                [System.Windows.Controls.Canvas]::SetLeft($b2Bg, 5.0 + $halfW); [System.Windows.Controls.Canvas]::SetBottom($b2Bg, 2.0)
                $b2Fg = New-Object System.Windows.Shapes.Rectangle; $b2Fg.Width = [math]::Max(0.0, [math]::Min($halfW, $halfW * ([double]$s.pctWeek / 100.0))); $b2Fg.Height = 2; $b2Fg.Fill = New-WpfBrush $col2
                [System.Windows.Controls.Canvas]::SetLeft($b2Fg, 5.0 + $halfW); [System.Windows.Controls.Canvas]::SetBottom($b2Fg, 2.0)

                [void]$stage.Children.Add($b1Bg); [void]$stage.Children.Add($b1Fg)
                [void]$stage.Children.Add($b2Bg); [void]$stage.Children.Add($b2Fg)
            } else {
                $bBg = New-Object System.Windows.Shapes.Rectangle; $bBg.Width = $barTotalW; $bBg.Height = 2; $bBg.Fill = New-WpfBrush '#24FFFFFF'
                [System.Windows.Controls.Canvas]::SetLeft($bBg, 3.0); [System.Windows.Controls.Canvas]::SetBottom($bBg, 2.0)
                $bFg = New-Object System.Windows.Shapes.Rectangle; $bFg.Width = [math]::Max(0.0, [math]::Min($barTotalW, $barTotalW * ($p5 / 100.0))); $bFg.Height = 2; $bFg.Fill = New-WpfBrush $col1
                [System.Windows.Controls.Canvas]::SetLeft($bFg, 3.0); [System.Windows.Controls.Canvas]::SetBottom($bFg, 2.0)
                [void]$stage.Children.Add($bBg); [void]$stage.Children.Add($bFg)
            }

            $chip.Child = $stage
            [void]$PillUI.PillItems.Children.Add($chip)
            $script:PillAnim.liveEls += @{ mode = 'terrarium'; id = $s.id; mini = $mini; roamMin = 3.0; roamMax = $roamMax; baseTop = 11.0; busy = ($s.busy -gt 0); active = $s.active }

        } elseif ($style -eq 'mascot-bars') {
            # ---- STYLE #1: MINI MASCOTS + STACKED DUAL BARS ----
            if ($i -gt 0) {
                $sep = New-Object System.Windows.Controls.Border
                $sep.Width = 1; $sep.Height = 14; $sep.Background = New-WpfBrush '#24FFFFFF'; $sep.Margin = '6,0,6,0'
                [void]$PillUI.PillItems.Children.Add($sep)
            }

            $chip = New-Object System.Windows.Controls.Border
            $chip.CornerRadius = 10; $chip.Padding = '4,2,5,2'; $chip.ToolTip = $tip
            $chip.Background = New-WpfBrush $(if ($isFocused) { '#22FFFFFF' } else { '#00000000' })
            Attach-PillChipClick $chip $s.id

            $row = New-Object System.Windows.Controls.StackPanel
            $row.Orientation = 'Horizontal'; $row.VerticalAlignment = 'Center'

            $mini = New-MiniMascotCanvas $s.id
            $miniWrap = New-Object System.Windows.Controls.Border
            $miniWrap.Width = 20; $miniWrap.Height = 14; $miniWrap.Margin = '0,0,5,0'; $miniWrap.VerticalAlignment = 'Center'
            $miniWrap.Child = $mini.canvas
            [void]$row.Children.Add($miniWrap)

            # Stacked Dual Bars (5h top, 7d bottom — each color-graded independently!)
            $barsStack = New-Object System.Windows.Controls.StackPanel
            $barsStack.Width = 24; $barsStack.VerticalAlignment = 'Center'; $barsStack.Margin = '0,0,5,0'

            $b1Bg = New-Object System.Windows.Controls.Border; $b1Bg.Height = 3; $b1Bg.CornerRadius = 1.5; $b1Bg.Background = New-WpfBrush '#26FFFFFF'
            $b1Fg = New-Object System.Windows.Controls.Border; $b1Fg.HorizontalAlignment = 'Left'; $b1Fg.CornerRadius = 1.5
            $b1Fg.Width = [math]::Max(0.0, [math]::Min(24.0, 24.0 * ($p5 / 100.0))); $b1Fg.Background = New-WpfBrush $col1
            $b1Bg.Child = $b1Fg
            [void]$barsStack.Children.Add($b1Bg)

            if ($hasSec) {
                $b2Bg = New-Object System.Windows.Controls.Border; $b2Bg.Height = 2.5; $b2Bg.CornerRadius = 1.2; $b2Bg.Margin = '0,2.5,0,0'; $b2Bg.Background = New-WpfBrush '#20FFFFFF'
                $b2Fg = New-Object System.Windows.Controls.Border; $b2Fg.HorizontalAlignment = 'Left'; $b2Fg.CornerRadius = 1.2
                $b2Fg.Width = [math]::Max(0.0, [math]::Min(24.0, 24.0 * ([double]$s.pctWeek / 100.0))); $b2Fg.Background = New-WpfBrush $col2
                $b2Bg.Child = $b2Fg
                [void]$barsStack.Children.Add($b2Bg)
            }
            [void]$row.Children.Add($barsStack)

            $val = New-Object System.Windows.Controls.TextBlock
            $val.Text = $primText; $val.FontFamily = 'Segoe UI'; $val.FontSize = 11; $val.FontWeight = 'SemiBold'
            $val.Foreground = New-WpfBrush '#FFF4F4F5'; $val.VerticalAlignment = 'Center'
            [void]$row.Children.Add($val)

            if ($hasSec) {
                $val2 = New-Object System.Windows.Controls.TextBlock
                $val2.Text = "·$($s.pctWeek)%"; $val2.FontFamily = 'Segoe UI'; $val2.FontSize = 9.5; $val2.FontWeight = 'SemiBold'
                $val2.Foreground = New-WpfBrush $col2; $val2.VerticalAlignment = 'Center'; $val2.Margin = '1,1,0,0'
                [void]$row.Children.Add($val2)
            }

            $chip.Child = $row
            [void]$PillUI.PillItems.Children.Add($chip)
            $script:PillAnim.liveEls += @{ mode = 'inplace'; id = $s.id; mini = $mini; busy = ($s.busy -gt 0) }

        } elseif ($style -eq 'rings') {
            # ---- STYLE #3: CONCENTRIC ORBITAL DUAL RINGS ----
            if ($i -gt 0) {
                $sep = New-Object System.Windows.Controls.Border
                $sep.Width = 1; $sep.Height = 14; $sep.Background = New-WpfBrush '#20FFFFFF'; $sep.Margin = '5,0,5,0'
                [void]$PillUI.PillItems.Children.Add($sep)
            }

            $chip = New-Object System.Windows.Controls.Border
            $chip.CornerRadius = 11; $chip.Padding = '4,1,6,1'; $chip.ToolTip = $tip
            $chip.Background = New-WpfBrush $(if ($isFocused) { '#22FFFFFF' } else { '#00000000' })
            Attach-PillChipClick $chip $s.id

            $row = New-Object System.Windows.Controls.StackPanel
            $row.Orientation = 'Horizontal'; $row.VerticalAlignment = 'Center'

            $ringEl = New-DualRingElement $p5 $(if ($hasSec) { $s.pctWeek } else { $null }) $col1 $col2 $s.pillColor
            [void]$row.Children.Add($ringEl)

            $val = New-Object System.Windows.Controls.TextBlock
            $val.Text = $primText; $val.FontFamily = 'Segoe UI'; $val.FontSize = 11; $val.FontWeight = 'SemiBold'
            $val.Foreground = New-WpfBrush '#FFFFFFFF'; $val.VerticalAlignment = 'Center'
            [void]$row.Children.Add($val)

            if ($hasSec) {
                $val2 = New-Object System.Windows.Controls.TextBlock
                $val2.Text = "·$($s.pctWeek)%"; $val2.FontFamily = 'Segoe UI'; $val2.FontSize = 9.5; $val2.FontWeight = 'SemiBold'
                $val2.Foreground = New-WpfBrush $col2; $val2.VerticalAlignment = 'Center'; $val2.Margin = '1,1,0,0'
                [void]$row.Children.Add($val2)
            }

            $chip.Child = $row
            [void]$PillUI.PillItems.Children.Add($chip)

        } else {
            # ---- STYLE #4: SEPARATE FROSTED GLOW CAPSULES ----
            $chip = New-Object System.Windows.Controls.Border
            $chip.Height          = 28
            $chip.CornerRadius    = 14
            $chip.Padding         = '9,0,9,0'
            $chip.Margin          = $(if ($i -lt $activeList.Count - 1) { '0,0,5,0' } else { '0' })
            $chip.Background      = Get-CapsuleGlowBrush $s.pillColor $isFocused
            $chip.BorderBrush     = New-WpfBrush $(if ($isFocused) { '#50FFFFFF' } else { '#28FFFFFF' })
            $chip.BorderThickness = '1'
            $chip.ToolTip         = $tip
            Attach-PillChipClick $chip $s.id

            $row = New-Object System.Windows.Controls.StackPanel
            $row.Orientation = 'Horizontal'; $row.VerticalAlignment = 'Center'

            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 6; $dot.Height = 6; $dot.Fill = New-WpfBrush $s.pillColor
            $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,0,5,0'
            [void]$row.Children.Add($dot)

            $code = New-Object System.Windows.Controls.TextBlock
            $code.Text = $s.short; $code.FontFamily = 'Segoe UI'; $code.FontSize = 10.5; $code.FontWeight = 'Bold'
            $code.Foreground = New-WpfBrush '#BFFFFFFF'; $code.VerticalAlignment = 'Center'; $code.Margin = '0,0,4,0'
            [void]$row.Children.Add($code)

            $v1 = New-Object System.Windows.Controls.TextBlock
            $v1.Text = $primText; $v1.FontFamily = 'Segoe UI'; $v1.FontSize = 11; $v1.FontWeight = 'SemiBold'
            $v1.Foreground = New-WpfBrush '#FFFFFFFF'; $v1.VerticalAlignment = 'Center'
            [void]$row.Children.Add($v1)

            if ($hasSec) {
                $v2 = New-Object System.Windows.Controls.TextBlock
                $v2.Text = "/$($s.pctWeek)%"; $v2.FontFamily = 'Segoe UI'; $v2.FontSize = 9.5; $v2.FontWeight = 'SemiBold'
                $v2.Foreground = New-WpfBrush $col2; $v2.VerticalAlignment = 'Center'; $v2.Margin = '2,0,0,0'
                [void]$row.Children.Add($v2)
            }

            $chip.Child = $row
            [void]$PillUI.PillItems.Children.Add($chip)
            $script:PillAnim.liveEls += @{ mode = 'dot'; id = $s.id; dot = $dot; busy = ($s.busy -gt 0) }
        }
    }
    Update-PillPosition
}

# Lightweight zero-allocation per-tick animation for taskbar pill mascots & busy dots
function Step-TaskbarPill {
    if (-not $pillWin.IsVisible -or $script:PillAnim.liveEls.Count -eq 0) { return }
    $script:PillAnim.tick++
    $t = $script:PillAnim.tick
    $rest = [bool]$script:Cfg.mascotsRestWhenIdle

    foreach ($el in $script:PillAnim.liveEls) {
        $id = $el.id
        # Each pet moves only while its own app is busy (or waiting for you); others stay still
        $sn = $script:Snapshots[$id]
        $el.busy = [bool]($sn -and ($sn.busy -gt 0 -or $sn.waiting -gt 0))
        $still = $rest -and -not $el.busy
        if ($el.mode -eq 'dot') {
            $el.dot.Opacity = $(if ($el.busy) { 0.45 + 0.55 * [math]::Abs([math]::Sin($t / 3.0)) } else { 0.9 })
            continue
        }

        $w = $script:PillAnim.walkers[$id]
        $pulse = $(if ($t % 10 -lt 5) { 0 } else { 1 })
        $blink = ($t -ge $w.blinkAt)
        if ($blink -and $t -ge ($w.blinkAt + 1)) { $w.blinkAt = $t + 26 + ($t % 29) }

        if ($el.mode -eq 'terrarium') {
            # Walk strictly inside [roamMin .. roamMax] of this app's bounded lane (unless all idle)
            if (-not $still) {
                $spd = $(if ($el.busy) { 0.85 } else { 0.35 })
                $w.x += $spd * $w.dir
                if ($w.x -ge $el.roamMax) { $w.x = $el.roamMax; $w.dir = -1 }
                if ($w.x -le $el.roamMin) { $w.x = $el.roamMin; $w.dir = 1 }
            }

            $stepDiv = $(if ($el.busy) { 2 } else { 4 })
            $feet = $(if ($still) { 'both' } elseif ([math]::Floor($t / $stepDiv) % 2 -eq 0) { 'left' } else { 'right' })
            $eyes = $(if ($blink) { 'blink' } elseif ($el.busy) { 'focus' } else { 'open' })
            $geo = Get-MiniMascotGeo $id $feet $eyes $(if ($still) { 0 } else { $w.dir }) $(if ($still) { 0 } else { $pulse })
            $el.mini.body.Data   = $geo.body
            $el.mini.visor.Data  = $geo.visor
            $el.mini.eyes.Data   = $geo.eyes
            $el.mini.accent.Data = $geo.accent

            $bob = $(if ($still) { 0.0 } elseif ($id -eq 'antigravity') { -1.2 * [math]::Sin($t / 4.5) } elseif ($el.busy -and $feet -eq 'left') { -0.8 } else { 0.0 })
            [System.Windows.Controls.Canvas]::SetLeft($el.mini.canvas, [math]::Round($w.x, 1))
            [System.Windows.Controls.Canvas]::SetTop($el.mini.canvas, $el.baseTop + $bob)
        } elseif ($el.mode -eq 'inplace') {
            $feet = $(if ($el.busy) { $(if ([math]::Floor($t / 2) % 2 -eq 0) { 'left' } else { 'right' }) } else { 'both' })
            $eyes = $(if ($blink) { 'blink' } else { 'open' })
            $geo = Get-MiniMascotGeo $id $feet $eyes 0 $(if ($still) { 0 } else { $pulse })
            $el.mini.body.Data   = $geo.body
            $el.mini.visor.Data  = $geo.visor
            $el.mini.eyes.Data   = $geo.eyes
            $el.mini.accent.Data = $geo.accent
        }
    }
}
