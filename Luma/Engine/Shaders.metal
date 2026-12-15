#include <metal_stdlib>
using namespace metal;

// Luma's own photo pipeline. Every pass works on RGBA16Float textures, so a
// 10-bit Display P3 result keeps its headroom from capture to encode.

constexpr sampler lumaLinear(coord::normalized, filter::linear, address::clamp_to_edge);

static inline float luma_of(float3 c) {
    return dot(c, float3(0.2126f, 0.7152f, 0.0722f));
}

// MARK: - Bayer demosaic (Hamilton-Adams green + colour difference)

// 0 = RGGB, 1 = BGGR, 2 = GRBG, 3 = GBRG.
static inline int luma_color_at(int x, int y, int cfa) {
    int px = x & 1;
    int py = y & 1;
    if (cfa == 0) { return (px == 0 && py == 0) ? 0 : ((px == 1 && py == 1) ? 2 : 1); }
    if (cfa == 1) { return (px == 0 && py == 0) ? 2 : ((px == 1 && py == 1) ? 0 : 1); }
    if (cfa == 2) { return (px == 0 && py == 0) ? 1 : ((px == 1 && py == 1) ? 1 : ((px == 1 && py == 0) ? 0 : 2)); }
    return (px == 0 && py == 0) ? 1 : ((px == 1 && py == 1) ? 1 : ((px == 1 && py == 0) ? 2 : 0));
}

static inline float luma_raw_at(texture2d<uint, access::read> raw,
                                texture2d<float, access::sample> bias,
                                int x, int y,
                                uint width, uint height,
                                int cfa, float4 black, float white, float biasStrength)
{
    int cx = clamp(x, 0, int(width) - 1);
    int cy = clamp(y, 0, int(height) - 1);
    float value = float(raw.read(uint2(uint(cx), uint(cy))).r);
    float2 uv = (float2(float(cx), float(cy)) + 0.5f) / float2(float(width), float(height));
    float biasValue = bias.sample(lumaLinear, uv).r * biasStrength;
    value = max(value - biasValue, 0.0f);
    int color = luma_color_at(cx, cy, cfa);
    float blackLevel = color == 0 ? black.r : (color == 1 ? black.g : black.b);
    float span = max(white - blackLevel, 1.0f);
    return clamp((value - blackLevel) / span, 0.0f, 1.0f);
}

// Hamilton-Adams edge-directed green at a red or blue site (5x5). `tune.x` is
// the weight of the gradient correction (0 = bilinear green, 1 = full), `tune.y`
// selects the smaller-gradient axis (0 = average both), `tune.z` clamps the
// result to the range of the four raw green neighbours.
static inline float luma_green_at(texture2d<uint, access::read> raw,
                                  texture2d<float, access::sample> bias,
                                  int x, int y,
                                  uint width, uint height,
                                  int cfa, float4 black, float white, float biasStrength,
                                  float4 tune)
{
    #define RAW_OFF(dx, dy) luma_raw_at(raw, bias, x + (dx), y + (dy), width, height, cfa, black, white, biasStrength)
    float c = RAW_OFF(0, 0);
    float gl = RAW_OFF(-1, 0), gr = RAW_OFF(1, 0);
    float gu = RAW_OFF(0, -1), gd = RAW_OFF(0, 1);
    float lapH = 2.0f * c - RAW_OFF(-2, 0) - RAW_OFF(2, 0);
    float lapV = 2.0f * c - RAW_OFF(0, -2) - RAW_OFF(0, 2);
    #undef RAW_OFF
    float gH = 0.5f * (gl + gr) + 0.25f * tune.x * lapH;
    float gV = 0.5f * (gu + gd) + 0.25f * tune.x * lapV;
    float dH = fabs(gl - gr) + fabs(lapH);
    float dV = fabs(gu - gd) + fabs(lapV);
    float g = mix(0.5f * (gH + gV), dH < dV ? gH : gV, clamp(tune.y, 0.0f, 1.0f));
    if (tune.z > 0.5f) {
        g = clamp(g, min(min(gl, gr), min(gu, gd)), max(max(gl, gr), max(gu, gd)));
    }
    return g;
}

