# UI interaction tests. Dot-sourced by widget.ps1 in smoke mode (AIW_UI_TESTS), so they
# drive the real windows and handlers. Each failure is logged, which fails tools\smoke.ps1.
# Mouse events are raised the way WPF delivers real input: MouseDown/MouseUp bubble, and
# each element on the way turns them into its own MouseLeftButtonDown/Up.

$refreshTimer.Stop(); $animTimer.Stop()
$script:UiFails = 0

function Assert-Ui([string]$name, [scriptblock]$act, [scriptblock]$check) {
    try {
        & $act
        if (-not (& $check)) { $script:UiFails++; Write-WidgetLog 'uitest' "FAIL $name (no effect)" }
    } catch {
        $script:UiFails++
        Write-WidgetLog 'uitest' "FAIL $name : $($_.Exception.Message) $($_.InvocationInfo.PositionMessage -replace '\s+', ' ')"
    }
}
function Send-MouseClick($el, [switch]$Right) {
    $btn = $(if ($Right) { [System.Windows.Input.MouseButton]::Right } else { [System.Windows.Input.MouseButton]::Left })
    foreach ($ev in @([System.Windows.UIElement]::MouseDownEvent, [System.Windows.UIElement]::MouseUpEvent)) {
        $a = New-Object System.Windows.Input.MouseButtonEventArgs ([System.Windows.Input.Mouse]::PrimaryDevice), 0, $btn
        $a.RoutedEvent = $ev
        $el.RaiseEvent($a)
    }
}
function Send-ButtonClick($el) { $el.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Send-MenuClick($el)   { $el.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.MenuItem]::ClickEvent))) }

# Two active apps so the pill chips and card tabs exist
$script:Snapshots['claude'].active = $true
$script:Snapshots['codex'].active  = $true
$script:PinnedIdleApp = $null; $script:FocusedApp = 'claude'; $script:FlyoutOpen = $true
$win.Show(); Sync-WidgetUI; $win.UpdateLayout()

# ---- Settings window
Assert-Ui 'settings: open' { Show-SettingsDialog } { $script:Set -and $script:SettingsWin.IsVisible }
Assert-Ui 'settings: headline choice enabled for claude' { $script:Set.cmbApp.SelectedItem = 'claude' } { $script:Set.cmbMetric.IsEnabled -and $script:Set.cmbMetric.Items.Count -eq 2 }
Assert-Ui 'settings: headline fixed for codex' { $script:Set.cmbApp.SelectedItem = 'codex' } { $script:Set.prevApp -eq 'codex' -and -not $script:Set.cmbMetric.IsEnabled }
Assert-Ui 'settings: close (x)' { Send-MouseClick ($script:SettingsWin.FindName('BtnCloseSettings')) } { -not $script:SettingsWin.IsVisible -and -not $script:Set }
Assert-Ui 'settings: save writes behaviour options' {
    Show-SettingsDialog
    $script:Set.chkNotify.IsChecked = $false
    Select-SettingsChoice $script:Set.cmbAutoHide 'float'
    Select-SettingsChoice $script:Set.cmbPillStyle 'rings'
    $script:Set.cmbApp.SelectedItem = 'claude'
    Select-SettingsChoice $script:Set.cmbMetric 'week'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} { -not $script:SettingsWin.IsVisible -and -not $script:Cfg.notifyOnLimits -and $script:Cfg.pillOnAutoHide -eq 'float' -and $script:Cfg.pillStyle -eq 'rings' -and (Get-AppCfg 'claude').mainMetric -eq 'week' }
$script:Cfg.notifyOnLimits = $true; $script:Cfg.pillOnAutoHide = 'follow'; $script:Cfg.pillStyle = 'terrarium'; (Get-AppCfg 'claude').mainMetric = 'session'

