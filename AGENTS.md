# UsageBar

A native macOS menu-bar app (SwiftPM, no Xcode project). `README.md` covers what it shows,
install, and where the numbers come from.

## Layout

- `Sources/UsageCore`: pure logic with tests: windows, pace, projection, run-out time, parsers,
  the Codex `auth.json` merge.
- `Sources/UsageBar`: the app. `Providers.swift` (accounts, credentials, fetching), `Bar.swift`
  (menu-bar image), `Panel.swift` (dropdown views), `main.swift` (app delegate, cache, backoff),
  `Snapshot.swift` (`--snapshot` renders).

## Working on it

- Check UI changes with `--snapshot <dir> --cached` (about a second, no network) and look at the
  PNGs, including the `-demo-over` ones for the warning states. Then `./install.sh` and look at the
  real menu bar once.
- **Do not loop on live fetches.** `api.anthropic.com/api/oauth/usage` returns 429 after a burst,
  for minutes, and the owner's own bar then shows stale readings. Each `./install.sh` and each
  uncached `--snapshot` is one fetch per Claude account.
- **Credentials:** Claude tokens are read from the Keychain and never written. The Codex token is
  renewed and written back to `~/.codex/auth.json` (see README, Known limits); keep that file and
  its backup owner-only (0600), and never log token values.
- A shell script that times out `UsageBar --snapshot` must not kill it unconditionally: an unknown
  flag starts the full app, which never exits.
