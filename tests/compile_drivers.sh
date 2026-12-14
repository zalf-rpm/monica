#!/usr/bin/env bash
# `odin check` every test driver directory (a directory of .odin files under
# tests/; there is none at the moment) and the command packages
# monica-run and monica-module, so a changed signature can't silently break
# one. Reports failures only.
#
#   pixi run bash tests/compile_drivers.sh        (from the repository root)
cd "$(dirname "${BASH_SOURCE[0]}")/.."
fail=0
for d in tests/*/; do
  d=${d%/}
  ls "$d"/*.odin >/dev/null 2>&1 || continue
  out=$(python tools/odinw.py exec -- check "$d" 2>&1) || { echo "FAIL $d"; echo "$out" | grep -v "^==>" | head -5; fail=1; }
done
for c in src/cmd/monica-run src/cmd/monica-module; do
  out=$(python tools/odinw.py exec -- check "$c" 2>&1) || { echo "FAIL $c"; echo "$out" | grep -v "^==>" | head -5; fail=1; }
done
[ $fail = 0 ] && echo "all drivers compile"
exit $fail
