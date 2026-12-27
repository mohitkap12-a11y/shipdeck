# Shipdeck

A native Mac dashboard for GitHub: repositories by latest activity, open and past pull requests, Actions and repository insights from several accounts, live in one window.

macOS 14 or later, Apple silicon. SwiftUI. The only third-party package is Sparkle, for updates.

## Folders

| Path | What is in it |
|---|---|
| `Sources/ShipdeckCore` | GitHub client, models, insight rules. No UI, so it is tested on Linux. |
| `Sources/Shipdeck` | The app |
| `Tests/ShipdeckCoreTests` | Tests of the core |
| `site` | The website, plain HTML, CSS and JavaScript |
| `scripts/build-app.sh` | Builds `build/Shipdeck.app` and `build/Shipdeck.zip` |

## Run it

```bash
swift run Shipdeck --demo      # sample data, no account needed
swift test
scripts/build-app.sh
```

## Sign in to GitHub

Shipdeck shows a code, and you enter it on github.com. A classic token with `repo`, `workflow` and `read:org` works too, and is the way in for GitHub Enterprise Server.

The code needs an OAuth App with **Device Flow** turned on. Its client ID is in `Resources/github-client-id.txt`, and CI asks GitHub for a code to check it. The client ID is public. No client secret is needed, and none belongs in this repository. Without the file, builds offer only the token.

## What happens on a push to `main`

- App files changed: `ci.yml` runs the tests, builds the app and puts it on the `builds` branch. That branch only ever holds the newest build. With the repository variable `MAC_RUNNER=self-hosted`, the app is built on the Mac mini (a runner of this repository with the label `macpeek-mac`) instead of GitHub's `macos-15`.
- `site` or `CHANGELOG.md` changed: `pages.yml` deploys the website, with the newest release on it.

A tag `vX.Y.Z` releases that version: see [docs/release.md](docs/release.md). What people read about it comes from [CHANGELOG.md](CHANGELOG.md).
