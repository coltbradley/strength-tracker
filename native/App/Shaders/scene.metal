// Written by native/scripts/shaders.sh from native/shaders/scene.wgsl. Do not edit.
// source sha256 365a83f59f2c06013aaf1b5889d66f5d5fec97946d456985a4d8bae4aad06d70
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
    float y;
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
struct type_14 {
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
    metal::float2 p_2 = {};
    p_2 = metal::fract(q * metal::float2(123.34, 456.21));
    metal::float2 _e7 = p_2;
    metal::float2 _e8 = p_2;
    metal::float2 _e9 = p_2;
    p_2 = _e7 + metal::float2(metal::dot(_e8, _e9 + metal::float2(45.32)));
    float _e17 = p_2.x;
    float _e19 = p_2.y;
    return metal::fract(_e17 * _e19);
}

float grain(
    metal::float2 p_3
) {
    metal::float2 u = {};
    metal::float2 i_7 = metal::floor(p_3);
    u = metal::fract(p_3);
    metal::float2 _e4 = u;
    metal::float2 _e5 = u;
    metal::float2 _e7 = u;
    u = (_e4 * _e5) * (metal::float2(3.0) - (2.0 * _e7));
    float _e14 = hash(i_7);
    float _e19 = hash(i_7 + metal::float2(1.0, 0.0));
    float _e21 = u.x;
    float _e27 = hash(i_7 + metal::float2(0.0, 1.0));
    float _e32 = hash(i_7 + metal::float2(1.0, 1.0));
    float _e34 = u.x;
    float _e37 = u.y;
    return metal::mix(metal::mix(_e14, _e19, _e21), metal::mix(_e27, _e32, _e34), _e37);
}

float rough(
    metal::float2 q_1
) {
    metal::float2 p_4 = {};
    float a_14 = 0.5;
    float s_3 = 0.0;
    int k_2 = 0;
    p_4 = q_1;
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
            float _e12 = a_14;
            metal::float2 _e13 = p_4;
            float _e14 = grain(_e13);
            s_3 = _e11 + (_e12 * _e14);
            metal::float2 _e17 = p_4;
            p_4 = (_e17 * 2.03) + metal::float2(17.0, 9.0);
            float _e24 = a_14;
            a_14 = _e24 * 0.5;
        }
    }
    float _e30 = s_3;
    return _e30;
}

metal::float2 noise(
    metal::float3 p_5,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    metal::float4 _e4 = noiseT.sample(tiled, p_5, metal::level(0.0));
    return _e4.xy;
}

metal::float4 shade(
    metal::float2 xz,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float4 _e3 = f.steps;
    metal::float2 n_5 = _e3.zw;
    metal::float4 _e9 = f.ground;
    metal::float4 _e29 = shadeT.sample(held, ((((xz / _e9.xy) * 0.5) + metal::float2(0.5)) * (metal::float2(1.0) - (metal::float2(1.0) / n_5))) + (metal::float2(0.5) / n_5), metal::level(0.0));
    return _e29;
}

float lit(
    metal::float3 p_6,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float4 _e3 = shade(p_6.xz, f, shadeT, held);
    float _e12 = f.paint.y;
    return metal::mix(1.0, metal::smoothstep(-0.02, 0.05, p_6.y - _e3.x), _e12);
}

float under(
    metal::float3 p_7,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    metal::float4 _e3 = f.sun;
    float _e8 = f.clouds.x;
    float _e16 = f.sun.y;
    metal::float3 q_2 = p_7 + (_e3.xyz * (((_e8 + 0.3) - p_7.y) / metal::max(_e16, 0.15)));
    float _e26 = f.eye.w;
    float _e33 = f.clouds.x;
    float _e42 = f.eye.w;
    metal::float2 _e49 = noise(metal::float3(q_2.x + (_e26 * 0.1), (_e33 + 0.3) * 1.1, q_2.z + (_e42 * 0.045)) * 0.115, noiseT, tiled);
    float n_6 = _e49.x;
    float _e54 = f.clouds.y;
    return 1.0 - (0.62 * metal::smoothstep(-0.02, 0.16, (n_6 - (1.0 - (_e54 * 0.8))) + 0.04));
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
    metal::float3 n_3,
    constant Frame& f
) {
    metal::float4 _e3 = f.sun;
    return metal::max(0.0, (metal::dot(n_3, _e3.xyz) * 0.85) + 0.15);
}

metal::float3 light(
    metal::float3 n_4,
    float reach_1,
    constant Frame& f
) {
    metal::float4 _e4 = f.sunC;
    float _e9 = f.sun.w;
    float _e11 = facing(n_4, f);
    metal::float3 _e19 = around((n_4.y * 0.5) + 0.5, f);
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
    float a_15,
    metal::float3 p_8,
    constant Frame& f
) {
    metal::float4 _e6 = f.eye;
    return Solid {metal::float4(c_12, a_15), metal::float4(1.0 / metal::distance(p_8, _e6.xyz), 0.0, 0.0, a_15)};
}

metal::float4 closer(
    metal::float3 p_9,
    float by,
    constant Frame& f
) {
    metal::float4 c_13 = {};
    metal::float4x4 _e4 = f.clip;
    c_13 = _e4 * metal::float4(p_9, 1.0);
    metal::float4 _e11 = f.eye;
    metal::float3 to = _e11.xyz - p_9;
    metal::float4x4 _e16 = f.clip;
    metal::float4 q_3 = _e16 * metal::float4(p_9 + (to * metal::min(0.5, by / metal::length(to))), 1.0);
    float _e31 = c_13.w;
    c_13.z = (q_3.z / q_3.w) * _e31;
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
    metal::float3 p_10,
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
    metal::float3 d_1 = metal::normalize(p_10 - _e5.xyz);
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
    metal::float2 _e71 = noise(metal::float3((p_10.x * 1.9) + t_2, 0.31, p_10.z * 1.9), noiseT, tiled);
    metal::float2 a_17 = _e71.xy;
    metal::float2 _e85 = noise(metal::float3((p_10.x * 7.0) - (t_2 * 2.0), 0.77, (p_10.z * 7.0) + t_2), noiseT, tiled);
    metal::float2 b_6 = _e85.xy;
    metal::float3 n_7 = metal::normalize(metal::float3(((a_17.x - 0.5) * 0.1) + ((b_6.x - 0.5) * 0.16), 1.0, ((a_17.y - 0.5) * 0.1) + ((b_6.y - 0.5) * 0.16)));
    metal::float3 back = metal::reflect(d_1, n_7);
    metal::float4 _e115 = f.back4_;
    metal::float4 _e119 = f.back6_;
    metal::float3 sky = metal::mix(_e115.xyz, _e119.xyz, metal::smoothstep(0.0, 0.65, back.y));
    float see = 0.2 + (0.7 * metal::pow(1.0 - metal::max(0.0, -(metal::dot(d_1, n_7))), 3.0));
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
    float fleck = metal::smoothstep(0.55, 0.62, ((b_6.y * 0.65) + (a_17.y * 0.35)) + (0.16 * metal::pow(hit, 10.0)));
    metal::float3 _e217 = c_14;
    metal::float4 _e220 = f.sunC;
    c_14 = _e217 + (((_e220.xyz * fleck) * (0.06 + (0.75 * metal::pow(hit, 10.0)))) * metal::mix(0.25, 1.0, sun));
    metal::float3 _e235 = c_14;
    float _e236 = deep;
    return _e235 * metal::mix(1.1, 1.0, _e236);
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
    metal::float2 xz_1 = middle + (((side_3 * across) * shown_1) * 0.5);
    metal::float4 _e28 = shade(xz_1, f, shadeT, held);
    metal::float3 p_13 = metal::float3(xz_1.x, _e28.y + 0.002, xz_1.y);
    metal::float4 _e35 = closer(p_13, 0.12, f);
    return Strip {_e35, p_13, across, metal::max(0.6, width / shown_1)};
}

Solid worn(
    Strip v_21,
    metal::float4 c_15,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler held,
    metal::sampler tiled
) {
    float _e12 = lit(v_21.p + metal::float3(0.0, 0.012, 0.0), f, shadeT, held);
    float _e14 = under(v_21.p, f, noiseT, tiled);
    metal::float3 _e16 = light(metal::float3(0.0, 1.0, 0.0), _e12 * _e14, f);
    metal::float4 _e22 = f.ground;
    metal::float2 e = metal::abs(metal::float3(v_21.p).xz) / _e22.xy;
    float _e26 = metal::fwidth(v_21.across);
    float soft = 1.0 - metal::smoothstep(1.0 - (_e26 * 1.2), 1.0, metal::abs(v_21.across));
    metal::float3 _e38 = painted(c_15.xyz, _e16, f);
    Solid _e53 = solid(_e38, ((c_15.w * v_21.faint) * soft) * (1.0 - metal::smoothstep(0.86, 0.95, metal::max(e.x, e.y))), v_21.p, f);
    return _e53;
}

float seen(
    metal::float3 at_1,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    int i_6 = 1;
    bool local_9 = {};
    metal::float4 _e4 = shade(at_1.xz, f, shadeT, held);
    metal::float3 p_14 = metal::float3(at_1.x, metal::max(at_1.y, _e4.y) + 0.03, at_1.z);
    metal::float4 _e13 = f.eye;
    metal::float3 to_1 = _e13.xyz - p_14;
    float long_ = metal::length(to_1);
    metal::float3 way = to_1 / metal::float3(long_);
    float _e22 = f.ground.z;
    float far_1 = metal::min(long_, (way.y > 0.0001) ? (metal::max(0.0, _e22 - p_14.y) / metal::max(way.y, 0.0001)) : 20.0);
    bool loop_init_2 = true;
    while(true) {
        if (!loop_init_2) {
            int _e80 = i_6;
            i_6 = as_type<int>(as_type<uint>(_e80) + as_type<uint>(1));
        }
        loop_init_2 = false;
        int _e39 = i_6;
        if (_e39 <= 32) {
        } else {
            break;
        }
        {
            int _e42 = i_6;
            float t_3 = static_cast<float>(_e42) / 32.0;
            metal::float3 q_4 = p_14 + (((way * far_1) * t_3) * metal::sqrt(t_3));
            float _e56 = f.ground.x;
            if (!((metal::abs(q_4.x) > _e56))) {
                float _e66 = f.ground.y;
                local_9 = metal::abs(q_4.z) > _e66;
            } else {
                local_9 = true;
            }
            bool _e69 = local_9;
            if (_e69) {
                return 1.0;
            }
            metal::float4 _e72 = shade(q_4.xz, f, shadeT, held);
            if (_e72.y > (q_4.y + 0.004)) {
                return 0.0;
            }
        }
    }
    return 1.0;
}