# ---- Pill, card tabs, idle peek
$script:Snapshots['claude'].active = $true; $script:Snapshots['codex'].active = $true
$script:FlyoutOpen = $true; $script:FocusedApp = 'claude'; Sync-WidgetUI
$chips = @($PillUI.PillItems.Children | Where-Object { $_.Tag })
Assert-Ui 'pill chip click switches app' { Send-MouseClick $chips[1] } { $script:FocusedApp -eq $chips[1].Tag }
$tabs = @($UI.ActiveTabsPanel.Children)
Assert-Ui 'card tab click switches app' { Send-MouseClick $tabs[0] } { $script:FocusedApp -eq $tabs[0].Tag }
$idle = @($UI.IdlePeekList.Children | Where-Object { $_.Tag })
if ($idle) { Assert-Ui 'idle peek click pins app' { Send-MouseClick $idle[0] } { $script:PinnedIdleApp -eq $idle[0].Tag -and $script:FocusedApp -eq $idle[0].Tag } }

# ---- All 4 Pill Styles + Second Limit + Strict Terrarium Lane Bounds
function Get-ElementTexts($rootEl) {
    $list = @()
    if (-not $rootEl) { return $list }
    if ($rootEl -is [System.Windows.Controls.TextBlock]) { $list += $rootEl.Text }
    $count = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($rootEl)
    for ($i = 0; $i -lt $count; $i++) {
        $list += Get-ElementTexts ([System.Windows.Media.VisualTreeHelper]::GetChild($rootEl, $i))
    }
    return $list
}

# The pill shows only the 5-hour usage, never the weekly one (even when the card's headline is weekly)
$script:Snapshots['claude'].pct   = 79    # e.g. headline set to "week"
$script:Snapshots['claude'].pct5h = 42
$script:Snapshots['claude'].pct2  = 42
$script:Snapshots['claude'].pctWeek = 79
$script:Snapshots['claude'].isEstimate = $false
$script:Cfg.pillShowWeekly = $false

foreach ($ps in @('terrarium', 'mascot-bars', 'rings', 'capsules')) {
    $styleUnderTest = $ps
    Assert-Ui "pill style '$styleUnderTest' renders 5h usage only" {
        $script:Cfg.pillStyle = $styleUnderTest
        Build-TaskbarPill (Get-ActiveSnapshots)
        $pillWin.UpdateLayout()
        Step-TaskbarPill
    } {
        $clChip = @($PillUI.PillItems.Children | Where-Object { $_.Tag -eq 'claude' })[0]
        $allTxt = (Get-ElementTexts $clChip) -join ' '
        $clChip -and ($allTxt -match '42%') -and ($allTxt -notmatch '79')
    }
}

foreach ($ps in @('terrarium', 'rings')) {
    $styleUnderTest = $ps
    Assert-Ui "pill style '$styleUnderTest' adds weekly when switched on" {
        $script:Cfg.pillShowWeekly = $true
        $script:Cfg.pillStyle = $styleUnderTest
        Build-TaskbarPill (Get-ActiveSnapshots)
    } {
        $clChip = @($PillUI.PillItems.Children | Where-Object { $_.Tag -eq 'claude' })[0]
        $allTxt = (Get-ElementTexts $clChip) -join ' '
        ($allTxt -match '42%') -and ($allTxt -match '79%')
    }
}
$script:Cfg.pillShowWeekly = $false

Assert-Ui 'settings: save writes pill / petting / rest options' {
    Show-SettingsDialog
    Select-SettingsChoice $script:Set.cmbPillLim 'true'
    Select-SettingsChoice $script:Set.cmbPetOrder 'random'
    $script:Set.chkRest.IsChecked = $false
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} { $script:Cfg.pillShowWeekly -and $script:Cfg.petOrder -eq 'random' -and -not $script:Cfg.mascotsRestWhenIdle }
Assert-Ui 'settings: reopening shows the saved choices' { Show-SettingsDialog } {
    [string]$script:Set.cmbPillLim.SelectedItem.Tag -eq 'true' -and [string]$script:Set.cmbPetOrder.SelectedItem.Tag -eq 'random' -and -not $script:Set.chkRest.IsChecked
}
$script:Set.sw.Close()
$script:Cfg.pillShowWeekly = $false; $script:Cfg.petOrder = 'cycle'; $script:Cfg.mascotsRestWhenIdle = $true

