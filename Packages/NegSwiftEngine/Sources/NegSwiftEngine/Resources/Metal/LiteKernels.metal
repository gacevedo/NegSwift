// S12 lite compute kernels. Per-pixel math matches the Swift CPU path
// (LogNormalization / PrintCurve / PhotoLab / WorkingOETF), not unused
// NegPy desktop stages (dye, dodge/burn, hue, CLAHE, RL).

#include <metal_stdlib>
using namespace metal;

constant float kLog10Scale = 0.43429448190325182765;
constant float kInvGamma = 256.0 / 563.0;
constant float kLabEps = 0.008856;
constant float kLabKappa = 7.787;
constant float kLabOffset = 16.0 / 116.0;
constant float kSharpenShadowFloor = 1.0 / 3.0;
constant float kSharpenShadowLHi = 35.0;
constant float3 kLuma = float3(0.2974, 0.6273, 0.0753);
constant float3 kBwCollapse = float3(0.31, 0.39, 0.30);
constant float kChromaEdgeLo = 1.0;
constant float kChromaEdgeHi = 2.5;

float sharpen_shadow_gain(float l) {
    return kSharpenShadowFloor + (1.0 - kSharpenShadowFloor) * smoothstep(0.0, kSharpenShadowLHi, l);
}

struct NormalizeUniforms {
    float4 floors;
    float4 ceils;
};

struct ExposureUniforms {
    float4 pivots;
    float4 slopes;
    float4 curvatures;
    float4 cmyOffsets;
    float4 midtoneGamma;
    float4 shadowGrade;
    float4 highlightGrade;
    float4 aHL;
    float4 aSH;
    float4 dMinEff;
    float4 dMaxEff;
    float shadowDensity;
    float highlightDensity;
    float vStar;
    float gammaWidth;
    float zoneShCenter;
    float zoneHiCenter;
    float zoneK;
    uint mode;
    uint useSplit;
    uint useZone;
    uint useKnee;
    float bpcBlack;
    float4 toeStretch;
    float4 shoulderStretch;
};

inline float knee_warp(float v, float v_star, float d_min_eff, float d_max_eff,
                       float toe_stretch, float shoulder_stretch) {
    float x = v - v_star;
    bool hl = x < 0.0;
    float reach = 0.7;
    float r = hl ? max(reach * (v_star - d_min_eff), 1e-6)
                 : max(reach * (d_max_eff - v_star), 1e-6);
    float inv = hl ? (1.0 / shoulder_stretch) : (1.0 / toe_stretch);
    float u = x / r;
    return v_star + x * (inv + (1.0 - inv) / sqrt(1.0 + u * u));
}

struct LabUniforms {
    float saturation;
    float skinProtection;
    float sharpen;
    float kernelRadius;
    float sharpenMasking;
    float gateLo;
    float gateHi;
    float overshootLight;
    float overshootDark;
    float maskTHi;
    float chromaRadius;
    float chromaScale;
};

inline float3 log10_vec(float3 v) {
    return log(v) * kLog10Scale;
}

inline float softplus(float x) {
    return max(x, 0.0) + log(1.0 + exp(-abs(x)));
}

inline float fast_sigmoid(float x) {
    if (x >= 0.0) {
        return 1.0 / (1.0 + exp(-x));
    }
    float z = exp(x);
    return z / (1.0 + z);
}

inline int reflect101(int c, int n) {
    if (n <= 1) {
        return 0;
    }
    int v = c;
    int last = n - 1;
    while (v < 0 || v > last) {
        if (v < 0) {
            v = -v;
        } else {
            v = 2 * last - v;
        }
    }
    return v;
}

inline float3 rgb_to_lab(float3 rgb) {
    float r = max(rgb.r, 0.0);
    float g = max(rgb.g, 0.0);
    float b = max(rgb.b, 0.0);
    float x = (r * 0.5767309 + g * 0.1855540 + b * 0.1881852) / 0.95047;
    float y = (r * 0.2973769 + g * 0.6273491 + b * 0.0752741) / 1.00000;
    float z = (r * 0.0270343 + g * 0.0706872 + b * 0.9911085) / 1.08883;
    if (x > kLabEps) { x = pow(x, 1.0 / 3.0); } else { x = kLabKappa * x + kLabOffset; }
    if (y > kLabEps) { y = pow(y, 1.0 / 3.0); } else { y = kLabKappa * y + kLabOffset; }
    if (z > kLabEps) { z = pow(z, 1.0 / 3.0); } else { z = kLabKappa * z + kLabOffset; }
    return float3(116.0 * y - 16.0, 500.0 * (x - y), 200.0 * (y - z));
}