Line band(
    metal::float4 a_16,
    metal::float4 side_4,
    metal::float4 up_3,
    metal::float4 c_16,
    float more,
    float by_1,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    float over = metal::step(1.5, c_16.w);
    float wide_1 = c_16.w - (2.0 * over);
    float shut = (wide_1 > 0.0) ? (2.7 - (1.7 * wide_1)) : 0.0;
    float _e24 = f.size.z;
    float _e28 = f.ahead.w;
    float r = (_e24 * metal::mix(shut, wide_1, metal::min(1.0, 2.0 * _e28))) * (1.0 + (0.1 * over));
    metal::float3 n_8 = (side_4.xyz * metal::cos(up_3.w)) + (up_3.xyz * metal::sin(up_3.w));
    metal::float3 round = (side_4.xyz * metal::cos(up_3.w)) + ((up_3.xyz * metal::sin(up_3.w)) * 0.55);
    float _e68 = f.size.z;
    float _e75 = f.ahead.w;
    metal::float2 xz_2 = a_16.xz + ((((metal::normalize(side_4.xz) * side_4.w) * _e68) * 2.0) * _e75);
    metal::float4 _e80 = shade(xz_2, f, shadeT, held);
    metal::float4 _e84 = shade(a_16.xz, f, shadeT, held);
    metal::float3 middle_1 = metal::float3(xz_2.x, (a_16.y + _e80.y) - _e84.y, xz_2.y);
    metal::float3 p_15 = (middle_1 + ((round * r) * more)) + metal::float3(0.0, r * 0.35, 0.0);
    float _e101 = f.size.z;
    metal::float4 _e103 = closer(p_15, by_1 + _e101, f);
    float _e106 = seen(middle_1, f, shadeT, held);
    return Line {_e103, p_15, n_8, c_16.xyz, a_16.w, _e106};
}

float cumulus(
    metal::float3 p_11,
    bool detail,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    bool local_10 = {};
    float d = {};
    float _e6 = f.clouds.x;
    float h = (p_11.y - _e6) / 0.75;
    if (!((h < 0.0))) {
        local_10 = h > 1.0;
    } else {
        local_10 = true;
    }
    bool _e18 = local_10;
    if (_e18) {
        return 0.0;
    }
    float _e24 = f.eye.w;
    float _e35 = f.eye.w;
    metal::float3 q_5 = metal::float3(p_11.x + (_e24 * 0.1), p_11.y * 1.1, p_11.z + (_e35 * 0.045));
    float shape = metal::smoothstep(0.0, 0.18, h) * metal::smoothstep(1.0, 0.35, h);
    metal::float2 _e49 = noise(q_5 * 0.115, noiseT, tiled);
    float _e54 = f.clouds.y;
    d = ((_e49.x - (1.0 - (_e54 * 0.8))) + (0.2 * shape)) - 0.12;
    if (detail) {
        float _e66 = d;
        metal::float2 _e69 = noise(q_5 * 0.55, noiseT, tiled);
        d = _e66 - (0.13 * (1.0 - _e69.y));
    }
    metal::float4 _e80 = f.ground;
    metal::float2 mid = metal::abs(p_11.xz) / _e80.xy;
    float _e83 = d;
    d = _e83 - (0.12 * (1.0 - metal::smoothstep(0.65, 1.15, metal::max(mid.x, mid.y))));
    metal::float4 _e97 = f.look;
    metal::float4 _e101 = f.eye;
    float _e107 = f.look.w;
    metal::float3 axis = (_e97.xyz - _e101.xyz) / metal::float3(_e107);
    metal::float4 _e112 = f.eye;
    float on = metal::dot(p_11 - _e112.xyz, axis);
    metal::float4 _e118 = f.eye;
    float side_5 = metal::length((p_11 - _e118.xyz) - (axis * on));
    float _e124 = d;
    float _e128 = f.look.w;
    float _e134 = f.look.w;
    float _e145 = f.look.w;
    float _e151 = f.look.w;
    d = _e124 - ((0.3 * (1.0 - metal::smoothstep(_e128 * 0.13, _e134 * 0.36, side_5))) * (1.0 - metal::smoothstep(_e145 * 0.95, _e151 * 1.25, on)));
    float _e159 = d;
    metal::float4 _e162 = f.eye;
    d = _e159 - (0.5 * (1.0 - metal::smoothstep(1.2, 3.6, metal::distance(p_11, _e162.xyz))));
    float _e173 = d;
    return metal::clamp((_e173 * 7.0) * shape, 0.0, 1.0);
}

metal::uint2 naga_f2u32(metal::float2 value) {
    return static_cast<metal::uint2>(metal::clamp(value, 0.0, 4294967000.0));
}

float dither(
    metal::float2 p_12
) {
    metal::uint2 q_6 = naga_f2u32(p_12) & metal::uint2(3u);
    uint x_1 = q_6.x ^ q_6.y;
    return (static_cast<float>(((((x_1 & 1u) << 3u) | ((q_6.y & 1u) << 2u)) | (x_1 & 2u)) | (q_6.y >> 1u)) + 0.5) / 16.0;
}

