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
    $script:Set.cmbApp.SelectedItem = 'claude'
    Select-SettingsChoice $script:Set.cmbMetric 'week'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} { -not $script:SettingsWin.IsVisible -and -not $script:Cfg.notifyOnLimits -and $script:Cfg.pillOnAutoHide -eq 'float' -and (Get-AppCfg 'claude').mainMetric -eq 'week' }
$script:Cfg.notifyOnLimits = $true; $script:Cfg.pillOnAutoHide = 'follow'; (Get-AppCfg 'claude').mainMetric = 'session'

# ---- Pill, card tabs, idle peek
$script:Snapshots['claude'].active = $true; $script:Snapshots['codex'].active = $true
$script:FlyoutOpen = $true; $script:FocusedApp = 'claude'; Sync-WidgetUI
$chips = @($PillUI.PillItems.Children | Where-Object { $_.Tag })
Assert-Ui 'pill chip click switches app' { Send-MouseClick $chips[1] } { $script:FocusedApp -eq $chips[1].Tag }
$tabs = @($UI.ActiveTabsPanel.Children)
Assert-Ui 'card tab click switches app' { Send-MouseClick $tabs[0] } { $script:FocusedApp -eq $tabs[0].Tag }
$idle = @($UI.IdlePeekList.Children | Where-Object { $_.Tag })
if ($idle) { Assert-Ui 'idle peek click pins app' { Send-MouseClick $idle[0] } { $script:PinnedIdleApp -eq $idle[0].Tag -and $script:FocusedApp -eq $idle[0].Tag } }

# ---- Pill shows the second limit when known
Assert-Ui 'pill shows both limits' {
    $script:Cfg.pillShowSecondLimit = $true
    $script:Snapshots['claude'].pct2 = 79
    $script:Snapshots['claude'].isEstimate = $false
    Build-TaskbarPill (Get-ActiveSnapshots)
} {
    $row = @($PillUI.PillItems.Children | Where-Object { $_.Tag -eq 'claude' })[0].Child
    $txt = @($row.Children)[-1].Text
    $txt -like '*·79%'
}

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
