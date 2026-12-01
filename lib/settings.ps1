# --------------------------------------------------------------- settings ----
# Interactive per-app customization & global settings window (settings.xaml).
#
# Event handlers fire after Show-SettingsDialog has returned, when its local
# variables no longer exist, so everything they need lives in $script:Set.

$script:SettingsWin = $null
$script:Set         = $null

# Headline-number choices per app; apps not listed have one fixed metric
$HeadlineChoices = @{
    claude      = @(@('Session (5h limit)', 'session'), @('Week (all models)', 'week'))
    antigravity = @(@('5h limit', 'session'), @('Weekly limit', 'week'))
}

# ComboBox entry that shows a friendly label but stores a config value in Tag
function New-SettingsChoice([string]$label, [string]$value) {
    $item = New-Object System.Windows.Controls.ComboBoxItem
    $item.Content = (L $label)   # translated (lib/l10n.ps1)
    $item.Tag = $value
    return $item
}
function Select-SettingsChoice($combo, [string]$value) {
    foreach ($it in $combo.Items) { if ([string]$it.Tag -eq $value) { $combo.SelectedItem = $it; return } }
    if ($combo.Items.Count) { $combo.SelectedIndex = 0 }
}

# Copy the fields currently shown into the draft for the app being edited
function Save-SettingsAppDraft {
    $st = $script:Set
    if (-not $st -or -not $st.prevApp -or -not $st.draftApps.Contains($st.prevApp)) { return }
    $d = $st.draftApps[$st.prevApp]
    $d.enabled = [bool]$st.chkEn.IsChecked
    if ($st.cmbSkin.SelectedItem)  { $d.skin  = [string]$st.cmbSkin.SelectedItem }
    if ($st.cmbScene.SelectedItem) { $d.scene = [string]$st.cmbScene.SelectedItem.Tag }
    if ($st.cmbMetric.IsEnabled -and $st.cmbMetric.SelectedItem) { $d.mainMetric = [string]$st.cmbMetric.SelectedItem.Tag }
}

# Switch the per-app fields to another app, keeping edits made to the previous one
function Set-SettingsEditApp([string]$aid) {
    $st = $script:Set
    if (-not $st) { return }
    Save-SettingsAppDraft
    $st.prevApp = $aid
    $d = $st.draftApps[$aid]
    $st.cmbSkin.Items.Clear()
    foreach ($sk in (Get-SkinsForApp $aid).Keys) { [void]$st.cmbSkin.Items.Add($sk) }
    $st.cmbSkin.SelectedItem  = $(if ($st.cmbSkin.Items.Contains($d.skin)) { $d.skin } else { 'classic' })
    Update-SkinCards $aid
    Select-SettingsChoice $st.cmbScene $(if ($d.scene) { $d.scene } else { 'auto' })
    $st.chkEn.IsChecked = [bool]$d.enabled

    $st.cmbMetric.Items.Clear()
    if ($HeadlineChoices.ContainsKey($aid)) {
        foreach ($c in $HeadlineChoices[$aid]) { [void]$st.cmbMetric.Items.Add((New-SettingsChoice $c[0] $c[1])) }
        Select-SettingsChoice $st.cmbMetric $d.mainMetric
        $st.cmbMetric.IsEnabled = $true
    } else {
        [void]$st.cmbMetric.Items.Add((New-SettingsChoice 'Fixed for this app' ''))
        $st.cmbMetric.SelectedIndex = 0
        $st.cmbMetric.IsEnabled = $false
    }
}

