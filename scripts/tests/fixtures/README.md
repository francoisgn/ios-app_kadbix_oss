# Fixtures of `scripts/xcresult-failures.py`

Hand-written JSON in the shape `xcrun xcresulttool` (Xcode 16 and later) prints; no real result bundle is stored here.

- `xcresult-tests-*.json`: `xcresulttool get test-results tests --path <bundle>`. Top-level `testNodes`; nodes with
  `name`, `nodeType`, `result`, optional `nodeIdentifier` and `children`; nesting Test Plan › Unit test bundle ›
  Test Suite › Test Case › Failure Message, the message as `File.swift:line: text`. Source: example output of
  Xcode 16.4 in <https://qiita.com/irgaly/items/1221133786bbb76d9ba2>. The `Device` and `Arguments` nodes between a
  test case and its message (two destinations, parameterised test) are an assumption the parser tolerates: it reads
  any node between the test case and the message as context.
- `xcresult-summary-failed.json`: `xcresulttool get test-results summary --path <bundle>`. `testFailures` entries
  with `testName`, `targetName`, `failureText`, `testIdentifier` (schema printed by
  `xcrun xcresulttool help get test-results summary`, quoted in
  <https://developer.apple.com/forums/thread/763050>) and `testIdentifierString` (Qiita example above).
