# Builds dist\AIUsageWidget-Setup.exe: one file to share. Uses only what ships with Windows
# (the .NET Framework C# compiler and zip libraries), nothing to download.
#   powershell -ExecutionPolicy Bypass -File tools\build-installer.ps1
$ErrorActionPreference = 'Stop'
$root  = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$dist  = Join-Path $root 'dist'
$build = Join-Path $dist 'build'
$stage = Join-Path $build 'payload'
$csc   = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path $csc)) { throw 'The .NET Framework 4 C# compiler (csc.exe) was not found.' }

if (Test-Path $build) { [IO.Directory]::Delete($build, $true) }
[void][IO.Directory]::CreateDirectory($stage)

# ---- Version (from widget.ps1)
$version = [regex]::Match((Get-Content "$root\widget.ps1" -Raw), "\`$WidgetVersion\s*=\s*'([^']+)'").Groups[1].Value
if (-not $version) { $version = '1.0.0' }
Set-Content "$build\BuildInfo.cs" "namespace AiwInstall { static class BuildInfo { public const string Version = `"$version`"; } }"

# ---- Icon: dark rounded square with three usage bars (multi-size .ico with PNG frames)
Add-Type -AssemblyName System.Drawing
function New-IconPng([int]$s) {
    $bmp = New-Object System.Drawing.Bitmap $s, $s
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $r = [math]::Max(2, [int]($s * 0.22)); $d = 2 * $r
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc(0, 0, $d, $d, 180, 90); $path.AddArc($s - $d - 1, 0, $d, $d, 270, 90)
    $path.AddArc($s - $d - 1, $s - $d - 1, $d, $d, 0, 90); $path.AddArc(0, $s - $d - 1, $d, $d, 90, 90); $path.CloseFigure()
    $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 26, 26, 30))), $path)
    $bars = @(@(0.78, 215, 119, 87), @(0.55, 52, 211, 153), @(0.92, 167, 139, 250))
    $bh = $s * 0.13; $gap = $s * 0.09; $top = ($s - (3 * $bh + 2 * $gap)) / 2; $x0 = $s * 0.2; $w = $s * 0.6
    for ($i = 0; $i -lt 3; $i++) {
        $y = $top + $i * ($bh + $gap)
        $g.FillRectangle((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(60, 255, 255, 255))), [single]$x0, [single]$y, [single]$w, [single]$bh)
        $b = $bars[$i]
        $g.FillRectangle((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, $b[1], $b[2], $b[3]))), [single]$x0, [single]$y, [single]($w * $b[0]), [single]$bh)
    }
    $g.Dispose()
    $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    return ,$ms.ToArray()
}
$sizes = 16, 24, 32, 48, 64, 256
$pngs = @($sizes | ForEach-Object { ,(New-IconPng $_) })
$ico = New-Object IO.MemoryStream; $bw = New-Object IO.BinaryWriter $ico
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $(if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] })
    $bw.Write([byte]$sz); $bw.Write([byte]$sz); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$offset)
    $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $bw.Write([byte[]]$p) }
$bw.Flush(); [IO.File]::WriteAllBytes("$build\app.ico", $ico.ToArray())

# ---- Files the widget needs (no tests, no personal config or logs)
$files = @('widget.ps1', 'widget.xaml', 'taskbar-pill.xaml', 'settings.xaml', 'panel.xaml', 'remind-popup.xaml',
           'chat-prompt.md', 'clawd-session-prompt.md', 'tasks-prompt.md', 'start-widget.vbs', 'README.md', 'LICENSE', 'THIRD_PARTY_NOTICES.md') +
         @(Get-ChildItem "$root\lib" -Filter *.ps1 | ForEach-Object { "lib\$($_.Name)" }) +
         @(Get-ChildItem "$root\lib\ported" -Filter *.ps1 | ForEach-Object { "lib\ported\$($_.Name)" }) +
         @(Get-ChildItem "$root\providers" -Filter *.ps1 | ForEach-Object { "providers\$($_.Name)" }) +
         @(Get-ChildItem "$root\skins" -Recurse -File -Filter *.txt | ForEach-Object { $_.FullName.Substring($root.Length + 1) }) +
         @(Get-ChildItem "$root\themes" -File -Filter *.json | ForEach-Object { "themes\$($_.Name)" })
foreach ($f in $files) {
    $dest = Join-Path $stage $f
    [void][IO.Directory]::CreateDirectory((Split-Path $dest))
    Copy-Item (Join-Path $root $f) $dest
}

$refs = '/r:System.Windows.Forms.dll', '/r:System.Management.dll', '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll'
$common = '/nologo', '/optimize+', '/target:winexe', '/platform:anycpu', "/win32icon:$build\app.ico"

# ---- Launcher exe goes inside the package
& $csc @common @refs "/out:$stage\AIUsageWidget.exe" "$root\installer\Launcher.cs" "$root\installer\Common.cs"
if ($LASTEXITCODE) { throw 'Compiling the launcher failed.' }

# ---- Zip the package and embed it in the setup exe
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, "$build\payload.zip", [IO.Compression.CompressionLevel]::Optimal, $false)
$setup = Join-Path $dist 'AIUsageWidget-Setup.exe'
& $csc @common @refs "/resource:$build\payload.zip,payload.zip" "/out:$setup" "$root\installer\Setup.cs" "$root\installer\Common.cs" "$build\BuildInfo.cs"
if ($LASTEXITCODE) { throw 'Compiling the installer failed.' }

[IO.Directory]::Delete($build, $true)
"Built $setup  (version $version, $([math]::Round((Get-Item $setup).Length / 1KB)) KB, $($files.Count + 1) files)"