inline float3 lab_to_rgb(float3 lab) {
    float y = (lab.x + 16.0) / 116.0;
    float x = lab.y / 500.0 + y;
    float z = y - lab.z / 200.0;
    float x3 = x * x * x;
    float y3 = y * y * y;
    float z3 = z * z * z;
    if (x3 > kLabEps) { x = x3; } else { x = (x - kLabOffset) / kLabKappa; }
    if (y3 > kLabEps) { y = y3; } else { y = (y - kLabOffset) / kLabKappa; }
    if (z3 > kLabEps) { z = z3; } else { z = (z - kLabOffset) / kLabKappa; }
    x *= 0.95047;
    y *= 1.00000;
    z *= 1.08883;
    float r = x * 2.0413690 + y * -0.5649464 + z * -0.3446944;
    float g = x * -0.9692660 + y * 1.8760108 + z * 0.0415560;
    float b = x * 0.0134474 + y * -0.1183897 + z * 1.0154096;
    return max(float3(r, g, b), 0.0);
}

inline bool in_gamut_lab(float3 lab) {
    float y = (lab.x + 16.0) / 116.0;
    float x = lab.y / 500.0 + y;
    float z = y - lab.z / 200.0;
    float x3 = x * x * x;
    float y3 = y * y * y;
    float z3 = z * z * z;
    if (x3 > kLabEps) { x = x3; } else { x = (x - kLabOffset) / kLabKappa; }
    if (y3 > kLabEps) { y = y3; } else { y = (y - kLabOffset) / kLabKappa; }
    if (z3 > kLabEps) { z = z3; } else { z = (z - kLabOffset) / kLabKappa; }
    x *= 0.95047;
    y *= 1.00000;
    z *= 1.08883;
    float r = x * 2.0413690 + y * -0.5649464 + z * -0.3446944;
    float g = x * -0.9692660 + y * 1.8760108 + z * 0.0415560;
    float b = x * 0.0134474 + y * -0.1183897 + z * 1.0154096;
    float tol = 1e-4;
    return r >= -tol && r <= 1.0 + tol && g >= -tol && g <= 1.0 + tol && b >= -tol && b <= 1.0 + tol;
}

// Adobe RGB linear ↔ Oklab (NegPy OK_LMS / OK_RGB / OK_LAB / OK_LAB_INV).
inline float3 rgb_to_oklab(float3 rgb) {
    float3 c = max(rgb, 0.0);
    float3 lms = pow(float3(
        dot(float3(0.576470467, 0.369889566, 0.053639967), c),
        dot(float3(0.296350558, 0.591667029, 0.111982413), c),
        dot(float3(0.123509264, 0.219525143, 0.656965594), c)
    ), 1.0 / 3.0);
    return float3(
        dot(float3(0.2104542553, 0.7936177850, -0.0040720468), lms),
        dot(float3(1.9779984951, -2.4285922050, 0.4505937099), lms),
        dot(float3(0.0259040371, 0.7827717662, -0.8086757660), lms)
    );
}

inline float3 oklab_to_rgb(float3 lab, float k) {
    float3 v = float3(lab.x, lab.y * k, lab.z * k);
    float3 r = float3(
        dot(float3(0.999999998, 0.396337792, 0.215803758), v),
        dot(float3(1.000000009, -0.105561342, -0.063854175), v),
        dot(float3(1.000000055, -0.089484182, -1.291485538), v)
    );
    float3 lms = r * r * r;
    return float3(
        dot(float3(2.553867783, -1.621790027, 0.067922244), lms),
        dot(float3(-1.268519417, 2.609797725, -0.341278309), lms),
        dot(float3(-0.056250165, -0.567168402, 1.623418568), lms)
    );
}

