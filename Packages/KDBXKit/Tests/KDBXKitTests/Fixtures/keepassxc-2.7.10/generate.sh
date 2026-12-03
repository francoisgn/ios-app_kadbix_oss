#!/usr/bin/env bash
# Regenerates the KeePassXC 2.7.10 fixtures of this folder and Fixtures/vectors/keepassxc-2.7.10.json (MANIFEST.md).
# Every committed .kdbx is written by KeePassXC (black box, ADR 0002 §1): seed.py makes a seed with the wanted cipher
# and KDF from a ../pykeepass fixture (keepassxc-cli cannot choose them), then `keepassxc-cli db-edit -p` with the same
# throwaway password makes KeePassXC read and re-write the whole file. Expected values come from keepassxc-cli
# (db-info, export, attachment-export) and from manifest.py's walk of the bytes, never from KDBXKit.
#
# Needs: KEEPASSXC_CLI (default: the macOS app's), PYTHON = a Python with pykeepass 4.2.0 (isolated venv).
# Usage: PYTHON=/path/venv/bin/python ./generate.sh WORKDIR    (WORKDIR: an empty scratch folder outside the repo)
set -euo pipefail

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then G=$'\033[32m'; R=$'\033[31m'; Y=$'\033[33m'; N=$'\033[0m'; else G=''; R=''; Y=''; N=''; fi
ok() { printf '%sok%s %s\n' "$G" "$N" "$*"; }
warn() { printf '%swarn%s %s\n' "$Y" "$N" "$*"; }
ko() { printf '%sko%s %s\n' "$R" "$N" "$*" >&2; exit 1; }

HERE=$(cd "$(dirname "$0")" && pwd)
SOURCES="$HERE/../pykeepass"
VECTORS="$HERE/../vectors/keepassxc-2.7.10.json"
CLI=${KEEPASSXC_CLI:-/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli}
PYTHON=${PYTHON:?set PYTHON to a Python with pykeepass 4.2.0}
WORK=${1:?usage: generate.sh WORKDIR}
PASSWORD=kadbix-fixture-1 # throwaway, ../pykeepass/MANIFEST.md
ATTACHMENT_BYTES=$((5 * 512 * 1024)) # 2.5 MiB, incompressible: three 1 MiB HMAC blocks or more

[ -x "$CLI" ] || ko "keepassxc-cli not found: $CLI"
"$CLI" --version | grep -qx '2.7.10' || ko "expected keepassxc-cli 2.7.10, got $("$CLI" --version)"
mkdir -p "$WORK"

# True only when both files exist and differ (cmp: 1 = differ, 2 = error such as a missing file).
changed() {
  local status=0
  cmp -s "$1" "$2" || status=$?
  [ "$status" -eq 1 ]
}

# Asks KeePassXC to re-write FILE with the same password (and key file, if given as $2); fails unless the bytes
# changed. keepassxc-cli prompts on stderr even with -q: stderr goes to FILE.log, shown on failure.
resave() {
  local file=$1 keyfile=${2:-} args=()
  [ -n "$keyfile" ] && args=(-k "$keyfile")
  cp "$file" "$file.seed"
  printf '%s\n%s\n%s\n' "$PASSWORD" "$PASSWORD" "$PASSWORD" \
    | "$CLI" db-edit -q ${args[@]+"${args[@]}"} -p "$file" >/dev/null 2>"$file.log" \
    || { cat "$file.log" >&2; ko "keepassxc-cli db-edit failed on $file"; }
  changed "$file" "$file.seed" || ko "KeePassXC did not re-write $file"
}

# Records what keepassxc-cli reports for NAME (db-info, export -f xml) in WORK/NAME.dbinfo and WORK/NAME.xml.
record() {
  local name=$1 keyfile=${2:-} args=()
  [ -n "$keyfile" ] && args=(-k "$keyfile")
  printf '%s\n' "$PASSWORD" | "$CLI" db-info -q ${args[@]+"${args[@]}"} "$WORK/$name.kdbx" > "$WORK/$name.dbinfo"
  printf '%s\n' "$PASSWORD" | "$CLI" export -q -f xml ${args[@]+"${args[@]}"} "$WORK/$name.kdbx" > "$WORK/$name.xml"
}