# ---- Tabbed Settings: tabs switch pages; new Window/Look options save and apply
Assert-Ui 'settings: tabs switch pages' {
    Show-SettingsDialog
    Select-SettingsTab 'Window'
} { $script:Set.pages['Window'].Visibility -eq 'Visible' -and $script:Set.pages['Look'].Visibility -eq 'Collapsed' }
Assert-Ui 'settings: clicking a tab opens its page' {
    Send-MouseClick $script:Set.tabs['Apps']
} { $script:Set.pages['Apps'].Visibility -eq 'Visible' -and $script:Set.pages['Window'].Visibility -eq 'Collapsed' }
Assert-Ui 'settings: window options and accent save and apply' {
    Select-SettingsChoice $script:Set.cmbOpacity '0.9'
    $script:Set.chkTopmost.IsChecked = $false
    Select-SettingsChoice $script:Set.cmbTrayClock 'true'
    $script:Set.chkShow['showMascot'].IsChecked = $false
    Select-SettingsChoice $script:Set.cmbAccent 'custom'
    $script:Set.txtAccent.Text = 'f472b6'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} {
    $script:Cfg.opacity -eq 0.9 -and -not $script:Cfg.topmost -and $script:Cfg.trayResetClock -and
    -not $script:Cfg.showMascot -and $UI.MascotArea.Visibility -eq 'Collapsed' -and $script:Cfg.accent -eq '#F472B6' -and
    $win.Opacity -eq 0.9
}
Assert-Ui 'settings: a bad accent falls back to the theme' {
    Show-SettingsDialog
    Select-SettingsChoice $script:Set.cmbAccent 'custom'
    $script:Set.txtAccent.Text = 'not a colour'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} { $null -eq $script:Cfg.accent }
Assert-Ui 'tray tooltip: clock time or countdown' {
    $script:TipSnap = @{ title = 'CLAUDE USAGE'; displayNum = '42'; displayUnit = '%'; modelBadge = 'OPUS'; resetAt = (Get-Date).Date.AddDays(1).AddHours(1) }
    $script:Cfg.trayResetClock = $true;  $script:TipClock = Get-TrayTooltip $script:TipSnap
    $script:Cfg.trayResetClock = $false; $script:TipCount = Get-TrayTooltip $script:TipSnap
} { $script:TipClock -like 'Claude: 42% (OPUS) · resets tmrw 01:00' -and $script:TipCount -like 'Claude: 42% (OPUS) · resets in *' }
$script:Cfg.opacity = 0.98; $script:Cfg.topmost = $true; $script:Cfg.showMascot = $true; $script:Cfg.accent = $null
Apply-WindowPrefs

Assert-Ui 'terrarium: pets stay strictly inside their own lane' {
    $script:Cfg.pillStyle = 'terrarium'
    Build-TaskbarPill (Get-ActiveSnapshots)
    for ($step = 0; $step -lt 120; $step++) { Step-TaskbarPill }
} {
    $ok = $true
    foreach ($el in $script:PillAnim.liveEls) {
        $left = [System.Windows.Controls.Canvas]::GetLeft($el.mini.canvas)
        if ($left -lt $el.roamMin -or $left -gt $el.roamMax) { $ok = $false }
    }
    $ok
}