inline bool in_gamut_rgb(float3 rgb) {
    float tol = 1e-4;
    return all(rgb >= float3(-tol)) && all(rgb <= float3(1.0 + tol));
}

// NegPy oklab_chroma_block / lab.wgsl oklab_saturate.
inline float3 oklab_saturate(float3 rgb, float saturation) {
    float3 lab = rgb_to_oklab(rgb);
    float3 full = oklab_to_rgb(lab, saturation);
    if (saturation <= 1.0 || in_gamut_rgb(full)) {
        return full;
    }
    float lo = 1.0;
    float hi = saturation;
    bool still_ok = in_gamut_rgb(oklab_to_rgb(lab, 1.0));
    for (int i = 0; i < 10; i++) {
        float mid = (lo + hi) * 0.5;
        if (still_ok && in_gamut_rgb(oklab_to_rgb(lab, mid))) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    float knee = max(lo, 1.0 + 1e-4) - 1.0;
    return oklab_to_rgb(lab, 1.0 + knee * (1.0 - exp(-(saturation - 1.0) / knee)));
}

inline float skin_weight(float3 lab) {
    float chroma = length(lab.yz);
    if (chroma < 2.0) {
        return 0.0;
    }
    float hue_deg = atan2(lab.z, lab.y) * (180.0 / M_PI_F);
    float dist = hue_deg - 52.0;
    dist = dist - 360.0 * round(dist / 360.0);
    float x = dist / 20.0;
    float w_hue = exp(-0.5 * x * x);
    float w_chroma = 1.0 - smoothstep(35.0, 60.0, chroma);
    float w_light = smoothstep(0.0, 15.0, lab.x) * (1.0 - smoothstep(95.0, 100.0, lab.x));
    return w_hue * w_chroma * w_light;
}

inline float3 skin_chroma_rein(float3 lab, float strength) {
    float ceiling = 22.0 / strength;
    float start = 0.6 * ceiling;
    float chroma = length(lab.yz);
    if (chroma <= start) {
        return lab;
    }
    float w = skin_weight(lab);
    if (w <= 0.0) {
        return lab;
    }
    float span = ceiling - start;
    float knee = start + span * (1.0 - exp(-(chroma - start) / span));
    float scale = (chroma + w * (knee - chroma)) / chroma;
    return float3(lab.x, lab.y * scale, lab.z * scale);
}

inline float lab_l(float3 rgb) {
    rgb = max(rgb, 0.0);
    float y = rgb.r * 0.2973769 + rgb.g * 0.6273491 + rgb.b * 0.0752741;
    if (y > kLabEps) {
        y = pow(y, 1.0 / 3.0);
    } else {
        y = kLabKappa * y + kLabOffset;
    }
    return 116.0 * y - 16.0;
}

kernel void normalize_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant NormalizeUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= inputTex.get_width() || gid.y >= inputTex.get_height()) {
        return;
    }
    float3 color = inputTex.read(gid).rgb;
    float eps = 1e-6;
    float3 logc = log10_vec(max(color, float3(eps)));
    float3 res;
    for (int ch = 0; ch < 3; ch++) {
        float f = params.floors[ch];
        float c = params.ceils[ch];
        float denom = c - f;
        if (abs(denom) < eps) {
            denom = denom >= 0.0 ? eps : -eps;
        }
        res[ch] = (logc[ch] - f) / denom;
    }
    outputTex.write(float4(res, 1.0), gid);
}

