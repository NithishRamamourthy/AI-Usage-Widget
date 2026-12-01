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

# ---- Phase 2: sessions hover list, service status line, versions block
$script:Snapshots['claude'].sessionsList = @(@{ name = 'widget'; cwd = 'D:\Claude\Widget'; busy = $true; waiting = $false })
$script:NetFetch['status|https://status.claude.com'] = @{ task = $null; try = (Get-Date); at = (Get-Date)
    data = (ConvertFrom-StatusSummary '{"status":{"indicator":"none","description":"All Systems Operational"},"components":[],"incidents":[]}') }
$script:ClaudeVer.local = '2.1.332'
$script:NetFetch['claude-latest'] = @{ task = $null; try = (Get-Date); at = (Get-Date); data = '2.1.333' }
$script:NetFetch['claude-changelog'] = @{ task = $null; try = (Get-Date); at = (Get-Date); data = "## 2.1.333`n- A new fix`n## 2.1.332`n- old" }
$script:NetFetch['widget-release'] = @{ task = $null; try = (Get-Date); at = (Get-Date); data = @{ ver = '9.9.9'; url = 'https://example.invalid'; notes = @('• x'); setupUrl = $null } }
$script:PinnedIdleApp = 'claude'; $script:FocusedApp = 'claude'; Sync-WidgetUI
Assert-Ui 'sessions line: hover lists the sessions' {} { [string]$UI.SessionsRow.ToolTip -match 'widget' -and [string]$UI.SessionsRow.ToolTip -match 'D:\\Claude\\Widget' }
Assert-Ui 'service status line shows for Claude' {} { $UI.ServiceRow.Visibility -eq 'Visible' -and $UI.LineService.Text -eq 'All Systems Operational' -and [string]$UI.ServiceRow.Tag -eq 'https://status.claude.com' }
Assert-Ui 'versions: Claude Code update offered with what''s new' {} { $UI.LineClaudeVer.Text -match '2\.1\.332.*2\.1\.333' -and [string]$UI.LineClaudeVer.ToolTip -match 'A new fix' -and [string]$UI.LineClaudeVer.ToolTip -notmatch 'old' }
Assert-Ui 'versions: a newer widget release is offered' {} { $UI.LineWidgetVer.Text -match '9\.9\.9 is out' }
$script:PinnedIdleApp = 'antigravity'; $script:FocusedApp = 'antigravity'; Sync-WidgetUI
Assert-Ui 'service status hidden for apps without a status page' {} { $UI.ServiceRow.Visibility -eq 'Collapsed' }
$script:NetFetch.Remove('widget-release'); $script:PinnedIdleApp = $null

# ---- Phase 3: 7-day chart and top projects
$script:Hist = @{}
$base = (Get-Date).AddDays(-3)
for ($i = 0; $i -lt 30; $i++) { [void](Add-UsageSample 'claude' ([math]::Min(100, $i * 3)) (20 + $i) $base.AddMinutes($i * 30)) }
$script:Proj = @{ total = @{ widget = 70.0; jobs = 30.0 }; hours = @{}; paths = @{ widget = 'D:\Claude\Widget'; jobs = 'D:\Claude\Job' } }
$script:ProjAt = Get-Date; $script:ProjTry = Get-Date
$script:PinnedIdleApp = 'claude'; $script:FocusedApp = 'claude'; Sync-WidgetUI
Set-DetailsExpanded $true; $win.UpdateLayout()
Assert-Ui 'chart: drawn with both lines for Claude' {} { $UI.HistPanel.Visibility -eq 'Visible' -and @($UI.HistChart.Children | Where-Object { $_ -is [System.Windows.Shapes.Path] }).Count -ge 2 }
# hover over the samples: 2 hours after the first one (3 days ago) on a 7-day, 252 px wide chart
$hoverX = 252.0 * (7 * 1440 - (3 * 1440 - 120)) / (7 * 1440)
Assert-Ui 'chart: hover shows time and both percentages' { Show-HistPoint $hoverX } { $UI.HistCaption.Text -match '5h \d+%' -and $UI.HistCaption.Text -match 'week \d+%' }
Assert-Ui 'chart: hover over a gap says no data' { Show-HistPoint 250 } { $UI.HistCaption.Text -match 'no data' }
Assert-Ui 'projects: top projects with shares' {} { $UI.ProjPanel.Visibility -eq 'Visible' -and $UI.ProjRows.Children.Count -eq 2 -and (@($UI.ProjRows.Children)[0].Children[0].Text -eq 'widget') }
$script:PinnedIdleApp = 'openchamber'; $script:FocusedApp = 'openchamber'; Sync-WidgetUI
Assert-Ui 'chart hidden for apps without limits (OpenChamber)' {} { $UI.HistPanel.Visibility -eq 'Collapsed' -and $UI.ProjPanel.Visibility -eq 'Collapsed' }
Set-DetailsExpanded $false; $script:PinnedIdleApp = $null

