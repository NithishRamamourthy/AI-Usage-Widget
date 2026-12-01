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
. "$root\lib\ported\i18n.ps1"
. "$root\lib\l10n.ps1"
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

Write-Host 'online: sessions, status, account, versions (sample data, no network)'
$WidgetVersion = '1.1.0'
. "$root\lib\online.ps1"
$fresh = [datetimeoffset]::UtcNow.ToString('o'); $old = [datetimeoffset]::UtcNow.AddMinutes(-10).ToString('o')
$feed = '{"generatedAt":"' + $fresh + '","host":"unraid","sessions":[{"name":"api","status":"busy","sessionId":"s1"},{"cwd":"C:\\work\\web","status":"waiting","waitingFor":"permission","sessionId":"s2"}]}'
$rs = ConvertTo-RemoteSessions $feed
Check 'remote feed parsed (name from folder, host kept)' ($rs.Count -eq 2 -and $rs[1].name -eq 'web' -and $rs[0].host -eq 'unraid' -and $rs[0].busy -and $rs[1].waiting)
Check 'stale remote feed ignored' ((ConvertTo-RemoteSessions ($feed -replace [regex]::Escape($fresh), $old)).Count -eq 0)
$feedFile = Join-Path $work 'remote.json'; [IO.File]::WriteAllText($feedFile, $feed)
$script:Cfg.remoteSessions = @($feedFile)
[void](Get-RemoteSessions @()); Start-Sleep -Milliseconds 600
$rs2 = Get-RemoteSessions @(@{ sessionId = 's1' })
Check 'remote sessions from a file, minus ones seen locally' ($rs2.Count -eq 1 -and $rs2[0].sessionId -eq 's2')
$script:Cfg.remoteSessions = @()
$txt = Format-SessionList @(@{ name = 'idle-one'; cwd = 'C:\a'; busy = $false; waiting = $false },
                             @{ name = 'asker'; cwd = 'C:\b'; busy = $false; waiting = $true; waitingFor = 'permission' },
                             @{ name = 'worker'; cwd = ''; busy = $true; waiting = $false; host = 'vm' })
$lines = @($txt -split "`n" | Where-Object { $_ -match '^\S' })
Check 'session list: waiting first, then working, then idle' ($lines[1] -match 'asker.*waiting: permission' -and $lines[2] -match 'worker' -and $lines[3] -match 'idle-one' -and $txt -match '@ vm')
$sum = '{"status":{"indicator":"minor","description":"Partially Degraded Service"},"components":[{"name":"Claude API (api.anthropic.com)","status":"degraded_performance"},{"name":"Group","group":true,"status":"major_outage"},{"name":"claude.ai","status":"operational"}],"incidents":[{"name":"Elevated errors on Opus"}]}'
$st = ConvertFrom-StatusSummary $sum
$fmt = Format-ServiceStatus $st 'https://status.claude.com'
Check 'status summary: broken components, groups skipped' ($st.broken.Count -eq 1 -and $st.broken[0].name -eq 'Claude API' -and $st.indicator -eq 'minor')
Check 'status line shows the incident in yellow' ($fmt.text -eq 'Elevated errors on Opus' -and $fmt.color -eq '#FFFBBF24' -and $fmt.tip -match 'degraded performance')
$ok = Format-ServiceStatus (ConvertFrom-StatusSummary '{"status":{"indicator":"none","description":"All Systems Operational"},"components":[],"incidents":[]}') 'x'
Check 'all operational is green' ($ok.text -eq 'All Systems Operational' -and $ok.color -eq '#FF4ADE80')
$acct = ConvertFrom-AuthStatus '{"loggedIn":true,"authMethod":"claude.ai","email":"someone@example.com","subscriptionType":"max"}'
$api  = ConvertFrom-AuthStatus '{"loggedIn":true,"authMethod":"api_key","email":""}'
Check 'account: plan names, API key login' ($acct.plan -eq 'Max' -and $acct.loggedIn -and $api.plan -eq 'API')
$chg = "# Changelog`n`n## 2.1.334`n- Newest thing`n`n## 2.1.333`n- Fixed ``foo```n* Another fix`n`n## 2.1.332`n- Already have this`n"
$items = Get-ChangelogItems $chg '2.1.332' '2.1.334'
Check 'changelog: only versions after yours' ($items.Count -eq 3 -and $items[1] -eq 'Fixed foo' -and -not ($items -match 'Already'))
Check 'version compare' ((Test-NewerVersion '2.1.333' '2.1.332') -and -not (Test-NewerVersion '2.1.332' '2.1.332') -and -not (Test-NewerVersion $null '1.0.0'))
$relJson = '{"tag_name":"v1.2.0","html_url":"https://github.com/x/y/releases/tag/v1.2.0","body":"## New\n- **Session list** on hover\n- Service status\n\n![shot](a.png)","assets":[{"name":"AIUsageWidget-Setup.exe","browser_download_url":"https://github.com/x/y/releases/download/v1.2.0/AIUsageWidget-Setup.exe"}]}'
$rel = ConvertFrom-ReleaseJson $relJson
Check 'release: version, notes, setup asset' ($rel.ver -eq '1.2.0' -and $rel.notes.Count -eq 2 -and $rel.notes[0] -eq '• Session list on hover' -and $rel.setupUrl -like '*AIUsageWidget-Setup.exe')

