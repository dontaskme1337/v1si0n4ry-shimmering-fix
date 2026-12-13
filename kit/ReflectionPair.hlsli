#ifndef LARP_REFLECTION_PAIR_HLSLI
#define LARP_REFLECTION_PAIR_HLSLI

// Portable reconstruction of the extra operations in the supplied DXIL.
// Use the build's existing history texture in the native history branch.
// This header declares no bindings, uniforms, entry points or output resources.
struct LarpPairSample
{
    float3 previous;
    float weight;
};

LarpPairSample LarpPairNone()
{
    LarpPairSample s = { float3(0, 0, 0), 0.0f };
    return s;
}

float LarpPairWeight(float2 displacement, bool allowed)
{
    precise float d2 = displacement.x * displacement.x + displacement.y * displacement.y;
    return allowed ? 0.75f * saturate((6.25f - d2) * 0.25f) : 0.0f;
}

// Early path. projectedPx is in the same internal pixel coordinates as pixel.
LarpPairSample LarpPairEarly(Texture2D<float4> history, uint2 pixel,
                             float2 projectedPx, float nativeHistoryWeight)
{
    LarpPairSample s;
    s.weight = LarpPairWeight(projectedPx - float2(pixel), nativeHistoryWeight > 0.0f);
    s.previous = history.Load(int3(pixel, 0)).rgb;
    return s;
}

// Later path. Subtract the integer coordinates before conversion to float.
LarpPairSample LarpPairLate(Texture2D<float4> history, int2 pixel,
                            int2 historyPixel, int nativeHistoryCount)
{
    LarpPairSample s;
    s.weight = LarpPairWeight(float2(historyPixel - pixel), nativeHistoryCount >= 2);
    s.previous = history.Load(int3(pixel, 0)).rgb;
    return s;
}

// Call with the final native RGB immediately before its packing and output paths.
// Use split=false for Full. Keep the unmodified shader for Control.
float3 LarpPairResolve(float3 nativeRGB, LarpPairSample s,
                       uint x, uint internalWidth, bool split)
{
    precise float oldSum = (s.previous.r + s.previous.g) + s.previous.b;
    precise float newSum = (nativeRGB.r + nativeRGB.g) + nativeRGB.b;
    bool valid = s.weight > 0.0f && newSum > oldSum * 0.25f && newSum < oldSum * 4.0f;
    if (!valid) return nativeRGB;
    if (split)
    {
        uint middle = internalWidth >> 1;
        if (x < middle) return nativeRGB;
        if (x - middle < 4u) return float3(0.0f, newSum * 0.5f, newSum * 0.5f);
    }
    return mad(s.previous - nativeRGB, s.weight, nativeRGB);
}

#endif
