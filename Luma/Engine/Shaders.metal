#include <metal_stdlib>
using namespace metal;

// Luma's own photo pipeline. Every pass works on RGBA16Float textures, so a
// 10-bit Display P3 result keeps its headroom from capture to encode.

static inline float3 srgb_encode(float3 c) {
    c = max(c, float3(0.0f));
    return pow(c, float3(1.0f / 2.2f));
}

static inline float luma_of(float3 c) {
    return dot(c, float3(0.2126f, 0.7152f, 0.0722f));
}

// MARK: - Edge-aware denoise, one direction per pass

kernel void luma_denoise(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant float &sigmaRange [[buffer(0)]],
                         constant float &sigmaSpace [[buffer(1)]],
                         constant int &radius [[buffer(2)]],
                         constant int &dx [[buffer(3)]],
                         constant int &dy [[buffer(4)]],
                         uint2 gid [[thread_position_in_grid]])
{
    const uint width = src.get_width();
    const uint height = src.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    float4 center = src.read(gid);
    float centerLuma = luma_of(center.rgb);
    float3 sum = center.rgb;
    float weightSum = 1.0f;
    const float spaceDenom = max(2.0f * sigmaSpace * sigmaSpace, 0.0001f);
    const float rangeDenom = max(2.0f * sigmaRange * sigmaRange, 0.0001f);

    for (int i = 1; i <= radius; ++i) {
        for (int side = -1; side <= 1; side += 2) {
            int x = int(gid.x) + dx * i * side;
            int y = int(gid.y) + dy * i * side;
            if (x < 0 || y < 0 || x >= int(width) || y >= int(height)) { continue; }
            float4 sample = src.read(uint2(uint(x), uint(y)));
            float deltaLuma = luma_of(sample.rgb) - centerLuma;
            float rangeWeight = exp(-(deltaLuma * deltaLuma) / rangeDenom);
            float spaceWeight = exp(-float(i * i) / spaceDenom);
            float weight = max(rangeWeight * spaceWeight, 1e-4f);
            sum += sample.rgb * weight;
            weightSum += weight;
        }
    }

    dst.write(float4(sum / weightSum, center.a), gid);
}

// MARK: - Exposure fusion (Mertens-style weights, per pixel)

static inline float well_exposed(float3 linearColour) {
    float3 encoded = srgb_encode(linearColour);
    float luma = luma_of(encoded);
    float distance = luma - 0.5f;
    return exp(-(distance * distance) / (2.0f * 0.22f * 0.22f));
}

static inline float local_contrast(texture2d<float, access::read> img, uint2 gid) {
    uint width = img.get_width();
    uint height = img.get_height();
    uint xr = gid.x + 1 < width ? gid.x + 1 : gid.x;
    uint yd = gid.y + 1 < height ? gid.y + 1 : gid.y;
    float here = luma_of(srgb_encode(img.read(gid).rgb));
    float right = luma_of(srgb_encode(img.read(uint2(xr, gid.y)).rgb));
    float down = luma_of(srgb_encode(img.read(uint2(gid.x, yd)).rgb));
    return fabs(here - right) + fabs(here - down);
}

static inline float saturation_of(texture2d<float, access::read> img, uint2 gid) {
    float3 c = srgb_encode(img.read(gid).rgb);
    float mean = (c.r + c.g + c.b) / 3.0f;
    float variance = ((c.r - mean) * (c.r - mean) + (c.g - mean) * (c.g - mean) + (c.b - mean) * (c.b - mean)) / 3.0f;
    return sqrt(max(variance, 0.0f));
}

kernel void luma_fuse(texture2d<float, access::read> e0 [[texture(0)]],
                      texture2d<float, access::read> e1 [[texture(1)]],
                      texture2d<float, access::read> e2 [[texture(2)]],
                      texture2d<float, access::write> dst [[texture(3)]],
                      constant float &contrastPower [[buffer(0)]],
                      constant float &saturationPower [[buffer(1)]],
                      constant float &exposurePower [[buffer(2)]],
                      uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= e0.get_width() || gid.y >= e0.get_height()) { return; }

    float w0 = pow(max(local_contrast(e0, gid), 0.001f), contrastPower)
             * pow(max(saturation_of(e0, gid), 0.001f), saturationPower)
             * pow(max(well_exposed(e0.read(gid).rgb), 0.001f), exposurePower);
    float w1 = pow(max(local_contrast(e1, gid), 0.001f), contrastPower)
             * pow(max(saturation_of(e1, gid), 0.001f), saturationPower)
             * pow(max(well_exposed(e1.read(gid).rgb), 0.001f), exposurePower);
    float w2 = pow(max(local_contrast(e2, gid), 0.001f), contrastPower)
             * pow(max(saturation_of(e2, gid), 0.001f), saturationPower)
             * pow(max(well_exposed(e2.read(gid).rgb), 0.001f), exposurePower);

    float total = w0 + w1 + w2;
    if (total < 1e-5f) {
        // Never hand back a black frame: fall back to the middle exposure.
        dst.write(float4(e1.read(gid).rgb, 1.0f), gid);
        return;
    }
    float3 fused = (e0.read(gid).rgb * w0 + e1.read(gid).rgb * w1 + e2.read(gid).rgb * w2) / total;
    dst.write(float4(fused, 1.0f), gid);
}

