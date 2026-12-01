#requires -version 5
<#
  AI Usage Taskbar Widget (Claude · Codex · Antigravity · OpenChamber)
  Inspired by Enhed/clawd-usage-winwidget — pure PowerShell + WPF, zero dependencies.
#>

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

Add-Type -Namespace Win32 -Name IconUtil -MemberDefinition @'
    [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
    public static extern bool DestroyIcon(System.IntPtr hIcon);
'@

$WidgetVersion     = '1.2.0'
$script:Root       = Split-Path -Parent $MyInvocation.MyCommand.Path
# AIW_CONFIG_FILE lets the smoke test run on a copy, so it never rewrites your settings
$script:ConfigPath = $(if ($env:AIW_CONFIG_FILE) { $env:AIW_CONFIG_FILE } else { [System.IO.Path]::Combine($script:Root, 'config.json') })

$ErrorActionPreference = 'Stop'
$ConfirmPreference     = 'None'

trap {
    $msg = "$($_.Exception.Message)`t$($_.InvocationInfo.PositionMessage -replace '\s+', ' ')"
    if (Get-Command Write-WidgetLog -ErrorAction SilentlyContinue) { Write-WidgetLog 'startup' $msg }
    else {
        # Failed before lib\config.ps1 loaded
        $logFile = $(if ($env:AIW_LOG_FILE) { $env:AIW_LOG_FILE } else { [System.IO.Path]::Combine($script:Root, 'widget-error.log') })
        try { "$(Get-Date -Format s)`tstartup: $msg" | Out-File $logFile -Append -Encoding utf8 } catch {}
    }
    exit 1
}

# Single-instance mutex + wake event (re-clicking start-widget.vbs reveals the running widget!)
$isNew = $false
$mutexBase = 'Local\ai-usage-taskbar-winwidget' + $(if ($env:AIW_SMOKE) { "-smoke-$PID" } else { '' })
$wakeName  = "$mutexBase-wake"
try {
    $script:Mutex = New-Object System.Threading.Mutex($true, $mutexBase, [ref]$isNew)
} catch { exit 0 }
if (-not $isNew) {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($wakeName)
        [void]$ev.Set()
        $ev.Close()
    } catch {}
    exit 0
}
$script:WakeEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, $wakeName)

# Ensure per-app customization folders exist
foreach ($sub in @('claude', 'codex', 'antigravity', 'openchamber', 'shared')) {
    $d = [System.IO.Path]::Combine($script:Root, 'skins', $sub)
    if (-not (Test-Path $d)) { [void][System.IO.Directory]::CreateDirectory($d) }
}

# Load modules in dependency order
foreach ($mod in @('config', 'ported/i18n', 'ported/format', 'l10n', 'theme', 'skins', 'window', 'hearts', 'scenes', 'mascot', 'pill', 'providers', 'settings', 'tray', 'online', 'history', 'sky-host', 'claude-settings', 'panel-host')) {
    . ([System.IO.Path]::Combine($script:Root, 'lib', "$mod.ps1"))
}
Clear-StaleTempFiles

$script:FocusedApp    = 'claude'
$script:PinnedIdleApp = $null
$script:FlyoutOpen    = [bool]$script:Cfg.showFlyoutOnStart

$script:LastAutoHide = [datetime]::MinValue
$script:SeenClicks   = 0

function Toggle-FlyoutWindow {
    # A click on the tray icon first counts as an "outside click" (it belongs to Explorer)
    # and hides the card; don't let that same click's tray handler reopen it straight away.
    if (-not $script:FlyoutOpen -and ((Get-Date) - $script:LastAutoHide).TotalMilliseconds -lt 600) { return }
    $script:FlyoutOpen = -not $script:FlyoutOpen
    if ($script:FlyoutOpen) {
        $win.Show()
        Force-ShowNoActivate $win $true
        Update-FlyoutPosition
    } else {
        $win.Hide()
    }
}

