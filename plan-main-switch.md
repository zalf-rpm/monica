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

Created from simplify_copilot; every change below as its own commit with
`git mv` (history and blame survive the moves). Proposal for the tree,
discussed in *Layout* below.

### 1a. Remove the C++ and the port's scaffolding

- [ ] `src/` (the converted C++), `cmake/`, `CMakeLists.txt`,
      `create_cmake_*.sh`, `create_solution*.cmd`, `.clang-format`,
      `vcpkg_tag.txt` (only the C++ build reads it), `tag_and_release.sh`
      *(check: C++ only)*, `test-ser.py`, `how_to_*.txt`, `.idea/`
- [ ] flake.nix: the `monica-cpp-src` block (TEMPORARY), `cmake/compat`;
      `odin.yml`: the `cpp-src` job; `versions.json`: `ignore_src`
- [ ] `odin/tests/output_paths_test.odin` `test_every_alias_is_a_cpp_output_name`
      reads `src/io/build-output.cpp` -> read it from the pinned C++ checkout
      or drop it (the names are fixed in outputs.jsonc now);
      `odin/tools/gen_output_aliases.py` (C++ -> alias rows) -> drop
- [ ] The C++ differential drivers: `odin/tests/cpp_ref/` (C++ mains,
      Windows-only scripts with `C:\Users\berg\...` paths) and their Odin
      counterparts `odin/tests/*_ref/` (each compares single procedures with
      the C++ build tree): drop (decided; the suites compare the whole model
      with the C++ on every push). Also the CI step "Test drivers compile".
- [ ] Old C++ CI: `on-tag.yml` (C++ Windows release), `windows_build_install_package.yml`,
      `docker-image.yml` (C++ cluster image), the top level `Dockerfile` and
      `docker/` (the C++ image's build) go; `docker/` (supervisor scripts) stays, the
      Odin image uses it.
- [ ] `documentation/` (PDFs: MONICA 1.1.1 description, Windows manual of
      MONICA 1/2): drop - all 9 files are already, byte-identical, in
      monica-documentation `archive/documentation_archive/`. `docs/src-core-dependency-graph.*` (C++ src):
      drop.

### 1b. Self-contained tests and validation (from master)

- [ ] `tests/` from master: `run.py`, `compare.py`, `deviation.py`,
      `validate.py`, `suites.toml`, `README.md`, `docker-monica-run.sh`;
      the suite `hohenfinow2` (`installer/Hohenfinow2`) moves with the
      examples. `odin.yml` then runs `tests/run.py` of its own checkout, the
      C++ checkout only for the C++ results (`cpp-reference` job, at the
      pinned commit of `monica_cpp_legacy`).
- [ ] monica-parameters as a submodule of `main` (C++: a submodule on
      master; Odin CI uses the C++ checkout's): branch `format2` (decided;
      the submodule pins a commit, `.gitmodules` `branch = format2` for
      `git submodule update --remote`).
      The suites' old-format files include `mineral-fertilisers/...` - read
      via the directory-name fallback.
- [ ] Port `build.yml`'s `validate` job (simulated vs measured, publishing to
      zalf-rpm/monica_validation; `PUBLISH` on `refs/heads/main` and tags;
      baseline `gh run list -b main`) and `release-results`; port
      `compare-versions.yml` (`workflow_dispatch`, only listed when on the
      default branch): A and B each built with the build of its own side
      (C++ tag: `nix build` of that tag; Odin commit: `nix build .#monica-odin`).
- [ ] `versions.json` `cpp_reference`: the commit is on `monica_cpp_legacy`;
      the comment says "zalf-rpm/monica master" -> `monica_cpp_legacy`.

### 1c. Releases

- [ ] `release.yml`: `push: tags: ["*"]` (the comment there says so), the
      C++ `on-tag.yml` is gone on main. Version from the tag
      (`MONICA_VERSION`, already wired).
- [ ] Docker: publish the Odin image as `zalfrpm/monica-cluster:<tag>`
      (decided: same name, the version tells; on master the C++ image is
      pushed by `on-tag.yml` only, with the tag name, no `latest`, so
      3.7.x and 4.x tags can't collide). The Odin image is a drop-in (same
      environment variables, ports, `/run/monica`, `docker/` supervisor
      scripts), so `docker/` stays. Optional: `latest` from `main` only.

### 1d. Restructure the tree (see *Layout*)

- [ ] `odin/*` up (most of it into `src/`), paths in CI, flake, Dockerfile,
      pixi tasks, `tools/odinw.py` (it assumes `<repo>/odin`), tests, docs
