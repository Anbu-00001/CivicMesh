#!/usr/bin/env python3
"""Are the hosted models in data/models.json still served? Weekly in CI, or by hand.

    python3 civicmesh/tools/check_models.py            # the provider's public list, no key needed
    python3 civicmesh/tools/check_models.py --call     # also one tiny real call each, with the key in the environment

NVIDIA retired both of our models within a week in 2026-11 and nobody noticed
for a month: no answer waits for a model, so nothing looked broken. The app now
skips a model that is gone (cmguard/models.py). This check is for the person who
should replace it: it exits 1 when a listed model is gone, and the workflow
opens an issue. Standard library only.

--call matters because the list is not enough: on 2026-12-31 it still named two
Gemma models that answered 404 "not found for account" to our key.
"""

import json
import os
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from cmguard import models  # noqa: E402

MIN_LEFT = 2  # with one left, the next retirement ends the summaries


def tiny_call(model: str, base: str, key: str) -> str:
    """'' when the model answers a harmless prompt, else what went wrong."""
    body = json.dumps({"model": model, "max_tokens": 8, "messages": [{"role": "user", "content": "Say hello."}],
                       "chat_template_kwargs": {"enable_thinking": False}}).encode()
    req = urllib.request.Request(base + "/chat/completions", data=body, headers={"authorization": "Bearer " + key, "content-type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return "" if json.loads(r.read())["choices"] else "no choices"
    except urllib.error.HTTPError as ex:
        return f"HTTP {ex.code}"
    except Exception as ex:
        return type(ex).__name__


def main() -> int:
    rows = [r for job in models.JOBS for r in models.table().get(job, []) if r["model"].startswith("nvidia_nim/")]
    if not rows:
        print("MODELS nothing to check: data/models.json lists no NVIDIA model")
        return 0
    live = models.fetch_live(timeout=30.0)
    if not live:
        print("MODELS unconfirmed: the provider's list can't be read right now. Not a retirement; try again.")
        return 0
    gone, left = [], []
    key = os.environ.get("NVIDIA_NIM_API_KEY", "").strip()
    base = (os.environ.get("NVIDIA_NIM_API_BASE", "").strip() or models.NVIDIA_BASE).rstrip("/")
    for r in rows:
        name = r["model"].split("/", 1)[1]
        why = "" if name in live else "no longer in the provider's list"
        if not why and "--call" in sys.argv and key:
            why = tiny_call(name, base, key)
            time.sleep(1.6)  # the trial API allows about 40 calls a minute
        (gone if why else left).append(name)
        print(f"  {'GONE' if why else 'ok  '} {name}{'  ' + why if why else ''}")
    if "--call" in sys.argv and not key:
        print("  --call needs NVIDIA_NIM_API_KEY in the environment; only the list was checked")
    bad = bool(gone) or len(left) < MIN_LEFT
    print(f"MODELS {'CHANGED' if bad else 'PASS'}: {len(left)} of {len(rows)} still served" + (". Replace the ones gone: docs/MAINTENANCE.md, 'When a model is retired'." if bad else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