Write-Host 'history samples'
. "$root\lib\history.ps1"
$script:HistPath = Join-Path $work 'usage-history.json'
$script:Hist = @{}
$t = (Get-Date).AddHours(-2)
Check 'first sample stored' (Add-UsageSample 'claude' 40 70 $t)
Check 'same values within 5 min skipped' (-not (Add-UsageSample 'claude' 40 70 $t.AddMinutes(2)))
Check 'changed value stored at once' (Add-UsageSample 'claude' 41 70 $t.AddMinutes(3))
Check 'same values after 5 min stored' (Add-UsageSample 'claude' 41 70 $t.AddMinutes(9))
Check 'no values -> nothing stored' (-not (Add-UsageSample 'codex' $null $null $t))
[void](Add-UsageSample 'antigravity' 9 $null $t)
Save-History
$script:Hist = @{}; Load-History
Check 'history saved and reloaded per app' ((Get-HistSamples 'claude').Count -eq 3 -and (Get-HistSamples 'antigravity')[0][2] -eq -1)
$script:Hist = @{}; [void](Add-UsageSample 'claude' 1 1 ((Get-Date).AddDays(-9))); [void](Add-UsageSample 'claude' 2 2 (Get-Date)); Save-History
$script:Hist = @{}; Load-History
Check 'samples older than 8 days dropped on save' ((Get-HistSamples 'claude').Count -eq 1)

Write-Host 'skins'
. "$root\lib\skins.ps1"
$bad = @()
foreach ($f in Get-ChildItem "$root\skins\shared" -Filter *.txt) {
    $sk = Read-SkinFile $f.FullName
    if (-not $sk -or (-not $sk.layers.Count -and -not $sk.body -and -not $sk.eyes)) { $bad += $f.Name }
}
Check "all $(@(Get-ChildItem "$root\skins\shared" -Filter *.txt).Count) shared skins parse with something to draw$(if ($bad) { ': bad ' + ($bad -join ', ') })" (-not $bad.Count)

Write-Host 'sky: weather, sun, moon, seasons'
function T([string]$key, $default = $key) { $default }   # (the sky host provides the real one)
$script:Rnd = New-Object Random 1
. "$root\lib\ported\weather.ps1"
Check 'WMO codes: heavy rain has more drops than light' ((Get-WeatherKind 65).rain -gt (Get-WeatherKind 61).rain -and (Get-WeatherKind 95).storm -and (Get-WeatherKind 45).fog)
Check 'unknown WMO code still drawable' ((Get-WeatherKind 999).cover -eq 0.5)
$metno = '{"properties":{"timeseries":[{"data":{"instant":{"details":{"air_temperature":-3.5,"wind_speed":5}},"next_1_hours":{"summary":{"symbol_code":"heavysnowshowers_night"}}}}]}}' | ConvertFrom-Json
$mw = ConvertFrom-MetNo $metno
Check 'met.no symbol -> WMO code, m/s -> km/h' ($mw.code -eq 86 -and $mw.wind -eq 18 -and $mw.temp -eq -3.5)
$sun = Get-SunCalc -33.87 151.21    # Sydney
Check 'sunrise before sunset, both in the day' ($sun.sr -gt 180 -and $sun.sr -lt $sun.ss -and $sun.ss -lt 1320)
. "$root\lib\theme.ps1" 2>$null
Check 'by season: Halloween, Christmas, otherwise auto' ((Get-SeasonThemeId ([datetime]'2026-10-31')) -eq 'halloween' -and (Get-SeasonThemeId ([datetime]'2026-12-25')) -eq 'christmas' -and (Get-SeasonThemeId ([datetime]'2027-01-14')) -eq 'christmas' -and (Get-SeasonThemeId ([datetime]'2027-01-15')) -eq 'auto' -and (Get-SeasonThemeId ([datetime]'2027-06-01')) -eq 'auto')

