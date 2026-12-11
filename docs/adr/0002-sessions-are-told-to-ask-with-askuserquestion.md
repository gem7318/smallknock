---
touches-paths: Sources/Smallknock/AskStore.swift, README.md
---

# Sessions are told in CLAUDE.md to ask with AskUserQuestion

**Status:** accepted

An answer only counts as the user's when it reaches the session as a real tool answer. A next-step box or a plain-text question leaves the session stopped, with nothing waiting, and the only route in from a hook is a wake that Claude Code labels as a system event and not as user input. A session should not treat that as approval, and one did refuse it. So one line in the user's `~/.claude/CLAUDE.md` tells sessions to ask with `AskUserQuestion` in the first place. The owner chose this knowing some questions will still be missed.

## Considered and rejected

- **Waking a stopped session to re-ask with `AskUserQuestion`.** Built and tested, then removed at the owner's request. It works, but every question costs an extra model turn, and the chat shows a next-step box and a dialog for the same question.
- **Making the wake read like the user.** The label is correct: a hook cannot prove a person wrote what it carries. Wording that talks a session past it weakens a protection.
- **Answering a re-asked question automatically with an answer collected earlier.** It would make a hook's answer look like a real one.
- **A real user message from outside.** Observed on Claude Code 2.1.318 and the desktop app: the hooks docs describe injection as system reminders, channels arrive in a labeled tag and need a development flag, session-to-session messages arrive labeled and can only be sent from a session, and a string search of the desktop app found no link that prefills a message. Worth checking again after updates.

## Consequences

- A question the line does not catch still gets a card. Its answer arrives as a hook event that says so and tells the session to confirm with `AskUserQuestion` before anything that needs approval.
- The line affects every session using that file, whether or not SmallKnock is running. Sessions driven another way, such as by Telegram, need an exception, because a dialog nobody watches stalls them.
- Publishing has to settle how the line gets there. The app must not edit someone's instructions without asking.
