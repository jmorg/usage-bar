# UsageBar

A macOS menu-bar meter for three AI plan limits: two Claude logins and OpenAI Codex. Each
account shows its 5-hour usage (top) over its weekly usage (bottom). Each number is colored
by pace against an even spend across its window:

- green: under pace (more than 10 points below even)
- normal text color: on pace (within 10 points)
- red: ahead of pace (more than 10 points above)
- faded: pace unknown or idle; a dimmed column means the last refresh failed

The dropdown shows, for each window, the usage, the signed pace in points (`−58 pts`), a bar
with a tick where an even spend would be by now, the reset time and countdown, and where you
are heading by reset at the current rate.

To move the item, hold ⌘ and drag it in the menu bar; the position is remembered.

## Install

```sh
./install.sh            # builds, signs ad hoc, installs ~/Applications/UsageBar.app, launches it
swift test              # pace, projection and parser tests
.build/release/UsageBar --snapshot /tmp/ub   # fetch once, write bar and dropdown PNGs (light and dark), exit
```

`--snapshot` is the quick check for a UI change: about a second per pass, no screen or click needed.

Turn on **Open at Login** from the dropdown.

## Where the numbers come from

| Label | Source | Credentials |
|---|---|---|
| C1 | `GET api.anthropic.com/api/oauth/usage` | Claude Code's Keychain item for the default `~/.claude` config |
| C2 | same | Keychain item for `CLAUDE_CONFIG_DIR=~/.claude-tac` (`Claude Code-credentials-<sha256(dir)[:8]>`) |
| AI | `GET chatgpt.com/backend-api/wham/usage`, else the last `rate_limits` line in `~/.codex/sessions` | `~/.codex/auth.json` |

The account list is `accounts` in `Sources/UsageBar/Providers.swift`. The menu names each
Claude account by the email its own profile endpoint reports.

Data refreshes every 5 minutes, on wake, and from **Refresh Now**. Pace redraws every minute.

## Known limits

- **UsageBar never refreshes an OAuth token.** Refreshing rotates the refresh token
  underneath the CLI that owns it. When a token has expired, the dropdown says which command
  to run (`claude`, `CLAUDE_CONFIG_DIR=~/.claude-tac claude`, or `codex`), and the bar keeps
  the last reading, dimmed.
- **Codex numbers can be old.** Codex's access token lasts a short time. Once it has expired,
  the numbers come from your last local Codex session. Usage from Codex cloud or another
  machine is missing until you next run Codex here.
- These endpoints are undocumented and could change.
