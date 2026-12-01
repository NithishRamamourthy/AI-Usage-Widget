# ------------------------------------------------------------------ window ----
# Loads taskbar-pill.xaml + widget.xaml, applies Win32 WS_EX_NOACTIVATE / WS_EX_TOOLWINDOW,
# explicitly forces ShowWindow + HWND_TOPMOST (defeating wscript SW_HIDE inheritance),
# and docks the pill directly onto the Windows 11 Taskbar beside TrayNotifyWnd.

Add-Type -Namespace Win32 -Name WinStyle -MemberDefinition @'
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern int GetWindowLong(System.IntPtr hWnd, int nIndex);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern int SetWindowLong(System.IntPtr hWnd, int nIndex, int dwNewLong);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);

    [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetWindowPos(System.IntPtr hWnd, System.IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
    public static extern System.IntPtr FindWindow(string lpClassName, string lpWindowName);

    [System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true)]
    public static extern System.IntPtr FindWindowEx(System.IntPtr hParent, System.IntPtr hChildAfter, string lpszClass, string lpszWindow);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT lpRect);
'@

# Low-level mouse hook that only records where the last button press happened.
# Windows holds every mouse event until the hook's thread answers, so the hook lives
# on its own background thread with its own message loop: the cursor never waits on
# PowerShell work. The animation tick reads Count/X/Y to close the card on outside clicks.
Add-Type -TypeDefinition @'
using System;
using System.Threading;
using System.Runtime.InteropServices;
namespace Aiw {
    public static class OutsideClick {
        delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);
        [StructLayout(LayoutKind.Sequential)] struct POINT { public int X, Y; }
        [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam, lParam; public uint time; public POINT pt; }

