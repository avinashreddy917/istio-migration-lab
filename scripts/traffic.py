#!/usr/bin/env python3
"""Send steady traffic and report failures, versions seen and response times."""
import argparse
import collections
import json
import sys
import time
import urllib.request

p = argparse.ArgumentParser()
p.add_argument("url")
p.add_argument("--seconds", type=float, default=15)
p.add_argument("--rate", type=float, default=20, help="requests per second")
a = p.parse_args()

versions, errors, times = collections.Counter(), collections.Counter(), []
end = time.monotonic() + a.seconds
try:
    while time.monotonic() < end:
        start = time.monotonic()
        try:
            with urllib.request.urlopen(a.url, timeout=5) as r:
                versions[json.load(r)["version"]] += 1
        except Exception as e:
            errors[str(getattr(e, "code", type(e).__name__))] += 1
        took = time.monotonic() - start
        times.append(took * 1000)
        time.sleep(max(0, 1 / a.rate - took))
except KeyboardInterrupt:
    pass

if not times:
    sys.exit("No requests sent")
times.sort()
failed = sum(errors.values())
print(f"URL:       {a.url}")
print(f"Requests:  {len(times)}")
print(f"Failed:    {failed} ({failed / len(times):.2%}) {dict(errors) or ''}")
print(f"Versions:  {dict(versions)}")
print(f"p50 / p95: {times[len(times) // 2]:.0f} ms / {times[int(len(times) * .95)]:.0f} ms")
sys.exit(1 if failed else 0)
