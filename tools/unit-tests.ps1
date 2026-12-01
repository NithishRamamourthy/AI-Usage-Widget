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
Check 'no rate limits -> "no data", not a guess' ($s.isEstimate -and $s.displayNum -eq '--' -and $s.pct -eq 0 -and $null -eq $s.pct2)

Write-Host 'Antigravity quotas (agy /usage)'
$agy = "Gemini Models`tWeekly Limit Remaining`t65%`t2099-12-04T04:02:59Z`n" +
       "Gemini Models`tFive Hour Limit Remaining`t91%`t2099-12-01T08:50:11Z`n" +
       "Claude and GPT models`tWeekly Limit Remaining`t50%`t2099-12-07T23:07:03Z`n" +
       "Claude and GPT models`tFive Hour Limit Remaining`t0%`t2000-01-01T00:00:00Z`n"
$q = ConvertFrom-AgyUsageText $agy
Check 'two model groups parsed' ($q.groups.Count -eq 2)
Check 'remaining -> used' ($q.groups['Gemini Models'].fiveUsed -eq 9 -and $q.groups['Gemini Models'].weekUsed -eq 35)
Check 'reset time parsed' ($q.groups['Gemini Models'].weekReset.Year -eq 2099)
Check 'window past its reset counts as fresh' ((Get-AgWindowUsed $q.groups['Claude and GPT models'].fiveUsed $q.groups['Claude and GPT models'].fiveReset) -eq 0)
Check 'non-quota output rejected' ($null -eq (ConvertFrom-AgyUsageText 'Please sign in to Antigravity'))
$script:AgState.exe = $null   # no probe in tests
$script:AgState.quota = $q
$s = & $script:Providers['antigravity'].collect
Check 'real quota drives the card (Gemini 5h headline, week second)' (-not $s.isEstimate -and $s.pct -eq 9 -and $s.pct2 -eq 35 -and $s.displayNum -eq '9')
Check 'other group shown' ($s.row2Lbl -like 'CLAUDE+GPT*')
$script:AgState.quota = $null
$s = & $script:Providers['antigravity'].collect
Check 'no quota yet -> marked estimate' ($s.isEstimate -and $s.displayNum -like '~*')

Write-Host 'leaving the pill on exit'
$ocDb = Join-Path $env:USERPROFILE '.local\share\opencode'
[void][IO.Directory]::CreateDirectory($ocDb)
[IO.File]::WriteAllText((Join-Path $ocDb 'opencode.db'), 'x')   # "just written", like right after you exit
if (Get-Process -Name 'OpenChamber', 'opencode' -ErrorAction SilentlyContinue) { Write-Host '  skip  OpenChamber is running on this PC' }
else {
    $s = & $script:Providers['openchamber'].collect
    Check 'OpenChamber not active from a recent database write alone' (-not $s.active)
}
if (Get-Process -Name 'codex' -ErrorAction SilentlyContinue) { Write-Host '  skip  Codex is running on this PC' }
else {
    [IO.File]::WriteAllText((Join-Path $sess 'rollout.jsonl'), '{"x":1}' + "`n")
    $s = & $script:Providers['codex'].collect
    Check 'Codex not active from a recent session file alone' (-not $s.active)
}

Write-Host 'incremental log reading'
$log = Join-Path $work 'session.jsonl'
$turn = { param($n) '{"usage":{"input_tokens":' + (100 * $n) + ',"output_tokens":' + (10 * $n) + ',"cache_read_input_tokens":1000}}' }
function Get-FreshStats($path) { $script:JsonlStatsCache.Remove($path); Get-CachedJsonlStats (Get-Item $path) }
[IO.File]::WriteAllText($log, ((1..3 | ForEach-Object { & $turn $_ }) -join "`n") + "`n")
$a = Get-CachedJsonlStats (Get-Item $log)
Check 'first read' ($a.turns -eq 3 -and $a.tokens -eq (600 + 60 + 3000))
[IO.File]::AppendAllText($log, (& $turn 4) + "`n" + '{"usage":{"input_tokens":500,"outp')   # last line half-written
$b = Get-CachedJsonlStats (Get-Item $log)
Check 'appended line counted, half-written line not yet' ($b.turns -eq 4)
[IO.File]::AppendAllText($log, 'ut_tokens":50}}' + "`n")
$c = Get-CachedJsonlStats (Get-Item $log)
$fresh = Get-FreshStats $log
Check 'completed line counted; matches a full re-read' ($c.turns -eq 5 -and $c.tokens -eq $fresh.tokens -and $c.effTokens -eq $fresh.effTokens)
Check 'only new bytes were read' ($c.offset -eq (Get-Item $log).Length)
[IO.File]::WriteAllText($log, (& $turn 1) + "`n")   # rewritten shorter
$d = Get-CachedJsonlStats (Get-Item $log)
Check 'rewritten file is re-read from scratch' ($d.turns -eq 1)

Write-Host 'config saving'
$c = Load-Config; $c.scale = 1.4; $c.apps.claude.skin = 'tophat'
Save-Config $c
$back = Load-Config
Check 'round trip' ($back.scale -eq 1.4 -and $back.apps.claude.skin -eq 'tophat')
Save-Config $back
Check 'replaced in place, no .tmp left' (-not (Test-Path "$($script:ConfigPath).tmp"))
Check 'new options have defaults' ($back.pillStyle -eq 'terrarium' -and $back.pillOnAutoHide -eq 'follow' -and $back.notifyOnLimits -and $back.hideFlyoutOnOutsideClick -and -not $back.pillShowWeekly -and $back.mascotsRestWhenIdle -and $back.petOrder -eq 'cycle')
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
