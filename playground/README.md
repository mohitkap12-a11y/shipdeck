# Real-use check

`PlaygroundTests.swift` makes every change the app can make on the real GitHub. It needs a repository that nobody minds losing.

1. Create a repository with a README and a `main` branch.
2. In its Settings, Actions, General, Workflow permissions: allow "Read and write" and "Allow GitHub Actions to create and approve pull requests".
3. Copy `Package.swift`, `Sources/ShipdeckCore`, `Tests`, `Resources/github-client-id.txt` there, and `play.yml` and `echo.yml` into `.github/workflows`.
4. Run "Play" from its Actions tab. Each step prints `PLAY ok` or `PLAY FAIL`.
