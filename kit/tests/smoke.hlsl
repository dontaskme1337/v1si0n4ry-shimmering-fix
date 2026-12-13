// Synthetic compile harness only. These registers are local to the test.
#include "../ReflectionPair.hlsli"
Texture2D<float4> History : register(t0);
RWTexture2D<float4> Output : register(u0);
cbuffer Inputs : register(b0)
{
    float2 Projected;
    float Weight;
    int Count;
    int2 HistoryPixel;
    uint Width;
    uint HasHistory;
};

#if EARLY
[numthreads(32, 1, 1)]
#else
[numthreads(64, 1, 1)]
#endif
[WaveSize(32)]
void main(uint3 tid : SV_DispatchThreadID)
{
    uint2 pixel = tid.xy;
    LarpPairSample sampleData = LarpPairNone();
    if (HasHistory)
    {
#if EARLY
        sampleData = LarpPairEarly(History, pixel, Projected, Weight);
#else
        sampleData = LarpPairLate(History, int2(pixel), HistoryPixel, Count);
#endif
    }
    Output[pixel] = float4(LarpPairResolve(float3(1,2,3), sampleData, pixel.x, Width, SPLIT), 0);
}
