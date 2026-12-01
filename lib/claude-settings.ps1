# ------------------------------------------------------- claude-settings ----
# Ported from clawd-usage-winwidget (MIT, see THIRD_PARTY_NOTICES.md): the "Claude Code" tab of
# the Settings window, a picked set of keys from Claude Code's own ~/.claude/settings.json
# (or $CLAUDE_CONFIG_DIR\settings.json), each with what it does on hover. The file is shared
# with Claude Code: a change rewrites only its own key, keeps every other one as it was
# (order included) and is written the way Claude Code writes it - JSON with two-space indents,
# UTF-8 without BOM. The file as it was before the first change of a run is kept next to it
# as settings.json.clawd-bak. A file that doesn't parse is never touched. Changes apply at once.

$script:CcCache    = $null
$script:CcBackedUp = $false

function Get-ClaudeConfigDir {
    $d = ([string]$env:CLAUDE_CONFIG_DIR).Trim()
    if ($d) { return [Environment]::ExpandEnvironmentVariables($d).TrimEnd('\', '/') }
    return [System.IO.Path]::Combine($env:USERPROFILE, '.claude')
}
function Get-ClaudeSettingsPath { return [System.IO.Path]::Combine((Get-ClaudeConfigDir), 'settings.json') }

# Read anew only when the file has changed: @{ obj; err; stamp }
function Get-ClaudeSettings {
    $file = Get-ClaudeSettingsPath
    $stamp = ''
    try { if ([System.IO.File]::Exists($file)) { $stamp = $file + '|' + [string][System.IO.File]::GetLastWriteTimeUtc($file).Ticks } } catch {}
    if ($script:CcCache -and $script:CcCache.stamp -eq $stamp) { return $script:CcCache }
    $c = @{ obj = (New-Object PSObject); err = $null; stamp = $stamp }
    if ($stamp) {
        try {
            $text = [System.IO.File]::ReadAllText($file)
            if ($text.Trim()) { $c.obj = $text | ConvertFrom-Json -ErrorAction Stop }
            if ($c.obj -isnot [System.Management.Automation.PSCustomObject]) { throw 'not a JSON object' }
        } catch {
            $c.obj = New-Object PSObject
            $c.err = $_.Exception.Message
        }
    }
    $script:CcCache = $c
    return $c
}

# 'permissions.defaultMode' -> its value, $null when the key is not there
function Get-ClaudeSetting([string]$path) {
    $cur = (Get-ClaudeSettings).obj
    foreach ($part in $path.Split('.')) {
        if ($cur -isnot [System.Management.Automation.PSCustomObject]) { return $null }
        $p = $cur.PSObject.Properties[$part]
        if (-not $p) { return $null }
        $cur = $p.Value
    }
    return $cur
}

function ConvertTo-CcString([string]$s) {
    $sb = New-Object System.Text.StringBuilder ($s.Length + 2)
    [void]$sb.Append('"')
    foreach ($ch in $s.ToCharArray()) {
        $n = [int]$ch
        if     ($ch -eq '"')  { [void]$sb.Append('\"') }
        elseif ($ch -eq '\')  { [void]$sb.Append('\\') }
        elseif ($n -eq 10)    { [void]$sb.Append('\n') }
        elseif ($n -eq 13)    { [void]$sb.Append('\r') }
        elseif ($n -eq 9)     { [void]$sb.Append('\t') }
        elseif ($n -eq 8)     { [void]$sb.Append('\b') }
        elseif ($n -eq 12)    { [void]$sb.Append('\f') }
        elseif ($n -lt 0x20)  { [void]$sb.Append(('\u{0:x4}' -f $n)) }
        else                  { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

# JSON.stringify(value, null, 2) - what ConvertTo-Json of PowerShell 5.1 is not (it cuts
# nesting at -Depth, escapes < > ' and indents its own way)
function ConvertTo-CcJson($v, [string]$ind = '') {
    if ($null -eq $v) { return 'null' }
    if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
    if ($v -is [string]) { return ConvertTo-CcString $v }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($v -is [double] -or $v -is [single]) { return $v.ToString('R', $inv) }
    if ($v -is [System.ValueType]) { return [System.Convert]::ToString($v, $inv) }
    $in2 = $ind + '  '
    if ($v -is [System.Collections.IList]) {
        if ($v.Count -eq 0) { return '[]' }
        $items = foreach ($x in $v) { $in2 + (ConvertTo-CcJson $x $in2) }
        return "[`n" + ($items -join ",`n") + "`n$ind]"
    }
    $props = @($v.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' })
    if ($props.Count -eq 0) { return '{}' }
    $items = foreach ($p in $props) { $in2 + (ConvertTo-CcString $p.Name) + ': ' + (ConvertTo-CcJson $p.Value $in2) }
    return "{`n" + ($items -join ",`n") + "`n$ind}"
}

# Several keys in one write: @{ 'attribution.commit' = '' }; $null removes the key, and an
# object left empty by that goes too. Returns $false when nothing could be written.
function Set-ClaudeSettings([hashtable]$changes) {
    $c = Get-ClaudeSettings
    if ($c.err) { return $false }
    $o = $c.obj
    foreach ($path in $changes.Keys) {
        $value = $changes[$path]
        $parts = $path.Split('.')
        $chain = @($o)
        $cur = $o
        for ($i = 0; $i -lt $parts.Count - 1; $i++) {
            $p = $cur.PSObject.Properties[$parts[$i]]
            if (-not $p -or $p.Value -isnot [System.Management.Automation.PSCustomObject]) {
                if ($null -eq $value) { $cur = $null; break }
                Add-Member -InputObject $cur -NotePropertyName $parts[$i] -NotePropertyValue (New-Object PSObject) -Force
                $p = $cur.PSObject.Properties[$parts[$i]]
            }
            $cur = $p.Value
            $chain += $cur
        }
        if ($null -eq $cur) { continue }
        $last = $parts[-1]
        if ($null -eq $value) {
            $cur.PSObject.Properties.Remove($last)
            for ($i = $chain.Count - 1; $i -gt 0; $i--) {
                if (@($chain[$i].PSObject.Properties).Count) { break }
                $chain[$i - 1].PSObject.Properties.Remove($parts[$i - 1])
            }
        } elseif ($cur.PSObject.Properties[$last]) {
            $cur.PSObject.Properties[$last].Value = $value
        } else {
            Add-Member -InputObject $cur -NotePropertyName $last -NotePropertyValue $value
        }
    }
    $file = Get-ClaudeSettingsPath
    $ok = $true
    try {
        if (-not $script:CcBackedUp -and [System.IO.File]::Exists($file)) {
            [System.IO.File]::Copy($file, "$file.clawd-bak", $true)
            $script:CcBackedUp = $true
        }
        [void][System.IO.Directory]::CreateDirectory((Split-Path $file))
        $tmp = "$file.clawd-tmp"
        [System.IO.File]::WriteAllText($tmp, (ConvertTo-CcJson $o) + "`n", (New-Object System.Text.UTF8Encoding $false))
        if ([System.IO.File]::Exists($file)) { [System.IO.File]::Replace($tmp, $file, [NullString]::Value) }
        else { [System.IO.File]::Move($tmp, $file) }
    } catch {
        $ok = $false
        Write-WidgetLog 'settings.json' $_.Exception.Message
    }
    $script:CcCache = $null
    return $ok
}
function Set-ClaudeSetting([string]$path, $value) { return Set-ClaudeSettings @{ $path = $value } }

# What the tab shows. toggle - yes/no with its default when the key is absent; choice - ''
# among the options removes the key, a file value not among them is added; days - steps.
$ClaudeItems = @(
    @{ head = 'cc.hModel' }
    @{ k = 'model'; t = 'choice'; opts = @('', 'opus', 'sonnet', 'haiku', 'fable') }
    @{ k = 'fastMode'; t = 'toggle'; def = $false }
    @{ k = 'language'; t = 'choice'; opts = @('', 'english', 'russian', 'french', 'portuguese', 'spanish') }
    @{ k = 'permissions.defaultMode'; t = 'choice'; opts = @('default', 'acceptEdits', 'plan', 'auto'); def = 'default' }
    @{ head = 'cc.hWork' }
    @{ k = 'autoCompactEnabled'; t = 'toggle'; def = $true }
    @{ k = 'autoMemoryEnabled'; t = 'toggle'; def = $true }
    @{ k = 'fileCheckpointingEnabled'; t = 'toggle'; def = $true }
    @{ k = 'awaySummaryEnabled'; t = 'toggle'; def = $true }
    @{ k = 'respondToBashCommands'; t = 'toggle'; def = $true }
    @{ k = 'attribution'; t = 'attribution' }
    @{ k = 'cleanupPeriodDays'; t = 'days'; def = 30; steps = @(7, 14, 30, 60, 90, 180, 365) }
    @{ k = 'autoUpdatesChannel'; t = 'choice'; opts = @('latest', 'stable'); def = 'latest' }
    @{ head = 'cc.hTerminal' }
    @{ k = 'theme'; t = 'choice'; opts = @('auto', 'dark', 'light', 'dark-daltonized', 'light-daltonized', 'dark-ansi', 'light-ansi'); def = 'dark' }
    @{ k = 'tui'; t = 'choice'; opts = @('', 'fullscreen', 'default') }
    @{ k = 'outputStyle'; t = 'choice'; opts = @('', 'Proactive', 'Explanatory', 'Learning') }
    @{ k = 'viewMode'; t = 'choice'; opts = @('', 'default', 'verbose', 'focus') }
    @{ k = 'editorMode'; t = 'choice'; opts = @('normal', 'vim'); def = 'normal' }
    @{ k = 'spinnerTipsEnabled'; t = 'toggle'; def = $true }
    @{ k = 'showTurnDuration'; t = 'toggle'; def = $true }
    @{ k = 'showThinkingSummaries'; t = 'toggle'; def = $false }
    @{ k = 'terminalProgressBarEnabled'; t = 'toggle'; def = $true }
    @{ k = 'prefersReducedMotion'; t = 'toggle'; def = $false }
    @{ head = 'cc.hRemote' }
    @{ k = 'remoteControlAtStartup'; t = 'toggle'; def = $false }
    @{ k = 'agentPushNotifEnabled'; t = 'toggle'; def = $false }
    @{ k = 'inputNeededNotifEnabled'; t = 'toggle'; def = $false }
)

# English texts (the original's), added to the text table from lib/sky-host.ps1
$CcStrings = @{
    'cc.note' = "Claude Code's own settings ({0}), the same as in /config and more. They are shared by all its sessions and take effect in new sessions. Changes are saved at once; the file as it was is kept as settings.json.clawd-bak. Hover over a name for what it does."
    'cc.bad' = 'settings.json does not read as JSON, so nothing here is changed: {0}'
    'cc.more' = 'The rest (hooks, permissions, plugins, env) is in settings.json'
    'cc.unset' = 'Default'; 'cc.days' = '{0} d'
    'cc.hModel' = 'MODEL AND PERMISSIONS'; 'cc.hWork' = 'WORK'; 'cc.hTerminal' = 'TERMINAL'; 'cc.hRemote' = 'REMOTE CONTROL AND PHONE'
    'cc.model' = 'Model of new sessions'; 'cc.model.tip' = '/model still switches it within a session. Default is your account''s model.'
    'cc.fastMode' = 'Fast mode'; 'cc.fastMode.tip' = 'The same Opus, answering faster at a higher per-token price; needs extra usage on. /fast toggles it.'
    'cc.language' = 'Language of answers'; 'cc.language.tip' = 'Claude answers in it by default; also voice dictation and tab titles.'
    'cc.language.english' = 'English'; 'cc.language.russian' = 'Russian'; 'cc.language.french' = 'French'; 'cc.language.portuguese' = 'Portuguese'; 'cc.language.spanish' = 'Spanish'
    'cc.permissions.defaultMode' = 'Permission mode at start'; 'cc.permissions.defaultMode.tip' = 'Shift+Tab switches it within a session.'
    'cc.permissions.defaultMode.default' = 'Ask'; 'cc.permissions.defaultMode.acceptEdits' = 'Accept edits'; 'cc.permissions.defaultMode.plan' = 'Plan'; 'cc.permissions.defaultMode.auto' = 'Auto'
    'cc.autoCompactEnabled' = 'Compact the context when it fills up'; 'cc.autoCompactEnabled.tip' = 'Off: the session stops at the limit until you run /compact or /clear.'
    'cc.autoMemoryEnabled' = 'Auto memory'; 'cc.autoMemoryEnabled.tip' = 'Claude saves what is worth remembering about a project to ~/.claude/projects/<project>/memory.'
    'cc.fileCheckpointingEnabled' = 'Checkpoints for /rewind'; 'cc.fileCheckpointingEnabled.tip' = 'Snapshots of edited files, so that /rewind (Esc Esc) can bring them back.'
    'cc.awaySummaryEnabled' = 'Recap after you were away'; 'cc.awaySummaryEnabled.tip' = 'A one-line summary of the session when you come back after a few minutes.'
    'cc.respondToBashCommands' = 'Answer ! commands'; 'cc.respondToBashCommands.tip' = 'Off: the output of a !command only goes to the context, without a reply.'
    'cc.attribution' = 'Claude''s byline in commits and PRs'; 'cc.attribution.tip' = 'The Co-Authored-By line in commits and the line under pull requests.'
    'cc.cleanupPeriodDays' = 'Keep sessions'; 'cc.cleanupPeriodDays.tip' = 'Older transcripts, backups and snapshots are deleted - and /resume no longer finds them.'
    'cc.autoUpdatesChannel' = 'Updates'; 'cc.autoUpdatesChannel.tip' = 'Stable is about a week behind and skips versions with major regressions.'
    'cc.autoUpdatesChannel.latest' = 'Latest'; 'cc.autoUpdatesChannel.stable' = 'Stable'
    'cc.theme' = 'Theme'; 'cc.theme.auto' = 'Like the terminal'; 'cc.theme.dark' = 'Dark'; 'cc.theme.light' = 'Light'
    'cc.theme.dark-daltonized' = 'Dark, colorblind'; 'cc.theme.light-daltonized' = 'Light, colorblind'; 'cc.theme.dark-ansi' = 'Dark, 16 colors'; 'cc.theme.light-ansi' = 'Light, 16 colors'
    'cc.tui' = 'Rendering'; 'cc.tui.tip' = 'Fullscreen: no flicker, scrolling within the window. Classic: the terminal''s own scrollback.'
    'cc.tui.fullscreen' = 'Fullscreen'; 'cc.tui.default' = 'Classic'
    'cc.outputStyle' = 'Answer style'; 'cc.outputStyle.tip' = 'Explanatory adds insights about the code, Learning leaves parts for you to write, Proactive acts with fewer questions. Your own styles live in ~/.claude/output-styles.'
    'cc.viewMode' = 'Transcript'; 'cc.viewMode.tip' = 'Ctrl+O switches it within a session. Focus: only prompts, one-line tool summaries and answers.'
    'cc.viewMode.default' = 'Normal'; 'cc.viewMode.verbose' = 'Verbose'; 'cc.viewMode.focus' = 'Focus'
    'cc.editorMode' = 'Input keys'; 'cc.editorMode.normal' = 'Normal'; 'cc.editorMode.vim' = 'Vim'
    'cc.spinnerTipsEnabled' = 'Tips while Claude works'
    'cc.showTurnDuration' = 'Turn duration after an answer'; 'cc.showTurnDuration.tip' = '"Cooked for 1m 6s" under each answer.'
    'cc.showThinkingSummaries' = 'Thinking summaries'; 'cc.showThinkingSummaries.tip' = 'Shown on Ctrl+O; without it, thinking is hidden.'
    'cc.terminalProgressBarEnabled' = 'Progress in the terminal''s tab'; 'cc.terminalProgressBarEnabled.tip' = 'Where the terminal supports it: ConEmu, Ghostty, iTerm2.'
    'cc.prefersReducedMotion' = 'Fewer animations'
    'cc.remoteControlAtStartup' = 'Remote Control in every session'; 'cc.remoteControlAtStartup.tip' = 'Each interactive session connects to claude.ai and the app by itself, without /remote-control.'
    'cc.agentPushNotifEnabled' = 'Pushes from Claude'; 'cc.agentPushNotifEnabled.tip' = 'Claude may notify your phone when it sees fit, e.g. a long task is done. Works while Remote Control is on.'
    'cc.inputNeededNotifEnabled' = 'Push when an answer is needed'; 'cc.inputNeededNotifEnabled.tip' = 'A push to your phone when a permission prompt or a question is waiting. Works while Remote Control is on.'
}
foreach ($k in $CcStrings.Keys) { $Strings.en[$k] = $CcStrings[$k] }

# ---- the tab, built in code (checkboxes and dropdowns, like the rest of this Settings window) ----
$script:CcBuilding = $false

function New-CcText([string]$text, [double]$size, [string]$color) {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $text; $t.FontSize = $size; $t.Foreground = New-WpfBrush $color; $t.TextWrapping = 'Wrap'
    return $t
}

# Saves one change straight away; if the file couldn't be written, rebuild to show the truth
function Invoke-CcChange([string]$key, $value) {
    if ($script:CcBuilding) { return }
    $ok = $(if ($key -eq 'attribution') {
        if ($value) { Set-ClaudeSettings @{ 'attribution.commit' = $null; 'attribution.pr' = $null } }   # on = Claude Code's default byline
        else        { Set-ClaudeSettings @{ 'attribution.commit' = ''; 'attribution.pr' = '' } }      # off = empty bylines
    } else { Set-ClaudeSetting $key $value })
    if (-not $ok -and $script:Set -and $script:Set.pages.Claude) { Build-ClaudeCodePage $script:Set.pages.Claude }
}

function Build-ClaudeCodePage($p) {
    $script:CcBuilding = $true
    try {
        $p.Children.Clear()
        $c = Get-ClaudeSettings
        $path = Get-ClaudeSettingsPath
        if ($path.StartsWith($env:USERPROFILE, [System.StringComparison]::OrdinalIgnoreCase)) { $path = '~' + $path.Substring($env:USERPROFILE.Length) }
        $note = New-CcText ((T 'cc.note') -f $path) 9.5 '#FF8B8B94'
        $note.Margin = '0,0,0,6'
        [void]$p.Children.Add($note)
        if ($c.err) {
            $bad = New-CcText ((T 'cc.bad') -f $c.err) 10 '#FFF87171'
            [void]$p.Children.Add($bad)
            return
        }
        foreach ($it in $ClaudeItems) {
            if ($it.head) {
                $h = New-CcText (T $it.head) 9 '#FF8B8B94'; $h.FontWeight = 'SemiBold'; $h.Margin = '0,6,0,3'
                [void]$p.Children.Add($h); continue
            }
            $tip = T "cc.$($it.k).tip" ''
            switch ($it.t) {
                { $_ -in 'toggle', 'attribution' } {
                    $cb = New-Object System.Windows.Controls.CheckBox
                    $cb.Content = T "cc.$($it.k)"; $cb.Tag = $it.k
                    if ($tip) { $cb.ToolTip = $tip }
                    if ($it.t -eq 'attribution') {
                        $commit = Get-ClaudeSetting 'attribution.commit'
                        $cb.IsChecked = ($null -eq $commit -or [string]$commit -ne '')
                    } else {
                        $cur = Get-ClaudeSetting $it.k
                        $cb.IsChecked = $(if ($null -eq $cur) { [bool]$it.def } else { [bool]$cur })
                    }
                    $cb.add_Click({ param($s, $e) Invoke-CcChange ([string]$s.Tag) ([bool]$s.IsChecked) })
                    [void]$p.Children.Add($cb)
                }
                { $_ -in 'choice', 'days' } {
                    $g = New-Object System.Windows.Controls.Grid
                    $g.Margin = '0,0,0,5'
                    foreach ($w in '*', 'Auto') {
                        $cd = New-Object System.Windows.Controls.ColumnDefinition
                        $cd.Width = $(if ($w -eq '*') { New-Object System.Windows.GridLength(1, 'Star') } else { [System.Windows.GridLength]::Auto })
                        $g.ColumnDefinitions.Add($cd)
                    }
                    $lbl = New-CcText (T "cc.$($it.k)") 11 '#FFD4D4D8'; $lbl.VerticalAlignment = 'Center'
                    if ($tip) { $lbl.ToolTip = $tip }
                    $cmb = New-Object System.Windows.Controls.ComboBox
                    $cmb.Width = 140; $cmb.FontSize = 11; $cmb.Tag = $it.k
                    [System.Windows.Controls.Grid]::SetColumn($cmb, 1)
                    $cur = Get-ClaudeSetting $it.k
                    if ($it.t -eq 'days') {
                        $n = $(if ($null -eq $cur) { $it.def } else { [int]$cur })
                        $steps = @($it.steps); if ($steps -notcontains $n) { $steps = @($steps + $n | Sort-Object) }
                        foreach ($d in $steps) { [void]$cmb.Items.Add((New-SettingsChoice ((T 'cc.days') -f $d) ([string]$d))) }
                        Select-SettingsChoice $cmb ([string]$n)
                        $cmb.add_SelectionChanged({ param($s, $e) if ($s.SelectedItem) { Invoke-CcChange ([string]$s.Tag) ([int]$s.SelectedItem.Tag) } })
                    } else {
                        $shown = $(if ($null -ne $cur) { [string]$cur } elseif ($it.def) { $it.def } else { '' })
                        $opts = @($it.opts)
                        if ($null -ne $cur -and $opts -notcontains [string]$cur) { $opts += [string]$cur }
                        foreach ($v in $opts) {
                            $text = $(if ($v -eq '') { T 'cc.unset' } else { T "cc.$($it.k).$v" $v })
                            [void]$cmb.Items.Add((New-SettingsChoice $text $v))
                        }
                        Select-SettingsChoice $cmb $shown
                        $cmb.add_SelectionChanged({
                            param($s, $e)
                            if (-not $s.SelectedItem) { return }
                            $v = [string]$s.SelectedItem.Tag
                            Invoke-CcChange ([string]$s.Tag) $(if ($v -eq '') { $null } else { $v })
                        })
                    }
                    [void]$g.Children.Add($lbl); [void]$g.Children.Add($cmb)
                    [void]$p.Children.Add($g)
                }
            }
        }
        $more = New-CcText (T 'cc.more') 9.5 '#FF6B7280'
        $more.Margin = '0,6,0,0'; $more.Cursor = [System.Windows.Input.Cursors]::Hand; $more.TextDecorations = [System.Windows.TextDecorations]::Underline
        $more.add_MouseLeftButtonUp({ $f = Get-ClaudeSettingsPath; if (Test-Path $f) { Start-Process notepad.exe -ArgumentList "`"$f`"" } })
        [void]$p.Children.Add($more)
    } finally { $script:CcBuilding = $false }
}
