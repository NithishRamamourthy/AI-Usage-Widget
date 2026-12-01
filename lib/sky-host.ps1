# --------------------------------------------------------------- sky host ----
# Hosts the real sky, the weather and the animated seasonal scenes ported from
# clawd-usage-winwidget (MIT, see THIRD_PARTY_NOTICES.md; the modules are in lib/ported/)
# and picks, for the focused app, what the card's sky row shows:
#   scene  - the theme has an animated scene (Halloween, Christmas, Cyberpunk, Space,
#            Underwater): a backdrop behind the whole card plus its own sky row
#   real   - the real sky: time of day, sun and moon (in its real phase), live weather
#   app    - this widget's per-app skies (starry, matrix, nebula, forge, ocean, cyberpunk)
# An app's sky scene 'auto' follows skyMode ('real' by default); 'real' or a named
# scene picks one for that app. Weather: Open-Meteo, falling back to met.no; the
# location is looked up once per run by IP (ipwho.is) unless weatherLat/weatherLon are set.

# ---- adapter: what the ported modules expect from the original widget ----
# Texts come from lib/ported/i18n.ps1 (T, Get-Lang, all languages) and New-Brush from
# lib/ported/format.ps1, both loaded right after config.
$BarWidth = $BarMaxWidth
# Cyberpunk's glitch touches the bars by the original's names
$UI.BarSession = $UI.BarMain; $UI.BarWeek = $UI.BarRow1; $UI.BarFable = $UI.BarRow2
# ...and briefly dresses the pet as the Netrunner
$script:ForcedSkin = $null
function Get-Skins { return Get-SkinsForApp $script:FocusedApp }
function Show-Skin($skin) { $script:ForcedSkin = $skin }
function Set-Skin([switch]$Force) { $script:ForcedSkin = $null }

# ---- sky row: a grid holding the app skies (SkyFx), the real sky and the scenes' rows ----
$skyGrid = New-Object System.Windows.Controls.Grid
$UI.Sky.Child = $null
[void]$skyGrid.Children.Add($UI.SkyFx)
$UI.RealSkyFx = New-Object System.Windows.Controls.Canvas
$UI.RealSkyFx.IsHitTestVisible = $false
$UI.RealSkyFx.Opacity = 0.7
$UI.RealSkyFx.Visibility = 'Collapsed'
[void]$skyGrid.Children.Add($UI.RealSkyFx)
$UI.Sky.Child = $skyGrid
$UI.Sky.SetValue([System.Windows.Controls.ToolTipService]::ShowDurationProperty, 60000)

# ---- scene helpers (from the original's lib/scene.ps1) ----
$Scenes = @{}
$script:Scene = @{ id = ''; tick = 0; broken = @{} }

# A backdrop behind the whole card, between the pattern layer and the content,
# clipped to the card's rounded corners ($win.Content = RootBorder, .Child = RootGrid)
function New-SceneBackdrop {
    $c = New-Object System.Windows.Controls.Canvas
    $c.IsHitTestVisible = $false
    $c.Visibility = 'Collapsed'
    $pad = $win.Content.Padding   # reach over the card's padding to its rounded edge
    $c.Margin = New-Object System.Windows.Thickness (-$pad.Left), (-$pad.Top), (-$pad.Right), (-$pad.Bottom)
    $win.Content.Child.Children.Insert(1, $c)
    $c.add_SizeChanged({
        param($s, $e)
        $r = $win.Content.CornerRadius.TopLeft
        $s.Clip = New-Object System.Windows.Media.RectangleGeometry ([System.Windows.Rect]::new(0, 0, $s.ActualWidth, $s.ActualHeight)), $r, $r
    })
    return $c
}
function New-SceneSky {
    $c = New-Object System.Windows.Controls.Canvas
    $c.IsHitTestVisible = $false
    $c.Visibility = 'Collapsed'
    [void]$skyGrid.Children.Add($c)
    return $c
}
function New-SceneBrush([string]$hex) { return New-Object System.Windows.Media.SolidColorBrush (ConvertTo-Color $hex) }
function New-SceneShape($parent, [string]$kind, [double]$w, [double]$h, $fill) {
    $s = New-Object "System.Windows.Shapes.$kind"
    if ($w) { $s.Width = $w; $s.Height = $h }
    if ($fill) { $s.Fill = $(if ($fill -is [string]) { New-SceneBrush $fill } else { $fill }) }
    [void]$parent.Children.Add($s)
    return $s
}
function New-ScenePixels($parent, [string[]]$art, [double]$px, $colors) {
    $c = New-Object System.Windows.Controls.Canvas
    foreach ($k in $colors.Keys) { (New-SceneShape $c Path 0 0 $colors[$k]).Data = New-PixelGeo $art $px ([char]$k) }
    [void]$parent.Children.Add($c)
    return $c
}
function New-Glow([string]$hex, [double]$a) {
    $c = ConvertTo-Color $hex
    return New-Object System.Windows.Media.RadialGradientBrush (
        [System.Windows.Media.Color]::FromArgb([byte](255 * $a), $c.R, $c.G, $c.B)),
        ([System.Windows.Media.Color]::FromArgb(0, $c.R, $c.G, $c.B))
}
function New-Fade([string]$hex, [double]$a) {
    $c = ConvertTo-Color $hex
    return New-Object System.Windows.Media.LinearGradientBrush (
        [System.Windows.Media.Color]::FromArgb([byte](255 * $a), $c.R, $c.G, $c.B)),
        ([System.Windows.Media.Color]::FromArgb(0, $c.R, $c.G, $c.B)), 90
}
function Set-At($el, [double]$x, [double]$y) {
    [System.Windows.Controls.Canvas]::SetLeft($el, $x)
    [System.Windows.Controls.Canvas]::SetTop($el, $y)
}

