#!/usr/bin/env bash
# monica-run through the format 2 converter, for the test suite:
#
#   python tests/run.py --monica .../odin/tests/format2_suite.sh --out DIR ...
#   (from the monica repository; then tests/compare.py against a normal run)
#
# The sim.json (the last argument) is converted to a format 2 document next to
# it (its relative paths stay right), that is run with the other arguments,
# and removed again. The same output as from the sim.json: the converter and
# the format 2 reader are each other's reverse.
set -u
R="${MONICA_RUN:-$(cd "$(dirname "$0")/.." && pwd)/build/monica-run}"
case "${1:-}" in -v|--version|-h|--help|"") exec "$R" "$@" ;; esac
sim="${!#}"
conv="$(dirname "$sim")/.format2-$$-$(basename "$sim" .json).jsonc"
trap 'rm -f "$conv"' EXIT
"$R" --convert "$conv" "$sim" || exit 1
"$R" "${@:1:$#-1}" "$conv"
