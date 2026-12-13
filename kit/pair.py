"""Reproduce the two LARP compute shader edits and check another build's exports."""
import argparse
import csv
import difflib
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
SHADERS = ROOT / "pair-shaders"
PROGRAMS = ("34fb51b8a0312e82", "71883e40620a567a")
HEAPS = ("1000000", "2097152")
MODES = ("Control", "Full", "Split")
SUBDIRS = ("", "heap-2097152", "nvidia-od", "nvidia-od/heap-2097152")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def manifest():
    p = SHADERS / "files.csv"
    require(sha(p) == "85de65158f286e9e7fcca889086043398bc49bd6cbb5c3a5ea13d082704ca3a1",
            "The original files.csv changed. Use the reference archive with original line endings.")
    with p.open(newline="", encoding="utf-8") as f:
        return {(r["Mode"], r["Heap"], r["Program"]): r for r in csv.DictReader(f)}


def relative(heap, program):
    return Path("" if heap == HEAPS[0] else "heap-2097152") / (program + ".compute.dxil")


def ir(heap, program, mode):
    return ROOT / "ir" / heap / (program + "." + mode.lower() + ".ll")


def patch(control, program, mode):
    """Apply the supplied unified diff only at the recorded offsets with full context."""
    if mode == "Control":
        return control
    lines = control.splitlines(keepends=True)
    diff = (ROOT / "patches" / (program + "-" + mode + ".diff")).read_text(encoding="utf-8")
    chunks = re.split(r"^@@ -(\d+),(\d+) \+(\d+),(\d+) @@\n", diff, flags=re.M)
    require(len(chunks) > 1, "Missing patch hunks")
    output, cursor = [], 0
    for i in range(1, len(chunks), 5):
        old, nold, new, nnew = map(int, chunks[i:i+4])
        hunk = chunks[i+4].splitlines(keepends=True)
        require(all(x[0] in " +-" for x in hunk), "Unexpected patch syntax")
        before = [x[1:] for x in hunk if x[0] != "+"]
        after = [x[1:] for x in hunk if x[0] != "-"]
        require(len(before) == nold and len(after) == nnew, "Corrupt patch counts")
        require(old-1 >= cursor and lines[old-1:old-1+nold] == before,
                f"{program} {mode} context mismatch at line {old}. Review target IR manually.")
        output.extend(lines[cursor:old-1])
        require(len(output) == new-1, "Unexpected patch offset")
        output.extend(after)
        cursor = old-1+nold
    output.extend(lines[cursor:])
    return "".join(output).replace("; shader hash:", "; edited from control shader hash:", 1)


def dump(dxc, binary):
    result = subprocess.run([dxc, "-dumpbin", binary], stdout=subprocess.PIPE, check=True)
    return result.stdout.decode("utf-8-sig").replace("\r\n", "\n")


def verify(rows, loader=False):
    if loader:
        import blake3
    for heap in HEAPS:
        for program in PROGRAMS:
            control = ir(heap, program, "Control").read_text(encoding="utf-8")
            for mode in MODES:
                row = rows[mode, heap, program]
                binary = SHADERS / mode.lower() / relative(heap, program)
                require(sha(binary) == row["SHA256"], f"Wrong SHA-256 for {binary}")
                if loader:
                    b3 = blake3.blake3(binary.read_bytes()).hexdigest()[:16]
                    require(b3 == row["LoaderHash"], f"Wrong BLAKE3 ID for {binary}")
                expected = ir(heap, program, mode).read_text(encoding="utf-8")
                require(patch(control, program, mode) == expected, f"IR differs for {binary}")
    print("Verified 12 binary SHA-256 hashes and all edited IR snapshots." +
          (" Verified 12 BLAKE3 loader IDs." if loader else ""))


def rebuild(args, rows):
    """Start only from the four control blobs, the patches and the manifest."""
    args.out.mkdir(parents=True, exist_ok=False)
    for heap in HEAPS:
        for program in PROGRAMS:
            rel = relative(heap, program)
            source = SHADERS / "control" / rel
            require(sha(source) == rows["Control", heap, program]["SHA256"], f"Wrong input {source}")
            control = dump(args.dxc, source)
            for mode in MODES:
                edited = patch(control, program, mode)
                dest = args.out / mode.lower() / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                # Use ASCII relative filenames for native tools on Windows.
                with tempfile.TemporaryDirectory() as work:
                    Path(work, "shader.ll").write_bytes(edited.encode("utf-8"))
                    subprocess.run([args.assembler.resolve(), "shader.ll", "shader.dxil"],
                                   cwd=work, check=True)
                    result = Path(work, "shader.dxil")
                    row = rows[mode, heap, program]
                    require(sha(result) == row["SHA256"], f"Rebuild mismatch for {dest}. Check DXC version.")
                    shutil.copyfile(result, dest)
                print(f"{mode:7} {heap} {program} SHA-256 OK  {row['SHA256']}")
    shutil.copyfile(SHADERS / "files.csv", args.out / "files.csv")
    print("12 validated outputs matched the original manifest.")


