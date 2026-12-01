# Regenerates the README images and animations in docs\media\ from the widget itself:
# card + pill-style screenshots (PNG), the Settings window, and animated GIFs of petting
# and the terrarium pill. Windows are rendered directly, so no desktop appears in them.
#   powershell -ExecutionPolicy Bypass -File tools\capture-media.ps1
# (Runs the widget in smoke mode on a copy of your config; this script is dot-sourced back
#  into that widget to do the captures, so it has two halves.)

if ($env:AIW_MEDIA_INNER -ne '1') {
    # ---------------------------------------------------------------- outer ----
    $ErrorActionPreference = 'Stop'
    $root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
    $media = Join-Path $root 'docs\media'
    $work  = Join-Path $env:TEMP "aiw-media-$PID"
    [void][IO.Directory]::CreateDirectory($media)
    [void][IO.Directory]::CreateDirectory($work)
    if (Test-Path "$root\config.json") { Copy-Item "$root\config.json" "$work\config.json" }

    $env:AIW_SMOKE = '1'; $env:AIW_MEDIA_INNER = '1'; $env:AIW_MEDIA_DIR = $media
    $env:AIW_SCREENSHOT_DIR = $work; $env:AIW_READY_FILE = "$work\ready.json"
    $env:AIW_LOG_FILE = "$work\log.txt"; $env:AIW_CONFIG_FILE = "$work\config.json"
    $env:AIW_UI_TESTS = $MyInvocation.MyCommand.Path
    & powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File "$root\widget.ps1"
    Remove-Item Env:AIW_*

    if (Test-Path "$work\log.txt") { throw "capture failed:`n$(Get-Content "$work\log.txt" -Raw)" }
    # The smoke run's 2x screenshots become the card and pill-style images
    foreach ($f in Get-ChildItem $work -Filter '*.png') {
        if ($f.Name -eq 'pill.png') { continue }
        Copy-Item $f.FullName (Join-Path $media $f.Name) -Force
    }
    [IO.Directory]::Delete($work, $true)
    Get-ChildItem $media | Sort-Object Name | ForEach-Object { '{0,-28} {1,6:N0} KB' -f $_.Name, ($_.Length / 1KB) }
    return
}

# ------------------------------------------------------------------- inner ----
# Dot-sourced inside the running widget (smoke mode), after its screenshots.
$refreshTimer.Stop(); $animTimer.Stop()
$out = $env:AIW_MEDIA_DIR

Add-Type -ReferencedAssemblies PresentationCore, WindowsBase, System.Xaml -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace AiwMedia {
    // Minimal animated-GIF writer: per-frame optimised 256-colour palette, LZW, looping.
    public static class GifWriter {
        public static void Save(string path, IList<BitmapSource> frames, int delayCs) {
            using (var fs = File.Create(path)) {
                var bw = new BinaryWriter(fs);
                int W = frames[0].PixelWidth, H = frames[0].PixelHeight;
                bw.Write(Encoding.ASCII.GetBytes("GIF89a"));
                bw.Write((ushort)W); bw.Write((ushort)H);
                bw.Write((byte)0x70); bw.Write((byte)0); bw.Write((byte)0);          // no global colour table
                bw.Write(new byte[] { 0x21, 0xFF, 0x0B });                             // loop forever
                bw.Write(Encoding.ASCII.GetBytes("NETSCAPE2.0"));
                bw.Write(new byte[] { 3, 1, 0, 0, 0 });
                foreach (BitmapSource f in frames) {
                    var pal = new BitmapPalette(f, 256);
                    var idx = new FormatConvertedBitmap(f, PixelFormats.Indexed8, pal, 0);
                    var px = new byte[W * H];
                    idx.CopyPixels(px, W, 0);
                    bw.Write(new byte[] { 0x21, 0xF9, 0x04, 0x04 });                   // frame delay, keep previous
                    bw.Write((ushort)delayCs); bw.Write((byte)0); bw.Write((byte)0);
                    bw.Write((byte)0x2C); bw.Write((ushort)0); bw.Write((ushort)0);    // image descriptor
                    bw.Write((ushort)W); bw.Write((ushort)H); bw.Write((byte)0x87);    // 256-entry local table
                    for (int i = 0; i < 256; i++) {
                        Color c = i < pal.Colors.Count ? pal.Colors[i] : Colors.Black;
                        bw.Write(c.R); bw.Write(c.G); bw.Write(c.B);
                    }
                    bw.Flush();
                    Lzw(fs, px);
                }
                fs.WriteByte(0x3B);
            }
        }

        // LZW as in the classic GIF encoder: 8-bit pixels, 9..12-bit codes, clear when full
        static void Lzw(Stream s, byte[] px) {
            s.WriteByte(8);
            var w = new Packer(s);
            const int clear = 256, eoi = 257;
            int nBits = 9, maxcode = 511, freeEnt = clear + 2;
            bool clearFlg = false;
            var dict = new Dictionary<int, int>(8192);
            Action<int> output = code => {
                w.Write(code, nBits);
                if (freeEnt > maxcode || clearFlg) {
                    if (clearFlg) { nBits = 9; maxcode = 511; clearFlg = false; }
                    else { nBits++; maxcode = nBits == 12 ? 4096 : (1 << nBits) - 1; }
                }
            };
            output(clear);
            int ent = px[0];
            for (int i = 1; i < px.Length; i++) {
                int c = px[i], key = (ent << 8) | c, v;
                if (dict.TryGetValue(key, out v)) { ent = v; continue; }
                output(ent);
                ent = c;
                if (freeEnt < 4096) dict[key] = freeEnt++;
                else { dict.Clear(); freeEnt = clear + 2; clearFlg = true; output(clear); }
            }
            output(ent);
            output(eoi);
            w.Flush();
            s.WriteByte(0);
        }

        class Packer {
            readonly Stream s; int acc, bits, n; readonly byte[] buf = new byte[255];
            public Packer(Stream s) { this.s = s; }
            public void Write(int code, int size) {
                acc |= code << bits; bits += size;
                while (bits >= 8) { Add((byte)(acc & 0xFF)); acc >>= 8; bits -= 8; }
            }
            void Add(byte b) { buf[n++] = b; if (n == 255) Block(); }
            void Block() { if (n > 0) { s.WriteByte((byte)n); s.Write(buf, 0, n); n = 0; } }
            public void Flush() { if (bits > 0) { Add((byte)(acc & 0xFF)); acc = 0; bits = 0; } Block(); }
        }
    }
}
'@

