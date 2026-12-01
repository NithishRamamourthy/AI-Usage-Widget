# ------------------------------------------------------------------- tray ----
# Dynamic system tray icon + right-click menu + Mascot developer/skin context menu.

$script:Notify = New-Object System.Windows.Forms.NotifyIcon
$script:Notify.Text    = 'AI Usage Taskbar Widget'
$script:Notify.Visible = $true
$script:LastIconHandle = [IntPtr]::Zero

# "Claude: 55% (OPUS 5.5) · resets in 2h 10m", or "· resets 14:50" / "tmrw 01:00" with
# trayResetClock. Windows cuts tray tooltips at 63 characters.
function Get-TrayTooltip($snap) {
    $name = (Get-Culture).TextInfo.ToTitleCase((([string]$snap.title) -replace '\s*USAGE$', '').ToLower())
    $tip = "${name}: $($snap.displayNum)$($snap.displayUnit) ($($snap.modelBadge))"
    $r = $snap.resetAt
    if ($r -is [datetime] -and $r -gt (Get-Date)) {
        if ($script:Cfg.trayResetClock) {
            $day = $(if ($r.Date -eq (Get-Date).Date) { '' } elseif ($r.Date -eq (Get-Date).Date.AddDays(1)) { 'tmrw ' } else { $r.ToString('ddd ') })
            $tip += " · resets $day$($r.ToString('HH:mm'))"
        } else {
            $tip += " · resets in $(Format-ResetSpan $r)"
        }
    }
    return $tip
}

function Set-TrayBadge([string]$text, [System.Drawing.Color]$color, [string]$tooltip) {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode     = 'AntiAlias'
        $g.TextRenderingHint = 'ClearTypeGridFit'
        $g.Clear([System.Drawing.Color]::Transparent)
        $brush = New-Object System.Drawing.SolidBrush $color
        $g.FillEllipse($brush, 1, 1, 29, 29)
        $brush.Dispose()

        $size = $(if ($text.Length -ge 3) { 12 } else { 15 })
        $font = New-Object System.Drawing.Font 'Segoe UI', $size, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
        $fmt  = New-Object System.Drawing.StringFormat
        $fmt.Alignment     = 'Center'
        $fmt.LineAlignment = 'Center'
        $rect = New-Object System.Drawing.RectangleF 0, 0, 32, 32
        $g.DrawString($text, $font, [System.Drawing.Brushes]::Black, $rect, $fmt)
        $font.Dispose(); $fmt.Dispose()
    } finally {
        $g.Dispose()
    }

    $h = $bmp.GetHicon()
    $script:Notify.Icon = [System.Drawing.Icon]::FromHandle($h)
    if ($script:LastIconHandle -ne [IntPtr]::Zero) {
        [void][Win32.IconUtil]::DestroyIcon($script:LastIconHandle)
    }
    $script:LastIconHandle = $h
    $bmp.Dispose()

    if ($tooltip) {
        $script:Notify.Text = $tooltip.Substring(0, [math]::Min(63, $tooltip.Length))
    }
}

# ------------------------------------------------------------ limit alerts ----
# Windows notification when a real (non-estimate) limit crosses warnPercent / critPercent.
# Each threshold fires once; it re-arms when the % falls back below it (window reset).
# The first reading after launch only records the level, so restarts don't repeat alerts.
$script:AlertLevel = @{}

function Update-LimitAlerts {
    $warn = [double]$script:Cfg.warnPercent
    $crit = [double]$script:Cfg.critPercent
    foreach ($id in @($script:Snapshots.Keys)) {
        $s = $script:Snapshots[$id]
        if (-not $s -or -not $s.enabled -or $s.isEstimate -or $null -eq $s.pct) { continue }
        $pct = [double]$s.pct
        $level = $(if ($pct -ge $crit) { 2 } elseif ($pct -ge $warn) { 1 } else { 0 })
        if (-not $script:AlertLevel.ContainsKey($id)) { $script:AlertLevel[$id] = $level; continue }
        $prev = $script:AlertLevel[$id]
        $script:AlertLevel[$id] = $level
        if ($level -le $prev -or -not $script:Cfg.notifyOnLimits) { continue }

        $name  = $(if ($script:Providers[$id].title) { (Get-Culture).TextInfo.ToTitleCase(($script:Providers[$id].title -replace '\s*USAGE$', '').ToLower()) } else { $id })
        $title = "$name at $($s.displayNum)$($s.displayUnit)" + $(if ($level -eq 2) { ' - nearly at the limit' } else { '' })
        $text  = $(if ($s.resetLine) { [string]$s.resetLine } else { 'Usage limit warning' })
        $icon  = $(if ($level -eq 2) { [System.Windows.Forms.ToolTipIcon]::Warning } else { [System.Windows.Forms.ToolTipIcon]::Info })
        Show-LimitAlert $title $text $icon
    }
}

# Separate so tests can replace it instead of popping real notifications
function Show-LimitAlert([string]$title, [string]$text, $icon) {
    try { $script:Notify.ShowBalloonTip(8000, $title, $text, $icon) } catch {}
}