# ---- Mascots rest when no app is working on anything, and move again when one is
function Set-AllBusy([int]$busy) { foreach ($sn in @($script:Snapshots.Values)) { if ($sn) { $sn.busy = $busy; $sn.waiting = 0 } } }
Set-AllBusy 0
Assert-Ui 'pill: mascots stand still when nothing is running' {
    $script:Cfg.pillStyle = 'terrarium'; Build-TaskbarPill (Get-ActiveSnapshots)
    $script:PillBefore = @($script:PillAnim.liveEls | ForEach-Object { [System.Windows.Controls.Canvas]::GetLeft($_.mini.canvas) })
    for ($step = 0; $step -lt 60; $step++) { Step-TaskbarPill }
} {
    $after = @($script:PillAnim.liveEls | ForEach-Object { [System.Windows.Controls.Canvas]::GetLeft($_.mini.canvas) })
    ($after -join ',') -eq ($script:PillBefore -join ',')
}
Assert-Ui 'card: mascot stands still when nothing is running' {
    # awake (idle) mood, with a walk already planned: it must not take a step
    $script:Mz.act = $null; $script:Mz.forceMood = 'idle'; $script:Mz.buried = $false; $script:Mz.target = 40.0; $script:CardX = $script:Mz.x
    for ($step = 0; $step -lt 60; $step++) { Step-Mascot 'codex' $script:Snapshots['codex'] }
    $script:Mz.forceMood = $null
} { $script:Mz.x -eq $script:CardX -and $null -eq $script:Mz.target -and -not $script:Mz.act }
Assert-Ui 'pill: with resting switched off, mascots keep walking while idle' {
    $script:Cfg.mascotsRestWhenIdle = $false
    $script:PillBefore = @($script:PillAnim.liveEls | ForEach-Object { [System.Windows.Controls.Canvas]::GetLeft($_.mini.canvas) })
    for ($step = 0; $step -lt 20; $step++) { Step-TaskbarPill }
    $script:Cfg.mascotsRestWhenIdle = $true
} {
    $after = @($script:PillAnim.liveEls | ForEach-Object { [System.Windows.Controls.Canvas]::GetLeft($_.mini.canvas) })
    ($after -join ',') -ne ($script:PillBefore -join ',')
}
# Only the busy app's pet moves: Claude busy must not wake Antigravity's pet
Set-AllBusy 0
$script:Snapshots['claude'].busy = 1
Assert-Ui 'pill: only the busy app''s pet walks (Claude busy, Antigravity idle)' {
    $script:PillBefore = @{}
    foreach ($el in $script:PillAnim.liveEls) { $script:PillBefore[$el.id] = [System.Windows.Controls.Canvas]::GetLeft($el.mini.canvas) }
    for ($step = 0; $step -lt 20; $step++) { Step-TaskbarPill }
} {
    $moved = @{}
    foreach ($el in $script:PillAnim.liveEls) { $moved[$el.id] = [System.Windows.Controls.Canvas]::GetLeft($el.mini.canvas) -ne $script:PillBefore[$el.id] }
    $moved['claude'] -and -not $moved['antigravity']
}
Assert-Ui 'card: Antigravity pet stays still while only Claude is busy' {
    $script:Mz.act = $null; $script:Mz.forceMood = $null; $script:Mz.buried = $false
    $script:Snapshots['antigravity'].active = $true
    $script:Mz.target = 40.0; $script:CardX = $script:Mz.x
    for ($step = 0; $step -lt 60; $step++) { Step-Mascot 'antigravity' $script:Snapshots['antigravity'] }
} { $script:Mz.x -eq $script:CardX -and $null -eq $script:Mz.target }

Set-AllBusy 1
Assert-Ui 'pill: mascots walk again while an app is busy' {
    $script:PillBefore = @($script:PillAnim.liveEls | ForEach-Object { [System.Windows.Controls.Canvas]::GetLeft($_.mini.canvas) })
    for ($step = 0; $step -lt 20; $step++) { Step-TaskbarPill }
} {
    $after = @($script:PillAnim.liveEls | ForEach-Object { [System.Windows.Controls.Canvas]::GetLeft($_.mini.canvas) })
    ($after -join ',') -ne ($script:PillBefore -join ',')
}
Set-AllBusy 0

# ---- Card dragging must not swallow clicks on clickable things
$script:FocusedApp = 'claude'; $script:PinnedIdleApp = $null; Sync-WidgetUI
$mascotPixel = @($UI.MascotArea.Children)[0]
Assert-Ui 'drag skipped on mascot'   {} { Test-InsideClickable $mascotPixel }
Assert-Ui 'drag skipped on gear'     {} { Test-InsideClickable $UI.BtnSettings }
Assert-Ui 'drag allowed on title'    {} { -not (Test-InsideClickable $UI.LblAppTitle) }
Assert-Ui 'pet: heart + animation' {
    $script:Mz.act = $null; $script:Mz.loveT = -1; $script:Mz.forceMood = 'idle'; $script:Mz.buried = $false
    Send-MouseClick $mascotPixel
} { $script:Mz.loveT -eq 0 -and $script:Mz.act }
Assert-Ui 'pet: cycles through every animation, no repeats' {
    $script:PetIndex = 0; $script:PetSeen = @()
    for ($k = 0; $k -lt $ClawdClickActs.Count; $k++) {
        $script:Mz.act = $null; $script:Mz.forceMood = 'idle'; $script:Mz.buried = $false
        Send-MouseClick $mascotPixel
        $script:PetSeen += $script:Mz.act
    }
} { (($script:PetSeen -join ',') -eq ($ClawdClickActs -join ',')) }
Assert-Ui 'pet: random order never repeats back-to-back' {
    $script:Cfg.petOrder = 'random'; $script:PetSeen = @()
    for ($k = 0; $k -lt 40; $k++) {
        $script:Mz.act = $null; $script:Mz.forceMood = 'idle'; $script:Mz.buried = $false
        Send-MouseClick $mascotPixel
        $script:PetSeen += $script:Mz.act
    }
    $script:Cfg.petOrder = 'cycle'
} {
    $ok = $script:PetSeen.Count -eq 40
    for ($k = 1; $k -lt $script:PetSeen.Count; $k++) { if ($script:PetSeen[$k] -eq $script:PetSeen[$k - 1]) { $ok = $false } }
    $ok -and @($script:PetSeen | Sort-Object -Unique).Count -gt 3
}
$script:Mz.forceMood = $null