# ---- Phase 4: reactions and skin cards
$script:MzTrack = @{}
$sn = @{ id = 'claude'; busy = 1; waiting = 0; active = $true; pct = 50; resetAt = (Get-Date).AddHours(2) }
Step-MascotReactions 'claude' $sn 50
Assert-Ui 'reaction: a session finishing makes the pet hop' {
    $script:Mz.act = $null
    $sn.busy = 0; Step-MascotReactions 'claude' $sn 50
} { $script:Mz.act -eq 'jump' }
Assert-Ui 'reaction: a limit reset makes the pet celebrate' {
    $script:Mz.act = $null
    $sn.resetAt = (Get-Date).AddHours(5); Step-MascotReactions 'claude' $sn 2
} { $script:Mz.act -eq 'celebrate' }
Assert-Ui 'reaction: just switching apps never celebrates' {
    $script:Mz.act = $null
    Step-MascotReactions 'codex' @{ busy = 0; waiting = 0; resetAt = (Get-Date).AddHours(1) } 1
} { -not $script:Mz.act }
$script:Mz.act = $null
Assert-Ui 'skin cards: one per skin, plus "your own"' {
    Show-SettingsDialog; Select-SettingsTab 'Apps'; $script:Set.cmbApp.SelectedItem = 'claude'
} { $script:Set.skinCards.Children.Count -eq ((Get-SkinsForApp 'claude').Count + 1) }
Assert-Ui 'skin cards: clicking one picks it, and saving keeps it' {
    $card = @($script:Set.skinCards.Children | Where-Object { $_.Tag -and $_.Tag.id -eq 'astronaut' })[0]
    Send-MouseClick $card
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} { (Get-AppCfg 'claude').skin -eq 'astronaut' }
(Get-AppCfg 'claude').skin = 'classic'

# ---- Phase 5: real sky, weather, animated themes
$script:PinnedIdleApp = 'claude'; $script:FocusedApp = 'claude'; $script:Cfg.theme = 'auto'; $script:Cfg.skyMode = 'real'
(Get-AppCfg 'claude').scene = 'auto'
$script:CardSkyMode = ''; Sync-WidgetUI; $win.UpdateLayout()
Assert-Ui 'sky: real sky by default (time of day)' { for ($i = 0; $i -lt 5; $i++) { Step-CardSky 'claude' } } {
    $script:CardSkyMode -eq 'real' -and $UI.RealSkyFx.Visibility -eq 'Visible' -and $UI.SkyFx.Visibility -eq 'Collapsed' -and [object]::ReferenceEquals($UI.Sky.Background, $SkyBrush)
}
Assert-Ui 'sky: rain preview draws raindrops' { Set-SkyPreview 'day' 63; for ($i = 0; $i -lt 30; $i++) { Step-CardSky 'claude' } } {
    @($script:Drops | Where-Object { $_.r.Visibility -eq 'Visible' }).Count -gt 3 -and [string]$UI.Sky.ToolTip -match 'moon:'
}
Assert-Ui 'sky: snow preview draws flakes, no rain' { Set-SkyPreview 'night' 73; for ($i = 0; $i -lt 30; $i++) { Step-CardSky 'claude' } } {
    @($script:Flakes | Where-Object { $_.r.Visibility -eq 'Visible' }).Count -gt 3 -and -not @($script:Drops | Where-Object { $_.r.Visibility -eq 'Visible' }).Count
}
Set-SkyPreview '' $null
Assert-Ui 'sky: moon phase in range' {} { $mi = Get-MoonInfo; $mi.lit -ge 0 -and $mi.lit -le 100 -and $mi.name -ge 0 -and $mi.name -le 7 }
Assert-Ui 'sky: an app can keep its own sky' { (Get-AppCfg 'claude').scene = 'matrix'; Step-CardSky 'claude' } {
    $script:CardSkyMode -eq 'app' -and $UI.SkyFx.Visibility -eq 'Visible' -and $UI.RealSkyFx.Visibility -eq 'Collapsed'
}
(Get-AppCfg 'claude').scene = 'auto'
foreach ($th in 'halloween', 'christmas', 'cyberpunk', 'space', 'ocean') {
    $thUnder = $th
    Assert-Ui "theme '$thUnder': animated scene runs 120 frames" {
        $script:Cfg.theme = $thUnder; Sync-WidgetUI
        for ($i = 0; $i -lt 120; $i++) { Step-CardSky 'claude' }
    } { $script:CardSkyMode -eq "scene:$thUnder" -and -not $script:Scene.broken[$thUnder] -and $Scenes[$thUnder].back.Visibility -eq 'Visible' -and $Scenes[$thUnder].sky.Visibility -eq 'Visible' }
}
Assert-Ui 'theme by season picks the season''s scene' { $script:Cfg.theme = 'season'; Step-CardSky 'claude' } { $script:CardSkyMode -eq "scene:$(Get-SeasonThemeId)" -or ((Get-SeasonThemeId) -eq 'auto' -and $script:CardSkyMode -eq 'real') }
Assert-Ui 'back to auto hides every scene backdrop' { $script:Cfg.theme = 'auto'; Sync-WidgetUI; Step-CardSky 'claude' } { -not @($Scenes.Values | Where-Object { $_.back.Visibility -eq 'Visible' }).Count }
Assert-Ui 'settings: sky mode saves' {
    Show-SettingsDialog; Select-SettingsChoice $script:Set.cmbSkyMode 'app'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} { $script:Cfg.skyMode -eq 'app' }
