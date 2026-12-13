# Port the reflection filter to a changed build

The reference adds **one same-pixel history load per participating stage**. It attenuates both brightening and darkening. The two stages use different motion inputs and eligibility tests. Preserve both, along with the native output paths. The original measurements in [Pair-notes.txt](notes/Pair-notes.txt) explain why changing only the later stage might miss affected pixels. No measured improvement percentage is available.

## Choose the integration path

**For a new renderer**, skip the binary comparison. Start with [the filter integration steps](#add-the-filter). Locate a valid previous-frame color texture, the matching internal pixel coordinates, displacement and the native history confidence or count. The reference uses two passes. Match their roles in your renderer before deciding where to apply the blend. The numeric identifiers and descriptor offsets below are specific to the reference.

**For another build of the reference renderer**, compare the unmodified translations first.

## First compare the target

Get the unmodified translation for the same scene, GI mode and shader permutation. If the program IDs still match, use the directory layout in [README.md](README.md) and run the following command with the actual DXC executable. The example assumes one heap.

```text
python pair.py compare --target target-originals --heap 1000000 --dxc /path/to/dxc --report differences
```

A mismatch intentionally exits nonzero. Inspect the target disassembly and unified diffs in the fresh report directory. If the diff is empty but the container hash differs, review the container parts and host interface too. If IDs changed, dump the candidate programs individually with `dxc -dumpbin -Fc candidate.ll candidate.dxil` and locate each role from the data flow below. Confirm the resources in a capture. A similar name or thread count alone is insufficient.

For a translator integration, locate the compute translation or replacement-selection step before pipeline creation. Search the host code for `LARP_SHADER_REPLACE`, `shader replaced` and `.compute.dxil` if present. Keep the patch opt-in and specific to both verified program roles, title, interface and permutation. Use a distinct cache identity for each mode and translation revision. Preserve normal rendering if either stage is unsupported. No host tree was supplied, so host filenames and function names cannot be specified reliably.

## Reference interface

Both shaders use entry point `main`, shader model `cs_6_6`, DXIL 1.6, WaveSize 32, dynamically indexed resource heaps and two ByteAddressBuffer SRVs at `t252` and `t253` in space 1. The table shows SSA IDs from the supplied Control assembly. These are local labels, not stable registers or descriptor slots.

| Role | Early color | Later color |
| --- | --- | --- |
| Program | `34fb51b8a0312e82` | `71883e40620a567a` |
| Group size | 32 × 1 × 1 | 64 × 1 × 1, also uses 64-bit integers |
| Static space 0 | b0, 32 bytes, s0 and s1 | b0, 48 bytes, no static sampler |
| Current internal pixel | uint2(%16, %18), converted to (%19, %21) | int2(%101, %103) |
| Projected coordinate | float2(%726, %728) | int2(%5067, %5070) |
| Displacement | Projected minus current in float | Subtract integers, then convert the signed delta to float |
| Existing Texture2D<float4> | %2932, used by the native history gather | %5083, used by the native load at %5067, %5070 |
| Extra load | %2932 at %16, %18, mip 0 | %5083 at %101, %103, mip 0 |
| Eligibility | Native weight %3048 > 0 | Signed history count %5806 >= 2 |
| History branch and join | %2920 → %3085, zero defaults on %2919 | %5953 → %6011, zero defaults on %6010 and %5974 |
| Final native RGB | %3121, %3126, %3131 | %6087, %6092, %6097 |
| Width for Split | Float %42 converted to uint | Float %80 converted to uint |
| Unmodified assembly anchors | 3300, 3306, 3350, 3353–3376, 3446, 3460 | 6182, 6233, 6315, 6321–6344, 6412 |

**History lookup.** Reuse the existing handle. The reference reads the second component of b0 register 1 (%14 early, %21 later). With unsigned 32-bit arithmetic it adds 160 early or 256 later, shifts right by 5, shifts left by 2, then clamps the byte offset to 2147483584. It reads a word through t252 space 1 (%26 early, %35 later), reinterprets its bits as a descriptor index and clamps to heap size minus one. The annotated Texture2D handle is the resource to reuse. The native sampler and gather stay unchanged. These constants describe this translation only.

**Heap variants.** The 1,000,000-entry and 2,097,152-entry builds clamp indices at 999999 and 2097151. The assembly also contains different select constants (606783 versus 1703935) and differs elsewhere. Use each build's proper translation. Avoid generating one version by global constant substitution.

## Add the filter

If you control HLSL, include [ReflectionPair.hlsli](ReflectionPair.hlsli). If the host translator emits DXIL directly, emit the equivalent operations in its IR builder. The full assembly, searchable `%pair` names and unified diffs are provided for that route. Each block below is a separate insertion example. Replace the illustrative host variable names with the actual native inputs.

```hlsl
// Early stage. Initialize outside the native history branch.
LarpPairSample extra = LarpPairNone();
if (nativeEarlyHistoryBranch)
{
    // Keep native work, including the final history weight.
    extra = LarpPairEarly(historyTexture, pixel, projectedInternalPx, nativeWeight);
}
// Finish native RGB calculations. Keep all confidence and history updates.
float3 toPack = LarpPairResolve(nativeRGB, extra, pixel.x, internalWidth, split);
```

```hlsl
// Later stage. Only one incoming history path supplies the extra sample.
LarpPairSample extra = LarpPairNone();
if (nativeLateHistoryBranch)
{
    // Keep native work, including the selected integer history coordinate.
    extra = LarpPairLate(historyTexture, pixel, selectedHistoryPixel, historyCount);
}
// Use the final native color here, before choosing packed or direct output.
float3 toPack = LarpPairResolve(nativeRGB, extra, pixel.x, internalWidth, split);
```

1. **Keep the reads inside the native history paths.** Use the point value at the current pixel, mip 0. The projected coordinate controls attenuation only. Check bounds, resolution and history validity in a different engine. Use the zero default and skip the read when a camera cut or resize invalidates history.
2. **Carry RGB and weight through the join.** Set weight to zero if the stage condition fails. Otherwise use `0.75 * saturate((6.25 - dot(delta, delta)) * 0.25)`. Maximum weight holds through 1.5 internal pixels and reaches zero at 2.5. The shader does not test the captured zero/nonzero indicator.
3. **Filter immediately before packing.** Require positive weight and strictly `oldSum * 0.25 < nativeSum < oldSum * 4` using unweighted RGB sums in the existing color space. Evaluate each accepted channel with `mad(old - native, weight, native)`. Keep native RGB on rejection. Control bypasses the whole change.
4. **Update every relevant color path.** For early color, feed the selected floats into the RGB9E5 clamp and their reinterpreted bits into its exceptional-value tests. Preserve the packed store on %3212 and change the RGB inputs of both direct stores on %3223 and %3234. For late color, update the same packing inputs and the direct incoming values of %6186–%6188 from %6177. Preserve the packed incoming %6168, the native fourth channel %6189 and the destination selection %6190. The merged store uses %6197. Leave all independent metadata, counters, alpha handling and write masks in place.
5. **Use Split for diagnosis only.** Filter if eligible and x >= floor(internalWidth / 2). Eligible pixels in the first four columns on the right use (0, nativeSum / 2, nativeSum / 2). The marker may appear discontinuous. Later passes can mix both halves. Split still reads history on the left. Compare Full against Control for cost.

## Validate a reviewed port

- For edited assembly, run `./assemble reviewed.ll reviewed.dxil` using the helper in [README.md](README.md). Run `dxv -o=validated.dxil reviewed.dxil` and disassemble the result again. For a source integration, use the target's own translator and validator pipeline.
- Confirm the output interface, root signature, wave size, thread dimensions, uniformity of descriptor selection, barriers and store count remain correct. Each edited reference adds one static float texture load and no new descriptor handles. For the early stage that changes 7 loads to 8, with 24 texture stores. For the later stage it changes 18 to 19, with 2 texture stores.
- Record the actual target build revision, permutation, original and revised SHA-256, heap and short BLAKE3 ID for **each** program. With Python's blake3 package, print the IDs using the following snippet. Leave the reference manifest unchanged. A rebuilt port needs its own expected values and, if IDs change, the target loader's program names.

```python
import hashlib
from pathlib import Path
from blake3 import blake3

data = Path("validated.dxil").read_bytes()
print(hashlib.sha256(data).hexdigest(), blake3(data).hexdigest()[:16])
```

- Stage reviewed binaries in an isolated replacement directory using the target layout or select the port in the translator. Check the actual load log for both programs on one heap. The reference staging and log-check commands intentionally accept only the supplied identities.

## Visual acceptance

Keep GI Medium, output resolution, camera path, upscaler, render scale, sharpening, exposure where available, cache state, frame generation, TAA and motion blur constant. The newer preset defaults to RR Ultra Quality, 1968 × 1104 to 2560 × 1440. The original split launcher used external upscaling off. Run these as separate series. Verify feature activation and any fallback before comparing. The GI Ultra setting alone does not install an Ultra-specific tile shader.

Run Control → Full → Control. Use Split separately to confirm spatial eligibility. Hold the same lit floor patch for ten seconds, pan across it, stop, and repeat with a passing car. Watch for lost texture detail, dimming, trails and delayed settling. Capture matched frame sequences, preserve frame IDs and log the warmed frame times for Control and Full. Verify the effect returns on revert.

The original 1280 × 720 screen crop was approximately x 704–748, y 464–493. Relocate the same surface by scene content at other resolutions. The reported 73.4% describes a share of internal luma changes in the original sequence. It is not a reduction target. The original images and paired runtime logs were unavailable for this reconstruction.