function Set-DetailsExpanded([bool]$expand) {
    $script:Cfg.expanded = $expand
    $UI.DetailsPanel.Visibility = $(if ($expand) { 'Visible' } else { 'Collapsed' })
    $UI.BtnToggle.Text = $(if ($expand) { [string][char]0x25B4 } else { [string][char]0x25BE })
    # The chart is only drawn while the details are open: draw it now rather than on the next refresh
    if ($expand -and $script:FocusedApp -and (Get-Command Update-History -ErrorAction SilentlyContinue)) {
        $script:HistKey = $null; Update-History $script:FocusedApp
    }
}
Set-DetailsExpanded ([bool]$script:Cfg.expanded)
Convert-UiLanguage $win; Convert-UiLanguage $pillWin   # card and pill XAML into the chosen language

function Sync-WidgetUI {
    $activeList = Get-ActiveSnapshots
    $idleList   = Get-IdleSnapshots

    # Ensure FocusedApp tracks an active app unless user temporarily clicked an idle app in Peek
    if ($script:PinnedIdleApp -and $script:Snapshots.Contains($script:PinnedIdleApp)) {
        $script:FocusedApp = $script:PinnedIdleApp
    } elseif ($activeList.Count -gt 0) {
        $activeIds = @($activeList | ForEach-Object { $_.id })
        if ($activeIds -notcontains $script:FocusedApp) {
            $script:FocusedApp = $activeIds[0]
        }
    }

    Build-TaskbarPill $activeList

    # Active-App Switcher Tabs inside Floating Card (visible only when 2+ active apps)
    $UI.ActiveTabsPanel.Children.Clear()
    if ($activeList.Count -gt 1) {
        $UI.ActiveTabsRow.Visibility = 'Visible'
        foreach ($s in $activeList) {
            $isSel = ($s.id -eq $script:FocusedApp)
            $tab = New-Object System.Windows.Controls.Border
            $tab.CornerRadius = 4; $tab.Padding = '6,2,6,2'; $tab.Margin = '0,0,4,2'
            $tab.Cursor = [System.Windows.Input.Cursors]::Hand
            $tab.Background = New-WpfBrush $(if ($isSel) { '#26FFFFFF' } else { '#0DFFFFFF' })

            $sp = New-Object System.Windows.Controls.StackPanel
            $sp.Orientation = 'Horizontal'
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 5.5; $dot.Height = 5.5; $dot.Fill = New-WpfBrush $s.pillColor
            $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,0,4,0'

            $txt = New-Object System.Windows.Controls.TextBlock
            $txt.Text = "$($s.short) $($s.displayNum)$(if ($s.displayUnit -eq '%') { '%' } else { '' })"
            $txt.FontFamily = 'Consolas'; $txt.FontSize = 9.5; $txt.FontWeight = 'SemiBold'
            $txt.Foreground = New-WpfBrush $(if ($isSel) { '#FFFFFFFF' } else { '#FF9CA3AF' })

            [void]$sp.Children.Add($dot); [void]$sp.Children.Add($txt)
            $tab.Child = $sp
            $tab.Tag = $s.id
            $tab.add_MouseLeftButtonUp({
                param($sender, $e)
                $script:PinnedIdleApp = $null
                $script:FocusedApp = [string]$sender.Tag
                Sync-WidgetUI
            })
            [void]$UI.ActiveTabsPanel.Children.Add($tab)
        }
    } else {
        $UI.ActiveTabsRow.Visibility = 'Collapsed'
    }

    # Populate Focused Card
    $cur = $script:Snapshots[$script:FocusedApp]
    if (-not $cur) { return }

    Apply-ActiveSurface $cur.id

    $lvlHex  = Get-LevelHex $cur.pct
    $heroHex = $(if ($lvlHex) { $lvlHex } else { $cur.mainColor })

    $UI.LblAppTitle.Text       = $cur.title
    $UI.LblModelBadge.Text     = $cur.modelBadge
    $UI.LblModelBadge.Foreground = New-WpfBrush $heroHex
    $UI.PctText.Text           = $cur.displayNum
    $UI.PctText.Foreground     = New-WpfBrush $heroHex
    $UI.PctSign.Text           = $cur.displayUnit

    $UI.BarMain.Width          = [math]::Max(0.0, [math]::Min($BarMaxWidth, $BarMaxWidth * ($cur.pct / 100.0)))
    $UI.BarMain.Background     = New-WpfBrush $heroHex
    $UI.LineReset.Text         = $cur.resetLine

    $UI.LblRow1.Text           = $cur.row1Lbl
    $UI.ValRow1.Text           = $cur.row1Val
    $UI.BarRow1.Width          = [math]::Max(0.0, [math]::Min($BarMaxWidth, $BarMaxWidth * ($cur.row1Pct / 100.0)))
    # Your accent colour (Settings > Look) replaces the theme's on the second bar (usually the week)
    $UI.BarRow1.Background     = New-WpfBrush $(if ($script:Cfg.accent) { '#FF' + ([string]$script:Cfg.accent).TrimStart('#') } else { $cur.row1Color })

    $UI.LblRow2.Text           = $cur.row2Lbl
    $UI.ValRow2.Text           = $cur.row2Val
    $UI.BarRow2.Width          = [math]::Max(0.0, [math]::Min($BarMaxWidth, $BarMaxWidth * ($cur.row2Pct / 100.0)))
    $UI.BarRow2.Background     = New-WpfBrush $cur.row2Color

    $UI.ValSessions.Text       = $cur.sessionsTxt
    $UI.LineStatus.Text        = $cur.statusTxt
    $UI.StatusDot.Fill         = New-WpfBrush $(if ($cur.active) { $heroHex } else { '#FF71717A' })

    $UI.LineDay1.Text          = $cur.dayLine1
    $UI.LineDay2.Text          = $cur.dayLine2

    Update-OnlineUI $cur
    Update-History $cur.id

    # Populate Idle Peek List inside Details
    $UI.IdlePeekList.Children.Clear()
    if ($idleList.Count -eq 0) {
        $noneLbl = New-Object System.Windows.Controls.TextBlock
        $noneLbl.Text = L 'All enabled apps are currently active!'
        $noneLbl.FontSize = 9.5; $noneLbl.Foreground = New-WpfBrush '#FF71717A'
        [void]$UI.IdlePeekList.Children.Add($noneLbl)
    } else {
        foreach ($idl in $idleList) {
            $ir = New-Object System.Windows.Controls.Grid
            $ir.Margin = '0,0,0,3'; $ir.Cursor = [System.Windows.Input.Cursors]::Hand
            $ir.Background = [System.Windows.Media.Brushes]::Transparent
            $tL = New-Object System.Windows.Controls.TextBlock
            $tL.Text = Lf '{0} · {1} (click to peek)' $idl.short $idl.modelBadge
            $tL.FontSize = 9.5; $tL.Foreground = New-WpfBrush '#FF9CA3AF'
            $tR = New-Object System.Windows.Controls.TextBlock
            $tR.Text = "$($idl.displayNum)$($idl.displayUnit)"
            $tR.FontFamily = 'Consolas'; $tR.FontSize = 9.5; $tR.Foreground = New-WpfBrush '#FF9CA3AF'
            $tR.HorizontalAlignment = 'Right'
            [void]$ir.Children.Add($tL); [void]$ir.Children.Add($tR)
            $ir.Tag = $idl.id
            $ir.add_MouseLeftButtonUp({
                param($sender, $e)
                $script:PinnedIdleApp = [string]$sender.Tag
                $script:FocusedApp    = [string]$sender.Tag
                Sync-WidgetUI
            })
            [void]$UI.IdlePeekList.Children.Add($ir)
        }
    }

    $skinInfo = Get-ActiveSkin $cur.id
    $acct = $script:AccountState.data
    if ($cur.id -eq 'claude' -and $script:Cfg.showAccount -and $acct) {
        # Plan and account, like clawd-usage-winwidget; red when the login has expired
        $UI.LineFooterLeft.Text = $(if ($acct.loggedIn) { "$($acct.plan) · $($acct.email)" } else { L 'Claude: not logged in - run claude /login' })
        $UI.LineFooterLeft.Foreground = New-WpfBrush $(if ($acct.loggedIn) { '#FF71717A' } else { '#FFF87171' })
    } else {
        $UI.LineFooterLeft.Text = $(if ($activeList.Count) { Lf '{0} active · skin: {1}' $activeList.Count $skinInfo.id } else { Lf 'all idle · skin: {0}' $skinInfo.id })
        $UI.LineFooterLeft.Foreground = New-WpfBrush '#FF71717A'
    }
    $UI.LineStamp.Text      = (Get-Date -Format 'HH:mm:ss')

    # Update System Tray Badge
    $trayCol = [System.Drawing.ColorTranslator]::FromHtml('#' + $heroHex.Substring(3))
    $trayTxt = $(if ($activeList.Count -eq 0) { '--' } else { "$($cur.pct)" })
    Set-TrayBadge $trayTxt $trayCol (Get-TrayTooltip $cur)
}