# ------------------------------------------------------------ skin cards ----
# A small picture of an app's pet wearing a skin (accessories included), for the skin
# cards on the Apps tab. $armsUp: he raises his arms under the mouse, as in
# clawd-usage-winwidget.
function New-SkinPreview([string]$appId, $skin, [bool]$armsUp = $false, [double]$px = 2.4) {
    $f = @{ feet = 'both'; look = 0; eyes = 'open'; arms = $(if ($armsUp) { 'up' } else { 'down' }); flip = $false
            lift = 0.0; off = 0; x = 0; facing = ''; poof = ''; shadow = ''; soul = 0.0; soulT = 0; dig = 0; spray = 0 }
    $g = Build-MascotGrid $appId $f 0
    $pal = $MascotPalettes[$appId]; if (-not $pal) { $pal = $MascotPalettes['claude'] }
    $minY = 0
    foreach ($l in @($skin.layers)) { foreach ($pt in $l.px) { if ([int]$pt[1] -lt $minY) { $minY = [int]$pt[1] } } }
    $top = -$minY                                   # room above the head for hats
    $cv = New-Object System.Windows.Controls.Canvas
    $cv.Width = 18 * $px; $cv.Height = (12 + $top) * $px
    $cv.IsHitTestVisible = $false
    $fills = @{ 1 = $(if ($skin.body) { $skin.body } else { $pal.body }); 2 = $(if ($skin.visor) { $skin.visor } else { $pal.visor })
                3 = $(if ($skin.eyes) { $skin.eyes } else { $pal.eyes });  4 = $(if ($skin.accent) { $skin.accent } else { $pal.accent }) }
    $groups = @{}
    for ($y = 0; $y -lt 12; $y++) {
        for ($x = 0; $x -lt 18; $x++) {
            $c = $g[$x, $y]
            if (-not $c) { continue }
            if (-not $groups[$c]) { $groups[$c] = New-Object System.Windows.Media.GeometryGroup }
            $groups[$c].Children.Add([System.Windows.Media.RectangleGeometry]::new([System.Windows.Rect]::new($x * $px, ($y + $top) * $px, $px, $px)))
        }
    }
    foreach ($c in 1, 2, 3, 4) {
        if (-not $groups[$c]) { continue }
        $p = New-Object System.Windows.Shapes.Path; $p.Data = $groups[$c]; $p.Fill = New-WpfBrush $fills[$c]
        [void]$cv.Children.Add($p)
    }
    foreach ($l in @($skin.layers)) {
        $lg = New-Object System.Windows.Media.GeometryGroup
        foreach ($pt in $l.px) {
            $x = [int]$pt[0]; $y = [int]$pt[1] + $top
            if ($x -lt 0 -or $x -ge 18 -or $y -lt 0) { continue }
            $lg.Children.Add([System.Windows.Media.RectangleGeometry]::new([System.Windows.Rect]::new($x * $px, $y * $px, $px, $px)))
        }
        $p = New-Object System.Windows.Shapes.Path; $p.Data = $lg; $p.Fill = New-WpfBrush $l.color
        [void]$cv.Children.Add($p)
    }
    return $cv
}