kernel void exposure_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant ExposureUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= inputTex.get_width() || gid.y >= inputTex.get_height()) {
        return;
    }
    float4 color = inputTex.read(gid);
    if (params.mode == 1u) {
        float luma = dot(color.rgb, kBwCollapse);
        color = float4(luma, luma, luma, color.a);
    }

    float3 dens;
    for (int ch = 0; ch < 3; ch++) {
        float val = color[ch] + params.cmyOffsets[ch];
        float k = params.slopes[ch];
        float curv = params.curvatures[ch];
        if (curv != 0.0) {
            float apex = -k / (2.0 * curv);
            val = curv > 0.0 ? max(val, apex) : min(val, apex);
        }
        float v = k * (val - params.pivots[ch]) + curv * val * val;
        if (params.midtoneGamma[ch] != 0.0) {
            v = v + params.midtoneGamma[ch] * params.gammaWidth * tanh((v - params.vStar) / params.gammaWidth);
        }
        if (params.useSplit != 0u) {
            float wGsh = fast_sigmoid(params.zoneK * (v - params.zoneShCenter));
            float wGhi = 1.0 - fast_sigmoid(params.zoneK * (v - params.zoneHiCenter));
            v = v + params.shadowGrade[ch] * wGsh * (v - params.zoneShCenter)
                + params.highlightGrade[ch] * wGhi * (v - params.zoneHiCenter);
        }
        if (params.useZone != 0u) {
            float wZsh = fast_sigmoid(params.zoneK * (v - params.zoneShCenter));
            float wZhi = 1.0 - fast_sigmoid(params.zoneK * (v - params.zoneHiCenter));
            v = v + params.shadowDensity * wZsh + params.highlightDensity * wZhi;
        }
        if (params.useKnee != 0u) {
            v = knee_warp(
                v, params.vStar, params.dMinEff[ch], params.dMaxEff[ch],
                params.toeStretch[ch], params.shoulderStretch[ch]
            );
        }
        float v1 = params.dMinEff[ch] + softplus(params.aHL[ch] * (v - params.dMinEff[ch])) / params.aHL[ch];
        dens[ch] = params.dMaxEff[ch] - softplus(params.aSH[ch] * (params.dMaxEff[ch] - v1)) / params.aSH[ch];
    }

    float3 transmittance = pow(float3(10.0), -dens);
    if (params.bpcBlack != 0.0) {
        transmittance = (transmittance - float3(params.bpcBlack)) / (1.0 - params.bpcBlack);
    }
    transmittance = clamp(transmittance, 0.0, 1.0);
    if (params.mode == 1u) {
        float l = dot(transmittance, kLuma);
        transmittance = float3(l, l, l);
    }
    outputTex.write(float4(transmittance, 1.0), gid);
}

