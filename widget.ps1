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

$WidgetVersion     = '1.0.0'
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
foreach ($mod in @('config', 'theme', 'skins', 'window', 'hearts', 'scenes', 'mascot', 'providers', 'settings', 'tray')) {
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
}
Set-DetailsExpanded ([bool]$script:Cfg.expanded)

function Build-TaskbarPill($activeList) {
    $PillUI.PillItems.Children.Clear()

    if ($activeList.Count -eq 0) {
        if ($script:Cfg.idleBehavior -eq 'hide') {
            if ($pillWin.IsVisible) { $pillWin.Hide() }
            return
        }
        if (-not $pillWin.IsVisible -and $script:Cfg.showPill) { $pillWin.Show() }

        $chip = New-Object System.Windows.Controls.Border
        $chip.Background = [System.Windows.Media.Brushes]::Transparent
        $chip.Padding    = '3,1,3,1'
        $chip.Cursor     = [System.Windows.Input.Cursors]::Hand
        $row = New-Object System.Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'

        $dot = New-Object System.Windows.Shapes.Ellipse
        $dot.Width = 6; $dot.Height = 6; $dot.Fill = New-WpfBrush '#FF71717A'
        $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,0,5,0'

        $lbl = New-Object System.Windows.Controls.TextBlock
        $lbl.Text = 'AI Idle'; $lbl.FontFamily = 'Consolas'; $lbl.FontSize = 10.5
        $lbl.Foreground = New-WpfBrush '#FF8B8B94'; $lbl.VerticalAlignment = 'Center'

        [void]$row.Children.Add($dot)
        [void]$row.Children.Add($lbl)
        $chip.Child = $row
        $chip.add_MouseLeftButtonUp({ Toggle-FlyoutWindow })
        [void]$PillUI.PillItems.Children.Add($chip)
        Update-PillPosition
        return
    }

    if (-not $pillWin.IsVisible -and $script:Cfg.showPill) { $pillWin.Show() }

    for ($i = 0; $i -lt $activeList.Count; $i++) {
        $s = $activeList[$i]
        if ($i -gt 0) {
            $sep = New-Object System.Windows.Controls.Border
            $sep.Width = 1; $sep.Height = 13; $sep.Background = New-WpfBrush '#24FFFFFF'
            $sep.Margin = '4,0,4,0'
            [void]$PillUI.PillItems.Children.Add($sep)
        }

        $isFocused = ($s.id -eq $script:FocusedApp) -and $script:FlyoutOpen
        $lvlHex = Get-LevelHex $s.pct
        $valHex = $(if ($lvlHex) { $lvlHex } else { $s.mainColor })

        $chip = New-Object System.Windows.Controls.Border
        $chip.CornerRadius = 4
        $chip.Padding      = '5,2,5,2'
        $chip.Cursor       = [System.Windows.Input.Cursors]::Hand
        $chip.Background   = New-WpfBrush $(if ($isFocused) { '#22FFFFFF' } else { '#00000000' })
        $chip.ToolTip      = "$($s.title) · $($s.modelBadge) · $($s.displayNum)$($s.displayUnit)"

        $row = New-Object System.Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'
        $row.VerticalAlignment = 'Center'

        # Mascot color square badge
        $sq = New-Object System.Windows.Shapes.Rectangle
        $sq.Width = 7; $sq.Height = 7; $sq.RadiusX = 1.5; $sq.RadiusY = 1.5
        $sq.Fill = New-WpfBrush $s.pillColor
        $sq.VerticalAlignment = 'Center'; $sq.Margin = '0,0,4,0'
        [void]$row.Children.Add($sq)

        # Short label
        $code = New-Object System.Windows.Controls.TextBlock
        $code.Text = $s.short; $code.FontFamily = 'Consolas'; $code.FontSize = 10
        $code.FontWeight = 'Bold'; $code.Foreground = New-WpfBrush '#FFD4D4D8'
        $code.VerticalAlignment = 'Center'; $code.Margin = '0,0,4,0'
        [void]$row.Children.Add($code)

        # Mini progress bar
        $barBg = New-Object System.Windows.Controls.Border
        $barBg.Width = 22; $barBg.Height = 4; $barBg.CornerRadius = 2
        $barBg.Background = New-WpfBrush '#28FFFFFF'
        $barBg.VerticalAlignment = 'Center'; $barBg.Margin = '0,0,4,0'
        $barFg = New-Object System.Windows.Controls.Border
        $barFg.HorizontalAlignment = 'Left'; $barFg.CornerRadius = 2
        $barFg.Width = [math]::Max(0.0, [math]::Min(22.0, 22.0 * ($s.pct / 100.0)))
        $barFg.Background = New-WpfBrush $valHex
        $barBg.Child = $barFg
        [void]$row.Children.Add($barBg)

        # Value readout
        $val = New-Object System.Windows.Controls.TextBlock
        $second = $(if ($script:Cfg.pillShowSecondLimit -and $null -ne $s.pct2) { "·$($s.pct2)" } else { '' })
        $val.Text = "$($s.displayNum)$second$(if ($s.displayUnit -eq '%') { '%' } else { '' })"
        if ($second) { $chip.ToolTip = "$($chip.ToolTip) · other limit $($s.pct2)%" }
        $val.FontFamily = 'Consolas'; $val.FontSize = 10; $val.FontWeight = 'SemiBold'
        $val.Foreground = New-WpfBrush $valHex
        $val.VerticalAlignment = 'Center'
        [void]$row.Children.Add($val)

        $chip.Child = $row
        # Pass the app id via Tag: GetNewClosure() would hide $script: state from the handler
        $chip.Tag = $s.id
        $chip.add_MouseLeftButtonUp({
            param($sender, $e)
            $aid = [string]$sender.Tag
            $script:PinnedIdleApp = $null
            if ($script:FocusedApp -eq $aid -and $script:FlyoutOpen) {
                Toggle-FlyoutWindow
            } else {
                $script:FocusedApp = $aid
                if (-not $script:FlyoutOpen) { Toggle-FlyoutWindow }
                Sync-WidgetUI
            }
        })

        [void]$PillUI.PillItems.Children.Add($chip)
    }
    Update-PillPosition
}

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
    $UI.BarRow1.Background     = New-WpfBrush $cur.row1Color

    $UI.LblRow2.Text           = $cur.row2Lbl
    $UI.ValRow2.Text           = $cur.row2Val
    $UI.BarRow2.Width          = [math]::Max(0.0, [math]::Min($BarMaxWidth, $BarMaxWidth * ($cur.row2Pct / 100.0)))
    $UI.BarRow2.Background     = New-WpfBrush $cur.row2Color

    $UI.ValSessions.Text       = $cur.sessionsTxt
    $UI.LineStatus.Text        = $cur.statusTxt
    $UI.StatusDot.Fill         = New-WpfBrush $(if ($cur.active) { $heroHex } else { '#FF71717A' })

    $UI.LineDay1.Text          = $cur.dayLine1
    $UI.LineDay2.Text          = $cur.dayLine2

    # Populate Idle Peek List inside Details
    $UI.IdlePeekList.Children.Clear()
    if ($idleList.Count -eq 0) {
        $noneLbl = New-Object System.Windows.Controls.TextBlock
        $noneLbl.Text = 'All enabled apps are currently active!'
        $noneLbl.FontSize = 9.5; $noneLbl.Foreground = New-WpfBrush '#FF71717A'
        [void]$UI.IdlePeekList.Children.Add($noneLbl)
    } else {
        foreach ($idl in $idleList) {
            $ir = New-Object System.Windows.Controls.Grid
            $ir.Margin = '0,0,0,3'; $ir.Cursor = [System.Windows.Input.Cursors]::Hand
            $ir.Background = [System.Windows.Media.Brushes]::Transparent
            $tL = New-Object System.Windows.Controls.TextBlock
            $tL.Text = "$($idl.short) · $($idl.modelBadge) (click to peek)"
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
    $UI.LineFooterLeft.Text = "$(if ($activeList.Count) { "$($activeList.Count) active" } else { 'all idle' }) · skin: $($skinInfo.id)"
    $UI.LineStamp.Text      = (Get-Date -Format 'HH:mm:ss')

    # Update System Tray Badge
    $trayCol = [System.Drawing.ColorTranslator]::FromHtml('#' + $heroHex.Substring(3))
    $trayTxt = $(if ($activeList.Count -eq 0) { '--' } else { "$($cur.pct)" })
    Set-TrayBadge $trayTxt $trayCol "$($cur.title): $($cur.displayNum)$($cur.displayUnit) ($($cur.modelBadge))"
}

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

    if (-not $win.IsVisible) { return }
    $curSnap = $script:Snapshots[$script:FocusedApp]
    Step-SkyScene $script:FocusedApp
    Step-Mascot $script:FocusedApp $curSnap
})
$animTimer.Start()
if (-not $env:AIW_SMOKE) { [Aiw.OutsideClick]::Start() }

# 2. Telemetry & Hot-Reload Refresh Timer
$refreshTimer = New-Object System.Windows.Threading.DispatcherTimer
$refreshTimer.Interval = [TimeSpan]::FromSeconds([math]::Max(3, [int]$script:Cfg.refreshSeconds))
$refreshTimer.add_Tick({
    if (Test-ConfigChanged) { Apply-WindowPrefs }
    Update-AllProviders
    Sync-WidgetUI
    Update-LimitAlerts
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

            & $saveWindowPng $pillWin ([System.IO.Path]::Combine($env:AIW_SCREENSHOT_DIR, 'pill.png'))
            foreach ($aid in @('claude', 'codex', 'antigravity', 'openchamber')) {
                $script:PinnedIdleApp = $aid
                $script:FocusedApp    = $aid
                $script:Mz.act        = $null
                Sync-WidgetUI
                for ($step = 0; $step -lt 4; $step++) {
                    Step-SkyScene $aid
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