# Rebuild the skin cards for the app being edited; the selected one is outlined
function Update-SkinCards([string]$aid) {
    $st = $script:Set
    if (-not $st -or -not $st.skinCards) { return }
    $wrap = $st.skinCards
    $wrap.Children.Clear()
    $sel = [string]$st.cmbSkin.SelectedItem
    $skins = Get-SkinsForApp $aid
    foreach ($id in @($skins.Keys)) {
        $sk = $skins[$id]
        $card = New-Object System.Windows.Controls.Border
        $card.Width = 66; $card.Height = 70; $card.Margin = '0,0,6,6'; $card.CornerRadius = 6
        $card.Cursor = [System.Windows.Input.Cursors]::Hand
        $card.Background = New-WpfBrush $(if ($id -eq $sel) { '#2660A5FA' } else { '#0FFFFFFF' })
        $card.BorderBrush = New-WpfBrush $(if ($id -eq $sel) { '#FF60A5FA' } else { '#1FFFFFFF' })
        $card.BorderThickness = '1'
        $card.ToolTip = [string]$sk.name
        $card.Tag = @{ id = $id; app = $aid }
        $stack = New-Object System.Windows.Controls.StackPanel
        $stack.VerticalAlignment = 'Center'
        $pic = New-Object System.Windows.Controls.Border
        $pic.Height = 44; $pic.Child = (New-SkinPreview $aid $sk); $pic.Child.HorizontalAlignment = 'Center'; $pic.Child.VerticalAlignment = 'Bottom'
        $name = New-Object System.Windows.Controls.TextBlock
        $name.Text = [string]$sk.name; $name.FontSize = 9; $name.TextAlignment = 'Center'; $name.TextTrimming = 'CharacterEllipsis'
        $name.Foreground = New-WpfBrush $(if ($id -eq $sel) { '#FFFFFFFF' } else { '#FFA1A1AA' }); $name.Margin = '3,3,3,0'
        [void]$stack.Children.Add($pic); [void]$stack.Children.Add($name)
        $card.Child = $stack
        $card.add_MouseEnter({ param($s, $e) $t = $s.Tag; $s.Child.Children[0].Child = (New-SkinPreview $t.app (Get-SkinsForApp $t.app)[$t.id] $true) })
        $card.add_MouseLeave({ param($s, $e) $t = $s.Tag; $s.Child.Children[0].Child = (New-SkinPreview $t.app (Get-SkinsForApp $t.app)[$t.id] $false) })
        $card.add_MouseLeftButtonUp({
            param($s, $e)
            $st2 = $script:Set; if (-not $st2) { return }
            $st2.cmbSkin.SelectedItem = [string]$s.Tag.id
            Update-SkinCards ([string]$s.Tag.app)
        })
        [void]$wrap.Children.Add($card)
    }
    # Last card: your own skins (opens the folder; new .txt files show up within seconds)
    $own = New-Object System.Windows.Controls.Border
    $own.Width = 66; $own.Height = 70; $own.Margin = '0,0,6,6'; $own.CornerRadius = 6; $own.Cursor = [System.Windows.Input.Cursors]::Hand
    $own.Background = New-WpfBrush '#0FFFFFFF'; $own.BorderBrush = New-WpfBrush '#1FFFFFFF'; $own.BorderThickness = '1'
    $own.ToolTip = 'Add your own: put a .txt skin in the skins folder'
    $ot = New-Object System.Windows.Controls.TextBlock
    $ot.Text = "+`n$(L 'Your own')"; $ot.TextAlignment = 'Center'; $ot.VerticalAlignment = 'Center'; $ot.FontSize = 10; $ot.Foreground = New-WpfBrush '#FFA1A1AA'
    $own.Child = $ot
    $own.add_MouseLeftButtonUp({ Start-Process explorer.exe -ArgumentList "`"$([System.IO.Path]::Combine($script:Root, 'skins'))`"" })
    [void]$wrap.Children.Add($own)
}

# Accent presets (label, #RRGGBB); '' = the theme's own colours
$AccentPresets = @(
    @('Theme default', ''), @('Pink', '#F472B6'), @('Sky blue', '#60A5FA'), @('Mint', '#34D399'),
    @('Amber', '#FBBF24'), @('Violet', '#A78BFA'), @('Coral', '#F87171')
)

# Show one tab's page; the active tab is white and underlined. Remembered while the widget runs.
$script:SettingsLastTab = 'Look'
function Select-SettingsTab([string]$name) {
    $st = $script:Set
    if (-not $st -or -not $st.pages.ContainsKey($name)) { return }
    foreach ($tn in @($st.tabs.Keys)) {
        $on = ($tn -eq $name)
        $st.pages[$tn].Visibility = $(if ($on) { 'Visible' } else { 'Collapsed' })
        $st.tabs[$tn].Foreground = New-WpfBrush $(if ($on) { '#FFFFFFFF' } else { '#FF8B8B94' })
        # Assigned directly: $(...) would unroll the decoration collection and break the assignment
        if ($on) { $st.tabs[$tn].TextDecorations = [System.Windows.TextDecorations]::Underline }
        else     { $st.tabs[$tn].TextDecorations = $null }
    }
    $script:SettingsLastTab = $name
    # Claude Code's own settings are read fresh each time the tab opens (the file may have changed)
    if ($name -eq 'Claude' -and (Get-Command Build-ClaudeCodePage -ErrorAction SilentlyContinue)) { Build-ClaudeCodePage $st.pages.Claude }
}

function Show-SettingsDialog {
    if ($script:SettingsWin -and $script:SettingsWin.IsVisible) {
        $script:SettingsWin.Activate()
        return
    }
    [xml]$sXml = [System.IO.File]::ReadAllText((Join-Path $script:Root 'settings.xaml'), [System.Text.Encoding]::UTF8)
    $sw = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $sXml))
    $script:SettingsWin = $sw

    $btnClose = $sw.FindName('BtnCloseSettings')
    $cmbPillStyle = $sw.FindName('CmbPillStyle')
    $cmbTheme = $sw.FindName('CmbTheme')
    $cmbScale = $sw.FindName('CmbScale')
    $cmbIdle  = $sw.FindName('CmbIdle')
    $cmbApp   = $sw.FindName('CmbApp')
    $cmbSkin  = $sw.FindName('CmbSkin')
    $cmbScene = $sw.FindName('CmbScene')
    $chkEn    = $sw.FindName('ChkAppEnabled')
    $btnSkins = $sw.FindName('BtnOpenSkins')
    $btnSave  = $sw.FindName('BtnSaveSettings')
    $cmbAutoHide  = $sw.FindName('CmbAutoHide')
    $chkOutside   = $sw.FindName('ChkOutsideClick')
    $chkNotify    = $sw.FindName('ChkNotify')
    $cmbMetric    = $sw.FindName('CmbMetric')
    $cmbPillLim   = $sw.FindName('CmbPillLimits')
    $cmbPetOrder  = $sw.FindName('CmbPetOrder')
    $chkRest      = $sw.FindName('ChkRest')
    $cmbAccent    = $sw.FindName('CmbAccent')
    $txtAccent    = $sw.FindName('TxtAccent')
    $cmbOpacity   = $sw.FindName('CmbOpacity')
    $chkTopmost   = $sw.FindName('ChkTopmost')
    $cmbTrayClock = $sw.FindName('CmbTrayClock')
    $chkShow = @{
        showMascot   = $sw.FindName('ChkShowMascot')
        showSky      = $sw.FindName('ChkShowSky')
        showSessions = $sw.FindName('ChkShowSessions')
        showStats    = $sw.FindName('ChkShowStats')
        showStatus   = $sw.FindName('ChkShowStatus')
        showHistory  = $sw.FindName('ChkShowHistory')
        showAccount  = $sw.FindName('ChkShowAccount')
        checkWidgetUpdates = $sw.FindName('ChkWidgetUpdates')
        # Clawd tab (the panel)
        showChat = $sw.FindName('ChkShowChat'); showReminders = $sw.FindName('ChkShowReminders')
        showTasks = $sw.FindName('ChkShowTasks'); showActions = $sw.FindName('ChkShowActions')
        showLists = $sw.FindName('ChkShowLists'); showAdvisor = $sw.FindName('ChkShowAdvisor')
        chatCompact = $sw.FindName('ChkChatCompact'); chatBypass = $sw.FindName('ChkChatBypass')
        clawdSession = $sw.FindName('ChkClawdSession')
    }
    $cmbChatModel = $sw.FindName('CmbChatModel')
    foreach ($cm in @(@('Sonnet', 'sonnet'), @('Opus', 'opus'), @('Haiku', 'haiku'), @('Fable', 'fable'))) { [void]$cmbChatModel.Items.Add((New-SettingsChoice $cm[0] $cm[1])) }
    Select-SettingsChoice $cmbChatModel ([string]$script:Cfg.chatModel)
    $sw.FindName('BtnAdvisorNow').add_Click({ if (Get-Command Start-AdvisorScan -ErrorAction SilentlyContinue) { Start-AdvisorScan; if ($advWin) { Show-Panel } } })
    if (-not $script:PanelOk) { $sw.FindName('TabClawd').Visibility = 'Collapsed' }

    # Accent colour: theme default, presets, or your own #RRGGBB
    foreach ($a in $AccentPresets) { [void]$cmbAccent.Items.Add((New-SettingsChoice $a[0] $a[1])) }
    [void]$cmbAccent.Items.Add((New-SettingsChoice 'Custom' 'custom'))
    $curAccent = [string]$script:Cfg.accent
    $preset = @($AccentPresets | Where-Object { $_[1] -eq $curAccent })
    if (-not $curAccent) { Select-SettingsChoice $cmbAccent '' }
    elseif ($preset.Count) { Select-SettingsChoice $cmbAccent $curAccent }
    else { Select-SettingsChoice $cmbAccent 'custom' }
    $txtAccent.Text = $curAccent
    $txtAccent.IsEnabled = ([string]$cmbAccent.SelectedItem.Tag -eq 'custom')
    $cmbAccent.add_SelectionChanged({
        $st = $script:Set; if (-not $st) { return }
        $tag = [string]$st.cmbAccent.SelectedItem.Tag
        $st.txtAccent.IsEnabled = ($tag -eq 'custom')
        if ($tag -ne 'custom') { $st.txtAccent.Text = $tag }
    })

    # Window
    foreach ($op in 100, 95, 90, 85, 80, 70, 60) { [void]$cmbOpacity.Items.Add((New-SettingsChoice "$op%" ([string]($op / 100.0)))) }
    $curOp = [string]([math]::Round([double]$script:Cfg.opacity, 2))
    if (-not @($cmbOpacity.Items | Where-Object { $_.Tag -eq $curOp }).Count) { [void]$cmbOpacity.Items.Add((New-SettingsChoice "$([int]([double]$curOp * 100))%" $curOp)) }
    Select-SettingsChoice $cmbOpacity $curOp
    $chkTopmost.IsChecked = [bool]$script:Cfg.topmost
    [void]$cmbTrayClock.Items.Add((New-SettingsChoice 'as a countdown' 'false'))
    [void]$cmbTrayClock.Items.Add((New-SettingsChoice 'as clock times' 'true'))
    Select-SettingsChoice $cmbTrayClock $(if ($script:Cfg.trayResetClock) { 'true' } else { 'false' })
    foreach ($k in $chkShow.Keys) { $chkShow[$k].IsChecked = [bool]$script:Cfg[$k] }

    # Taskbar Pill Style (#5 default, plus #1, #3, #4)
    [void]$cmbPillStyle.Items.Add((New-SettingsChoice 'Mini Mascot Terrarium (#5)' 'terrarium'))
    [void]$cmbPillStyle.Items.Add((New-SettingsChoice 'Mini Mascots + Dual Bars (#1)' 'mascot-bars'))
    [void]$cmbPillStyle.Items.Add((New-SettingsChoice 'Concentric Dual Rings (#3)' 'rings'))
    [void]$cmbPillStyle.Items.Add((New-SettingsChoice 'Frosted Glow Capsules (#4)' 'capsules'))
    Select-SettingsChoice $cmbPillStyle ([string]$script:Cfg.pillStyle)

    # Behaviour
    [void]$cmbAutoHide.Items.Add((New-SettingsChoice 'Hide with taskbar' 'follow'))
    [void]$cmbAutoHide.Items.Add((New-SettingsChoice 'Always visible' 'float'))
    Select-SettingsChoice $cmbAutoHide $(if ($script:Cfg.pillOnAutoHide -eq 'float') { 'float' } else { 'follow' })
    [void]$cmbPillLim.Items.Add((New-SettingsChoice '5-hour usage only' 'false'))
    [void]$cmbPillLim.Items.Add((New-SettingsChoice '5-hour + weekly' 'true'))
    Select-SettingsChoice $cmbPillLim $(if ($script:Cfg.pillShowWeekly) { 'true' } else { 'false' })
    [void]$cmbPetOrder.Items.Add((New-SettingsChoice 'Animations in order' 'cycle'))
    [void]$cmbPetOrder.Items.Add((New-SettingsChoice 'A random animation' 'random'))
    Select-SettingsChoice $cmbPetOrder $(if ($script:Cfg.petOrder -eq 'random') { 'random' } else { 'cycle' })
    $chkRest.IsChecked    = [bool]$script:Cfg.mascotsRestWhenIdle
    $chkOutside.IsChecked = [bool]$script:Cfg.hideFlyoutOnOutsideClick
    $chkNotify.IsChecked  = [bool]$script:Cfg.notifyOnLimits
    $chkNotify.Content    = Lf 'Notify me at {0}% and {1}% of a real limit' ([int]$script:Cfg.warnPercent) ([int]$script:Cfg.critPercent)

    # Themes, labelled (and translated); custom themes from themes\*.json keep their file name
    $ThemeLabels = @{ auto = 'Per-app colours'; season = 'By season'; classic = 'Classic'; oled = 'OLED black'; midnight = 'Midnight'
                      mocha = 'Mocha'; forest = 'Forest'; space = 'Space'; ocean = 'Ocean'; cyberpunk = 'Cyberpunk'
                      halloween = 'Halloween'; christmas = 'Christmas' }
    foreach ($tk in @('auto', 'season') + @((Get-AllThemes).Keys)) {
        [void]$cmbTheme.Items.Add((New-SettingsChoice $(if ($ThemeLabels[$tk]) { $ThemeLabels[$tk] } else { $tk }) $tk))
    }

    # Sky: real sky + weather, or each app's own sky
    $cmbSkyMode = $sw.FindName('CmbSkyMode')
    [void]$cmbSkyMode.Items.Add((New-SettingsChoice 'Real sky and live weather' 'real'))
    [void]$cmbSkyMode.Items.Add((New-SettingsChoice "Each app's own sky" 'app'))
    Select-SettingsChoice $cmbSkyMode $(if ($script:Cfg.skyMode -eq 'app') { 'app' } else { 'real' })
    Select-SettingsChoice $cmbTheme ([string]$script:Cfg.theme)

    # Language (the original's key; the panel, sky and Claude Code tab follow it too)
    $cmbLang = $sw.FindName('CmbLanguage')
    foreach ($lg in @(@('English', 'en'), @('Русский', 'ru'), @('Français', 'fr'), @('Português (Brasil)', 'pt-BR'), @('Español', 'es'))) {
        $li = New-Object System.Windows.Controls.ComboBoxItem; $li.Content = $lg[0]; $li.Tag = $lg[1]
        [void]$cmbLang.Items.Add($li)
    }
    Select-SettingsChoice $cmbLang (Get-Lang)

    # Populate Scale
    foreach ($sc in @('0.9', '1.0', '1.15', '1.25', '1.4', '1.6')) { [void]$cmbScale.Items.Add($sc) }
    $curSc = ('{0:0.##}' -f [double]$script:Cfg.scale)
    if (-not $cmbScale.Items.Contains($curSc)) { [void]$cmbScale.Items.Add($curSc) }
    $cmbScale.SelectedItem = $curSc

    # Populate Idle Behavior
    [void]$cmbIdle.Items.Add((New-SettingsChoice 'Show a small dot' 'dot'))
    [void]$cmbIdle.Items.Add((New-SettingsChoice 'Hide the pill' 'hide'))
    Select-SettingsChoice $cmbIdle $(if ($script:Cfg.idleBehavior -eq 'hide') { 'hide' } else { 'dot' })

    # Sky scenes per app
    foreach ($scn in @(@('Like the Sky setting', 'auto'), @('Real sky and weather', 'real'), @('Starry night', 'starry'), @('Matrix rain', 'matrix'),
                       @('Nebula', 'nebula'), @('Forge embers', 'forge'), @('Deep sea', 'ocean'), @('Neon horizon', 'cyberpunk'))) {
        [void]$cmbScene.Items.Add((New-SettingsChoice $scn[0] $scn[1]))
    }

    # Working copy of per-app settings while editing
    $draftApps = [ordered]@{}
    foreach ($id in $script:Providers.Keys) {
        $ac = Get-AppCfg $id
        $draftApps[$id] = @{
            enabled = $(if ($null -ne $ac.enabled) { [bool]$ac.enabled } else { $true })
            skin    = $(if ($ac.skin)  { [string]$ac.skin }  else { 'classic' })
            scene   = $(if ($ac.scene) { [string]$ac.scene } else { 'auto' })
            mainMetric = [string]$ac.mainMetric
        }
        [void]$cmbApp.Items.Add($id)
    }

    $script:Set = @{
        sw = $sw; draftApps = $draftApps; prevApp = $null
        cmbPillStyle = $cmbPillStyle; cmbTheme = $cmbTheme; cmbScale = $cmbScale; cmbIdle = $cmbIdle
        cmbApp = $cmbApp; cmbSkin = $cmbSkin; cmbScene = $cmbScene; chkEn = $chkEn
        cmbAutoHide = $cmbAutoHide; chkOutside = $chkOutside
        chkNotify = $chkNotify; cmbMetric = $cmbMetric
        cmbPillLim = $cmbPillLim; cmbPetOrder = $cmbPetOrder; chkRest = $chkRest
        cmbAccent = $cmbAccent; txtAccent = $txtAccent; cmbOpacity = $cmbOpacity; chkTopmost = $chkTopmost
        cmbTrayClock = $cmbTrayClock; chkShow = $chkShow; cmbSkyMode = $cmbSkyMode; cmbChatModel = $cmbChatModel; cmbLang = $cmbLang; skinCards = $sw.FindName('SkinCards')
        tabs = [ordered]@{ Look = $sw.FindName('TabLook'); Window = $sw.FindName('TabWindow'); Pets = $sw.FindName('TabPets'); Apps = $sw.FindName('TabApps'); Clawd = $sw.FindName('TabClawd'); Claude = $sw.FindName('TabClaude') }
        pages = @{ Look = $sw.FindName('PageLook'); Window = $sw.FindName('PageWindow'); Pets = $sw.FindName('PagePets'); Apps = $sw.FindName('PageApps'); Clawd = $sw.FindName('PageClawd'); Claude = $sw.FindName('PageClaude') }
    }

    # Tabs: the page name travels in Tag (handlers can't see this function's locals)
    foreach ($tn in @($script:Set.tabs.Keys)) {
        $script:Set.tabs[$tn].Tag = $tn
        $script:Set.tabs[$tn].add_MouseLeftButtonUp({ param($sender, $e) Select-SettingsTab ([string]$sender.Tag) })
    }
    Select-SettingsTab $(if ($script:SettingsLastTab) { $script:SettingsLastTab } else { 'Look' })

    $sw.FindName('LblCredit').add_MouseLeftButtonUp({ Start-Process 'https://github.com/Enhed/clawd-usage-winwidget' })

    $cmbApp.add_SelectionChanged({
        if ($script:Set -and $script:Set.cmbApp.SelectedItem) {
            Set-SettingsEditApp ([string]$script:Set.cmbApp.SelectedItem)
        }
    })
    $cmbApp.SelectedItem = $(if ($script:FocusedApp -and $cmbApp.Items.Contains($script:FocusedApp)) { $script:FocusedApp } else { 'claude' })

    $btnSkins.add_Click({
        $sDir = [System.IO.Path]::Combine($script:Root, 'skins')
        Start-Process explorer.exe -ArgumentList "`"$sDir`""
    })

    $btnClose.add_MouseLeftButtonUp({ if ($script:Set) { $script:Set.sw.Close() } })

    $btnSave.add_Click({
        $st = $script:Set
        if (-not $st) { return }
        Save-SettingsAppDraft
        if ($st.cmbPillStyle.SelectedItem) { $script:Cfg.pillStyle = [string]$st.cmbPillStyle.SelectedItem.Tag }
        $script:Cfg.theme        = [string]$st.cmbTheme.SelectedItem.Tag
        $script:Cfg.scale        = [double]$st.cmbScale.SelectedItem
        $script:Cfg.idleBehavior = [string]$st.cmbIdle.SelectedItem.Tag
        $script:Cfg.pillOnAutoHide           = [string]$st.cmbAutoHide.SelectedItem.Tag
        $script:Cfg.hideFlyoutOnOutsideClick = [bool]$st.chkOutside.IsChecked
        $script:Cfg.notifyOnLimits           = [bool]$st.chkNotify.IsChecked
        $script:Cfg.pillShowWeekly           = ([string]$st.cmbPillLim.SelectedItem.Tag -eq 'true')
        $script:Cfg.petOrder                 = [string]$st.cmbPetOrder.SelectedItem.Tag
        $script:Cfg.mascotsRestWhenIdle      = [bool]$st.chkRest.IsChecked
        $script:Cfg.opacity                  = [double]$st.cmbOpacity.SelectedItem.Tag
        $script:Cfg.topmost                  = [bool]$st.chkTopmost.IsChecked
        $script:Cfg.trayResetClock           = ([string]$st.cmbTrayClock.SelectedItem.Tag -eq 'true')
        $script:Cfg.skyMode                  = [string]$st.cmbSkyMode.SelectedItem.Tag
        if ($st.cmbChatModel.SelectedItem) { $script:Cfg.chatModel = [string]$st.cmbChatModel.SelectedItem.Tag }
        if ($st.cmbLang.SelectedItem -and [string]$st.cmbLang.SelectedItem.Tag -ne (Get-Lang)) {
            $script:Cfg.language = [string]$st.cmbLang.SelectedItem.Tag
            Convert-UiLanguage $win; Convert-UiLanguage $pillWin; Convert-TrayMenuLanguage   # the card and pill follow at once
        }
        $script:CardSkyMode = ''   # re-pick the sky row (theme or sky mode may have changed)
        foreach ($k in $st.chkShow.Keys) { $script:Cfg[$k] = [bool]$st.chkShow[$k].IsChecked }
        $acc = ([string]$st.txtAccent.Text).Trim()
        if ($acc -and $acc -notmatch '^#') { $acc = "#$acc" }
        $script:Cfg.accent = $(if ($acc -match '^#([0-9A-Fa-f]{6})$') { $acc.ToUpper() } else { $null })   # anything else: theme default
        foreach ($aid in $st.draftApps.Keys) {
            if (-not $script:Cfg.apps.Contains($aid)) { $script:Cfg.apps[$aid] = [ordered]@{} }
            $script:Cfg.apps[$aid].enabled = $st.draftApps[$aid].enabled
            $script:Cfg.apps[$aid].skin    = $st.draftApps[$aid].skin
            $script:Cfg.apps[$aid].scene   = $st.draftApps[$aid].scene
            if ($st.draftApps[$aid].mainMetric) { $script:Cfg.apps[$aid].mainMetric = $st.draftApps[$aid].mainMetric }
        }
        $script:LastTrayKey = ''   # re-dock the pill under the new auto-hide mode
        Update-AllProviders        # headline metric changes take effect immediately
        Save-Config $script:Cfg
        Apply-WindowPrefs
        Sync-WidgetUI
        $st.sw.Close()
    })

    $sw.add_MouseLeftButtonDown({
        param($s, $e)
        if ($script:Set -and $e.OriginalSource -is [System.Windows.Controls.Border]) {
            try { $script:Set.sw.DragMove() } catch {}
        }
    })
    $sw.add_Closed({ $script:Set = $null })

    Convert-UiLanguage $sw   # the XAML is in English; translate it to the chosen language
    $sw.Show()
}