function Stop-AllAndExit {
    try { [Aiw.OutsideClick]::Stop() } catch {}
    try { [Aiw.PillDock]::Stop() } catch {}
    try { Save-Config $script:Cfg } catch {}
    foreach ($p in @($script:ClaudeState.probeProc, $script:AgState.probeProc, $script:OCState.probeProc)) {
        if ($p -and -not $p.HasExited) {
            try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch {}
        }
    }
    foreach ($f in @($script:ClaudeState.probeFile, $script:ClaudeState.errFile,
                     $script:AgState.probeFile, $script:AgState.errFile, $script:AgState.logFile,
                     $script:OCState.probeFile, $script:OCState.errFile)) {
        if ($f -and (Test-Path $f)) { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    }
    $script:Notify.Visible = $false
    $script:Notify.Dispose()
    if ($script:LastIconHandle -ne [IntPtr]::Zero) {
        [void][Win32.IconUtil]::DestroyIcon($script:LastIconHandle)
    }
    try { if ($script:SettingsWin) { $script:SettingsWin.Close() } } catch {}
    try { $pillWin.Close() } catch {}
    try { $win.Close() } catch {}
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown()
}

# WinForms Tray Context Menu
$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miToggle = $trayMenu.Items.Add('Show / Hide Floating Card')
$miToggle.add_Click({ Toggle-FlyoutWindow })
$miCustom = $trayMenu.Items.Add('Customize Skins & Themes...')
$miCustom.add_Click({ Show-SettingsDialog })
$miResetPos = $trayMenu.Items.Add('Reset Dock Positions')
$miResetPos.add_Click({
    $script:Cfg.pillLeft   = $null; $script:Cfg.pillTop   = $null
    $script:Cfg.flyoutLeft = $null; $script:Cfg.flyoutTop = $null
    Save-Config $script:Cfg
    Update-PillPosition
    Update-FlyoutPosition
})
$miFolder = $trayMenu.Items.Add('Open Widget Folder')
$miFolder.add_Click({ Start-Process explorer.exe -ArgumentList "`"$($script:Root)`"" })
[void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miExit = $trayMenu.Items.Add('Exit')
$miExit.add_Click({ Stop-AllAndExit })
$script:Notify.ContextMenuStrip = $trayMenu

$script:Notify.add_MouseClick({
    param($s, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Toggle-FlyoutWindow }
})

# Mascot Right-Click Menu (Skins, Animations, Developer Moods)
function Open-MascotContextMenu {
    $cm = New-Object System.Windows.Controls.ContextMenu
    $aid = $script:FocusedApp

    # 1. Skins Submenu
    $mSkins = New-Object System.Windows.Controls.MenuItem
    $mSkins.Header = "Skin ($aid)"
    $curSkin = (Get-AppCfg $aid).skin
    foreach ($sk in (Get-SkinsForApp $aid).Values) {
        $item = New-Object System.Windows.Controls.MenuItem
        $item.Header = $sk.name
        $item.IsCheckable = $true
        $item.IsChecked = ($sk.id -eq $curSkin)
        # Values travel via Tag: GetNewClosure() would hide $script: state from the handler
        $item.Tag = $sk.id
        $item.add_Click({
            param($sender, $e)
            $ac = Get-AppCfg $script:FocusedApp
            $ac.skin = [string]$sender.Tag
            Save-Config $script:Cfg
        })
        [void]$mSkins.Items.Add($item)
    }
    [void]$cm.Items.Add($mSkins)

    # 2. Play Animation Submenu
    $mActs = New-Object System.Windows.Controls.MenuItem
    $mActs.Header = 'Play Animation'
    foreach ($actName in @('jump', 'turn', 'coin-hop', 'peekaboo', 'waddle', 'celebrate', 'sneeze', 'wink', 'boop', 'soul')) {
        $item = New-Object System.Windows.Controls.MenuItem
        $item.Header = $actName
        $item.Tag = $actName
        $item.add_Click({ param($sender, $e); Start-MascotAct ([string]$sender.Tag) })
        [void]$mActs.Items.Add($item)
    }
    [void]$cm.Items.Add($mActs)

    # 3. Force Mood Submenu
    $mMood = New-Object System.Windows.Controls.MenuItem
    $mMood.Header = 'Mascot Mood'
    foreach ($md in @('auto', 'work', 'idle', 'wait', 'sleep', 'dead')) {
        $item = New-Object System.Windows.Controls.MenuItem
        $item.Header = $md
        $item.IsCheckable = $true
        $item.IsChecked = $(if ($md -eq 'auto') { $null -eq $script:Mz.forceMood } else { $script:Mz.forceMood -eq $md })
        $item.Tag = $md
        $item.add_Click({
            param($sender, $e)
            $mVal = [string]$sender.Tag
            $script:Mz.forceMood = $(if ($mVal -eq 'auto') { $null } else { $mVal })
        })
        [void]$mMood.Items.Add($item)
    }
    [void]$cm.Items.Add($mMood)

    [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator))
    $mEdit = New-Object System.Windows.Controls.MenuItem
    $mEdit.Header = 'Customize Widget...'
    $mEdit.add_Click({ Show-SettingsDialog })
    [void]$cm.Items.Add($mEdit)

    $cm.IsOpen = $true
}
