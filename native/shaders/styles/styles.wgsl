// MARK: styles, a prototype
//
// Six ways to draw the same scene, chosen by `style.x`: 1 paper relief, 2
// risograph, 3 gouache, 4 ink and wash, 5 tabletop model, 6 woodblock. All use
// the ground, plants, streets, lifts and line of scene.wgsl; only the shading
// here and the last pass differ. None needs the passes for air and rays.
//
// `inks` 0 to 3 are the land: open, wood, rock, snow (paper: from the lowest
// sheet to the highest; riso: the paper and its three inks). 4 is the shade
// (paper and model: the table), 5 and 6 the sky (paper: the cut edge; model:
// the soil), 7 a second light.

const EDGE = 0.95;
const FLOOR = -0.42;

fn way(k: f32) -> bool { return abs(f.style.x - k) < 0.5; }
fn isBlock() -> bool { return way(1.0) || way(5.0); }
fn luma(c: vec3f) -> f32 { return dot(c, vec3f(0.25, 0.6, 0.15)); }

/// The ground's height without the corners of its cells: four samples.
fn high(xz: vec2f) -> f32 {
    let n = f.steps.zw;
    let p = clamp((xz / f.ground.xy * 0.5 + 0.5) * (n - 1.0), vec2f(1.0), n - 2.0);
    let i = floor(p);
    let t = p - i;
    let w0 = (1.0 - t) * (1.0 - t) * (1.0 - t) / 6.0;
    let w1 = (4.0 - 6.0 * t * t + 3.0 * t * t * t) / 6.0;
    let w3 = t * t * t / 6.0;
    let g0 = w0 + w1;
    let g1 = 1.0 - g0;
    let a = (i - 0.5 + w1 / g0) / n;
    let b = (i + 1.5 + w3 / g1) / n;
    return mix(mix(textureSampleLevel(shadeT, held, vec2f(b.x, b.y), 0.0).y, textureSampleLevel(shadeT, held, vec2f(a.x, b.y), 0.0).y, g0.x),
               mix(textureSampleLevel(shadeT, held, vec2f(b.x, a.y), 0.0).y, textureSampleLevel(shadeT, held, a, 0.0).y, g0.x), g0.y);
}

/// Marks that run down the slope, as an engraver's do: noise smeared along the
/// fall of the ground. Made once, with the picture of the ground.
fn strokes(xz: vec2f, k: f32) -> f32 {
    var s = 0.0;
    for (var side = 0; side < 2; side++) {
        var p = xz;
        for (var i = 0; i < 9; i++) {
            let g = shade(p).zw;
            let long = length(g);
            p += select(vec2f(0.7, 0.7), g / max(long, 1e-4), long > 0.02) * (f32(side) * 2.0 - 1.0) * 0.016 / k;
            s += grain(p * 46.0 * k);
        }
    }
    return clamp((s / 18.0 - 0.5) * 2.6 + 0.5, 0.0, 1.0);
}

struct Kind { wood: f32, rock: f32, snow: f32, water: f32, town: f32, lawn: f32 }

/// What covers the ground, in shapes with an edge. `rag` is how uneven it is.
fn kind(xz: vec2f, up: f32, rag: f32) -> Kind {
    let uv = xz / f.ground.xy * 0.5 + 0.5;
    let j = (noise(vec3f(xz * 1.3, 0.37)).xy - 0.5) + (noise(vec3f(xz * 5.1, 0.11)).yx - 0.5) * 0.5;
    let m = textureSampleLevel(coverT, held, uv + j * rag * 0.02, 0.0);
    let more = textureSampleLevel(moreT, held, uv + j * rag * 0.02, 0.0);
    let water = smoothstep(0.42, 0.58, m.z);
    let town = smoothstep(0.25, 0.5, more.z) * (1.0 - water);
    let steep = smoothstep(0.70, 0.58, up + j.x * rag * 0.25);
    let rock = max(steep, smoothstep(0.4, 0.55, m.y)) * (1.0 - town) * (1.0 - water);
    let wood = smoothstep(0.42, 0.55, m.x) * (1.0 - water);
    let snow = max(f.clouds.w, smoothstep(0.4, 0.6, m.w)) * smoothstep(0.36, 0.48, up + j.x * rag * 0.2) * (1.0 - water) * (1.0 - wood * 0.92);
    return Kind(wood, rock * (1.0 - wood * 0.6), snow, water, town, smoothstep(0.4, 0.55, more.w) * (1.0 - water));
}

