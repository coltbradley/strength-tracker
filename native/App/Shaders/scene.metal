// Written by native/scripts/shaders.sh from native/shaders/scene.wgsl. Do not edit.
// source sha256 9c19dfadcb43c386d1c276a367cb8904c313fb1d4f0a112fc6528c4b8258ad75
// language: metal2.4
#include <metal_stdlib>
#include <simd/simd.h>

using metal::uint;

struct type_2 {
    metal::float4 inner[8];
};
struct type_3 {
    metal::float4 inner[4];
};
struct type_4 {
    metal::float4 inner[32];
};
struct Frame {
    metal::float4x4 clip;
    metal::float4 eye;
    metal::float4 look;
    metal::float4 right;
    metal::float4 up;
    metal::float4 ahead;
    metal::float4 ground;
    metal::float4 sunAt;
    metal::float4 size;
    metal::float4 head;
    metal::float4 steps;
    metal::float4 paint;
    metal::float4 sun;
    metal::float4 disc;
    metal::float4 sunC;
    metal::float4 skyC;
    metal::float4 bounce;
    metal::float4 cool;
    metal::float4 clouds;
    metal::float4 flakes;
    metal::float4 flakeC;
    metal::float4 lineEdge;
    metal::float4 lineRim;
    metal::float4 trail;
    metal::float4 trailEdge;
    metal::float4 nameInk;
    metal::float4 nameEdge;
    metal::float4 grassA;
    metal::float4 grassB;
    metal::float4 forestA;
    metal::float4 forestB;
    metal::float4 rockA;
    metal::float4 rockB;
    metal::float4 scrubA;
    metal::float4 scrubB;
    metal::float4 sandA;
    metal::float4 sandB;
    metal::float4 water;
    metal::float4 earth;
    metal::float4 paving;
    metal::float4 street;
    metal::float4 wallA;
    metal::float4 wallB;
    metal::float4 roof;
    metal::float4 lawn;
    metal::float4 route;
    type_2 plants;
    metal::float4 plantA;
    metal::float4 plantB;
    type_3 shapes;
    metal::float4 back0_;
    metal::float4 back1_;
    metal::float4 back2_;
    metal::float4 back3_;
    metal::float4 back4_;
    metal::float4 back5_;
    metal::float4 back6_;
    metal::float4 back7_;
    type_4 names;
};
struct Solid {
    metal::float4 colour;
    metal::float4 near;
};
struct Whole {
    metal::float4 at;
    metal::float2 uv;
    char _pad2[8];
};
struct Baked {
    metal::float4 colour;
    metal::float4 light;
};
struct Ground {
    metal::float4 at;
    metal::float3 p;
};
struct Tree {
    metal::float4 at;
    metal::float3 p;
    metal::float3 colour;
    metal::packed_float3 light;
    float open;
};
struct Foot {
    metal::float4 at;
    metal::float2 q;
    float dark;
    char _pad3[4];
};
struct type_14 {
    metal::float2 inner[6];
};
struct Lift {
    metal::float4 at;
    metal::float3 p;
    metal::float3 n;
    metal::float3 colour;
};
struct Strip {
    metal::float4 at;
    metal::packed_float3 p;
    float across;
    float faint;
    char _pad4[12];
};
struct Block {
    metal::float4 at;
    metal::packed_float3 p;
    float up;
    metal::packed_float3 n;
    float tone;
};
struct Dark {
    metal::float4 at;
    metal::packed_float3 p;
    float across;
    float along;
    char _pad4[12];
};
struct Letter {
    metal::float4 at;
    metal::float3 p;
    metal::float2 uv;
    float strength;
    char _pad4[4];
};
struct Line {
    metal::float4 at;
    metal::float3 p;
    metal::float3 n;
    metal::packed_float3 colour;
    float along;
    float seen;
    char _pad6[12];
};
struct Sign {
    metal::float4 at;
    metal::float3 p;
    metal::float2 uv;
    char _pad3[8];
    metal::float4 ink;
    metal::float4 edge;
};
struct type_15 {
    metal::float2 inner[4];
};
struct Flake {
    metal::float4 at;
    metal::float2 q;
    char _pad2[8];
    metal::float4 colour;
    float far;
    char _pad4[12];
};
struct Card {
    metal::float4 at;
    metal::float2 uv;
    char _pad2[8];
    metal::float4 colour;
    metal::float2 kind;
    char _pad4[8];
};

float hash(
    metal::float2 q
) {
    metal::float2 p_3 = {};
    p_3 = metal::fract(q * metal::float2(123.34, 456.21));
    metal::float2 _e7 = p_3;
    metal::float2 _e8 = p_3;
    metal::float2 _e9 = p_3;
    p_3 = _e7 + metal::float2(metal::dot(_e8, _e9 + metal::float2(45.32)));
    float _e17 = p_3.x;
    float _e19 = p_3.y;
    return metal::fract(_e17 * _e19);
}

float grain(
    metal::float2 p_4
) {
    metal::float2 u = {};
    metal::float2 i_8 = metal::floor(p_4);
    u = metal::fract(p_4);
    metal::float2 _e4 = u;
    metal::float2 _e5 = u;
    metal::float2 _e7 = u;
    u = (_e4 * _e5) * (metal::float2(3.0) - (2.0 * _e7));
    float _e14 = hash(i_8);
    float _e19 = hash(i_8 + metal::float2(1.0, 0.0));
    float _e21 = u.x;
    float _e27 = hash(i_8 + metal::float2(0.0, 1.0));
    float _e32 = hash(i_8 + metal::float2(1.0, 1.0));
    float _e34 = u.x;
    float _e37 = u.y;
    return metal::mix(metal::mix(_e14, _e19, _e21), metal::mix(_e27, _e32, _e34), _e37);
}

float rough(
    metal::float2 q_1
) {
    metal::float2 p_5 = {};
    float a_15 = 0.5;
    float s_3 = 0.0;
    int k_2 = 0;
    p_5 = q_1;
    bool loop_init = true;
    while(true) {
        if (!loop_init) {
            int _e28 = k_2;
            k_2 = as_type<int>(as_type<uint>(_e28) + as_type<uint>(1));
        }
        loop_init = false;
        int _e8 = k_2;
        if (_e8 < 4) {
        } else {
            break;
        }
        {
            float _e11 = s_3;
            float _e12 = a_15;
            metal::float2 _e13 = p_5;
            float _e14 = grain(_e13);
            s_3 = _e11 + (_e12 * _e14);
            metal::float2 _e17 = p_5;
            p_5 = (_e17 * 2.03) + metal::float2(17.0, 9.0);
            float _e24 = a_15;
            a_15 = _e24 * 0.5;
        }
    }
    float _e30 = s_3;
    return _e30;
}

metal::float2 noise(
    metal::float3 p_6,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    metal::float4 _e4 = noiseT.sample(tiled, p_6, metal::level(0.0));
    return _e4.xy;
}

metal::float2 corner_1(
    metal::float2 xz,
    constant Frame& f
) {
    metal::float4 _e3 = f.steps;
    metal::float2 n_6 = _e3.zw;
    metal::float4 _e7 = f.ground;
    return ((((xz / _e7.xy) * 0.5) + metal::float2(0.5)) * (metal::float2(1.0) - (metal::float2(1.0) / n_6))) + (metal::float2(0.5) / n_6);
}

float rim(
    metal::float2 xz_1,
    constant Frame& f
) {
    metal::float4 _e4 = f.ground;
    metal::float2 e = metal::pow(metal::abs(xz_1) / _e4.xy, metal::float2(6.0));
    return metal::pow(e.x + e.y, 0.16666667);
}

float above(
    constant Frame& f
) {
    metal::float4 _e2 = f.eye;
    metal::float4 _e6 = f.look;
    return metal::smoothstep(0.5, 0.74, metal::dot(metal::normalize(_e2.xyz - _e6.xyz), metal::float3(0.0, 1.0, 0.0)));
}

metal::float4 shade(
    metal::float2 xz_2,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float2 _e3 = corner_1(xz_2, f);
    metal::float4 _e5 = shadeT.sample(held, _e3, metal::level(0.0));
    return _e5;
}

float depth(
    float open_1,
    float feet,
    metal::float3 own
) {
    float k_4 = open_1 / 0.75;
    float left = (metal::mix(0.5, 1.0, metal::min(k_4, 1.0)) + (0.5 * metal::max(k_4 - 1.0, 0.0))) * metal::mix(0.46, 1.0, feet);
    return metal::mix(left, 1.0, 0.5 * metal::smoothstep(0.16, 0.03, metal::dot(own, metal::float3(0.21, 0.72, 0.07))));
}

float lit(
    metal::float3 p_7,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float4 _e3 = shade(p_7.xz, f, shadeT, held);
    float _e12 = f.paint.y;
    return metal::mix(1.0, metal::smoothstep(-0.02, 0.05, p_7.y - _e3.x), _e12);
}

float under(
    metal::float3 p_8,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    metal::float4 _e3 = f.sun;
    float _e8 = f.clouds.x;
    float _e16 = f.sun.y;
    metal::float3 q_3 = p_8 + (_e3.xyz * (((_e8 + 0.3) - p_8.y) / metal::max(_e16, 0.15)));
    float _e26 = f.eye.w;
    float _e33 = f.clouds.x;
    float _e42 = f.eye.w;
    metal::float2 _e49 = noise(metal::float3(q_3.x + (_e26 * 0.1), (_e33 + 0.3) * 1.1, q_3.z + (_e42 * 0.045)) * 0.115, noiseT, tiled);
    float n_7 = _e49.x;
    float _e54 = f.clouds.y;
    return 1.0 - (0.62 * metal::smoothstep(-0.02, 0.16, (n_7 - (1.0 - (_e54 * 0.8))) + 0.04));
}

metal::float3 around(
    float up_2,
    constant Frame& f
) {
    metal::float4 _e3 = f.bounce;
    metal::float4 _e9 = f.skyC;
    float _e15 = f.sunC.w;
    return metal::mix(_e3.xyz * 0.6, _e9.xyz, up_2) * _e15;
}

float facing(
    metal::float3 n_4,
    constant Frame& f
) {
    metal::float4 _e3 = f.sun;
    return metal::max(0.0, (metal::dot(n_4, _e3.xyz) * 0.85) + 0.15);
}

metal::float3 light(
    metal::float3 n_5,
    float reach_1,
    constant Frame& f
) {
    metal::float4 _e4 = f.sunC;
    float _e9 = f.sun.w;
    float _e11 = facing(n_5, f);
    metal::float3 _e19 = around((n_5.y * 0.5) + 0.5, f);
    return (((_e4.xyz * _e9) * _e11) * reach_1) + _e19;
}

metal::float3 tone(
    metal::float3 x,
    constant Frame& f
) {
    float _e6 = f.clouds.z;
    metal::float3 c_17 = (x * 0.62) * _e6;
    return metal::clamp((c_17 * ((2.51 * c_17) + metal::float3(0.03))) / ((c_17 * ((2.43 * c_17) + metal::float3(0.59))) + metal::float3(0.14)), metal::float3(0.0), metal::float3(1.0));
}

metal::float3 painted(
    metal::float3 c_11,
    metal::float3 l,
    constant Frame& f
) {
    metal::float3 _e8 = tone(c_11 * metal::max(l, metal::float3(0.98, 0.89, 0.85)), f);
    return _e8;
}

Solid solid(
    metal::float3 c_12,
    float a_16,
    metal::float3 p_9,
    constant Frame& f
) {
    metal::float4 _e6 = f.eye;
    return Solid {metal::float4(c_12, a_16), metal::float4(1.0 / metal::distance(p_9, _e6.xyz), 0.0, 0.0, a_16)};
}

metal::float4 closer(
    metal::float3 p_10,
    float by,
    constant Frame& f
) {
    metal::float4 c_13 = {};
    metal::float4x4 _e4 = f.clip;
    c_13 = _e4 * metal::float4(p_10, 1.0);
    metal::float4 _e11 = f.eye;
    metal::float3 to = _e11.xyz - p_10;
    metal::float4x4 _e16 = f.clip;
    metal::float4 q_4 = _e16 * metal::float4(p_10 + (to * metal::min(0.5, by / metal::length(to))), 1.0);
    float _e31 = c_13.w;
    c_13.z = (q_4.z / q_4.w) * _e31;
    metal::float4 _e33 = c_13;
    return _e33;
}

metal::float3 ray(
    metal::float2 uv,
    constant Frame& f
) {
    metal::float4 _e3 = f.ahead;
    metal::float4 _e7 = f.right;
    metal::float4 _e18 = f.up;
    return metal::normalize((_e3.xyz + (_e7.xyz * ((uv.x * 2.0) - 1.0))) + (_e18.xyz * (1.0 - (uv.y * 2.0))));
}

metal::float4 measured(
    metal::float2 uv_1,
    metal::texture2d<float, metal::access::sample> tintT,
    metal::sampler held
) {
    metal::float4 t = tintT.sample(held, uv_1, metal::level(0.0));
    metal::float3 c_18 = metal::pow(t.xyz / metal::float3(metal::max(t.w, 0.01)), metal::float3(2.2));
    float most = metal::max(metal::max(c_18.x, c_18.y), metal::max(c_18.z, 0.001));
    return metal::float4(metal::pow(c_18 / metal::float3(most), metal::float3(1.8)) * metal::min(most * 2.0, 0.86), metal::smoothstep(0.05, 0.6, t.w));
}

