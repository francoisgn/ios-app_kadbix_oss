#!/usr/bin/env python3
"""Says how many app tests ran on a device, and fails when none did (#365).

Usage: xcresult-count.py JSON_FILE --device NAME [--summary-file PATH]
  JSON_FILE  the output of `xcrun xcresulttool get test-results summary --path <bundle>`.
  --summary-file  Markdown is appended there (default: $GITHUB_STEP_SUMMARY when set).
Exit codes: 0 at least one test ran; 1 none ran; 2 unreadable JSON, a counter missing, or usage error (argparse).
A skipped test did not run. An expected failure (`withKnownIssue`) ran.
"""

import argparse
import json
import os
import sys

RAN = ("passedTests", "failedTests", "expectedFailures")


def counts(data):
    """The counters by name, `skippedTests` included; ValueError when one is missing or not a number."""
    found = {}
    for key in (*RAN, "skippedTests"):
        value = data.get(key) if isinstance(data, dict) else None
        if type(value) is not int:  # not isinstance: a bool is an int
            raise ValueError(f"no number under {key}")
        found[key] = value
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("json_file")
    parser.add_argument("--device", required=True)
    parser.add_argument("--summary-file", default=os.environ.get("GITHUB_STEP_SUMMARY") or None)
    args = parser.parse_args(argv)
    try:
        with open(args.json_file, encoding="utf-8") as f:
            found = counts(json.load(f))
    except (OSError, ValueError, RecursionError) as error:
        print(f"::error title=App tests::{args.device}: cannot tell whether tests ran: {error}")
        return 2
    ran = sum(found[key] for key in RAN)
    if ran == 0:
        print(f"::error title=App tests::{args.device}: no test ran ({found['skippedTests']} skipped)")
        return 1
    line = (f"{args.device}: {ran} tests ran ({found['passedTests']} passed, {found['failedTests']} failed, "
            f"{found['expectedFailures']} expected failures), {found['skippedTests']} skipped")
    print(line)
    if args.summary_file:
        with open(args.summary_file, "a", encoding="utf-8") as out:
            out.write(f"{line}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