/// The four colours of land, a town, lawns and water.
fn coloured(k: Kind) -> vec3f {
    var c = mix(f.inks[0].rgb, f.inks[2].rgb, k.rock);
    c = mix(c, f.paving.rgb, k.town);
    c = mix(c, f.lawn.rgb, k.lawn);
    c = mix(c, f.inks[1].rgb, k.wood);
    c = mix(c, f.inks[3].rgb, k.snow);
    return mix(c, f.water.rgb, k.water);
}

fn fibre(p: vec2f) -> f32 { return noise(vec3f(p * 1.7, 0.4)).y * 0.5 + noise(vec3f(p.y * 6.3, 0.7, p.x * 6.3)).y * 0.5; }

// MARK: paper

/// One sheet: so many of them to the highest ground.
fn thick() -> f32 { return f.ground.z / f.style.y; }

fn sheet(xz: vec2f) -> f32 {
    let step_ = thick();
    return floor((high(xz) + 2.0 * f.ground.w) / step_) * step_;
}

/// The hill cut from sheets. The ground's own mesh is the shell over them:
/// from there the ray goes on until it is in one, so the steps are real, with
/// edges that hide what is behind them.
fn paper(p: vec3f) -> Solid {
    let step_ = thick();
    let d = normalize(p - f.eye.xyz);
    let most = step_ * 2.4 / max(-d.y, 0.22);
    var near = 0.0;
    // Over the edge of the last sheet there is only its rim.
    var far = 0.0;
    for (var k = 1; k <= 16; k++) {
        let t = most * f32(k) / 16.0;
        if (p.y + d.y * t < sheet(p.xz + d.xz * t)) { far = t; break; }
        near = t;
    }
    near = min(near, far);
    for (var k = 0; k < 5; k++) {
        let t = (near + far) * 0.5;
        if (p.y + d.y * t < sheet(p.xz + d.xz * t)) { far = t; } else { near = t; }
    }
    let q = p + d * far;
    let top = sheet(q.xz);
    let s = shade(q.xz);
    // Met at once is on top: only further on can it be an edge.
    let cut = smoothstep(0.05, 0.12, (top - q.y) / step_) * step(most / 200.0, far);
    let k = kind(q.xz, 1.0, 0.0);
    let share = clamp(top / max(f.ground.z, 0.01), 0.0, 1.0) * 3.0;
    var c = mix(mix(f.inks[0].rgb, f.inks[1].rgb, clamp(share, 0.0, 1.0)), f.inks[2].rgb, clamp(share - 1.0, 0.0, 1.0));
    c = mix(c, f.inks[3].rgb, clamp(share - 2.0, 0.0, 1.0));
    c = mix(c, f.lawn.rgb, k.lawn);
    c = mix(c, f.forestA.rgb, k.wood * 0.86);
    c = mix(c, f.water.rgb, k.water);
    c *= 0.965 + 0.07 * step(0.5, fract(top / step_ * 0.5 + 0.1)) * (1.0 - k.water);
    // Shade from the sheets above it: near and dark at their foot, soft further out.
    let sd = normalize(f.sun.xz);
    var dark = 0.0;
    var close = 0.0;
    for (var i = 0; i < 6; i++) {
        let t = step_ * (0.2 + 0.42 * f32(i));
        let rise = sheet(q.xz + sd * t) - top;
        dark = max(dark, smoothstep(0.0, 0.5, rise / step_ - t / step_ * 0.42) * (1.0 - f32(i) / 7.5));
        let a = f32(i) * 1.0472 + 0.4;
        close += clamp((sheet(q.xz + vec2f(cos(a), sin(a)) * step_ * 0.55) - top) / step_, 0.0, 1.0);
    }
    let reach = lit(vec3f(q.x, q.y + 0.02, q.z)) * under(q);
    var l = (1.0 - 0.48 * dark) * (1.0 - 0.30 * close / 6.0) * mix(0.66, 1.0, reach);
    l *= mix(1.0, 0.62 + 0.75 * facing(vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w)), 0.55);
    l = mix(l, max(l, 0.55 + 0.45 * l), k.snow * (1.0 - k.wood));
    let shaded = mix(f.inks[4].rgb, vec3f(1.0), clamp(l, 0.0, 1.0));
    c *= shaded * (0.97 + 0.06 * fibre(q.xz * 3.0));
    let fall = normalize(s.zw + vec2f(1e-4, 0.0));
    let edge = mix(c / max(shaded, vec3f(0.2)), f.inks[5].rgb, mix(0.55, 0.22, k.wood)) * mix(f.inks[4].rgb, vec3f(1.0), clamp(0.55 + 0.45 * dot(fall, sd), 0.0, 1.0) * mix(0.75, 1.0, reach));
    return solid(mix(c, edge, cut), 1.0, q);
}