# Sessions hover list, service status line and the versions block (lib/online.ps1 data)
function Update-OnlineUI($cur) {
    # SESSIONS: hover for each session (working / waiting for what / idle) and its folder
    $UI.SessionsRow.ToolTip = $(if ($cur.id -eq 'claude') { Format-SessionList $cur.sessionsList } else { $cur.sessionsTxt })

    # Service status of the focused app, if it has a status page
    if ($script:Cfg.showStatus -and $cur.statusPage) {
        $svc = Format-ServiceStatus $script:NetFetch["status|$($cur.statusPage)"].data $cur.statusPage
        $UI.ServiceRow.Visibility = 'Visible'
        $UI.LineService.Text = $svc.text
        $UI.ServiceDot.Fill  = New-WpfBrush $svc.color
        $UI.ServiceRow.ToolTip = $svc.tip
        $UI.ServiceRow.Tag = $cur.statusPage
    } else {
        $UI.ServiceRow.Visibility = 'Collapsed'
    }

    # Versions: Claude Code (yellow when an update is out) and this widget
    $loc = $script:ClaudeVer.local
    $latest = $script:NetFetch['claude-latest'].data
    if ($loc) {
        if (Test-NewerVersion $latest $loc) {
            $UI.LineClaudeVer.Text = Lf 'Claude Code {0} → {1} · click to update' $loc $latest
            $UI.LineClaudeVer.Foreground = New-WpfBrush '#FFFBBF24'
            $items = Get-ClaudeChanges $loc $latest
            $lines = $(if ($null -eq $items) { @(L 'Loading what''s new...') } elseif (-not $items.Count) { @(L 'No changelog entries yet.') }
                       else { @($items | Select-Object -First 25 | ForEach-Object { "• $_" }) + $(if ($items.Count -gt 25) { Lf '...and {0} more' ($items.Count - 25) } else { @() }) })
            $UI.LineClaudeVer.ToolTip = (@((Lf 'What''s new since {0}' $loc), '') + $lines + @('', (L 'Click to run claude update'))) -join "`n"
        } else {
            $UI.LineClaudeVer.Text = $(if ($latest) { Lf 'Claude Code {0} (up to date)' $loc } else { "Claude Code $loc" })
            $UI.LineClaudeVer.Foreground = New-WpfBrush '#FF8B8B94'
            $UI.LineClaudeVer.ToolTip = L 'Click to open the Claude Code changelog'
        }
    } else {
        $UI.LineClaudeVer.Text = $(if ($script:ClaudeState.exe) { L 'Claude Code: checking version...' } else { L 'Claude Code: not installed' })
        $UI.LineClaudeVer.ToolTip = $null
    }
    $rel = $script:NetFetch['widget-release'].data
    if ($rel -and (Test-NewerVersion $rel.ver $WidgetVersion) -and $script:Cfg.checkWidgetUpdates) {
        $dl = $script:WidgetUpd
        $UI.LineWidgetVer.Text = $(if ($dl.dl -and -not $dl.dl.IsCompleted) { Lf 'Downloading AI Usage Widget {0}...' $rel.ver }
                                   elseif ($dl.failed) { Lf 'AI Usage Widget {0}: {1} - click to retry' $rel.ver $dl.failed }
                                   else { Lf 'AI Usage Widget {0} is out (you have {1}) - click to update' $rel.ver $WidgetVersion })
        $UI.LineWidgetVer.Foreground = New-WpfBrush '#FFFBBF24'
        $UI.LineWidgetVer.ToolTip = (@((Lf 'What''s new in {0}' $rel.ver), '') + @($rel.notes | Select-Object -First 20) + @('',
            $(if (Test-WidgetGitCopy) { L 'This is a git copy: click to open the release page' } else { L 'Click to download and install it; your settings stay' }))) -join "`n"
    } else {
        $UI.LineWidgetVer.Text = $(if ($rel) { Lf 'AI Usage Widget {0} (up to date)' $WidgetVersion } else { "AI Usage Widget $WidgetVersion" })
        $UI.LineWidgetVer.Foreground = New-WpfBrush '#FF8B8B94'
        $UI.LineWidgetVer.ToolTip = L 'Click to open the releases page'
    }
}

