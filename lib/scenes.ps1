# ----------------------------------------------------------------- scenes ----
# Animated sky backdrops behind the big metric & mascot for each app or custom scene.
# Scenes:
#   starry    (Claude default: twinkling stars + pixel half-moon)
#   matrix    (Codex default: falling phosphor code bits)
#   nebula    (Antigravity default: rising zero-G stardust + ringed planet)
#   forge     (OpenChamber default: rising golden embers)
#   ocean     (Deep-sea bubbles)
#   cyberpunk (Neon horizon pulses)

$script:SkyState = @{ activeScene = ''; tick = 0; items = @() }

function New-PixelGeoFromRows([string[]]$rows, [double]$px, [char]$ch = '#') {
    $gg = New-Object System.Windows.Media.GeometryGroup
    for ($y = 0; $y -lt $rows.Count; $y++) {
        $x = 0
        while ($x -lt $rows[$y].Length) {
            if ($rows[$y][$x] -ne $ch) { $x++; continue }
            $x0 = $x
            while ($x -lt $rows[$y].Length -and $rows[$y][$x] -eq $ch) { $x++ }
            $gg.Children.Add([System.Windows.Media.RectangleGeometry]::new(
                [System.Windows.Rect]::new($x0 * $px, $y * $px, ($x - $x0) * $px, $px)))
        }
    }
    $gg.Freeze()
    return $gg
}

function Resolve-SceneId([string]$appId) {
    $appCfg = Get-AppCfg $appId
    $sc = ([string]$appCfg.scene).ToLower()
    if ($sc -and $sc -ne 'auto') { return $sc }
    $th = ([string]$script:Cfg.theme).ToLower()
    if ($th -in @('ocean', 'cyberpunk', 'space')) {
        if ($th -eq 'space') { return 'nebula' }
        return $th
    }
    switch ($appId) {
        'claude'      { return 'starry' }
        'codex'       { return 'matrix' }
        'antigravity' { return 'nebula' }
        'openchamber' { return 'forge' }
        default       { return 'starry' }
    }
}

