# AI Usage Taskbar Widget (`Claude` · `Codex` · `Antigravity` · `OpenChamber`)

A lightweight, zero-dependency **Windows 11 PowerShell + WPF** taskbar pill and floating desktop widget inspired by [`Enhed/clawd-usage-winwidget`](https://github.com/Enhed/clawd-usage-winwidget).

**[Download the installer](https://github.com/NithishRamamourthy/AI-Usage-Widget/releases/latest)** (Windows 10/11, no admin needed)

## Screenshots

<p align="center">
  <img src="docs/media/petting.gif" alt="Petting the Claude mascot on the usage card" width="360">
  &nbsp;
  <img src="docs/media/settings.png" alt="Settings window" width="300">
</p>

**Taskbar pill**: pets walk while their app is busy. Four styles to choose from in Settings:

| Terrarium (animated) | Mascots + bars | Rings | Capsules |
|:---:|:---:|:---:|:---:|
| <img src="docs/media/pill-terrarium.gif" alt="Terrarium pill style with walking pets" width="200"> | <img src="docs/media/pill-mascot-bars.png" alt="Mascots and bars pill style" width="200"> | <img src="docs/media/pill-rings.png" alt="Rings pill style" width="200"> | <img src="docs/media/pill-capsules.png" alt="Capsules pill style" width="200"> |

**Usage cards**, one per app:

| Claude | Antigravity | Codex | OpenChamber |
|:---:|:---:|:---:|:---:|
| <img src="docs/media/card-claude.png" alt="Claude usage card" width="200"> | <img src="docs/media/card-antigravity.png" alt="Antigravity usage card" width="200"> | <img src="docs/media/card-codex.png" alt="Codex usage card" width="200"> | <img src="docs/media/card-openchamber.png" alt="OpenChamber usage card" width="200"> |

To regenerate these after changing the widget: `powershell -ExecutionPolicy Bypass -File tools\capture-media.ps1`

## Key Features
- **Active-Only Taskbar Pill**: Sits right above the Windows 11 system tray (`WS_EX_NOACTIVATE` — never steals focus) and dynamically resizes to show **only the AI apps currently active**.
- **Live Active Model Badges**: Automatically detects the exact model you're running inside each app:
  - **Claude**: your **real plan limits** (current session % and weekly %, with reset times) from a background `claude -p /usage` probe every `claudeUsageIntervalSeconds` (default 90 s; uses your existing Claude Code login, spends no tokens). Live model and busy/waiting state come from `~/.claude/projects/**/*.jsonl` and `~/.claude/sessions`. Until the first probe returns (or if the CLI is missing/logged out) the card shows a local estimate marked `~` and says why. Set `apps.claude.mainMetric` to `"week"` in `config.json` to make the weekly limit the headline number.
  - **Codex**: `~/.codex/sessions/**/*.jsonl` (`GPT-5-CODEX`, `O3`, `CODEX-MINI`) + `codex` CLI process check
  - **Antigravity**: `~/.gemini/antigravity/brain/*/transcript.jsonl` (`GEMINI 4 CARBON`, context size, subagents)
  - **OpenChamber**: `~/.config/openchamber/run/instances/*` + read-only `opencode.db` (`QWEN4-MAX`, `FUSION · Nx`, USD spend, diffs)
- **Per-App Pixel Mascots & Animated Skies**:
  - **Claude**: Exact 18×12 **Clawd** glyph & animation port (`jump`, `turn`, `coin-hop`, `peekaboo`, `waddle`, `celebrate`, sand burrow, soul)
  - **Codex**: **Dex-CRT** phosphor monitor bot + falling matrix sky
  - **Antigravity**: **Astro** zero-G astronaut + anti-gravity levitation & ringed-planet nebula sky
  - **OpenChamber**: **Forge** brass reactor golem + dynamic orbiting model sparks & rising embers

## Install / share
Build one file you can send to anyone on Windows 10/11:
```powershell
powershell -ExecutionPolicy Bypass -File tools\build-installer.ps1
```
That produces `dist\AIUsageWidget-Setup.exe`. Running it installs for the current user only (no admin) into `%LOCALAPPDATA%\Programs\AI Usage Widget`, adds a Start menu entry, starts the widget with Windows, and lists it in **Settings > Apps**, where it can be uninstalled. Re-running a newer setup updates in place and keeps the user's settings. The exe is not code-signed, so Windows SmartScreen will show "Windows protected your PC" on first run: **More info > Run anyway**.

## Quick Start
- **Double-click [`start-widget.vbs`](./start-widget.vbs)** to launch silently with no console window.
- Or from PowerShell:
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\widget.ps1
  ```
- **Autostart with Windows**: Press `Win + R` → `shell:startup` → drop a shortcut to `start-widget.vbs`.

## Controls
- **4 Switchable Taskbar Pill Styles (`"pillStyle"` in `config.json` or `⚙ Settings`)**:
  1. `terrarium` *(default — #5)*: Bounded per-app mini terrariums where each active mascot walks & blinks strictly inside its own lane (never crossing into another app's side) + split 5h/weekly bar.
  2. `mascot-bars` *(#1)*: Frosted stadium capsule with live mini pixel mascots + stacked dual progress bars.
  3. `rings` *(#3)*: Concentric dual-ring orbital gauges (outer = 5h session, inner = weekly).
  4. `capsules` *(#4)*: Separate per-app frosted glow capsules with no outer container box.
- **Left-click any chip on the Taskbar Pill**: Opens/switches to that active app's card (click again to collapse).
- **Shift + Right-drag the Taskbar Pill**: Move the pill anywhere along your screen/taskbar.
- **Auto-hide taskbar**: by default the pill hides and reappears with the taskbar (`"pillOnAutoHide": "follow"`). Set it to `"float"` in `config.json` to keep it visible beside the tray even while the taskbar is hidden.
- **Click anywhere outside the widget**: hides the card (reopen it from the pill or tray icon). Turn off with `"hideFlyoutOnOutsideClick": false`.
- **The pill shows 5-hour usage only** by default; weekly limits are on the card. Settings > *Pill shows* > "5-hour + weekly" adds the weekly figure (`"pillShowWeekly"`). Apps without a 5-hour limit (OpenChamber's budget) show their headline number.
- **Pets move only while their app is busy**: each pet, in the pill and the card, stands still unless its own app is working on a task (busy or waiting for you); another app being busy doesn't wake it. Petting and the right-click animations still play. Untick *Pets move only while their app is busy* (Settings > Pets) to keep them all moving (`"mascotsRestWhenIdle"`).
- **Petting** plays every animation in order by default; Settings > *Petting plays* > "A random animation" picks at random, never the same one twice in a row (`"petOrder"`).
- **Limit notifications**: a Windows notification when a real limit crosses `warnPercent` (65) and again at `critPercent` (85). Each fires once per window and re-arms after the limit resets (`"notifyOnLimits"`).
- **Real limits vs. estimates**: numbers starting with `~` are estimates from local logs against your own `dailyTokenTarget` (Antigravity always; Codex until its CLI has logged rate limits; OpenChamber when nothing is spent). Estimates never trigger notifications.
- **Sessions on hover**: hover the card's SESSIONS line for every Claude Code session — `▶` working, `?` waiting for you (and for what), `○` idle — with its folder. Sessions on other machines can be added with `remoteSessions` in `config.json` (URLs or file paths returning `{ "generatedAt", "host", "sessions": [ ... ] }` in the shape of `~/.claude/sessions/<pid>.json`), as in clawd-usage-winwidget.
- **Service status**: a line under the status row — "All Systems Operational", or the active incident in yellow/red — from status.claude.com (Claude) and status.openai.com (Codex). Click opens the status page.
- **Plan and account**: the Claude card's footer shows your plan and email from `claude auth status` (red if the login expired).
- **Clawd's panel** (the icon left of the hearts, from clawd-usage-winwidget): a window beside the card with five tabs.
  - **Chat** — ask Clawd about your computer or for a reminder; each message is a headless `claude -p` call in its own conversation (your Claude Code sessions are untouched), read-only, with changes offered as a script you see in full and approve (**Run** / **Refine** / **Not now**). *AUTO* runs scripts without the click; *Full access* (Settings > Clawd) uses `bypassPermissions`. Uses your plan's limits; model `chatModel` (Sonnet).
  - **Reminders** — fire on time as a card in the corner (snooze +15m / +1h / +3h / tomorrow, or done), with a bell on the icon and a hop from the pet. The "when" box understands `18:30`, `tomorrow 10`, `+20m`, `in a week`, `mon 9:00`…
  - **Tasks** — recurring jobs Clawd runs in the background (`every: 10m`, `at: 09:00`, `hours: 8-23`), saying something only when there's news; they wait while your session or week is at `tasksMaxPercent` (80%).
  - **Actions** — saved one-click commands (run locally, no tokens) or mini-skills for Clawd.
  - **Lists** — checklists like shopping lists (add several items at once with commas).
  - Plus **tips about this PC** every half hour: low disk space, junk in Temp / Downloads / caches, new autostart entries, apps unused for 90+ days, a pending Windows Update restart, long uptime, programs hogging memory or CPU. Local and read-only.
  - Everything lives as plain files in Clawd's home (`%USERPROFILE%\Clawd`, `clawdHome`). Settings > *Clawd* turns each tab on or off and sets the chat options; *Clawd's own session* keeps a Claude Code session there with Remote Control so you can talk to him from your phone.
- **Claude Code settings tab** (Settings > *Claude Code*, from clawd-usage-winwidget): a picked set of Claude Code's own `~/.claude/settings.json` keys — model of new sessions, fast mode, language of answers, permission mode at start, auto-compact, auto memory, `/rewind` checkpoints, the byline in commits, how long sessions are kept, the update channel, the terminal theme and renderer, answer style, transcript view, tips, phone pushes and more — each with a hint on hover. Changes are saved at once; only the changed key is rewritten (everything else, order included, stays), written the way Claude Code writes it, and the file as it was before your first change is kept as `settings.json.clawd-bak`. A file that doesn't parse is left alone. Follows `CLAUDE_CONFIG_DIR`.
- **Real sky and live weather** (from clawd-usage-winwidget): the sky row follows your real sunrise and sunset, the sun and moon travel an arc (the moon in its actual phase), stars twinkle at night, and the weather adds drifting clouds, drizzle, rain, showers, snow (settling underfoot), fog and thunderstorms. Hover the sky for place, temperature, weather, wind, sunrise/sunset and the moon. Weather comes from [Open-Meteo](https://open-meteo.com), falling back to [met.no](https://api.met.no); the location is looked up once per run by IP via [ipwho.is](https://ipwho.is) — set `weatherLat` / `weatherLon` to skip that. Settings > Look > *Sky* switches to each app's own sky instead (`skyMode`), and any app can pick a sky on the Apps tab. Right-click the pet > *Sky (preview)* to try any time of day or weather.
- **Animated themes**: Halloween (fog, wisps, bats, a ghost, a spider; a graveyard under a big moon), Christmas (garland, snowy house, snowman, tree, Santa's sleigh), Cyberpunk (neon rain and a flickering skyline), Space (starfield, nebulae, planets, a little ship) and Ocean (sunbeams, bubbles, kelp, fish, a jellyfish). *By season* picks Halloween in September-October and Christmas from November to 14 January.
- **Pet reactions** (from clawd-usage-winwidget): hops when a session finishes its reply, celebrates with confetti and a green "!" when a limit resets, sweats and darts his eyes near the red threshold, whistles while strolling, and dozes standing up after 10 minutes with no mouse over the card (sometimes startling awake).
- **27 skins with preview cards**: Settings > Apps shows each app's own pet wearing every skin — hover to see him raise his arms, click to pick. The last card opens the skins folder for your own.
- **LIMITS · 7 DAYS** (in the ▾ details): the focused app's 5-hour (green) and weekly (blue) percentages over the last week — for Claude, Antigravity and Codex, whichever report real limits. Hover for the moment under the cursor. Each real reading is a sample in `usage-history.json`; the line breaks where the widget was off. **PROJECTS · 7 DAYS** (Claude): the projects that spent the most this week, from Claude Code's transcripts weighted by model price — an estimate, not an official figure. Turn both off with `showHistory`.
- **Versions** (in the ▾ details): your Claude Code version — yellow when an update is out; hover for what's new, click to run `claude update` — and this widget's version. When a new widget release is out you get a notification once; clicking the line downloads its `AIUsageWidget-Setup.exe` and installs it over the current copy (your settings stay). A git checkout only opens the release page.
- **Languages**: English, Русский, Français, Português (Brasil) and Español — Settings > Look > *Language* (`language`). The card, pill, tray menu, Settings, Clawd panel, notifications and every provider's lines follow at once; dates and weekday names use the language's own format. Words not translated yet stay in English.
- **Settings window tabs** — *Look* (pill style, theme, accent colour, scale), *Window* (opacity, always on top, click-outside, which blocks the card shows, pill and tray options, notifications), *Pets* and *Apps* (per-app tracking, skin, sky, headline number). New keys: `accent`, `trayResetClock`, `showMascot`, `showSky`, `showSessions`, `showStats`.
- All of the above are also in the **`⚙` Settings window** (Behaviour section, plus a per-app *Headline number* choice for Claude: session or week).

## Testing
```powershell
powershell -ExecutionPolicy Bypass -File tools\smoke.ps1
```
Runs `tools\unit-tests.ps1` (usage parsing, Codex rate limits, config saving, log cap, temp cleanup), then starts the widget in smoke mode on a copy of your config, saves PNG screenshots of the pill and every card, and runs `tools\ui-tests.ps1` inside it (clicks, menus, settings, pet, alerts). Your real `config.json` and `widget-error.log` are never touched.
- **Left-click Mascot**: Pets the mascot (spawns a pixel heart + plays a random animation).
- **Right-click Mascot**: Instant menu to switch **Skins**, trigger **Animations**, or test **Moods**.
- **`⚙` Gear Icon**: Opens the GUI Customizer (Global Theme, Scale, Idle Behavior, Per-App Skin & Sky Scene).
- **`▾` Arrow Icon**: Expands 24-hour stats + **Idle Apps Peek** list.

## Customizing Skins, Themes & New Apps (Hot-Reloaded!)

### 1. Custom Mascot Skins (`skins/shared/*.txt` or `skins/<app>/*.txt`)
Uses the exact 18-column ASCII format from `clawd-usage-winwidget`. Save any `.txt` file and the running widget updates immediately:
```yaml
---
name: Top Hat
body: #D77757   # optional: override mascot body color
eyes: #141416   # optional: override eye color
k: #4B5563      # single-character pixel color keys
r: #DC2626
---
......kkkkkkk.....
......kkkkkkk.....
......rrrrrrr.....
...kkkkkkkkkkkkk..
```

### 2. Custom Themes (`themes/*.json`)
Copy [`themes/custom-example.json`](./themes/custom-example.json) to e.g. `themes/dracula.json`:
```json
{
  "bg": "#FF282A36",
  "pill": "#F2282A36",
  "border": "#40BD93F9",
  "accent": "#FFBD93F9",
  "scene": "nebula"
}
```

### 3. Adding Another AI App (`providers/<newapp>.ps1`)
Drop any new `<app>.ps1` file into [`providers/`](./providers/) calling `Register-UsageProvider @{ id = '...'; short = '...'; title = '...'; pillColor = '...'; collect = { ... } }` — `lib/providers.ps1` auto-discovers it on launch.

## Licence
[MIT](LICENSE). The parts ported from clawd-usage-winwidget keep their original MIT notice in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Credits
Based on [clawd-usage-winwidget](https://github.com/Enhed/clawd-usage-winwidget) by Enhed (MIT). Its licence and notice are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Clawd and Claude are Anthropic's; this project is not affiliated with Anthropic.