Write-Host 'Claude Code settings.json (temporary folder, never the real one)'
$realCcDir = $env:CLAUDE_CONFIG_DIR
$env:CLAUDE_CONFIG_DIR = Join-Path $work 'cc'
[void][IO.Directory]::CreateDirectory($env:CLAUDE_CONFIG_DIR)
$ccFile = Join-Path $env:CLAUDE_CONFIG_DIR 'settings.json'
[IO.File]::WriteAllText($ccFile, "{`n  `"zeta`": 1,`n  `"hooks`": {`n    `"Stop`": [`n      {`n        `"x`": `"<a & 'b'>`"`n      }`n    ]`n  },`n  `"model`": `"opus`"`n}`n")
. "$root\lib\claude-settings.ps1"
Check 'reads existing values' ((Get-ClaudeSetting 'model') -eq 'opus' -and $null -eq (Get-ClaudeSetting 'fastMode'))
[void](Set-ClaudeSetting 'fastMode' $true)
$txt = [IO.File]::ReadAllText($ccFile)
$bytes = [IO.File]::ReadAllBytes($ccFile)
Check 'only the changed key is added; others and their order kept' ($txt.IndexOf('"zeta"') -lt $txt.IndexOf('"hooks"') -and $txt.IndexOf('"hooks"') -lt $txt.IndexOf('"model"') -and $txt -match '"fastMode": true')
Check 'nested values and characters kept as-is' ($txt -match [regex]::Escape('"x": "<a & ''b''>"'))
Check 'written like Claude Code: 2-space indents, no BOM, trailing newline' ($txt.StartsWith("{`n  `"zeta`"") -and $bytes[0] -ne 0xEF -and $txt.EndsWith("}`n"))
Check 'backup made before the first change' ((Test-Path "$ccFile.clawd-bak") -and ([IO.File]::ReadAllText("$ccFile.clawd-bak") -notmatch 'fastMode'))
[void](Set-ClaudeSettings @{ 'permissions.defaultMode' = 'plan' })
[void](Set-ClaudeSetting 'model' 'sonnet')
Check 'backup kept from before the first change only' ([IO.File]::ReadAllText("$ccFile.clawd-bak") -match '"opus"')
[void](Set-ClaudeSetting 'permissions.defaultMode' $null)
Check 'removing the last key of an object removes the object' ($null -eq (Get-ClaudeSetting 'permissions') -and [IO.File]::ReadAllText($ccFile) -notmatch 'permissions')
[IO.File]::WriteAllText($ccFile, '{ broken')
$script:CcCache = $null
Check 'a file that is not JSON is never written' (-not (Set-ClaudeSetting 'fastMode' $false) -and [IO.File]::ReadAllText($ccFile) -eq '{ broken')
$env:CLAUDE_CONFIG_DIR = $realCcDir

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

Write-Host 'languages'
Check 'English passes through' ((L 'Exit') -eq 'Exit' -and (Lf 'resets in {0}' '2h') -eq 'resets in 2h')
Check 'unknown text passes through' ((L 'no such row xyz') -eq 'no such row xyz')
$rowsOk = $true
foreach ($r in $LxRows) {
    if ($r.Count -ne 5) { $rowsOk = $false; Write-Host "    bad row: $($r[0])" ; continue }
    $n = ([regex]::Matches($r[0], '\{\d\}')).Count
    foreach ($t in $r[1..4]) { if (([regex]::Matches($t, '\{\d\}')).Count -ne $n) { $rowsOk = $false; Write-Host "    placeholder mismatch: $($r[0]) -> $t" } }
}
Check 'every row has 4 translations with the same placeholders' $rowsOk
$script:Cfg.language = 'ru'
Check 'Russian lookup' ((L 'Exit') -eq 'Выход')
Check 'Russian template' ((Lf 'resets in {0}' (Format-ResetSpan (Get-Date).AddHours(2).AddMinutes(5))) -notlike '*resets*')
$s = & $script:Providers['codex'].collect
Check 'provider text follows the language' ($s.row1Lbl -ne 'WEEK · CODEX' -and $s.statusTxt -notlike 'Plan limits*')
$script:Cfg.language = 'es'
Check 'Spanish lookup' ((L 'Exit') -eq 'Salir')
$script:Cfg.language = 'xx'
Check 'unknown language falls back to English' ((L 'Exit') -eq 'Exit')
$script:Cfg.language = 'en'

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