$script:Cfg.skyMode = 'real'; $script:CardSkyMode = ''; $script:PinnedIdleApp = $null

# ---- Phase 6: Claude Code settings tab (temporary CLAUDE_CONFIG_DIR, never the real one)
$realCcDir = $env:CLAUDE_CONFIG_DIR
$env:CLAUDE_CONFIG_DIR = Join-Path $env:TEMP "aiw-cc-ui-$PID"
[void][IO.Directory]::CreateDirectory($env:CLAUDE_CONFIG_DIR)
$uiCcFile = Join-Path $env:CLAUDE_CONFIG_DIR 'settings.json'
[IO.File]::WriteAllText($uiCcFile, "{`n  `"hooks`": {},`n  `"theme`": `"light`"`n}`n")
$script:CcCache = $null; $script:CcBackedUp = $false
Assert-Ui 'Claude Code tab: built from settings.json' { Show-SettingsDialog; Select-SettingsTab 'Claude' } {
    $cbs = @($script:Set.pages.Claude.Children | Where-Object { $_ -is [System.Windows.Controls.CheckBox] })
    $themeCombo = @($script:Set.pages.Claude.Children | Where-Object { $_ -is [System.Windows.Controls.Grid] } | ForEach-Object { $_.Children[1] } | Where-Object { $_.Tag -eq 'theme' })[0]
    $cbs.Count -ge 12 -and [string]$themeCombo.SelectedItem.Tag -eq 'light'
}
Assert-Ui 'Claude Code tab: a checkbox writes its key at once, others kept' {
    $fast = @($script:Set.pages.Claude.Children | Where-Object { $_ -is [System.Windows.Controls.CheckBox] -and $_.Tag -eq 'fastMode' })[0]
    $fast.IsChecked = $true
    $fast.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
} { $t = [IO.File]::ReadAllText($uiCcFile); $t -match '"fastMode": true' -and $t -match '"hooks"' -and $t -match '"theme": "light"' }
Assert-Ui 'Claude Code tab: a dropdown writes its key; Default removes it' {
    $mc = @($script:Set.pages.Claude.Children | Where-Object { $_ -is [System.Windows.Controls.Grid] } | ForEach-Object { $_.Children[1] } | Where-Object { $_.Tag -eq 'model' })[0]
    Select-SettingsChoice $mc 'sonnet'; $script:CcAfterSet = [IO.File]::ReadAllText($uiCcFile)
    Select-SettingsChoice $mc ''
} { $script:CcAfterSet -match '"model": "sonnet"' -and [IO.File]::ReadAllText($uiCcFile) -notmatch '"model"' }
Assert-Ui 'Claude Code tab: attribution off writes empty bylines' {
    $at = @($script:Set.pages.Claude.Children | Where-Object { $_ -is [System.Windows.Controls.CheckBox] -and $_.Tag -eq 'attribution' })[0]
    $at.IsChecked = $false
    $at.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
} { [IO.File]::ReadAllText($uiCcFile) -match '"commit": ""' }
$script:Set.sw.Close()
$env:CLAUDE_CONFIG_DIR = $realCcDir; $script:CcCache = $null; $script:CcBackedUp = $false

# ---- Phase 7: Clawd's panel (Clawd's home is a temp folder in smoke mode)
Assert-Ui 'panel: all modules loaded' {} { $script:PanelOk -and -not $script:PanelLoadErrors.Count -and $UI.TipBadge.Visibility -eq 'Visible' }
Assert-Ui 'panel: Clawd''s home is a temp folder in tests' {} { (Get-ClawdHome) -like "$env:TEMP*" }
Assert-Ui 'panel: header icon opens the panel' { Send-MouseClick $UI.TipBadge } { $advWin.IsVisible }
Assert-Ui 'panel: a refresh tick runs without errors' { Update-PanelTick } { -not (Test-Path $env:AIW_LOG_FILE) }
Assert-Ui 'reminders: "in 20 minutes" and "tomorrow 10" are understood' {
    $script:R1 = ConvertFrom-RemindWhen '+20m'; $script:R2 = ConvertFrom-RemindWhen 'tomorrow 10'
} {
    $script:R1 -is [datetime] -and [math]::Abs(($script:R1 - (Get-Date).AddMinutes(20)).TotalMinutes) -lt 2 -and
    $script:R2 -is [datetime] -and $script:R2.Date -eq (Get-Date).Date.AddDays(1) -and $script:R2.Hour -eq 10
}
Assert-Ui 'reminders: a reminder is saved as a file in Clawd''s home' {
    [void](New-ReminderFile ((Get-Date).AddHours(3)) 'Call the client')
} { @(Get-Reminders | Where-Object { $_.text -eq 'Call the client' }).Count -eq 1 }
Assert-Ui 'lists: items added, ticked and cleared' {
    [void](New-List 'Shopping'); Add-ListItems 'Shopping' 'milk, bread, eggs'
    Set-ListItemDone 'Shopping' 'bread' $true; Clear-ListDone 'Shopping'
} { ((Read-List 'Shopping').items | ForEach-Object { $_.text }) -join ',' -eq 'milk,eggs' }
Assert-Ui 'panel: every tab opens without errors' {
    foreach ($tb in 'TabChat', 'TabRemind', 'TabTasks', 'TabActions', 'TabLists') {
        $t = $advWin.FindName($tb)
        if ($t) { Send-MouseClick $t; Update-Panel -Force }
    }
} { -not (Test-Path $env:AIW_LOG_FILE) }
$advWin.Hide()
Assert-Ui 'settings: Clawd tab saves panel options' {
    Show-SettingsDialog; Select-SettingsTab 'Clawd'
    $script:Set.chkShow['showLists'].IsChecked = $false
    $script:Set.chkShow['chatCompact'].IsChecked = $false
    Select-SettingsChoice $script:Set.cmbChatModel 'opus'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
} { -not $script:Cfg.showLists -and -not $script:Cfg.chatCompact -and $script:Cfg.chatModel -eq 'opus' }
$script:Cfg.showLists = $true; $script:Cfg.chatCompact = $true; $script:Cfg.chatModel = 'sonnet'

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

# ---- Languages: switching in Settings translates the open card, pill and tray menu at once
function Save-TestPng($w, [string]$name) {
    if (-not $env:AIW_SCREENSHOT_DIR) { return }
    $w.UpdateLayout(); $el = $w.Content
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int][math]::Max(1, $el.ActualWidth)), ([int][math]::Max(1, $el.ActualHeight)), 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($el)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [System.IO.File]::Create([System.IO.Path]::Combine($env:AIW_SCREENSHOT_DIR, $name)); $enc.Save($fs); $fs.Close()
}
$script:FocusedApp = 'claude'; $script:PinnedIdleApp = $null; $win.Show(); Set-DetailsExpanded $true
Assert-Ui 'language: Russian from Settings' {
    Show-SettingsDialog
    Select-SettingsChoice $script:Set.cmbLang 'ru'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
    Sync-WidgetUI
} { $script:Cfg.language -eq 'ru' -and $miExit.Text -eq 'Выход' -and $UI.LineStatus.Text -notlike 'Plan usage*' -and $UI.LineStatus.Text -notlike 'Estimate from*' }
Save-TestPng $win 'lang-ru-card.png'
Assert-Ui 'language: Settings opens translated' { Show-SettingsDialog; Select-SettingsTab 'Look' } {
    @($script:Set.cmbLang.Items | Where-Object { $_.IsSelected }).Count -eq 1 -and $script:SettingsWin.FindName('BtnSaveSettings').Content -ne 'Apply & Save'
}
Save-TestPng $script:SettingsWin 'lang-ru-settings.png'
Send-MouseClick ($script:SettingsWin.FindName('BtnCloseSettings'))
Assert-Ui 'language: back to English restores the originals' {
    Show-SettingsDialog
    Select-SettingsChoice $script:Set.cmbLang 'en'
    Send-ButtonClick ($script:SettingsWin.FindName('BtnSaveSettings'))
    Sync-WidgetUI
} { $script:Cfg.language -eq 'en' -and $miExit.Text -eq 'Exit' -and -not ($script:SettingsWin -and $script:SettingsWin.IsVisible) }

Write-Host "ui-tests: $script:UiFails failure(s)"
