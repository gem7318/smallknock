---
touches-paths: Sources/SmallknockShared/HookSettings.swift, Sources/smallknock-hook/main.swift, Sources/Smallknock/AskStore.swift
---

# Questions are held by a PermissionRequest hook so they stay in the chat

**Status:** accepted

A question has to appear in the chat and in SmallKnock at once, with the first answer winning, because hiding it from the chat is unacceptable to the person using it. A `PermissionRequest` hook does this: it keeps running beside the open dialog, and its answer closes the dialog (in desktop mode Claude Code sends `control_cancel_request` to withdraw the card). We rely on this behavior as observed on Claude Code 2.1.318. It is not a documented contract, so it is the first thing to check after an update.

## Considered and rejected

- **`PreToolUse` holding the question.** Documented for answering `AskUserQuestion`, but the dialog does not appear until the hook finishes, so the question vanishes from the chat while the app has it.
- **A notification only, answered in the chat.** Safe, but it drops the point of the app: answering without going to the session.

## Consequences

- An answer given in the chat does not stop the hook, so the app must release it. `PostToolUse` is that signal.
- Dismissing a desktop card fires no event, so a question also leaves the list when its session next does anything. This is why `PreToolUse` runs async on every tool.
- With the app not running, the hook exits at once and the chat works normally.