        [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookEx(int idHook, LowLevelMouseProc fn, IntPtr hMod, uint threadId);
        [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hhk);
        [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] static extern int GetMessage(out MSG msg, IntPtr hwnd, uint min, uint max);
        [DllImport("user32.dll")] static extern bool PostThreadMessage(uint threadId, uint msg, IntPtr w, IntPtr l);
        [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
        [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
        [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);

        static readonly LowLevelMouseProc Proc = Hook;   // kept alive for the hook's lifetime
        static IntPtr _hook = IntPtr.Zero;
        static Thread _thread;
        static uint _threadId;
        static int _count;                                // presses seen so far
        static long _point;                               // last press: X in low 32 bits, Y in high

        public static int Count { get { return Thread.VolatileRead(ref _count); } }
        public static int X { get { return (int)(Interlocked.Read(ref _point) & 0xFFFFFFFF); } }
        public static int Y { get { return (int)(Interlocked.Read(ref _point) >> 32); } }

        public static void Start() {
            if (_thread != null) return;
            _thread = new Thread(() => {
                _threadId = GetCurrentThreadId();
                _hook = SetWindowsHookEx(14 /* WH_MOUSE_LL */, Proc, GetModuleHandle(null), 0);
                MSG m;
                while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { }
                if (_hook != IntPtr.Zero) { UnhookWindowsHookEx(_hook); _hook = IntPtr.Zero; }
            });
            _thread.IsBackground = true;
            _thread.Start();
        }
        public static void Stop() {
            if (_thread == null) return;
            PostThreadMessage(_threadId, 0x0012 /* WM_QUIT */, IntPtr.Zero, IntPtr.Zero);
            _thread.Join(500);
            _thread = null;
        }
        static IntPtr Hook(int nCode, IntPtr wParam, IntPtr lParam) {
            if (nCode >= 0) {
                int msg = wParam.ToInt32();
                if (msg == 0x0201 || msg == 0x0204 || msg == 0x0207) {   // L / R / M button down
                    long x = (uint)Marshal.ReadInt32(lParam), y = Marshal.ReadInt32(lParam, 4);
                    Interlocked.Exchange(ref _point, (y << 32) | x);
                    Interlocked.Increment(ref _count);
                }
            }
            return CallNextHookEx(_hook, nCode, wParam, lParam);
        }
        // Process that owns the top-level window under the last press (0 if none)
        public static uint LastPressOwnerPid() {
            POINT p; p.X = X; p.Y = Y;
            IntPtr h = WindowFromPoint(p);
            if (h == IntPtr.Zero) return 0;
            IntPtr root = GetAncestor(h, 2 /* GA_ROOT */);
            uint pid; GetWindowThreadProcessId(root != IntPtr.Zero ? root : h, out pid);
            return pid;
        }
    }
}
'@

# Keeps the pill docked to the taskbar, frame by frame. A background thread wakes once per
# screen refresh (DwmFlush), reads the taskbar's position and, if the pill is out of place,
# moves it with one native SetWindowPos. Following on the 75 ms UI timer instead made the pill
# jump 2-3 times during the taskbar's ~200 ms auto-hide slide, which looked like stutter.
Add-Type -TypeDefinition @'
using System;
using System.Threading;
using System.Runtime.InteropServices;
namespace Aiw {
    public static class PillDock {
        [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
        [StructLayout(LayoutKind.Sequential)] struct MONITORINFO { public int cbSize; public RECT rcMonitor, rcWork; public uint dwFlags; }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string name);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string name);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
        [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
        [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr mon, ref MONITORINFO mi);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
        [DllImport("dwmapi.dll")] static extern int DwmFlush();

        static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        const uint SWP_NOSIZE = 0x0001, SWP_NOACTIVATE = 0x0010, SWP_ASYNCWINDOWPOS = 0x4000;

        public static volatile bool Enabled;     // false while the user has pinned the pill elsewhere
        public static volatile bool FloatMode;   // auto-hide taskbar: true = stay visible, false = slide with it
        static IntPtr _pill = IntPtr.Zero;
        static Thread _thread;
        static volatile bool _run;
        public static long Moves;                // how many times the pill was moved (diagnostics)
        public static bool Running { get { return _thread != null; } }

        public static void Start(IntPtr pill) {
            _pill = pill;
            if (_thread != null) return;
            _run = true;
            _thread = new Thread(Loop);
            _thread.IsBackground = true;
            _thread.Priority = ThreadPriority.AboveNormal;
            _thread.Start();
        }
        public static void Stop() {
            _run = false;
            if (_thread != null) { _thread.Join(500); _thread = null; }
        }

        static void Loop() {
            while (_run) {
                if (DwmFlush() != 0) Thread.Sleep(8);   // wait for the next composed frame
                try { Step(); } catch { }
            }
        }

        // Where the pill belongs: centred in the taskbar's height, just left of the tray icons
        public static bool TryGetTarget(out int x, out int y) {
            x = 0; y = 0;
            IntPtr pill = _pill;
            if (pill == IntPtr.Zero) return false;
            IntPtr tray = FindWindow("Shell_TrayWnd", null);
            RECT r, p;
            if (tray == IntPtr.Zero || !GetWindowRect(tray, out r) || !GetWindowRect(pill, out p)) return false;
            int tw = r.R - r.L, th = r.B - r.T;
            if (th < 28 || tw < 200 || tw <= th) return false;          // horizontal taskbars only
            double s = GetDpiForWindow(pill) / 96.0; if (s <= 0) s = 1;
            int pw = p.R - p.L, ph = p.B - p.T;

            int anchor = r.R - (int)(130 * s);
            IntPtr notify = FindWindowEx(tray, IntPtr.Zero, "TrayNotifyWnd", null);
            RECT n;
            if (notify != IntPtr.Zero && GetWindowRect(notify, out n) && n.L > r.L) anchor = n.L - (int)(6 * s);
            x = Math.Max(r.L + (int)(8 * s), anchor - pw);

            int top = r.T;
            if (FloatMode) {
                MONITORINFO mi = new MONITORINFO(); mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
                if (GetMonitorInfo(MonitorFromWindow(tray, 2 /* NEAREST */), ref mi)) {
                    RECT m = mi.rcMonitor;
                    bool atBottom = (r.T + r.B) / 2 > (m.T + m.B) / 2;
                    bool hidden = atBottom ? r.B > m.B + 2 : r.T < m.T - 2;
                    if (hidden) top = atBottom ? m.B - th : m.T;
                }
            }
            y = top + (th - ph) / 2;
            return true;
        }

        static void Step() {
            IntPtr pill = _pill;
            if (!Enabled || pill == IntPtr.Zero || !IsWindowVisible(pill)) return;
            int x, y;
            if (!TryGetTarget(out x, out y)) return;
            RECT p;
            if (!GetWindowRect(pill, out p) || (p.L == x && p.T == y)) return;
            // Async: never blocks this thread on the UI thread; also re-asserts topmost so the
            // pill stays above the taskbar while it slides
            SetWindowPos(pill, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
            Interlocked.Increment(ref Moves);
        }
    }
}
'@

$GWL_EXSTYLE       = -20
$WS_EX_TOOLWINDOW  = 0x00000080
$WS_EX_NOACTIVATE  = 0x08000000
$SW_SHOWNOACTIVATE = 4
$SW_SHOW           = 5
$HWND_TOPMOST      = [IntPtr]::new(-1)
$SWP_NOMOVE        = 0x0002
$SWP_NOSIZE        = 0x0001
$SWP_NOACTIVATE    = 0x0010
$SWP_SHOWWINDOW    = 0x0040

# 1. Load Taskbar Pill Window
[xml]$pillXml = [System.IO.File]::ReadAllText((Join-Path $script:Root 'taskbar-pill.xaml'), [System.Text.Encoding]::UTF8)
$pillWin = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $pillXml))
$PillUI = @{
    PillRoot  = $pillWin.FindName('PillRoot')
    PillItems = $pillWin.FindName('PillItems')
}

# 2. Load Main Floating Widget Card Window
[xml]$winXml = [System.IO.File]::ReadAllText((Join-Path $script:Root 'widget.xaml'), [System.Text.Encoding]::UTF8)
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $winXml))

