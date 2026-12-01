# ------------------------------------------------------------- providers ----
# Pluggable provider registry. Every *.ps1 file in providers\ calls Register-UsageProvider
# so adding a 5th AI app later (Cursor, Windsurf, Aider, Cline...) requires zero core edits.

$script:Providers = [ordered]@{}
$script:Snapshots = [ordered]@{}

function Register-UsageProvider([hashtable]$def) {
    if (-not $def -or -not $def.id) { return }
    $script:Providers[$def.id] = $def
}

function Format-ModelShortName([string]$raw) {
    if (-not $raw) { return 'AUTO' }
    $s = $raw.Trim()
    if ($s -match '(?i)claude-([a-z]+)-(\d+)-(\d+)') {
        return ("$($Matches[1]) $($Matches[2]).$($Matches[3])").ToUpper()
    }
    if ($s -match '(?i)claude-([a-z]+)-(\d+)') {
        return ("$($Matches[1]) $($Matches[2])").ToUpper()
    }
    if ($s -match '(?i)gemini[-_\s]*([\d.]+)?[-_\s]*([a-z0-9]+)') {
        $ver = $(if ($Matches[1]) { "$($Matches[1]) " } else { '' })
        return ("GEMINI $ver$($Matches[2])").Trim().ToUpper()
    }
    $s = $s -replace '\s*\([^)]*\)\s*', ''
    $s = $s -replace '-(medium|high|low|minimal|latest|\d{8})$', ''
    $s = $s.Trim('-', '_', ' ')
    if ($s.Length -gt 16) { $s = $s.Substring(0, 16).Trim('-', '_', ' ') }
    return $s.ToUpper()
}

# Load all provider modules from providers\ in deterministic order
$provDir = [System.IO.Path]::Combine($script:Root, 'providers')
$preferredOrder = @('claude', 'codex', 'antigravity', 'openchamber')
foreach ($id in $preferredOrder) {
    $pFile = [System.IO.Path]::Combine($provDir, "$id.ps1")
    if (Test-Path $pFile) { . $pFile }
}
foreach ($f in @(Get-ChildItem $provDir -Filter *.ps1 -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
    if ($preferredOrder -notcontains $f.BaseName.ToLower()) { . $f.FullName }
}

function Update-AllProviders {
    foreach ($id in $script:Providers.Keys) {
        $appCfg = Get-AppCfg $id
        if ($null -ne $appCfg.enabled -and -not [bool]$appCfg.enabled) {
            $script:Snapshots[$id] = @{
                id = $id; short = $script:Providers[$id].short; title = $script:Providers[$id].title
                active = $false; enabled = $false; pct = 0; displayNum = '--'; displayUnit = '%'
                modelBadge = 'DISABLED'; pillColor = $script:Providers[$id].pillColor
                mainColor = '#FF71717A'; row1Color = '#FF71717A'; row2Color = '#FF71717A'; isEstimate = $true
            }
            continue
        }
        try {
            $snap = & $script:Providers[$id].collect
            $snap.enabled = $true
            $script:Snapshots[$id] = $snap
        } catch {
            Write-WidgetLog "provider $id" $_.Exception.Message
        }
    }
}

function Get-ActiveSnapshots {
    $list = @()
    foreach ($id in $script:Snapshots.Keys) {
        $s = $script:Snapshots[$id]
        if ($s -and $s.enabled -and $s.active) { $list += $s }
    }
    return ,$list
}

function Get-IdleSnapshots {
    $list = @()
    foreach ($id in $script:Snapshots.Keys) {
        $s = $script:Snapshots[$id]
        if ($s -and $s.enabled -and -not $s.active) { $list += $s }
    }
    return ,$list
}
