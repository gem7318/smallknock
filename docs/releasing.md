# Releasing

Merging a version bump to `main` releases it. The pull request raises `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` and adds `docs/releases/<version>.md`, the release's "What's new" as a Markdown list.

`.github/workflows/release.yml` runs on every push to `main`:

1. It compares the version in `Resources/Info.plist` with the published releases, and stops there if that version is out.
2. It builds the app with `bin/make-dmg.sh`, signed with the Developer ID certificate and notarized by Apple.
3. It tags the merged commit `v<version>` and publishes the GitHub release with the DMG.
4. It commits the new version and SHA-256 to `Casks/smallknock.rb` in [gem7318/homebrew-tap](https://github.com/gem7318/homebrew-tap).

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

Replace one with `gh secret set <name> --env release --repo gem7318/smallknock`. With no value given it asks, which keeps the value out of your shell history.

- **Certificate.** In Keychain Access, open My Certificates, right-click "Developer ID Application: ..." and choose Export to save a `.p12` with a new password. Then `base64 -i developer-id.p12 | gh secret set DEVELOPER_ID_P12 --env release --repo gem7318/smallknock`.
- **Notarization key.** In App Store Connect, open Users and Access, Integrations, App Store Connect API, and generate a team key with the Developer role. Apple offers the `.p8` once, so keep a copy somewhere safe.
- **Tap deploy key.** Make a pair with `ssh-keygen -t ed25519 -N '' -f tap-key`, add `tap-key.pub` to gem7318/homebrew-tap with `gh repo deploy-key add tap-key.pub --allow-write`, store `tap-key` as the secret, then delete both files.

## If a release fails

- **Before "Publish the release".** Nothing is public. Fix the cause and merge, or re-run the failed job from the Actions page. The next push to `main` also tries again.
- **In "Homebrew cask".** The release is out and only the cask is behind. Choose "Re-run failed jobs", not "Re-run all jobs": the release job stays as it is and the cask job runs again with the same SHA-256.
