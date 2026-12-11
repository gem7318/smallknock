# Architecture Decision Records

Each ADR records a decision that is deliberately the way it is. Read the relevant one before "fixing" anything it touches.

## Index

- **[0001](0001-permission-request-hook-waits-beside-the-dialog.md)**: Questions are held by a `PermissionRequest` hook, never `PreToolUse`, so they stay in the chat while the app can also answer them. touches: HookSettings.swift, smallknock-hook, AskStore clearing rules
- **[0002](0002-sessions-are-told-to-ask-with-askuserquestion.md)**: One line in `~/.claude/CLAUDE.md` tells sessions to ask with `AskUserQuestion`, because only a real tool answer counts as the user's. touches: AskStore stop handling, README setup