// MARK: the block's sides

struct Side {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) @interpolate(flat) n: vec3f,
}

/// The four cut sides of the block, from the ground down to the table. Made
/// from their number alone: 256 pieces a side.
@vertex fn side_v(@builtin(vertex_index) i: u32) -> Side {
    let piece = i / 6u;
    let k = i % 6u;
    let face = piece / 256u;
    let along = (f32(piece % 256u) + select(0.0, 1.0, k == 1u || k == 3u || k == 4u)) / 256.0 * 2.0 - 1.0;
    let q = select(select(select(vec2f(-1.0, along), vec2f(1.0, along), face == 1u), vec2f(along, -1.0), face == 2u), vec2f(along, 1.0), face == 3u);
    let xz = q * f.ground.xy * EDGE;
    let y = select(FLOOR, shade(xz).y, k == 2u || k == 4u || k == 5u);
    let n = select(select(select(vec3f(-1.0, 0.0, 0.0), vec3f(1.0, 0.0, 0.0), face == 1u), vec3f(0.0, 0.0, -1.0), face == 2u), vec3f(0.0, 0.0, 1.0), face == 3u);
    let p = vec3f(xz.x, y, xz.y);
    return Side(select(vec4f(0.0, 0.0, -2.0, 1.0), f.clip * vec4f(p, 1.0), isBlock()), p, n);
}

@fragment fn side_f(v: Side) -> Solid {
    let l = 0.62 + 0.38 * max(0.0, dot(normalize(v.n.xz), normalize(f.sun.xz)));
    if (way(1.0)) {
        if (v.p.y > sheet(v.p.xz)) { discard; }
        let step_ = thick();
        let q = abs(fract(v.p.y / step_) - 0.5) * 2.0;
        let line = smoothstep(1.0 - min(0.9, fwidth(v.p.y / step_) * 3.0), 1.0, q);
        return solid(f.inks[5].rgb * l * (1.0 - 0.35 * line), 1.0, v.p);
    }
    let under_ = shade(v.p.xz).y - v.p.y;
    let wave = noise(vec3f(v.p.x * 0.6, 0.2, v.p.z * 0.6)).x - 0.5;
    let k = kind(v.p.xz * 0.998, 1.0, 0.0);
    var c = mix(f.inks[5].rgb, f.inks[6].rgb, step(0.16 + wave * 0.16, under_));
    c = mix(mix(coloured(k) * 0.85, f.water.rgb * 0.75, k.water), c, step(0.035, under_) * (1.0 - k.water * (1.0 - step(0.10, under_))));
    return solid(c * l, 1.0, v.p);
}

// MARK: what is behind

