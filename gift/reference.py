"""Turn the fragments of ProfileGiftDrop.metal into C++ that runs them pixel by pixel. The formulas stay as they are."""
import pathlib
import re
import sys

SHIM = r"""
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>
typedef float float2 __attribute__((ext_vector_type(2)));
typedef float float3 __attribute__((ext_vector_type(3)));
typedef float float4 __attribute__((ext_vector_type(4)));
typedef float half;
typedef float4 half4;
typedef float3 half3;
static float2 mk2(float a, float b) { float2 v; v.x = a; v.y = b; return v; }
static float2 mk2(float a) { return mk2(a, a); }
static float3 mk3(float a, float b, float c) { float3 v; v.x = a; v.y = b; v.z = c; return v; }
static float3 mk3(float a) { return mk3(a, a, a); }
static float3 mk3(float3 a) { return a; }
static float4 mk4(float a, float b, float c, float d) { float4 v; v.x = a; v.y = b; v.z = c; v.w = d; return v; }
static float4 mk4(float a) { return mk4(a, a, a, a); }
static float4 mk4(float3 a, float b) { return mk4(a.x, a.y, a.z, b); }
struct float2x2 { float2 a, b; float2x2(float p, float q, float r, float s) : a(mk2(p, q)), b(mk2(r, s)) {} };
static float2 operator*(const float2x2 &m, float2 v) { return m.a * v.x + m.b * v.y; }
static float floor(float2 *);
static float fract(float v) { return v - std::floor(v); }
static float2 fract(float2 v) { return mk2(fract(v.x), fract(v.y)); }
static float2 floor(float2 v) { return mk2(std::floor(v.x), std::floor(v.y)); }
static float2 abs(float2 v) { return mk2(std::fabs(v.x), std::fabs(v.y)); }
static float abs(float v) { return std::fabs(v); }
static float dot(float2 a, float2 b) { return a.x * b.x + a.y * b.y; }
static float length(float2 a) { return std::sqrt(dot(a, a)); }
static float2 normalize(float2 a) { return a / length(a); }
static float max(float a, float b) { return std::fmax(a, b); }
static float min(float a, float b) { return std::fmin(a, b); }
static float2 max(float2 a, float b) { return mk2(max(a.x, b), max(a.y, b)); }
static float clamp(float v, float a, float b) { return min(max(v, a), b); }
static float saturate(float v) { return clamp(v, 0.0f, 1.0f); }
static float3 saturate(float3 v) { return mk3(saturate(v.x), saturate(v.y), saturate(v.z)); }
static float mix(float a, float b, float t) { return a + (b - a) * t; }
static float3 mix(float3 a, float3 b, float t) { return a + (b - a) * t; }
static float smoothstep(float a, float b, float v) { float t = saturate((v - a) / (b - a)); return t * t * (3.0f - 2.0f * t); }
static float exp(float v) { return std::exp(v); }
static float pow(float a, float b) { return std::pow(a, b); }
static float sin(float v) { return std::sin(v); }
static float cos(float v) { return std::cos(v); }
static float asin(float v) { return std::asin(v); }
static float atan2(float a, float b) { return std::atan2(a, b); }
static bool below(float2 a, float b) { return a.x < b && a.y < b; }
static bool above(float2 a, float b) { return a.x > b && a.y > b; }
static std::vector<float> *recorded;
static std::vector<float> across, down;
static size_t place;
static float fwidth(float v) {
    if (recorded) { recorded->push_back(v); return 1.0f; }
    size_t i = place++;
    float x = i < across.size() ? across[i] : v, y = i < down.size() ? down[i] : v;
    return abs(x - v) + abs(y - v);
}
struct Sampler {};
struct Icon {
    std::vector<float> atlas = std::vector<float>(118 * 64);
    float at(int x, int y) const { return atlas[std::clamp(y, 0, 63) * 118 + std::clamp(x, 0, 117)]; }
    float4 sample(Sampler, float2 uv) const {
        float x = uv.x * 118 - 0.5f, y = uv.y * 64 - 0.5f;
        int l = (int)std::floor(x), t = (int)std::floor(y);
        float r = x - l, b = y - t;
        return mk4(mix(mix(at(l, t), at(l + 1, t), r), mix(at(l, t + 1), at(l + 1, t + 1), r), b));
    }
};
"""

