#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Regenerates the KeePass 2.62 fixtures of this folder and Fixtures/vectors/keepass-2.62.json (MANIFEST.md).
# Every committed .kdbx (and the .keyx) is written by KeePass 2.62 itself (black box, ADR 0002 §1): generate.cs.txt is
# our own program calling KeePassLib's public API in the official KeePass.exe. Expected values come from KeePass
# re-opening each file (generate.exe inspect) and from manifest.py's walk of the bytes, never from KDBXKit.
#
# Needs: Mono (mono, mcs; Ubuntu: mono-runtime mono-mcs libmono-system-drawing4.0-cil and their dependencies),
# Python 3 with `cryptography` (AES-KDF inner header check), KEEPASS_DIR = the folder of the official
# KeePass-2.62.zip, unpacked, after checking the zip's SHA-256 against https://keepass.info/integrity.html.
# Usage: KEEPASS_DIR=/path/KeePass-2.62 ./generate.sh WORKDIR   (WORKDIR: an empty scratch folder outside the repo)
set -euo pipefail

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then G=$'\033[32m'; R=$'\033[31m'; Y=$'\033[33m'; N=$'\033[0m'; else G=''; R=''; Y=''; N=''; fi
ok() { printf '%sok%s %s\n' "$G" "$N" "$*"; }
warn() { printf '%swarn%s %s\n' "$Y" "$N" "$*"; }
ko() { printf '%sko%s %s\n' "$R" "$N" "$*" >&2; exit 1; }

HERE=$(cd "$(dirname "$0")" && pwd)
VECTORS="$HERE/../vectors/keepass-2.62.json"
KEEPASS_DIR=${KEEPASS_DIR:?set KEEPASS_DIR to the unpacked KeePass-2.62.zip}
WORK=${1:?usage: generate.sh WORKDIR}
PASSWORD=kadbix-fixture-1 # throwaway, ../pykeepass/MANIFEST.md
PYTHON=${PYTHON:-python3}

[ -f "$KEEPASS_DIR/KeePass.exe" ] || ko "KeePass.exe not found in $KEEPASS_DIR"
mkdir -p "$WORK"
cp "$KEEPASS_DIR/KeePass.exe" "$WORK/"
cp "$HERE/generate.cs.txt" "$WORK/generate.cs"
(cd "$WORK" && mcs -nologo -out:generate.exe -r:KeePass.exe -r:System.Drawing.dll generate.cs) || ko "mcs failed"
version=$(mono "$WORK/generate.exe" version)
[ "$version" = "2.62" ] || ko "expected KeePass 2.62, got $version"

mono "$WORK/generate.exe" write "$WORK/files" "$PASSWORD"
names=()
for file in "$WORK"/files/*.kdbx; do
  name=$(basename "$file" .kdbx)
  keyfile=()
  [ -f "$WORK/files/$name.keyx" ] && keyfile=("$WORK/files/$name.keyx")
  mono "$WORK/generate.exe" inspect "$file" "$WORK/files/$name" "$PASSWORD" ${keyfile[@]+"${keyfile[@]}"}
  names+=("$name")
done
ok "${#names[@]} files written and re-opened by KeePass"

# The attachment, for manifest.py to compare with what KeePass exports (same SHA-256 counter stream as the
# KeePassXC set, 3 MiB).
"$PYTHON" -I -c '
import hashlib, sys
size, out, counter = int(sys.argv[1]), bytearray(), 0
while len(out) < size:
    out += hashlib.sha256(b"kadbix-fixture-attachment" + counter.to_bytes(8, "big")).digest()
    counter += 1
open(sys.argv[2], "wb").write(out[:size])' $((3 * 1024 * 1024)) "$WORK/files/large.bin"

# Argon2 tags KeePass computes below the RFC 9106 lane minimum m = 8p (#57, G16), and a valid control: data for the
# lot that reads such files (KeePass: H_0 with the stated m, matrix of 8p blocks). One TSV row per case.
A2_PASSWORD='32-byte-composite-key-stand-in!!' A2_SALT=saltsaltsaltsaltsaltsaltsaltsalt
for c in "d 13 2 16 2" "d 13 2 8 2" "d 13 2 8 4" "d 13 2 15 2"; do
  read -r type version t kib p <<<"$c"
  tag=$(mono "$WORK/generate.exe" argon2 "$type" "$version" "$t" "$kib" "$p" "$A2_PASSWORD" "$A2_SALT")
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$type" "$version" "$t" "$kib" "$p" "$A2_PASSWORD" "$A2_SALT" "$tag"
done > "$WORK/files/argon2.tsv"

"$PYTHON" -I "$HERE/manifest.py" "$WORK/files" "$VECTORS" "$PASSWORD" "${names[@]}"
mono "$WORK/generate.exe" probe "$WORK/probe" "$PASSWORD" | tee "$WORK/probe.txt"
mono "$WORK/generate.exe" defaults | tee "$WORK/defaults.txt"

for name in "${names[@]}"; do cp "$WORK/files/$name.kdbx" "$HERE/"; done
cp "$WORK"/files/*.keyx "$HERE/"
ok "${#names[@]} files copied to $HERE, vectors in $VECTORS"
warn "update MANIFEST.md (table, probe.txt and defaults.txt observations) from the vectors file"
