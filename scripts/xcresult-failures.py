#!/usr/bin/env python3
"""Prints the failing tests of an Xcode result bundle in a CI log and step summary (#235).

Usage: xcresult-failures.py JSON_FILE [--summary-file PATH]
  JSON_FILE  the output of `xcrun xcresulttool get test-results tests --path <bundle>` (preferred: the failure
             messages carry `File.swift:line:`) or of `... get test-results summary --path <bundle>` (fallback).
  --summary-file  Markdown is appended there (default: $GITHUB_STEP_SUMMARY when set).
Exit codes: 0 failures reported; 3 no failing test found in the JSON (the caller may try the other shape);
2 unreadable JSON or usage error (argparse).

JSON shapes (Xcode 16+, no official published format): see scripts/tests/fixtures/README.md for the sources.
Unknown fields and node types are ignored, so a newer Xcode adding nodes degrades to less context, not a crash.
"""

import argparse
import json
import os
import sys
from dataclasses import dataclass

MAX_ANNOTATIONS = 10  # GitHub shows at most 10 error annotations per step; the log lists every failure
NO_MESSAGE = "(no failure message recorded: crash, timeout or a failure outside an expectation)"
CONTEXT_NODES = {"Device", "Arguments", "Test Plan Configuration", "Repetition", "Test Case Run"}
PATH_NODES = {"Unit test bundle", "UI test bundle", "Test Suite"}


@dataclass(frozen=True)
class Failure:
    test: str
    context: str
    message: str


def _children(node):
    kids = node.get("children") if isinstance(node, dict) else None
    return [k for k in kids if isinstance(k, dict)] if isinstance(kids, list) else []


def _messages(node, context):
    """(context, message) for each Failure Message below a test case node."""
    found = []
    for child in _children(node):
        kind, name = child.get("nodeType"), str(child.get("name", ""))
        if kind == "Failure Message":
            found.append((", ".join(context), name))
        elif kind in CONTEXT_NODES:
            below = _messages(child, context + [name])
            if not below and child.get("result") == "Failed":
                # A failed device or argument with no message of its own (crash on one destination only)
                below = [(", ".join(context + [name]), NO_MESSAGE)]
            found.extend(below)
        else:
            found.extend(_messages(child, context))
    return found


def _walk(node, path, out):
    kind, name = node.get("nodeType"), str(node.get("name", ""))
    if kind == "Test Case":
        if node.get("result") == "Failed":
            test = "/".join(path + [name])
            msgs = _messages(node, [])
            out.extend(Failure(test, ctx, msg) for ctx, msg in msgs or [("", NO_MESSAGE)])
        return
    for child in _children(node):
        _walk(child, path + [name] if kind in PATH_NODES else path, out)


def failures(data):
    """Failures from either JSON shape; [] when there is none or the shape is unknown."""
    if not isinstance(data, dict):
        return []
    out = []
    if isinstance(data.get("testNodes"), list):
        for node in data["testNodes"]:
            if isinstance(node, dict):
                _walk(node, [], out)
    elif isinstance(data.get("testFailures"), list):
        for f in data["testFailures"]:
            if not isinstance(f, dict):
                continue
            test = str(f.get("testIdentifierString") or f.get("testName", "?"))
            target = f.get("targetName")
            out.append(Failure(f"{target}/{test}" if target else test, "", str(f.get("failureText", ""))))
    return out


def _escape_data(text):
    # GitHub workflow commands: https://github.com/actions/toolkit/blob/main/packages/core/src/command.ts
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def _escape_property(text):
    return _escape_data(text).replace(":", "%3A").replace(",", "%2C")


def _label(f):
    return f"{f.test} [{f.context}]" if f.context else f.test


def _neutral(line):
    """Breaks the legacy `##[command]` syntax, which the runner parses anywhere in a line (actions/runner,
    src/Runner.Common/ActionCommand.cs, TryParse: IndexOf("##["))."""
    return line.replace("##[", "# #[")


def report(found, summary_file):
    # One line-ending convention: a bare \r is a line break for the runner and for CommonMark
    found = [Failure(f.test, f.context, f.message.replace("\r\n", "\n").replace("\r", "\n")) for f in found]
    for i, f in enumerate(found):
        # Continuation lines get a marker: a message line starting with `::` must not become a workflow command
        print(_neutral(f"FAILED {_label(f)}: {f.message}".replace("\n", "\n    | ")))
        if i < MAX_ANNOTATIONS:
            print(_neutral(f"::error title={_escape_property(_label(f))}::{_escape_data(f.message)}"))
    if summary_file:
        text = "\n".join(f"{_label(f)}\n  {f.message.replace(chr(10), chr(10) + '  ')}" for f in found)
        # A line of tildes at least as long as the fence would close it early: the fence outgrows every such line
        tildes = [len(s) for s in (line.strip() for line in text.split("\n")) if s and set(s) == {"~"}]
        fence = "~" * max([4] + [n + 1 for n in tildes])
        plural = "s" if len(found) != 1 else ""
        with open(summary_file, "a", encoding="utf-8") as out:
            out.write(f"### App tests: {len(found)} failure{plural}\n\n{fence}text\n{text}\n{fence}\n\n"
                      "The result bundle is attached to this run as the `AppTests-xcresult` artifact.\n")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("json_file")
    parser.add_argument("--summary-file", default=os.environ.get("GITHUB_STEP_SUMMARY") or None)
    args = parser.parse_args(argv)
    try:
        with open(args.json_file, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as error:
        print(f"xcresult-failures: cannot read {args.json_file}: {error}")
        return 2
    found = failures(data)
    if not found:
        print(f"xcresult-failures: no failing test in {args.json_file}")
        return 3
    report(found, args.summary_file)
    return 0


if __name__ == "__main__":
    sys.exit(main())
