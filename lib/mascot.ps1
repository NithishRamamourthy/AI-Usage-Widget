# ---------------------------------------------------------------- mascot ----
# Unified 18x12 WPF GeometryGroup pixel mascot engine:
#   - Claude:      Exact 1:1 port of Clawd from Enhed/clawd-usage-winwidget (glyphs, 3D turns, burrow, soul, click acts)
#   - Codex:       Dex-CRT (retro phosphor CRT terminal bot with blinking antenna & scanline standby)
#   - Antigravity: Astro (zero-G space explorer with cosmic visor & pulsing anti-gravity thruster ring)
#   - OpenChamber: Forge (brass reactor containment golem with orbiting multi-model sparks)

$ClawdCols  = 9
$ClawdRows  = 3
$MascotPx   = 2.0
$MascotPy   = 2.2
$MascotW    = 2 * $ClawdCols * $MascotPx
$MascotSink = 2 * $MascotPy
$BurrowDig  = 4
$ClawdFrameMs = 60

$ClawdQuad = @{}
foreach ($p in @(' 0', '█15', '▀3', '▄12', '▌5', '▐10', '▘1', '▝2', '▖4', '▗8', '▛7', '▜11', '▙13', '▟14')) {
    $ClawdQuad[$p[0]] = [int]$p.Substring(1)
}

$ClawdArms = @{
    down  = @{ r1L = ' ▐'; r1R = '';  r2L = '▝▜'; r2R = '█▀' }
    up    = @{ r1L = '▗▟'; r1R = '▄'; r2L = ' ▜'; r2R = '█▘' }
    right = @{ r1L = ' ▐'; r1R = '▄'; r2L = '▝▜'; r2R = '█▘' }
    left  = @{ r1L = '▗▟'; r1R = '';  r2L = ' ▜'; r2R = '█▀' }
}
$ClawdFeet = @{
    both  = ' ▝▝   ▝▝ '
    left  = ' ▝▝      '
    right = '      ▝▝ '
}
$ClawdFacing = @{
    'right-12' = @(@(' ▐█▜██▛█ ', 2, 8), @('▝▜██████▀', 2, 7), @(' ▝▝   ▝▝ ', 0, 0))
    'right-30' = @(@('  █▛██▛▌ ', 2, 7), @(' ▝█████▛ ', 2, 7), @('  ▘▘  ▘▘ ', 0, 0))
    'right-55' = @(@('  ▐█▛█▜  ', 3, 7), @('  ▐████  ', 3, 7), @('  ▝▝ ▝▝  ', 0, 0))
    'right-75' = @(@('   ██▛▌  ', 3, 6), @('   ███▌  ', 3, 6), @('   ▘  ▘  ', 0, 0))
    'edge'     = @(@('   ▐██   ', 4, 6), @('   ▐██   ', 4, 6), @('   ▝ ▝   ', 0, 0))
    'back-105' = @(@('   ███▌  ', 3, 6), @('   ███▌  ', 3, 6), @('   ▘  ▘  ', 0, 0))
    'back-125' = @(@('  ▐████  ', 3, 7), @('  ▐████  ', 3, 7), @('  ▝▝ ▝▝  ', 0, 0))
    'back-150' = @(@('  █████▌ ', 2, 7), @(' ▝█████▛ ', 2, 7), @('  ▘▘  ▘▘ ', 0, 0))
    'back'     = @(@(' ▐██████ ', 2, 8), @('▝▜██████▀', 2, 7), @(' ▝▝   ▝▝ ', 0, 0))
    'left-75'  = @(@('   ▛██▌  ', 3, 6), @('   ███▌  ', 3, 6), @('   ▘  ▘  ', 0, 0))
    'left-55'  = @(@('  ▐▜▛██  ', 3, 7), @('  ▐████  ', 3, 7), @('  ▝▝ ▝▝  ', 0, 0))
    'left-30'  = @(@('  ▛██▛█▌ ', 2, 7), @(' ▝█████▛ ', 2, 7), @('  ▘  ▘  ', 0, 0))
    'left-12'  = @(@(' ▐▛███▜█ ', 2, 8), @('▝▜██████▀', 2, 7), @(' ▝▝   ▝▝ ', 0, 0))
}

$EyeShapes = @{
    open   = '1,2 1,3'
    left   = '0,0 0,1'
    right  = '2,0 2,1'
    closed = '0,3 1,3'
    blink  = '0,3 1,3'
    wink   = '1,2 1,3;0,3 1,3'
    happy  = '0,3 1,2 2,3'
    focus  = '1,3'
    wide   = '0,1 1,1 0,2 1,2 0,3 1,3'
    x      = '0,1 2,1 1,2 0,3 2,3'
    yawn   = '0,3 1,3'
    gasp   = '0,1 2,1 1,2 0,3 2,3'
}

$MascotPalettes = @{
    claude      = @{ body = '#FFD77757'; visor = '#FF141416'; eyes = '#FF141416'; accent = '#FFFBBF24' }
    codex       = @{ body = '#FF34D399'; visor = '#FF062E22'; eyes = '#FFD1FAE5'; accent = '#FF059669' }
    antigravity = @{ body = '#FFE0E7FF'; visor = '#FF1E1B4B'; eyes = '#FFC084FC'; accent = '#FF818CF8' }
    openchamber = @{ body = '#FFF59E0B'; visor = '#FF1C1917'; eyes = '#FF22D3EE'; accent = '#FFD97706' }
}

$ClawdPoses = @{
    'default'    = 'open/down/both'
    'arms-up'    = 'open/up/both'
    'look-left'  = 'left/down/both'
    'look-right' = 'right/down/both'
}

function New-ClawdFrames([string]$pose, [int]$n = 1, [int]$off = 0, [int]$x = 0, [string]$poof = '', [string]$shadow = '') {
    $fr = @{ off = $off; x = $x; poof = $poof; shadow = $shadow; facing = '' }
    if ($pose.StartsWith('face:')) {
        $fr.facing = $pose.Substring(5)
        $fr.eyes = 'open'; $fr.arms = 'down'; $fr.feet = 'both'
    } else {
        if ($ClawdPoses.ContainsKey($pose)) { $pose = $ClawdPoses[$pose] }
        $fr.eyes, $fr.arms, $fr.feet = $pose.Split('/')
    }
    , @(for ($i = 0; $i -lt $n; $i++) { $fr })
}
function F { New-ClawdFrames @args }
function Get-ClawdTurn([string[]]$list, [string]$shadow = '') {
    $r = @(); foreach ($p in $list) { $r += F "face:$p" 1 -shadow $shadow }; , $r
}

