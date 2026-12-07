"""Compare a regular GET with a harmless GET lacking User-Agent.

AWSManagedRulesCommonRuleSet includes NoUserAgent_HEADER. Both requests
should reach /login in count mode; only the regular request should in block.
No authentication, user content or exploit payload is sent.
"""

import argparse
from datetime import datetime, timezone
import http.client
import json
from pathlib import Path
import ssl
import time
from urllib.parse import urlsplit


def probe(url, with_user_agent):
    parsed = urlsplit(url)
    headers = {"Connection": "close"}
    if with_user_agent:
        headers["User-Agent"] = "Mozilla/5.0 (compatible; TESValidation/1.0)"
    connection = http.client.HTTPSConnection(
        parsed.hostname, parsed.port or 443, timeout=10,
        context=ssl.create_default_context(),
    )
    started = time.monotonic()
    result = {
        "at_utc": datetime.now(timezone.utc).isoformat(),
        "scenario": "regular_user_agent" if with_user_agent else "no_user_agent",
        "status": None, "error": None, "tls_validation": True,
    }
    try:
        connection.request("GET", parsed.path or "/", headers=headers)
        response = connection.getresponse()
        body = response.read(1024 * 1024 + 1)
        result.update(status=response.status, bytes=len(body), server=response.getheader("Server"))
        if len(body) > 1024 * 1024:
            result["error"] = "Response exceeded the 1 MiB limit"
    except (OSError, http.client.HTTPException) as error:
        result["error"] = f"{type(error).__name__}: {error}"
    finally:
        connection.close()
    result["seconds"] = round(time.monotonic() - started, 6)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", required=True, choices=["count", "block"])
    parser.add_argument("--url", required=True)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    url = urlsplit(args.url)
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
        parser.error("Use an HTTPS URL without credentials, query or fragment")
    results = [probe(args.url, True), probe(args.url, False)]
    expected = [200, 200 if args.mode == "count" else 403]
    passed = all(not row["error"] and row["status"] == status for row, status in zip(results, expected))
    record = {"mode": args.mode, "url": args.url, "expected_statuses": expected, "passed": passed, "results": results}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("a", encoding="utf-8") as stream:
        stream.write(json.dumps(record) + "\n")
    print(json.dumps(record), flush=True)
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
