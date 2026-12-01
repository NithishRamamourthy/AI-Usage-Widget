# ----------------------------------------------------------------- theme ----
# Built-in themes + custom drop-in JSON themes from themes/*.json.

function ConvertTo-WpfColor([string]$hex) {
    return [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
}

# A bad or missing colour must not abort a whole UI refresh: fall back to neutral grey
# and log the value once, with the function that passed it, so it can be traced.
# Frozen brushes are cached by hex string to avoid per-tick GC allocations.
$script:BadColorsLogged = @{}
$script:BrushCache      = @{}
function New-WpfBrush([string]$hex) {
    if ($null -ne $hex -and $script:BrushCache.ContainsKey($hex)) {
        return $script:BrushCache[$hex]
    }
    $valid = $true
    try { $c = ConvertTo-WpfColor $hex }
    catch {
        $valid = $false
        $c = [System.Windows.Media.Color]::FromArgb(255, 113, 113, 122)   # #FF71717A
        $badKey = $(if ($null -eq $hex) { '<null>' } else { $hex })
        if (-not $script:BadColorsLogged.ContainsKey($badKey)) {
            $script:BadColorsLogged[$badKey] = $true
            $caller = @(Get-PSCallStack)[1]
            Write-WidgetLog 'theme' "invalid colour '$hex' from $($caller.FunctionName) ($($caller.Location)); using grey"
        }
    }
    $b = New-Object System.Windows.Media.SolidColorBrush $c
    $b.Freeze()
    if ($valid -and $hex) { $script:BrushCache[$hex] = $b }
    return $b
}

$BuiltInThemes = [ordered]@{
    classic   = @{ bg = '#FF1A1A1E'; pill = '#F21A1A1E'; border = '#33FFFFFF'; accent = '#FF60A5FA'; scene = '' }
    oled      = @{ bg = '#FF000000'; pill = '#F5050507'; border = '#2EFFFFFF'; accent = '#FF60A5FA'; scene = '' }
    midnight  = @{ bg = '#FF0F172A'; pill = '#F20F172A'; border = '#3838BDF8'; accent = '#FF38BDF8'; scene = '' }
    mocha     = @{ bg = '#FF1E1E2E'; pill = '#F21E1E2E'; border = '#33CDD6F4'; accent = '#FF89B4FA'; scene = '' }
    forest    = @{ bg = '#FF111814'; pill = '#F2111814'; border = '#335EEAD4'; accent = '#FF5EEAD4'; scene = '' }
    space     = @{ bg = '#FF120D24'; pill = '#F2120D24'; border = '#38A78BFA'; accent = '#FFA78BFA'; scene = 'space' }
    ocean     = @{ bg = '#FF0A2236'; pill = '#F20A2236'; border = '#3822D3EE'; accent = '#FF22D3EE'; scene = 'ocean' }
    cyberpunk = @{ bg = '#FF0C0B16'; pill = '#F20C0B16'; border = '#4000E5FF'; accent = '#FF00E5FF'; scene = 'cyberpunk' }
    # Seasonal themes from clawd-usage-winwidget (their scenes live in lib/ported/)
    halloween = @{ bg = '#FF1C1326'; pill = '#F21C1326'; border = '#40A78BFA'; accent = '#FFF97316'; scene = 'halloween' }
    christmas = @{ bg = '#FF231317'; pill = '#F2231317'; border = '#40F43F5E'; accent = '#FFF43F5E'; scene = 'christmas' }
}

# 'season' (By season, as in clawd-usage-winwidget): Halloween in September-October, Christmas from
# November to 14 January, this widget's per-app colours ('auto') the rest of the year
function Get-SeasonThemeId([datetime]$d = (Get-Date)) {
    if ($d.Month -in 9, 10) { return 'halloween' }
    if ($d.Month -in 11, 12 -or ($d.Month -eq 1 -and $d.Day -le 14)) { return 'christmas' }
    return 'auto'
}
function Get-EffectiveThemeId {
    $t = ([string]$script:Cfg.theme).ToLower()
    if ($t -eq 'season') { return Get-SeasonThemeId }
    return $t
}

# Signature default surface per app when theme == 'auto'
$AppAutoSurfaces = @{
    claude      = @{ bg = '#FF1A1A1E'; border = '#33FFFFFF'; accent = '#FF60A5FA'; skyTop = '#00304A8C'; skyBot = '#38304A8C' }
    codex       = @{ bg = '#FF131B18'; border = '#3334D399'; accent = '#FF2DD4BF'; skyTop = '#00064E3B'; skyBot = '#3810B981' }
    antigravity = @{ bg = '#FF161424'; border = '#38A78BFA'; accent = '#FF818CF8'; skyTop = '#00312E81'; skyBot = '#427C3AED' }
    openchamber = @{ bg = '#FF1D1814'; border = '#38F59E0B'; accent = '#FFFB923C'; skyTop = '#0078350F'; skyBot = '#3CD97706' }
}

function Get-AllThemes {
    $all = [ordered]@{}
    foreach ($k in $BuiltInThemes.Keys) { $all[$k] = $BuiltInThemes[$k] }
    $themeDir = [System.IO.Path]::Combine($script:Root, 'themes')
    if (Test-Path $themeDir) {
        foreach ($f in @(Get-ChildItem $themeDir -Filter *.json -File -ErrorAction SilentlyContinue)) {
            if ($f.BaseName -eq 'custom-example') { continue }
            try {
                $j = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                $id = $f.BaseName.ToLower()
                $all[$id] = @{
                    bg     = $(if ($j.bg)     { [string]$j.bg }     else { '#FF1A1A1E' })
                    pill   = $(if ($j.pill)   { [string]$j.pill }   else { '#F21A1A1E' })
                    border = $(if ($j.border) { [string]$j.border } else { '#33FFFFFF' })
                    accent = $(if ($j.accent) { [string]$j.accent } else { '#FF60A5FA' })
                    scene  = $(if ($j.scene)  { [string]$j.scene }  else { '' })
                }
            } catch {}
        }
    }
    return $all
}

function Get-LevelHex([double]$pct) {
    if ($pct -ge [double]$script:Cfg.critPercent) { return '#FFF87171' }
    if ($pct -ge [double]$script:Cfg.warnPercent) { return '#FFFBBF24' }
    return $null
}

function Apply-ActiveSurface([string]$appId) {
    $themeId = Get-EffectiveThemeId
    $allThemes = Get-AllThemes
    $autoSurf = $AppAutoSurfaces[$appId]
    if (-not $autoSurf) { $autoSurf = $AppAutoSurfaces['claude'] }

    if ($themeId -and $themeId -ne 'auto' -and $allThemes.Contains($themeId)) {
        $t = $allThemes[$themeId]
        $UI.RootBorder.Background  = New-WpfBrush $t.bg
        $UI.RootBorder.BorderBrush = New-WpfBrush $t.border
    } else {
        $UI.RootBorder.Background  = New-WpfBrush $autoSurf.bg
        $UI.RootBorder.BorderBrush = New-WpfBrush $autoSurf.border
    }

    # Cyberpunk subtle scanline overlay when cyberpunk theme is active
    $UI.PatternCanvas.Children.Clear()
    if ($themeId -eq 'cyberpunk') {
        for ($y = 0; $y -lt 420; $y += 3) {
            $r = New-Object System.Windows.Shapes.Rectangle
            $r.Width = 300; $r.Height = 1
            $r.Fill = New-WpfBrush '#0D00E5FF'
            [System.Windows.Controls.Canvas]::SetLeft($r, 0)
            [System.Windows.Controls.Canvas]::SetTop($r, $y)
            [void]$UI.PatternCanvas.Children.Add($r)
        }
    }
}
