"""Smoke test of a running API: health, signing in, every sample, the cache, the history and signing out.

    python scripts/smoke_test.py http://127.0.0.1:8000

It signs in as PHISHDET_NAME with PHISHDET_PASSWORD, both from the environment, and never prints them. Type the password
with `read -rs`, so it stays out of the shell history: `read -rs PHISHDET_PASSWORD && export PHISHDET_PASSWORD`. The
person must have chosen an own password already, on the sign-in page.

Use a dedicated login and run one check at a time: only the latest 100 history rows are visible.
Prints one line per check and exits 1 if any check fails.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
import uuid
from collections import Counter
from pathlib import Path

SAMPLES = Path(__file__).resolve().parent.parent / "samples"
JSON = "application/json"
failures = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {name}{'  (' + detail + ')' if detail else ''}")


def request(url: str, cookies: dict[str, str] | None = None, body: bytes | None = None, content_type: str | None = None,
            method: str | None = None, *, timeout: int = 30):  # fmt: skip
    """Sends the cookies and takes the answer's: Python's own cookie jar doesn't send Secure ones over plain http."""
    headers = {"Cookie": cookie_header(cookies)} if cookies else {}
    if content_type:
        headers["Content-Type"] = content_type
    try:
        response = urllib.request.urlopen(urllib.request.Request(url, data=body, headers=headers, method=method), timeout=timeout)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        if cookies is not None:
            take_cookies(cookies, response.headers.get_all("Set-Cookie") or [])
        return response.status, response.read()


def cookie_header(cookies: dict[str, str]) -> str:
    return "; ".join(f"{name}={value}" for name, value in cookies.items())


def take_cookies(cookies: dict[str, str], set_cookies: list[str]) -> None:
    for text in set_cookies:
        name, _, value = text.partition(";")[0].partition("=")
        cookies[name] = value
        if not value:
            del cookies[name]


def multipart(filename: str, data: bytes) -> tuple[bytes, str]:
    boundary = uuid.uuid4().hex
    body = (
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"email\"; filename=\"{filename}\"\r\n"
        "Content-Type: application/octet-stream\r\n\r\n"
    ).encode() + data + f"\r\n--{boundary}--\r\n".encode()
    return body, f"multipart/form-data; boundary={boundary}"


def credentials() -> bytes:
    """The sign-in's body, for this and for load_test.py."""
    name, password = os.environ.get("PHISHDET_NAME"), os.environ.get("PHISHDET_PASSWORD")
    if not name or not password:
        sys.exit("set PHISHDET_NAME and PHISHDET_PASSWORD")
    return json.dumps({"name": name, "password": password}).encode()


def refuse_temporary_password(answer: bytes) -> None:
    if json.loads(answer).get("new_password_required"):
        sys.exit("this password is a temporary one: sign in on the page first and choose your own")


def history(base: str, cookies: dict[str, str], login: str) -> Counter[tuple[str, str]] | None:
    status, body = request(f"{base}/api/history?limit=100", cookies)
    rows = json.loads(body).get("scans") if status == 200 else None
    if not isinstance(rows, list):
        check("read scan history", False, f"HTTP {status}")
        return None
    return Counter((row["email_sha256"], row["scanned_at"]) for row in rows if row["scanned_by"] == login)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("url", help="the API, e.g. http://127.0.0.1:8000")
    args = parser.parse_args(argv)
    base = args.url.rstrip("/")
    who = credentials()

    status, body = request(f"{base}/healthz")
    check("/healthz -> 200, nothing but the status", status == 200 and json.loads(body) == {"status": "ok"})
    status, _ = request(f"{base}/")
    check("/ -> 200, the page with the sign-in form", status == 200, str(status))
    status, _ = request(f"{base}/api/version")
    check("/api/version before the sign-in -> 401", status == 401, str(status))
    unknown = json.dumps({"name": f"smoke-{uuid.uuid4().hex[:8]}@nowhere", "password": "not a password"}).encode()
    status, _ = request(f"{base}/api/session", None, unknown, JSON)  # nobody's name: wrong passwords lock an account
    check("a sign-in with an unknown name -> 401", status == 401, str(status))
    cookies: dict[str, str] = {}
    status, body = request(f"{base}/api/session", cookies, who, JSON)
    if status == 200:
        refuse_temporary_password(body)
    check("the sign-in -> 200 and two cookies", status == 200 and len(cookies) == 2, str(status))
    if failures:
        return 1  # without a sign-in every check below would fail too
    login = json.loads(body)["user"]["login"]
    status, body = request(f"{base}/api/version", cookies)
    check("/api/version -> 200", status == 200, body.decode(errors="replace")[:120])

    before = history(base, cookies, login)
    expected: Counter[str] = Counter()

    def scan(path: Path) -> tuple[int, dict]:
        # CloudFront and the load balancer can wait 60 s for a scan. Give the client some headroom.
        status, body = request(f"{base}/api/scan", cookies, *multipart(path.name, path.read_bytes()), timeout=90)
        result = json.loads(body) if status == 200 else {}
        if status == 200:
            digest = result.get("email_sha256")
            if not digest:
                check(f"scan {path.name} returned email_sha256", False)
            else:
                expected[digest] += 1
        return status, result

    for path in sorted(SAMPLES.iterdir()):
        status, result = scan(path)
        verdict = result.get("verdict", "-")
        expected_legit = path.name.startswith(("legit_", "plain_legit"))
        ok = status == 200 and (verdict == "likely_legitimate") == expected_legit
        check(f"scan {path.name}", ok, f"{status} {verdict} {result.get('score', '-')} history={result.get('history_status', '-')}")

    sample = SAMPLES / "legit_receipt.eml"
    status, result = scan(sample)
    check("second scan of the same email -> cached", status == 200 and result.get("cached") is True)

    # Subtract old rows before counting by hash: even a cache hit must add a row of its own.
    after = history(base, cookies, login)
    if before is not None and after is not None:
        saved = Counter(digest for digest, _ in (after - before).elements())
        missing = expected - saved
        check("/api/history lists this run's scans", not missing, f"{missing.total()} of {expected.total()} missing")

    status, _ = request(f"{base}/api/session", cookies, method="DELETE")
    check("the sign-out -> 200 and no cookie left", status == 200 and not cookies, str(status))

    print(f"{failures} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
