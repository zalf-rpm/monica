#!/usr/bin/env bash
# Tags a new MONICA release; the pushed tag starts .github/workflows/release.yml
# (the packages for Linux and Windows in a draft release, the Docker image
# zalfrpm/monica-cluster:<tag>) and odin.yml (the test results and the
# validation as a release asset). Check the draft on GitHub, then publish it.
#
# Works in Git Bash on Windows and on Linux. Run it on `main`, at the commit
# to release.
#
#   ./tag_and_release.sh MAJOR MINOR PATCH [EXTRA]
#
# MAJOR, MINOR, PATCH: true/false - which number to increase (at most one;
# none: tag the current version again, e.g. with another EXTRA). EXTRA: a
# label appended to the version (e.g. "beta1"): 4.1.0.beta1.
#
# when to increment which version number?
# major: when you make incompatible API changes
# minor: when you add functionality in a backwards-compatible manner
# patch: when you make backwards-compatible bug fixes
#
# The current version is the newest version tag (x.y.z, any label after it)
# in the history of HEAD - MONICA 4 has no version file: the tag is the
# version (release.yml builds with MONICA_VERSION=<tag>, which
# `monica-run --version` prints). The old master's 3.x tags are in main's
# history too, so `./tag_and_release.sh true false false` after 3.7.5 gives
# 4.0.0.
set -euo pipefail

MAJOR=${1:-false}
MINOR=${2:-false}
PATCH=${3:-false}
EXTRA=${4:-}

n=0
for b in "$MAJOR" "$MINOR" "$PATCH"; do
    case "$b" in
        true) n=$((n + 1)) ;;
        false) ;;
        *) echo "ERROR: MAJOR, MINOR and PATCH are true or false, not '$b'"; exit 1 ;;
    esac
done
if [ "$n" -gt 1 ]; then
    echo "ERROR: increase only one of major, minor and patch"
    exit 1
fi

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    echo "ERROR: uncommitted changes; commit or stash them first"
    exit 1
fi

# the newest version tag in HEAD's history
CURRENT=$(git tag --merged HEAD --sort=-v:refname | grep -E '^[0-9]+\.[0-9]+\.[0-9]+' | head -n 1 || true)
if [ -z "$CURRENT" ]; then
    echo "ERROR: no version tag (x.y.z...) in the history of HEAD"
    exit 1
fi
IFS=. read -r MAJOR_VERSION MINOR_VERSION PATCH_VERSION _ <<< "$CURRENT"
echo "current: $CURRENT"

if [ "$MAJOR" = true ]; then
    MAJOR_VERSION=$((MAJOR_VERSION + 1)); MINOR_VERSION=0; PATCH_VERSION=0
elif [ "$MINOR" = true ]; then
    MINOR_VERSION=$((MINOR_VERSION + 1)); PATCH_VERSION=0
elif [ "$PATCH" = true ]; then
    PATCH_VERSION=$((PATCH_VERSION + 1))
fi

NEW_VERSION="${MAJOR_VERSION}.${MINOR_VERSION}.${PATCH_VERSION}"
if [ -n "$EXTRA" ]; then
    NEW_VERSION="${NEW_VERSION}.${EXTRA}"
fi

if git rev-parse -q --verify "refs/tags/${NEW_VERSION}" >/dev/null; then
    echo "ERROR: the tag ${NEW_VERSION} exists already"
    exit 1
fi

echo "TAG: ${NEW_VERSION} on $(git log -1 --format='%h %s')"
git tag -a "${NEW_VERSION}" -m "version ${NEW_VERSION}"
git push origin "${NEW_VERSION}"