$cr = (F default 1 -off 1 -poof dot) + (F default 1 -off 1 -poof wave)
$bo = F default
$ts = (F 'closed/down/both') + $bo
$jumpSeq = $cr + (F arms-up 3) + $bo + $cr + (F arms-up 3) + $bo
$waddle = F look-right 1 -x -9
foreach ($u in -6..-1) {
    $waddle += F "right/down/$(if ($u % 2 -eq 0) { 'left' } else { 'right' })" 2 -x $u
}

$ClawdSeqs = [ordered]@{
    jump       = $jumpSeq
    look       = (F look-right 5) + (F look-left 5) + $bo
    celebrate  = $jumpSeq + (F default 3 -off 1)
    skip       = (F default 1 -off 1 -x -9) + (F arms-up 2 -x -6) + (F default 1 -x -6) +
                 (F default 1 -off 1 -x -6) + (F arms-up 2 -x -3) + (F default 1 -x -3) +
                 (F default 1 -off 1 -x -3) + (F arms-up 2) + $cr + $bo
    spin       = (F look-left 2) + (F look-right 2) + (F look-left 2) + (F arms-up 3) + $bo
    peekaboo   = (F default 1 -off 3) + (F default 3 -off 2) + (F look-right 3 -off 2) +
                 (F look-left 3 -off 2) + (F default 2 -off 2) + (F default 1 -off 1) +
                 (F arms-up 4) + (F default 2) + $ts
    drop       = (F arms-up 1 -off -3) + (F arms-up 2 -off -2) + (F arms-up 2 -off -1) +
                 (F arms-up 1) + $cr + (F default 3) + $ts
    waddle     = $waddle + (F look-right 2) + (F default 2) + $ts
    wink       = (F 'wink/down/both' 5) + $bo
    boop       = (F 'closed/down/both' 1 -off 1 -poof dot) + (F 'closed/down/both' 2 -off 1 -poof wave) +
                 (F look-left 4) + (F default 2) + $ts
    tap        = (F 'open/down/left' 2) + (F 'open/down/right' 2) + (F 'open/down/left' 2) +
                 (F 'open/down/right' 2) + (F arms-up 3) + $bo
    sneeze     = (F 'closed/up/both' 4) + (F 'closed/down/both' 2 -off 1 -poof wave) +
                 (F 'closed/down/both' 2) + (F default 2) + $ts
    turn       = (Get-ClawdTurn 'right-12', 'right-30', 'right-55', 'right-75', 'edge') +
                 (Get-ClawdTurn 'back-105', 'back-125', 'back-150', 'back', 'back') +
                 (Get-ClawdTurn 'back-150', 'back-125', 'back-105', 'edge') +
                 (Get-ClawdTurn 'left-75', 'left-55', 'left-30', 'left-12') + $bo
    'coin-hop' = (F default 2 -off 1) + (F arms-up 1 -shadow wide) +
                 (Get-ClawdTurn 'right-55', 'edge', 'back-125', 'back' 'narrow') +
                 (Get-ClawdTurn 'back-125', 'edge', 'left-55' 'narrow') +
                 (F arms-up 1 -shadow wide) + $cr + $bo
}
Remove-Item Function:\F

$ClawdClickActs = @($ClawdSeqs.Keys | Where-Object { $ClawdSeqs[$_][0].x -eq 0 -and $_ -ne 'celebrate' })
$MascotActs = [ordered]@{
    wave     = @{ len = 24 }
    stretch  = @{ len = 22 }
    yawn     = @{ len = 22 }
    stumble  = @{ len = 20 }
    soul     = @{ len = 66 }
    burrow   = @{ len = 30 }
    unburrow = @{ len = 28 }
    stir     = @{ len = 22 }
}
foreach ($id in $ClawdSeqs.Keys) { $MascotActs[$id] = @{ len = $ClawdSeqs[$id].Count } }

$SoulUp = 26; $SoulBack = 48; $SoulTop = 20.0; $SoulPx = 1.4
$SoulArt = @('..########..', '..#.####.#..', '############', '..########..', '...######...', '....####....', '.....##.....')

function Get-SoulGeo([double]$h, [int]$t) {
    $g = New-Object System.Windows.Media.GeometryGroup
    $p = $SoulPx
    $sway = 2.5 * [math]::Sin($t / 4.0)
    $add = { param($x, $y, $w) $g.Children.Add([System.Windows.Media.RectangleGeometry]::new([System.Windows.Rect]::new($x, $y, $w, $p))) }
    $n = [math]::Floor($h / $p)
    for ($i = 0; $i -lt $n; $i++) {
        $k  = $i / [math]::Max(1, $n)
        $dx = $sway * $k + 1.2 * [math]::Sin($t / 2.0 + $i * 0.7) * [math]::Sin($k * [math]::PI)
        & $add ([math]::Round($dx / $p) * $p - $p / 2) (-($i + 1) * $p) $p
    }
    $top = -$h - $SoulArt.Count * $p
    $x0  = [math]::Round($sway / $p) * $p - 6 * $p
    for ($y = 0; $y -lt $SoulArt.Count; $y++) {
        $row = $SoulArt[$y]; $x = 0
        while ($x -lt $row.Length) {
            if ($row[$x] -ne '#') { $x++; continue }
            $a = $x
            while ($x -lt $row.Length -and $row[$x] -eq '#') { $x++ }
            & $add ($x0 + $a * $p) ($top + $y * $p) (($x - $a) * $p)
        }
    }
    $g.Freeze()
    return $g
}

