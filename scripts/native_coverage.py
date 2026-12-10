#!/usr/bin/env python3
"""Line and region coverage for the app's Swift sources, measured by the native Foundation checks.

Compiles every check that scripts/check_owner_native.py runs with LLVM's coverage instrumentation,
runs each one, merges the raw profiles and reports with `llvm-cov` (Apple's toolchain). The checks
exercise the app's models, clients, stores and analytics without a simulator, so SwiftUI view files
are not in scope here; they are covered by simulator walkthroughs instead.

    python3 scripts/native_coverage.py OUT_DIR
Writes OUT_DIR/swift-coverage.txt (per-file table), OUT_DIR/swift-coverage.json (llvm-cov export summary)
and OUT_DIR/swift-meta.json (check pass/fail counts).

Design: docs/design/testing-and-ci.md
"""
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import check_owner_native as owner  # noqa: E402


def tool(name):
    """Absolute path of an Xcode toolchain binary, via `xcrun --find`."""
    return subprocess.run(["xcrun", "--find", name], check=True, capture_output=True, text=True).stdout.strip()


def main(out_dir: str) -> int:
    """Build every native check with coverage, run them, and write the coverage reports to `out_dir`.

    Builds run in parallel (KEA_COV_JOBS, default 4); checks run one at a time
    with fresh fixtures. Returns 1 if any check failed.
    """
    out = Path(out_dir).resolve()
    out.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="kea-native-cov-"))
    fixtures = work / "fixtures"
    binaries, failures = [], []
    checks = (*owner.CHECKS, *owner.FEATURE_SOURCES)

    def build(name):
        executable = work / f"{name}_check"
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
                        "-profile-generate", "-profile-coverage-mapping",
                        *owner.SOURCES, *owner.FEATURE_SOURCES.get(name, ()),
                        f"tests/native/{name}_check.swift", "-o", str(executable)],
                       cwd=ROOT, check=True, timeout=1200, capture_output=True)
        return name, executable

    # Compiling dominates, so four checks build at once; they then run one at a time, each with
    # freshly written time-sensitive fixtures, as check_owner_native.py does.
    with ThreadPoolExecutor(max_workers=int(os.environ.get("KEA_COV_JOBS", "4"))) as pool:
        built = dict(pool.map(build, checks))
    for name in checks:
        executable = built[name]
        subprocess.run([sys.executable, "-m", "tests.native.write_owner_fixtures", str(fixtures)], cwd=ROOT, check=True, timeout=60)
        env = {**os.environ, "LLVM_PROFILE_FILE": str(work / f"{name}.profraw")}
        result = subprocess.run([str(executable), str(fixtures)], cwd=ROOT, env=env, capture_output=True, text=True, timeout=300)
        (failures if result.returncode else binaries).append(executable)
        print(f"{'ok  ' if result.returncode == 0 else 'FAIL'} {name}", flush=True)
    profdata = work / "merged.profdata"
    subprocess.run([tool("llvm-profdata"), "merge", "-sparse", *map(str, work.glob("*.profraw")), "-o", str(profdata)], check=True)
    objects = [str(binaries[0])] + [arg for b in binaries[1:] for arg in ("-object", str(b))]
    sources = sorted({str(ROOT / s) for s in owner.SOURCES} | {str(ROOT / s) for files in owner.FEATURE_SOURCES.values() for s in files})
    report = subprocess.run([tool("llvm-cov"), "report", *objects, f"-instr-profile={profdata}", *sources],
                            check=True, capture_output=True, text=True).stdout
    (out / "swift-coverage.txt").write_text(report)
    export = subprocess.run([tool("llvm-cov"), "export", "-summary-only", *objects, f"-instr-profile={profdata}", *sources],
                            check=True, capture_output=True, text=True).stdout
    (out / "swift-coverage.json").write_text(export)
    totals = json.loads(export)["data"][0]["totals"]
    print(f"checks: {len(binaries)} passed, {len(failures)} failed")
    (out / "swift-meta.json").write_text(json.dumps({"checks": len(checks), "passed": len(binaries), "failed": len(failures),
                                                      "result": f"{len(binaries)} pass" + (f", {len(failures)} fail" if failures else "")}))
    print(f"lines {totals['lines']['percent']:.1f}%  regions {totals['regions']['percent']:.1f}%  functions {totals['functions']['percent']:.1f}%")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1] if len(sys.argv) > 1 else "coverage"))
