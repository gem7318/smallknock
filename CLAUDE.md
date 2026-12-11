# SmallKnock: agent guide

A native Mac menu bar app that shows every open question from Claude Code sessions on this Mac. Each question also stays in its chat, and the first answer wins. Local only: no backend and no account.

## Routing table

| You want... | Read... |
|---|---|
| What it does, install, shortcuts, how it fits together | `README.md` |
| Why something is deliberately this way | `docs/adr/`, starting at `docs/adr/README.md` |

## Rules

- **Do not use Anthropic's marks.** No Claude logo, and no "Claude" in the product's name, per Anthropic's Trademark Guidelines. Mention Claude Code only in plain words that describe what the app works with.
- **Check after a Claude Code update.** The hook behavior in `docs/adr/0001` is observed, not a documented contract.
- **Builds without Xcode.** Everything must build and test with only Apple's Command Line Tools. They lack the SwiftUI macro plugin, so write view state out as `private let xState = State<T>(initialValue: ...)` plus a computed `x`, never `@State`. They lack XCTest, so tests use Swift Testing.
- **Verifying.** SwiftPM only: `swift build` and `bin/test.sh` here (no Python), `swiftformat --lint .` and `bin/check-docs.sh` before committing. CI runs the same on every PR: `.github/workflows/ci.yml` is the only PR wiring, Pre-Flight decides which gates run from what changed, and `CI Result` is the one check to require. `bin/install-app.sh` replaces the copy of the app you are running.
- **Every change is a pull request.** Never commit or push to `main`. Branch, commit with [Conventional Commits](https://www.conventionalcommits.org/) (`type(scope): summary`: `feat`, `fix`, `docs`, `build`, `refactor`, `test`, `chore`; scopes like `popup`, `card`, `list`, `settings`, `cli`, `hooks`, `release`, `readme`), and open a PR whose title follows the same form. PRs are squash-merged, so the PR title becomes the commit on `main`. Never force-push a shared branch.
