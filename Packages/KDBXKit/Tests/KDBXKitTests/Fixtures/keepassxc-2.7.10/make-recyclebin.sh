#!/usr/bin/env bash
# Makes kdbx-recyclebin.kdbx with KeePassXC 2.7.10 (black box): groups Zeta, Alpha; an entry deleted (KeePassXC creates
# its recycle bin); then group Omega and entry Kept after it, so the bin is not last in document order.
# Usage: make-recyclebin.sh OUTDIR   (an empty folder outside the repo; copy the two files here once checked).
# Needs: KeePassXC 2.7.10 (KEEPASSXC_CLI, default the macOS app's) and `timeout` (GNU coreutils, e.g. Homebrew).
set -euo pipefail
OUT=${1:?usage: make-recyclebin.sh OUTDIR}
mkdir -p "$OUT" && cd "$OUT"
CLI=${KEEPASSXC_CLI:-/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli}
command -v timeout >/dev/null || { echo "ko: timeout not found (GNU coreutils)" >&2; exit 1; }
export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
rm -f kdbx-recyclebin.kdbx kdbx-recyclebin.keyx recyclebin.xml
K=(--no-password -k kdbx-recyclebin.keyx)
run() { timeout 60 "$CLI" "$1" -q "${K[@]}" kdbx-recyclebin.kdbx "${@:2}" </dev/null; }
timeout 60 "$CLI" db-create -q --set-key-file kdbx-recyclebin.keyx -t 100 kdbx-recyclebin.kdbx </dev/null
run mkdir Zeta
run mkdir Alpha
run add "Alpha/Old login"
run rm "Alpha/Old login"
run mkdir Omega
run add Kept
timeout 60 "$CLI" ls -R "${K[@]}" kdbx-recyclebin.kdbx </dev/null
timeout 60 "$CLI" export -q "${K[@]}" -f xml kdbx-recyclebin.kdbx </dev/null > recyclebin.xml