kernel void luma_demosaic(texture2d<uint, access::read> raw [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          texture2d<float, access::sample> bias [[texture(2)]],
                          constant int &cfa [[buffer(0)]],
                          constant float4 &black [[buffer(1)]],
                          constant float &white [[buffer(2)]],
                          constant float3 &wb [[buffer(3)]],
                          constant float &biasStrength [[buffer(4)]],
                          constant float3x3 &cameraToP3 [[buffer(5)]],
                          constant float4 &tune [[buffer(6)]],
                          uint2 gid [[thread_position_in_grid]])
{
    const uint width = raw.get_width();
    const uint height = raw.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    int x = int(gid.x);
    int y = int(gid.y);
    int color = luma_color_at(x, y, cfa);
    #define RAW_AT(dx, dy) luma_raw_at(raw, bias, x + (dx), y + (dy), width, height, cfa, black, white, biasStrength)
    #define GREEN_AT(dx, dy) luma_green_at(raw, bias, x + (dx), y + (dy), width, height, cfa, black, white, biasStrength, tune)

    float center = RAW_AT(0, 0);
    float3 rgb;

    if (color == 0 || color == 2) {
        // Red or blue site: green from both axes, edge-directed; the opposite
        // colour from the four diagonal colour differences (other - green).
        // A gradient step makes one or two diagonals cross the edge and carry
        // a fringe; dropping the lowest and highest difference keeps the
        // middle pair, so a neutral edge stays neutral (trimmed colour gradient).
        float green = GREEN_AT(0, 0);
        float d0 = RAW_AT(-1, -1) - GREEN_AT(-1, -1);
        float d1 = RAW_AT(1, -1) - GREEN_AT(1, -1);
        float d2 = RAW_AT(-1, 1) - GREEN_AT(-1, 1);
        float d3 = RAW_AT(1, 1) - GREEN_AT(1, 1);
        float dLo = min(min(d0, d1), min(d2, d3));
        float dHi = max(max(d0, d1), max(d2, d3));
        float opposite = green + 0.5f * (d0 + d1 + d2 + d3 - dLo - dHi);
        rgb = color == 0 ? float3(center, green, opposite) : float3(opposite, green, center);
    } else {
        // Green site: one colour lies left/right, the other up/down. Each is
        // the centre green plus the colour difference at those neighbours,
        // weighted by how close each neighbour green is to the centre green.
        // A neighbour on the far side of an edge gets little weight, which
        // stops a neutral edge from picking up colour; flat areas and smooth
        // gradients keep an even two-neighbour average.
        bool redHorizontal = luma_color_at(x + 1, y, cfa) == 0;
        float gL = GREEN_AT(-1, 0), gR = GREEN_AT(1, 0);
        float gU = GREEN_AT(0, -1), gD = GREEN_AT(0, 1);
        float wL = 1.0f / (fabs(gL - center) + 0.01f);
        float wR = 1.0f / (fabs(gR - center) + 0.01f);
        float wU = 1.0f / (fabs(gU - center) + 0.01f);
        float wD = 1.0f / (fabs(gD - center) + 0.01f);
        float cL = RAW_AT(-1, 0) - gL;
        float cR = RAW_AT(1, 0) - gR;
        float cU = RAW_AT(0, -1) - gU;
        float cD = RAW_AT(0, 1) - gD;
        float horizontal = center + (cL * wL + cR * wR) / (wL + wR);
        float vertical = center + (cU * wU + cD * wD) / (wU + wD);
        rgb = redHorizontal ? float3(horizontal, center, vertical) : float3(vertical, center, horizontal);
    }

    #undef RAW_AT
    #undef GREEN_AT

    // White balance first, then the DNG colour matrix: camera native RGB to
    // linear Display P3. Without this the own path would be the wrong colour.
    rgb = max(rgb, 0.0f) * wb;
    rgb = max(cameraToP3 * rgb, 0.0f);
    dst.write(float4(rgb, 1.0f), gid);
}

// MARK: - Flat-field correction

kernel void luma_flat_field(texture2d<float, access::read> src [[texture(0)]],
                            texture2d<float, access::write> dst [[texture(1)]],
                            texture2d<float, access::sample> gain [[texture(2)]],
                            constant float3 &colorGain [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]])
{
    const uint width = src.get_width();
    const uint height = src.get_height();
    if (gid.x >= width || gid.y >= height) { return; }
    float2 uv = (float2(float(gid.x), float(gid.y)) + 0.5f) / float2(float(width), float(height));
    float g = clamp(gain.sample(lumaLinear, uv).r, 0.25f, 4.0f);
    float4 colour = src.read(gid);
    dst.write(float4(colour.rgb * g * colorGain, colour.a), gid);
}

