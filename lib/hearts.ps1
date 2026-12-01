# ----------------------------------------------------------------- hearts ----
# Tamagotchi-style 3 pixel hearts (6 halves) showing remaining limit health.

$HeartPx   = 1.45
$HeartRows = @('.##.##.', '#######', '#######', '.#####.', '..###..', '...#...')
$HeartOn   = '#FFF87171'
$HeartOff  = '#FF3F3F46'

function New-HeartGeo([int]$maxCol) {
    $gg = New-Object System.Windows.Media.GeometryGroup
    for ($y = 0; $y -lt $HeartRows.Count; $y++) {
        for ($x = 0; $x -le $maxCol; $x++) {
            if ($HeartRows[$y][$x] -ne '#') { continue }
            $gg.Children.Add([System.Windows.Media.RectangleGeometry]::new(
                [System.Windows.Rect]::new($x * $HeartPx, $y * $HeartPx, $HeartPx, $HeartPx)))
        }
    }
    $gg.Freeze()
    return $gg
}

$HeartFull = New-HeartGeo 6
$HeartHalf = New-HeartGeo 3

$script:HeartUi = @()
for ($i = 0; $i -lt 3; $i++) {
    $cell = New-Object System.Windows.Controls.Grid
    if ($i -lt 2) { $cell.Margin = '0,0,2.5,0' }
    $cell.RenderTransformOrigin = '0.5,0.5'
    $cell.RenderTransform = New-Object System.Windows.Media.ScaleTransform 1, 1
    $back  = New-Object System.Windows.Shapes.Path
    $back.Data = $HeartFull
    $back.Fill = New-WpfBrush $HeartOff
    $front = New-Object System.Windows.Shapes.Path
    $front.Fill = New-WpfBrush $HeartOn
    [void]$cell.Children.Add($back)
    [void]$cell.Children.Add($front)
    [void]$UI.Hearts.Children.Add($cell)
    $script:HeartUi += @{ cell = $cell; front = $front }
}
$UI.MascotLove.Data = $HeartFull

$HealthTiers = @{
    6 = @{ speed = 1.25; hop = 280 }
    5 = @{ speed = 1.0 }
    4 = @{ speed = 0.9;  yawn = 340 }
    3 = @{ speed = 0.78; yawn = 220; eyes = 'focus' }
    2 = @{ speed = 0.58; yawn = 160; eyes = 'focus'; sweat = $true }
    1 = @{ speed = 0.38; eyes = 'blink'; sweat = $true; stagger = $true; stumble = 220 }
    0 = @{ speed = 0.0 }
}

function Get-HeartHalves([object]$pct, [string]$forceMood) {
    if ($forceMood -eq 'dead') { return 0 }
    if ($null -eq $pct) { return 6 }
    $h = [int][math]::Ceiling([math]::Max(0.0, 100.0 - [double]$pct) * 6.0 / 100.0)
    return [int][math]::Min(6, [math]::Max(0, $h))
}

function Step-Hearts([object]$pct, [string]$forceMood, [int]$tick) {
    $halves = Get-HeartHalves $pct $forceMood
    for ($i = 0; $i -lt 3; $i++) {
        $h = $halves - 2 * $i
        $script:HeartUi[$i].front.Data = $(if ($h -ge 2) { $HeartFull } elseif ($h -eq 1) { $HeartHalf } else { $null })
    }
    $beat = 1.0
    if ($halves -gt 0 -and $halves -le 2) {
        $p = $tick % 12
        if ($p -eq 0) { $beat = 1.28 } elseif ($p -eq 1) { $beat = 1.14 }
    }
    foreach ($hu in $script:HeartUi) {
        $hu.cell.RenderTransform.ScaleX = $beat
        $hu.cell.RenderTransform.ScaleY = $beat
    }
    $UI.Hearts.ToolTip = "Remaining limit health: $([math]::Max(0, [math]::Round(100 - [double]$pct)))% ($halves/6)"
    return $halves
}
