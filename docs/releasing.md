# Releasing

Merging a change to the app releases it. `.github/workflows/release.yml` runs on every push to `main`:

1. `bin/next-version.sh` looks at what merged since the last release. A merge counts when it changes the app and its type is not `docs`, `chore`, `ci`, `test`, `build`, `refactor` or `style`. If none counts, the run stops.
2. The pull request titles give the version. `fix` raises the last number and `feat` the middle one. A breaking change (`feat!:`, or `BREAKING CHANGE` in the body) raises the first, or the middle one while the version is still 0.x. The titles also become the release's "What's new", so write them for the people who use the app.
3. `bin/make-dmg.sh` builds the app with that version, signed with the Developer ID certificate and notarized by Apple.
4. The release commit is tagged `v<version>` and published as the GitHub release, with the DMG.
5. The new version and SHA-256 go to `Casks/smallknock.rb` in [gem7318/homebrew-tap](https://github.com/gem7318/homebrew-tap), and the release commit goes back to `main`.

To pick a number yourself, raise `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` in a pull request. The workflow releases that version as it is.

## Secrets

They live in the `release` environment of gem7318/smallknock, which only `main` can use. A pull request cannot read them. The release job names any that are missing before it builds.

| Secret | What it holds |
|---|---|
| `DEVELOPER_ID_P12` | The Developer ID Application certificate and its private key, as a base64 `.p12` |
| `DEVELOPER_ID_P12_PASSWORD` | The password the `.p12` was exported with |
| `NOTARY_KEY` | An App Store Connect API key, the contents of its `AuthKey_<id>.p8` |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the keys list |
| `TAP_DEPLOY_KEY` | The private half of a deploy key that can write to gem7318/homebrew-tap and nothing else |
| `MAIN_DEPLOY_KEY` | The private half of a deploy key that can write to gem7318/smallknock, for the version commit on `main` |

Replace one with `gh secret set <name> --env release --repo gem7318/smallknock`. With no value given it asks, which keeps the value out of your shell history.

- **Certificate.** In Keychain Access, open My Certificates, right-click "Developer ID Application: ..." and choose Export to save a `.p12` with a new password. Then `base64 -i developer-id.p12 | gh secret set DEVELOPER_ID_P12 --env release --repo gem7318/smallknock`.
- **Notarization key.** In App Store Connect, open Users and Access, Integrations, App Store Connect API, and generate a team key with the Developer role. Apple offers the `.p8` once, so keep a copy somewhere safe.
- **Deploy keys.** One for each repo. For the tap, make a pair with `ssh-keygen -t ed25519 -N '' -f tap-key`, add `tap-key.pub` to gem7318/homebrew-tap with `gh repo deploy-key add tap-key.pub --allow-write`, store `tap-key` as the secret, then delete both files. Do the same on gem7318/smallknock for `MAIN_DEPLOY_KEY`. The ruleset on `main` asks everyone for a pull request with a passing `CI Result`, and exempts deploy keys, so never give this repo another key that can write.

## If a release fails

- **Before "Publish the release".** Nothing is public. Fix the cause and merge, or re-run the failed job from the Actions page. The next push to `main` also tries again.
- **In "Homebrew cask" or "Version on main".** The release is out and only that step is behind. Choose "Re-run failed jobs", not "Re-run all jobs".
