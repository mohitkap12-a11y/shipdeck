# Shipdeck

A native Mac dashboard for GitHub: repositories by latest activity, open and past pull requests, Actions and repository insights from several accounts, live in one window.

macOS 14 or later, Apple silicon. SwiftUI, no third-party packages.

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

Add an account with a classic token that has `repo`, `workflow` and `read:org`.

To offer sign-in with a code instead, register an OAuth App with Device Flow turned on, save its client ID in `Resources/github-client-id.txt` and build again. The client ID is public. No client secret is needed, and none belongs in this repository.

## What happens on a push to `main`

- App files changed: `ci.yml` runs the tests, builds the app, takes screenshots with sample data and puts them on the `builds` branch. That branch only ever holds the newest build.
- `site` changed: `pages.yml` deploys the website. This needs Settings, Pages, Source set to GitHub Actions.

To show a download button on the website, set the address in `site/config.js`.