metal::float3 lake(
    metal::float3 p_11,
    metal::float2 uv_2,
    float sun,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::texture2d<float, metal::access::sample> coverT,
    metal::sampler held,
    metal::sampler tiled
) {
    float deep = 0.0;
    int k_3 = 0;
    metal::float3 c_14 = {};
    metal::float4 _e5 = f.eye;
    metal::float3 d_1 = metal::normalize(p_11 - _e5.xyz);
    bool loop_init_1 = true;
    while(true) {
        if (!loop_init_1) {
            int _e48 = k_3;
            k_3 = as_type<int>(as_type<uint>(_e48) + as_type<uint>(1));
        }
        loop_init_1 = false;
        int _e13 = k_3;
        if (_e13 < 8) {
        } else {
            break;
        }
        {
            int _e16 = k_3;
            float t_1 = (static_cast<float>(_e16) * 0.7853982) + 0.3;
            int _e22 = k_3;
            float far = 0.035 + (0.045 * static_cast<float>(_e22 & 1));
            float _e30 = deep;
            metal::float4 _e39 = f.ground;
            metal::float4 _e44 = coverT.sample(held, uv_2 + ((metal::float2(metal::cos(t_1), metal::sin(t_1)) * far) / _e39.xy), metal::level(0.0));
            deep = _e30 + _e44.z;
        }
    }
    float _e50 = deep;
    deep = metal::smoothstep(0.55, 1.0, _e50 / 8.0);
    float _e59 = f.eye.w;
    float t_2 = _e59 * 0.03;
    metal::float2 _e71 = noise(metal::float3((p_11.x * 1.9) + t_2, 0.31, p_11.z * 1.9), noiseT, tiled);
    metal::float2 a_18 = _e71.xy;
    metal::float2 _e85 = noise(metal::float3((p_11.x * 7.0) - (t_2 * 2.0), 0.77, (p_11.z * 7.0) + t_2), noiseT, tiled);
    metal::float2 b_6 = _e85.xy;
    metal::float3 n_8 = metal::normalize(metal::float3(((a_18.x - 0.5) * 0.1) + ((b_6.x - 0.5) * 0.16), 1.0, ((a_18.y - 0.5) * 0.1) + ((b_6.y - 0.5) * 0.16)));
    metal::float3 back = metal::reflect(d_1, n_8);
    metal::float4 _e115 = f.back4_;
    metal::float4 _e119 = f.back6_;
    metal::float3 sky = metal::mix(_e115.xyz, _e119.xyz, metal::smoothstep(0.0, 0.65, back.y));
    float see = 0.2 + (0.7 * metal::pow(1.0 - metal::max(0.0, -(metal::dot(d_1, n_8))), 3.0));
    metal::float4 _e140 = f.water;
    metal::float4 _e154 = f.water;
    float _e161 = deep;
    metal::float3 bed = metal::mix((_e140.xyz * metal::float3(0.8, 0.78, 0.6)) + metal::float3(0.035, 0.045, 0.03), _e154.xyz * metal::float3(0.3, 0.4, 0.52), _e161);
    metal::float4 _e165 = f.sunC;
    float _e170 = f.sun.w;
    metal::float3 _e176 = around(1.0, f);
    metal::float3 _e179 = tone(bed * ((((_e165.xyz * _e170) * sun) * 0.55) + _e176), f);
    c_14 = _e179;
    metal::float3 _e181 = c_14;
    c_14 = metal::mix(_e181, sky, see);
    metal::float4 _e191 = f.disc;
    float hit = metal::max(0.0, metal::dot(metal::normalize(back + metal::float3(0.0, 0.1, 0.0)), metal::normalize(_e191.xyz + metal::float3(0.0, 0.22, 0.0))));
    float fleck = metal::smoothstep(0.55, 0.62, ((b_6.y * 0.65) + (a_18.y * 0.35)) + (0.16 * metal::pow(hit, 10.0)));
    metal::float3 _e217 = c_14;
    metal::float4 _e220 = f.sunC;
    c_14 = _e217 + (((_e220.xyz * fleck) * (0.06 + (0.75 * metal::pow(hit, 10.0)))) * metal::mix(0.25, 1.0, sun));
    metal::float3 _e235 = c_14;
    float _e236 = deep;
    return _e235 * metal::mix(1.1, 1.0, _e236);
}

Foot foot(
    metal::float2 xz_3,
    metal::float2 q_2,
    float dark,
    constant Frame& f
) {
    metal::float4 _e5 = f.ground;
    metal::float2 at_2 = xz_3 / _e5.xy;
    return Foot {metal::float4(at_2.x, -(at_2.y), 0.5, 1.0), q_2, dark};
}

Strip strip(
    metal::float2 middle,
    metal::float2 side_3,
    float across,
    float width,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float4 _e4 = shade(middle, f, shadeT, held);
    float y_1 = _e4.y;
    metal::float4 _e11 = f.eye;
    float _e17 = f.size.w;
    float pixel = metal::distance(metal::float3(middle.x, y_1, middle.y), _e11.xyz) * _e17;
    float shown_1 = metal::max(width, pixel * 2.2);
    metal::float2 xz_4 = middle + (((side_3 * across) * shown_1) * 0.5);
    metal::float4 _e28 = shade(xz_4, f, shadeT, held);
    metal::float3 p_15 = metal::float3(xz_4.x, _e28.y + 0.002, xz_4.y);
    metal::float4 _e35 = closer(p_15, 0.12, f);
    return Strip {_e35, p_15, across, metal::max(0.6, width / shown_1)};
}

Solid worn(
    Strip v_22,
    metal::float4 c_15,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler held,
    metal::sampler tiled
) {
    float _e12 = lit(v_22.p + metal::float3(0.0, 0.012, 0.0), f, shadeT, held);
    float _e14 = under(v_22.p, f, noiseT, tiled);
    metal::float3 _e16 = light(metal::float3(0.0, 1.0, 0.0), _e12 * _e14, f);
    float _e18 = metal::fwidth(v_22.across);
    float soft = 1.0 - metal::smoothstep(1.0 - (_e18 * 1.2), 1.0, metal::abs(v_22.across));
    metal::float3 _e30 = painted(c_15.xyz, _e16, f);
    float _e37 = rim(metal::float3(v_22.p).xz, f);
    Solid _e45 = solid(_e30, ((c_15.w * v_22.faint) * soft) * (1.0 - metal::smoothstep(0.86, 0.95, _e37)), v_22.p, f);
    return _e45;
}

float seen(
    metal::float3 at_1,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    int i_7 = 1;
    bool local_12 = {};
    metal::float4 _e4 = shade(at_1.xz, f, shadeT, held);
    metal::float3 p_16 = metal::float3(at_1.x, metal::max(at_1.y, _e4.y) + 0.03, at_1.z);
    metal::float4 _e13 = f.eye;
    metal::float3 to_1 = _e13.xyz - p_16;
    float long_ = metal::length(to_1);
    metal::float3 way = to_1 / metal::float3(long_);
    float _e22 = f.ground.z;
    float far_1 = metal::min(long_, (way.y > 0.0001) ? (metal::max(0.0, _e22 - p_16.y) / metal::max(way.y, 0.0001)) : 20.0);
    bool loop_init_2 = true;
    while(true) {
        if (!loop_init_2) {
            int _e80 = i_7;
            i_7 = as_type<int>(as_type<uint>(_e80) + as_type<uint>(1));
        }
        loop_init_2 = false;
        int _e39 = i_7;
        if (_e39 <= 32) {
        } else {
            break;
        }
        {
            int _e42 = i_7;
            float t_3 = static_cast<float>(_e42) / 32.0;
            metal::float3 q_5 = p_16 + (((way * far_1) * t_3) * metal::sqrt(t_3));
            float _e56 = f.ground.x;
            if (!((metal::abs(q_5.x) > _e56))) {
                float _e66 = f.ground.y;
                local_12 = metal::abs(q_5.z) > _e66;
            } else {
                local_12 = true;
            }
            bool _e69 = local_12;
            if (_e69) {
                return 1.0;
            }
            metal::float4 _e72 = shade(q_5.xz, f, shadeT, held);
            if (_e72.y > (q_5.y + 0.004)) {
                return 0.0;
            }
        }
    }
    return 1.0;
}

Line band(
    metal::float4 a_17,
    metal::float4 side_4,
    metal::float4 up_3,
    metal::float4 c_16,
    float more,
    float by_1,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    float lift = metal::step(3.5, c_16.w);
    float over = metal::step(1.5, c_16.w) - lift;
    float wide_2 = (c_16.w - (2.0 * over)) - (4.0 * lift);
    float shut = (wide_2 > 0.0) ? metal::mix(2.7 - (1.7 * wide_2), wide_2, lift) : 0.0;
    float _e32 = f.size.z;
    float _e36 = f.ahead.w;
    float r = (_e32 * metal::mix(shut, wide_2, metal::min(1.0, 2.0 * _e36))) * (1.0 + (0.1 * over));
    metal::float3 n_9 = (side_4.xyz * metal::cos(up_3.w)) + (up_3.xyz * metal::sin(up_3.w));
    metal::float3 round = (side_4.xyz * metal::cos(up_3.w)) + ((up_3.xyz * metal::sin(up_3.w)) * 0.55);
    float _e76 = f.size.z;
    float _e83 = f.ahead.w;
    metal::float2 xz_5 = a_17.xz + ((((metal::normalize(side_4.xz) * side_4.w) * _e76) * 2.0) * _e83);
    metal::float4 _e88 = shade(xz_5, f, shadeT, held);
    metal::float4 _e92 = shade(a_17.xz, f, shadeT, held);
    metal::float3 middle_1 = metal::float3(xz_5.x, (a_17.y + _e88.y) - _e92.y, xz_5.y);
    metal::float3 p_17 = (middle_1 + ((round * r) * more)) + metal::float3(0.0, r * 0.35, 0.0);
    float _e109 = f.size.z;
    metal::float4 _e111 = closer(p_17, by_1 + _e109, f);
    float _e114 = seen(middle_1, f, shadeT, held);
    return Line {_e111, p_17, n_9, c_16.xyz, a_17.w, _e114};
}

float behind(
    metal::float3 p_12,
    constant Frame& f
) {
    metal::float4 _e3 = f.eye;
    metal::float4 _e8 = f.look;
    metal::float4 _e12 = f.eye;
    float _e20 = f.look.w;
    float on = metal::dot(p_12 - _e3.xyz, metal::normalize(_e8.xyz - _e12.xyz)) / _e20;
    metal::float4 _e25 = f.route;
    float _e31 = f.route.z;
    return metal::smoothstep(0.5, 2.6, metal::distance(p_12.xz, _e25.xy) - _e31) * metal::smoothstep(0.9, 1.3, on);
}

float cumulus(
    metal::float3 p_13,
    float room,
    bool detail,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    bool local_13 = {};
    float d = {};
    float _e7 = f.clouds.x;
    float h = (p_13.y - _e7) / 0.75;
    if (!((h < 0.0))) {
        local_13 = h > 1.0;
    } else {
        local_13 = true;
    }
    bool _e19 = local_13;
    if (_e19) {
        return 0.0;
    }
    float _e25 = f.eye.w;
    float _e36 = f.eye.w;
    metal::float3 q_6 = metal::float3(p_13.x + (_e25 * 0.1), p_13.y * 1.1, p_13.z + (_e36 * 0.045));
    float shape = metal::smoothstep(0.0, 0.18, h) * metal::smoothstep(1.0, 0.35, h);
    metal::float2 _e50 = noise(q_6 * 0.115, noiseT, tiled);
    float _e55 = f.clouds.y;
    d = ((_e50.x - (1.0 - (_e55 * 0.8))) + (0.2 * shape)) - 0.12;
    if (detail) {
        float _e67 = d;
        metal::float2 _e70 = noise(q_6 * 0.55, noiseT, tiled);
        d = _e67 - (0.13 * (1.0 - _e70.y));
    }
    float _e77 = d;
    d = _e77 - (0.5 * (1.0 - room));
    float _e83 = d;
    return metal::clamp((_e83 * 7.0) * shape, 0.0, 1.0);
}

metal::uint2 naga_f2u32(metal::float2 value) {
    return static_cast<metal::uint2>(metal::clamp(value, 0.0, 4294967000.0));
}

float dither(
    metal::float2 p_14
) {
    metal::uint2 q_7 = naga_f2u32(p_14) & metal::uint2(3u);
    uint x_1 = q_7.x ^ q_7.y;
    return (static_cast<float>(((((x_1 & 1u) << 3u) | ((q_7.y & 1u) << 2u)) | (x_1 & 2u)) | (q_7.y >> 1u)) + 0.5) / 16.0;
}

float sky_seen(
    metal::float2 uv_3,
    metal::texture2d<float, metal::access::sample> nearT,
    metal::texture2d<float, metal::access::sample> airT,
    metal::sampler held
) {
    metal::float4 _e4 = nearT.sample(held, uv_3, metal::level(0.0));
    float open_2 = metal::step(_e4.x, 0.00001);
    metal::float4 _e11 = airT.sample(held, uv_3, metal::level(0.0));
    return open_2 * metal::pow(_e11.w, 1.5);
}

struct whole_vInput {
};
struct whole_vOutput {
    metal::float4 at [[position]];
    metal::float2 uv [[user(loc0), center_perspective]];
};
vertex whole_vOutput whole_v(
  uint i [[vertex_id]]
) {
    metal::float2 uv_4 = metal::float2(static_cast<float>((i << 1u) & 2u), static_cast<float>(i & 2u));
    const auto _tmp = Whole {metal::float4((uv_4.x * 2.0) - 1.0, 1.0 - (uv_4.y * 2.0), 1.0, 1.0), uv_4};
    return whole_vOutput { _tmp.at, _tmp.uv };
}


