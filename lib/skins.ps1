# ----------------------------------------------------------------- skins ----
# Exact 18-column ASCII skin & accessory loader compatible with Enhed/clawd-usage-winwidget.
# Looks in:
#   1. skins\shared\*.txt   (fits any mascot: hats, glasses, crowns, visors)
#   2. skins\<appId>\*.txt  (per-app overrides or custom skins)
# Hot-reloads automatically whenever a .txt file is added or edited on disk!

$script:SkinCache = @{}

function Get-SkinDirsForApp([string]$appId) {
    return @(
        [System.IO.Path]::Combine($script:Root, 'skins', 'shared'),
        [System.IO.Path]::Combine($script:Root, 'skins', $appId)
    )
}

function Read-SkinFile([string]$path) {
    try { $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) } catch { return $null }
    $m = [regex]::Match($raw, '(?s)^\s*---\s*\r?\n(.*?)\r?\n---\s*\r?\n?(.*)$')
    if (-not $m.Success) { return $null }
    $id = [System.IO.Path]::GetFileNameWithoutExtension($path).ToLower()
    $s = @{ id = $id; name = $id; body = $null; visor = $null; eyes = $null; accent = $null; layers = @(); mtime = (Get-Item $path).LastWriteTimeUtc }
    $colors = @{}; $top = $null
    foreach ($line in ($m.Groups[1].Value -split '\r?\n')) {
        $kv = [regex]::Match($line, '^\s*(\w+)\s*:\s*(.*?)\s*$')
        if (-not $kv.Success) { continue }
        $k = $kv.Groups[1].Value; $v = $kv.Groups[2].Value
        $ok = $v -match '^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$'
        switch -CaseSensitive ($k) {
            'name'   { $s.name = $v }
            'body'   { if ($ok) { $s.body   = $v } }
            'visor'  { if ($ok) { $s.visor  = $v } }
            'eyes'   { if ($ok) { $s.eyes   = $v } }
            'accent' { if ($ok) { $s.accent = $v } }
            'top'    { if ($v -match '^-?\d+$') { $top = [int]$v } }
            default  { if ($k.Length -eq 1 -and $ok) { $colors[[string]$k] = $v } }
        }
    }
    $rows = @($m.Groups[2].Value -split '\r?\n' | ForEach-Object { $_.TrimEnd() })
    while ($rows.Count -and -not $rows[-1]) { $rows = @($rows | Select-Object -SkipLast 1) }
    if ($null -eq $top) { $top = -$rows.Count }
    $byColor = [ordered]@{}
    for ($y = 0; $y -lt $rows.Count; $y++) {
        for ($x = 0; $x -lt [math]::Min($rows[$y].Length, 18); $x++) {
            $c = [string]$rows[$y][$x]
            if (-not $colors.ContainsKey($c)) { continue }
            if (-not $byColor.Contains($c)) { $byColor[$c] = New-Object System.Collections.ArrayList }
            [void]$byColor[$c].Add(@($x, ($top + $y)))
        }
    }
    foreach ($c in $byColor.Keys) {
        $s.layers += @{ color = $colors[$c]; px = @($byColor[$c]) }
    }
    return $s
}

function Get-SkinsForApp([string]$appId) {
    $all = [ordered]@{
        classic = @{ id = 'classic'; name = 'Classic'; body = $null; visor = $null; eyes = $null; accent = $null; layers = @() }
    }
    foreach ($dir in (Get-SkinDirsForApp $appId)) {
        if (-not (Test-Path $dir)) { continue }
        foreach ($f in @(Get-ChildItem $dir -File -Filter *.txt -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $s = Read-SkinFile $f.FullName
            if ($s) { $all[$s.id] = $s }
        }
    }
    return $all
}

function Get-ActiveSkin([string]$appId) {
    $appCfg = Get-AppCfg $appId
    $skinId = ([string]$appCfg.skin).ToLower()
    if (-not $skinId -or $skinId -eq 'classic') {
        return @{ id = 'classic'; name = 'Classic'; body = $null; visor = $null; eyes = $null; accent = $null; layers = @(); sig = 'classic' }
    }
    $all = Get-SkinsForApp $appId
    if ($all.Contains($skinId)) {
        $s = $all[$skinId]
        $s.sig = "$skinId|$($s.mtime.Ticks)"
        return $s
    }
    return @{ id = 'classic'; name = 'Classic'; body = $null; visor = $null; eyes = $null; accent = $null; layers = @(); sig = 'classic' }
}