$UI = @{}
foreach ($n in @(
    'RootBorder','RootGrid','PatternCanvas','SceneBackCanvas','ContentStack',
    'ActiveTabsRow','ActiveTabsPanel','LblAppTitle','ModelBadgeBorder','LblModelBadge',
    'Hearts','BtnSettings','BtnToggle','BtnHide','BtnExit',
    'Sky','SkyFx','PctText','PctSign',
    'MascotArea','Mascot','MascotBody','MascotVisor','MascotEyes','MascotAccent',
    'MascotFx','MascotSand','MascotSkinLayer','MascotSweat','MascotOrbits',
    'MascotZ','MascotBubble','MascotLove','MascotSoul','MascotTag',
    'BarMain','LineReset','LblRow1','ValRow1','BarRow1',
    'Row2Grid','LblRow2','ValRow2','Row2BarBg','BarRow2',
    'LblSessions','ValSessions','StatusRow','StatusDot','LineStatus',
    'DetailsPanel','LineDay1','LineDay2','IdlePeekList','SessionsRow','StatsBlock',
    'ServiceRow','ServiceDot','LineService','VersionBlock','LineClaudeVer','LineWidgetVer',
    'HistPanel','HistChart','HistDays','HistCaption','ProjPanel','ProjRows','TipBadge','TipIcon','TipCount',
    'LineFooterLeft','LineStamp'
)) {
    $UI[$n] = $win.FindName($n)
}

$BarMaxWidth = 252.0
$pillWin.WindowStartupLocation = 'Manual'
$win.WindowStartupLocation     = 'Manual'