float sky_seen(
    metal::float2 uv_3,
    metal::texture2d<float, metal::access::sample> nearT,
    metal::texture2d<float, metal::access::sample> airT,
    metal::sampler held
) {
    metal::float4 _e4 = nearT.sample(held, uv_3, metal::level(0.0));
    float open = metal::step(_e4.x, 0.00001);
    metal::float4 _e11 = airT.sample(held, uv_3, metal::level(0.0));
    return open * metal::pow(_e11.w, 1.5);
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
, metal::float4 at_2 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> moreT [[texture(11)]]
, metal::texture2d<float, metal::access::sample> tintT [[texture(14)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v = { at_2, varyings_1.uv_4 };
    metal::float3 n = {};
    metal::float3 a = {};
    metal::float3 rock = {};
    metal::float4 _e9 = f.ground;
    metal::float2 xz_3 = ((v.uv * 2.0) - metal::float2(1.0)) * _e9.xy;
    metal::float4 _e12 = shade(xz_3, f, shadeT, held);
    n = metal::float3(_e12.z, metal::sqrt(metal::max(0.0, (1.0 - (_e12.z * _e12.z)) - (_e12.w * _e12.w))), _e12.w);
    float _e31 = rough(xz_3 * 9.0);
    float _e37 = rough((xz_3 * 9.0) + metal::float2(40.0));
    metal::float2 jitter = (metal::float2(_e31, _e37) - metal::float2(0.5)) * 0.008;
    metal::float4 m_1 = coverT.sample(held, v.uv + jitter, metal::level(0.0));
    float water = metal::smoothstep(0.4, 0.6, m_1.z);
    float wood = m_1.x * (1.0 - water);
    float _e60 = rough(xz_3 * 1.6);
    float _e63 = rough(xz_3 * 14.0);
    float _e68 = rough(xz_3 * metal::float2(70.0, 55.0));
    metal::float4 _e74 = moreT.sample(held, v.uv + jitter, metal::level(0.0));
    metal::float4 more_1 = _e74 * (1.0 - water);
    metal::float4 _e79 = measured(v.uv, tintT, held);
    metal::float4 _e82 = f.grassA;
    metal::float4 _e86 = f.grassB;
    metal::float3 open_1 = metal::mix(_e82.xyz, _e86.xyz, metal::smoothstep(0.3, 0.75, (_e60 * 0.6) + (_e63 * 0.4)));
    float _e107 = f.earth.y;
    a = metal::mix(open_1, _e79.xyz * (0.86 + (0.28 * _e63)), _e79.w * _e107) * (0.82 + (0.36 * _e68));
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
    float _e291 = grain(xz_3 * 190.0);
    float _e296 = grain(xz_3 * 410.0);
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
    float wave = ((metal::dot(xz_3, metal::float2(0.86, 0.5)) * 105.0) + ((_e60 - 0.5) * 34.0)) + ((_e63 - 0.5) * 5.0);
    float _e375 = rough((xz_3 * 2.6) + metal::float2(9.0));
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
    float _e495 = rough((xz_3 + metal::float2(0.004, 0.0)) * 22.0);
    float _e501 = rough((xz_3 - metal::float2(0.004, 0.0)) * 22.0);
    float _e508 = rough((xz_3 + metal::float2(0.0, 0.004)) * 22.0);
    float _e514 = rough((xz_3 - metal::float2(0.0, 0.004)) * 22.0);
    metal::float3 bump = metal::float3(_e495 - _e501, 0.0, _e508 - _e514);
    metal::float3 _e518 = n;
    n = metal::normalize((_e518 - ((bump * metal::mix(1.0, 0.4, metal::max(snow, sand))) * (1.0 - water))) - ((((metal::float3(0.86, 0.0, 0.5) * metal::cos(wave)) * blown) * 0.16) * sand));
    float _e546 = lit(metal::float3(xz_3.x, _e12.y + 0.012, xz_3.y), f, shadeT, held);
    metal::float3 _e547 = n;
    float _e548 = facing(_e547, f);
    float _e553 = f.paint.y;
    float sun_1 = metal::mix(0.45, _e548 * _e546, _e553);
    metal::float3 _e556 = a;
    float _e560 = n.y;
    const auto _tmp_1 = Baked {metal::float4(_e556, 1.0), metal::float4(sun_1, (_e560 * 0.5) + 0.5, 0.0, 1.0)};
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
, metal::float4 at_3 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_1 = { at_3, varyings_2.uv_4 };
    metal::float3 c = {};
    float veil = {};
    metal::float3 _e2 = ray(v_1.uv, f);
    metal::float4 _e5 = f.back0_;
    c = _e5.xyz;
    metal::float3 _e8 = c;
    metal::float4 _e11 = f.back1_;
    float _e16 = f.back0_.w;
    float _e20 = f.back1_.w;
    c = metal::mix(_e8, _e11.xyz, metal::smoothstep(_e16, _e20, _e2.y));
    metal::float3 _e24 = c;
    metal::float4 _e27 = f.back2_;
    float _e32 = f.back1_.w;
    float _e36 = f.back2_.w;
    c = metal::mix(_e24, _e27.xyz, metal::smoothstep(_e32, _e36, _e2.y));
    metal::float3 _e40 = c;
    metal::float4 _e43 = f.back3_;
    float _e48 = f.back2_.w;
    float _e52 = f.back3_.w;
    c = metal::mix(_e40, _e43.xyz, metal::smoothstep(_e48, _e52, _e2.y));
    metal::float3 _e56 = c;
    metal::float4 _e59 = f.back4_;
    float _e64 = f.back3_.w;
    float _e68 = f.back4_.w;
    c = metal::mix(_e56, _e59.xyz, metal::smoothstep(_e64, _e68, _e2.y));
    metal::float3 _e72 = c;
    metal::float4 _e75 = f.back5_;
    float _e80 = f.back4_.w;
    float _e84 = f.back5_.w;
    c = metal::mix(_e72, _e75.xyz, metal::smoothstep(_e80, _e84, _e2.y));
    metal::float3 _e88 = c;
    metal::float4 _e91 = f.back6_;
    float _e96 = f.back5_.w;
    float _e100 = f.back6_.w;
    c = metal::mix(_e88, _e91.xyz, metal::smoothstep(_e96, _e100, _e2.y));
    metal::float3 _e104 = c;
    metal::float4 _e107 = f.back7_;
    float _e112 = f.back6_.w;
    float _e116 = f.back7_.w;
    c = metal::mix(_e104, _e107.xyz, metal::smoothstep(_e112, _e116, _e2.y));
    metal::float4 _e122 = f.disc;
    float g = metal::max(0.0, metal::dot(_e2, _e122.xyz));
    metal::float3 _e127 = c;
    metal::float4 _e130 = f.sunC;
    c = _e127 + (_e130.xyz * ((((0.05 * metal::pow(g, 8.0)) + (0.22 * metal::pow(g, 70.0))) + (0.35 * metal::pow(g, 900.0))) + (1.4 * metal::smoothstep(0.9992, 0.9995, g))));
    float _e167 = f.eye.w;
    metal::float2 q_7 = ((_e2.xz / metal::float2(metal::max(0.05, _e2.y + 0.16))) * 0.1) + metal::float2(_e167 * 0.002, 0.0);
    metal::float2 _e179 = noise(metal::float3(q_7.x, 0.3, q_7.y * 2.2), noiseT, tiled);
    metal::float2 _e191 = noise(metal::float3(q_7.x * 3.1, 0.6, q_7.y * 6.0), noiseT, tiled);
    veil = (_e179.x * 0.6) + (_e191.y * 0.4);
    float _e197 = veil;
    veil = (metal::smoothstep(0.44, 0.62, _e197) * metal::smoothstep(-0.1, 0.04, _e2.y)) * metal::smoothstep(0.75, 0.15, _e2.y);
    metal::float2 _e225 = noise(metal::float3(q_7.x * 3.1, 0.6, (q_7.y * 6.0) + 0.1), noiseT, tiled);
    float warm = metal::smoothstep(0.0, 0.9, (metal::pow(g, 5.0) * 0.8) + (0.35 * _e225.y));
    metal::float3 _e233 = c;
    metal::float3 _e234 = c;
    metal::float4 _e242 = f.sunC;
    float _e250 = veil;
    c = metal::mix(_e233, metal::mix(_e234 * metal::float3(0.72, 0.62, 0.7), _e242.xyz * metal::float3(1.0, 0.82, 0.72), warm), _e250 * 0.75);
    metal::float3 _e254 = c;
    const auto _tmp_2 = Solid {metal::float4(_e254, 1.0), metal::float4(0.0)};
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
    metal::float3 p_13 [[user(loc0), center_perspective]];
};
struct ground_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment ground_fOutput ground_f(
  ground_fInput varyings_4 [[stage_in]]
, metal::float4 at_4 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> colourT [[texture(4)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Ground v_2 = { at_4, varyings_4.p_13 };
    metal::float3 a_1 = {};
    metal::float3 c_1 = {};
    bool local = {};
    metal::float4 _e5 = f.ground;
    metal::float2 uv_5 = ((v_2.p.xz / _e5.xy) * 0.5) + metal::float2(0.5);
    metal::float4 _e15 = colourT.sample(held, uv_5);
    a_1 = _e15.xyz;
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
    metal::float2 q_8 = metal::abs(metal::fract(metal::float2(metres / 20.0, metres / 100.0) - metal::float2(0.5)) - metal::float2(0.5));
    float minor = 1.0 - metal::smoothstep(0.0, 1.3, q_8.x / metal::max(slope, 0.00001));
    float major = 1.0 - metal::smoothstep(0.0, 1.6, q_8.y / metal::max(slope * 0.2, 0.00001));
    metal::float3 _e105 = a_1;
    float _e109 = f.paint.x;
    a_1 = _e105 * (1.0 - (_e109 * metal::max((minor * 0.16) * metal::smoothstep(0.35, 0.1, slope), (major * 0.34) * metal::smoothstep(1.6, 0.4, slope))));
    float _e129 = under(v_2.p, f, noiseT, tiled);
    float sun_2 = l_1.x * _e129;
    metal::float3 _e131 = a_1;
    metal::float4 _e134 = f.sunC;
    float _e139 = f.sun.w;
    metal::float3 _e143 = around(l_1.y, f);
    metal::float3 _e146 = tone(_e131 * (((_e134.xyz * _e139) * sun_2) + _e143), f);
    c_1 = _e146;
    metal::float4 _e151 = coverT.sample(held, uv_5, metal::level(0.0));
    float wet = metal::smoothstep(0.35, 0.65, _e151.z);
    if (wet > 0.0) {
        float _e163 = f.paint.x;
        local = _e163 < 2.0;
    } else {
        local = false;
    }
    bool _e167 = local;
    if (_e167) {
        metal::float3 _e168 = c_1;
        metal::float3 _e170 = lake(v_2.p, uv_5, sun_2, f, noiseT, coverT, held, tiled);
        c_1 = metal::mix(_e168, _e170, wet);
    }
    metal::float4 _e177 = f.ground;
    metal::float2 e_1 = metal::abs(v_2.p.xz) / _e177.xy;
    float _e187 = grain(v_2.p.xz * 3.0);
    float gone = metal::smoothstep(0.9, 1.0, metal::max(e_1.x, e_1.y) + ((_e187 - 0.5) * 0.07));
    metal::float3 _e196 = c_1;
    Solid _e200 = solid(_e196, 1.0 - gone, v_2.p, f);
    const auto _tmp_4 = _e200;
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
    float y [[user(loc3), center_perspective]];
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
    bool local_1 = {};
    bool local_2 = {};
    bool local_3 = {};
    bool local_4 = {};
    bool local_5 = {};
    metal::float3 tint = {};
    uint shape_1 = naga_f2u32(kind.w + 0.5);
    metal::float4 _e21 = f.plantB;
    stretch = _e21.yzy;
    if (shape_1 == 0u) {
        bool upper = i_1 >= 18u;
        side = naga_div(naga_mod(i_1, 18u), 3u);
        corner = naga_mod(i_1, 3u);
        float _e37 = f.plantA.x;
        float _e41 = f.plantA.y;
        wide = upper ? _e41 : _e37;
        float _e46 = f.plantA.z;
        float _e50 = f.plantA.w;
        float tall = upper ? _e50 : _e46;
        float _e55 = f.plantB.x;
        low = upper ? _e55 : 0.0;
        float _e58 = wide;
        lean = (_e58 / tall) + 0.3;
        float _e62 = low;
        float _e63 = low;
        uint _e65 = corner;
        y = (_e65 == 2u) ? (_e63 + tall) : _e62;
        uint _e69 = corner;
        if (_e69 == 2u) {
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
            uint k_4 = naga_mod(i_1, 6u);
            if (!((k_4 == 2u))) {
                local_1 = k_4 == 4u;
            } else {
                local_1 = true;
            }
            bool _e99 = local_1;
            if (!(_e99)) {
                local_2 = k_4 == 5u;
            } else {
                local_2 = true;
            }
            bool above = local_2;
            if (!((k_4 == 1u))) {
                local_3 = k_4 == 3u;
            } else {
                local_3 = true;
            }
            bool _e117 = local_3;
            if (!(_e117)) {
                local_4 = k_4 == 4u;
            } else {
                local_4 = true;
            }
            bool _e124 = local_4;
            corner = _e124 ? 1u : 0u;
            wide = above ? form.y : form.x;
            y = above ? form.z : 0.0;
            lean = above ? 0.8 : 0.25;
        } else {
            side = naga_div(i_1 - 36u, 3u);
            corner = naga_mod(i_1, 3u);
            uint _e142 = corner;
            wide = (_e142 == 2u) ? 0.0 : form.y;
            uint _e149 = corner;
            y = (_e149 == 2u) ? form.w : form.z;
            uint _e153 = corner;
            lean = (_e153 == 2u) ? 9.0 : 0.8;
        }
        if (shape_1 == 4u) {
            uint _e161 = side;
            uint _e164 = corner;
            float _e178 = hash(metal::float2(static_cast<float>(naga_mod(_e161 + ((_e164 == 1u) ? 1u : 0u), 6u)) + 1.0, kind.x + 1.0));
            float _e179 = wide;
            wide = _e179 * (0.62 + (0.6 * _e178));
            float _e185 = y;
            y = _e185 * (0.8 + (0.4 * _e178));
        }
    }
    uint _e191 = corner;
    if (_e191 == 2u) {
        float _e196 = wide;
        local_5 = _e196 == 0.0;
    } else {
        local_5 = false;
    }
    bool tip = local_5;
    uint _e201 = side;
    uint _e204 = corner;
    float turn = (static_cast<float>(_e201 + ((_e204 == 1u) ? 1u : 0u)) * 1.0471976) + kind.x;
    metal::float2 out = metal::float2(metal::cos(turn), -(metal::sin(turn)));
    float _e218 = wide;
    float _e220 = y;
    metal::float3 local_11 = metal::float3(out * _e218, _e220).xzy;
    metal::float3 _e226 = stretch;
    metal::float3 p_16 = place.xyz + ((local_11 * place.w) * _e226);
    uint _e229 = side;
    float half_side = ((static_cast<float>(_e229) * 1.0471976) + 0.5235988) + kind.x;
    float _e242 = lean;
    metal::float3 n_9 = metal::normalize(metal::float3(tip ? metal::float2(metal::cos(half_side), -(metal::sin(half_side))) : out, _e242).xzy);
    metal::float4 _e253 = f.plants.inner[naga_f2u32(kind.y) & 7u];
    tint = _e253.xyz;
    if (shape_1 == 4u) {
        metal::float4 _e261 = f.ground;
        metal::float4 _e269 = measured(((place.xz / _e261.xy) * 0.5) + metal::float2(0.5), tintT, held);
        metal::float3 _e270 = tint;
        float _e278 = f.earth.x;
        tint = metal::mix(_e270, _e269.xyz * 0.92, _e269.w * _e278);
    }
    float _e284 = f.clouds.w;
    float white = (_e284 * 0.62) * metal::smoothstep(0.55, 1.05, (kind.z * 0.55) + (n_9.y * 0.7));
    metal::float3 _e298 = tint;
    metal::float3 _e299 = tint;
    float _e308 = f.clouds.w;
    tint = metal::mix(_e298, _e299 * metal::float3(0.42, 0.62, 0.86), _e308);
    float _e311 = y;
    float _e322 = lit(place.xyz + metal::float3(0.0, ((_e311 * place.w) * 1.3) + 0.02, 0.0), f, shadeT, held);
    float reach_2 = metal::mix(0.18, 1.0, _e322);
    metal::float4x4 _e328 = f.clip;
    metal::float3 _e332 = tint;
    float _e339 = under(place.xyz, f, noiseT, tiled);
    metal::float3 _e341 = light(n_9, reach_2 * _e339, f);
    float _e342 = y;
    const auto _tmp_5 = Tree {_e328 * metal::float4(p_16, 1.0), p_16, metal::mix(_e332, metal::float3(0.88, 0.93, 1.0), white), _e341, _e342};
    return tree_vOutput { _tmp_5.at, _tmp_5.p, _tmp_5.colour, _tmp_5.light, _tmp_5.y };
}


struct tree_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    metal::float3 colour_2 [[user(loc1), center_perspective]];
    metal::float3 light_1 [[user(loc2), center_perspective]];
    float y_1 [[user(loc3), center_perspective]];
};
struct tree_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment tree_fOutput tree_f(
  tree_fInput varyings_6 [[stage_in]]
, metal::float4 at_5 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Tree v_3 = { at_5, varyings_6.p_13, varyings_6.colour_2, varyings_6.light_1, varyings_6.y_1 };
    metal::float3 _e4 = tone(v_3.colour * v_3.light, f);
    Solid _e12 = solid(_e4 * metal::mix(0.6, 1.15, v_3.y), 1.0, v_3.p, f);
    const auto _tmp_6 = _e12;
    return tree_fOutput { _tmp_6.colour, _tmp_6.near };
}


struct lift_vInput {
    metal::float3 p_1 [[attribute(0)]];
    metal::float3 n_1 [[attribute(1)]];
    metal::float3 colour [[attribute(2)]];
};
struct lift_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), center_perspective]];
    metal::float3 colour [[user(loc2), center_perspective]];
};
vertex lift_vOutput lift_v(
  lift_vInput varyings_7 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto p_1 = varyings_7.p_1;
    const auto n_1 = varyings_7.n_1;
    const auto colour = varyings_7.colour;
    metal::float4 _e4 = closer(p_1, 0.004, f);
    const auto _tmp_7 = Lift {_e4, p_1, n_1, colour};
    return lift_vOutput { _tmp_7.at, _tmp_7.p, _tmp_7.n, _tmp_7.colour };
}


