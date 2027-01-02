# Releasing Shipdeck

## One-time setup

Repository, Settings, Secrets and variables, Actions. The first six are the same values MacPeek uses.

| Kind | Name | Value |
|---|---|---|
| Secret | `DEVELOPER_ID_CERT_P12_BASE64` | the Developer ID Application certificate with its private key, as a `.p12` in Base64 |
| Secret | `DEVELOPER_ID_CERT_PASSWORD` | the password of that `.p12` |
| Secret | `NOTARY_API_KEY_P8_BASE64` | the App Store Connect API key (`.p8`) in Base64 |
| Secret | `NOTARY_API_KEY_ID` | its key ID |
| Secret | `NOTARY_API_ISSUER_ID` | the issuer ID |
| Secret | `SPARKLE_ED_PRIVATE_KEY` | the private key that signs updates |
| **Variable** | `SPARKLE_PUBLIC_ED_KEY` | the public key that belongs to it |

GitHub never shows a secret again, so they can't be copied from MacPeek's settings. Take them from where they are kept, or
export them again on the Mac that made them:

```bash
# Certificate: copies DEVELOPER_ID_CERT_P12_BASE64. The password you choose is DEVELOPER_ID_CERT_PASSWORD.
security find-identity -v -p codesigning | grep "Developer ID Application"   # has to list exactly one
security export -k ~/Library/Keychains/login.keychain-db -t identities -f pkcs12 -P "CHOOSE-A-PASSWORD" -o ~/Desktop/signing.p12
base64 -i ~/Desktop/signing.p12 | pbcopy

# Notary key: copies NOTARY_API_KEY_P8_BASE64. Key ID and issuer ID are in App Store Connect, Users and Access, Integrations.
base64 -i ~/Downloads/AuthKey_XXXXXXXX.p8 | pbcopy

# Sparkle: prints SPARKLE_PUBLIC_ED_KEY, then copies SPARKLE_ED_PRIVATE_KEY.
curl -fsSL -o /tmp/Sparkle.tar.xz https://github.com/sparkle-project/Sparkle/releases/download/2.9.6/Sparkle-2.9.6.tar.xz
mkdir -p /tmp/sparkle && tar -xJf /tmp/Sparkle.tar.xz -C /tmp/sparkle
/tmp/sparkle/bin/generate_keys -p
/tmp/sparkle/bin/generate_keys -x ~/Desktop/sparkle_private_key && pbcopy < ~/Desktop/sparkle_private_key
```

Apple lets you download a `.p8` only once. If it is gone, make a new key there with the Developer role. Afterwards, delete
`signing.p12` and `sparkle_private_key` from the Desktop.

The Sparkle pair can't change once 1.0.0 is out: installed copies accept only updates signed with it. Keep a backup.

## Every release

1. In `CHANGELOG.md`, put the date in the version's heading: `## 1.1.0 - 2027-01-20`.
   `main` is protected, so the change log goes there through a pull request. Shipping from inside Shipdeck does this
   and the tag for you: it opens the pull request, merges it when the rules allow it, and tags the merged commit.
2. Optional: Actions, Release, Run workflow. A rehearsal does everything except publishing.
3. Tag the commit on `main`:

   ```bash
   git tag v1.1.0 && git push origin v1.1.0
   ```

The workflow tests, builds, signs, notarizes, lets an older copy update itself to the new version, creates the GitHub
release and puts the disk image and the update feed on the website. The download button, the version history page and the
update in the app follow from that.

The last job starts the Website workflow and waits until people can get the version there. If the website fails, that job
fails with its error, and the version is only on GitHub until then. Re-run the failed job: it starts the website again.

## A beta first

To test the next version before everyone gets it, press **Ship a Beta…** on the Next release page in Shipdeck, or tag it:

```bash
git tag v1.1.0-beta.1 && git push origin v1.1.0-beta.1
```

It is built, signed and notarized like a release, with the notes from `CHANGELOG.md`, and the version there can stay
"Unreleased". GitHub lists it as a pre-release.

Copies with **Get beta versions** on (Settings, General) update to it by themselves, and to 1.1.0 once that is out. All others
never hear of it: the feed marks the beta with `<sparkle:channel>beta</sparkle:channel>`, and Sparkle skips marked entries
unless the switch is on. The website keeps offering the last full release. Only the newest beta is in the feed, and it leaves
when its full version is out.

The switch is there since 1.1.0-beta.2. Older copies need that one, or a newer one, installed by hand from its release page.

To take back a beta, delete its release on GitHub and run the Website workflow. Macs that have it keep it until a higher
version comes.

## How updates reach people

People get Shipdeck and its updates from the website, not from this repository. The Website workflow copies the newest
release's disk image and `appcast.xml` to GitHub Pages. Shipdeck reads `https://mohitkap12-a11y.github.io/shipdeck/appcast.xml`
once a day. **That address is built into every copy**, so renaming the repository or the account, or switching Pages off,
would cut people off from updates. A custom domain is safe: GitHub redirects the old address.

## What people see

- A new version downloads in the background. A green **Restart to Update** button appears in the toolbar and shows what is new.
- It installs on that button or when Shipdeck quits.
- After it, What's New lists every version since the one they had.
- With background downloads off in Settings, the button says **Update Available** and opens Sparkle's window.

To take back a bad release, publish a higher version. Shipdeck never goes back to a lower one.