struct bake_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct bake_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 light [[color(1)]];
};
fragment bake_fOutput bake_f(
  bake_fInput varyings_1 [[stage_in]]
, metal::float4 at_3 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> moreT [[texture(11)]]
, metal::texture2d<float, metal::access::sample> tintT [[texture(14)]]
, metal::texture2d<float, metal::access::sample> openT [[texture(15)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v = { at_3, varyings_1.uv_4 };
    metal::float3 n = {};
    metal::float3 a = {};
    metal::float3 rock = {};
    metal::float4 _e9 = f.ground;
    metal::float2 xz_6 = ((v.uv * 2.0) - metal::float2(1.0)) * _e9.xy;
    metal::float4 _e12 = shade(xz_6, f, shadeT, held);
    n = metal::float3(_e12.z, metal::sqrt(metal::max(0.0, (1.0 - (_e12.z * _e12.z)) - (_e12.w * _e12.w))), _e12.w);
    float _e31 = rough(xz_6 * 9.0);
    float _e37 = rough((xz_6 * 9.0) + metal::float2(40.0));
    metal::float2 jitter = (metal::float2(_e31, _e37) - metal::float2(0.5)) * 0.008;
    metal::float4 m_1 = coverT.sample(held, v.uv + jitter, metal::level(0.0));
    float water = metal::smoothstep(0.4, 0.6, m_1.z);
    float wood = m_1.x * (1.0 - water);
    float _e60 = rough(xz_6 * 1.6);
    float _e63 = rough(xz_6 * 14.0);
    float _e68 = rough(xz_6 * metal::float2(70.0, 55.0));
    metal::float4 _e74 = moreT.sample(held, v.uv + jitter, metal::level(0.0));
    metal::float4 more_1 = _e74 * (1.0 - water);
    metal::float4 _e79 = measured(v.uv, tintT, held);
    metal::float4 _e82 = f.grassA;
    metal::float4 _e86 = f.grassB;
    metal::float3 open_3 = metal::mix(_e82.xyz, _e86.xyz, metal::smoothstep(0.3, 0.75, (_e60 * 0.6) + (_e63 * 0.4)));
    float _e107 = f.earth.y;
    a = metal::mix(open_3, _e79.xyz * (0.86 + (0.28 * _e63)), _e79.w * _e107) * (0.82 + (0.36 * _e68));
    metal::float3 _e116 = a;
    metal::float4 _e119 = f.scrubA;
    metal::float4 _e123 = f.scrubB;
    float _e146 = f.earth.y;
    a = metal::mix(_e116, metal::mix(_e119.xyz, _e123.xyz, _e63) * (0.78 + (0.44 * _e68)), (metal::smoothstep(0.25, 0.6, more_1.y) * (0.55 + (0.45 * metal::smoothstep(0.35, 0.6, _e63)))) * (1.0 - (0.45 * _e146)));
    metal::float3 _e153 = a;
    metal::float4 _e156 = f.lawn;
    a = metal::mix(_e153, _e156.xyz * (0.8 + (0.4 * _e63)), metal::smoothstep(0.3, 0.6, more_1.w) * 0.85);
    float town = metal::smoothstep(0.15, 0.6, more_1.z);
    metal::float3 _e174 = a;
    metal::float4 _e177 = f.paving;
    a = metal::mix(_e174, _e177.xyz * (0.9 + (0.2 * _e63)), town * (1.0 - (0.8 * metal::smoothstep(0.3, 0.6, more_1.w))));
    metal::float3 _e194 = a;
    metal::float4 _e197 = f.forestA;
    metal::float4 _e201 = f.forestB;
    a = metal::mix(_e194, metal::mix(_e197.xyz, _e201.xyz, _e63) * (0.85 + (0.3 * _e68)), metal::smoothstep(0.25, 0.6, wood));
    float _e222 = grain(metal::float2((_e12.y * 26.0) + (_e63 * 3.0), _e60 * 4.0));
    float parts = (_e222 * 0.7) + (_e68 * 0.3);
    float _e236 = grain(metal::float2((_e12.y * 60.0) + (_e63 * 1.2), 3.0));
    float _e247 = grain(metal::float2((_e12.y * 170.0) + (_e63 * 2.0), 7.0));
    float layer = (_e236 * 0.6) + (_e247 * 0.4);
    metal::float4 _e253 = f.rockA;
    metal::float4 _e257 = f.rockB;
    float _e269 = f.earth.x;
    rock = metal::mix(metal::mix(_e253.xyz, _e257.xyz, parts), _e79.xyz * metal::mix(1.12, 0.74, parts), _e79.w * _e269);
    metal::float3 _e273 = rock;
    float _e277 = f.earth.z;
    rock = _e273 * (1.0 + ((_e277 * (metal::smoothstep(0.35, 0.65, layer) - 0.5)) * 0.55));
    float _e291 = grain(xz_6 * 190.0);
    float _e296 = grain(xz_6 * 410.0);
    float stones = (_e291 * 0.6) + (_e296 * 0.4);
    metal::float3 _e300 = rock;
    float _e304 = f.earth.w;
    rock = _e300 * (1.0 + ((_e304 * (metal::smoothstep(0.3, 0.7, stones) - 0.5)) * 0.7));
    float _e317 = n.y;
    float steep = metal::smoothstep(0.7, 0.5, _e317 + ((_e63 - 0.5) * 0.22)) * (1.0 - town);
    metal::float3 _e329 = a;
    metal::float3 _e330 = rock;
    a = metal::mix(_e329, _e330, metal::clamp(metal::max(steep * (1.0 - (0.6 * wood)), (m_1.y * 0.85) * (1.0 - town)), 0.0, 1.0));
    float sand = metal::smoothstep(0.3, 0.65, more_1.x) * (1.0 - steep);
    float wave = ((metal::dot(xz_6, metal::float2(0.86, 0.5)) * 105.0) + ((_e60 - 0.5) * 34.0)) + ((_e63 - 0.5) * 5.0);
    float _e375 = rough((xz_6 * 2.6) + metal::float2(9.0));
    float blown = metal::smoothstep(0.3, 0.55, _e375);
    metal::float3 _e379 = a;
    metal::float4 _e382 = f.sandA;
    metal::float4 _e386 = f.sandB;
    float _e396 = f.earth.x;
    a = metal::mix(_e379, (metal::mix(metal::mix(_e382.xyz, _e386.xyz, _e60), _e79.xyz * 1.06, _e79.w * _e396) * (0.94 + (0.12 * _e68))) * (1.0 + ((0.07 * metal::sin(wave)) * blown)), sand);
    float _e415 = f.clouds.w;
    float _e422 = n.y;
    float _e440 = f.clouds.w;
    float snow = (metal::max(_e415, metal::smoothstep(0.4, 0.6, m_1.w)) * metal::smoothstep(0.34, 0.56, _e422 + ((_e63 - 0.5) * 0.25))) * (1.0 - (wood * metal::mix(0.35 * metal::smoothstep(0.45, 0.7, _e68), 0.9, _e440)));
    metal::float3 _e447 = a;
    float _e455 = f.clouds.w;
    a = metal::mix(_e447, metal::float3(0.035, 0.085, 0.085), (_e455 * metal::smoothstep(0.25, 0.75, wood)) * 0.85);
    metal::float3 _e463 = a;
    float _e475 = f.clouds.w;
    a = metal::mix(_e463, metal::mix(metal::float3(0.84, 0.89, 0.97), metal::float3(0.95, 0.97, 1.0), _e475), snow);
    metal::float3 _e478 = a;
    metal::float4 _e481 = f.water;
    a = metal::mix(_e478, _e481.xyz * (0.9 + (0.2 * _e68)), water);
    float _e495 = rough((xz_6 + metal::float2(0.004, 0.0)) * 22.0);
    float _e501 = rough((xz_6 - metal::float2(0.004, 0.0)) * 22.0);
    float _e508 = rough((xz_6 + metal::float2(0.0, 0.004)) * 22.0);
    float _e514 = rough((xz_6 - metal::float2(0.0, 0.004)) * 22.0);
    metal::float3 bump = metal::float3(_e495 - _e501, 0.0, _e508 - _e514);
    metal::float3 _e518 = n;
    n = metal::normalize((_e518 - ((bump * metal::mix(1.0, 0.4, metal::max(snow, sand))) * (1.0 - water))) - ((((metal::float3(0.86, 0.0, 0.5) * metal::cos(wave)) * blown) * 0.16) * sand));
    float _e546 = lit(metal::float3(xz_6.x, _e12.y + 0.012, xz_6.y), f, shadeT, held);
    metal::float3 _e547 = n;
    float _e548 = facing(_e547, f);
    float _e553 = f.paint.y;
    float sun_1 = metal::mix(0.45, _e548 * _e546, _e553);
    metal::float3 _e556 = a;
    metal::float2 _e559 = corner_1(xz_6, f);
    metal::float4 _e561 = openT.sample(held, _e559, metal::level(0.0));
    float _e565 = n.y;
    const auto _tmp_1 = Baked {metal::float4(_e556, _e561.x), metal::float4(sun_1, (_e565 * 0.5) + 0.5, 0.0, 1.0)};
    return bake_fOutput { _tmp_1.colour, _tmp_1.light };
}


struct sky_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct sky_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment sky_fOutput sky_f(
  sky_fInput varyings_2 [[stage_in]]
, metal::float4 at_4 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_1 = { at_4, varyings_2.uv_4 };
    metal::float3 c = {};
    float veil = {};
    bool local = {};
    metal::float3 _e2 = ray(v_1.uv, f);
    float _e3 = above(f);
    metal::float3 d_2 = metal::normalize(metal::float3(_e2.x, _e2.y + ((_e3 * 0.8) * metal::pow(1.0 - v_1.uv.y, 1.4)), _e2.z));
    metal::float4 _e21 = f.back0_;
    c = _e21.xyz;
    metal::float3 _e24 = c;
    metal::float4 _e27 = f.back1_;
    float _e32 = f.back0_.w;
    float _e36 = f.back1_.w;
    c = metal::mix(_e24, _e27.xyz, metal::smoothstep(_e32, _e36, d_2.y));
    metal::float3 _e40 = c;
    metal::float4 _e43 = f.back2_;
    float _e48 = f.back1_.w;
    float _e52 = f.back2_.w;
    c = metal::mix(_e40, _e43.xyz, metal::smoothstep(_e48, _e52, d_2.y));
    metal::float3 _e56 = c;
    metal::float4 _e59 = f.back3_;
    float _e64 = f.back2_.w;
    float _e68 = f.back3_.w;
    c = metal::mix(_e56, _e59.xyz, metal::smoothstep(_e64, _e68, d_2.y));
    metal::float3 _e72 = c;
    metal::float4 _e75 = f.back4_;
    float _e80 = f.back3_.w;
    float _e84 = f.back4_.w;
    c = metal::mix(_e72, _e75.xyz, metal::smoothstep(_e80, _e84, d_2.y));
    metal::float3 _e88 = c;
    metal::float4 _e91 = f.back5_;
    float _e96 = f.back4_.w;
    float _e100 = f.back5_.w;
    c = metal::mix(_e88, _e91.xyz, metal::smoothstep(_e96, _e100, d_2.y));
    metal::float3 _e104 = c;
    metal::float4 _e107 = f.back6_;
    float _e112 = f.back5_.w;
    float _e116 = f.back6_.w;
    c = metal::mix(_e104, _e107.xyz, metal::smoothstep(_e112, _e116, d_2.y));
    metal::float3 _e120 = c;
    metal::float4 _e123 = f.back7_;
    float _e128 = f.back6_.w;
    float _e132 = f.back7_.w;
    c = metal::mix(_e120, _e123.xyz, metal::smoothstep(_e128, _e132, d_2.y));
    metal::float4 _e138 = f.disc;
    float g = metal::max(0.0, metal::dot(d_2, _e138.xyz));
    metal::float3 _e143 = c;
    metal::float4 _e146 = f.sunC;
    c = _e143 + (_e146.xyz * ((((0.05 * metal::pow(g, 8.0)) + (0.22 * metal::pow(g, 70.0))) + (0.35 * metal::pow(g, 900.0))) + (1.4 * metal::smoothstep(0.9992, 0.9995, g))));
    float _e183 = f.eye.w;
    metal::float2 q_8 = ((d_2.xz / metal::float2(metal::max(0.05, d_2.y + 0.16))) * 0.1) + metal::float2(_e183 * 0.002, 0.0);
    metal::float2 _e195 = noise(metal::float3(q_8.x, 0.3, q_8.y * 2.2), noiseT, tiled);
    metal::float2 _e207 = noise(metal::float3(q_8.x * 3.1, 0.6, q_8.y * 6.0), noiseT, tiled);
    veil = (_e195.x * 0.6) + (_e207.y * 0.4);
    float _e213 = veil;
    veil = (metal::smoothstep(0.44, 0.62, _e213) * metal::smoothstep(-0.1, 0.04, d_2.y)) * metal::smoothstep(0.75, 0.15, d_2.y);
    metal::float2 _e241 = noise(metal::float3(q_8.x * 3.1, 0.6, (q_8.y * 6.0) + 0.1), noiseT, tiled);
    float warm = metal::smoothstep(0.0, 0.9, (metal::pow(g, 5.0) * 0.8) + (0.35 * _e241.y));
    metal::float3 _e249 = c;
    metal::float3 _e250 = c;
    metal::float4 _e258 = f.sunC;
    float _e266 = veil;
    c = metal::mix(_e249, metal::mix(_e250 * metal::float3(0.72, 0.62, 0.7), _e258.xyz * metal::float3(1.0, 0.82, 0.72), warm), _e266 * 0.75);
    if (_e3 > 0.0) {
        float _e277 = f.paint.x;
        local = _e277 < 2.0;
    } else {
        local = false;
    }
    bool _e281 = local;
    if (_e281) {
        metal::float3 _e282 = c;
        c = _e282 * metal::mix(metal::float3(1.0), metal::float3(0.3, 0.3, 0.46), _e3 * metal::smoothstep(-0.15, -0.85, d_2.y));
        if (_e2.y < 0.0) {
            metal::float4 _e301 = f.eye;
            float _e306 = f.eye.y;
            metal::float3 p_18 = _e301.xyz + (_e2 * (-(_e306) / _e2.y));
            metal::float4 _e316 = f.disc;
            float sunward = (metal::dot(metal::normalize(p_18.xz), metal::normalize(_e316.xz)) * 0.5) + 0.5;
            metal::float3 _e324 = c;
            metal::float4 _e327 = f.sunC;
            float _e341 = rim(p_18.xz, f);
            c = _e324 + ((((_e327.xyz * metal::float3(1.0, 0.62, 0.5)) * _e3) * metal::mix(0.05, 0.42, sunward * sunward)) * metal::exp(-(metal::max(0.0, _e341 - 0.94)) * 5.0));
        }
    }
    metal::float3 _e352 = c;
    const auto _tmp_2 = Solid {metal::float4(_e352, 1.0), metal::float4(0.0)};
    return sky_fOutput { _tmp_2.colour, _tmp_2.near };
}


struct ground_vInput {
    metal::float3 p [[attribute(0)]];
};
struct ground_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
};
vertex ground_vOutput ground_v(
  ground_vInput varyings_3 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto p = varyings_3.p;
    metal::float4x4 _e3 = f.clip;
    const auto _tmp_3 = Ground {_e3 * metal::float4(p, 1.0), p};
    return ground_vOutput { _tmp_3.at, _tmp_3.p };
}


struct ground_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
};
struct ground_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment ground_fOutput ground_f(
  ground_fInput varyings_4 [[stage_in]]
, metal::float4 at_5 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> colourT [[texture(4)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::texture2d<float, metal::access::sample> feetT [[texture(16)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Ground v_2 = { at_5, varyings_4.p_15 };
    metal::float3 a_1 = {};
    metal::float3 c_1 = {};
    bool local_1 = {};
    metal::float4 _e5 = f.ground;
    metal::float2 uv_5 = ((v_2.p.xz / _e5.xy) * 0.5) + metal::float2(0.5);
    metal::float4 own_1 = colourT.sample(held, uv_5);
    a_1 = own_1.xyz;
    metal::float4 _e20 = lightT.sample(held, uv_5);
    metal::float2 l_1 = _e20.xy;
    metal::float4 _e34 = noiseT.sample(tiled, metal::float3(v_2.p.x * 5.3, 0.21, v_2.p.z * 5.3));
    metal::float4 _e48 = noiseT.sample(tiled, metal::float3(v_2.p.z * 9.7, 0.63, v_2.p.x * 9.7));
    float fine = _e34.y + _e48.y;
    metal::float3 _e51 = a_1;
    a_1 = _e51 * (0.74 + (0.36 * fine));
    float _e62 = f.ground.w;
    float _e67 = f.paint.z;
    float metres = (v_2.p.y / _e62) + _e67;
    float _e69 = metal::fwidth(metres);
    float slope = _e69 / 20.0;
    metal::float2 q_9 = metal::abs(metal::fract(metal::float2(metres / 20.0, metres / 100.0) - metal::float2(0.5)) - metal::float2(0.5));
    float minor = 1.0 - metal::smoothstep(0.0, 1.3, q_9.x / metal::max(slope, 0.00001));
    float major = 1.0 - metal::smoothstep(0.0, 1.6, q_9.y / metal::max(slope * 0.2, 0.00001));
    metal::float3 _e105 = a_1;
    float _e109 = f.paint.x;
    a_1 = _e105 * (1.0 - (_e109 * metal::max((minor * 0.16) * metal::smoothstep(0.35, 0.1, slope), (major * 0.34) * metal::smoothstep(1.6, 0.4, slope))));
    float _e129 = under(v_2.p, f, noiseT, tiled);
    float sun_2 = l_1.x * _e129;
    metal::float4 _e134 = feetT.sample(held, uv_5);
    float _e137 = depth(own_1.w, _e134.x, own_1.xyz);
    metal::float3 cool = metal::pow(metal::float3(_e137), metal::float3(1.12, 1.0, 0.84));
    metal::float3 _e144 = a_1;
    metal::float4 _e147 = f.sunC;
    float _e152 = f.sun.w;
    metal::float3 _e161 = around(l_1.y, f);
    metal::float3 _e165 = tone(_e144 * ((((_e147.xyz * _e152) * sun_2) * metal::mix(metal::float3(1.0), cool, 0.65)) + (_e161 * cool)), f);
    c_1 = _e165;
    metal::float4 _e170 = coverT.sample(held, uv_5, metal::level(0.0));
    float wet = metal::smoothstep(0.35, 0.65, _e170.z);
    if (wet > 0.0) {
        float _e182 = f.paint.x;
        local_1 = _e182 < 2.0;
    } else {
        local_1 = false;
    }
    bool _e186 = local_1;
    if (_e186) {
        metal::float3 _e187 = c_1;
        metal::float3 _e189 = lake(v_2.p, uv_5, sun_2, f, noiseT, coverT, held, tiled);
        c_1 = metal::mix(_e187, _e189, wet);
    }
    metal::float3 _e191 = c_1;
    float _e194 = rim(v_2.p.xz, f);
    Solid _e201 = solid(_e191, 1.0 - metal::smoothstep(0.89, 0.995, _e194), v_2.p, f);
    const auto _tmp_4 = _e201;
    return ground_fOutput { _tmp_4.colour, _tmp_4.near };
}

uint naga_f2u32(float value) {
    return static_cast<uint>(metal::clamp(value, 0.0, 4294967000.0));
}

uint naga_mod(uint lhs, uint rhs) {
    return lhs % metal::select(rhs, 1u, rhs == 0u);
}

uint naga_div(uint lhs, uint rhs) {
    return lhs / metal::select(rhs, 1u, rhs == 0u);
}


struct tree_vInput {
    metal::float4 place [[attribute(0)]];
    metal::float4 kind [[attribute(1)]];
};
struct tree_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 colour [[user(loc1), center_perspective]];
    metal::float3 light [[user(loc2), center_perspective]];
    float open [[user(loc3), center_perspective]];
};
vertex tree_vOutput tree_v(
  tree_vInput varyings_5 [[stage_in]]
, uint i_1 [[vertex_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> tintT [[texture(14)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const auto place = varyings_5.place;
    const auto kind = varyings_5.kind;
    float low = 0.0;
    float wide = 0.0;
    float y = 0.0;
    float lean = 0.3;
    uint side = 0u;
    uint corner = 0u;
    metal::float3 stretch = {};
    float open = 1.0;
    bool local_2 = {};
    bool local_3 = {};
    bool local_4 = {};
    bool local_5 = {};
    bool local_6 = {};
    metal::float3 tint = {};
    uint shape_1 = naga_f2u32(kind.w + 0.5);
    metal::float4 _e21 = f.plantB;
    stretch = _e21.yzy;
    if (shape_1 == 0u) {
        bool upper = i_1 >= 18u;
        side = naga_div(naga_mod(i_1, 18u), 3u);
        corner = naga_mod(i_1, 3u);
        float _e39 = f.plantA.x;
        float _e43 = f.plantA.y;
        wide = upper ? _e43 : _e39;
        float _e48 = f.plantA.z;
        float _e52 = f.plantA.w;
        float tall = upper ? _e52 : _e48;
        float _e57 = f.plantB.x;
        low = upper ? _e57 : 0.0;
        float _e60 = wide;
        lean = (_e60 / tall) + 0.3;
        float _e64 = low;
        float _e65 = low;
        uint _e67 = corner;
        y = (_e67 == 2u) ? (_e65 + tall) : _e64;
        uint _e77 = corner;
        open = (_e77 == 2u) ? (upper ? 1.26 : 0.98) : (upper ? 0.64 : 0.4);
        uint _e81 = corner;
        if (_e81 == 2u) {
            wide = 0.0;
        }
        if (i_1 >= 36u) {
            wide = 0.0;
            y = 0.0;
        }
    } else {
        metal::float4 form = f.shapes.inner[shape_1 - 1u];
        stretch = metal::float3(1.0);
        if (i_1 < 36u) {
            side = naga_div(i_1, 6u);
            uint k_5 = naga_mod(i_1, 6u);
            if (!((k_5 == 2u))) {
                local_2 = k_5 == 4u;
            } else {
                local_2 = true;
            }
            bool _e111 = local_2;
            if (!(_e111)) {
                local_3 = k_5 == 5u;
            } else {
                local_3 = true;
            }
            bool above_1 = local_3;
            if (!((k_5 == 1u))) {
                local_4 = k_5 == 3u;
            } else {
                local_4 = true;
            }
            bool _e129 = local_4;
            if (!(_e129)) {
                local_5 = k_5 == 4u;
            } else {
                local_5 = true;
            }
            bool _e136 = local_5;
            corner = _e136 ? 1u : 0u;
            wide = above_1 ? form.y : form.x;
            y = above_1 ? form.z : 0.0;
            lean = above_1 ? 0.8 : 0.25;
            open = above_1 ? 0.95 : 0.42;
        } else {
            side = naga_div(i_1 - 36u, 3u);
            corner = naga_mod(i_1, 3u);
            uint _e157 = corner;
            wide = (_e157 == 2u) ? 0.0 : form.y;
            uint _e164 = corner;
            y = (_e164 == 2u) ? form.w : form.z;
            uint _e168 = corner;
            lean = (_e168 == 2u) ? 9.0 : 0.8;
            uint _e174 = corner;
            open = (_e174 == 2u) ? 1.22 : 0.95;
        }
        if (shape_1 == 4u) {
            uint _e182 = side;
            uint _e185 = corner;
            float _e199 = hash(metal::float2(static_cast<float>(naga_mod(_e182 + ((_e185 == 1u) ? 1u : 0u), 6u)) + 1.0, kind.x + 1.0));
            float _e200 = wide;
            wide = _e200 * (0.62 + (0.6 * _e199));
            float _e206 = y;
            y = _e206 * (0.8 + (0.4 * _e199));
        }
    }
    uint _e212 = corner;
    if (_e212 == 2u) {
        float _e217 = wide;
        local_6 = _e217 == 0.0;
    } else {
        local_6 = false;
    }
    bool tip = local_6;
    float _e224 = rim(place.xz, f);
    float size = place.w * (1.0 - metal::smoothstep(0.88, 0.96, _e224));
    uint _e231 = side;
    uint _e234 = corner;
    float turn = (static_cast<float>(_e231 + ((_e234 == 1u) ? 1u : 0u)) * 1.0471976) + kind.x;
    metal::float2 out = metal::float2(metal::cos(turn), -(metal::sin(turn)));
    float _e248 = wide;
    float _e250 = y;
    metal::float3 local_14 = metal::float3(out * _e248, _e250).xzy;
    metal::float3 _e255 = stretch;
    metal::float3 p_19 = place.xyz + ((local_14 * size) * _e255);
    uint _e258 = side;
    float half_side = ((static_cast<float>(_e258) * 1.0471976) + 0.5235988) + kind.x;
    float _e271 = lean;
    metal::float3 n_10 = metal::normalize(metal::float3(tip ? metal::float2(metal::cos(half_side), -(metal::sin(half_side))) : out, _e271).xzy);
    metal::float4 _e282 = f.plants.inner[naga_f2u32(kind.y) & 7u];
    tint = _e282.xyz;
    if (shape_1 == 4u) {
        metal::float4 _e290 = f.ground;
        metal::float4 _e298 = measured(((place.xz / _e290.xy) * 0.5) + metal::float2(0.5), tintT, held);
        metal::float3 _e299 = tint;
        float _e307 = f.earth.x;
        tint = metal::mix(_e299, _e298.xyz * 0.92, _e298.w * _e307);
    }
    float _e313 = f.clouds.w;
    float white = (_e313 * 0.62) * metal::smoothstep(0.55, 1.05, (kind.z * 0.55) + (n_10.y * 0.7));
    metal::float3 _e327 = tint;
    metal::float3 _e328 = tint;
    float _e337 = f.clouds.w;
    tint = metal::mix(_e327, _e328 * metal::float3(0.42, 0.62, 0.86), _e337);
    metal::float4 _e340 = shade(place.xz, f, shadeT, held);
    float up_4 = metal::sqrt(metal::max(0.0, (1.0 - (_e340.z * _e340.z)) - (_e340.w * _e340.w)));
    float _e356 = facing(metal::float3(_e340.z, up_4, _e340.w), f);
    float _e361 = facing(metal::float3(0.0, 1.0, 0.0), f);
    float _e369 = f.paint.y;
    float slope_1 = metal::mix(1.0, metal::clamp(_e356 / _e361, 0.4, 1.6), 0.75 * _e369);
    float _e375 = y;
    float _e386 = lit(place.xyz + metal::float3(0.0, ((_e375 * place.w) * 1.3) + 0.02, 0.0), f, shadeT, held);
    float reach_2 = metal::mix(0.18, 1.0, _e386);
    metal::float4x4 _e392 = f.clip;
    metal::float3 _e396 = tint;
    float _e403 = under(place.xyz, f, noiseT, tiled);
    metal::float3 _e405 = light(n_10, reach_2 * _e403, f);
    float _e407 = open;
    const auto _tmp_5 = Tree {_e392 * metal::float4(p_19, 1.0), p_19, metal::mix(_e396, metal::float3(0.88, 0.93, 1.0), white), _e405 * slope_1, _e407};
    return tree_vOutput { _tmp_5.at, _tmp_5.p, _tmp_5.colour, _tmp_5.light, _tmp_5.open };
}


struct tree_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    metal::float3 colour_3 [[user(loc1), center_perspective]];
    metal::float3 light_1 [[user(loc2), center_perspective]];
    float open_2 [[user(loc3), center_perspective]];
};
struct tree_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment tree_fOutput tree_f(
  tree_fInput varyings_6 [[stage_in]]
, metal::float4 at_6 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Tree v_3 = { at_6, varyings_6.p_15, varyings_6.colour_3, varyings_6.light_1, varyings_6.open_2 };
    metal::float3 _e4 = tone(v_3.colour * v_3.light, f);
    Solid _e9 = solid(_e4 * v_3.open, 1.0, v_3.p, f);
    const auto _tmp_6 = _e9;
    return tree_fOutput { _tmp_6.colour, _tmp_6.near };
}


struct plant_foot_vInput {
    metal::float4 place_1 [[attribute(0)]];
    metal::float4 kind_1 [[attribute(1)]];
};
struct plant_foot_vOutput {
    metal::float4 at [[position]];
    metal::float2 q [[user(loc0), center_perspective]];
    float dark [[user(loc1), center_perspective]];
};
vertex plant_foot_vOutput plant_foot_v(
  plant_foot_vInput varyings_7 [[stage_in]]
, uint i_2 [[vertex_id]]
, constant Frame& f [[buffer(0)]]
) {
    const auto place_1 = varyings_7.place_1;
    const auto kind_1 = varyings_7.kind_1;
    float wide_1 = {};
    metal::float2 q_10 = type_14 {{metal::float2(-1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[naga_mod(i_2, 6u)];
    uint shape_2 = naga_f2u32(kind_1.w + 0.5);
    float _e32 = f.plantA.x;
    float _e36 = f.plantB.y;
    wide_1 = _e32 * _e36;
    if (shape_2 > 0u) {
        float _e47 = f.shapes.inner[shape_2 - 1u].x;
        wide_1 = metal::max(_e47, 0.16);
    }
    float _e51 = wide_1;
    float r_1 = (place_1.w * _e51) * 2.1;
    metal::float4 _e58 = f.sun;
    Foot _e68 = foot((place_1.xz - ((metal::normalize(_e58.xz) * r_1) * 0.3)) + (q_10 * r_1), q_10, 0.8, f);
    const auto _tmp_7 = _e68;
    return plant_foot_vOutput { _tmp_7.at, _tmp_7.q, _tmp_7.dark };
}


struct block_foot_vInput {
    metal::float4 a_2 [[attribute(0)]];
};
struct block_foot_vOutput {
    metal::float4 at [[position]];
    metal::float2 q [[user(loc0), center_perspective]];
    float dark [[user(loc1), center_perspective]];
};
vertex block_foot_vOutput block_foot_v(
  block_foot_vInput varyings_8 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_2 = varyings_8.a_2;
    float up_5 = metal::floor(a_2.w / 4096.0);
    float way_1 = metal::fmod(a_2.w, 512.0);
    float turn_1 = way_1 * 0.024543693;
    metal::float2 out_1 = (way_1 > 255.5) ? metal::float2(0.0) : metal::float2(metal::cos(turn_1), metal::sin(turn_1));
    Foot _e29 = foot(a_2.xz + ((out_1 * 0.04) * up_5), metal::float2(0.0), 0.75 * (1.0 - up_5), f);
    const auto _tmp_8 = _e29;
    return block_foot_vOutput { _tmp_8.at, _tmp_8.q, _tmp_8.dark };
}


struct lift_foot_vInput {
    metal::float3 p_1 [[attribute(0)]];
    metal::float3 n_1 [[attribute(1)]];
    metal::float3 colour [[attribute(2)]];
};
struct lift_foot_vOutput {
    metal::float4 at [[position]];
    metal::float2 q [[user(loc0), center_perspective]];
    float dark [[user(loc1), center_perspective]];
};
vertex lift_foot_vOutput lift_foot_v(
  lift_foot_vInput varyings_9 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto p_1 = varyings_9.p_1;
    const auto n_1 = varyings_9.n_1;
    const auto colour = varyings_9.colour;
    metal::float4 _e5 = shade(p_1.xz, f, shadeT, held);
    float up_6 = metal::smoothstep(0.0, 0.05, p_1.y - _e5.y);
    Foot _e23 = foot(p_1.xz + ((n_1.xz * 0.045) * up_6), metal::float2(0.0), 0.75 * (1.0 - up_6), f);
    const auto _tmp_9 = _e23;
    return lift_foot_vOutput { _tmp_9.at, _tmp_9.q, _tmp_9.dark };
}


struct foot_fInput {
    metal::float2 q_3 [[user(loc0), center_perspective]];
    float dark_1 [[user(loc1), center_perspective]];
};
struct foot_fOutput {
    metal::float4 member_10 [[color(0)]];
};
fragment foot_fOutput foot_f(
  foot_fInput varyings_10 [[stage_in]]
, metal::float4 at_7 [[position]]
) {
    const Foot v_4 = { at_7, varyings_10.q_3, varyings_10.dark_1 };
    float a_19 = metal::max(0.0, 1.0 - metal::dot(v_4.q, v_4.q));
    return foot_fOutput { metal::float4(0.0, 0.0, 0.0, (v_4.dark * a_19) * a_19) };
}


struct lift_vInput {
    metal::float3 p_2 [[attribute(0)]];
    metal::float3 n_2 [[attribute(1)]];
    metal::float3 colour_1 [[attribute(2)]];
};
struct lift_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), center_perspective]];
    metal::float3 colour [[user(loc2), center_perspective]];
};
vertex lift_vOutput lift_v(
  lift_vInput varyings_11 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto p_2 = varyings_11.p_2;
    const auto n_2 = varyings_11.n_2;
    const auto colour_1 = varyings_11.colour_1;
    metal::float4 _e4 = closer(p_2, 0.004, f);
    const auto _tmp_10 = Lift {_e4, p_2, n_2, colour_1};
    return lift_vOutput { _tmp_10.at, _tmp_10.p, _tmp_10.n, _tmp_10.colour };
}


struct lift_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    metal::float3 n_6 [[user(loc1), center_perspective]];
    metal::float3 colour_3 [[user(loc2), center_perspective]];
};
struct lift_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment lift_fOutput lift_f(
  lift_fInput varyings_12 [[stage_in]]
, metal::float4 at_8 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Lift v_5 = { at_8, varyings_12.p_15, varyings_12.n_6, varyings_12.colour_3 };
    float _e3 = rim(v_5.p.xz, f);
    if (_e3 > 0.94) {
        metal::discard_fragment();
    }
    float _e14 = lit(v_5.p + metal::float3(0.0, 0.02, 0.0), f, shadeT, held);
    float _e19 = under(v_5.p, f, noiseT, tiled);
    metal::float3 _e21 = light(metal::normalize(v_5.n), metal::mix(0.5, 1.0, _e14) * _e19, f);
    metal::float3 _e27 = tone(v_5.colour * metal::max(_e21, metal::float3(0.62)), f);
    Solid _e30 = solid(_e27, 1.0, v_5.p, f);
    const auto _tmp_11 = _e30;
    return lift_fOutput { _tmp_11.colour, _tmp_11.near };
}


struct trail_edge_vInput {
    metal::float4 a_3 [[attribute(0)]];
    metal::float4 b [[attribute(1)]];
};
struct trail_edge_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
vertex trail_edge_vOutput trail_edge_v(
  trail_edge_vInput varyings_13 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_3 = varyings_13.a_3;
    const auto b = varyings_13.b;
    Strip _e8 = strip(a_3.xy, a_3.zw, b.x, b.y * 1.9, f, shadeT, held);
    const auto _tmp_12 = _e8;
    return trail_edge_vOutput { _tmp_12.at, _tmp_12.p, _tmp_12.across, _tmp_12.faint };
}


struct trail_vInput {
    metal::float4 a_4 [[attribute(0)]];
    metal::float4 b_1 [[attribute(1)]];
};
struct trail_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
vertex trail_vOutput trail_v(
  trail_vInput varyings_14 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_4 = varyings_14.a_4;
    const auto b_1 = varyings_14.b_1;
    Strip _e6 = strip(a_4.xy, a_4.zw, b_1.x, b_1.y, f, shadeT, held);
    const auto _tmp_13 = _e6;
    return trail_vOutput { _tmp_13.at, _tmp_13.p, _tmp_13.across, _tmp_13.faint };
}


struct trail_edge_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct trail_edge_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment trail_edge_fOutput trail_edge_f(
  trail_edge_fInput varyings_15 [[stage_in]]
, metal::float4 at_9 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_6 = { at_9, varyings_15.p_15, varyings_15.across_1, varyings_15.faint };
    metal::float4 _e3 = f.trailEdge;
    Solid _e4 = worn(v_6, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_14 = _e4;
    return trail_edge_fOutput { _tmp_14.colour, _tmp_14.near };
}


struct trail_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct trail_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment trail_fOutput trail_f(
  trail_fInput varyings_16 [[stage_in]]
, metal::float4 at_10 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_7 = { at_10, varyings_16.p_15, varyings_16.across_1, varyings_16.faint };
    metal::float4 _e3 = f.trail;
    Solid _e4 = worn(v_7, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_15 = _e4;
    return trail_fOutput { _tmp_15.colour, _tmp_15.near };
}


struct street_vInput {
    metal::float4 a_5 [[attribute(0)]];
    metal::float4 b_2 [[attribute(1)]];
};
struct street_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
vertex street_vOutput street_v(
  street_vInput varyings_17 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_5 = varyings_17.a_5;
    const auto b_2 = varyings_17.b_2;
    Strip s = {};
    Strip _e6 = strip(a_5.xy, a_5.zw, b_2.x, b_2.y, f, shadeT, held);
    s = _e6;
    metal::float3 _e10 = s.p;
    metal::float4 _e12 = closer(_e10, 0.05, f);
    s.at = _e12;
    metal::float3 _e14 = s.p;
    metal::float4 _e17 = f.eye;
    float _e23 = f.size.w;
    float pixel_1 = metal::distance(_e14, _e17.xyz) * _e23;
    s.faint = b_2.w * metal::smoothstep(0.35, 1.6, b_2.y / pixel_1);
    Strip _e33 = s;
    const auto _tmp_16 = _e33;
    return street_vOutput { _tmp_16.at, _tmp_16.p, _tmp_16.across, _tmp_16.faint };
}


struct street_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct street_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment street_fOutput street_f(
  street_fInput varyings_18 [[stage_in]]
, metal::float4 at_11 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_8 = { at_11, varyings_18.p_15, varyings_18.across_1, varyings_18.faint };
    metal::float4 _e3 = f.street;
    Solid _e4 = worn(v_8, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_17 = _e4;
    return street_fOutput { _tmp_17.colour, _tmp_17.near };
}


struct block_vInput {
    metal::float4 a_6 [[attribute(0)]];
};
struct block_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float up [[user(loc1), center_perspective]];
    metal::float3 n [[user(loc2), flat]];
    float tone [[user(loc3), flat]];
};
vertex block_vOutput block_v(
  block_vInput varyings_19 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_6 = varyings_19.a_6;
    float up_7 = metal::floor(a_6.w / 4096.0);
    float tone_1 = metal::floor((a_6.w - (up_7 * 4096.0)) / 512.0);
    float way_2 = (a_6.w - (up_7 * 4096.0)) - (tone_1 * 512.0);
    float turn_2 = way_2 * 0.024543693;
    metal::float3 n_11 = (way_2 > 255.5) ? metal::float3(0.0, 1.0, 0.0) : metal::float3(metal::cos(turn_2), 0.0, metal::sin(turn_2));
    metal::float4 _e35 = shade(a_6.xz, f, shadeT, held);
    float _e40 = rim(a_6.xz, f);
    metal::float3 p_20 = metal::float3(a_6.x, metal::mix(a_6.y, _e35.y - 0.01, metal::smoothstep(0.86, 0.94, _e40)), a_6.z);
    metal::float4x4 _e49 = f.clip;
    const auto _tmp_18 = Block {_e49 * metal::float4(p_20, 1.0), p_20, up_7, n_11, tone_1};
    return block_vOutput { _tmp_18.at, _tmp_18.p, _tmp_18.up, _tmp_18.n, _tmp_18.tone };
}


struct block_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    float up_4 [[user(loc1), center_perspective]];
    metal::float3 n_6 [[user(loc2), flat]];
    float tone_1 [[user(loc3), flat]];
};
struct block_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment block_fOutput block_f(
  block_fInput varyings_20 [[stage_in]]
, metal::float4 at_12 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Block v_9 = { at_12, varyings_20.p_15, varyings_20.up_4, varyings_20.n_6, varyings_20.tone_1 };
    metal::float3 c_2 = {};
    metal::float3 shown = {};
    float _e3 = rim(metal::float3(v_9.p).xz, f);
    if (_e3 > 0.94) {
        metal::discard_fragment();
    }
    float roof = metal::step(0.5, v_9.n[1]);
    metal::float4 _e13 = f.eye;
    float _e19 = f.size.w;
    float pixel_2 = metal::distance(v_9.p, _e13.xyz) * _e19;
    float far_2 = metal::smoothstep(0.004, 0.016, pixel_2);
    float tone_2 = metal::mix(v_9.tone / 7.0, 0.35, far_2 * 0.7);
    metal::float4 _e33 = f.wallA;
    metal::float4 _e37 = f.wallB;
    metal::float4 _e42 = f.roof;
    metal::float4 _e46 = f.wallB;
    c_2 = metal::mix(metal::mix(_e33.xyz, _e37.xyz, tone_2), metal::mix(_e42.xyz, _e46.xyz, 0.05 + (0.22 * tone_2)), roof);
    float _e60 = f.ground.w;
    float metres_1 = v_9.p[1] / _e60;
    float _e74 = f.ground.w;
    float along = metal::dot(metal::float3(v_9.p).xz, metal::float2(-(v_9.n[2]), v_9.n[0])) / _e74;
    metal::float2 grid = metal::float2(along / 6.5, metres_1 / 6.0);
    float _e82 = metal::fwidth(grid.x);
    float _e84 = metal::fwidth(grid.y);
    float fine_1 = metal::max(_e82, _e84);
    metal::float2 q_11 = metal::abs(metal::fract(grid) - metal::float2(0.5));
    float glass = (((1.0 - roof) * metal::smoothstep(0.34, 0.26, q_11.x)) * metal::smoothstep(0.3, 0.22, q_11.y)) * metal::smoothstep(0.55, 0.2, fine_1);
    metal::float3 _e107 = c_2;
    c_2 = _e107 * (1.0 - (0.22 * glass));
    metal::float3 _e113 = c_2;
    float _e121 = f.clouds.w;
    c_2 = metal::mix(_e113, metal::float3(0.9, 0.93, 0.99), _e121 * roof);
    float deep_1 = metal::mix(0.62, 1.0, metal::smoothstep(0.0, 0.9, v_9.up));
    metal::float4 _e133 = shade(metal::float3(v_9.p).xz, f, shadeT, held);
    metal::float3 lean_1 = metal::normalize(metal::float3(_e133.z * 1.6, 1.0, _e133.w * 1.6));
    metal::float3 n_12 = metal::normalize(metal::mix(v_9.n, lean_1, metal::max(roof, far_2 * 0.6)));
    float _e155 = lit(v_9.p + metal::float3(0.0, 0.02, 0.0), f, shadeT, held);
    float _e157 = under(v_9.p, f, noiseT, tiled);
    metal::float3 _e159 = light(n_12, _e155 * _e157, f);
    metal::float3 l_2 = _e159 * deep_1;
    metal::float3 _e161 = c_2;
    metal::float3 _e168 = tone(_e161 * metal::max(l_2, metal::float3(0.3, 0.28, 0.32)), f);
    shown = _e168;
    float _e174 = hash(metal::floor(grid) + metal::float2(v_9.tone));
    float _e181 = f.roof.w;
    float lamp = (metal::step(0.72, _e174) * glass) * _e181;
    metal::float3 _e183 = shown;
    shown = metal::mix(_e183, metal::float3(1.0, 0.72, 0.36), lamp);
    metal::float3 _e189 = shown;
    Solid _e192 = solid(_e189, 1.0, v_9.p, f);
    const auto _tmp_19 = _e192;
    return block_fOutput { _tmp_19.colour, _tmp_19.near };
}


struct touch_vInput {
    metal::float4 a_7 [[attribute(0)]];
    metal::float4 b_3 [[attribute(1)]];
};
struct touch_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float along [[user(loc2), center_perspective]];
};
vertex touch_vOutput touch_v(
  touch_vInput varyings_21 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_7 = varyings_21.a_7;
    const auto b_3 = varyings_21.b_3;
    metal::float4 _e4 = f.sun;
    float _e11 = f.size.z;
    metal::float2 away = (-(metal::normalize(_e4.xz)) * _e11) * 1.2;
    float _e27 = f.ahead.w;
    float _e34 = f.size.z;
    metal::float2 xz_7 = (a_7.xy + away) + ((a_7.zw * ((b_3.x * 2.6) + ((b_3.w * 2.0) * _e27))) * _e34);
    metal::float4 _e38 = shade(xz_7, f, shadeT, held);
    metal::float3 p_21 = metal::float3(xz_7.x, _e38.y + 0.002, xz_7.y);
    metal::float4 _e45 = closer(p_21, 0.03, f);
    const auto _tmp_20 = Dark {_e45, p_21, b_3.x, b_3.z};
    return touch_vOutput { _tmp_20.at, _tmp_20.p, _tmp_20.across, _tmp_20.along };
}


struct touch_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float along [[user(loc2), center_perspective]];
};
struct touch_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment touch_fOutput touch_f(
  touch_fInput varyings_22 [[stage_in]]
, metal::float4 at_13 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Dark v_10 = { at_13, varyings_22.p_15, varyings_22.across_1, varyings_22.along };
    float _e5 = f.head.w;
    if (v_10.along > _e5) {
        metal::discard_fragment();
    }
    float a_20 = 1.0 - (v_10.across * v_10.across);
    Solid _e19 = solid(metal::float3(0.03, 0.02, 0.03), 0.6 * a_20, v_10.p, f);
    const auto _tmp_21 = _e19;
    return touch_fOutput { _tmp_21.colour, _tmp_21.near };
}


struct letter_vInput {
    metal::float4 a_8 [[attribute(0)]];
    metal::float2 b_4 [[attribute(1)]];
};
struct letter_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float2 uv [[user(loc1), center_perspective]];
    float strength [[user(loc2), center_perspective]];
};
vertex letter_vOutput letter_v(
  letter_vInput varyings_23 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_8 = varyings_23.a_8;
    const auto b_4 = varyings_23.b_4;
    metal::float3 p_22 = metal::float3(a_8.x, b_4.x, a_8.y);
    uint i_9 = naga_f2u32(b_4.y + 0.5);
    float s_4 = f.names.inner[naga_div(i_9, 4u)][naga_mod(i_9, 4u)];
    metal::float4 _e25 = closer(p_22, 0.12, f);
    metal::float4 at_14 = (s_4 > 0.0) ? _e25 : metal::float4(0.0, 0.0, -2.0, 1.0);
    const auto _tmp_22 = Letter {at_14, p_22, a_8.zw, s_4};
    return letter_vOutput { _tmp_22.at, _tmp_22.p, _tmp_22.uv, _tmp_22.strength };
}


struct letter_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    metal::float2 uv_4 [[user(loc1), center_perspective]];
    float strength [[user(loc2), center_perspective]];
};
struct letter_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment letter_fOutput letter_f(
  letter_fInput varyings_24 [[stage_in]]
, metal::float4 at_15 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Letter v_11 = { at_15, varyings_24.p_15, varyings_24.uv_4, varyings_24.strength };
    metal::float4 _e4 = wordsT.sample(held, v_11.uv);
    metal::float2 w_1 = _e4.xy;
    float _e16 = lit(v_11.p + metal::float3(0.0, 0.012, 0.0), f, shadeT, held);
    float _e18 = under(v_11.p, f, noiseT, tiled);
    metal::float3 _e20 = light(metal::float3(0.0, 1.0, 0.0), _e16 * _e18, f);
    float _e26 = f.nameEdge.w;
    float a_21 = metal::max(w_1.x, w_1.y * _e26);
    metal::float4 _e31 = f.nameEdge;
    metal::float4 _e35 = f.nameInk;
    metal::float3 _e42 = painted(metal::mix(_e31.xyz, _e35.xyz, w_1.x), metal::min(_e20, metal::float3(1.3)), f);
    Solid _e46 = solid(_e42, a_21 * v_11.strength, v_11.p, f);
    const auto _tmp_23 = _e46;
    return letter_fOutput { _tmp_23.colour, _tmp_23.near };
}


struct line_vInput {
    metal::float4 a_9 [[attribute(0)]];
    metal::float4 side_1 [[attribute(1)]];
    metal::float4 up [[attribute(2)]];
    metal::float4 c_3 [[attribute(3)]];
};
struct line_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), center_perspective]];
    metal::float3 colour [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen [[user(loc4), center_perspective]];
};
vertex line_vOutput line_v(
  line_vInput varyings_25 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_9 = varyings_25.a_9;
    const auto side_1 = varyings_25.side_1;
    const auto up = varyings_25.up;
    const auto c_3 = varyings_25.c_3;
    Line _e6 = band(a_9, side_1, up, c_3, 1.0, 0.25, f, shadeT, held);
    const auto _tmp_24 = _e6;
    return line_vOutput { _tmp_24.at, _tmp_24.p, _tmp_24.n, _tmp_24.colour, _tmp_24.along, _tmp_24.seen };
}


