# Plan: Odin becomes `main`, C++ becomes `monica_cpp_legacy`

Goal: the Odin port becomes the default branch `main`; the current `master`
(C++) lives on as `monica_cpp_legacy` for bug-fix releases.

First written 2026-12-03 (on master, 42933eb9). Updated 2026-12-14 from the
state then: master 8276cfab, simplify_copilot ba4ca7cf (87 master commits
not in simplify_copilot, merge-base af042ce0; open PR #36 "Hourly
photosynthesis and crop water uptake" -> master). Re-check the facts marked
*(check)* before starting.

## Principle: rename, don't recreate

Rename the branches on GitHub (Settings -> Branches, pencil icon) instead of
pushing new branches and deleting old ones. A rename

- retargets open pull requests (#36 -> master follows to `monica_cpp_legacy`),
- moves branch protection rules,
- redirects web URLs `.../blob/master/...`, `.../tree/master/...` to the new
  name - so old links keep pointing to the C++ code they meant.

It does **not** change local clones (step 6) or forks.

## Overview

1. Build the future `main` as a clean branch `main-next` from
   simplify_copilot: the C++ and the port's scaffolding out, the Odin tree
   restructured, the test system and validation self-contained (step 1).
   Decided 2026-12-14: after `main-next` exists, all work goes on there
   (feature branches from it); simplify_copilot is frozen, so nothing has to be merged across the moves. master is not
   touched by this, the C++ workflow keeps working until the switch.
2. Prepare `master` for its life as `monica_cpp_legacy` (step 2), make a last
   C++ release.
3. monica_validation, monica-parameters, monica-documentation (step 3).
4. Bookkeeping merge (step 4), the switch (step 5), local clones (step 6),
   first Odin release 4.0.0 (step 7).

## What already happened (since the first version of this plan)

- **The Odin CI runs the C++ test system**: `.github/workflows/odin.yml`
  checks out the C++ at a pinned commit (`odin/versions.json`
  `cpp_reference.commit`), runs its `tests/run.py` suites with the C++ build
  and with the Odin `monica-run` (Linux, Windows) and compares them value by
  value (`compare` job, also the unit rows). The CRLF question is solved
  (the comparison passes).
- **Release packages** for Linux and Windows: `.github/workflows/release.yml`
  (manual so far; `odin/tools/package.py`), with the `format2` branch of
  monica-parameters. The C++ release (`on-tag.yml`) still runs on tags.
- **Docker image** of the Odin servers: `odin/Dockerfile` (built in CI, not
  published yet); the C++ image `zalfrpm/monica-cluster` comes from the top
  level `Dockerfile` (master: `on-tag.yml`, tagged with the release tag;
  `docker-image.yml` exists only on simplify_copilot, pushes of master).
- **Documentation**: monica-documentation branch `monica-4` (MONICA 4, mike
  version 4.0) and `monica-3` (version 3.7), see step 3.
- **monica-parameters**: branch `format2` (the parameter sets in format 2's
  names, fertilizer directories spelled with z); master stays for the C++.

## Step 1 - the branch `main-next` (the future `main`)

Created from simplify_copilot (c2bc1786); every change below as its own
commit with `git mv` (history and blame survive the moves). Local worktree:
`../monica_odin-main-next`.

### 1a. Remove the C++ and the port's scaffolding - done (e7f4d347)

- [x] `src/` (the converted C++), `cmake/`, `CMakeLists.txt`, `create_*`,
      `.clang-format`, `vcpkg_tag.txt`, `tag_and_release.sh` (read the C++
      version.h), `test-ser.py`, `how_to_*.txt`, `.idea/`, `.zed/` (CMake setup)
- [x] flake.nix `monica-cpp-src`, the `cpp-src` job, `ignore_src`
- [x] `test_every_alias_is_a_cpp_output_name` keeps the C++ output names as a
      list (`CPP_OUTPUT_NAMES`); `gen_output_aliases.py` deleted
- [x] `tests/cpp_ref/`, `tests/*_ref/` and `monica/trace` (only they used it)
      deleted; "Test drivers compile" stays (it checks the remaining drivers
      and monica-module)
- [x] `on-tag.yml`, `windows_build_install_package.yml`, `docker-image.yml`,
      the top level `Dockerfile`; `docker/` (supervisor scripts) stays
- [x] `documentation/`, `docs/src-core-dependency-graph.*`, the NSIS
      installer, `installer/landcare-dss`, `installer/testing`

### 1b. Self-contained tests and validation - done (71940d11)

- [x] `tests/` from master (run.py, compare.py, deviation.py, validate.py,
      suites.toml, README.md, docker-monica-run.sh); pixi tasks `suites`,
      `compare`, `deviation`, `validate` (environment `validate`). The suite
      `hohenfinow2` is the C++ repository's `installer/Hohenfinow2` at the
      `cpp_reference` commit (run.py: `dir` in a git suite), so both run the
      same files; `odinw.py check-pins` checks that both pins agree.
      `examples/Hohenfinow2` stays MONICA 4's own (with the Odin-only
      fixtures).
- [x] monica-parameters submodule, branch `format2` (06ad956). Checked
      locally: the suites with it give exactly the C++ (8276cfab, its own
      parameters) results, as with the C++'s parameters - so CI uses the
      submodule everywhere; the C++ checkout only for the reference build.
- [x] `validate` (PUBLISH on `refs/heads/main` and tags; baseline from
      odin.yml runs on main), `release-results` (in odin.yml, as on master),
      `compare-versions.yml` (default B: main; any version 3.7.0+ built with
      `nix build`, C++ or MONICA 4)
- [x] `versions.json` comments
- [x] monica_validation: the published runs have the `engine` field (step 3);
      odin.yml passes `--engine odin`

### 1c. Releases - done (49fe90d7)

- [x] `release.yml` on tags (draft release of the tag) and by hand
- [x] Docker image `zalfrpm/monica-cluster:<tag>` pushed by release.yml
      (secrets DOCKER_USERNAME/DOCKER_PASSWORD, as on-tag.yml); no `latest`

### 1d. Restructure the tree - done (49fe90d7, docs: this commit)

- [x] `odin/*` -> `src/{monica,support,cmd,plugins,amei}` (amei under
      `src/amei`, not `src/modules/amei`: its imports `../../support/...`
      stay valid and it isn't confused with `src/monica/modules`),
      `tests/`, `tools/` (with `mcp/`), `docs/` (with `format2/`),
      `examples/{Hohenfinow2,format2}`, `docker/Dockerfile`,
      `vendor/mas_cpp_misc`; pixi.toml, versions.json at the top. Paths in
      odinw.py, CI, flake (package `monica`, source only `src/`),
      Dockerfile, tests, tools fixed. Checked locally: build, unit tests,
      drivers compile, components, format 2 schema, regressions, plugins,
      Crop2ML modules, release package with --check, nix build, docker
      build + smoke test.
- [x] Plans: the done ones deleted; format2/module-plugins/crop2ml-modules/
      component-interfaces/PERFORMANCE became docs in `docs/` (status and
      checklists removed, section labels the code refers to kept),
      plan-serde.md -> `docs/plan-serde.md` (open); open items ->
      `docs/open-issues.md`
- [x] README for MONICA 4; developer docs updated to the new layout
- [x] `.mcp.json`, `.gitignore`, `.gitattributes`

### 1e. Check

- [x] CI green on `main-next` (all jobs; the comparison with the C++)
- [x] `compare-versions` once (2026-12-16, run 49871286740): A = 3.7.4.updated_soil_organic_params,
      B = `main-next`. The differences are those of the C++ master since 3.7.4 (the
      AutomaticIrrigation fix: `Irrig`, the water uptake changes, the units of the weather
      columns, NEE and Rh); `main-next` is identical to the C++ master 8276cfab (CI's `compare`
      job, every push).

## Step 2 - prepare `master` (the future `monica_cpp_legacy`)

- [x] `.github/workflows/build.yml` (master 2ace3e3f, works before and after
      the rename, nothing to do on the day):
  - `PUBLISH` on `master` or `monica_cpp_legacy` (the C++ series goes on,
    `--engine cpp`, see step 3)
  - baseline from the previous run on either branch name
  - comments mentioning "master build"
- [ ] `.github/workflows/compare-versions.yml`: `default: master` ->
      `monica_cpp_legacy` - **on the day** (before, the default would not resolve)
- [x] `windows_build_install_package.yml`: runs on `master` and `monica_cpp_legacy`
- [x] Docs: `README.md` (Testing, "previous master build"), `how-to-build.md`
      (windows workflow on pushes to `master`), `tests/README.md`
- [ ] README banner (on the day, `main` has to exist first): *"Legacy C++ version of MONICA (3.7.x) - bug fixes
      only. Current development: branch `main` (MONICA 4, in Odin)."*
- [ ] Nix: `git+https://github.com/zalf-rpm/monica?submodules=1` follows the
      default branch (Odin after the switch). For the C++:
      `git+https://github.com/zalf-rpm/monica?ref=monica_cpp_legacy&submodules=1`.
- [ ] **Last C++ release** before the switch (3.7.5), a fixed reference point
      (`latest` until 4.0.0)

## Step 3 - the other repositories

- [x] **monica_validation** (894fe4c): every run has an `engine` (`cpp`/`odin`);
      `update.py --engine` (default: from the version, 3.x cpp, 4.x odin), the
      18 runs so far backfilled as cpp; `index.html` draws one line per engine
      (legend, tooltip and run list say which).
- [ ] **monica-parameters**: `format2` for MONICA 4, `master` for the C++.
      Later maybe rename (`master` -> `cpp_legacy`, `format2` -> `main`) - the
      C++ submodule pins a commit, so that doesn't break it. A separate
      repository for format 2 was considered: its only gain is that format 2
      is what a plain clone gets without breaking old scripts that clone the
      default branch; for the submodule a branch is the same. Not now -
      possible later (push `format2` with its history to a new repo, change
      the submodule URL: one line).
- [ ] **monica-documentation**: merge `monica-4` into master (mike deploys
      4.0 as `latest`, default), deploy `monica-3` once (3.7), then the
      README's switch steps. Links in the docs to
      `github.com/zalf-rpm/monica/blob/simplify_copilot/odin/...` (e.g.
      `outputs.jsonc`) -> `blob/main/...` with the new paths. Delete
      `MONICA3-DOCS-FINDINGS.md` before the merge.
- [ ] Other repositories referring to zalf-rpm/monica: GitHub code search
      `org:zalf-rpm "zalf-rpm/monica"` (Dockerfiles, scripts, submodules,
      CI that clone `-b master` or the default branch; zalfmas_common's
      format 2 client). Fix or note them.

## Step 4 - bookkeeping merge (optional)

Records that `main` supersedes master, without taking any of its content:

```
git switch main-next
git merge -s ours origin/master -m "main supersedes the C++ master (now monica_cpp_legacy)"
```

Pros: `main` becomes a descendant of the old master (old clones can
fast-forward), `git describe` on `main` finds the 3.7.x tags. Con: an
unusual-looking merge commit. Right before the switch, after the last C++
release.

## Step 5 - the switch (repo admin, GitHub web UI)

- [ ] Settings -> Branches: rename `master` -> `monica_cpp_legacy`
- [ ] Settings -> Branches: rename `main-next` -> `main`
      (simplify_copilot: delete it after the switch, or keep it frozen;
      everything in it is in `main`)
- [ ] Settings -> General -> Default branch: `main`
- [ ] Branch protection for `main` and `monica_cpp_legacy`
- [ ] PR #36 (schuckf:hourly-water-stress, from a fork) stays open for the
      C++. Renaming `master` with GitHub's rename (never delete + recreate:
      that closes the PR) retargets it to `monica_cpp_legacy` by itself; the
      fork and its branch are not touched. The author only has to rebase on
      / merge from `upstream/monica_cpp_legacy` instead of `upstream/master`
      (GitHub shows a notice; `git fetch upstream --prune`). For MONICA 4 the
      change would be ported to Odin as a separate PR on `main` (C++ code
      can't just be retargeted). Tell the author before the switch.
- [ ] Other long-lived branches (`amei`, `soil-n-rates`,
      `water-uptake-10cm-blocks`, experiments, ...): per branch, legacy base
      or port, or delete

## Step 6 - local clones (each developer; GitHub shows these too)

```
git branch -m master monica_cpp_legacy
git fetch origin --prune
git branch -u origin/monica_cpp_legacy monica_cpp_legacy
git switch -c main --track origin/main   # or: git switch main
git remote set-head origin -a
```

## Step 7 - first release on `main`

- [ ] Release **4.0.0** (major version = new implementation): the tag runs
      `release.yml` (packages for Linux and Windows, with the parameters of
      monica-parameters `format2`), the Docker image
- [ ] Watch the first CI runs on `main`: build, tests, comparison with the
      C++, validation published, release assets
- [ ] Docker Hub/README: which tags are which (3.x C++, 4.x Odin)

## Later: releases from `monica_cpp_legacy`

- A tag push runs the `on-tag.yml` **of the tagged commit**, so the legacy
  branch keeps its own release workflow - tag on `monica_cpp_legacy` as before.
- GitHub marks the newest release as "Latest". Create C++ patch releases with
  `gh release create ... --latest=false`, otherwise a 3.7.x would push 4.x
  out of that spot.
- Decided: C++ releases (3.7.x, Docker `zalfrpm/monica-cluster:3.7.x`)
  are still published when needed.
- Bug fixes that concern both: fix on one branch, port to the other.
- The comparison with the C++ (`cpp_reference`) stays as long as it is
  useful; when MONICA 4 changes results on purpose, its pinned commit stays
  and the differences go into `cpp_reference.ignore`, or the job is retired.

## Layout (done, step 1d)

The Odin packages under `src/` (Odin prescribes no layout; a package is a
directory, imports are relative paths, so moving monica/support/cmd together
kept their imports), the rest by purpose: `tests/`, `tools/`, `docs/`,
`examples/`, `docker/`, `vendor/`, the `monica-parameters` submodule; see the
README. The plans that did their duty are deleted (history in git), the
still useful ones are docs now, their open items are in
`docs/open-issues.md`.