MAIN = r"""
template <class F> static void draw(const std::string &path, int side, float scale, F f) {
    int n = (int)std::lround(side * scale);
    std::vector<float> out;
    for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
        ProfileGiftDropRasterizerData in;
        auto run = [&](int px, int py) { in.localPosition = mk2(px + 0.5f, py + 0.5f); return f(in); };
        across.clear(); down.clear(); place = 0;
        recorded = &across; run(x ^ 1, y);
        recorded = &down; run(x, y ^ 1);
        recorded = nullptr;
        float4 c = run(x, y);
        for (int i = 0; i < 4; i++) out.push_back(c[i]);
    }
    std::ofstream(path, std::ios::binary).write((const char *)out.data(), out.size() * 4);
}
int main(int argc, char **argv) {
    std::ifstream file(argv[1]);
    std::string folder = argv[2], line;
    Icon icon;
    while (std::getline(file, line)) {
        std::istringstream s(line);
        std::string kind, name;
        s >> kind;
        if (kind == "symbol") {
            std::vector<float> level(64 * 64);
            for (float &v : level) { s >> v; }
            for (int side = 64, x0 = 0; side >= 16; side /= 2) {
                for (int y = 0; y < side; y++) for (int x = 0; x < side; x++) icon.atlas[y * 118 + x0 + x] = std::round(level[y * side + x]) / 255;
                std::vector<float> next(side * side / 4);
                for (int y = 0; y < side / 2; y++) for (int x = 0; x < side / 2; x++)
                    next[y * side / 2 + x] = std::round((level[2 * y * side + 2 * x] + level[2 * y * side + 2 * x + 1] + level[(2 * y + 1) * side + 2 * x] + level[(2 * y + 1) * side + 2 * x + 1]) / 4);
                level = next;
                x0 += side + 2;
            }
            continue;
        }
        int side, count;
        float scale;
        s >> name >> side >> scale;
        float v[20] = {};
        for (int i = 0; i < (kind == "drop" ? 20 : 8); i++) s >> v[i];
        s >> count;
        std::vector<float> list(count);
        for (float &x : list) s >> x;
        auto four = [&](int i) { return mk4(v[i], v[i + 1], v[i + 2], v[i + 3]); };
        if (kind == "drop") {
            ProfileGiftDropParams p{four(0), four(4), four(8), four(12), four(16)};
            draw(folder + "/" + name + "-body.ref", side, scale, [&](ProfileGiftDropRasterizerData in) { return profileGiftDropBodyFragment(in, p, list.data(), count, icon); });
            draw(folder + "/" + name + "-front.ref", side, scale, [&](ProfileGiftDropRasterizerData in) { return profileGiftDropFrontFragment(in, p, list.data(), count, icon); });
        } else {
            ProfileGiftLightParams p{four(0), four(4)};
            draw(folder + "/" + name + ".ref", side, scale, [&](ProfileGiftDropRasterizerData in) { return profileGiftLightFragment(in, p, list.data(), count); });
        }
    }
}
"""


def convert(source):
    source = source[:source.index("/// The drop's lens (slice 8d")]
    source = re.sub(r"#include.*|using namespace metal;", "", source)
    source = re.sub(r"constant static float2 .*?\};", "", source, count=1, flags=re.S)
    source = re.sub(r"vertex ProfileGiftDropRasterizerData.*?\n\}\n", "", source, count=1, flags=re.S)
    source = source.replace("__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__", "MAC")
    source = re.sub(r"\[\[.*?\]\]", "", source)
    source = re.sub(r"\bconstant (\w+) (&|\*)", r"const \1 \2", source)
    source = source.replace("thread ", "").replace("fragment half4", "static half4").replace("texture2d<half> icon", "const Icon &icon")
    source = source.replace("constexpr sampler tex(filter::linear, address::clamp_to_edge);", "Sampler tex;")
    source = source.replace("all(local > 0.0) && all(local < 1.0)", "above(local, 0.0) && below(local, 1.0)")
    source = re.sub(r"(?<![\w.])(\d+\.\d+|\d+e-\d+)h?(?![\w.])", r"\1f", source)
    return re.sub(r"\b(?:float|half)([234])\(", r"mk\1(", source)


print(SHIM.replace("static float floor(float2 *);\n", "") + convert(pathlib.Path(sys.argv[1]).read_text()) + MAIN)