# ---- Mascot right-click menu (captured instead of opened)
$menuBody = ${function:Open-MascotContextMenu}.ToString().Replace('$cm.IsOpen = $true', '$script:LastCm = $cm')
Set-Item function:script:Open-MascotContextMenu ([scriptblock]::Create($menuBody))
Open-MascotContextMenu
$menus = @{}; foreach ($m in $script:LastCm.Items) { if ($m.Header) { $menus[[string]$m.Header] = $m } }
$skinItem = @(@($menus.Values | Where-Object { "$($_.Header)" -like 'Skin*' })[0].Items)[-1]
$skinBefore = (Get-AppCfg 'claude').skin
Assert-Ui 'menu: skin' { Send-MenuClick $skinItem } { (Get-AppCfg 'claude').skin -eq $skinItem.Tag }
(Get-AppCfg 'claude').skin = $skinBefore
Assert-Ui 'menu: animation' { $script:Mz.act = $null; Send-MenuClick (@($menus['Play Animation'].Items | Where-Object { $_.Tag -eq 'sneeze' })[0]) } { $script:Mz.act -eq 'sneeze' }
Assert-Ui 'menu: mood' { Send-MenuClick (@($menus['Mascot Mood'].Items | Where-Object { $_.Tag -eq 'sleep' })[0]) } { $script:Mz.forceMood -eq 'sleep' }
$script:Mz.forceMood = $null

# ---- OpenChamber sparks with a single model (used to index a string and get '#')
Assert-Ui 'openchamber single spark colour' {
    $oc = $script:Snapshots['openchamber']
    $oc.sparkColors = @('#FF34D399')
    $script:Mz.forceMood = 'idle'
    Step-Mascot 'openchamber' $oc
    $script:Mz.forceMood = $null
} { @($UI.MascotOrbits.Children).Count -eq 1 -and @($UI.MascotOrbits.Children)[0].Fill.Color.G -eq 0xD3 }

# ---- Limit alerts: seeded silently, fire once per threshold, never for estimates
$script:Alerts = @()
Set-Item function:script:Show-LimitAlert { param($t, $x, $i) $script:Alerts += $t }
$script:AlertLevel = @{}
$c = $script:Snapshots['claude']; $c.isEstimate = $false; $c.enabled = $true
$a = $script:Snapshots['antigravity']; $a.isEstimate = $true; $a.enabled = $true
$c.pct = 70; $a.pct = 95; Update-LimitAlerts
Assert-Ui 'alerts: first reading is silent' {} { $script:Alerts.Count -eq 0 }
$c.pct = 90; $a.pct = 99; Update-LimitAlerts
Assert-Ui 'alerts: crossing crit fires once' {} { $script:Alerts.Count -eq 1 -and $script:Alerts[0] -like 'Claude*' }
Update-LimitAlerts
Assert-Ui 'alerts: no repeat at same level' {} { $script:Alerts.Count -eq 1 }
$c.pct = 5; Update-LimitAlerts; $c.pct = 66; Update-LimitAlerts
Assert-Ui 'alerts: re-arms after reset' {} { $script:Alerts.Count -eq 2 }

Write-Host "ui-tests: $script:UiFails failure(s)"
