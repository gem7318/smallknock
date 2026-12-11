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
- **Verifying.** SwiftPM only: `swift build` and `swift test` here (no Python), and `swiftformat --lint .` before committing. `bin/install-app.sh` replaces the copy of the app you are running.