$UI.ServiceRow.add_MouseLeftButtonUp({ param($sender, $e) if ($sender.Tag) { Start-Process ([string]$sender.Tag) } })
$UI.LineClaudeVer.add_MouseLeftButtonUp({
    if (Test-NewerVersion $script:NetFetch['claude-latest'].data $script:ClaudeVer.local) { Start-ClaudeUpdate }
    else { Start-Process $ClaudeChangelogPage }
})
$UI.LineWidgetVer.add_MouseLeftButtonUp({
    $rel = $script:NetFetch['widget-release'].data
    if ($rel -and (Test-NewerVersion $rel.ver $WidgetVersion)) { Start-WidgetUpdate $rel }
    else { Start-Process "https://github.com/$($script:Cfg.updateRepo)/releases" }
})

# Wire interactive buttons on Floating Card
$UI.BtnSettings.add_MouseLeftButtonUp({ Show-SettingsDialog })
$UI.BtnToggle.add_MouseLeftButtonUp({ Set-DetailsExpanded (-not [bool]$script:Cfg.expanded) })
$UI.BtnHide.add_MouseLeftButtonUp({ Toggle-FlyoutWindow })
$UI.BtnExit.add_MouseLeftButtonUp({ Stop-AllAndExit })
$UI.MascotArea.add_MouseLeftButtonUp({ Invoke-MascotClick })
$UI.MascotArea.add_MouseRightButtonUp({ Open-MascotContextMenu })

