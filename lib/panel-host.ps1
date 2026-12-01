# ------------------------------------------------------------- panel host ----
# Hosts Clawd's panel, ported from clawd-usage-winwidget (MIT, see THIRD_PARTY_NOTICES.md;
# the modules are in lib/ported/): the chat with Clawd, reminders and lists, recurring
# tasks, one-click actions and tips about the computer. This file gives the ported modules
# what the original widget around them provided, loads them, adds the header icon that
# opens the panel, and runs their per-refresh work.

# ---- adapter ----
$script:ClaudeExe = $script:ClaudeState.exe
$script:IsAdmin   = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$notify           = $script:Notify                 # the original's name for the tray icon

# The original's current /usage reading (tasks wait while the session or the week is high)
$script:Usage = $null
function Sync-PanelUsage { $script:Usage = $script:ClaudeState.usage }

# Smoke tests get a throwaway home for Clawd, so they never create ~\Clawd
if ($env:AIW_SMOKE) { $script:Cfg.clawdHome = [System.IO.Path]::Combine($env:TEMP, "aiw-clawd-$PID") }

# Clawd's home: the chat works there; reminders, lists, tasks, actions and tips.md live there
function Get-ClawdHome {
    $d = [string]$script:Cfg.clawdHome
    if (-not $d) { $d = [System.IO.Path]::Combine($env:USERPROFILE, 'Clawd') }
    $d = [Environment]::ExpandEnvironmentVariables($d).TrimEnd('\')
    if (-not [System.IO.Directory]::Exists($d)) { try { [void][System.IO.Directory]::CreateDirectory($d) } catch {} }
    return $d
}
# Claude Code's global config (trusted folders...)
function Get-ClaudeGlobalConfigPath {
    if (([string]$env:CLAUDE_CONFIG_DIR).Trim()) { return [System.IO.Path]::Combine((Get-ClaudeConfigDir), '.claude.json') }
    return [System.IO.Path]::Combine($env:USERPROFILE, '.claude.json')
}
# Live local Claude Code sessions, as the Claude provider read them this refresh
function Get-Sessions {
    $sn = $script:Snapshots['claude']
    if (-not $sn) { return ,@() }
    return ,@($sn.sessionsList | Where-Object { $_ -and -not $_.host })
}
# The panel keeps the original's dark colours: no theme brushes to swap in
function Convert-ThemeXaml([string]$xaml) { return $xaml }
function Add-ThemeTo($window, [switch]$Pattern) { }

# ---- load the panel modules (in the original's order) ----
$script:PanelLoadErrors = @()
foreach ($mod in 'launch', 'clawd-session', 'advisor', 'reminders', 'lists', 'chat', 'tasks', 'actions', 'panel', 'panel-pages', 'panel-jobs', 'remind-popup') {
    try { . ([System.IO.Path]::Combine($script:Root, 'lib', 'ported', "$mod.ps1")) }
    catch {
        $script:PanelLoadErrors += $mod
        Write-WidgetLog "panel $mod" "could not load: $($_.Exception.Message)`t$($_.InvocationInfo.PositionMessage -replace '\s+', ' ')"
    }
}
$script:PanelOk = -not $script:PanelLoadErrors.Count

# ---- header icon: opens the panel; shows what is waiting there ----
# The panel opens on button up: on button down the card itself takes focus, which would hide it
if ($script:PanelOk) {
    $UI.TipBadge.Visibility = 'Visible'
    $UI.TipBadge.add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true })
    $UI.TipBadge.add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Show-Panel })
    # A reminder's Windows notification clicked: straight to the panel
    $script:Notify.add_BalloonTipClicked({ if ($advWin -and -not $advWin.IsVisible) { Show-Panel } })
}

# ---- per refresh (from the original's update loop) ----
function Update-PanelTick {
    if (-not $script:PanelOk) { return }
    Sync-PanelUsage
    $ss = @(Get-Sessions)
    try { Update-ClawdSession $ss } catch { Write-WidgetLog 'clawd-session' $_.Exception.Message }
    foreach ($step in @(
        @('advisor',   { Update-Advisor }),
        @('reminders', { if ($script:Cfg.showReminders) { Update-Reminders } }),
        @('tasks',     { Update-Tasks }),
        @('actions',   { Update-Actions }),
        @('feed',      { Update-RemoteFeed }),
        @('badge',     { Update-Badge }),
        @('panel',     { if ($advWin.IsVisible) { Update-Panel } }))) {
        try { & $step[1] } catch { Write-WidgetLog "panel $($step[0])" "$($_.Exception.Message)`t$($_.InvocationInfo.PositionMessage -replace '\s+', ' ')" }
    }
}
