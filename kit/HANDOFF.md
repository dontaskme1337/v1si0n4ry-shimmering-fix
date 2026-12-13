# Shimmering reflections investigation and developer handoff

**13 December 2026 · LARP 1.2.4 RR Reflection Pass Trace · NVIDIA Wave32**

**Shimmering on the reflective floor decreased in the user’s testing.** The latest supplied implementation filters reflection color in two compute shaders. Preserve this pair as the working candidate. The next step is to reproduce the improvement against the original shaders at fixed settings and check whether moving reflections leave trails. The exact successful preset, magnitude of improvement and residual shimmer remain unverified.

## Files to start from

**For another build**, start with [README.md](README.md) to compare the unmodified shaders. [PORTING.md](PORTING.md) maps history textures, pixel coordinates, branch conditions and color writes for each stage. The assembly and tests in this folder cover both heap sizes.

All 24 original files from the two input archives are included here. `LARP-Medium-Pair.zip` supplied the compiled DXIL, assembly diffs, manifest, [capture analysis](notes/Pair-notes.txt) and `Test-Pair` launcher. `LARP-Pair-Settings.zip` added a [launcher with fixed settings](notes/Pair-Settings.txt) using the same binaries.

**Rebuild verified for all 12 binaries.** A clean Linux x86-64 build started with only the four unmodified DXIL files, the supplied patches and the manifest as shader inputs. Microsoft DXC v1.10.2611 reassembled and validated both programs at both heap sizes in Control, Full and Split. Every output matched the original byte for byte. All 12 BLAKE3 loader IDs also matched. See `VERIFICATION.txt` inside the kit.

## Porting to another build

**First compare the target’s unmodified translations.** Export both compute shaders with replacements disabled. Follow the folder layout in `README.md` and run `python pair.py compare --target target-originals` from the extracted kit. For a build supporting a single heap, add `--heap 1000000` or `--heap 2097152`. Comparing against the kit’s own controls verifies only the reference build.

**If both match**, confirm the runtime uses compatible bindings, heap selection and Wave32. Use `pair.py stage` to create a separate replacement directory for each mode and `pair.py check-log` to check both shader loads. Preserve unrelated replacements with `--base`. The loader check cannot establish visual quality.

**If either differs**, add `--dxc` with the compiler path and `--report` with a fresh folder to the comparison command. Inspect the target IR and diffs. Use `ReflectionPair.hlsli` for a source integration or reproduce the operations in the target translator. Follow the native history branch and update both the packed and direct color outputs. The kit refuses to stage mismatched binaries.

**Remaining validation.** The new HLSL helper passed four compile tests and constant-folded edge cases. Its test harness uses synthetic bindings. Windows execution, performance, and visual behavior on a second build remain untested. The kit contains translated DXIL and the reconstructed filter. Original game shader source and host translator code were unavailable.

## How the investigation reached the shader pair

**1. The early input separated two paths.** The GI Medium capture spans frames 5841–5852, giving 11 transitions on a 171 × 125 grid. The recovered previous history matched the preceding frame’s `follow2-out-5` bit for bit. The analysis used zero versus nonzero in `early-in-11` as a proxy for the path taken. Zero could still produce a bright reflection.

**2. The later shader could only affect part of the observed behavior.** All 190,297 nonzero observations retained the early color through the last recorded history. Changes at the `7188` color stage occurred only in the zero group. This explains why the experiment broadened to both stages. A later-stage change alone would miss color carried through from the early stage.

**3. The earlier single-shader test had a settings boundary.** According to `Pair-notes.txt`, the December 13 Test and Control reports confirmed the intended `71883e40620a567a` replacements on a 1,000,000-entry heap. The visual observation preceded the first external upscaler activation at 00:33:36 UTC during Test. Settings changed afterward. Keep that observation separate from any later Ray Reconstruction comparison.

**4. The paired experiment started from the original translations.** It omitted both the previous neighborhood blend and the early weight cap. The first launcher defaulted to Split with external upscaling off. The later launcher defaults to Full with Ray Reconstruction (RR). Comparing these defaults changes two variables at once. The user reports reduced shimmer at this stage, but no paired run report identifies the winning configuration.

## What the captures measured

| Evidence from Pair-notes.txt | Measurement | Interpretation |
| --- | --- | --- |
| Shaded floor | 14,919 of 26,840 pixel transitions switched input state (55.6%). | Switching occurred frequently in this short sequence. |
| Final recorded history | Switches accounted for 73.4% of summed absolute luma changes on the floor and 52.4% across the crop. | Internal brightness variation was concentrated at switches in the floor region. |
| Direction of change on the floor | Mean signed increments were +0.662 entering zero and −0.962 leaving zero. | The candidate damps both rises and falls. |
| Displayed image | Four screen captures yielded three adjacent pairs. Switching and nonswitching groups both averaged about 0.73 levels of absolute 8-bit luma change. | The available screen samples did not distinguish the groups. Reconstruction can mix neighboring pixels. |

**73.4% is a share of internal brightness variation.** It cannot quantify how much visible shimmer the patch removed. The analysis unpacked RGB9E5 and used RGB weights 0.2126, 0.7152 and 0.0722. Screen comparisons used the nearest internal position for each display pixel.

**Capture location.** In the original 1280 × 720 screen captures, inspect approximately x = 704–748 and y = 464–493 with the documented 14-pixel side margin. The four images, raw maps and paired runtime logs were absent from the archives. These measurements come from the supplied notes. Preserve the original frame IDs when the images are recovered.