# Prevent UI handler exceptions from terminating widget
[System.Windows.Threading.Dispatcher]::CurrentDispatcher.add_UnhandledException({
    param($s, $e)
    $e.Handled = $true
    try {
        $ex = $e.Exception
        $pos = ''
        while ($ex) {
            if ($ex -is [System.Management.Automation.IContainsErrorRecord] -and $ex.ErrorRecord.InvocationInfo) {
                $pos = ($ex.ErrorRecord.InvocationInfo.PositionMessage -replace '\s+', ' ')
                if ($ex.ErrorRecord.ScriptStackTrace) { $pos += "`tstack: " + ($ex.ErrorRecord.ScriptStackTrace -replace '\r?\n', ' <- ') }
                break
            }
            $ex = $ex.InnerException
        }
        Write-WidgetLog 'ui' "$($e.Exception.Message)`t$pos"
    } catch {}
})

# Initial telemetry collection & window show
Update-AllProviders
Update-OnlineProbes
Sync-WidgetUI

if ($script:Cfg.showPill) {
    $pillWin.Show()
    Force-ShowNoActivate $pillWin $false
    Update-PillPosition
}
if ($script:FlyoutOpen) {
    $win.Show()
    Force-ShowNoActivate $win $true
    Update-FlyoutPosition
}

Start-MascotAct 'jump'

