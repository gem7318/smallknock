# SmallKnock

A Mac menu bar app that shows every open Claude Code question on this Mac and lets you answer from one place.

SmallKnock is an independent project. It is not made, endorsed or supported by Anthropic.

## Screenshots

![SmallKnock demo: a question pops up, opens into a card, shows its shortcuts and is answered by key](docs/images/demo.gif)

- A question arrives as a small pop-up at the top right. ([video](docs/images/demo.mp4))

  <img src="docs/images/popup.png" width="560" alt="The small pop-up">

- Open it into a card to answer with a click or a key.

  <img src="docs/images/card.png" width="560" alt="The open card">

- Every open question also waits in the menu bar list.

  <img src="docs/images/list.png" width="420" alt="The menu bar list">

- Settings, in order: General, Quiet, Shortcuts and Hooks.

  <img src="docs/images/settings-general.png" width="420" alt="General settings"> <img src="docs/images/settings-quiet.png" width="420" alt="Quiet settings"><br>
  <img src="docs/images/settings-shortcuts.png" width="420" alt="Shortcuts settings"> <img src="docs/images/settings-hooks.png" width="420" alt="Hooks settings">

## How it works

- Shows every open question from Claude Code sessions on this Mac.
- Lets you answer from one place.
- Each question also stays in its chat.
- Whichever answer comes first wins.

## Install

- You need macOS 15 or later.

### From the DMG