function Apply-WindowPrefs {
    $win.Opacity = [double]$script:Cfg.opacity
    $win.Topmost = [bool]$script:Cfg.topmost
    $pillWin.Topmost = $true

    $k = [math]::Max(0.75, [math]::Min(2.5, [double]$script:Cfg.scale))
    $UI.RootBorder.LayoutTransform = New-Object System.Windows.Media.ScaleTransform $k, $k

    $pk = [math]::Max(0.75, [math]::Min(2.0, [double]$script:Cfg.pillScale))
    $PillUI.PillRoot.LayoutTransform = New-Object System.Windows.Media.ScaleTransform $pk, $pk

    # Which blocks the card shows (Settings > Window > Show on the card)
    $vis = { param($on) $(if ($on) { 'Visible' } else { 'Collapsed' }) }
    $UI.MascotArea.Visibility  = & $vis ([bool]$script:Cfg.showMascot)
    $UI.Sky.Visibility         = & $vis ([bool]$script:Cfg.showSky)
    $UI.SessionsRow.Visibility = & $vis ([bool]$script:Cfg.showSessions)
    $UI.StatsBlock.Visibility  = & $vis ([bool]$script:Cfg.showStats)
}
Apply-WindowPrefs

function Force-ShowNoActivate($w, [bool]$activate = $false) {
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $w).Handle
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][Win32.WinStyle]::ShowWindow($hwnd, $(if ($activate) { $SW_SHOW } else { $SW_SHOWNOACTIVATE }))
        [void][Win32.WinStyle]::SetWindowPos($hwnd, $HWND_TOPMOST, 0, 0, 0, 0, ($SWP_NOMOVE -bor $SWP_NOSIZE -bor $SWP_NOACTIVATE -bor $SWP_SHOWWINDOW))
    }
}

function Keep-PillAboveTaskbar {
    if (-not $pillWin.IsVisible) { return }
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $pillWin).Handle
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][Win32.WinStyle]::SetWindowPos($hwnd, $HWND_TOPMOST, 0, 0, 0, 0, ($SWP_NOMOVE -bor $SWP_NOSIZE -bor $SWP_NOACTIVATE))
    }
}

$pillWin.add_SourceInitialized({
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $pillWin).Handle
    if ($hwnd -ne [IntPtr]::Zero) {
        $ex = [Win32.WinStyle]::GetWindowLong($hwnd, $GWL_EXSTYLE)
        [void][Win32.WinStyle]::SetWindowLong($hwnd, $GWL_EXSTYLE, ($ex -bor $WS_EX_TOOLWINDOW -bor $WS_EX_NOACTIVATE))
        Force-ShowNoActivate $pillWin $false
    }
})

$win.add_SourceInitialized({
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
    if ($hwnd -ne [IntPtr]::Zero) {
        $ex = [Win32.WinStyle]::GetWindowLong($hwnd, $GWL_EXSTYLE)
        [void][Win32.WinStyle]::SetWindowLong($hwnd, $GWL_EXSTYLE, ($ex -bor $WS_EX_TOOLWINDOW))
        Force-ShowNoActivate $win $true
    }
})

$script:InPosUpdate = $false

function Get-DpiFactors($visual) {
    try {
        $dpi = [System.Windows.Media.VisualTreeHelper]::GetDpi($visual)
        if ($dpi.DpiScaleX -gt 0 -and $dpi.DpiScaleY -gt 0) {
            return @{ x = $dpi.DpiScaleX; y = $dpi.DpiScaleY }
        }
    } catch {}
    return @{ x = 1.0; y = 1.0 }
}