// MARK: - Edge-aware denoise, one direction per pass

kernel void luma_denoise(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant float &sigmaRange [[buffer(0)]],
                         constant float &sigmaSpace [[buffer(1)]],
                         constant int &radius [[buffer(2)]],
                         constant int &dx [[buffer(3)]],
                         constant int &dy [[buffer(4)]],
                         constant float &starProtect [[buffer(5)]],
                         uint2 gid [[thread_position_in_grid]])
{
    const uint width = src.get_width();
    const uint height = src.get_height();
    if (gid.x >= width || gid.y >= height) { return; }

    float4 center = src.read(gid);
    float centerLuma = luma_of(center.rgb);

    // A star is a local maximum. Protect it so the filter does not erase it.
    float localMax = centerLuma;
    for (int oy = -1; oy <= 1; ++oy) {
        for (int ox = -1; ox <= 1; ++ox) {
            int sx = clamp(int(gid.x) + ox, 0, int(width) - 1);
            int sy = clamp(int(gid.y) + oy, 0, int(height) - 1);
            localMax = max(localMax, luma_of(src.read(uint2(uint(sx), uint(sy))).rgb));
        }
    }
    float isPeak = centerLuma >= localMax - 1e-4f ? 1.0f : 0.0f;
    float protect = 1.0f - clamp(starProtect, 0.0f, 1.0f) * isPeak;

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
            float weight = max(rangeWeight * spaceWeight, 1e-4f) * protect;
            sum += sample.rgb * weight;
            weightSum += weight;
        }
    }

    dst.write(float4(sum / weightSum, center.a), gid);
}

// MARK: - Exposure fusion (exposure-normalised radiance, validity weights)

// Weight of one frame's pixel in `luma_fuse`: the raw frame luma opens the
// shadow gate as (luma / shadowHigh)^shadowPower, and the raw max channel
// closes the highlight gate smoothly from highlightLow to highlightHigh so a
// clipped frame gets no weight. The blend itself uses gain-normalised frames.
static inline float luma_fuse_weight(float3 raw,
                                     float shadowHigh, float shadowPower,
                                     float highlightLow, float highlightHigh)
{
    float rawLuma = max(luma_of(raw), 0.0f);
    float maxChannel = max(raw.r, max(raw.g, raw.b));
    float shadow = pow(clamp(rawLuma / max(shadowHigh, 1e-4f), 0.0f, 1.0f), shadowPower);
    float highlight = 1.0f - smoothstep(highlightLow, highlightHigh, maxChannel);
    return shadow * highlight;
}

kernel void luma_fuse(texture2d<float, access::read> e0 [[texture(0)]],
                      texture2d<float, access::read> e1 [[texture(1)]],
                      texture2d<float, access::read> e2 [[texture(2)]],
                      texture2d<float, access::write> dst [[texture(3)]],
                      constant float &shadowHigh [[buffer(0)]],
                      constant float &shadowPower [[buffer(1)]],
                      constant float &highlightLow [[buffer(2)]],
                      constant float &highlightHigh [[buffer(3)]],
                      constant int2 &offset [[buffer(4)]],
                      constant float3 &gains [[buffer(5)]],
                      uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= e0.get_width() || gid.y >= e0.get_height()) { return; }

    float3 a0 = e0.read(gid).rgb;
    float3 a1 = e1.read(gid).rgb;
    float3 a2 = e2.read(gid).rgb;
    float w0 = luma_fuse_weight(a0, shadowHigh, shadowPower, highlightLow, highlightHigh);
    float w1 = luma_fuse_weight(a1, shadowHigh, shadowPower, highlightLow, highlightHigh);
    float w2 = luma_fuse_weight(a2, shadowHigh, shadowPower, highlightLow, highlightHigh);
    float3 v0 = a0 * gains.x;
    float3 v1 = a1 * gains.y;
    float3 v2 = a2 * gains.z;
    float total = w0 + w1 + w2;
    // All three frames clipped or crushed: keep the highest radiance any of
    // them recorded (for a fully clipped bracket that is the darkest frame's
    // ceiling; for black it is zero).
    float3 fused = total > 1e-9f
        ? (v0 * w0 + v1 * w1 + v2 * w2) / total
        : max(v0, max(v1, v2));
    uint2 target = gid + uint2(uint(offset.x), uint(offset.y));
    dst.write(float4(fused, 1.0f), target);
}

