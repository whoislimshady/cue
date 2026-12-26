"""Tests the Python side against a stand-in helper. Run: python3 -m unittest"""
import json
import os
import socket
import sys
import threading
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from agent import Helper, HelperError


def stand_in(answers, seen):
    def launch(path):
        seen["mode"] = os.stat(os.path.dirname(path)).st_mode & 0o777

        def run():
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as link:
                link.connect(path)
                lines = link.makefile("r")
                for answer in answers:
                    seen.setdefault("requests", []).append(json.loads(lines.readline()))
                    link.sendall((json.dumps(answer) + "\n").encode())

        threading.Thread(target=run, daemon=True).start()

    return launch


class HelperTest(unittest.TestCase):
    def test_request_and_answer(self):
        seen = {}
        with Helper(stand_in([{"ok": True, "trusted": True}], seen)) as helper:
            self.assertEqual(helper.ask("status"), {"trusted": True})
        self.assertEqual(seen["requests"], [{"cmd": "status"}])
        self.assertEqual(seen["mode"], 0o700)

    def test_failure_keeps_its_code(self):
        reply = {"ok": False, "code": "changed", "message": "List again."}
        with Helper(stand_in([reply], {})) as helper:
            with self.assertRaises(HelperError) as caught:
                helper.ask("press", snapshot=1, id=2)
        self.assertEqual(caught.exception.code, "changed")

    def test_helper_stops(self):
        with Helper(stand_in([], {})) as helper:
            with self.assertRaises(HelperError) as caught:
                helper.ask("status")
        self.assertEqual(caught.exception.code, "lost")

    def test_helper_never_starts(self):
        with self.assertRaises(HelperError) as caught:
            Helper(lambda path: None, timeout=0.1)
        self.assertEqual(caught.exception.code, "no_helper")


if __name__ == "__main__":
    unittest.main()