def target_check(args, rows):
    heaps = HEAPS if args.heap == "both" else (args.heap,)
    if args.report:
        args.report.mkdir(parents=True, exist_ok=False)
    failures = []
    for heap in heaps:
        for program in PROGRAMS:
            p = args.target / relative(heap, program)
            if not p.is_file():
                failures.append(f"Missing unmodified export {p}")
                continue
            digest = sha(p)
            expected = rows["Control", heap, program]["SHA256"]
            if digest == expected:
                print(f"Match {heap} {program}")
                continue
            failures.append(f"{p} differs. SHA-256 {digest}, expected Control {expected}")
            if args.report:
                out = args.report / (heap + "-" + program)
                actual = dump(args.dxc, p)
                out.with_suffix(".ll").write_bytes(actual.encode("utf-8"))
                ref = ir(heap, program, "Control").read_text(encoding="utf-8")
                delta = difflib.unified_diff(ref.splitlines(True), actual.splitlines(True),
                                             "reference.ll", "target.ll")
                out.with_suffix(".diff").write_bytes("".join(delta).encode("utf-8"))
    require(not failures, "\n".join(failures + ["No overlay produced. See PORTING.md for changed code."]))
    print("Control bytes match. Confirm the runtime layout, loader and heap separately.")
    return heaps


def stage(args, rows):
    heaps = target_check(args, rows)
    # Copy regular shader files from the same directories used by Pair-Settings.ps1.
    # Leave unrelated fixes in place, remove stale overrides of these two programs.
    sources = {}
    if args.base:
        require(args.base.is_dir(), f"Missing base directory {args.base}")
        require(not args.out.resolve().is_relative_to(args.base.resolve()), "Use an output outside --base")
        for sub in SUBDIRS:
            folder = args.base / sub
            if not folder.is_dir():
                continue
            for src in folder.iterdir():
                if not src.is_file() or src.suffix.lower() not in (".dxil", ".views", ".interface"):
                    continue
                if src.stem.lower() in [p + ".compute" for p in PROGRAMS]:
                    continue
                sources[Path(sub) / src.name] = src
    else:
        print("Pair-only overlay. Use --base to preserve other shader replacements.")
    for heap in heaps:
        for program in PROGRAMS:
            rel = relative(heap, program)
            src = SHADERS / args.mode.lower() / rel
            require(sha(src) == rows[args.mode, heap, program]["SHA256"], f"Modified binary {src}")
            sources[rel] = src
    require(not args.out.resolve().is_relative_to(args.target.resolve()), "Use an output outside --target")
    require(not args.out.exists(), "Use a fresh output directory")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.out.parent) as temp:
        scratch = Path(temp) / "overlay"
        for name, src in sources.items():
            dest = scratch / name
            dest.parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(src, dest)
            require(sha(src) == sha(dest), f"Copy failed for {src}")
        scratch.rename(args.out)
    print(f"Staged {args.mode} at {args.out.resolve()}. No launch settings were changed.")


def check_log(args, rows):
    seen = {p: set() for p in PROGRAMS}
    for path in args.logs:
        with path.open(encoding="utf-8-sig", errors="replace") as stream:
            for line in stream:
                line = re.sub(r"\x1b\[[0-9;]*m", "", line).lower()
                for p in PROGRAMS:
                    if p not in line:
                        continue
                    require(not re.search(r"shader replacement (refused|skipped)", line), f"{p} refused or skipped")
                    if ("shader replaced" not in line or not re.search(r'\bstage="?compute"?(?:\s|$)', line)
                            or not re.search(r'\bhash="?' + p + r'"?(?:\s|$)', line)):
                        continue
                    match = re.search(r'\bblake3="?([a-f0-9]{16})"?(?:\s|$)', line)
                    require(match, f"Missing digest for {p}")
                    seen[p].add(match[1])
    for p in PROGRAMS:
        expected = rows[args.mode, args.heap, p]["LoaderHash"]
        require(seen[p] == {expected}, f"{p} expected {expected}, got {sorted(seen[p])}")
    print(f"Both {args.mode} loads confirmed on {args.heap}. Settings and visuals need separate checks.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="action", required=True)
    v = subs.add_parser("verify", help="check the original package and patch snapshots")
    v.add_argument("--blake3", action="store_true", help="also check loader IDs with the blake3 Python package")
    r = subs.add_parser("rebuild", help="regenerate and validate all 12 reference files")
    r.add_argument("--dxc", required=True, type=Path)
    r.add_argument("--assembler", required=True, type=Path)
    r.add_argument("--out", required=True, type=Path)
    c = subs.add_parser("compare", help="compare another build's unmodified controls")
    s = subs.add_parser("stage", help="create an isolated overlay for matching controls")
    for p in (c, s):
        p.add_argument("--target", required=True, type=Path, help="directory with the target's ORIGINAL shaders")
        p.add_argument("--heap", choices=(*HEAPS, "both"), default="both")
        p.set_defaults(report=None)
    c.add_argument("--dxc", type=Path)
    c.add_argument("--report", type=Path, help="save mismatching target IR and unified diffs")
    s.add_argument("--base", type=Path, help="existing shader-replace directory to merge")
    s.add_argument("--out", required=True, type=Path)
    log = subs.add_parser("check-log", help="check raw LARP shader load events for one run")
    log.add_argument("--heap", choices=HEAPS, required=True)
    log.add_argument("logs", nargs="+", type=Path)
    for p in (s, log):
        p.add_argument("--mode", choices=MODES, required=True)
    a = parser.parse_args()
    rows = manifest()
    if a.action == "verify":
        verify(rows, a.blake3)
    elif a.action == "rebuild":
        rebuild(a, rows)
    elif a.action == "compare":
        require(not a.report or a.dxc, "Use --dxc with --report")
        target_check(a, rows)
    elif a.action == "stage":
        stage(a, rows)
    else:
        check_log(a, rows)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, ImportError, subprocess.CalledProcessError) as err:
        sys.exit(f"Stopped: {err}")
