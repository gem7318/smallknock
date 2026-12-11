"""Temporary-file regression tests; never reads or changes the user's Claude configuration."""
import contextlib
import importlib.util
import io
import json
import os
import shlex
import stat
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "hook_settings", Path(__file__).resolve().parents[1] / "bin" / "hook-settings.py"
)
settings = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(settings)


class HookSettingsTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="smallknock-settings-test-")
        self.addCleanup(self.temporary.cleanup)
        self.path = Path(self.temporary.name) / "new-directory" / "settings.json"
        self.other = {"type": "command", "command": "echo unrelated-hook"}
        self.ours = {"type": "command", "command": '"/Applications/SmallKnock.app/Contents/MacOS/smallknock-hook"'}

    def write(self, value):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(json.dumps(value))
        return self.path.read_bytes()

    def read(self):
        return json.loads(self.path.read_text())

    def test_mixed_group_preserves_other_hooks_and_metadata_on_install_and_remove(self):
        original_group = {"matcher": "*", "description": "keep me", "hooks": [self.other, self.ours]}
        for remove in (False, True):
            with self.subTest(remove=remove):
                self.write({"env": {"KEEP": "yes"}, "hooks": {"Stop": [original_group]}})
                settings.update_settings(self.path, remove)
                actual = self.read()
                self.assertEqual(actual["env"], {"KEEP": "yes"})
                self.assertEqual(actual["hooks"]["Stop"][0], {**original_group, "hooks": [self.other]})
                self.assertEqual(len(actual["hooks"]["Stop"]), 1 if remove else 2)

    def test_lookalikes_wrappers_and_noncommand_hooks_are_not_owned(self):
        commands = [
            "echo smallknock-hook", "echo /tmp/smallknock-hook", "/tmp/smallknock-hook-debug",
            "/tmp/smallknock-hook ctl list", "/tmp/smallknock-hook; echo after",
            "$(echo /tmp)/smallknock-hook", '"$TOOLS/smallknock-hook"',
            "/tmp/*/smallknock-hook", '"/tmp/smallknock-hook',
        ]
        hooks = [{"type": "command", "command": command} for command in commands]
        hooks.append({"type": "prompt", "prompt": "Discuss smallknock-hook"})
        value = {"hooks": {"Stop": [{"hooks": hooks}, {"hooks": []}]}}
        self.write(value)
        self.assertFalse(settings.update_settings(self.path, remove=True))
        self.assertEqual(self.read(), value)

    def test_owned_command_quotes_and_literal_special_characters(self):
        for path in ["/tmp/smallknock-hook", "/tmp/a b/smallknock-hook", "/tmp/it's $literal/smallknock-hook"]:
            with self.subTest(path=path):
                self.assertTrue(settings.is_ours({"type": "command", "command": shlex.quote(path)}))
        with patch.object(settings, "HOOK", "/tmp/it's $literal/smallknock-hook"):
            command = settings.entry()["hooks"][0]["command"]
            self.assertEqual(shlex.split(command), [settings.HOOK])

    def test_fresh_directory_install_and_absent_removal(self):
        self.assertFalse(settings.update_settings(self.path, remove=True))
        self.assertFalse(self.path.parent.exists())
        self.assertTrue(settings.update_settings(self.path))
        self.assertEqual(set(self.read()["hooks"]), set(settings.WANTED))
        self.assertEqual(stat.S_IMODE(self.path.stat().st_mode), 0o600)

    def test_repeat_install_keeps_original_backup_and_remove_preserves_unrelated_settings(self):
        original = {"env": {"KEEP": "yes"}, "hooks": {"Stop": [{"hooks": [self.other]}]}}
        original_bytes = self.write(original)
        self.assertTrue(settings.update_settings(self.path))
        installed_bytes = self.path.read_bytes()
        backup = Path(str(self.path) + ".smallknock-backup")
        self.assertEqual(backup.read_bytes(), original_bytes)
        self.assertFalse(settings.update_settings(self.path))
        self.assertEqual(self.path.read_bytes(), installed_bytes)
        self.assertEqual(backup.read_bytes(), original_bytes)
        self.assertTrue(settings.update_settings(self.path, remove=True))
        self.assertEqual(self.read(), original)
        self.assertEqual(backup.read_bytes(), installed_bytes)

    def test_invalid_settings_are_left_untouched(self):
        for data in [b"not JSON", b"[]", b'{"hooks":[]}', b'{"hooks":{"Stop":[{"hooks":null}]}}']:
            with self.subTest(data=data):
                self.path.parent.mkdir(parents=True, exist_ok=True)
                self.path.write_bytes(data)
                with self.assertRaises(settings.SettingsError):
                    settings.update_settings(self.path)
                self.assertEqual(self.path.read_bytes(), data)
                self.assertFalse(Path(str(self.path) + ".smallknock-backup").exists())

    def test_failed_replacement_never_truncates_original_and_cleans_temporary_file(self):
        original = self.write({"env": {"KEEP": "yes"}})
        replace = os.replace

        def fail_final(source, destination):
            if destination == self.path:
                raise OSError("simulated full disk")
            replace(source, destination)

        with patch.object(settings.os, "replace", side_effect=fail_final):
            with self.assertRaises(OSError):
                settings.update_settings(self.path)
        self.assertEqual(self.path.read_bytes(), original)
        self.assertEqual(Path(str(self.path) + ".smallknock-backup").read_bytes(), original)
        self.assertEqual(list(self.path.parent.glob(".smallknock-*")), [])

    def test_concurrent_edit_is_preserved_and_reported(self):
        self.write({"env": {"KEEP": "yes"}})
        external = b'{"env":{"EXTERNAL":"new"}}'
        atomic_write = settings.atomic_write

        def edit_before_write(path, data, mode, before_replace=None):
            if path == self.path:
                self.path.write_bytes(external)
            return atomic_write(path, data, mode, before_replace)

        with patch.object(settings, "atomic_write", side_effect=edit_before_write):
            with self.assertRaisesRegex(settings.SettingsError, "changed during setup"):
                settings.update_settings(self.path)
        self.assertEqual(self.path.read_bytes(), external)

    def test_file_permissions_and_settings_symlink_survive(self):
        self.write({"env": {"KEEP": "yes"}})
        self.path.chmod(0o640)
        link = self.path.parent / "linked-settings.json"
        link.symlink_to(self.path)
        settings.update_settings(link)
        self.assertTrue(link.is_symlink())
        self.assertEqual(stat.S_IMODE(self.path.stat().st_mode), 0o640)
        self.assertIn("PermissionRequest", self.read()["hooks"])

    def test_cli_errors_have_failure_status_without_traceback(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text("not JSON")
        error = io.StringIO()
        with patch.object(settings, "SETTINGS", str(self.path)), contextlib.redirect_stderr(error):
            self.assertEqual(settings.main([]), 1)
            self.assertEqual(settings.main(["--remove"]), 2)
        self.assertIn("not valid JSON", error.getvalue())
        self.assertNotIn("Traceback", error.getvalue())
        self.assertEqual(self.path.read_text(), "not JSON")


if __name__ == "__main__":
    unittest.main()