// Chroma Denoise low-pass on CIELAB a*/b* (reflect-101), horizontal then vertical.
kernel void chroma_lowpass_h(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant LabUniforms &params [[buffer(0)]],
    const device float *kernelW [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = inputTex.get_width();
    uint h = inputTex.get_height();
    if (gid.x >= w || gid.y >= h) {
        return;
    }
    int r = int(params.chromaRadius);
    float2 acc = float2(0.0);
    for (int i = -r; i <= r; i++) {
        int sx = reflect101(int(gid.x) + i, int(w));
        acc += rgb_to_lab(inputTex.read(uint2(sx, gid.y)).rgb).yz * kernelW[uint(i + r)];
    }
    outputTex.write(float4(acc, 0.0, 0.0), gid);
}

kernel void chroma_lowpass_v(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant LabUniforms &params [[buffer(0)]],
    const device float *kernelW [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = inputTex.get_width();
    uint h = inputTex.get_height();
    if (gid.x >= w || gid.y >= h) {
        return;
    }
    int r = int(params.chromaRadius);
    float2 acc = float2(0.0);
    for (int j = -r; j <= r; j++) {
        int sy = reflect101(int(gid.y) + j, int(h));
        acc += inputTex.read(uint2(gid.x, sy)).xy * kernelW[uint(j + r)];
    }
    outputTex.write(float4(acc, 0.0, 0.0), gid);
}

// Keeps a*/b* above the low pass only where the low band has a color edge; then clip01 like the CPU.
kernel void chroma_apply(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::read> chromaTex [[texture(1)]],
    texture2d<float, access::write> outputTex [[texture(2)]],
    constant LabUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = inputTex.get_width();
    uint h = inputTex.get_height();
    if (gid.x >= w || gid.y >= h) {
        return;
    }
    int2 coords = int2(gid);
    int2 lo = int2(0);
    int2 hi = int2(w, h) - 1;
    float2 low = chromaTex.read(gid).xy;
    float2 gx = (chromaTex.read(uint2(clamp(coords + int2(1, 0), lo, hi))).xy
        - chromaTex.read(uint2(clamp(coords - int2(1, 0), lo, hi))).xy) * 0.5;
    float2 gy = (chromaTex.read(uint2(clamp(coords + int2(0, 1), lo, hi))).xy
        - chromaTex.read(uint2(clamp(coords - int2(0, 1), lo, hi))).xy) * 0.5;
    float g = sqrt(dot(gx, gx) + dot(gy, gy)) * params.chromaScale;
    float keep = smoothstep(kChromaEdgeLo, kChromaEdgeHi, g);
    float3 lab = rgb_to_lab(inputTex.read(gid).rgb);
    float2 ab = low + keep * (lab.yz - low);
    outputTex.write(float4(clamp(lab_to_rgb(float3(lab.x, ab)), 0.0, 1.0), 1.0), gid);
}

kernel void lab_sharpen_h(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant LabUniforms &params [[buffer(0)]],
    const device float *kernelW [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = inputTex.get_width();
    uint h = inputTex.get_height();
    if (gid.x >= w || gid.y >= h) {
        return;
    }
    int r = int(params.kernelRadius);
    float acc = 0.0;
    for (int i = -r; i <= r; i++) {
        int sx = reflect101(int(gid.x) + i, int(w));
        float l = lab_l(inputTex.read(uint2(sx, gid.y)).rgb);
        acc += l * kernelW[uint(i + r)];
    }
    float l_center = lab_l(inputTex.read(gid).rgb);
    outputTex.write(float4(acc, l_center, 0.0, 0.0), gid);
}

kernel void lab_sharpen_v(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant LabUniforms &params [[buffer(0)]],
    const device float *kernelW [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = inputTex.get_width();
    uint h = inputTex.get_height();
    if (gid.x >= w || gid.y >= h) {
        return;
    }
    int r = int(params.kernelRadius);
    float acc = 0.0;
    for (int j = -r; j <= r; j++) {
        int sy = reflect101(int(gid.y) + j, int(h));
        acc += inputTex.read(uint2(gid.x, sy)).x * kernelW[uint(j + r)];
    }
    float l_orig = inputTex.read(gid).y;
    outputTex.write(float4(acc, l_orig, 0.0, 0.0), gid);
}

kernel void lab_apply(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::read> sharpenTex [[texture(1)]],
    texture2d<float, access::write> outputTex [[texture(2)]],
    constant LabUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = inputTex.get_width();
    uint h = inputTex.get_height();
    if (gid.x >= w || gid.y >= h) {
        return;
    }
    int2 coords = int2(gid);
    float3 color = inputTex.read(gid).rgb;
    float3 lab = rgb_to_lab(color);
    if (params.saturation != 1.0) {
        // Oklab chroma scale; restore CIELAB L* so sharpen below stays valid.
        lab = float3(lab.x, rgb_to_lab(oklab_saturate(color, params.saturation)).yz);
    }
    if (params.skinProtection > 0.0) {
        lab = skin_chroma_rein(lab, params.skinProtection);
    }
    if (params.sharpen > 0.0) {
        float blur_l = sharpenTex.read(gid).x;
        float l = lab.x;
        float diff = l - blur_l;
        float t = saturate((abs(diff) - params.gateLo) / (params.gateHi - params.gateLo));
        float gate = t * t * (3.0 - 2.0 * t);
        float gain = params.sharpen * 2.5 * gate * sharpen_shadow_gain(l);
        if (params.sharpenMasking > 0.0) {
            float grad_box = 0.0;
            for (int j = -1; j <= 1; j++) {
                for (int i = -1; i <= 1; i++) {
                    int2 p = clamp(coords + int2(i, j), int2(0), int2(w, h) - 1);
                    int2 px = clamp(p + int2(1, 0), int2(0), int2(w, h) - 1);
                    int2 mx = clamp(p - int2(1, 0), int2(0), int2(w, h) - 1);
                    int2 py = clamp(p + int2(0, 1), int2(0), int2(w, h) - 1);
                    int2 my = clamp(p - int2(0, 1), int2(0), int2(w, h) - 1);
                    float gx = (sharpenTex.read(uint2(px)).y - sharpenTex.read(uint2(mx)).y) * 0.5;
                    float gy = (sharpenTex.read(uint2(py)).y - sharpenTex.read(uint2(my)).y) * 0.5;
                    grad_box += sqrt(gx * gx + gy * gy);
                }
            }
            float thr = params.maskTHi * params.sharpenMasking;
            float u = saturate((grad_box / 9.0 - 0.5 * thr) / (thr - 0.5 * thr));
            gain *= u * u * (3.0 - 2.0 * u);
        }
        float l_min = 1e9;
        float l_max = -1e9;
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) {
                int2 p = clamp(coords + int2(i, j), int2(0), int2(w, h) - 1);
                float lv = sharpenTex.read(uint2(p)).y;
                l_min = min(l_min, lv);
                l_max = max(l_max, lv);
            }
        }
        float l_new = l + diff * gain;
        l_new = clamp(l_new, l_min - params.overshootDark, l_max + params.overshootLight);
        lab.x = clamp(l_new, 0.0, 100.0);
    }
    outputTex.write(float4(clamp(lab_to_rgb(lab), 0.0, 1.0), 1.0), gid);
}

kernel void output_encode(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }
    float3 color = clamp(inputTex.read(gid).rgb, 0.0, 1.0);
    outputTex.write(float4(pow(color, float3(kInvGamma)), 1.0), gid);
}

// S13b: inverse of CPU oriented() — rot90 CCW, then flips, then fine-rot
// (cv2 getRotationMatrix2D / warpAffine INTER_LINEAR BORDER_REPLICATE).
struct GeometryUniforms {
    int rotation;
    int flip_h;
    int flip_v;
    int src_width;
    int src_height;
    int dst_width;
    int dst_height;
    float fine_rotation;
};

inline float4 sample_replicate(
    texture2d<float, access::read> tex,
    float sx,
    float sy,
    int max_x,
    int max_y
) {
    float x0 = floor(sx);
    float y0 = floor(sy);
    float fx = sx - x0;
    float fy = sy - y0;
    int ix0 = clamp(int(x0), 0, max_x);
    int iy0 = clamp(int(y0), 0, max_y);
    int ix1 = clamp(int(x0) + 1, 0, max_x);
    int iy1 = clamp(int(y0) + 1, 0, max_y);
    float4 p00 = tex.read(uint2(ix0, iy0));
    float4 p10 = tex.read(uint2(ix1, iy0));
    float4 p01 = tex.read(uint2(ix0, iy1));
    float4 p11 = tex.read(uint2(ix1, iy1));
    float w00 = (1.0 - fx) * (1.0 - fy);
    float w10 = fx * (1.0 - fy);
    float w01 = (1.0 - fx) * fy;
    float w11 = fx * fy;
    return p00 * w00 + p10 * w10 + p01 * w01 + p11 * w11;
}

kernel void geometry_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant GeometryUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= uint(params.dst_width) || gid.y >= uint(params.dst_height)) {
        return;
    }
    float px = float(gid.x);
    float py = float(gid.y);
    if (params.fine_rotation != 0.0) {
        float cx = float(params.dst_width) * 0.5;
        float cy = float(params.dst_height) * 0.5;
        float dx = px - cx;
        float dy = py - cy;
        float rad = params.fine_rotation * (3.14159265358979323846 / 180.0);
        float c = cos(rad);
        float s = sin(rad);
        px = cx + c * dx - s * dy;
        py = cy + s * dx + c * dy;
    }
    if (params.flip_v != 0) {
        py = float(params.dst_height - 1) - py;
    }
    if (params.flip_h != 0) {
        px = float(params.dst_width - 1) - px;
    }
    int k = params.rotation % 4;
    if (k < 0) {
        k += 4;
    }
    float sx;
    float sy;
    if (k == 0) {
        sx = px;
        sy = py;
    } else if (k == 1) {
        sx = float(params.dst_height - 1) - py;
        sy = px;
    } else if (k == 2) {
        sx = float(params.dst_width - 1) - px;
        sy = float(params.dst_height - 1) - py;
    } else {
        sx = py;
        sy = float(params.dst_width - 1) - px;
    }
    int max_x = params.src_width - 1;
    int max_y = params.src_height - 1;
    outputTex.write(sample_replicate(inputTex, sx, sy, max_x, max_y), gid);
}

