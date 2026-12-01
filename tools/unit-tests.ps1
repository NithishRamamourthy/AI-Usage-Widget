# Unit tests for the non-UI logic: /usage parsing, Codex rate limits, config saving,
# the error-log cap and temp-file cleanup. Runs in its own process against a throwaway
# home folder and config, so nothing real is read or written.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\unit-tests.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$work = Join-Path $env:TEMP "aiw-unit-$PID"
[void][IO.Directory]::CreateDirectory($work)

# Fake home: providers read ~/.codex, ~/.claude etc. from here
$realTemp = $env:TEMP
$env:USERPROFILE  = Join-Path $work 'home'
$env:AIW_LOG_FILE = Join-Path $work 'test.log'
$script:Root = $root
$script:ConfigPath = Join-Path $work 'config.json'
. "$root\lib\config.ps1"
. "$root\lib\providers.ps1"

$fails = 0
function Check([string]$name, $ok) {
    if ($ok) { Write-Host "  pass  $name" } else { $script:fails++; Write-Host "  FAIL  $name" -ForegroundColor Red }
}

Write-Host '/usage parsing'
$real = @"
Current session: 79% used · resets Dec 1, 2:49pm (Australia/Sydney)
Current week (all models): 78% used · resets Dec 2, 12:59am (Australia/Sydney)

Last 24h · 413 requests · 2 sessions
Last 7d · 1559 requests · 5 sessions
"@
$u = ConvertFrom-ClaudeUsageText $real
Check 'session and week percent' ($u.session -eq 79 -and $u.week -eq 78)
Check 'reset times parsed' ($u.sessionReset.Hour -eq 14 -and $u.sessionReset.Minute -eq 49 -and $u.weekReset.Hour -eq 0 -and $u.weekReset.Minute -eq 59)
Check '24h / 7d request counts' ($u.req24 -eq 413 -and $u.sess24 -eq 2 -and $u.req7 -eq 1559 -and $u.sess7 -eq 5)
$u = ConvertFrom-ClaudeUsageText "Current session: 0% used`nCurrent week (all models): 12% used · resets Jan 3, 9am (UTC)`nCurrent week (Fable): 19% used · resets 7:59am (UTC)"
Check 'percent without reset' ($u.session -eq 0 -and $null -eq $u.sessionReset)
Check 'per-model weekly line' ($u.models.Count -eq 1 -and $u.models[0].name -eq 'Fable' -and $u.models[0].pct -eq 19)
Check 'January reset lands in the future' ($u.weekReset -gt (Get-Date).AddDays(-1))
Check 'logged-out output is rejected' ($null -eq (ConvertFrom-ClaudeUsageText 'Invalid API key · Please run /login'))

Write-Host 'Codex rate limits'
$sess = Join-Path $env:USERPROFILE '.codex\sessions\2026\12\01'
[void][IO.Directory]::CreateDirectory($sess)
$future = [DateTimeOffset]::Now.AddHours(2).ToUnixTimeSeconds()
$line = '{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":42.0,"window_minutes":300,"resets_at":' + $future + '},"secondary":{"used_percent":17.5,"window_minutes":10080,"resets_in_seconds":86400}}}}'
[IO.File]::WriteAllText((Join-Path $sess 'rollout.jsonl'), $line + "`n")
$s = & $script:Providers['codex'].collect
Check 'primary is the headline' ($s.pct -eq 42 -and -not $s.isEstimate -and $s.displayNum -eq '42')
Check 'secondary is the weekly row' ($s.pct2 -eq 18 -and $s.row1Lbl -eq 'WEEK · CODEX')
Check 'reset time used' ($s.resetLine -like '5h limit resets in*')
[IO.File]::WriteAllText((Join-Path $sess 'rollout.jsonl'), '{"type":"event_msg","payload":{"info":{"output_tokens":5}}}' + "`n")
$s = & $script:Providers['codex'].collect
Check 'no rate limits -> marked estimate' ($s.isEstimate -and $s.displayNum -like '~*' -and $null -eq $s.pct2)

Write-Host 'Antigravity'
$s = & $script:Providers['antigravity'].collect
Check 'always an estimate' ($s.isEstimate -and $s.displayNum -like '~*')

Write-Host 'config saving'
$c = Load-Config; $c.scale = 1.4; $c.apps.claude.skin = 'tophat'
Save-Config $c
$back = Load-Config
Check 'round trip' ($back.scale -eq 1.4 -and $back.apps.claude.skin -eq 'tophat')
Save-Config $back
Check 'replaced in place, no .tmp left' (-not (Test-Path "$($script:ConfigPath).tmp"))
Check 'new options have defaults' ($back.pillOnAutoHide -eq 'follow' -and $back.notifyOnLimits -and $back.pillShowSecondLimit -and $back.hideFlyoutOnOutsideClick)
[IO.File]::WriteAllText($script:ConfigPath, '{ "scale": 1.4, "apps": { BROKEN')
$d = Load-Config
Check 'corrupt config -> defaults' ($d.scale -eq 1.15)
Check 'corrupt config kept aside' (@(Get-ChildItem $work -Filter 'config.json.bad-*').Count -eq 1)
Check 'corrupt config logged' ((Get-Content $env:AIW_LOG_FILE -Raw) -like '*not valid JSON*')

Write-Host 'colours'
Add-Type -AssemblyName PresentationCore
. "$root\lib\theme.ps1"
$b = New-WpfBrush '#FF60A5FA'
Check 'valid colour' ($b.Color.B -eq 0xFA)
$b = New-WpfBrush ''
Check 'empty colour falls back to grey, no exception' ($b.Color.R -eq 0x71)
Check 'bad colour logged with caller' ((Get-Content $env:AIW_LOG_FILE -Raw) -like "*invalid colour ''*")

Write-Host 'error log cap'
1..4000 | ForEach-Object { Write-WidgetLog 'test' ("line $_ " + ('x' * 80)) }
$lines = [IO.File]::ReadAllLines($env:AIW_LOG_FILE)
Check 'trimmed' ($lines.Count -le 1000 -and (Get-Item $env:AIW_LOG_FILE).Length -le 300KB)
Check 'newest line kept' ($lines[-1] -like '*line 4000 *')

Write-Host 'temp cleanup'
$dead  = Join-Path $realTemp 'aiw-claude-usage-999991.txt'
$live  = Join-Path $realTemp "aiw-openchamber-$PID.json"
'x' | Set-Content $dead; 'x' | Set-Content $live
$env:TEMP = $realTemp
Clear-StaleTempFiles
Check 'dead process files removed' (-not (Test-Path $dead))
Check 'running process files kept' (Test-Path $live)
[IO.File]::Delete($live)

try { [IO.Directory]::Delete($work, $true) } catch {}
Write-Host "unit-tests: $fails failure(s)"
exit $fails
