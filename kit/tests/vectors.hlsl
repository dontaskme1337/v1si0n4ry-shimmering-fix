// The compiler can fold every case. A passing build writes a constant zero.
#include "../ReflectionPair.hlsli"
RWStructuredBuffer<uint> Result : register(u0);

[numthreads(1,1,1)]
void main()
{
    uint errors = 0;
    errors += LarpPairWeight(float2(0,0), false) != 0.0f;
    errors += LarpPairWeight(float2(0,0), true) != 0.75f;
    errors += LarpPairWeight(float2(1.5,0), true) != 0.75f;
    errors += LarpPairWeight(float2(-2,0), true) != 0.421875f;
    errors += LarpPairWeight(float2(1.5,2), true) != 0.0f;
    errors += LarpPairWeight(float2(0,5), true) != 0.0f;
    float3 n = float3(1,2,3);
    LarpPairSample s = { float3(3,2,1), 0.75f };
    float3 filtered = float3(2.5,2,1.5);
    float3 marker = float3(0,3,3);
    errors += any(LarpPairResolve(n, LarpPairNone(), 8, 16, false) != n);
    errors += any(LarpPairResolve(n, s, 0, 16, false) != filtered);
    errors += any(LarpPairResolve(n, s, 7, 17, true) != n);
    errors += any(LarpPairResolve(n, s, 8, 17, true) != marker);
    errors += any(LarpPairResolve(n, s, 11, 17, true) != marker);
    errors += any(LarpPairResolve(n, s, 12, 17, true) != filtered);
    errors += any(LarpPairResolve(n * 0.25, s, 8, 16, true) != n * 0.25);
    errors += any(LarpPairResolve(n * 4, s, 0, 16, false) != n * 4);
    s.weight = 0.0f;
    errors += any(LarpPairResolve(n, s, 8, 16, true) != n);
    Result[0] = errors;
}