// S13h: copy a crop ROI from the rgba32Float working set into an
// rgba16Float present texture. No CPU getBytes of the float buffer.
struct PresentUniforms {
    int origin_x;
    int origin_y;
};

kernel void present_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant PresentUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }
    uint2 src = uint2(uint(params.origin_x) + gid.x, uint(params.origin_y) + gid.y);
    float4 c = inputTex.read(src);
    outputTex.write(c, gid);
}

// S13l: optical dust detection plane (NegPy compute_dust_stats subset).
struct DustUniforms {
    int width;
    int height;
    int ksize;
    int src_width;
    int src_height;
    int dst_width;
    int dst_height;
    float lo;
    float spread;
    float mad_gain;
    float sigma_min;
};

inline float dust_sample_r(texture2d<float, access::read> tex, int x, int y, int max_x, int max_y) {
    return tex.read(uint2(uint(reflect101(x, max_x)), uint(reflect101(y, max_y)))).r;
}

inline float3 dust_sample_rgb(texture2d<float, access::read> tex, int x, int y, int max_x, int max_y) {
    return tex.read(uint2(uint(reflect101(x, max_x)), uint(reflect101(y, max_y)))).rgb;
}

kernel void dust_erode_rgb_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    int radius = max(params.ksize / 2, 0);
    int r2 = radius * radius;
    float3 min_rgb = float3(FLT_MAX);
    for (int dy = -radius; dy <= radius; dy++) {
        for (int dx = -radius; dx <= radius; dx++) {
            if (dx * dx + dy * dy > r2) {
                continue;
            }
            float3 rgb = dust_sample_rgb(inputTex, int(gid.x) + dx, int(gid.y) + dy, params.width - 1, params.height - 1);
            min_rgb = min(min_rgb, rgb);
        }
    }
    outputTex.write(float4(min_rgb, 1.0), gid);
}

