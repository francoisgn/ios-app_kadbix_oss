#!/usr/bin/env python3
"""Project wrapper around the harness merge gate (owner decision 2026-12-11, docs/DECISIONS.md `merge.gate_latest_run`).

The vendored `.harness/scripts/merge-gate.py` (Belayline 0.5.0) counts every check run on the head sha. Kadbix's CI
fails the macOS jobs on purpose while a PR is a draft (docs/CI.md), and that failed run stays on the sha after "Ready",
so the gate refuses every PR that was a draft even when the real run is green. Until the harness judges the latest run
per check name (francoisgn/belayline-agentic-harness#249), this wrapper:

1. runs the vendored gate and passes its output through;
2. if the gate's only missing line is "CI green", re-reads the check runs of the head and keeps, for each check name,
   the latest run (by `started_at`) that is not `skipped`; a `skipped` run counts only when the name has no other
   run, so a later skipped run (a re-run of a draft event) never hides a real failure; commit statuses are read as
   the gate reads them;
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
MAX_PAGES = 10


def api(path, token):
    request = urllib.request.Request(API + path, headers={
        "Authorization": f"Bearer {token}", "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "merge-gate-latest"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def latest_runs(runs):
    """For each check name, the run that decides it: the latest non-skipped run, else the latest run."""
    decided = {}
    for run in runs:
        name = run.get("name", "?")
        current = decided.get(name)
        if current is None:
            decided[name] = run
            continue
        run_skipped = run.get("conclusion") == "skipped"
        current_skipped = current.get("conclusion") == "skipped"
        if run_skipped and not current_skipped:
            continue
        later = (run.get("started_at") or "") > (current.get("started_at") or "")
        if (current_skipped and not run_skipped) or later:
            decided[name] = run
    return decided


def not_green(decided, statuses):
    """The checks and statuses that keep CI from being green."""
    bad = [f"{name} ({run.get('status')}/{run.get('conclusion')})" for name, run in sorted(decided.items())
           if run.get("status") != "completed" or run.get("conclusion") not in CI_OK]
    bad += [f"{s.get('context', '?')} ({s.get('state')})" for s in statuses
            if s.get("state") in ("failure", "error", "pending")]
    return bad


def fetch_runs(repo, sha, token, api_get):
    runs = []
    for page in range(1, MAX_PAGES + 1):
        answer = api_get(f"/repos/{repo}/commits/{sha}/check-runs?per_page=100&page={page}", token)
        batch = answer.get("check_runs", []) if isinstance(answer, dict) else None
        if batch is None:
            raise ValueError("unexpected check-runs answer")
        runs += batch
        if len(batch) < 100:
            return runs
    raise ValueError(f"more than {MAX_PAGES} pages of check runs")


def decide(gate_stdout, gate_code, token, api_get=api):
    """(exit code, extra lines) of the wrapper for the gate's output."""
    if gate_code != 1:
        return gate_code, []
    lines = gate_stdout.splitlines()
    missing = [line for line in lines if line.startswith("missing") or line.startswith("unchecked")]
    title = next((line for line in lines if line.startswith("Merge gate of ")), "")
    if len(missing) != 1 or not missing[0].startswith("missing   CI green") or " head " not in title:
        return 1, []
    repo = title[len("Merge gate of "):].split("#", 1)[0].strip()
    head = title.rsplit(" head ", 1)[1].strip()
    if not repo or len(head) != 40 or not token:
        return 2, ["⚠ latest-run check: no repository, head or token; keeping the gate's answer"]
    try:
        decided = latest_runs(fetch_runs(repo, head, token, api_get))
        combined = api_get(f"/repos/{repo}/commits/{head}/status", token)
        statuses = (combined.get("statuses") or []) if isinstance(combined, dict) else []
    except (OSError, ValueError) as error:
        return 2, [f"⚠ latest-run check could not read CI: {error}; keeping the gate's answer"]
    bad = not_green(decided, statuses)
    if bad or not decided:
        return 1, [f"latest-run check: still not green: {', '.join(bad) or 'no check ran'}"]
    return 0, [f"latest-run check: every check's deciding run on {head[:7]} is green ({len(decided)} names);"
               " the gate's red came only from superseded runs (docs/DECISIONS.md merge.gate_latest_run,"
               " belayline#249)",
               f"✔ may merge (project override) — expected head {head}"]


def main():
    gate = subprocess.run([sys.executable, GATE, *sys.argv[1:]], capture_output=True, text=True)
    print(gate.stdout, end="")
    print(gate.stderr, end="", file=sys.stderr)
    code, extra = decide(gate.stdout, gate.returncode, os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN"))
    for line in extra:
        print(line)
    return code


if __name__ == "__main__":
    sys.exit(main())