struct line_edge_vInput {
    metal::float4 a_10 [[attribute(0)]];
    metal::float4 side_2 [[attribute(1)]];
    metal::float4 up_1 [[attribute(2)]];
    metal::float4 c_4 [[attribute(3)]];
};
struct line_edge_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), center_perspective]];
    metal::float3 colour [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen [[user(loc4), center_perspective]];
};
vertex line_edge_vOutput line_edge_v(
  line_edge_vInput varyings_26 [[stage_in]]
, uint i_3 [[instance_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_10 = varyings_26.a_10;
    const auto side_2 = varyings_26.side_2;
    const auto up_1 = varyings_26.up_1;
    const auto c_4 = varyings_26.c_4;
    metal::float4 _e7 = f.lineRim;
    metal::float4 _e11 = f.lineEdge;
    metal::float3 edge_1 = (i_3 == 1u) ? _e11.xyz : _e7.xyz;
    Line _e24 = band(a_10, side_2, up_1, metal::float4(edge_1, c_4.w), (i_3 == 1u) ? 1.5 : 1.85, 0.24, f, shadeT, held);
    const auto _tmp_25 = _e24;
    return line_edge_vOutput { _tmp_25.at, _tmp_25.p, _tmp_25.n, _tmp_25.colour, _tmp_25.along, _tmp_25.seen };
}


struct line_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    metal::float3 n_6 [[user(loc1), center_perspective]];
    metal::float3 colour_3 [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen_1 [[user(loc4), center_perspective]];
};
struct line_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment line_fOutput line_f(
  line_fInput varyings_27 [[stage_in]]
, metal::float4 at_16 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Line v_12 = { at_16, varyings_27.p_15, varyings_27.n_6, varyings_27.colour_3, varyings_27.along, varyings_27.seen_1 };
    bool local_7 = {};
    metal::float3 c_5 = {};
    float _e5 = f.head.w;
    if (!((v_12.along > _e5))) {
        local_7 = v_12.seen < 0.5;
    } else {
        local_7 = true;
    }
    bool _e14 = local_7;
    if (_e14) {
        metal::discard_fragment();
    }
    metal::float3 n_13 = metal::normalize(v_12.n);
    float _e23 = lit(v_12.p + metal::float3(0.0, 0.03, 0.0), f, shadeT, held);
    float _e28 = under(v_12.p, f, noiseT, tiled);
    metal::float3 _e30 = light(n_13, metal::mix(0.55, 1.0, _e23) * _e28, f);
    float _e34 = f.head.w;
    float _e40 = f.head.w;
    float _e46 = f.head.w;
    float head = metal::smoothstep(_e34 - 0.012, _e40, v_12.along) * metal::step(_e46, 0.999);
    metal::float3 _e67 = tone((v_12.colour * metal::max(_e30 * 0.75, metal::float3(0.8))) + ((v_12.colour * 0.75) * (0.6 + (0.4 * n_13.y))), f);
    c_5 = _e67;
    metal::float3 _e69 = c_5;
    c_5 = _e69 * metal::mix(0.66, 1.03, metal::smoothstep(0.0, 0.75, n_13.y));
    metal::float3 _e78 = c_5;
    float _e88 = f.sun.x;
    float _e92 = f.sun.z;
    c_5 = metal::mix(_e78, metal::float3(1.0, 0.97, 0.9), metal::max(head * 0.75, 0.28 * metal::smoothstep(0.955, 0.995, metal::dot(n_13, metal::normalize(metal::float3(_e88, 1.5, _e92))))));
    metal::float3 _e104 = c_5;
    Solid _e107 = solid(_e104, 1.0, v_12.p, f);
    const auto _tmp_26 = _e107;
    return line_fOutput { _tmp_26.colour, _tmp_26.near };
}


struct line_edge_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    metal::float3 n_6 [[user(loc1), center_perspective]];
    metal::float3 colour_3 [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen_1 [[user(loc4), center_perspective]];
};
struct line_edge_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment line_edge_fOutput line_edge_f(
  line_edge_fInput varyings_28 [[stage_in]]
, metal::float4 at_17 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Line v_13 = { at_17, varyings_28.p_15, varyings_28.n_6, varyings_28.colour_3, varyings_28.along, varyings_28.seen_1 };
    bool local_8 = {};
    float _e5 = f.head.w;
    if (!((v_13.along > _e5))) {
        local_8 = v_13.seen < 0.5;
    } else {
        local_8 = true;
    }
    bool _e14 = local_8;
    if (_e14) {
        metal::discard_fragment();
    }
    Solid _e18 = solid(v_13.colour, 0.96, v_13.p, f);
    const auto _tmp_27 = _e18;
    return line_edge_fOutput { _tmp_27.colour, _tmp_27.near };
}


struct sign_vInput {
    metal::float4 a_11 [[attribute(0)]];
    metal::float4 b_5 [[attribute(1)]];
    metal::float4 ink [[attribute(2)]];
    metal::float4 edge [[attribute(3)]];
};
struct sign_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float2 uv [[user(loc1), center_perspective]];
    metal::float4 ink [[user(loc2), center_perspective]];
    metal::float4 edge [[user(loc3), center_perspective]];
};
vertex sign_vOutput sign_v(
  sign_vInput varyings_29 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_11 = varyings_29.a_11;
    const auto b_5 = varyings_29.b_5;
    const auto ink = varyings_29.ink;
    const auto edge = varyings_29.edge;
    metal::float4 c_6 = {};
    metal::float4x4 _e6 = f.clip;
    c_6 = _e6 * metal::float4(a_11.xyz, 1.0);
    float _e16 = f.paint.w;
    metal::float4 _e20 = f.size;
    float _e26 = c_6.w;
    metal::float2 by_2 = (((b_5.xy * _e16) / _e20.xy) * 2.0) * _e26;
    metal::float4 _e28 = c_6;
    metal::float4 _e31 = c_6;
    c_6 = metal::float4(_e28.xy + by_2, _e31.zw);
    metal::float4 _e34 = c_6;
    const auto _tmp_28 = Sign {_e34, a_11.xyz, b_5.zw, {}, metal::float4(ink.xyz, ink.w * a_11.w), metal::float4(edge.xyz, edge.w * a_11.w)};
    return sign_vOutput { _tmp_28.at, _tmp_28.p, _tmp_28.uv, _tmp_28.ink, _tmp_28.edge };
}


struct sign_fInput {
    metal::float3 p_15 [[user(loc0), center_perspective]];
    metal::float2 uv_4 [[user(loc1), center_perspective]];
    metal::float4 ink_1 [[user(loc2), center_perspective]];
    metal::float4 edge_1 [[user(loc3), center_perspective]];
};
struct sign_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment sign_fOutput sign_f(
  sign_fInput varyings_30 [[stage_in]]
, metal::float4 at_18 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
) {
    const Sign v_14 = { at_18, varyings_30.p_15, varyings_30.uv_4, {}, varyings_30.ink_1, varyings_30.edge_1 };
    metal::float4 _e7 = wordsT.sample(held, metal::max(v_14.uv, metal::float2(0.0)));
    metal::float2 w_2 = _e7.xy;
    if (v_14.uv.x < 0.0) {
        Solid _e20 = solid(v_14.ink.xyz, v_14.ink.w * 0.75, v_14.p, f);
        const auto _tmp_29 = _e20;
        return sign_fOutput { _tmp_29.colour, _tmp_29.near };
    }
    Solid _e37 = solid(metal::mix(v_14.edge.xyz, v_14.ink.xyz, w_2.x), metal::max(w_2.x * v_14.ink.w, w_2.y * v_14.edge.w), v_14.p, f);
    const auto _tmp_30 = _e37;
    return sign_fOutput { _tmp_30.colour, _tmp_30.near };
}


struct spark_vInput {
};
struct spark_vOutput {
    metal::float4 at [[position]];
    metal::float2 uv [[user(loc0), center_perspective]];
};
vertex spark_vOutput spark_v(
  uint i_4 [[vertex_id]]
, constant Frame& f [[buffer(0)]]
) {
    metal::float4 c_7 = {};
    metal::float2 q_12 = type_15 {{metal::float2(-1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[i_4 & 3u];
    metal::float4 _e19 = f.head;
    metal::float4 _e27 = closer(_e19.xyz + metal::float3(0.0, 0.02, 0.0), 0.3, f);
    c_7 = _e27;
    metal::float4 _e29 = c_7;
    float _e36 = f.paint.w;
    metal::float4 _e40 = f.size;
    float _e46 = c_7.w;
    metal::float4 _e49 = c_7;
    c_7 = metal::float4(_e29.xy + (((((q_12 * 23.0) * _e36) / _e40.xy) * 2.0) * _e46), _e49.zw);
    metal::float4 _e52 = c_7;
    const auto _tmp_31 = Whole {_e52, q_12};
    return spark_vOutput { _tmp_31.at, _tmp_31.uv };
}


struct spark_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct spark_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment spark_fOutput spark_f(
  spark_fInput varyings_32 [[stage_in]]
, metal::float4 at_19 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Whole v_15 = { at_19, varyings_32.uv_4 };
    float r_2 = metal::length(v_15.uv);
    float core = 1.0 - metal::smoothstep(0.15, 0.24, r_2);
    float glow = 0.75 * metal::pow(metal::max(0.0, 1.0 - r_2), 1.6);
    metal::float4 _e26 = f.head;
    Solid _e28 = solid(metal::mix(metal::float3(1.0, 0.62, 0.25), metal::float3(1.0), core), metal::max(core, glow), _e26.xyz, f);
    const auto _tmp_32 = _e28;
    return spark_fOutput { _tmp_32.colour, _tmp_32.near };
}

int naga_f2i32(float value) {
    return static_cast<int>(metal::clamp(value, -2147483600.0, 2147483500.0));
}


struct air_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct air_fOutput {
    metal::float4 member_33 [[color(0)]];
};
fragment air_fOutput air_f(
  air_fInput varyings_33 [[stage_in]]
, metal::float4 at_20 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_16 = { at_20, varyings_33.uv_4 };
    float at = {};
    float through = 1.0;
    metal::float3 c_8 = metal::float3(0.0);
    int k = 0;
    metal::float2 m = {};
    float fog = {};
    float lid = {};
    bool local_9 = {};
    bool local_10 = {};
    float cloud = {};
    float reach = {};
    float thick = {};
    metal::float3 col = {};
    metal::float3 _e2 = ray(v_16.uv, f);
    metal::float4 _e7 = nearT.sample(held, v_16.uv, metal::level(0.0));
    float near = _e7.x;
    float stop = (near > 0.0) ? (1.0 / metal::max(near, 0.0001)) : 10000.0;
    metal::float4 _e19 = f.eye;
    metal::float3 hit_1 = _e19.xyz + (_e2 * metal::min(stop, 1000.0));
    metal::float4 _e28 = f.route;
    float _e34 = f.route.z;
    float free = (near > 0.0) ? metal::smoothstep(0.3, 1.8, metal::distance(hit_1.xz, _e28.xy) - _e34) : 1.0;
    float _e46 = f.ground.x;
    float _e53 = f.ground.y;
    metal::float3 low_1 = metal::float3(-(_e46) - 9.0, -2.4, -(_e53) - 9.0);
    float _e62 = f.ground.x;
    float _e68 = f.clouds.x;
    float _e74 = f.ground.y;
    metal::float3 high = metal::float3(_e62 + 9.0, _e68 + 0.76, _e74 + 9.0);
    metal::float4 _e80 = f.eye;
    metal::float3 a_22 = (low_1 - _e80.xyz) / _e2;
    metal::float4 _e86 = f.eye;
    metal::float3 b_7 = (high - _e86.xyz) / _e2;
    metal::float3 first = metal::min(a_22, b_7);
    metal::float3 last = metal::max(a_22, b_7);
    float start = metal::max(0.0, metal::max(first.x, metal::max(first.y, first.z)));
    float end = metal::min(metal::min(last.x, metal::min(last.y, last.z)), stop);
    if (end <= start) {
        return air_fOutput { metal::float4(0.0, 0.0, 0.0, 1.0) };
    }
    float _e114 = f.steps.x;
    int count = naga_f2i32(_e114);
    float step = (end - start) / static_cast<float>(count);
    float _e121 = dither(v_16.at.xy);
    at = start + (step * _e121);
    metal::float4 _e132 = f.disc;
    metal::float4 _e136 = f.sun;
    float toward = 0.5 + (1.6 * metal::pow(metal::max(0.0, (metal::dot(_e2, metal::normalize(_e132.xyz + _e136.xyz)) * 0.5) + 0.5), 4.0));
    metal::float4 _e155 = f.disc;
    float rim_1 = metal::pow(metal::max(0.0, metal::dot(_e2, _e155.xyz)), 6.0);
    metal::float4 _e164 = f.sunC;
    metal::float3 warm_1 = _e164.xyz * 1.15;
    float _e168 = above(f);
    float sea = 1.0 - _e168;
    bool loop_init_3 = true;
    while(true) {
        if (!loop_init_3) {
            int _e490 = k;
            k = as_type<int>(as_type<uint>(_e490) + as_type<uint>(1));
        }
        loop_init_3 = false;
        int _e173 = k;
        if (_e173 < count) {
        } else {
            break;
        }
        {
            metal::float4 _e177 = f.eye;
            float _e179 = at;
            metal::float3 p_23 = _e177.xyz + (_e2 * _e179);
            float _e182 = at;
            at = _e182 + step;
            metal::float4 _e188 = f.ground;
            metal::float2 o = metal::abs(p_23.xz) - _e188.xy;
            float out_2 = metal::max(o.x, o.y);
            bool inside = out_2 < 0.0;
            float edge_2 = metal::smoothstep(9.0, 5.0, metal::length(metal::max(o, metal::float2(0.0))));
            if (edge_2 <= 0.0) {
                continue;
            }
            m = metal::float2(-9.0);
            if (inside) {
                metal::float4 _e209 = shade(p_23.xz, f, shadeT, held);
                m = _e209.xy;
            }
            float _e211 = behind(p_23, f);
            fog = 0.0;
            lid = -9.0;
            float _e218 = m.y;
            if (p_23.y < _e218) {
                m.x = -9.0;
            }
            float _e226 = f.cool.w;
            if (p_23.y < (_e226 + 0.95)) {
                if (!(!(inside))) {
                    float _e238 = m.y;
                    local_10 = p_23.y < _e238;
                } else {
                    local_10 = true;
                }
                bool _e241 = local_10;
                local_9 = _e241;
            } else {
                local_9 = false;
            }
            bool _e243 = local_9;
            if (_e243) {
                float _e248 = f.eye.w;
                float _e259 = f.eye.w;
                metal::float3 q_13 = metal::float3(p_23.x + (_e248 * 0.05), p_23.y * 1.3, p_23.z + (_e259 * 0.02));
                float off = metal::smoothstep(0.0, 3.8, out_2);
                float _e270 = f.cool.w;
                metal::float2 _e277 = noise(q_13 * 0.16, noiseT, tiled);
                float _e288 = f.eye.w;
                metal::float2 _e295 = noise((q_13 * 0.62) + metal::float3(0.0, _e288 * 0.01, 0.0), noiseT, tiled);
                float _e305 = f.plantB.w;
                lid = metal::mix(-0.2, _e270 + 0.3, off) + (((((_e277.x - 0.45) * 0.85) + ((_e295.y - 0.5) * 0.22)) * _e305) * metal::mix(0.35, 1.0, off));
                float _e315 = lid;
                fog = metal::smoothstep(0.0, metal::mix(1.7, 0.16, off), _e315 - p_23.y);
            }
            float _e323 = f.skyC.w;
            float thin = (_e323 * ((0.1 * metal::exp(-(metal::max(0.0, p_23.y)) * 1.1)) + 0.012)) * metal::mix(0.25, 1.5, _e211);
            float room_1 = _e211 * free;
            cloud = 0.0;
            if (room_1 > 0.0) {
                float _e346 = cumulus(p_23, room_1, true, f, noiseT, tiled);
                cloud = _e346;
            }
            float _e347 = fog;
            float _e352 = cloud;
            float density = (((((_e347 * 3.4) * free) * sea) + ((_e352 * 3.6) * metal::mix(0.35, 1.0, sea))) + (thin * sea)) * edge_2;
            if (density < 0.002) {
                continue;
            }
            reach = 1.0;
            if (inside) {
                float _e369 = m.x;
                reach = metal::smoothstep(-0.05, 0.12, p_23.y - _e369);
            }
            thick = 0.0;
            float _e376 = fog;
            if (_e376 > 0.02) {
                float _e379 = thick;
                float _e380 = lid;
                float _e385 = f.sun.y;
                thick = _e379 + (metal::smoothstep(0.0, 0.35, _e380 - (p_23.y + (_e385 * 0.3))) * 1.1);
            }
            float _e396 = cloud;
            if (_e396 > 0.02) {
                float _e399 = thick;
                metal::float4 _e402 = f.sun;
                float _e408 = cumulus(p_23 + (_e402.xyz * 0.16), room_1, false, f, noiseT, tiled);
                metal::float4 _e413 = f.sun;
                float _e419 = cumulus(p_23 + (_e413.xyz * 0.34), room_1, false, f, noiseT, tiled);
                thick = _e399 + ((_e408 * 1.1) + (_e419 * 0.8));
            } else {
                float _e424 = reach;
                float _e425 = under(p_23, f, noiseT, tiled);
                float _e429 = f.bounce.w;
                reach = _e424 * metal::mix(1.0, _e425, _e429);
            }
            float _e433 = thick;
            float self = metal::exp(-(_e433) * 1.25);
            float e_1 = 1.0 - metal::exp(-(density) * step);
            metal::float4 _e445 = f.cool;
            float _e447 = cloud;
            float _e461 = reach;
            col = metal::mix(_e445.xyz * ((_e447 >= 0.02) ? 0.7 : 0.55), warm_1 * ((toward * 0.5) + ((0.45 * rim_1) * self)), metal::clamp(_e461 * self, 0.0, 1.0));
            metal::float3 _e468 = col;
            metal::float4 _e471 = f.skyC;
            col = _e468 + (_e471.xyz * 0.1);
            metal::float3 _e476 = c_8;
            float _e477 = through;
            metal::float3 _e479 = col;
            c_8 = _e476 + ((_e477 * e_1) * _e479);
            float _e482 = through;
            through = _e482 * (1.0 - e_1);
            float _e486 = through;
            if (_e486 < 0.02) {
                break;
            }
        }
    }
    metal::float3 _e492 = c_8;
    float _e493 = through;
    return air_fOutput { metal::float4(_e492, _e493) };
}

int naga_abs(int val) {
    return metal::select(as_type<int>(-as_type<uint>(val)), val, val >= 0);
}


struct soft_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct soft_fOutput {
    metal::float4 member_34 [[color(0)]];
};
fragment soft_fOutput soft_f(
  soft_fInput varyings_34 [[stage_in]]
, metal::float4 at_21 [[position]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_17 = { at_21, varyings_34.uv_4 };
    metal::float4 s_1 = metal::float4(0.0);
    int j = 0;
    int i_5 = {};
    metal::float2 px = metal::float2(1.0) / static_cast<metal::float2>(metal::uint2(airT.get_width(), airT.get_height()));
    bool loop_init_4 = true;
    while(true) {
        if (!loop_init_4) {
            int _e61 = j;
            j = as_type<int>(as_type<uint>(_e61) + as_type<uint>(1));
        }
        loop_init_4 = false;
        int _e12 = j;
        if (_e12 < 3) {
        } else {
            break;
        }
        {
            i_5 = 0;
            bool loop_init_5 = true;
            while(true) {
                if (!loop_init_5) {
                    int _e58 = i_5;
                    i_5 = as_type<int>(as_type<uint>(_e58) + as_type<uint>(1));
                }
                loop_init_5 = false;
                int _e17 = i_5;
                if (_e17 < 3) {
                } else {
                    break;
                }
                {
                    metal::float4 _e20 = s_1;
                    int _e24 = i_5;
                    int _e26 = j;
                    metal::float4 _e40 = airT.sample(held, (v_17.uv + (((metal::float2(static_cast<float>(_e24), static_cast<float>(_e26)) * 2.0) - metal::float2(2.0)) * px)) + (0.5 * px), metal::level(0.0));
                    int _e41 = i_5;
                    int _e47 = j;
                    s_1 = _e20 + (_e40 * static_cast<float>(as_type<int>(as_type<uint>(as_type<int>(as_type<uint>(2) - as_type<uint>(naga_abs(as_type<int>(as_type<uint>(_e41) - as_type<uint>(1)))))) * as_type<uint>(as_type<int>(as_type<uint>(2) - as_type<uint>(naga_abs(as_type<int>(as_type<uint>(_e47) - as_type<uint>(1)))))))));
                }
            }
        }
    }
    metal::float4 _e63 = s_1;
    return soft_fOutput { _e63 / metal::float4(16.0) };
}


struct rays_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct rays_fOutput {
    metal::float4 member_35 [[color(0)]];
};
fragment rays_fOutput rays_f(
  rays_fInput varyings_35 [[stage_in]]
, metal::float4 at_22 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_18 = { at_22, varyings_35.uv_4 };
    float s_2 = 0.0;
    float w = 0.0;
    int k_1 = 0;
    float _e4 = f.sunAt.z;
    if (_e4 <= 0.0) {
        return rays_fOutput { metal::float4(0.0) };
    }
    float _e12 = f.sunAt.w;
    metal::float2 wide_3 = metal::float2(_e12, 1.0);
    metal::float4 _e17 = f.sunAt;
    metal::float2 to_2 = _e17.xy - v_18.uv;
    float _e24 = f.steps.y;
    int count_1 = naga_f2i32(_e24);
    float j_1 = metal::fract(52.982918 * metal::fract(metal::dot(v_18.at.xy, metal::float2(0.06711056, 0.00583715))));
    bool loop_init_6 = true;
    while(true) {
        if (!loop_init_6) {
            int _e79 = k_1;
            k_1 = as_type<int>(as_type<uint>(_e79) + as_type<uint>(1));
        }
        loop_init_6 = false;
        int _e42 = k_1;
        if (_e42 < count_1) {
        } else {
            break;
        }
        {
            int _e44 = k_1;
            float q_14 = (static_cast<float>(_e44) + j_1) / static_cast<float>(count_1);
            metal::float2 u_1 = v_18.uv + (to_2 * q_14);
            metal::float4 _e54 = f.sunAt;
            metal::float2 ds = (u_1 - _e54.xy) * wide_3;
            float g_1 = metal::mix(0.35, 1.0, q_14);
            float _e61 = s_2;
            float _e67 = sky_seen(metal::clamp(u_1, metal::float2(0.002), metal::float2(0.998)), nearT, airT, held);
            s_2 = _e61 + ((_e67 * metal::exp(-(metal::dot(ds, ds)) * 16.0)) * g_1);
            float _e76 = w;
            w = _e76 + g_1;
        }
    }
    float _e81 = s_2;
    float _e82 = w;
    s_2 = _e81 / _e82;
    metal::float2 q_15 = -(to_2) * wide_3;
    float a_23 = metal::atan2(-(q_15.y), q_15.x);
    float _e95 = f.eye.w;
    metal::float2 _e102 = noise(metal::float3((a_23 * 0.55) + (_e95 * 0.004), 0.2, 0.7), noiseT, tiled);
    float _e111 = f.eye.w;
    metal::float2 _e118 = noise(metal::float3((a_23 * 1.7) - (_e111 * 0.006), 0.5, 0.1), noiseT, tiled);
    float fan = 0.45 + (0.85 * metal::smoothstep(0.38, 0.7, (_e102.x * 0.6) + (_e118.y * 0.4)));
    float far_3 = metal::exp(-(metal::length(q_15)) * 1.5);
    metal::float4 _e137 = f.sunC;
    float _e139 = s_2;
    float _e151 = f.sunAt.z;
    return rays_fOutput { metal::float4((((_e137.xyz * ((_e139 * 1.9) + (0.02 * far_3))) * fan) * far_3) * metal::min(1.0, _e151 * 8.0), 1.0) };
}


struct last_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct last_fOutput {
    metal::float4 member_36 [[color(0)]];
};
fragment last_fOutput last_f(
  last_fInput varyings_36 [[stage_in]]
, metal::float4 at_23 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> solidT [[texture(7)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::texture2d<float, metal::access::sample> rayT [[texture(10)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_19 = { at_23, varyings_36.uv_4 };
    metal::float3 c_9 = {};
    metal::float4 a_24 = airT.sample(held, v_19.uv, metal::level(0.0));
    metal::float4 _e10 = solidT.sample(held, v_19.uv, metal::level(0.0));
    c_9 = (_e10.xyz * a_24.w) + a_24.xyz;
    metal::float4 _e21 = nearT.sample(held, v_19.uv, metal::level(0.0));
    float land = 1.0 - metal::step(_e21.x, 0.00001);
    metal::float4 _e31 = rayT.sample(held, v_19.uv, metal::level(0.0));
    float _e36 = f.disc.w;
    metal::float3 r_3 = _e31.xyz * _e36;
    metal::float3 _e38 = c_9;
    metal::float3 _e43 = c_9;
    c_9 = _e38 + ((r_3 * metal::mix(0.9, 1.35, land)) * (1.0 - (0.6 * metal::clamp(metal::dot(_e43, metal::float3(0.33)), 0.0, 1.0))));
    metal::float3 _e56 = c_9;
    metal::float3 _e57 = c_9;
    c_9 = metal::mix(_e56, (_e57 * 1.06) - metal::float3(0.012), land);
    metal::float3 _e64 = c_9;
    metal::float3 _e67 = c_9;
    c_9 = _e64 / (metal::float3(1.0) + (metal::max(metal::float3(0.0), _e67 - metal::float3(0.8)) * 0.55));
    metal::float2 q_16 = v_19.uv - metal::float2(0.5);
    metal::float3 _e82 = c_9;
    c_9 = _e82 * (1.0 - (metal::dot(q_16, q_16) * 0.22));
    metal::float3 _e89 = c_9;
    float _e95 = f.eye.w;
    float _e101 = hash(v_19.at.xy + metal::float2(metal::fract(_e95) * 31.0));
    c_9 = _e89 + metal::float3((_e101 - 0.5) * 0.012);
    metal::float3 _e108 = c_9;
    return last_fOutput { metal::float4(metal::max(_e108, metal::float3(0.0)), 1.0) };
}


struct flake_vInput {
};
struct flake_vOutput {
    metal::float4 at [[position]];
    metal::float2 q [[user(loc0), center_perspective]];
    metal::float4 colour [[user(loc1), center_perspective]];
    float far [[user(loc2), center_perspective]];
};
vertex flake_vOutput flake_v(
  uint i_6 [[vertex_id]]
, uint n_3 [[instance_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    metal::float4 c_10 = {};
    float a_12 = {};
    bool local_11 = {};
    float k_6 = static_cast<float>(n_3);
    metal::float4 r_4 = metal::fract((metal::float4(0.8566749, 0.7338919, 0.6287067, 0.5385972) * k_6) + (0.13 * metal::sin(metal::float4(12.9, 78.2, 37.7, 93.1) * k_6)));
    float _e23 = f.look.w;
    float box = metal::clamp(_e23 * 0.9, 3.0, 9.0);
    metal::float4 _e31 = f.eye;
    metal::float4 _e35 = f.ahead;
    metal::float3 middle_2 = _e31.xyz + ((metal::normalize(_e35.xyz) * box) * 0.5);
    float t_4 = f.eye.w;
    metal::float3 sway = metal::float3(metal::sin((t_4 * (0.5 + r_4.w)) + k_6), 0.0, metal::cos((t_4 * (0.4 + r_4.x)) + (k_6 * 1.3))) * 0.05;
    float _e67 = f.flakes.z;
    float _e71 = f.flakes.y;
    float _e76 = f.flakes.z;
    metal::float3 gone = ((metal::float3(_e67, -(_e71), _e76 * 0.4) * t_4) * (0.7 + (0.6 * r_4.w))) + sway;
    metal::float3 o_1 = metal::fract(r_4.xyz + ((gone - middle_2) / metal::float3(box))) - metal::float3(0.5);
    metal::float3 p_24 = middle_2 + (o_1 * box);
    metal::float4 _e101 = f.eye;
    metal::float4 _e106 = f.ahead;
    float far_4 = metal::dot(p_24 - _e101.xyz, metal::normalize(_e106.xyz));
    metal::float2 q_17 = type_15 {{metal::float2(-1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[i_6 & 3u];
    metal::float4x4 _e128 = f.clip;
    c_10 = _e128 * metal::float4(p_24, 1.0);
    float _e136 = f.flakes.w;
    float _e149 = f.size.w;
    float wide_4 = ((_e136 * (0.6 + (0.8 * r_4.w))) / metal::max(far_4, 0.2)) / _e149;
    float _e154 = f.paint.w;
    float shown_2 = metal::clamp(wide_4, 0.9, 7.0 * _e154);
    float rim_2 = 1.0 - metal::smoothstep(0.36, 0.5, metal::max(metal::abs(o_1.x), metal::max(metal::abs(o_1.y), metal::abs(o_1.z))));
    metal::float4 _e174 = f.eye;
    metal::float3 d_3 = metal::normalize(p_24 - _e174.xyz);
    metal::float4 _e180 = f.disc;
    float _e190 = f.flakeC.w;
    float glow_1 = metal::pow(metal::max(0.0, metal::dot(d_3, _e180.xyz)), 5.0) * _e190;
    float _e195 = f.flakes.x;
    float _e209 = f.paint.w;
    a_12 = (((_e195 * rim_2) * metal::smoothstep(0.25, 0.9, far_4)) * metal::min(1.0, wide_4 / 0.9)) * metal::mix(1.0, 0.45, metal::smoothstep(2.5, 7.0, shown_2 / _e209));
    float _e219 = a_12;
    float _e220 = lit(p_24, f, shadeT, held);
    a_12 = _e219 * (metal::mix(0.55, 1.0, _e220) * (0.75 + glow_1));
    if (!((far_4 < 0.2))) {
        float _e233 = a_12;
        local_11 = _e233 < 0.01;
    } else {
        local_11 = true;
    }
    bool _e237 = local_11;
    if (_e237) {
        c_10 = metal::float4(2.0, 2.0, 2.0, 1.0);
    }
    metal::float4 _e243 = c_10;
    metal::float4 _e250 = f.size;
    float _e254 = c_10.w;
    metal::float4 _e257 = c_10;
    c_10 = metal::float4(_e243.xy + ((((q_17 * shown_2) * 2.0) / _e250.xy) * _e254), _e257.zw);
    metal::float4 _e260 = c_10;
    metal::float4 _e263 = f.flakeC;
    metal::float4 _e269 = f.flakeC;
    float _e276 = lit(p_24, f, shadeT, held);
    float _e278 = a_12;
    metal::float4 _e284 = f.eye;
    const auto _tmp_33 = Flake {_e260, q_17, {}, metal::float4(metal::mix(_e263.xyz * 0.8, _e269.xyz * (1.0 + (0.5 * glow_1)), _e276), metal::min(_e278, 0.95)), metal::length(p_24 - _e284.xyz)};
    return flake_vOutput { _tmp_33.at, _tmp_33.q, _tmp_33.colour, _tmp_33.far };
}


struct flake_fInput {
    metal::float2 q_3 [[user(loc0), center_perspective]];
    metal::float4 colour_3 [[user(loc1), center_perspective]];
    float far [[user(loc2), center_perspective]];
};
struct flake_fOutput {
    metal::float4 member_38 [[color(0)]];
};
fragment flake_fOutput flake_f(
  flake_fInput varyings_38 [[stage_in]]
, metal::float4 at_24 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::sampler held [[sampler(12)]]
) {
    const Flake v_20 = { at_24, varyings_38.q_3, {}, varyings_38.colour_3, varyings_38.far };
    metal::float4 _e7 = f.size;
    metal::float4 _e11 = nearT.sample(held, v_20.at.xy / _e7.xy, metal::level(0.0));
    float near_1 = _e11.x;
    float clear = metal::smoothstep(-0.02, 0.1, (1.0 / metal::max(near_1, 0.0001)) - v_20.far);
    return flake_fOutput { metal::float4(v_20.colour.xyz, (v_20.colour.w * clear) * metal::smoothstep(1.0, 0.35, metal::length(v_20.q))) };
}


struct card_vInput {
    metal::float4 a_13 [[attribute(0)]];
    metal::float4 colour_2 [[attribute(1)]];
    metal::float2 kind_2 [[attribute(2)]];
};
struct card_vOutput {
    metal::float4 at [[position]];
    metal::float2 uv [[user(loc0), center_perspective]];
    metal::float4 colour [[user(loc1), center_perspective]];
    metal::float2 kind [[user(loc2), center_perspective]];
};
vertex card_vOutput card_v(
  card_vInput varyings_39 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_13 = varyings_39.a_13;
    const auto colour_2 = varyings_39.colour_2;
    const auto kind_2 = varyings_39.kind_2;
    float _e7 = f.paint.w;
    metal::float4 _e11 = f.size;
    metal::float2 q_18 = (a_13.xy * _e7) / _e11.xy;
    const auto _tmp_34 = Card {metal::float4((q_18.x * 2.0) - 1.0, 1.0 - (q_18.y * 2.0), 0.0, 1.0), a_13.zw, {}, colour_2, kind_2};
    return card_vOutput { _tmp_34.at, _tmp_34.uv, _tmp_34.colour, _tmp_34.kind };
}


struct card_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
    metal::float4 colour_3 [[user(loc1), center_perspective]];
    metal::float2 kind_3 [[user(loc2), center_perspective]];
};
struct card_fOutput {
    metal::float4 member_40 [[color(0)]];
};
fragment card_fOutput card_f(
  card_fInput varyings_40 [[stage_in]]
, metal::float4 at_25 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
) {
    const Card v_21 = { at_25, varyings_40.uv_4, {}, varyings_40.colour_3, varyings_40.kind_3 };
    float a_14 = 1.0;
    metal::float4 _e4 = wordsT.sample(held, v_21.uv);
    metal::float2 w_3 = _e4.xy;
    if (v_21.kind.x < 0.5) {
        a_14 = w_3.x;
    } else {
        if (v_21.kind.x < 1.5) {
            a_14 = w_3.y;
        } else {
            if (v_21.kind.x < 2.5) {
                a_14 = 1.0;
            } else {
                if (v_21.kind.x < 3.5) {
                    float _e36 = f.paint.w;
                    a_14 = metal::clamp(((v_21.uv.y - metal::abs(v_21.uv.x)) * _e36) + 0.5, 0.0, 1.0);
                } else {
                    float _e51 = f.paint.w;
                    a_14 = metal::clamp(((v_21.kind.y - metal::length(v_21.uv)) * _e51) + 0.5, 0.0, 1.0);
                }
            }
        }
    }
    float _e62 = a_14;
    return card_fOutput { metal::float4(v_21.colour.xyz, v_21.colour.w * _e62) };
}