fn behind(d: vec3f, uv: vec2f) -> vec3f {
    if (isBlock()) {
        // A table that turns into the wall behind it, and the block's shade on it.
        var c = mix(select(f.inks[4].rgb, f.inks[6].rgb, way(1.0)), f.inks[7].rgb, smoothstep(-0.75, 0.25, d.y));
        if (d.y < -0.02) {
            let q = f.eye.xyz + d * ((FLOOR - f.eye.y) / d.y);
            let away = max(abs(q.xz + normalize(f.sun.xz) * 0.35) - f.ground.xy * EDGE, vec2f(0.0));
            c *= 1.0 - 0.45 * exp(-length(away) * 1.9);
        }
        return c;
    }
    // The rest are pictures on a sheet: their sky belongs to the sheet and stays
    // where it is while the ground turns.
    let up = 1.0 - uv.y / 0.46;
    let wobble = (noise(vec3f(uv.x * 1.1, 0.3, uv.y * 0.7)).x - 0.5) * 0.07 + (noise(vec3f(uv.x * 6.0, 0.8, uv.y * 3.0)).y - 0.5) * 0.03;
    if (way(2.0)) {
        let q = (uv - vec2f(0.76, 0.17)) * vec2f(f.sunAt.w, 1.0);
        let disc = smoothstep(0.0752, 0.0742, length(q));
        return vec3f(0.30 * smoothstep(0.15, 1.05, up) * (1.0 - disc), max(disc, 0.42 * smoothstep(-0.25, 0.35, up) * smoothstep(1.0, 0.25, up)), 0.0);
    }
    if (way(3.0)) {
        let a = up + wobble;
        var c = mix(f.paving.rgb, f.inks[6].rgb, smoothstep(0.02, 0.05, a));
        c = mix(c, mix(f.inks[6].rgb, f.inks[5].rgb, 0.34), smoothstep(0.26, 0.28, a));
        c = mix(c, mix(f.inks[6].rgb, f.inks[5].rgb, 0.68), smoothstep(0.50, 0.52, a));
        return mix(c, f.inks[5].rgb, smoothstep(0.73, 0.75, a));
    }
    if (way(4.0)) { return f.inks[0].rgb * mix(vec3f(1.0), f.inks[6].rgb, 0.75 * smoothstep(0.25, 0.8, up + wobble * 1.6) * (0.5 + 0.5 * noise(vec3f(uv * 2.0, 0.2)).x)); }
    // Wiped from blue at the top of the block to nothing, and a blush below it.
    let c = mix(f.inks[6].rgb, f.inks[7].rgb, 0.85 * smoothstep(-0.05, 0.25, up) * smoothstep(0.62, 0.28, up));
    return mix(c, f.inks[5].rgb, smoothstep(0.45, 1.0, up));
}

// MARK: the ground