- [ ] Plans and notes: delete what's done, move the rest to `docs/`
      (see *Plans and notes*)
- [ ] README: what MONICA 4 is, build/run (pixi, nix, Docker, release zips),
      the documentation (zalf-rpm.github.io/monica-documentation), where the
      C++ lives (`monica_cpp_legacy`), the validation page
- [ ] `.mcp.json` (path of the MCP server), `.envrc`, `.gitignore`,
      `.gitattributes` for the new tree

### 1e. Check

- [ ] CI green on `main-next` (all jobs; the comparison with the C++)
- [ ] `compare-versions` once: A = last C++ release, B = `main-next`; the
      differences are the known ones (the depth changes, ...)

## Step 2 - prepare `master` (the future `monica_cpp_legacy`)

- [ ] `.github/workflows/build.yml`:
  - `PUBLISH`: `refs/heads/master` -> `refs/heads/monica_cpp_legacy`
    (the C++ series goes on, marked `engine: cpp`, see step 3)
  - baseline step: `gh run list ... -b master` -> `-b monica_cpp_legacy`
  - comments mentioning "master build"
- [ ] `.github/workflows/compare-versions.yml`: `default: master` -> `monica_cpp_legacy`
- [ ] `windows_build_install_package.yml`:
      `branches: [ "master" ]` -> `monica_cpp_legacy`
- [ ] Docs: `README.md` (Testing, "previous master build"), `how-to-build.md`
      (windows workflow on pushes to `master`), `tests/README.md`
- [ ] README banner: *"Legacy C++ version of MONICA (3.7.x) - bug fixes
      only. Current development: branch `main` (MONICA 4, in Odin)."*
- [ ] Nix: `git+https://github.com/zalf-rpm/monica?submodules=1` follows the
      default branch (Odin after the switch). For the C++:
      `git+https://github.com/zalf-rpm/monica?ref=monica_cpp_legacy&submodules=1`.
- [ ] **Last C++ release** before the switch (3.7.5), a fixed reference point
      (`latest` until 4.0.0)

## Step 3 - the other repositories

- [ ] **monica_validation**: `history.json` is keyed by commit; runs of both
      branches would mix in one series. Add an `engine` field (`cpp`/`odin`)
      (`update.py`, from the build) and one line per engine in `index.html`
      (or at least a marker at the switch).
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

## Layout

Odin has no prescribed source layout: a package is a directory, imports are
relative paths (`import jx "../../support/jsonx"`) or collections
(`-collection:name=dir`, would need the flag in every build and the editor
config). Odin's own repository keeps its packages at the top (`base/`,
`core/`, `vendor/`) with `tests/` beside them; application repositories
often put them under `src/` (or `source/`). Both work the same; the
difference is only how full the top level is.

Decided: the Odin code under `src/` (keeps the top level for the
project: README, build, CI, docs), the rest by purpose:

```
README.md LICENSE flake.nix flake.lock pixi.toml pixi.lock versions.json
.github/  .gitignore  .gitattributes  .gitmodules  .envrc  .mcp.json
src/
  monica/      the model: core, params, io, run, names, soil, capnp, version, ...   (odin/monica)
  support/     libraries: jsonx, reflectpath, calc, climate, date, units, tools,
               fbp, zeromq, cr_math, capnp (submodule: the Cap'n Proto shim)      (odin/support)
  cmd/         monica-run, monica-zmq-server, monica-zmq-proxy, monica-capnp-server,
               monica-capnp-fbp-component, monica-module                         (odin/cmd)
  modules/amei/  the generated Crop2ML modules                                    (odin/amei)
  plugins/     module plugins                                                    (odin/plugins)
tests/         unit tests (odin/tests), regressions/, the suite runner from master
               (run.py, compare.py, deviation.py, validate.py, suites.toml)
tools/         odinw.py, package.py, check scripts, gen scripts; mcp/ (the MCP server)
examples/      the release examples (installer/format2), Hohenfinow2 (MONICA 3 format,
               also the suite "hohenfinow2")
docs/          developer docs: architecture, CONVENTIONS, components (generated),
               how-to-build, how-to-use, open-issues, format2/ (schema, reference:
               generated); kept notes (see below)
docker/        Dockerfile (odin/Dockerfile)
vendor/        mas_cpp_misc (submodule, only cr_math is used)
monica-parameters/  submodule (branch format2)
```

What this means:

- `src/monica`, `src/support`, `src/cmd` move together, so the relative
  imports between them don't change. Only the tests' imports
  (`"../monica/..."` -> `"../src/monica/..."`, 68 lines) and the generated
  amei packages' (regenerate) change.