struct lift_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    metal::float3 n_5 [[user(loc1), center_perspective]];
    metal::float3 colour_2 [[user(loc2), center_perspective]];
};
struct lift_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment lift_fOutput lift_f(
  lift_fInput varyings_8 [[stage_in]]
, metal::float4 at_6 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Lift v_4 = { at_6, varyings_8.p_13, varyings_8.n_5, varyings_8.colour_2 };
    metal::float4 _e6 = f.ground;
    metal::float2 e_2 = metal::abs(v_4.p.xz) / _e6.xy;
    if (metal::max(e_2.x, e_2.y) > 0.95) {
        metal::discard_fragment();
    }
    float _e22 = lit(v_4.p + metal::float3(0.0, 0.02, 0.0), f, shadeT, held);
    float _e27 = under(v_4.p, f, noiseT, tiled);
    metal::float3 _e29 = light(metal::normalize(v_4.n), metal::mix(0.5, 1.0, _e22) * _e27, f);
    metal::float3 _e35 = tone(v_4.colour * metal::max(_e29, metal::float3(0.62)), f);
    Solid _e38 = solid(_e35, 1.0, v_4.p, f);
    const auto _tmp_8 = _e38;
    return lift_fOutput { _tmp_8.colour, _tmp_8.near };
}


struct trail_edge_vInput {
    metal::float4 a_2 [[attribute(0)]];
    metal::float4 b [[attribute(1)]];
};
struct trail_edge_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
vertex trail_edge_vOutput trail_edge_v(
  trail_edge_vInput varyings_9 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_2 = varyings_9.a_2;
    const auto b = varyings_9.b;
    Strip _e8 = strip(a_2.xy, a_2.zw, b.x, b.y * 1.9, f, shadeT, held);
    const auto _tmp_9 = _e8;
    return trail_edge_vOutput { _tmp_9.at, _tmp_9.p, _tmp_9.across, _tmp_9.faint };
}


struct trail_vInput {
    metal::float4 a_3 [[attribute(0)]];
    metal::float4 b_1 [[attribute(1)]];
};
struct trail_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
vertex trail_vOutput trail_v(
  trail_vInput varyings_10 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_3 = varyings_10.a_3;
    const auto b_1 = varyings_10.b_1;
    Strip _e6 = strip(a_3.xy, a_3.zw, b_1.x, b_1.y, f, shadeT, held);
    const auto _tmp_10 = _e6;
    return trail_vOutput { _tmp_10.at, _tmp_10.p, _tmp_10.across, _tmp_10.faint };
}