# 1. Mascot, Sky & Taskbar Z-Order Timer (75 ms)
$script:ZOrderTick = 0
$animTimer = New-Object System.Windows.Threading.DispatcherTimer
$animTimer.Interval = [TimeSpan]::FromMilliseconds(75)
$animTimer.add_Tick({
    # Check if user double-clicked start-widget.vbs again to wake/reveal windows
    if ($script:WakeEvent -and $script:WakeEvent.WaitOne(0)) {
        if ($script:Cfg.showPill) {
            $pillWin.Show()
            Force-ShowNoActivate $pillWin $false
            Update-PillPosition
        }
        $script:FlyoutOpen = $true
        $win.Show()
        Force-ShowNoActivate $win $true
        Update-FlyoutPosition
    }

    Sync-PillToTaskbar

    # Hide the card when the user clicks anywhere that isn't one of our own windows
    # (card, pill, settings, right-click menu, tray menu all belong to this process)
    $clicks = [Aiw.OutsideClick]::Count
    if ($clicks -ne $script:SeenClicks) {
        $script:SeenClicks = $clicks
        if ($script:FlyoutOpen -and $win.IsVisible -and $script:Cfg.hideFlyoutOnOutsideClick -and
            [Aiw.OutsideClick]::LastPressOwnerPid() -ne $PID) {
            $script:FlyoutOpen   = $false
            $script:LastAutoHide = Get-Date
            $win.Hide()
        }
    }

    $script:ZOrderTick++
    if ($script:ZOrderTick % 12 -eq 0) {
        Keep-PillAboveTaskbar
    }

    Step-TaskbarPill

    if (-not $win.IsVisible) { return }
    $curSnap = $script:Snapshots[$script:FocusedApp]
    if ($script:Cfg.showSky)    { Step-CardSky $script:FocusedApp }         # hidden blocks cost nothing
    if ($script:Cfg.showMascot) { Step-Mascot $script:FocusedApp $curSnap }
})
$animTimer.Start()
if (-not $env:AIW_SMOKE) {
    [Aiw.OutsideClick]::Start()
    [Aiw.PillDock]::Enabled   = ($null -eq $script:Cfg.pillLeft)
    [Aiw.PillDock]::FloatMode = ($script:Cfg.pillOnAutoHide -eq 'float')
    [Aiw.PillDock]::Start((New-Object System.Windows.Interop.WindowInteropHelper $pillWin).EnsureHandle())
}

# 2. Telemetry & Hot-Reload Refresh Timer
$script:RefreshCount = 0
$refreshTimer = New-Object System.Windows.Threading.DispatcherTimer
$refreshTimer.Interval = [TimeSpan]::FromSeconds([math]::Max(3, [int]$script:Cfg.refreshSeconds))
$refreshTimer.add_Tick({
    if (Test-ConfigChanged) { Apply-WindowPrefs }
    Update-AllProviders
    Update-OnlineProbes   # status pages, account, versions, widget release (all in the background)
    Update-HistorySamples # one sample per real reading, for the 7-day chart
    Update-Weather        # live weather for the real sky (background, every weatherIntervalSeconds)
    Update-PanelTick      # Clawd's panel: reminders, tasks, actions, tips, badge (lib/panel-host.ps1)
    Sync-WidgetUI
    Update-LimitAlerts
    # Hand unused memory back to Windows: shortly after start, then every ~2 minutes
    $script:RefreshCount++
    if ($script:RefreshCount -eq 3 -or $script:RefreshCount % 15 -eq 0) { Optimize-WidgetMemory }
})
$refreshTimer.Start()