- `tools/odinw.py` assumes `<repo>/odin` (ROOT, REPO, BUILD_DIR); the build
  output `odin/build/` -> `build/`; `odin test` must keep running from the
  repository root (it does already).
- Paths in CI (`working-directory: monica/odin`, `odin/versions.json`),
  flake.nix (`src = ./odin`), Dockerfile, pixi tasks, package.py, the tests'
  fixture paths (`odin/tests/...`), `.mcp.json`, docs: mechanical.
- `installer/` otherwise: the NSIS installer of the C++ Windows release
  (`installer-script.nsi`, `EnvVarUpdate.nsh`, icons, `run-installer-with-parameter.bat`),
  `landcare-dss/`, `testing/`: legacy only.
- Alternative without `src/`: `monica/`, `support/`, `cmd/`, `modules/`,
  `plugins/` at the top - one directory less, a fuller top level.

## Plans and notes

Triage of 2026-12-14 (each plan checked against the code, not only its own
checkboxes). About 200 comments in the code refer to these files (most:
plan-component-interfaces 33, PERFORMANCE 32, plan-odin 26,
plan-crop2ml-modules 20, plan-format2 18, architecture 18): deleting a file
means fixing those references in the same commit (to the kept doc that now
says it, or to the commit that did it).

**Done - delete** (the history stays in git):
plan.md, plan-monica-parameters.md, plan-cultivation-method.md (all the C++
`src/` refactoring), plan-odin.md (all phases done; its "explicitly dropped"
table goes to open-issues, the trace-diff harness into CONVENTIONS §7),
plan-booleans.md, plan-climate-merge.md, plan-cr-math.md (the reasons are in
cr-math.md), plan-reflective-outputs.md (superseded by outputs.jsonc and the
derived values), plan-names.md.

**Done, but something to keep - extract, then delete:**

- plan-format2.md: Structure, Rules, Names, content hashes, converter are
  the format's specification -> `docs/format2/README.md` (next to the
  generated reference); how-to-use links there.
- plan-module-plugins.md: the plugin ABI (layout hash, version check, path
  hooks) -> architecture.md or the header of `monica/modules/plugin`.
- plan-component-interfaces.md: open items (below) -> open-issues.
- plan-crop2ml-modules.md: open items (below) -> open-issues.
- PERFORMANCE.md: open items -> open-issues; the A/B quirk table and the
  `NOTE(c++-quirk)` policy -> CONVENTIONS.

**Keep:** open-issues.md, kc-evaporation-options.md (until Claas decides),
plan-serde.md (open, see below), this file (until the switch); unit-proposals*.md
(the reasons for the 613 `unit_guess` tags) until the scientists confirmed
them.

**Developer docs to update** (to `docs/`): CONVENTIONS.md (booleans line,
the §6 package tree, §7 harness, §9b "is being split", links to deleted
plans, `src/` and "master"), architecture.md (a new intro: it was the
analysis before the split, which is done), how-to-build.md, how-to-use.md,
UPDATING_VERSIONS.md, cr-math.md, components.md (generated), NAME_MAP.md
(as long as fixes are ported between the branches).

**Open items not yet in open-issues.md** - to add before the plans go:

1. **Saving/loading the model state** (plan-serde.md) isn't implemented;
   `serialized_state` (`at_start`, `at_end`, `from_json`, `path`) is read
   and silently ignored. Decided: implement it (plan-serde.md) before 4.0.0.
2. **Intercropping** is dropped, its parameters still read. To look at on
   `main-next` before the switch: can it be made to work in a clean way?
   (The C++ at `cpp_reference` still has it, to compare against.)
3. **Mineral N as rates** (plan-component-interfaces I3): the decision with
   the MONICA team (N data to validate against, the sharing rule, two C++
   quirks); later/optional items there (a read view Soil_To_Crop, splitting
   soil_moisture/soil_organic, mass-balance asserts).
4. **Crop2ML**: the hand-written variant (R3 demo); integrated ET with
   MONICA's own evaporation and transpiration; upstream package bugs
   (B9-B11), STICS deep-layer temperatures, Monica_SoilTemp's constant
   moisture.
5. **Possible model bugs** from the unit scan (also in the C++, for Claas):
   the VOC Guenther PAR factor, `LightInterception2` never set,
   `sum_nh3_volatilised` counts urea only, `total_root_length` at init vs
   daily, the unit of `gross_photosynthesis_reference_mol`.
6. **Confirm the `unit_guess` tags** (613).
7. **Performance leftovers** (low priority): the hourly FvCB maps per day,
   trimming the climate history, getters writing into the columns; B4,
   B7-B12 together with the C++.