kernel void dust_downsample_area_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.dst_width || gid.y >= params.dst_height) {
        return;
    }
    int y0 = int(gid.y) * params.src_height / params.dst_height;
    int y1 = max(y0 + 1, (int(gid.y) + 1) * params.src_height / params.dst_height);
    int x0 = int(gid.x) * params.src_width / params.dst_width;
    int x1 = max(x0 + 1, (int(gid.x) + 1) * params.src_width / params.dst_width);
    float3 acc = float3(0.0);
    float n = 0.0;
    for (int sy = y0; sy < y1; sy++) {
        for (int sx = x0; sx < x1; sx++) {
            acc += inputTex.read(uint2(sx, sy)).rgb;
            n += 1.0;
        }
    }
    outputTex.write(float4(acc / max(n, 1.0), 1.0), gid);
}

kernel void dust_density_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    float3 rgb = inputTex.read(gid).rgb;
    float luma = max(dot(rgb, kLuma), 1e-6);
    float dens = -log10(luma);
    outputTex.write(float4(dens, 0.0, 0.0, 1.0), gid);
}

kernel void dust_proxy_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    float dens = inputTex.read(gid).r;
    float proxy = clamp((dens - params.lo) / max(params.spread, 1e-6), 0.0, 1.0);
    outputTex.write(float4(proxy, 0.0, 0.0, 1.0), gid);
}

kernel void dust_box_blur_h_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    int radius = max(params.ksize / 2, 0);
    float inv = 1.0 / float(max(params.ksize, 1));
    float acc = 0.0;
    for (int t = -radius; t <= radius; t++) {
        acc += dust_sample_r(inputTex, int(gid.x) + t, int(gid.y), params.width - 1, params.height - 1);
    }
    outputTex.write(float4(acc * inv, 0.0, 0.0, 1.0), gid);
}

kernel void dust_box_blur_v_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    int radius = max(params.ksize / 2, 0);
    float inv = 1.0 / float(max(params.ksize, 1));
    float acc = 0.0;
    for (int t = -radius; t <= radius; t++) {
        acc += dust_sample_r(inputTex, int(gid.x), int(gid.y) + t, params.width - 1, params.height - 1);
    }
    outputTex.write(float4(acc * inv, 0.0, 0.0, 1.0), gid);
}