# Smoke-test automation hook (renders HiDPI screenshots of pill + all 4 app cards & exits cleanly)
if ($env:AIW_SMOKE -eq '1') {
    try {
        # Wait briefly if OpenChamber async node probe is running on first pass
        if ($script:OCState -and $script:OCState.probeProc) {
            [void]$script:OCState.probeProc.WaitForExit(2000)
        }
        # ...and for the first `claude -p /usage` probe, so the report shows real plan usage
        if ($script:ClaudeState -and $script:ClaudeState.probeProc) {
            [void]$script:ClaudeState.probeProc.WaitForExit(30000)
        }
        if ($script:AgState -and $script:AgState.probeProc) {
            [void]$script:AgState.probeProc.WaitForExit(30000)
        }
        Update-AllProviders
        Sync-WidgetUI

        if ($env:AIW_SCREENSHOT_DIR -and (Test-Path $env:AIW_SCREENSHOT_DIR)) {
            $saveWindowPng = {
                param($targetWin, [string]$outPath)
                $targetWin.UpdateLayout()
                $k = 2.0
                $bw = [int][math]::Ceiling($targetWin.ActualWidth * $k)
                $bh = [int][math]::Ceiling($targetWin.ActualHeight * $k)
                if ($bw -le 0 -or $bh -le 0) { return }
                $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $bw, $bh, (96.0 * $k), (96.0 * $k), ([System.Windows.Media.PixelFormats]::Pbgra32)
                $rtb.Render($targetWin)
                $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
                $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
                $fs = [System.IO.File]::Create($outPath)
                try { $enc.Save($fs) } finally { $fs.Close() }
            }

            if (-not $pillWin.IsVisible) { $pillWin.Show() }
            if (-not $win.IsVisible)     { $win.Show() }

            # Capture all 4 pill styles + default pill.png
            $savedPillStyle = $script:Cfg.pillStyle
            foreach ($ps in @('terrarium', 'mascot-bars', 'rings', 'capsules')) {
                $script:Cfg.pillStyle = $ps
                Build-TaskbarPill (Get-ActiveSnapshots)
                Step-TaskbarPill
                & $saveWindowPng $pillWin ([System.IO.Path]::Combine($env:AIW_SCREENSHOT_DIR, "pill-$ps.png"))
            }
            $script:Cfg.pillStyle = $savedPillStyle
            Build-TaskbarPill (Get-ActiveSnapshots)
            Step-TaskbarPill
            & $saveWindowPng $pillWin ([System.IO.Path]::Combine($env:AIW_SCREENSHOT_DIR, 'pill.png'))
            foreach ($aid in @('claude', 'codex', 'antigravity', 'openchamber')) {
                $script:PinnedIdleApp = $aid
                $script:FocusedApp    = $aid
                $script:Mz.act        = $null
                Sync-WidgetUI
                for ($step = 0; $step -lt 4; $step++) {
                    Step-CardSky $aid
                    Step-Mascot $aid $script:Snapshots[$aid]
                }
                & $saveWindowPng $win ([System.IO.Path]::Combine($env:AIW_SCREENSHOT_DIR, "card-$aid.png"))
            }
        }
        if ($env:AIW_READY_FILE) {
            $report = [ordered]@{
                version   = $WidgetVersion
                pid       = $PID
                activeIds = @((Get-ActiveSnapshots) | ForEach-Object { $_.id })
                models    = [ordered]@{}
                metrics   = [ordered]@{}
            }
            foreach ($k in $script:Snapshots.Keys) {
                $report.models[$k]  = $script:Snapshots[$k].modelBadge
                $report.metrics[$k] = "$($script:Snapshots[$k].displayNum)$($script:Snapshots[$k].displayUnit)"
            }
            [System.IO.File]::WriteAllText($env:AIW_READY_FILE, ($report | ConvertTo-Json -Depth 4), [System.Text.Encoding]::UTF8)
        }
        # UI interaction tests (tools\ui-tests.ps1) run inside the live widget; failures are
        # written to the smoke log, which makes tools\smoke.ps1 fail
        if ($env:AIW_UI_TESTS -and (Test-Path $env:AIW_UI_TESTS)) { . $env:AIW_UI_TESTS }
    } catch {
        Write-WidgetLog 'smoke' "$($_.Exception.Message)`t$($_.InvocationInfo.PositionMessage -replace '\s+', ' ')"
    } finally {
        Stop-AllAndExit
        exit 0
    }
}

[System.Windows.Threading.Dispatcher]::Run()
