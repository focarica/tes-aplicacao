"""Bounded HTTPS GET load probe; Python standard library only.

Measures the public page response, including DNS/TLS and body transfer.
Does not exercise browser assets, authentication, uploads or database operations.
"""

import argparse
from collections import Counter
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
from datetime import datetime, timezone
import http.client
import json
import math
from pathlib import Path
import ssl
import time
from urllib.parse import urlsplit


def utc_now():
    return datetime.now(timezone.utc).isoformat()


def request_page(url, context):
    parsed = urlsplit(url)
    started = time.monotonic()
    connection = http.client.HTTPSConnection(
        parsed.hostname, parsed.port or 443, timeout=10, context=context
    )
    result = {"started_at_utc": utc_now(), "status": None, "error": None}
    try:
        path = parsed.path or "/"
        if parsed.query:
            path += "?" + parsed.query
        connection.request("GET", path, headers={
            "User-Agent": "tes-infra-load-test/1.0",
            "Connection": "close",
        })
        response = connection.getresponse()
        result["status"] = response.status
        body = response.read(1024 * 1024 + 1)
        result["bytes"] = len(body)
        if len(body) > 1024 * 1024:
            result["error"] = "Response exceeded the 1 MiB test limit"
        elif response.status != 200:
            result["error"] = f"Unexpected HTTP {response.status}"
    except (OSError, http.client.HTTPException) as error:
        result["error"] = f"{type(error).__name__}: {error}"
    finally:
        connection.close()
    result["seconds"] = round(time.monotonic() - started, 6)
    return result


def summarize(samples):
    latencies = sorted(sample["seconds"] for sample in samples)
    def percentile(fraction):
        return latencies[max(0, math.ceil(len(latencies) * fraction) - 1)] if latencies else None
    return {
        "requests": len(samples),
        "errors": sum(sample["error"] is not None for sample in samples),
        "status_counts": dict(Counter(str(sample["status"]) for sample in samples)),
        "latency_seconds": {
            "p50": percentile(0.50), "p95": percentile(0.95),
            "p99": percentile(0.99), "max": max(latencies) if latencies else None,
        },
    }


def run_stage(url, context, rate, duration):
    started = time.monotonic()
    deadline = started + duration
    due = started
    pending = set()
    samples = []
    consecutive_errors = 0
    aborted = False
    skipped = 0
    stage = {"started_at_utc": utc_now(), "target_rps": rate, "duration_seconds": duration}
    with ThreadPoolExecutor(max_workers=10) as pool:
        while time.monotonic() < deadline and not aborted:
            done = {future for future in pending if future.done()}
            for future in done:
                pending.remove(future)
                sample = future.result()
                samples.append(sample)
                consecutive_errors = consecutive_errors + 1 if sample["error"] else 0
                if consecutive_errors >= 5:
                    aborted = True
            if aborted:
                break
            now = time.monotonic()
            if now >= due:
                if len(pending) < 10:
                    pending.add(pool.submit(request_page, url, context))
                else:
                    skipped += 1
                due = time.monotonic() + 1 / rate
            delay = max(0, min(due, deadline) - time.monotonic())
            if pending:
                wait(pending, timeout=delay, return_when=FIRST_COMPLETED)
            elif delay:
                time.sleep(delay)
        samples.extend(future.result() for future in pending)
    stage.update(summarize(samples))
    stage.update({
        "ended_at_utc": utc_now(), "elapsed_seconds": round(time.monotonic() - started, 6),
        "skipped_at_concurrency_limit": skipped,
        "aborted_after_repeated_errors": aborted, "samples": samples,
    })
    return stage


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", required=True)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    url = urlsplit(args.url)
    if url.scheme != "https" or not url.hostname or url.username or url.password or url.fragment:
        parser.error("Use an HTTPS URL without credentials or fragment")
    context = ssl.create_default_context()
    record = {
        "started_at_utc": utc_now(), "url": args.url,
        "generator": "Python stdlib HTTPSConnection, external Windows client",
        "tls_certificate_validation": True, "connection_reuse": False,
        "max_concurrent_requests": 10, "timeout_seconds": 10,
        "percentile_method": "nearest rank; complete response latency, including failed requests",
        "stages": [],
    }
    for rate, duration in [(1, 15), (5, 30), (10, 45)]:
        stage = run_stage(args.url, context, rate, duration)
        record["stages"].append(stage)
        record["ended_at_utc"] = utc_now()
        record["summary"] = summarize([
            sample for item in record["stages"] for sample in item["samples"]
        ])
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
        print(json.dumps({key: value for key, value in stage.items() if key != "samples"}), flush=True)
        if stage["aborted_after_repeated_errors"]:
            break
    return 1 if record["summary"]["errors"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
