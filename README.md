# SmallKnock

A Mac menu bar app that shows every open Claude Code question on this Mac and lets you answer from one place.

SmallKnock is an independent project. It is not made, endorsed or supported by Anthropic.

#### See the [SmallKnock documentation](https://claude.ai/artifact/MRZgeMsfSf6cnmy8iD6zBZ#overview) for more detail.

![SmallKnock demo: a question pops up, opens into a card, shows its shortcuts and is answered by key](docs/images/demo.gif)

## Install

You need macOS 15 or later.

```bash
brew install --cask gem7318/tap/smallknock
smallknock hooks install
open -a SmallKnock
```

- `hooks install` connects Claude Code to the app. Your other settings are kept, and a backup is saved beside the file.
- It then offers to add one line to `~/.claude/CLAUDE.md` that asks sessions to put their questions to you with `AskUserQuestion`. Say yes: only an answer to that tool counts as yours ([why](docs/adr/0002-sessions-are-told-to-ask-with-askuserquestion.md)).
- `open -a SmallKnock` starts the app, and its icon appears in the menu bar.
- `brew uninstall --cask smallknock` quits it and takes the hooks and that line out again.
- Without Homebrew, download the DMG from [Releases](https://github.com/gem7318/smallknock/releases/latest), drag SmallKnock to Applications, then run `/Applications/SmallKnock.app/Contents/MacOS/smallknock-cli link`, `smallknock hooks install` and `open -a SmallKnock`.

## Update

```bash
brew update
brew upgrade --cask smallknock
```

- If SmallKnock is running, Homebrew quits it and opens the new version. Your settings and hooks stay.
- Without Homebrew, quit SmallKnock, download the latest DMG from [Releases](https://github.com/gem7318/smallknock/releases/latest) and drag it to Applications over the old one, then run `open -a SmallKnock`.

## Uninstall

```
brew uninstall --cask smallknock
```

## How it works

- A Claude Code session asks you something, and a small pop-up appears at the top right.
- Open it into a card and answer with a click or a key. The question also stays in its chat, and whichever answer comes first wins.
- Every open question also waits in the menu bar list.
- The pop-up doesn't take focus until you open it, so its keys work from any app.

<img src="docs/images/popup.png" width="420" alt="The small pop-up"> <img src="docs/images/card.png" width="420" alt="The open card">

The full guide covers the pop-up, the list, silencing, settings, the `smallknock` command and how it all fits together: **[SmallKnock guide](https://claude.ai/artifact/MRZgeMsfSf6cnmy8iD6zBZ)**.

## Keyboard shortcuts

- These work from any app.
- The modifier keys can be changed in Settings, if `⌃` clashes with something you use, such as tmux (`⌃B`).

| Keys | Action | Active |
|---|---|---|
| `⌃⌥M` | Silence or unsilence | Always |
| `⌃⌥Q` | Show or hide all questions, even while held back | Always |
| `⌃⌥L` | Open or close the menu bar list | Always |
| `⌃⌥P` | Show or hide a preview pop-up | Always |
| `⌃1` to `⌃5` | Choose an option on the open question | Pop-up showing |
| `⌃T` | Type a reply: Return submits, Shift-Return starts a new line, Esc gives the keyboard back | Pop-up showing |
| `⌃↩` | Expand the notification or collapse it back, keeping the draft | Pop-up showing |
| `⌃⇧R` | Reverse oldest-first/newest-first order | Expanded pop-up or list |
| `⌘1` to `⌘9` | Jump to a visible question; hold Control to reveal hints | Expanded pop-up or list |
| `⌃N` | Next: send if the question has an answer, otherwise go to the next card | Pop-up showing |
| `⌃S` | Skip: answer "[No preference]", the same as the chat's Skip button | Pop-up showing |
| `⌃X` | Dismiss: off the pop-up, still in the list and the chat | Pop-up showing |
| `⌃O` | Open the session | Pop-up showing |
| `⌃B` | Back: the previous question of a series, or the card above | Pop-up showing |

## Contributing

- Fork it, change it and build your own. Every change to this repo is a pull request; see [CLAUDE.md](CLAUDE.md) for the house rules.
- Why some things are deliberately the way they are: [docs/adr](docs/adr/README.md).

### Build from source

- You need Apple's Command Line Tools: run `xcode-select --install` if you don't have them. Xcode works too, but you don't need it.

```bash
git clone https://github.com/gem7318/smallknock.git
cd smallknock
bin/install-app.sh
~/Applications/SmallKnock.app/Contents/MacOS/smallknock-cli link
smallknock hooks install
open -a SmallKnock
```

- `bin/install-app.sh` builds the app into `~/Applications/SmallKnock.app` and opens it. `link` puts the `smallknock` command on your PATH.

### Test

```bash
swift build
bin/test.sh
swiftformat --lint .
bin/check-docs.sh
```

- `bin/test.sh` is `swift test`, plus the one flag the tests need when only the Command Line Tools are installed.
- CI runs the same on every pull request.

### Release

Merging a change to the app releases it. You never edit the version by hand.

- The pull request title picks the number: `fix` takes 0.1.3 to 0.1.4, `feat` to 0.2.0. The titles also become the release's "What's new".
- `.github/workflows/release.yml` then builds, signs, notarizes and publishes the release, and moves the Homebrew cask and the version on `main` to it.
- Other types (`docs`, `chore`, `ci`, `test`, `build`, `refactor`) release nothing, and neither does a `fix` that does not reach the app.
- The secrets it needs, and what to do when it fails: [docs/releasing.md](docs/releasing.md).

To build a release DMG on your own Mac instead:

```bash
bin/make-dmg.sh
```

- It builds a universal app, signs it with the Developer ID Application certificate in your keychain, notarizes and staples it, packs it in `dist/SmallKnock-<version>.dmg`, then notarizes and staples the DMG.
- It ends with `bin/check-dmg.sh`, which fails unless both the DMG and the app inside it carry a notarization ticket. Run it on any release DMG to check it.
- Notarization reads credentials saved once with `xcrun notarytool store-credentials smallknock`.
- `--unsigned` skips signing and notarization to check the packaging only.
- The app icon comes from `brand/app-icon-source.png`; `swift bin/make-app-icon.swift` rebuilds `Resources/AppIcon.icns`.

## Licence

MIT. See [LICENSE](LICENSE).