# The theme's animated scene, if it has one that is loaded and not broken
function Get-SceneId {
    $th = Get-EffectiveThemeId
    $id = $(if ($BuiltInThemes.Contains($th)) { [string]$BuiltInThemes[$th].scene } else { '' })
    if (-not $id -or -not $Scenes.ContainsKey($id) -or $script:Scene.broken[$id]) { return '' }
    return $id
}

# Shows the active scene's layers and hides the others (called on mode changes)
function Sync-Scene {
    $id = $script:Scene.id
    foreach ($k in $Scenes.Keys) {
        $vis = $(if ($k -eq $id) { 'Visible' } else { 'Collapsed' })
        $Scenes[$k].back.Visibility = $vis
        $Scenes[$k].sky.Visibility = $vis
    }
}

function Step-Scene {
    $id = $script:Scene.id
    if (-not $id) { return }
    $script:Scene.tick++
    try { & $Scenes[$id].step $script:Scene.tick } catch {
        # A broken scene turns itself off; the theme's colours stay
        $script:Scene.broken[$id] = $true
        $script:CardSkyMode = ''
        Write-WidgetLog "scene $id" "$($_.Exception.Message)`t$($_.InvocationInfo.PositionMessage -replace '\s+', ' ')"
    }
}

# ---- load the ported modules: the real sky and weather, then each scene ----
# A scene that fails to load is skipped (logged); the rest of the widget is unaffected.
$script:SkyLoadErrors = @()
foreach ($mod in 'sky', 'weather', 'halloween', 'christmas', 'cyberpunk', 'space', 'ocean') {
    try { . ([System.IO.Path]::Combine($script:Root, 'lib', 'ported', "$mod.ps1")) }
    catch {
        $script:SkyLoadErrors += $mod
        Write-WidgetLog "sky $mod" "could not load: $($_.Exception.Message)"
    }
}
$script:RealSkyOk = ($script:SkyLoadErrors -notcontains 'sky') -and ($script:SkyLoadErrors -notcontains 'weather')

# ---- what the focused app's sky row shows ----
$script:CardSkyMode = ''
function Get-CardSkyMode([string]$appId) {
    $sid = Get-SceneId
    if ($sid) { return "scene:$sid" }
    $sc = ([string](Get-AppCfg $appId).scene).ToLower()
    if ($sc -eq 'real') { return $(if ($script:RealSkyOk) { 'real' } else { 'app' }) }
    if ($sc -and $sc -ne 'auto') { return 'app' }
    if ($script:Cfg.skyMode -eq 'app' -or -not $script:RealSkyOk) { return 'app' }
    return 'real'
}

# Called on every animation tick for the focused app (replaces Step-SkyScene)
function Step-CardSky([string]$appId) {
    $mode = Get-CardSkyMode $appId
    if ($mode -ne $script:CardSkyMode) {
        $script:CardSkyMode = $mode
        $script:Scene.id = $(if ($mode -like 'scene:*') { $mode.Substring(6) } else { '' })
        Sync-Scene
        $UI.SkyFx.Visibility     = $(if ($mode -eq 'app')  { 'Visible' } else { 'Collapsed' })
        $UI.RealSkyFx.Visibility = $(if ($mode -eq 'real') { 'Visible' } else { 'Collapsed' })
        switch -Wildcard ($mode) {
            'app'     { $script:SkyState.activeScene = $null; $UI.Sky.ToolTip = $null }   # re-init the app sky (sets its own background)
            'real'    { $UI.Sky.Background = $SkyBrush; $script:Sky.key = ''; try { Update-SkyTip } catch {} }
            'scene:*' { $UI.Sky.Background = $null; $UI.Sky.ToolTip = $null }
        }
    }
    switch -Wildcard ($mode) {
        'app'     { Step-SkyScene $appId }
        'real'    {
            try { Step-Sky } catch {
                $script:RealSkyOk = $false; $script:CardSkyMode = ''
                Write-WidgetLog 'sky' "$($_.Exception.Message)`t$($_.InvocationInfo.PositionMessage -replace '\s+', ' ')"
            }
        }
        'scene:*' { Step-Scene }
    }
}

# Called on the refresh tick: weather in the background while the real sky is showing
function Update-Weather {
    if ($script:CardSkyMode -ne 'real' -or -not $script:Cfg.showSky) { return }
    try {
        Collect-WeatherProbe
        $every = [math]::Max(300, [double]$script:Cfg.weatherIntervalSeconds)
        if ($script:OnlineEnabled -and ((Get-Date) - $script:WxTry).TotalSeconds -ge $every) { Start-WeatherProbe }
    } catch { Write-WidgetLog 'weather' $_.Exception.Message }
}

# Right-click menu > Sky: try any time of day or weather ('' = live)
function Set-SkyPreview([string]$phase, $wxCode) {
    $script:Sky.force = $(if ($phase) { $phase } else { $null })
    $script:Sky.forceWx = $wxCode
    $script:Sky.key = ''
    try { Update-SkyTip } catch {}
}