// MARK: - Mean stack for the night set

kernel void luma_stack(texture2d<float, access::read> f0 [[texture(0)]],
                       texture2d<float, access::read> f1 [[texture(1)]],
                       texture2d<float, access::read> f2 [[texture(2)]],
                       texture2d<float, access::read> f3 [[texture(3)]],
                       texture2d<float, access::read> f4 [[texture(4)]],
                       texture2d<float, access::write> dst [[texture(5)]],
                       constant int &count [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= f0.get_width() || gid.y >= f0.get_height()) { return; }
    float3 sum = f0.read(gid).rgb;
    int used = 1;
    if (count > 1) { sum += f1.read(gid).rgb; used += 1; }
    if (count > 2) { sum += f2.read(gid).rgb; used += 1; }
    if (count > 3) { sum += f3.read(gid).rgb; used += 1; }
    if (count > 4) { sum += f4.read(gid).rgb; used += 1; }
    dst.write(float4(sum / float(used), 1.0f), gid);
}

// MARK: - Filmic tone map

kernel void luma_tonemap(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant float &exposure [[buffer(0)]],
                         constant float &contrast [[buffer(1)]],
                         constant float &shadowLift [[buffer(2)]],
                         constant float &whitePoint [[buffer(3)]],
                         uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= src.get_width() || gid.y >= src.get_height()) { return; }

    float3 linearColour = max(src.read(gid).rgb, 0.0f) * exposure / max(whitePoint, 0.08f);
    // A filmic shoulder: highlights roll off instead of clipping to white.
    float3 x = linearColour * 0.9f;
    float3 mapped = (x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f);
    mapped = clamp(mapped, 0.0f, 1.0f);

    float3 encoded = pow(mapped, float3(1.0f / 2.2f));
    encoded = clamp((encoded - 0.5f) * contrast + 0.5f, 0.0f, 1.0f);

    // Lift the shadows without lifting pure black to grey.
    float mask = 1.0f - smoothstep(0.0f, 0.55f, luma_of(encoded));
    encoded = clamp(encoded + shadowLift * 0.10f * mask, 0.0f, 1.0f);

    dst.write(float4(encoded, 1.0f), gid);
}

// MARK: - Multi-scale detail with an edge mask and a halo guard

kernel void luma_detail(texture2d<float, access::read> base [[texture(0)]],
                        texture2d<float, access::read> blurFine [[texture(1)]],
                        texture2d<float, access::read> blurCoarse [[texture(2)]],
                        texture2d<float, access::write> dst [[texture(3)]],
                        constant float &amount [[buffer(0)]],
                        constant float &micro [[buffer(1)]],
                        constant float &edgeThreshold [[buffer(2)]],
                        constant float &haloLimit [[buffer(3)]],
                        uint2 gid [[thread_position_in_grid]])
{
    const uint width = base.get_width();
    const uint height = base.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    float3 colour = base.read(gid).rgb;
    float3 fine = colour - blurFine.read(gid).rgb;
    float3 coarse = blurFine.read(gid).rgb - blurCoarse.read(gid).rgb;

    uint left = gid.x > 0 ? gid.x - 1 : gid.x;
    uint right = gid.x + 1 < width ? gid.x + 1 : gid.x;
    uint up = gid.y > 0 ? gid.y - 1 : gid.y;
    uint down = gid.y + 1 < height ? gid.y + 1 : gid.y;
    float gx = luma_of(base.read(uint2(right, gid.y)).rgb) - luma_of(base.read(uint2(left, gid.y)).rgb);
    float gy = luma_of(base.read(uint2(gid.x, down)).rgb) - luma_of(base.read(uint2(gid.x, up)).rgb);
    float gradient = sqrt(gx * gx + gy * gy);
    float mask = smoothstep(edgeThreshold, edgeThreshold * 3.0f, gradient);

    float3 delta = fine * amount * mask + coarse * micro * mask;

    // Do not push a pixel outside the local tonal range: that is what halos are.
    float3 low = min(colour, min(blurFine.read(gid).rgb, blurCoarse.read(gid).rgb));
    float3 high = max(colour, max(blurFine.read(gid).rgb, blurCoarse.read(gid).rgb));
    float3 guarded = clamp(delta, (low - colour) * haloLimit, (high - colour) * haloLimit);
    float3 result = clamp(colour + guarded, 0.0f, 1.0f);

    dst.write(float4(result, 1.0f), gid);
}
