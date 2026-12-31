#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Regenerates expected.json: Kadbix writes the pairs, KeePass 2.62 merges them, Kadbix reads the results (MANIFEST.md).
# Needs what ../keepass-2.62/generate.sh needs, and the tests built (`swift build --build-tests`).
# Usage: KEEPASS_DIR=/path/KeePass-2.62 ./merge.sh WORKDIR   (WORKDIR: an empty scratch folder outside the repository)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
KEEPASS_DIR=${KEEPASS_DIR:?set KEEPASS_DIR to the unpacked KeePass-2.62.zip}
WORK=${1:?usage: merge.sh WORKDIR}
PACKAGE=$(cd "$HERE/../../../.." && pwd)
mkdir -p "$WORK/pairs"
exchange() { KADBIX_MERGE_DIR="$WORK/pairs" swift test --package-path "$PACKAGE" --skip-build --filter "MergeKeePassTests/$1"; }

exchange writePairs
cp "$KEEPASS_DIR/KeePass.exe" "$WORK/"
cp "$HERE/merge.cs.txt" "$WORK/merge.cs"
(cd "$WORK" && mcs -nologo -out:merge.exe -r:KeePass.exe merge.cs && mono merge.exe pairs "$(cat "$HERE/password.txt")")
exchange readResults
cp "$WORK/pairs/expected.json" "$HERE/expected.json"
echo "expected.json written; run MergeKeePassTests to compare"
