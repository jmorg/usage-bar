# UsageBar

A macOS menu-bar meter for three AI plan limits: two Claude logins and OpenAI Codex. It answers
two questions at a glance: am I on pace, and when does each window refill?

**Menu bar.** Per account (C1, C2, CX), the 5-hour usage sits over the weekly usage, colored
by pace like TokenEater: green while on or under an even spend, yellow with ▲ when slightly ahead
(5 to 10 points), and a red pill with ▲ when more than 10 points ahead. Red is a pill rather than
red text because red text measured about 1:1 on a tinted menu bar; the green and yellow were
chosen by measuring contrast there, with darker variants for a light menu bar. `–` means the
account (or that window) is idle, `…` that nothing has been read yet, and a faded label that the
last refresh failed (the numbers then show the last saved reading).

**Dropdown.** Per account, one row per window: a bar (green while on pace) with a tick where an
even spend would be by now, the percent, and the reset time with a countdown. Ahead of pace adds a line; well ahead
says how soon the current rate runs out ("Runs out in 54m · 2h 30m before reset"). An idle
account takes one line.

To move the item, hold ⌘ and drag it in the menu bar; the position is remembered. On a full
menu bar macOS hides the leftmost items first, so drag UsageBar toward the clock if it vanishes.

## Install

```sh
./install.sh            # builds, signs ad hoc, installs ~/Applications/UsageBar.app, launches it
swift test              # pace, projection, parser and Codex auth tests
```

Turn on **Open at Login** from the dropdown.

## Checking a UI change

```sh
bin=$(swift build -c release --show-bin-path)/UsageBar
$bin --snapshot /tmp/ub --cached   # render from the running app's last readings; no network
$bin --snapshot /tmp/ub            # fetch, then render
```

Either writes the bar and the dropdown as PNGs in light and dark, plus a labelled demo state with
account 1 ahead of pace, in about a second. Prefer `--cached`: see the rate limit below.

## Where the numbers come from

| Label | Source | Credentials |
|---|---|---|
| C1 | `GET api.anthropic.com/api/oauth/usage` | Claude Code's Keychain item for the default `~/.claude` config |
| C2 | same | Keychain item for `CLAUDE_CONFIG_DIR=~/.claude-tac` (`Claude Code-credentials-<sha256(dir)[:8]>`) |
| CX | `GET chatgpt.com/backend-api/wham/usage` (includes Codex use on chatgpt.com), else the last `rate_limits` line in `~/.codex/sessions` | `~/.codex/auth.json` |

The account list is `accounts` in `Sources/UsageBar/Providers.swift`. The menu names each
Claude account by the email its own profile endpoint reports.

Data refreshes every 5 minutes, on wake, and from **Refresh Now**. Pace redraws every minute. The
last good reading per account is kept in `~/Library/Application Support/UsageBar/last-readings.json`
and shown at launch.

## Known limits

- **Claude tokens are never renewed by UsageBar.** Renewing would replace the login Claude Code
  stores in the Keychain. When a Claude token has expired, the dropdown says which command to run
  (`claude` or `CLAUDE_CONFIG_DIR=~/.claude-tac claude`), and the bar keeps the last reading.
- **Codex tokens are renewed by UsageBar**, because the CLI renews its token only when it runs,
  and without a fresh token the live numbers (which include Codex use on chatgpt.com) are
  unavailable. UsageBar renews it the way the CLI does and writes it back to `~/.codex/auth.json`,
  which the CLI reads on its next start. It skips this while a `codex` process runs, and before its
  first write it keeps one owner-only copy of the file as `auth.json.usagebar-backup`. If renewal
  fails, it falls back to the last local Codex session and asks for `codex login`.
- **The Anthropic usage endpoint rate-limits bursts** (HTTP 429), and any other tool polling the
  same account, such as TokenEater, counts against it. UsageBar retries after 1, 2, then 4 minutes, and shows the last saved reading
  in the meantime.
- These endpoints are undocumented and could change.
