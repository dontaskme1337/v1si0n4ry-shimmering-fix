# v1si0n4ry Shimmering Fix

**Reflection filter and developer guide · 13 December 2026**

Open **START-HERE.html** for the complete offline guide. All project files are included in this folder. The original conversation, ZIP attachments and online handoff are unnecessary.

The filter blends current reflection color with the previous frame at the same pixel. The effect fades as motion increases and skips large brightness changes.

**For another renderer**, adapt the [HLSL helper](ReflectionPair.hlsli) to your own history textures and output paths. The 12 compiled DXIL files and launchers are reference implementations for LARP 1.2.4 RR on NVIDIA Wave32. Other builds need a compatibility check or a source port.

| Goal | Start here |
| --- | --- |
| Understand the shimmer and the findings | [Investigation and capture analysis](HANDOFF.md) |
| Use the supplied binaries with a compatible build | [Build and deployment instructions](README.md) |
| Adapt the filter to a changed shader | [Porting guide](PORTING.md) and [HLSL helper](ReflectionPair.hlsli) |
| Inspect the reference results | [Verification log](VERIFICATION.txt) and [loader hashes](pair-shaders/files.csv) |

## Check or rebuild

Extract the entire ZIP into a new folder. Open a terminal there. With Python 3.10 or later, the first command verifies the package checksums and runs offline tests. It requires no downloads, GPU or game. Keep an unmodified copy for reference.

```text
python build.py
```

**Recompilation is optional.** All 12 prebuilt files are under `pair-shaders/`. For a full rebuild, use a C++17 compiler and an extracted Microsoft DXC v1.10.2611 SDK. The developer tools are external. The build instructions below include official links and checksums. Supply the actual SDK directory in one of these commands.

```powershell
# Windows x64 Developer PowerShell
py -3 build.py --sdk "C:\Tools\dxc-1.10.2611"
```

```bash
# Linux x86-64 with g++
python3 build.py --sdk /opt/dxc-1.10.2611
```

A successful build creates `rebuilt/`. Use `--out another-folder` for subsequent builds. The script compiles the helper, tests the HLSL, rebuilds from the controls and diffs, and compares all output bytes. It never launches the game or installs files into a target build.

**Before using replacements**, compare the target's unmodified shaders and verify its runtime interface. The reference rebuild passed on Linux. Windows execution and a second target build remain untested. Original screenshots, game assets and the LARP executable are outside this package.
