#!/usr/bin/env python3
"""Domain half of the W50.rc-branding-proposals conflict screen.

Runs `whois` for <name>.com and <name>app.com for every proposed name in names.json and
writes domains.json. It is a first pass, not a clearance: a registered domain may be
parked or for sale, and an unregistered one may still be blocked by a trademark.
The trademark and store half comes from a web search pass (screen.json).

  python3 execution-plans/branding/screen_names.py
"""
import json
import re
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
FREE = re.compile(r"no match|not found|no data found|no entries found|domain not found|status:\s*free", re.I)
CREATED = re.compile(r"creation date:\s*(\d{4}-\d{2}-\d{2})", re.I)


def slug(name):
    return re.sub(r"[^a-z0-9]", "", name.lower())


def lookup(domain):
    try:
        out = subprocess.run(["whois", domain], capture_output=True, text=True, timeout=30).stdout
    except subprocess.TimeoutExpired:
        return {"domain": domain, "status": "unknown"}
    if FREE.search(out):
        return {"domain": domain, "status": "unregistered"}
    m = CREATED.search(out)
    if m:
        return {"domain": domain, "status": "registered", "created": m.group(1)}
    return {"domain": domain, "status": "unknown"}


def main():
    approaches = json.loads((HERE / "names.json").read_text())["approaches"]
    names = sorted({n for a in approaches for n in a["names"].values()})
    # .app is not checked: its registry whois host does not resolve from this Mac.
    domains = [f"{slug(n)}{suffix}.com" for n in names for suffix in ("", "app")]
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(lookup, domains))
    out = {"checked_on": time.strftime("%Y-%m-%d"), "method": "whois <domain>", "domains": results}
    (HERE / "domains.json").write_text(json.dumps(out, indent=1) + "\n")
    print(sum(r["status"] == "unregistered" for r in results), "of", len(results), "unregistered")


if __name__ == "__main__":
    main()