function Build-MascotGrid([string]$appId, $f, [int]$tick) {
    $W = 18; $H = 12
    $g = New-Object 'int[,]' $W, $H

    if ($appId -eq 'claude') {
        $paint = {
            param([string]$glyphs, [int]$col, [int]$row, [string]$mode)
            for ($i = 0; $i -lt $glyphs.Length; $i++) {
                $c = $glyphs[$i]
                $fg = $(if ($mode -eq 'lid') { 3 } else { 1 })
                $bg = $(switch ($mode) { 'eyes' { 3 } 'lid' { 1 } default { 0 } })
                for ($sy = 0; $sy -lt 4; $sy++) {
                    for ($sx = 0; $sx -lt 2; $sx++) {
                        if ($c -eq '▂') { $on = $sy -eq 3 }
                        else {
                            $bit = $(if ($sy -lt 2) { 1 } else { 4 }) * $(if ($sx) { 2 } else { 1 })
                            $on = [bool]($ClawdQuad[$c] -band $bit)
                        }
                        $v = $(if ($on) { $fg } else { $bg })
                        $gx = 2 * ($col + $i) + $sx; $gy = 4 * $row + $sy
                        if ($v -and $gx -ge 0 -and $gx -lt $W -and $gy -ge 0 -and $gy -lt $H) { $g[$gx, $gy] = $v }
                    }
                }
            }
        }
        if ($f.facing -and $ClawdFacing.ContainsKey($f.facing)) {
            foreach ($r in 0..2) {
                $s, $from, $to = $ClawdFacing[$f.facing][$r]
                & $paint $s.Substring(0, $from) 0 $r ''
                & $paint $s.Substring($from, $to - $from) $from $r 'eyes'
                & $paint $s.Substring($to) $to $r ''
            }
        } else {
            $a = $ClawdArms[$f.arms]
            & $paint $a.r1L 0 0 ''
            & $paint '██████' 2 0 'eyes'
            & $paint $a.r1R 8 0 ''
            & $paint $a.r2L 0 1 ''
            & $paint '█████' 2 1 'eyes'
            & $paint $a.r2R 7 1 ''
            & $paint $ClawdFeet[$f.feet] 0 2 ''

            $eyes = $f.eyes; $shift = 0
            if ($eyes -eq 'open' -and $f.look -lt 0) { $eyes = 'left' }
            elseif ($eyes -eq 'open' -and $f.look -gt 0) { $eyes = 'right' }
            elseif ($eyes -notin @('open', 'left', 'right', 'wink')) { $shift = [int]$f.look }
            $sh = $EyeShapes[$eyes].Split(';')
            $ex = @(4, 12)
            for ($k = 0; $k -lt 2; $k++) {
                foreach ($pt in $sh[[math]::Min($k, $sh.Count - 1)].Split(' ')) {
                    $dx, $dy = $pt.Split(',')
                    $px = $ex[$k] + [int]$dx + $shift
                    $py = [int]$dy
                    if ($px -ge 0 -and $px -lt $W -and $py -ge 0 -and $py -lt $H) { $g[$px, $py] = 3 }
                }
            }
            if ($eyes -in @('yawn', 'gasp')) { foreach ($x in 8..10) { $g[$x, 4] = 3; $g[$x, 5] = 3 } }
        }
        return ,$g
    }

    # Helper for Codex / Antigravity / OpenChamber custom 18x12 sprites
    # 1 = body, 2 = visor/screen, 3 = eyes/glow, 4 = accent
    $rect = {
        param([int]$x0, [int]$y0, [int]$rw, [int]$rh, [int]$val)
        for ($rx = $x0; $rx -lt ($x0 + $rw); $rx++) {
            for ($ry = $y0; $ry -lt ($y0 + $rh); $ry++) {
                if ($rx -ge 0 -and $rx -lt $W -and $ry -ge 0 -and $ry -lt $H) { $g[$rx, $ry] = $val }
            }
        }
    }
    $look = [int]$f.look
    $eyes = [string]$f.eyes

    if ($appId -eq 'codex') {
        # Dex-CRT: Retro CRT Monitor Bot + Blinking Antenna
        & $rect 8 0 2 1 4
        $ledX = 8 + $(if ($tick % 14 -lt 7) { 0 } else { 1 })
        & $rect $ledX 0 1 1 3
        & $rect 4 0 10 1 1
        & $rect 3 1 12 7 1
        & $rect 4 2 10 5 2
        if ($f.arms -eq 'up')        { & $rect 1 2 2 2 1; & $rect 15 2 2 2 1 }
        elseif ($f.arms -eq 'right') { & $rect 1 5 2 2 1; & $rect 15 2 2 2 1 }
        else                         { & $rect 1 5 2 2 1; & $rect 15 5 2 2 1 }

        if ($eyes -in @('closed', 'blink')) {
            & $rect 6 4 6 1 3
        } elseif ($eyes -in @('x', 'gasp')) {
            $g[6,3]=3; $g[8,3]=3; $g[7,4]=3; $g[6,5]=3; $g[8,5]=3
            $g[10,3]=3; $g[12,3]=3; $g[11,4]=3; $g[10,5]=3; $g[12,5]=3
        } elseif ($eyes -eq 'happy') {
            $g[6,4]=3; $g[7,3]=3; $g[8,4]=3; $g[10,4]=3; $g[11,3]=3; $g[12,4]=3
        } else {
            & $rect (6 + $look) 3 2 2 3
            & $rect (11 + $look) 3 2 2 3
        }
        if ($f.feet -ne 'right') { & $rect 5 8 2 2 4 }
        if ($f.feet -ne 'left')  { & $rect 11 8 2 2 4 }
    } elseif ($appId -eq 'antigravity') {
        # Astro: Zero-G Space Explorer + Pulsing Anti-Gravity Ring
        & $rect 4 0 10 7 1
        & $rect 3 1 12 5 1
        & $rect 5 2 8 4 2
        if ($f.arms -eq 'up') { & $rect 1 2 2 3 4; & $rect 15 2 2 3 4 }
        else                  { & $rect 2 4 2 3 4; & $rect 14 4 2 3 4 }
        & $rect 5 7 8 2 1

        if ($eyes -in @('closed', 'blink')) {
            & $rect 6 4 2 1 3; & $rect 10 4 2 1 3
        } elseif ($eyes -in @('x', 'gasp')) {
            $g[6,3]=3; $g[7,4]=3; $g[6,5]=3; $g[11,3]=3; $g[10,4]=3; $g[11,5]=3
        } elseif ($eyes -eq 'happy') {
            $g[6,4]=3; $g[7,3]=3; $g[8,4]=3; $g[10,4]=3; $g[11,3]=3; $g[12,4]=3
        } else {
            & $rect (6 + $look) 3 2 2 3
            & $rect (10 + $look) 3 2 2 3
        }
        if (-not $f.flip) {
            $pulse = $(if ($tick % 8 -lt 4) { 0 } else { 1 })
            & $rect (5 + $pulse) 10 (8 - 2 * $pulse) 1 3
        } else {
            & $rect 6 9 2 1 4; & $rect 10 9 2 1 4
        }
    } else {
        # Forge (OpenChamber): Brass Containment Golem
        & $rect 4 0 2 2 4; & $rect 12 0 2 2 4
        & $rect 7 1 4 1 1
        & $rect 3 2 12 7 1
        & $rect 5 3 8 4 2
        if ($f.arms -eq 'up')        { & $rect 1 1 2 4 4; & $rect 15 1 2 4 4 }
        elseif ($f.arms -eq 'right') { & $rect 1 4 2 4 4; & $rect 15 1 2 4 4 }
        else                         { & $rect 1 4 2 4 4; & $rect 15 4 2 4 4 }

        if ($eyes -in @('closed', 'blink')) {
            & $rect 6 5 2 1 3; & $rect 10 5 2 1 3
        } elseif ($eyes -in @('x', 'gasp')) {
            $g[6,4]=3; $g[7,5]=3; $g[11,4]=3; $g[10,5]=3
        } else {
            & $rect (6 + $look) 4 2 2 3
            & $rect (10 + $look) 4 2 2 3
        }
        if ($f.feet -ne 'right') { & $rect 4 9 3 1 4 }
        if ($f.feet -ne 'left')  { & $rect 11 9 3 1 4 }
    }
    return ,$g
}