struct trail_edge_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct trail_edge_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment trail_edge_fOutput trail_edge_f(
  trail_edge_fInput varyings_11 [[stage_in]]
, metal::float4 at_7 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_5 = { at_7, varyings_11.p_13, varyings_11.across_1, varyings_11.faint };
    metal::float4 _e3 = f.trailEdge;
    Solid _e4 = worn(v_5, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_11 = _e4;
    return trail_edge_fOutput { _tmp_11.colour, _tmp_11.near };
}


struct trail_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct trail_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment trail_fOutput trail_f(
  trail_fInput varyings_12 [[stage_in]]
, metal::float4 at_8 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_6 = { at_8, varyings_12.p_13, varyings_12.across_1, varyings_12.faint };
    metal::float4 _e3 = f.trail;
    Solid _e4 = worn(v_6, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_12 = _e4;
    return trail_fOutput { _tmp_12.colour, _tmp_12.near };
}


struct street_vInput {
    metal::float4 a_4 [[attribute(0)]];
    metal::float4 b_2 [[attribute(1)]];
};
struct street_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
vertex street_vOutput street_v(
  street_vInput varyings_13 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_4 = varyings_13.a_4;
    const auto b_2 = varyings_13.b_2;
    Strip s = {};
    Strip _e6 = strip(a_4.xy, a_4.zw, b_2.x, b_2.y, f, shadeT, held);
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
    const auto _tmp_13 = _e33;
    return street_vOutput { _tmp_13.at, _tmp_13.p, _tmp_13.across, _tmp_13.faint };
}


struct street_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct street_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment street_fOutput street_f(
  street_fInput varyings_14 [[stage_in]]
, metal::float4 at_9 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_7 = { at_9, varyings_14.p_13, varyings_14.across_1, varyings_14.faint };
    metal::float4 _e3 = f.street;
    Solid _e4 = worn(v_7, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_14 = _e4;
    return street_fOutput { _tmp_14.colour, _tmp_14.near };
}


struct block_vInput {
    metal::float4 a_5 [[attribute(0)]];
};
struct block_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float up [[user(loc1), center_perspective]];
    metal::float3 n [[user(loc2), flat]];
    float tone [[user(loc3), flat]];
};
vertex block_vOutput block_v(
  block_vInput varyings_15 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_5 = varyings_15.a_5;
    float up_4 = metal::floor(a_5.w / 4096.0);
    float tone_1 = metal::floor((a_5.w - (up_4 * 4096.0)) / 512.0);
    float way_1 = (a_5.w - (up_4 * 4096.0)) - (tone_1 * 512.0);
    float turn_1 = way_1 * 0.024543693;
    metal::float3 n_10 = (way_1 > 255.5) ? metal::float3(0.0, 1.0, 0.0) : metal::float3(metal::cos(turn_1), 0.0, metal::sin(turn_1));
    metal::float4x4 _e34 = f.clip;
    const auto _tmp_15 = Block {_e34 * metal::float4(a_5.xyz, 1.0), a_5.xyz, up_4, n_10, tone_1};
    return block_vOutput { _tmp_15.at, _tmp_15.p, _tmp_15.up, _tmp_15.n, _tmp_15.tone };
}


struct block_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    float up_4 [[user(loc1), center_perspective]];
    metal::float3 n_5 [[user(loc2), flat]];
    float tone_1 [[user(loc3), flat]];
};
struct block_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment block_fOutput block_f(
  block_fInput varyings_16 [[stage_in]]
, metal::float4 at_10 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Block v_8 = { at_10, varyings_16.p_13, varyings_16.up_4, varyings_16.n_5, varyings_16.tone_1 };
    metal::float3 c_2 = {};
    metal::float3 shown = {};
    metal::float4 _e6 = f.ground;
    metal::float2 e_3 = metal::abs(metal::float3(v_8.p).xz) / _e6.xy;
    if (metal::max(e_3.x, e_3.y) > 0.95) {
        metal::discard_fragment();
    }
    float roof = metal::step(0.5, v_8.n[1]);
    metal::float4 _e21 = f.eye;
    float _e27 = f.size.w;
    float pixel_2 = metal::distance(v_8.p, _e21.xyz) * _e27;
    float far_2 = metal::smoothstep(0.004, 0.016, pixel_2);
    float tone_2 = metal::mix(v_8.tone / 7.0, 0.35, far_2 * 0.7);
    metal::float4 _e41 = f.wallA;
    metal::float4 _e45 = f.wallB;
    metal::float4 _e50 = f.roof;
    metal::float4 _e54 = f.wallB;
    c_2 = metal::mix(metal::mix(_e41.xyz, _e45.xyz, tone_2), metal::mix(_e50.xyz, _e54.xyz, 0.05 + (0.22 * tone_2)), roof);
    float _e68 = f.ground.w;
    float metres_1 = v_8.p[1] / _e68;
    float _e82 = f.ground.w;
    float along = metal::dot(metal::float3(v_8.p).xz, metal::float2(-(v_8.n[2]), v_8.n[0])) / _e82;
    metal::float2 grid = metal::float2(along / 6.5, metres_1 / 6.0);
    float _e90 = metal::fwidth(grid.x);
    float _e92 = metal::fwidth(grid.y);
    float fine_1 = metal::max(_e90, _e92);
    metal::float2 q_9 = metal::abs(metal::fract(grid) - metal::float2(0.5));
    float glass = (((1.0 - roof) * metal::smoothstep(0.34, 0.26, q_9.x)) * metal::smoothstep(0.3, 0.22, q_9.y)) * metal::smoothstep(0.55, 0.2, fine_1);
    metal::float3 _e115 = c_2;
    c_2 = _e115 * (1.0 - (0.22 * glass));
    metal::float3 _e121 = c_2;
    float _e129 = f.clouds.w;
    c_2 = metal::mix(_e121, metal::float3(0.9, 0.93, 0.99), _e129 * roof);
    float deep_1 = metal::mix(0.62, 1.0, metal::smoothstep(0.0, 0.9, v_8.up));
    metal::float4 _e141 = shade(metal::float3(v_8.p).xz, f, shadeT, held);
    metal::float3 lean_1 = metal::normalize(metal::float3(_e141.z * 1.6, 1.0, _e141.w * 1.6));
    metal::float3 n_11 = metal::normalize(metal::mix(v_8.n, lean_1, metal::max(roof, far_2 * 0.6)));
    float _e163 = lit(v_8.p + metal::float3(0.0, 0.02, 0.0), f, shadeT, held);
    float _e165 = under(v_8.p, f, noiseT, tiled);
    metal::float3 _e167 = light(n_11, _e163 * _e165, f);
    metal::float3 l_2 = _e167 * deep_1;
    metal::float3 _e169 = c_2;
    metal::float3 _e176 = tone(_e169 * metal::max(l_2, metal::float3(0.3, 0.28, 0.32)), f);
    shown = _e176;
    float _e182 = hash(metal::floor(grid) + metal::float2(v_8.tone));
    float _e189 = f.roof.w;
    float lamp = (metal::step(0.72, _e182) * glass) * _e189;
    metal::float3 _e191 = shown;
    shown = metal::mix(_e191, metal::float3(1.0, 0.72, 0.36), lamp);
    metal::float3 _e197 = shown;
    Solid _e200 = solid(_e197, 1.0, v_8.p, f);
    const auto _tmp_16 = _e200;
    return block_fOutput { _tmp_16.colour, _tmp_16.near };
}


struct touch_vInput {
    metal::float4 a_6 [[attribute(0)]];
    metal::float4 b_3 [[attribute(1)]];
};
struct touch_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float across [[user(loc1), center_perspective]];
    float along [[user(loc2), center_perspective]];
};
vertex touch_vOutput touch_v(
  touch_vInput varyings_17 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_6 = varyings_17.a_6;
    const auto b_3 = varyings_17.b_3;
    metal::float4 _e4 = f.sun;
    float _e11 = f.size.z;
    metal::float2 away = (-(metal::normalize(_e4.xz)) * _e11) * 0.9;
    float _e27 = f.ahead.w;
    float _e34 = f.size.z;
    metal::float2 xz_4 = (a_6.xy + away) + ((a_6.zw * ((b_3.x * 2.6) + ((b_3.w * 2.0) * _e27))) * _e34);
    metal::float4 _e38 = shade(xz_4, f, shadeT, held);
    metal::float3 p_17 = metal::float3(xz_4.x, _e38.y + 0.002, xz_4.y);
    metal::float4 _e45 = closer(p_17, 0.03, f);
    const auto _tmp_17 = Dark {_e45, p_17, b_3.x, b_3.z};
    return touch_vOutput { _tmp_17.at, _tmp_17.p, _tmp_17.across, _tmp_17.along };
}


struct touch_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float along [[user(loc2), center_perspective]];
};
struct touch_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment touch_fOutput touch_f(
  touch_fInput varyings_18 [[stage_in]]
, metal::float4 at_11 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Dark v_9 = { at_11, varyings_18.p_13, varyings_18.across_1, varyings_18.along };
    float _e5 = f.head.w;
    if (v_9.along > _e5) {
        metal::discard_fragment();
    }
    float a_18 = 1.0 - (v_9.across * v_9.across);
    Solid _e20 = solid(metal::float3(0.03, 0.02, 0.03), (0.5 * a_18) * a_18, v_9.p, f);
    const auto _tmp_18 = _e20;
    return touch_fOutput { _tmp_18.colour, _tmp_18.near };
}


struct letter_vInput {
    metal::float4 a_7 [[attribute(0)]];
    metal::float2 b_4 [[attribute(1)]];
};
struct letter_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float2 uv [[user(loc1), center_perspective]];
    float strength [[user(loc2), center_perspective]];
};
vertex letter_vOutput letter_v(
  letter_vInput varyings_19 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_7 = varyings_19.a_7;
    const auto b_4 = varyings_19.b_4;
    metal::float3 p_18 = metal::float3(a_7.x, b_4.x, a_7.y);
    uint i_8 = naga_f2u32(b_4.y + 0.5);
    float s_4 = f.names.inner[naga_div(i_8, 4u)][naga_mod(i_8, 4u)];
    metal::float4 _e25 = closer(p_18, 0.12, f);
    metal::float4 at_12 = (s_4 > 0.0) ? _e25 : metal::float4(0.0, 0.0, -2.0, 1.0);
    const auto _tmp_19 = Letter {at_12, p_18, a_7.zw, s_4};
    return letter_vOutput { _tmp_19.at, _tmp_19.p, _tmp_19.uv, _tmp_19.strength };
}


struct letter_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    metal::float2 uv_4 [[user(loc1), center_perspective]];
    float strength [[user(loc2), center_perspective]];
};
struct letter_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment letter_fOutput letter_f(
  letter_fInput varyings_20 [[stage_in]]
, metal::float4 at_13 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Letter v_10 = { at_13, varyings_20.p_13, varyings_20.uv_4, varyings_20.strength };
    metal::float4 _e4 = wordsT.sample(held, v_10.uv);
    metal::float2 w_1 = _e4.xy;
    float _e16 = lit(v_10.p + metal::float3(0.0, 0.012, 0.0), f, shadeT, held);
    float _e18 = under(v_10.p, f, noiseT, tiled);
    metal::float3 _e20 = light(metal::float3(0.0, 1.0, 0.0), _e16 * _e18, f);
    float _e26 = f.nameEdge.w;
    float a_19 = metal::max(w_1.x, w_1.y * _e26);
    metal::float4 _e31 = f.nameEdge;
    metal::float4 _e35 = f.nameInk;
    metal::float3 _e42 = painted(metal::mix(_e31.xyz, _e35.xyz, w_1.x), metal::min(_e20, metal::float3(1.3)), f);
    Solid _e46 = solid(_e42, a_19 * v_10.strength, v_10.p, f);
    const auto _tmp_20 = _e46;
    return letter_fOutput { _tmp_20.colour, _tmp_20.near };
}


struct line_vInput {
    metal::float4 a_8 [[attribute(0)]];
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
  line_vInput varyings_21 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_8 = varyings_21.a_8;
    const auto side_1 = varyings_21.side_1;
    const auto up = varyings_21.up;
    const auto c_3 = varyings_21.c_3;
    Line _e6 = band(a_8, side_1, up, c_3, 1.0, 0.25, f, shadeT, held);
    const auto _tmp_21 = _e6;
    return line_vOutput { _tmp_21.at, _tmp_21.p, _tmp_21.n, _tmp_21.colour, _tmp_21.along, _tmp_21.seen };
}