files=()
for variant in 4.0 4.1; do
  for kdf in argon2d argon2id aeskdf; do
    for cipher in aes256 chacha20 twofish; do
      short=${cipher/aes256/aes}
      name="kdbx${variant/./}-$kdf-$short"
      if [ "$kdf" = aeskdf ]; then source="$SOURCES/kdbx40-aeskdf-aes-nocompress.kdbx"; seedkdf=keep
      else source="$SOURCES/kdbx40-argon2d-aes.kdbx"; seedkdf=$kdf; fi
      "$PYTHON" -I "$HERE/seed.py" "$source" "$WORK/$name.kdbx" "$cipher" "$seedkdf" "$variant"
      resave "$WORK/$name.kdbx"
      record "$name"
      files+=("$name")
      ok "$name"
    done
  done
done

# XML key file v2: KeePassXC creates it when --set-key-file names a missing file.
name=kdbx40-argon2id-chacha20-keyfile
"$PYTHON" -I "$HERE/seed.py" "$SOURCES/kdbx40-argon2d-aes.kdbx" "$WORK/$name.kdbx" chacha20 argon2id 4.0
rm -f "$WORK/$name.keyx"
cp "$WORK/$name.kdbx" "$WORK/$name.kdbx.seed"
printf '%s\n%s\n%s\n' "$PASSWORD" "$PASSWORD" "$PASSWORD" \
  | "$CLI" db-edit -q --set-key-file "$WORK/$name.keyx" -p "$WORK/$name.kdbx" >/dev/null 2>"$WORK/$name.log" \
  || { cat "$WORK/$name.log" >&2; ko "keepassxc-cli db-edit --set-key-file failed"; }
changed "$WORK/$name.kdbx" "$WORK/$name.kdbx.seed" || ko "KeePassXC did not re-write $name"
[ -s "$WORK/$name.keyx" ] || ko "KeePassXC did not create $name.keyx"
record "$name" "$WORK/$name.keyx"
files+=("$name")
ok "$name (+ $name.keyx)"

# A multi-MiB attachment imported by KeePassXC itself: SHA-256 counter stream, incompressible and reproducible.
name=kdbx40-argon2d-aes-attachment
"$PYTHON" -I "$HERE/seed.py" "$SOURCES/kdbx40-argon2d-aes.kdbx" "$WORK/$name.kdbx" aes256 argon2d 4.0
"$PYTHON" -I -c '
import hashlib, sys
size, out = int(sys.argv[1]), bytearray()
counter = 0
while len(out) < size:
    out += hashlib.sha256(b"kadbix-fixture-attachment" + counter.to_bytes(8, "big")).digest()
    counter += 1
open(sys.argv[2], "wb").write(out[:size])' "$ATTACHMENT_BYTES" "$WORK/large.bin"
printf '%s\n' "$PASSWORD" | "$CLI" attachment-import -q "$WORK/$name.kdbx" "Sample login" large.bin "$WORK/large.bin" >/dev/null
# Not --stdout: keepassxc-cli 2.7.10 writes it as text (invalid UTF-8 becomes U+FFFD), observed on this run.
printf '%s\n' "$PASSWORD" | "$CLI" attachment-export -q "$WORK/$name.kdbx" "Sample login" large.bin "$WORK/large.out" >/dev/null
cmp -s "$WORK/large.bin" "$WORK/large.out" || ko "attachment does not read back through keepassxc-cli"
record "$name"
files+=("$name")
ok "$name"

"$PYTHON" -I "$HERE/manifest.py" "$WORK" "$VECTORS" "${files[@]}"
for name in "${files[@]}"; do cp "$WORK/$name.kdbx" "$HERE/"; done
# KeePassXC creates key files read-only (0400).
rm -f "$HERE/kdbx40-argon2id-chacha20-keyfile.keyx"
install -m 644 "$WORK/kdbx40-argon2id-chacha20-keyfile.keyx" "$HERE/"
ok "${#files[@]} files copied to $HERE, vectors in $VECTORS"
warn "update MANIFEST.md (table of SHA-256) from the vectors file"