function Render-MascotFrame([string]$appId, $f, $skin, [int]$tick) {
    $W = 18; $H = 12
    $g = Build-MascotGrid $appId $f $tick

    $bodyG   = New-Object System.Windows.Media.GeometryGroup
    $visorG  = New-Object System.Windows.Media.GeometryGroup
    $eyesG   = New-Object System.Windows.Media.GeometryGroup
    $accentG = New-Object System.Windows.Media.GeometryGroup
    $fxG     = New-Object System.Windows.Media.GeometryGroup
    $sandG   = New-Object System.Windows.Media.GeometryGroup

    $oy = 4 * [int]$f.off + [int]$f.dig
    $ox = 2 * [int]$f.x
    $lim = $(if ([int]$f.dig -gt 0) { $H - 2 } else { $H })

    for ($y = 0; $y -lt $H; $y++) {
        $sy = $y
        if ($f.flip) { if ($y -ge $H - 2) { continue } else { $sy = $H - 3 - $y } }
        $yy = $sy + $oy
        if ($yy -lt 0 -or $yy -ge $lim) { continue }
        $x = 0
        while ($x -lt $W) {
            $c = $g[$x, $y]
            if (-not $c) { $x++; continue }
            $x0 = $x
            while ($x -lt $W -and $g[$x, $y] -eq $c) { $x++ }
            $l = [math]::Max(0, $x0 + $ox); $rr = [math]::Min($W, $x + $ox)
            if ($rr -le $l) { continue }
            $rect = [System.Windows.Rect]::new($l * $MascotPx, $yy * $MascotPy, ($rr - $l) * $MascotPx, $MascotPy)
            $rg = [System.Windows.Media.RectangleGeometry]::new($rect)
            switch ($c) {
                1 { $bodyG.Children.Add($rg) }
                2 { $visorG.Children.Add($rg) }
                3 { $eyesG.Children.Add($rg) }
                4 { $accentG.Children.Add($rg) }
            }
        }
    }

    # Poof dust when crouched
    if ($f.poof -and $f.off -gt 0) {
        foreach ($cx in @(0, ($W - 2))) {
            $pts = $(if ($f.poof -eq 'dot') { , @(0.6, 9.4, 0.8, 0.9) } else { @(@(0.0, 9.6, 0.7, 0.6), @(0.7, 9.1, 0.6, 0.6), @(1.3, 9.6, 0.7, 0.6)) })
            foreach ($p in $pts) {
                $fxG.Children.Add([System.Windows.Media.RectangleGeometry]::new(
                    [System.Windows.Rect]::new(($cx + $p[0]) * $MascotPx, $p[1] * $MascotPy, $p[2] * $MascotPx, $p[3] * $MascotPy)))
            }
        }
    }
    if ($f.shadow) {
        $sc, $sw = $(if ($f.shadow -eq 'wide') { 6, 6 } else { 8, 2 })
        $fxG.Children.Add([System.Windows.Media.RectangleGeometry]::new(
            [System.Windows.Rect]::new($sc * $MascotPx, ($H - 0.5) * $MascotPy, $sw * $MascotPx, 0.5 * $MascotPy)))
    }

    # Sand mound & digging spray
    $addSand = { param([double]$sx, [double]$sy, [double]$sw, [double]$sh)
        $sandG.Children.Add([System.Windows.Media.RectangleGeometry]::new(
            [System.Windows.Rect]::new($sx * $MascotPx, $sy * $MascotPy, $sw * $MascotPx, $sh * $MascotPy)))
    }
    $dig = [int]$f.dig
    if ($dig -ge 1) { & $addSand -2 ($H - 3) ($W + 4) 1 }
    if ($dig -ge 2) { & $addSand -1 ($H - 4) ($W + 2) 1 }
    if ($dig -ge 3) { & $addSand -1 ($H - 5) 2 1; & $addSand ($W - 1) ($H - 5) 2 1 }
    if ([int]$f.spray -gt 0) {
        $s = [int]$f.spray
        foreach ($k in @(0, 1)) {
            $d  = $s + 2 * $k
            $sx = 1.5 + 0.9 * $d; $sy = ($H - 4) - 0.9 * $d * (5 - $d) / 2
            & $addSand (-$sx) $sy 0.8 0.8
            & $addSand ($W - 0.8 + $sx) $sy 0.8 0.8
        }
    }

    $bodyG.Freeze(); $visorG.Freeze(); $eyesG.Freeze(); $accentG.Freeze(); $fxG.Freeze(); $sandG.Freeze()

    $pal = $MascotPalettes[$appId]
    if (-not $pal) { $pal = $MascotPalettes['claude'] }
    $UI.MascotBody.Fill   = New-WpfBrush $(if ($skin.body)   { $skin.body }   else { $pal.body })
    $UI.MascotVisor.Fill  = New-WpfBrush $(if ($skin.visor)  { $skin.visor }  else { $pal.visor })
    $UI.MascotEyes.Fill   = New-WpfBrush $(if ($skin.eyes)   { $skin.eyes }   else { $pal.eyes })
    $UI.MascotAccent.Fill = New-WpfBrush $(if ($skin.accent) { $skin.accent } else { $pal.accent })

    $UI.MascotBody.Data   = $bodyG
    $UI.MascotVisor.Data  = $visorG
    $UI.MascotEyes.Data   = $eyesG
    $UI.MascotAccent.Data = $accentG
    $UI.MascotFx.Data     = $fxG
    $UI.MascotSand.Data   = $sandG

    # Skin accessory layers (hats, glasses, crowns)
    $UI.MascotSkinLayer.Children.Clear()
    if (-not $f.flip -and $skin.layers.Count -gt 0) {
        foreach ($l in $skin.layers) {
            $lg = New-Object System.Windows.Media.GeometryGroup
            foreach ($pt in $l.px) {
                $px = [int]$pt[0] + $ox; $py = [int]$pt[1]
                if ($py -ge 0 -and $f.facing) { continue }
                $yy = $py + $oy
                if ($px -lt 0 -or $px -ge $W -or $yy -ge $lim) { continue }
                $lg.Children.Add([System.Windows.Media.RectangleGeometry]::new(
                    [System.Windows.Rect]::new($px * $MascotPx, $yy * $MascotPy, $MascotPx, $MascotPy)))
            }
            $lg.Freeze()
            $p = New-Object System.Windows.Shapes.Path
            $p.Fill = New-WpfBrush $l.color
            $p.Data = $lg
            [void]$UI.MascotSkinLayer.Children.Add($p)
        }
    }
}

