# Releasing

Pushing an annotated tag `v<version>` runs `.github/workflows/release.yml`. It checks that the tag matches `Resources/Info.plist`, builds a universal app with `bin/make-dmg.sh`, signs it with the Developer ID certificate, notarizes and staples the DMG, publishes the GitHub release with the tag's message as "What's new", then commits the new version and SHA-256 to `Casks/smallknock.rb` in [gem7318/homebrew-tap](https://github.com/gem7318/homebrew-tap).

## Secrets

Set each once, as a repository secret on gem7318/smallknock. The workflow stops at its first step and names any that are missing.

| Secret | What it holds |
|---|---|
| `DEVELOPER_ID_P12` | The Developer ID Application certificate and its private key, as a base64 `.p12` |
| `DEVELOPER_ID_P12_PASSWORD` | The password the `.p12` was exported with |
| `NOTARY_KEY` | An App Store Connect API key, the contents of its `AuthKey_<id>.p8` |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the keys list |
| `TAP_TOKEN` | A GitHub token that can push to gem7318/homebrew-tap |

### Developer ID certificate

1. In Keychain Access, open My Certificates, right-click "Developer ID Application: ..." and choose Export. Save it as `developer-id.p12` with a new password.
2. Set both secrets, then delete the file:

```bash
base64 -i developer-id.p12 | gh secret set DEVELOPER_ID_P12 --repo gem7318/smallknock
gh secret set DEVELOPER_ID_P12_PASSWORD --repo gem7318/smallknock
rm developer-id.p12
```

`gh secret set` with no value asks for it, so the password stays out of your shell history.

### Notarization key

1. In App Store Connect, open Users and Access, then Integrations, then App Store Connect API. Under Team Keys, generate a key with the Developer role.
2. Download `AuthKey_<id>.p8` (Apple offers it once), and note the key ID and the issuer ID.
3. Set the three secrets, then delete the file:

```bash
gh secret set NOTARY_KEY --repo gem7318/smallknock < AuthKey_<id>.p8
gh secret set NOTARY_KEY_ID --repo gem7318/smallknock
gh secret set NOTARY_ISSUER_ID --repo gem7318/smallknock
rm AuthKey_<id>.p8
```

### Tap token

1. On GitHub, open Settings, Developer settings, Personal access tokens, Fine-grained tokens, and generate one.
2. Repository access: only gem7318/homebrew-tap. Permissions: Contents, read and write. Pick an expiry and note it here when it runs out.
3. Set it:

```bash
gh secret set TAP_TOKEN --repo gem7318/smallknock
```

## If a release fails

- Before "Publish the release", nothing public has changed: fix the cause, delete the tag (`git push origin :v<version>` and `git tag -d v<version>`), and tag again.
- After it, the release is out. Do not re-run the workflow, which would build a DMG with a different SHA-256. Bump `version` and `sha256` in the cask by hand, with the SHA-256 from the release notes.
