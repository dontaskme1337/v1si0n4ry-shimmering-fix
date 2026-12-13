"""Offline regression checks. Optional DXC path enables the HLSL + IR tests."""
import argparse
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PAIR = ROOT / "pair.py"
REF = ROOT / "pair-shaders"
P = ("34fb51b8a0312e82", "71883e40620a567a")


def check(ok, msg):
    if not ok:
        raise RuntimeError(msg)


def run(*opts, fails=False):
    r = subprocess.run([sys.executable, PAIR, *opts], capture_output=True, text=True)
    check(bool(r.returncode) == fails, f"{opts}: {r.stdout} {r.stderr}")
    return r.stdout + r.stderr


def loader_tests(folder, dxc):
    run("verify")
    base = folder / "base"
    extra = base / "nvidia-od" / "heap-2097152"
    extra.mkdir(parents=True)
    (base / "glass.compute.dxil").write_bytes(b"fixture")
    (extra / (P[1]+".compute.views")).write_bytes(b"stale")
    (extra / (P[0]+".compute.dxil")).write_bytes(b"stale")
    (extra / "other.compute.interface").write_bytes(b"keep")
    for mode in ("Full", "Control", "Split"):
        dest = folder / mode
        opts = ("stage", "--target", REF / "control", "--mode", mode, "--base", base, "--out", dest)
        run(*opts)
        run(*opts, fails=True)
        for f in (REF / mode.lower()).rglob("*.dxil"):
            check((dest / f.relative_to(REF / mode.lower())).read_bytes() == f.read_bytes(), str(f))
        check((dest / "glass.compute.dxil").read_bytes() == b"fixture", "lost unrelated shader")
        check([x.name for x in (dest / extra.relative_to(base)).iterdir()] == ["other.compute.interface"],
              "incorrect sidecar merge")
    check(len(list(extra.iterdir())) == 3, "base modified")
    run("stage", "--target", REF / "full", "--mode", "Full", "--out", folder / "bad", fails=True)
    check(not (folder / "bad").exists(), "unexpected staging after mismatch")
    run("compare", "--target", base, fails=True)
    run("compare", "--target", REF / "control", "--heap", "2097152")
    if dxc:
        run("compare", "--target", REF / "split", "--heap", "1000000",
            "--dxc", dxc, "--report", folder / "changes", fails=True)
        for program in P:
            changes = (folder / "changes" / ("1000000-" + program + ".diff")).read_text()
            check("%pairWeight" in changes, "expected a diff from actual DXIL")
    log = folder / "events.log"
    opts = ("check-log", "--mode", "Full", "--heap", "1000000", log)
    early = f'shader replaced stage="compute" hash="{P[0]}" blake3="70f9ec406fe0fe97"\n'
    late = f'shader replaced stage=compute hash={P[1]} blake3=5603a49e7efa741b\n'
    for bad in [early, early + late.replace("5603a49e7efa741b", "d43f65df10b56a69"),
                early + late + "shader replacement refused " + P[0]]:
        log.write_text(bad)
        run(*opts, fails=True)
    log.write_text(early + late)
    run(*opts)
    print("PASS staging for all modes, stale overrides, unrelated fixes, refusal and synthetic log tests")


def shader_tests(folder, dxc):
    for source in sorted(REF.rglob("*.dxil")):
        code = subprocess.check_output([dxc, "-dumpbin", source]).decode("utf-8")
        early = P[0] in source.name
        edited = "control" not in source.parts[-3:]
        check(f"NumThreads=({32 if early else 64},1,1)" in code and "WaveSize=32" in code, str(source))
        check(code.count("call void @dx.op.textureStore.f32") == (24 if early else 2), str(source))
        check(code.count("call %dx.types.ResRet.f32 @dx.op.textureLoad.f32") ==
              (7 if early else 18) + int(edited), str(source))
        check(code.count("call %dx.types.Handle @dx.op.createHandleFromHeap") ==
              (59 if early else 32), str(source))
    print("PASS per-shader load, texture store, heap handle, wave and group checks across all 12 binaries")
    for case in ("early-full", "late-full", "early-split", "late-split", "vectors"):
        args = [dxc, "-T", "cs_6_6", "-E", "main", "-Fo", folder / "test.dxil", "-Fc", folder / "test.ll"]
        if case == "vectors":
            args.append(ROOT / "tests/vectors.hlsl")
        else:
            args.extend(["-DEARLY=" + str(int("early" in case)), "-DSPLIT=" + str(int("split" in case)),
                         ROOT / "tests/smoke.hlsl"])
        subprocess.run(args, check=True)
        code = (folder / "test.ll").read_text()
        if case == "vectors":
            stores = [s for s in code.splitlines() if "call void @dx.op.rawBufferStore.i32" in s]
            check(len(stores) == 1 and re.search(r"%\d+, i32 0, i32 0, i32 0, i32 undef", stores[0]),
                  "Expected constant zero errors. Inspect the compiler output for tests/vectors.hlsl.")
        else:
            check(code.count("call %dx.types.ResRet.f32 @dx.op.textureLoad.f32") == 1, case)
            check(code.count("call float @dx.op.tertiary.f32(i32 46,") == 3, case)
    print("PASS four HLSL smoke compilations and constant-folded filter tests")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--dxc", type=Path)
    args = cli.parse_args()
    with tempfile.TemporaryDirectory() as work:
        loader_tests(Path(work), args.dxc)
        if args.dxc:
            shader_tests(Path(work), args.dxc)