// MARK: - Stacks

kernel void luma_stack(texture2d<float, access::read> f0 [[texture(0)]],
                       texture2d<float, access::read> f1 [[texture(1)]],
                       texture2d<float, access::read> f2 [[texture(2)]],
                       texture2d<float, access::read> f3 [[texture(3)]],
                       texture2d<float, access::read> f4 [[texture(4)]],
                       texture2d<float, access::write> dst [[texture(5)]],
                       constant int &count [[buffer(0)]],
                       constant int2 &offset [[buffer(1)]],
                       uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= f0.get_width() || gid.y >= f0.get_height()) { return; }
    float3 sum = f0.read(gid).rgb;
    int used = 1;
    if (count > 1) { sum += f1.read(gid).rgb; used += 1; }
    if (count > 2) { sum += f2.read(gid).rgb; used += 1; }
    if (count > 3) { sum += f3.read(gid).rgb; used += 1; }
    if (count > 4) { sum += f4.read(gid).rgb; used += 1; }
    uint2 target = gid + uint2(uint(offset.x), uint(offset.y));
    dst.write(float4(sum / float(used), 1.0f), target);
}

kernel void luma_stack4(texture2d<float, access::read> f0 [[texture(0)]],
                        texture2d<float, access::read> f1 [[texture(1)]],
                        texture2d<float, access::read> f2 [[texture(2)]],
                        texture2d<float, access::read> f3 [[texture(3)]],
                        texture2d<float, access::write> dst [[texture(4)]],
                        constant int &count [[buffer(0)]],
                        constant int2 &offset [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= f0.get_width() || gid.y >= f0.get_height()) { return; }
    float3 sum = f0.read(gid).rgb;
    int used = 1;
    if (count > 1) { sum += f1.read(gid).rgb; used += 1; }
    if (count > 2) { sum += f2.read(gid).rgb; used += 1; }
    if (count > 3) { sum += f3.read(gid).rgb; used += 1; }
    uint2 target = gid + uint2(uint(offset.x), uint(offset.y));
    dst.write(float4(sum / float(used), 1.0f), target);
}

kernel void luma_stack3(texture2d<float, access::read> f0 [[texture(0)]],
                        texture2d<float, access::read> f1 [[texture(1)]],
                        texture2d<float, access::read> f2 [[texture(2)]],
                        texture2d<float, access::write> dst [[texture(3)]],
                        constant int &count [[buffer(0)]],
                        constant int2 &offset [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= f0.get_width() || gid.y >= f0.get_height()) { return; }
    float3 sum = f0.read(gid).rgb;
    int used = 1;
    if (count > 1) { sum += f1.read(gid).rgb; used += 1; }
    if (count > 2) { sum += f2.read(gid).rgb; used += 1; }
    uint2 target = gid + uint2(uint(offset.x), uint(offset.y));
    dst.write(float4(sum / float(used), 1.0f), target);
}

kernel void luma_combine(texture2d<float, access::read> a [[texture(0)]],
                         texture2d<float, access::read> b [[texture(1)]],
                         texture2d<float, access::write> dst [[texture(2)]],
                         constant float &weightA [[buffer(0)]],
                         constant float &weightB [[buffer(1)]],
                         constant int2 &offset [[buffer(2)]],
                         uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= a.get_width() || gid.y >= a.get_height()) { return; }
    float total = max(weightA + weightB, 1e-4f);
    float3 value = (a.read(gid).rgb * weightA + b.read(gid).rgb * weightB) / total;
    uint2 target = gid + uint2(uint(offset.x), uint(offset.y));
    dst.write(float4(value, 1.0f), target);
}