fn land(p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    let far = max(e.x, e.y);
    if (isBlock() && far > EDGE) { discard; }
    if (way(1.0)) { return paper(p); }
    let ragged = 1.0 - smoothstep(0.925, 0.935, far + (noise(vec3f(p.xz * 1.4, 0.8)).x - 0.5) * 0.045);
    let s = shade(p.xz);
    let n = vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w);
    let uv = p.xz / f.ground.xy * 0.5 + 0.5;
    let reach = lit(vec3f(p.x, s.y + 0.012, p.z)) * under(p);
    let pixel = distance(p, f.eye.xyz) * f.size.w;
    let marks = textureSample(lightT, held, uv).ba;
    let hatch = mix(marks.y, marks.x, smoothstep(0.0035, 0.008, pixel));

    if (way(5.0)) {
        let k = kind(p.xz, n.y, 0.35);
        let l = mix(f.inks[7].rgb * 0.42, vec3f(1.04, 1.0, 0.94), clamp(facing(n) * 1.25, 0.0, 1.0) * mix(0.12, 1.0, reach));
        let bright = mix(l, max(l, mix(vec3f(0.60, 0.70, 0.86), vec3f(1.0), 0.6 * reach)), k.snow);
        // A thin glaze on the water.
        let shine = pow(max(0.0, dot(reflect(normalize(p - f.eye.xyz), vec3f(0.0, 1.0, 0.0)), normalize(f.disc.xyz + vec3f(0.0, 0.3, 0.0)))), 6.0) * k.water;
        return solid(coloured(k) * bright + shine * 0.25, 1.0, p);
    }
    if (way(2.0)) {
        let k = kind(p.xz, n.y, 0.6);
        let t = clamp(facing(n) * 1.35, 0.0, 1.0) * mix(0.25, 1.0, reach);
        // The first ink draws the light, the second says what grows there.
        var key = 0.66 * smoothstep(0.95, 0.12, t);
        key = mix(key, floor(key * 5.0 + 0.5) / 5.0, 0.6);
        key = mix(key, 0.46 + 0.52 * key, k.wood);
        key = mix(key, key * 0.42, k.snow);
        key = mix(key, 0.78, k.water);
        var other = mix(0.62, 0.72, k.wood);
        other = mix(other, 0.16, k.rock * (1.0 - k.wood));
        other = mix(other, 0.22, k.town);
        other = mix(other, 0.9, k.lawn);
        other = mix(other, 0.0, max(k.snow, k.water));
        return solid(vec3f(key, other, 0.0), ragged, p);
    }
    if (way(3.0)) {
        let k = kind(p.xz, n.y, 1.6);
        // Strokes across the slope, wide and dry at their ends.
        let across = normalize(vec2f(-n.z, n.x) + vec2f(1e-3, 0.0));
        let b = noise(vec3f(p.xz * 1.6, 0.55)).x * 0.5 + marks.x * 0.18 + noise(vec3f(dot(p.xz, across) * 0.5, p.y * 7.0, 0.2)).y * 0.32;
        let t = clamp(facing(n) * 1.3, 0.0, 1.0) * mix(0.15, 1.0, smoothstep(0.35, 0.65, reach + (b - 0.5) * 0.5)) + (b - 0.5) * 0.42;
        let own = coloured(k);
        let deep = mix(mix(0.78, 0.60, k.wood), 0.42, k.snow);
        // Shade is a colour of its own, not less of this one.
        var c = mix(mix(own, f.inks[4].rgb, deep), mix(own, f.inks[4].rgb, deep * 0.55), smoothstep(0.20, 0.23, t));
        c = mix(c, own, smoothstep(0.40, 0.43, t));
        c = mix(c, min(own * 1.12 + 0.05 * f.inks[7].rgb, vec3f(1.0)), smoothstep(0.74, 0.77, t));
        c = mix(c, mix(f.water.rgb, f.inks[6].rgb, 0.35 * step(0.60, noise(vec3f(p.x * 0.5, 0.1, p.z * 3.5)).y)), k.water);
        return solid(c, ragged, p);
    }
    if (way(4.0)) {
        let k = kind(p.xz, n.y, 1.2);
        let wet = noise(vec3f(p.xz * 0.8, 0.45)).x * 0.6 + noise(vec3f(p.xz * 3.1, 0.15)).y * 0.4;
        let pool = 0.45 + 1.1 * wet;
        var c = mix(vec3f(1.0), f.inks[3].rgb, (0.35 + 0.65 * wet) * (1.0 - k.snow) * (1.0 - k.water));
        c = mix(c, f.paving.rgb, k.town);
        c *= mix(vec3f(1.0), f.inks[2].rgb, max(k.wood, k.lawn * 0.6) * pool * 0.85);
        c *= mix(vec3f(1.0), f.water.rgb, k.water * (0.55 + 0.45 * wet));
        // Colour gathers where a wash dries.
        let rim = 4.0 * k.wood * (1.0 - k.wood) + 4.0 * k.water * (1.0 - k.water);
        c *= 1.0 - 0.22 * clamp(rim, 0.0, 1.0);
        c = c * f.inks[0].rgb * mix(f.inks[5].rgb, vec3f(1.0), mix(0.45 * k.snow, 1.0, reach));
        let steep = smoothstep(0.985, 0.80, n.y);
        let dark = clamp((1.0 - facing(n) * 1.25) * 0.62 + steep * 0.22 - 0.10, 0.0, 0.78) * steep * (1.0 - k.water) * mix(1.0, 0.45, k.wood);
        let ink = smoothstep(-0.10, 0.10, hatch - (1.0 - dark));
        return solid(mix(c, f.inks[1].rgb, ink * 0.88), ragged, p);
    }
    // Woodblock: one flat colour each, wiped paler towards the valleys.
    let k = kind(p.xz, n.y, 0.7);
    let t = clamp(facing(n) * 1.3, 0.0, 1.0) * mix(0.2, 1.0, smoothstep(0.3, 0.7, reach));
    let own = coloured(k);
    let part = smoothstep(0.47, 0.50, t + (hatch - 0.5) * 0.55);
    var c = mix(mix(own, f.inks[4].rgb, mix(0.68, 0.45, max(k.snow, k.wood))), own, part);
    let low = p.y / max(f.ground.z, 0.01);
    c = mix(c, f.inks[6].rgb, 0.50 * smoothstep(0.42, 0.0, low) * (1.0 - k.water) * (1.0 - 0.7 * k.town));
    let shore = textureSampleLevel(coverT, held, uv, 0.0).z;
    c = mix(c, mix(f.inks[5].rgb, f.water.rgb, 0.65 + 0.35 * noise(vec3f(p.x * 0.4, 0.2, p.z * 1.8)).x), k.water * smoothstep(0.5, 1.0, shore));
    return solid(c, ragged, p);
}

