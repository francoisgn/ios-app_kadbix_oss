#!/usr/bin/env python3
"""Project wrapper around the harness merge gate (owner decision 2026-12-11, docs/DECISIONS.md `merge.gate_latest_run`).

The vendored `.harness/scripts/merge-gate.py` (Belayline 0.5.0) counts every check run on the head sha. Kadbix's CI
fails the macOS jobs on purpose while a PR is a draft (docs/CI.md), and that failed run stays on the sha after "Ready",
so the gate refuses every PR that was a draft even when the real run is green. Until the harness judges the latest run
per check name (francoisgn/belayline-agentic-harness#249), this wrapper:

1. runs the vendored gate and passes its output through;
2. if the gate's only missing line is "CI green", re-reads the check runs of the head and keeps, for each check name,
   the latest run (by `started_at`); commit statuses are read as the gate reads them;
3. says "may merge" (exit 0) only when every latest run is completed with success, skipped or neutral and no status is
   failing or pending; any other missing line, or an unchecked one, keeps the gate's answer.

Usage: merge-gate-latest.py <pr> [--repo owner/name]. Token: GH_TOKEN or GITHUB_TOKEN. Exit codes as the gate's
(0 may merge, 1 not ready, 2 could not check). Standard library only; API: GET /repos/{o}/{r}/commits/{sha}/check-runs
and /commits/{sha}/status (REST 2022-11-28).
"""
import json
import os
import subprocess
import sys
import urllib.request

GATE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".harness", "scripts", "merge-gate.py")
CI_OK = {"success", "skipped", "neutral"}
API = "https://api.github.com"


def api(path, token):
    request = urllib.request.Request(API + path, headers={
        "Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "merge-gate-latest"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def latest_runs(repo, sha, token):
    runs, page = [], 1
    while True:
        batch = api(f"/repos/{repo}/commits/{sha}/check-runs?per_page=100&page={page}", token).get("check_runs", [])
        runs += batch
        if len(batch) < 100:
            break
        page += 1
    latest = {}
    for run in runs:
        name = run.get("name", "?")
        if name not in latest or (run.get("started_at") or "") > (latest[name].get("started_at") or ""):
            latest[name] = run
    return latest


def main():
    args = sys.argv[1:]
    gate = subprocess.run([sys.executable, GATE, *args], capture_output=True, text=True)
    print(gate.stdout, end="")
    print(gate.stderr, end="", file=sys.stderr)
    if gate.returncode != 1:
        return gate.returncode
    lines = gate.stdout.splitlines()
    missing = [line for line in lines if line.startswith("missing") or line.startswith("unchecked")]
    head = next((line.rsplit("head ", 1)[1].strip() for line in lines if line.startswith("Merge gate of")), "")
    if len(missing) != 1 or not missing[0].startswith("missing   CI green") or len(head) != 40:
        return 1
    repo = args[args.index("--repo") + 1] if "--repo" in args else os.environ.get("GITHUB_REPOSITORY", "")
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if not repo or not token:
        print("⚠ latest-run check: no repository or token; keeping the gate's answer")
        return 2
    try:
        latest = latest_runs(repo, head, token)
        statuses = api(f"/repos/{repo}/commits/{head}/status", token).get("statuses") or []
    except (OSError, ValueError) as error:
        print(f"⚠ latest-run check could not read CI: {error}; keeping the gate's answer")
        return 2
    bad = [f"{name} ({run.get('status')}/{run.get('conclusion')})" for name, run in sorted(latest.items())
           if run.get("status") != "completed" or run.get("conclusion") not in CI_OK]
    bad += [f"{s.get('context', '?')} ({s.get('state')})" for s in statuses if s.get("state") in ("failure", "error", "pending")]
    if bad or not latest:
        print(f"latest-run check: still not green: {', '.join(bad) or 'no check ran'}")
        return 1
    print(f"latest-run check: every check's latest run on {head[:7]} is green ({len(latest)} names); the gate's red came"
          " only from superseded runs (docs/DECISIONS.md merge.gate_latest_run, belayline#249)")
    print(f"✔ may merge (project override) — expected head {head}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