$script:Rnd = New-Object System.Random
$script:Mz = @{
    x = 40.0; dir = 1; target = $null; look = 0
    tick = 0; blinkAt = 30
    mood = 'idle'; cur = 'idle'; crit = $false; idleSince = (Get-Date)
    act = $null; actT = 0; forceMood = $null
    loveT = -1; noteT = -1; confT = -1; buried = $false
}

function New-MascotParticle([double]$w, [double]$h, [string]$col) {
    $r = New-Object System.Windows.Shapes.Rectangle
    $r.Width = $w; $r.Height = $h; $r.Fill = New-WpfBrush $col
    $r.IsHitTestVisible = $false; $r.Visibility = 'Collapsed'
    [void]$UI.MascotArea.Children.Add($r)
    return $r
}

$ConfettiColors = @('#FFF87171', '#FFFBBF24', '#FF4ADE80', '#FF60A5FA', '#FFA78BFA', '#FFD77757')
$script:Confetti = @()
for ($i = 0; $i -lt 12; $i++) {
    $script:Confetti += @{ r = (New-MascotParticle 2 2.5 $ConfettiColors[$i % $ConfettiColors.Count]); x = 0.0; y = 0.0; v = 0.0; d = 0.0 }
}
$script:Dust = @()
for ($i = 0; $i -lt 3; $i++) { $script:Dust += (New-MascotParticle 2 2 '#FF8B8B94') }

function Start-Confetti {
    $m = $script:Mz
    foreach ($c in $script:Confetti) {
        $c.x = $m.x - 10 + $script:Rnd.NextDouble() * ($MascotW + 20)
        $c.y = 34 + $script:Rnd.NextDouble() * 10
        $c.v = 0.9 + $script:Rnd.NextDouble() * 1.1
        $c.d = ($script:Rnd.NextDouble() - 0.5) * 0.8
    }
    $m.confT = 0
}

function Start-MascotAct([string]$name) {
    $script:Mz.act  = $name
    $script:Mz.actT = 0
    if ($name -eq 'celebrate') { Start-Confetti }
}

function Invoke-MascotClick {
    $m = $script:Mz
    $effMood = $(if ($m.forceMood) { $m.forceMood } else { $m.mood })
    if ($effMood -eq 'dead') {
        if (-not $m.act) { Start-MascotAct 'soul' }
        return
    }
    $m.loveT = 0
    if ($m.buried -and $effMood -eq 'sleep') {
        if (-not $m.act) { Start-MascotAct 'stir' }
        return
    }
    if ($m.act) { return }
    if ($script:Cfg.petOrder -eq 'random') {
        # Random, but never the same animation twice in a row
        do { $pick = $ClawdClickActs[$script:Rnd.Next($ClawdClickActs.Count)] }
        while ($ClawdClickActs.Count -gt 1 -and $pick -eq $script:LastPetAct)
    } else {
        # Every pet animation once, in order (jump, look, ... boop ...), then start over
        $pick = $ClawdClickActs[$script:PetIndex % $ClawdClickActs.Count]
        $script:PetIndex++
    }
    $script:LastPetAct = $pick
    Start-MascotAct $pick
}
$script:LastPetAct = $null
$script:PetIndex = 0