# Render a window onto a dark backdrop (rounded, semi-transparent corners need something behind them)
function Get-WindowFrame($w, [double]$k = 1.0, [int]$pad = 14) {
    $w.UpdateLayout()
    $bw = [int][math]::Ceiling($w.ActualWidth * $k); $bh = [int][math]::Ceiling($w.ActualHeight * $k)
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $bw, $bh, (96.0 * $k), (96.0 * $k), ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($w)
    $W = $bw + 2 * $pad; $H = $bh + 2 * $pad
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle((New-WpfBrush '#FF2B2D31'), $null, (New-Object System.Windows.Rect 0, 0, $W, $H))
    $dc.DrawImage($rtb, (New-Object System.Windows.Rect $pad, $pad, $bw, $bh))
    $dc.Close()
    $res = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $W, $H, 96.0, 96.0, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $res.Render($dv)
    $res.Freeze()
    return $res
}
function Save-Png($bmp, [string]$path) {
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [System.IO.File]::Create($path); try { $enc.Save($fs) } finally { $fs.Close() }
}

# ---- Settings window (real values filled in)
Show-SettingsDialog
Save-Png (Get-WindowFrame $script:SettingsWin 2.0 24) (Join-Path $out 'settings.png')
$script:Set.sw.Close()

# ---- Petting: the Claude card playing a run of petting animations
$script:PinnedIdleApp = 'claude'; $script:FocusedApp = 'claude'; $script:FlyoutOpen = $true
$win.Show(); Sync-WidgetUI
$m = $script:Mz
$m.forceMood = 'idle'; $m.buried = $false; $m.act = $null; $m.target = $null
$frames = New-Object 'System.Collections.Generic.List[System.Windows.Media.Imaging.BitmapSource]'
for ($i = 0; $i -lt 6; $i++) { Step-SkyScene 'claude'; Step-Mascot 'claude' $script:Snapshots['claude']; $frames.Add((Get-WindowFrame $win)) }
foreach ($act in 'jump', 'boop', 'wink', 'peekaboo', 'celebrate') {
    Start-MascotAct $act
    $m.loveT = 0
    $guard = 0
    while ($m.act -and $guard -lt 80) {
        Step-SkyScene 'claude'; Step-Mascot 'claude' $script:Snapshots['claude']
        $frames.Add((Get-WindowFrame $win)); $guard++
    }
    for ($i = 0; $i -lt 3; $i++) { Step-SkyScene 'claude'; Step-Mascot 'claude' $script:Snapshots['claude']; $frames.Add((Get-WindowFrame $win)) }
}
[AiwMedia.GifWriter]::Save((Join-Path $out 'petting.gif'), $frames, 8)
$m.forceMood = $null

# ---- Terrarium pill: pets walk while their app is busy
foreach ($id in 'claude', 'antigravity') { $script:Snapshots[$id].active = $true; $script:Snapshots[$id].busy = 1 }
$script:Cfg.pillStyle = 'terrarium'
Build-TaskbarPill (Get-ActiveSnapshots)
$pillWin.Show()
$frames = New-Object 'System.Collections.Generic.List[System.Windows.Media.Imaging.BitmapSource]'
for ($i = 0; $i -lt 64; $i++) { Step-TaskbarPill; $frames.Add((Get-WindowFrame $pillWin 2.0 16)) }
[AiwMedia.GifWriter]::Save((Join-Path $out 'pill-terrarium.gif'), $frames, 8)
