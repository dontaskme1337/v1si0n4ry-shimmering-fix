# v1si0n4ry Shimmering Fix

This experimental filter targets shimmering reflections. It blends each pixel with its color from the previous frame, reduces the blend as motion increases, and skips abrupt brightness changes.

**[Download the standalone kit](v1si0n4ry-shimmering-fix.zip?raw=1)** and open `START-HERE.html` after extracting it.

For other renderers, start with the [HLSL filter](kit/ReflectionPair.hlsli) and [porting guide](kit/PORTING.md). The prebuilt shaders and launchers target **LARP 1.2.4 RR on NVIDIA Wave32**. Check compatibility before using them on another build.

[Quick start](kit/START-HERE.md) · [Build instructions](kit/README.md) · [Investigation and results](kit/HANDOFF.md)