// MARK: what stands on it

/// Trees and stones: two tones, the lit side and the other.
fn stood(own: vec3f, l: vec3f, y: f32, p: vec3f) -> Solid {
    let t = clamp(dot(l, vec3f(0.34)) / max(f.sun.w * 0.62, 0.1), 0.0, 1.0);
    if (way(2.0)) { return solid(vec3f(mix(0.92, 0.42, smoothstep(0.3, 0.6, t)) * mix(1.0, 0.75, y), mix(0.95, 0.0, f.clouds.w), 0.0), 1.0, p); }
    if (way(4.0)) {
        let c = f.inks[0].rgb * mix(f.inks[2].rgb, vec3f(1.0), f.clouds.w * 0.8);
        return solid(mix(mix(c, f.inks[1].rgb, 0.80), c, smoothstep(0.38, 0.5, t)), 1.0, p);
    }
    let part = select(smoothstep(0.40, 0.46, t), t, isBlock());
    let shaded = select(f.inks[4].rgb, vec3f(0.42, 0.44, 0.52), isBlock());
    return solid(select(own * mix(shaded, vec3f(1.08), part), mix(mix(own, f.inks[4].rgb, 0.45) * 0.8, own * 1.08, part), way(3.0)) * mix(0.78, 1.08, y), 1.0, p);
}

/// Lifts, landmarks and walls. `up` is how high on it, 0 to 1; `glass` a window.
fn thing(own: vec3f, n: vec3f, up: f32, glass: f32, p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE - 0.003) { discard; }
    let t = facing(n) * mix(0.35, 1.0, lit(p + vec3f(0.0, 0.03, 0.0))) * under(p);
    if (way(2.0)) {
        let dark = 1.0 - luma(own);
        return solid(vec3f(clamp(0.10 + 0.62 * smoothstep(0.62, 0.2, t) + 0.35 * dark * dark + 0.18 * glass, 0.0, 1.0), 0.30 * dark + 0.12, 0.0), 1.0, p);
    }
    if (way(4.0)) {
        let c = f.inks[0].rgb * mix(vec3f(1.0), own, 0.55);
        return solid(mix(c * mix(f.inks[5].rgb, vec3f(1.0), smoothstep(0.15, 0.5, t)), f.inks[1].rgb, 0.5 * glass), 1.0, p);
    }
    let part = select(smoothstep(0.30, 0.36, t), clamp(t * 1.3, 0.0, 1.0), isBlock());
    let shaded = select(f.inks[4].rgb, vec3f(0.50, 0.51, 0.60), isBlock());
    let c = select(own * mix(shaded, vec3f(1.03), part), mix(mix(own, f.inks[4].rgb, 0.60), own, part), way(3.0)) * mix(0.80, 1.0, smoothstep(0.0, 0.5, up)) * (1.0 - glass * 0.22);
    // A brush as wide as a house would leave none.
    return Solid(vec4f(c, 1.0), vec4f(1.0 / distance(p, f.eye.xyz), select(0.0, 0.5, way(3.0)), 0.0, 1.0));
}

fn house(v: Block, roof: f32) -> Solid {
    let pixel = distance(v.p, f.eye.xyz) * f.size.w;
    let far = smoothstep(0.004, 0.016, pixel);
    let which = mix(v.tone / 7.0, 0.4, far * 0.6);
    let grid = vec2f(dot(v.p.xz, vec2f(-v.n.z, v.n.x)) / f.ground.w / 6.5, v.p.y / f.ground.w / 6.0);
    let q = abs(fract(grid) - 0.5);
    let glass = (1.0 - roof) * smoothstep(0.32, 0.26, q.x) * smoothstep(0.28, 0.22, q.y) * smoothstep(0.5, 0.2, max(fwidth(grid.x), fwidth(grid.y)));
    var c = mix(mix(f.wallA.rgb, f.wallB.rgb, which), f.roof.rgb, roof);
    c = mix(c, f.inks[3].rgb, f.clouds.w * roof);
    // Card and wood have no windows.
    return thing(c, v.n, v.up, select(glass, 0.0, isBlock()), v.p);
}