function Step-MascotActFrame($f) {
    $m = $script:Mz
    $t = $m.actT
    $bubble = ''
    if ($ClawdSeqs.Contains($m.act)) {
        $fr = $ClawdSeqs[$m.act][$t]
        foreach ($k in @('eyes', 'arms', 'feet', 'off', 'x', 'facing', 'poof', 'shadow')) { $f[$k] = $fr[$k] }
        $f.look = 0
        if ($m.act -eq 'celebrate') { $bubble = '!' }
    } else {
        switch ($m.act) {
            'wave'    { $f.look = 0; $f.eyes = 'happy'; $f.arms = $(if ([math]::Floor($t / 4) % 2) { 'down' } else { 'right' }) }
            'stretch' { if ($t -ge 4 -and $t -lt 18) { $f.arms = 'up'; $f.eyes = 'closed'; $f.lift = 1.5 } }
            'yawn'    { $f.look = 0; $f.eyes = $(if ($t -ge 3 -and $t -lt 17) { 'yawn' } else { 'closed' }) }
            'stumble' { $f.look = 0; if ($t -lt 12) { $f.off = 1; $f.eyes = 'closed' } else { $f.eyes = 'wide' } }
            'soul' {
                $f.flip = $true; $f.look = 0
                if ($t -lt 6) {
                    $f.eyes = 'x'; $f.feet = $(if ($t % 2) { 'left' } else { 'right' })
                } elseif ($t -lt $SoulBack + 6) {
                    $f.eyes = 'gasp'; $f.soulT = $t
                    if ($t -lt $SoulUp) {
                        $k = ($t - 6) / ($SoulUp - 6.0)
                        $f.soul = $SoulTop * (1 - (1 - $k) * (1 - $k))
                    } elseif ($t -lt $SoulBack) {
                        $f.soul = $SoulTop + 1.5 * [math]::Sin(($t - $SoulUp) / 2.5)
                    } else {
                        $k = ($t - $SoulBack) / 6.0
                        $f.soul = $SoulTop * (1 - $k * $k)
                    }
                } elseif ($t -lt $SoulBack + 9) {
                    $f.eyes = 'wide'; $f.lift = 2.5
                } else { $f.eyes = 'x' }
            }
            'burrow' {
                if ($t -lt 4) { $f.look = $(if ($t -lt 2) { -1 } else { 1 }) }
                elseif ($t -lt 24) {
                    $f.look = 0; $f.eyes = 'focus'
                    $f.dig   = [math]::Min($BurrowDig, [math]::Floor(($t - 4) / 3.5))
                    $f.feet  = $(if ([math]::Floor($t / 2) % 2) { 'left' } else { 'right' })
                    $f.arms  = $(if ([math]::Floor($t / 2) % 2) { 'up' } else { 'down' })
                    $f.spray = ($t % 3) + 1
                } else {
                    $f.look = 0; $f.dig = $BurrowDig
                    $f.eyes = $(if ($t -lt 27) { 'blink' } else { 'closed' })
                }
            }
            'unburrow' {
                $f.look = 0
                if ($t -lt 3) { $f.dig = $BurrowDig; $f.eyes = 'wide' }
                elseif ($t -lt 9) {
                    $f.dig = [math]::Max(0, $BurrowDig - ($t - 3)); $f.eyes = 'wide'
                    $f.arms = 'up'; $f.spray = ($t % 3) + 1
                    if ($t -eq 8) { $f.lift = 2 }
                } elseif ($t -lt 21) {
                    $f.eyes = 'closed'
                    $f.feet = $(if ([math]::Floor($t / 2) % 2) { 'left' } else { 'right' })
                    if ($t -lt 15) { $f.spray = ($t % 3) + 1 }
                } else { $f.eyes = 'blink' }
            }
            'stir' {
                $f.dig = $(if ($t -lt 15) { $BurrowDig - 1 } else { $BurrowDig })
                if ($t -lt 3)      { $f.eyes = 'wide'; $f.look = 0 }
                elseif ($t -lt 13) { $f.look = $(if ($t -lt 8) { -1 } else { 1 }) }
                else               { $f.eyes = 'closed'; $f.look = 0 }
            }
        }
    }
    $m.actT++
    if ($m.actT -ge $MascotActs[$m.act].len) { $m.act = $null }
    return $bubble
}

# Reactions to what the app is doing (clawd-usage-winwidget), tracked per app so switching
# the focused app is never mistaken for a change:
#   a session finished its reply (busy went down, nobody started waiting)  -> hops
#   the limit reset (reset time moved forward and the % dropped)           -> celebrates, confetti
$script:MzTrack = @{}
function Step-MascotReactions([string]$appId, $snap, $pct) {
    $tr = $script:MzTrack[$appId]
    $busyN = [int]$snap.busy; $waitN = [int]$snap.waiting
    $reset = $snap.resetAt
    if (-not $tr) {
        $script:MzTrack[$appId] = @{ busy = $busyN; waiting = $waitN; lastReset = $reset; lastPct = $pct }
        return
    }
    $m = $script:Mz
    if ($tr.busy -gt 0 -and $busyN -lt $tr.busy -and $waitN -le $tr.waiting -and -not $m.act) { Start-MascotAct 'jump' }
    $tr.busy = $busyN; $tr.waiting = $waitN
    if ($reset -is [datetime]) {
        if ($tr.lastReset -is [datetime] -and $reset -gt $tr.lastReset.AddMinutes(1) -and $null -ne $tr.lastPct -and $pct -lt $tr.lastPct) {
            $m.act = $null
            Start-MascotAct 'celebrate'
        }
        $tr.lastReset = $reset; $tr.lastPct = $pct
    }
}

