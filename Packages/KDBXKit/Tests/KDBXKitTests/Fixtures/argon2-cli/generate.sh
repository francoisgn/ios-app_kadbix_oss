#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Regenerates vectors.tsv with the `argon2` command-line tool, used as a black-box oracle (LOT-005).
# Only the tool is run; none of its source is read or copied (AGENTS.md §0, clean room).
# Tool used: Ubuntu package argon2 0~20190702+dfsg-4build1 (`apt-get install -y argon2`).
# Columns: type, version (hex digits), iterations, memory KiB, parallelism, tag length, password (ASCII),
# salt (ASCII), tag (hex). The password is fed on stdin without a trailing newline; the salt is the first argument.
# Each row is the output of: printf '%s' "$password" | argon2 "$salt" -$type -v $version -t $t -k $kib -p $p -l $len -r
set -euo pipefail
cd "$(dirname "$0")"

# type version t kib p len password salt
cases=(
  "d 10 2 64 1 32 password saltsalt"
  "id 10 3 256 2 32 kadbix-fixture-1 0123456789abcdef"
  "d 10 1 512 8 32 correct-horse-battery-staple ABCDEFGHIJKLMNOPQRSTUVWXYZ012345"
  "id 10 2 100 3 32 p@ss_w0rd somesalt"
  "d 13 2 8 1 32 minimum-memory 12345678"
  "d 13 1 1024 4 32 kadbix-fixture-1 ABCDEFGHIJKLMNOPQRSTUVWXYZ012345"
  "id 13 4 100 3 32 p@ss_w0rd somesalt"
  "id 13 2 4096 2 32 32-byte-composite-key-stand-in!! ABCDEFGHIJKLMNOPQRSTUVWXYZ012345"
  "id 13 1 64 1 64 password saltsalt"
  "d 13 2 64 2 100 password saltsalt"
)

{
  printf '# type\tversion\titerations\tmemoryKiB\tparallelism\ttagLength\tpassword\tsalt\ttag\n'
  for c in "${cases[@]}"; do
    read -r type version t kib p len password salt <<<"$c"
    tag=$(printf '%s' "$password" | argon2 "$salt" "-$type" -v "$version" -t "$t" -k "$kib" -p "$p" -l "$len" -r)
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$type" "$version" "$t" "$kib" "$p" "$len" "$password" "$salt" "$tag"
  done
} > vectors.tsv