/// A trail or a street, in the light of the ground it lies on.
fn path(c: vec3f, p: vec3f) -> vec3f {
    if (way(2.0)) { return c; }
    return c * mix(select(vec3f(0.78, 0.80, 0.90), vec3f(0.86), way(4.0)), vec3f(1.0), lit(p + vec3f(0.0, 0.015, 0.0)));
}

fn contact() -> vec3f { return select(select(f.inks[4].rgb * 0.35, vec3f(0.85, 0.1, 0.0), way(2.0)), vec3f(0.10, 0.09, 0.12), isBlock()); }

fn run(n: vec3f) -> vec3f {
    if (way(2.0)) { return f.lineC.rgb; }
    let t = facing(n);
    if (isBlock()) { return f.lineC.rgb * (0.80 + 0.32 * t) + 0.10 * smoothstep(0.80, 0.98, t); }
    return f.lineC.rgb * mix(0.86, 1.04, smoothstep(0.35, 0.45, t));
}

// MARK: the last pass

fn drawn(uv: vec2f) -> vec3f { return textureSampleLevel(solidT, held, uv, 0.0).rgb; }
fn nearer(uv: vec2f) -> vec2f { return textureSampleLevel(nearT, held, uv, 0.0).xy; }

/// How much of a ridge or a corner is here. One over the distance is a plane on
/// the screen wherever the ground is one, so only a real bend or gap shows.
fn outline(uv: vec2f, wide: f32) -> f32 {
    let px = wide * f.paint.w / f.size.xy;
    let c = nearer(uv);
    let l = nearer(uv - vec2f(px.x, 0.0));
    let r = nearer(uv + vec2f(px.x, 0.0));
    let u = nearer(uv - vec2f(0.0, px.y));
    let d = nearer(uv + vec2f(0.0, px.y));
    let most = max(c, max(max(l, r), max(u, d)));
    // Words and the run have edges of their own.
    let free = 1.0 - smoothstep(0.0, 0.03, most.y);
    return free * (abs(l.x + r.x - 2.0 * c.x) + abs(u.x + d.x - 2.0 * c.x)) / max(most.x, 0.5 / f.look.w);
}

/// Paint in dabs: of four squares around it a place takes the calmest one's
/// colour (Kuwahara). 36 samples. The run and words stay as they are.
fn dabs(uv: vec2f, wide: f32) -> vec3f {
    let own = drawn(uv);
    let keep = nearer(uv).y;
    let px = wide * f.paint.w / f.size.xy;
    // Turned a little differently from place to place, as a wrist is.
    let turn = (grain(uv * f.size.xy / f.paint.w * 0.16) - 0.5) * 3.0;
    let across = vec2f(cos(turn), sin(turn));
    var best = own;
    var least = 1e9;
    for (var k = 0; k < 4; k++) {
        let s = vec2f(f32(k & 1), f32(k >> 1u)) * 2.0 - 1.0;
        var sum = vec3f(0.0);
        var two = 0.0;
        var one = 0.0;
        var w = 0.0;
        for (var j = 0; j < 3; j++) {
            for (var i = 0; i < 3; i++) {
                let o = (vec2f(f32(i) * 1.35, f32(j) * 0.8) + 0.25) * s;
                let at = uv + vec2f(o.x * across.x - o.y * across.y, o.x * across.y + o.y * across.x) * px;
                let c = drawn(at);
                let g = 1.0 - clamp(nearer(at).y, 0.0, 1.0) * 0.999;
                let l = luma(c);
                sum += c * g;
                one += l * g;
                two += l * l * g;
                w += g;
            }
        }
        let v = two / w - one * one / (w * w) + 0.02 * (1.0 - w / 9.0);
        if (v < least) { least = v; best = sum / w; }
    }
    return mix(best, own, clamp(keep * 1.6, 0.0, 1.0));
}