function Step-Mascot([string]$appId, $snap) {
    $m = $script:Mz
    $m.tick++
    $span = [math]::Max(10.0, $(if ($UI.MascotArea.ActualWidth -gt 40) { $UI.MascotArea.ActualWidth - $MascotW - 4 } else { 120.0 }))
    if ($m.x -lt 0)     { $m.x = $span / 2 }
    if ($m.x -gt $span) { $m.x = $span }

    $pct = $(if ($snap -and $null -ne $snap.pct) { [double]$snap.pct } else { 0.0 })
    $halves = Step-Hearts $pct $m.forceMood $m.tick
    $tier = $HealthTiers[$halves]
    $perky = $tier.speed -ge 0.9

    if ($snap) {
        if ($pct -ge 100)            { $m.mood = 'dead' }
        elseif ($snap.waiting -gt 0) { $m.mood = 'wait' }
        elseif ($snap.busy -gt 0)    { $m.mood = 'work' }
        elseif ($snap.active)        { $m.mood = 'idle' }
        else                         { $m.mood = 'sleep' }
        $m.crit = $pct -ge [double]$script:Cfg.critPercent
        Step-MascotReactions $appId $snap $pct
    }

    $mood = $(if ($m.forceMood) { $m.forceMood } else { $m.mood })
    # No mouse over the card for 10 minutes while idle: dozes standing up (clawd-usage-winwidget)
    if ($win.IsMouseOver) { $m.idleSince = Get-Date }
    if ($mood -eq 'idle' -and -not $m.forceMood -and ((Get-Date) - $m.idleSince).TotalMinutes -ge 10) { $mood = 'doze' }
    if ($mood -eq 'sleep' -and $appId -eq 'claude') {
        if (-not $m.buried -and -not $m.act) { $m.buried = $true; Start-MascotAct 'burrow' }
    } elseif ($m.buried) {
        $m.buried = $false
        if ($appId -eq 'claude') { Start-MascotAct 'unburrow' }
    }

    $f = @{ feet = 'both'; look = $m.look; eyes = 'open'; arms = 'down'; flip = $false; lift = 0.0
           off = 0; x = 0; facing = ''; poof = ''; shadow = ''; soul = 0.0; soulT = 0; dig = 0; spray = 0 }
    if ($m.cur -eq 'work' -and $mood -ne 'work') { $m.target = $null }
    $m.cur = $mood
    $bubble = ''; $zzz = $false; $canBlink = $true; $dust = $false
    # Each pet moves only while its own app is busy (or waiting for you); another app being
    # busy doesn't wake it. Forcing the 'work' mood from the right-click menu counts as busy.
    $appBusy = ($snap -and ($snap.busy -gt 0 -or $snap.waiting -gt 0)) -or $m.forceMood -eq 'work'
    $still = $script:Cfg.mascotsRestWhenIdle -and -not $appBusy

    if ($m.act) {
        $bubble = Step-MascotActFrame $f
        $canBlink = $false
    } else {
        switch ($mood) {
            'sleep' {
                $f.dig = $(if ($appId -eq 'claude') { $BurrowDig } else { 0 })
                $f.eyes = 'closed'; $f.look = 0; $zzz = $true
            }
            'doze' {
                # Nods off, and sometimes startles and goggles
                $f.look = 0
                $p = $m.tick % 70
                if ($p -lt 6) { $f.eyes = 'wide'; if ($p -lt 2) { $f.lift = 1.5 } }
                else { $f.eyes = 'blink'; $zzz = $true }
            }
            'dead' {
                $f.flip = $true; $f.eyes = 'x'; $f.look = 0
                $p = $m.tick % 50
                if ($p -lt 6 -and -not $still) { $f.feet = $(if ($p % 2) { 'left' } else { 'right' }) }
            }
            'wait' {
                $bubble = '?'; $f.eyes = 'wide'
                $p = $m.tick % 36
                if ($p -lt 8) {
                    $k = $p / 7.0
                    $f.lift = 11 * $k * (1 - $k)
                    $f.arms = 'right'
                }
            }
            default {
                $working = ($mood -eq 'work')
                $speed = $(if ($working) { 1.6 * $tier.speed } else { 0.6 * $tier.speed })
                if ($working) {
                    if ($null -eq $m.target) { $m.target = $(if ($m.dir -gt 0) { $span } else { 0.0 }) }
                } elseif ($still) {
                    $m.target = $null          # nothing running anywhere: stand still, no wandering
                } else {
                    if ($null -eq $m.target) {
                        if ($script:Rnd.Next(65) -eq 0)     { $m.target = $script:Rnd.NextDouble() * $span }
                        elseif ($script:Rnd.Next(45) -eq 0) { $m.look = $script:Rnd.Next(-1, 2) }
                        elseif ($script:Rnd.Next(360) -eq 0) { Start-MascotAct (@('wave', 'stretch', 'look')[$script:Rnd.Next(3)]) }
                    }
                }
                $walking = $false
                if ($null -ne $m.target) {
                    $d = $m.target - $m.x
                    if ([math]::Abs($d) -le $speed) {
                        $m.x = $m.target; $m.target = $null
                        if ($working) { $m.dir = -$m.dir }
                    } else {
                        $m.dir = [math]::Sign($d)
                        $m.x  += $speed * $m.dir
                        $m.look = $m.dir
                        $walking = $true
                    }
                } elseif ($m.crit -and -not $still) {
                    # Limit nearly used up: eyes dart nervously
                    $m.look = $(if ([math]::Floor($m.tick / 5) % 2) { -1 } else { 1 })
                } elseif ($win.IsMouseOver -and -not $still) {
                    $mx = [System.Windows.Input.Mouse]::GetPosition($UI.MascotArea).X
                    $cx = $m.x + $MascotW / 2
                    $m.look = $(if ($mx -gt $cx + 10) { 1 } elseif ($mx -lt $cx - 10) { -1 } else { 0 })
                }
                if ($walking) {
                    $step = $(if ($working) { 2 } else { 3 })
                    $f.feet = $(if ([math]::Floor($m.tick / $step) % 2) { 'left' } else { 'right' })
                    if ($working) {
                        if ($f.feet -eq 'left' -and $perky) { $f.lift = 1.0 }
                        $dust = $true
                    } elseif ($perky -and $m.noteT -lt 0 -and $script:Rnd.Next(80) -eq 0) {
                        $m.noteT = 0   # whistles while strolling
                    }
                }
                $f.look = $m.look
                if ($working) { $f.eyes = 'focus' }
            }
        }
    }

    # Antigravity zero-G levitation
    if ($appId -eq 'antigravity' -and -not $f.flip -and $mood -ne 'dead') {
        $f.lift += 2.2 + $(if ($still -and -not $m.act) { 0.0 } else { 1.8 * [math]::Sin($m.tick / 5.5) })
    }

    if ($m.loveT -ge 0 -and -not $m.act -and $f.eyes -eq 'open') { $f.eyes = 'happy' }
    # Whistling: a note above his head, if no other bubble is showing
    if ($m.noteT -ge 0) {
        if (-not $bubble -and $mood -eq 'idle') { $bubble = [string][char]0x266A }
        $m.noteT++
        if ($m.noteT -ge 30) { $m.noteT = -1 }
    }
    if ($canBlink -and $f.eyes -eq 'open' -and $m.tick -ge $m.blinkAt) {
        $f.eyes = 'blink'
        if ($m.tick -ge $m.blinkAt + 1) { $m.blinkAt = $m.tick + $script:Rnd.Next(25, 65) }
    }

    # A scene can dress him up for a moment (Cyberpunk's easter egg: the Netrunner)
    $skin = $(if ($script:ForcedSkin) { $script:ForcedSkin } else { Get-ActiveSkin $appId })
    Render-MascotFrame $appId $f $skin $m.tick

    [System.Windows.Controls.Canvas]::SetLeft($UI.Mascot, [math]::Round($m.x))
    [System.Windows.Controls.Canvas]::SetBottom($UI.Mascot, $f.lift - $MascotSink)

    # OpenChamber orbiting model sparks
    $UI.MascotOrbits.Children.Clear()
    if ($appId -eq 'openchamber' -and -not $f.flip -and $mood -ne 'sleep') {
        # @(...) keeps a single colour an array; $(...) alone would unroll it to a string,
        # and indexing that string yields its first character ('#')
        $sparkCols = @($(if ($snap -and $snap.sparkColors -and @($snap.sparkColors).Count -gt 0) { $snap.sparkColors } else { @('#FFD77757', '#FF34D399', '#FFA78BFA') }))
        for ($si = 0; $si -lt $sparkCols.Count; $si++) {
            $ang = $m.tick / 4.2 + $si * (6.283 / [math]::Max(1, $sparkCols.Count))
            $sr = New-Object System.Windows.Shapes.Rectangle
            $sr.Width = 2.6; $sr.Height = 2.6; $sr.Fill = New-WpfBrush $sparkCols[$si]
            [System.Windows.Controls.Canvas]::SetLeft($sr, $m.x + 17 + [math]::Cos($ang) * 16)
            [System.Windows.Controls.Canvas]::SetBottom($sr, 10 + $f.lift + [math]::Sin($ang) * 5)
            [void]$UI.MascotOrbits.Children.Add($sr)
        }
    }

    # Sleep floating "z"
    if ($zzz) {
        $p = ($m.tick % 28) / 28.0
        $UI.MascotZ.Visibility = 'Visible'
        $UI.MascotZ.FontSize   = 7 + 4 * $p
        $UI.MascotZ.Opacity    = 1 - $p
        [System.Windows.Controls.Canvas]::SetLeft($UI.MascotZ, $m.x + 28 + 3 * [math]::Sin($p * 6.28))
        [System.Windows.Controls.Canvas]::SetBottom($UI.MascotZ, $(if ($f.dig -gt 0) { 9 } else { 18 }) + 13 * $p)
    } else { $UI.MascotZ.Visibility = 'Collapsed' }

    # "?" or "!" bubble
    if ($bubble) {
        $UI.MascotBubble.Visibility = 'Visible'
        $UI.MascotBubble.Text       = $bubble
        $UI.MascotBubble.Foreground = New-WpfBrush $(if ($bubble -eq '?') { '#FFFBBF24' } else { '#FF4ADE80' })
        [System.Windows.Controls.Canvas]::SetLeft($UI.MascotBubble, $m.x + $MascotW / 2 - 7)
        [System.Windows.Controls.Canvas]::SetBottom($UI.MascotBubble, 22 + $f.lift + 1.5 * [math]::Sin($m.tick / 3.0))
    } else { $UI.MascotBubble.Visibility = 'Collapsed' }

    # Sweat drop near limit
    if (($m.crit -or $tier.sweat) -and $mood -notin @('sleep', 'dead')) {
        $p = ($m.tick % 20) / 20.0
        $UI.MascotSweat.Visibility = 'Visible'
        $UI.MascotSweat.Opacity    = 1 - $p
        [System.Windows.Controls.Canvas]::SetLeft($UI.MascotSweat, $(if ($f.look -lt 0) { 31 } else { 2 }))
        [System.Windows.Controls.Canvas]::SetTop($UI.MascotSweat, -2 + 6 * $p)
    } else { $UI.MascotSweat.Visibility = 'Collapsed' }

    # Running dust
    for ($i = 0; $i -lt $script:Dust.Count; $i++) {
        $r = $script:Dust[$i]
        if (-not $dust) { $r.Visibility = 'Collapsed'; continue }
        $p  = (($m.tick + $i * 3) % 9) / 9.0
        $dx = $(if ($m.dir -gt 0) { 4 - 8 * $p - 2 * $i } else { $MascotW - 6 + 8 * $p + 2 * $i })
        $r.Visibility = 'Visible'; $r.Opacity = 0.7 * (1 - $p)
        [System.Windows.Controls.Canvas]::SetLeft($r, $m.x + $dx)
        [System.Windows.Controls.Canvas]::SetBottom($r, 4 * $p)
    }

    # Confetti
    if ($m.confT -ge 0) {
        foreach ($c in $script:Confetti) {
            $c.y -= $c.v; $c.x += $c.d
            $c.r.Visibility = $(if ($c.y -gt 0) { 'Visible' } else { 'Collapsed' })
            [System.Windows.Controls.Canvas]::SetLeft($c.r, $c.x)
            [System.Windows.Controls.Canvas]::SetBottom($c.r, $c.y)
        }
        $m.confT++
        if ($m.confT -ge 42) {
            $m.confT = -1
            foreach ($c in $script:Confetti) { $c.r.Visibility = 'Collapsed' }
        }
    }

    # Floating heart on click
    if ($m.loveT -ge 0) {
        $k = $m.loveT / 20.0
        $UI.MascotLove.Visibility = 'Visible'
        $UI.MascotLove.Opacity    = 1 - $k
        [System.Windows.Controls.Canvas]::SetLeft($UI.MascotLove, $m.x + $MascotW / 2 - 5 + 2 * [math]::Sin($k * 6))
        [System.Windows.Controls.Canvas]::SetBottom($UI.MascotLove, 23 + $f.lift + 14 * $k)
        $m.loveT++
        if ($m.loveT -ge 20) { $m.loveT = -1 }
    } else { $UI.MascotLove.Visibility = 'Collapsed' }

    # Floating Soul
    if ($f.soul -gt 0.5) {
        $UI.MascotSoul.Visibility = 'Visible'
        $UI.MascotSoul.Data       = Get-SoulGeo $f.soul $f.soulT
        $UI.MascotSoul.Opacity    = 0.75
        [System.Windows.Controls.Canvas]::SetLeft($UI.MascotSoul, $m.x + 9.5 * $MascotPx)
        [System.Windows.Controls.Canvas]::SetTop($UI.MascotSoul, 44 - ($f.lift + 6 * $MascotPy))
    } else { $UI.MascotSoul.Visibility = 'Collapsed' }

    $UI.MascotTag.Text = $(if ($m.forceMood) { "dev · $($m.forceMood)" } elseif ($m.act) { $m.act } else { '' })
}
