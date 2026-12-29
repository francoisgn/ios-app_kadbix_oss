#!/usr/bin/env python3
"""Prints the failing tests of an Xcode result bundle in a CI log and step summary (#235).

Usage: xcresult-failures.py JSON_FILE [--summary-file PATH] [--artifact NAME]
  JSON_FILE  the output of `xcrun xcresulttool get test-results tests --path <bundle>` (preferred: the failure
             messages carry `File.swift:line:`) or of `... get test-results summary --path <bundle>` (fallback).
  --summary-file  Markdown is appended there (default: $GITHUB_STEP_SUMMARY when set).
  --artifact      the artifact that holds the result bundle, named in the summary (one per device in ci.yml).
Exit codes: 0 failures reported; 3 no failing test found in the JSON (the caller may try the other shape);
2 unreadable or too deeply nested JSON, or usage error (argparse).

JSON shapes (Xcode 16+, no official published format): see scripts/tests/fixtures/README.md for the sources.
Unknown fields and node types are ignored, so a newer Xcode adding nodes degrades to less context, not a crash.
"""

import argparse
import json
import os
import sys
from dataclasses import dataclass

ARTIFACT = "AppTests-xcresult"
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


def _text(node, key):
    """The string under `key`, else "": a list, object or number is never a node type, a name or a message."""
    value = node.get(key)
    return value if isinstance(value, str) else ""


def _messages(case):
    """(context, message) for each Failure Message below a test case node, in document order."""
    found = []
    # Both walks use an explicit stack: the depth of the input must not be the depth of the Python stack.
    # An entry with `before` set closes a failed device or argument once everything below it has been read.
    stack = [(kid, (), None) for kid in reversed(_children(case))]
    while stack:
        node, context, before = stack.pop()
        if before is not None:
            if len(found) == before:
                # A failed device or argument with no message of its own (crash on one destination only)
                found.append((", ".join(context), NO_MESSAGE))
            continue
        kind, name = _text(node, "nodeType"), _text(node, "name")
        if kind == "Failure Message":
            found.append((", ".join(context), name or NO_MESSAGE))
            continue
        if kind in CONTEXT_NODES:
            if name:
                context += (name,)
            if _text(node, "result") == "Failed":
                stack.append((node, context, len(found)))
        stack.extend((kid, context, None) for kid in reversed(_children(node)))
    return found


def _walk(nodes):
    """The failures of the test cases found under `nodes`, in document order."""
    out = []
    stack = [(node, ()) for node in reversed(nodes) if isinstance(node, dict)]
    while stack:
        node, path = stack.pop()
        kind, name = _text(node, "nodeType"), _text(node, "name")
        if kind == "Test Case":
            if _text(node, "result") == "Failed":
                test = "/".join(path + (name or "?",))
                out.extend(Failure(test, ctx, msg) for ctx, msg in _messages(node) or [("", NO_MESSAGE)])
            continue
        if kind in PATH_NODES and name:
            path += (name,)
        stack.extend((kid, path) for kid in reversed(_children(node)))
    return out


def failures(data):
    """Failures from either JSON shape; [] when there is none or the shape is unknown."""
    if not isinstance(data, dict):
        return []
    if isinstance(data.get("testNodes"), list):
        return _walk(data["testNodes"])
    out = []
    if isinstance(data.get("testFailures"), list):
        for f in data["testFailures"]:
            if not isinstance(f, dict):
                continue
            test = _text(f, "testIdentifierString") or _text(f, "testName") or "?"
            target = _text(f, "targetName")
            message = _text(f, "failureText") or NO_MESSAGE
            out.append(Failure(f"{target}/{test}" if target else test, "", message))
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


def _clean(text):
    """One line-ending convention (a bare \r is a line break for the runner and for CommonMark) and only encodable
    text (JSON can carry a lone surrogate, which print refuses)."""
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    return text.encode("utf-8", "replace").decode("utf-8")


def report(found, summary_file, artifact=ARTIFACT):
    found = [Failure(_clean(f.test), _clean(f.context), _clean(f.message)) for f in found]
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
                      f"The result bundle, if its upload succeeds, is in this run's artifacts as `{artifact}`.\n")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("json_file")
    parser.add_argument("--summary-file", default=os.environ.get("GITHUB_STEP_SUMMARY") or None)
    parser.add_argument("--artifact", default=ARTIFACT)
    args = parser.parse_args(argv)
    # A runner locale that cannot encode a test name must not turn the report into a traceback
    if hasattr(sys.stdout, "reconfigure"):  # absent on a redirected in-memory stream
        sys.stdout.reconfigure(errors="replace")
    try:
        with open(args.json_file, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError, RecursionError) as error:
        print(f"xcresult-failures: cannot read {args.json_file}: {error}")
        return 2
    found = failures(data)
    if not found:
        print(f"xcresult-failures: no failing test in {args.json_file}")
        return 3
    report(found, args.summary_file, args.artifact)
    return 0


if __name__ == "__main__":
    sys.exit(main())