function Init-SkyScene([string]$sceneId) {
    $UI.SkyFx.Children.Clear()
    $script:SkyState.activeScene = $sceneId
    $script:SkyState.items = @()

    $grad = New-Object System.Windows.Media.LinearGradientBrush
    $grad.StartPoint = '0,0'; $grad.EndPoint = '0,1'
    switch ($sceneId) {
        'starry'    { $top = '#00304A8C'; $bot = '#33304A8C' }
        'matrix'    { $top = '#00064E3B'; $bot = '#3010B981' }
        'nebula'    { $top = '#00312E81'; $bot = '#3D7C3AED' }
        'forge'     { $top = '#0078350F'; $bot = '#38D97706' }
        'ocean'     { $top = '#000C4A6E'; $bot = '#3806B6D4' }
        'cyberpunk' { $top = '#001E1B4B'; $bot = '#3800E5FF' }
        default     { $top = '#00304A8C'; $bot = '#33304A8C' }
    }
    $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop (ConvertTo-WpfColor $top), 0))
    $grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop (ConvertTo-WpfColor $bot), 1))
    $UI.Sky.Background = $grad

    $rnd = New-Object System.Random 42
    if ($sceneId -eq 'starry') {
        for ($i = 0; $i -lt 18; $i++) {
            $r = New-Object System.Windows.Shapes.Rectangle
            $r.Width = 1.4; $r.Height = 1.4; $r.Fill = New-WpfBrush '#FFF8FAFC'
            [void]$UI.SkyFx.Children.Add($r)
            $script:SkyState.items += @{ el = $r; fx = $rnd.NextDouble(); fy = 0.08 + $rnd.NextDouble() * 0.62; phase = $i * 5 }
        }
        # Half-moon from preview.png
        $moonRows = @('..###..', '.#####.', '#######', '#######', '.#####.', '..###..')
        $moonDark = New-Object System.Windows.Shapes.Path
        $moonDark.Data = New-PixelGeoFromRows $moonRows 1.35
        $moonDark.Fill = New-WpfBrush '#2EE5E7EB'
        [System.Windows.Controls.Canvas]::SetLeft($moonDark, 102)
        [System.Windows.Controls.Canvas]::SetTop($moonDark, 7)
        [void]$UI.SkyFx.Children.Add($moonDark)

        $moonHalf = @('...##..', '...###.', '...####', '...####', '...###.', '...##..')
        $moonLit = New-Object System.Windows.Shapes.Path
        $moonLit.Data = New-PixelGeoFromRows $moonHalf 1.35
        $moonLit.Fill = New-WpfBrush '#FFF1F5F9'
        [System.Windows.Controls.Canvas]::SetLeft($moonLit, 102)
        [System.Windows.Controls.Canvas]::SetTop($moonLit, 7)
        [void]$UI.SkyFx.Children.Add($moonLit)
    } elseif ($sceneId -eq 'matrix') {
        for ($i = 0; $i -lt 14; $i++) {
            $r = New-Object System.Windows.Shapes.Rectangle
            $r.Width = 1.5; $r.Height = $(if ($i % 2) { 3.5 } else { 2.0 })
            $r.Fill = New-WpfBrush $(if ($i % 3 -eq 0) { '#80A7F3D0' } else { '#5534D399' })
            [void]$UI.SkyFx.Children.Add($r)
            $script:SkyState.items += @{ el = $r; fx = 0.04 + ($i / 14.5) * 0.92; speed = 0.9 + ($i % 4) * 0.35; y = ($i * 7) % 44 }
        }
    } elseif ($sceneId -eq 'nebula') {
        for ($i = 0; $i -lt 14; $i++) {
            $r = New-Object System.Windows.Shapes.Rectangle
            $r.Width = 1.6; $r.Height = 1.6
            $r.Fill = New-WpfBrush $(if ($i % 2) { '#90C4B5FD' } else { '#75F472B6' })
            [void]$UI.SkyFx.Children.Add($r)
            $script:SkyState.items += @{ el = $r; fx = 0.05 + ($i / 14.5) * 0.9; speed = 0.65 + ($i % 3) * 0.25; y = ($i * 9) % 44 }
        }
        # Ringed planet
        $pl = New-Object System.Windows.Shapes.Rectangle
        $pl.Width = 6; $pl.Height = 6; $pl.Fill = New-WpfBrush '#88818CF8'
        [System.Windows.Controls.Canvas]::SetLeft($pl, 106); [System.Windows.Controls.Canvas]::SetTop($pl, 10)
        [void]$UI.SkyFx.Children.Add($pl)
        $ring = New-Object System.Windows.Shapes.Rectangle
        $ring.Width = 13; $ring.Height = 1.6; $ring.Fill = New-WpfBrush '#AAF472B6'
        [System.Windows.Controls.Canvas]::SetLeft($ring, 102.5); [System.Windows.Controls.Canvas]::SetTop($ring, 12.2)
        [void]$UI.SkyFx.Children.Add($ring)
    } else {
        # Forge / Ocean / Cyberpunk rising particles
        $col1 = $(switch ($sceneId) { 'ocean' { '#707DD3FC' } 'cyberpunk' { '#8000E5FF' } default { '#88FBBF24' } })
        $col2 = $(switch ($sceneId) { 'ocean' { '#50E0F2FE' } 'cyberpunk' { '#70F472B6' } default { '#66FB923C' } })
        for ($i = 0; $i -lt 13; $i++) {
            $r = New-Object System.Windows.Shapes.Rectangle
            $r.Width = 1.8; $r.Height = 1.8
            $r.Fill = New-WpfBrush $(if ($i % 2) { $col1 } else { $col2 })
            [void]$UI.SkyFx.Children.Add($r)
            $script:SkyState.items += @{ el = $r; fx = 0.05 + ($i / 13.5) * 0.9; speed = 0.85 + ($i % 3) * 0.3; y = ($i * 8) % 44; phase = $i }
        }
    }
}

function Step-SkyScene([string]$appId) {
    $want = Resolve-SceneId $appId
    if ($want -ne $script:SkyState.activeScene) { Init-SkyScene $want }
    $script:SkyState.tick++
    $t = $script:SkyState.tick
    $W = $(if ($UI.Sky.ActualWidth -gt 20) { $UI.Sky.ActualWidth } else { 252.0 })
    $H = 46.0

    foreach ($it in $script:SkyState.items) {
        if ($want -eq 'starry') {
            $it.el.Opacity = 0.25 + 0.6 * [math]::Abs([math]::Sin(($t + $it.phase) / 14.0))
            [System.Windows.Controls.Canvas]::SetLeft($it.el, $it.fx * $W)
            [System.Windows.Controls.Canvas]::SetTop($it.el, $it.fy * $H)
        } elseif ($want -eq 'matrix') {
            $it.y = ($it.y + $it.speed) % $H
            [System.Windows.Controls.Canvas]::SetLeft($it.el, $it.fx * $W)
            [System.Windows.Controls.Canvas]::SetTop($it.el, $it.y)
        } else {
            $it.y -= $it.speed
            if ($it.y -lt -2) { $it.y = $H }
            $sway = $(if ($null -ne $it.phase) { 2.0 * [math]::Sin($t / 6.0 + $it.phase) } else { 0.0 })
            [System.Windows.Controls.Canvas]::SetLeft($it.el, $it.fx * $W + $sway)
            [System.Windows.Controls.Canvas]::SetTop($it.el, $it.y)
        }
    }
}
