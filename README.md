# UsageBar

A macOS menu-bar meter for three AI plan limits: two Claude logins and OpenAI Codex. Each
account shows its 5-hour usage (top) over its weekly usage (bottom).

The bar stays calm: a number only changes when its window is **ahead of an even pace** (more
than 10 points over), and then it turns into a red pill. The pill is a change of shape as well
as color on purpose: on a tinted menu bar, red text measured 1.00:1 against the background.
Faded numbers mean idle or a failed refresh.

The dropdown gives each account a chart of its week: the dashed diagonal is an even spend, the
shaded triangle is the budget so far, the dot is now, and the dotted line projects the current
rate to the reset. Below it, each window shows its usage, the distance from even pace in points
(blue under, red over; a colorblind-safe pair), and when it refills.

To move the item, hold ⌘ and drag it in the menu bar; the position is remembered.

## Install

```sh
./install.sh            # builds, signs ad hoc, installs ~/Applications/UsageBar.app, launches it
swift test              # pace, projection and parser tests
.build/release/UsageBar --snapshot /tmp/ub   # fetch once, write bar and dropdown PNGs (light and dark), exit
```

`--snapshot` is the quick check for a UI change: about a second per pass, no screen or click needed.
`--variants <dir>` renders the three bar treatments (numerals, tracks, rings) side by side on a
tinted, dark and light bar, with a labelled demo over-pace state.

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

- **Claude tokens are never renewed by UsageBar.** Renewing would replace the login Claude Code
  stores in the Keychain. When a Claude token has expired, the dropdown says which command to run
  (`claude` or `CLAUDE_CONFIG_DIR=~/.claude-tac claude`), and the bar keeps the last reading.
- **Codex tokens are renewed by UsageBar**, because the CLI renews its token only when it runs,
  and without a fresh token the live numbers (which include Codex use on chatgpt.com) are
  unavailable. UsageBar renews it the way the CLI does and writes it back to `~/.codex/auth.json`,
  which the CLI reads on its next start. It skips this while a `codex` process runs, and before its
  first write it keeps one owner-only copy of the file as `auth.json.usagebar-backup`. If renewal
  fails, it falls back to the last local Codex session and asks for `codex login`.
- **The Anthropic usage endpoint rate-limits bursts**, and TokenEater polling the same account
  counts against it. UsageBar retries after 1, 2, then 4 minutes, and shows the last saved reading
  in the meantime.
- These endpoints are undocumented and could change.
