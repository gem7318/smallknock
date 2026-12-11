"""Exercise the real CLI against a disposable local server, never the user's socket.

The Swift socket module is compiled in a short temporary directory with only its directory
constant redirected there. The hook's main.swift is compiled unchanged. No app is launched,
no settings are read, and all fake peers and build artifacts are removed after the suite.
Run on macOS: python3 -m unittest discover -s Tests -p 'test_control_cli.py' -v
"""
import json
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "requires macOS and swiftc")
class ControlCLITests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix="skctl-", dir="/tmp")
        cls.addClassCleanup(cls.temporary.cleanup)
        cls.directory = Path(cls.temporary.name)
        cls.socket_path = cls.directory / "hook.sock"
        cls.binary = cls.directory / "smallknock-hook"
        app = Path(__file__).resolve().parents[1]
        source = (app / "Sources" / "SmallknockSocket" / "SmallknockSocket.swift").read_text()
        original = 'public static let directory = NSHomeDirectory() + "/Library/Application Support/Smallknock"'
        if source.count(original) != 1:
            raise AssertionError("Socket directory declaration changed; update the isolated fixture explicitly")
        redirected = source.replace(original, "public static let directory = " + json.dumps(str(cls.directory)))
        socket_source = cls.directory / "SmallknockSocket.swift"
        socket_source.write_text(redirected)
        module_object = cls.directory / "SmallknockSocket.o"
        cls.compile([
            "swiftc", "-parse-as-library", "-emit-object", "-emit-module", "-module-name", "SmallknockSocket",
            "-emit-module-path", str(cls.directory / "SmallknockSocket.swiftmodule"),
            str(socket_source), "-o", str(module_object),
        ])
        cls.compile([
            "swiftc", "-I", str(cls.directory),
            str(app / "Sources" / "smallknock-hook" / "main.swift"), str(module_object), "-o", str(cls.binary),
        ])

    @staticmethod
    def compile(arguments):
        result = subprocess.run(arguments, capture_output=True, text=True, timeout=60)
        if result.returncode != 0:
            raise AssertionError("Isolated hook build failed:\n" + result.stderr)

    def run_control(self, *arguments):
        return subprocess.run(
            [str(self.binary), "ctl", *arguments], stdin=subprocess.DEVNULL,
            capture_output=True, text=True, timeout=8,
        )

    def exchange(self, arguments, response, close_before_read=False):
        received = []
        errors = []
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as server:
            server.settimeout(8)
            server.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1024)
            server.bind(str(self.socket_path))
            server.listen(1)

            def serve():
                try:
                    connection, _ = server.accept()
                    with connection:
                        connection.settimeout(8)
                        if close_before_read:
                            # A request larger than the socket buffer cannot finish writing when
                            # this peer closes without reading. This exercises writeAll failure.
                            connection.shutdown(socket.SHUT_RDWR)
                            return
                        request = bytearray()
                        while b"\n" not in request:
                            part = connection.recv(4096)
                            if not part:
                                raise AssertionError("CLI disconnected before sending its request")
                            request.extend(part)
                        received.append(json.loads(request.split(b"\n", 1)[0]))
                        if response is not None:
                            connection.sendall(response)
                except Exception as error:
                    errors.append(error)

            thread = threading.Thread(target=serve, daemon=True)
            thread.start()
            try:
                result = self.run_control(*arguments)
            finally:
                thread.join(timeout=9)
                self.socket_path.unlink(missing_ok=True)
            self.assertFalse(thread.is_alive(), "Disposable server did not stop")
            if errors:
                raise errors[0]
            return result, received

    def test_no_listener_does_not_claim_success(self):
        result = self.run_control("list")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("not running", result.stderr)

    def test_valid_list_returns_the_server_payload(self):
        payload = {"ok": True, "asks": [{"id": 17, "session": "fixture", "questions": []}]}
        result, requests = self.exchange(["list"], (json.dumps(payload) + "\n").encode())
        self.assertEqual(requests, [{"ctl": "list"}])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), payload)
        self.assertEqual(result.stderr, "")

    def test_list_without_confirmation_is_failure(self):
        result, requests = self.exchange(["list"], b'{"asks":[]}\n')
        self.assertEqual(requests, [{"ctl": "list"}])
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("did not confirm", result.stderr)

    def test_explicit_rejection_exits_nonzero_and_preserves_error_payload(self):
        payload = {"ok": False, "error": "Question is no longer waiting"}
        result, requests = self.exchange(
            ["answer", "17", '{"Proceed?":"Yes"}'], (json.dumps(payload) + "\n").encode()
        )
        self.assertEqual(requests, [{"ctl": "answer", "id": 17, "answers": {"Proceed?": "Yes"}}])
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout), payload)

    def test_success_requires_a_positive_confirmation(self):
        result, requests = self.exchange(["key", "preview"], b'{"ok":true}\n')
        self.assertEqual(requests, [{"ctl": "key", "arg": "preview"}])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {"ok": True})

    def test_eof_without_confirmation_is_failure(self):
        for response in [None, b'{"ok":true}']:
            with self.subTest(response=response):
                result, requests = self.exchange(["answer", "17", '{"Proceed?":"Yes"}'], response)
                self.assertEqual(len(requests), 1)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, "")
                self.assertIn("did not confirm", result.stderr)

    def test_malformed_or_unrelated_reply_is_failure(self):
        for response in [b'not JSON\n', b'[]\n', b'{}\n', b'{"ok":"yes"}\n', b'{"ok":null}\n', b'{"asks":[]}\n']:
            with self.subTest(response=response):
                result, _ = self.exchange(["key", "preview"], response)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, "")
                self.assertIn("before retrying an answer", result.stderr)

    def test_numeric_ok_is_not_a_boolean_confirmation(self):
        for response in [b'{"ok":1}\n', b'{"ok":0}\n']:
            with self.subTest(response=response):
                result, _ = self.exchange(["key", "preview"], response)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, "")
                self.assertIn("invalid confirmation", result.stderr)

    def test_failed_write_does_not_claim_success(self):
        # Far larger than the peer's receive buffer, still comfortably below macOS ARG_MAX.
        answers = json.dumps({"Proceed?": "x" * (96 * 1024)})
        result, _ = self.exchange(["answer", "17", answers], None, close_before_read=True)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("Could not send", result.stderr)


if __name__ == "__main__":
    unittest.main()