## What changed in the shaders

Both edits add one point load from the existing history texture at the current pixel inside the history branch. Each shader computes its native color first, then blends eligible RGB toward the previous color before packing. The displacement controls the blend strength. The added sample stays at the same pixel even when the reflected object moves.

| Compute program | Eligibility condition | Full diff anchors in control assembly |
| --- | --- | --- |
| `34fb51b8a0312e82` · early | Native history weight greater than zero | Around lines 3300 and 3350 |
| `71883e40620a567a` · later | History count at least two | Around lines 6182 and 6315 |

```text
d2 = dx*dx + dy*dy                         // internal pixels squared
w = 0.75 * clamp((6.25 - d2) / 4, 0, 1)
eligible = stageAllowsHistory && w > 0
           && 0.25 * sum(oldRGB) < sum(nativeRGB)
           && sum(nativeRGB) < 4 * sum(oldRGB)
outputRGB = eligible ? nativeRGB + w * (oldRGB - nativeRGB) : nativeRGB
```

The previous color contributes up to 75% through 1.5 internal pixels of displacement, falling to zero at 2.5 pixels. The brightness gate uses unweighted RGB sums and strict bounds. Neither shader explicitly detects a path switch. The edits preserve history metadata, descriptor layout and write count. The leading risk is a moving reflection leaving stale color on a stationary floor. Also check for brightness shifts and fine detail loss.

## Reproduce the comparison

For the original trace setup, point `Pair-Settings.cmd` at the working Reflection Pass Trace directory with `-TraceSource` or place the two launcher pairs and `pair-shaders` beside `Test-Medium.cmd` in that directory. It must contain `target\diag\larp.exe`. Check the machine-specific G drive defaults in `Pair-Settings.ps1` and the [settings notes](notes/Pair-Settings.txt). Reuse the existing cache and pipeline blobs. No rebuild or cache reset is required for this comparison.

Run these from PowerShell one at a time, exiting normally between launches. This proposed comparison holds RR and GI Medium fixed.

```powershell
.\Pair-Settings.cmd -CheckOnly
.\Pair-Settings.cmd -Mode Control -GI Medium -Upscaler RR
.\Pair-Settings.cmd -Mode Split   -GI Medium -Upscaler RR
.\Pair-Settings.cmd -Mode Full    -GI Medium -Upscaler RR
.\Pair-Settings.cmd -Mode Control -GI Medium -Upscaler RR
```

**Control** loads both originals. **Split** keeps native calculations on the left and filters eligible pixels on the right. A four-internal-pixel cyan strip just right of center marks eligible pixels and may appear broken or disappear after later processing. **Full** filters across the frame without the marker. Split still performs extra reads on the left and later passes can mix both sides. Use Control versus Full for timing.

**Keep the conditions fixed.** Output is 2560 × 1440 with Ultra Quality render scale, sharpening off, TAA 0, motion blur off and frame generation off. RR and DLSS expect 1968 × 1104 input. Repeat the series with `-Upscaler Off` to approximate the original launcher conditions, then with `-Upscaler DLSS` if needed. Internal reconstruction may remain active with Off. GI Ultra changes only the game setting and excludes the separate Ultra tile experiment.

**Judge the same lit patch.** Hold still for ten seconds, pan slowly across center, stop and watch the reflection settle. Repeat with a passing car. Record sparkle, brightness, texture detail, trailing edges and recovery after motion stops. Keep F10 closed. F8 and F11 are optional. Each launch copies probe settings, saves and storage into a new directory. Progress stays in that copy. Resume normal play through the usual launcher.

## Verify the run before judging the fix

Collect `preset-*.txt` from `G:\LARP124-RR-ShadowProbe\pair-checks` or the configured probe root. The older launcher writes `pair-*.txt`. Check that both programs loaded the expected hashes on one heap size. The following loader IDs come from `files.csv`.

| Mode | Heap entries | Early 34fb | Later 7188 |
| --- | --- | --- | --- |
| Control | 1,000,000 | `9daa09bb1db92ca7` | `463ff687a943c8ec` |
| Split | 1,000,000 | `e2f827978ff56d1a` | `6581ba5aac2960f1` |
| Full | 1,000,000 | `70f9ec406fe0fe97` | `5603a49e7efa741b` |
| Control | 2,097,152 | `33448cd5f4124694` | `f80678b64b206c89` |
| Split | 2,097,152 | `f3f27e2620cd55ec` | `a31c355979cc88a8` |
| Full | 2,097,152 | `f1a232774fd5bff2` | `d43f65df10b56a69` |

A confirmed shader load can coexist with an invalid comparison. Check startup and applied settings, requested feature, dimensions, RR evaluation and any fallback or mid-run change. The settings launcher returns code 2 if the game exited successfully but verification failed. A clean report establishes the configuration. Only visual evidence establishes the improvement.

## Next engineering decisions

**If Full repeatedly improves on Control**, preserve the exact preset, reports and matched still–pan–stop sequence. Compare warmed frame times separately. If trails appear, test a lower maximum history weight while keeping the gates fixed. Compare one shader at a time in a separate build to identify each stage’s contribution. The packaged modes always select a pair.

**If the result does not repeat**, confirm the preset and heap first, then trace the same floor pixels through the early input, later color, final history and displayed image. Record the first pass that diverges. The earlier Neptune memory probe has no documented resource match to these shaders. Revisit descriptor overlap only if a capture identifies the relevant binding, overlapping live ranges and an incorrect read.

