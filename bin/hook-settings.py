#!/usr/bin/env python3
"""Adds SmallKnock's hooks to ~/.claude/settings.json, or removes them with `remove`.

Only direct invocations of smallknock-hook are touched. Other hooks in the same group are
preserved. The previous changed file is kept as settings.json.smallknock-backup.
"""
import fcntl
import json
import os
import shlex
import stat
import sys
import tempfile
from pathlib import Path

SETTINGS = os.path.expanduser("~/.claude/settings.json")


def installed_hook():
    """The installed copy's hook: ~/Applications (bin/install-app.sh) first, then /Applications (the DMG)."""
    copies = [os.path.expanduser("~/Applications/SmallKnock.app"), "/Applications/SmallKnock.app"]
    app = next((copy for copy in copies if os.path.isdir(copy)), copies[0])
    return os.path.join(app, "Contents/MacOS/smallknock-hook")


HOOK = installed_hook()
EVENTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "hook-events.json")


def entry(matcher=None, why=None, **options):
    hook = {"type": "command", "command": shlex.quote(HOOK), **options}
    return {**({"matcher": matcher} if matcher else {}), "hooks": [hook]}


with open(EVENTS) as events:
    WANTED = {event: entry(**settings) for event, settings in json.load(events).items()}


class SettingsError(Exception):
    """A setup failure that can be explained without a Python traceback."""


def is_ours(hook):
    """Only the hook's own direct executable, never text mentioning it or a shell wrapper."""
    if hook.get("type") != "command" or not isinstance(hook.get("command"), str):
        return False
    quote = None
    escaped = False
    for character in hook["command"]:
        if escaped:
            escaped = False
            continue
        if character == "\n":
            return False
        if quote == "'":
            if character == "'":
                quote = None
        elif character == "\\":
            escaped = True
        elif character == quote:
            quote = None
        elif quote is None and character in ("'", '"'):
            quote = character
        elif (quote == '"' and character in "$`") or (quote is None and character in ";&|<>$`*?[](){}~"):
            return False
    try:
        words = shlex.split(hook["command"], posix=True)
    except ValueError:
        return False
    return (len(words) == 1 and os.path.isabs(words[0])
            and os.path.basename(words[0]) == "smallknock-hook")


def read_settings(path):
    try:
        original = path.read_bytes()
    except FileNotFoundError:
        return None, {}
    try:
        settings = json.loads(original)
    except (ValueError, UnicodeError) as error:
        raise SettingsError("Settings are not valid JSON; repair the file before changing hooks.") from error
    if not isinstance(settings, dict) or not isinstance(settings.get("hooks", {}), dict):
        raise SettingsError("Settings and their hooks entry must be JSON objects; no settings were changed.")
    for groups in settings.get("hooks", {}).values():
        if not isinstance(groups, list):
            raise SettingsError("Each hook event must contain a list of groups; no settings were changed.")
        for group in groups:
            if (not isinstance(group, dict) or not isinstance(group.get("hooks"), list)
                    or not all(isinstance(hook, dict) for hook in group["hooks"])):
                raise SettingsError("A hook group is malformed; no settings were changed.")
    return original, settings


def atomic_write(path, data, mode, before_replace=None):
    """Never expose a partially written settings file, even if writing or replacement fails."""
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".smallknock-", delete=False) as stream:
            temporary = Path(stream.name)
            os.fchmod(stream.fileno(), mode)
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if before_replace:
            before_replace()
        os.replace(temporary, path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def update_settings(path, remove=False):
    path = Path(path)
    # Keep symlink-based settings setups intact by replacing their destination, not the link.
    if path.is_symlink():
        path = path.resolve()
    if remove and not path.exists():
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    # Serialize our own installers. The comparison before replacement also detects edits by
    # noncooperating writers that occurred while we prepared the new file.
    with open(str(path) + ".smallknock-lock", "a") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        original, settings = read_settings(path)
        previous = json.dumps(settings, sort_keys=True)
        hooks = settings.setdefault("hooks", {})
        for event in sorted(set(hooks) | set(WANTED)):
            groups = []
            for group in hooks.get(event, []):
                remaining = [hook for hook in group["hooks"] if not is_ours(hook)]
                if len(remaining) == len(group["hooks"]):
                    groups.append(group)
                elif remaining:
                    groups.append({**group, "hooks": remaining})
            if not remove and event in WANTED:
                groups.append(WANTED[event])
            if groups:
                hooks[event] = groups
            else:
                hooks.pop(event, None)
        if not hooks:
            settings.pop("hooks")
        if json.dumps(settings, sort_keys=True) == previous:
            return False
        updated = (json.dumps(settings, indent=2) + "\n").encode()
        mode = stat.S_IMODE(path.stat().st_mode) if original is not None else 0o600

        def unchanged():
            current = path.read_bytes() if path.exists() else None
            if current != original:
                raise SettingsError("Settings changed during setup. Settings were not overwritten; run setup again.")

        unchanged()
        if original is not None:
            atomic_write(Path(str(path) + ".smallknock-backup"), original, mode)
        atomic_write(path, updated, mode, before_replace=unchanged)
        return True


def main(args=None):
    args = sys.argv[1:] if args is None else args
    if args not in ([], ["remove"]):
        print("usage: hook-settings.py [remove]", file=sys.stderr)
        return 2
    remove = args == ["remove"]
    try:
        changed = update_settings(SETTINGS, remove)
    except (SettingsError, OSError) as error:
        print(f"SmallKnock could not update hooks: {error}", file=sys.stderr)
        return 1
    if changed:
        print("Removed SmallKnock hooks" if remove else "Added SmallKnock hooks", "in", SETTINGS)
    else:
        print("No SmallKnock hooks to remove" if remove else "SmallKnock hooks are already configured", "in", SETTINGS)
    return 0


if __name__ == "__main__":
    sys.exit(main())