- Download `SmallKnock-<version>.dmg` from [Releases](https://github.com/gem7318/smallknock/releases/latest).
- Open it and drag SmallKnock to Applications, then open SmallKnock.
- Then, in Terminal:

```bash
/Applications/SmallKnock.app/Contents/MacOS/smallknock-cli link
smallknock hooks install
```

### From source

- You also need Apple's Command Line Tools: run `xcode-select --install` if you don't have them.
- Xcode works too, but you don't need it.

```bash
git clone https://github.com/gem7318/smallknock.git
cd smallknock
bin/install-app.sh
~/Applications/SmallKnock.app/Contents/MacOS/smallknock-cli link
smallknock hooks install
```

- `bin/install-app.sh` builds the app into `~/Applications/SmallKnock.app` and opens it.

### What the two commands do

- `smallknock-cli link` puts the `smallknock` command on your PATH.
  - It goes in `/usr/local/bin` if you can write there.
  - Otherwise it goes in `~/.local/bin`, with a hint if that folder is not on your PATH.
- `smallknock hooks install` adds the app's hooks to `~/.claude/settings.json`.
  - Your other settings are kept.
  - A backup is saved beside the file.
- To take the hooks out again:

```bash
smallknock hooks remove
```

- The command ships inside the app, so nothing else needs installing.
- It is the file `Contents/MacOS/smallknock-cli`.
  - macOS ignores letter case in file names, and the app's own program is already called `Smallknock`.
  - `link` gives it the name `smallknock` on your PATH.

### Hook setup details

- `smallknock hooks status` checks the same things as the Hooks page.
- Setup creates `~/.claude` when needed.
- Setup and removal preserve other commands in shared hook groups.
- Writes use an atomic replacement and keep the preceding changed file as a backup.
- The Hooks page checks the current app's:
  - executable
  - event matchers
  - timeout
  - asynchronous options
- "Configured" describes that user settings file.
  - It does not prove a live session connected.
  - Project or managed settings may override it.
- Copy Diagnostics shares those results without paths or question content.

## What it catches

| Question | How it arrives | How an answer gets back |
|---|---|---|
| `AskUserQuestion` | `PermissionRequest` hook, waiting beside the chat dialog | Fills in the tool's answer; the dialog closes |
| Desktop next-step box | `PostToolUse` on `mcp__ccd_turn__wrap_up`, then `Stop` | Wakes the idle session with a hook event |
| A turn ending in `?` in plain text | `Stop` hook | Wakes the idle session with a hook event |

- A session started with `SMALLKNOCK_SKIP=1` is left alone, for sessions nobody answers at this Mac (driven from a phone or a script).
  - `smallknock config set skip-sessions NAME,...` also leaves alone any session that has one of those environment variables set.
- Cloud sessions do not read local settings, so they never reach the app.

## When a question leaves the list

- It was answered here or in the chat.
- The session did anything that means it moved on: a further tool call, a new message, the end of a turn.
- The hook holding it was killed: Esc in a terminal, or the session closing.

## The pop-up

### Bubble and card

- A question arrives as a bubble the size of a notification.
  - It shows the session name, repository or folder, and branch when available.
- The same metadata identifies the expanded card.
  - A non-repository working directory is shown as a path.
- Neither summary contains transcript prose.
- `⌃↩` opens the card.
  - Pressing it again collapses the card back into its notification without discarding a draft.
- `⌃X` dismisses it (or use the X button).
- Other question keys open the bubble before acting, so nothing is answered unseen.
- Asking for the pop-up yourself, with `⌃⌥Q` or the preview, opens it straight into the card.
- Drag the pop-up anywhere and it stays there.
- Once open into a card, drag its edges to the width and height you want. It keeps that size for every question: a short one leaves room, a long one scrolls.
  - Settings resets both.

### Several questions at once

- Open, it shows the questions in their order.
  - One is open in full.
  - The rest are folded to their session line above and below it.
- Click a folded one to open it.
- `⌃N` opens the next one down and `⌃B` the one above.
  - The one you leave folds where it was.
  - Working through them feels like a list and never a loop.
- Shortcuts act on the open one.

### The list

- The selected card scrolls into view.
- When notifications stack up, the count and List hint open the full queue, including dismissed questions.
- It starts with the oldest received question first.
  - `⌃⇧R` reverses the order, keeping the selected question and its draft.
- The menu bar list has its own selection.
- Search (`⌘F` while the list has focus) filters, in the selected order:
  - session names
  - repositories
  - paths
  - branches
  - session and agent IDs
  - question text
- Hold Control to reveal `⌘1` through `⌘9` for jumping to the corresponding visible question.
  - Those keys navigate questions.
  - `⌃1` through `⌃5` still answer options.
- Option previews can be expanded in full and copied without selecting an answer.

### Multi-question asks

- When one call asks several questions, the card steps through them one at a time and shows "2 of 4".
- Choosing an answer moves on.
- The session gets all the answers together once the last is in.
- Go back with `⌃B`, the arrow, or the progress segments.

### Layout and preview

- Settings has a Layout option.
  - Landscape makes the pop-up and the list 1.5 times as wide, so long questions take fewer lines.
- To see the size without waiting for a question, `⌃⌥P` shows a sample pop-up, even while silenced.
  - It resizes as you change Layout.
  - It reaches no session.
  - It does not count as a question.

## Holding pop-ups back

A question always goes in the menu bar list. These only stop it floating over your work:

- **Silence** (`⌃⌥M`, or the Silence button in the list) holds back every pop-up, for sharing your screen and the like.
  - The menu bar icon is struck through and hides the count.
- **Timed silence** comes from the Silence menu on the pop-up, next to Open and Close.
  - Lengths: 15 minutes, 30 minutes, 1 hour or 8 hours.
  - The Silence button in the list offers the same lengths, plus "Until I turn it back on".
  - The list and the menu bar icon's tooltip show when it ends.
  - Pop-ups return on their own then.
  - `⌃⌥M` and the Settings switch silence until you turn it off.
- **Do not show while using these applications**, on the Quiet page of Settings, holds pop-ups back while a listed app is in front.
  - Claude is on the list to start with.

Anything held back pops up when you unsilence or leave that app, if it is still open.

## Keyboard shortcuts

- These work from any app, because the pop-up never takes focus.
- The modifier keys can be changed in Settings.
  - Settings also says if macOS reports a shortcut as taken.
  - Settings can move them all, if `⌃` clashes with something you use, such as tmux (`⌃B`) or switching desktops.
- If another app also uses a shortcut:
  - SmallKnock registers it alongside that app when macOS allows, so a press may reach both, and Settings says so.
  - If macOS refuses, a `⌃` key moves to the main modifier, and the card shows the combination to press.

| Keys | Action | Active |
|---|---|---|
| `⌃⌥M` | Silence or unsilence | Always |
| `⌃⌥Q` | Show or hide all questions, even while held back | Always |
| `⌃⌥L` | Open or close the menu bar list | Always |
| `⌃⌥P` | Show or hide a preview pop-up | Always |
| `⌃1` to `⌃5` | Choose an option on the open question | Pop-up showing |
| `⌃T` | Type a reply: the cursor goes to the card's reply field, Return submits, Shift-Return starts a new line and Esc gives the keyboard back | Pop-up showing |
| `⌃↩` | Expand the notification or collapse it back, retaining the draft | Pop-up showing |
| `⌃⇧R` | Reverse oldest-first/newest-first order | Expanded pop-up or list |
| `⌘1` to `⌘9` | Jump to a visible question in the current order; hold Control to reveal hints | Expanded pop-up or list |
| `⌃N` | Next: move on or send if the question has an answer, otherwise go to the next card. The card labels what it will do | Pop-up showing |
| `⌃S` | Skip: answer "[No preference]", the same as the chat's Skip button | Pop-up showing |
| `⌃X` | Dismiss: off the pop-up, still in the list and the chat | Pop-up showing |
| `⌃O` | Open the session | Pop-up showing |
| `⌃B` | Back: the previous question of a series, or from its first the card above | Pop-up showing |

### When shortcuts are active

- Those marked "Pop-up showing" are registered only while a pop-up or the menu bar list is on screen.
  - The combinations stay free for other apps otherwise.
- A pop-up always shows its keys.
- The list works the same way.
  - One question is open and the rest are folded in place.
  - `⌃N` and `⌃B` walk them.
  - It keeps the keys out of the way: hold `⌃` to see them on the card they act on.
- While you are working in the list, its selected card is the shortcut target.
  - Closing the list returns the target to the pop-up.
- While the list or a pop-up open into its card is on screen, `⌘,` or `⌘⇧,` opens Settings.
  - It takes that combination from the app in front for as long as it is there.
  - A bubble leaves both to the app in front, because it can stay up for a long time.
- Dismissing does not answer the question or tell the session anything.
- Skip does answer it.
  - On an idle next-step or plain-text question, where nothing is waiting, Skip only takes it off the list.
- The option keys, `⌃N` and `⌃S` pause for a moment when a new question opens, so a double press cannot answer one you have not read.

### Shortcut status in Settings

- Settings shows the combination macOS actually registered, including a:
  - fallback
  - shared registration
  - unavailable shortcut
  - inactive preference
- Open at Login reads back the macOS status.
  - It explains registration errors.
  - It links to System Settings when approval is pending.

## How it fits together

### The hook binary

- `smallknock-hook` is a small binary Claude Code runs for each hook event.
- It passes the payload to the app over `~/Library/Application Support/Smallknock/hook.sock`.
- For the two events that wait, it turns the app's reply into hook output.
- If the app is not running, it exits at once and the session behaves normally.

### Matching answers to questions

- Each held hook has a stable invocation ID across reconnects.
- Question matching also respects session, agent and tool IDs.
- If identical concurrent calls from one agent cannot be correlated:
  - The app keeps their connections separate.
  - Temporary unanswerable placeholders can remain until later events clear them.
  - It does not guess which hook should receive an answer.
- Completion tracking is local to the app process.
  - A response made in chat while SmallKnock is down still needs a live reconnect check.

### Observed behavior

Two things here are observed behavior rather than documented contract, so check them first if a Claude Code update breaks something:

- A `PermissionRequest` hook keeps running while the dialog is open, and its answer closes the dialog.
- The desktop app's session files in `~/Library/Application Support/Claude/claude-code-sessions` supply the session title and link.
  - Without them the card falls back to the transcript title or folder name.

### What counts as your answer

- Only an `AskUserQuestion` answer counts as yours.
- An answer to the other two kinds wakes the session with a hook event.
  - It should not be treated as approval for something like a merge (ADR 0002).
- So that sessions use `AskUserQuestion`, add this to `~/.claude/CLAUDE.md`.
  - Add an exception for any sessions you drive some other way.

```markdown
When you need a decision or a go-ahead from me, ask with AskUserQuestion, not a next-step box or a question at the end of a message. In `mcp__ccd_turn__wrap_up`, leave out `ask` and `actions`.
```

### App icon

- The app icon comes from `brand/app-icon-source.png`.
- To rebuild `Resources/AppIcon.icns`, run `swift bin/make-app-icon.swift` from this folder.

## From a shell

```bash
smallknock list
```

### Answering and keys

- `smallknock answer <id> '{"<question text>":"<answer>"}'` answers one, the same as clicking.
- For an ask with one question, `smallknock answer <id> 2` picks option 2.
  - A label or any other text answers with that.
- `smallknock key <action>` does what a shortcut does. Actions:
  - `silence`
  - `showAll`
  - `skip`
  - `next`
  - `dismiss`
  - `open`
  - `reply`
  - `back`
  - `preview`
  - `layout` (switch between portrait and landscape)
  - `showKeys` (as if `⌃` were held)
  - `expand` (toggle notification/card)
  - `sortOrder` (reverse receipt-time order)
  - `jump1` through `jump9` (select a question)
  - `list` (open or close the menu bar list)
  - `settings`
  - an option number
- `smallknock open` and `smallknock settings` are shorthand for those two keys.

### Config

- `smallknock config list`, `config get <key>` and `config set <key> <value>` read and change the stored settings.
- Keys:
  - `width`: 320 to 960, or `default`
  - `max-height`: 120 to 4000, or `none`
  - `layout`: `portrait` or `landscape`
  - `silenced`: `true`, `false`, or a time such as `15m`, `30m`, `1h` or `8h`, up to 7 days
  - `muted-apps`: bundle identifiers separated by commas
  - `skip-sessions`: environment variable names separated by commas; a session with any of them set never pops up
  - `shortcut-modifier`: `ctrl-opt`, `ctrl-opt-shift` or `ctrl-opt-cmd`
  - `question-keys-use-control`
- A running app applies the change at once.
- With the app closed, the setting is saved and applies the next time it starts.

### Answer rules

- An answer must include exactly every question in that call, with a nonempty reply for each.
- An invalid answer or failed write keeps the question available.
- A successful answer reports `status: "sent"` and `acknowledged: false`.
  - The local hook accepted the bytes.
  - This protocol has no separate Claude Code delivery acknowledgment.
- The list retains the latest outcome and its destination.
- Idle-session replies are explicitly labeled as session wakes rather than tool answers.

## Verification

From this directory:

```bash
swift build
bin/test.sh
swiftformat --lint .
```

- `bin/test.sh` is `swift test`, plus the one flag the tests need when only the Command Line Tools are installed.

- The tests use isolated preferences, simulated hook connections and disposable settings files.
- They cover:
  - identity
  - event ordering
  - completeness
  - send failures
  - list selection
  - hook setup and inspection
  - the command line tool
  - shortcut fallback
  - panel placement
  - login-item state
- They do not replace a live Claude Code check of:
  - first-answer-wins behavior
  - reconnect across an app restart
  - global key conflicts
  - macOS approval
  - VoiceOver
  - multiple physical displays
- Codex questions are not connected by this implementation.

## Making a release DMG

```bash
bin/make-dmg.sh
```

- It builds a universal app.
- It signs it with the Developer ID Application certificate in your keychain.
- It packs it in `dist/SmallKnock-<version>.dmg`, then notarizes and staples it.
- Notarization reads credentials saved once with `xcrun notarytool store-credentials smallknock`.
- `--unsigned` skips signing and notarization to check the packaging only.
- Installing from it is under [From the DMG](#from-the-dmg).
- The hook path comes from the program that is running, so `/Applications` and `~/Applications` both work.

## Licence

- MIT. See [LICENSE](LICENSE).
- Fork it, change it and build your own.