// Lighten stack up to seven frames in one pass. Each frame is put in the
// reference exposure units by its gain. When all gains are equal (a plain
// lighten stack) the result is the per-channel maximum, as before. In a
// bracket, among frames that are not clipped the one with the largest raw
// value wins (it has the finest quantisation); if every frame is clipped the
// highest normalised radiance is kept.
kernel void luma_lighten(texture2d<float, access::read> f0 [[texture(0)]],
                         texture2d<float, access::read> f1 [[texture(1)]],
                         texture2d<float, access::read> f2 [[texture(2)]],
                         texture2d<float, access::read> f3 [[texture(3)]],
                         texture2d<float, access::read> f4 [[texture(4)]],
                         texture2d<float, access::read> f5 [[texture(5)]],
                         texture2d<float, access::read> f6 [[texture(6)]],
                         texture2d<float, access::write> dst [[texture(7)]],
                         constant int &count [[buffer(0)]],
                         constant int2 &offset [[buffer(1)]],
                         constant float *gains [[buffer(2)]],
                         constant float &highlightHigh [[buffer(3)]],
                         uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= f0.get_width() || gid.y >= f0.get_height()) { return; }

    float3 best = float3(0.0f);
    float3 fallback = float3(0.0f);
    float3 componentMax = float3(0.0f);
    float bestScore = -1.0f;
    float fallbackScore = -1.0f;
    float gainMin = 1e30f;
    float gainMax = 0.0f;
    #define LUMA_LIGHTEN_FRAME(i, tex) { \
        if ((i) < count) { \
            float3 raw = (tex).read(gid).rgb; \
            float maxChannel = max(raw.r, max(raw.g, raw.b)); \
            float g = gains[i]; \
            float3 normalised = raw * g; \
            gainMin = min(gainMin, g); \
            gainMax = max(gainMax, g); \
            componentMax = max(componentMax, normalised); \
            if (maxChannel <= highlightHigh) { \
                float score = luma_of(raw); \
                if (score > bestScore) { bestScore = score; best = normalised; } \
            } \
            float candidate = luma_of(normalised); \
            if (candidate > fallbackScore) { fallbackScore = candidate; fallback = normalised; } \
        } \
    }
    LUMA_LIGHTEN_FRAME(0, f0)
    LUMA_LIGHTEN_FRAME(1, f1)
    LUMA_LIGHTEN_FRAME(2, f2)
    LUMA_LIGHTEN_FRAME(3, f3)
    LUMA_LIGHTEN_FRAME(4, f4)
    LUMA_LIGHTEN_FRAME(5, f5)
    LUMA_LIGHTEN_FRAME(6, f6)
    #undef LUMA_LIGHTEN_FRAME

    bool equalExposure = (gainMax - gainMin) < 1e-4f;
    float3 value = equalExposure ? componentMax : (bestScore >= 0.0f ? best : fallback);
    uint2 target = gid + uint2(uint(offset.x), uint(offset.y));
    dst.write(float4(value, 1.0f), target);
}

kernel void luma_copy(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant int2 &offset [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= src.get_width() || gid.y >= src.get_height()) { return; }
    uint2 target = gid + uint2(uint(offset.x), uint(offset.y));
    dst.write(src.read(gid), target);
}

// MARK: - Filmic tone map with region curves

static inline float luma_skin_mask(float3 c) {
    float luma = luma_of(c);
    float maxc = max(c.r, max(c.g, c.b));
    float minc = min(c.r, min(c.g, c.b));
    float sat = (maxc - minc) / max(maxc, 1e-4f);
    float warm = smoothstep(0.04f, 0.16f, c.r - c.b);
    float green = smoothstep(0.0f, 0.10f, c.g - c.b);
    float notTooBright = 1.0f - smoothstep(0.82f, 0.98f, luma);
    float notTooDark = smoothstep(0.10f, 0.28f, luma);
    float notTooSaturated = 1.0f - smoothstep(0.55f, 0.85f, sat);
    return clamp(warm * green * notTooBright * notTooDark * notTooSaturated, 0.0f, 1.0f);
}