function Update-PillPosition {
    if ($script:InPosUpdate) { return }
    $script:InPosUpdate = $true
    try {
        $area = [System.Windows.SystemParameters]::WorkArea
        $pw = $(if ($pillWin.ActualWidth -gt 10)  { $pillWin.ActualWidth }  else { 140 })
        $ph = $(if ($pillWin.ActualHeight -gt 10) { $pillWin.ActualHeight } else { 34 })

        if ($null -ne $script:Cfg.pillLeft -and $null -ne $script:Cfg.pillTop) {
            $pillWin.Left = [double]$script:Cfg.pillLeft
            $pillWin.Top  = [double]$script:Cfg.pillTop
            Keep-PillAboveTaskbar
            return
        }

        # PillDock is docking it every frame; moving it here too would make the two fight
        if ([Aiw.PillDock]::Running -and [Aiw.PillDock]::Enabled) {
            $px = 0; $py = 0
            if ([Aiw.PillDock]::TryGetTarget([ref]$px, [ref]$py)) { return }
        }

        # Try docking directly ON the Windows 11 Taskbar immediately left of TrayNotifyWnd (system tray)
        $trayHwnd = [Win32.WinStyle]::FindWindow('Shell_TrayWnd', $null)
        if ($trayHwnd -ne [IntPtr]::Zero) {
            $rTray = New-Object Win32.WinStyle+RECT
            if ([Win32.WinStyle]::GetWindowRect($trayHwnd, [ref]$rTray) -and ($rTray.Bottom - $rTray.Top) -ge 28 -and ($rTray.Right - $rTray.Left) -ge 200) {
                $dpi = Get-DpiFactors $pillWin

                # An auto-hidden taskbar keeps its full size but sits (almost) off-screen.
                # 'float' pins the pill where the revealed taskbar would be; 'follow' slides with it.
                $scr      = [System.Windows.Forms.Screen]::FromHandle($trayHwnd).Bounds
                $trayHpx  = $rTray.Bottom - $rTray.Top
                $atBottom = ($rTray.Top + $rTray.Bottom) / 2 -gt ($scr.Top + $scr.Bottom) / 2
                $isHidden = $(if ($atBottom) { $rTray.Bottom -gt $scr.Bottom + 2 } else { $rTray.Top -lt $scr.Top - 2 })
                $topPx    = $rTray.Top
                if ($isHidden -and $script:Cfg.pillOnAutoHide -ne 'follow') {
                    $topPx = $(if ($atBottom) { $scr.Bottom - $trayHpx } else { $scr.Top })
                }
                $trayTopDip = $topPx   / $dpi.y
                $trayH      = $trayHpx / $dpi.y

                $notifyHwnd = [Win32.WinStyle]::FindWindowEx($trayHwnd, [IntPtr]::Zero, 'TrayNotifyWnd', $null)
                $rNot = New-Object Win32.WinStyle+RECT
                $anchorRightDip = ($rTray.Right / $dpi.x) - 130
                if ($notifyHwnd -ne [IntPtr]::Zero -and [Win32.WinStyle]::GetWindowRect($notifyHwnd, [ref]$rNot) -and $rNot.Left -gt $rTray.Left) {
                    $anchorRightDip = ($rNot.Left / $dpi.x) - 6
                }

                # Horizontal taskbar at bottom or top
                if (($rTray.Right - $rTray.Left) -gt ($rTray.Bottom - $rTray.Top)) {
                    $pillWin.Left = [math]::Max(($rTray.Left / $dpi.x) + 8, $anchorRightDip - $pw)
                    $pillWin.Top  = $trayTopDip + (($trayH - $ph) / 2.0)
                    Keep-PillAboveTaskbar
                    return
                }
            }
        }

        # Fallback (e.g. auto-hidden taskbar): bottom-right of WorkArea
        $pillWin.Left = [math]::Max($area.Left + 8, $area.Right - $pw - 12)
        $pillWin.Top  = [math]::Max($area.Top + 8,  $area.Bottom - $ph - 6)
        Keep-PillAboveTaskbar
    } finally { $script:InPosUpdate = $false }
}

