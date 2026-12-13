# v1si0n4ry Shimmering Fix developer guide

For a new renderer, start with [the portable HLSL helper](ReflectionPair.hlsli) and [the integration steps](PORTING.md#add-the-filter). The helper leaves resource bindings to the host shader.

**Reference implementation.** This kit reproduces the two compute shader replacements from the supplied LARP 1.2.4 RR Reflection Pass Trace test (NVIDIA Wave32). The user observed reduced floor shimmer. The visual effect and cost on any other build remain untested.

| What you have | What to use |
| --- | --- |
| The target's unmodified shaders with the same program IDs | Compare the files below. Stage an isolated overlay if they match and the runtime is compatible. |
| A changed translation, different program IDs, or a source tree | Read [PORTING.md](PORTING.md). Use the shader data flow, exact assembly and [ReflectionPair.hlsli](ReflectionPair.hlsli) to port the change. |
| Only this package | Reproduce all 12 binaries from four controls. No game, GPU, cache, save or original conversation is needed for the offline rebuild. |
| The original working trace setup | The supplied launchers and [original instructions](notes/Pair-Settings.txt) are included. Review their local drive and profile defaults first. |

The kit includes complete **translated DXIL assembly** and a new HLSL implementation of the extra filter. It does not contain the original game's high-level shader source or LARP's translator. The HLSL helper requires integration into the host shader. It is not a standalone replacement.

## Check the package

Run commands from this directory with Python 3.10 or later. On Windows, use `py -3` in place of `python` if needed.

```text
python pair.py verify
python tests/check.py
```

These checks use the Python standard library. To recompute the short loader IDs as well, install `blake3==1.0.12` in your Python environment and run `python pair.py verify --blake3`. Keep `pair-shaders/files.csv` in its original byte format. Its SHA-256 is pinned in the script.

## Use a compatible build

1. Obtain the target's **unmodified** compute DXIL from its translation or original shader export, with replacements disabled. An override folder can contain other people's fixes. The supplied controls only prove the reference case. Comparing the kit to itself cannot establish compatibility with another build.
2. Place the exports in a new directory using this layout. Use the actual heap size selected by the target. For a single heap, supply only its two files and use `--heap 1000000` or `--heap 2097152` on both commands. The larger heap always uses its subfolder.

```text
target-originals/
  34fb51b8a0312e82.compute.dxil
  71883e40620a567a.compute.dxil
  heap-2097152/
    34fb51b8a0312e82.compute.dxil
    71883e40620a567a.compute.dxil
```

3. Compare the controls. Independently confirm the same compute replacement API, Wave32 support, heap selection, history resources, root signature and output conventions. Confirm no dependency on extra per-program interface overrides. If either shader differs, follow [the changed-build procedure](PORTING.md).
4. Stage each mode into a **new folder outside the inputs**. Substitute the current replacement directory for `existing-overrides`. Omit `--base existing-overrides` only if a pair-only overlay is appropriate.

```text
python pair.py compare --target target-originals
python pair.py stage --target target-originals --base existing-overrides --mode Control --out compare/control
python pair.py stage --target target-originals --base existing-overrides --mode Full --out compare/full
python pair.py stage --target target-originals --base existing-overrides --mode Split --out compare/split
```

The staging tool preserves unrelated DXIL, views and interface files from the root, `heap-2097152`, `nvidia-od` and `nvidia-od/heap-2097152`. It omits old overrides for the two compute IDs in those locations, including their sidecars. It writes the selected pair at the root and/or under `heap-2097152`, following the supplied launcher's convention. It leaves the base and target untouched. An output missing its required heap is unsuitable for a runtime that may switch heaps.

5. In a **fresh PowerShell window**, point a compatible LARP process at just one staged directory, then run that build's usual launch command in the same window. For example, to test Full, use the following session variables.

```powershell
$env:LARP_SHADER_REPLACE = (Resolve-Path .\compare\full).Path
$env:LARP_WARM_MANIFEST = 'off'
```

A launcher that resets `LARP_*` can override these settings. In that case select the staged folder in its process setup. The original `Pair-Settings.ps1` and `Test-Pair.ps1` manage their **own** overlays and are intended for the trace setup. Close the temporary shell to revert. Leave the normal cache, saves and launcher unchanged.

6. On a build with the original logging format, check raw logs from one run. Substitute the actual mode, heap and log paths. Include the separate error log if the launcher creates one.

```text
python pair.py check-log --mode Full --heap 1000000 play.log play.log.err
```

The check requires both `shader replaced` events, stage `compute`, expected program hashes and their matching 16-hex BLAKE3 prefixes. A refusal, mixed heap, missing load or unexpected digest fails. This parser checks the supplied binaries only. Inspect graphics settings and any reconstruction fallback separately. Run the [visual checks](PORTING.md#visual-acceptance) before judging the result.

## Rebuild all 12 reference shaders

Use the [Microsoft DirectX Shader Compiler release v1.10.2611](https://github.com/microsoft/DirectXShaderCompiler/releases/tag/v1.10.2611). Keep its bin, library and include folders together. The release archives are external dependencies. These are the SHA-256 values of the archives inspected for this kit.

| Platform | Archive | SHA-256 |
| --- | --- | --- |
| Linux x86-64 | `linux_dxc_2026_11_25.x86_x64.tar.gz` | `71ee050836a94a9086dd8dfae37c7aa82e7bec55743f4601c3c38d6fb648f005` |
| Windows x64 | `dxc_2026_11_26.zip` | `c3a3a2ae487b80907671eb2b141749a875fe316f50de228d1bf20eb96374f113` |

### Linux x86-64

Tested with GCC 14.2, Python 3.12.14 and libdxcompiler 1.10.2611.19. Replace the first line with your extracted SDK location. Use a fresh output directory for each build.

```bash
SDK=/absolute/path/to/extracted-dxc
g++ -std=c++17 -I"$SDK/include" assemble.cpp -L"$SDK/lib" -Wl,-rpath,"$SDK/lib" -ldxcompiler -o assemble
python pair.py rebuild --dxc "$SDK/bin/dxc" --assembler ./assemble --out rebuilt
python tests/check.py --dxc "$SDK/bin/dxc"
diff -qr pair-shaders rebuilt
```

### Windows x64

Use Visual Studio's x64 Developer PowerShell with C++17 and the Windows SDK installed. The release directory layout was checked. The commands below have not been executed on Windows.

```powershell
$SDK = 'C:\Tools\dxc-1.10.2611'
$env:Path = "$SDK\bin\x64;$env:Path"
cl.exe /nologo /std:c++17 /EHsc "/I$SDK\inc" assemble.cpp /Fe:assemble.exe /link "/LIBPATH:$SDK\lib\x64" dxcompiler.lib
py -3 pair.py rebuild --dxc "$SDK\bin\x64\dxc.exe" --assembler .\assemble.exe --out rebuilt
py -3 tests\check.py --dxc "$SDK\bin\x64\dxc.exe"
```

**What the rebuild proves.** The script starts from the four Control binaries. It disassembles each with `dxc -dumpbin`, applies the supplied Full and Split diffs independently with exact hunk checks, assembles each module via `IDxcAssembler::AssembleToContainer`, validates it via `IDxcValidator::Validate`, then compares each output's SHA-256 to the original manifest. It also round-trips the four unedited controls. The eight prebuilt edited shaders and the IR snapshots are unnecessary to that process. The output manifest is copied last. Discard incomplete outputs after an error.

If the compiler prints the assembly differently, check the DXC version and line endings. Avoid fuzzy patching. To assemble one editable snapshot or a reviewed port, run the helper with a fresh output name, for example `./assemble ir/1000000/34fb51b8a0312e82.full.ll early.dxil`. For an independent check use `dxv -o=checked.dxil early.dxil` from the SDK. Review and diff any intentional new translation separately from the reference.

## Contents and provenance

- `ir/<heap>/<program>.<mode>.ll` contains 12 readable assembly modules. Control comes from DXC disassembly. Full and Split are reconstructed by applying the original diffs to Control. Their header comments identify the input hash.
- `pair-shaders/`, `patches/`, original launchers and `notes/` came from the two user-supplied ZIPs. The launcher files retain their original paths and test assumptions. No launcher is needed for the portable workflow.
- `pair.py`, `assemble.cpp`, `ReflectionPair.hlsli`, `tests/` and the guides are new. [Verification results](VERIFICATION.txt) describe the checks actually run. Test shaders use synthetic bindings and must stay outside the replacement directory.
- `LARP-Medium-Pair.zip` SHA-256 is `8a01f0c61ff39cf67a5e80c22f6bea318a0d90af9709ab6383c8f8698a3c6498`.
- `LARP-Pair-Settings.zip` SHA-256 is `eec26ecc8a6ede0b61c63a1f9ae2695049c249cac4ef081d674d9415fa07ea6e`.
