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
    $item.Content = $label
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
    if ($st.cmbScene.SelectedItem) { $d.scene = [string]$st.cmbScene.SelectedItem }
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
    $st.cmbScene.SelectedItem = $(if ($st.cmbScene.Items.Contains($d.scene)) { $d.scene } else { 'auto' })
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
    }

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
    $chkNotify.Content    = "Notify me at $([int]$script:Cfg.warnPercent)% and $([int]$script:Cfg.critPercent)% of a real limit"

    # Populate Global Theme
    [void]$cmbTheme.Items.Add('auto')
    foreach ($tk in (Get-AllThemes).Keys) { [void]$cmbTheme.Items.Add($tk) }
    $cmbTheme.SelectedItem = $(if ($cmbTheme.Items.Contains($script:Cfg.theme)) { $script:Cfg.theme } else { 'auto' })

    # Populate Scale
    foreach ($sc in @('0.9', '1.0', '1.15', '1.25', '1.4', '1.6')) { [void]$cmbScale.Items.Add($sc) }
    $curSc = ('{0:0.##}' -f [double]$script:Cfg.scale)
    if (-not $cmbScale.Items.Contains($curSc)) { [void]$cmbScale.Items.Add($curSc) }
    $cmbScale.SelectedItem = $curSc

    # Populate Idle Behavior
    [void]$cmbIdle.Items.Add('dot')
    [void]$cmbIdle.Items.Add('hide')
    $cmbIdle.SelectedItem = $(if ($script:Cfg.idleBehavior -eq 'hide') { 'hide' } else { 'dot' })

    # Populate Scenes
    foreach ($scn in @('auto', 'starry', 'matrix', 'nebula', 'forge', 'ocean', 'cyberpunk')) {
        [void]$cmbScene.Items.Add($scn)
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
        cmbTrayClock = $cmbTrayClock; chkShow = $chkShow
        tabs = [ordered]@{ Look = $sw.FindName('TabLook'); Window = $sw.FindName('TabWindow'); Pets = $sw.FindName('TabPets'); Apps = $sw.FindName('TabApps') }
        pages = @{ Look = $sw.FindName('PageLook'); Window = $sw.FindName('PageWindow'); Pets = $sw.FindName('PagePets'); Apps = $sw.FindName('PageApps') }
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
        $script:Cfg.theme        = [string]$st.cmbTheme.SelectedItem
        $script:Cfg.scale        = [double]$st.cmbScale.SelectedItem
        $script:Cfg.idleBehavior = [string]$st.cmbIdle.SelectedItem
        $script:Cfg.pillOnAutoHide           = [string]$st.cmbAutoHide.SelectedItem.Tag
        $script:Cfg.hideFlyoutOnOutsideClick = [bool]$st.chkOutside.IsChecked
        $script:Cfg.notifyOnLimits           = [bool]$st.chkNotify.IsChecked
        $script:Cfg.pillShowWeekly           = ([string]$st.cmbPillLim.SelectedItem.Tag -eq 'true')
        $script:Cfg.petOrder                 = [string]$st.cmbPetOrder.SelectedItem.Tag
        $script:Cfg.mascotsRestWhenIdle      = [bool]$st.chkRest.IsChecked
        $script:Cfg.opacity                  = [double]$st.cmbOpacity.SelectedItem.Tag
        $script:Cfg.topmost                  = [bool]$st.chkTopmost.IsChecked
        $script:Cfg.trayResetClock           = ([string]$st.cmbTrayClock.SelectedItem.Tag -eq 'true')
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

    $sw.Show()
}