struct line_edge_vInput {
    metal::float4 a_9 [[attribute(0)]];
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
  line_edge_vInput varyings_22 [[stage_in]]
, uint i_2 [[instance_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_9 = varyings_22.a_9;
    const auto side_2 = varyings_22.side_2;
    const auto up_1 = varyings_22.up_1;
    const auto c_4 = varyings_22.c_4;
    metal::float4 _e7 = f.lineRim;
    metal::float4 _e11 = f.lineEdge;
    metal::float3 edge_1 = (i_2 == 1u) ? _e11.xyz : _e7.xyz;
    Line _e24 = band(a_9, side_2, up_1, metal::float4(edge_1, c_4.w), (i_2 == 1u) ? 1.5 : 1.85, 0.24, f, shadeT, held);
    const auto _tmp_22 = _e24;
    return line_edge_vOutput { _tmp_22.at, _tmp_22.p, _tmp_22.n, _tmp_22.colour, _tmp_22.along, _tmp_22.seen };
}


struct line_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    metal::float3 n_5 [[user(loc1), center_perspective]];
    metal::float3 colour_2 [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen_1 [[user(loc4), center_perspective]];
};
struct line_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment line_fOutput line_f(
  line_fInput varyings_23 [[stage_in]]
, metal::float4 at_14 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Line v_11 = { at_14, varyings_23.p_13, varyings_23.n_5, varyings_23.colour_2, varyings_23.along, varyings_23.seen_1 };
    bool local_6 = {};
    metal::float3 c_5 = {};
    float _e5 = f.head.w;
    if (!((v_11.along > _e5))) {
        local_6 = v_11.seen < 0.5;
    } else {
        local_6 = true;
    }
    bool _e14 = local_6;
    if (_e14) {
        metal::discard_fragment();
    }
    metal::float3 n_12 = metal::normalize(v_11.n);
    float _e23 = lit(v_11.p + metal::float3(0.0, 0.03, 0.0), f, shadeT, held);
    float _e28 = under(v_11.p, f, noiseT, tiled);
    metal::float3 _e30 = light(n_12, metal::mix(0.55, 1.0, _e23) * _e28, f);
    float _e34 = f.head.w;
    float _e40 = f.head.w;
    float _e46 = f.head.w;
    float head = metal::smoothstep(_e34 - 0.012, _e40, v_11.along) * metal::step(_e46, 0.999);
    metal::float3 _e67 = tone((v_11.colour * metal::max(_e30 * 0.75, metal::float3(0.8))) + ((v_11.colour * 0.75) * (0.6 + (0.4 * n_12.y))), f);
    c_5 = _e67;
    metal::float3 _e69 = c_5;
    c_5 = metal::mix(_e69, metal::float3(1.0, 0.97, 0.9), head * 0.75);
    metal::float3 _e77 = c_5;
    Solid _e80 = solid(_e77, 1.0, v_11.p, f);
    const auto _tmp_23 = _e80;
    return line_fOutput { _tmp_23.colour, _tmp_23.near };
}


struct line_edge_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    metal::float3 n_5 [[user(loc1), center_perspective]];
    metal::float3 colour_2 [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen_1 [[user(loc4), center_perspective]];
};
struct line_edge_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment line_edge_fOutput line_edge_f(
  line_edge_fInput varyings_24 [[stage_in]]
, metal::float4 at_15 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Line v_12 = { at_15, varyings_24.p_13, varyings_24.n_5, varyings_24.colour_2, varyings_24.along, varyings_24.seen_1 };
    bool local_7 = {};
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
    Solid _e18 = solid(v_12.colour, 0.96, v_12.p, f);
    const auto _tmp_24 = _e18;
    return line_edge_fOutput { _tmp_24.colour, _tmp_24.near };
}


struct sign_vInput {
    metal::float4 a_10 [[attribute(0)]];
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
  sign_vInput varyings_25 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_10 = varyings_25.a_10;
    const auto b_5 = varyings_25.b_5;
    const auto ink = varyings_25.ink;
    const auto edge = varyings_25.edge;
    metal::float4 c_6 = {};
    metal::float4x4 _e6 = f.clip;
    c_6 = _e6 * metal::float4(a_10.xyz, 1.0);
    float _e16 = f.paint.w;
    metal::float4 _e20 = f.size;
    float _e26 = c_6.w;
    metal::float2 by_2 = (((b_5.xy * _e16) / _e20.xy) * 2.0) * _e26;
    metal::float4 _e28 = c_6;
    metal::float4 _e31 = c_6;
    c_6 = metal::float4(_e28.xy + by_2, _e31.zw);
    metal::float4 _e34 = c_6;
    const auto _tmp_25 = Sign {_e34, a_10.xyz, b_5.zw, {}, metal::float4(ink.xyz, ink.w * a_10.w), metal::float4(edge.xyz, edge.w * a_10.w)};
    return sign_vOutput { _tmp_25.at, _tmp_25.p, _tmp_25.uv, _tmp_25.ink, _tmp_25.edge };
}


struct sign_fInput {
    metal::float3 p_13 [[user(loc0), center_perspective]];
    metal::float2 uv_4 [[user(loc1), center_perspective]];
    metal::float4 ink_1 [[user(loc2), center_perspective]];
    metal::float4 edge_1 [[user(loc3), center_perspective]];
};
struct sign_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment sign_fOutput sign_f(
  sign_fInput varyings_26 [[stage_in]]
, metal::float4 at_16 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
) {
    const Sign v_13 = { at_16, varyings_26.p_13, varyings_26.uv_4, {}, varyings_26.ink_1, varyings_26.edge_1 };
    metal::float4 _e7 = wordsT.sample(held, metal::max(v_13.uv, metal::float2(0.0)));
    metal::float2 w_2 = _e7.xy;
    if (v_13.uv.x < 0.0) {
        Solid _e20 = solid(v_13.ink.xyz, v_13.ink.w * 0.75, v_13.p, f);
        const auto _tmp_26 = _e20;
        return sign_fOutput { _tmp_26.colour, _tmp_26.near };
    }
    Solid _e37 = solid(metal::mix(v_13.edge.xyz, v_13.ink.xyz, w_2.x), metal::max(w_2.x * v_13.ink.w, w_2.y * v_13.edge.w), v_13.p, f);
    const auto _tmp_27 = _e37;
    return sign_fOutput { _tmp_27.colour, _tmp_27.near };
}


struct spark_vInput {
};
struct spark_vOutput {
    metal::float4 at [[position]];
    metal::float2 uv [[user(loc0), center_perspective]];
};
vertex spark_vOutput spark_v(
  uint i_3 [[vertex_id]]
, constant Frame& f [[buffer(0)]]
) {
    metal::float4 c_7 = {};
    metal::float2 q_10 = type_14 {{metal::float2(-1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[i_3 & 3u];
    metal::float4 _e19 = f.head;
    metal::float4 _e27 = closer(_e19.xyz + metal::float3(0.0, 0.02, 0.0), 0.3, f);
    c_7 = _e27;
    metal::float4 _e29 = c_7;
    float _e36 = f.paint.w;
    metal::float4 _e40 = f.size;
    float _e46 = c_7.w;
    metal::float4 _e49 = c_7;
    c_7 = metal::float4(_e29.xy + (((((q_10 * 23.0) * _e36) / _e40.xy) * 2.0) * _e46), _e49.zw);
    metal::float4 _e52 = c_7;
    const auto _tmp_28 = Whole {_e52, q_10};
    return spark_vOutput { _tmp_28.at, _tmp_28.uv };
}


struct spark_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct spark_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment spark_fOutput spark_f(
  spark_fInput varyings_28 [[stage_in]]
, metal::float4 at_17 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Whole v_14 = { at_17, varyings_28.uv_4 };
    float r_1 = metal::length(v_14.uv);
    float core = 1.0 - metal::smoothstep(0.15, 0.24, r_1);
    float glow = 0.75 * metal::pow(metal::max(0.0, 1.0 - r_1), 1.6);
    metal::float4 _e26 = f.head;
    Solid _e28 = solid(metal::mix(metal::float3(1.0, 0.62, 0.25), metal::float3(1.0), core), metal::max(core, glow), _e26.xyz, f);
    const auto _tmp_29 = _e28;
    return spark_fOutput { _tmp_29.colour, _tmp_29.near };
}

int naga_f2i32(float value) {
    return static_cast<int>(metal::clamp(value, -2147483600.0, 2147483500.0));
}


struct air_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct air_fOutput {
    metal::float4 member_29 [[color(0)]];
};
fragment air_fOutput air_f(
  air_fInput varyings_29 [[stage_in]]
, metal::float4 at_18 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_15 = { at_18, varyings_29.uv_4 };
    float at = {};
    float through = 1.0;
    metal::float3 c_8 = metal::float3(0.0);
    int k = 0;
    metal::float2 m = {};
    float fog = {};
    float lid = {};
    float reach = {};
    float thick = {};
    metal::float3 col = {};
    metal::float3 _e2 = ray(v_15.uv, f);
    metal::float4 _e7 = nearT.sample(held, v_15.uv, metal::level(0.0));
    float near = _e7.x;
    float stop = (near > 0.0) ? (1.0 / metal::max(near, 0.0001)) : 10000.0;
    float _e20 = f.ground.x;
    float _e27 = f.ground.y;
    metal::float3 low_1 = metal::float3(-(_e20) - 7.0, -0.75, -(_e27) - 7.0);
    float _e36 = f.ground.x;
    float _e42 = f.clouds.x;
    float _e48 = f.ground.y;
    metal::float3 high = metal::float3(_e36 + 7.0, _e42 + 0.76, _e48 + 7.0);
    metal::float4 _e54 = f.eye;
    metal::float3 a_20 = (low_1 - _e54.xyz) / _e2;
    metal::float4 _e60 = f.eye;
    metal::float3 b_7 = (high - _e60.xyz) / _e2;
    metal::float3 first = metal::min(a_20, b_7);
    metal::float3 last = metal::max(a_20, b_7);
    float start = metal::max(0.0, metal::max(first.x, metal::max(first.y, first.z)));
    float end = metal::min(metal::min(last.x, metal::min(last.y, last.z)), stop);
    if (end <= start) {
        return air_fOutput { metal::float4(0.0, 0.0, 0.0, 1.0) };
    }
    float _e88 = f.steps.x;
    int count = naga_f2i32(_e88);
    float step = (end - start) / static_cast<float>(count);
    float _e95 = dither(v_15.at.xy);
    at = start + (step * _e95);
    metal::float4 _e106 = f.disc;
    metal::float4 _e110 = f.sun;
    float toward = 0.5 + (1.6 * metal::pow(metal::max(0.0, (metal::dot(_e2, metal::normalize(_e106.xyz + _e110.xyz)) * 0.5) + 0.5), 4.0));
    metal::float4 _e129 = f.disc;
    float rim = metal::pow(metal::max(0.0, metal::dot(_e2, _e129.xyz)), 6.0);
    metal::float4 _e138 = f.sunC;
    metal::float3 warm_1 = _e138.xyz * 1.15;
    bool loop_init_3 = true;
    while(true) {
        if (!loop_init_3) {
            int _e441 = k;
            k = as_type<int>(as_type<uint>(_e441) + as_type<uint>(1));
        }
        loop_init_3 = false;
        int _e144 = k;
        if (_e144 < count) {
        } else {
            break;
        }
        {
            metal::float4 _e148 = f.eye;
            float _e150 = at;
            metal::float3 p_19 = _e148.xyz + (_e2 * _e150);
            float _e153 = at;
            at = _e153 + step;
            metal::float4 _e159 = f.ground;
            metal::float2 o = metal::abs(p_19.xz) - _e159.xy;
            float out_1 = metal::max(o.x, o.y);
            bool inside = out_1 < 0.0;
            float edge_2 = metal::smoothstep(7.0, 3.5, metal::length(metal::max(o, metal::float2(0.0))));
            if (edge_2 <= 0.0) {
                continue;
            }
            m = metal::float2(-9.0, -0.35);
            if (inside) {
                metal::float4 _e181 = shade(p_19.xz, f, shadeT, held);
                m = _e181.xy;
            }
            float _e185 = m.y;
            float above_1 = p_19.y - _e185;
            bool below = above_1 < 0.0;
            fog = 0.0;
            lid = -9.0;
            if (below) {
                if (!(inside)) {
                    continue;
                }
                fog = 1.0;
                lid = p_19.y + 0.3;
                m.x = -9.0;
            } else {
                float _e204 = f.cool.w;
                if (p_19.y < (_e204 + 0.95)) {
                    float _e212 = f.eye.w;
                    float _e223 = f.eye.w;
                    metal::float3 q_11 = metal::float3(p_19.x + (_e212 * 0.05), p_19.y * 1.3, p_19.z + (_e223 * 0.02));
                    float _e231 = f.cool.w;
                    metal::float2 _e234 = noise(q_11 * 0.16, noiseT, tiled);
                    float _e245 = f.eye.w;
                    metal::float2 _e252 = noise((q_11 * 0.62) + metal::float3(0.0, _e245 * 0.01, 0.0), noiseT, tiled);
                    float _e262 = f.plantB.w;
                    lid = (_e231 + ((((_e234.x - 0.45) * 0.85) + ((_e252.y - 0.5) * 0.22)) * _e262)) + (metal::smoothstep(-0.9, 0.5, out_1) * 0.3);
                    float _e271 = lid;
                    fog = metal::smoothstep(0.0, 0.16, _e271 - p_19.y);
                    if (inside) {
                        float _e277 = fog;
                        fog = _e277 * ((metal::smoothstep(-0.9, 0.1, out_1) * 0.85) + (0.15 * metal::smoothstep(0.35, 0.0, above_1)));
                    }
                }
            }
            float _e293 = f.skyC.w;
            float thin = _e293 * ((0.1 * metal::exp(-(metal::max(0.0, p_19.y)) * 1.1)) + 0.012);
            float _e307 = cumulus(p_19, true, f, noiseT, tiled);
            float _e308 = fog;
            float density = (((_e308 * 3.4) + (_e307 * 3.6)) + thin) * edge_2;
            if (density < 0.002) {
                continue;
            }
            reach = 1.0;
            if (inside) {
                float _e322 = m.x;
                reach = metal::smoothstep(-0.05, 0.12, p_19.y - _e322);
            }
            thick = 0.0;
            float _e329 = fog;
            if (_e329 > 0.02) {
                float _e332 = thick;
                float _e333 = lid;
                float _e338 = f.sun.y;
                thick = _e332 + (metal::smoothstep(0.0, 0.35, _e333 - (p_19.y + (_e338 * 0.3))) * 1.1);
            }
            if (_e307 > 0.02) {
                float _e351 = thick;
                metal::float4 _e354 = f.sun;
                float _e360 = cumulus(p_19 + (_e354.xyz * 0.16), false, f, noiseT, tiled);
                metal::float4 _e365 = f.sun;
                float _e371 = cumulus(p_19 + (_e365.xyz * 0.34), false, f, noiseT, tiled);
                thick = _e351 + ((_e360 * 1.1) + (_e371 * 0.8));
            } else {
                float _e376 = reach;
                float _e377 = under(p_19, f, noiseT, tiled);
                float _e381 = f.bounce.w;
                reach = _e376 * metal::mix(1.0, _e377, _e381);
            }
            float _e385 = thick;
            float self = metal::exp(-(_e385) * 1.25);
            float e_4 = 1.0 - metal::exp(-(density) * step);
            metal::float4 _e397 = f.cool;
            float _e412 = reach;
            col = metal::mix(_e397.xyz * ((_e307 >= 0.02) ? 0.7 : 0.55), warm_1 * ((toward * 0.5) + ((0.45 * rim) * self)), metal::clamp(_e412 * self, 0.0, 1.0));
            metal::float3 _e419 = col;
            metal::float4 _e422 = f.skyC;
            col = _e419 + (_e422.xyz * 0.1);
            metal::float3 _e427 = c_8;
            float _e428 = through;
            metal::float3 _e430 = col;
            c_8 = _e427 + ((_e428 * e_4) * _e430);
            float _e433 = through;
            through = _e433 * (1.0 - e_4);
            float _e437 = through;
            if (_e437 < 0.02) {
                break;
            }
        }
    }
    metal::float3 _e443 = c_8;
    float _e444 = through;
    return air_fOutput { metal::float4(_e443, _e444) };
}

int naga_abs(int val) {
    return metal::select(as_type<int>(-as_type<uint>(val)), val, val >= 0);
}


struct soft_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct soft_fOutput {
    metal::float4 member_30 [[color(0)]];
};
fragment soft_fOutput soft_f(
  soft_fInput varyings_30 [[stage_in]]
, metal::float4 at_19 [[position]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_16 = { at_19, varyings_30.uv_4 };
    metal::float4 s_1 = metal::float4(0.0);
    int j = 0;
    int i_4 = {};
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
            i_4 = 0;
            bool loop_init_5 = true;
            while(true) {
                if (!loop_init_5) {
                    int _e58 = i_4;
                    i_4 = as_type<int>(as_type<uint>(_e58) + as_type<uint>(1));
                }
                loop_init_5 = false;
                int _e17 = i_4;
                if (_e17 < 3) {
                } else {
                    break;
                }
                {
                    metal::float4 _e20 = s_1;
                    int _e24 = i_4;
                    int _e26 = j;
                    metal::float4 _e40 = airT.sample(held, (v_16.uv + (((metal::float2(static_cast<float>(_e24), static_cast<float>(_e26)) * 2.0) - metal::float2(2.0)) * px)) + (0.5 * px), metal::level(0.0));
                    int _e41 = i_4;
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
    metal::float4 member_31 [[color(0)]];
};
fragment rays_fOutput rays_f(
  rays_fInput varyings_31 [[stage_in]]
, metal::float4 at_20 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_17 = { at_20, varyings_31.uv_4 };
    float s_2 = 0.0;
    float w = 0.0;
    int k_1 = 0;
    float _e4 = f.sunAt.z;
    if (_e4 <= 0.0) {
        return rays_fOutput { metal::float4(0.0) };
    }
    float _e12 = f.sunAt.w;
    metal::float2 wide_2 = metal::float2(_e12, 1.0);
    metal::float4 _e17 = f.sunAt;
    metal::float2 to_2 = _e17.xy - v_17.uv;
    float _e24 = f.steps.y;
    int count_1 = naga_f2i32(_e24);
    float j_1 = metal::fract(52.982918 * metal::fract(metal::dot(v_17.at.xy, metal::float2(0.06711056, 0.00583715))));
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
            float q_12 = (static_cast<float>(_e44) + j_1) / static_cast<float>(count_1);
            metal::float2 u_1 = v_17.uv + (to_2 * q_12);
            metal::float4 _e54 = f.sunAt;
            metal::float2 ds = (u_1 - _e54.xy) * wide_2;
            float g_1 = metal::mix(0.35, 1.0, q_12);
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
    metal::float2 q_13 = -(to_2) * wide_2;
    float a_21 = metal::atan2(-(q_13.y), q_13.x);
    float _e95 = f.eye.w;
    metal::float2 _e102 = noise(metal::float3((a_21 * 0.55) + (_e95 * 0.004), 0.2, 0.7), noiseT, tiled);
    float _e111 = f.eye.w;
    metal::float2 _e118 = noise(metal::float3((a_21 * 1.7) - (_e111 * 0.006), 0.5, 0.1), noiseT, tiled);
    float fan = 0.45 + (0.85 * metal::smoothstep(0.38, 0.7, (_e102.x * 0.6) + (_e118.y * 0.4)));
    float far_3 = metal::exp(-(metal::length(q_13)) * 1.5);
    metal::float4 _e137 = f.sunC;
    float _e139 = s_2;
    float _e151 = f.sunAt.z;
    return rays_fOutput { metal::float4((((_e137.xyz * ((_e139 * 1.9) + (0.02 * far_3))) * fan) * far_3) * metal::min(1.0, _e151 * 8.0), 1.0) };
}


struct last_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
};
struct last_fOutput {
    metal::float4 member_32 [[color(0)]];
};
fragment last_fOutput last_f(
  last_fInput varyings_32 [[stage_in]]
, metal::float4 at_21 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> solidT [[texture(7)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::texture2d<float, metal::access::sample> rayT [[texture(10)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_18 = { at_21, varyings_32.uv_4 };
    metal::float3 c_9 = {};
    metal::float4 a_22 = airT.sample(held, v_18.uv, metal::level(0.0));
    metal::float4 _e10 = solidT.sample(held, v_18.uv, metal::level(0.0));
    c_9 = (_e10.xyz * a_22.w) + a_22.xyz;
    metal::float4 _e21 = nearT.sample(held, v_18.uv, metal::level(0.0));
    float land = 1.0 - metal::step(_e21.x, 0.00001);
    metal::float4 _e31 = rayT.sample(held, v_18.uv, metal::level(0.0));
    float _e36 = f.disc.w;
    metal::float3 r_2 = _e31.xyz * _e36;
    metal::float3 _e38 = c_9;
    metal::float3 _e43 = c_9;
    c_9 = _e38 + ((r_2 * metal::mix(0.9, 1.35, land)) * (1.0 - (0.6 * metal::clamp(metal::dot(_e43, metal::float3(0.33)), 0.0, 1.0))));
    metal::float3 _e56 = c_9;
    metal::float3 _e57 = c_9;
    c_9 = metal::mix(_e56, (_e57 * 1.06) - metal::float3(0.012), land);
    metal::float3 _e64 = c_9;
    metal::float3 _e67 = c_9;
    c_9 = _e64 / (metal::float3(1.0) + (metal::max(metal::float3(0.0), _e67 - metal::float3(0.8)) * 0.55));
    metal::float2 q_14 = v_18.uv - metal::float2(0.5);
    metal::float3 _e82 = c_9;
    c_9 = _e82 * (1.0 - (metal::dot(q_14, q_14) * 0.22));
    metal::float3 _e89 = c_9;
    float _e95 = f.eye.w;
    float _e101 = hash(v_18.at.xy + metal::float2(metal::fract(_e95) * 31.0));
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
  uint i_5 [[vertex_id]]
, uint n_2 [[instance_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    metal::float4 c_10 = {};
    float a_11 = {};
    bool local_8 = {};
    float k_5 = static_cast<float>(n_2);
    metal::float4 r_3 = metal::fract((metal::float4(0.8566749, 0.7338919, 0.6287067, 0.5385972) * k_5) + (0.13 * metal::sin(metal::float4(12.9, 78.2, 37.7, 93.1) * k_5)));
    float _e23 = f.look.w;
    float box = metal::clamp(_e23 * 0.9, 3.0, 9.0);
    metal::float4 _e31 = f.eye;
    metal::float4 _e35 = f.ahead;
    metal::float3 middle_2 = _e31.xyz + ((metal::normalize(_e35.xyz) * box) * 0.5);
    float t_4 = f.eye.w;
    metal::float3 sway = metal::float3(metal::sin((t_4 * (0.5 + r_3.w)) + k_5), 0.0, metal::cos((t_4 * (0.4 + r_3.x)) + (k_5 * 1.3))) * 0.05;
    float _e67 = f.flakes.z;
    float _e71 = f.flakes.y;
    float _e76 = f.flakes.z;
    metal::float3 gone_1 = ((metal::float3(_e67, -(_e71), _e76 * 0.4) * t_4) * (0.7 + (0.6 * r_3.w))) + sway;
    metal::float3 o_1 = metal::fract(r_3.xyz + ((gone_1 - middle_2) / metal::float3(box))) - metal::float3(0.5);
    metal::float3 p_20 = middle_2 + (o_1 * box);
    metal::float4 _e101 = f.eye;
    metal::float4 _e106 = f.ahead;
    float far_4 = metal::dot(p_20 - _e101.xyz, metal::normalize(_e106.xyz));
    metal::float2 q_15 = type_14 {{metal::float2(-1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[i_5 & 3u];
    metal::float4x4 _e128 = f.clip;
    c_10 = _e128 * metal::float4(p_20, 1.0);
    float _e136 = f.flakes.w;
    float _e149 = f.size.w;
    float wide_3 = ((_e136 * (0.6 + (0.8 * r_3.w))) / metal::max(far_4, 0.2)) / _e149;
    float _e154 = f.paint.w;
    float shown_2 = metal::clamp(wide_3, 0.9, 7.0 * _e154);
    float rim_1 = 1.0 - metal::smoothstep(0.36, 0.5, metal::max(metal::abs(o_1.x), metal::max(metal::abs(o_1.y), metal::abs(o_1.z))));
    metal::float4 _e174 = f.eye;
    metal::float3 d_2 = metal::normalize(p_20 - _e174.xyz);
    metal::float4 _e180 = f.disc;
    float _e190 = f.flakeC.w;
    float glow_1 = metal::pow(metal::max(0.0, metal::dot(d_2, _e180.xyz)), 5.0) * _e190;
    float _e195 = f.flakes.x;
    float _e209 = f.paint.w;
    a_11 = (((_e195 * rim_1) * metal::smoothstep(0.25, 0.9, far_4)) * metal::min(1.0, wide_3 / 0.9)) * metal::mix(1.0, 0.45, metal::smoothstep(2.5, 7.0, shown_2 / _e209));
    float _e219 = a_11;
    float _e220 = lit(p_20, f, shadeT, held);
    a_11 = _e219 * (metal::mix(0.55, 1.0, _e220) * (0.75 + glow_1));
    if (!((far_4 < 0.2))) {
        float _e233 = a_11;
        local_8 = _e233 < 0.01;
    } else {
        local_8 = true;
    }
    bool _e237 = local_8;
    if (_e237) {
        c_10 = metal::float4(2.0, 2.0, 2.0, 1.0);
    }
    metal::float4 _e243 = c_10;
    metal::float4 _e250 = f.size;
    float _e254 = c_10.w;
    metal::float4 _e257 = c_10;
    c_10 = metal::float4(_e243.xy + ((((q_15 * shown_2) * 2.0) / _e250.xy) * _e254), _e257.zw);
    metal::float4 _e260 = c_10;
    metal::float4 _e263 = f.flakeC;
    metal::float4 _e269 = f.flakeC;
    float _e276 = lit(p_20, f, shadeT, held);
    float _e278 = a_11;
    metal::float4 _e284 = f.eye;
    const auto _tmp_30 = Flake {_e260, q_15, {}, metal::float4(metal::mix(_e263.xyz * 0.8, _e269.xyz * (1.0 + (0.5 * glow_1)), _e276), metal::min(_e278, 0.95)), metal::length(p_20 - _e284.xyz)};
    return flake_vOutput { _tmp_30.at, _tmp_30.q, _tmp_30.colour, _tmp_30.far };
}


struct flake_fInput {
    metal::float2 q_2 [[user(loc0), center_perspective]];
    metal::float4 colour_2 [[user(loc1), center_perspective]];
    float far [[user(loc2), center_perspective]];
};
struct flake_fOutput {
    metal::float4 member_34 [[color(0)]];
};
fragment flake_fOutput flake_f(
  flake_fInput varyings_34 [[stage_in]]
, metal::float4 at_22 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::sampler held [[sampler(12)]]
) {
    const Flake v_19 = { at_22, varyings_34.q_2, {}, varyings_34.colour_2, varyings_34.far };
    metal::float4 _e7 = f.size;
    metal::float4 _e11 = nearT.sample(held, v_19.at.xy / _e7.xy, metal::level(0.0));
    float near_1 = _e11.x;
    float clear = metal::smoothstep(-0.02, 0.1, (1.0 / metal::max(near_1, 0.0001)) - v_19.far);
    return flake_fOutput { metal::float4(v_19.colour.xyz, (v_19.colour.w * clear) * metal::smoothstep(1.0, 0.35, metal::length(v_19.q))) };
}


struct card_vInput {
    metal::float4 a_12 [[attribute(0)]];
    metal::float4 colour_1 [[attribute(1)]];
    metal::float2 kind_1 [[attribute(2)]];
};
struct card_vOutput {
    metal::float4 at [[position]];
    metal::float2 uv [[user(loc0), center_perspective]];
    metal::float4 colour [[user(loc1), center_perspective]];
    metal::float2 kind [[user(loc2), center_perspective]];
};
vertex card_vOutput card_v(
  card_vInput varyings_35 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_12 = varyings_35.a_12;
    const auto colour_1 = varyings_35.colour_1;
    const auto kind_1 = varyings_35.kind_1;
    float _e7 = f.paint.w;
    metal::float4 _e11 = f.size;
    metal::float2 q_16 = (a_12.xy * _e7) / _e11.xy;
    const auto _tmp_31 = Card {metal::float4((q_16.x * 2.0) - 1.0, 1.0 - (q_16.y * 2.0), 0.0, 1.0), a_12.zw, {}, colour_1, kind_1};
    return card_vOutput { _tmp_31.at, _tmp_31.uv, _tmp_31.colour, _tmp_31.kind };
}


struct card_fInput {
    metal::float2 uv_4 [[user(loc0), center_perspective]];
    metal::float4 colour_2 [[user(loc1), center_perspective]];
    metal::float2 kind_2 [[user(loc2), center_perspective]];
};
struct card_fOutput {
    metal::float4 member_36 [[color(0)]];
};
fragment card_fOutput card_f(
  card_fInput varyings_36 [[stage_in]]
, metal::float4 at_23 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
) {
    const Card v_20 = { at_23, varyings_36.uv_4, {}, varyings_36.colour_2, varyings_36.kind_2 };
    float a_13 = 1.0;
    metal::float4 _e4 = wordsT.sample(held, v_20.uv);
    metal::float2 w_3 = _e4.xy;
    if (v_20.kind.x < 0.5) {
        a_13 = w_3.x;
    } else {
        if (v_20.kind.x < 1.5) {
            a_13 = w_3.y;
        } else {
            if (v_20.kind.x < 2.5) {
                a_13 = 1.0;
            } else {
                if (v_20.kind.x < 3.5) {
                    float _e36 = f.paint.w;
                    a_13 = metal::clamp(((v_20.uv.y - metal::abs(v_20.uv.x)) * _e36) + 0.5, 0.0, 1.0);
                } else {
                    float _e51 = f.paint.w;
                    a_13 = metal::clamp(((v_20.kind.y - metal::length(v_20.uv)) * _e51) + 0.5, 0.0, 1.0);
                }
            }
        }
    }
    float _e62 = a_13;
    return card_fOutput { metal::float4(v_20.colour.xyz, v_20.colour.w * _e62) };
}