kernel void luma_tonemap(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         texture2d<float, access::sample> faceMask [[texture(2)]],
                         constant float &exposure [[buffer(0)]],
                         constant float &contrast [[buffer(1)]],
                         constant float &shadowLift [[buffer(2)]],
                         constant float &whitePoint [[buffer(3)]],
                         constant float &skyLift [[buffer(4)]],
                         constant float &foliageLift [[buffer(5)]],
                         constant float &skinProtect [[buffer(6)]],
                         constant float &faceProtect [[buffer(7)]],
                         uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= src.get_width() || gid.y >= src.get_height()) { return; }

    float3 linearColour = max(src.read(gid).rgb, 0.0f) * exposure / max(whitePoint, 0.08f);
    // A filmic shoulder: highlights roll off instead of clipping to white.
    float3 x = linearColour * 0.9f;
    float3 mapped = (x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f);
    mapped = clamp(mapped, 0.0f, 1.0f);

    float3 base = pow(mapped, float3(1.0f / 2.2f));
    float baseLuma = luma_of(base);
    // A contrast below 1 pivots at mid grey and lifts black to a grey pedestal
    // (0.05 at contrast 0.9). The black foot takes that pedestal off near black,
    // so pure black stays pure black.
    float foot = smoothstep(0.0f, 0.02f, baseLuma);
    float pedestal = max(0.5f * (1.0f - contrast), 0.0f) * (1.0f - foot);
    float3 encoded = clamp((base - 0.5f) * contrast + 0.5f - pedestal, 0.0f, 1.0f);

    // Lift the shadows without lifting pure black to grey: the lift starts after
    // the black foot, so 0 stays 0. Pass 5 measured 6/255, 28/255 and 24/255 on
    // pure black when the foot was missing.
    float liftMask = (1.0f - smoothstep(0.0f, 0.55f, luma_of(encoded))) * smoothstep(0.0f, 0.02f, luma_of(encoded));
    encoded = clamp(encoded + shadowLift * 0.10f * liftMask, 0.0f, 1.0f);

    // Region curves: sky keeps its blue, foliage keeps its green, skin stays skin.
    float luma = luma_of(encoded);
    float sky = smoothstep(0.02f, 0.12f, encoded.b - encoded.r) * smoothstep(0.30f, 0.55f, luma);
    float foliage = smoothstep(0.02f, 0.10f, encoded.g - encoded.r) * smoothstep(0.02f, 0.10f, encoded.g - encoded.b);
    float skin = luma_skin_mask(encoded);

    encoded += skyLift * 0.05f * sky * float3(0.55f, 0.75f, 1.0f);
    encoded += foliageLift * 0.04f * foliage * float3(0.35f, 1.0f, 0.45f);
    encoded = mix(encoded, float3(luma), clamp(skinProtect, 0.0f, 1.0f) * skin * 0.20f);

    // Night Portrait: a detected face gets a gentle lift and stronger skin
    // protection. The mask is built from face bounds, never from a face model.
    float2 uv = (float2(gid) + 0.5f) / float2(src.get_width(), src.get_height());
    float face = clamp(faceMask.sample(lumaLinear, uv).r, 0.0f, 1.0f) * clamp(faceProtect, 0.0f, 1.0f);
    encoded = mix(encoded, encoded * 1.05f + 0.010f, face);
    encoded = mix(encoded, float3(luma_of(encoded)), face * 0.12f);
    float finalLuma = luma_of(encoded);
    encoded.r = min(encoded.r, finalLuma + 0.22f);

    dst.write(float4(clamp(encoded, 0.0f, 1.0f), 1.0f), gid);
}

// MARK: - Skin protection after the look

kernel void luma_skin(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant float &strength [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= src.get_width() || gid.y >= src.get_height()) { return; }
    float3 c = src.read(gid).rgb;
    float mask = luma_skin_mask(c) * clamp(strength, 0.0f, 1.0f);
    float luma = luma_of(c);
    float3 protectedColour = mix(c, float3(luma), mask * 0.22f);
    protectedColour.r = min(protectedColour.r, luma + 0.20f);
    dst.write(float4(protectedColour, src.read(gid).a), gid);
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
                        constant float &overshoot [[buffer(4)]],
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

    // Do not push a pixel far outside the local tonal range: that is what halos
    // are. At a hard step the pixel is its own extreme, so without a budget the
    // clamp is zero and all detail there is thrown away. overshoot is that
    // budget, a fraction of the local range: a bounded edge gain (about 1% of
    // the step at 2%) with no visible halo.
    float3 low = min(colour, min(blurFine.read(gid).rgb, blurCoarse.read(gid).rgb));
    float3 high = max(colour, max(blurFine.read(gid).rgb, blurCoarse.read(gid).rgb));
    float3 slack = (high - low) * overshoot;
    float3 guarded = clamp(delta, (low - colour) * haloLimit - slack, (high - colour) * haloLimit + slack);
    float3 result = clamp(colour + guarded, 0.0f, 1.0f);

    dst.write(float4(result, 1.0f), gid);
}
