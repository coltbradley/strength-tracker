// Written by native/scripts/shaders.sh from native/shaders/scene.wgsl. Do not edit.
// source sha256 ec069cd17c8c876de25118e551588edeea5ddfe4ff816fd74cabc9411783d2a3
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
struct type_5 {
    metal::float4 inner[5];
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
    metal::float4 style;
    type_5 inks;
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
struct Kind {
    float wood;
    float rock;
    float snow;
    float water;
    float town;
    float lawn;
    float sand;
    float scrub;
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
struct type_17 {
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
struct type_18 {
    metal::float2 inner[4];
};
struct Side {
    metal::float4 at;
    metal::float3 p;
    metal::float3 n;
};
struct Mark {
    metal::float2 middle;
    metal::float2 way;
    float thin;
    char _pad3[12];
    metal::packed_float3 colour;
    float seed;
    float side;
    char _pad6[12];
};
struct Daub {
    metal::float4 at;
    metal::float2 xz;
    metal::float2 q;
    metal::packed_float3 c;
    float seed;
    float side;
    char _pad6[12];
};
struct Dab {
    metal::float4 at;
    metal::float3 p;
    metal::float2 q;
    char _pad3[8];
    metal::packed_float3 c;
    float seed;
    float side;
    char _pad6[12];
};
struct type_19 {
    float inner[8];
};
struct Pull {
    metal::float4 at;
    metal::float3 p;
    metal::float3 n;
    metal::packed_float3 colour;
    float along;
    float seen;
    float across;
    char _pad7[8];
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
    metal::float2 i_16 = metal::floor(p_4);
    u = metal::fract(p_4);
    metal::float2 _e4 = u;
    metal::float2 _e5 = u;
    metal::float2 _e7 = u;
    u = (_e4 * _e5) * (metal::float2(3.0) - (2.0 * _e7));
    float _e14 = hash(i_16);
    float _e19 = hash(i_16 + metal::float2(1.0, 0.0));
    float _e21 = u.x;
    float _e27 = hash(i_16 + metal::float2(0.0, 1.0));
    float _e32 = hash(i_16 + metal::float2(1.0, 1.0));
    float _e34 = u.x;
    float _e37 = u.y;
    return metal::mix(metal::mix(_e14, _e19, _e21), metal::mix(_e27, _e32, _e34), _e37);
}

float rough(
    metal::float2 q_1
) {
    metal::float2 p_5 = {};
    float a_20 = 0.5;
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
            float _e12 = a_20;
            metal::float2 _e13 = p_5;
            float _e14 = grain(_e13);
            s_3 = _e11 + (_e12 * _e14);
            metal::float2 _e17 = p_5;
            p_5 = (_e17 * 2.03) + metal::float2(17.0, 9.0);
            float _e24 = a_20;
            a_20 = _e24 * 0.5;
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
    metal::float2 n_10 = _e3.zw;
    metal::float4 _e7 = f.ground;
    return ((((xz / _e7.xy) * 0.5) + metal::float2(0.5)) * (metal::float2(1.0) - (metal::float2(1.0) / n_10))) + (metal::float2(0.5) / n_10);
}

float rim(
    metal::float2 xz_1,
    constant Frame& f
) {
    metal::float4 _e4 = f.ground;
    metal::float2 e = metal::pow(metal::abs(xz_1) / _e4.xy, metal::float2(6.0));
    return metal::pow(e.x + e.y, 0.16666667);
}

bool isStyled(
    constant Frame& f
) {
    float _e3 = f.style.x;
    return _e3 > 0.5;
}

bool ended(
    metal::float2 xz_2,
    constant Frame& f
) {
    metal::float4 _e4 = f.ground;
    metal::float2 e_1 = metal::abs(xz_2) / _e4.xy;
    float _e7 = rim(xz_2, f);
    bool _e15 = isStyled(f);
    return _e15 ? (metal::max(e_1.x, e_1.y) > 0.95) : (_e7 > 0.94);
}

float above(
    constant Frame& f
) {
    metal::float4 _e2 = f.eye;
    metal::float4 _e6 = f.look;
    return metal::smoothstep(0.5, 0.74, metal::dot(metal::normalize(_e2.xyz - _e6.xyz), metal::float3(0.0, 1.0, 0.0)));
}

metal::float4 shade(
    metal::float2 xz_3,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float2 _e3 = corner_1(xz_3, f);
    metal::float4 _e5 = shadeT.sample(held, _e3, metal::level(0.0));
    return _e5;
}

float depth(
    float open_1,
    float feet,
    metal::float3 own
) {
    float k_10 = open_1 / 0.75;
    float left = (metal::mix(0.5, 1.0, metal::min(k_10, 1.0)) + (0.5 * metal::max(k_10 - 1.0, 0.0))) * metal::mix(0.46, 1.0, feet);
    return metal::mix(left, 1.0 + (1.25 * left), metal::smoothstep(0.16, 0.03, metal::dot(own, metal::float3(0.21, 0.72, 0.07))));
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
    metal::float3 q_6 = p_8 + (_e3.xyz * (((_e8 + 0.3) - p_8.y) / metal::max(_e16, 0.15)));
    float _e26 = f.eye.w;
    float _e33 = f.clouds.x;
    float _e42 = f.eye.w;
    metal::float2 _e49 = noise(metal::float3(q_6.x + (_e26 * 0.1), (_e33 + 0.3) * 1.1, q_6.z + (_e42 * 0.045)) * 0.115, noiseT, tiled);
    float n_11 = _e49.x;
    float _e54 = f.clouds.y;
    float _e58 = f.style.y;
    return 1.0 - (0.62 * metal::smoothstep(-0.02, 0.16, (n_11 - (1.0 - (metal::max(_e54, _e58) * 0.8))) + 0.04));
}

metal::float3 around(
    float up_5,
    constant Frame& f
) {
    metal::float4 _e3 = f.bounce;
    metal::float4 _e9 = f.skyC;
    float _e15 = f.sunC.w;
    return metal::mix(_e3.xyz * 0.6, _e9.xyz, up_5) * _e15;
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
    metal::float3 c_39 = (x * 0.62) * _e6;
    return metal::clamp((c_39 * ((2.51 * c_39) + metal::float3(0.03))) / ((c_39 * ((2.43 * c_39) + metal::float3(0.59))) + metal::float3(0.14)), metal::float3(0.0), metal::float3(1.0));
}

metal::float3 painted(
    metal::float3 c_16,
    metal::float3 l,
    constant Frame& f
) {
    metal::float3 _e8 = tone(c_16 * metal::max(l, metal::float3(0.98, 0.89, 0.85)), f);
    return _e8;
}

Solid solid(
    metal::float3 c_17,
    float a_21,
    metal::float3 p_9,
    constant Frame& f
) {
    metal::float4 _e6 = f.eye;
    return Solid {metal::float4(c_17, a_21), metal::float4(1.0 / metal::distance(p_9, _e6.xyz), 0.0, 0.0, a_21)};
}

Solid crisp(
    metal::float3 c_18,
    float a_22,
    metal::float3 p_10,
    constant Frame& f
) {
    metal::float4 _e6 = f.eye;
    return Solid {metal::float4(c_18, a_22), metal::float4(1.0 / metal::distance(p_10, _e6.xyz), 1.0, 0.0, a_22)};
}

bool isInk(
    constant Frame& f
) {
    bool local_24 = {};
    bool _e0 = isStyled(f);
    if (_e0) {
        float _e6 = f.style.x;
        local_24 = _e6 < 1.5;
    } else {
        local_24 = false;
    }
    bool _e10 = local_24;
    return _e10;
}

metal::float4 closer(
    metal::float3 p_11,
    float by,
    constant Frame& f
) {
    metal::float4 c_19 = {};
    metal::float4x4 _e4 = f.clip;
    c_19 = _e4 * metal::float4(p_11, 1.0);
    metal::float4 _e11 = f.eye;
    metal::float3 to = _e11.xyz - p_11;
    metal::float4x4 _e16 = f.clip;
    metal::float4 q_7 = _e16 * metal::float4(p_11 + (to * metal::min(0.5, by / metal::length(to))), 1.0);
    float _e31 = c_19.w;
    c_19.z = (q_7.z / q_7.w) * _e31;
    metal::float4 _e33 = c_19;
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
    metal::float4 t_2 = tintT.sample(held, uv_1, metal::level(0.0));
    metal::float3 c_40 = metal::pow(t_2.xyz / metal::float3(metal::max(t_2.w, 0.01)), metal::float3(2.2));
    float most_1 = metal::max(metal::max(c_40.x, c_40.y), metal::max(c_40.z, 0.001));
    return metal::float4(metal::pow(c_40 / metal::float3(most_1), metal::float3(1.8)) * metal::min(most_1 * 2.0, 0.86), metal::smoothstep(0.05, 0.6, t_2.w));
}

float strokes(
    metal::float2 xz_4,
    float k_3,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    float s_4 = 0.0;
    int side_6 = 0;
    metal::float2 p_12 = {};
    int i_11 = {};
    bool loop_init_1 = true;
    while(true) {
        if (!loop_init_1) {
            int _e53 = side_6;
            side_6 = as_type<int>(as_type<uint>(_e53) + as_type<uint>(1));
        }
        loop_init_1 = false;
        int _e6 = side_6;
        if (_e6 < 2) {
        } else {
            break;
        }
        {
            p_12 = xz_4;
            i_11 = 0;
            bool loop_init_2 = true;
            while(true) {
                if (!loop_init_2) {
                    int _e50 = i_11;
                    i_11 = as_type<int>(as_type<uint>(_e50) + as_type<uint>(1));
                }
                loop_init_2 = false;
                int _e12 = i_11;
                if (_e12 < 9) {
                } else {
                    break;
                }
                {
                    metal::float2 _e15 = p_12;
                    metal::float4 _e16 = shade(_e15, f, shadeT, held);
                    metal::float2 g = _e16.zw;
                    float long_1 = metal::length(g);
                    metal::float2 _e19 = p_12;
                    int _e30 = side_6;
                    p_12 = _e19 + (((((long_1 > 0.02) ? (g / metal::float2(metal::max(long_1, 0.0001))) : metal::float2(0.7, 0.7)) * ((static_cast<float>(_e30) * 2.0) - 1.0)) * 0.016) / metal::float2(k_3));
                    float _e42 = s_4;
                    metal::float2 _e43 = p_12;
                    float _e47 = grain((_e43 * 46.0) * k_3);
                    s_4 = _e42 + _e47;
                }
            }
        }
    }
    float _e55 = s_4;
    return metal::clamp((((_e55 / 18.0) - 0.5) * 2.6) + 0.5, 0.0, 1.0);
}

bool isPaper(
    constant Frame& f
) {
    float _e3 = f.style.x;
    return _e3 > 3.5;
}

float high(
    metal::float2 xz_5,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float4 _e3 = f.steps;
    metal::float2 n_12 = _e3.zw;
    metal::float4 _e7 = f.ground;
    metal::float2 p_25 = metal::clamp((((xz_5 / _e7.xy) * 0.5) + metal::float2(0.5)) * (n_12 - metal::float2(1.0)), metal::float2(1.0), n_12 - metal::float2(2.0));
    metal::float2 i_17 = metal::floor(p_25);
    metal::float2 t_3 = p_25 - i_17;
    metal::float2 w0_ = (((metal::float2(1.0) - t_3) * (metal::float2(1.0) - t_3)) * (metal::float2(1.0) - t_3)) / metal::float2(6.0);
    metal::float2 w1_ = ((metal::float2(4.0) - ((6.0 * t_3) * t_3)) + (((3.0 * t_3) * t_3) * t_3)) / metal::float2(6.0);
    metal::float2 w3_ = ((t_3 * t_3) * t_3) / metal::float2(6.0);
    metal::float2 g0_ = w0_ + w1_;
    metal::float2 g1_ = metal::float2(1.0) - g0_;
    metal::float2 a_25 = ((i_17 - metal::float2(0.5)) + (w1_ / g0_)) / n_12;
    metal::float2 b_7 = ((i_17 + metal::float2(1.5)) + (w3_ / g1_)) / n_12;
    metal::float4 _e82 = shadeT.sample(held, metal::float2(b_7.x, b_7.y), metal::level(0.0));
    metal::float4 _e90 = shadeT.sample(held, metal::float2(a_25.x, b_7.y), metal::level(0.0));
    metal::float4 _e100 = shadeT.sample(held, metal::float2(b_7.x, a_25.y), metal::level(0.0));
    metal::float4 _e105 = shadeT.sample(held, a_25, metal::level(0.0));
    return metal::mix(metal::mix(_e82.y, _e90.y, g0_.x), metal::mix(_e100.y, _e105.y, g0_.x), g0_.y);
}

float deepest(
    constant Frame& f
) {
    float _e3 = f.ground.z;
    return (_e3 * 1.05) + 0.4;
}

bool isPaint(
    constant Frame& f
) {
    bool local_25 = {};
    float _e3 = f.style.x;
    if (_e3 > 2.5) {
        float _e11 = f.style.x;
        local_25 = _e11 < 3.5;
    } else {
        local_25 = false;
    }
    bool _e15 = local_25;
    return _e15;
}

metal::float4 die(
    metal::int2 c_20,
    int k_4
) {
    metal::uint4 v_32 = {};
    v_32 = (metal::uint4(as_type<uint>(c_20.x), as_type<uint>(c_20.y), as_type<uint>(k_4), 77u) * 1664525u) + metal::uint4(1013904223u);
    uint _e16 = v_32.x;
    uint _e18 = v_32.y;
    uint _e20 = v_32.w;
    v_32.x = _e16 + (_e18 * _e20);
    uint _e24 = v_32.y;
    uint _e26 = v_32.z;
    uint _e28 = v_32.x;
    v_32.y = _e24 + (_e26 * _e28);
    uint _e32 = v_32.z;
    uint _e34 = v_32.x;
    uint _e36 = v_32.y;
    v_32.z = _e32 + (_e34 * _e36);
    uint _e40 = v_32.w;
    uint _e42 = v_32.y;
    uint _e44 = v_32.z;
    v_32.w = _e40 + (_e42 * _e44);
    metal::uint4 _e47 = v_32;
    metal::uint4 _e48 = v_32;
    v_32 = _e47 ^ (_e48 >> metal::uint4(16u));
    uint _e54 = v_32.x;
    uint _e56 = v_32.y;
    uint _e58 = v_32.w;
    v_32.x = _e54 + (_e56 * _e58);
    uint _e62 = v_32.y;
    uint _e64 = v_32.z;
    uint _e66 = v_32.x;
    v_32.y = _e62 + (_e64 * _e66);
    uint _e70 = v_32.z;
    uint _e72 = v_32.x;
    uint _e74 = v_32.y;
    v_32.z = _e70 + (_e72 * _e74);
    uint _e78 = v_32.w;
    uint _e80 = v_32.y;
    uint _e82 = v_32.z;
    v_32.w = _e78 + (_e80 * _e82);
    metal::uint4 _e85 = v_32;
    return static_cast<metal::float4>(_e85 >> metal::uint4(8u)) / metal::float4(16777216.0);
}

metal::float2 brush(
    metal::float2 q_2,
    float seed
) {
    float _e13 = grain(metal::float2((q_2.y * 4.5) + seed, (q_2.x * 0.9) + (seed * 1.7)));
    float _e21 = grain(metal::float2((q_2.x * 1.8) + seed, seed));
    float rim_1 = metal::abs(q_2.y) + (0.3 * (_e21 - 0.4));
    float end = metal::abs(q_2.x) + ((_e13 - 0.42) * ((q_2.x > 0.0) ? 0.95 : 0.3));
    return metal::float2((1.0 - metal::smoothstep(0.8, 0.98, rim_1)) * (1.0 - metal::smoothstep(0.78, 0.98, end)), _e13);
}

metal::int2 naga_f2i32(metal::float2 value) {
    return static_cast<metal::int2>(metal::clamp(value, -2147483600.0, 2147483500.0));
}

int naga_mod(int lhs, int rhs) {
    int divisor = metal::select(rhs, 1, (lhs == (-2147483647 - 1) & rhs == -1) | (rhs == 0));
    return lhs - (lhs / divisor) * divisor;
}

metal::float3 strewn(
    metal::float2 q_3,
    int round
) {
    metal::float3 best = metal::float3(0.5);
    float top = -1.0;
    int y_1 = -1;
    int x_1 = {};
    bool local_26 = {};
    metal::int2 i_18 = naga_f2i32(metal::floor(q_3));
    bool loop_init_3 = true;
    while(true) {
        if (!loop_init_3) {
            int _e96 = y_1;
            y_1 = as_type<int>(as_type<uint>(_e96) + as_type<uint>(1));
        }
        loop_init_3 = false;
        int _e11 = y_1;
        if (_e11 <= 1) {
        } else {
            break;
        }
        {
            x_1 = -1;
            bool loop_init_4 = true;
            while(true) {
                if (!loop_init_4) {
                    int _e93 = x_1;
                    x_1 = as_type<int>(as_type<uint>(_e93) + as_type<uint>(1));
                }
                loop_init_4 = false;
                int _e16 = x_1;
                if (_e16 <= 1) {
                } else {
                    break;
                }
                {
                    int _e19 = x_1;
                    int _e20 = y_1;
                    metal::int2 at_2 = as_type<metal::int2>(as_type<metal::uint2>(i_18) + as_type<metal::uint2>(metal::int2(_e19, _e20)));
                    metal::int2 id_1 = metal::int2(naga_mod(as_type<int>(as_type<uint>(naga_mod(at_2.x, round)) + as_type<uint>(round)), round), at_2.y);
                    metal::float4 _e30 = die(id_1, 11);
                    metal::float2 o_1 = (q_3 - static_cast<metal::float2>(at_2)) - _e30.xy;
                    float turn = (_e30.z - 0.5) * 0.9;
                    metal::float2 u_1 = metal::float2((o_1.x * metal::cos(turn)) + (o_1.y * metal::sin(turn)), ((o_1.y * metal::cos(turn)) - (o_1.x * metal::sin(turn))) * 2.6) / metal::float2(0.95);
                    float _e61 = top;
                    if (_e30.w > _e61) {
                        local_26 = metal::max(metal::abs(u_1.x), metal::abs(u_1.y)) < 1.1;
                    } else {
                        local_26 = false;
                    }
                    bool _e73 = local_26;
                    if (_e73) {
                        metal::float2 _e77 = brush(u_1, _e30.z * 47.0);
                        if (_e77.x > 0.5) {
                            top = _e30.w;
                            metal::float4 _e83 = die(id_1, 12);
                            best = (_e83.xyz * 0.8) + metal::float3(0.2 * _e77.y);
                        }
                    }
                }
            }
        }
    }
    metal::float3 _e98 = best;
    return _e98;
}

metal::float3 varied(
    metal::float3 c_21,
    metal::float3 d,
    float much,
    constant Frame& f
) {
    metal::float3 o = {};
    float warm = (d.y - 0.5) * much;
    o = (c_21 * (1.0 + (((d.x - 0.5) * 0.75) * much))) * metal::float3(1.0 + (0.34 * warm), 1.0 + (0.06 * warm), 1.0 - (0.46 * warm));
    metal::float3 _e31 = o;
    metal::float4 _e35 = f.inks.inner[3];
    metal::float4 _e40 = f.inks.inner[0];
    o = metal::mix(_e31, metal::mix(_e35.xyz, _e40.xyz, metal::step(0.5, d.x)), (0.34 * much) * metal::smoothstep(0.9, 0.94, d.z));
    metal::float3 _e54 = o;
    return metal::min(_e54, metal::float3(1.0));
}

metal::float3 heaven(
    metal::float3 d_1,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    metal::float3 c_22 = {};
    float round_3 = metal::atan2(d_1.x, d_1.z);
    metal::float4 _e6 = f.look;
    metal::float4 _e10 = f.eye;
    metal::float3 to_1 = metal::normalize(_e6.xyz - _e10.xyz);
    metal::float3 _e23 = strewn(metal::float2((round_3 * 26.0) / 6.2831855, d_1.y * 9.0), 26);
    metal::float3 _e35 = strewn(metal::float2((round_3 * 57.0) / 6.2831855, (d_1.y * 19.0) + 40.0), 57);
    float up_11 = ((d_1.y - to_1.y) + ((_e23.x - 0.5) * 0.1)) + ((_e35.x - 0.5) * 0.05);
    metal::float2 level = metal::normalize(d_1.xz);
    float aside = (((level.x * to_1.z) - (level.y * to_1.x)) / metal::length(to_1.xz)) + ((_e23.y - 0.5) * 0.1);
    metal::float4 _e72 = f.inks.inner[0];
    metal::float4 _e77 = f.inks.inner[1];
    metal::float4 _e85 = f.bounce;
    c_22 = metal::mix(metal::mix(_e72.xyz, _e77.xyz, 0.45) * 0.9, _e85.xyz, 0.25);
    metal::float3 _e90 = c_22;
    metal::float4 _e94 = f.inks.inner[1];
    metal::float4 _e99 = f.inks.inner[2];
    c_22 = metal::mix(_e90, metal::mix(_e94.xyz, _e99.xyz, 0.55), metal::smoothstep(-0.34, -0.06, up_11));
    metal::float3 _e107 = c_22;
    metal::float4 _e111 = f.inks.inner[1];
    metal::float4 _e116 = f.inks.inner[2];
    c_22 = metal::mix(_e107, metal::mix(_e111.xyz, _e116.xyz, 0.3), metal::smoothstep(0.08, 0.22, up_11));
    metal::float3 _e124 = c_22;
    metal::float4 _e128 = f.inks.inner[1];
    c_22 = metal::mix(_e124, _e128.xyz * 0.85, metal::smoothstep(0.2, 0.46, up_11));
    metal::float3 _e136 = c_22;
    metal::float4 _e140 = f.inks.inner[0];
    metal::float4 _e145 = f.inks.inner[1];
    c_22 = metal::mix(_e136, metal::mix(_e140.xyz, _e145.xyz, 0.6), metal::smoothstep(0.14, 0.5, metal::abs(aside)) * 0.6);
    float glow = metal::exp(-((((aside * aside) * 9.0) + (((up_11 - 0.08) * (up_11 - 0.08)) * 30.0))));
    metal::float3 _e169 = c_22;
    metal::float4 _e173 = f.inks.inner[2];
    metal::float4 _e182 = f.inks.inner[3];
    c_22 = metal::mix(metal::mix(_e169, _e173.xyz, metal::smoothstep(0.05, 0.5, glow)), _e182.xyz, metal::smoothstep(0.35, 0.95, glow));
    metal::float2 _e200 = noise(metal::float3(level.x * 0.8, (d_1.y * 2.4) + 0.3, level.y * 0.8), noiseT, tiled);
    float cloud_1 = metal::smoothstep(0.54, 0.6, _e200.x + ((_e23.z - 0.5) * 0.1)) * metal::smoothstep(0.02, 0.1, up_11);
    metal::float3 _e215 = c_22;
    metal::float4 _e219 = f.inks.inner[3];
    c_22 = metal::mix(_e215, _e219.xyz, cloud_1 * 0.35);
    metal::float3 _e224 = c_22;
    float _e228 = f.style.z;
    metal::float3 _e231 = varied(_e224, _e35, _e228 * 0.45, f);
    return _e231 * (0.94 + (0.12 * _e35.y));
}

metal::float3 backdrop(
    metal::float3 d_2,
    metal::float2 uv_2,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    metal::float3 c_23 = {};
    bool _e2 = isPaint(f);
    if (_e2) {
        metal::float3 _e3 = heaven(d_2, f, noiseT, tiled);
        return _e3;
    }
    bool _e4 = isInk(f);
    if (_e4) {
        float up_12 = 1.0 - (uv_2.y / 0.46);
        metal::float2 _e18 = noise(metal::float3(uv_2.x * 1.1, 0.3, uv_2.y * 0.7), noiseT, tiled);
        metal::float2 _e32 = noise(metal::float3(uv_2.x * 6.0, 0.8, uv_2.y * 3.0), noiseT, tiled);
        float wobble = ((_e18.x - 0.5) * 0.07) + ((_e32.y - 0.5) * 0.03);
        metal::float4 _e42 = f.inks.inner[0];
        metal::float4 _e49 = f.inks.inner[4];
        metal::float2 _e63 = noise(metal::float3(uv_2 * 2.0, 0.2), noiseT, tiled);
        return _e42.xyz * metal::mix(metal::float3(1.0), _e49.xyz, (0.75 * metal::smoothstep(0.25, 0.8, up_12 + (wobble * 1.6))) * (0.5 + (0.5 * _e63.x)));
    }
    metal::float4 _e75 = f.inks.inner[0];
    metal::float4 _e80 = f.inks.inner[1];
    c_23 = metal::mix(_e75.xyz, _e80.xyz, metal::smoothstep(-0.75, 0.25, d_2.y));
    if (d_2.y < -0.02) {
        metal::float4 _e93 = f.eye;
        float _e98 = f.eye.y;
        metal::float3 q_8 = _e93.xyz + (d_2 * ((-0.42 - _e98) / d_2.y));
        metal::float4 _e108 = f.sun;
        metal::float4 _e117 = f.ground;
        metal::float2 away = metal::max(metal::abs(q_8.xz + (metal::normalize(_e108.xz) * 0.35)) - (_e117.xy * 0.95), metal::float2(0.0));
        metal::float3 _e125 = c_23;
        c_23 = _e125 * (1.0 - (0.45 * metal::exp(-(metal::length(away)) * 1.9)));
    }
    metal::float3 _e136 = c_23;
    return _e136;
}

metal::float3 lake(
    metal::float3 p_13,
    metal::float2 uv_3,
    float sun,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::texture2d<float, metal::access::sample> coverT,
    metal::sampler held,
    metal::sampler tiled
) {
    float deep = 0.0;
    int k_5 = 0;
    metal::float3 c_24 = {};
    metal::float4 _e5 = f.eye;
    metal::float3 d_4 = metal::normalize(p_13 - _e5.xyz);
    bool loop_init_5 = true;
    while(true) {
        if (!loop_init_5) {
            int _e48 = k_5;
            k_5 = as_type<int>(as_type<uint>(_e48) + as_type<uint>(1));
        }
        loop_init_5 = false;
        int _e13 = k_5;
        if (_e13 < 8) {
        } else {
            break;
        }
        {
            int _e16 = k_5;
            float t_4 = (static_cast<float>(_e16) * 0.7853982) + 0.3;
            int _e22 = k_5;
            float far_1 = 0.035 + (0.045 * static_cast<float>(_e22 & 1));
            float _e30 = deep;
            metal::float4 _e39 = f.ground;
            metal::float4 _e44 = coverT.sample(held, uv_3 + ((metal::float2(metal::cos(t_4), metal::sin(t_4)) * far_1) / _e39.xy), metal::level(0.0));
            deep = _e30 + _e44.z;
        }
    }
    float _e50 = deep;
    deep = metal::smoothstep(0.55, 1.0, _e50 / 8.0);
    float _e59 = f.eye.w;
    float t_5 = _e59 * 0.03;
    metal::float2 _e71 = noise(metal::float3((p_13.x * 1.9) + t_5, 0.31, p_13.z * 1.9), noiseT, tiled);
    metal::float2 a_26 = _e71.xy;
    metal::float2 _e85 = noise(metal::float3((p_13.x * 7.0) - (t_5 * 2.0), 0.77, (p_13.z * 7.0) + t_5), noiseT, tiled);
    metal::float2 b_8 = _e85.xy;
    metal::float3 n_13 = metal::normalize(metal::float3(((a_26.x - 0.5) * 0.1) + ((b_8.x - 0.5) * 0.16), 1.0, ((a_26.y - 0.5) * 0.1) + ((b_8.y - 0.5) * 0.16)));
    metal::float3 back = metal::reflect(d_4, n_13);
    metal::float4 _e115 = f.back4_;
    metal::float4 _e119 = f.back6_;
    metal::float3 sky = metal::mix(_e115.xyz, _e119.xyz, metal::smoothstep(0.0, 0.65, back.y));
    float see = 0.2 + (0.7 * metal::pow(1.0 - metal::max(0.0, -(metal::dot(d_4, n_13))), 3.0));
    metal::float4 _e140 = f.water;
    metal::float4 _e154 = f.water;
    float _e161 = deep;
    metal::float3 bed = metal::mix((_e140.xyz * metal::float3(0.8, 0.78, 0.6)) + metal::float3(0.035, 0.045, 0.03), _e154.xyz * metal::float3(0.3, 0.4, 0.52), _e161);
    metal::float4 _e165 = f.sunC;
    float _e170 = f.sun.w;
    metal::float3 _e176 = around(1.0, f);
    metal::float3 _e179 = tone(bed * ((((_e165.xyz * _e170) * sun) * 0.55) + _e176), f);
    c_24 = _e179;
    metal::float3 _e181 = c_24;
    c_24 = metal::mix(_e181, sky, see);
    metal::float4 _e191 = f.disc;
    float hit = metal::max(0.0, metal::dot(metal::normalize(back + metal::float3(0.0, 0.1, 0.0)), metal::normalize(_e191.xyz + metal::float3(0.0, 0.22, 0.0))));
    float fleck = metal::smoothstep(0.55, 0.62, ((b_8.y * 0.65) + (a_26.y * 0.35)) + (0.16 * metal::pow(hit, 10.0)));
    metal::float3 _e217 = c_24;
    metal::float4 _e220 = f.sunC;
    c_24 = _e217 + (((_e220.xyz * fleck) * (0.06 + (0.75 * metal::pow(hit, 10.0)))) * metal::mix(0.25, 1.0, sun));
    metal::float3 _e235 = c_24;
    float _e236 = deep;
    return _e235 * metal::mix(1.1, 1.0, _e236);
}

metal::float3 footed(
    metal::float2 uv_4,
    metal::texture2d<float, metal::access::sample> feetT,
    metal::sampler held
) {
    metal::float4 _e4 = feetT.sample(held, uv_4, metal::level(0.0));
    return metal::pow(metal::float3(metal::mix(0.42, 1.0, _e4.x)), metal::float3(1.1, 1.0, 0.75));
}

metal::float3 airy(
    metal::float3 c_25,
    metal::float3 p_14,
    constant Frame& f
) {
    metal::float4 _e4 = f.eye;
    float _e10 = f.look.w;
    float by_2 = metal::distance(p_14, _e4.xyz) - _e10;
    float _e16 = f.ground.z;
    float low_1 = 1.0 - metal::clamp(p_14.y / metal::max(_e16, 0.3), 0.0, 1.0);
    float a_27 = 0.62 * metal::smoothstep(-0.5, 9.0, by_2 + (1.6 * low_1));
    metal::float4 _e36 = f.eye;
    metal::float4 _e42 = f.look;
    metal::float4 _e46 = f.eye;
    float side_10 = metal::dot(metal::normalize(p_14.xz - _e36.xz), metal::normalize(_e42.xz - _e46.xz));
    metal::float4 _e65 = f.inks.inner[1];
    metal::float4 _e72 = f.inks.inner[2];
    return metal::mix(c_25 * metal::mix(metal::float3(0.72, 0.78, 0.92), metal::float3(1.0), metal::smoothstep(-5.0, -0.6, by_2)), metal::mix(_e65.xyz * 1.1, _e72.xyz, metal::smoothstep(0.9, 0.995, side_10)), a_27);
}

float thick_1(
    constant Frame& f
) {
    float _e3 = f.ground.z;
    float _e7 = f.style.z;
    return _e3 / _e7;
}

metal::float2 plies(
    float distance,
    constant Frame& f
) {
    float _e6 = f.size.w;
    float _e8 = thick_1(f);
    float o_2 = metal::log2(metal::max(1.0, ((2.4 * distance) * _e6) / _e8));
    float _e13 = thick_1(f);
    return metal::float2(_e13 * metal::exp2(metal::floor(o_2)), metal::smoothstep(0.0, 1.0, metal::fract(o_2)));
}

float sheet(
    metal::float2 xz_6,
    metal::float2 ply,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> lightT,
    metal::sampler held
) {
    metal::float4 _e6 = f.ground;
    metal::float4 _e15 = lightT.sample(held, ((xz_6 / _e6.xy) * 0.5) + metal::float2(0.5), metal::level(0.0));
    metal::float2 b_9 = _e15.xy;
    float _e18 = deepest(f);
    float _e25 = f.ground.w;
    float h = ((b_9.x * _e18) - 0.2) + (2.0 * _e25);
    float i_19 = metal::floor(h / ply.x);
    float cut = (i_19 - (ply.y * metal::abs(metal::fmod(i_19, 2.0)))) * ply.x;
    float _e47 = f.clouds.w;
    return metal::mix(cut, h - (0.5 * ply.x), _e47 * metal::smoothstep(0.56, 0.44, b_9.y));
}

Kind kind_4(
    metal::float2 xz_7,
    float up_6,
    float rag,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::texture2d<float, metal::access::sample> coverT,
    metal::texture2d<float, metal::access::sample> moreT,
    metal::sampler held,
    metal::sampler tiled
) {
    metal::float2 _e7 = noise(metal::float3(xz_7 * 1.3, 0.37), noiseT, tiled);
    metal::float2 _e16 = noise(metal::float3(xz_7 * 5.1, 0.11), noiseT, tiled);
    metal::float2 j_1 = (_e7.xy - metal::float2(0.5)) + ((_e16.yx - metal::float2(0.5)) * 0.5);
    metal::float4 _e26 = f.ground;
    metal::float2 uv_9 = (((xz_7 / _e26.xy) * 0.5) + metal::float2(0.5)) + ((j_1 * rag) * 0.02);
    metal::float4 m_1 = coverT.sample(held, uv_9, metal::level(0.0));
    metal::float4 more_1 = moreT.sample(held, uv_9, metal::level(0.0));
    float dry = 1.0 - metal::smoothstep(0.42, 0.58, m_1.z);
    float town = metal::smoothstep(0.25, 0.5, more_1.z) * dry;
    float wood_1 = metal::smoothstep(0.42, 0.55, m_1.x) * dry;
    float rock_1 = ((metal::max(metal::smoothstep(0.7, 0.58, up_6 + ((j_1.x * rag) * 0.25)), metal::smoothstep(0.4, 0.55, m_1.y)) * (1.0 - town)) * dry) * (1.0 - (wood_1 * 0.6));
    float _e87 = f.clouds.w;
    float snow_1 = ((metal::max(_e87, metal::smoothstep(0.4, 0.6, m_1.w)) * metal::smoothstep(0.36, 0.48, up_6 + ((j_1.x * rag) * 0.2))) * dry) * (1.0 - (wood_1 * 0.92));
    return Kind {wood_1, rock_1, snow_1, 1.0 - dry, town, metal::smoothstep(0.4, 0.55, more_1.w) * dry, metal::smoothstep(0.4, 0.55, more_1.x) * dry, metal::smoothstep(0.4, 0.55, more_1.y) * dry};
}

float sloped(
    metal::float3 n_6,
    constant Frame& f
) {
    float _e1 = facing(n_6, f);
    float _e5 = f.paint.y;
    return metal::mix(0.7, _e1, _e5);
}

Solid paper(
    metal::float3 p_15,
    metal::float2 ply_1,
    float blur,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::texture2d<float, metal::access::sample> coverT,
    metal::texture2d<float, metal::access::sample> lightT,
    metal::texture2d<float, metal::access::sample> moreT,
    metal::sampler held,
    metal::sampler tiled
) {
    float near = 0.0;
    float far = 0.0;
    int k_6 = 1;
    int k_7 = 0;
    metal::float3 c_26 = {};
    float dark = 0.3;
    float close = 1.5;
    bool local_27 = {};
    float most = 0.0;
    float round_1 = 0.0;
    int i_12 = 0;
    float l_1 = {};
    float step = ply_1.x;
    metal::float4 _e6 = f.eye;
    metal::float3 d_5 = metal::normalize(p_15 - _e6.xyz);
    float most_2 = (step * (2.4 + (1.2 * ply_1.y))) / metal::max(-(d_5.y), 0.22);
    if (blur < 1.0) {
        bool loop_init_6 = true;
        while(true) {
            if (!loop_init_6) {
                int _e48 = k_6;
                k_6 = as_type<int>(as_type<uint>(_e48) + as_type<uint>(1));
            }
            loop_init_6 = false;
            int _e29 = k_6;
            if (_e29 <= 12) {
            } else {
                break;
            }
            {
                int _e32 = k_6;
                float t_6 = (most_2 * static_cast<float>(_e32)) / 12.0;
                float _e45 = sheet(p_15.xz + (d_5.xz * t_6), ply_1, f, lightT, held);
                if ((p_15.y + (d_5.y * t_6)) < _e45) {
                    far = t_6;
                    break;
                }
                near = t_6;
            }
        }
        float _e50 = near;
        float _e51 = far;
        near = metal::min(_e50, _e51);
        bool loop_init_7 = true;
        while(true) {
            if (!loop_init_7) {
                int _e74 = k_7;
                k_7 = as_type<int>(as_type<uint>(_e74) + as_type<uint>(1));
            }
            loop_init_7 = false;
            int _e55 = k_7;
            if (_e55 < 5) {
            } else {
                break;
            }
            {
                float _e58 = near;
                float _e59 = far;
                float t_7 = (_e58 + _e59) * 0.5;
                float _e71 = sheet(p_15.xz + (d_5.xz * t_7), ply_1, f, lightT, held);
                if ((p_15.y + (d_5.y * t_7)) < _e71) {
                    far = t_7;
                } else {
                    near = t_7;
                }
            }
        }
    }
    float _e76 = far;
    metal::float3 q_9 = p_15 + (d_5 * _e76);
    metal::float4 _e82 = f.ground;
    metal::float2 uv_10 = ((q_9.xz / _e82.xy) * 0.5) + metal::float2(0.5);
    float _e91 = sheet(q_9.xz, ply_1, f, lightT, held);
    metal::float4 _e93 = shade(q_9.xz, f, shadeT, held);
    Kind _e97 = kind_4(q_9.xz, 1.0, 0.0, f, noiseT, coverT, moreT, held, tiled);
    float dry_1 = 1.0 - _e97.water;
    float _e109 = far;
    metal::float4 _e117 = coverT.sample(held, uv_10, metal::level(0.0));
    float cut_1 = metal::mix(metal::smoothstep(0.05, 0.12, (_e91 - q_9.y) / step) * metal::step(most_2 / 200.0, _e109), 0.35, blur) * (1.0 - _e117.z);
    float _e125 = f.ground.z;
    float share = metal::clamp(_e91 / metal::max(_e125, 0.01), 0.0, 1.0) * 3.0;
    metal::float4 _e136 = f.grassA;
    metal::float4 _e140 = f.scrubA;
    metal::float4 _e148 = f.rockA;
    metal::float4 _e158 = f.sandA;
    c_26 = metal::mix(metal::mix(metal::mix(_e136.xyz, _e140.xyz, metal::clamp(share, 0.0, 1.0)), _e148.xyz, metal::clamp(share - 1.0, 0.0, 1.0)), _e158.xyz, metal::clamp(share - 2.0, 0.0, 1.0));
    metal::float3 _e167 = c_26;
    metal::float4 _e170 = f.paving;
    c_26 = metal::mix(_e167, _e170.xyz, _e97.town * (1.0 - _e97.snow));
    metal::float3 _e178 = c_26;
    metal::float4 _e181 = f.lawn;
    c_26 = metal::mix(_e178, _e181.xyz, _e97.lawn);
    metal::float3 _e185 = c_26;
    metal::float4 _e188 = f.forestA;
    c_26 = metal::mix(_e185, _e188.xyz, _e97.wood * 0.86);
    metal::float3 _e194 = c_26;
    metal::float4 _e197 = f.water;
    c_26 = metal::mix(_e194, _e197.xyz, _e97.water);
    metal::float3 _e201 = c_26;
    float _e219 = thick_1(f);
    c_26 = _e201 * (1.0 + (((((0.06 * (metal::step(0.5, metal::fract(((_e91 / step) * 0.5) + 0.1)) - 0.5)) * dry_1) * (1.0 - ply_1.y)) * metal::step(step, _e219 * 1.01)) * (1.0 - blur)));
    metal::float4 _e232 = f.sun;
    metal::float2 sun_1 = metal::normalize(_e232.xz);
    if (blur < 1.0) {
        local_27 = dry_1 > 0.0;
    } else {
        local_27 = false;
    }
    bool _e246 = local_27;
    if (_e246) {
        bool loop_init_8 = true;
        while(true) {
            if (!loop_init_8) {
                int _e308 = i_12;
                i_12 = as_type<int>(as_type<uint>(_e308) + as_type<uint>(1));
            }
            loop_init_8 = false;
            int _e253 = i_12;
            if (_e253 < 6) {
            } else {
                break;
            }
            {
                int _e256 = i_12;
                float t_8 = step * (0.2 + (0.42 * static_cast<float>(_e256)));
                float _e266 = sheet(q_9.xz + (sun_1 * t_8), ply_1, f, lightT, held);
                float rise = _e266 - _e91;
                float _e268 = most;
                int _e277 = i_12;
                most = metal::max(_e268, metal::smoothstep(0.0, 0.5, (rise / step) - ((t_8 / step) * 0.42)) * (1.0 - (static_cast<float>(_e277) / 7.5)));
                int _e285 = i_12;
                float a_28 = (static_cast<float>(_e285) * 1.0472) + 0.4;
                float _e291 = round_1;
                float _e300 = sheet(q_9.xz + ((metal::float2(metal::cos(a_28), metal::sin(a_28)) * step) * 0.55), ply_1, f, lightT, held);
                round_1 = _e291 + metal::clamp((_e300 - _e91) / step, 0.0, 1.0);
            }
        }
        float _e310 = most;
        float _e311 = dark;
        dark = metal::mix(_e310, _e311, blur);
        float _e313 = round_1;
        float _e314 = close;
        close = metal::mix(_e313, _e314, blur);
    }
    float _e322 = lit(metal::float3(q_9.x, q_9.y + 0.02, q_9.z), f, shadeT, held);
    float _e323 = under(q_9, f, noiseT, tiled);
    float reach_2 = _e322 * _e323;
    float _e325 = dark;
    float _e331 = close;
    float _e346 = f.paint.y;
    l_1 = ((1.0 - ((0.48 * _e325) * dry_1)) * (1.0 - (((0.3 * _e331) / 6.0) * dry_1))) * metal::mix(1.0, metal::mix(0.66, 1.0, reach_2), _e346);
    float _e351 = l_1;
    float _e367 = sloped(metal::float3(_e93.z, metal::sqrt(metal::max(0.0, (1.0 - (_e93.z * _e93.z)) - (_e93.w * _e93.w))), _e93.w), f);
    l_1 = _e351 * metal::mix(1.0, 0.62 + (0.75 * _e367), 0.55);
    float _e376 = l_1;
    float _e377 = l_1;
    float _e378 = l_1;
    l_1 = metal::mix(_e376, metal::max(_e377, 0.55 + (0.45 * _e378)), _e97.snow * (1.0 - _e97.wood));
    metal::float4 _e393 = f.inks.inner[3];
    float _e397 = l_1;
    metal::float3 shaded = metal::mix(_e393.xyz, metal::float3(1.0), metal::clamp(_e397, 0.0, 1.0));
    metal::float2 _e407 = noise(metal::float3(q_9.xz * 5.1, 0.4), noiseT, tiled);
    metal::float2 _e419 = noise(metal::float3(q_9.z * 18.9, 0.7, q_9.x * 18.9), noiseT, tiled);
    float tooth = (_e407.y * 0.5) + (_e419.y * 0.5);
    metal::float2 fall = metal::normalize(_e93.zw + metal::float2(0.0001, 0.0));
    metal::float3 _e430 = c_26;
    metal::float4 _e434 = f.inks.inner[2];
    metal::float4 _e444 = f.inks.inner[3];
    metal::float3 edge_1 = metal::mix(_e430, _e434.xyz, metal::mix(0.55, 0.22, _e97.wood)) * metal::mix(_e444.xyz, metal::float3(1.0), metal::clamp(0.55 + (0.45 * metal::dot(fall, sun_1)), 0.0, 1.0) * metal::mix(0.75, 1.0, reach_2));
    metal::float3 _e462 = c_26;
    Solid _e471 = solid(metal::mix((_e462 * shaded) * (0.97 + (0.06 * tooth)), edge_1, cut_1), 1.0, q_9, f);
    return _e471;
}

metal::float3 bare(
    Kind k_8,
    constant Frame& f
) {
    metal::float4 _e3 = f.grassA;
    metal::float4 _e7 = f.scrubA;
    metal::float4 _e13 = f.sandA;
    metal::float4 _e19 = f.rockA;
    return metal::mix(metal::mix(metal::mix(_e3.xyz, _e7.xyz, k_8.scrub), _e13.xyz, k_8.sand), _e19.xyz, k_8.rock * (1.0 - (k_8.sand * 0.8)));
}

metal::float3 coloured(
    Kind k_9,
    constant Frame& f
) {
    metal::float3 c_27 = {};
    metal::float3 _e1 = bare(k_9, f);
    metal::float4 _e4 = f.paving;
    c_27 = metal::mix(_e1, _e4.xyz, k_9.town);
    metal::float3 _e9 = c_27;
    metal::float4 _e12 = f.lawn;
    c_27 = metal::mix(_e9, _e12.xyz, k_9.lawn);
    metal::float3 _e16 = c_27;
    metal::float4 _e19 = f.forestA;
    c_27 = metal::mix(_e16, _e19.xyz, k_9.wood);
    metal::float3 _e23 = c_27;
    metal::float4 _e27 = f.inks.inner[4];
    c_27 = metal::mix(_e23, _e27.xyz, k_9.snow);
    metal::float3 _e31 = c_27;
    metal::float4 _e34 = f.water;
    return metal::mix(_e31, _e34.xyz, k_9.water);
}

Solid land(
    metal::float3 p_16,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::texture2d<float, metal::access::sample> coverT,
    metal::texture2d<float, metal::access::sample> colourT,
    metal::texture2d<float, metal::access::sample> lightT,
    metal::texture2d<float, metal::access::sample> moreT,
    metal::texture2d<float, metal::access::sample> feetT,
    metal::sampler held,
    metal::sampler tiled
) {
    metal::float3 l_2 = {};
    metal::float3 c_28 = {};
    metal::float4 _e5 = f.ground;
    metal::float2 e_2 = metal::abs(p_16.xz) / _e5.xy;
    float far_2 = metal::max(e_2.x, e_2.y);
    metal::float4 _e12 = shade(p_16.xz, f, shadeT, held);
    metal::float3 n_14 = metal::float3(_e12.z, metal::sqrt(metal::max(0.0, (1.0 - (_e12.z * _e12.z)) - (_e12.w * _e12.w))), _e12.w);
    metal::float4 _e31 = f.ground;
    metal::float2 uv_11 = ((p_16.xz / _e31.xy) * 0.5) + metal::float2(0.5);
    metal::float4 _e41 = feetT.sample(held, uv_11);
    float feet_1 = _e41.x;
    metal::float4 _e45 = lightT.sample(held, uv_11);
    metal::float2 baked = _e45.xy;
    metal::float4 _e49 = colourT.sample(held, uv_11);
    float open_3 = _e49.w;
    metal::float2 _e56 = noise(metal::float3(p_16.xz * 1.4, 0.8), noiseT, tiled);
    float edge_2 = 1.0 - metal::smoothstep(0.925, 0.935, far_2 + ((_e56.x - 0.5) * 0.045));
    bool _e68 = isPaint(f);
    if (_e68) {
        metal::float4 _e71 = colourT.sample(held, uv_11);
        metal::float3 _e73 = footed(uv_11, feetT, held);
        metal::float3 c_41 = _e71.xyz * _e73;
        metal::float3 _e75 = airy(c_41, p_16, f);
        metal::float4 _e78 = lightT.sample(held, uv_11);
        Solid _e83 = solid(metal::mix(_e75, c_41, 0.7 * _e78.z), edge_2, p_16, f);
        return _e83;
    }
    float _e90 = lit(metal::float3(p_16.x, _e12.y + 0.012, p_16.z), f, shadeT, held);
    float _e91 = under(p_16, f, noiseT, tiled);
    float reach_3 = _e90 * _e91;
    bool _e93 = isPaper(f);
    if (_e93) {
        metal::float4 _e96 = f.eye;
        metal::float2 _e99 = plies(metal::distance(p_16, _e96.xyz), f);
        float _e103 = metal::fwidth(p_16.y / _e99.x);
        float blur_1 = metal::smoothstep(0.3, 0.55, _e103);
        if (far_2 > 0.95) {
            metal::discard_fragment();
        }
        Solid _e109 = paper(p_16, _e99, blur_1, f, shadeT, noiseT, coverT, lightT, moreT, held, tiled);
        return _e109;
    }
    bool _e110 = isInk(f);
    if (!(_e110)) {
        if (far_2 > 0.95) {
            metal::discard_fragment();
        }
        Kind _e117 = kind_4(p_16.xz, n_14.y, 0.35, f, noiseT, coverT, moreT, held, tiled);
        metal::float3 _e118 = coloured(_e117, f);
        metal::float4 _e122 = f.inks.inner[1];
        float _e130 = sloped(n_14, f);
        l_2 = metal::mix(_e122.xyz * 0.42, metal::float3(1.04, 1.0, 0.94), metal::clamp(_e130 * 1.25, 0.0, 1.0) * metal::mix(0.12, 1.0, reach_3));
        metal::float3 _e142 = l_2;
        metal::float3 _e143 = l_2;
        l_2 = metal::mix(_e142, metal::max(_e143, metal::mix(metal::float3(0.6, 0.7, 0.86), metal::float3(1.0), 0.6 * reach_3)), _e117.snow);
        metal::float4 _e158 = f.eye;
        metal::float4 _e169 = f.disc;
        float shine = metal::pow(metal::max(0.0, metal::dot(metal::reflect(metal::normalize(p_16 - _e158.xyz), metal::float3(0.0, 1.0, 0.0)), metal::normalize(_e169.xyz + metal::float3(0.0, 0.3, 0.0)))), 6.0) * _e117.water;
        metal::float3 _e184 = l_2;
        float _e186 = depth(open_3, feet_1, _e118);
        Solid _e196 = solid(((_e118 * _e184) * metal::mix(1.0, _e186, 0.6)) + metal::float3(shine * 0.25), 1.0, p_16, f);
        return _e196;
    }
    Kind _e200 = kind_4(p_16.xz, n_14.y, 1.2, f, noiseT, coverT, moreT, held, tiled);
    metal::float2 _e206 = noise(metal::float3(p_16.xz * 0.8, 0.45), noiseT, tiled);
    metal::float2 _e215 = noise(metal::float3(p_16.xz * 3.1, 0.15), noiseT, tiled);
    float wet = (_e206.x * 0.6) + (_e215.y * 0.4);
    float pool = 0.45 + (1.1 * wet);
    metal::float3 _e226 = bare(_e200, f);
    c_28 = metal::mix(metal::float3(1.0), _e226, ((0.35 + (0.65 * wet)) * (1.0 - _e200.snow)) * (1.0 - _e200.water));
    metal::float3 _e241 = c_28;
    metal::float4 _e244 = f.paving;
    c_28 = metal::mix(_e241, _e244.xyz, _e200.town);
    metal::float3 _e248 = c_28;
    metal::float4 _e254 = f.inks.inner[2];
    c_28 = _e248 * metal::mix(metal::float3(1.0), _e254.xyz, (metal::max(_e200.wood, _e200.lawn * 0.6) * pool) * 0.85);
    metal::float3 _e266 = c_28;
    metal::float4 _e271 = f.water;
    c_28 = _e266 * metal::mix(metal::float3(1.0), _e271.xyz, _e200.water * (0.55 + (0.45 * wet)));
    metal::float3 _e281 = c_28;
    c_28 = _e281 * (1.0 - (0.22 * metal::clamp(((4.0 * _e200.wood) * (1.0 - _e200.wood)) + ((4.0 * _e200.water) * (1.0 - _e200.water)), 0.0, 1.0)));
    metal::float3 _e305 = c_28;
    metal::float4 _e309 = f.inks.inner[0];
    metal::float4 _e314 = f.inks.inner[3];
    c_28 = _e305 * (_e309.xyz * metal::mix(_e314.xyz, metal::float3(1.0), metal::mix(0.45 * _e200.snow, 1.0, reach_3 * metal::mix(0.4, 1.0, feet_1))));
    float _e337 = f.paint.y;
    float steep = metal::smoothstep(0.985, 0.8, n_14.y) * _e337;
    float _e339 = facing(n_14, f);
    float dark_2 = ((metal::clamp((((1.0 - (_e339 * 1.25)) * 0.62) + (steep * 0.22)) - 0.1, 0.0, 0.78) * steep) * (1.0 - _e200.water)) * metal::mix(1.0, 0.45, _e200.wood);
    metal::float4 _e368 = f.eye;
    float _e374 = f.size.w;
    float hatch = metal::mix(baked.y, baked.x, metal::smoothstep(0.0035, 0.008, metal::distance(p_16, _e368.xyz) * _e374));
    metal::float3 _e380 = c_28;
    metal::float4 _e384 = f.inks.inner[1];
    c_28 = metal::mix(_e380, _e384.xyz, metal::smoothstep(-0.1, 0.1, hatch - (1.0 - dark_2)) * 0.88);
    metal::float3 _e395 = c_28;
    Solid _e396 = solid(_e395, edge_2, p_16, f);
    return _e396;
}

float lowered(
    float tall,
    float kind_5,
    constant Frame& f
) {
    float near_1 = metal::fract(kind_5);
    if (near_1 > 0.47) {
        return 1.0;
    }
    float _e9 = f.size.z;
    float most_3 = metal::max(0.0, (near_1 - (_e9 * 1.5)) - 0.004) * 0.36;
    return metal::smoothstep(0.012, 0.03, most_3) * metal::min(1.0, most_3 / metal::max(tall, 0.0001));
}

float luma(
    metal::float3 c_29
) {
    return metal::dot(c_29, metal::float3(0.25, 0.6, 0.15));
}

metal::float3 oiled(
    metal::float3 own_1,
    float t,
    float up_7,
    float snow,
    float wood,
    float burn,
    constant Frame& f
) {
    metal::float3 c_30 = {};
    metal::float4 _e9 = f.inks.inner[0];
    metal::float4 _e14 = f.inks.inner[1];
    metal::float3 sky_1 = metal::mix(_e9.xyz, _e14.xyz, metal::smoothstep(0.25, 0.8, up_7));
    metal::float3 cool = metal::mix(own_1 * metal::float3(0.3, 0.44, 0.62), sky_1, metal::mix(metal::mix(0.46, 0.2, wood), 0.66, snow)) * metal::mix(0.72, 1.2, up_7);
    metal::float4 _e43 = f.inks.inner[3];
    metal::float3 warm_1 = metal::min((own_1 * metal::float3(1.22, 1.03, 0.78)) + (0.05 * _e43.xyz), metal::float3(1.0));
    c_30 = metal::mix(cool, metal::mix(warm_1 * metal::float3(0.8, 0.72, 0.74), warm_1, metal::smoothstep(0.5, 0.58, t)), metal::smoothstep(0.27, 0.32, t));
    metal::float3 _e65 = c_30;
    metal::float4 _e68 = f.trailEdge;
    float _e70 = luma(own_1);
    c_30 = metal::mix(_e65, _e68.xyz * (0.5 + _e70), ((0.5 * burn) * metal::smoothstep(0.24, 0.29, t)) * metal::smoothstep(0.4, 0.33, t));
    metal::float3 _e85 = c_30;
    metal::float3 _e86 = c_30;
    metal::float4 _e92 = f.inks.inner[3];
    return metal::mix(_e85, metal::min((_e86 * 1.12) + (0.12 * _e92.xyz), metal::float3(1.0)), metal::smoothstep(0.8, 0.88, t));
}

Solid stood(
    metal::float3 own_2,
    metal::float3 l_3,
    float open_2,
    metal::float3 p_17,
    constant Frame& f
) {
    metal::float4 _e8 = f.ground;
    metal::float2 e_3 = metal::abs(p_17.xz) / _e8.xy;
    bool _e14 = isPaint(f);
    if (metal::max(e_3.x, e_3.y) > (_e14 ? 0.92 : 0.95)) {
        metal::discard_fragment();
    }
    float _e25 = f.sun.w;
    float t_9 = metal::clamp(metal::dot(l_3, metal::float3(0.34)) / metal::max(_e25 * 0.62, 0.1), 0.0, 1.0);
    bool _e34 = isInk(f);
    if (_e34) {
        metal::float4 _e38 = f.inks.inner[0];
        metal::float3 c_42 = _e38.xyz * own_2;
        metal::float4 _e44 = f.inks.inner[1];
        Solid _e53 = solid(metal::mix(metal::mix(c_42, _e44.xyz, 0.8), c_42, metal::smoothstep(0.38, 0.5, t_9)), 1.0, p_17, f);
        return _e53;
    }
    bool _e54 = isPaint(f);
    if (_e54) {
        float _e61 = f.clouds.w;
        metal::float3 _e66 = oiled(own_2, t_9 * 0.8, 0.55, _e61 * 0.2, 0.6, 0.0, f);
        metal::float3 _e78 = airy(_e66 * metal::mix(0.55, 0.85, metal::clamp((open_2 - 0.4) / 0.86, 0.0, 1.0)), p_17, f);
        Solid _e80 = solid(_e78, 1.0, p_17, f);
        return _e80;
    }
    Solid _e101 = solid((own_2 * metal::mix(metal::float3(0.42, 0.44, 0.52), metal::float3(1.08), t_9)) * metal::mix(0.78, 1.08, metal::clamp((open_2 - 0.4) / 0.86, 0.0, 1.0)), 1.0, p_17, f);
    return _e101;
}

Foot foot(
    metal::float2 xz_8,
    metal::float2 q_4,
    float dark_1,
    constant Frame& f
) {
    metal::float4 _e5 = f.ground;
    metal::float2 at_3 = xz_8 / _e5.xy;
    return Foot {metal::float4(at_3.x, -(at_3.y), 0.5, 1.0), q_4, dark_1};
}

metal::float3 walled(
    metal::float3 own_3,
    metal::float3 n_7,
    float up_8,
    float glass,
    metal::float3 p_18,
    float t_1,
    constant Frame& f
) {
    metal::float3 c_31 = {};
    float isRoof = metal::step(0.6, metal::abs(n_7.y));
    metal::float2 on = (isRoof > 0.5) ? p_18.xz : metal::float2(metal::dot(p_18.xz, metal::float2(-(n_7.z), n_7.x)), p_18.y * 1.25);
    metal::float4 _e26 = f.eye;
    float _e32 = f.size.w;
    float _e37 = f.paint.w;
    float pixel = (metal::distance(p_18, _e26.xyz) * _e32) * _e37;
    float k_11 = metal::log2(1.0 / (pixel * 14.0));
    metal::float3 _e48 = strewn(on * metal::exp2(metal::floor(k_11)), 4096);
    metal::float3 _e55 = strewn(on * metal::exp2(metal::floor(k_11) + 1.0), 4096);
    metal::float3 s_5 = metal::mix(_e48, _e55, metal::smoothstep(0.3, 0.7, metal::fract(k_11)));
    float far_3 = metal::smoothstep(0.004, 0.012, pixel);
    metal::float3 _e71 = strewn((p_18.xz * 1.15) + metal::float2(3.0), 4096);
    float shaded_1 = metal::smoothstep(0.58, 0.64, _e71.x) * far_3;
    metal::float3 _e99 = oiled(own_3, ((t_1 * metal::mix(1.0, 1.25, isRoof)) * (1.0 - (0.45 * shaded_1))) + ((s_5.x - 0.5) * 0.06), metal::mix(0.35, 0.75, _e71.y), 0.0, 0.6, 0.0, f);
    c_31 = _e99;
    metal::float4 _e109 = f.sun;
    float to_2 = metal::dot(metal::normalize(n_7.xz + metal::float2(0.0001, 0.0)), metal::normalize(_e109.xz));
    float sunlit = metal::max(metal::smoothstep(-0.12, 0.16, to_2) * metal::mix(0.62, 1.0, metal::smoothstep(0.12, 0.34, t_1)), metal::smoothstep(0.34, 0.46, t_1));
    float brick = 0.6 * metal::smoothstep(0.4, 0.27, own_3.z / metal::max(own_3.x, 0.01));
    float _e141 = luma(own_3);
    metal::float3 grey = metal::mix((metal::float3(0.17, 0.25, 0.35) * (0.45 + (0.95 * _e141))) + (0.1 * own_3), own_3 * metal::float3(0.8, 0.55, 0.52), brick);
    metal::float4 _e164 = f.inks.inner[3];
    metal::float3 warm_2 = metal::min((own_3 * metal::float3(1.12, 0.98, 0.8)) + (0.05 * _e164.xyz), metal::float3(1.0));
    metal::float3 _e177 = c_31;
    c_31 = metal::mix(metal::mix(grey * metal::mix(0.82, 1.12, up_8), warm_2, sunlit), _e177, isRoof);
    metal::float3 _e179 = c_31;
    metal::float3 _e180 = c_31;
    metal::float4 _e189 = f.inks.inner[3];
    c_31 = metal::mix(_e179, metal::min((_e180 * metal::float3(1.1, 1.03, 0.9)) + (0.06 * _e189.xyz), metal::float3(1.0)), ((1.0 - shaded_1) * far_3) * isRoof);
    float _e209 = grain(metal::float2(on.x * 260.0, on.y * 40.0));
    float _e219 = grain(metal::float2(on.x * 90.0, on.y * 16.0));
    float hair_1 = (_e209 * 0.6) + (_e219 * 0.4);
    metal::float3 _e223 = c_31;
    c_31 = _e223 * (1.0 + (((hair_1 - 0.5) * 0.3) * metal::smoothstep(0.012, 0.004, pixel)));
    float edge_3 = ((1.0 - isRoof) * metal::smoothstep(0.86, 0.95, up_8 + ((hair_1 - 0.5) * 0.16))) * metal::step(up_8, 0.9999);
    metal::float3 _e249 = c_31;
    metal::float3 _e250 = c_31;
    metal::float4 _e256 = f.inks.inner[3];
    c_31 = metal::mix(_e249, metal::min((_e250 * 1.3) + (0.22 * _e256.xyz), metal::float3(1.0)), edge_3 * 0.7);
    metal::float3 _e267 = c_31;
    metal::float3 _e272 = varied(_e267, metal::float3(_e71.yz, 0.0), 0.55, f);
    c_31 = _e272;
    metal::float3 _e273 = c_31;
    float _e277 = f.style.z;
    metal::float3 _e278 = varied(_e273, s_5, _e277, f);
    return (_e278 * metal::mix(0.62, 1.0, metal::smoothstep(0.0, 0.45, up_8))) * metal::mix(metal::float3(1.0), metal::float3(0.76, 0.78, 0.86), glass);
}

Solid thing(
    metal::float3 own_4,
    metal::float3 n_8,
    float up_9,
    float glass_1,
    metal::float3 p_19,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler held,
    metal::sampler tiled
) {
    bool local_28 = {};
    metal::float4 _e9 = f.ground;
    metal::float2 e_4 = metal::abs(p_19.xz) / _e9.xy;
    if (metal::max(e_4.x, e_4.y) > 0.947) {
        metal::discard_fragment();
    }
    float _e17 = facing(n_8, f);
    float _e23 = lit(p_19 + metal::float3(0.0, 0.03, 0.0), f, shadeT, held);
    float _e28 = under(p_19, f, noiseT, tiled);
    float t_10 = (_e17 * metal::mix(0.35, 1.0, _e23)) * _e28;
    bool _e30 = isInk(f);
    if (_e30) {
        metal::float4 _e34 = f.inks.inner[0];
        metal::float4 _e44 = f.inks.inner[3];
        metal::float3 c_43 = (_e34.xyz * metal::mix(metal::float3(1.0), own_4, 0.55)) * metal::mix(_e44.xyz, metal::float3(1.0), metal::smoothstep(0.15, 0.5, t_10));
        metal::float4 _e56 = f.inks.inner[1];
        Solid _e62 = solid(metal::mix(c_43, _e56.xyz, 0.5 * glass_1), 1.0, p_19, f);
        return _e62;
    }
    bool _e63 = isPaint(f);
    if (_e63) {
        float _e64 = facing(n_8, f);
        if (glass_1 < 0.0) {
            float _e79 = f.clouds.w;
            local_28 = _e79 < 0.5;
        } else {
            local_28 = false;
        }
        bool _e83 = local_28;
        float sun_2 = _e83 ? (0.46 + (0.54 * metal::clamp(_e64, 0.0, 1.0))) : t_10;
        metal::float3 _e87 = walled(own_4, n_8, up_9, metal::max(glass_1, 0.0), p_19, sun_2, f);
        metal::float3 _e88 = airy(_e87, p_19, f);
        Solid _e90 = solid(_e88, 1.0, p_19, f);
        return _e90;
    }
    Solid _e112 = solid((own_4 * metal::mix(metal::float3(0.5, 0.51, 0.6), metal::float3(1.03), metal::clamp(t_10 * 1.3, 0.0, 1.0))) * metal::mix(0.8, 1.0, metal::smoothstep(0.0, 0.5, up_9)), 1.0, p_19, f);
    return _e112;
}

Strip strip(
    metal::float2 middle,
    metal::float2 side_7,
    float across,
    float width,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    metal::float4 _e4 = shade(middle, f, shadeT, held);
    float y_3 = _e4.y;
    metal::float4 _e11 = f.eye;
    float _e17 = f.size.w;
    float pixel_1 = metal::distance(metal::float3(middle.x, y_3, middle.y), _e11.xyz) * _e17;
    float shown_1 = metal::max(width, pixel_1 * 2.2);
    metal::float2 xz_12 = middle + (((side_7 * across) * shown_1) * 0.5);
    metal::float4 _e28 = shade(xz_12, f, shadeT, held);
    metal::float3 p_26 = metal::float3(xz_12.x, _e28.y + 0.002, xz_12.y);
    metal::float4 _e35 = closer(p_26, 0.12, f);
    return Strip {_e35, p_26, across, metal::max(0.6, width / shown_1)};
}

metal::float3 path(
    metal::float3 c_32,
    metal::float3 p_20,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    bool _e2 = isPaint(f);
    if (_e2) {
        float _e14 = lit(p_20 + metal::float3(0.0, 0.015, 0.0), f, shadeT, held);
        metal::float3 _e17 = airy(c_32 * metal::mix(metal::float3(0.62, 0.66, 0.84), metal::float3(1.0), _e14), p_20, f);
        return _e17;
    }
    bool _e24 = isInk(f);
    float _e33 = lit(p_20 + metal::float3(0.0, 0.015, 0.0), f, shadeT, held);
    return c_32 * metal::mix(_e24 ? metal::float3(0.86) : metal::float3(0.78, 0.8, 0.9), metal::float3(1.0), _e33);
}

Solid worn(
    Strip v_33,
    metal::float4 c_33,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler held,
    metal::sampler tiled
) {
    float _e12 = lit(v_33.p + metal::float3(0.0, 0.012, 0.0), f, shadeT, held);
    float _e14 = under(v_33.p, f, noiseT, tiled);
    metal::float3 _e16 = light(metal::float3(0.0, 1.0, 0.0), _e12 * _e14, f);
    float _e18 = metal::fwidth(v_33.across);
    float soft = 1.0 - metal::smoothstep(1.0 - (_e18 * 1.2), 1.0, metal::abs(v_33.across));
    bool _e29 = isStyled(f);
    if (_e29) {
        float _e34 = grain(metal::float3(v_33.p).xz * 24.0);
        float _e41 = grain(metal::float3(v_33.p).xz * 65.0);
        bool _e51 = isPaint(f);
        float dry_2 = _e51 ? metal::mix(0.25, 1.0, metal::smoothstep(0.34, 0.56, (_e34 * 0.6) + (_e41 * 0.4))) : 1.0;
        metal::float4 _e59 = f.ground;
        metal::float2 e_5 = metal::abs(metal::float3(v_33.p).xz) / _e59.xy;
        metal::float3 _e64 = path(c_33.xyz, v_33.p, f, shadeT, held);
        Solid _e79 = solid(_e64, (((dry_2 * c_33.w) * v_33.faint) * soft) * (1.0 - metal::step(0.945, metal::max(e_5.x, e_5.y))), v_33.p, f);
        return _e79;
    }
    metal::float3 _e81 = painted(c_33.xyz, _e16, f);
    float _e88 = rim(metal::float3(v_33.p).xz, f);
    Solid _e96 = solid(_e81, ((c_33.w * v_33.faint) * soft) * (1.0 - metal::smoothstep(0.86, 0.95, _e88)), v_33.p, f);
    return _e96;
}

Block blocked(
    metal::float4 a_23,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    float up_13 = metal::floor(a_23.w / 4096.0);
    float tone_1 = metal::floor((a_23.w - (up_13 * 4096.0)) / 512.0);
    float way_1 = (a_23.w - (up_13 * 4096.0)) - (tone_1 * 512.0);
    float turn_1 = way_1 * 0.024543693;
    metal::float3 n_15 = (way_1 > 255.5) ? metal::float3(0.0, 1.0, 0.0) : metal::float3(metal::cos(turn_1), 0.0, metal::sin(turn_1));
    metal::float4 _e35 = shade(a_23.xz, f, shadeT, held);
    float _e40 = rim(a_23.xz, f);
    bool _e44 = isStyled(f);
    metal::float3 p_27 = metal::float3(a_23.x, metal::mix(a_23.y, _e35.y - 0.01, _e44 ? 0.0 : metal::smoothstep(0.86, 0.94, _e40)), a_23.z);
    metal::float4x4 _e52 = f.clip;
    return Block {_e52 * metal::float4(p_27, 1.0), p_27, up_13, n_15, tone_1};
}

Solid house(
    Block v_34,
    float roof,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler held,
    metal::sampler tiled
) {
    metal::float3 c_34 = {};
    bool local_29 = {};
    metal::float4 _e5 = f.eye;
    float _e11 = f.size.w;
    float far_4 = metal::smoothstep(0.004, 0.016, metal::distance(v_34.p, _e5.xyz) * _e11);
    float _e28 = f.ground.w;
    float _e37 = f.ground.w;
    metal::float2 grid = metal::float2((metal::dot(metal::float3(v_34.p).xz, metal::float2(-(v_34.n[2]), v_34.n[0])) / _e28) / 6.5, (v_34.p[1] / _e37) / 6.0);
    metal::float2 q_10 = metal::abs(metal::fract(grid) - metal::float2(0.5));
    float _e60 = metal::fwidth(grid.x);
    float _e62 = metal::fwidth(grid.y);
    float glass_2 = (((1.0 - roof) * metal::smoothstep(0.32, 0.26, q_10.x)) * metal::smoothstep(0.28, 0.22, q_10.y)) * metal::smoothstep(0.5, 0.2, metal::max(_e60, _e62));
    metal::float4 _e70 = f.wallA;
    metal::float4 _e74 = f.wallB;
    metal::float4 _e86 = f.roof;
    c_34 = metal::mix(metal::mix(_e70.xyz, _e74.xyz, metal::mix(v_34.tone / 7.0, 0.4, far_4 * 0.6)), _e86.xyz, roof);
    metal::float3 _e90 = c_34;
    float _e98 = f.clouds.w;
    c_34 = metal::mix(_e90, metal::float3(0.96, 0.97, 1.0), _e98 * roof);
    metal::float3 _e101 = c_34;
    bool _e104 = isInk(f);
    if (!(_e104)) {
        bool _e108 = isPaint(f);
        local_29 = _e108;
    } else {
        local_29 = true;
    }
    bool _e110 = local_29;
    Solid _e114 = thing(_e101, v_34.n, v_34.up, _e110 ? glass_2 : 0.0, v_34.p, f, shadeT, noiseT, held, tiled);
    return _e114;
}

float seen(
    metal::float3 at_1,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    int i_13 = 1;
    bool local_30 = {};
    metal::float4 _e4 = shade(at_1.xz, f, shadeT, held);
    metal::float3 p_28 = metal::float3(at_1.x, metal::max(at_1.y, _e4.y) + 0.03, at_1.z);
    metal::float4 _e13 = f.eye;
    metal::float3 to_3 = _e13.xyz - p_28;
    float long_2 = metal::length(to_3);
    metal::float3 way_2 = to_3 / metal::float3(long_2);
    float _e22 = f.ground.z;
    float far_5 = metal::min(long_2, (way_2.y > 0.0001) ? (metal::max(0.0, _e22 - p_28.y) / metal::max(way_2.y, 0.0001)) : 20.0);
    bool loop_init_9 = true;
    while(true) {
        if (!loop_init_9) {
            int _e80 = i_13;
            i_13 = as_type<int>(as_type<uint>(_e80) + as_type<uint>(1));
        }
        loop_init_9 = false;
        int _e39 = i_13;
        if (_e39 <= 32) {
        } else {
            break;
        }
        {
            int _e42 = i_13;
            float t_11 = static_cast<float>(_e42) / 32.0;
            metal::float3 q_11 = p_28 + (((way_2 * far_5) * t_11) * metal::sqrt(t_11));
            float _e56 = f.ground.x;
            if (!((metal::abs(q_11.x) > _e56))) {
                float _e66 = f.ground.y;
                local_30 = metal::abs(q_11.z) > _e66;
            } else {
                local_30 = true;
            }
            bool _e69 = local_30;
            if (_e69) {
                return 1.0;
            }
            metal::float4 _e72 = shade(q_11.xz, f, shadeT, held);
            if (_e72.y > (q_11.y + 0.004)) {
                return 0.0;
            }
        }
    }
    return 1.0;
}

Line band(
    metal::float4 a_24,
    metal::float4 side_8,
    metal::float4 up_10,
    metal::float4 c_35,
    float more,
    float by_1,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::sampler held
) {
    float lift = metal::step(3.5, c_35.w);
    float over = metal::step(1.5, c_35.w) - lift;
    float wide_3 = (c_35.w - (2.0 * over)) - (4.0 * lift);
    float shut = (wide_3 > 0.0) ? metal::mix(2.7 - (1.7 * wide_3), wide_3, lift) : 0.0;
    float _e32 = f.size.z;
    float _e36 = f.ahead.w;
    float r = (_e32 * metal::mix(shut, wide_3, metal::min(1.0, 2.0 * _e36))) * (1.0 + (0.1 * over));
    metal::float3 n_16 = (side_8.xyz * metal::cos(up_10.w)) + (up_10.xyz * metal::sin(up_10.w));
    metal::float3 round_4 = (side_8.xyz * metal::cos(up_10.w)) + ((up_10.xyz * metal::sin(up_10.w)) * 0.55);
    float _e76 = f.size.z;
    float _e83 = f.ahead.w;
    metal::float2 xz_13 = a_24.xz + ((((metal::normalize(side_8.xz) * side_8.w) * _e76) * 2.0) * _e83);
    metal::float4 _e88 = shade(xz_13, f, shadeT, held);
    metal::float4 _e92 = shade(a_24.xz, f, shadeT, held);
    metal::float3 middle_1 = metal::float3(xz_13.x, (a_24.y + _e88.y) - _e92.y, xz_13.y);
    metal::float3 p_29 = (middle_1 + ((round_4 * r) * more)) + metal::float3(0.0, r * 0.35, 0.0);
    float _e109 = f.size.z;
    metal::float4 _e111 = closer(p_29, by_1 + _e109, f);
    float _e114 = seen(middle_1, f, shadeT, held);
    return Line {_e111, p_29, n_16, c_35.xyz, a_24.w, _e114};
}

metal::float3 run(
    metal::float3 own_5,
    metal::float3 n_9,
    constant Frame& f
) {
    float _e2 = facing(n_9, f);
    bool _e3 = isInk(f);
    if (_e3) {
        return own_5 * metal::mix(0.86, 1.04, metal::smoothstep(0.35, 0.45, _e2));
    }
    return (own_5 * (0.8 + (0.32 * _e2))) + metal::float3(0.1 * metal::smoothstep(0.8, 0.98, _e2));
}

float behind(
    metal::float3 p_21,
    constant Frame& f
) {
    metal::float4 _e3 = f.eye;
    metal::float4 _e8 = f.look;
    metal::float4 _e12 = f.eye;
    float _e20 = f.look.w;
    float on_1 = metal::dot(p_21 - _e3.xyz, metal::normalize(_e8.xyz - _e12.xyz)) / _e20;
    metal::float4 _e25 = f.route;
    float _e31 = f.route.z;
    return metal::smoothstep(0.5, 2.6, metal::distance(p_21.xz, _e25.xy) - _e31) * metal::smoothstep(0.9, 1.3, on_1);
}

float cumulus(
    metal::float3 p_22,
    float room,
    bool detail,
    constant Frame& f,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::sampler tiled
) {
    bool local_31 = {};
    float d_3 = {};
    float _e7 = f.clouds.x;
    float h_1 = (p_22.y - _e7) / 0.75;
    if (!((h_1 < 0.0))) {
        local_31 = h_1 > 1.0;
    } else {
        local_31 = true;
    }
    bool _e19 = local_31;
    if (_e19) {
        return 0.0;
    }
    float _e25 = f.eye.w;
    float _e36 = f.eye.w;
    metal::float3 q_12 = metal::float3(p_22.x + (_e25 * 0.1), p_22.y * 1.1, p_22.z + (_e36 * 0.045));
    float shape = metal::smoothstep(0.0, 0.18, h_1) * metal::smoothstep(1.0, 0.35, h_1);
    metal::float2 _e50 = noise(q_12 * 0.115, noiseT, tiled);
    float _e55 = f.clouds.y;
    d_3 = ((_e50.x - (1.0 - (_e55 * 0.8))) + (0.2 * shape)) - 0.12;
    if (detail) {
        float _e67 = d_3;
        metal::float2 _e70 = noise(q_12 * 0.55, noiseT, tiled);
        d_3 = _e67 - (0.13 * (1.0 - _e70.y));
    }
    float _e77 = d_3;
    d_3 = _e77 - (0.5 * (1.0 - room));
    float _e83 = d_3;
    return metal::clamp((_e83 * 7.0) * shape, 0.0, 1.0);
}

metal::uint2 naga_f2u32(metal::float2 value) {
    return static_cast<metal::uint2>(metal::clamp(value, 0.0, 4294967000.0));
}

float dither(
    metal::float2 p_23
) {
    metal::uint2 q_13 = naga_f2u32(p_23) & metal::uint2(3u);
    uint x_3 = q_13.x ^ q_13.y;
    return (static_cast<float>(((((x_3 & 1u) << 3u) | ((q_13.y & 1u) << 2u)) | (x_3 & 2u)) | (q_13.y >> 1u)) + 0.5) / 16.0;
}

float sky_seen(
    metal::float2 uv_5,
    metal::texture2d<float, metal::access::sample> nearT,
    metal::texture2d<float, metal::access::sample> airT,
    metal::sampler held
) {
    metal::float4 _e4 = nearT.sample(held, uv_5, metal::level(0.0));
    float open_4 = metal::step(_e4.x, 0.00001);
    metal::float4 _e11 = airT.sample(held, uv_5, metal::level(0.0));
    return open_4 * metal::pow(_e11.w, 1.5);
}

metal::float2 nearer(
    metal::float2 uv_6,
    metal::texture2d<float, metal::access::sample> nearT,
    metal::sampler held
) {
    metal::float4 _e4 = nearT.sample(held, uv_6, metal::level(0.0));
    return _e4.xy;
}

float outline(
    metal::float2 uv_7,
    float wide_2,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> nearT,
    metal::sampler held
) {
    float _e5 = f.paint.w;
    metal::float4 _e9 = f.size;
    metal::float2 px = metal::float2(wide_2 * _e5) / _e9.xy;
    metal::float2 _e13 = nearer(uv_7, nearT, held);
    metal::float2 _e18 = nearer(uv_7 - metal::float2(px.x, 0.0), nearT, held);
    metal::float2 _e23 = nearer(uv_7 + metal::float2(px.x, 0.0), nearT, held);
    metal::float2 _e28 = nearer(uv_7 - metal::float2(0.0, px.y), nearT, held);
    metal::float2 _e33 = nearer(uv_7 + metal::float2(0.0, px.y), nearT, held);
    metal::float2 most_4 = metal::max(_e13, metal::max(metal::max(_e18, _e23), metal::max(_e28, _e33)));
    float free = 1.0 - metal::smoothstep(0.0, 0.03, most_4.y);
    float _e66 = f.look.w;
    return (free * (metal::abs((_e18.x + _e23.x) - (2.0 * _e13.x)) + metal::abs((_e28.x + _e33.x) - (2.0 * _e13.x)))) / metal::max(most_4.x, 0.5 / _e66);
}

metal::float3 rimmed(
    metal::float2 uv_8,
    metal::float2 point,
    metal::float3 c_36,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> nearT,
    metal::sampler held
) {
    bool local_32 = {};
    float _e6 = f.paint.w;
    metal::float4 _e9 = f.size;
    metal::float2 px_1 = metal::float2(_e6) / _e9.xy;
    metal::float2 _e13 = nearer(uv_8, nearT, held);
    float here = _e13.x;
    if (!((here <= 0.0))) {
        local_32 = _e13.y > 0.3;
    } else {
        local_32 = true;
    }
    bool _e24 = local_32;
    if (_e24) {
        return c_36;
    }
    metal::float4 _e27 = f.eye;
    metal::float3 _e29 = ray(uv_8, f);
    metal::float3 at_4 = _e27.xyz + (_e29 / metal::float3(here));
    float _e38 = f.ground.x;
    float _e45 = f.ground.y;
    if (metal::max(metal::abs(at_4.x) / _e38, metal::abs(at_4.z) / _e45) > 0.86) {
        return c_36;
    }
    metal::float4 _e52 = f.sun;
    metal::float4 _e56 = f.right;
    metal::float2 to_4 = metal::normalize(metal::float2(metal::dot(_e52.xyz, metal::normalize(_e56.xyz)), -1.1)) * 2.2;
    metal::float2 _e67 = nearer(uv_8 + (to_4 * px_1), nearT, held);
    metal::float2 _e73 = nearer(uv_8 + ((to_4 * 0.5) * px_1), nearT, held);
    float past = metal::min(_e67.x, _e73.x);
    metal::float2 _e82 = nearer(uv_8 - (metal::float2(to_4.x, -(to_4.y)) * px_1), nearT, held);
    float other = _e82.x;
    float _e86 = grain(point * 0.045);
    float broken = metal::smoothstep(0.3, 0.55, _e86);
    float warm_3 = metal::smoothstep(0.03, 0.1, (here - past) / here) * broken;
    float cool_1 = metal::smoothstep(0.03, 0.1, (here - other) / here) * broken;
    float _e105 = f.look.w;
    float much_1 = metal::mix(0.35, 1.0, metal::smoothstep(0.5, 1.1, 1.0 / (here * _e105)));
    metal::float4 _e118 = f.inks.inner[1];
    metal::float4 _e130 = f.inks.inner[3];
    return metal::mix(metal::mix(c_36, _e118.xyz * 1.25, cool_1 * 0.3), metal::min((c_36 * 1.25) + (0.42 * _e130.xyz), metal::float3(1.0)), (warm_3 * 0.62) * much_1);
}

metal::float2 plane(
    metal::float2 xz_9,
    float size
) {
    metal::float2 best_1 = {};
    float least = 9.0;
    int y_2 = -1;
    int x_2 = {};
    metal::float2 q_14 = xz_9 / metal::float2(size);
    metal::int2 i_20 = naga_f2i32(metal::floor(q_14));
    best_1 = xz_9;
    bool loop_init_10 = true;
    while(true) {
        if (!loop_init_10) {
            int _e36 = y_2;
            y_2 = as_type<int>(as_type<uint>(_e36) + as_type<uint>(1));
        }
        loop_init_10 = false;
        int _e11 = y_2;
        if (_e11 <= 1) {
        } else {
            break;
        }
        {
            x_2 = -1;
            bool loop_init_11 = true;
            while(true) {
                if (!loop_init_11) {
                    int _e33 = x_2;
                    x_2 = as_type<int>(as_type<uint>(_e33) + as_type<uint>(1));
                }
                loop_init_11 = false;
                int _e16 = x_2;
                if (_e16 <= 1) {
                } else {
                    break;
                }
                {
                    int _e19 = x_2;
                    int _e20 = y_2;
                    metal::int2 id_2 = as_type<metal::int2>(as_type<metal::uint2>(i_20) + as_type<metal::uint2>(metal::int2(_e19, _e20)));
                    metal::float4 _e25 = die(id_2, 9);
                    metal::float2 at_5 = static_cast<metal::float2>(id_2) + _e25.xy;
                    float l_4 = metal::distance(at_5, q_14);
                    float _e29 = least;
                    if (l_4 < _e29) {
                        least = l_4;
                        best_1 = at_5 * size;
                    }
                }
            }
        }
    }
    metal::float2 _e38 = best_1;
    return _e38;
}

float ragged(
    constant Frame& f
) {
    float _e3 = f.clouds.w;
    return metal::mix(0.8, 0.15, _e3);
}

metal::float3 pigment(
    metal::float2 xz_10,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::texture2d<float, metal::access::sample> coverT,
    metal::texture2d<float, metal::access::sample> moreT,
    metal::texture2d<float, metal::access::sample> openT,
    metal::sampler held,
    metal::sampler tiled
) {
    metal::float3 own_6 = {};
    float round_2 = 0.0;
    int i_14 = 0;
    metal::float3 c_37 = {};
    metal::float4 _e1 = shade(xz_10, f, shadeT, held);
    float up_14 = metal::sqrt(metal::max(0.0, (1.0 - (_e1.z * _e1.z)) - (_e1.w * _e1.w)));
    float _e14 = ragged(f);
    Kind _e15 = kind_4(xz_10, up_14, _e14, f, noiseT, coverT, moreT, held, tiled);
    metal::float3 _e16 = coloured(_e15, f);
    own_6 = _e16;
    float bare_1 = (((1.0 - _e15.wood) * (1.0 - _e15.snow)) * (1.0 - _e15.water)) * (1.0 - _e15.town);
    bool loop_init_12 = true;
    while(true) {
        if (!loop_init_12) {
            int _e73 = i_14;
            i_14 = as_type<int>(as_type<uint>(_e73) + as_type<uint>(1));
        }
        loop_init_12 = false;
        int _e37 = i_14;
        if (_e37 < 8) {
        } else {
            break;
        }
        {
            int _e40 = i_14;
            float turn_2 = static_cast<float>(_e40) * 0.7853982;
            float _e44 = round_2;
            metal::float4 _e55 = f.ground;
            metal::float4 _e64 = moreT.sample(held, (((xz_10 + (metal::float2(metal::cos(turn_2), metal::sin(turn_2)) * 0.32)) / _e55.xy) * 0.5) + metal::float2(0.5), metal::level(0.0));
            round_2 = _e44 + (metal::smoothstep(0.25, 0.5, _e64.z) * 0.125);
        }
    }
    float _e75 = round_2;
    float park = (((metal::smoothstep(0.35, 0.75, _e75) * (1.0 - _e15.town)) * (1.0 - _e15.water)) * (1.0 - _e15.snow)) * (1.0 - _e15.sand);
    metal::float3 _e95 = own_6;
    metal::float4 _e98 = f.lawn;
    own_6 = metal::mix(_e95, _e98.xyz * metal::mix(1.0, 0.72, _e15.wood), 0.85 * park);
    metal::float2 _e112 = noise(metal::float3(xz_10 * 0.55, 0.63), noiseT, tiled);
    float wide_4 = _e112.x;
    metal::float3 _e114 = own_6;
    metal::float4 _e117 = f.rockA;
    metal::float4 _e121 = f.lawn;
    own_6 = metal::mix(_e114, metal::mix(_e117.xyz, _e121.xyz, metal::step(0.5, wide_4)), ((1.5 * metal::abs(wide_4 - 0.5)) * bare_1) * (1.0 - _e15.sand));
    metal::float2 _e141 = noise(metal::float3(xz_10 * 2.7, 0.21), noiseT, tiled);
    metal::float2 bend = (_e141.xy - metal::float2(0.5)) * 0.05;
    metal::float2 _e150 = corner_1(xz_10, f);
    metal::float4 _e152 = openT.sample(held, _e150, metal::level(0.0));
    float open_5 = _e152.x;
    metal::float3 _e155 = own_6;
    float _e156 = depth(open_5, 1.0, _e155);
    metal::float2 _e163 = plane(xz_10 + bend, metal::mix(0.62, 0.42, _e15.rock));
    metal::float4 _e164 = shade(_e163, f, shadeT, held);
    metal::float2 _e168 = plane(xz_10 - bend, 0.2);
    metal::float4 _e169 = shade(_e168, f, shadeT, held);
    metal::float2 m_2 = metal::mix(_e1.zw, (_e164.zw + _e169.zw) * 0.5, metal::mix(0.8, 0.35, _e15.snow)) * metal::mix(1.25, 1.0, _e15.snow);
    metal::float3 n_17 = metal::float3(m_2.x, metal::sqrt(metal::max(0.05, 1.0 - metal::dot(m_2, m_2))), m_2.y);
    float _e203 = lit(metal::float3(xz_10.x + bend.x, _e1.y + 0.012, xz_10.y + bend.y), f, shadeT, held);
    float reach_4 = metal::smoothstep(0.42, 0.58, _e203);
    float _e207 = sloped(n_17, f);
    float _e216 = f.paint.y;
    float t_12 = metal::mix((_e207 * 1.3) * metal::mix(1.0, metal::mix(0.1, 1.0, reach_4), _e216), 0.6, 0.65 * park);
    metal::float3 _e224 = own_6;
    metal::float4 _e236 = f.sun;
    metal::float3 _e254 = oiled(_e224 * (0.88 + (0.24 * wide_4)), metal::mix(t_12, 0.62, _e15.water), metal::clamp(0.5 - (0.9 * metal::dot(n_17.xz, metal::normalize(_e236.xz))), 0.0, 1.0), _e15.snow, _e15.wood, 1.0 - (0.6 * _e15.snow), f);
    c_37 = _e254;
    metal::float3 _e256 = c_37;
    metal::float3 _e257 = c_37;
    metal::float4 _e263 = f.inks.inner[3];
    c_37 = metal::mix(_e256, metal::min((_e257 * 1.35) + (0.16 * _e263.xyz), metal::float3(1.0)), (metal::smoothstep(0.79, 0.9, open_5) * metal::mix(0.35, 0.9, reach_4)) * (1.0 - (0.5 * _e15.wood)));
    metal::float3 _e285 = c_37;
    float _e287 = strokes(xz_10, 1.0, f, shadeT, held);
    float _e289 = strokes(xz_10, 0.45, f, shadeT, held);
    c_37 = _e285 * (0.86 + ((0.28 * metal::mix(_e287, _e289, 0.5)) * (1.0 - (0.5 * _e15.snow))));
    metal::float3 _e303 = c_37;
    c_37 = _e303 * metal::pow(metal::float3(metal::min(_e156, 1.0)), metal::mix(metal::float3(1.25, 1.0, 0.72), metal::float3(0.7, 0.5, 0.3), _e15.snow));
    metal::float3 _e319 = c_37;
    metal::float4 _e322 = f.water;
    metal::float2 _e332 = noise(metal::float3(xz_10.x * 0.35, 0.4, xz_10.y * 1.1), noiseT, tiled);
    return metal::mix(_e319, _e322.xyz * (0.86 + (0.34 * _e332.x)), _e15.water);
}

Mark mark(
    metal::int2 id,
    int key,
    float long_,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> shadeT,
    metal::texture3d<float, metal::access::sample> noiseT,
    metal::texture2d<float, metal::access::sample> colourT,
    metal::texture2d<float, metal::access::sample> lightT,
    metal::sampler held,
    metal::sampler tiled
) {
    metal::float2 way = {};
    metal::float3 own_7 = {};
    metal::float4 _e3 = die(id, key);
    metal::float4 _e6 = die(id, as_type<int>(as_type<uint>(key) + as_type<uint>(1000)));
    metal::float2 xz_14 = ((static_cast<metal::float2>(id) + _e3.xy) * long_) * 0.6;
    metal::float4 _e13 = shade(xz_14, f, shadeT, held);
    metal::float4 _e16 = f.ground;
    metal::float2 uv_12 = ((xz_14 / _e16.xy) * 0.5) + metal::float2(0.5);
    metal::float4 sort = lightT.sample(held, uv_12, metal::level(0.0));
    float _e31 = f.clouds.w;
    float piste = ((_e31 * sort.w) * (1.0 - sort.x)) * (1.0 - sort.z);
    metal::float2 _e46 = noise(metal::float3(xz_14 * 0.35, 0.9), noiseT, tiled);
    float hand = _e46.x * 12.0;
    float steep_1 = metal::length(_e13.zw);
    metal::float2 fall_1 = metal::mix(_e13.zw, metal::float2(-(_e13.w), _e13.z), (metal::smoothstep(0.5, 0.8, sort.w) * 0.8) * (1.0 - piste));
    way = metal::normalize(metal::mix(metal::float2(metal::cos(hand), metal::sin(hand)), fall_1 / metal::float2(metal::max(steep_1, 0.001)), metal::mix(metal::smoothstep(0.12, 0.35, steep_1), 1.0, metal::step(0.5, piste) * metal::step(0.02, steep_1))) + metal::float2(0.001, 0.0));
    metal::float2 _e91 = way;
    way = metal::mix(_e91, metal::float2(1.0, 0.12), sort.z);
    float turn_3 = (_e3.z - 0.5) * metal::mix(metal::mix(1.5, 0.3, sort.z), 0.12, piste);
    float _e108 = way.x;
    float _e112 = way.y;
    float _e117 = way.x;
    float _e121 = way.y;
    way = metal::normalize(metal::float2((_e108 * metal::cos(turn_3)) - (_e112 * metal::sin(turn_3)), (_e117 * metal::sin(turn_3)) + (_e121 * metal::cos(turn_3))));
    float half_ = ((long_ * 0.5) * (0.7 + (0.75 * _e3.w))) * metal::mix(1.0, 1.9, piste);
    float thin = metal::mix(metal::mix(metal::mix(metal::mix(metal::mix(0.44, 0.72, sort.x), 0.36, sort.y), 0.3, sort.w), 0.2, sort.z), 0.13, piste) * (0.8 + (0.5 * _e6.w));
    metal::float4 _e172 = f.ground;
    metal::float2 near_2 = uv_12 + (((((_e6.yz - metal::float2(0.5)) * long_) * 0.14) * (1.0 - piste)) / _e172.xy);
    float _e183 = f.ground.x;
    metal::float4 _e196 = colourT.sample(held, near_2, metal::level(metal::clamp(metal::log2(((long_ * 0.22) / (2.0 * _e183)) * static_cast<float>(metal::uint2(colourT.get_width(), colourT.get_height()).x)), 0.0, 4.0)));
    own_7 = _e196.xyz;
    metal::float2 _e206 = noise(metal::float3(xz_14 * 0.5, 0.7), noiseT, tiled);
    float glint = (metal::step(0.93, _e6.y) * metal::smoothstep(0.45, 0.65, _e206.x)) * sort.z;
    metal::float3 _e214 = own_7;
    metal::float4 _e218 = f.inks.inner[3];
    own_7 = metal::mix(_e214, _e218.xyz, 0.35 * glint);
    float _e226 = f.style.z;
    float vary = ((_e226 * (1.0 - (0.45 * sort.w))) * (1.0 - (0.7 * sort.z))) * (1.0 - (0.7 * piste));
    metal::float2 _e244 = way;
    metal::float3 _e246 = own_7;
    metal::float3 _e257 = varied(_e246, metal::float3(_e6.xy, (_e6.z * (1.0 - piste)) * (1.0 - sort.z)), vary, f);
    return Mark {xz_14, _e244 * half_, thin, {}, _e257, (_e3.z * 61.0) + (_e3.w * 17.0), (piste > 0.5) ? 1.0 : 0.0};
}

metal::float3 raised(
    metal::float3 c_38,
    metal::float2 q_5,
    float hair
) {
    return metal::min(c_38 * ((1.0 + ((hair - 0.5) * 0.44)) + ((metal::smoothstep(0.35, 0.8, metal::abs(q_5.y)) * metal::sign(q_5.y)) * 0.09)), metal::float3(1.0));
}

float kept(
    metal::float2 xz_11,
    float side_9,
    constant Frame& f,
    metal::texture2d<float, metal::access::sample> lightT,
    metal::sampler held
) {
    float _e5 = f.clouds.w;
    if (_e5 < 0.5) {
        return 1.0;
    }
    metal::float4 _e13 = f.ground;
    metal::float4 sort_1 = lightT.sample(held, ((xz_11 / _e13.xy) * 0.5) + metal::float2(0.5), metal::level(0.0));
    return metal::step(metal::abs(((sort_1.w * (1.0 - sort_1.x)) * (1.0 - sort_1.z)) - side_9), 0.5);
}

uint naga_mod(uint lhs, uint rhs) {
    return lhs % metal::select(rhs, 1u, rhs == 0u);
}

metal::float2 square(
    uint i_15
) {
    return type_17 {{metal::float2(-1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[naga_mod(i_15, 6u)];
}

Dab nowhere(
) {
    return Dab {metal::float4(0.0, 0.0, -2.0, 1.0), metal::float3(0.0), metal::float2(0.0), {}, metal::float3(0.0), 0.0, 0.0};
}

float lumps(
    metal::float3 p_24,
    float times,
    constant Frame& f
) {
    float _e5 = f.size.z;
    float k_12 = metal::log2(times / _e5);
    float a_29 = metal::exp2(metal::floor(k_12));
    metal::float2 q_15 = p_24.xz + (p_24.y * metal::float2(0.3, 0.7));
    float _e18 = grain(q_15 * a_29);
    float _e25 = grain(((q_15 * a_29) * 2.0) + metal::float2(7.0));
    return metal::mix(_e18, _e25, metal::smoothstep(0.0, 1.0, metal::fract(k_12)));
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
    metal::float2 uv_13 = metal::float2(static_cast<float>((i << 1u) & 2u), static_cast<float>(i & 2u));
    const auto _tmp = Whole {metal::float4((uv_13.x * 2.0) - 1.0, 1.0 - (uv_13.y * 2.0), 1.0, 1.0), uv_13};
    return whole_vOutput { _tmp.at, _tmp.uv };
}


struct bake_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct bake_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 light [[color(1)]];
};
fragment bake_fOutput bake_f(
  bake_fInput varyings_1 [[stage_in]]
, metal::float4 at_6 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> moreT [[texture(11)]]
, metal::texture2d<float, metal::access::sample> tintT [[texture(14)]]
, metal::texture2d<float, metal::access::sample> openT [[texture(15)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v = { at_6, varyings_1.uv_9 };
    metal::float3 n = {};
    metal::float3 a = {};
    metal::float3 rock = {};
    metal::float4 _e9 = f.ground;
    metal::float2 xz_15 = ((v.uv * 2.0) - metal::float2(1.0)) * _e9.xy;
    metal::float4 _e12 = shade(xz_15, f, shadeT, held);
    n = metal::float3(_e12.z, metal::sqrt(metal::max(0.0, (1.0 - (_e12.z * _e12.z)) - (_e12.w * _e12.w))), _e12.w);
    float _e31 = rough(xz_15 * 9.0);
    float _e37 = rough((xz_15 * 9.0) + metal::float2(40.0));
    metal::float2 jitter = (metal::float2(_e31, _e37) - metal::float2(0.5)) * 0.008;
    metal::float4 m_3 = coverT.sample(held, v.uv + jitter, metal::level(0.0));
    float water = metal::smoothstep(0.4, 0.6, m_3.z);
    float wood_2 = m_3.x * (1.0 - water);
    float _e60 = rough(xz_15 * 1.6);
    float _e63 = rough(xz_15 * 14.0);
    float _e68 = rough(xz_15 * metal::float2(70.0, 55.0));
    metal::float4 _e74 = moreT.sample(held, v.uv + jitter, metal::level(0.0));
    metal::float4 more_2 = _e74 * (1.0 - water);
    metal::float4 _e79 = measured(v.uv, tintT, held);
    metal::float4 _e82 = f.grassA;
    metal::float4 _e86 = f.grassB;
    metal::float3 open_6 = metal::mix(_e82.xyz, _e86.xyz, metal::smoothstep(0.3, 0.75, (_e60 * 0.6) + (_e63 * 0.4)));
    float _e107 = f.earth.y;
    a = metal::mix(open_6, _e79.xyz * (0.86 + (0.28 * _e63)), _e79.w * _e107) * (0.82 + (0.36 * _e68));
    metal::float3 _e116 = a;
    metal::float4 _e119 = f.scrubA;
    metal::float4 _e123 = f.scrubB;
    float _e146 = f.earth.y;
    a = metal::mix(_e116, metal::mix(_e119.xyz, _e123.xyz, _e63) * (0.78 + (0.44 * _e68)), (metal::smoothstep(0.25, 0.6, more_2.y) * (0.55 + (0.45 * metal::smoothstep(0.35, 0.6, _e63)))) * (1.0 - (0.45 * _e146)));
    metal::float3 _e153 = a;
    metal::float4 _e156 = f.lawn;
    a = metal::mix(_e153, _e156.xyz * (0.8 + (0.4 * _e63)), metal::smoothstep(0.3, 0.6, more_2.w) * 0.85);
    float town_1 = metal::smoothstep(0.15, 0.6, more_2.z);
    metal::float3 _e174 = a;
    metal::float4 _e177 = f.paving;
    a = metal::mix(_e174, _e177.xyz * (0.9 + (0.2 * _e63)), town_1 * (1.0 - (0.8 * metal::smoothstep(0.3, 0.6, more_2.w))));
    metal::float3 _e194 = a;
    metal::float4 _e197 = f.forestA;
    metal::float4 _e201 = f.forestB;
    a = metal::mix(_e194, metal::mix(_e197.xyz, _e201.xyz, _e63) * (0.85 + (0.3 * _e68)), metal::smoothstep(0.25, 0.6, wood_2));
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
    float _e291 = grain(xz_15 * 190.0);
    float _e296 = grain(xz_15 * 410.0);
    float stones = (_e291 * 0.6) + (_e296 * 0.4);
    metal::float3 _e300 = rock;
    float _e304 = f.earth.w;
    rock = _e300 * (1.0 + ((_e304 * (metal::smoothstep(0.3, 0.7, stones) - 0.5)) * 0.7));
    float _e317 = n.y;
    float steep_2 = metal::smoothstep(0.7, 0.5, _e317 + ((_e63 - 0.5) * 0.22)) * (1.0 - town_1);
    metal::float3 _e329 = a;
    metal::float3 _e330 = rock;
    a = metal::mix(_e329, _e330, metal::clamp(metal::max(steep_2 * (1.0 - (0.6 * wood_2)), (m_3.y * 0.85) * (1.0 - town_1)), 0.0, 1.0));
    float sand = metal::smoothstep(0.3, 0.65, more_2.x) * (1.0 - steep_2);
    float wave = ((metal::dot(xz_15, metal::float2(0.86, 0.5)) * 105.0) + ((_e60 - 0.5) * 34.0)) + ((_e63 - 0.5) * 5.0);
    float _e375 = rough((xz_15 * 2.6) + metal::float2(9.0));
    float blown = metal::smoothstep(0.3, 0.55, _e375);
    metal::float3 _e379 = a;
    metal::float4 _e382 = f.sandA;
    metal::float4 _e386 = f.sandB;
    float _e396 = f.earth.x;
    a = metal::mix(_e379, (metal::mix(metal::mix(_e382.xyz, _e386.xyz, _e60), _e79.xyz * 1.06, _e79.w * _e396) * (0.94 + (0.12 * _e68))) * (1.0 + ((0.07 * metal::sin(wave)) * blown)), sand);
    float _e415 = f.clouds.w;
    float _e422 = n.y;
    float _e440 = f.clouds.w;
    float snow_2 = (metal::max(_e415, metal::smoothstep(0.4, 0.6, m_3.w)) * metal::smoothstep(0.34, 0.56, _e422 + ((_e63 - 0.5) * 0.25))) * (1.0 - (wood_2 * metal::mix(0.35 * metal::smoothstep(0.45, 0.7, _e68), 0.9, _e440)));
    metal::float3 _e447 = a;
    float _e455 = f.clouds.w;
    a = metal::mix(_e447, metal::float3(0.035, 0.085, 0.085), (_e455 * metal::smoothstep(0.25, 0.75, wood_2)) * 0.85);
    metal::float3 _e463 = a;
    float _e475 = f.clouds.w;
    a = metal::mix(_e463, metal::mix(metal::float3(0.84, 0.89, 0.97), metal::float3(0.95, 0.97, 1.0), _e475), snow_2);
    metal::float3 _e478 = a;
    metal::float4 _e481 = f.water;
    a = metal::mix(_e478, _e481.xyz * (0.9 + (0.2 * _e68)), water);
    float _e495 = rough((xz_15 + metal::float2(0.004, 0.0)) * 22.0);
    float _e501 = rough((xz_15 - metal::float2(0.004, 0.0)) * 22.0);
    float _e508 = rough((xz_15 + metal::float2(0.0, 0.004)) * 22.0);
    float _e514 = rough((xz_15 - metal::float2(0.0, 0.004)) * 22.0);
    metal::float3 bump = metal::float3(_e495 - _e501, 0.0, _e508 - _e514);
    metal::float3 _e518 = n;
    n = metal::normalize((_e518 - ((bump * metal::mix(1.0, 0.4, metal::max(snow_2, sand))) * (1.0 - water))) - ((((metal::float3(0.86, 0.0, 0.5) * metal::cos(wave)) * blown) * 0.16) * sand));
    float _e546 = lit(metal::float3(xz_15.x, _e12.y + 0.012, xz_15.y), f, shadeT, held);
    metal::float3 _e547 = n;
    float _e548 = facing(_e547, f);
    float _e553 = f.paint.y;
    float sun_3 = metal::mix(0.45, _e548 * _e546, _e553);
    bool _e556 = isInk(f);
    if (_e556) {
        metal::float3 _e557 = a;
        float _e561 = strokes(xz_15, 1.0, f, shadeT, held);
        float _e563 = strokes(xz_15, 2.3, f, shadeT, held);
        const auto _tmp_1 = Baked {metal::float4(_e557, 1.0), metal::float4(_e561, _e563, 0.0, 1.0)};
        return bake_fOutput { _tmp_1.colour, _tmp_1.light };
    }
    bool _e568 = isPaper(f);
    if (_e568) {
        metal::float3 _e569 = a;
        float _e572 = high(xz_15, f, shadeT, held);
        float _e575 = deepest(f);
        metal::float4 _e581 = coverT.sample(held, v.uv, metal::level(0.0));
        const auto _tmp_2 = Baked {metal::float4(_e569, 1.0), metal::float4((_e572 + 0.2) / _e575, _e581.x, 0.0, 1.0)};
        return bake_fOutput { _tmp_2.colour, _tmp_2.light };
    }
    metal::float3 _e587 = a;
    metal::float2 _e590 = corner_1(xz_15, f);
    metal::float4 _e592 = openT.sample(held, _e590, metal::level(0.0));
    float _e596 = n.y;
    const auto _tmp_3 = Baked {metal::float4(_e587, _e592.x), metal::float4(sun_3, (_e596 * 0.5) + 0.5, 0.0, 1.0)};
    return bake_fOutput { _tmp_3.colour, _tmp_3.light };
}


struct sky_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct sky_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment sky_fOutput sky_f(
  sky_fInput varyings_2 [[stage_in]]
, metal::float4 at_7 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_1 = { at_7, varyings_2.uv_9 };
    metal::float3 c = {};
    float veil = {};
    bool local = {};
    metal::float3 _e2 = ray(v_1.uv, f);
    bool _e3 = isStyled(f);
    if (_e3) {
        metal::float3 _e5 = backdrop(_e2, v_1.uv, f, noiseT, tiled);
        const auto _tmp_4 = Solid {metal::float4(_e5, 1.0), metal::float4(0.0)};
        return sky_fOutput { _tmp_4.colour, _tmp_4.near };
    }
    float _e11 = above(f);
    metal::float3 d_6 = metal::normalize(metal::float3(_e2.x, _e2.y + ((_e11 * 0.8) * metal::pow(1.0 - v_1.uv.y, 1.4)), _e2.z));
    metal::float4 _e29 = f.back0_;
    c = _e29.xyz;
    metal::float3 _e32 = c;
    metal::float4 _e35 = f.back1_;
    float _e40 = f.back0_.w;
    float _e44 = f.back1_.w;
    c = metal::mix(_e32, _e35.xyz, metal::smoothstep(_e40, _e44, d_6.y));
    metal::float3 _e48 = c;
    metal::float4 _e51 = f.back2_;
    float _e56 = f.back1_.w;
    float _e60 = f.back2_.w;
    c = metal::mix(_e48, _e51.xyz, metal::smoothstep(_e56, _e60, d_6.y));
    metal::float3 _e64 = c;
    metal::float4 _e67 = f.back3_;
    float _e72 = f.back2_.w;
    float _e76 = f.back3_.w;
    c = metal::mix(_e64, _e67.xyz, metal::smoothstep(_e72, _e76, d_6.y));
    metal::float3 _e80 = c;
    metal::float4 _e83 = f.back4_;
    float _e88 = f.back3_.w;
    float _e92 = f.back4_.w;
    c = metal::mix(_e80, _e83.xyz, metal::smoothstep(_e88, _e92, d_6.y));
    metal::float3 _e96 = c;
    metal::float4 _e99 = f.back5_;
    float _e104 = f.back4_.w;
    float _e108 = f.back5_.w;
    c = metal::mix(_e96, _e99.xyz, metal::smoothstep(_e104, _e108, d_6.y));
    metal::float3 _e112 = c;
    metal::float4 _e115 = f.back6_;
    float _e120 = f.back5_.w;
    float _e124 = f.back6_.w;
    c = metal::mix(_e112, _e115.xyz, metal::smoothstep(_e120, _e124, d_6.y));
    metal::float3 _e128 = c;
    metal::float4 _e131 = f.back7_;
    float _e136 = f.back6_.w;
    float _e140 = f.back7_.w;
    c = metal::mix(_e128, _e131.xyz, metal::smoothstep(_e136, _e140, d_6.y));
    metal::float4 _e146 = f.disc;
    float g_1 = metal::max(0.0, metal::dot(d_6, _e146.xyz));
    metal::float3 _e151 = c;
    metal::float4 _e154 = f.sunC;
    c = _e151 + (_e154.xyz * ((((0.05 * metal::pow(g_1, 8.0)) + (0.22 * metal::pow(g_1, 70.0))) + (0.35 * metal::pow(g_1, 900.0))) + (1.4 * metal::smoothstep(0.9992, 0.9995, g_1))));
    float _e191 = f.eye.w;
    metal::float2 q_16 = ((d_6.xz / metal::float2(metal::max(0.05, d_6.y + 0.16))) * 0.1) + metal::float2(_e191 * 0.002, 0.0);
    metal::float2 _e203 = noise(metal::float3(q_16.x, 0.3, q_16.y * 2.2), noiseT, tiled);
    metal::float2 _e215 = noise(metal::float3(q_16.x * 3.1, 0.6, q_16.y * 6.0), noiseT, tiled);
    veil = (_e203.x * 0.6) + (_e215.y * 0.4);
    float _e221 = veil;
    veil = (metal::smoothstep(0.44, 0.62, _e221) * metal::smoothstep(-0.1, 0.04, d_6.y)) * metal::smoothstep(0.75, 0.15, d_6.y);
    metal::float2 _e249 = noise(metal::float3(q_16.x * 3.1, 0.6, (q_16.y * 6.0) + 0.1), noiseT, tiled);
    float warm_4 = metal::smoothstep(0.0, 0.9, (metal::pow(g_1, 5.0) * 0.8) + (0.35 * _e249.y));
    metal::float3 _e257 = c;
    metal::float3 _e258 = c;
    metal::float4 _e266 = f.sunC;
    float _e274 = veil;
    c = metal::mix(_e257, metal::mix(_e258 * metal::float3(0.72, 0.62, 0.7), _e266.xyz * metal::float3(1.0, 0.82, 0.72), warm_4), _e274 * 0.75);
    if (_e11 > 0.0) {
        float _e285 = f.paint.x;
        local = _e285 < 2.0;
    } else {
        local = false;
    }
    bool _e289 = local;
    if (_e289) {
        metal::float3 _e290 = c;
        c = _e290 * metal::mix(metal::float3(1.0), metal::float3(0.3, 0.3, 0.46), _e11 * metal::smoothstep(-0.15, -0.85, d_6.y));
        if (_e2.y < 0.0) {
            metal::float4 _e309 = f.eye;
            float _e314 = f.eye.y;
            metal::float3 p_30 = _e309.xyz + (_e2 * (-(_e314) / _e2.y));
            metal::float4 _e324 = f.disc;
            float sunward = (metal::dot(metal::normalize(p_30.xz), metal::normalize(_e324.xz)) * 0.5) + 0.5;
            metal::float3 _e332 = c;
            metal::float4 _e335 = f.sunC;
            float _e349 = rim(p_30.xz, f);
            c = _e332 + ((((_e335.xyz * metal::float3(1.0, 0.62, 0.5)) * _e11) * metal::mix(0.05, 0.42, sunward * sunward)) * metal::exp(-(metal::max(0.0, _e349 - 0.94)) * 5.0));
        }
    }
    metal::float3 _e360 = c;
    const auto _tmp_5 = Solid {metal::float4(_e360, 1.0), metal::float4(0.0)};
    return sky_fOutput { _tmp_5.colour, _tmp_5.near };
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
    const auto _tmp_6 = Ground {_e3 * metal::float4(p, 1.0), p};
    return ground_vOutput { _tmp_6.at, _tmp_6.p };
}


struct ground_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
};
struct ground_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment ground_fOutput ground_f(
  ground_fInput varyings_4 [[stage_in]]
, metal::float4 at_8 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> colourT [[texture(4)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::texture2d<float, metal::access::sample> moreT [[texture(11)]]
, metal::texture2d<float, metal::access::sample> feetT [[texture(16)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Ground v_2 = { at_8, varyings_4.p_25 };
    metal::float3 a_1 = {};
    metal::float3 c_1 = {};
    bool local_1 = {};
    bool _e1 = isStyled(f);
    if (_e1) {
        Solid _e3 = land(v_2.p, f, shadeT, noiseT, coverT, colourT, lightT, moreT, feetT, held, tiled);
        const auto _tmp_7 = _e3;
        return ground_fOutput { _tmp_7.colour, _tmp_7.near };
    }
    metal::float4 _e8 = f.ground;
    metal::float2 uv_14 = ((v_2.p.xz / _e8.xy) * 0.5) + metal::float2(0.5);
    metal::float4 own_8 = colourT.sample(held, uv_14);
    a_1 = own_8.xyz;
    metal::float4 _e23 = lightT.sample(held, uv_14);
    metal::float2 l_5 = _e23.xy;
    metal::float4 _e37 = noiseT.sample(tiled, metal::float3(v_2.p.x * 5.3, 0.21, v_2.p.z * 5.3));
    metal::float4 _e51 = noiseT.sample(tiled, metal::float3(v_2.p.z * 9.7, 0.63, v_2.p.x * 9.7));
    float fine = _e37.y + _e51.y;
    metal::float3 _e54 = a_1;
    a_1 = _e54 * (0.74 + (0.36 * fine));
    float _e65 = f.ground.w;
    float _e70 = f.paint.z;
    float metres = (v_2.p.y / _e65) + _e70;
    float _e72 = metal::fwidth(metres);
    float slope = _e72 / 20.0;
    metal::float2 q_17 = metal::abs(metal::fract(metal::float2(metres / 20.0, metres / 100.0) - metal::float2(0.5)) - metal::float2(0.5));
    float minor = 1.0 - metal::smoothstep(0.0, 1.3, q_17.x / metal::max(slope, 0.00001));
    float major = 1.0 - metal::smoothstep(0.0, 1.6, q_17.y / metal::max(slope * 0.2, 0.00001));
    metal::float3 _e108 = a_1;
    float _e112 = f.paint.x;
    a_1 = _e108 * (1.0 - (_e112 * metal::max((minor * 0.16) * metal::smoothstep(0.35, 0.1, slope), (major * 0.34) * metal::smoothstep(1.6, 0.4, slope))));
    float _e132 = under(v_2.p, f, noiseT, tiled);
    float sun_4 = l_5.x * _e132;
    metal::float4 _e137 = feetT.sample(held, uv_14);
    float _e140 = depth(own_8.w, _e137.x, own_8.xyz);
    metal::float3 cool_2 = metal::pow(metal::float3(_e140), metal::float3(1.12, 1.0, 0.84));
    metal::float3 _e147 = a_1;
    metal::float4 _e150 = f.sunC;
    float _e155 = f.sun.w;
    metal::float3 _e164 = around(l_5.y, f);
    metal::float3 _e168 = tone(_e147 * ((((_e150.xyz * _e155) * sun_4) * metal::mix(metal::float3(1.0), cool_2, 0.65)) + (_e164 * cool_2)), f);
    c_1 = _e168;
    metal::float4 _e173 = coverT.sample(held, uv_14, metal::level(0.0));
    float wet_1 = metal::smoothstep(0.35, 0.65, _e173.z);
    if (wet_1 > 0.0) {
        float _e185 = f.paint.x;
        local_1 = _e185 < 2.0;
    } else {
        local_1 = false;
    }
    bool _e189 = local_1;
    if (_e189) {
        metal::float3 _e190 = c_1;
        metal::float3 _e192 = lake(v_2.p, uv_14, sun_4, f, noiseT, coverT, held, tiled);
        c_1 = metal::mix(_e190, _e192, wet_1);
    }
    metal::float3 _e194 = c_1;
    float _e197 = rim(v_2.p.xz, f);
    Solid _e204 = solid(_e194, 1.0 - metal::smoothstep(0.89, 0.995, _e197), v_2.p, f);
    const auto _tmp_8 = _e204;
    return ground_fOutput { _tmp_8.colour, _tmp_8.near };
}

uint naga_f2u32(float value) {
    return static_cast<uint>(metal::clamp(value, 0.0, 4294967000.0));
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
        float tall_1 = upper ? _e52 : _e48;
        float _e57 = f.plantB.x;
        low = upper ? _e57 : 0.0;
        float _e60 = wide;
        lean = (_e60 / tall_1) + 0.3;
        float _e64 = low;
        float _e65 = low;
        uint _e67 = corner;
        y = (_e67 == 2u) ? (_e65 + tall_1) : _e64;
        uint _e77 = corner;
        open = (_e77 == 2u) ? (upper ? 1.8 : 1.58) : (upper ? 1.04 : 0.55);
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
            uint k_13 = naga_mod(i_1, 6u);
            if (!((k_13 == 2u))) {
                local_2 = k_13 == 4u;
            } else {
                local_2 = true;
            }
            bool _e111 = local_2;
            if (!(_e111)) {
                local_3 = k_13 == 5u;
            } else {
                local_3 = true;
            }
            bool above_1 = local_3;
            if (!((k_13 == 1u))) {
                local_4 = k_13 == 3u;
            } else {
                local_4 = true;
            }
            bool _e129 = local_4;
            if (!(_e129)) {
                local_5 = k_13 == 4u;
            } else {
                local_5 = true;
            }
            bool _e136 = local_5;
            corner = _e136 ? 1u : 0u;
            wide = above_1 ? form.y : form.x;
            y = above_1 ? form.z : 0.0;
            lean = above_1 ? 0.8 : 0.25;
            open = above_1 ? 1.5 : 0.55;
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
            open = (_e174 == 2u) ? 1.74 : 1.5;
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
    float _e212 = open;
    float _e216 = f.clouds.w;
    open = _e212 * (1.0 - (0.18 * _e216));
    uint _e222 = corner;
    if (_e222 == 2u) {
        float _e227 = wide;
        local_6 = _e227 == 0.0;
    } else {
        local_6 = false;
    }
    bool tip = local_6;
    float _e234 = rim(place.xz, f);
    bool _e240 = isStyled(f);
    float size_1 = place.w * (_e240 ? 1.0 : (1.0 - metal::smoothstep(0.88, 0.96, _e234)));
    uint _e244 = side;
    uint _e247 = corner;
    float turn_4 = (static_cast<float>(_e244 + ((_e247 == 1u) ? 1u : 0u)) * 1.0471976) + kind.x;
    metal::float2 out = metal::float2(metal::cos(turn_4), -(metal::sin(turn_4)));
    float _e261 = wide;
    float _e263 = y;
    metal::float3 local_33 = metal::float3(out * _e261, _e263).xzy;
    float _e274 = f.shapes.inner[metal::max(shape_1, 1u) - 1u].w;
    float _e278 = f.plantB.x;
    float _e282 = f.plantA.w;
    float _e287 = f.plantB.z;
    float _e295 = lowered(((shape_1 == 0u) ? ((_e278 + _e282) * _e287) : _e274) * place.w, kind.w, f);
    bool _e298 = isPaint(f);
    float less = _e298 ? (0.82 * _e295) : 1.0;
    metal::float3 _e303 = stretch;
    metal::float3 p_31 = place.xyz + (((local_33 * size_1) * _e303) * less);
    uint _e307 = side;
    float half_side = ((static_cast<float>(_e307) * 1.0471976) + 0.5235988) + kind.x;
    float _e320 = lean;
    metal::float3 n_18 = metal::normalize(metal::float3(tip ? metal::float2(metal::cos(half_side), -(metal::sin(half_side))) : out, _e320).xzy);
    metal::float4 _e331 = f.plants.inner[naga_f2u32(kind.y) & 7u];
    tint = _e331.xyz;
    if (shape_1 == 4u) {
        metal::float4 _e339 = f.ground;
        metal::float4 _e347 = measured(((place.xz / _e339.xy) * 0.5) + metal::float2(0.5), tintT, held);
        metal::float3 _e348 = tint;
        float _e356 = f.earth.x;
        tint = metal::mix(_e348, _e347.xyz * 0.92, _e347.w * _e356);
    }
    float _e362 = f.clouds.w;
    bool _e363 = isInk(f);
    float snow_3 = _e362 * (_e363 ? 0.0 : 1.0);
    float white = (snow_3 * 0.62) * metal::smoothstep(0.55, 1.05, (kind.z * 0.55) + (n_18.y * 0.7));
    metal::float3 _e381 = tint;
    metal::float3 _e382 = tint;
    tint = metal::mix(_e381, _e382 * metal::float3(0.42, 0.62, 0.86), snow_3);
    metal::float4 _e390 = shade(place.xz, f, shadeT, held);
    float up_15 = metal::sqrt(metal::max(0.0, (1.0 - (_e390.z * _e390.z)) - (_e390.w * _e390.w)));
    float _e406 = facing(metal::float3(_e390.z, up_15, _e390.w), f);
    float _e411 = facing(metal::float3(0.0, 1.0, 0.0), f);
    float _e419 = f.paint.y;
    float slope_1 = metal::mix(1.0, metal::clamp(_e406 / _e411, 0.62, 1.6), 0.75 * _e419);
    float _e425 = y;
    float _e436 = lit(place.xyz + metal::float3(0.0, ((_e425 * place.w) * 1.3) + 0.02, 0.0), f, shadeT, held);
    float reach_5 = metal::mix(0.18, 1.0, _e436);
    metal::float4x4 _e442 = f.clip;
    metal::float3 _e446 = tint;
    float _e453 = under(place.xyz, f, noiseT, tiled);
    metal::float3 _e455 = light(n_18, reach_5 * _e453, f);
    bool _e456 = isStyled(f);
    float _e460 = open;
    const auto _tmp_9 = Tree {_e442 * metal::float4(p_31, 1.0), p_31, metal::mix(_e446, metal::float3(0.88, 0.93, 1.0), white), _e455 * (_e456 ? 1.0 : slope_1), _e460};
    return tree_vOutput { _tmp_9.at, _tmp_9.p, _tmp_9.colour, _tmp_9.light, _tmp_9.open };
}


struct tree_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 colour_3 [[user(loc1), center_perspective]];
    metal::float3 light_1 [[user(loc2), center_perspective]];
    float open_3 [[user(loc3), center_perspective]];
};
struct tree_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment tree_fOutput tree_f(
  tree_fInput varyings_6 [[stage_in]]
, metal::float4 at_9 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Tree v_3 = { at_9, varyings_6.p_25, varyings_6.colour_3, varyings_6.light_1, varyings_6.open_3 };
    bool _e1 = isStyled(f);
    if (_e1) {
        Solid _e6 = stood(v_3.colour, v_3.light, v_3.open, v_3.p, f);
        const auto _tmp_10 = _e6;
        return tree_fOutput { _tmp_10.colour, _tmp_10.near };
    }
    metal::float3 _e15 = tone(v_3.colour * metal::max(v_3.light, metal::float3(0.8, 0.84, 0.98)), f);
    Solid _e20 = solid(_e15 * v_3.open, 1.0, v_3.p, f);
    const auto _tmp_11 = _e20;
    return tree_fOutput { _tmp_11.colour, _tmp_11.near };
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
    metal::float2 q_18 = type_17 {{metal::float2(-1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[naga_mod(i_2, 6u)];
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
    Foot _e68 = foot((place_1.xz - ((metal::normalize(_e58.xz) * r_1) * 0.3)) + (q_18 * r_1), q_18, 0.8, f);
    const auto _tmp_12 = _e68;
    return plant_foot_vOutput { _tmp_12.at, _tmp_12.q, _tmp_12.dark };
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
    float up_16 = metal::floor(a_2.w / 4096.0);
    float way_3 = metal::fmod(a_2.w, 512.0);
    float turn_5 = way_3 * 0.024543693;
    metal::float2 out_1 = (way_3 > 255.5) ? metal::float2(0.0) : metal::float2(metal::cos(turn_5), metal::sin(turn_5));
    Foot _e29 = foot(a_2.xz + ((out_1 * 0.04) * up_16), metal::float2(0.0), 0.75 * (1.0 - up_16), f);
    const auto _tmp_13 = _e29;
    return block_foot_vOutput { _tmp_13.at, _tmp_13.q, _tmp_13.dark };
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
    float up_17 = metal::smoothstep(0.0, 0.05, p_1.y - _e5.y);
    Foot _e23 = foot(p_1.xz + ((n_1.xz * 0.045) * up_17), metal::float2(0.0), 0.75 * (1.0 - up_17), f);
    const auto _tmp_14 = _e23;
    return lift_foot_vOutput { _tmp_14.at, _tmp_14.q, _tmp_14.dark };
}


struct foot_fInput {
    metal::float2 q_6 [[user(loc0), center_perspective]];
    float dark_2 [[user(loc1), center_perspective]];
};
struct foot_fOutput {
    metal::float4 member_10 [[color(0)]];
};
fragment foot_fOutput foot_f(
  foot_fInput varyings_10 [[stage_in]]
, metal::float4 at_10 [[position]]
) {
    const Foot v_4 = { at_10, varyings_10.q_6, varyings_10.dark_2 };
    float a_30 = metal::max(0.0, 1.0 - metal::dot(v_4.q, v_4.q));
    return foot_fOutput { metal::float4(0.0, 0.0, 0.0, (v_4.dark * a_30) * a_30) };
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
    const auto _tmp_15 = Lift {_e4, p_2, n_2, colour_1};
    return lift_vOutput { _tmp_15.at, _tmp_15.p, _tmp_15.n, _tmp_15.colour };
}


struct lift_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 n_10 [[user(loc1), center_perspective]];
    metal::float3 colour_3 [[user(loc2), center_perspective]];
};
struct lift_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment lift_fOutput lift_f(
  lift_fInput varyings_12 [[stage_in]]
, metal::float4 at_11 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Lift v_5 = { at_11, varyings_12.p_25, varyings_12.n_10, varyings_12.colour_3 };
    bool _e3 = ended(v_5.p.xz, f);
    if (_e3) {
        metal::discard_fragment();
    }
    bool _e4 = isStyled(f);
    if (_e4) {
        bool _e9 = isPaint(f);
        Solid _e14 = thing(v_5.colour, metal::normalize(v_5.n), 1.0, _e9 ? -1.0 : 0.0, v_5.p, f, shadeT, noiseT, held, tiled);
        const auto _tmp_16 = _e14;
        return lift_fOutput { _tmp_16.colour, _tmp_16.near };
    }
    float _e23 = lit(v_5.p + metal::float3(0.0, 0.02, 0.0), f, shadeT, held);
    float _e28 = under(v_5.p, f, noiseT, tiled);
    metal::float3 _e30 = light(metal::normalize(v_5.n), metal::mix(0.5, 1.0, _e23) * _e28, f);
    metal::float3 _e36 = tone(v_5.colour * metal::max(_e30, metal::float3(0.62)), f);
    Solid _e39 = solid(_e36, 1.0, v_5.p, f);
    const auto _tmp_17 = _e39;
    return lift_fOutput { _tmp_17.colour, _tmp_17.near };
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
    const auto _tmp_18 = _e8;
    return trail_edge_vOutput { _tmp_18.at, _tmp_18.p, _tmp_18.across, _tmp_18.faint };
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
    const auto _tmp_19 = _e6;
    return trail_vOutput { _tmp_19.at, _tmp_19.p, _tmp_19.across, _tmp_19.faint };
}


struct trail_edge_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct trail_edge_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment trail_edge_fOutput trail_edge_f(
  trail_edge_fInput varyings_15 [[stage_in]]
, metal::float4 at_12 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_6 = { at_12, varyings_15.p_25, varyings_15.across_1, varyings_15.faint };
    metal::float4 _e3 = f.trailEdge;
    Solid _e4 = worn(v_6, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_20 = _e4;
    return trail_edge_fOutput { _tmp_20.colour, _tmp_20.near };
}


struct trail_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct trail_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment trail_fOutput trail_f(
  trail_fInput varyings_16 [[stage_in]]
, metal::float4 at_13 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_7 = { at_13, varyings_16.p_25, varyings_16.across_1, varyings_16.faint };
    metal::float4 _e3 = f.trail;
    Solid _e4 = worn(v_7, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_21 = _e4;
    return trail_fOutput { _tmp_21.colour, _tmp_21.near };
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
    float pixel_2 = metal::distance(_e14, _e17.xyz) * _e23;
    s.faint = b_2.w * metal::smoothstep(0.35, 1.6, b_2.y / pixel_2);
    Strip _e33 = s;
    const auto _tmp_22 = _e33;
    return street_vOutput { _tmp_22.at, _tmp_22.p, _tmp_22.across, _tmp_22.faint };
}


struct street_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float faint [[user(loc2), center_perspective]];
};
struct street_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment street_fOutput street_f(
  street_fInput varyings_18 [[stage_in]]
, metal::float4 at_14 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Strip v_8 = { at_14, varyings_18.p_25, varyings_18.across_1, varyings_18.faint };
    metal::float4 _e3 = f.street;
    Solid _e4 = worn(v_8, _e3, f, shadeT, noiseT, held, tiled);
    const auto _tmp_23 = _e4;
    return street_fOutput { _tmp_23.colour, _tmp_23.near };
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
    Block _e1 = blocked(a_6, f, shadeT, held);
    const auto _tmp_24 = _e1;
    return block_vOutput { _tmp_24.at, _tmp_24.p, _tmp_24.up, _tmp_24.n, _tmp_24.tone };
}


struct block_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    float up_11 [[user(loc1), center_perspective]];
    metal::float3 n_10 [[user(loc2), flat]];
    float tone_1 [[user(loc3), flat]];
};
struct block_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment block_fOutput block_f(
  block_fInput varyings_20 [[stage_in]]
, metal::float4 at_15 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Block v_9 = { at_15, varyings_20.p_25, varyings_20.up_11, varyings_20.n_10, varyings_20.tone_1 };
    metal::float3 c_2 = {};
    metal::float3 shown = {};
    bool _e3 = ended(metal::float3(v_9.p).xz, f);
    if (_e3) {
        metal::discard_fragment();
    }
    float roof_1 = metal::step(0.5, v_9.n[1]);
    bool _e8 = isStyled(f);
    if (_e8) {
        Solid _e9 = house(v_9, roof_1, f, shadeT, noiseT, held, tiled);
        const auto _tmp_25 = _e9;
        return block_fOutput { _tmp_25.colour, _tmp_25.near };
    }
    metal::float4 _e13 = f.eye;
    float _e19 = f.size.w;
    float pixel_3 = metal::distance(v_9.p, _e13.xyz) * _e19;
    float far_6 = metal::smoothstep(0.004, 0.016, pixel_3);
    float tone_2 = metal::mix(v_9.tone / 7.0, 0.35, far_6 * 0.7);
    metal::float4 _e33 = f.wallA;
    metal::float4 _e37 = f.wallB;
    metal::float4 _e42 = f.roof;
    metal::float4 _e46 = f.wallB;
    c_2 = metal::mix(metal::mix(_e33.xyz, _e37.xyz, tone_2), metal::mix(_e42.xyz, _e46.xyz, 0.05 + (0.22 * tone_2)), roof_1);
    float _e60 = f.ground.w;
    float metres_1 = v_9.p[1] / _e60;
    float _e74 = f.ground.w;
    float along = metal::dot(metal::float3(v_9.p).xz, metal::float2(-(v_9.n[2]), v_9.n[0])) / _e74;
    metal::float2 grid_1 = metal::float2(along / 6.5, metres_1 / 6.0);
    float _e82 = metal::fwidth(grid_1.x);
    float _e84 = metal::fwidth(grid_1.y);
    float fine_1 = metal::max(_e82, _e84);
    metal::float2 q_19 = metal::abs(metal::fract(grid_1) - metal::float2(0.5));
    float glass_3 = (((1.0 - roof_1) * metal::smoothstep(0.34, 0.26, q_19.x)) * metal::smoothstep(0.3, 0.22, q_19.y)) * metal::smoothstep(0.55, 0.2, fine_1);
    metal::float3 _e107 = c_2;
    c_2 = _e107 * (1.0 - (0.22 * glass_3));
    metal::float3 _e113 = c_2;
    float _e121 = f.clouds.w;
    c_2 = metal::mix(_e113, metal::float3(0.9, 0.93, 0.99), _e121 * roof_1);
    float deep_1 = metal::mix(0.62, 1.0, metal::smoothstep(0.0, 0.9, v_9.up));
    metal::float4 _e133 = shade(metal::float3(v_9.p).xz, f, shadeT, held);
    metal::float3 lean_1 = metal::normalize(metal::float3(_e133.z * 1.6, 1.0, _e133.w * 1.6));
    metal::float3 n_19 = metal::normalize(metal::mix(v_9.n, lean_1, metal::max(roof_1, far_6 * 0.6)));
    float _e155 = lit(v_9.p + metal::float3(0.0, 0.02, 0.0), f, shadeT, held);
    float _e157 = under(v_9.p, f, noiseT, tiled);
    metal::float3 _e159 = light(n_19, _e155 * _e157, f);
    metal::float3 l_6 = _e159 * deep_1;
    metal::float3 _e161 = c_2;
    metal::float3 _e168 = tone(_e161 * metal::max(l_6, metal::float3(0.3, 0.28, 0.32)), f);
    shown = _e168;
    float _e174 = hash(metal::floor(grid_1) + metal::float2(v_9.tone));
    float _e181 = f.roof.w;
    float lamp = (metal::step(0.72, _e174) * glass_3) * _e181;
    metal::float3 _e183 = shown;
    shown = metal::mix(_e183, metal::float3(1.0, 0.72, 0.36), lamp);
    metal::float3 _e189 = shown;
    Solid _e192 = solid(_e189, 1.0, v_9.p, f);
    const auto _tmp_26 = _e192;
    return block_fOutput { _tmp_26.colour, _tmp_26.near };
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
    metal::float2 away_1 = (-(metal::normalize(_e4.xz)) * _e11) * 1.2;
    float _e27 = f.ahead.w;
    float _e34 = f.size.z;
    metal::float2 xz_16 = (a_7.xy + away_1) + ((a_7.zw * ((b_3.x * 2.6) + ((b_3.w * 2.0) * _e27))) * _e34);
    metal::float4 _e38 = shade(xz_16, f, shadeT, held);
    metal::float3 p_32 = metal::float3(xz_16.x, _e38.y + 0.002, xz_16.y);
    metal::float4 _e45 = closer(p_32, 0.03, f);
    const auto _tmp_27 = Dark {_e45, p_32, b_3.x, b_3.z};
    return touch_vOutput { _tmp_27.at, _tmp_27.p, _tmp_27.across, _tmp_27.along };
}


struct touch_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    float across_1 [[user(loc1), center_perspective]];
    float along [[user(loc2), center_perspective]];
};
struct touch_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment touch_fOutput touch_f(
  touch_fInput varyings_22 [[stage_in]]
, metal::float4 at_16 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Dark v_10 = { at_16, varyings_22.p_25, varyings_22.across_1, varyings_22.along };
    float _e5 = f.head.w;
    if (v_10.along > _e5) {
        metal::discard_fragment();
    }
    float a_31 = 1.0 - (v_10.across * v_10.across);
    bool _e12 = isStyled(f);
    if (_e12) {
        Solid _e21 = solid(metal::float3(0.1, 0.09, 0.12), (0.5 * a_31) * a_31, v_10.p, f);
        const auto _tmp_28 = _e21;
        return touch_fOutput { _tmp_28.colour, _tmp_28.near };
    }
    Solid _e29 = solid(metal::float3(0.03, 0.02, 0.03), 0.6 * a_31, v_10.p, f);
    const auto _tmp_29 = _e29;
    return touch_fOutput { _tmp_29.colour, _tmp_29.near };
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
    metal::float3 p_33 = metal::float3(a_8.x, b_4.x, a_8.y);
    uint i_21 = naga_f2u32(b_4.y + 0.5);
    float s_6 = f.names.inner[naga_div(i_21, 4u)][naga_mod(i_21, 4u)];
    metal::float4 _e25 = closer(p_33, 0.12, f);
    metal::float4 at_17 = (s_6 > 0.0) ? _e25 : metal::float4(0.0, 0.0, -2.0, 1.0);
    const auto _tmp_30 = Letter {at_17, p_33, a_8.zw, s_6};
    return letter_vOutput { _tmp_30.at, _tmp_30.p, _tmp_30.uv, _tmp_30.strength };
}


struct letter_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float2 uv_9 [[user(loc1), center_perspective]];
    float strength [[user(loc2), center_perspective]];
};
struct letter_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment letter_fOutput letter_f(
  letter_fInput varyings_24 [[stage_in]]
, metal::float4 at_18 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Letter v_11 = { at_18, varyings_24.p_25, varyings_24.uv_9, varyings_24.strength };
    metal::float4 _e4 = wordsT.sample(held, v_11.uv);
    metal::float2 w_1 = _e4.xy;
    float _e16 = lit(v_11.p + metal::float3(0.0, 0.012, 0.0), f, shadeT, held);
    float _e18 = under(v_11.p, f, noiseT, tiled);
    metal::float3 _e20 = light(metal::float3(0.0, 1.0, 0.0), _e16 * _e18, f);
    float _e26 = f.nameEdge.w;
    float a_32 = metal::max(w_1.x, w_1.y * _e26);
    bool _e29 = isStyled(f);
    if (_e29) {
        metal::float4 _e32 = f.nameEdge;
        metal::float4 _e36 = f.nameInk;
        Solid _e43 = crisp(metal::mix(_e32.xyz, _e36.xyz, w_1.x), a_32 * v_11.strength, v_11.p, f);
        const auto _tmp_31 = _e43;
        return letter_fOutput { _tmp_31.colour, _tmp_31.near };
    }
    metal::float4 _e46 = f.nameEdge;
    metal::float4 _e50 = f.nameInk;
    metal::float3 _e57 = painted(metal::mix(_e46.xyz, _e50.xyz, w_1.x), metal::min(_e20, metal::float3(1.3)), f);
    Solid _e61 = solid(_e57, a_32 * v_11.strength, v_11.p, f);
    const auto _tmp_32 = _e61;
    return letter_fOutput { _tmp_32.colour, _tmp_32.near };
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
    const auto _tmp_33 = _e6;
    return line_vOutput { _tmp_33.at, _tmp_33.p, _tmp_33.n, _tmp_33.colour, _tmp_33.along, _tmp_33.seen };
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
    metal::float3 edge_4 = (i_3 == 1u) ? _e11.xyz : _e7.xyz;
    Line _e24 = band(a_10, side_2, up_1, metal::float4(edge_4, c_4.w), (i_3 == 1u) ? 1.5 : 1.85, 0.24, f, shadeT, held);
    const auto _tmp_34 = _e24;
    return line_edge_vOutput { _tmp_34.at, _tmp_34.p, _tmp_34.n, _tmp_34.colour, _tmp_34.along, _tmp_34.seen };
}


struct line_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 n_10 [[user(loc1), center_perspective]];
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
, metal::float4 at_19 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Line v_12 = { at_19, varyings_27.p_25, varyings_27.n_10, varyings_27.colour_3, varyings_27.along, varyings_27.seen_1 };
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
    metal::float3 n_20 = metal::normalize(v_12.n);
    float _e23 = lit(v_12.p + metal::float3(0.0, 0.03, 0.0), f, shadeT, held);
    float _e28 = under(v_12.p, f, noiseT, tiled);
    metal::float3 _e30 = light(n_20, metal::mix(0.55, 1.0, _e23) * _e28, f);
    float _e34 = f.head.w;
    float _e40 = f.head.w;
    float _e46 = f.head.w;
    float head = metal::smoothstep(_e34 - 0.012, _e40, v_12.along) * metal::step(_e46, 0.999);
    bool _e50 = isStyled(f);
    if (_e50) {
        metal::float3 _e52 = run(v_12.colour, n_20, f);
        Solid _e60 = crisp(metal::mix(_e52, metal::float3(1.0), head * 0.6), 1.0, v_12.p, f);
        const auto _tmp_35 = _e60;
        return line_fOutput { _tmp_35.colour, _tmp_35.near };
    }
    metal::float3 _e78 = tone((v_12.colour * metal::max(_e30 * 0.75, metal::float3(0.8))) + ((v_12.colour * 0.75) * (0.6 + (0.4 * n_20.y))), f);
    c_5 = _e78;
    metal::float3 _e80 = c_5;
    c_5 = _e80 * metal::mix(0.66, 1.03, metal::smoothstep(0.0, 0.75, n_20.y));
    metal::float3 _e89 = c_5;
    float _e99 = f.sun.x;
    float _e103 = f.sun.z;
    c_5 = metal::mix(_e89, metal::float3(1.0, 0.97, 0.9), metal::max(head * 0.75, 0.28 * metal::smoothstep(0.955, 0.995, metal::dot(n_20, metal::normalize(metal::float3(_e99, 1.5, _e103))))));
    metal::float3 _e115 = c_5;
    Solid _e118 = solid(_e115, 1.0, v_12.p, f);
    const auto _tmp_36 = _e118;
    return line_fOutput { _tmp_36.colour, _tmp_36.near };
}


struct line_edge_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 n_10 [[user(loc1), center_perspective]];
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
, metal::float4 at_20 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Line v_13 = { at_20, varyings_28.p_25, varyings_28.n_10, varyings_28.colour_3, varyings_28.along, varyings_28.seen_1 };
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
    Solid _e18 = crisp(v_13.colour, 0.96, v_13.p, f);
    const auto _tmp_37 = _e18;
    return line_edge_fOutput { _tmp_37.colour, _tmp_37.near };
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
    metal::float2 by_3 = (((b_5.xy * _e16) / _e20.xy) * 2.0) * _e26;
    metal::float4 _e28 = c_6;
    metal::float4 _e31 = c_6;
    c_6 = metal::float4(_e28.xy + by_3, _e31.zw);
    metal::float4 _e34 = c_6;
    const auto _tmp_38 = Sign {_e34, a_11.xyz, b_5.zw, {}, metal::float4(ink.xyz, ink.w * a_11.w), metal::float4(edge.xyz, edge.w * a_11.w)};
    return sign_vOutput { _tmp_38.at, _tmp_38.p, _tmp_38.uv, _tmp_38.ink, _tmp_38.edge };
}


struct sign_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float2 uv_9 [[user(loc1), center_perspective]];
    metal::float4 ink_1 [[user(loc2), center_perspective]];
    metal::float4 edge_1 [[user(loc3), center_perspective]];
};
struct sign_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment sign_fOutput sign_f(
  sign_fInput varyings_30 [[stage_in]]
, metal::float4 at_21 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
) {
    const Sign v_14 = { at_21, varyings_30.p_25, varyings_30.uv_9, {}, varyings_30.ink_1, varyings_30.edge_1 };
    metal::float4 _e7 = wordsT.sample(held, metal::max(v_14.uv, metal::float2(0.0)));
    metal::float2 w_2 = _e7.xy;
    if (v_14.uv.x < 0.0) {
        Solid _e20 = crisp(v_14.ink.xyz, v_14.ink.w * 0.75, v_14.p, f);
        const auto _tmp_39 = _e20;
        return sign_fOutput { _tmp_39.colour, _tmp_39.near };
    }
    Solid _e37 = crisp(metal::mix(v_14.edge.xyz, v_14.ink.xyz, w_2.x), metal::max(w_2.x * v_14.ink.w, w_2.y * v_14.edge.w), v_14.p, f);
    const auto _tmp_40 = _e37;
    return sign_fOutput { _tmp_40.colour, _tmp_40.near };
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
    metal::float2 q_20 = type_18 {{metal::float2(-1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[i_4 & 3u];
    metal::float4 _e19 = f.head;
    metal::float4 _e27 = closer(_e19.xyz + metal::float3(0.0, 0.02, 0.0), 0.3, f);
    c_7 = _e27;
    metal::float4 _e29 = c_7;
    float _e36 = f.lineEdge.w;
    float _e43 = f.paint.w;
    metal::float4 _e47 = f.size;
    float _e53 = c_7.w;
    metal::float4 _e56 = c_7;
    c_7 = metal::float4(_e29.xy + ((((((q_20 * 23.0) * (1.0 + _e36)) * _e43) / _e47.xy) * 2.0) * _e53), _e56.zw);
    metal::float4 _e59 = c_7;
    const auto _tmp_41 = Whole {_e59, q_20};
    return spark_vOutput { _tmp_41.at, _tmp_41.uv };
}


struct spark_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct spark_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment spark_fOutput spark_f(
  spark_fInput varyings_32 [[stage_in]]
, metal::float4 at_22 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Whole v_15 = { at_22, varyings_32.uv_9 };
    float r_2 = metal::length(v_15.uv);
    float core = 1.0 - metal::smoothstep(0.15, 0.24, r_2);
    bool _e8 = isStyled(f);
    if (_e8) {
        metal::float4 _e11 = f.nameInk;
        metal::float4 _e23 = f.head;
        Solid _e25 = crisp(metal::mix(_e11.xyz, metal::float3(1.0), core), 1.0 - metal::smoothstep(0.3, 0.36, r_2), _e23.xyz, f);
        const auto _tmp_42 = _e25;
        return spark_fOutput { _tmp_42.colour, _tmp_42.near };
    }
    float glow_1 = 0.75 * metal::pow(metal::max(0.0, 1.0 - r_2), 1.6);
    metal::float4 _e44 = f.head;
    Solid _e46 = solid(metal::mix(metal::float3(1.0, 0.62, 0.25), metal::float3(1.0), core), metal::max(core, glow_1), _e44.xyz, f);
    const auto _tmp_43 = _e46;
    return spark_fOutput { _tmp_43.colour, _tmp_43.near };
}

int naga_f2i32(float value) {
    return static_cast<int>(metal::clamp(value, -2147483600.0, 2147483500.0));
}


struct air_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct air_fOutput {
    metal::float4 member_33 [[color(0)]];
};
fragment air_fOutput air_f(
  air_fInput varyings_33 [[stage_in]]
, metal::float4 at_23 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_16 = { at_23, varyings_33.uv_9 };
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
    float near_3 = _e7.x;
    float stop = (near_3 > 0.0) ? (1.0 / metal::max(near_3, 0.0001)) : 10000.0;
    metal::float4 _e19 = f.eye;
    metal::float3 hit_1 = _e19.xyz + (_e2 * metal::min(stop, 1000.0));
    metal::float4 _e28 = f.route;
    float _e34 = f.route.z;
    float free_1 = (near_3 > 0.0) ? metal::smoothstep(0.3, 1.8, metal::distance(hit_1.xz, _e28.xy) - _e34) : 1.0;
    float _e46 = f.ground.x;
    float _e53 = f.ground.y;
    metal::float3 low_2 = metal::float3(-(_e46) - 9.0, -2.4, -(_e53) - 9.0);
    float _e62 = f.ground.x;
    float _e68 = f.clouds.x;
    float _e74 = f.ground.y;
    metal::float3 high_1 = metal::float3(_e62 + 9.0, _e68 + 0.76, _e74 + 9.0);
    metal::float4 _e80 = f.eye;
    metal::float3 a_33 = (low_2 - _e80.xyz) / _e2;
    metal::float4 _e86 = f.eye;
    metal::float3 b_10 = (high_1 - _e86.xyz) / _e2;
    metal::float3 first = metal::min(a_33, b_10);
    metal::float3 last = metal::max(a_33, b_10);
    float start = metal::max(0.0, metal::max(first.x, metal::max(first.y, first.z)));
    float end_1 = metal::min(metal::min(last.x, metal::min(last.y, last.z)), stop);
    if (end_1 <= start) {
        return air_fOutput { metal::float4(0.0, 0.0, 0.0, 1.0) };
    }
    float _e114 = f.steps.x;
    int count = naga_f2i32(_e114);
    float step_1 = (end_1 - start) / static_cast<float>(count);
    float _e121 = dither(v_16.at.xy);
    at = start + (step_1 * _e121);
    metal::float4 _e132 = f.disc;
    metal::float4 _e136 = f.sun;
    float toward = 0.5 + (1.6 * metal::pow(metal::max(0.0, (metal::dot(_e2, metal::normalize(_e132.xyz + _e136.xyz)) * 0.5) + 0.5), 4.0));
    metal::float4 _e155 = f.disc;
    float rim_2 = metal::pow(metal::max(0.0, metal::dot(_e2, _e155.xyz)), 6.0);
    metal::float4 _e164 = f.sunC;
    metal::float3 warm_5 = _e164.xyz * 1.15;
    float _e168 = above(f);
    float sea = 1.0 - _e168;
    bool loop_init_13 = true;
    while(true) {
        if (!loop_init_13) {
            int _e490 = k;
            k = as_type<int>(as_type<uint>(_e490) + as_type<uint>(1));
        }
        loop_init_13 = false;
        int _e173 = k;
        if (_e173 < count) {
        } else {
            break;
        }
        {
            metal::float4 _e177 = f.eye;
            float _e179 = at;
            metal::float3 p_34 = _e177.xyz + (_e2 * _e179);
            float _e182 = at;
            at = _e182 + step_1;
            metal::float4 _e188 = f.ground;
            metal::float2 o_3 = metal::abs(p_34.xz) - _e188.xy;
            float out_2 = metal::max(o_3.x, o_3.y);
            bool inside = out_2 < 0.0;
            float edge_5 = metal::smoothstep(9.0, 5.0, metal::length(metal::max(o_3, metal::float2(0.0))));
            if (edge_5 <= 0.0) {
                continue;
            }
            m = metal::float2(-9.0);
            if (inside) {
                metal::float4 _e209 = shade(p_34.xz, f, shadeT, held);
                m = _e209.xy;
            }
            float _e211 = behind(p_34, f);
            fog = 0.0;
            lid = -9.0;
            float _e218 = m.y;
            if (p_34.y < _e218) {
                m.x = -9.0;
            }
            float _e226 = f.cool.w;
            if (p_34.y < (_e226 + 0.95)) {
                if (!(!(inside))) {
                    float _e238 = m.y;
                    local_10 = p_34.y < _e238;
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
                metal::float3 q_21 = metal::float3(p_34.x + (_e248 * 0.05), p_34.y * 1.3, p_34.z + (_e259 * 0.02));
                float off = metal::smoothstep(0.0, 3.8, out_2);
                float _e270 = f.cool.w;
                metal::float2 _e277 = noise(q_21 * 0.16, noiseT, tiled);
                float _e288 = f.eye.w;
                metal::float2 _e295 = noise((q_21 * 0.62) + metal::float3(0.0, _e288 * 0.01, 0.0), noiseT, tiled);
                float _e305 = f.plantB.w;
                lid = metal::mix(-0.2, _e270 + 0.3, off) + (((((_e277.x - 0.45) * 0.85) + ((_e295.y - 0.5) * 0.22)) * _e305) * metal::mix(0.35, 1.0, off));
                float _e315 = lid;
                fog = metal::smoothstep(0.0, metal::mix(1.7, 0.16, off), _e315 - p_34.y);
            }
            float _e323 = f.skyC.w;
            float thin_1 = (_e323 * ((0.1 * metal::exp(-(metal::max(0.0, p_34.y)) * 1.1)) + 0.012)) * metal::mix(0.25, 1.5, _e211);
            float room_1 = _e211 * free_1;
            cloud = 0.0;
            if (room_1 > 0.0) {
                float _e346 = cumulus(p_34, room_1, true, f, noiseT, tiled);
                cloud = _e346;
            }
            float _e347 = fog;
            float _e352 = cloud;
            float density = (((((_e347 * 3.4) * free_1) * sea) + ((_e352 * 3.6) * metal::mix(0.35, 1.0, sea))) + (thin_1 * sea)) * edge_5;
            if (density < 0.002) {
                continue;
            }
            reach = 1.0;
            if (inside) {
                float _e369 = m.x;
                reach = metal::smoothstep(-0.05, 0.12, p_34.y - _e369);
            }
            thick = 0.0;
            float _e376 = fog;
            if (_e376 > 0.02) {
                float _e379 = thick;
                float _e380 = lid;
                float _e385 = f.sun.y;
                thick = _e379 + (metal::smoothstep(0.0, 0.35, _e380 - (p_34.y + (_e385 * 0.3))) * 1.1);
            }
            float _e396 = cloud;
            if (_e396 > 0.02) {
                float _e399 = thick;
                metal::float4 _e402 = f.sun;
                float _e408 = cumulus(p_34 + (_e402.xyz * 0.16), room_1, false, f, noiseT, tiled);
                metal::float4 _e413 = f.sun;
                float _e419 = cumulus(p_34 + (_e413.xyz * 0.34), room_1, false, f, noiseT, tiled);
                thick = _e399 + ((_e408 * 1.1) + (_e419 * 0.8));
            } else {
                float _e424 = reach;
                float _e425 = under(p_34, f, noiseT, tiled);
                float _e429 = f.bounce.w;
                reach = _e424 * metal::mix(1.0, _e425, _e429);
            }
            float _e433 = thick;
            float self = metal::exp(-(_e433) * 1.25);
            float e_6 = 1.0 - metal::exp(-(density) * step_1);
            metal::float4 _e445 = f.cool;
            float _e447 = cloud;
            float _e461 = reach;
            col = metal::mix(_e445.xyz * ((_e447 >= 0.02) ? 0.7 : 0.55), warm_5 * ((toward * 0.5) + ((0.45 * rim_2) * self)), metal::clamp(_e461 * self, 0.0, 1.0));
            metal::float3 _e468 = col;
            metal::float4 _e471 = f.skyC;
            col = _e468 + (_e471.xyz * 0.1);
            metal::float3 _e476 = c_8;
            float _e477 = through;
            metal::float3 _e479 = col;
            c_8 = _e476 + ((_e477 * e_6) * _e479);
            float _e482 = through;
            through = _e482 * (1.0 - e_6);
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
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct soft_fOutput {
    metal::float4 member_34 [[color(0)]];
};
fragment soft_fOutput soft_f(
  soft_fInput varyings_34 [[stage_in]]
, metal::float4 at_24 [[position]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_17 = { at_24, varyings_34.uv_9 };
    metal::float4 s_1 = metal::float4(0.0);
    int j = 0;
    int i_5 = {};
    metal::float2 px_2 = metal::float2(1.0) / static_cast<metal::float2>(metal::uint2(airT.get_width(), airT.get_height()));
    bool loop_init_14 = true;
    while(true) {
        if (!loop_init_14) {
            int _e61 = j;
            j = as_type<int>(as_type<uint>(_e61) + as_type<uint>(1));
        }
        loop_init_14 = false;
        int _e12 = j;
        if (_e12 < 3) {
        } else {
            break;
        }
        {
            i_5 = 0;
            bool loop_init_15 = true;
            while(true) {
                if (!loop_init_15) {
                    int _e58 = i_5;
                    i_5 = as_type<int>(as_type<uint>(_e58) + as_type<uint>(1));
                }
                loop_init_15 = false;
                int _e17 = i_5;
                if (_e17 < 3) {
                } else {
                    break;
                }
                {
                    metal::float4 _e20 = s_1;
                    int _e24 = i_5;
                    int _e26 = j;
                    metal::float4 _e40 = airT.sample(held, (v_17.uv + (((metal::float2(static_cast<float>(_e24), static_cast<float>(_e26)) * 2.0) - metal::float2(2.0)) * px_2)) + (0.5 * px_2), metal::level(0.0));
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
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct rays_fOutput {
    metal::float4 member_35 [[color(0)]];
};
fragment rays_fOutput rays_f(
  rays_fInput varyings_35 [[stage_in]]
, metal::float4 at_25 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_18 = { at_25, varyings_35.uv_9 };
    float s_2 = 0.0;
    float w = 0.0;
    int k_1 = 0;
    float _e4 = f.sunAt.z;
    if (_e4 <= 0.0) {
        return rays_fOutput { metal::float4(0.0) };
    }
    float _e12 = f.sunAt.w;
    metal::float2 wide_5 = metal::float2(_e12, 1.0);
    metal::float4 _e17 = f.sunAt;
    metal::float2 to_5 = _e17.xy - v_18.uv;
    float _e24 = f.steps.y;
    int count_1 = naga_f2i32(_e24);
    float j_2 = metal::fract(52.982918 * metal::fract(metal::dot(v_18.at.xy, metal::float2(0.06711056, 0.00583715))));
    bool loop_init_16 = true;
    while(true) {
        if (!loop_init_16) {
            int _e79 = k_1;
            k_1 = as_type<int>(as_type<uint>(_e79) + as_type<uint>(1));
        }
        loop_init_16 = false;
        int _e42 = k_1;
        if (_e42 < count_1) {
        } else {
            break;
        }
        {
            int _e44 = k_1;
            float q_22 = (static_cast<float>(_e44) + j_2) / static_cast<float>(count_1);
            metal::float2 u_2 = v_18.uv + (to_5 * q_22);
            metal::float4 _e54 = f.sunAt;
            metal::float2 ds = (u_2 - _e54.xy) * wide_5;
            float g_2 = metal::mix(0.35, 1.0, q_22);
            float _e61 = s_2;
            float _e67 = sky_seen(metal::clamp(u_2, metal::float2(0.002), metal::float2(0.998)), nearT, airT, held);
            s_2 = _e61 + ((_e67 * metal::exp(-(metal::dot(ds, ds)) * 16.0)) * g_2);
            float _e76 = w;
            w = _e76 + g_2;
        }
    }
    float _e81 = s_2;
    float _e82 = w;
    s_2 = _e81 / _e82;
    metal::float2 q_23 = -(to_5) * wide_5;
    float a_34 = metal::atan2(-(q_23.y), q_23.x);
    float _e95 = f.eye.w;
    metal::float2 _e102 = noise(metal::float3((a_34 * 0.55) + (_e95 * 0.004), 0.2, 0.7), noiseT, tiled);
    float _e111 = f.eye.w;
    metal::float2 _e118 = noise(metal::float3((a_34 * 1.7) - (_e111 * 0.006), 0.5, 0.1), noiseT, tiled);
    float fan = 0.45 + (0.85 * metal::smoothstep(0.38, 0.7, (_e102.x * 0.6) + (_e118.y * 0.4)));
    float far_7 = metal::exp(-(metal::length(q_23)) * 1.5);
    metal::float4 _e137 = f.sunC;
    float _e139 = s_2;
    float _e151 = f.sunAt.z;
    return rays_fOutput { metal::float4((((_e137.xyz * ((_e139 * 1.9) + (0.02 * far_7))) * fan) * far_7) * metal::min(1.0, _e151 * 8.0), 1.0) };
}


struct last_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct last_fOutput {
    metal::float4 member_36 [[color(0)]];
};
fragment last_fOutput last_f(
  last_fInput varyings_36 [[stage_in]]
, metal::float4 at_26 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> solidT [[texture(7)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::texture2d<float, metal::access::sample> airT [[texture(9)]]
, metal::texture2d<float, metal::access::sample> rayT [[texture(10)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_19 = { at_26, varyings_36.uv_9 };
    metal::float3 c_9 = {};
    metal::float4 a_35 = airT.sample(held, v_19.uv, metal::level(0.0));
    metal::float4 _e10 = solidT.sample(held, v_19.uv, metal::level(0.0));
    c_9 = (_e10.xyz * a_35.w) + a_35.xyz;
    metal::float4 _e21 = nearT.sample(held, v_19.uv, metal::level(0.0));
    float land_1 = 1.0 - metal::step(_e21.x, 0.00001);
    metal::float4 _e31 = rayT.sample(held, v_19.uv, metal::level(0.0));
    float _e36 = f.disc.w;
    metal::float3 r_3 = _e31.xyz * _e36;
    metal::float3 _e38 = c_9;
    metal::float3 _e43 = c_9;
    c_9 = _e38 + ((r_3 * metal::mix(0.9, 1.35, land_1)) * (1.0 - (0.6 * metal::clamp(metal::dot(_e43, metal::float3(0.33)), 0.0, 1.0))));
    metal::float3 _e56 = c_9;
    metal::float3 _e57 = c_9;
    c_9 = metal::mix(_e56, (_e57 * 1.06) - metal::float3(0.012), land_1);
    metal::float3 _e64 = c_9;
    metal::float3 _e67 = c_9;
    c_9 = _e64 / (metal::float3(1.0) + (metal::max(metal::float3(0.0), _e67 - metal::float3(0.8)) * 0.55));
    metal::float2 q_24 = v_19.uv - metal::float2(0.5);
    metal::float3 _e82 = c_9;
    c_9 = _e82 * (1.0 - (metal::dot(q_24, q_24) * 0.22));
    metal::float3 _e89 = c_9;
    float _e95 = f.eye.w;
    float _e101 = hash(v_19.at.xy + metal::float2(metal::fract(_e95) * 31.0));
    c_9 = _e89 + metal::float3((_e101 - 0.5) * 0.012);
    metal::float3 _e108 = c_9;
    return last_fOutput { metal::float4(metal::max(_e108, metal::float3(0.0)), 1.0) };
}


struct side_vInput {
};
struct side_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), flat]];
};
vertex side_vOutput side_v(
  uint i_6 [[vertex_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    bool local_11 = {};
    bool local_12 = {};
    bool local_13 = {};
    bool local_14 = {};
    uint piece = naga_div(i_6, 6u);
    uint k_14 = naga_mod(i_6, 6u);
    uint face = naga_div(piece, 256u);
    if (!((k_14 == 1u))) {
        local_11 = k_14 == 3u;
    } else {
        local_11 = true;
    }
    bool _e18 = local_11;
    if (!(_e18)) {
        local_12 = k_14 == 4u;
    } else {
        local_12 = true;
    }
    bool _e25 = local_12;
    float along_1 = (((static_cast<float>(naga_mod(piece, 256u)) + (_e25 ? 1.0 : 0.0)) / 256.0) * 2.0) - 1.0;
    metal::float2 q_25 = (face == 3u) ? metal::float2(along_1, 1.0) : ((face == 2u) ? metal::float2(along_1, -1.0) : ((face == 1u) ? metal::float2(1.0, along_1) : metal::float2(-1.0, along_1)));
    metal::float3 n_21 = (face == 3u) ? metal::float3(0.0, 0.0, 1.0) : ((face == 2u) ? metal::float3(0.0, 0.0, -1.0) : ((face == 1u) ? metal::float3(1.0, 0.0, 0.0) : metal::float3(-1.0, 0.0, 0.0)));
    metal::float4 _e80 = f.ground;
    metal::float2 xz_17 = (q_25 * _e80.xy) * 0.95;
    metal::float4 _e86 = shade(xz_17, f, shadeT, held);
    if (!((k_14 == 2u))) {
        local_13 = k_14 == 4u;
    } else {
        local_13 = true;
    }
    bool _e96 = local_13;
    if (!(_e96)) {
        local_14 = k_14 == 5u;
    } else {
        local_14 = true;
    }
    bool _e103 = local_14;
    metal::float3 p_35 = metal::float3(xz_17.x, _e103 ? _e86.y : -0.42, xz_17.y);
    metal::float4x4 _e110 = f.clip;
    const auto _tmp_44 = Side {_e110 * metal::float4(p_35, 1.0), p_35, n_21};
    return side_vOutput { _tmp_44.at, _tmp_44.p, _tmp_44.n };
}


struct side_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 n_10 [[user(loc1), flat]];
};
struct side_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment side_fOutput side_f(
  side_fInput varyings_38 [[stage_in]]
, metal::float4 at_27 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::texture2d<float, metal::access::sample> moreT [[texture(11)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Side v_20 = { at_27, varyings_38.p_25, varyings_38.n_10 };
    metal::float4 _e6 = f.sun;
    float l_7 = 0.62 + (0.38 * metal::max(0.0, metal::dot(metal::normalize(v_20.n.xz), metal::normalize(_e6.xz))));
    bool _e16 = isPaper(f);
    if (_e16) {
        metal::float4 _e20 = f.eye;
        metal::float2 _e23 = plies(metal::distance(v_20.p, _e20.xyz), f);
        float wide_6 = metal::fwidth(v_20.p.y / _e23.x);
        float _e33 = sheet(v_20.p.xz, _e23, f, lightT, held);
        if (v_20.p.y > _e33) {
            metal::discard_fragment();
        }
        float line = metal::smoothstep(1.0 - metal::min(0.9, wide_6 * 3.0), 1.0, metal::abs(metal::fract(v_20.p.y / _e23.x) - 0.5) * 2.0) * metal::smoothstep(0.55, 0.3, wide_6);
        metal::float4 _e60 = f.inks.inner[2];
        Solid _e70 = solid((_e60.xyz * l_7) * (1.0 - (0.35 * line)), 1.0, v_20.p, f);
        const auto _tmp_45 = _e70;
        return side_fOutput { _tmp_45.colour, _tmp_45.near };
    }
    metal::float4 _e73 = shade(v_20.p.xz, f, shadeT, held);
    float deep_2 = _e73.y - v_20.p.y;
    metal::float2 _e88 = noise(metal::float3(v_20.p.x * 0.6, 0.2, v_20.p.z * 0.6), noiseT, tiled);
    float wave_1 = _e88.x - 0.5;
    Kind _e98 = kind_4(v_20.p.xz * 0.998, 1.0, 0.0, f, noiseT, coverT, moreT, held, tiled);
    metal::float4 _e102 = f.inks.inner[2];
    metal::float4 _e107 = f.inks.inner[3];
    metal::float3 soil = metal::mix(_e102.xyz, _e107.xyz, metal::step(0.16 + (wave_1 * 0.16), deep_2));
    metal::float3 _e115 = coloured(_e98, f);
    metal::float4 _e120 = f.water;
    metal::float3 top_1 = metal::mix(_e115 * 0.85, _e120.xyz * 0.75, _e98.water);
    Solid _e141 = solid(metal::mix(top_1, soil, metal::step(0.035, deep_2) * (1.0 - (_e98.water * (1.0 - metal::step(0.1, deep_2))))) * l_7, 1.0, v_20.p, f);
    const auto _tmp_46 = _e141;
    return side_fOutput { _tmp_46.colour, _tmp_46.near };
}


struct print_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct print_fOutput {
    metal::float4 member_39 [[color(0)]];
};
fragment print_fOutput print_f(
  print_fInput varyings_39 [[stage_in]]
, metal::float4 at_28 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> solidT [[texture(7)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_21 = { at_28, varyings_39.uv_9 };
    metal::float4 _e5 = solidT.sample(held, v_21.uv, metal::level(0.0));
    metal::float3 c_44 = _e5.xyz;
    metal::float2 q_26 = v_21.uv - metal::float2(0.5);
    float _e16 = f.paint.w;
    metal::float2 point_1 = v_21.at.xy / metal::float2(_e16);
    bool _e19 = isPaint(f);
    if (_e19) {
        metal::float3 _e21 = rimmed(v_21.uv, point_1, c_44, f, nearT, held);
        float _e30 = grain(point_1 * 0.9);
        return print_fOutput { metal::float4((_e21 * (1.0 - (metal::dot(q_26, q_26) * 0.3))) * (1.0 + ((_e30 - 0.5) * 0.05)), 1.0) };
    }
    bool _e40 = isPaper(f);
    if (_e40) {
        float _e43 = outline(v_21.uv, 0.6, f, nearT, held);
        metal::float2 _e50 = nearer(v_21.uv, nearT, held);
        return print_fOutput { metal::float4((c_44 * (1.0 - ((0.25 * metal::smoothstep(0.05, 0.5, _e43)) * (1.0 - _e50.y)))) * (1.0 - (metal::dot(q_26, q_26) * 0.25)), 1.0) };
    }
    bool _e66 = isInk(f);
    if (!(_e66)) {
        return print_fOutput { metal::float4(c_44 * (1.0 - (metal::dot(q_26, q_26) * 0.25)), 1.0) };
    }
    float _e78 = grain(point_1 * 0.09);
    float _e84 = grain((point_1 * 0.09) + metal::float2(50.0));
    float _e94 = f.paint.w;
    metal::float4 _e98 = f.size;
    metal::float2 shake = (((metal::float2(_e78, _e84) - metal::float2(0.5)) * 2.2) * _e94) / _e98.xy;
    float _e104 = outline(v_21.uv + shake, 0.65, f, nearT, held);
    float _e110 = grain((point_1 * 0.05) + metal::float2(7.0));
    float o_4 = _e104 * (0.55 + (0.6 * _e110));
    metal::float2 _e117 = nearer(v_21.uv, nearT, held);
    float calm = 1.0 - metal::clamp(_e117.y, 0.0, 1.0);
    float _e126 = grain(point_1 * 1.1);
    metal::float4 _e135 = f.inks.inner[1];
    return print_fOutput { metal::float4(metal::mix(c_44 * (0.955 + (0.07 * _e126)), _e135.xyz, (0.9 * metal::smoothstep(0.045, 0.16, o_4)) * calm), 1.0) };
}


struct coat_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct coat_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 light [[color(1)]];
};
fragment coat_fOutput coat_f(
  coat_fInput varyings_40 [[stage_in]]
, metal::float4 at_29 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> coverT [[texture(3)]]
, metal::texture2d<float, metal::access::sample> moreT [[texture(11)]]
, metal::texture2d<float, metal::access::sample> openT [[texture(15)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const Whole v_22 = { at_29, varyings_40.uv_9 };
    metal::float4 _e9 = f.ground;
    metal::float2 xz_18 = ((v_22.uv * 2.0) - metal::float2(1.0)) * _e9.xy;
    metal::float4 _e12 = shade(xz_18, f, shadeT, held);
    float _e25 = ragged(f);
    Kind _e26 = kind_4(xz_18, metal::sqrt(metal::max(0.0, (1.0 - (_e12.z * _e12.z)) - (_e12.w * _e12.w))), _e25, f, noiseT, coverT, moreT, held, tiled);
    metal::float3 _e27 = pigment(xz_18, f, shadeT, noiseT, coverT, moreT, openT, held, tiled);
    const auto _tmp_47 = Baked {metal::float4(_e27, 1.0), metal::float4(_e26.wood, _e26.rock, _e26.water, _e26.snow)};
    return coat_fOutput { _tmp_47.colour, _tmp_47.light };
}


struct thin_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
};
struct thin_fOutput {
    metal::float4 member_41 [[color(0)]];
};
fragment thin_fOutput thin_f(
  thin_fInput varyings_41 [[stage_in]]
, metal::float4 at_30 [[position]]
, metal::texture2d<float, metal::access::sample> colourT [[texture(4)]]
, metal::sampler held [[sampler(12)]]
) {
    const Whole v_23 = { at_30, varyings_41.uv_9 };
    metal::float4 _e4 = colourT.sample(held, v_23.uv);
    return thin_fOutput { _e4 };
}

int naga_div(int lhs, int rhs) {
    return lhs / metal::select(rhs, 1, (lhs == (-2147483647 - 1) & rhs == -1) | (rhs == 0));
}

metal::int2 naga_div(metal::int2 lhs, metal::int2 rhs) {
    return lhs / metal::select(rhs, 1, (lhs == (-2147483647 - 1) & rhs == -1) | (rhs == 0));
}


struct daub_vInput {
};
struct daub_vOutput {
    metal::float4 at [[position]];
    metal::float2 xz [[user(loc0), center_perspective]];
    metal::float2 q [[user(loc1), center_perspective]];
    metal::float3 c [[user(loc2), flat]];
    float seed [[user(loc3), flat]];
    float side [[user(loc4), flat]];
};
vertex daub_vOutput daub_v(
  uint i_7 [[vertex_id]]
, uint which [[instance_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> colourT [[texture(4)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    float _e5 = f.size.z;
    float _e9 = f.size.x;
    float _e16 = f.ground.x;
    float long_3 = ((_e5 / _e9) * 2.0) * _e16;
    metal::float4 _e20 = f.size;
    float _e25 = f.size.z;
    metal::int2 n_22 = as_type<metal::int2>(as_type<metal::uint2>(naga_f2i32(metal::ceil(_e20.xy / metal::float2(_e25 * 0.6)))) + as_type<metal::uint2>(metal::int2(2)));
    int each = as_type<int>(as_type<uint>(n_22.x) * as_type<uint>(n_22.y));
    int cell = naga_mod(static_cast<int>(which), each);
    float _e52 = f.size.x;
    Mark _e61 = mark(as_type<metal::int2>(as_type<metal::uint2>(metal::int2(naga_mod(cell, n_22.x), naga_div(cell, n_22.x))) - as_type<metal::uint2>(naga_div(n_22, metal::int2(2)))), as_type<int>(as_type<uint>(as_type<int>(as_type<uint>(naga_f2i32(metal::rint(metal::log2(_e52)))) * as_type<uint>(8))) + as_type<uint>(naga_div(static_cast<int>(which), each))), long_3, f, shadeT, noiseT, colourT, lightT, held, tiled);
    metal::float2 _e62 = square(i_7);
    metal::float2 xz_19 = (_e61.middle + (_e61.way * _e62.x)) + ((metal::float2(-(_e61.way.y), _e61.way.x) * _e62.y) * _e61.thin);
    metal::float4 _e81 = f.ground;
    metal::float2 at_31 = xz_19 / _e81.xy;
    const auto _tmp_48 = Daub {metal::float4(at_31.x, -(at_31.y), 0.5, 1.0), xz_19, _e62, _e61.colour, _e61.seed, _e61.side};
    return daub_vOutput { _tmp_48.at, _tmp_48.xz, _tmp_48.q, _tmp_48.c, _tmp_48.seed, _tmp_48.side };
}


struct daub_fInput {
    metal::float2 xz_12 [[user(loc0), center_perspective]];
    metal::float2 q_6 [[user(loc1), center_perspective]];
    metal::float3 c_39 [[user(loc2), flat]];
    float seed_1 [[user(loc3), flat]];
    float side_10 [[user(loc4), flat]];
};
struct daub_fOutput {
    metal::float4 member_43 [[color(0)]];
};
fragment daub_fOutput daub_f(
  daub_fInput varyings_43 [[stage_in]]
, metal::float4 at_32 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::sampler held [[sampler(12)]]
) {
    const Daub v_24 = { at_32, varyings_43.xz_12, varyings_43.q_6, varyings_43.c_39, varyings_43.seed_1, varyings_43.side_10 };
    metal::float2 _e3 = brush(v_24.q, v_24.seed);
    metal::float3 _e7 = raised(v_24.c, v_24.q, _e3.y);
    float _e13 = kept(v_24.xz, v_24.side, f, lightT, held);
    return daub_fOutput { metal::float4(_e7, (_e3.x * 0.97) * _e13) };
}


struct dab_vInput {
    metal::float4 a_12 [[attribute(0)]];
};
struct dab_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float2 q [[user(loc1), center_perspective]];
    metal::float3 c [[user(loc2), flat]];
    float seed [[user(loc3), flat]];
    float side [[user(loc4), flat]];
};
vertex dab_vOutput dab_v(
  dab_vInput varyings_44 [[stage_in]]
, uint i_8 [[vertex_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::texture2d<float, metal::access::sample> colourT [[texture(4)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::texture2d<float, metal::access::sample> feetT [[texture(16)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const auto a_12 = varyings_44.a_12;
    float there = {};
    bool local_15 = {};
    int cell_1 = static_cast<int>(naga_mod(naga_div(i_8, 6u), 49u));
    int coat = static_cast<int>(naga_div(naga_div(i_8, 6u), 49u));
    float long_4 = metal::exp2(a_12.z);
    float _e17 = f.style.w;
    there = a_12.w * metal::smoothstep(0.0, 1.0, (_e17 * 3.0) - static_cast<float>(coat));
    metal::int2 id_3 = as_type<metal::int2>(as_type<metal::uint2>(as_type<metal::int2>(as_type<metal::uint2>(naga_f2i32(a_12.xy)) * as_type<uint>(7))) + as_type<metal::uint2>(metal::int2(naga_mod(cell_1, 7), naga_div(cell_1, 7))));
    metal::float2 at_33 = ((static_cast<metal::float2>(id_3) + metal::float2(0.5)) * long_4) * 0.6;
    metal::float4 _e45 = shade(at_33, f, shadeT, held);
    metal::float4 _e51 = f.eye;
    float _e57 = f.size.w;
    float _e62 = f.paint.w;
    float far_8 = (metal::distance(metal::float3(at_33.x, _e45.y, at_33.y), _e51.xyz) * _e57) * _e62;
    float _e64 = there;
    there = _e64 * metal::smoothstep(20.0, 34.0, long_4 / far_8);
    float _e70 = there;
    if (!((_e70 <= 0.0))) {
        float _e81 = f.ground.x;
        float _e88 = f.ground.y;
        local_15 = metal::max(metal::abs(at_33.x) / _e81, metal::abs(at_33.y) / _e88) > 0.925;
    } else {
        local_15 = true;
    }
    bool _e94 = local_15;
    if (_e94) {
        Dab _e95 = nowhere();
        const auto _tmp_49 = _e95;
        return dab_vOutput { _tmp_49.at, _tmp_49.p, _tmp_49.q, _tmp_49.c, _tmp_49.seed, _tmp_49.side };
    }
    Mark _e101 = mark(id_3, as_type<int>(as_type<uint>(as_type<int>(as_type<uint>(naga_f2i32(a_12.z)) * as_type<uint>(8))) + as_type<uint>(coat)), long_4, f, shadeT, noiseT, colourT, lightT, held, tiled);
    metal::float2 _e102 = square(i_8);
    float _e104 = there;
    metal::float2 way_4 = _e101.way * _e104;
    metal::float2 xz_20 = (_e101.middle + (way_4 * _e102.x)) + ((metal::float2(-(way_4.y), way_4.x) * _e102.y) * _e101.thin);
    float half_1 = metal::length(way_4);
    metal::float4 _e121 = shade(xz_20, f, shadeT, held);
    metal::float4 _e124 = shade(_e101.middle, f, shadeT, held);
    metal::float3 p_36 = metal::float3(xz_20.x, metal::max(_e121.y, _e124.y - (half_1 * 0.6)) + 0.002, xz_20.y);
    metal::float4 _e138 = closer(p_36, 0.02 + (half_1 * 0.25), f);
    metal::float4 _e143 = f.ground;
    metal::float3 _e151 = footed(((_e101.middle / _e143.xy) * 0.5) + metal::float2(0.5), feetT, held);
    metal::float3 _e153 = airy(_e101.colour * _e151, p_36, f);
    const auto _tmp_50 = Dab {_e138, p_36, _e102, {}, _e153, _e101.seed, _e101.side};
    return dab_vOutput { _tmp_50.at, _tmp_50.p, _tmp_50.q, _tmp_50.c, _tmp_50.seed, _tmp_50.side };
}


struct dab_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float2 q_6 [[user(loc1), center_perspective]];
    metal::float3 c_39 [[user(loc2), flat]];
    float seed_1 [[user(loc3), flat]];
    float side_10 [[user(loc4), flat]];
};
struct dab_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment dab_fOutput dab_f(
  dab_fInput varyings_45 [[stage_in]]
, metal::float4 at_34 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> lightT [[texture(5)]]
, metal::sampler held [[sampler(12)]]
) {
    const Dab v_25 = { at_34, varyings_45.p_25, varyings_45.q_6, {}, varyings_45.c_39, varyings_45.seed_1, varyings_45.side_10 };
    metal::float2 _e3 = brush(v_25.q, v_25.seed);
    float _e10 = kept(v_25.p.xz, v_25.side, f, lightT, held);
    float a_36 = (_e3.x * 0.97) * _e10;
    if (a_36 < 0.02) {
        metal::discard_fragment();
    }
    metal::float3 _e17 = raised(v_25.c, v_25.q, _e3.y);
    Solid _e19 = solid(_e17, a_36, v_25.p, f);
    const auto _tmp_51 = _e19;
    return dab_fOutput { _tmp_51.colour, _tmp_51.near };
}


struct leaf_vInput {
    metal::float4 place_2 [[attribute(0)]];
    metal::float4 kind_2 [[attribute(1)]];
};
struct leaf_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float2 q [[user(loc1), center_perspective]];
    metal::float3 c [[user(loc2), flat]];
    float seed [[user(loc3), flat]];
    float side [[user(loc4), flat]];
};
vertex leaf_vOutput leaf_v(
  leaf_vInput varyings_46 [[stage_in]]
, uint i_9 [[vertex_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const auto place_2 = varyings_46.place_2;
    const auto kind_2 = varyings_46.kind_2;
    bool local_16 = {};
    bool local_17 = {};
    bool local_18 = {};
    metal::float3 c_10 = {};
    uint shape_3 = naga_f2u32(kind_2.w);
    uint k_15 = naga_div(i_9, 6u);
    bool isCone = shape_3 == 0u;
    metal::float4 form_1 = f.shapes.inner[metal::max(shape_3, 1u) - 1u];
    float _e22 = f.plantB.x;
    float _e26 = f.plantA.w;
    float _e31 = f.plantB.z;
    float _e37 = lowered((isCone ? ((_e22 + _e26) * _e31) : form_1.w) * place_2.w, kind_2.w, f);
    float own_9 = place_2.w * _e37;
    float _e43 = f.plantB.x;
    float _e47 = f.plantA.w;
    float _e52 = f.plantB.z;
    float high_2 = (isCone ? ((_e43 + _e47) * _e52) : form_1.w) * own_9;
    float _e70 = f.plantA.x;
    float _e74 = f.plantB.y;
    float wide_7 = (isCone ? ((_e70 * _e74) * 1.2) : (metal::max(form_1.x, form_1.y) * ((naga_f2u32(kind_2.y) < 4u) ? 1.15 : 1.0))) * own_9;
    metal::float4 _e83 = f.eye;
    float _e89 = f.size.w;
    float _e94 = f.paint.w;
    float _e103 = f.style.w;
    float full = metal::smoothstep(6.0, 10.0, high_2 / ((metal::distance(place_2.xyz, _e83.xyz) * _e89) * _e94)) * metal::smoothstep(0.4, 0.95, _e103);
    float there_1 = (k_15 > 3u) ? full : metal::mix(1.45, 1.0, full);
    uint most_5 = isCone ? 8u : 6u;
    metal::float4x4 _e119 = f.clip;
    metal::float4 on_2 = _e119 * metal::float4(place_2.xyz, 1.0);
    if (!((k_15 >= most_5))) {
        local_16 = there_1 <= 0.0;
    } else {
        local_16 = true;
    }
    bool _e131 = local_16;
    if (!(_e131)) {
        local_17 = own_9 <= 0.0;
    } else {
        local_17 = true;
    }
    bool _e138 = local_17;
    if (!(_e138)) {
        local_18 = metal::max(metal::abs(on_2.x), metal::abs(on_2.y)) > ((on_2.w * 1.1) + (high_2 * 4.0));
    } else {
        local_18 = true;
    }
    bool _e155 = local_18;
    if (_e155) {
        Dab _e156 = nowhere();
        const auto _tmp_52 = _e156;
        return leaf_vOutput { _tmp_52.at, _tmp_52.p, _tmp_52.q, _tmp_52.c, _tmp_52.seed, _tmp_52.side };
    }
    metal::float4 _e163 = die(naga_f2i32(static_cast<metal::float2>(place_2.xz) * 4096.0), static_cast<int>(k_15));
    float step_2 = isCone ? type_19 {{0.0, 4.0, 2.0, 6.0, 1.0, 5.0, 3.0, 7.0}}.inner[k_15] : type_19 {{0.0, 3.0, 5.0, 1.0, 2.0, 4.0, 0.0, 0.0}}.inner[k_15];
    float t_13 = ((step_2 + 0.35) + (0.3 * _e163.x)) / static_cast<float>(most_5);
    float a_37 = (kind_2.x + (step_2 * 2.4)) + _e163.y;
    float r_4 = wide_7 * (isCone ? (0.86 * (1.0 - t_13)) : (metal::sqrt(metal::max(0.05, 1.0 - (((2.0 * t_13) - 1.0) * ((2.0 * t_13) - 1.0)))) * 0.75));
    metal::float3 out_3 = metal::float3(metal::cos(a_37), 0.0, metal::sin(a_37));
    metal::float3 middle_2 = (place_2.xyz + (out_3 * r_4)) + metal::float3(0.0, high_2 * metal::mix(0.12, 1.0, t_13), 0.0);
    metal::float4 _e238 = f.right;
    metal::float3 right = metal::normalize(_e238.xyz);
    metal::float4 _e243 = f.up;
    metal::float3 up_18 = metal::normalize(_e243.xyz);
    metal::float3 hang = out_3 + metal::float3(0.0, isCone ? -0.75 : 0.25, 0.0);
    metal::float2 way_5 = metal::normalize(metal::float2(metal::dot(hang, right), metal::dot(hang, up_18)) + metal::float2(0.001, 0.0));
    float half_2 = (there_1 * (0.85 + (0.4 * _e163.z))) * (isCone ? (wide_7 * metal::mix(0.95, 0.42, t_13)) : (wide_7 * 0.72));
    metal::float2 _e275 = square(i_9);
    metal::float2 o_5 = ((way_5 * _e275.x) + ((metal::float2(-(way_5.y), way_5.x) * _e275.y) * (isCone ? 0.5 : 0.58))) * half_2;
    metal::float3 p_37 = (middle_2 + (right * o_5.x)) + (up_18 * o_5.y);
    float _e305 = facing(metal::normalize(out_3 + metal::float3(0.0, 0.45 + (0.8 * t_13), 0.0)), f);
    float _e316 = lit(place_2.xyz + metal::float3(0.0, (t_13 * high_2) + 0.02, 0.0), f, shadeT, held);
    float sun_5 = (_e305 * 1.15) * metal::mix(0.25, 1.0, _e316);
    metal::float2 _e326 = noise(metal::float3(place_2.xz * 1.6, 0.43), noiseT, tiled);
    metal::float4 _e339 = f.plants.inner[naga_f2u32(metal::clamp((_e326.x * 9.0) - 2.5, 0.0, 3.0))];
    metal::float3 green = _e339.xyz;
    metal::float4 _e348 = f.plants.inner[naga_f2u32(kind_2.y) & 7u];
    metal::float3 base = (naga_f2u32(kind_2.y) < 4u) ? green : _e348.xyz;
    float _e374 = f.clouds.w;
    metal::float3 _e379 = oiled(base, (((sun_5 * 0.95) + 0.06) + ((_e326.y - 0.5) * 0.8)) + (0.5 * (t_13 - 0.5)), 0.45, _e374 * 0.15, 0.6, 0.0, f);
    c_10 = _e379;
    metal::float3 _e381 = c_10;
    float _e388 = f.style.z;
    metal::float3 _e391 = varied(_e381, metal::float3(_e163.xy, 0.0), _e388 * 0.4, f);
    c_10 = _e391 * metal::mix(0.42, 1.1, metal::smoothstep(0.0, 0.7, t_13));
    metal::float3 _e399 = c_10;
    metal::float4 _e403 = f.inks.inner[4];
    metal::float3 _e409 = oiled(_e403.xyz, sun_5, 0.55, 1.0, 0.6, 0.0, f);
    float _e413 = f.clouds.w;
    c_10 = metal::mix(_e399, _e409, ((_e413 * metal::mix(0.3, 0.8, full)) * metal::step(0.78, (_e163.w * 0.6) + (t_13 * 0.45))) * metal::step(0.3, kind_2.z));
    metal::float3 _e432 = c_10;
    metal::float3 _e433 = c_10;
    metal::float4 _e437 = f.inks.inner[3];
    c_10 = metal::mix(_e432, metal::min(_e433 + (0.4 * _e437.xyz), metal::float3(1.0)), ((metal::step(0.74, t_13) * metal::smoothstep(0.35, 0.6, sun_5)) * metal::smoothstep(0.38, 0.58, _e326.y)) * 0.4);
    metal::float4 _e461 = closer(p_37, half_2 * 0.5, f);
    metal::float3 _e462 = c_10;
    metal::float3 _e463 = airy(_e462, p_37, f);
    const auto _tmp_53 = Dab {_e461, p_37, _e275, {}, _e463, (_e163.z * 61.0) + (_e163.w * 17.0), 0.0};
    return leaf_vOutput { _tmp_53.at, _tmp_53.p, _tmp_53.q, _tmp_53.c, _tmp_53.seed, _tmp_53.side };
}


struct leaf_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float2 q_6 [[user(loc1), center_perspective]];
    metal::float3 c_39 [[user(loc2), flat]];
    float seed_1 [[user(loc3), flat]];
    float side_10 [[user(loc4), flat]];
};
struct leaf_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment leaf_fOutput leaf_f(
  leaf_fInput varyings_47 [[stage_in]]
, metal::float4 at_35 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Dab v_26 = { at_35, varyings_47.p_25, varyings_47.q_6, {}, varyings_47.c_39, varyings_47.seed_1, varyings_47.side_10 };
    metal::float2 _e3 = brush(v_26.q, v_26.seed);
    if (_e3.x < 0.1) {
        metal::discard_fragment();
    }
    metal::float3 _e10 = raised(v_26.c, v_26.q, _e3.y);
    metal::float4 _e16 = f.eye;
    const auto _tmp_54 = Solid {metal::float4(_e10, _e3.x), metal::float4(1.0 / metal::distance(v_26.p, _e16.xyz), 0.0, 0.0, 1.0)};
    return leaf_fOutput { _tmp_54.colour, _tmp_54.near };
}


struct hut_vInput {
    metal::float4 a_13 [[attribute(0)]];
};
struct hut_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    float up [[user(loc1), center_perspective]];
    metal::float3 n [[user(loc2), flat]];
    float tone [[user(loc3), flat]];
};
vertex hut_vOutput hut_v(
  hut_vInput varyings_48 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::texture3d<float, metal::access::sample> noiseT [[texture(2)]]
, metal::sampler held [[sampler(12)]]
, metal::sampler tiled [[sampler(13)]]
) {
    const auto a_13 = varyings_48.a_13;
    Block b_6 = {};
    Block _e1 = blocked(a_13, f, shadeT, held);
    b_6 = _e1;
    metal::float3 _e4 = b_6.p;
    metal::float2 _e8 = noise(a_13.xyz * 3.1, noiseT, tiled);
    metal::float2 _e16 = noise((a_13.xyz * 3.1) + metal::float3(0.3), noiseT, tiled);
    metal::float2 _e24 = noise((a_13.xyz * 3.1) + metal::float3(0.6), noiseT, tiled);
    float _e31 = b_6.up;
    b_6.p = _e4 + ((metal::float3(_e8.x, _e16.x, _e24.x) - metal::float3(0.5)) * metal::float3(0.05, 0.06 * _e31, 0.05));
    metal::float4x4 _e42 = f.clip;
    metal::float3 _e44 = b_6.p;
    b_6.at = _e42 * metal::float4(_e44, 1.0);
    Block _e48 = b_6;
    const auto _tmp_55 = _e48;
    return hut_vOutput { _tmp_55.at, _tmp_55.p, _tmp_55.up, _tmp_55.n, _tmp_55.tone };
}


struct pull_vInput {
    metal::float4 a_14 [[attribute(0)]];
    metal::float4 side_3 [[attribute(1)]];
    metal::float4 up_2 [[attribute(2)]];
    metal::float4 c_11 [[attribute(3)]];
};
struct pull_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), center_perspective]];
    metal::float3 colour [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen [[user(loc4), center_perspective]];
    float across [[user(loc5), center_perspective]];
};
vertex pull_vOutput pull_v(
  pull_vInput varyings_49 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_14 = varyings_49.a_14;
    const auto side_3 = varyings_49.side_3;
    const auto up_2 = varyings_49.up_2;
    const auto c_11 = varyings_49.c_11;
    Line _e6 = band(a_14, side_3, up_2, c_11, 1.0, 0.25, f, shadeT, held);
    const auto _tmp_56 = Pull {_e6.at, _e6.p, _e6.n, _e6.colour, _e6.along, _e6.seen, metal::cos(up_2.w)};
    return pull_vOutput { _tmp_56.at, _tmp_56.p, _tmp_56.n, _tmp_56.colour, _tmp_56.along, _tmp_56.seen, _tmp_56.across };
}


struct wipe_vInput {
    metal::float4 a_15 [[attribute(0)]];
    metal::float4 side_4 [[attribute(1)]];
    metal::float4 up_3 [[attribute(2)]];
    metal::float4 c_12 [[attribute(3)]];
};
struct wipe_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), center_perspective]];
    metal::float3 colour [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen [[user(loc4), center_perspective]];
    float across [[user(loc5), center_perspective]];
};
vertex wipe_vOutput wipe_v(
  wipe_vInput varyings_50 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_15 = varyings_50.a_15;
    const auto side_4 = varyings_50.side_4;
    const auto up_3 = varyings_50.up_3;
    const auto c_12 = varyings_50.c_12;
    metal::float4 _e6 = f.lineRim;
    Line _e12 = band(a_15, side_4, up_3, metal::float4(_e6.xyz, c_12.w), 1.6, 0.24, f, shadeT, held);
    const auto _tmp_57 = Pull {_e12.at, _e12.p, _e12.n, _e12.colour, _e12.along, _e12.seen, metal::cos(up_3.w)};
    return wipe_vOutput { _tmp_57.at, _tmp_57.p, _tmp_57.n, _tmp_57.colour, _tmp_57.along, _tmp_57.seen, _tmp_57.across };
}


struct wipe_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 n_10 [[user(loc1), center_perspective]];
    metal::float3 colour_3 [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen_1 [[user(loc4), center_perspective]];
    float across_1 [[user(loc5), center_perspective]];
};
struct wipe_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment wipe_fOutput wipe_f(
  wipe_fInput varyings_51 [[stage_in]]
, metal::float4 at_36 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Pull v_27 = { at_36, varyings_51.p_25, varyings_51.n_10, varyings_51.colour_3, varyings_51.along, varyings_51.seen_1, varyings_51.across_1 };
    bool local_19 = {};
    float _e5 = f.head.w;
    if (!((v_27.along > _e5))) {
        local_19 = v_27.seen < 0.5;
    } else {
        local_19 = true;
    }
    bool _e14 = local_19;
    if (_e14) {
        metal::discard_fragment();
    }
    float _e19 = lumps(v_27.p, 0.8, f);
    float a_38 = 0.97 * metal::smoothstep(1.0, 0.9, metal::abs(v_27.across) + (0.06 * (_e19 - 0.35)));
    Solid _e32 = solid(v_27.colour, a_38, v_27.p, f);
    const auto _tmp_58 = _e32;
    return wipe_fOutput { _tmp_58.colour, _tmp_58.near };
}


struct pull_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 n_10 [[user(loc1), center_perspective]];
    metal::float3 colour_3 [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen_1 [[user(loc4), center_perspective]];
    float across_1 [[user(loc5), center_perspective]];
};
struct pull_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment pull_fOutput pull_f(
  pull_fInput varyings_52 [[stage_in]]
, metal::float4 at_37 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const Pull v_28 = { at_37, varyings_52.p_25, varyings_52.n_10, varyings_52.colour_3, varyings_52.along, varyings_52.seen_1, varyings_52.across_1 };
    bool local_20 = {};
    metal::float3 c_13 = {};
    float _e5 = f.head.w;
    if (!((v_28.along > _e5))) {
        local_20 = v_28.seen < 0.5;
    } else {
        local_20 = true;
    }
    bool _e14 = local_20;
    if (_e14) {
        metal::discard_fragment();
    }
    float w_3 = metal::abs(v_28.across);
    float _e19 = lumps(v_28.p, 0.16, f);
    float pull = metal::floor(_e19 * 7.0);
    float _e33 = lumps(v_28.p, 0.3, f);
    float _e37 = grain(metal::float2(((v_28.across * 7.5) + 9.0) + (pull * 3.7), _e33 * 5.0));
    float _e48 = lumps(v_28.p, 0.45, f);
    float _e52 = grain(metal::float2((v_28.across * 19.0) + (pull * 5.1), _e48 * 6.0));
    float hairs = (_e37 * 0.6) + (_e52 * 0.4);
    float _e58 = lumps(v_28.p, 2.6, f);
    float rim_3 = metal::clamp((0.86 + (0.16 * (_e58 - 0.5))) + (0.22 * (hairs - 0.5)), 0.78, 0.98);
    float a_39 = 1.0 - metal::smoothstep(rim_3 - 0.07, rim_3, w_3);
    if (a_39 < 0.02) {
        metal::discard_fragment();
    }
    float _e82 = luma(v_28.colour);
    metal::float3 own_10 = v_28.colour * metal::max(1.0, 0.22 / metal::max(_e82, 0.02));
    c_13 = metal::mix(own_10 * metal::float3(0.84, 0.84, 0.86), metal::min((own_10 * 1.12) + metal::float3(0.03, 0.075, 0.012), metal::float3(1.0)), metal::clamp(((hairs * 1.25) + (metal::fract(pull * 0.38) * 0.35)) - 0.36, 0.0, 1.0));
    metal::float4 _e130 = f.sun;
    float side_11 = metal::dot(metal::normalize(metal::normalize(v_28.n).xz + metal::float2(0.0001, 0.0)), metal::normalize(_e130.xz)) * metal::smoothstep(0.25, 0.85, w_3);
    metal::float3 _e138 = c_13;
    c_13 = (_e138 * (1.0 + (0.16 * side_11))) + metal::float3(0.05 * metal::max(side_11, 0.0));
    metal::float3 shine_1 = metal::mix(metal::float3(1.0, 0.9, 0.68), metal::float3(0.8, 0.97, 1.0), metal::smoothstep(0.0, 0.2, v_28.colour[2] - v_28.colour[0]));
    metal::float3 _e167 = c_13;
    c_13 = metal::mix(_e167, metal::mix(v_28.colour, shine_1, 0.86), metal::smoothstep(0.62, 0.74, w_3) * metal::clamp(0.88 + (0.35 * side_11), 0.0, 1.0));
    metal::float3 _e183 = c_13;
    metal::float4 _e187 = f.inks.inner[0];
    metal::float3 _e191 = c_13;
    float _e198 = lit(v_28.p + metal::float3(0.0, 0.03, 0.0), f, shadeT, held);
    c_13 = metal::mix(metal::mix(_e183, _e187.xyz, 0.06), _e191, _e198);
    float _e203 = f.head.w;
    float _e209 = f.head.w;
    float _e215 = f.head.w;
    float head_1 = metal::smoothstep(_e203 - 0.012, _e209, v_28.along) * metal::step(_e215, 0.999);
    metal::float3 _e219 = c_13;
    metal::float4 _e223 = f.inks.inner[3];
    Solid _e229 = crisp(metal::mix(_e219, _e223.xyz, head_1 * 0.6), a_39, v_28.p, f);
    const auto _tmp_59 = _e229;
    return pull_fOutput { _tmp_59.colour, _tmp_59.near };
}


struct ghost_vInput {
    metal::float4 a_16 [[attribute(0)]];
    metal::float4 side_5 [[attribute(1)]];
    metal::float4 up_4 [[attribute(2)]];
    metal::float4 c_14 [[attribute(3)]];
};
struct ghost_vOutput {
    metal::float4 at [[position]];
    metal::float3 p [[user(loc0), center_perspective]];
    metal::float3 n [[user(loc1), center_perspective]];
    metal::float3 colour [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen [[user(loc4), center_perspective]];
    float across [[user(loc5), center_perspective]];
};
vertex ghost_vOutput ghost_v(
  ghost_vInput varyings_53 [[stage_in]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    const auto a_16 = varyings_53.a_16;
    const auto side_5 = varyings_53.side_5;
    const auto up_4 = varyings_53.up_4;
    const auto c_14 = varyings_53.c_14;
    Line _e6 = band(a_16, side_5, up_4, c_14, 1.6, 0.28, f, shadeT, held);
    const auto _tmp_60 = Pull {_e6.at, _e6.p, _e6.n, _e6.colour, _e6.along, _e6.seen, metal::cos(up_4.w)};
    return ghost_vOutput { _tmp_60.at, _tmp_60.p, _tmp_60.n, _tmp_60.colour, _tmp_60.along, _tmp_60.seen, _tmp_60.across };
}


struct ghost_fInput {
    metal::float3 p_25 [[user(loc0), center_perspective]];
    metal::float3 n_10 [[user(loc1), center_perspective]];
    metal::float3 colour_3 [[user(loc2), center_perspective]];
    float along [[user(loc3), center_perspective]];
    float seen_1 [[user(loc4), center_perspective]];
    float across_1 [[user(loc5), center_perspective]];
};
struct ghost_fOutput {
    metal::float4 colour [[color(0)]];
    metal::float4 near [[color(1)]];
};
fragment ghost_fOutput ghost_f(
  ghost_fInput varyings_54 [[stage_in]]
, metal::float4 at_38 [[position]]
, constant Frame& f [[buffer(0)]]
) {
    const Pull v_29 = { at_38, varyings_54.p_25, varyings_54.n_10, varyings_54.colour_3, varyings_54.along, varyings_54.seen_1, varyings_54.across_1 };
    bool local_21 = {};
    bool local_22 = {};
    float _e5 = f.head.w;
    if (!((v_29.along > _e5))) {
        local_21 = v_29.seen < 0.5;
    } else {
        local_21 = true;
    }
    bool _e14 = local_21;
    if (!(_e14)) {
        local_22 = v_29.n.y < 0.0;
    } else {
        local_22 = true;
    }
    bool _e23 = local_22;
    if (_e23) {
        metal::discard_fragment();
    }
    float w_4 = metal::abs(v_29.across);
    float _e29 = f.size.z;
    metal::float4 _e33 = f.eye;
    float _e39 = f.size.w;
    float _e44 = f.paint.w;
    float inner = metal::mix(0.78, 0.57, metal::smoothstep(1.0, 3.0, _e29 / ((metal::distance(v_29.p, _e33.xyz) * _e39) * _e44)));
    float _e56 = lumps(v_29.p, 0.5, f);
    metal::float4 _e64 = f.lineRim;
    metal::float3 c_45 = metal::mix(v_29.colour * (0.9 + (0.22 * _e56)), _e64.xyz, metal::smoothstep(inner, inner + 0.07, w_4));
    const auto _tmp_61 = Solid {metal::float4(c_45, 0.86 * metal::smoothstep(1.0, 0.9, w_4)), metal::float4(0.0)};
    return ghost_fOutput { _tmp_61.colour, _tmp_61.near };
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
  uint i_10 [[vertex_id]]
, uint n_3 [[instance_id]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> shadeT [[texture(1)]]
, metal::sampler held [[sampler(12)]]
) {
    metal::float4 c_15 = {};
    float a_17 = {};
    bool local_23 = {};
    float k_16 = static_cast<float>(n_3);
    metal::float4 r_5 = metal::fract((metal::float4(0.8566749, 0.7338919, 0.6287067, 0.5385972) * k_16) + (0.13 * metal::sin(metal::float4(12.9, 78.2, 37.7, 93.1) * k_16)));
    float _e23 = f.look.w;
    float box = metal::clamp(_e23 * 0.9, 3.0, 9.0);
    metal::float4 _e31 = f.eye;
    metal::float4 _e35 = f.ahead;
    metal::float3 middle_3 = _e31.xyz + ((metal::normalize(_e35.xyz) * box) * 0.5);
    float t_14 = f.eye.w;
    metal::float3 sway = metal::float3(metal::sin((t_14 * (0.5 + r_5.w)) + k_16), 0.0, metal::cos((t_14 * (0.4 + r_5.x)) + (k_16 * 1.3))) * 0.05;
    float _e67 = f.flakes.z;
    float _e71 = f.flakes.y;
    float _e76 = f.flakes.z;
    metal::float3 gone = ((metal::float3(_e67, -(_e71), _e76 * 0.4) * t_14) * (0.7 + (0.6 * r_5.w))) + sway;
    metal::float3 o_6 = metal::fract(r_5.xyz + ((gone - middle_3) / metal::float3(box))) - metal::float3(0.5);
    metal::float3 p_38 = middle_3 + (o_6 * box);
    metal::float4 _e101 = f.eye;
    metal::float4 _e106 = f.ahead;
    float far_9 = metal::dot(p_38 - _e101.xyz, metal::normalize(_e106.xyz));
    metal::float2 q_27 = type_18 {{metal::float2(-1.0, -1.0), metal::float2(1.0, -1.0), metal::float2(-1.0, 1.0), metal::float2(1.0, 1.0)}}.inner[i_10 & 3u];
    metal::float4x4 _e128 = f.clip;
    c_15 = _e128 * metal::float4(p_38, 1.0);
    float _e136 = f.flakes.w;
    float _e149 = f.size.w;
    float wide_8 = ((_e136 * (0.6 + (0.8 * r_5.w))) / metal::max(far_9, 0.2)) / _e149;
    float _e154 = f.paint.w;
    float shown_2 = metal::clamp(wide_8, 0.9, 7.0 * _e154);
    float rim_4 = 1.0 - metal::smoothstep(0.36, 0.5, metal::max(metal::abs(o_6.x), metal::max(metal::abs(o_6.y), metal::abs(o_6.z))));
    metal::float4 _e174 = f.eye;
    metal::float3 d_7 = metal::normalize(p_38 - _e174.xyz);
    metal::float4 _e180 = f.disc;
    float _e190 = f.flakeC.w;
    float glow_2 = metal::pow(metal::max(0.0, metal::dot(d_7, _e180.xyz)), 5.0) * _e190;
    float _e195 = f.flakes.x;
    float _e209 = f.paint.w;
    a_17 = (((_e195 * rim_4) * metal::smoothstep(0.25, 0.9, far_9)) * metal::min(1.0, wide_8 / 0.9)) * metal::mix(1.0, 0.45, metal::smoothstep(2.5, 7.0, shown_2 / _e209));
    float _e219 = a_17;
    float _e220 = lit(p_38, f, shadeT, held);
    a_17 = _e219 * (metal::mix(0.55, 1.0, _e220) * (0.75 + glow_2));
    if (!((far_9 < 0.2))) {
        float _e233 = a_17;
        local_23 = _e233 < 0.01;
    } else {
        local_23 = true;
    }
    bool _e237 = local_23;
    if (_e237) {
        c_15 = metal::float4(2.0, 2.0, 2.0, 1.0);
    }
    metal::float4 _e243 = c_15;
    metal::float4 _e250 = f.size;
    float _e254 = c_15.w;
    metal::float4 _e257 = c_15;
    c_15 = metal::float4(_e243.xy + ((((q_27 * shown_2) * 2.0) / _e250.xy) * _e254), _e257.zw);
    metal::float4 _e260 = c_15;
    metal::float4 _e263 = f.flakeC;
    metal::float4 _e269 = f.flakeC;
    float _e276 = lit(p_38, f, shadeT, held);
    float _e278 = a_17;
    metal::float4 _e284 = f.eye;
    const auto _tmp_62 = Flake {_e260, q_27, {}, metal::float4(metal::mix(_e263.xyz * 0.8, _e269.xyz * (1.0 + (0.5 * glow_2)), _e276), metal::min(_e278, 0.95)), metal::length(p_38 - _e284.xyz)};
    return flake_vOutput { _tmp_62.at, _tmp_62.q, _tmp_62.colour, _tmp_62.far };
}


struct flake_fInput {
    metal::float2 q_6 [[user(loc0), center_perspective]];
    metal::float4 colour_3 [[user(loc1), center_perspective]];
    float far_1 [[user(loc2), center_perspective]];
};
struct flake_fOutput {
    metal::float4 member_56 [[color(0)]];
};
fragment flake_fOutput flake_f(
  flake_fInput varyings_56 [[stage_in]]
, metal::float4 at_39 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> nearT [[texture(8)]]
, metal::sampler held [[sampler(12)]]
) {
    const Flake v_30 = { at_39, varyings_56.q_6, {}, varyings_56.colour_3, varyings_56.far_1 };
    metal::float4 _e7 = f.size;
    metal::float4 _e11 = nearT.sample(held, v_30.at.xy / _e7.xy, metal::level(0.0));
    float near_4 = _e11.x;
    float clear = metal::smoothstep(-0.02, 0.1, (1.0 / metal::max(near_4, 0.0001)) - v_30.far);
    return flake_fOutput { metal::float4(v_30.colour.xyz, (v_30.colour.w * clear) * metal::smoothstep(1.0, 0.35, metal::length(v_30.q))) };
}


struct card_vInput {
    metal::float4 a_18 [[attribute(0)]];
    metal::float4 colour_2 [[attribute(1)]];
    metal::float2 kind_3 [[attribute(2)]];
};
struct card_vOutput {
    metal::float4 at [[position]];
    metal::float2 uv [[user(loc0), center_perspective]];
    metal::float4 colour [[user(loc1), center_perspective]];
    metal::float2 kind [[user(loc2), center_perspective]];
};
vertex card_vOutput card_v(
  card_vInput varyings_57 [[stage_in]]
, constant Frame& f [[buffer(0)]]
) {
    const auto a_18 = varyings_57.a_18;
    const auto colour_2 = varyings_57.colour_2;
    const auto kind_3 = varyings_57.kind_3;
    float _e7 = f.paint.w;
    metal::float4 _e11 = f.size;
    metal::float2 q_28 = (a_18.xy * _e7) / _e11.xy;
    const auto _tmp_63 = Card {metal::float4((q_28.x * 2.0) - 1.0, 1.0 - (q_28.y * 2.0), 0.0, 1.0), a_18.zw, {}, colour_2, kind_3};
    return card_vOutput { _tmp_63.at, _tmp_63.uv, _tmp_63.colour, _tmp_63.kind };
}


struct card_fInput {
    metal::float2 uv_9 [[user(loc0), center_perspective]];
    metal::float4 colour_3 [[user(loc1), center_perspective]];
    metal::float2 kind_6 [[user(loc2), center_perspective]];
};
struct card_fOutput {
    metal::float4 member_58 [[color(0)]];
};
fragment card_fOutput card_f(
  card_fInput varyings_58 [[stage_in]]
, metal::float4 at_40 [[position]]
, constant Frame& f [[buffer(0)]]
, metal::texture2d<float, metal::access::sample> wordsT [[texture(6)]]
, metal::sampler held [[sampler(12)]]
) {
    const Card v_31 = { at_40, varyings_58.uv_9, {}, varyings_58.colour_3, varyings_58.kind_6 };
    float a_19 = 1.0;
    metal::float4 _e4 = wordsT.sample(held, v_31.uv);
    metal::float2 w_5 = _e4.xy;
    if (v_31.kind.x < 0.5) {
        a_19 = w_5.x;
    } else {
        if (v_31.kind.x < 1.5) {
            a_19 = w_5.y;
        } else {
            if (v_31.kind.x < 2.5) {
                a_19 = 1.0;
            } else {
                if (v_31.kind.x < 3.5) {
                    float _e36 = f.paint.w;
                    a_19 = metal::clamp(((v_31.uv.y - metal::abs(v_31.uv.x)) * _e36) + 0.5, 0.0, 1.0);
                } else {
                    float _e51 = f.paint.w;
                    a_19 = metal::clamp(((v_31.kind.y - metal::length(v_31.uv)) * _e51) + 0.5, 0.0, 1.0);
                }
            }
        }
    }
    float _e62 = a_19;
    return card_fOutput { metal::float4(v_31.colour.xyz, v_31.colour.w * _e62) };
}
