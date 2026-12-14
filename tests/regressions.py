"""Runs the documents in tests/regressions/ - each once crashed monica-run -
and checks their results.

    MONICA_PARAMETERS=... pixi run python tests/regressions.py [build/monica-run]

(from the repository root; CI: odin.yml "Regressions")
"""
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent / "regressions"
EXE = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "build" / "monica-run")


def run(doc: str) -> list[list[str]]:
    """the crop rows (crop, sowing, harvest, yield) of a document's output"""
    r = subprocess.run([str(EXE), doc], cwd=HERE, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"FAIL {doc}: exit code {r.returncode}\n{r.stderr[-2000:]}")
    rows = [line.split(",") for line in r.stdout.splitlines()]
    return [row for row in rows if len(row) == 4 and row[1][:2] in ("19", "20")]


def check(cond: bool, doc: str, what: str, rows) -> None:
    if not cond:
        sys.exit(f"FAIL {doc}: {what}\n{rows}")
    print(f"ok   {doc}: {what}")


if "MONICA_PARAMETERS" not in os.environ:
    sys.exit("set MONICA_PARAMETERS (the crops' parameters)")

doc = "automatic-sowing-soil-temperature-8.jsonc"
rows = run(doc)
check(rows and rows[0][1] == "1991-09-15", doc, "sown on the earliest date (the soil warm enough)", rows)

doc = "automatic-sowing-soil-temperature-30.jsonc"
rows = run(doc)
check(rows and rows[0][1] == "1991-10-20", doc, "sown on the latest date (the soil never warm enough)", rows)

doc = "rotation-gap.jsonc"
rows = run(doc)
check(len(rows) == 2 and float(rows[1][3]) > 0, doc, "runs past the rotation's period, the last crop harvested", rows)

doc = "cutting-without-crop.jsonc"
rows = run(doc)
check(rows and float(rows[0][3]) > 0, doc, "the Cutting before sowing is skipped", rows)
