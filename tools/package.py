"""The release package: a directory and a zip with the standalone binaries,
monica-parameters, the examples (examples/format2) and the documentation -
unpack and run, on Linux (x86-64, glibc 2.28+) and Windows (x64).

    pixi run capnp-shim-static          # once: the static shim + libzmq
    pixi run build-standalone              # the binaries, standalone
    pixi run package --version <version> --parameters monica-parameters

writes build/dist/monica_<platform>_<version>/ and its .zip. --check runs
the examples in it afterwards (what CI does).
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

ODIN = Path(__file__).resolve().parent.parent
REPO = ODIN
IS_WINDOWS = sys.platform == "win32"
EXE = ".exe" if IS_WINDOWS else ""
PLATFORM = "win64" if IS_WINDOWS else "linux-x64"

BINARIES = [
    "monica-run",
    "monica-zmq-server",
    "monica-zmq-proxy",
    "monica-capnp-server",
    "monica-capnp-fbp-component",
]
# what MONICA reads of monica-parameters (projects/: other people's setups)
PARAMETER_DIRS = ["crops", "crop-residues", "mineral-fertilizers", "organic-fertilizers", "general", "soil"]
# the names of these directories before MONICA 4 (monica-parameters' master)
OLD_PARAMETER_DIRS = {"mineral-fertilizers": "mineral-fertilisers", "organic-fertilizers": "organic-fertilisers"}
DOCS = [
    (ODIN / "docs" / "how-to-use.md", "how-to-use.md"),
    (ODIN / "docs" / "format2" / "reference.md", "reference.md"),
    (ODIN / "docs" / "format2" / "monica-format2.schema.json", "monica-format2.schema.json"),
]
EXAMPLES = REPO / "examples" / "format2"


def die(msg: str) -> None:
    sys.exit(f"package: {msg}")


def copy_tree(src: Path, dst: Path) -> None:
    ignore = shutil.ignore_patterns("*-out.csv", "*-out_*.csv", "out", ".pixi", "pixi.lock", "__pycache__", ".gitignore")
    shutil.copytree(src, dst, ignore=ignore)


def check_standalone(binary: Path) -> None:
    """Linux: the binary needs nothing but glibc (built with --capnp-link static)."""
    if IS_WINDOWS:
        return
    out = subprocess.run(["ldd", str(binary)], capture_output=True, text=True).stdout
    allowed = ("linux-vdso", "ld-linux", "libc.so", "libm.so", "libdl.so", "libpthread.so", "librt.so")
    extra = [line.strip() for line in out.splitlines() if line.strip() and not any(a in line for a in allowed)]
    if extra:
        die(f"{binary.name} isn't standalone (build it with `pixi run build-standalone`): {extra}")


def package(version: str, parameters: Path, out_dir: Path) -> Path:
    name = f"monica_{PLATFORM}_{version}"
    root = out_dir / name
    if root.exists():
        shutil.rmtree(root)
    (root / "bin").mkdir(parents=True)

    for b in BINARIES:
        src = ODIN / "build" / (b + EXE)
        if not src.exists():
            die(f"{src} not found - run `pixi run build-standalone` first")
        check_standalone(src)
        dst = root / "bin" / src.name
        shutil.copy2(src, dst)
        if not IS_WINDOWS and shutil.which("strip"):
            subprocess.run(["strip", str(dst)], check=True)
    shutil.copy2(REPO / "LICENSE", root / "bin" / "LICENSE")

    for d in PARAMETER_DIRS:
        src = parameters / d
        if not src.is_dir() and d in OLD_PARAMETER_DIRS:
            src = parameters / OLD_PARAMETER_DIRS[d]  # an older checkout: packaged under the new name
        if not src.is_dir():
            die(f"{parameters / d} not found - --parameters is a monica-parameters checkout")
        shutil.copytree(src, root / "monica-parameters" / d)

    (root / "documentation").mkdir()
    for src, dst in DOCS:
        shutil.copy2(src, root / "documentation" / dst)

    shutil.copy2(EXAMPLES / "README.md", root / "README.md")
    copy_tree(EXAMPLES / "projects", root / "projects")
    # the other platform's scripts only confuse
    for p in root.rglob("*.cmd" if not IS_WINDOWS else "*.sh"):
        p.unlink()

    zip_path = out_dir / f"{name}.zip"
    zip_path.unlink(missing_ok=True)
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for p in sorted(root.rglob("*")):
            # ZipInfo.from_file keeps the file mode (the binaries' x bit)
            z.write(p, Path(name) / p.relative_to(root))
    print(f"==> {root}\n==> {zip_path} ({zip_path.stat().st_size / 1e6:.1f} MB)")
    return root


def run(cmd: list[str], cwd: Path, env: dict | None = None) -> None:
    print(f"==> ({cwd.name}) {' '.join(cmd)}", flush=True)
    r = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        die(f"failed ({r.returncode}): {' '.join(cmd)}\n{r.stdout}\n{r.stderr}")


def yields(csv_path: Path) -> list[float]:
    """The yield column ("crop.yield", MONICA 3's "Yield") of the "crop"
    event's rows (MONICA's CSV: the event's name if the file has several, the
    header, the units, the rows)."""
    lines = csv_path.read_text().splitlines()
    if '"crop"' in lines:
        lines = lines[lines.index('"crop"') + 1 :]
    for i, line in enumerate(lines):
        cols = line.split(",")
        name = next((n for n in ("crop.yield", "Yield") if n in cols), None)
        if name:
            k = cols.index(name)
            out = []
            for row in lines[i + 2 :]:
                if not row.strip() or row.startswith('"'):
                    break
                out.append(float(row.split(",")[k]))
            return out
    die(f"no yield column (crop.yield or Yield) in {csv_path}")
    return []


def check(root: Path) -> None:
    """Runs the examples in the package, as a user would: without
    MONICA_PARAMETERS (the binaries find monica-parameters/ themselves), from
    the example's directory. Each must grow crops."""
    env = {k: v for k, v in os.environ.items() if k != "MONICA_PARAMETERS"}
    mr = str(root / "bin" / ("monica-run" + EXE))
    single = root / "projects" / "Hohenfinow2-single-run"
    run([mr, "hohenfinow2.jsonc"], single, env)
    feats = root / "projects" / "Hohenfinow2-format2-features"
    run([mr, "split.jsonc"], feats, env)
    run([mr, "climate-scenario.jsonc"], feats, env)
    run([mr, "resolve", "split.jsonc", "resolved.jsonc"], feats, env)
    for csv_path in [single / "sim-out.csv", feats / "split-crops-out.csv", feats / "climate-scenario-out.csv"]:
        ys = yields(csv_path)
        if not any(y > 0 for y in ys):
            die(f"{csv_path}: no crop grew: {ys}")
        print(f"    {csv_path.relative_to(root)}: yields {ys}")
    # the old files, converted or not, give what the format 2 file gives. The
    # old sim.json's output path is relative to the current directory (as in
    # MONICA 3), a format 2 document's to the document: the converted one
    # writes next to the old files.
    run([mr, "old-format/sim.json"], feats, env)
    old = (feats / "sim-out.csv").read_text()
    run([mr, "convert", "old-format/sim.json", "converted.jsonc"], feats, env)
    run([mr, "converted.jsonc"], feats, env)
    if (feats / "old-format" / "sim-out.csv").read_text() != old:
        die("converted.jsonc gives other results than old-format/sim.json")
    if old != (single / "sim-out.csv").read_text():
        die("old-format/sim.json gives other results than hohenfinow2.jsonc")
    print("    old format = converted = hohenfinow2.jsonc")
    for b in BINARIES:
        run([str(root / "bin" / (b + EXE)), "--help"], root, env)
    print("==> the examples run")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--version", required=True, help="the release's version (the git tag)")
    ap.add_argument("--parameters", required=True, type=Path, help="a monica-parameters checkout")
    ap.add_argument("--out", type=Path, default=ODIN / "build" / "dist")
    ap.add_argument("--check", action="store_true", help="run the examples in the package afterwards")
    ns = ap.parse_args()
    ns.out.mkdir(parents=True, exist_ok=True)
    root = package(ns.version, ns.parameters.resolve(), ns.out.resolve())
    if ns.check:
        check(root)


main()
