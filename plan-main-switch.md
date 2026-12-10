# Plan: Odin becomes `main`, C++ becomes `monica_cpp_legacy`

Goal: `simplify_copilot` (the Odin port) becomes the default branch `main`;
the current `master` (C++) lives on as `monica_cpp_legacy` for bug-fix
releases.

Written 2026-12-03, from the state of the repository then (master
f66e0661, simplify_copilot 6e9b1c65). Re-check the facts marked *(check)*
before starting.

## Principle: rename, don't recreate

Rename the branches on GitHub (Settings -> Branches, pencil icon) instead of
pushing new branches and deleting old ones. A rename

- retargets open pull requests (at the time: #36 `hourly-water-stress` -> `master`),
- moves branch protection rules,
- redirects web URLs `.../blob/master/...`, `.../tree/master/...` to the new
  name - so old links keep pointing to the C++ code they meant.

It does **not** change local clones (see step 5) or forks.

## Step 1 - prepare `simplify_copilot` (the future `main`)

- [ ] **Port the test system from master.** master has commits that
      simplify_copilot lacks (82 at the time), among them:
  - `tests/` (`run.py`, `compare.py`, `deviation.py`, `validate.py`,
    `suites.toml`, README), the pixi `validate` environment/tasks
  - `.github/workflows/build.yml` with the `validate` job (publishing to
    zalf-rpm/monica_validation) and the `release-results` job
  - `.github/workflows/compare-versions.yml`

  Adapt them to the Odin build (`nix build` -> `monica-odin`, binary
  `result/bin/monica-run`). Odin writes CRLF line endings - make sure
  `compare.py` treats them as equal to LF (or make Odin write LF).
- [ ] **Branch names in workflows:** `docker-image.yml` and
      `windows_build_install_package.yml` trigger on `branches: [ "master" ]`
      -> `main`. In the ported `build.yml`: `refs/heads/master` (PUBLISH) and
      `gh run list -b master` (baseline) -> `main`; `compare-versions.yml`
      default `b: master` -> `main`.
- [ ] **`compare-versions.yml` must be on `main`**: manually started
      (`workflow_dispatch`) workflows only appear in the Actions tab when
      they exist on the default branch. It should be able to compare a C++
      tag (A) with an Odin commit (B) - i.e. build each side with the
      package that side provides. Test once before the switch.
- [ ] **Tidy up the front page** (`main` is what visitors see):
  - `plan-*.md` -> `docs/plans/` (or similar)
  - remove `.idea/`, `test-ser.py`, outdated `how_to_*.txt`, `create_*.cmd/sh`
    if no longer used
  - `odin/tests/cpp_ref/*.sh` contain Windows-only default paths
    (vcvars, `C:\Users\berg\...`) - make them configurable or document it
  - README: what MONICA-Odin is, how to build/run (nix, pixi), where the
    C++ version lives (`monica_cpp_legacy`), link to the validation page
- [ ] **Validation comparison:** run `compare-versions` with A = last C++
      release, B = simplify_copilot head, and check the differences are
      understood (they will show up as a step in the validation history).

## Step 2 - prepare `master` (the future `monica_cpp_legacy`)

- [ ] `.github/workflows/build.yml`:
  - `PUBLISH`: `github.ref == 'refs/heads/master'` -> `refs/heads/monica_cpp_legacy`
    (or decide that only tags of the legacy branch are published)
  - baseline step: `gh run list ... -b master` -> `-b monica_cpp_legacy`
  - comments mentioning "master build"
- [ ] `.github/workflows/compare-versions.yml`: `default: master` -> `monica_cpp_legacy`
- [ ] `.github/workflows/windows_build_install_package.yml`: `branches: [ "master" ]`
      -> `monica_cpp_legacy`
- [ ] Docs: `README.md` (Testing section, "previous master build"),
      `how-to-build.md` (windows workflow on pushes to `master`),
      `tests/README.md` (baseline = previous master build).
- [ ] README banner at the top: *"Legacy C++ version of MONICA - bug fixes
      only. Current development: branch `main` (MONICA in Odin)."*
- [ ] Nix instructions in the README: `git+https://github.com/zalf-rpm/monica?submodules=1`
      follows the default branch and will give Odin after the switch. For
      C++ write `git+https://github.com/zalf-rpm/monica?ref=monica_cpp_legacy&submodules=1`.
- [ ] **Last C++ release** from master before the switch (e.g. 3.7.5), so
      there is a fixed reference point.

## Step 3 - monica_validation

`history.json` is keyed by commit; after the switch runs from both branches
would mix in one series.

- [ ] Add an `engine` field (`cpp` / `odin`) to the entries (`update.py`,
      from the build that produced the results) and in `index.html` draw
      one line per engine, or at least mark the switch.
- [ ] Decide whether legacy-branch pushes are still published or only its
      tags (see step 2).

## Step 4 - optional: bookkeeping merge

The branches diverged (merge-base af042ce0). Recording that `main`
supersedes master, without taking any of master's content:

```
git switch simplify_copilot
git merge -s ours origin/master -m "main supersedes the C++ master (now monica_cpp_legacy)"
```

Pros: `main` becomes a descendant of the old master (old clones can
fast-forward), `git describe` on `main` finds the 3.7.x tags. Con: an
unusual-looking merge commit. Do it **after** step 1 is merged, right before
the switch.

## Step 5 - the switch (repo admin, GitHub web UI)

- [ ] Search other repositories for references first:
      GitHub code search `org:zalf-rpm "zalf-rpm/monica"` (Dockerfiles,
      scripts, submodules, CI that clone `-b master` or rely on the default
      branch). Fix or note them.
- [ ] Settings -> Branches: rename `master` -> `monica_cpp_legacy`
- [ ] Settings -> Branches: rename `simplify_copilot` -> `main`
- [ ] Settings -> General -> Default branch: `main`
- [ ] Branch protection: check the rules for `main` and `monica_cpp_legacy`
      (moved/created as intended)
- [ ] Check open PRs point to the intended base (PR #36 will follow the
      rename to `monica_cpp_legacy`; retarget to `main` if it should go there)
- [ ] Local clones (each developer; GitHub also shows these):
      ```
      git branch -m master monica_cpp_legacy
      git fetch origin --prune
      git branch -u origin/monica_cpp_legacy monica_cpp_legacy
      git switch -c main --track origin/main   # or: git switch main
      git remote set-head origin -a
      ```
- [ ] Other long-lived branches based on master (`amei`, feature branches):
      decide per branch whether it stays on C++ (base: `monica_cpp_legacy`)
      or is ported.

## Step 6 - first release on `main`

- [ ] Release **4.0.0** from `main` (major version = new implementation).
- [ ] Watch the first CI runs on `main`: build, tests, validation published
      to monica_validation, release assets.
- [ ] Docker: tags don't collide as long as versions don't (3.7.x C++,
      4.x Odin). Note in the README/Docker Hub description which is which.

## Later: releases from `monica_cpp_legacy`

- A tag push runs the `on-tag.yml` **of the tagged commit**, so the legacy
  branch keeps its own release workflow - tag on `monica_cpp_legacy` as before.
- GitHub marks the newest release as "Latest". Create C++ patch releases with
  `gh release create ... --latest=false` (or untick "Set as the latest
  release"), otherwise a 3.7.x would push 4.x out of that spot.
- Bug fixes that concern both: fix on one branch, port to the other (as done
  for AutomaticIrrigation in f66e0661 / 6e9b1c65).
