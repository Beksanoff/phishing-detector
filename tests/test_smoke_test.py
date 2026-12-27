"""Exercise the release check without a running stack or real credentials."""

import io
import json
import unittest
from contextlib import redirect_stdout
from email.message import Message
from unittest.mock import patch

from scripts import smoke_test as smoke


class SmokeTest(unittest.TestCase):
    def run_check(self, *, drop=None, history_error=False):
        # A full history from previous runs, including the very same samples.
        names = [path.name for path in smoke.SAMPLES.iterdir()]
        rows = [{"email_sha256": names[i % len(names)], "scanned_at": str(i), "scanned_by": "anna"}
                for i in range(100)]
        self.timeouts = {}
        self.signed_out = False
        scans = 0

        def urlopen(request, timeout):
            nonlocal scans
            path = request.selector.split("?")[0]
            self.timeouts.setdefault(path, set()).add(timeout)
            status, body, headers = 200, {}, Message()
            if path == "/healthz":
                body = {"status": "ok"}
            elif path == "/api/session":
                if request.get_method() == "DELETE":
                    self.signed_out = True
                    headers["Set-Cookie"] = "access="
                    headers["Set-Cookie"] = "refresh="
                elif request.data == b"test":
                    body = {"user": {"login": "anna"}}
                    headers["Set-Cookie"] = "access=a"
                    headers["Set-Cookie"] = "refresh=b"
                else:
                    status = 401
            elif path == "/api/version" and not request.get_header("Cookie"):
                status = 401
            elif path == "/api/scan":
                name = request.data.split(b'filename="')[1].split(b'"')[0].decode()
                legit = name.startswith(("legit_", "plain_legit"))
                scans += 1
                body = {"email_sha256": name, "cached": scans > len(names),
                        "verdict": "likely_legitimate" if legit else "phishing"}
                if drop != "all":
                    login = "bob" if scans == drop else "anna"
                    rows.insert(0, {"email_sha256": name, "scanned_at": str(100 + scans), "scanned_by": login})
            elif path == "/api/history":
                if history_error and not scans:
                    status = 503
                body = {"scans": rows[:100]}
            response = io.BytesIO(json.dumps(body).encode())
            response.status, response.headers = status, headers
            return response

        output = io.StringIO()
        with patch.object(smoke, "failures", 0), patch.object(smoke, "credentials", return_value=b"test"), \
                patch.object(smoke.urllib.request, "urlopen", urlopen), redirect_stdout(output):
            result = smoke.main(["http://example.invalid"])
        self.assertTrue(self.signed_out, output.getvalue())
        return result

    def test_old_rows_cannot_cover_failed_writes(self):
        self.assertEqual(self.run_check(drop="all"), 1)

    def test_another_users_scan_cannot_replace_a_missing_write(self):
        self.assertEqual(self.run_check(drop=1), 1)

    def test_cached_repeat_needs_its_own_row(self):
        self.assertEqual(self.run_check(drop=len(list(smoke.SAMPLES.iterdir())) + 1), 1)

    def test_failed_initial_read_cannot_count_as_empty_history(self):
        self.assertEqual(self.run_check(history_error=True), 1)

    def test_full_history_and_longer_timeout_only_for_scans(self):
        self.assertEqual(self.run_check(), 0)
        self.assertEqual(self.timeouts.pop("/api/scan"), {90})
        for timeouts in self.timeouts.values():
            self.assertEqual(timeouts, {30})