kernel void dust_median_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    int radius = max(params.ksize / 2, 0);
    int medianHalf = (params.ksize * params.ksize) / 2;
    uint hist[256];
    for (int i = 0; i < 256; i++) {
        hist[i] = 0;
    }
    for (int dy = -radius; dy <= radius; dy++) {
        for (int dx = -radius; dx <= radius; dx++) {
            float v = dust_sample_r(inputTex, int(gid.x) + dx, int(gid.y) + dy, params.width - 1, params.height - 1);
            uint u = uint(clamp(round(v * 255.0), 0.0, 255.0));
            hist[u]++;
        }
    }
    int below = 0;
    int median = 0;
    while (below + int(hist[median]) <= medianHalf && median < 255) {
        below += int(hist[median]);
        median++;
    }
    outputTex.write(float4(float(median) / 255.0, 0.0, 0.0, 1.0), gid);
}

kernel void dust_morph_erode_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    int radius = max(params.ksize / 2, 0);
    int r2 = radius * radius;
    float m = FLT_MAX;
    for (int dy = -radius; dy <= radius; dy++) {
        for (int dx = -radius; dx <= radius; dx++) {
            if (dx * dx + dy * dy > r2) {
                continue;
            }
            m = min(m, dust_sample_r(inputTex, int(gid.x) + dx, int(gid.y) + dy, params.width - 1, params.height - 1));
        }
    }
    outputTex.write(float4(m, 0.0, 0.0, 1.0), gid);
}

kernel void dust_morph_dilate_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    int radius = max(params.ksize / 2, 0);
    int r2 = radius * radius;
    float m = -FLT_MAX;
    for (int dy = -radius; dy <= radius; dy++) {
        for (int dx = -radius; dx <= radius; dx++) {
            if (dx * dx + dy * dy > r2) {
                continue;
            }
            m = max(m, dust_sample_r(inputTex, int(gid.x) + dx, int(gid.y) + dy, params.width - 1, params.height - 1));
        }
    }
    outputTex.write(float4(m, 0.0, 0.0, 1.0), gid);
}

kernel void dust_background_main(
    texture2d<float, access::read> proxyTex [[texture(0)]],
    texture2d<float, access::read> medianTex [[texture(1)]],
    texture2d<float, access::read> openedTex [[texture(2)]],
    texture2d<float, access::write> backgroundTex [[texture(3)]],
    texture2d<float, access::write> residualTex [[texture(4)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    float proxy = proxyTex.read(gid).r;
    float bg = max(medianTex.read(gid).r, openedTex.read(gid).r);
    backgroundTex.write(float4(bg, 0.0, 0.0, 1.0), gid);
    residualTex.write(float4(proxy - bg, 0.0, 0.0, 1.0), gid);
}

kernel void dust_mad_src_main(
    texture2d<float, access::read> excessTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    float excess = excessTex.read(gid).r;
    outputTex.write(float4(abs(excess) * params.mad_gain, 0.0, 0.0, 1.0), gid);
}

kernel void dust_z_main(
    texture2d<float, access::read> excessTex [[texture(0)]],
    texture2d<float, access::read> madTex [[texture(1)]],
    texture2d<float, access::write> outputTex [[texture(2)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    float excess = excessTex.read(gid).r;
    float mad = madTex.read(gid).r;
    float sigma = max(mad / params.mad_gain / 0.6745, params.sigma_min);
    outputTex.write(float4(excess / sigma, 0.0, 0.0, 1.0), gid);
}

kernel void dust_texture_std_main(
    texture2d<float, access::read> proxyTex [[texture(0)]],
    texture2d<float, access::read> meanTex [[texture(1)]],
    texture2d<float, access::read> meanSqTex [[texture(2)]],
    texture2d<float, access::write> outputTex [[texture(3)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    float mean = meanTex.read(gid).r;
    float meanSq = meanSqTex.read(gid).r;
    float std = sqrt(max(meanSq - mean * mean, 0.0));
    outputTex.write(float4(std, 0.0, 0.0, 1.0), gid);
}

kernel void dust_square_main(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant DustUniforms &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= params.width || gid.y >= params.height) {
        return;
    }
    float v = inputTex.read(gid).r;
    outputTex.write(float4(v * v, 0.0, 0.0, 1.0), gid);
}