# Called every animation tick. Normally the native PillDock thread does the docking frame by
# frame; this just keeps it told whether the pill is pinned and which auto-hide mode is set.
# Without PillDock (smoke tests) it re-docks whenever the taskbar's rectangle changes.
$script:LastTrayKey = ''
function Sync-PillToTaskbar {
    [Aiw.PillDock]::Enabled   = ($null -eq $script:Cfg.pillLeft)
    [Aiw.PillDock]::FloatMode = ($script:Cfg.pillOnAutoHide -eq 'float')
    if ([Aiw.PillDock]::Running) { return }
    if (-not $pillWin.IsVisible -or $null -ne $script:Cfg.pillLeft) { return }
    $trayHwnd = [Win32.WinStyle]::FindWindow('Shell_TrayWnd', $null)
    if ($trayHwnd -eq [IntPtr]::Zero) { return }
    $r = New-Object Win32.WinStyle+RECT
    if (-not [Win32.WinStyle]::GetWindowRect($trayHwnd, [ref]$r)) { return }
    $key = "$($r.Left),$($r.Top),$($r.Right),$($r.Bottom)"
    if ($key -eq $script:LastTrayKey) { return }
    $script:LastTrayKey = $key
    Update-PillPosition
}

function Update-FlyoutPosition {
    if ($script:InPosUpdate) { return }
    $script:InPosUpdate = $true
    try {
        $area = [System.Windows.SystemParameters]::WorkArea
        $ww = $(if ($win.ActualWidth -gt 20)  { $win.ActualWidth }  else { 330 })
        $wh = $(if ($win.ActualHeight -gt 20) { $win.ActualHeight } else { 310 })

        if ($null -ne $script:Cfg.flyoutLeft -and $null -ne $script:Cfg.flyoutTop) {
            $win.Left = [math]::Max($area.Left, [math]::Min($area.Right - $ww, [double]$script:Cfg.flyoutLeft))
            $win.Top  = [math]::Max($area.Top,  [math]::Min($area.Bottom - $wh, [double]$script:Cfg.flyoutTop))
        } else {
            $anchorY = $area.Bottom - 6
            if ($pillWin.IsVisible -and $pillWin.Top -lt $anchorY) {
                $anchorY = [math]::Min($area.Bottom - 4, $pillWin.Top - 2)
            }
            $win.Left = [math]::Max($area.Left + 8, $area.Right - $ww - 10)
            $win.Top  = [math]::Max($area.Top + 8,  $anchorY - $wh)
        }
    } finally { $script:InPosUpdate = $false }
}

# Is the element (or anything it sits inside) clickable? Clickable elements show the hand
# cursor: mascot, header buttons, app tabs, idle-peek rows. DragMove captures the mouse
# until release, which would swallow their MouseLeftButtonUp click handlers.
function Test-InsideClickable($el) {
    while ($el -and $el -ne $UI.RootBorder) {
        if ($el.Cursor -eq [System.Windows.Input.Cursors]::Hand) { return $true }
        $el = $(if ($el -is [System.Windows.Media.Visual]) { [System.Windows.Media.VisualTreeHelper]::GetParent($el) }
                else { [System.Windows.LogicalTreeHelper]::GetParent($el) })
    }
    return $false
}

$UI.RootBorder.add_MouseLeftButtonDown({
    param($s, $e)
    if (Test-InsideClickable $e.OriginalSource) { return }
    try {
        $before = "$($win.Left),$($win.Top)"
        $win.DragMove()
        if ("$($win.Left),$($win.Top)" -ne $before) {
            $script:Cfg.flyoutLeft = [math]::Round($win.Left)
            $script:Cfg.flyoutTop  = [math]::Round($win.Top)
            Save-Config $script:Cfg
        }
    } catch {}
})

$PillUI.PillRoot.add_MouseRightButtonDown({
    param($s, $e)
    if ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) {
        try {
            [Aiw.PillDock]::Enabled = $false   # don't snap it back to the taskbar mid-drag
            $pillWin.DragMove()
            $script:Cfg.pillLeft = [math]::Round($pillWin.Left)
            $script:Cfg.pillTop  = [math]::Round($pillWin.Top)
            Save-Config $script:Cfg
        } catch {}
    }
})

$pillWin.add_SizeChanged({
    if ($null -eq $script:Cfg.pillLeft) { Update-PillPosition }
})
$win.add_SizeChanged({
    if ($null -eq $script:Cfg.flyoutLeft) { Update-FlyoutPosition }
})