/// A little blur at the top and bottom of a close view, and none within reach
/// of the run or a word. `style.w` is 0, so it is off: in the samples it only took
/// detail from the towers it blurred. To try it: only once zoomed in.
fn tilted(uv: vec2f) -> vec3f {
    let own = drawn(uv);
    let band = max(smoothstep(0.24, 0.0, uv.y), smoothstep(0.86, 1.0, uv.y));
    if (f.style.w * band < 0.02) { return own; }
    var keep = 0.0;
    let reach = f.paint.w / f.size.xy;
    for (var k = 0; k < 12; k++) {
        let a = f32(k) * 2.399963;
        keep = max(keep, nearer(uv + vec2f(cos(a), sin(a)) * sqrt((f32(k) + 0.5) / 12.0) * 30.0 * reach).y);
    }
    let r = f.style.w * band * (1.0 - smoothstep(0.0, 0.5, keep));
    var sum = own;
    var w = 1.0;
    for (var k = 0; k < 20; k++) {
        let a = f32(k) * 2.399963;
        let at = uv + vec2f(cos(a), sin(a)) * sqrt((f32(k) + 0.5) / 20.0) * r * reach;
        let g = 1.0 - nearer(at).y;
        sum += drawn(at) * g;
        w += g;
    }
    return sum / w;
}

/// One ink's grain, fixed to the sheet of paper: full areas stay full.
fn screened(density: f32, at: vec2f, turn: f32) -> f32 {
    let p = at / f.paint.w * 2.4;
    let g = hash(floor(p) + turn * 17.0) * 0.55 + grain(p * 0.45 + turn * 31.0) * 0.45;
    let dots = smoothstep(-0.16, 0.16, density * 1.08 - 0.04 - g);
    return clamp(mix(density, dots, 0.42) * (0.93 + 0.07 * hash(floor(p) + turn * 3.0)), 0.0, 1.0);
}

fn printed(uv: vec2f, at: vec2f) -> vec3f {
    let px = f.paint.w / f.size.xy;
    let q = uv - 0.5;
    let point = at / f.paint.w;
    if (isBlock()) {
        var c = tilted(uv);
        if (way(1.0)) { c *= 1.0 - 0.25 * smoothstep(0.05, 0.5, outline(uv, 0.6)) * (1.0 - nearer(uv).y); }
        return c * (1.0 - dot(q, q) * 0.25);
    }
    let calm = 1.0 - clamp(nearer(uv).y, 0.0, 1.0);
    if (way(2.0)) {
        // Each ink is a pass of its own through the machine, never quite in place.
        let one = max(drawn(uv).r, 0.85 * smoothstep(0.05, 0.22, outline(uv, 0.7)) * calm);
        let two = drawn(uv + vec2f(1.3, -0.9) * px).g;
        let three = drawn(uv + vec2f(-0.7, 0.5) * px).b;
        var c = f.inks[0].rgb * (0.98 + 0.03 * grain(point * 1.3));
        c *= mix(vec3f(1.0), f.inks[2].rgb, screened(two, at, 1.0));
        c *= mix(vec3f(1.0), f.inks[1].rgb, screened(one, at, 2.0));
        c = mix(c, f.inks[3].rgb * (0.96 + 0.06 * hash(floor(point * 2.0))), clamp(three, 0.0, 1.0));
        return c;
    }
    if (way(3.0)) {
        var c = dabs(uv, 1.2);
        // The tooth of the paper, and paint that lies thicker here and there.
        c *= 1.0 + ((grain(point * vec2f(0.9, 0.9)) - 0.5) * 0.05 + (grain(point * vec2f(0.06, 0.32) + 9.0) - 0.5) * 0.09) * calm;
        return c;
    }
    let shake = (vec2f(grain(point * 0.09), grain(point * 0.09 + 50.0)) - 0.5) * 2.2 * px;
    if (way(4.0)) {
        let o = outline(uv + shake, 0.65);
        let press = 0.55 + 0.6 * grain(point * 0.05 + 7.0);
        var c = drawn(uv) * (0.955 + 0.07 * grain(point * 1.1));
        c = mix(c, f.inks[1].rgb, 0.9 * smoothstep(0.045, 0.16, o * press) * calm);
        return c;
    }
    let o = outline(uv + shake * 0.5, 0.95);
    var c = drawn(uv);
    // The grain of the plank it was cut in.
    let plank = grain(vec2f(point.x * 0.010 + grain(point * 0.012) * 1.6, point.y * 0.55)) * 0.6 + grain(vec2f(point.x * 0.03, point.y * 1.7)) * 0.4;
    c *= 1.0 + (plank - 0.5) * 0.13 * calm;
    return mix(c, f.inks[7].rgb * 0.0 + f.nameInk.rgb, 0.92 * smoothstep(0.05, 0.12, o) * calm);
}
